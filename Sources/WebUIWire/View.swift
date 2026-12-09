// MARK: - View Protocol
//
// a view is one of two things, and the type says which:
//
// - a primitive: it renders its own bytes (`render(into:)`) and has no body, so
//   `Body == Never` and the flat bridge wraps it in exactly one node.
// - a composition: it returns another view from `body`, and both `render` and
//   `viewNode` forward to that view.
//
// `viewNode` is a REQUIREMENT, not an extension-only convenience. a body-based
// view's `body` is an opaque `some View`, and an opaque type forwards only
// protocol requirements — an extension-only `viewNode` dispatched to the
// default and recursed into `body` (measured: SIGTRAP). as a requirement the
// opaque type forwards to the underlying view's witness, so one level of
// composition costs one forwarding call and no extra node.

/// a renderable page element — the protocol every primitive, layout and component conforms to.
public protocol View: BufferRendering, Sendable {
	/// what ``body`` produces: `Never` for a view that renders itself.
	associatedtype Body: View = Never
	/// the view this one is composed from, or a trap for a primitive view.
	///
	/// no result-builder attribute here: on a protocol requirement it rewrites
	/// every witness — including `Never`'s `fatalError()` — and does not let a
	/// conformer write a multi-statement block anyway (compile-probed on
	/// Swift 6.4). a composition annotates its own `body` with `@ViewBuilder`.
	var body: Body { get }
	/// this view's subtree, as one flat node.
	///
	/// a requirement rather than a default: an opaque `some View` forwards only
	/// requirements, so this is the door a body-based view's `body` reaches the
	/// arena through.
	var viewNode: ViewNode { get }
}

// MARK: - Never

/// the sentinel `Body` of a primitive view: a view with no body of its own.
extension Never: View {
	public typealias Body = Never
	/// a `Never` body is never read — asking a primitive for its body is a bug,
	/// and the trap names it.
	public var body: Never { fatalError("Never.body") }
	/// the empty node: a `Never` view frames nothing.
	public var viewNode: ViewNode { .empty }
	public func render(into buffer: inout HTMLBuffer) {}
}

// MARK: - Flat bridge

extension View where Body == Never {
	/// a primitive has no body to render; the trap names the mistake.
	public var body: Never { fatalError("primitive view has no body") }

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

// MARK: - Composed views

extension View {
	/// a composed view's node is its body's node.
	public var viewNode: ViewNode { body.viewNode }

	/// a composed view renders its body.
	public func render(into buffer: inout HTMLBuffer) { body.render(into: &buffer) }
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
