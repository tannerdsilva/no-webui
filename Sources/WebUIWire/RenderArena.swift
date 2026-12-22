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

// MARK: - chunks

/// a chunk's mutable payload: its nodes and its root sibling chain.
struct ChunkPayload: Sendable {
	var nodes: [ArenaNode] = []
	var rootFirst: Int32 = ArenaNode.none
	var rootLast: Int32 = ArenaNode.none
}

/// one lock-guarded array of arena nodes.
final class ArenaChunk: Sendable {
	let storage: Mutex<ChunkPayload>

	init(_ payload: ChunkPayload) {
		self.storage = Mutex(payload)
	}

	/// copy the payload out under one lock, and release the lock before the
	/// caller iterates a node or invokes a `rawRender` closure.
	func snapshot() -> ChunkPayload {
		storage.withLock { $0 }
	}

	/// iterative teardown: pop a chunk, take its nodes, queue its `.subArena`
	/// links. the stack stays O(1), so a 200,000-deep chain frees without
	/// recursing — a chunk's nodes are emptied before its children are popped,
	/// so each child's own `deinit` finds nothing left to drain.
	deinit {
		var worklist: [ArenaChunk] = []
		var current = takeNodes()
		while true {
			for node in current {
				if case .subArena(let sub, _) = node { worklist.append(sub) }
			}
			current = []
			guard var next = worklist.popLast() else { break }
			if isKnownUniquelyReferenced(&next) {
				current = next.takeNodes()
			}
		}
	}

	/// the nodes, removing them from the payload.
	private func takeNodes() -> [ArenaNode] {
		storage.withLock { payload in
			let nodes = payload.nodes
			payload.nodes = []
			return nodes
		}
	}
}

// MARK: - ViewNode

/// a view's whole subtree, flat.
///
/// the chunk reference is shared on copy; every settling door rewrites the
/// chunk it touches into a new one, so a derived node never changes the bytes
/// an earlier node renders (`adding` is copy-on-write, not mutate-in-place).
public struct ViewNode: ArenaBackedView, Identified {
	/// the chunk holding this node's arena, or `nil` for the empty node.
	var chunk: ArenaChunk?
	/// the id `Identified` asked to keep: kept beside the arena, so every copy
	/// carries it without touching a shared chunk.
	public var stableID: String?

	/// the 8-byte identity this node's rendered id derives from, when it has one.
	///
	/// computed over the arena rather than stored: `ViewNode` is two words by
	/// law (the chunk reference plus the readable id), and
	/// `MemoryLayout<ViewNode>.size` is pinned at 24 by `ActorForEachTests`, so
	/// a second 9-byte `IDToken?` field cannot ride beside them. the root's own
	/// attribute bag already names the token — `.idToken` and `.scopedID` carry
	/// it there — so the accessor reads that bag and allocates nothing.
	///
	/// a readable id (`.id("literal")`, an anchor's slug) derives from no hash
	/// and reports `nil`: the honest answer, since nothing about its spelling
	/// came from a token.
	public var stableToken: IDToken? { rootToken }

	/// the first token-bearing id in the root's own attribute bag.
	///
	/// a `.subArena` root is followed to the element it links, exactly as
	/// `adding` settles it; content whose root is not an element or a raw
	/// render has no identity of its own and reports `nil`.
	private var rootToken: IDToken? {
		guard let chunk else { return nil }
		var current = chunk
		while true {
			let payload = current.snapshot()
			guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { return nil }
			switch payload.nodes[Int(payload.rootFirst)] {
			case .element(_, _, let attrs, _, _, _, _), .rawRender(let attrs, _, _, _):
				for attribute in attrs {
					if let token = attribute.idTokenValue { return token }
				}
				return nil
			case .subArena(let sub, _):
				current = sub
			default:
				return nil
			}
		}
	}

	/// whether this node's root element already declares `id` — a literal `id`
	/// spelling or a minted id token — following a sub-arena root to the element
	/// it links.
	///
	/// the page-region check a scene host needs: a body that already renders
	/// `WebUIServer.pageRegion` must not be wrapped in a second element with the
	/// same id.
	package func declaresID(_ id: String) -> Bool {
		guard let chunk else { return false }
		var current = chunk
		while true {
			let payload = current.snapshot()
			guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { return false }
			switch payload.nodes[Int(payload.rootFirst)] {
			case .element(_, _, let attrs, _, _, _, _), .rawRender(let attrs, _, _, _):
				for attribute in attrs {
					if case .id(let value) = attribute, value == id { return true }
					if let token = attribute.idTokenValue, token.domID == id { return true }
				}
				return false
			case .subArena(let sub, _):
				current = sub
			default:
				return false
			}
		}
	}

	/// the node that renders nothing.
	public static let empty = ViewNode(chunk: nil)

	/// whether this node has no arena at all.
	public var isEmpty: Bool { chunk == nil }

	/// a node is its own fast path.
	public var viewNode: ViewNode { self }

	init(chunk: ArenaChunk?, stableID: String? = nil) {
		self.chunk = chunk
		self.stableID = stableID
	}

	// MARK: construction

	/// escaped text.
	package static func text(_ text: String) -> ViewNode {
		node(.text(text, next: ArenaNode.none))
	}

	/// pre-rendered markup, with its provenance.
	package static func trusted(_ markup: String, from source: TrustedSource) -> ViewNode {
		node(.trustedMarkup(markup, source: source, next: ArenaNode.none))
	}

	/// a view that renders through its own `render(into:)`.
	///
	/// the closure writes bytes the arena never inspects, so it gets no
	/// manifest: a site that renders arena content goes through
	/// ``rawRender(marking:_:)``, whose closure is handed the walk's manifest.
	package static func rawRender(_ render: @escaping @Sendable (inout HTMLBuffer) -> Void) -> ViewNode {
#if !hasFeature(Embedded)
		let site = RawRenderSite(body: { buffer, _ in render(&buffer) }, harvests: false)
#else
		let site = RawRenderSite(body: render)
#endif
		return node(.rawRender(
			attrs: [],
			controls: [],
			site: site,
			next: ArenaNode.none
		))
	}

#if !hasFeature(Embedded)
	/// a view that renders through its own `render(into:)` and claims what its
	/// bytes carry.
	///
	/// the closure receives the walk's manifest, so it can render arena content
	/// into the same harvest pass; `marks` is what the walk records for facts
	/// the bytes spell but no attribute bag states (a `WebUIIcon`'s `icon`
	/// class is the one such fact today).
	package static func rawRender(
		marking marks: ManifestMarks,
		_ render: @escaping @Sendable (inout HTMLBuffer, inout DocumentManifest?) -> Void
	) -> ViewNode {
		node(.rawRender(
			attrs: [],
			controls: [],
			site: RawRenderSite(body: render, marks: marks, harvests: true),
			next: ArenaNode.none
		))
	}
#endif

	/// a value that renders nothing, carried for an ancestor to read.
	///
	/// the flat builder turns every expression into a node, so a view whose
	/// product is data rather than markup (a chart's marks) has nowhere else to
	/// put the value. `payloads(_:)` walks a subtree for them, in render order.
	public static func payload(_ value: some Sendable) -> ViewNode {
		node(.payload(value, next: ArenaNode.none))
	}

