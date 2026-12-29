// the behavior primitives — the attribute register's rows.
//
// one row is one type: a `Behavior` that is its own `AttributeRepresentable`,
// so the value the view author holds is the value that serializes. the name
// stays a static constant rather than a string a call site can misspell, and
// the one-type row is what lets `BehaviourVocabularyTests` compare the engine's
// attribute set with `Documentation/BEHAVIOUR.md` in both directions.
//
// the value semantics are the register's, verbatim: a mode enum serializes its
// raw value, a numeric pair serializes as `min,max`, and a presence behavior
// carries no payload and serializes the empty value — which `AttributeRepresentable`
// spells as the bare attribute, because `data-dismiss=""` and `data-dismiss` are
// one consequence with one canonical spelling.

// MARK: - 1. scroll follow

/// how a scrolling region follows new content.
///
/// `bottom` sticks while the reader is at the bottom and releases on upward
/// movement; `off` states that a region must not follow at all, which is
/// different from saying nothing (the engine's default is per-region policy).

/// how a scrolling region follows new content: stick while the reader is at the bottom, or never.
public enum ScrollFollowMode: String, Sendable {
	/// stick while at the bottom, release on upward movement.
	case bottom
	/// no scroll-follow behavior.
	case off
}

/// keep a scrolling region pinned to the bottom while the reader is there.
///
/// the state that shows the jump control is the engine's — it writes
/// `data-follow-state="away"` when the reader detaches. this behavior only
/// states the policy.
public struct ScrollFollow: Behavior, AttributeRepresentable {
	public static let name = "data-follow"
	public static let clientFeature: ClientFeatures = .core

	/// the follow mode.
	public let mode: ScrollFollowMode

	/// - parameter mode: the follow mode; `bottom` unless the page opts out.
	public init(mode: ScrollFollowMode = .bottom) {
		self.mode = mode
	}

	public var value: String { mode.rawValue }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(mode.rawValue, into: &buffer)
	}
}

// MARK: - 2. per-key scroll

/// a key whose scroll offset survives a patch.
///
/// the engine remembers a region's offset by this key rather than by DOM
/// position, so a re-render that reorders siblings keeps the reader's place.
///
/// serializes as `data-scroll-key`.
public struct ScrollKey: Behavior, AttributeRepresentable {
	public static let name = "data-scroll-key"
	public static let clientFeature: ClientFeatures = .core

	/// the key the offset is remembered under.
	public let key: String

	public init(key: String) {
		self.key = key
	}

	/// remember the offset under a typed storage key.
	///
	/// the client reads the minted `sk-<8 base36>` spelling, so the seed a
	/// `StorageKey` conformance declares never reaches the wire.
	public init(key: some StorageKey) {
		self.init(key: key.storageName)
	}

	public var value: String { key }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(key, into: &buffer)
	}
}

// MARK: - 3. scroll to

/// scroll an element into view, with the 1.4 s flash contract.
///
/// the id names the element to scroll to; the flash is the engine's way of
/// saying which element moved, so a link that jumps across a long page does not
/// leave the reader guessing. an empty id is the document top — the back-to-top
/// affordance's own promise — and flashes nothing, because no element moved.
///
/// serializes as `data-scroll-to`.
public struct ScrollTo: Behavior, AttributeRepresentable {
	public static let name = "data-scroll-to"
	public static let clientFeature: ClientFeatures = .core

	/// the element id to scroll to.
	public let id: String

	public init(id: String) {
		self.id = id
	}

	/// scroll a dom target's rendered id into view.
	public init(id: some DOMTarget) {
		self.init(id: id.idToken)
	}

	/// scroll a declaration-site element id into view.
	public init(id: ElementID) {
		self.init(id: id.domID)
	}

	public var value: String { id }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(id, into: &buffer)
	}
}

// MARK: - 4. draft identity

/// the draft key a control's unsubmitted value was remembered under.
///
/// **retired (WA-13):** the draft store and the `webui-draft:` sessionStorage
/// key are deleted; the shipped kernel reads neither `data-draft-id` nor
/// `data-draft-value`. the symbol and its attribute stay for source
/// compatibility and still serialize (the vocabulary is frozen), so the emitted
/// attribute is inert in the shipped bytes. the clean morph owns form-state
/// preservation across a patch (focused keeps / dirty+server-changed adopts /
/// dirty+server-same keeps / clean adopts); `.noRestore()` is the opt-out.
public struct DraftIdentity: Behavior, AttributeRepresentable {
	public static let name = "data-draft-id"
	public static let clientFeature: ClientFeatures = .core

	/// the draft key.
	public let key: String

	public init(key: String) {
		self.key = key
	}

	/// remember the draft under a typed storage key's minted spelling.
	public init(key: some StorageKey) {
		self.init(key: key.storageName)
	}

