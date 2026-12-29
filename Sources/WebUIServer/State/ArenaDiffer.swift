import Synchronization
import WebUI

// MARK: - structural arena diffing
//
// `PageDiffer` answers "what changed" from a page's *bytes*: it scans the
// render with `MarkupScan`, hashes the regions it found, and ships the bytes a
// region moved. that is the right shape for a page that only exists as a
// string, and the wrong shape for a page that already exists as an arena — the
// scan walks every tag on every render even when one attribute moved.
//
// this differ works on the other representation. `ArenaOutline` projects a
// `ViewNode` into nodes carrying a tag, an attribute bag, a stable key and a
// bottom-up subtree hash; the walk compares two outlines, skips any subtree
// whose hash is unchanged, and emits only the ops `FragmentOp` v2 already
// carries — `setAttr`/`removeAttr`/`setStyle`/`setProp` for an element's own
// surface, `text` for a text-only row, `append`/`remove`/`reorder` for a child
// list, and `morph` at the nearest addressable ancestor when a change cannot
// be named. no html bytes are produced except the one subtree a surgical op
// carries, and no scanner is entered at all.
//
// the counter below is the proof, not a comment: `MarkupScan.scan` records
// every invocation, so a test can assert a diff adds zero to it.

/// process-wide count of `MarkupScan` invocations, for the diff gate.
///
/// `PageDiffer`'s scan is the only caller, and the gate asserts that running a
/// structural diff leaves the count untouched. the count is global (a `Mutex`),
/// while "inside a diff" is a task-local: other suites running in parallel scan
/// on their own tasks and never land in this test's armed window, so the zero is
/// measured rather than hoped for.
package enum MarkupScanProbe {
	/// true while ``ArenaDiffer`` is diffing on this task.
	///
	/// task-local, not global: a `PageDiffer` scan on a concurrent test's task
	/// must not read as a scan inside *this* diff.
	@TaskLocal package static var insideDiff = false

	private static let total = Mutex(0)
	private static let armed = Mutex(0)

	/// how many byte scans have run in this process.
	package static var passes: Int { total.withLock { $0 } }

	/// how many byte scans ran while a diff was in progress on the calling task.
	package static var armedPasses: Int { armed.withLock { $0 } }

	/// record one scan. called by `MarkupScan.scan` itself.
	package static func record() {
		total.withLock { $0 += 1 }
		if insideDiff { armed.withLock { $0 += 1 } }
	}

	/// zero both counters, so a test can assert a delta.
	package static func reset() {
		total.withLock { $0 = 0 }
		armed.withLock { $0 = 0 }
	}
}

