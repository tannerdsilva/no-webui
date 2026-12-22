// a structural read of the render arena, for differencing.
//
// the arena's nodes (`ArenaNode`, `ArenaChunk`) are internal to this leaf: a
// consumer holds a `ViewNode` and can render it, but cannot walk it. a
// structural differ has to walk it, and doing that by rendering to html and
// scanning the bytes is exactly the cost this read exists to remove. so the
// projection lives here, beside the arena, and publishes the shape a differ
// needs — element/tag, attribute pairs, a stable key, child indices and a
// subtree hash — while keeping the chunk references private.
//
// the walk is iterative (one heap stack, never a call per level), for the same
// reason the renderer is: a 50,000-deep tree must outline without recursing.
// hashes are fnv-1a over the structural bytes, computed bottom-up after the
// pre-order build, so a differ can skip an unchanged subtree by comparing one
// `UInt64`.

/// one arena tree, flattened into addressable structural nodes.
public struct ArenaOutline: Sendable {
	/// one attribute pair, unescaped: the value `setAttr` would write.
	public struct Attribute: Sendable, Equatable, Hashable {
		/// the lowercased attribute name.
		public let name: String
		/// the raw (unescaped) value. a presence attribute is the empty string.
		public let value: String
		/// whether the source spelled `="value"` at all.
		public let hadValue: Bool
	}

	/// what one outline node renders.
	public enum Content: Sendable, Equatable {
		case element(tag: String, void: Bool)
		case text(String)
		/// pre-rendered trusted markup: opaque content.
		case trusted(String)
		/// a `rawRender` node, rendered once to bytes: opaque content.
		case raw(String)
		/// a value that renders nothing; kept so the shape matches the arena.
		case payload
	}

	/// one node of the flattened tree.
	public struct Node: Sendable {
		/// what the node renders.
		public let content: Content
		/// the element's stable identity: its `id`, else its `data-webui-key`.
		public let key: String?
		/// the element's dom `id`, when it has one — the only thing a
		/// `FragmentUpdate` can target.
		public let domID: String?
		/// the element's attribute bag, unescaped and in source order.
		public let attributes: [Attribute]
		/// the identity scope path this node renders under.
		///
		/// `.root` is a whole page; every enclosing `.idScope` salt is folded in,
		/// so a `.scopedID` declaration inside this node resolves against exactly
		/// the scope the render did. a differ addresses the resolved id, and a
		/// fragment re-render seeds ``ViewNode/render(into:seedScope:)`` with this
		/// token so the bytes it ships carry the same ids.
		public let scopePath: IDToken
		/// child indices, in render order.
		public var children: [Int]
		/// fnv-1a over this node's structural bytes and its children's hashes.
		public var hash: UInt64
		/// the chunk the node lives in. internal: the outline's public surface
		/// is structural, and a caller renders a node through ``markup(at:)``.
		let chunk: ArenaChunk
		/// the node's offset in its chunk.
		let index: Int32
	}

	/// the nodes, in pre-order: a parent always precedes its children.
	public let nodes: [Node]
	/// the indices of the tree's top-level nodes.
	public let roots: [Int]

	/// whether the arena rendered nothing.
	public var isEmpty: Bool { roots.isEmpty }

	/// the markup one node renders, starting at that node.
	///
	/// the render is scoped: the node's sibling link is cut in a copy of the
	/// chunk, so an element nested inside a parent chunk renders its own
	/// subtree and not the siblings after it.
	public func markup(at index: Int) -> String {
		guard index >= 0, index < nodes.count else { return "" }
		let node = nodes[index]
		return ArenaOutline.render(node.chunk, at: node.index, seedScope: node.scopePath)
	}

	/// the markup every root renders, concatenated.
	public func rootMarkup() -> String {
		roots.map { markup(at: $0) }.joined()
	}

	// MARK: rendering

