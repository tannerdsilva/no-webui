import Logging

// MARK: - View Modifier Methods

extension ViewNode {
	/// apply several inline declarations in emit order.
	///
	/// the batch door of ``ViewNode/dynamicStyle(_:_:)``: a modifier that emits
	/// a multi-declaration inline style keeps one spelling for every site, so an
	/// inline `style=` in the framework's output is always one of these two
	/// calls and never a hand-built attribute.
	fileprivate func dynamicStyles(_ declarations: [(property: CSSProperty, value: String)]) -> ViewNode {
		var node = self
		for declaration in declarations {
			node = node.dynamicStyle(declaration.property, declaration.value)
		}
		return node
	}

	/// opt this element into the event delegator's drop-passthrough walk: an
	/// event this node does not claim falls through to the nearest ancestor
	/// carrying `data-drop-passthrough`.
	public consuming func dropPassthrough() -> ViewNode {
		adding(attributes: [.behavior(name: ClientAttribute.dropPassthrough.name.description, value: "")])
	}
}

extension View {

	// MARK: - Typography
	public consuming func fontFamily(_ family: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.fontFamily, family)
	}
	public consuming func textAlign(_ alignment: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.textAlign, alignment)
	}
	public func textAlign(_ alignment: TextAlignment) -> ViewNode {
		textAlign(alignment.rawValue)
	}

	// MARK: - Spacing
	/// one numeric spacing step all round: `padding: var(--space-N);`.
	///
	/// ``Space`` carries every step, so a layout that needs `--space-7` or a
	/// multiple of the base unit keeps a typed door the scale-only token could
	/// not offer. a sheet step settles from the static table — no array, no hash
	/// pass — and an off-scale step builds its one style on the spot.
	public consuming func padding(_ space: Space) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.padding(space))
	}

	// MARK: - Edge Spacing
	/// one step on one side: `padding-left: var(--space-N);`.
	///
	/// `space` defaults to `4`, the step the no-argument `.padding()` uses, so
	/// `.padding(.top)` is the one-sided spelling of it.
	public consuming func padding(_ edge: Edge, _ space: Space = 4) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("padding-\(edge.cssName)"), space.cssText)
	}

	// MARK: - Fill
	/// make this view occupy all remaining space of a flex/grid parent: grow
	/// on the main axis, shrink below content size, stretch across the cross
	/// axis, and drop the flex min-size floors so a large child (a textarea,
	/// a table) scrolls the parent instead of blowing it open.
	/// the layout primitives (`VStack`, `HStack`, `ScrollView`) are
	/// content-sized by default — this is the explicit opt-in to filling.
	public consuming func fill() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyles([
			(.flex, "1 1 0%"),
			(.custom("min-width"), "0"),
			(.custom("min-height"), "0"),
			(.custom("align-self"), "stretch"),
		])
	}

	/// stretch across the parent's cross axis without growing on the main
	/// axis — the fixed-size counterpart of ``fill()`` (a 220px sidebar that
	/// still spans the row's full height, a header bar that spans the width).
	public consuming func stretch() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyles([
			(.custom("align-self"), "stretch"),
			(.custom("min-width"), "0"),
			(.custom("min-height"), "0"),
		])
	}

	// MARK: - Visibility
	public consuming func showIf(_ condition: Bool) -> ViewNode {
		let node = viewNode
		_ = consume self
		return condition ? node : node.dynamicStyle(.display, "none")
	}

	// MARK: - HTML Attributes
	public consuming func id(_ id: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.id(id)])
	}
	public consuming func `class`(_ name: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.class(ClassName(name))])
	}
	public consuming func attribute(_ key: String, _ value: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.custom(name: key, value: value)])
	}

	// MARK: Drop Passthrough

	/// opt this view's element into the event delegator's drop-passthrough
	/// walk: an event this control does not claim falls through to the nearest
	/// ancestor carrying `data-drop-passthrough`.
	public consuming func dropPassthrough() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.behavior(name: ClientAttribute.dropPassthrough.name.description, value: "")])
	}

	// MARK: - Wave-4 Event Deck (W4.1)
	//
	// one typed modifier per deck event, in the spelling convention above. the
	// handler receives an `EventData` whose typed payload decodes through the
	// accessors in `EventHandling.swift` (`event.pointer()`, `event.drag()`,
	// `event.paste()`, ...) — the magic strings are retired for these events.

	// MARK: pointer

	// MARK: touch

	// MARK: drag & drop

	// MARK: clipboard

	// MARK: wheel & scroll

	// MARK: misc

	// MARK: media
}