/// a structural differ over two render arenas.
///
/// the differ is stateless: the caller keeps the previous `ViewNode` (the
/// arena, not a byte baseline) and asks for the frames between it and the
/// render that just finished. that is the memory trade this type makes
/// deliberately — the arena is already retained by the caller's view tree,
/// while a byte baseline would retain the page.
///
/// the contract is one addressable root element. every op names a dom `id`;
/// a change under a subtree with no id is answered by a `morph` at the nearest
/// ancestor that has one, and a root that is not an element is answered by a
/// whole-root replace, exactly like `PageDiffer`'s first render.
///
/// the addresses are the ids the client resolves, never the declaration-site
/// spellings: an explicit `.idToken` node and a `.scopedID` node inside an
/// `idScope` are both addressed at the id their render wrote, because
/// `ArenaOutline` resolves every bag against the scope path the node rendered
/// under (`ArenaOutline.Node.scopePath`). a dynamic leaf therefore receives
/// surgical `text`/`setAttr` ops without the page author adding `.id("…")`.
package struct ArenaDiffer: Sendable {
	package init() {}

	/// the frames that turn `previous` into `next`, addressed from `root`.
	///
	/// `root` is the dom id the client resolves with `getElementById`; it names
	/// the top element even when that element carries no `id` of its own (the
	/// caller rendered it with one). an empty array means nothing moved.
	package func diff(previous: ViewNode?, next: ViewNode, root: String) -> [FragmentUpdate] {
		MarkupScanProbe.$insideDiff.withValue(true) {
			diffBody(previous: previous, next: next, root: root)
		}
	}

	/// the typed root door: a caller holding the 8-byte token addresses the
	/// root without spelling its rendered id.
	///
	/// a `StatefulPage` that names its region with `WebUIServer.pageRegion`
	/// passes that target here, so the frame and the element carry one
	/// declaration rather than two spellings of it.
	package func diff(previous: ViewNode?, next: ViewNode, root: IDToken) -> [FragmentUpdate] {
		diff(previous: previous, next: next, root: root.domID)
	}

	/// the `DOMTarget` root door — the typed target's own spelling is the
	/// address (an anchor's slug, a minted token, a component id).
	package func diff(previous: ViewNode?, next: ViewNode, root: some DOMTarget) -> [FragmentUpdate] {
		diff(previous: previous, next: next, root: root.idToken)
	}

	/// the diff proper, inside the zero-scan scope
	private func diffBody(previous: ViewNode?, next: ViewNode, root: String) -> [FragmentUpdate] {
		let after = next.arenaOutline()
		guard let previous else {
			return [FragmentUpdate(id: root, html: next.markup.html)]
		}
		let before = previous.arenaOutline()
		guard before.roots.count == 1, after.roots.count == 1 else {
			return [FragmentUpdate(id: root, html: next.markup.html)]
		}
		let oldRoot = before.nodes[before.roots[0]]
		let newRoot = after.nodes[after.roots[0]]
		if oldRoot.hash == newRoot.hash { return [] }
		guard case .element(let oldTag, let oldVoid) = oldRoot.content,
			case .element(let newTag, let newVoid) = newRoot.content,
			oldTag == newTag, oldVoid == newVoid
		else {
			// a changed root tag cannot be morphed in place: the element itself
			// is never recreated by `morph`, so a replacement is the only answer.
			return [FragmentUpdate(id: root, html: next.markup.html)]
		}
		var walker = ArenaDifferWalker(before: before, after: after)
		walker.walk(before.roots[0], after.roots[0], address: root)
		guard !walker.failed, !walker.ops.isEmpty else {
			return [FragmentUpdate(id: root, html: next.markup.html)]
		}
		return walker.ops
	}
}

// MARK: - the walk

/// one diff's mutable state: the two outlines, the ops emitted so far, and
/// whether a change outran every address it could name.
private struct ArenaDifferWalker {
	let before: ArenaOutline
	let after: ArenaOutline
	var ops: [FragmentUpdate] = []
	var failed = false

	/// compare one addressable element pair.
	///
	/// `address` names the element itself: the caller only descends into a node
	/// whose own `id` is the address, so an attribute op on `address` can never
	/// land on an ancestor.
	mutating func walk(_ oldIndex: Int, _ newIndex: Int, address: String) {
		let oldNode = before.nodes[oldIndex]
		let newNode = after.nodes[newIndex]
		if oldNode.hash == newNode.hash { return }
		guard case .element(let oldTag, let oldVoid) = oldNode.content,
			case .element(let newTag, let newVoid) = newNode.content,
			oldTag == newTag, oldVoid == newVoid
		else {
			morph(address, newIndex)
			return
		}
		let attributesMoved = diffAttributes(oldNode, newNode, address: address, tag: newTag)
		let oldChildren = oldNode.children
		let newChildren = newNode.children
		// a text-only row moves as one `text` op: no child walk, no markup.
		if !attributesMoved, oldChildren.count == 1, newChildren.count == 1,
			case .text(let oldText) = before.nodes[oldChildren[0]].content,
			case .text(let newText) = after.nodes[newChildren[0]].content
		{
			if oldText != newText { ops.append(.text(id: address, value: newText)) }
			return
		}
		diffChildren(oldNode, newNode, address: address, newIndex: newIndex)
	}

