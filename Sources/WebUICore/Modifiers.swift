import Logging

// MARK: - Typography Tokens

public enum FontWeight: Sendable {
    case thin
    case light
    case normal
    case medium
    case semibold
    case bold
    case extraBold
    case black
    case custom(String)

    public var rawValue: String {
        switch self {
        case .thin:     return "100"
        case .light:    return "200"
        case .normal:   return "400"
        case .medium:   return "500"
        case .semibold: return "600"
        case .bold:     return "700"
        case .extraBold: return "800"
        case .black:    return "900"
        case .custom(let v): return v
        }
    }
}

public enum TextAlignment: String, Sendable {
    case left = "left"
    case center = "center"
    case right = "right"
    case justify = "justify"
}

// MARK: - Box Model Sides

/// one side of the box model.
///
/// top-level, not nested in `View`: these are value arguments, so a call site
/// spells `margin(.top, .three)` and never `View.Edge.top`.
public enum Edge: Sendable, Hashable, CaseIterable { case top, right, bottom, left }

/// one axis of the box model.
///
/// not named `Axis`: `WebUIDesignSystemCore` already declares a public `Axis`
/// with exactly these two cases, and every consumer that imports both `WebUI`
/// and `WebUIDesignSystem` would then have to qualify every bare `Axis` — the
/// repo's own `StateFamilyTests`/`DeprecatedVocabularyTests` are such files and
/// failed to compile with "ambiguous use of 'Axis'". a second spelling of the
/// same concept is the defect this vocabulary is meant to remove, so the
/// framework's box-model axis carries its own name.
public enum SpacingAxis: Sendable, Hashable, CaseIterable { case horizontal, vertical }

extension Edge {
    /// the css property suffix for this side: `margin-top`, `padding-left`.
    var cssName: String {
        switch self {
        case .top:    return "top"
        case .right:  return "right"
        case .bottom: return "bottom"
        case .left:   return "left"
        }
    }
}

// MARK: - View Modifier Methods

extension View {