// MARK: - SwiftUI Modifier Methods
//
// the SwiftUI spellings, each settling onto the content's own node through the
// same `adding(attributes:)` door every 1.x modifier uses, so a chain costs no
// wrapper type and the bytes are the ones the existing `style` vocabulary
// already emits.
//
// two names were already taken and keep their 1.x declaration: `cornerRadius(_
// radius: String)` gains the token overload beside it, and `disabled(_:)` /
// `hidden()` are the 1.x presence-attribute doors (they emit the html
// attribute, not a css rule), so no second spelling of them exists here.

extension View {
	/// a fixed and/or bounded size, with the content's placement inside it.
	///
	/// the width and height families are inline declarations, so a frame costs
	/// no class and no generated rule. `alignment` is emitted only when it is
	/// not `.center`: SwiftUI's default placement is already the css default
	/// for a centred flex line, and the two flex properties are inert on a
	/// block box — so a non-centre alignment declares the flex container it
	/// means (`display: flex`) instead of shipping properties nothing applies.
	public consuming func frame(
		width: CSSLength? = nil,
		height: CSSLength? = nil,
		minWidth: CSSLength? = nil,
		maxWidth: CSSLength? = nil,
		minHeight: CSSLength? = nil,
		maxHeight: CSSLength? = nil,
		alignment: Alignment = .center
	) -> ViewNode {
		var declarations: [(property: CSSProperty, value: String)] = []
		if let width { declarations.append((.width, width.cssText)) }
		if let height { declarations.append((.height, height.cssText)) }
		if let minWidth { declarations.append((.custom("min-width"), minWidth.cssText)) }
		if let maxWidth { declarations.append((.maxWidth, maxWidth.cssText)) }
		if let minHeight { declarations.append((.custom("min-height"), minHeight.cssText)) }
		if let maxHeight { declarations.append((.custom("max-height"), maxHeight.cssText)) }
		if alignment != .center {
			declarations.append((.display, "flex"))
			declarations.append((.alignItems, alignment.alignItems))
			declarations.append((.custom("justify-content"), alignment.justifyContent))
		}
		let node = viewNode
		_ = consume self
		return node.dynamicStyles(declarations)
	}

