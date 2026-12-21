// MARK: - the pre-folded gap styles

#if !hasFeature(Embedded)
/// one pre-folded `gap` style per step the sheet declares.
///
/// a stack used to build its `Style` on every `viewNode` access — an array
/// literal, the declaration's hash scratch and the fold, per stack per render
/// (measured: 2,130 extra allocations on the showcase page, which renders 131
/// stacks). the step vocabulary is closed, so the style mints once and every
/// stack of that step shares it. host-only: an island is size-bound and does
/// not carry the table.
private enum StackGapStyles {
	static let styles: [StyleDecl: Style] = {
		var styles: [StyleDecl: Style] = [:]
		styles.reserveCapacity(13)
		for steps: UInt16 in [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24] {
			let declaration = StyleDecl.gap(Space(steps))
			styles[declaration] = Style([declaration])
		}
		return styles
	}()
}
#endif

/// the folded style for one stack's gap declaration.
@inline(__always)
private func stackGapStyle(_ declaration: StyleDecl) -> Style {
	#if hasFeature(Embedded)
	return Style([declaration])
	#else
	return StackGapStyles.styles[declaration] ?? Style([declaration])
	#endif
}

// MARK: - VStack

/// a vertical stack: children in one column, aligned and spaced by the layout steps.
public struct VStack: ArenaBackedView {
	public let alignment: HorizontalAlignment
	/// the gap this stack's rule declares: `gap: var(--space-N);` on the step
	/// scale, `gap: <length>;` for the one door the scale cannot name.
	public let gap: StyleDecl
	public let content: ViewNode

	public init(
		alignment: HorizontalAlignment = .stretch,
		spacing: Space = 2,
		@ViewBuilder content: () -> ViewNode
	) {
		self.alignment = alignment
		self.gap = .gap(spacing)
		self.content = content()
	}

	/// the length door: a gap the step scale cannot name (`spacing: .px(10)`).
	public init(
		alignment: HorizontalAlignment = .stretch,
		spacing: CSSLength,
		@ViewBuilder content: () -> ViewNode
	) {
		self.alignment = alignment
		self.gap = .gap(spacing)
		self.content = content()
	}

	// the four class strings a stack can spell, as compile-time literals: the
	// element's words are constants, so the wire leaf builds no `String` for
	// them and the class census reads them off the literal's bytes. spelled as
	// computed properties, the shape `ControlClass.staticClassBytes` uses, so
	// no global is initialized at run time on the embedded build.
	private static var stretchClass: StaticString { "vstack align-stretch" }
	private static var leadingClass: StaticString { "vstack align-flex-start" }
	private static var centerClass: StaticString { "vstack align-center" }
	private static var trailingClass: StaticString { "vstack align-flex-end" }

	public var viewNode: ViewNode {
		// the gap is a typed rule in the host layer, addressed by the style's own
		// token: the element names `w-…` and the walk records
		// `gap: var(--space-N);`, so nothing rides an inline `style=` and no
		// per-value class has to be declared in advance for a gap to apply.
		.element(
			tag: .div,
			attributes: [
				.staticClass(Self.alignmentClass(alignment)),
				.styled(stackGapStyle(gap)),
			],
			children: .group([.text("\n"), content, .text("\n")])
		)
	}

	private static func alignmentClass(_ alignment: HorizontalAlignment) -> StaticString {
		switch alignment {
			case .stretch: return stretchClass
			case .leading: return leadingClass
			case .center: return centerClass
			case .trailing: return trailingClass
		}
	}
}

// MARK: - HStack
/// a horizontal row: children side by side, aligned and spaced by the layout steps.
public struct HStack: ArenaBackedView {
	public let alignment: VerticalAlignment
	/// the gap this row's rule declares: `gap: var(--space-N);` on the step
	/// scale, `gap: <length>;` for the one door the scale cannot name.
	public let gap: StyleDecl
	/// whether the row wraps its children onto new lines when they overflow.
	public let wraps: Bool
	public let content: ViewNode

	public init(
		alignment: VerticalAlignment = .center,
		spacing: Space = 2,
		wraps: Bool = false,
		@ViewBuilder content: () -> ViewNode
	) {
		self.alignment = alignment
		self.gap = .gap(spacing)
		self.wraps = wraps
		self.content = content()
	}

	/// the length door: a gap the step scale cannot name (`spacing: .px(10)`).
	public init(
		alignment: VerticalAlignment = .center,
		spacing: CSSLength,
		wraps: Bool = false,
		@ViewBuilder content: () -> ViewNode
	) {
		self.alignment = alignment
		self.gap = .gap(spacing)
		self.wraps = wraps
		self.content = content()
	}

	private static var topClass: StaticString { "hstack align-flex-start" }
	private static var centerClass: StaticString { "hstack align-center" }
	private static var bottomClass: StaticString { "hstack align-flex-end" }
	private static var topWrapClass: StaticString { "hstack align-flex-start flex-wrap" }
	private static var centerWrapClass: StaticString { "hstack align-center flex-wrap" }
	private static var bottomWrapClass: StaticString { "hstack align-flex-end flex-wrap" }

	public var viewNode: ViewNode {
		.element(
			tag: .div,
			attributes: [
				.staticClass(Self.alignmentClass(alignment, wraps: wraps)),
				.styled(stackGapStyle(gap)),
			],
			children: .group([.text("\n"), content, .text("\n")])
		)
	}