	public var value: String { key }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(key, into: &buffer)
	}
}

/// `data-draft-value` — the server-rendered text a draft starts from.
///
/// **retired (WA-13):** the draft store and its binder are deleted; the shipped
/// kernel never reads this attribute. the symbol and its attribute stay for
/// source compatibility and still serialize (the vocabulary is frozen), so the
/// attribute is inert in the shipped bytes. the clean morph adopts a changed
/// server value for an unfocused control and keeps a focused control's typing.
public struct DraftSeed: Behavior, AttributeRepresentable {
	public static let name = "data-draft-value"
	public static let clientFeature: ClientFeatures = .core

	/// the server-rendered draft text.
	public let text: String

	public init(text: String) {
		self.text = text
	}

	public var value: String { text }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(text, into: &buffer)
	}
}

// MARK: - 5. focus return

/// return focus to an id after the next patch.
///
/// an empty id means the element itself: the control that opened a layer gets
/// focus back when the layer closes, and a page that re-renders a form does not
/// strand the caret at the top of the document.
///
/// serializes as `data-focus-return`.
public struct FocusReturn: Behavior, AttributeRepresentable {
	public static let name = "data-focus-return"
	public static let clientFeature: ClientFeatures = .core

	/// the id to focus after a patch; empty is the element itself.
	public let id: String

	public init(id: String = "") {
		self.id = id
	}

	/// return focus to a dom target's rendered id.
	public init(id: some DOMTarget) {
		self.init(id: id.idToken)
	}

	/// return focus to a declaration-site element id.
	public init(id: ElementID) {
		self.init(id: id.domID)
	}

	public var value: String { id }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(id, into: &buffer)
	}
}

// MARK: - 5b. focus into

/// focus an id inside a region that a patch has just inserted or replaced.
///
/// the region is the value's scope, not the document: the target is
/// `getElementById(value)` — empty means the region itself — and the binder
/// only takes focus when the live one is vacant (`body`/null) or sits **outside**
/// this region. that is the whole precedence: a field the reader is already
/// using inside the region is never yanked, while a confirm dialog inserted by a
/// patch takes the caret the reader expects without fighting an outer field.
/// a target with no `tabindex` gets `tabindex="-1"`, the same door
/// `data-skip-to` uses, so naming a `div` is not a dead promise. a target that
/// is focusable on its own — `a[href]`, `button`, `input`, `select`, `textarea`,
/// `[tabindex]` — is focused and **stamped with nothing**: it already has a
/// place in the tab order, and `-1` would quietly take it out of one (the
/// compensation this replaces was a consumer-side `tabindex="0"`).
///
/// it runs in the bind pass (boot, and after every patch that inserts or
/// replaces the region), and the engine's `data-focus-return` restore runs
/// **after** the bind pass — a focus-return declaration therefore wins over
/// this one when both would fire on the same patch.
///
/// serializes as `data-focus-into`.
public struct FocusInto: Behavior, AttributeRepresentable {
	public static let name = "data-focus-into"
	public static let clientFeature: ClientFeatures = .a11yExt

	/// the id to focus; empty is the region itself.
	public let id: String

	public init(id: String = "") {
		self.id = id
	}

	/// focus a dom target's rendered id inside the region.
	public init(id: some DOMTarget) {
		self.init(id: id.idToken)
	}

	/// focus a declaration-site element id inside the region.
	public init(id: ElementID) {
		self.init(id: id.domID)
	}

	public var value: String { id }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(id, into: &buffer)
	}
}

// MARK: - 5c. focus on appear

/// focus an element when it appears, with the caret at the end.
///
/// the "appear" is the bind pass: on boot when the element is already rendered,
/// and after a patch that inserts or replaces it — a new-chat composer, or a
/// form fragment carrying the marker. the guard is stricter than ``FocusInto``'s
/// and deliberately narrower: it takes focus only when **nothing** holds it
/// (`body`/null), so a reader mid-field is never interrupted by a re-render.
/// `preventScroll` keeps a boot-time bind from moving the document.
///
/// precedence: ``FocusInto`` wins when both sit on the same element (its id is
/// the more specific statement), and the engine's `data-focus-return` restore
/// runs after the bind pass, so it wins over this one too.
///
/// serializes as `data-focus-on-appear`.
public struct FocusOnAppear: Behavior, AttributeRepresentable {
	public static let name = "data-focus-on-appear"
	public static let clientFeature: ClientFeatures = .core

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 6. dismiss stack

/// mark a layer as dismissible, with the layer name the engine orders on.
///
/// the engine owns the ordering: Escape closes the topmost layer first, an
/// outside click closes the layers above the click. an empty layer name is the
/// plain marker — the same consequence, spelled bare.
///
/// serializes as `data-dismiss`.
public struct DismissStack: Behavior, AttributeRepresentable {
	public static let name = "data-dismiss"
	public static let clientFeature: ClientFeatures = .core