	/// diff one element's children and recurse into the addressable ones.
	private mutating func diffChildren(
		_ oldNode: ArenaOutline.Node, _ newNode: ArenaOutline.Node,
		address: String, newIndex: Int
	) {
		let pairing = pair(oldNode.children, newNode.children)
		// every change this parent cannot name is answered once, at the parent.
		for pair in pairing.pairs
		where before.nodes[pair.old].hash != after.nodes[pair.new].hash {
			if after.nodes[pair.new].domID == nil {
				morph(address, newIndex)
				return
			}
		}
		for removed in pairing.removed where before.nodes[removed].domID == nil {
			morph(address, newIndex)
			return
		}
		let oldIDs = oldNode.children.compactMap { before.nodes[$0].domID }
		let newIDs = newNode.children.compactMap { after.nodes[$0].domID }
		let allAddressable = oldIDs.count == oldNode.children.count && newIDs.count == newNode.children.count
		let oldSet = Set(oldIDs)
		let newSet = Set(newIDs)
		let oldCommon = oldIDs.filter { newSet.contains($0) }
		let newCommon = newIDs.filter { oldSet.contains($0) }
		let moved = oldCommon != newCommon
		if moved, !allAddressable {
			// an order change among unnamed siblings cannot be spelled as a
			// `reorder` (it addresses child ids); the parent's subtree can.
			morph(address, newIndex)
			return
		}

		for removed in pairing.removed {
			guard let id = before.nodes[removed].domID else { continue }
			ops.append(.remove(id: id))
		}
		let insertedSet = Set(pairing.inserted)
		for inserted in pairing.inserted {
			let (anchor, blocked) = siblingAnchor(after: inserted, of: newNode, skipping: insertedSet)
			if blocked {
				// an existing unnamed sibling sits where the insert belongs:
				// the parent's subtree is the only honest answer.
				morph(address, newIndex)
				return
			}
			let html = after.markup(at: inserted)
			guard !html.isEmpty else {
				failed = true
				return
			}
			ops.append(.append(id: address, html: html, before: anchor))
		}
		if moved, allAddressable, newIDs.count == newNode.children.count {
			ops.append(.reorder(id: address, order: newIDs))
		}
		for pair in pairing.pairs
		where before.nodes[pair.old].hash != after.nodes[pair.new].hash {
			guard let id = after.nodes[pair.new].domID else { continue }
			walk(pair.old, pair.new, address: id)
		}
	}

	/// emit the surgical attribute ops for one element; answers whether
	/// anything moved.
	private mutating func diffAttributes(
		_ oldNode: ArenaOutline.Node, _ newNode: ArenaOutline.Node,
		address: String, tag: String
	) -> Bool {
		var oldMap: [String: ArenaOutline.Attribute] = [:]
		for attribute in oldNode.attributes where attribute.name != "id" {
			oldMap[attribute.name] = attribute
		}
		var newMap: [String: ArenaOutline.Attribute] = [:]
		for attribute in newNode.attributes where attribute.name != "id" {
			newMap[attribute.name] = attribute
		}
		var changed = false
		for name in newMap.keys.sorted() {
			guard let next = newMap[name] else { continue }
			if let previous = oldMap[name],
				previous.value == next.value, previous.hadValue == next.hadValue
			{
				continue
			}
			changed = true
			if name == "style" {
				diffStyle(oldMap[name]?.value, next.value, address: address)
			} else if name == "value", tag == "input" || tag == "textarea" || tag == "select" {
				ops.append(.setProp(id: address, name: "value", value: next.value))
			} else {
				ops.append(.setAttr(id: address, name: name, value: next.value))
			}
		}
		for name in oldMap.keys.sorted() where newMap[name] == nil {
			changed = true
			if name == "style" {
				diffStyle(oldMap[name]?.value, nil, address: address)
			} else {
				ops.append(.removeAttr(id: address, name: name))
			}
		}
		return changed
	}

	/// one css declaration list's difference, as `setStyle` ops.
	private mutating func diffStyle(_ oldValue: String?, _ newValue: String?, address: String) {
		let oldStyle = styleMap(oldValue)
		let newStyle = styleMap(newValue)
		for name in newStyle.keys.sorted() where oldStyle[name] != newStyle[name] {
			guard let value = newStyle[name] else { continue }
			ops.append(.setStyle(id: address, name: name, value: value))
		}
		for name in oldStyle.keys.sorted() where newStyle[name] == nil {
			ops.append(.setStyle(id: address, name: name, value: ""))
		}
	}