	private static func alignmentClass(_ alignment: VerticalAlignment, wraps: Bool) -> StaticString {
		if wraps {
			switch alignment {
				case .top: return topWrapClass
				case .center: return centerWrapClass
				case .bottom: return bottomWrapClass
			}
		}
		switch alignment {
			case .top: return topClass
			case .center: return centerClass
			case .bottom: return bottomClass
		}
	}
}

// MARK: - ZStack
/// children layered in one grid cell, aligned on both axes — the framework's overlay primitive.
public struct ZStack: ArenaBackedView {
    public let alignment: HorizontalAlignment
    public let verticalAlignment: VerticalAlignment
    public let content: ViewNode
    public init(
        alignment: HorizontalAlignment = .center,
        verticalAlignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.alignment = alignment
        self.verticalAlignment = verticalAlignment
        self.content = content()
    }

    public var viewNode: ViewNode {
        let hAlign = alignment.cssValue
        let vAlign = verticalAlignment.cssValue
        return .element(
            tag: .div,
            attributes: [
                .class(ClassName("zstack")),
                .custom(name: "style", value: "display:grid;place-items:\(hAlign) \(vAlign);"),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Spacer
/// flexible empty space that pushes its siblings apart, with an optional minimum size.
public struct Spacer: View {
    public let minSize: Int
    public init(minSize: Int = 0) {
        self.minSize = minSize
    }

    public func render(into buffer: inout HTMLBuffer) {
        buffer.beginElement("div", " class=\"spacer\" style=\"flex:1;min-width:\(minSize)px;min-height:\(minSize)px\"")
        buffer.endOpenTag()
        buffer.endElement()
    }
}

// MARK: - ScrollView
/// a scrolling region around its content, so a long child list scrolls instead of growing the page.
public struct ScrollView: ArenaBackedView {
    public let content: ViewNode
    public init(@ViewBuilder content: () -> ViewNode) {
        self.content = content()
    }

    public var viewNode: ViewNode {
        .element(
            tag: .div,
            attributes: [.class(ClassName("scrollview"))],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Grid Columns

// `.fixed(n)` is a count-based track template made grid-safe (minmax(0, 1fr)
// prevents min-content blowout), distinct from `.fraction(n)` which emits the
// legacy plain 1fr tracks. `.autoFill(n)`/`.autoFit(n)` treat n as the
// minimum track size in px — `repeat(auto-fill, minmax(npx, 1fr))` — because
// an auto-* repetition without a concrete min size is meaningless.
/// the column tracks of a `Grid`, from a fixed count to an auto-fitting band.
public enum GridColumns: Sendable {
    case fixed(Int)
    case fraction(Int)
    case minmax(String, String)
    case autoFill(Int)
    case autoFit(Int)
    case custom(String)

    public var cssValue: String {
        switch self {
        case .fixed(let n):     return "repeat(\(n), minmax(0, 1fr))"
        case .fraction(let n):  return "repeat(\(n), 1fr)"
        case .minmax(let a, let b): return "repeat(auto-fill, minmax(\(a), \(b)))"
        case .autoFill(let n):  return "repeat(auto-fill, minmax(\(n)px, 1fr))"
        case .autoFit(let n):   return "repeat(auto-fit, minmax(\(n)px, 1fr))"
        case .custom(let v):    return v
        }
    }
}

// MARK: - Grid
/// a two-axis layout: children placed into a column track list at a uniform gap.
public struct Grid: ArenaBackedView {
    public let columns: GridColumns
    public let spacing: Int
    public let content: ViewNode
    public init(
        columns: GridColumns = .fraction(2),
        spacing: Int = 16,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.columns = columns
        self.spacing = spacing
        self.content = content()
    }

    public var viewNode: ViewNode {
        .element(
            tag: .div,
            attributes: [
                .class(ClassName("grid")),
                .custom(
                    name: "style",
                    value: "display:grid;grid-template-columns:\(columns.cssValue);gap:\(spacing)px;"
                ),
            ],
            children: .group([.text("\n"), content, .text("\n")])
        )
    }
}

// MARK: - Section
/// a `<section>` region — an id, a class and the content it groups.
public struct Section: ArenaBackedView {
    public let id: String?
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        id: String? = nil,
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.id = id
        self.class = `class`
        self.content = content()
    }

	/// a section named by a dom target — the region a patch replaces.
	public init(
		id: some DOMTarget,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.idToken, class: `class`, content: content)
	}

	/// a section named by a declaration-site element id.
	public init(
		id: ElementID,
		class: ClassName? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(id: id.domID, class: `class`, content: content)
	}

    public var viewNode: ViewNode {
        Element(.section, class: `class`, id: id) { content }.viewNode
    }
}

// MARK: - Navigation
/// a `<nav>` landmark for a page's navigation links.
public struct Navigation: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.nav, class: `class`) { content }.viewNode
    }
}

// MARK: - Header
/// a `<header>` landmark for the content that introduces a page or a region.
public struct Header: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.header, class: `class`) { content }.viewNode
    }
}

// MARK: - Footer
/// a `<footer>` landmark for the content that closes a page or a region.
public struct Footer: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.footer, class: `class`) { content }.viewNode
    }
}

// MARK: - Main
/// the `<main>` landmark — a page's one primary content region.
public struct Main: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.main, class: `class`) { content }.viewNode
    }
}

// MARK: - Aside
/// an `<aside>` landmark for content set beside the main flow.
public struct Aside: ArenaBackedView {
    public let `class`: ClassName?
    public let content: ViewNode

    public init(
        class: ClassName? = nil,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.class = `class`
        self.content = content()
    }

    public var viewNode: ViewNode {
        Element(.aside, class: `class`) { content }.viewNode
    }
}