	/// one element, its children spliced in or linked as a sub-arena.
	///
	/// the stable identity is the first `.id` in the element's own bag — the
	/// same entry `mergeAttributes` ships — so a node never reports an id
	/// nothing renders. a bag with no id leaves `stableID` nil for an outer
	/// modifier to settle.
	package static func element(
		tag: Tag,
		attributes: [ElementAttribute] = [],
		controls: [ControlBinding] = [],
		children: ViewNode = .empty
	) -> ViewNode {
		let isVoid = tag.isVoid
		let stableID = attributes.firstID
		if !isVoid, let childChunk = children.chunk {
			let childPayload = childChunk.snapshot()
			if childPayload.rootFirst >= 0, !childPayload.nodes.isEmpty {
				if childPayload.nodes.count <= spliceThreshold {
					// one array: the element, then its children's nodes shifted by one
					let base: Int32 = 1
					var nodes: [ArenaNode] = []
					nodes.reserveCapacity(1 + childPayload.nodes.count)
					nodes.append(.element(
						tag: tag,
						void: false,
						attrs: attributes,
						controls: controls,
						firstChild: childPayload.rootFirst + base,
						lastChild: childPayload.rootLast + base,
						next: ArenaNode.none
					))
					for child in childPayload.nodes { nodes.append(child.rebased(by: base)) }
					return ViewNode(
						chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: 0, rootLast: 0)),
						stableID: stableID
					)
				}
				// O(1): the child stays where it is and the chain links to it
				var nodes: [ArenaNode] = []
				nodes.reserveCapacity(2)
				nodes.append(.element(
					tag: tag,
					void: false,
					attrs: attributes,
					controls: controls,
					firstChild: 1,
					lastChild: 1,
					next: ArenaNode.none
				))
				nodes.append(.subArena(childChunk, next: ArenaNode.none))
				return ViewNode(
					chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: 0, rootLast: 0)),
					stableID: stableID
				)
			}
		}
		var leaf = node(.element(
			tag: tag,
			void: isVoid,
			attrs: attributes,
			controls: controls,
			firstChild: ArenaNode.none,
			lastChild: ArenaNode.none,
			next: ArenaNode.none
		))
		leaf.stableID = stableID
		return leaf
	}

	/// a component, page or island's closed style catalog, with its content.
	///
	/// the node writes no bytes and renders `children` in order; it exists so
	/// the harvest can compile the rules the page might address. the children
	/// splice or link by the same `spliceThreshold` rule an element keeps, so a
	/// scope wrapping a small subtree costs one extra node and a scope wrapping
	/// a big one costs one link.
	package static func styleScope(_ styles: [Style], children: ViewNode = .empty) -> ViewNode {
		wrapped(children: children) { first, last in
			.styleScope(styles, firstChild: first, lastChild: last, next: ArenaNode.none)
		}
	}

	/// the control roles a subtree inherits, with its content.
	///
	/// transparent in bytes, like ``styleScope(_:children:)``: the walk pushes
	/// the context on entry and restores the outer one after the children.
	package static func styleContext(_ context: InheritedStyleContext, children: ViewNode = .empty) -> ViewNode {
		wrapped(children: children) { first, last in
			.styleContext(context, firstChild: first, lastChild: last, next: ArenaNode.none)
		}
	}

	/// this subtree under an identity scope folded from `salt`.
	///
	/// the scope is what makes a reused component's identities distinct: two
	/// instances of one declaration under two salts are two scopes, so their
	/// `.scopedID`/`.scopedFor`/scoped-aria references resolve to two id pairs.
	/// it writes no bytes, and an empty node stays the empty node — a scope
	/// around nothing must not turn a block into a non-empty one.
	public func idScope(_ salt: UInt64) -> ViewNode {
		guard !isEmpty else { return .empty }
		return Self.wrapped(children: self) { first, last in
			.idScope(salt: salt, firstChild: first, lastChild: last, next: ArenaNode.none)
		}
	}

	/// this subtree under a scope folded from a hashable key — a keyed loop
	/// element's identity.
	///
	/// the fold is fnv-1a over the key's `description`, never `Hasher`: a
	/// `Hasher` is seeded per process, so a key-derived id would differ between
	/// two runs of the same server and between the host and a wasm island. the
	/// parameter is `CustomStringConvertible` because the fold has to spell the
	/// key, and `String(describing:)` reaches for reflection that an embedded
	/// target cannot link.
	///
	/// `key:` is a label, not a style choice: an integer literal is both a salt
	/// and a key, so an unlabelled overload would let `idScope(7)` silently fold
	/// the text `"7"` instead of the word `7`.
	public func idScope(key: some Hashable & CustomStringConvertible) -> ViewNode {
		idScope(ScopeSalt.fold(key))
	}

#if !hasFeature(Embedded)
	/// a capability island's mount point, with its server-rendered fallback.
	///
	/// `children` is the markup the region shows before (or without) the
	/// artifact, so it renders exactly like any other children and the mount
	/// contributes no bytes of its own. `resize` asks the engine to re-render
	/// the region at its measured container width; `argsJSON` is the payload
	/// the region carries in `data-webui-args`.
	package static func islandMount(
		_ island: IslandDescriptor,
		argsJSON: String = "",
		resize: Bool = false,
		children: ViewNode = .empty
	) -> ViewNode {
		wrapped(children: children) { first, last in
			.islandMount(island, argsJSON: argsJSON, resize: resize, firstChild: first, lastChild: last, next: ArenaNode.none)
		}
	}