	/// render a single chunk node with its sibling link cut, seeded at the
	/// scope path the outline recorded for it.
	static func render(_ chunk: ArenaChunk, at index: Int32, seedScope: IDToken) -> String {
		let payload = chunk.snapshot()
		guard index >= 0, Int(index) < payload.nodes.count else { return "" }
		var nodes = payload.nodes
		nodes[Int(index)] = nodes[Int(index)].settingNext(ArenaNode.none)
		let scratch = ArenaChunk(ChunkPayload(nodes: nodes, rootFirst: index, rootLast: index))
		var buffer = HTMLBuffer(capacity: 256)
#if !hasFeature(Embedded)
		var manifest: DocumentManifest? = nil
		ViewNode.renderChunk(scratch, into: &buffer, seedScope: seedScope, harvesting: &manifest)
#else
		ViewNode.renderChunk(scratch, into: &buffer, seedScope: seedScope)
#endif
		return String(decoding: buffer.bytes, as: UTF8.self)
	}
}

// MARK: - projection

extension ViewNode {
	/// read this view's arena as a structural outline.
	///
	/// a node with no arena is the empty outline. a subtree linked as a
	/// `.subArena` is flattened — it contributes no element of its own, exactly
	/// as it contributes no bytes at render — and a `.payload` is skipped for
	/// the same reason.
	public func arenaOutline() -> ArenaOutline {
		guard let chunk = self.chunk else { return ArenaOutline(nodes: [], roots: []) }
		var builder = ArenaOutlineBuilder()
		return builder.build(chunk)
	}
}

/// the iterative outline builder.
private struct ArenaOutlineBuilder {
	private var nodes: [ArenaOutline.Node] = []
	private var snapshots: [ObjectIdentifier: ChunkPayload] = [:]