	/// the layer name the engine orders by; empty is the plain marker.
	public let layer: String

	public init(layer: String = "") {
		self.layer = layer
	}

	public var value: String { layer }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(layer, into: &buffer)
	}
}

/// the id of the drawer a control opens and closes.
///
/// one behavior, one attribute: the value is the drawer root's id, never a
/// selector. the engine flips `data-open` on `#<id>` with no round-trip, moves
/// focus into the panel on open and back to the toggle on close. the drawer's
/// own scrim and close control carry it too, so a built-in drawer needs no
/// host wiring; at 861px and wider the drawer keeps its static rail form.
///
/// serializes as `data-drawer-toggle`.
public struct DrawerToggle: Behavior, AttributeRepresentable {
	public static let name = "data-drawer-toggle"
	public static let clientFeature: ClientFeatures = .forms

	/// the id of the drawer root this control flips.
	public let drawerID: String

	public init(drawerID: String) {
		self.drawerID = drawerID
	}

	/// flip the drawer rooted at a dom target's rendered id.
	public init(drawerID: some DOMTarget) {
		self.init(drawerID: drawerID.idToken)
	}

	/// flip the drawer rooted at a declaration-site element id.
	public init(drawerID: ElementID) {
		self.init(drawerID: drawerID.domID)
	}

	public var value: String { drawerID }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(drawerID, into: &buffer)
	}
}

// MARK: - 7. reorder

/// let the engine write a new order into a hidden input.
///
/// the engine dispatches `change` on the input after it writes, so the order
/// travels the same wire a typed form control does — no second transport.
///
/// serializes as `data-reorder`.
public struct Reorder: Behavior, AttributeRepresentable {
	public static let name = "data-reorder"
	public static let clientFeature: ClientFeatures = .core

	/// the hidden input id the new order is written into.
	public let inputID: String

	public init(inputID: String) {
		self.inputID = inputID
	}

	/// write the new order into a typed dom target's element.
	public init(target: some DOMTarget) {
		self.init(inputID: target.idToken)
	}

	/// write the new order into a declaration-site element id.
	public init(target: ElementID) {
		self.init(inputID: target.domID)
	}

	public var value: String { inputID }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(inputID, into: &buffer)
	}
}

// MARK: - 8. clipboard

/// copy text to the clipboard on activation.
///
/// an empty text means the element's own text, which is the common case: a code
/// block or an address that is copied verbatim rather than re-spelled in two
/// places and left to drift.
///
/// serializes as `data-copy`.
public struct Clipboard: Behavior, AttributeRepresentable {
	public static let name = "data-copy"
	public static let clientFeature: ClientFeatures = .dnd

	/// the text to copy; empty is the element's own text.
	public let text: String

	public init(text: String = "") {
		self.text = text
	}

	public var value: String { text }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(text, into: &buffer)
	}
}

/// a richer representation of the copied value, offered alongside `text/plain`.
///
/// the wire value is `<mime>|<payload>` — `text/html|<b>hi</b>`,
/// `text/markdown|# hi`. the engine writes a `ClipboardItem` carrying
/// `text/plain` plus this type when the browser has `ClipboardItem`, and falls
/// back to `writeText` when it does not. a value whose prefix is not a
/// `text/*` mime is a `text/html` payload verbatim, so a caller that only has
/// html never has to spell the prefix.
///
/// serializes as `data-copy-rich`.
public struct ClipboardRich: Behavior, AttributeRepresentable {
	public static let name = "data-copy-rich"
	public static let clientFeature: ClientFeatures = .dnd

	/// the mime type of `payload`.
	public let mime: String
	/// the richer representation.
	public let payload: String

	public init(payload: String, mime: String = "text/html") {
		self.mime = mime
		self.payload = payload
	}

	public var value: String {
		let type = mime.hasPrefix("text/") ? mime : "text/html"
		return "\(type)|\(payload)"
	}