	/// the token form of `backgroundColor`: `background-color: var(--color-…);`,
	/// as a harvested rule the element names by class.
	public consuming func background(_ token: ColorToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.background(token))
	}

	/// the SwiftUI spelling of `foregroundColor(_:)`: `color: var(--color-…);`,
	/// as a harvested rule the element names by class.
	public consuming func foregroundStyle(_ token: ColorToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.foreground(token))
	}

	/// one of SwiftUI's named text styles, as the sheet's size (and weight or family) tokens.
	///
	/// the three declarations ride one rule, so a page of headings carries one
	/// class per style rather than three inline declarations per heading.
	public consuming func font(_ style: TextStyle) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.font(style))
	}

	/// a named text style at an explicit weight step — the weight the sheet
	/// declares, not a numeric one, so the rule keeps following the theme.
	public consuming func font(_ style: TextStyle, weight: FontWeightToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.fontSize(style.sizeToken), .fontWeight(weight)]))
	}

	/// the type scale's weight step, as the numeric `font-weight` the sheet compares against.
	public consuming func fontWeight(_ weight: FontWeight) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.fontWeight, weight.rawValue)
	}

	/// `font-weight: 700;` — the sheet's bold step.
	public consuming func bold() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.fontWeight, FontWeight.bold.rawValue)
	}

	/// `font-style: italic;`.
	public consuming func italic() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("font-style"), "italic")
	}

	/// the sheet's monospace family: `font-family: var(--font-mono);`.
	public consuming func monospaced() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.fontFamily, "var(--font-mono)")
	}

	/// `font-variant-numeric: tabular-nums;` — swiftui's monospaced-digit
	/// modifier: fixed-width figures, so a counter or a clock does not jitter
	/// as its digits change. one declaration, folded into the style's rule.
	public consuming func monospacedDigit() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.fontVariantNumeric(.tabularNums)]))
	}

	/// one spacing step all round: `padding: var(--space-4);` — SwiftUI's `.padding()`.
	public consuming func padding() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.padding(Space(4)))
	}

	/// one step on both sides of an axis: two longhand declarations, in one bag.
	public consuming func padding(_ axis: SpacingAxis, _ space: Space = 4) -> ViewNode {
		let first: Edge
		let second: Edge
		switch axis {
		case .horizontal:
			first = .left
			second = .right
		case .vertical:
			first = .top
			second = .bottom
		}
		let node = viewNode
		_ = consume self
		return node.dynamicStyles([
			(.custom("padding-\(first.cssName)"), space.cssText),
			(.custom("padding-\(second.cssName)"), space.cssText),
		])
	}

	/// `opacity: 0.5;` — clamped to `0...1`, because a value outside it is not a
	/// state css can show (both ends are already transparent).
	public consuming func opacity(_ value: Double) -> ViewNode {
		let clamped = Swift.min(Swift.max(value, 0), 1)
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("opacity"), Self.cssNumber(clamped))
	}

	/// a corner radius from the sheet's `--radius-*` scale.
	public consuming func cornerRadius(_ token: RadiusToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(SingleTokenStyles.cornerRadius(token))
	}

	/// layer `content` over this view at `alignment`.
	///
	/// the host is a positioned box (`position: relative`) holding the content
	/// and one absolutely-positioned layer, so the overlay follows its content
	/// instead of the nearest positioned ancestor — which is what SwiftUI's
	/// `.overlay` means. the layer is one plain `div` with the placement
	/// inline; there is no generated class, so a page that never overlays
	/// ships no bytes for it.
	public func overlay(
		alignment: Alignment = .center,
		@ViewBuilder content: () -> ViewNode
	) -> ViewNode {
		let layered = content()
		let layer = Element(.div) { layered }.viewNode.dynamicStyles(Self.overlayInsets(alignment))
		let host = Element(.div) {
			viewNode
			layer
		}.viewNode
		return host.dynamicStyle(.custom("position"), "relative")
	}

	/// the SwiftUI spelling of `.onClick`: a tap re-renders the page.
	public func onTapGesture(perform action: @escaping RefreshAction) -> ViewNode {
		onClick(perform: action)
	}

	/// one double without a trailing `.0`: `opacity: 1;`, not `opacity: 1.0;`.
	private static func cssNumber(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}

	/// the absolute-placement declarations one alignment means, in emit order.
	private static func overlayInsets(_ alignment: Alignment) -> [(property: CSSProperty, value: String)] {
		var bag: [(property: CSSProperty, value: String)] = [(.custom("position"), "absolute")]
		switch alignment {
		case .center:
			bag.append((.custom("top"), "50%"))
			bag.append((.custom("left"), "50%"))
			bag.append((.custom("transform"), "translate(-50%, -50%)"))
		case .top:
			bag.append((.custom("top"), "0"))
			bag.append((.custom("left"), "50%"))
			bag.append((.custom("transform"), "translateX(-50%)"))
		case .bottom:
			bag.append((.custom("bottom"), "0"))
			bag.append((.custom("left"), "50%"))
			bag.append((.custom("transform"), "translateX(-50%)"))
		case .leading:
			bag.append((.custom("top"), "50%"))
			bag.append((.custom("left"), "0"))
			bag.append((.custom("transform"), "translateY(-50%)"))
		case .trailing:
			bag.append((.custom("top"), "50%"))
			bag.append((.custom("right"), "0"))
			bag.append((.custom("transform"), "translateY(-50%)"))
		case .topLeading:
			bag.append((.custom("top"), "0"))
			bag.append((.custom("left"), "0"))
		case .topTrailing:
			bag.append((.custom("top"), "0"))
			bag.append((.custom("right"), "0"))
		case .bottomLeading:
			bag.append((.custom("bottom"), "0"))
			bag.append((.custom("left"), "0"))
		case .bottomTrailing:
			bag.append((.custom("bottom"), "0"))
			bag.append((.custom("right"), "0"))
		}
		return bag
	}
}

