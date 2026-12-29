import Synchronization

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

}
