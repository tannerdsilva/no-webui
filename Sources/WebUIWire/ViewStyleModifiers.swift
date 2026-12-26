// the style-folding modifiers every view shares: the class on the element, and
// the rule in the sheet, from one declaration.
//
// a `Style` is addressed by the hash of its own declarations (`.w-<8 base36>`),
// so the two halves have to arrive together: the class token on the element that
// renders, and the style itself recorded by the document's render walk. either
// half alone is a defect — a class with no rule renders an unstyled element, and
// a rule no class names ships bytes that match nothing.
//
// both halves ride ONE attribute, `ElementAttribute.styled(style)`: `plainPair`
// spells its `class="w-…"` and the walk's `harvestClasses` records the same
// style's rule. the two cannot drift, because there is no second node to keep in
// step — and a chain folds in place, so `.padding(_:).background(_:)` is one
// `Style` with two declarations, one class token, one rule.
//
// the in-place fold is ``ViewNode/adding(attributes:controls:)``'s: a `.styled`
// appended onto a bag whose last entry is `.styled` replaces that entry with the
// concatenation (`ElementAttribute.folding`). a style carrying branches never
// folds — its `:hover`/`@media` rule would then cover declarations the caller did
// not scope — so the two attributes stand and the merge path joins their tokens
// into one `class=`, which is two rules, both addressed, and still correct css.
//
// `styleScope` is the other door and keeps the sibling catalog: it declares the
// rules a subtree *might* address, without naming any of them on an element. the
// catalog rides beside the element rather than around it, which is deliberate. a
// `.styleScope` *wrapping* an element makes the scope the node's root, and the
// next modifier that appends an attribute to a scope root — `.class`, `.id`,
// `.attribute`, any control binding — settles by wrapping the content in a
// `.rawRender` node: the element would then render one level down, inside a
// closure, and a catalog around it is one node further from the bytes. a catalog
// that is a *sibling* leaves the content's own root where it was — the element
// takes the attribute in place. the harvest is document-wide, so a catalog beside
// the element compiles exactly as one around it would.
//
// this file is part of the wire leaf, so it is embedded-legal by construction:
// no foundation, no key-path literals, no `String.contains` with a variable
// needle, and no stored existential — ``ViewNode/buttonStyle(_:)`` and its
// siblings resolve a `some` parameter at the call site and store only the
// tokens or the compile-time literal it produced.

// MARK: - the folding door

