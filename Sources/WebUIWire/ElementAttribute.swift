// the typed attribute bag.
//
// `ElementAttribute` is the closed vocabulary that replaces the untyped
// `.attribute(String, String)` fallback for the attributes the framework
// actually emits. a key typo is a compile error, and a value is escaped at
// one door (`parsed()`) instead of at every call site.
//
// `.custom` is the audited door out of the closed set for a name the
// vocabulary does not know: a name outside the vocabulary is validated against
// the html attribute-name grammar before it ships, and the census of its call
// sites is recorded per slice. `.unsafeCustom` is the second: the same escape
// at the render door for a key the vocabulary cannot name, held to the same
// grammar and refused (not trapped) when it fails, because this door may carry
// a caller-derived key. `.behavior` is the same door for the behavior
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

	// MARK: typed doors
	//
	// the cases below are the typed counterparts of the string spellings above.
	// they are additive on purpose: every string case keeps its bytes and its
	// call sites until `T33` deprecates them, so a consumer migrates one door at
	// a time and the served markup never moves underneath it.

	/// identity
	///
	/// the four id-bearing doors below spell the one `id=` key the string
	/// `.id` spells, and the two `for=` doors spell the label reference. a case
	/// payload is a concrete `IDToken` or `ElementID` — never an `any DOMTarget`
	/// — so a bag that rides an arena node carries no existential box, and the
	/// rendered spelling is derived where it is written instead of at every
	/// call site.

	/// a dom target's rendered id, carried as its 8-byte token.
	case idToken(IDToken)

	/// an element id minted at a declaration site.
	case scopedID(ElementID)

	/// the `for=` reference to a token's rendered id.
	case forToken(IDToken)

	/// the `for=` reference to a declaration-site element id.
	case scopedFor(ElementID)

	/// a behaviour's reference to a declaration-site element id.
	///
	/// `name` is the behaviour's `AttributeRepresentable.name` constant and
	/// `local` the declaration the reference names. the two ride together
	/// because the value cannot be spelled until the render scope is known: a
	/// `String` here would freeze the declaration-site id at the modifier's
	/// call site, where no arena has a scope yet, and a component rendered
	/// twice would then point both instances at the one id neither renders.
	/// the arena's scoped pass folds it exactly as it folds `.scopedID`.
	case scopedBehavior(name: String, local: ElementID)

	/// a readable in-page anchor's fragment slug, rendered verbatim as `id=`.
	case anchorID(String)

	/// the opt-in `data-testid` hook a gate addresses, beside the opaque id.
	case testHook(String)

	/// a declared style's class: `class="w-<token>"`, nothing inline.
	///
	/// the `Style` is kept rather than lowered to a string, because the class
	/// token is the selector and the declarations are the rule: the sheet
	/// compiler reads the styles a page uses out of the bag, and a string
	/// spelling would have thrown the declarations away.
	case styled(Style)

	/// a class token a stylesheet declares, resolved to its spelling.
	///
	/// the factory takes `some SheetClassToken` and stores the resolved
	/// `String`: a bag that rides an arena node carries no existential box.
	case sheetClass(String)

	/// the `type=` token of an `<input>`, from the closed ``InputKind`` set.
	///
	/// `.textarea` is unrepresentable here — it names an element, not a type
	/// token — and the door traps instead of shipping `type="textarea"`.
	case inputType(InputKind)

	/// the `type=` token of a `<button>`, from `ButtonType`'s vocabulary.
	case buttonType(Button.ButtonType)

	/// the audited escape hatch: an attribute the closed vocabulary does not
	/// name.
	///
	/// the value is escaped at the render door like every other value, and the
	/// name is held to the attribute-name grammar and escaped: a key that fails
	/// the grammar would split the tag into a second attribute, so it is refused
	/// rather than shipped (the census of `.unsafeCustom` call sites is still the
	/// audit for which keys exist at all).
	case unsafeCustom(name: String, value: String)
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

	/// the id this case renders, when it renders one.
	///
	/// `mergeAttributes` keeps the first `id=` entry and the arena's stable
	/// identity is that same first entry, so both readers ask this one
	/// accessor instead of re-listing the id-bearing cases and drifting apart
	/// the first time a door is added.
	var idValue: String? {
		switch self {
		case .id(let value), .anchorID(let value):
			return value
		case .idToken(let token):
			return token.domID
		case .scopedID(let local):
			return local.domID
		default:
			return nil
		}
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
		case .idToken(let token):
			// the token derives the spelling, so the bag stores one word.
			return (key: "id", value: token.domID)
		case .scopedID(let local):
			return (key: "id", value: local.domID)
		case .anchorID(let slug):
			// an anchor's id is its slug, rendered verbatim — the one readable
			// id the vocabulary admits, and the reason the token doors above
			// store their rendered spelling rather than assuming the opaque one.
			return (key: "id", value: slug)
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
		case .forToken(let token):
			return (key: "for", value: token.domID)
		case .scopedFor(let local):
			return (key: "for", value: local.domID)
		case .scopedBehavior(let name, let local):
			// the unresolved fallback, and the bytes a root render ships: a bag
			// read outside the arena has no scope to fold, so it spells the
			// declaration itself — exactly what the `.behavior` door it
			// replaced spelled, name grammar and escaping included.
			precondition(Self.isValidAttributeName(name), "not an attribute name: \(name)")
			return (key: htmlEscape(name), value: local.domID)
		case .testHook(let hook):
			// a hook is the deliberate readable exception to the opaque id: a
			// gate needs one selector that does not move when the token does.
			return (key: "data-testid", value: hook)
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
		case .styled(let style):
			// the style's class, and nothing inline: the declarations live in
			// the sheet, addressed by the token. a duplicate `class` folds with
			// this one through `mergeAttributes`, so `.class` and `.styled`
			// both survive on one element.
			return (key: "class", value: style.token.cssClass)
		case .sheetClass(let token):
			// the resolved spelling the factory stored — no existential box.
			return (key: "class", value: token)
		case .inputType(let kind):
			// `.textarea` names an element, not a `type=` token; `type="textarea"`
			// is bytes no browser defines, so it is unrepresentable rather than
			// shipped.
			precondition(kind != .textarea, "`.textarea` is an element, not a `type=` token")
			return (key: "type", value: kind.rawValue)
		case .buttonType(let type):
			return (key: "type", value: type.rawValue)
		case .unsafeCustom(let name, let value):
			// the audited door: a key the vocabulary cannot name. the name grammar
			// is enforced here, not merely escaped — escaping a value cannot stop a
			// key that carries a space or `=` from splitting the tag into a second
			// attribute (`x onmouseover=alert(1)` would ship a live handler). an
			// unrepresentable name is refused, not trapped: unlike `.custom`, this
			// door may carry a caller-derived key and a server must not crash on
			// data.
			guard Self.isValidAttributeName(name) else { return nil }
			return (key: htmlEscape(name), value: value)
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

// MARK: - typed doors

extension ElementAttribute {
	/// a dom target as the id it renders — the identity a fragment patch
	/// replaces and an aria reference points at is minted once, by the type,
	/// and the attribute carries its `idToken`.
	public static func id(_ target: some DOMTarget) -> ElementAttribute {
		ElementAttribute.id(target.idToken)
	}

	/// an element id minted at a declaration site, as the `id=` value it spells.
	public static func id(_ local: ElementID) -> ElementAttribute {
		ElementAttribute.scopedID(local)
	}

	/// a readable in-page anchor as the id it renders: the fragment slug
	/// verbatim, never the anchor's opaque token.
	public static func anchor(_ target: some AnchorScope) -> ElementAttribute {
		ElementAttribute.anchorID(target.fragmentSlug)
	}

	/// a declaration-site element id as the `for=` reference a label spells.
	public static func `for`(_ local: ElementID) -> ElementAttribute {
		ElementAttribute.scopedFor(local)
	}

	/// a dom target as the `for=` reference a label spells — the rendered id,
	/// so an anchor target's slug is the reference, not its opaque token.
	public static func `for`(_ target: some DOMTarget) -> ElementAttribute {
		ElementAttribute.for(target.idToken)
	}

	/// an opt-in `data-testid` hook, beside the element's opaque id.
	public static func testHook(_ hook: some TestHook) -> ElementAttribute {
		ElementAttribute.testHook(hook.testID)
	}

	/// a form field as the `for=` reference its label spells.
	///
	/// the reference is the field's minted ``FormField/idToken`` — the same id
	/// `Input(field)` writes — while the control keeps posting the readable
	/// ``FormField/wireName``. one declaration therefore decides both halves of
	/// the pair, and a label cannot point at a name no control carries.
	public static func `for`<Value: FormFieldValue>(_ field: FormField<Value>) -> ElementAttribute {
		ElementAttribute.for(field.idToken)
	}

	/// an input mode from the closed ``InputMode`` vocabulary.
	public static func inputmode(_ mode: InputMode) -> ElementAttribute {
		ElementAttribute.inputmode(mode.rawValue)
	}

	/// an autofill token from the closed ``Autocomplete`` vocabulary.
	public static func autocomplete(_ token: Autocomplete) -> ElementAttribute {
		ElementAttribute.autocomplete(token.rawValue)
	}

	/// the `rel` tokens, in the order given.
	///
	/// an array rather than an option set at the door: `rel` is an ordered
	/// token list in the markup, and the caller that names `[.noopener,
	/// .noreferrer]` gets those two words in that order. an empty list is not
	/// an attribute — there is nothing to relate — so it traps rather than
	/// shipping `rel=""`.
	public static func rel(_ rels: [LinkRel]) -> ElementAttribute {
		precondition(!rels.isEmpty, "a rel attribute with no tokens is not an attribute")
		return ElementAttribute.rel(rels.map { $0.htmlValue }.filter { !$0.isEmpty }.joined(separator: " "))
	}

	/// a link target from the closed ``LinkTarget`` vocabulary.
	public static func target(_ target: LinkTarget) -> ElementAttribute {
		ElementAttribute.target(target.rawValue)
	}

	/// a class token a stylesheet declares, resolved here so the bag stores the
	/// spelling and not an existential.
	public static func sheetClass(_ token: some SheetClassToken) -> ElementAttribute {
		ElementAttribute.sheetClass(token.cssClass)
	}

	/// a typed `data-*` payload: the key names it, the value spells its css text.
	///
	/// the twin of `.data(name:value:)` for a value that already knows its one
	/// canonical spelling — a length, a space step, a colour token — so the
	/// payload cannot arrive as a hand-written string.
	public static func data<Value: StyleValue>(_ key: DataKey<Value>, _ value: Value) -> ElementAttribute {
		ElementAttribute.data(name: key.name, value: value.cssText)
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
					if let value = attribute.idValue { return value }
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
			if let value = attribute.idValue { return value }
		}
		return nil
	}
}
