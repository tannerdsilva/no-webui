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

/// a table cell's scope: the column, row, column group or row group its header governs.
public enum TableScope: String, Sendable, Hashable {
	case col, row, colgroup, rowgroup
}

/// one attribute of an element, typed — the closed vocabulary the framework emits in place of raw strings.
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

	/// this case's one plain entry, before escaping: `value` is `nil` for the
	/// bare form.
	///
	/// `nil` means "not one plain pair, the render walk must merge": `.aria`
	/// and `.wire` contribute a whole attribute string (several pairs), and
	/// `.href`/`.src` contribute none at all when `sanitizeURL` rejects the
	/// url. ``parsed()`` and ``directAttribute()`` both read this, so a key is
	/// spelled once and the two paths cannot drift.
	package func plainPair() -> (key: String, value: String?)? {
		switch self {
		case .id(let v):
			return (key: "id", value: v)
		case .`class`(let v):
			return (key: "class", value: v.value)
		case .style(let p, let v):
			return (key: "style", value: "\(p.rawValue): \(v);")
		case .title(let v):
			return (key: "title", value: v)
		case .href(let v):
			return sanitizeURL(v).map { (key: "href", value: $0) }
		case .src(let v):
			return sanitizeURL(v).map { (key: "src", value: $0) }
		case .alt(let v):
			return (key: "alt", value: v)
		case .type(let v):
			return (key: "type", value: v)
		case .name(let v):
			return (key: "name", value: v)
		case .value(let v):
			return (key: "value", value: v)
		case .placeholder(let v):
			return (key: "placeholder", value: v)
		case .accept(let v):
			return (key: "accept", value: v)
		case .rows(let v):
			return (key: "rows", value: String(v))
		case .min(let v):
			return (key: "min", value: v)
		case .max(let v):
			return (key: "max", value: v)
		case .step(let v):
			return (key: "step", value: v)
		case .maxlength(let v):
			return (key: "maxlength", value: String(v))
		case .inputmode(let v):
			return (key: "inputmode", value: v)
		case .autocomplete(let v):
			return (key: "autocomplete", value: v)
		case .spellcheck(let v):
			return (key: "spellcheck", value: v ? "true" : "false")
		case .tabindex(let v):
			return (key: "tabindex", value: String(v))
		case .draggable(let v):
			return (key: "draggable", value: v ? "true" : "false")
		case .role(let v):
			return (key: "role", value: v.rawValue)
		case .aria:
			return nil
		case .data(let name, let value):
			let key = "data-\(name)"
			precondition(Self.isValidAttributeName(key), "not an attribute name: \(key)")
			return (key: key, value: value)
		case .flag(let p):
			return (key: p.rawValue, value: nil)
		case .`for`(let v):
			return (key: "for", value: v)
		case .colspan(let v):
			return (key: "colspan", value: String(v))
		case .rowspan(let v):
			return (key: "rowspan", value: String(v))
		case .scope(let v):
			return (key: "scope", value: v.rawValue)
		case .rel(let v):
			return (key: "rel", value: v)
		case .target(let v):
			return (key: "target", value: v)
		case .loading(let v):
			return (key: "loading", value: v)
		case .lang(let v):
			return (key: "lang", value: v)
		case .dir(let v):
			return (key: "dir", value: v.rawValue)
		case .wire:
			return nil
		case .custom(let name, let value):
			precondition(Self.isValidAttributeName(name), "not an attribute name: \(name)")
			// the name is escaped too: it is the one caller-supplied key in
			// the vocabulary, and a valid name escapes to itself.
			return (key: htmlEscape(name), value: value)
		case .behavior(let name, let value):
			// the same door as `.custom`, for the same reason: the case is
			// public, so the name is validated and escaped even though every
			// factory passes a protocol constant. an empty value is the bare
			// form — `data-dismiss` stays `hadValue == false`.
			precondition(Self.isValidAttributeName(name), "not an attribute name: \(name)")
			return (key: htmlEscape(name), value: value.isEmpty ? nil : value)
		}
	}

	package func parsed() -> [ParsedAttr] {
		var bag: [ParsedAttr] = []
		appendParsed(into: &bag)
		return bag
	}

	/// Append this case's attributes to `bag` — the form a caller that already
	/// owns a bag uses, so one attribute costs no array of its own.
	///
	/// `parsed()` is this function with a fresh bag, so the escape rules, the
	/// rejected-url rule and the `.aria`/`.wire` parse have one owner.
	package func appendParsed(into bag: inout [ParsedAttr]) {
		switch self {
		case .aria(let list):
			// the aria surface already escapes its values, so the pair is built
			// from the typed pieces instead of re-parsing `Aria.attributes` —
			// same key, same escaped value, same double quote, one array fewer.
			for attribute in list {
				bag.append(ParsedAttr(
					key: attribute.key,
					keyLower: attribute.key,
					value: htmlEscape(attribute.value),
					hadValue: true,
					sourceQuote: "\""
				))
			}
		case .wire(let w):
			// the wire pair is the one spelling of the client-owned half; it
			// is already escaped by `renderedAttributes`.
			bag.append(contentsOf: parseAttributeString(w.attributeText))
		default:
			// a rejected url contributes NO attribute: an empty `href` would
			// navigate to the current page, which is a different intent.
			guard let pair = plainPair() else { return }
			guard let value = pair.value else {
				// a presence attribute: bare, no `=`, no value.
				bag.append(ParsedAttr(key: pair.key, keyLower: pair.key.lowercased(), value: "", hadValue: false, sourceQuote: nil))
				return
			}
			// one quoted pair, escaped at this door. `ParsedAttr`'s initializer
			// is package-level, so the typed vocabulary builds the shared model
			// directly — no string round-trip, and the same `serializeAttr`
			// that the buffer and the string renderers use.
			bag.append(ParsedAttr(key: pair.key, keyLower: pair.key.lowercased(), value: htmlEscape(value), hadValue: true, sourceQuote: "\""))
		}
	}

	/// this case as the one attribute the buffer can append itself.
	///
	/// `nil` for every case ``plainPair()`` refuses, so `.aria`, `.wire` and a
	/// rejected `.href`/`.src` take the merge path and get its bytes.
	package func directAttribute() -> DirectAttribute? {
		guard let pair = plainPair() else { return nil }
		return DirectAttribute(key: pair.key, value: pair.value)
	}

	/// write this case's one attribute straight into the buffer's open tag.
	///
	/// returns `false`, writing nothing, when this case is not one plain pair
	/// (see ``plainPair()``) or when a contribution is already waiting to merge
	/// into the tag. the caller then takes the merge path, which spells the same
	/// bytes through ``parsed()`` and `serializeAttr` — the pair's value is
	/// escaped at whichever door writes it, so neither can double-escape.
	package func writeSingleDirect(tag: String, isVoid: Bool, into buffer: inout HTMLBuffer) -> Bool {
		guard let attribute = directAttribute() else { return false }
		if isVoid { return buffer.voidElementDirect(tag, attribute) }
		return buffer.beginElementDirect(tag, attribute)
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
	public consuming func attributes(_ bag: [ElementAttribute]) -> ViewNode {
		let node = viewNode
		guard !bag.isEmpty else { return node }
		// the first id wins in both `mergeAttributes` and `adding`: a root that
		// already names one shadows a batch `.id`, and an unidentified root
		// takes the batch's first. the settled `stableID` therefore already
		// names the id the markup ships; this read restates the rule through
		// `rootAttributeID` and is a no-op for every node built since
		// `ViewNode.element` adopted its own bag.
		let inherited = node.stableID ?? node.rootAttributeID
		let wasEmpty = node.isEmpty
		_ = consume self
		let settled = node.adding(attributes: bag)
		guard !wasEmpty, let effective = inherited ?? bag.firstID else { return settled }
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
