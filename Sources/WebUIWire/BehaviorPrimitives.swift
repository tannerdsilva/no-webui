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