    // MARK: - Background & Foreground
    public func backgroundColor(_ color: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.backgroundColor, color)])
    }
    public func foregroundColor(_ color: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.color, color)])
    }
    public func foregroundColor(_ token: ColorToken) -> ViewNode {
        viewNode.adding(attributes: [.style(.color, "var(\(token.cssVariable))")])
    }

    // MARK: - Typography
    public func font(size: Int, weight: String = "normal") -> ViewNode {
        viewNode.adding(attributes: [.style(.fontSize, "\(size)px"), .style(.fontWeight, weight)])
    }
    public func font(size: Int, weight: FontWeight) -> ViewNode {
        font(size: size, weight: weight.rawValue)
    }
    public func fontFamily(_ family: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.fontFamily, family)])
    }
    public func textAlign(_ alignment: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.textAlign, alignment)])
    }
    public func textAlign(_ alignment: TextAlignment) -> ViewNode {
        textAlign(alignment.rawValue)
    }

    // MARK: - Spacing
    public func padding(_ all: Int) -> ViewNode {
        viewNode.adding(attributes: [.style(.padding, "\(all)px")])
    }
    public func padding(_ token: SpaceToken) -> ViewNode {
        viewNode.adding(attributes: [.style(.padding, "var(\(token.cssVariable))")])
    }
    public func padding(horizontal: Int, vertical: Int) -> ViewNode {
        viewNode.adding(attributes: [.style(.padding, "\(vertical)px \(horizontal)px")])
    }
    public func margin(_ all: Int) -> ViewNode {
        viewNode.adding(attributes: [.style(.margin, "\(all)px")])
    }

    // MARK: - Edge Spacing
    /// one token all round: `margin: var(--space-N);`.
    public func margin(_ space: SpaceToken) -> ViewNode {
        viewNode.adding(attributes: [.style(.margin, "var(\(space.cssVariable))")])
    }
    /// one token on one side: `margin-top: var(--space-N);`.
    public func margin(_ edge: Edge, _ space: SpaceToken) -> ViewNode {
        viewNode.adding(attributes: [.style(.custom("margin-\(edge.cssName)"), "var(\(space.cssVariable))")])
    }
    /// one token on one side: `padding-left: var(--space-N);`.
    public func padding(_ edge: Edge, _ space: SpaceToken) -> ViewNode {
        viewNode.adding(attributes: [.style(.custom("padding-\(edge.cssName)"), "var(\(space.cssVariable))")])
    }
    /// the two-value shorthand: one declaration, `margin: <vertical> <horizontal>;`
    /// — css reads the first value as vertical, so the order here is deliberate.
    ///
    /// no `= .zero` defaults: a leading-dot default would need a zero token, and
    /// `SpaceToken.zero` collides with `Int.zero` at every call site that has
    /// both `margin(_ all: Int)` and `margin(_ space: SpaceToken)` in scope
    /// (`margin(.zero)` reports "ambiguous use of 'zero'"). both sides are
    /// required, so no call needs the token that cannot be spelled.
    public func margin(
        horizontal: SpaceToken,
        vertical: SpaceToken
    ) -> ViewNode {
        viewNode.adding(attributes: [.style(.margin, "var(\(vertical.cssVariable)) var(\(horizontal.cssVariable))" )])
    }
    /// one token on both sides of an axis: two declarations, in one bag.
    ///
    /// both go through `ViewNode.adding`, so the pair folds onto the element
    /// in the order written — no composition type, and no second node.
    public func margin(
        _ axis: SpacingAxis,
        _ space: SpaceToken
    ) -> ViewNode {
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
        return viewNode.adding(attributes: [
            .style(.custom("margin-\(first.cssName)"), "var(\(space.cssVariable))"),
            .style(.custom("margin-\(second.cssName)"), "var(\(space.cssVariable))"),
        ])
    }

    // MARK: - Dimensions
    @available(*, deprecated, message: "use the CSSLength overload — .percent(100), .px(300), or .custom(\"100vh\"); the String form is removed in 6.0.0")
    public func width(_ width: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.width, width)])
    }
    @available(*, deprecated, message: "use the CSSLength overload — .percent(100), .px(300), or .custom(\"100vh\"); the String form is removed in 6.0.0")
    public func height(_ height: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.height, height)])
    }
    public func maxWidth(_ width: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.maxWidth, width)])
    }
    public func minWidth(_ width: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.custom("min-width"), width)])
    }
    public func minHeight(_ height: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.custom("min-height"), height)])
    }

    // MARK: - Layout
    public func display(_ display: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.display, display)])
    }
    public func flex(_ flex: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.flex, flex)])
    }

    // MARK: - Fill
    /// make this view occupy all remaining space of a flex/grid parent: grow
    /// on the main axis, shrink below content size, stretch across the cross
    /// axis, and drop the flex min-size floors so a large child (a textarea,
    /// a table) scrolls the parent instead of blowing it open.
    /// the layout primitives (`VStack`, `HStack`, `ScrollView`) are
    /// content-sized by default — this is the explicit opt-in to filling.
    public func fill() -> ViewNode {
        viewNode.adding(attributes: [
            .style(.flex, "1 1 0%"),
            .style(.custom("min-width"), "0"),
            .style(.custom("min-height"), "0"),
            .style(.custom("align-self"), "stretch"),
        ])
    }

    /// stretch across the parent's cross axis without growing on the main
    /// axis — the fixed-size counterpart of ``fill()`` (a 220px sidebar that
    /// still spans the row's full height, a header bar that spans the width).
    public func stretch() -> ViewNode {
        viewNode.adding(attributes: [
            .style(.custom("align-self"), "stretch"),
            .style(.custom("min-width"), "0"),
            .style(.custom("min-height"), "0"),
        ])
    }

    /// a single arbitrary css declaration — the escape hatch for properties
    /// the named modifiers don't cover (`border-bottom`, `z-index`, …).
    public func style(_ property: String, _ value: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.custom(property), value)])
    }

    // MARK: - Borders
    public func border(_ border: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.border, border)])
    }
    public func cornerRadius(_ radius: String) -> ViewNode {
        viewNode.adding(attributes: [.style(.borderRadius, radius)])
    }

    // MARK: - Visibility
    public func showIf(_ condition: Bool) -> ViewNode {
        condition ? viewNode : viewNode.adding(attributes: [.style(.display, "none")])
    }

    // MARK: - HTML Attributes
    public func id(_ id: String) -> ViewNode {
        viewNode.adding(attributes: [.id(id)])
    }
    public func `class`(_ name: String) -> ViewNode {
        viewNode.adding(attributes: [.class(ClassName(name))])
    }
    public func attribute(_ key: String, _ value: String) -> ViewNode {
        viewNode.adding(attributes: [.custom(name: key, value: value)])
    }

    // MARK: - Event Handlers
    //
    // the 1.x `EventHandler` sugars below are deprecated in 5.0: each one
    // forwards to `onFragments`, whose body is exactly what the sugar used to
    // carry, so post-order minting and the emitted
    // `data-component-id`/`data-event` bytes do not move. public callers use
    // the 5.0 closure doors in "Outcome-First Event Modifiers" below
    // (`onClick(id:perform:)`, `onChange(id:perform:)`, `onAction(_:)`);
    // in-package code and the tests call `onFragments` directly.

    /// the one implementation the deprecated 1.x event sugars forward to,
    /// and the door in-package code (and the test suite) calls.
    ///
    /// the body is exactly what every sugar had — one `EventHandlerModifier`
    /// settled on the view's node — so the rendered bytes are unchanged.
    package func onFragments(_ event: HTMLEvent, _ handler: @escaping EventHandler) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: event, handler: handler))
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onClick(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.click, handler)
    }

    /// declare any DOM event, including one the vocabulary does not name.
    ///
    /// every named case above has its own sugar; this is the way to the rest —
    /// `HTMLEvent.custom("dragstart")`, or a case added to the enum before its
    /// sugar lands. it is what made the vocabulary's own escape hatch reachable:
    /// `HTMLEvent` has always accepted `.custom(_:)`, and until this existed no
    /// modifier could attach one.
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func on(
        _ event: HTMLEvent,
        perform handler: @escaping EventHandler
    ) -> ViewNode {
        onFragments(event, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onSubmit(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.submit, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onInput(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.input, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onChange(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.change, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onFocus(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.focus, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onBlur(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.blur, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onKeyDown(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.keydown, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onKeyUp(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.keyup, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onKeyPress(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.keypress, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onMouseDown(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.mousedown, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onMouseUp(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.mouseup, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onMouseOver(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.mouseover, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onMouseOut(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.mouseout, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onFocusIn(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.focusin, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onFocusOut(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.focusout, handler)
    }

    // MARK: - Wave-4 Event Deck (W4.1)
    //
    // one typed modifier per deck event, in the spelling convention above. the
    // handler receives an `EventData` whose typed payload decodes through the
    // accessors in `EventHandling.swift` (`event.pointer()`, `event.drag()`,
    // `event.paste()`, ...) — the magic strings are retired for these events.

    // MARK: pointer
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerDown(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointerdown, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerMove(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointermove, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerUp(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointerup, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerCancel(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointercancel, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerEnter(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointerenter, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPointerLeave(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pointerleave, handler)
    }

    // MARK: touch
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onTouchStart(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.touchstart, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onTouchMove(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.touchmove, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onTouchEnd(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.touchend, handler)
    }

    // MARK: drag & drop
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDragStart(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dragstart, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDrag(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.drag, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDragEnd(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dragend, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDragEnter(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dragenter, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDragOver(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dragover, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDragLeave(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dragleave, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDrop(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.drop, handler)
    }

    // MARK: clipboard
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onCopy(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.copy, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onCut(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.cut, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPaste(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.paste, handler)
    }

    // MARK: wheel & scroll
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onWheel(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.wheel, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onScroll(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.scroll, handler)
    }

    // MARK: misc
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onDoubleClick(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.dblclick, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onContextMenu(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.contextmenu, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onAnimationEnd(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.animationend, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onTransitionEnd(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.transitionend, handler)
    }

    // MARK: media
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPlay(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.play, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onPause(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.pause, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onEnded(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.ended, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onTimeUpdate(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.timeupdate, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onLoadedMetadata(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.loadedmetadata, handler)
    }
    @available(*, deprecated, message: "the 1.x EventHandler sugar is replaced by the 5.0 control-closure doors (e.g. .onClick(id:perform:), .onChange(id:perform:), .onAction(_:)); removed in 6.0.0")
    public func onError(perform handler: @escaping EventHandler) -> ViewNode {
        onFragments(.error, handler)
    }

    // MARK: - Optimistic Events

    public func onOptimisticClick(predict: @escaping () -> [FragmentUpdate], perform: @escaping EventHandler) -> ViewNode {
        viewNode.decorating(with: OptimisticClickModifier(prediction: predict(), handler: perform))
    }
}

// MARK: - Outcome-First Event Modifiers
//
// the 5.0 door on a control: the handler answers with an outcome — or with
// nothing, and the page re-renders — and the modifier settles ONE
// `ControlBinding` on the view's own node. an unnamed binding inherits the id
// the markup already ships (`ViewNode.stableID`), so `Div(id: "btn") { … }`
// needs no second spelling to route under `btn`. only a view with no id at
// all reaches the render pass, which mints there; nothing mints at
// modifier-build time.
//
// the 1.x `EventHandler` overloads above are deprecated in 5.0 (removed in
// 6.0.0); in-package code calls `onFragments` instead. the `StateBinding`
// sugars below keep their own door and are not deprecated.

/// the body an interactive control runs when it fires: nothing in, the page
/// re-renders out.
public typealias RefreshAction = @Sendable () async throws -> Void

extension View {
    /// the id a binding routes under: the caller's, else the one the markup
    /// already ships, else `nil` for the render pass to mint.
    private func settledControlID(_ explicit: String?) -> ComponentID? {
        if let explicit { return ComponentID(explicit) }
        return viewNode.stableID.map { ComponentID($0) }
    }

    /// settle one binding onto this view's own element node.
    private func settling(_ binding: ControlBinding) -> ViewNode {
        viewNode.adding(attributes: [], controls: [binding])
    }

    /// a click whose body re-renders the page when it finishes.
    public func onClick(id: String? = nil, perform action: @escaping RefreshAction) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: .click, perform: action))
    }

    /// a click whose handler answers with its own outcome.
    public func onClick(id: String? = nil, outcome handler: @escaping OutcomeHandler) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: .click, outcome: handler))
    }

    /// a change whose handler receives the control's current value.
    public func onChange(
        id: String? = nil,
        perform action: @escaping @Sendable (String) async throws -> Void
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: .change, outcome: { event in
            try await action(event.value ?? "")
            return .refresh
        }))
    }

    /// an input whose handler receives the control's current value.
    public func onInput(
        id: String? = nil,
        perform action: @escaping @Sendable (String) async throws -> Void
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: .input, outcome: { event in
            try await action(event.value ?? "")
            return .refresh
        }))
    }

    /// a submit whose handler receives the submitted form.
    public func onSubmit(
        id: String? = nil,
        perform action: @escaping @Sendable (FormValues) async throws -> Void
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: .submit, outcome: { event in
            try await action(event.formValues)
            return .refresh
        }))
    }

    /// any event, with the handler answering with its own outcome.
    public func on(
        _ event: HTMLEvent,
        id: String? = nil,
        outcome handler: @escaping OutcomeHandler
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: event, outcome: handler))
    }

    // MARK: typed action dispatch

    /// a container that decodes a clicked descendant's `data-action` into `A`.
    ///
    /// the child carries `data-action` and registers nothing; this is the one
    /// place the frame is read. `actionKey` is the payload field the engine
    /// fills from the nearest `[data-action]` inside the container's boundary,
    /// so one registration serves every descendant the container renders. a
    /// frame that does not decode — malformed, or another family's — answers
    /// with no fragments and never reaches the handler.
    public func onAction<A: DecodableAction>(
        _ type: A.Type,
        id: String? = nil,
        on event: HTMLEvent = .click,
        outcome handler: @escaping @Sendable (A, EventData) async throws -> HandlerOutcome
    ) -> ViewNode {
        settling(ControlBinding(id: settledControlID(id), event: event, outcome: { data in
            guard let wire = data.string("actionKey"),
                  let key = ActionKey(wireID: wire),
                  let decoded = A(key: key, event: data)
            else { return .fragments([]) }
            return try await handler(decoded, data)
        }))
    }

    /// the same container, for a body that answers `.refresh`.
    public func onAction<A: DecodableAction>(
        _ type: A.Type,
        id: String? = nil,
        on event: HTMLEvent = .click,
        perform handler: @escaping @Sendable (A) async throws -> Void
    ) -> ViewNode {
        onAction(type, id: id, on: event, outcome: { action, _ in
            try await handler(action)
            return .refresh
        })
    }
}

// MARK: - Class Names

/// one class token a stylesheet declares. conformance IS the declaration: an
/// app names its own vocabulary once, and the element layer accepts only that.
///
/// the framework cannot ship the words — a measured 539 of the 562 class tokens
/// one consumer spells are declared by the consumer's own sheet, and none is
/// declared only by the framework's. what the framework can ship is the contract
/// and the ergonomics: this protocol, and the `ClassName` initializers below.
///
/// `RawRepresentable` conformance is enough; a `String` raw value becomes the
/// token with no extra code.
public protocol CSSClass: Sendable, Hashable {
    var token: String { get }
}

extension CSSClass where Self: RawRepresentable, Self.RawValue == String {
    public var token: String { rawValue }
}

/// a class name, as distinct from any other string that can appear in a view
/// expression.
///
/// `.class(_:)` and its siblings merge into the content's own classes (2.0).
/// this type exists so a call site says what it means — an id, a label and an
/// event handler are different things from a class, and only one of the four
/// merges.
public struct ClassName: Sendable, ExpressibleByStringLiteral, Hashable {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(stringLiteral value: String) { self.value = value }

    /// the declared form: a token from a vocabulary the app owns.
    public init(_ css: some CSSClass) { self.value = css.token }

    /// several declared tokens, in order — the engine a variadic class
    /// initializer on an element needs.
    public init(_ css: [any CSSClass]) {
        self.value = css.map(\.token).joined(separator: " ")
    }

    /// several optional tokens, in order — a skipped slot contributes nothing.
    ///
    /// this is the conditional class list's door: `ClassName("row", .when(active, "active"))`.
    /// a fully skipped list is the empty token, and ``View/classes(_:)`` renders
    /// no `class` attribute at all for it.
    public init(_ tokens: ClassName?...) {
        self.value = tokens.compactMap { $0?.value }.joined(separator: " ")
    }

    /// one token, only when `condition` holds — the conditional slot inside
    /// `ClassName(_:)` or ``View/classes(_:)``.
    public static func when(_ condition: Bool, _ token: ClassName) -> ClassName? {
        condition ? token : nil
    }

    /// the declared form of ``when(_:_:)-(Bool,ClassName)``: a token from a
    /// vocabulary the app owns, skipped when the condition does not hold.
    public static func when(_ condition: Bool, _ css: some CSSClass) -> ClassName? {
        condition ? ClassName(css) : nil
    }
}

extension ClassName {
    /// the declared form as a value a call site can pass where a `ClassName`
    /// is expected, e.g. `Div(...).addClass(.init(ArcClass.setRow))`.
    ///
    /// the literal and `String` initializers above stay for the migration
    /// window; they are what a deprecation pass removes, and until then this
    /// type is a carrier, not a guarantee.
    public static func declared(_ css: some CSSClass) -> ClassName { ClassName(css) }
}

extension View {
    /// add class names to the content's own, keeping both.
    ///
    /// the merge is what changed in 2.0: before, a modifier's `class` replaced
    /// whatever the content rendered, so `WebUIButton("x").class("mine")`
    /// erased `button button--primary button--md`. now both survive, and a name
    /// already present is not repeated.
    ///
    /// each slot is optional, so `ClassName.when` composes a conditional list in
    /// one call. a list that contributes no token renders no `class` attribute —
    /// the view is returned unchanged.
    public func classes(_ names: ClassName?...) -> ViewNode {
        let joined = names.compactMap { $0?.value }.joined(separator: " ")
        guard !joined.isEmpty else { return viewNode }
        return viewNode.adding(attributes: [.class(ClassName(joined))])
    }

    /// add one class name — the singular reading of `classes(_:)`, optionally
    /// only when a condition holds.
    public func addClass(_ name: ClassName, when condition: Bool = true) -> ViewNode {
        guard condition else { return viewNode }
        return viewNode.adding(attributes: [.class(name)])
    }
}

// MARK: - State-Mutating Event Handlers
//
// design B's door on a control: the handler receives the render's typed state
// binding and mutates it — the page re-renders from the store, so the handler
// never names a fragment or a byte of html.
//
// the markup is not this family's business. each sugar builds the *same*
// `EventHandlerModifier` `.onClick(perform:)` builds — same minted component id,
// same `data-component-id`/`data-event` attributes, same element — so converting
// a handler to a mutation cannot move a byte of output (§14 N21: fix the
// modifier, never the pin).
//
// a nil binding is a page rendered outside a state-bound loop. the handler is
// still registered (so the markup is identical) and logs what is missing when it
// fires; the house style bans a `#if DEBUG`-only warning for a path that is
// silent in production.

private let stateModifierLog = Logger(label: "webui.state")

private func stateHandler<State: Sendable>(
    _ event: HTMLEvent,
    binding: StateBinding<State>?,
    mutation: @escaping @Sendable (StateBinding<State>) -> Void
) -> EventHandler {
    { _ in
        guard let binding else {
            stateModifierLog.warning(
                "state-mutating \(event.rawValue) fired with no state binding; render the page through StatefulPageSession so the control's store is in scope."
            )
            return []
        }
        mutation(binding)
        return []
    }
}

extension View {
    /// a click that mutates the page's state instead of authoring html.
    ///
    /// `binding` is the door the render pass hands the control — in a
    /// `StatefulPage` body it is ``StatefulPage/binding``. the closure returns
    /// nothing: it mutates, the store bumps its revision, and the host re-renders.
    public func onClick<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .click, handler: stateHandler(.click, binding: binding, mutation: mutation)))
    }

    /// a submit that mutates the page's state instead of authoring html.
    public func onSubmit<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .submit, handler: stateHandler(.submit, binding: binding, mutation: mutation)))
    }

    /// an input that mutates the page's state instead of authoring html.
    public func onInput<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .input, handler: stateHandler(.input, binding: binding, mutation: mutation)))
    }

    /// a change that mutates the page's state instead of authoring html.
    public func onChange<State: Sendable>(
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: .change, handler: stateHandler(.change, binding: binding, mutation: mutation)))
    }

    /// declare any event whose handler mutates the page's state — the general
    /// door the sugars above are spelled from.
    public func on<State: Sendable>(
        _ event: HTMLEvent,
        _ binding: StateBinding<State>?,
        perform mutation: @escaping @Sendable (StateBinding<State>) -> Void
    ) -> ViewNode {
        viewNode.decorating(with: EventHandlerModifier(event: event, handler: stateHandler(event, binding: binding, mutation: mutation)))
    }
}
