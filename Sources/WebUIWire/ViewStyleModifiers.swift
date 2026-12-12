// the style-folding modifiers every view shares: the class on the element, and
// the rule in the sheet, from one declaration.
//
// a `Style` is addressed by the hash of its own declarations (`.w-<8 base36>`),
// so the two halves have to arrive together: the class token on the element that
// renders, and the style itself in a `.styleScope` node the document's render
// walk harvests. either half alone is a defect — a class with no rule renders an
// unstyled element, and a rule no class names ships bytes that match nothing.
//
// the order in ``ViewNode/styled(_:)`` is therefore load-bearing: the attribute
// settles onto the element first, and the catalog is attached to *that* node
// second. a catalog attached first would put the class on the scope node, which
// writes no bytes at all.
//
// the catalog rides beside the element rather than around it, and that is a
// deliberate correction to the obvious composition. a `.styleScope` *wrapping* an
// element makes the scope the node's root, and the next modifier that appends an
// attribute to a scope root — `.class`, `.id`, `.attribute`, any control binding —
// settles by wrapping the content in a `.rawRender` node, whose closure renders
// through the non-harvesting `renderChunk` door: the rule would then never be
// recorded, and `.padding(.four).onClick(…)` would ship the class with no rule
// behind it. a catalog that is a *sibling* leaves the content's own root where it
// was — the element takes the attribute in place — so no later modifier can hide
// the rule. the harvest is document-wide, so a catalog beside the element
// compiles exactly as one around it would.
//
// this file is part of the wire leaf, so it is embedded-legal by construction:
// no foundation, no key-path literals, no `String.contains` with a variable
// needle, and no stored existential — ``ViewNode/buttonStyle(_:)`` and its
// siblings resolve a `some` parameter at the call site and store only the
// `String` tokens it produced.

// MARK: - the folding door

extension ViewNode {
	/// declare `style` on this view: its class token on the element, its rule in
	/// the sheet.
	///
	/// both halves are required, and the order is the whole implementation:
	///
	/// 1. the class token settles onto the element the content renders (the
	///    attribute half — `.class(ClassName(style.token.cssClass))` writes
	///    `class="w-…"` and nothing inline);
	/// 2. the style rides a `.styleScope` catalog attached to that node (the rule
	///    half — the catalog renders no bytes, and the document's fused walk
	///    compiles the rule into `@layer host`).
	///
	/// a second fold onto the same element merges into the rule already there
	/// when the node is the single-style catalog a previous fold attached: the
	/// declarations concatenate in call order and the element's class token is
	/// re-minted, so `.padding(.four).background(.primary)` is ONE rule carrying
	/// two declarations rather than two rules carrying one each. a style that
	/// carries branches (a `:hover`, a `@media`) never merges — its branches
	/// would have to apply to declarations the caller did not scope.
	public consuming func styled(_ style: Style) -> ViewNode {
		let node = self
		_ = consume self
		if let merged = Self.mergedCatalog(of: node, folding: style) { return merged }
		let attributed = node.adding(attributes: [.class(ClassName(style.token.cssClass))])
		return Self.catalog([style], around: attributed)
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
		sheetClasses(style.controlClasses.map { $0.cssClass })
	}

	/// contribute a toggle style's control classes.
	public consuming func toggleStyle(_ style: some ToggleStyle) -> ViewNode {
		sheetClasses(style.controlClasses.map { $0.cssClass })
	}

	/// contribute a picker style's control classes.
	public consuming func pickerStyle(_ style: some PickerStyle) -> ViewNode {
		sheetClasses(style.controlClasses.map { $0.cssClass })
	}

	/// contribute a progress style's control classes.
	public consuming func progressViewStyle(_ style: some ProgressViewStyle) -> ViewNode {
		sheetClasses(style.controlClasses.map { $0.cssClass })
	}

	/// set the control's size on the sheet's scale.
	///
	/// `.sm` and `.lg` are the two steps the sheet declares a class for. `.md` is
	/// the sheet's own default and `.xl` has no control rule at all, so both emit
	/// nothing: a class no rule styles is the defect this vocabulary removed.
	public consuming func controlSize(_ size: ControlSize) -> ViewNode {
		switch size {
		case .sm:
			return sheetClass(ControlClass.buttonSmall)
		case .lg:
			return sheetClass(ControlClass.buttonLarge)
		case .md, .xl:
			return self
		}
	}

	// MARK: identity