extension ViewNode {
	/// declare `style` on this view: its class token on the element, its rule in
	/// the sheet.
	///
	/// one attribute carries both halves. `.styled` writes `class="w-…"` and
	/// nothing inline, and the walk that writes it records the declarations, so
	/// a document compiles the rule into `@layer host` from the same pass.
	///
	/// a second fold onto the same element replaces that attribute with the
	/// concatenated `Style`, so `.padding(_:).background(_:)` is ONE rule
	/// carrying two declarations rather than two rules carrying one each — and
	/// the element's class token is the merged one, so nothing names a rule the
	/// sheet does not carry.
	public consuming func styled(_ style: Style) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.styled(style)])
	}

	/// declare a whole catalog: every style the scope type can render.
	///
	/// the catalog is a compile-time fact about the type, so this is how a
	/// component or a page ships the rules for branches it did not take today —
	/// a hydrated island addresses classes the first response already carried.
	///
	/// no class is written: a catalog is the rules a subtree *might* address, and
	/// only the elements that name a token get one. use ``styled(_:)`` for the
	/// element that actually renders a style.
	public consuming func styleScope<Scope: StyleScope>(_ scope: Scope.Type) -> ViewNode {
		let node = self
		_ = consume self
		return Self.catalog(Scope.allStyles, around: node)
	}

	/// declare a list of styles around this view — the same catalog door.
	public consuming func styleScope(_ styles: [Style]) -> ViewNode {
		let node = self
		_ = consume self
		return Self.catalog(styles, around: node)
	}

	/// contribute a class token the sheet already declares.
	///
	/// no rule is harvested, because there is nothing to harvest: the sheet
	/// declares the class, and the element only has to name it.
	public consuming func sheetClass(_ token: some SheetClassToken) -> ViewNode {
		sheetClasses([token.cssClass])
	}

	/// contribute several sheet-declared class tokens, in order.
	public consuming func sheetClasses(_ tokens: [String]) -> ViewNode {
		guard !tokens.isEmpty else { return self }
		let bag = tokens.map { ElementAttribute.class(ClassName($0)) }
		let node = self
		_ = consume self
		return node.adding(attributes: bag)
	}

	// MARK: control appearances

	/// contribute a button style's control classes to this view's root element.
	///
	/// the wire protocol carries ``ControlClass`` tokens for the reason the sheet
	/// does: a class the sheet never declares is unrepresentable, so this door
	/// cannot ship one.
	public consuming func buttonStyle(_ style: some ButtonStyle) -> ViewNode {
		controlClasses(style.staticClassBytes, style.controlClasses)
	}

	/// contribute a concrete button style token's control classes — the
	/// overload a runtime choice (`active ? .primary : .secondary`) infers
	/// against, because the parameter names one type rather than an opaque one.
	public consuming func buttonStyle(_ style: ButtonStyleToken) -> ViewNode {
		controlClasses(style.staticClassBytes, style.controlClasses)
	}

	/// contribute a toggle style's control classes.
	public consuming func toggleStyle(_ style: some ToggleStyle) -> ViewNode {
		controlClasses(style.staticClassBytes, style.controlClasses)
	}

	/// contribute a picker style's control classes.
	public consuming func pickerStyle(_ style: some PickerStyle) -> ViewNode {
		controlClasses(style.staticClassBytes, style.controlClasses)
	}

	/// contribute a progress style's control classes.
	public consuming func progressViewStyle(_ style: some ProgressViewStyle) -> ViewNode {
		controlClasses(style.staticClassBytes, style.controlClasses)
	}

	/// the class attribute a control style contributes: its compile-time literal
	/// when the conformer spells one, else the token list.
	///
	/// `nil` is the third-party door — a conformer that does not project its
	/// tokens keeps working — and the two roads write one attribute, so a built-in
	/// style no longer builds `[String]` from `[ControlClass]` to get here.
	private consuming func controlClasses(_ bytes: StaticString?, _ tokens: [ControlClass]) -> ViewNode {
		let node = self
		_ = consume self
		guard let bytes else { return node.sheetClasses(tokens.map { $0.cssClass }) }
		return node.adding(attributes: [.staticClass(bytes)])
	}

	/// set the control's size on the sheet's scale.
	///
	/// `.sm` and `.lg` are the two steps the sheet declares a class for. `.md` is
	/// the sheet's own default and `.xl` has no control rule at all, so both emit
	/// nothing: a class no rule styles is the defect this vocabulary removed.
	///
	/// the class is a sheet-declared literal (``ControlSize/staticButtonSizeClass``),
	/// so it rides `.staticSheetClass` — the door that is a design-system fact by
	/// construction, which is exactly what the `.sheetClass` spelling it replaces
	/// meant.
	public consuming func controlSize(_ size: ControlSize) -> ViewNode {
		let node = self
		_ = consume self
		guard let bytes = size.staticButtonSizeClass else { return node }
		return node.adding(attributes: [.staticSheetClass(bytes)])
	}

	// MARK: identity

	/// name this view as a patchable region: the id a fragment update replaces.
	///
	/// the id is the target's own answer to "what id do I render", so the id a
	/// patch names and the id the markup ships cannot drift.
	///
	/// `.id(_:)` dispatches the spelling: a target whose `idToken` is the
	/// standard `i-<8 base36>` mint settles on the 8-byte token door and derives
	/// the spelling where the tag is written, while a readable target
	/// (``LiteralDOMTarget``, a `FieldID`) keeps the spelling it declares.
	public consuming func region(_ target: some DOMTarget) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.id(target)])
	}

	/// name this view as an in-page anchor: the `id` a `#fragment` scrolls to.
	///
	/// the slug renders verbatim, because a url fragment has to be able to name
	/// it without decoding; the minted identity of ``region(_:)`` is deliberately
	/// not a link target. the parameter is the ``AnchorScope`` protocol, so a
	/// scope that is not a ``DOMTarget`` is still a first-class anchor.
	public consuming func anchor(_ target: some AnchorScope) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.anchor(target)])
	}

	/// name this view with a declaration-site element id — the local pair
	/// identity a label and its control share.
	public consuming func elementID(_ id: ElementID) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.id(id)])
	}

	/// name this view for a gate: `data-testid` beside the opaque id.
	///
	/// the id stays obfuscated, so a selector a test or a smoke gate addresses has
	/// one readable spelling that does not move when the token does.
	public consuming func testHook(_ hook: some TestHook) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.testHook(hook)])
	}

	// MARK: the escape hatch

