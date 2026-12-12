// MARK: - ElementBuilder
//
// the framework's one result builder, and it is flat.
//
// every expression in a block becomes one `ViewNode` — a block becomes a group
// of nodes, an `if` becomes the branch's node or `.empty`, a loop becomes a
// group of nodes. the block's *type* is therefore always `ViewNode`, no matter
// how many children, branches or iterations it holds, so a page's builder
// depth is one rather than one generic wrapper per combinator.
//
// what the typed products did that a node cannot is read the block's arity
// after the fact (`isEmpty`, `count`, a reverse walk). a node answers the one
// question a component actually asks — `isEmpty` — and a component that needs
// per-child or reverse order takes an explicit array, saying so at its
// parameter. the erasure door is `[any View]` on the parameter, not a builder
// product.
//
// measured on 2000 rows (release): 168 ns/row through the arena, against
// 244 ns/row through the typed tuple.

/// the result builder: a block becomes one flat `ViewNode`.
///
/// every block in the framework and the design system takes it — a component
/// parameter, `ForEach`'s body, a page's body. the attribute lives on the
/// parameter, so a call site never names the builder.

/// the flat result builder every component body and page body is written in: a block becomes one `ViewNode`.
@resultBuilder
public enum ViewBuilder {
	/// several expressions, as one node — in source order.
	///
	/// the parameter is variadic, so a block with no expressions is the empty
	/// node: `buildBlock()` is `buildBlock([])`.
	public static func buildBlock(_ parts: ViewNode...) -> ViewNode { .group(parts) }

	/// an expression becomes its node — the arena-backed fast path, or one
	/// `rawRender` bridge for a view that only implements `render(into:)`.
	public static func buildExpression<V: View>(_ view: V) -> ViewNode { view.viewNode }

	/// a node is already the builder's product.
	public static func buildExpression(_ node: ViewNode) -> ViewNode { node }

	/// a list of nodes, in order.
	public static func buildExpression(_ nodes: [ViewNode]) -> ViewNode { .group(nodes) }

	/// a homogeneous array of views, in order — one part per element.
	public static func buildExpression<V: View>(_ views: [V]) -> ViewNode {
		.group(views.map { $0.viewNode })
	}

	#if !hasFeature(Embedded)
	/// an array the caller already erased, in order.
	///
	/// erasure is the caller's choice, made by holding an `[any View]`; the
	/// block repeats it rather than pretending otherwise, and the parts are
	/// nodes like every other expression's.
	///
	/// host-only: `viewNode` is a default protocol method, and embedded Swift
	/// cannot specialize one through an existential. an island block names
	/// concrete views (or nodes), so the erasing door has no caller there.
	public static func buildExpression(_ views: [any View]) -> ViewNode {
		.group(views.map { $0.viewNode })
	}
	#endif

	/// `if` with no `else`: the node under its own scope, or nothing.
	///
	/// the scope is what keeps a conditional's addressed content stable: the
	/// element the arm renders is not the element the absent arm would have
	/// rendered, so an id resolved inside the arm is folded from the arm's own
	/// salt. an empty node stays empty — a scope around nothing must not turn a
	/// block into a non-empty one.
	public static func buildOptional(_ node: ViewNode?) -> ViewNode {
		guard let node, !node.isEmpty else { return .empty }
		return node.idScope(BranchSalt.optional)
	}

	/// the `if` branch of an `if`/`else` or a `switch`, under its own scope.
	public static func buildEither(first: ViewNode) -> ViewNode { first.idScope(BranchSalt.first) }

	/// the `else` branch of an `if`/`else` or a `switch`, under its own scope.
	public static func buildEither(second: ViewNode) -> ViewNode { second.idScope(BranchSalt.second) }

	/// `if #available` — the node stands as-is.
	public static func buildLimitedAvailability(_ node: ViewNode) -> ViewNode { node }

	/// a `for` loop: one group, one part per iteration.
	public static func buildArray(_ parts: [ViewNode]) -> ViewNode { .group(parts) }
}

// MARK: - Deprecated spelling
/// the 8.x spelling of ``ViewBuilder``. renamed in 9.1; the alias keeps an
/// out-of-tree call site compiling with a fix-it while the in-tree surface
/// reads `@ViewBuilder` everywhere.
@available(*, deprecated, renamed: "ViewBuilder")
public typealias ElementBuilder = ViewBuilder
