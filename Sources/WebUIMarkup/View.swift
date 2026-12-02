// MARK: - View Protocol
/// a renderable page element.
///
/// the requirement is inherited from ``BufferRendering``: a view writes bytes,
/// and a caller that wants the finished markup asks for ``BufferRendering/markup``.
import WebUISharedCore

/// a renderable page element — the protocol every primitive, layout and component conforms to.
public protocol View: BufferRendering, Sendable {}

// MARK: - Flat bridge

extension View {
	/// this view's subtree, as one flat node.
	///
	/// an arena-backed view hands over the node it already built; every other
	/// view bridges through a single `rawRender` node, so a custom `View` that
	/// implements only `render(into:)` keeps working unchanged — it is wrapped
	/// once, not once per level.
	///
	/// this is the door `ElementBuilder` takes for every expression, which is
	/// why a builder block's product is always `ViewNode`.
	public var viewNode: ViewNode {
		#if hasFeature(Embedded)
		// embedded has no dynamic casting, so the fast path is unavailable: a
		// conformer that wants the flat path implements `viewNode` itself (every
		// `ArenaBackedView` does, since the protocol requires it). the bridge is
		// still one node, never one per level.
		return ViewNode.rawRender { buffer in self.render(into: &buffer) }
		#else
		if let backed = self as? any ArenaBackedView { return backed.viewNode }
		return ViewNode.rawRender { buffer in self.render(into: &buffer) }
		#endif
	}
}

extension View {
	/// wrap this view in a modifier's buffered decoration — the render-time door.
	///
	/// a modifier that mints component ids, registers handlers, or rewrites the
	/// bytes its content wrote cannot be an attribute: it keeps its `decorate`,
	/// and this bridge is how a `ViewNode` reaches it. the result is ONE
	/// `rawRender` node, so chaining render-time modifiers costs one node per
	/// modifier rather than one wrapper type per modifier, and the decoration
	/// runs in exactly the order the string path ran it.
	package func decorating<M: ViewModifier>(with modifier: M) -> ViewNode {
		ViewNode.rawRender { buffer in modifier.decorate(self, into: &buffer) }
	}
}

extension View {
	/// the 1.x spelling: materialize the markup as a string.
	///
	/// deprecated — ``BufferRendering/markup`` is the 2.0 door and it carries the
	/// trust this spelling threw away. kept so 1.x call sites keep compiling and
	/// rendering byte-identically.
	@available(*, unavailable, message: "use `markup` — `render()` is the 1.x string spelling")
	public func render() -> String { markup.html }
}

// MARK: - ViewModifier Protocol
/// a layer that wraps a rendered view.
///
/// the one requirement is the buffered door: a modifier contributes into the
/// buffer its content renders through — `buffer.mark`, contribute
/// (`addAttribute`) and/or register, render the content, then
/// `settlePendingAttributes(from:)` — so the finished markup is never re-parsed
/// on the way out.
///
/// `apply(to:)` is the compatibility door for callers that already hold a
/// finished string. it is DERIVED from ``decorate(_:into:)`` (declared in
/// `ConcreteModifiers.swift`, beside the modifier types), never a second
/// implementation: a modifier has one behaviour, and both doors are that
/// behaviour.
public protocol ViewModifier: Sendable {
    /// apply this modifier to `content` by writing into the render buffer.
    func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer)
}

// MARK: - EmptyView
/// the view that renders nothing: the sentinel an empty builder branch and an absent fallback produce.
public struct EmptyView: View {
    public init() {}
    public func render(into buffer: inout HTMLBuffer) { buffer.append("") }
}
