// the typed attribute bag.
//
// `ElementAttribute` is the closed vocabulary that replaces the untyped
// `.attribute(String, String)` fallback for the attributes the framework
// actually emits. a key typo is a compile error, and a value is escaped at
// one door (`parsed()`) instead of at every call site.
//
// `.custom` is the one audited door out of the closed set for a name the
// vocabulary does not know: a name outside the vocabulary is validated against
// the html attribute-name grammar before it ships, and the census of its call
// sites is recorded per slice. `.behavior` is the same door for the behavior
// vocabulary: a `Behavior`'s `AttributeRepresentable.name` is a compile-time
// constant, so the entry is typed while the name keeps the grammar check.
// `data(name:value:)` composes its own `data-` prefix, so a data payload does
// not need the door.
//
// the serializer is `package`: it returns `ParsedAttr`, which stays package.
// `serializeAttr` re-emits a value verbatim (never re-escaped, so an already
// escaped value cannot double-escape), which is why every branch here escapes
// at its own door before handing the value over.

/// a table cell's scope, as a closed vocabulary.
import WebUISharedCore

public enum TableScope: String, Sendable, Hashable {
	case col, row, colgroup, rowgroup
}

public enum ElementAttribute: Sendable, Hashable {
	case id(String)
	case `class`(ClassName)
	case style(CSSProperty, String)
	case title(String)
	/// sanitized through `sanitizeURL`, then escaped; a rejected url
	/// contributes no attribute at all.
	case href(String)
	/// sanitized through `sanitizeURL`, then escaped; a rejected url
	/// contributes no attribute at all.
	case src(String)
	case alt(String)
	case type(String)
	case name(String)
	case value(String)
	case placeholder(String)
	case accept(String)
	case rows(Int)
	case min(String)
	case max(String)
	case step(String)
	case maxlength(Int)
	case inputmode(String)
	case autocomplete(String)
	case spellcheck(Bool)
	case tabindex(Int)
	case draggable(Bool)
	case role(AriaRole)
	case aria([Aria])
	case data(name: String, value: String)
	case flag(PresenceAttribute)
	case `for`(String)
	case colspan(Int)
	case rowspan(Int)
	case scope(TableScope)
	case rel(String)
	case target(String)
	case loading(String)
	case lang(String)
	case dir(Directionality)
	case wire(Wire)
	case custom(name: String, value: String)
	/// a behavior's attribute, admitted as a typed entry.
	///
	/// `name` is an `AttributeRepresentable.name` constant and `value` its
	/// serialized value, so the bag carries a consequence instead of a
	/// hand-built attribute string. an empty value is the bare form: a
	/// presence behavior (`data-dismiss`) keeps `hadValue == false` and is
	/// never spelled `=""`.
	///
	/// the factories below only ever pass a protocol constant, but the case is
	/// public — it is the second caller-supplied key after `.custom`, so it
	/// gets the same name grammar and the same key escaping.
	case behavior(name: String, value: String)
}

extension ElementAttribute {
	/// the `.custom` name grammar: `[a-zA-Z_:][-a-zA-Z0-9_:.]*`.
	///
	/// the first scalar is a letter, `_` or `:`; every scalar after it is a
	/// letter, digit, `-`, `_`, `:` or `.`. a name that fails the grammar is
	/// unrepresentable — the `.custom` door traps on it, and this function is
	/// the testable surface.
	public static func isValidAttributeName(_ name: String) -> Bool {
		guard let first = name.unicodeScalars.first else { return false }
		let startsOK = (first >= "a" && first <= "z") || (first >= "A" && first <= "Z")
			|| first == "_" || first == ":"
		guard startsOK else { return false }
		for s in name.unicodeScalars {
			let ok = (s >= "a" && s <= "z") || (s >= "A" && s <= "Z")
				|| (s >= "0" && s <= "9") || s == "-" || s == "_" || s == ":" || s == "."
			if !ok { return false }
		}
		return true
	}