// MARK: - SwiftUI Effects, Type Control & Presentation (F2)
//
// the twenty-one modifiers this slice adds, each settling onto the content's
// own node through the same `adding(attributes:)` door every other modifier
// uses, so a chain costs no wrapper type and the content's bytes are still
// there underneath.
//
// two rules shape them:
//
// - no new css class. the sheet is the vocabulary: a modifier may reuse a
//   class it already declares (`modal-overlay`, `modal`, `popover`,
//   `context-menu`, `alert`, `navbar`) or emit an inline declaration built from
//   the typed tokens, never a class the sheet would not style.
// - `offset`, `scaleEffect` and `rotationEffect` write the independent css
//   transform properties (`translate`, `scale`, `rotate`) rather than one
//   `transform` shorthand: the three compose in one element, where a second
//   `transform` declaration would silently replace the first.

/// the shape a ``View/clipShape(_:)`` clips its content to.
///
/// the sheet has no clip vocabulary, so the cases are the css `clip-path`
/// functions their names mean; the rounded rectangle takes a ``RadiusToken``, so
/// the corner is the sheet's own step rather than a number this enum invents.
public enum ClipShape: Sendable, Hashable {
	/// `clip-path: circle(50%)`.
	case circle
	/// `clip-path: ellipse(50% 50%)`.
	case ellipse
	/// `clip-path: inset(0 round var(--radius-full))` — the pill.
	case capsule
	/// `clip-path: inset(0 round var(--radius-…))` — a rounded rectangle at a scale step.
	case roundedRect(RadiusToken)

	/// the `clip-path` value this shape emits.
	public var clipPath: String {
		switch self {
		case .circle: return "circle(50%)"
		case .ellipse: return "ellipse(50% 50%)"
		case .capsule: return "inset(0 round var(--radius-full))"
		case .roundedRect(let token): return "inset(0 round var(\(token.cssVariable)))"
		}
	}
}

extension View {
	// MARK: - Colour, shape & effects

