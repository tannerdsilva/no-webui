import Synchronization

// the flat render arena.
//
// a `ViewNode` is two words: a reference to a chunk of arena nodes, and the
// stable id a capability asked to keep. a chunk holds its nodes in one array —
// siblings linked by `next`, children by `firstChild`/`lastChild` — so a tree
// is a handful of arrays instead of one generic closure per level, and
// rendering is a walk over an explicit heap stack instead of a call per level.
//
// two rules carry the depth story:
//
// - a child chunk of at most `spliceThreshold` nodes is spliced into its
//   parent with index rebasing, so a chain of small views stays one array; a
//   larger child is linked as `.subArena` in O(1), so building never copies a
//   big subtree once per level (no O(D^2)).
// - teardown drains `.subArena` links through a heap worklist, and a chunk's
//   lock is held only while copying its payload out — never while iterating
//   nodes or invoking a `rawRender` closure, so a closure that renders its own
//   node cannot deadlock against the snapshot that reached it.

/// a view that already is arena-backed: it hands over its node, and the
/// materializer takes the flat path instead of bridging through a closure.
public protocol ArenaBackedView: View {
	/// this view's whole subtree, flat.
	var viewNode: ViewNode { get }
}

extension ArenaBackedView {
	/// rendering is the arena's walk; a conformer supplies only the node.
	public func render(into buffer: inout HTMLBuffer) { viewNode.render(into: &buffer) }
}

/// the splice threshold: a child chunk this small is copied into its parent,
/// a larger one is linked. small enough that the copy stays cheap, large enough
/// that a modifier chain does not allocate a chunk per level.
let spliceThreshold = 16

// MARK: - raw-render sites

#if !hasFeature(Embedded)
/// the document facts a raw-render site's own bytes imply.
///
/// a `.rawRender` closure writes html the arena never inspects, so the walk
/// cannot read a class token off those bytes the way it reads one off an
/// attribute bag. a site that *knows* what it wrote claims it here, and the walk
/// folds the claim into the manifest beside the facts it harvests itself — the
/// typed replacement for scanning the finished body. an option set because the
/// claims are additive: a door can carry more than one.
package struct ManifestMarks: OptionSet, Sendable {
	package let rawValue: UInt8

	package init(rawValue: UInt8) { self.rawValue = rawValue }

	/// the site wrote an element carrying the framework's `icon` class.
	package static let icons = ManifestMarks(rawValue: 1 << 0)
}

/// one raw-render site: what it writes, and what its own bytes claim.
///
/// the closure takes the manifest because a site can render *arena* content —
/// the settle path's wrapper around content whose root carries no element — and
/// that content harvests exactly as the outer walk does: a catalog the wrapper
/// hides still reaches the sheet. a bytes-only site (a `View` bridged through
/// ``ViewNode/rawRender(_:)``) has no arena to harvest and receives `nil`.
package struct RawRenderSite: Sendable {
	/// the bytes, written with the manifest the outer walk is filling.
	package let body: @Sendable (inout HTMLBuffer, inout DocumentManifest?) -> Void
	/// the document facts those bytes imply.
	package let marks: ManifestMarks
	/// whether the walk may harvest what the closure renders. a
	/// `rawRender(marking:_:)` site and the settle wrapper render arena
	/// content into the pass; a bytes-only `rawRender(_:)` site does not, so a
	/// `w-…` class its bytes name reaches no sheet and is reported.
	package let harvests: Bool

	package init(
		body: @escaping @Sendable (inout HTMLBuffer, inout DocumentManifest?) -> Void,
		marks: ManifestMarks = [],
		harvests: Bool = false
	) {
		self.body = body
		self.marks = marks
		self.harvests = harvests
	}
}
#else
/// one raw-render site: the bytes its closure writes.
///
/// embedded carries no manifest and no harvest pass, so the site carries only
/// its closure and writes straight into the walk's buffer.
package struct RawRenderSite: Sendable {
	/// the bytes, written into the walk's buffer.
	package let body: @Sendable (inout HTMLBuffer) -> Void

	package init(body: @escaping @Sendable (inout HTMLBuffer) -> Void) {
		self.body = body
	}
}
#endif

// MARK: - duplicate component ids

