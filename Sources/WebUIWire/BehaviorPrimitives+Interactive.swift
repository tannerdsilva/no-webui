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