#endif

	/// one transparent container around `children`.
	///
	/// the child chunk is spliced into the parent when it is at most
	/// `spliceThreshold` nodes and linked as a `.subArena` in O(1) when it is
	/// larger — the same rule `element` keeps, so a modifier chain over a
	/// transparent node cannot reintroduce the O(D²) copy the threshold exists
	/// to prevent. `make` receives the child range, already rebased.
	private static func wrapped(
		children: ViewNode,
		_ make: (Int32, Int32) -> ArenaNode
	) -> ViewNode {
		if let childChunk = children.chunk {
			let childPayload = childChunk.snapshot()
			if childPayload.rootFirst >= 0, !childPayload.nodes.isEmpty {
				if childPayload.nodes.count <= spliceThreshold {
					let base: Int32 = 1
					var nodes: [ArenaNode] = []
					nodes.reserveCapacity(1 + childPayload.nodes.count)
					nodes.append(make(childPayload.rootFirst + base, childPayload.rootLast + base))
					for child in childPayload.nodes { nodes.append(child.rebased(by: base)) }
					return ViewNode(chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: 0, rootLast: 0)))
				}
				var nodes: [ArenaNode] = []
				nodes.reserveCapacity(2)
				nodes.append(make(1, 1))
				nodes.append(.subArena(childChunk, next: ArenaNode.none))
				return ViewNode(chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: 0, rootLast: 0)))
			}
		}
		return node(make(ArenaNode.none, ArenaNode.none))
	}

	/// siblings in one chunk when they are small, linked when they are not.
	///
	/// the capacity is reserved up front, so a list of many small parts lands in
	/// exactly one array — one `snapshot()` lock at render, not one per part.
	package static func group(_ parts: [ViewNode]) -> ViewNode {
		var entries: [(node: ViewNode, chunk: ArenaChunk, payload: ChunkPayload)] = []
		entries.reserveCapacity(parts.count)
		var capacity = 0
		for part in parts {
			guard let chunk = part.chunk else { continue }
			let payload = chunk.snapshot()
			guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { continue }
			entries.append((part, chunk, payload))
			capacity += payload.nodes.count <= spliceThreshold ? payload.nodes.count : 1
		}
		if entries.isEmpty { return .empty }
		// a lone live part is returned as it came in: no copy, no lost stable id
		if entries.count == 1, let only = entries.first { return only.node }

		var nodes: [ArenaNode] = []
		nodes.reserveCapacity(capacity)
		var roots: [Int32] = []
		var lasts: [Int32] = []
		roots.reserveCapacity(entries.count)
		lasts.reserveCapacity(entries.count)
		for entry in entries {
			if entry.payload.nodes.count <= spliceThreshold {
				let base = Int32(nodes.count)
				for node in entry.payload.nodes { nodes.append(node.rebased(by: base)) }
				roots.append(entry.payload.rootFirst + base)
				lasts.append(entry.payload.rootLast + base)
			} else {
				let index = Int32(nodes.count)
				nodes.append(.subArena(entry.chunk, next: ArenaNode.none))
				roots.append(index)
				lasts.append(index)
			}
		}
		for index in 0..<(roots.count - 1) {
			let last = Int(lasts[index])
			nodes[last] = nodes[last].settingNext(roots[index + 1])
		}
		return ViewNode(chunk: ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: roots[0], rootLast: lasts[lasts.count - 1])))
	}

	/// a node for a recursive domain value, built without recursing.
	///
	/// `children` is asked once per value, when that value's frame is pushed;
	/// `wrap` is called once per value, after its children's frames have
	/// finished, and receives them in `children` order. the walk keeps one frame
	/// per open level on the heap — the value, its children, the next child to
	/// descend into, and the nodes built so far — so the call stack stays O(1)
	/// and a domain 50,000 links deep builds wherever a 50,000-deep render does.
	///
	/// the closures are synchronous and non-escaping, and `T` carries no
	/// concurrency requirement: the caller supplies the domain, `tree` only
	/// sequences it.
	public static func tree<T>(
		root: T,
		children: (T) -> [T],
		wrap: (T, [ViewNode]) -> ViewNode
	) -> ViewNode {
		var stack: [(value: T, childValues: [T], nextChild: Int, built: [ViewNode])] = []
		stack.append((value: root, childValues: children(root), nextChild: 0, built: []))
		var rootNode = ViewNode.empty
		while !stack.isEmpty {
			let top = stack.count - 1
			let nextChild = stack[top].nextChild
			if nextChild < stack[top].childValues.count {
				// descend: the parent frame stays open, the child starts its own
				let value = stack[top].childValues[nextChild]
				stack[top].nextChild = nextChild + 1
				stack.append((value: value, childValues: children(value), nextChild: 0, built: []))
			} else {
				// finish: every child is built, so the parent is ready to wrap
				let frame = stack.removeLast()
				let node = wrap(frame.value, frame.built)
				if stack.isEmpty {
					rootNode = node
				} else {
					stack[stack.count - 1].built.append(node)
				}
			}
		}
		return rootNode
	}

	/// a one-node chunk, rooted at node zero.
	private static func node(_ node: ArenaNode) -> ViewNode {
		ViewNode(chunk: ArenaChunk(ChunkPayload(nodes: [node], rootFirst: 0, rootLast: 0)))
	}

	// MARK: settling

	/// settle attributes and controls onto this node's first element.
	///
	/// the rules, in order: an element root takes them directly (depth stays
	/// one); a `.rawRender` root carries them around its closure; a root that
	/// is a `.subArena` walks iteratively to the element it links (rewriting
	/// each chunk on the path, never the shared originals); content with no
	/// element at all is wrapped so the contributions settle the way the string
	/// path settles them; the empty node is a no-op.
	///
	/// `stableID` is first-wins: `mergeAttributes` keeps the first occurrence
	/// of a duplicate key, so the node keeps the first id it can name — the
	/// one its own bag already carries, or else the first `.id` in the batch.
	/// a later `.id` is shadowed in the markup and must not become the
	/// identity a control inherits.
	///
	/// the node is consumed, which is what lets a modifier chain settle in
	/// place: an rvalue chain hands this method the chunk its previous modifier
	/// just built, uniquely referenced, and the attributes append into that
	/// chunk's root node — no new chunk, no node-array copy. a named binding
	/// still copies on the call, so it keeps its own bytes
	/// (`cowReuseIsolation` pins it).
	package consuming func adding(attributes: [ElementAttribute], controls: [ControlBinding] = []) -> ViewNode {
		guard !attributes.isEmpty || !controls.isEmpty else { return self }
		var arena = self.chunk
		let inheritedID = self.stableID
		_ = consume self
		guard arena != nil else { return ViewNode(chunk: nil, stableID: inheritedID) }
		let settledID = inheritedID ?? attributes.firstID
		if isKnownUniquelyReferenced(&arena),
			Self.appendInPlace(&arena, attributes: attributes, controls: controls) {
			return ViewNode(chunk: arena, stableID: settledID)
		}
		guard let root = arena else { return ViewNode(chunk: nil, stableID: inheritedID) }
		return ViewNode(
			chunk: Self.attaching(attributes: attributes, controls: controls, to: root),
			stableID: settledID
		)
	}

	/// append one batch onto a uniquely referenced chunk's root element.
	///
	/// returns `false`, leaving the chunk untouched, when the root is not an
	/// element or a raw-render node: a `.subArena` root and a text root settle
	/// through `attaching`, whose walk is what keeps the contribution at depth
	/// one (and which copies the chunks it rewrites).
	///
	/// the node's reference to the bag is dropped *before* the append: the
	/// arrays a `case` pattern binds share storage with the node still stored in
	/// `payload.nodes[index]`, so an append into them would copy the whole bag
	/// (copy-on-write, once per modifier — a chain of M modifiers is O(M^2)).
	/// writing a placeholder first leaves the bound arrays uniquely referenced,
	/// so `append(contentsOf:)` grows their own storage instead, which is
	/// amortized O(1) per modifier.
	private static func appendInPlace(
		_ arena: inout ArenaChunk?,
		attributes: [ElementAttribute],
		controls: [ControlBinding]
	) -> Bool {
		guard let chunk = arena else { return false }
		return chunk.storage.withLock { payload -> Bool in
			guard payload.rootFirst >= 0, Int(payload.rootFirst) < payload.nodes.count else { return false }
			let index = Int(payload.rootFirst)
			switch payload.nodes[index] {
			case .element(let tag, let isVoid, var attrs, var bound, let firstChild, let lastChild, let next):
				payload.nodes[index] = .text("", next: ArenaNode.none)
				bound.reserveCapacity(bound.count + controls.count)
				attrs.append(contentsOf: attributes)
				bound.append(contentsOf: controls)
				payload.nodes[index] = .element(
					tag: tag,
					void: isVoid,
					attrs: attrs,
					controls: bound,
					firstChild: firstChild,
					lastChild: lastChild,
					next: next
				)
				return true
			case .rawRender(var attrs, var bound, let site, let next):
				payload.nodes[index] = .text("", next: ArenaNode.none)
				attrs.reserveCapacity(attrs.count + attributes.count)
				bound.reserveCapacity(bound.count + controls.count)
				attrs.append(contentsOf: attributes)
				bound.append(contentsOf: controls)
				payload.nodes[index] = .rawRender(attrs: attrs, controls: bound, site: site, next: next)
				return true
			default:
				return false
			}
		}
	}

	/// attach `attributes` and `controls` to the element a chunk links to,
	/// copying every chunk it rewrites so the shared originals keep their bytes.
	private static func attaching(
		attributes: [ElementAttribute],
		controls: [ControlBinding],
		to root: ArenaChunk
	) -> ArenaChunk {
		var parents: [(chunk: ArenaChunk, index: Int32)] = []
		var current = root
		while true {
			let payload = current.snapshot()
			guard payload.rootFirst >= 0, !payload.nodes.isEmpty else { return root }
			let index = payload.rootFirst
			switch payload.nodes[Int(index)] {
			case .element, .rawRender:
				var settled = rewriting(current, at: index) { node in
					switch node {
					case .element(let tag, let isVoid, let attrs, let bound, let firstChild, let lastChild, let next):
						node = .element(
							tag: tag,
							void: isVoid,
							attrs: attrs + attributes,
							controls: bound + controls,
							firstChild: firstChild,
							lastChild: lastChild,
							next: next
						)
					case .rawRender(let attrs, let bound, let site, let next):
						node = .rawRender(attrs: attrs + attributes, controls: bound + controls, site: site, next: next)
					default:
						break
					}
				}
				for parent in parents.reversed() {
					settled = relinking(parent.chunk, at: parent.index, to: settled)
				}
				return settled
			case .subArena(let sub, _):
				parents.append((current, index))
				current = sub
			case .text, .trustedMarkup, .payload, .styleScope, .styleContext, .idScope:
				return attachWrapper(
					leaf: current,
					attributes: attributes,
					controls: controls,
					parents: parents
				)
#if !hasFeature(Embedded)
			case .islandMount:
				return attachWrapper(
					leaf: current,
					attributes: attributes,
					controls: controls,
					parents: parents
				)
#endif
			}
		}
	}

	/// wrap a root with no element in a settling node: the wrapper contributes
	/// the attributes and then lets the buffer fold them into the first tag it
	/// renders — or wrap the text in a span — exactly as
	/// `settlePendingAttributes` does. a transparent container settles the same
	/// way: the first element its children render is the one that takes the
	/// contribution.
	private static func attachWrapper(
		leaf: ArenaChunk,
		attributes: [ElementAttribute],
		controls: [ControlBinding],
		parents: [(chunk: ArenaChunk, index: Int32)]
	) -> ArenaChunk {
#if !hasFeature(Embedded)
		let site = RawRenderSite(body: { buffer, manifest in
			ViewNode.renderChunk(leaf, into: &buffer, harvesting: &manifest)
		}, harvests: true)
#else
		let site = RawRenderSite(body: { buffer in
			ViewNode.renderChunk(leaf, into: &buffer)
		})
#endif
		let wrapper = ArenaNode.rawRender(
			attrs: attributes,
			controls: controls,
			site: site,
			next: ArenaNode.none
		)
		var settled = ArenaChunk(ChunkPayload(nodes: [wrapper], rootFirst: 0, rootLast: 0))
		for parent in parents.reversed() {
			settled = relinking(parent.chunk, at: parent.index, to: settled)
		}
		return settled
	}

	/// a copy of `chunk` with one node rewritten — the copy is what makes a
	/// derived node's attributes invisible to the node it came from.
	private static func rewriting(_ chunk: ArenaChunk, at index: Int32, _ body: (inout ArenaNode) -> Void) -> ArenaChunk {
		let payload = chunk.snapshot()
		var nodes = payload.nodes
		body(&nodes[Int(index)])
		return ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: payload.rootFirst, rootLast: payload.rootLast))
	}

	/// a copy of `chunk` whose root `.subArena` link points at `child`.
	private static func relinking(_ chunk: ArenaChunk, at index: Int32, to child: ArenaChunk) -> ArenaChunk {
		rewriting(chunk, at: index) { node in
			guard case .subArena(_, let next) = node else { return }
			node = .subArena(child, next: next)
		}
	}

	// MARK: rendering

	/// one frame of the walk: a sibling chain to continue, an element to close,
	/// or a control-role context to restore.
	enum Frame {
		case chain([ArenaNode], Int32)
		case close
		/// restore the outer control-role context once a `.styleContext`
		/// subtree has rendered. pushed only by `.styleContext`, so a body with
		/// no contexts never pays for it beyond the enum's tag.
		case popStyleContext
		/// restore the outer identity scope — and its control ordinal — once an
		/// `.idScope` subtree has rendered. pushed only by `.idScope`, so a body
		/// with no scopes never pays for it beyond the enum's tag.
		case popScope(IDToken, UInt64)
	}

	/// the walk. one explicit frame stack — never a call per level, so depth is
	/// bounded by memory rather than by the thread's stack.
	public func render(into buffer: inout HTMLBuffer) {
		guard let chunk else { return }
#if !hasFeature(Embedded)
		var manifest: DocumentManifest? = nil
		Self.renderChunk(chunk, into: &buffer, harvesting: &manifest)
#else
		Self.renderChunk(chunk, into: &buffer)
#endif
	}