#if !hasFeature(Embedded)
	/// one css declaration inline, on the element.
	///
	/// this is the deliberate exception to the folding rule: a value a build
	/// cannot enumerate — a measured pixel offset, a percentage from data, a
	/// `calc()` a caller composed — has no class token to name it, so it cannot
	/// be a harvested rule. keeping the door explicit is what lets a reader
	/// assume every other style modifier folds: an inline `style=` in the
	/// framework's own output comes from here.
	public consuming func dynamicStyle(_ property: CSSProperty, _ value: String) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.style(property, value)])
	}
#endif
}

// MARK: - the catalog

extension ViewNode {
	/// `node` with a style catalog beside it: the same bytes, plus the rules.
	///
	/// the catalog renders nothing, so appending it is pure harvest. an empty
	/// list adds no node at all, and a node with no arena is returned as it came
	/// — a catalog for content that does not exist has nothing to name.
	///
	/// this is the `styleScope` door's shape, not `styled`'s: a catalog is the
	/// rules a subtree *might* address, so it names no element and needs a node
	/// of its own. `styled` needs none — its attribute carries the class and the
	/// rule together.
	private static func catalog(_ styles: [Style], around node: ViewNode) -> ViewNode {
		guard !styles.isEmpty, !node.isEmpty else { return node }
		var grouped = ViewNode.group([node, ViewNode.styleScope(styles, children: .empty)])
		// the catalog writes no bytes and the group copies no identity: the id a
		// control routes under has to travel past both.
		grouped.stableID = node.stableID
		return grouped
	}
}

// MARK: - the view doors

extension View {
	/// declare `style` on this view — the door a modifier body calls.
	public consuming func styled(_ style: Style) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(style)
	}

	/// declare a whole catalog around this view.
	public consuming func styleScope<Scope: StyleScope>(_ scope: Scope.Type) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styleScope(scope)
	}

	/// declare a list of styles around this view.
	public consuming func styleScope(_ styles: [Style]) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styleScope(styles)
	}

	/// contribute a sheet-declared class token.
	public consuming func sheetClass(_ token: some SheetClassToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.sheetClass(token)
	}

	/// set the control's size on the sheet's scale.
	public consuming func controlSize(_ size: ControlSize) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.controlSize(size)
	}

	/// name this view as a patchable region.
	public consuming func region(_ target: some DOMTarget) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.region(target)
	}

	/// name this view as an in-page anchor.
	public consuming func anchor(_ target: some AnchorScope) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.anchor(target)
	}

	/// name this view with a declaration-site element id.
	public consuming func elementID(_ id: ElementID) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.elementID(id)
	}

	/// name this view for a gate: `data-testid` beside the opaque id.
	public consuming func testHook(_ hook: some TestHook) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.testHook(hook)
	}

#if !hasFeature(Embedded)
	/// one inline declaration — the escape hatch for a value no class can name.
	public consuming func dynamicStyle(_ property: CSSProperty, _ value: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(property, value)
	}
#endif
}