	package func parsed() -> [ParsedAttr] {
		switch self {
		case .id(let v):
			return Self.pair("id", v)
		case .`class`(let v):
			return Self.pair("class", v.value)
		case .style(let p, let v):
			return Self.pair("style", "\(p.rawValue): \(v);")
		case .title(let v):
			return Self.pair("title", v)
		case .href(let v):
			// a rejected url contributes NO attribute: an empty `href` would
			// navigate to the current page, which is a different intent.
			guard let safe = sanitizeURL(v) else { return [] }
			return Self.pair("href", safe)
		case .src(let v):
			guard let safe = sanitizeURL(v) else { return [] }
			return Self.pair("src", safe)
		case .alt(let v):
			return Self.pair("alt", v)
		case .type(let v):
			return Self.pair("type", v)
		case .name(let v):
			return Self.pair("name", v)
		case .value(let v):
			return Self.pair("value", v)
		case .placeholder(let v):
			return Self.pair("placeholder", v)
		case .accept(let v):
			return Self.pair("accept", v)
		case .rows(let v):
			return Self.pair("rows", String(v))
		case .min(let v):
			return Self.pair("min", v)
		case .max(let v):
			return Self.pair("max", v)
		case .step(let v):
			return Self.pair("step", v)
		case .maxlength(let v):
			return Self.pair("maxlength", String(v))
		case .inputmode(let v):
			return Self.pair("inputmode", v)
		case .autocomplete(let v):
			return Self.pair("autocomplete", v)
		case .spellcheck(let v):
			return Self.pair("spellcheck", v ? "true" : "false")
		case .tabindex(let v):
			return Self.pair("tabindex", String(v))
		case .draggable(let v):
			return Self.pair("draggable", v ? "true" : "false")
		case .role(let v):
			return Self.pair("role", v.rawValue)
		case .aria(let list):
			// the aria surface already escapes its values; parsing the pair
			// back keeps them verbatim instead of escaping twice.
			return parseAttributeString(Aria.attributes(list))
		case .data(let name, let value):
			let key = "data-\(name)"
			precondition(Self.isValidAttributeName(key), "not an attribute name: \(key)")
			return Self.pair(key, value)
		case .flag(let p):
			return Self.bare(p.rawValue)
		case .`for`(let v):
			return Self.pair("for", v)
		case .colspan(let v):
			return Self.pair("colspan", String(v))
		case .rowspan(let v):
			return Self.pair("rowspan", String(v))
		case .scope(let v):
			return Self.pair("scope", v.rawValue)
		case .rel(let v):
			return Self.pair("rel", v)
		case .target(let v):
			return Self.pair("target", v)
		case .loading(let v):
			return Self.pair("loading", v)
		case .lang(let v):
			return Self.pair("lang", v)
		case .dir(let v):
			return Self.pair("dir", v.rawValue)
		case .wire(let w):
			// the wire pair is the one spelling of the client-owned half; it
			// is already escaped by `renderedAttributes`.
			return parseAttributeString(w.attributeText)
		case .custom(let name, let value):
			precondition(Self.isValidAttributeName(name), "not an attribute name: \(name)")
			// the name is escaped too: it is the one caller-supplied key in
			// the vocabulary, and a valid name escapes to itself.
			return Self.pair(htmlEscape(name), value)
		case .behavior(let name, let value):
			// the same door as `.custom`, for the same reason: the case is
			// public, so the name is validated and escaped even though every
			// factory passes a protocol constant. an empty value is the bare
			// form — `data-dismiss` stays `hadValue == false`.
			precondition(Self.isValidAttributeName(name), "not an attribute name: \(name)")
			let key = htmlEscape(name)
			return value.isEmpty ? Self.bare(key) : Self.pair(key, value)
		}
	}

