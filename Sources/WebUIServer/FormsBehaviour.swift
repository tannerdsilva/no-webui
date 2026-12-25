import WebUI
import WebUIWire

// MARK: - server forms behaviour
//
// the server side of the forms contract. the retired
// `designer/assets/engine/features/forms.js` shard owned these consequences
// client-side: clearing controls on submit, the inline-edit entry toggle, the
// textarea autogrow and the drawer toggle. this file is the typed replacement —
// pure value transforms the page's outcome handlers call, plus the native hooks
// the components emit instead of the retired `data-*` tokens:
//
//   - clear-on-submit: the submit clears the marked fields server-side. the
//     cleared control renders under a per-submit identity so the clean morph
//     reads a fresh control key and the server's empty value lands even while
//     the field keeps focus; it carries `data-focus-on-appear` so the patch
//     hands focus back to it (WA-13: a focused control with a matching key
//     keeps its live value).
//   - inline-edit: idle → editing → saved/idle are server phases; the editing
//     root renders `data-editing` from the server, never a client toggle. the
//     editing block is a form whose submit carries the input's named value,
//     and the input carries `data-focus-on-appear`, so the idle → editing patch
//     lands focus in it. the save control is the form's submit; the cancel
//     control is a native `<button type="reset">`.
//   - autogrow: native css `field-sizing: content` on the attribute hook where
//     the browser supports it, plus a server `rows` fallback from the value's
//     line count.
//   - drawer toggle: the drawer is the native modal `<dialog data-dialog>`; the
//     toggle is a native invoker (`commandfor` names the dialog,
//     `command="show-modal"` opens it). no `data-open` flip, no MutationObserver.
//   - submit-on-enter: the hook stays in `80-core-behaviors.js`; its submit
//     frame is consumed server-side (``SubmitGate``).
//
// every type here is `public`: a consumer imports `WebUIServer` and names the
// clear-on-submit, inline-edit, autogrow, drawer and submit-gate doors directly
// (the WA-16 contract; the autogrow type is ``AutogrowContract`` so it does not
// collide with `WebUIWire.Autogrow`).

// MARK: - clear on submit

/// the server side of clear-on-submit: a form submit resets the fields the
/// form marks, and the page's handler answers a patch rendering the cleared
/// controls.
///
/// the cleared control renders under ``renderedID(_:field:)``: a fresh id per
/// submit is a fresh clean-morph control key, so the server's empty value
/// lands on a focused control (WA-13's focused rule keeps a matching key's live
/// value), and ``refocuses(_:)`` tells the page to stamp the core
/// `data-focus-on-appear` marker so focus returns to it.
public struct FormSubmission: Sendable, Hashable {
	/// the names of the fields whose controls clear on a successful submit.
	public var clearOnSubmit: Set<String>
	/// the form's field values, by field name.
	public var values: [String: String]
	/// how many times a submit or reset cleared a field: the cleared control's
	/// id carries this generation.
	public private(set) var generation: Int

	/// a submission state: the fields that clear, the rendered values and the
	/// generation the cleared render's id carries.
	public init(clearOnSubmit: Set<String> = [], values: [String: String] = [:], generation: Int = 0) {
		self.clearOnSubmit = clearOnSubmit
		self.values = values
		self.generation = generation
	}

	/// the empty value a cleared control renders.
	public static let clearedValue = ""

	/// the core focus marker a cleared control carries so the patch that clears
	/// it hands focus back to it.
	public static let refocusMarker = FocusOnAppearAttribute.name

	/// whether `name` clears on submit.
	public func clears(_ name: String) -> Bool {
		clearOnSubmit.contains(name)
	}

	/// the submit: records `incoming` as the submitted values, resets every
	/// marked field to ``clearedValue``, bumps the generation, and answers the
	/// fields the server cleared (field name → `""`).
	@discardableResult
	public mutating func submit(_ incoming: [String: String] = [:]) -> [String: String] {
		for (name, value) in incoming {
			values[name] = value
		}
		var cleared: [String: String] = [:]
		for name in clearOnSubmit {
			values[name] = Self.clearedValue
			cleared[name] = Self.clearedValue
		}
		generation += 1
		return cleared
	}

	/// the native form reset: the same cleared fields, without recording a
	/// submit.
	@discardableResult
	public mutating func reset() -> [String: String] {
		var cleared: [String: String] = [:]
		for name in clearOnSubmit {
			values[name] = Self.clearedValue
			cleared[name] = Self.clearedValue
		}
		generation += 1
		return cleared
	}

