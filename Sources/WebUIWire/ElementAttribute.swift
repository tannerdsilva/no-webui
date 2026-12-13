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

	/// a declared style's class token, carried as the 8-byte hash itself.
	///
	/// `.styled` keeps the whole `Style` because the harvest needs the
	/// declarations; this case is the token alone, for a bag that names a rule
	/// a catalog already carries. the spelling is derived at the render door,
	/// so the bag stores one word instead of a class `String`.
	case styleToken(StyleToken)

	/// a class list spelled at compile time.
	///
	/// the bytes live in the binary, so a control appearance reaches the tag
	/// without `controlClasses` → `[String]` → `joined(separator:)` on the
	/// heap. a conformer that does not project its tokens keeps the
	/// ``sheetClasses(_:)`` door, which is the same attribute by another road.
	case staticClass(StaticString)

	/// a sheet-declared class list spelled at compile time.
	///
	/// the `.sheetClass` twin: naming a class the sheet declares is a
	/// design-system fact by construction, so `harvestClasses` sets
	/// `usesDesignSystem` for it without a token census.
	case staticSheetClass(StaticString)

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
		case .styleToken(let token):
			// the token's spelling is derived here, from the one word the bag
			// stores; the rule it addresses was recorded by whatever catalog
			// declared it.
			return (key: "class", value: token.cssClass)
		case .staticClass(let bytes), .staticSheetClass(let bytes):
			// a compile-time literal: the bytes live in the binary, so this is
			// the one `String` the literal costs, and the `[ControlClass]` →
			// `[String]` → `joined()` chain the class door used to walk is
			// gone.
			return (key: "class", value: bytes.withUTF8Buffer { String(decoding: $0, as: UTF8.self) })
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
	/// a dom target as the id it renders.
	///
	/// a target whose `idToken` is the standard `i-<8 base36>` mint settles as
	/// ``ElementAttribute/idToken(_:)``: the bag carries one 8-byte word and the
	/// spelling is derived where the tag is written. a target that overrides
	/// `idToken` with a readable spelling — a `FieldID`'s wire name, a block
	/// page's element id — keeps that spelling, because the override is the
	/// target's own answer to "what id do I render" and the token is only its
	/// opaque handle.
	///
	/// `FieldID`'s readable id is not decoration: a browser's autofill reads
	/// `cat-name-input`, and a `#fragment` has to name its element without
	/// decoding. so the token door is chosen only where no readable spelling
	/// exists.
	public static func id(_ target: some DOMTarget) -> ElementAttribute {
		let spelling = target.idToken
		guard isMintedSpelling(spelling, token: target.token) else { return .id(spelling) }
		return .idToken(target.token)
	}

	/// a dom target that is also a readable anchor, as its fragment slug.
	///
	/// the more constrained overload wins at the call site, so an
	/// `AnchorTarget` names the one id a link can address — `.anchorID`, the
	/// same case `.anchor(_:)` produces — instead of taking the general door.
	public static func id(_ target: some DOMTarget & AnchorScope) -> ElementAttribute {
		ElementAttribute.anchorID(target.fragmentSlug)
	}

	/// whether `spelling` is exactly `token`'s standard `i-<8 base36>` dom id.
	///
	/// the shape test comes first, so a readable id costs two byte tests and no
	/// `String`: only a spelling that already looks like a mint is compared
	/// against the token's own bytes. a readable id that happens to look like one
	/// (`i-abcdefgh`) still fails the comparison and stays readable — the check
	/// decides the spelling, never the other way round.
	private static func isMintedSpelling(_ spelling: String, token: IDToken) -> Bool {
		guard spelling.utf8.count == 10, spelling.hasPrefix("i-") else { return false }
		return spelling == token.domID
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

// MARK: - the fast-path key mask

/// the one bit each standard key owns in the render walk's distinct-key check.
///
/// the numbering is private to this file: a caller only ever sees
/// ``ElementAttribute/fastKeyMask``, whose contract is `0` for "the merge
/// path" and one bit per key otherwise. the low three bits are the families
/// that fold several cases onto one attribute — `class=`, `id=` and `style=` —
/// so a duplicate inside one of them can never be mistaken for two distinct
/// keys. the presence flags take one bit each (`<input disabled required>`
/// still takes the fast path) and the `data-*` family takes one, because a
/// `data-` name is caller-supplied: two of them collide on the bit and drop to
/// the merge, which is the safe answer, and `.testHook` shares the bit because
/// its key (`data-testid`) is one more member of that family.
private enum FastKeyBit {
	/// every case that spells `class=`.
	static let `class`: UInt64 = 1 << 0
	/// every case that spells `id=`.
	static let id: UInt64 = 1 << 1
	/// every case that spells `style=`.
	static let style: UInt64 = 1 << 2
	static let title: UInt64 = 1 << 3
	static let href: UInt64 = 1 << 4
	static let src: UInt64 = 1 << 5
	static let alt: UInt64 = 1 << 6
	static let type: UInt64 = 1 << 7
	static let name: UInt64 = 1 << 8
	static let value: UInt64 = 1 << 9
	static let placeholder: UInt64 = 1 << 10
	static let accept: UInt64 = 1 << 11
	static let rows: UInt64 = 1 << 12
	static let min: UInt64 = 1 << 13
	static let max: UInt64 = 1 << 14
	static let step: UInt64 = 1 << 15
	static let maxlength: UInt64 = 1 << 16
	static let inputmode: UInt64 = 1 << 17
	static let autocomplete: UInt64 = 1 << 18
	static let spellcheck: UInt64 = 1 << 19
	static let tabindex: UInt64 = 1 << 20
	static let draggable: UInt64 = 1 << 21
	static let role: UInt64 = 1 << 22
	static let `for`: UInt64 = 1 << 23
	static let colspan: UInt64 = 1 << 24
	static let rowspan: UInt64 = 1 << 25
	static let scope: UInt64 = 1 << 26
	static let rel: UInt64 = 1 << 27
	static let target: UInt64 = 1 << 28
	static let loading: UInt64 = 1 << 29
	static let lang: UInt64 = 1 << 30
	static let dir: UInt64 = 1 << 31
	/// the `data-*` family: `.data(name:value:)` and `.testHook`.
	static let data: UInt64 = 1 << 32
	/// the presence flags, one bit each, in `PresenceAttribute`'s order.
	static let flagHidden: UInt64 = 1 << 40
	static let flagReadonly: UInt64 = 1 << 41
	static let flagDisabled: UInt64 = 1 << 42
	static let flagRequired: UInt64 = 1 << 43
	static let flagChecked: UInt64 = 1 << 44
	static let flagSelected: UInt64 = 1 << 45
	static let flagMultiple: UInt64 = 1 << 46
	static let flagAutofocus: UInt64 = 1 << 47
	static let flagNovalidate: UInt64 = 1 << 48
	static let flagInert: UInt64 = 1 << 49
	static let flagOpen: UInt64 = 1 << 50
	static let flagControls: UInt64 = 1 << 51
	static let flagAutoplay: UInt64 = 1 << 52
	static let flagMuted: UInt64 = 1 << 53
	static let flagLoop: UInt64 = 1 << 54
	static let flagPlaysinline: UInt64 = 1 << 55
}

extension ElementAttribute {
	/// the one key this case spells, as a bit — or `0` for "the vocabulary
	/// cannot prove this key, take the merge path".
	///
	/// the walk uses it as its fast-path precondition: when every attribute in
	/// a bag answers a distinct bit, no key repeats, so the tag can be written
	/// without parsing, folding or merging anything. two cases that spell the
	/// SAME key must therefore answer the same bit — every class-producing
	/// case shares ``FastKeyBit/class`` and every style-producing case shares
	/// ``FastKeyBit/style`` — because that collision is what forces the merge,
	/// the one place a duplicate folds into a single `class=`/`style=`.
	///
	/// `0` is the honest answer for three shapes: a caller-supplied name
	/// (`.custom`, `.behavior`, `.scopedBehavior`, `.unsafeCustom`, whose key
	/// could be any name at all), a case that contributes several pairs at once
	/// (`.aria`, `.wire`), and an attribute whose key is fine but whose value
	/// may vanish (`.href`/`.src` are `1`, since a rejected url contributes
	/// nothing and the remaining attributes are then exactly what the merge
	/// would have written).
	package var fastKeyMask: UInt64 {
		// an island is size-bound, and the mask's switch is the biggest single
		// block the fast path adds to a wasm leaf (measured: ~7 KB per island
		// across all eight). answering `0` sends every island element down the
		// merge path, which writes the same bytes, and the linker then drops the
		// fast-path writer from the leaf entirely.
		#if hasFeature(Embedded)
		return 0
		#else
		switch self {
		case .class, .styled, .styleToken, .sheetClass, .staticClass, .staticSheetClass:
			return FastKeyBit.class
		case .id, .idToken, .scopedID, .anchorID:
			return FastKeyBit.id
		case .style:
			return FastKeyBit.style
		case .custom(let name, _):
			// one caller-supplied name, checked against the one key it can
			// share with a standard case: `style`. every other name is not a
			// key the vocabulary can prove, so it takes the merge.
			return name == "style" ? FastKeyBit.style : 0
		case .title:
			return FastKeyBit.title
		case .href:
			return FastKeyBit.href
		case .src:
			return FastKeyBit.src
		case .alt:
			return FastKeyBit.alt
		case .type, .inputType, .buttonType:
			return FastKeyBit.type
		case .name:
			return FastKeyBit.name
		case .value:
			return FastKeyBit.value
		case .placeholder:
			return FastKeyBit.placeholder
		case .accept:
			return FastKeyBit.accept
		case .rows:
			return FastKeyBit.rows
		case .min:
			return FastKeyBit.min
		case .max:
			return FastKeyBit.max
		case .step:
			return FastKeyBit.step
		case .maxlength:
			return FastKeyBit.maxlength
		case .inputmode:
			return FastKeyBit.inputmode
		case .autocomplete:
			return FastKeyBit.autocomplete
		case .spellcheck:
			return FastKeyBit.spellcheck
		case .tabindex:
			return FastKeyBit.tabindex
		case .draggable:
			return FastKeyBit.draggable
		case .role:
			return FastKeyBit.role
		case .for, .forToken, .scopedFor:
			return FastKeyBit.for
		case .colspan:
			return FastKeyBit.colspan
		case .rowspan:
			return FastKeyBit.rowspan
		case .scope:
			return FastKeyBit.scope
		case .rel:
			return FastKeyBit.rel
		case .target:
			return FastKeyBit.target
		case .loading:
			return FastKeyBit.loading
		case .lang:
			return FastKeyBit.lang
		case .dir:
			return FastKeyBit.dir
		case .data, .testHook:
			return FastKeyBit.data
		case .flag(let presence):
			return presence.fastKeyMask
		case .aria, .wire, .behavior, .unsafeCustom, .scopedBehavior:
			return 0
		}
		#endif
	}
}

extension PresenceAttribute {
	/// the bit this flag owns — see ``ElementAttribute/fastKeyMask``.
	var fastKeyMask: UInt64 {
		switch self {
		case .hidden: return FastKeyBit.flagHidden
		case .readonly: return FastKeyBit.flagReadonly
		case .disabled: return FastKeyBit.flagDisabled
		case .required: return FastKeyBit.flagRequired
		case .checked: return FastKeyBit.flagChecked
		case .selected: return FastKeyBit.flagSelected
		case .multiple: return FastKeyBit.flagMultiple
		case .autofocus: return FastKeyBit.flagAutofocus
		case .novalidate: return FastKeyBit.flagNovalidate
		case .inert: return FastKeyBit.flagInert
		case .open: return FastKeyBit.flagOpen
		case .controls: return FastKeyBit.flagControls
		case .autoplay: return FastKeyBit.flagAutoplay
		case .muted: return FastKeyBit.flagMuted
		case .loop: return FastKeyBit.flagLoop
		case .playsinline: return FastKeyBit.flagPlaysinline
		}
	}
}

// MARK: - folding

extension ElementAttribute {
	/// the one attribute `existing` and `appended` fold into, or `nil` when both
	/// must stand.
	///
	/// `.styled` onto `.styled` is the fold the style modifiers depend on: two
	/// declarations of one element's style concatenate into one `Style`, so the
	/// element names one `w-…` token and the sheet carries one rule behind it.
	/// the fold is in place (``ViewNode/adding(attributes:controls:)`` replaces
	/// the last entry instead of appending), which is what keeps a modifier
	/// chain linear: `.padding(_:).background(_:)` merges the second
	/// declaration into the first attribute rather than naming a second class.
	///
	/// a style carrying branches never folds. a `:hover` or `@media` branch
	/// applies to the declarations beside it, so folding a plain declaration
	/// into that rule would put it under the branch; the two attributes stand,
	/// and the merge path joins their tokens into one `class=` — two rules,
	/// both addressed, which is still correct css.
	package static func folding(_ existing: ElementAttribute, _ appended: ElementAttribute) -> ElementAttribute? {
		guard case .styled(let base) = existing,
			case .styled(let added) = appended,
			base.branches.isEmpty,
			added.branches.isEmpty
		else { return nil }
		return .styled(Style(base.declarations + added.declarations))
	}
}

// MARK: - identity of a bag entry
//
// `ElementAttribute` conforms to `Hashable` by hand: one case carries a
// `StaticString`, which is `Sendable` but not `Hashable`, so the synthesized
// conformance cannot exist. a wrapper type over the literal would put a second
// name on the same bytes and make `.staticClass("button")` stop reading as the
// case it is, so the two members are spelled out instead. every arm restates
// the synthesis it replaces: the payloads compare as they did, and each case
// hashes its own discriminant so two different keys cannot share a bucket.

extension ElementAttribute {
	public static func == (lhs: ElementAttribute, rhs: ElementAttribute) -> Bool {
		switch (lhs, rhs) {
		case let (.id(a), .id(b)),
			let (.title(a), .title(b)),
			let (.href(a), .href(b)),
			let (.src(a), .src(b)),
			let (.alt(a), .alt(b)),
			let (.type(a), .type(b)),
			let (.name(a), .name(b)),
			let (.value(a), .value(b)),
			let (.placeholder(a), .placeholder(b)),
			let (.accept(a), .accept(b)),
			let (.min(a), .min(b)),
			let (.max(a), .max(b)),
			let (.step(a), .step(b)),
			let (.inputmode(a), .inputmode(b)),
			let (.autocomplete(a), .autocomplete(b)),
			let (.for(a), .for(b)),
			let (.rel(a), .rel(b)),
			let (.target(a), .target(b)),
			let (.loading(a), .loading(b)),
			let (.lang(a), .lang(b)),
			let (.anchorID(a), .anchorID(b)),
			let (.testHook(a), .testHook(b)),
			let (.sheetClass(a), .sheetClass(b)):
			return a == b
		case let (.rows(a), .rows(b)),
			let (.maxlength(a), .maxlength(b)),
			let (.tabindex(a), .tabindex(b)),
			let (.colspan(a), .colspan(b)),
			let (.rowspan(a), .rowspan(b)):
			return a == b
		case let (.spellcheck(a), .spellcheck(b)), let (.draggable(a), .draggable(b)):
			return a == b
		case let (.class(a), .class(b)):
			return a == b
		case let (.style(a1, a2), .style(b1, b2)):
			return a1 == b1 && a2 == b2
		case let (.role(a), .role(b)):
			return a == b
		case let (.aria(a), .aria(b)):
			return a == b
		case let (.data(name: a1, value: a2), .data(name: b1, value: b2)),
			let (.custom(name: a1, value: a2), .custom(name: b1, value: b2)),
			let (.behavior(name: a1, value: a2), .behavior(name: b1, value: b2)),
			let (.unsafeCustom(name: a1, value: a2), .unsafeCustom(name: b1, value: b2)):
			return a1 == b1 && a2 == b2
		case let (.flag(a), .flag(b)):
			return a == b
		case let (.scope(a), .scope(b)):
			return a == b
		case let (.dir(a), .dir(b)):
			return a == b
		case let (.wire(a), .wire(b)):
			return a == b
		case let (.idToken(a), .idToken(b)), let (.forToken(a), .forToken(b)):
			return a == b
		case let (.scopedID(a), .scopedID(b)), let (.scopedFor(a), .scopedFor(b)):
			return a == b
		case let (.scopedBehavior(name: a1, local: a2), .scopedBehavior(name: b1, local: b2)):
			return a1 == b1 && a2 == b2
		case let (.styled(a), .styled(b)):
			return a == b
		case let (.inputType(a), .inputType(b)):
			return a == b
		case let (.buttonType(a), .buttonType(b)):
			return a == b
		case let (.styleToken(a), .styleToken(b)):
			return a == b
		case let (.staticClass(a), .staticClass(b)), let (.staticSheetClass(a), .staticSheetClass(b)):
			return a.withUTF8Buffer { left in b.withUTF8Buffer { right in left.elementsEqual(right) } }
		default:
			return false
		}
	}

	public func hash(into hasher: inout Hasher) {
		switch self {
		case .id(let value):
			hasher.combine(0)
			hasher.combine(value)
		case .class(let value):
			hasher.combine(1)
			hasher.combine(value)
		case .style(let property, let value):
			hasher.combine(2)
			hasher.combine(property)
			hasher.combine(value)
		case .title(let value):
			hasher.combine(3)
			hasher.combine(value)
		case .href(let value):
			hasher.combine(4)
			hasher.combine(value)
		case .src(let value):
			hasher.combine(5)
			hasher.combine(value)
		case .alt(let value):
			hasher.combine(6)
			hasher.combine(value)
		case .type(let value):
			hasher.combine(7)
			hasher.combine(value)
		case .name(let value):
			hasher.combine(8)
			hasher.combine(value)
		case .value(let value):
			hasher.combine(9)
			hasher.combine(value)
		case .placeholder(let value):
			hasher.combine(10)
			hasher.combine(value)
		case .accept(let value):
			hasher.combine(11)
			hasher.combine(value)
		case .rows(let value):
			hasher.combine(12)
			hasher.combine(value)
		case .min(let value):
			hasher.combine(13)
			hasher.combine(value)
		case .max(let value):
			hasher.combine(14)
			hasher.combine(value)
		case .step(let value):
			hasher.combine(15)
			hasher.combine(value)
		case .maxlength(let value):
			hasher.combine(16)
			hasher.combine(value)
		case .inputmode(let value):
			hasher.combine(17)
			hasher.combine(value)
		case .autocomplete(let value):
			hasher.combine(18)
			hasher.combine(value)
		case .spellcheck(let value):
			hasher.combine(19)
			hasher.combine(value)
		case .tabindex(let value):
			hasher.combine(20)
			hasher.combine(value)
		case .draggable(let value):
			hasher.combine(21)
			hasher.combine(value)
		case .role(let value):
			hasher.combine(22)
			hasher.combine(value)
		case .aria(let value):
			hasher.combine(23)
			hasher.combine(value)
		case .data(let name, let value):
			hasher.combine(24)
			hasher.combine(name)
			hasher.combine(value)
		case .flag(let value):
			hasher.combine(25)
			hasher.combine(value)
		case .for(let value):
			hasher.combine(26)
			hasher.combine(value)
		case .colspan(let value):
			hasher.combine(27)
			hasher.combine(value)
		case .rowspan(let value):
			hasher.combine(28)
			hasher.combine(value)
		case .scope(let value):
			hasher.combine(29)
			hasher.combine(value)
		case .rel(let value):
			hasher.combine(30)
			hasher.combine(value)
		case .target(let value):
			hasher.combine(31)
			hasher.combine(value)
		case .loading(let value):
			hasher.combine(32)
			hasher.combine(value)
		case .lang(let value):
			hasher.combine(33)
			hasher.combine(value)
		case .dir(let value):
			hasher.combine(34)
			hasher.combine(value)
		case .wire(let value):
			hasher.combine(35)
			hasher.combine(value)
		case .custom(let name, let value):
			hasher.combine(36)
			hasher.combine(name)
			hasher.combine(value)
		case .behavior(let name, let value):
			hasher.combine(37)
			hasher.combine(name)
			hasher.combine(value)
		case .idToken(let value):
			hasher.combine(38)
			hasher.combine(value)
		case .scopedID(let value):
			hasher.combine(39)
			hasher.combine(value)
		case .forToken(let value):
			hasher.combine(40)
			hasher.combine(value)
		case .scopedFor(let value):
			hasher.combine(41)
			hasher.combine(value)
		case .scopedBehavior(let name, let local):
			hasher.combine(42)
			hasher.combine(name)
			hasher.combine(local)
		case .anchorID(let value):
			hasher.combine(43)
			hasher.combine(value)
		case .testHook(let value):
			hasher.combine(44)
			hasher.combine(value)
		case .styled(let value):
			hasher.combine(45)
			hasher.combine(value)
		case .sheetClass(let value):
			hasher.combine(46)
			hasher.combine(value)
		case .inputType(let value):
			hasher.combine(47)
			hasher.combine(value)
		case .buttonType(let value):
			hasher.combine(48)
			hasher.combine(value)
		case .unsafeCustom(let name, let value):
			hasher.combine(49)
			hasher.combine(name)
			hasher.combine(value)
		case .styleToken(let value):
			hasher.combine(50)
			hasher.combine(value)
		case .staticClass(let value):
			hasher.combine(51)
			value.withUTF8Buffer { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
		case .staticSheetClass(let value):
			hasher.combine(52)
			value.withUTF8Buffer { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
		}
	}
}