#if !hasFeature(Embedded)
	/// the walk, recording what it renders into `manifest`.
	///
	/// one pass writes the bytes and harvests the document facts
	/// (``DocumentManifest``) a page's assembly needs: the style catalogs it
	/// passed through, the islands it mounted, and whether it emitted framework
	/// markup. `nil` is the wasm path and the plain ``render(into:)`` door: no
	/// manifest, no harvest, and the bytes are exactly the ones a render with
	/// an empty manifest writes.
	///
	/// a `.styleContext` pushes an `InheritedStyleContext` frame, so the
	/// context a node renders under is an O(1) stack pop away — and
	/// `.styleScope`/`.styleContext`/`.islandMount` are all transparent: they
	/// write no bytes of their own and their children render in order.
	public func render(into buffer: inout HTMLBuffer, harvesting manifest: inout DocumentManifest?) {
		guard let chunk else { return }
		Self.renderChunk(chunk, into: &buffer, harvesting: &manifest)
	}
#endif

	/// the walk, seeded at `seedScope`.
	///
	/// a fragment re-rendered inside a scope must resolve its declaration-site
	/// ids against the scope the page rendered it under, or the ids the patch
	/// addresses would be the ones a root render would have minted. the seed is
	/// the scope the fragment's subtree sat at — `.root` is a whole page.
	public func render(into buffer: inout HTMLBuffer, seedScope: IDToken) {
		guard let chunk else { return }
#if !hasFeature(Embedded)
		var manifest: DocumentManifest? = nil
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope, harvesting: &manifest)
#else
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope)
#endif
	}