/// one render pass's duplicate-component-id state: the host records every
/// component identity the pass emits and reports a repeat once; an island
/// holds no storage and records nothing.
struct ComponentIDSightings: Sendable {
	#if !hasFeature(Embedded)
	/// the 41-bit identities this pass has emitted so far.
	private var seen: Set<UInt64> = []

	/// record every component identity `attributes` wires, reporting a repeat.
	mutating func note(_ attributes: [ElementAttribute]) {
		ViewNode.noteComponentIDs(attributes, into: &seen)
	}
	#else
	/// an island keeps no set and reports nothing.
	@inline(__always)
	mutating func note(_ attributes: [ElementAttribute]) {}
	#endif
}

// MARK: - nodes

/// one node in a chunk's arena.
///
/// every index is an offset into the chunk's own `nodes` array, and
/// `ArenaNode.none` (`-1`) is the absent-link sentinel: no sibling, no child.
enum ArenaNode: Sendable {
	/// text, escaped at the buffer's door.
	case text(String, next: Int32)
	/// pre-rendered markup, carrying the reason it is trusted.
	case trustedMarkup(String, source: TrustedSource, next: Int32)
	/// a typed value that renders nothing.
	///
	/// the flat builder erases every expression to a `ViewNode`, so a consumer
	/// whose product is *data* rather than markup would lose the value at the
	/// builder's door. a payload node keeps it in the arena, in render order,
	/// for an ancestor to read back with ``ViewNode/payloads(_:)``; it
	/// contributes no bytes of its own.
	case payload(any Sendable, next: Int32)
	/// a view that renders through its own `render(into:)`.
	///
	/// the attributes and controls a modifier settled onto it stay here and are
	/// applied around the closure's bytes: contributed before it runs, settled
	/// after, which is exactly the wrapping the pre-arena modifier performed on
	/// the string path. controls are wired after the closure rendered, so the
	/// ids they mint follow the ones its content minted.
	///
	/// the third payload is a ``RawRenderSite``: the closure *and* the document
	/// facts its bytes claim. the closure is handed the walk's manifest, so a
	/// site that renders arena content (the settle path's wrapper around a
	/// catalog root) harvests into the same pass, and the bag's classes are
	/// harvested here exactly as an element's are.
	case rawRender(
		attrs: [ElementAttribute],
		controls: [ControlBinding],
		site: RawRenderSite,
		next: Int32
	)
	/// one element, with its children as a sibling chain in the same chunk.
	case element(
		tag: Tag,
		void: Bool,
		attrs: [ElementAttribute],
		controls: [ControlBinding],
		firstChild: Int32,
		lastChild: Int32,
		next: Int32
	)
	/// a child chunk linked instead of spliced.
	case subArena(ArenaChunk, next: Int32)
	/// a component, page or island's closed style catalog.
	///
	/// transparent: it contributes no bytes and its children render in order.
	/// the catalog exists for the harvest — a document compiles the rules the
	/// page might address from what the walk passed through, not from a scan of
	/// the bytes it wrote.
	case styleScope([Style], firstChild: Int32, lastChild: Int32, next: Int32)
	/// the control roles a subtree inherits.
	///
	/// transparent like ``styleScope``: no bytes, children in order. the walk
	/// carries the context on an O(1) stack, so a context pushed at depth one
	/// is the one a node 200,000 levels down reads.
	case styleContext(InheritedStyleContext, firstChild: Int32, lastChild: Int32, next: Int32)
	/// an identity scope: the children render under a scope folded from `salt`.
	///
	/// transparent like ``styleScope``: it contributes no bytes and its children
	/// render in order. the walk carries `currentScope` on the same O(1) stack
	/// the contexts ride, so a scope opened at depth one is the one a node
	/// 200,000 levels down resolves its declaration-site ids against — and the
	/// scope is the reason two instances of one component ship two id pairs.
	case idScope(salt: UInt64, firstChild: Int32, lastChild: Int32, next: Int32)
#if !hasFeature(Embedded)
	/// a capability island's mount point.
	///
	/// transparent in bytes too, but its children are the server-rendered
	/// fallback the region shows before (or without) the artifact, so they
	/// render exactly like any other children. the harvest records the
	/// descriptor, which is the typed replacement for scanning the body for
	/// `data-webui-island="…"`.
	case islandMount(IslandDescriptor, argsJSON: String, resize: Bool, firstChild: Int32, lastChild: Int32, next: Int32)
#endif

	/// the absent-link sentinel.
	static let none: Int32 = -1
}