	/// the rendered id of a field's control: a marked field renders under the
	/// generation's identity so the clean morph cannot restore the submitted
	/// text into a focused control; every other field keeps its id.
	public func renderedID(_ base: String, field name: String) -> String {
		clears(name) ? "\(base)-\(generation)" : base
	}

	/// whether the cleared control for `name` carries ``refocusMarker``: a marked
	/// field on a cleared render — only after at least one submit or reset, so a
	/// first render never steals focus.
	public func refocuses(_ name: String) -> Bool {
		generation > 0 && clears(name)
	}
}

// MARK: - inline edit

/// the inline-edit phase the server holds.
public enum InlineEditPhase: String, Sendable, Hashable {
	/// the value display; no editing form rendered.
	case idle
	/// the editing form is rendered and the input carries focus.
	case editing
	/// the commit landed; the display shows the saved value.
	case saved
}

/// the server side of the inline-edit cycle: a click on the value display asks
/// the server to edit, the save form's submit commits the draft, and a cancel
/// returns to idle.
///
/// the editing root renders ``editingMarker`` from the server (there is no
/// client `data-editing` toggle any more), the editing input renders
/// ``draft`` under the stable identity ``inputID(root:)``, and it carries
/// ``inputFocusMarker`` while editing so the idle → editing patch lands focus
/// in it.
public struct InlineEditBehaviour: Sendable, Hashable {
	/// the committed value.
	public var value: String
	/// the current phase.
	public var phase: InlineEditPhase
	/// whether the last commit was rejected (an empty value).
	public var error: Bool

	/// an edit cycle for `value`, starting in `phase` (default `.idle`).
	public init(value: String, phase: InlineEditPhase = .idle, error: Bool = false) {
		self.value = value
		self.phase = phase
		self.error = error
	}

	/// the `data-editing` marker the root renders while editing: a server
	/// value, `nil` while idle or saved.
	public static let editingMarkerName = "data-editing"

	/// the core focus marker the editing input carries so the idle → editing
	/// patch lands focus in it.
	public static let inputFocusMarker = FocusOnAppearAttribute.name

	/// a click on the value display: idle or saved enters editing; editing is a
	/// no-op.
	@discardableResult
	public mutating func beginEdit() -> InlineEditPhase {
		if phase != .editing {
			phase = .editing
			error = false
		}
		return phase
	}

	/// the commit: a whitespace-only draft is rejected (`error`, stays
	/// editing); any other draft is trimmed, recorded, and the phase becomes
	/// `.saved`.
	@discardableResult
	public mutating func commit(_ text: String) -> InlineEditPhase {
		let trimmed = InlineEditBehaviour.trimmed(text)
		if trimmed.isEmpty {
			error = true
			phase = .editing
			return phase
		}
		value = trimmed
		error = false
		phase = .saved
		return phase
	}

	/// the cancel: drops the draft and returns to idle.
	@discardableResult
	public mutating func cancel() -> InlineEditPhase {
		error = false
		phase = .idle
		return phase
	}

	/// the `data-editing` marker the root renders while editing.
	public var editingMarker: String? {
		phase == .editing ? Self.editingMarkerName : nil
	}

	/// the value the editing input renders.
	public var draft: String { value }

	/// the stable identity the editing input renders under: `<root>-input`.
	public static func inputID(root: String) -> String { root + "-input" }

	/// whether the editing input carries ``inputFocusMarker``.
	public var focusesInput: Bool { phase == .editing }

	/// surrounding whitespace removed, without Foundation.
	static func trimmed(_ text: String) -> String {
		var start = text.unicodeScalars.startIndex
		var end = text.unicodeScalars.endIndex
		while start < end, isSpace(text.unicodeScalars[start]) { start = text.unicodeScalars.index(after: start) }
		while end > start {
			let before = text.unicodeScalars.index(before: end)
			guard isSpace(text.unicodeScalars[before]) else { break }
			end = before
		}
		return String(text.unicodeScalars[start..<end])
	}

	static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
		scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
	}
}

// MARK: - autogrow

/// the server side of autogrow: the native css hook grows the field where the
/// browser supports `field-sizing`, and the `rows` fallback is computed from
/// the value's line count for a browser that does not.
///
/// named `AutogrowContract` so it does not collide with `WebUIWire.Autogrow`
/// (the retired behaviour type) for a consumer that imports both modules.
public enum AutogrowContract {
	/// the css hook the sheet keys on (`textarea[data-autogrow]`).
	public static let cssHook = "data-autogrow"
	/// the css property the sheet declares on the hook.
	public static let cssProperty = "field-sizing"
	/// the css value the sheet declares.
	public static let cssValue = "content"