	mutating func build(_ chunk: ArenaChunk) -> ArenaOutline {
		let payload = snapshot(chunk)
		guard payload.rootFirst >= 0, !payload.nodes.isEmpty else {
			return ArenaOutline(nodes: [], roots: [])
		}
		var roots: [Int] = []
		var stack: [(chunk: ArenaChunk, index: Int32, parent: Int?, scope: IDToken)] = []
		pushChain(chunk, payload.rootFirst, parent: nil, scope: .root, into: &stack)
		while let frame = stack.popLast() {
			let payload = snapshot(frame.chunk)
			guard frame.index >= 0, Int(frame.index) < payload.nodes.count else { continue }
			switch payload.nodes[Int(frame.index)] {
			case .payload:
				// a payload contributes no bytes, so it contributes no node.
				continue
			case .subArena(let sub, _):
				// transparent: the sub-arena's roots take this node's place.
				// the rest of the sibling chain is already on the stack (the
				// chain was pushed whole), so the sub-roots go on top of it.
				let subPayload = snapshot(sub)
				if subPayload.rootFirst >= 0 {
					pushChain(
						sub, subPayload.rootFirst, parent: frame.parent,
						scope: frame.scope, into: &stack
					)
				}
				continue
			case .styleScope(_, let firstChild, _, _), .styleContext(_, let firstChild, _, _):
				// transparent, exactly as at render: a style catalog and a
				// control-role context write no bytes, so neither contributes an
				// outline node — their children take their place in the shape.
				// the sibling chain is already below on the stack, so the
				// children go on top of it and are visited first.
				pushChain(
					frame.chunk, firstChild, parent: frame.parent,
					scope: frame.scope, into: &stack
				)
				continue
			case .idScope(let salt, let firstChild, _, _):
				// transparent in shape, load-bearing in identity: the children
				// render under the scope folded from `salt`, and that is the
				// path every `.scopedID` bag inside them resolves against.
				pushChain(
					frame.chunk, firstChild, parent: frame.parent,
					scope: frame.scope.child(salt), into: &stack
				)
				continue
#if !hasFeature(Embedded)
			case .islandMount(_, _, _, let firstChild, _, _):
				// the mount point writes no bytes of its own: its children are
				// the server-rendered fallback, and they take its place.
				pushChain(
					frame.chunk, firstChild, parent: frame.parent,
					scope: frame.scope, into: &stack
				)
				continue
#endif
			case .text(let text, _):
				append(
					ArenaOutline.Node(
						content: .text(text), key: nil, domID: nil, attributes: [],
						scopePath: frame.scope, children: [], hash: 0,
						chunk: frame.chunk, index: frame.index
					),
					parent: frame.parent, roots: &roots
				)
			case .trustedMarkup(let markup, _, _):
				append(
					ArenaOutline.Node(
						content: .trusted(markup), key: nil, domID: nil, attributes: [],
						scopePath: frame.scope, children: [], hash: 0,
						chunk: frame.chunk, index: frame.index
					),
					parent: frame.parent, roots: &roots
				)
			case .rawRender(let attributes, let controls, _, _):
				// a legacy view that renders plain text (no tag) is a text node
				// in everything but representation: classifying it here lets the
				// differ answer a changed `Text` with one `text` op instead of
				// morphing the parent. the bytes are escaped, so unescape them
				// back to the raw string `textContent` expects.
				let markup = ArenaOutline.render(frame.chunk, at: frame.index, seedScope: frame.scope)
				let content: ArenaOutline.Content
				if attributes.isEmpty, controls.isEmpty, !markup.contains("<") {
					content = .text(unescapeAttribute(markup))
				} else {
					content = .raw(markup)
				}
				append(
					ArenaOutline.Node(
						content: content,
						key: nil, domID: nil, attributes: [], scopePath: frame.scope,
						children: [], hash: 0, chunk: frame.chunk, index: frame.index
					),
					parent: frame.parent, roots: &roots
				)
			case .element(let tag, let isVoid, let attributes, _, let firstChild, _, _):
				var bag: [ParsedAttr] = []
				// the bag is resolved against the scope path the element renders
				// under, so `domID` is the id the client actually resolves and
				// not the declaration-site spelling a scoped element never ships.
				for attribute in attributes {
					attribute.appendParsed(into: &bag, scope: frame.scope)
				}
				var pairs: [ArenaOutline.Attribute] = []
				pairs.reserveCapacity(bag.count)
				var domID: String?
				var dataKey: String?
				for parsed in bag {
					let value = unescapeAttribute(parsed.value)
					pairs.append(ArenaOutline.Attribute(
						name: parsed.keyLower, value: value, hadValue: parsed.hadValue
					))
					if parsed.hadValue, parsed.keyLower == "id", domID == nil { domID = value }
					if parsed.hadValue, parsed.keyLower == "data-webui-key", dataKey == nil { dataKey = value }
				}
				let nodeIndex = nodes.count
				append(
					ArenaOutline.Node(
						content: .element(tag: tag.rawValue, void: isVoid),
						key: domID ?? dataKey, domID: domID, attributes: pairs,
						scopePath: frame.scope, children: [], hash: 0,
						chunk: frame.chunk, index: frame.index
					),
					parent: frame.parent, roots: &roots
				)
				// the children chain is pushed whole; its first node pops first,
				// and its siblings stay below on the stack until their turn.
				if !isVoid, firstChild >= 0 {
					pushChain(
						frame.chunk, firstChild, parent: nodeIndex,
						scope: frame.scope, into: &stack
					)
				}
			}
		}
		// children always follow their parent in pre-order, so one reverse pass
		// hashes every child before the parent that reads it.
		var index = nodes.count - 1
		while index >= 0 {
			let node = nodes[index]
			let digest = hash(of: node, in: nodes)
			nodes[index].hash = digest
			index -= 1
		}
		return ArenaOutline(nodes: nodes, roots: roots)
	}

	/// append one node and register it under its parent (or the roots).
	private mutating func append(
		_ node: ArenaOutline.Node, parent: Int?, roots: inout [Int]
	) {
		let index = nodes.count
		nodes.append(node)
		if let parent, parent >= 0, parent < nodes.count {
			nodes[parent].children.append(index)
		} else {
			roots.append(index)
		}
	}