	public func writeAttribute(into buffer: inout [UInt8]) {
		// the value is `<mime>|<payload>`; `|` is not an escapable byte, so
		// escaping each half and writing the separator is the same text.
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes((mime.hasPrefix("text/") ? mime : "text/html").utf8, into: &buffer)
		buffer.append(UInt8(ascii: "|"))
		writeEscapedAttributeBytes(payload.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - 9. table enhancement

/// which table enhancements a table opts into.
///
/// one attribute carries the pair because a table that sorts and filters is one
/// consequence, not two: the engine builds both affordances from one dispatch
/// row.
public enum TableEnhanceMode: String, Sendable {
	case sort
	case filter
	/// both at once; serializes `sort filter`.
	case sortAndFilter = "sort filter"
}

/// let the engine add sorting and filtering affordances to a table.
///
/// serializes as `data-table-enhance`.
public struct TableEnhance: Behavior, AttributeRepresentable {
	public static let name = "data-table-enhance"
	public static let clientFeature: ClientFeatures = .table

	/// the enhancements to apply.
	public let mode: TableEnhanceMode

	public init(mode: TableEnhanceMode = .sort) {
		self.mode = mode
	}

	public var value: String { mode.rawValue }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(mode.rawValue, into: &buffer)
	}
}

// MARK: - 10. skip target

/// the id a skip link moves focus to.
///
/// a skip link is an `<a href="#main">` that exists so a keyboard reader does
/// not tab through the whole chrome; the engine moves real focus, which is what
/// makes the target reachable afterwards. a target that is focusable on its own
/// (`a[href]`, `button`, `input`, `select`, `textarea`, `[tabindex]`) keeps its
/// own tab order: the stamp is only for a target that has none of that — a
/// `div` or a `main` — where `tabindex="-1"` is what makes the move land
/// without adding a tab stop.
///
/// serializes as `data-skip-to`.
public struct SkipTarget: Behavior, AttributeRepresentable {
	public static let name = "data-skip-to"
	public static let clientFeature: ClientFeatures = .a11yExt

	/// the id focus moves to.
	public let id: String

	public init(id: String) {
		self.id = id
	}

	/// move focus to a dom target's rendered id.
	public init(id: some DOMTarget) {
		self.init(id: id.idToken)
	}

	/// move focus to a declaration-site element id.
	public init(id: ElementID) {
		self.init(id: id.domID)
	}

	public var value: String { id }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(id, into: &buffer)
	}
}

// MARK: - 11. ticking label

/// a label that paints a relative time, then keeps ticking.
///
/// the epoch is milliseconds since 1970, the unit the browser already speaks —
/// a seconds-since value would need a second convention on the wire.
///
/// serializes as `data-reltime`.
public struct TickingLabel: Behavior, AttributeRepresentable {
	public static let name = "data-reltime"
	public static let clientFeature: ClientFeatures = .a11yExt

	/// the timestamp, in milliseconds since the unix epoch.
	public let epochMilliseconds: UInt64

	public init(epochMilliseconds: UInt64) {
		self.epochMilliseconds = epochMilliseconds
	}