#if !hasFeature(Embedded)
	/// the walk, seeded at `seedScope`, recording what it renders into `manifest`.
	public func render(
		into buffer: inout HTMLBuffer,
		seedScope: IDToken,
		harvesting manifest: inout DocumentManifest?
	) {
		guard let chunk else { return }
		Self.renderChunk(chunk, into: &buffer, seedScope: seedScope, harvesting: &manifest)
	}

	static func renderChunk(_ chunk: ArenaChunk, into buffer: inout HTMLBuffer) {
		var manifest: DocumentManifest? = nil
		renderChunk(chunk, into: &buffer, harvesting: &manifest)
	}

	static func renderChunk(
		_ chunk: ArenaChunk,
		into buffer: inout HTMLBuffer,
		seedScope: IDToken = .root,
		harvesting manifest: inout DocumentManifest?
	) {
		let payload = chunk.snapshot()
		guard payload.rootFirst >= 0 else { return }
		var stack: [Frame] = []
		stack.reserveCapacity(32)
		stack.append(.chain(payload.nodes, payload.rootFirst))
		// the identity scope this node renders under, and how many unnamed
		// control bindings this scope has minted so far. both ride the walk's
		// own stack, so a scope at depth one is the one a node 200,000 levels
		// down reads, and no second TaskLocal is involved.
		var scope = seedScope
		var controlOrdinal: UInt64 = 0
		// every component identity this pass emits, so a repeat is reported
		// once through the environment. an island holds no storage and reports
		// nothing.
		var seenComponentIDs = ComponentIDSightings()
		// the inherited control-role contexts, innermost last: pushed on a
		// `.styleContext` entry, popped when its subtree closes. one array, so
		// 2,000 nested contexts cost 2,000 values and no recursion.
		var contexts: [InheritedStyleContext] = []
#if !hasFeature(Embedded)
		// styled-class tokens a non-harvesting raw-render site wrote that the
		// manifest had not recorded yet when it rendered: a catalog may record the
		// same style later in the pass, so the verdict waits for the walk's end.
		var lostStyledTokens: [UInt64] = []
#endif
		while let frame = stack.popLast() {
			switch frame {
			case .close:
				buffer.endElement()
			case .popStyleContext:
				contexts.removeLast()
			case .popScope(let previous, let ordinal):
				scope = previous
				controlOrdinal = ordinal
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .text(let text, let next):
					buffer.appendEscaped(text)
					push(&stack, nodes, next)
				case .trustedMarkup(let markup, _, let next):
					buffer.append(markup)
					push(&stack, nodes, next)
				case .payload(_, let next):
					// a payload contributes no bytes; it is read by `payloads(_:)`.
					push(&stack, nodes, next)
				case .rawRender(let attrs, let controls, let site, let next):
#if !hasFeature(Embedded)
					// a raw-render node's bag carries the classes its closure
					// will fold into the first tag it writes, so the walk
					// harvests it exactly as it harvests an element's bag, and
					// the site's own marks are the facts its bytes claim but no
					// bag states.
					if manifest != nil {
						Self.harvestClasses(attrs, into: &manifest)
						if site.marks.contains(.icons) {
							// an icon class is the framework's own component
							// class, so the one claim sets the pair
							// `harvestClasses` sets for a `class="icon"` token.
							manifest?.markUsesIcons()
							manifest?.markUsesDesignSystem()
						}
					}
#endif
					renderRaw(
						attrs,
						controls,
						site,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						harvesting: &manifest,
						sightings: &seenComponentIDs,
						lostStyled: &lostStyledTokens
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					push(&stack, nodes, next)
				case .element(let tag, let isVoid, let attrs, let controls, let firstChild, _, let next):
#if !hasFeature(Embedded)
					if manifest != nil { Self.harvestClasses(attrs, into: &manifest) }
#endif
					openElement(
						tag: tag,
						isVoid: isVoid,
						attributes: attrs,
						controls: controls,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					if isVoid {
						push(&stack, nodes, next)
					} else {
						// pop order: children, then the close, then the sibling
						push(&stack, nodes, next)
						stack.append(.close)
						push(&stack, nodes, firstChild)
					}
				case .subArena(let sub, let next):
					push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(let styles, let firstChild, _, let next):
					// transparent: the catalog emits no bytes, its children do.
#if !hasFeature(Embedded)
					manifest?.record(styles: styles)
#else
					_ = styles
#endif
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
				case .styleContext(let inherited, let firstChild, _, let next):
					// transparent: enter the context, render the children, and
					// restore the outer one — the pop rides the same stack, so
					// nesting costs no call.
					push(&stack, nodes, next)
					stack.append(.popStyleContext)
					contexts.append(inherited)
					push(&stack, nodes, firstChild)
				case .idScope(let salt, let firstChild, _, let next):
					// transparent: enter the scope, render the children, and
					// restore the outer one. the ordinals restart inside a scope
					// because a scope's controls are numbered within it — that is
					// what makes the same subtree mint the same ids on every
					// render, and two instances mint different ones.
					push(&stack, nodes, next)
					stack.append(.popScope(scope, controlOrdinal))
					scope = scope.child(salt)
					controlOrdinal = 0
					push(&stack, nodes, firstChild)
#if !hasFeature(Embedded)
				case .islandMount(let island, _, let resize, let firstChild, _, let next):
					// transparent: the children are the server-rendered
					// fallback the region paints before the artifact mounts.
					manifest?.record(island: island, resizes: resize)
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
#endif
				}
			}
		}
#if !hasFeature(Embedded)
		// one compile per walk, not one per scope: the sheet is built from every
		// style the walk recorded, deduplicated by token.
		manifest?.compileStyles()
		// the walk is over: a token a site left unrecorded reports only when the
		// final manifest still declares no rule for it.
		if !lostStyledTokens.isEmpty, let environment = RenderEnvironment.current {
			var lost = false
			if let manifest {
				let declared = Set(manifest.styles.map { $0.token.hash & styledTokenMask })
				if lostStyledTokens.contains(where: { !declared.contains($0) }) { lost = true }
			} else {
				lost = true
			}
			if lost { environment.lostStyledClassInRawRender("raw-render") }
		}
#endif
	}
#else
	static func renderChunk(
		_ chunk: ArenaChunk,
		into buffer: inout HTMLBuffer,
		seedScope: IDToken = .root
	) {
		let payload = chunk.snapshot()
		guard payload.rootFirst >= 0 else { return }
		var stack: [Frame] = []
		stack.reserveCapacity(32)
		stack.append(.chain(payload.nodes, payload.rootFirst))
		var scope = seedScope
		var controlOrdinal: UInt64 = 0
		var seenComponentIDs = ComponentIDSightings()
		var contexts: [InheritedStyleContext] = []
		while let frame = stack.popLast() {
			switch frame {
			case .close:
				buffer.endElement()
			case .popStyleContext:
				contexts.removeLast()
			case .popScope(let previous, let ordinal):
				scope = previous
				controlOrdinal = ordinal
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .text(let text, let next):
					buffer.appendEscaped(text)
					push(&stack, nodes, next)
				case .trustedMarkup(let markup, _, let next):
					buffer.append(markup)
					push(&stack, nodes, next)
				case .payload(_, let next):
					push(&stack, nodes, next)
				case .rawRender(let attrs, let controls, let site, let next):
					renderRaw(
						attrs,
						controls,
						site,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					push(&stack, nodes, next)
				case .element(let tag, let isVoid, let attrs, let controls, let firstChild, _, let next):
					openElement(
						tag: tag,
						isVoid: isVoid,
						attributes: attrs,
						controls: controls,
						scope: scope,
						controlOrdinal: controlOrdinal,
						into: &buffer,
						sightings: &seenComponentIDs
					)
					controlOrdinal += Self.unnamedControlCount(controls)
					if isVoid {
						push(&stack, nodes, next)
					} else {
						push(&stack, nodes, next)
						stack.append(.close)
						push(&stack, nodes, firstChild)
					}
				case .subArena(let sub, let next):
					push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(_, let firstChild, _, let next):
					push(&stack, nodes, next)
					push(&stack, nodes, firstChild)
				case .styleContext(let inherited, let firstChild, _, let next):
					push(&stack, nodes, next)
					stack.append(.popStyleContext)
					contexts.append(inherited)
					push(&stack, nodes, firstChild)
				case .idScope(let salt, let firstChild, _, let next):
					push(&stack, nodes, next)
					stack.append(.popScope(scope, controlOrdinal))
					scope = scope.child(salt)
					controlOrdinal = 0
					push(&stack, nodes, firstChild)
				}
			}
		}
	}
#endif

	/// record every component identity `attributes` wires into `seen`, reporting
	/// a repeat through the environment's `duplicateControlID` (host-only: the
	/// walk's identity storage is an island's to skip).
	#if !hasFeature(Embedded)
	static func noteComponentIDs(_ attributes: [ElementAttribute], into seen: inout Set<UInt64>) {
		let environment = RenderEnvironment.current
		for attribute in attributes {
			guard case .wire(let wire) = attribute else { continue }
			let identity = wire.component.token.domIdentity
			if !seen.insert(identity).inserted {
				environment?.duplicateControlID(wire.component.value)
			}
		}
	}
	#endif

#if !hasFeature(Embedded)
	/// record the framework markup one element's attribute bag carries.
	///
	/// this is the typed replacement for scanning the rendered body for
	/// `class="icon"`: the walk knows the class tokens it is about to write, so
	/// it reads them off the bag instead of off the bytes. only the class bag is
	/// inspected — a `data-` value that happens to contain `icon` never counts.
	private static func harvestClasses(_ attributes: [ElementAttribute], into manifest: inout DocumentManifest?) {
		for attribute in attributes {
			switch attribute {
			case .class(let name):
				for token in name.value.split(whereSeparator: isClassTokenSeparator) {
					if token == "icon" { manifest?.markUsesIcons() }
					if isDesignSystemClassToken(token) { manifest?.markUsesDesignSystem() }
				}
			case .sheetClass(let selector):
				// the typed door stores a resolved sheet selector, so the flag is
				// the door's own meaning — no token census needed. it was invisible
				// here while the switch matched only `.class`, which meant the
				// *preferred* typed door silently dropped the flag its string twin
				// set; three wave-3 workers hit that independently.
				for token in selector.split(whereSeparator: isClassTokenSeparator) where token == "icon" {
					manifest?.markUsesIcons()
				}
				manifest?.markUsesDesignSystem()
			case .styled(let style):
				// the attribute door names a `w-…` token whose rule only exists if
				// this walk records the style. it did not, so `.styled(Style)` as an
				// attribute shipped a class with no rule behind it — the same defect
				// class as `.sheetClass` above, in the other typed door.
				manifest?.record(style: style)
			case .styleToken:
				// a bare token names a class whose rule a catalog carries: there
				// are no declarations here to record, and nothing to flag — the
				// token's spelling is not a control class the census knows.
				continue
			case .staticClass(let bytes):
				// a compile-time class list: the same token census `class=` runs,
				// read off the literal's bytes so no `String` is built for it.
				let facts = Self.staticClassFacts(bytes)
				if facts.icon { manifest?.markUsesIcons() }
				if facts.designSystem { manifest?.markUsesDesignSystem() }
			case .staticSheetClass(let bytes):
				// the `.sheetClass` twin: a class the sheet declares is a
				// design-system fact by construction, and the icon marker is the
				// same token scan.
				let facts = Self.staticClassFacts(bytes)
				if facts.icon { manifest?.markUsesIcons() }
				manifest?.markUsesDesignSystem()
			case .behavior(let name, _), .scopedBehavior(let name, _),
			     .custom(let name, _), .unsafeCustom(let name, _):
				manifest?.record(feature: ClientFeatureTable.feature(forAttributeName: name))
			case .data(let name, _):
				manifest?.record(feature: ClientFeatureTable.feature(forAttributeName: "data-" + name))
			default:
				continue
			}
		}
	}

	/// the framework facts a compile-time class list carries: whether it names
	/// the `icon` marker, and whether it names a ``ControlClass`` the sheet
	/// declares.
	///
	/// the literal's bytes are split on the class separator in place, so the
	/// census `.class` runs over a `String` costs no allocation here.
	private static func staticClassFacts(_ literal: StaticString) -> (icon: Bool, designSystem: Bool) {
		var icon = false
		var designSystem = false
		literal.withUTF8Buffer { bytes in
			var start = 0
			var index = 0
			while index <= bytes.count {
				if index == bytes.count || isClassSeparatorByte(bytes[index]) {
					if index > start {
						let token = bytes[start..<index]
						if token.elementsEqual("icon".utf8) { icon = true }
						if isDesignSystemClassBytes(token) { designSystem = true }
					}
					start = index + 1
				}
				index += 1
			}
		}
		return (icon, designSystem)
	}

	/// the bytes a `class` attribute separates its tokens with: space (0x20),
	/// tab (0x09), newline (0x0a) and carriage return (0x0d).
	///
	/// spelled as codes rather than character escapes so the comparison reads as
	/// the byte test it is.
	private static func isClassSeparatorByte(_ byte: UInt8) -> Bool {
		byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d
	}

	/// ``isDesignSystemClassToken(_:)``'s byte door — the same closed vocabulary,
	/// compared against the literal instead of a `Substring`.
	private static func isDesignSystemClassBytes(_ token: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
		for controlClass in ControlClass.allCases where controlClass.rawValue.utf8.elementsEqual(token) {
			return true
		}
		return false
	}

	/// the whitespace a `class` attribute separates its tokens with.
	private static func isClassTokenSeparator(_ character: Character) -> Bool {
		character.isWhitespace
	}

	/// whether a class token is one the design-system sheet declares.
	///
	/// the wire leaf cannot see the generated `SheetClass` catalog (it lives in
	/// `WebUIDesignSystem`, above this leaf), so the closed vocabulary it can
	/// check is ``ControlClass`` — the 17 measured control selectors — plus the
	/// `icon` marker, which is the framework's own component class. a host's own
	/// class names are never counted, so the flag means "framework markup",
	/// which is what the missing-stylesheet diagnostic asks.
	private static func isDesignSystemClassToken(_ token: Substring) -> Bool {
		for controlClass in ControlClass.allCases where controlClass.cssClass == token {
			return true
		}
		return token == "icon"
	}
#endif

	/// how many control bindings this element leaves to the scope to name.
	///
	/// an explicit id is absolute and consumes no ordinal, so a scope's
	/// ordinals count exactly the controls the walk derives an identity for.
	private static func unnamedControlCount(_ controls: [ControlBinding]) -> UInt64 {
		var count: UInt64 = 0
		for control in controls where control.id == nil { count += 1 }
		return count
	}

	private static func push(_ stack: inout [Frame], _ nodes: [ArenaNode], _ index: Int32) {
		guard index >= 0 else { return }
		stack.append(.chain(nodes, index))
	}

	/// write one element's open tag by the cheapest door its bag allows.
	///
	/// a bag with nothing in it writes the tag and no attribute text at all; a
	/// bag with one plain attribute appends that attribute's bytes straight into
	/// the buffer (`ElementAttribute.writeSingleDirect`, which declines `.aria`,
	/// `.wire` and a rejected url). everything else — a control to wire, two
	/// attributes, a multi-pair case — merges: the routing pair folds in as
	/// `incoming`, so a control's id replaces a caller-supplied duplicate rather
	/// than doubling it, and the merged list is written straight into the tag
	/// by ``HTMLBuffer/beginElementMerged(_:_:)`` instead of being serialized
	/// into one attribute `String` first.
	///
	/// every door writes the bytes `serializeAttr` would have produced, so the
	/// paths cannot drift into different html.
	private static func openElement(
		tag: Tag,
		isVoid: Bool,
		attributes: [ElementAttribute],
		controls: [ControlBinding],
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		sightings: inout ComponentIDSightings
	) {
		if controls.isEmpty {
			if attributes.isEmpty {
				if isVoid {
					buffer.voidElement(tag.rawValue)
				} else {
					buffer.beginElement(tag.rawValue)
					buffer.endOpenTag()
				}
				return
			}
			// the direct door writes one plain pair, and a scoped pair inside a
			// scope is not plain: its value is the declaration-site id folded
			// into the scope path, so it takes the resolving path below. outside
			// a scope the pair is the one the bag already spells.
			if attributes.count == 1, !(attributes[0].isScopeResolved && scope != .root),
				attributes[0].writeSingleDirect(tag: tag.rawValue, isVoid: isVoid, into: &buffer) {
				return
			}
			// the distinct-key door: one `UInt64` pass proves no key repeats, so
			// the tag is the element's own pairs in caller order and nothing is
			// folded, merged or re-ordered. `0` is "the vocabulary cannot prove
			// this key" — a caller-supplied name, a multi-pair case — and a
			// collision is a duplicate key; both fall through to the merge.
			if Self.hasDistinctFastKeys(attributes) {
				let pairs = parsedBag(attributes, scope: scope)
				if isVoid {
					if buffer.voidElementMerged(tag.rawValue, pairs) { return }
				} else if buffer.beginElementMerged(tag.rawValue, pairs) {
					return
				}
			}
		}
		let wired = wireControls(controls, on: tag.rawValue, scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		let folded = foldedBag(
			attributes,
			incoming: wired,
			scope: scope
		)
		if isVoid {
			if buffer.voidElementMerged(tag.rawValue, folded) { return }
#if hasFeature(Embedded)
			buffer.voidElement(tag.rawValue, serializedAttributeText(folded))
#else
			buffer.voidElement(tag.rawValue, folded.map(serializeAttr).joined())
#endif
		} else {
			if buffer.beginElementMerged(tag.rawValue, folded) { return }
#if hasFeature(Embedded)
			buffer.beginElement(tag.rawValue, serializedAttributeText(folded))
#else
			buffer.beginElement(tag.rawValue, folded.map(serializeAttr).joined())
#endif
			buffer.endOpenTag()
		}
	}

	/// whether every attribute in `bag` names a standard key exactly once.
	///
	/// one pass over one `UInt64`: ``ElementAttribute/fastKeyMask`` is `0` for a
	/// case whose key the vocabulary cannot prove, and two attributes that
	/// answer the same bit would spell one key twice — the very collision
	/// `mergeAttributes` exists to fold. either answer sends the element down
	/// the merge path, which writes the same bytes for a bag that needed no
	/// folding and the folded bytes for one that did.
	private static func hasDistinctFastKeys(_ bag: [ElementAttribute]) -> Bool {
		var seen: UInt64 = 0
		for attribute in bag {
			let bit = attribute.fastKeyMask
			guard bit != 0, seen & bit == 0 else { return false }
			seen |= bit
		}
		return !bag.isEmpty
	}

	/// one bag's pairs, in order, resolved against `scope`.
	private static func parsedBag(_ attributes: [ElementAttribute], scope: IDToken) -> [ParsedAttr] {
		var bag: [ParsedAttr] = []
		bag.reserveCapacity(attributes.count)
		for attribute in attributes { attribute.appendParsed(into: &bag, scope: scope) }
		return bag
	}

	/// the merged attribute list for one element: the element's own bag as
	/// `base`, then the routing pairs `wireControls` contributes as `incoming`,
	/// so a control's id replaces a caller-supplied duplicate rather than
	/// doubling it.
	///
	/// one array per side, appended in place — `appendParsed` costs no array of
	/// its own per attribute, and `mergeAttributes` consumes `base`, so the
	/// fold moves it instead of copying it.
	private static func foldedBag(
		_ attributes: [ElementAttribute],
		incoming: [ElementAttribute],
		scope: IDToken
	) -> [ParsedAttr] {
		let base = parsedBag(attributes, scope: scope)
		var incomingBag: [ParsedAttr] = []
		for attribute in incoming { attribute.appendParsed(into: &incomingBag) }
		return mergeAttributes(base: base, incoming: incomingBag)
	}

	/// every payload of type `T` in this subtree, in render order.
	///
	/// the same walk ``render(into:)`` takes — siblings through `next`,
	/// children through `firstChild`, linked chunks through `.subArena` — with
	/// collection in place of bytes. a payload inside a `.rawRender` closure is
	/// invisible here: the arena does not know what the closure holds.
	public func payloads<T: Sendable>(_ type: T.Type) -> [T] {
		guard let chunk else { return [] }
		var found: [T] = []
		let root = chunk.snapshot()
		guard root.rootFirst >= 0 else { return [] }
		var stack: [Frame] = [.chain(root.nodes, root.rootFirst)]
		while let frame = stack.popLast() {
			switch frame {
			case .close, .popStyleContext, .popScope:
				continue
			case .chain(let nodes, let index):
				switch nodes[Int(index)] {
				case .payload(let value, let next):
					if let typed = value as? T { found.append(typed) }
					Self.push(&stack, nodes, next)
				case .element(_, _, _, _, let firstChild, _, let next):
					// children render before the next sibling, so they pop first
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
				case .subArena(let sub, let next):
					Self.push(&stack, nodes, next)
					let subPayload = sub.snapshot()
					if subPayload.rootFirst >= 0 {
						stack.append(.chain(subPayload.nodes, subPayload.rootFirst))
					}
				case .styleScope(_, let firstChild, _, let next), .styleContext(_, let firstChild, _, let next),
					.idScope(_, let firstChild, _, let next):
					// transparent, exactly as at render: no bytes, so no node —
					// the children are visited before the next sibling.
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
#if !hasFeature(Embedded)
				case .islandMount(_, _, _, let firstChild, _, let next):
					// the children are the server-rendered fallback, so a
					// payload inside one is still in this subtree.
					Self.push(&stack, nodes, next)
					Self.push(&stack, nodes, firstChild)
#endif
				case .text(_, let next), .trustedMarkup(_, _, let next), .rawRender(_, _, _, let next):
					Self.push(&stack, nodes, next)
				}
			}
		}
		return found
	}

	/// run a legacy view's closure with its settled attributes contributed.
	///
	/// `addAttribute` prepends, so the bag is contributed in reverse to read
	/// back in the caller's order; the settle call is what folds them into the
	/// first tag the closure writes (or wraps the text it wrote). the leading
	/// space `serializeAttr` emits is stripped: `addAttribute` is the door that
	/// owns separators, and the pre-arena modifiers contributed bare
	/// `key="value"` text — a leading space survives the unparseable-tag
	/// fallback and would double it.
	///
	/// controls mint and register AFTER the content rendered, the same post-order
	/// `EventHandlerModifier` keeps: a wrapped control must not renumber the ids
	/// its own content minted. their pairs go in reversed for the same reason
	/// the bag does — `addAttribute` prepends, so the last one added reads first.
	///
	/// the manifest is threaded into the closure, not held back: a site that
	/// renders arena content harvests into the pass already in flight, which is
	/// what keeps a catalog behind the settle wrapper visible to the sheet.
#if !hasFeature(Embedded)
	private static func renderRaw(
		_ attrs: [ElementAttribute],
		_ controls: [ControlBinding],
		_ site: RawRenderSite,
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		harvesting manifest: inout DocumentManifest?,
		sightings: inout ComponentIDSightings,
		lostStyled: inout [UInt64]
	) {
		let mark = buffer.mark
		guard !attrs.isEmpty || !controls.isEmpty else {
			site.body(&buffer, &manifest)
			reportLostStyledClass(in: buffer, after: mark, attrs: attrs, manifest: manifest, site: site, lost: &lostStyled)
			return
		}
		for parsed in parsedBag(attrs, scope: scope).reversed() {
			buffer.addAttribute(String(serializeAttr(parsed).dropFirst()))
		}
		site.body(&buffer, &manifest)
		let wired = wireControls(controls, on: "a raw-render node", scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		for wire in wired.reversed() {
			buffer.addAttribute(routingAttributeText([wire]))
		}
		buffer.settlePendingAttributes(from: mark)
		reportLostStyledClass(in: buffer, after: mark, attrs: attrs, manifest: manifest, site: site, lost: &lostStyled)
	}
#else
	private static func renderRaw(
		_ attrs: [ElementAttribute],
		_ controls: [ControlBinding],
		_ site: RawRenderSite,
		scope: IDToken,
		controlOrdinal: UInt64,
		into buffer: inout HTMLBuffer,
		sightings: inout ComponentIDSightings
	) {
		let mark = buffer.mark
		guard !attrs.isEmpty || !controls.isEmpty else {
			site.body(&buffer)
			return
		}
		for parsed in parsedBag(attrs, scope: scope).reversed() {
			var piece: [UInt8] = []
			appendSerializedAttr(parsed, into: &piece)
			if !piece.isEmpty { piece.removeFirst() }
			buffer.addAttribute(String(decoding: piece, as: UTF8.self))
		}
		site.body(&buffer)
		let wired = wireControls(controls, on: "a raw-render node", scope: scope, ordinal: controlOrdinal)
		sightings.note(wired)
		for wire in wired.reversed() {
			buffer.addAttribute(routingAttributeText([wire]))
		}
		buffer.settlePendingAttributes(from: mark)
	}
#endif

#if !hasFeature(Embedded)
	/// the low 41 bits a ``StyleToken/cssClass`` spells in its eight base36 digits.
	private static let styledTokenMask: UInt64 = 0x0000_01ff_ffff_ffff

	/// the 41-bit value a `w-<8 base36>` class name encodes, or `nil` for a
	/// spelling that is not one.
	private static func styledTokenValue(_ token: String) -> UInt64? {
		var value: UInt64 = 0
		var digits = 0
		for byte in token.utf8 {
			guard digits >= 2 else { digits += 1; continue }
			let digit: UInt64
			switch byte {
			case 0x30...0x39: digit = UInt64(byte - 0x30)
			case 0x61...0x7a: digit = UInt64(byte - 0x61) + 10
			default: return nil
			}
			value = value &* 36 &+ digit
			digits += 1
			if digits > 10 { return nil }
		}
		return digits == 10 ? value : nil
	}

	/// report a non-harvesting raw-render site whose bytes name a `w-…` class
	/// token no rule in flight declares. host-only: an island has no environment
	/// and no sheet to miss a rule from.
	///
	/// the scan reads whole class-attribute tokens of exactly the styled shape
	/// (``HTMLBuffer/styledClassTokens(after:)``): a longer class name, or a
	/// run of text that happens to contain `w-`, is not a missing rule, so the
	/// false positives the over-approximating byte scan produced are gone.
	///
	/// the walk harvests the site's own attribute bag before rendering it, so
	/// the classes that bag contributes (a `Text`'s `.styled`/`.padding(…)`)
	/// are recorded in `manifest` and answered by the served sheet — they are
	/// not lost rules. only a token absent from the manifest's harvested styles
	/// has no rule to serve. a plain `render(into:)` pass carries no manifest;
	/// its site bag is the only declaration in flight, so its tokens are the
	/// declared set.
	private static func reportLostStyledClass(
		in buffer: HTMLBuffer,
		after mark: Int,
		attrs: [ElementAttribute],
		manifest: DocumentManifest?,
		site: RawRenderSite,
		lost: inout [UInt64]
	) {
		guard !site.harvests, let environment = RenderEnvironment.current else { return }
		let tokens = buffer.styledClassTokens(after: mark)
		guard !tokens.isEmpty else { return }
		var declared: Set<UInt64> = []
		if let manifest {
			declared.reserveCapacity(manifest.styles.count)
			for style in manifest.styles {
				declared.insert(style.token.hash & styledTokenMask)
			}
		} else {
			for attribute in attrs {
				switch attribute {
				case .styled(let style):
					declared.insert(style.token.hash & styledTokenMask)
				case .styleToken(let token):
					declared.insert(token.hash & styledTokenMask)
				default:
					continue
				}
			}
		}
		for token in tokens {
			guard let hash = styledTokenValue(token), !declared.contains(hash) else { continue }
			if manifest == nil {
				// no walk is harvesting: the site bag was the only declaration in
				// flight, so this token has no rule anywhere in the pass.
				environment.lostStyledClassInRawRender("raw-render")
				return
			}
			// a catalog later in the same walk may still record this rule; the
			// verdict is deferred until the manifest is complete.
			lost.append(hash)
		}
	}
#endif
}

// MARK: - style class emission

extension StyleToken {
	/// append this token's ten class-name bytes (`w-` plus eight base36 digits)
	/// to `buffer`, building no `String`.
	///
	/// this is the emit door a style class takes onto an element: ``cssClass``
	/// is the readable spelling, but a page with U styles would then allocate U
	/// class strings per element. `writeBytes(into:)` packs the digits into a
	/// byte array and `appendBytes` moves them into the buffer's own storage, so
	/// `scratch` is the walk's one reusable array rather than one per element.
	package func appendClassBytes(to buffer: inout HTMLBuffer, scratch: inout [UInt8]) {
		scratch.removeAll(keepingCapacity: true)
		writeBytes(into: &scratch)
		buffer.appendBytes(scratch)
	}
}

// MARK: - control wiring doors

/// resolve `controls` against the environment in force, handing it the walk's
/// identity scope.
///
/// ``wireControls(_:on:)`` is the leaf's scope-free door — a host that renders
/// with no scope in force asks it, and it is the one `Menu` and the settle path
/// call. this overload is the walk's: it passes `scope` and `ordinal` to the
/// environment's scope-aware closure, which is where a scoped element's
/// structural id is minted. with nothing installed the explicit ids still ship
/// through the scope-free door, exactly as before.
package func wireControls(
	_ controls: [ControlBinding],
	on element: String,
	scope: IDToken,
	ordinal: UInt64
) -> [ElementAttribute] {
	guard !controls.isEmpty else { return [] }
	guard let environment = RenderEnvironment.current else {
		return wireControls(controls, on: element)
	}
	return environment.scopedControlAttributes(controls, element, scope, ordinal)
}

// MARK: - identity scopes

extension IDToken {
	/// the unscoped root every whole-page render starts at.
	///
	/// a page's own declaration-site ids render their declaration as they always
	/// have at the root, so the scope path is an addition rather than a rewrite:
	/// `.id("literal")` and `.id(ElementID())` keep the bytes they shipped
	/// before a scope existed. only a subtree that asked for a scope resolves
	/// against one.
	public static let root = IDToken(rawHash: StyleHash.offsetBasis)

	/// `local`'s declaration-site id folded into this scope.
	///
	/// the fold is the whole point: a label and the input it names declare two
	/// ids, both fold into the same scope, and two instances of that component
	/// fold into different scopes — so each instance's pair agrees with itself
	/// and with no other instance's.
	public func scoped(_ local: ElementID) -> IDToken {
		self == .root ? local.token : child(local.token.hash)
	}
}

/// the deterministic fold a hashable key contributes to a scope path.
enum ScopeSalt {
	/// fold `key`'s description into an fnv-1a state.
	///
	/// fnv-1a rather than `Hasher`: a `Hasher` is seeded per process, so a key's
	/// identity would differ between two runs of the same server. the `0xff`
	/// terminator is the same one `StyleHash.combine(_ text:)` appends, so two
	/// keys cannot concatenate into a third key's byte stream.
	static func fold(_ key: some CustomStringConvertible) -> UInt64 {
		var digest = StyleHash()
		for byte in key.description.utf8 { digest.combine(byte) }
		digest.combine(0xff as UInt8)
		return digest.state
	}
}

/// the salts the result builder folds into its structural branches.
///
/// a branch is an identity: the element in an `if` arm and the element in the
/// `else` arm are two different elements even when one declaration built both,
/// so each arm renders under its own scope and an id resolved inside the arm
/// stays distinct from its sibling's. the salts are spelled once, as fnv-1a
/// folds of their own names, so they are identical on every run and in an
/// embedded island.
enum BranchSalt {
	/// `if` with no `else`: its content is the present arm or nothing.
	static let optional = ScopeSalt.fold("webui.branch.optional")
	/// the `if` arm of an `if`/`else` or the first arm of a `switch`.
	static let first = ScopeSalt.fold("webui.branch.first")
	/// the `else` arm of an `if`/`else` or a later arm of a `switch`.
	static let second = ScopeSalt.fold("webui.branch.second")
}

// MARK: - scoped attribute resolution

extension ElementAttribute {
	/// the token this case's `id=` derives from, when it derives from one.
	///
	/// `idValue` spells the rendered id; this is the identity behind it, which
	/// is what ``ViewNode/stableToken`` reports.
	var idTokenValue: IDToken? {
		switch self {
		case .idToken(let token):
			return token
		case .scopedID(let local):
			return local.token
		default:
			return nil
		}
	}

	/// whether this case names an identity only the render scope can spell.
	///
	/// a scoped case carries a declaration-site ``ElementID``: the rendered id is
	/// that declaration folded into the scope path the node renders under. every
	/// other case is absolute — an `.idToken` names a target, an `.id("literal")`
	/// names its own bytes — and resolves without the walk's scope at all.
	var isScopeResolved: Bool {
		switch self {
		case .scopedID, .scopedFor, .scopedBehavior:
			return true
		case .aria(let list):
			for attribute in list where attribute.isScopeResolved { return true }
			return false
		default:
			return false
		}
	}

	/// append this case's attributes, resolving a declaration-site id into `scope`.
	///
	/// a bag with no scoped case takes ``appendParsed(into:)`` unchanged: the
	/// static path writes the bytes it always wrote and allocates nothing new.
	/// a scoped case at the root is not scoped either — the root renders the
	/// declaration itself, which is what keeps a page's existing ids where they
	/// were.
	package func appendParsed(into bag: inout [ParsedAttr], scope: IDToken) {
		guard scope != .root, isScopeResolved else {
			appendParsed(into: &bag)
			return
		}
		switch self {
		case .scopedID(let local):
			bag.append(scopeResolvedPair(key: "id", local: local, scope: scope))
		case .scopedFor(let local):
			bag.append(scopeResolvedPair(key: "for", local: local, scope: scope))
		case .scopedBehavior(let name, let local):
			// the behaviour's own name, resolved like the id pair beside it: the
			// value is the declaration folded into this scope, so a component
			// rendered twice names two elements. `keyLower` follows the plain
			// `.behavior` door, which lowercases the name it escapes.
			bag.append(
				scopeResolvedPair(
					key: htmlEscape(name),
					keyLower: name.lowercased(),
					local: local,
					scope: scope
				)
			)
		case .aria(let list):
			var resolved: [Aria] = []
			resolved.reserveCapacity(list.count)
			for attribute in list {
				switch attribute {
				case .labelledbyScoped(let local):
					resolved.append(.labelledbyToken(scope.scoped(local)))
				case .describedbyScoped(let local):
					resolved.append(.describedbyToken(scope.scoped(local)))
				case .controlsScoped(let local):
					resolved.append(.controlsToken(scope.scoped(local)))
				default:
					resolved.append(attribute)
				}
			}
			ElementAttribute.aria(resolved).appendParsed(into: &bag)
		default:
			appendParsed(into: &bag)
		}
	}

	/// one escaped quoted pair whose value is `local`'s id inside `scope`.
	///
	/// `keyLower` is the merge key, and only a caller-supplied name needs it
	/// spelled apart from `key`: `id` and `for` are already lowercase.
	private func scopeResolvedPair(
		key: String,
		keyLower: String? = nil,
		local: ElementID,
		scope: IDToken
	) -> ParsedAttr {
		ParsedAttr(
			key: key,
			keyLower: keyLower ?? key,
			value: htmlEscape(scope.scoped(local).domID),
			hadValue: true,
			sourceQuote: "\""
		)
	}
}

extension Aria {
	/// whether this attribute names a declaration-site id.
	var isScopeResolved: Bool {
		switch self {
		case .labelledbyScoped, .describedbyScoped, .controlsScoped:
			return true
		default:
			return false
		}
	}
}

// MARK: - keyed loops

public extension ForEach {
	/// repeats one view per element of `data`, each under a scope folded from
	/// its key.
	///
	/// an unkeyed `ForEach(data) { … }` renders every row under the one scope
	/// that encloses the loop, so a reused row's declaration-site ids are the
	/// same ids in every row. a keyed loop folds the row's own key into the
	/// scope, so row 7 and row 8 are two scopes and each row's ids are its own:
	/// they survive a reorder, and a fragment re-rendered from one row can seed
	/// the scope it sat at.
	init<S: Sequence, Key: Hashable & CustomStringConvertible>(
		_ data: S,
		id keyOf: (S.Element) -> Key,
		@ViewBuilder content: (S.Element) -> ViewNode
	) {
		self.viewNode = .group(data.map { content($0).idScope(key: keyOf($0)) })
	}
}
