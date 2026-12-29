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