	/// one quoted pair, escaped at this door.
	///
	/// `ParsedAttr`'s initializer is package-level, so the typed vocabulary
	/// builds the shared model directly — no string round-trip, and the same
	/// `serializeAttr` that the buffer and the string renderers use.
	private static func pair(_ key: String, _ value: String) -> [ParsedAttr] {
		[ParsedAttr(key: key, keyLower: key.lowercased(), value: htmlEscape(value), hadValue: true, sourceQuote: "\"")]
	}

	/// a presence attribute: bare, no `=`, no value.
	private static func bare(_ key: String) -> [ParsedAttr] {
		[ParsedAttr(key: key, keyLower: key.lowercased(), value: "", hadValue: false, sourceQuote: nil)]
	}
}

// MARK: - behavior

extension ElementAttribute {
	/// a behavior, as the one attribute it names.
	///
	/// the value is taken verbatim: `parsed()` is the one door that escapes,
	/// so a caller never escapes and cannot double-escape. an empty value
	/// keeps the bare form.
	public static func behavior<B: Behavior>(_ behavior: B) -> ElementAttribute {
		let attribute = behavior.attribute()
		return .behavior(name: B.Attribute.name, value: attribute.value)
	}

	/// an attribute-representable value, as the one attribute it names — the
	/// door for a value that is not a `Behavior` (``UploadDestination``).
	public static func attribute<A: AttributeRepresentable>(_ attribute: A) -> ElementAttribute {
		.behavior(name: A.name, value: attribute.value)
	}
}

// MARK: - batch settling

extension View {
	/// settle a whole typed attribute bag onto this view's root element.
	///
	/// one `adding` pass — one chunk rewrite — appends the bag at depth one in
	/// the caller's order; an element root keeps the tag it already has, and
	/// content with no element settles the way every other attribute
	/// contribution does. an empty bag is the view itself: no copy, no wrapper.
	///
	/// `stableID` follows the id the markup actually ships. `mergeAttributes`
	/// keeps the first occurrence of a duplicate key, so a root that already
	/// names an id shadows a batch `.id`; the stable identity stays the root's,
	/// never the shadowed entry. an unidentified root takes the batch's first
	/// id as both its emitted id and its stable identity.
	public func attributes(_ bag: [ElementAttribute]) -> ViewNode {
		guard !bag.isEmpty else { return viewNode }
		// the first id wins in both `mergeAttributes` and `adding`: a root that
		// already names one shadows a batch `.id`, and an unidentified root
		// takes the batch's first. the settled `stableID` therefore already
		// names the id the markup ships; this read restates the rule through
		// `rootAttributeID` and is a no-op for every node built since
		// `ViewNode.element` adopted its own bag.
		let inherited = viewNode.stableID ?? viewNode.rootAttributeID
		let settled = viewNode.adding(attributes: bag)
		guard !viewNode.isEmpty, let effective = inherited ?? bag.firstID else { return settled }
		var identified = settled
		identified.stableID = effective
		return identified
	}
}

extension ViewNode {
	/// the first id already in the root's own attribute bag.
	///
	/// `Element` and `VoidElement` build their bag at construction, so an id
	/// there never went through `adding` and never reached `stableID`. reading
	/// it here is what keeps the stable identity on the id the merge ships
	/// instead of the entry a batch appends behind it. a `.subArena` root is
	/// followed to the element it links, exactly as `adding` settles it.
	fileprivate var rootAttributeID: String? {
		guard let chunk else { return nil }
		var current = chunk
		while true {
			let payload = current.snapshot()
			guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { return nil }
			switch payload.nodes[Int(payload.rootFirst)] {
			case .element(_, _, let attrs, _, _, _, _), .rawRender(let attrs, _, _, _):
				for attribute in attrs {
					if case .id(let value) = attribute { return value }
				}
				return nil
			case .subArena(let sub, _):
				current = sub
			default:
				return nil
			}
		}
	}
}

extension [ElementAttribute] {
	/// the id the merge would ship from this bag alone: the first one wins.
	var firstID: String? {
		for attribute in self {
			if case .id(let value) = attribute { return value }
		}
		return nil
	}
}