	/// the line count of `text`: the newline-separated runs, at least one.
	public static func lineCount(_ text: String) -> Int {
		var lines = 1
		for scalar in text.unicodeScalars where scalar == "\n" {
			lines += 1
		}
		return lines
	}

	/// the `rows` fallback: the value's line count clamped to `minimum...maximum`
	/// (no ceiling when `maximum` is nil).
	public static func rows(for text: String, minimum: Int = 1, maximum: Int? = nil) -> Int {
		var count = max(minimum, lineCount(text))
		if let maximum { count = min(count, max(minimum, maximum)) }
		return count
	}
}

// MARK: - drawer toggle

/// the native invoker contract the drawer toggle emits: `commandfor` names the
/// drawer's `<dialog data-dialog>` and `command="show-modal"` opens it modally.
/// the WA-10 bridge falls back to `showModal()` where invoker commands are
/// absent, and leaves a command-managed dialog closed until it is invoked.
public enum DrawerToggleInvoker {
	/// the attribute naming the dialog the toggle addresses.
	public static let commandAttribute = "commandfor"
	/// the attribute naming the invoker's action.
	public static let commandName = "command"
	/// the open action: the browser calls `showModal()` on the named dialog.
	public static let openCommand = "show-modal"
	/// the close action, for a toggle that closes a non-modal dialog.
	public static let closeCommand = "close"

	/// the attribute pairs a toggle for `drawerID` emits, in emit order.
	///
	/// the pairs are raw `(name, value)` strings — the `commandfor`/`command`
	/// invoker attributes have no typed `NativePrimitiveAttributes` case — so a
	/// caller maps them into an attribute bag with `.custom(name:value:)` (the
	/// same spelling `DrawerToggleButton` uses).
	public static func attributes(drawerID: String) -> [(name: String, value: String)] {
		[(commandAttribute, drawerID), (commandName, openCommand)]
	}
}

/// the server's drawer open state.
///
/// a server-open drawer renders the `open` marker and the WA-10 bridge promotes
/// it with `showModal()`; a server-closed drawer renders no marker, and a
/// command-managed dialog is opened natively by its toggle.
public struct DrawerBehaviour: Sendable, Hashable {
	/// the server's drawer open state.
	public var isOpen: Bool

	/// a drawer state, closed by default.
	public init(isOpen: Bool = false) {
		self.isOpen = isOpen
	}

	/// open the drawer; answers the new state.
	@discardableResult
	public mutating func open() -> Bool {
		isOpen = true
		return isOpen
	}

	/// close the drawer; answers the new state.
	@discardableResult
	public mutating func close() -> Bool {
		isOpen = false
		return isOpen
	}

	/// flip the drawer's open state; answers the new state.
	@discardableResult
	public mutating func toggle() -> Bool {
		isOpen.toggle()
		return isOpen
	}

	/// the `open` marker a server-open dialog renders; the bridge promotes it
	/// with `showModal()`.
	public var openMarker: String? { isOpen ? "open" : nil }
}

// MARK: - submit-on-enter consumption

/// the server's submit-gesture gate: the `data-submit-on-enter` hook stays in
/// the core kernel, and the submit frame it fires for an Enter that another
/// control already handled (the token-form selection) is swallowed once here.
public struct SubmitGate: Sendable, Hashable {
	/// whether the next submit frame is the consumed one.
	public var swallowNextSubmit: Bool

	/// a submit gate; `swallowNextSubmit` defaults to false.
	public init(swallowNextSubmit: Bool = false) {
		self.swallowNextSubmit = swallowNextSubmit
	}

	/// a key that consumed the submit gesture: the next submit frame is dropped.
	public mutating func consume() {
		swallowNextSubmit = true
	}

	/// the submit frame: `true` when this submit is the consumed one (and the
	/// gate clears); the caller counts the submit only when this is `false`.
	@discardableResult
	public mutating func submit() -> Bool {
		let swallowed = swallowNextSubmit
		swallowNextSubmit = false
		return swallowed
	}

	/// a fresh input event clears a pending swallow (the reader typed again).
	public mutating func input() {
		swallowNextSubmit = false
	}
}