	public var value: String { String(epochMilliseconds) }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeDecimal(epochMilliseconds, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - 12. elapsed clock

/// a clock that counts up from a start instant.
///
/// the engine writes `data-elapsed` once it mounts the clock; this behavior
/// states only the start, so the page never carries a hand-computed duration
/// that goes stale between renders.
///
/// serializes as `data-started`.
public struct ElapsedClock: Behavior, AttributeRepresentable {
	public static let name = "data-started"
	public static let clientFeature: ClientFeatures = .a11yExt

	/// the start instant, in milliseconds since the unix epoch.
	public let startedMilliseconds: UInt64

	public init(startedMilliseconds: UInt64) {
		self.startedMilliseconds = startedMilliseconds
	}

	public var value: String { String(startedMilliseconds) }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeDecimal(startedMilliseconds, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - 13. disclosure

/// keep a `<details>` element's open state across a patch.
///
/// explicit, not magic: a `<details>` without this attribute is not preserved.
/// native disclosure already knows how to open and close; the patch is what
/// would otherwise discard the reader's choice.
///
/// serializes as `data-preserve-open`.
public struct Disclosure: Behavior, AttributeRepresentable {
	public static let name = "data-preserve-open"
	public static let clientFeature: ClientFeatures = .core

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 14. inline edit

/// enter edit mode locally, with no round-trip.
///
/// the edit itself is local; saving is a native form submit or a typed event,
/// so the server still sees one write per save rather than one per keystroke.
///
/// serializes as `data-inline-edit`.
public struct InlineEdit: Behavior, AttributeRepresentable {
	public static let name = "data-inline-edit"
	public static let clientFeature: ClientFeatures = .forms

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 15. roving tabindex

/// one tab stop for a group, with arrow keys moving it.
///
/// a list of forty rows is forty tab stops without this; the roving owner keeps
/// exactly one, which is the difference between a navigable list and a trap.
///
/// serializes as `data-roving`.
public struct Roving: Behavior, AttributeRepresentable {
	public static let name = "data-roving"
	public static let clientFeature: ClientFeatures = .a11yExt

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 16. scrollspy

/// highlight the nav entry for the section in view.
///
/// the attribute marks the container whose sections are watched; the nav it
/// drives is found by the section ids it already carries, not by a selector the
/// page has to keep in sync.
///
/// serializes as `data-scrollspy`.
public struct Scrollspy: Behavior, AttributeRepresentable {
	public static let name = "data-scrollspy"
	public static let clientFeature: ClientFeatures = .a11yExt

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 17. theme choice

/// the three modes a theme picker offers.
///
/// `system` follows the OS and is the default: a page that states a mode
/// explicitly overrides the reader's own preference, so it should say so on
/// purpose.
public enum ThemeChoiceMode: String, Sendable {
	case light
	case dark
	case system
}

/// a theme picker's mode, reconciled by the engine.
///
/// the engine applies the choice and reconciles `aria-pressed` on the picker,
/// so the pressed state cannot disagree with the theme the page is rooted at.
///
/// serializes as `data-theme-choice`.
public struct ThemeChoice: Behavior, AttributeRepresentable {
	public static let name = "data-theme-choice"
	public static let clientFeature: ClientFeatures = .core

	/// the chosen mode.
	public let mode: ThemeChoiceMode

	public init(mode: ThemeChoiceMode = .system) {
		self.mode = mode
	}

	public var value: String { mode.rawValue }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(mode.rawValue, into: &buffer)
	}
}

// MARK: - 18. autogrow

/// a textarea that grows with its content.
///
/// the rows a textarea renders with are a guess; the content is the answer, and
/// only the client has it after the reader types.
///
/// serializes as `data-autogrow`.
public struct Autogrow: Behavior, AttributeRepresentable {
	public static let name = "data-autogrow"
	public static let clientFeature: ClientFeatures = .forms

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 19. submit on enter

/// the key gesture that submits from a control carrying ``SubmitOnEnter``.
public enum SubmitOnEnterMode: String, Sendable {
	/// the bare attribute: `Enter` submits a single-line control and a
	/// `textarea` stays exempt — the rule every existing page already has.
	case legacy
	/// `Enter` submits; `Shift+Enter` inserts a newline.
	case plain
	/// `Meta`/`Ctrl`+`Enter` submits; plain `Enter` inserts a newline.
	case meta
}

/// enter submits the form.
///
/// a single-line composer has no other submit gesture a reader reaches for; the
/// behavior says the control accepts it rather than leaving the client to guess
/// by element type. this is the one behavior whose value and presence do
/// different jobs: the bare attribute keeps the legacy rule, and a textarea
/// opts in to a submit gesture by value (``SubmitOnEnterMode/plain`` or
/// ``SubmitOnEnterMode/meta``), never by presence.
///
/// serializes as `data-submit-on-enter`.
public struct SubmitOnEnter: Behavior, AttributeRepresentable {
	public static let name = "data-submit-on-enter"
	public static let clientFeature: ClientFeatures = .core

	/// the submit gesture the control declares.
	public let mode: SubmitOnEnterMode

	public init() {
		self.mode = .legacy
	}

	public init(mode: SubmitOnEnterMode) {
		self.mode = mode
	}

	/// empty for ``SubmitOnEnterMode/legacy`` so the attribute stays bare.
	public var value: String {
		mode == .legacy ? "" : mode.rawValue
	}

	public func writeAttribute(into buffer: inout [UInt8]) {
		// `.legacy` is the bare attribute: presence is the rule, so the mode's
		// own spelling never reaches the wire.
		guard mode != .legacy else {
			writeAttributeName(into: &buffer)
			return
		}
		writeAttributeNameAndValue(mode.rawValue, into: &buffer)
	}
}

// MARK: - 20. clear on submit

/// clear the control on a successful submit.
///
/// successful is the whole contract: a failed submit keeps the text the reader
/// typed, which is the one thing they cannot retype from memory.
///
/// serializes as `data-clear-on-submit`.
public struct ClearOnSubmit: Behavior, AttributeRepresentable {
	public static let name = "data-clear-on-submit"
	public static let clientFeature: ClientFeatures = .forms

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 20b. no restore

/// opt a control out of fragment value/checked/caret restoration.
///
/// a patch replaces markup, and the engine's restore pass puts the reader's
/// value, checked state, and caret back onto a control it re-rendered. this
/// marker is the control saying its state belongs to the server round-trip
/// instead — a form-primitive presence flag, not a register row: the engine
/// reads `data-no-restore` directly when it decides whether to restore, so
/// there is no dispatch entry for it to join.
public struct NoRestore: Behavior, AttributeRepresentable {
	public static let name = "data-no-restore"
	public static let clientFeature: ClientFeatures = .core

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 21. number clamp

/// the accepted numeric range for a number control.
///
/// `min`/`max` are `Int` and serialize as `min,max`; a caller that passes an
/// inverted range gets it serialized as given, because a behavior is a value
/// and a render path must not trap to report a caller error.
///
/// serializes as `data-clamp`.
public struct NumberClamp: Behavior, AttributeRepresentable {
	public static let name = "data-clamp"
	public static let clientFeature: ClientFeatures = .selection

	/// the lowest accepted value.
	public let min: Int
	/// the highest accepted value.
	public let max: Int

	public init(min: Int, max: Int) {
		self.min = min
		self.max = max
	}

	public var value: String { "\(min),\(max)" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeDecimal(min, into: &buffer)
		buffer.append(UInt8(ascii: ","))
		writeDecimal(max, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - 22. filter list

/// filter a rendered list by what the reader types into a field.
///
/// the region owns the items the query hides, not necessarily the field the
/// query arrives in. `source` names that field when it lives outside the
/// region — a selector or a bare id (a composer textarea a palette filters and
/// writes back into is the motivating case). the default is empty, which means
/// the region's own `input`; that is also the spelling the bare attribute takes,
/// so every existing region renders byte-identically.
///
/// a list is filtered by the text its items already render, so a server render
/// needs no second copy of the labels on the wire. a region that names a source
/// which does not resolve is inert, exactly like a region with no input.
///
/// `token` is the prefix-gated form a composer's slash menu needs: the query is
/// the last whitespace-delimited token **before the field's caret** with
/// `token` stripped, the panel carries `data-open` only while that token starts
/// with `token`, and ``FilterInsert`` replaces that whole token — prefix
/// included — with the template's output, so a menu never leaves a fragment of
/// its own command behind. an empty/whitespace token, or one without the
/// prefix, closes the panel and leaves every item visible. an empty `token` is
/// the whole-field form, byte-identical to 2.17.0; a gated region with no
/// `.combo__panel` still filters and writes back, it simply has no open state
/// to state.
///
/// the two parts travel in one attribute value — `token|source` — because a
/// behavior maps to exactly one attribute. a value with no `|` is the
/// whole-field form (a source, or empty for the region's own `input`); a value
/// with one splits at the **first** `|`, so a source selector that itself
/// contains `|` (a namespace selector) cannot be expressed in the gated form.
///
/// **the keyboard half (3.1.1).** the gated form is a menu, so it is driven
/// from the field: while the panel is `data-open` and a row is highlighted,
/// `Enter` inside the source field selects the highlighted row and the event
/// never reaches the form — a composer that submits on `Enter` inserts the
/// command instead of sending the half-typed one. `ArrowDown`/`ArrowUp` move the
/// highlight among the **visible** rows only. the highlight is engine state and
/// is spelled the way every other piece of engine state is: `data-highlight` on
/// the one lit item (`aria-activedescendant` on the field names it, so a screen
/// reader follows the same row) and nothing on the rest. it is established on
/// the first visible row whenever the panel opens or the query changes,
/// cleared when the panel closes or a row is selected, and it is **not**
/// written for the whole-field form — that form is a filter, not a menu.
/// selecting a row by click or by `Enter` on a focused row is unchanged.
///
/// serializes as `data-filter-list`.
public struct FilterList: Behavior, AttributeRepresentable {
	public static let name = "data-filter-list"
	public static let clientFeature: ClientFeatures = .filter

	/// the field that carries the query: a selector, a bare id, or empty for
	/// the region's own `input`.
	public let source: String
	/// the token prefix that gates the query, or empty for the whole-field form.
	public let token: String

	/// the contained form: the region's own `input` carries the query.
	public init() {
		self.source = ""
		self.token = ""
	}

	/// the external form: `source` names the field (a selector, or a bare id).
	public init(source: String) {
		self.source = source
		self.token = ""
	}

	/// the prefix-gated form: `token` gates the last caret token, and `source`
	/// still names the field (empty is the region's own `input`).
	public init(source: String = "", token: String) {
		self.source = source
		self.token = token
	}

	/// the source alone when no prefix is set — the 2.17.0 spelling, unchanged —
	/// or `token|source` for the gated form.
	public var value: String {
		guard !token.isEmpty else { return source }
		return token + "|" + source
	}

	public func writeAttribute(into buffer: inout [UInt8]) {
		// an empty token is the whole-field form: the source alone, bare when it
		// is empty too — the 2.17.0 spelling.
		guard !token.isEmpty else {
			writeAttributeNameAndValue(source, into: &buffer)
			return
		}
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(token.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "|"))
		writeEscapedAttributeBytes(source.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

/// `data-filter-insert` — the id of the field a selected item is written into.
///
/// one behavior, one attribute (the register's law): `FilterInsert` names the
/// destination, ``FilterTemplate`` carries the text, and ``FilterClear`` decides
/// whether the typed query is stripped first. the three are read together inside
/// the filter binder, and the pairing is load-bearing — an insert with no
/// template is inert, and a template with no insert is inert.
public struct FilterInsert: Behavior, AttributeRepresentable {
	public static let name = "data-filter-insert"
	public static let clientFeature: ClientFeatures = .filter

	/// the id of the field the selection is written into.
	public let target: String

	public init(target: String) {
		self.target = target
	}

	public var value: String { target }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(target, into: &buffer)
	}
}

/// `data-filter-template` — the text a selected item is written as.
///
/// `{value}` stands for the item's trimmed text; every occurrence is replaced.
/// a template with no ``FilterInsert`` is inert, because the destination is the
/// insert's to name.
public struct FilterTemplate: Behavior, AttributeRepresentable {
	public static let name = "data-filter-template"
	public static let clientFeature: ClientFeatures = .filter

	/// the text, with `{value}` standing for the item's label.
	public let text: String

	public init(text: String) {
		self.text = text
	}

	public var value: String { text }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(text, into: &buffer)
	}
}

/// `data-filter-clear` — strip the typed query before the selection is written.
///
/// presence only: the engine removes the run of non-whitespace immediately
/// before the destination's caret (the token the reader was typing) and then
/// inserts the resolved template there. absent, the template is inserted with
/// the query left in place.
public struct FilterClear: Behavior, AttributeRepresentable {
	public static let name = "data-filter-clear"
	public static let clientFeature: ClientFeatures = .filter

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

// MARK: - 23. upload destination

/// where an upload lands, as the route named it.
///
/// a value, not a string convention inside the engine: ``WebUIDropZone``
/// serializes the destination to `data-upload-into` and the engine composes
/// the file path from it (`<directory>/<name>`) before sending
/// `X-Upload-Path`, so the transport never parses a destination out of a url
/// or a class name. what the directory means is the route's business — the
/// framework owns the wire and the tray, never the storage (plan §22.3,
/// risk 4).
public enum UploadDestination: AttributeRepresentable, Sendable, Equatable, Hashable {
	/// the host's attachment store.
	case attachments
	/// one directory inside that store, as a relative path.
	///
	/// the value is a **relative directory**, never a scheme: `.folder(path:
	/// "docs")` serializes as `docs`, not `folder:docs`. the case distinction
	/// is Swift-side intent only — the wire carries a relative directory and
	/// the route decides where it lands.
	case folder(path: String)

	public static let name = "data-upload-into"
	public static let clientFeature: ClientFeatures = .upload

	/// the value, normalized: split on `/`, drop empty, `.` and `..` segments,
	/// rejoin with `/`.
	///
	/// the value is a behavior, so it never traps and never resolves: `..`
	/// segments are **dropped**, not applied — `a/../b` is `a/b`, and `../etc`
	/// is `etc`. `..` alone (or an empty path) is the empty value, which the
	/// engine reads as "no directory" and composes the bare filename.
	public var value: String {
		switch self {
			case .attachments: return "attachments"
			case .folder(let path):
				return path
					.split(separator: "/", omittingEmptySubsequences: true)
					.map(String.init)
					.filter { $0 != "." && $0 != ".." }
					.joined(separator: "/")
		}
	}

	public func writeAttribute(into buffer: inout [UInt8]) {
		// the normalization rule lives in `value`; re-spelling it here would be a
		// second copy of the rule, so this door escapes the value it returns.
		writeAttributeNameAndValue(value, into: &buffer)
	}
}

/// a filename template for an upload, as the route named it.
///
/// `data-upload-name-template` is read by the engine's upload binder, not by an
/// entry of its own in the dispatch table: it parameterizes the one transport
/// `data-upload-into` already owns. tokens are resolved before the path is
/// composed, so two uploads through one zone cannot collide:
///
/// - `{name}` — the file's name with the final extension stripped;
/// - `{ext}` — the final extension without the dot (empty when there is none);
/// - `{ts}` — `Date.now()`, in milliseconds;
/// - `{seq}` — a per-page counter starting at 1, incremented once per upload
///   whose template names it;
///
/// an unknown token stays literal, and a template that resolves to an empty
/// string falls back to the file's original name.
public struct UploadNameTemplate: AttributeRepresentable, Sendable, Equatable, Hashable {
	public static let name = "data-upload-name-template"
	public static let clientFeature: ClientFeatures = .upload

	/// the template text, e.g. `{name}-{seq}.{ext}`.
	public let template: String

	public init(template: String) { self.template = template }

	public var value: String { template }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(template, into: &buffer)
	}
}

// MARK: - 24. reading keys

/// a scrolling region a reader can drive from the keyboard.
///
/// the element that carries this attribute is the region, not a control inside
/// it: while focus is anywhere inside the region, `ArrowUp`/`PageUp` scroll it
/// by a line/a page, `Home`/`End` jump to the top/the bottom, and `Escape`
/// returns to the live tail — but only when no layer is open, because a layer's
/// `Escape` is the reader's first intent. the element needs a `tabindex` (0) to
/// take focus at all; a scroller without one is inert.
///
/// deliberately not a plural of `data-scroll-key`: that attribute names a
/// *memory* (an offset that survives a patch), this one names a *keyboard*
/// consequence. one spelling for two unrelated consequences would make each
/// unreadable at the site that carries only one of them.
///
/// serializes as `data-reading-keys`.
public struct ReadingKeys: Behavior, AttributeRepresentable {
	public static let name = "data-reading-keys"
	public static let clientFeature: ClientFeatures = .core

	public init() {}

	public var value: String { "" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeName(into: &buffer)
	}
}

/// a text-selection quote affordance.
///
/// the element that carries this attribute is the region a reader may quote
/// from: a non-collapsed selection wholly inside it raises a floating pill
/// (the engine's, not the host's), and activating the pill sends the selected
/// text to `component` as `{payload: <text>}`. the value carries both halves
/// because the engine both renders and routes the affordance —
/// `<component-id>|<label>`.
///
/// the label is the pill's visible text and must not contain `|`.
///
/// serializes as `data-selection-quote`.
public struct SelectionQuote: Behavior, AttributeRepresentable {
	public static let name = "data-selection-quote"
	public static let clientFeature: ClientFeatures = .selection

	public let component: ComponentID
	public let label: String

	public init(component: ComponentID, label: String = "Reply with Section") {
		self.component = component
		self.label = label
	}

	public var value: String { "\(component.value)|\(label)" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		// `<component>|<label>`, each half escaped.
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(component.value.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "|"))
		writeEscapedAttributeBytes(label.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

// MARK: - 25. client signal bindings

/// bind an element's text to one client-state path.
///
/// the state store is the client's own: a `state` frame, or any `State.set`
/// the host makes, writes the path and the bound node updates in place —
/// no fragment patch, no re-render. the binding runs once at bind time with
/// the current value, then on every write to exactly that path.
///
/// a path is dotted (`user.name`), read through the store's prototype-denying
/// lookup, so `__proto__`/`constructor`/`prototype` resolve to nothing.
///
/// serializes as `data-bind-text`.
public struct BindText: Behavior, AttributeRepresentable {
	public static let name = "data-bind-text"
	public static let clientFeature: ClientFeatures = .core

	/// the client-state path whose value becomes this element's text.
	public let path: String

	public init(path: String) {
		self.path = path
	}

	public var value: String { path }

	public func writeAttribute(into buffer: inout [UInt8]) {
		writeAttributeNameAndValue(path, into: &buffer)
	}
}

/// bind one attribute to one client-state path.
///
/// the value is `name:path` — the attribute the binder writes and the state
/// path it reads. an empty state value removes the attribute, so an unset
/// path leaves no stale `title=""` behind. several pairs may ride one
/// attribute, comma-separated, because an element can carry only one
/// `data-bind-attr`.
public struct BindAttr: Behavior, AttributeRepresentable {
	public static let name = "data-bind-attr"
	public static let clientFeature: ClientFeatures = .core

	/// the attribute the binder writes.
	///
	/// named `target` rather than `attribute` because the `Behavior` requirement
	/// `attribute()` owns that spelling; the initializer keeps the readable label.
	public let target: String
	/// the client-state path the value comes from.
	public let path: String

	public init(attribute: String, path: String) {
		self.target = attribute
		self.path = path
	}

	public var value: String { "\(target):\(path)" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		// `name:path`, each half escaped; `:` is not an escapable byte.
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(target.utf8, into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeEscapedAttributeBytes(path.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

/// bind one inline-style property to one client-state path.
///
/// the value is `property:path`. an empty state value removes the property,
/// so a cleared state leaves the element's own stylesheet rule in charge.
///
/// serializes as `data-bind-style`.
public struct BindStyle: Behavior, AttributeRepresentable {
	public static let name = "data-bind-style"
	public static let clientFeature: ClientFeatures = .core

	/// the css property the binder writes (`color`, `--meter-fill`, …).
	public let property: String
	/// the client-state path the value comes from.
	public let path: String

	public init(property: String, path: String) {
		self.property = property
		self.path = path
	}

	public var value: String { "\(property):\(path)" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		// `property:path`, each half escaped.
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(property.utf8, into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeEscapedAttributeBytes(path.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}

/// bind one class to one client-state path.
///
/// the value is `class:path`. a truthy state adds the class, a falsy one
/// removes it — `false`, `0`, `""` and the strings `"false"`/`"0"` are all
/// falsy, because a `state` frame carries strings and `"false"` must not read
/// as a set class.
///
/// serializes as `data-bind-class`.
public struct BindClass: Behavior, AttributeRepresentable {
	public static let name = "data-bind-class"
	public static let clientFeature: ClientFeatures = .core

	/// the class token the binder toggles.
	public let className: String
	/// the client-state path the presence comes from.
	public let path: String

	public init(className: String, path: String) {
		self.className = className
		self.path = path
	}

	public var value: String { "\(className):\(path)" }

	public func writeAttribute(into buffer: inout [UInt8]) {
		// `class:path`, each half escaped.
		writeAttributeName(into: &buffer)
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(className.utf8, into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeEscapedAttributeBytes(path.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}
}