	/// push a sibling chain so its first node pops first.
	private mutating func pushChain(
		_ chunk: ArenaChunk, _ index: Int32, parent: Int?, scope: IDToken,
		into stack: inout [(chunk: ArenaChunk, index: Int32, parent: Int?, scope: IDToken)]
	) {
		guard index >= 0 else { return }
		var chain: [(ArenaChunk, Int32)] = []
		var cursor = index
		var steps = 0
		let payload = snapshot(chunk)
		while cursor >= 0, Int(cursor) < payload.nodes.count, steps <= payload.nodes.count {
			chain.append((chunk, cursor))
			cursor = payload.nodes[Int(cursor)].next
			steps += 1
		}
		for item in chain.reversed() { stack.append((item.0, item.1, parent, scope)) }
	}

	/// one chunk's payload, read once per outline.
	private mutating func snapshot(_ chunk: ArenaChunk) -> ChunkPayload {
		let key = ObjectIdentifier(chunk)
		if let cached = snapshots[key] { return cached }
		let payload = chunk.snapshot()
		snapshots[key] = payload
		return payload
	}

	/// the structural hash of one node, reading its already-hashed children.
	private func hash(of node: ArenaOutline.Node, in nodes: [ArenaOutline.Node]) -> UInt64 {
		var hash: UInt64 = 0xcbf2_9ce4_8422_2325
		func byte(_ value: UInt8) {
			hash ^= UInt64(value)
			hash &*= 0x0000_0100_0000_01b3
		}
		func string(_ value: String) {
			for scalar in value.utf8 { byte(scalar) }
			byte(0xff)
		}
		switch node.content {
		case .element(let tag, let isVoid):
			byte(1)
			string(tag)
			byte(isVoid ? 1 : 0)
			for attribute in node.attributes.sorted(by: { $0.name < $1.name }) {
				string(attribute.name)
				byte(attribute.hadValue ? 1 : 0)
				string(attribute.value)
			}
		case .text(let text):
			byte(2)
			string(text)
		case .trusted(let markup):
			byte(3)
			string(markup)
		case .raw(let markup):
			byte(4)
			string(markup)
		case .payload:
			byte(5)
		}
		byte(0xfe)
		for child in node.children {
			var childHash = nodes[child].hash
			for _ in 0..<8 {
				byte(UInt8(truncatingIfNeeded: childHash))
				childHash >>= 8
			}
		}
		return hash
	}
}

// MARK: - escaping

/// the inverse of `htmlEscape`'s five named/numeric entities.
///
/// an attribute value reaches the outline escaped (that is how the buffer
/// writes it) and `setAttr` writes a raw javascript string, so the projection
/// undoes exactly the five rewrites `htmlEscape` performs — and nothing else.
private func unescapeAttribute(_ text: String) -> String {
	guard text.contains("&") else { return text }
	var result = ""
	result.reserveCapacity(text.utf8.count)
	var index = text.startIndex
	while index < text.endIndex {
		if text[index] == "&" {
			let rest = text[index...]
			if rest.hasPrefix("&amp;") {
				result += "&"
				index = text.index(index, offsetBy: 5)
				continue
			}
			if rest.hasPrefix("&lt;") {
				result += "<"
				index = text.index(index, offsetBy: 4)
				continue
			}
			if rest.hasPrefix("&gt;") {
				result += ">"
				index = text.index(index, offsetBy: 4)
				continue
			}
			if rest.hasPrefix("&quot;") {
				result += "\""
				index = text.index(index, offsetBy: 6)
				continue
			}
			if rest.hasPrefix("&#39;") {
				result += "'"
				index = text.index(index, offsetBy: 5)
				continue
			}
		}
		result.append(text[index])
		index = text.index(after: index)
	}
	return result
}