	/// name this view as a patchable region: the id a fragment update replaces.
	///
	/// the token is minted by the target's declaration, so the id a patch names
	/// and the id the markup ships cannot drift.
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
}

// MARK: - the catalog

extension ViewNode {
	/// `node` with a style catalog beside it: the same bytes, plus the rules.
	///
	/// the catalog renders nothing, so appending it is pure harvest. an empty
	/// list adds no node at all, and a node with no arena is returned as it came
	/// — a catalog for content that does not exist has nothing to name.
	private static func catalog(_ styles: [Style], around node: ViewNode) -> ViewNode {
		guard !styles.isEmpty, !node.isEmpty else { return node }
		var grouped = ViewNode.group([node, ViewNode.styleScope(styles, children: .empty)])
		// the catalog writes no bytes and the group copies no identity: the id a
		// control routes under has to travel past both.
		grouped.stableID = node.stableID
		return grouped
	}

	/// fold `style` into the single-style catalog a previous fold attached, or `nil`.
	///
	/// the accepted shape is exact: the node's last arena node is a bare catalog
	/// holding one branchless style, and the node's first arena node carries that
	/// style's token. that is what ``styled(_:)`` produces, so a chain merges with
	/// itself and nothing else — a component's multi-style catalog, or a styled
	/// node someone else built, is left alone and the caller stacks a second
	/// catalog instead (two rules, still correct css).
	///
	/// the merge rebuilds rather than mutates: a `ViewNode` shares its chunk on
	/// copy, so rewriting one in place would change the bytes a named binding
	/// already renders.
	private static func mergedCatalog(of node: ViewNode, folding style: Style) -> ViewNode? {
		guard style.branches.isEmpty, !node.isEmpty, let chunk = node.chunk else { return nil }
		let payload = chunk.snapshot()
		let last = payload.nodes.count - 1
		guard payload.rootFirst == 0, last >= 1 else { return nil }
		guard case .styleScope(let styles, let firstChild, let lastChild, let next) = payload.nodes[last] else {
			return nil
		}
		guard styles.count == 1, firstChild == ArenaNode.none, next == ArenaNode.none else { return nil }
		let existing = styles[0]
		guard existing.branches.isEmpty else { return nil }
		let merged = Style(existing.declarations + style.declarations)
		var nodes = payload.nodes
		guard rewritingClassToken(&nodes, at: 0, from: existing.token.cssClass, to: merged.token.cssClass) else {
			return nil
		}
		nodes[last] = .styleScope([merged], firstChild: firstChild, lastChild: lastChild, next: next)
		let rebuilt = ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: payload.rootFirst, rootLast: payload.rootLast))
		return ViewNode(chunk: rebuilt, stableID: node.stableID)
	}

	/// replace one class token in the bag of the element at `index`, or in the
	/// chunk a `.subArena` there links to.
	///
	/// returns `false` when the node is not an element carrying `from`: the merge
	/// then declines, and the caller stacks a second catalog — two rules instead
	/// of one, which is still correct css and never a dangling token.
	private static func rewritingClassToken(
		_ nodes: inout [ArenaNode],
		at index: Int,
		from: String,
		to: String
	) -> Bool {
		guard index >= 0, index < nodes.count else { return false }
		switch nodes[index] {
		case .element(let tag, let isVoid, var attrs, let controls, let firstChild, let lastChild, let next):
			guard let slot = attrs.firstIndex(where: { attribute in
				guard case .class(let name) = attribute else { return false }
				return name.value == from
			}) else { return false }
			attrs[slot] = .class(ClassName(to))
			nodes[index] = .element(
				tag: tag,
				void: isVoid,
				attrs: attrs,
				controls: controls,
				firstChild: firstChild,
				lastChild: lastChild,
				next: next
			)
			return true
		case .subArena(let sub, let next):
			let payload = sub.snapshot()
			guard payload.rootFirst >= 0, Int(payload.rootFirst) < payload.nodes.count else { return false }
			var inner = payload.nodes
			guard rewritingClassToken(&inner, at: Int(payload.rootFirst), from: from, to: to) else { return false }
			let rebuilt = ArenaChunk(ChunkPayload(nodes: inner, rootFirst: payload.rootFirst, rootLast: payload.rootLast))
			nodes[index] = .subArena(rebuilt, next: next)
			return true
		default:
			return false
		}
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

	/// one inline declaration — the escape hatch for a value no class can name.
	public consuming func dynamicStyle(_ property: CSSProperty, _ value: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(property, value)
	}
}