	/// the control tint: `accent-color: var(--color-…);`.
	///
	/// the one declaration a browser paints a checked checkbox, a range's filled
	/// track and a text selection's caret from, so a control inherits the token
	/// instead of a colour literal.
	public consuming func tint(_ token: ColorToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("accent-color"), "var(\(token.cssVariable))")
	}

	/// clip this view to `shape` — one `clip-path` declaration.
	public consuming func clipShape(_ shape: ClipShape) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("clip-path"), shape.clipPath)
	}

	/// a drop shadow: `box-shadow: <x> <y> <radius> var(--color-…);`.
	///
	/// the offsets and the blur are px because the sheet names no scale for
	/// them; the colour is a token, so the shadow follows the theme. defaults
	/// put a four-pixel blur straight down at the border colour — the sheet's
	/// own elevation, spelled by hand.
	public consuming func shadow(
		color: ColorToken = .borderStrong,
		radius: Int = 4,
		x: Int = 0,
		y: Int = 0
	) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.shadow(x: x, y: y, blur: radius, color: color)]))
	}

	/// one of the sheet's four `--shadow-*` elevation steps, as a harvested rule.
	public consuming func shadow(_ token: ShadowToken) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.styled(Style([.shadow(token)]))
	}

	/// a gaussian blur: `filter: blur(<radius>px);`.
	public consuming func blur(radius: Int) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("filter"), "blur(\(radius)px)")
	}

	/// a solid border in a token colour: `border: <width> solid var(--color-…);`.
	///
	/// the width is an `Int` so the two steps the sheet declares are the ones a
	/// caller asks for — `1` emits `var(--border-width)`, `2` emits
	/// `var(--border-width-2)`, and anything else is the px length it says.
	public consuming func border(_ token: ColorToken, width: Int = 1) -> ViewNode {
		let node = viewNode
		_ = consume self
		let step: BorderWidth
		switch width {
		case 1: step = .hairline
		case 2: step = .thick
		default: step = .px(width)
		}
		return node.styled(Style([.border(step, color: token)]))
	}

	// MARK: - Type control

	/// clamp the text to `limit` lines — the `-webkit-line-clamp` box.
	///
	/// `nil` is swiftui's "no limit" and emits nothing at all; a number declares
	/// the clamp box the browser paints, with `overflow: hidden` so the clipped
	/// line does not bleed. the display is part of the clamp, so a view that also
	/// sets `display` should say which one wins — css keeps the last.
	public consuming func lineLimit(_ limit: Int?) -> ViewNode {
		guard let limit else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.dynamicStyles([
			(.display, "-webkit-box"),
			(.custom("-webkit-box-orient"), "vertical"),
			(.custom("-webkit-line-clamp"), "\(limit)"),
			(.overflow, "hidden"),
		])
	}

	/// the alignment of a text block's wrapped lines: `text-align: …;`.
	///
	/// the swiftui spelling of `textAlign(_:)`, which is the 1.x name for the
	/// same declaration.
	public consuming func multilineTextAlignment(_ alignment: TextAlignment) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.textAlign, alignment.rawValue)
	}

	/// whether a reader may select this view's text: `user-select: text|none;`.
	public consuming func textSelection(_ enabled: Bool = true) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("user-select"), enabled ? "text" : "none")
	}

	/// size this view to its content on the named axes, keeping a flex parent
	/// from growing or shrinking it — `width/height: max-content` plus
	/// `flex-shrink: 0`.
	///
	/// both axes false is the view itself: no declaration, no node.
	public consuming func fixedSize(horizontal: Bool = false, vertical: Bool = false) -> ViewNode {
		guard horizontal || vertical else { return viewNode }
		var declarations: [(property: CSSProperty, value: String)] = []
		if horizontal { declarations.append((.width, "max-content")) }
		if vertical { declarations.append((.height, "max-content")) }
		declarations.append((.custom("flex-shrink"), "0"))
		let node = viewNode
		_ = consume self
		return node.dynamicStyles(declarations)
	}

	// MARK: - Geometry

	/// a visual offset that does not move the layout: `translate: <x>px <y>px;`.
	///
	/// the independent `translate` property, not `transform`: it composes with
	/// `scaleEffect` and `rotationEffect` on the same element.
	public consuming func offset(x: Int = 0, y: Int = 0) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("translate"), "\(x)px \(y)px")
	}

	/// the stacking order inside the parent's stacking context: `z-index: <n>;`.
	public consuming func zIndex(_ value: Int) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("z-index"), "\(value)")
	}

	/// a uniform scale: `scale: <factor>;`.
	public consuming func scaleEffect(_ factor: Double) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("scale"), Self.cssNumber(factor))
	}

	/// a rotation in degrees: `rotate: <degrees>deg;`.
	public consuming func rotationEffect(_ degrees: Double) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.dynamicStyle(.custom("rotate"), "\(Self.cssNumber(degrees))deg")
	}

	// MARK: - Accessibility

	/// the accessible name of a view whose visible content is not its name:
	/// `aria-label="…"`.
	public consuming func accessibilityLabel(_ text: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria([.label(text)])])
	}

	/// hide this subtree from assistive technology: `aria-hidden="true"`.
	///
	/// `false` ships no attribute at all — absence is "not hidden", and the
	/// framework's other aria doors keep the same rule.
	public consuming func accessibilityHidden(_ hidden: Bool = true) -> ViewNode {
		guard hidden else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria([.hidden(.yes)])])
	}

	// MARK: - Presentation

	/// present `content` in a modal overlay while `isPresented` is true.
	///
	/// the host is the sheet's own modal pair: a `modal-overlay` (the scrim and
	/// the centring grid) holding one `modal` card. the wrapped view always
	/// renders — a sheet is presented *over* it, not instead of it — and a false
	/// binding emits the wrapped view alone, so a page that never presents a
	/// sheet ships no overlay bytes.
	///
	/// server-rendered, with no client script: the overlay is present exactly
	/// when the binding is true at render time. a dismissal is a state write
	/// that re-renders the page.
	public func sheet(
		isPresented: Binding<Bool>,
		@ViewBuilder content: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let overlay = Element(.div, [.class(ClassName("modal-overlay"))]) {
			Element(.div, [.class(ClassName("modal"))]) { content() }
		}
		return Group {
			viewNode
			overlay
		}.viewNode
	}

	/// present `title`, `message` and `actions` as an alert while `isPresented`
	/// is true.
	///
	/// the host is the sheet's `alert` panel with `role="alert"`, its
	/// `alert__body`, and the `alert__title` the sheet styles — message first,
	/// then the actions, which is the reading order of a dialog's text before its
	/// buttons.
	public func alert(
		_ title: String,
		isPresented: Binding<Bool>,
		@ViewBuilder actions: () -> ViewNode,
		@ViewBuilder message: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let panel = Element(.div, [.class(ClassName("alert")), .role(.alert)]) {
			Element(.div, [.class(ClassName("alert__body"))]) {
				Element(.span, [.class(ClassName("alert__title"))]) { Text(title) }
				message()
				actions()
			}
		}
		return Group {
			viewNode
			panel
		}.viewNode
	}

	/// present `content` as a native popover panel while `isPresented` is true.
	///
	/// the panel is a `<div popover data-popover class="popover">`: the browser
	/// owns the top layer, light dismiss and Escape, the boot bridge opens it
	/// (the bare `data-popover` server-open marker), and the wrapped view's root
	/// element carries `popovertarget="<panel-id>"` — the panel id is minted at
	/// this declaration site, so two popovers on one page are two ids. the
	/// wrapped view always renders; `isPresented` false ships no panel at all.
	///
	/// `placement` is the declared anchor placement (``AnchorPlacement``): the
	/// panel carries `data-anchor` and the anchor bridge places it against the
	/// wrapped view (its `popovertarget` invoker), the same door
	/// `Popover(placement:)` takes. `nil` keeps the unanchored bytes — no
	/// placement attribute at all.
	///
	/// the panel keeps `data-popover` for as long as `isPresented` is true, so a
	/// native `popovertarget` click that hides the panel is re-shown by the next
	/// boot-sync pass; dismissing for good is a state write that renders
	/// `isPresented` false.
	public func popover(
		isPresented: Binding<Bool>,
		placement: AnchorPlacement? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> ViewNode {
		guard isPresented.wrappedValue else { return viewNode }
		let panelID = ElementID()
		let trigger = viewNode.adding(attributes: [
			.scopedBehavior(name: NativePrimitiveHook.popoverTarget.rawValue, local: panelID),
		])
		var panelAttrs: [ElementAttribute] = [
			.class(ClassName("popover")),
			.scopedID(panelID),
			NativePrimitiveAttributes.popover().elementAttribute,
			NativePrimitiveAttributes.popoverSync().elementAttribute,
		]
		if let placement { panelAttrs.append(.behavior(placement)) }
		let panel = Element(.div, panelAttrs) { content() }
		return Group {
			trigger
			panel
		}.viewNode
	}

	/// the menu items a context menu shows: one `context-menu` panel after the
	/// wrapped view.
	///
	/// there is no binding — swiftui's spelling has none either — so the panel is
	/// part of the markup and a page reveals it with whatever client behaviour it
	/// adds. the panel is the sheet's own menu surface (raised, bordered,
	/// `--z-modal`), so it needs no styling of its own.
	public func contextMenu(@ViewBuilder menuItems: () -> ViewNode) -> ViewNode {
		let panel = Element(.div, [.class(ClassName("context-menu"))]) { menuItems() }
		return Group {
			viewNode
			panel
		}.viewNode
	}

	/// the page's title, as the heading that introduces this view.
	///
	/// the sheet declares no page-title class, so the heading is a plain `h1`
	/// carrying the token declarations a title reads at: the `3xl` step, the
	/// semibold weight, and the stack's `space-3` under it. it renders before the
	/// wrapped view — a navigation title heads what follows it.
	public consuming func navigationTitle(_ title: String) -> ViewNode {
		let node = viewNode
		_ = consume self
		let heading = Element(.h1) {
			Text(title)
		}.viewNode.dynamicStyles([
			(.fontSize, "var(--font-size-3xl)"),
			(.fontWeight, "var(--font-weight-semibold)"),
			(.margin, "0 0 var(--space-3)"),
		])
		return Group {
			heading
			node
		}.viewNode
	}

	/// the controls a page's toolbar holds, as one bar above the wrapped view.
	///
	/// the sheet has no `.toolbar` rule; the bar it does declare is `navbar` — a
	/// flex row with the gap, the padding and the bottom border a toolbar wants —
	/// so that is the host, and the wrapped view follows it.
	public func toolbar(@ViewBuilder content: () -> ViewNode) -> ViewNode {
		let bar = Element(.div, [.class(ClassName("navbar"))]) { content() }
		return Group {
			bar
			viewNode
		}.viewNode
	}
}