extension ArenaNode {
	/// shift every in-chunk index by `base` — a splice's one index operation.
	///
	/// `.subArena` links carry no index, so a linked child costs nothing here;
	/// only the copied nodes move, and they all move by the same amount.
	func rebased(by base: Int32) -> ArenaNode {
		func shift(_ index: Int32) -> Int32 { index >= 0 ? index + base : ArenaNode.none }
		switch self {
		case .text(let text, let next):
			return .text(text, next: shift(next))
		case .trustedMarkup(let markup, let source, let next):
			return .trustedMarkup(markup, source: source, next: shift(next))
		case .payload(let value, let next):
			return .payload(value, next: shift(next))
		case .rawRender(let attrs, let controls, let site, let next):
			return .rawRender(attrs: attrs, controls: controls, site: site, next: shift(next))
		case .element(let tag, let isVoid, let attrs, let controls, let firstChild, let lastChild, let next):
			return .element(
				tag: tag,
				void: isVoid,
				attrs: attrs,
				controls: controls,
				firstChild: shift(firstChild),
				lastChild: shift(lastChild),
				next: shift(next)
			)
		case .subArena(let sub, let next):
			return .subArena(sub, next: shift(next))
		case .styleScope(let styles, let firstChild, let lastChild, let next):
			return .styleScope(styles, firstChild: shift(firstChild), lastChild: shift(lastChild), next: shift(next))
		case .styleContext(let context, let firstChild, let lastChild, let next):
			return .styleContext(context, firstChild: shift(firstChild), lastChild: shift(lastChild), next: shift(next))
		case .idScope(let salt, let firstChild, let lastChild, let next):
			return .idScope(salt: salt, firstChild: shift(firstChild), lastChild: shift(lastChild), next: shift(next))
#if !hasFeature(Embedded)
		case .islandMount(let island, let args, let resize, let firstChild, let lastChild, let next):
			return .islandMount(
				island,
				argsJSON: args,
				resize: resize,
				firstChild: shift(firstChild),
				lastChild: shift(lastChild),
				next: shift(next)
			)
#endif
		}
	}

	/// replace the sibling link — a group's one chaining operation.
	func settingNext(_ next: Int32) -> ArenaNode {
		switch self {
		case .text(let text, _):
			return .text(text, next: next)
		case .trustedMarkup(let markup, let source, _):
			return .trustedMarkup(markup, source: source, next: next)
		case .payload(let value, _):
			return .payload(value, next: next)
		case .rawRender(let attrs, let controls, let site, _):
			return .rawRender(attrs: attrs, controls: controls, site: site, next: next)
		case .element(let tag, let isVoid, let attrs, let controls, let firstChild, let lastChild, _):
			return .element(
				tag: tag,
				void: isVoid,
				attrs: attrs,
				controls: controls,
				firstChild: firstChild,
				lastChild: lastChild,
				next: next
			)
		case .subArena(let sub, _):
			return .subArena(sub, next: next)
		case .styleScope(let styles, let firstChild, let lastChild, _):
			return .styleScope(styles, firstChild: firstChild, lastChild: lastChild, next: next)
		case .styleContext(let context, let firstChild, let lastChild, _):
			return .styleContext(context, firstChild: firstChild, lastChild: lastChild, next: next)
		case .idScope(let salt, let firstChild, let lastChild, _):
			return .idScope(salt: salt, firstChild: firstChild, lastChild: lastChild, next: next)
#if !hasFeature(Embedded)
		case .islandMount(let island, let args, let resize, let firstChild, let lastChild, _):
			return .islandMount(
				island,
				argsJSON: args,
				resize: resize,
				firstChild: firstChild,
				lastChild: lastChild,
				next: next
			)
#endif
		}
	}

	/// the sibling link — read by a structural walk.
	var next: Int32 {
		switch self {
		case .text(_, let next), .trustedMarkup(_, _, let next), .payload(_, let next):
			return next
		case .rawRender(_, _, _, let next):
			return next
		case .element(_, _, _, _, _, _, let next):
			return next
		case .subArena(_, let next):
			return next
		case .styleScope(_, _, _, let next), .styleContext(_, _, _, let next), .idScope(_, _, _, let next):
			return next
#if !hasFeature(Embedded)
		case .islandMount(_, _, _, _, _, let next):
			return next
#endif
		}
	}
}