	/// `"padding: 8px; color: red"` as ordered pairs. a declaration without a
	/// colon is not css and is dropped rather than guessed at.
	private func styleMap(_ value: String?) -> [String: String] {
		guard let value, !value.isEmpty else { return [:] }
		var map: [String: String] = [:]
		for declaration in value.split(separator: ";") {
			guard let colon = declaration.firstIndex(of: ":") else { continue }
			let name = trim(declaration[..<colon])
			let body = trim(declaration[declaration.index(after: colon)...])
			guard !name.isEmpty else { continue }
			map[name] = body
		}
		return map
	}

	private func trim(_ text: Substring) -> String {
		var start = text.startIndex
		var end = text.endIndex
		while start < end, text[start] == " " || text[start] == "\t" || text[start] == "\n" {
			start = text.index(after: start)
		}
		while end > start {
			let previous = text.index(before: end)
			let character = text[previous]
			guard character == " " || character == "\t" || character == "\n" else { break }
			end = previous
		}
		return String(text[start..<end])
	}

	// MARK: pairing

	/// how one child list lines up with another.
	private struct Pairing {
		var pairs: [(old: Int, new: Int)] = []
		var removed: [Int] = []
		var inserted: [Int] = []
	}

	/// match children by stable key first, then by position among the unkeyed.
	///
	/// this is the same contract the client's `morph` keeps: an `id` (then a
	/// `data-webui-key`) is identity, and position is the fallback. a key that
	/// appears twice pairs in document order, so a duplicate never hides the
	/// second occurrence.
	private func pair(_ oldChildren: [Int], _ newChildren: [Int]) -> Pairing {
		var keyed: [String: [Int]] = [:]
		for child in oldChildren {
			guard let key = before.nodes[child].key else { continue }
			keyed[key, default: []].append(child)
		}
		let unkeyed = oldChildren.filter { before.nodes[$0].key == nil }
		var used = Set<Int>()
		var pairing = Pairing()
		var cursor = 0
		for child in newChildren {
			if let key = after.nodes[child].key, var bucket = keyed[key], !bucket.isEmpty {
				let old = bucket.removeFirst()
				keyed[key] = bucket
				pairing.pairs.append((old, child))
				used.insert(old)
			} else if after.nodes[child].key == nil, cursor < unkeyed.count {
				let old = unkeyed[cursor]
				cursor += 1
				pairing.pairs.append((old, child))
				used.insert(old)
			} else {
				pairing.inserted.append(child)
			}
		}
		pairing.removed = oldChildren.filter { !used.contains($0) }
		return pairing
	}

	/// the id of the first following sibling that already exists in the dom,
	/// so an `append` lands in order. siblings being inserted in this same
	/// batch are skipped — they are not in the dom yet, so anchoring to one
	/// would append at the end instead.
	///
	/// `blocked` is true when the first following existing sibling has no id:
	/// the new child's position cannot be named, and the caller morphs instead.
	private func siblingAnchor(
		after child: Int, of parent: ArenaOutline.Node, skipping inserted: Set<Int>
	) -> (id: String?, blocked: Bool) {
		guard let position = parent.children.firstIndex(of: child) else { return (nil, true) }
		var index = position + 1
		while index < parent.children.count {
			let sibling = parent.children[index]
			if inserted.contains(sibling) {
				index += 1
				continue
			}
			let id = after.nodes[sibling].domID
			return (id, id == nil)
		}
		return (nil, false)
	}

	// MARK: fallback

	/// answer one addressable element with its own new subtree.
	private mutating func morph(_ address: String, _ newIndex: Int) {
		guard newIndex >= 0, newIndex < after.nodes.count else {
			failed = true
			return
		}
		let html = after.markup(at: newIndex)
		guard !html.isEmpty else {
			failed = true
			return
		}
		ops.append(.morph(id: address, html: html))
	}
}
