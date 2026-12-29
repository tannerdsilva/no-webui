import Testing
import WebUISync
import WebUIWire

// D10's gate: the convergence proof for the sync engine.
//
// ten thousand trials, five peers each, with a network that partitions, reorders
// and duplicates deliveries, plus tree reparents and undo/redo interleavings.
// every trial ends with the same two assertions the slice promises: after
// healing and delivering every op in any order, all five peers hold identical
// state (strong eventual consistency), and no peer's tree contains a cycle.
// a second pass replays every op and asserts idempotence (duplicate delivery
// changes nothing).
//
// the generator is seeded and deterministic, so a failure is reproducible: the
// failing trial's seed is printed in the issue. each trial is small (24-35
// steps, tens of ops), which keeps the whole suite well under a minute.

// MARK: - deterministic rng

/// splitmix64 — integer-only, so the same seed produces the same trial on every
/// platform the suite runs on.
struct CRDTSplitMix64 {

	var state: UInt64

	init(seed: UInt64) {
		state = seed
	}

	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return z ^ (z >> 31)
	}

	mutating func int(_ bound: Int) -> Int {
		guard bound > 0 else { return 0 }
		return Int(next() % UInt64(bound))
	}

	mutating func chance(_ numerator: Int, outOf denominator: Int) -> Bool {
		int(denominator) < numerator
	}
}

// MARK: - the fuzz document

/// a document over all three CRDTs, with the edits the fuzz generates.
///
/// the edit cases are the ops a peer broadcasts; `apply` returns the inverse
/// derived from the pre-state, and `transform` re-derives an edit against the
/// current state so an undo composes with remote edits.
struct CRDTFuzzDocument: UndoableDocument {

	var map = LWWMap<String, Int>()
	var tree = CycleFreeTree<UInt32>()
	var sequence = FugueSequence<String>()

	enum Edit: Sendable, Equatable {
		/// write or remove a key.
		case set(key: String, value: Int?)
		/// move a node under a parent (`nil` = root).
		case reparent(node: UInt32, parent: UInt32?)
		/// insert a concrete sequence node (the placement is the author's, so
		/// every replica applies the same tree position).
		case insert(node: FugueSequence<String>.Node, after: HLC?, before: HLC?)
		/// tombstone a sequence node.
		case delete(id: HLC)
		/// the stored inverse of a delete: `transform` turns it into a concrete
		/// insert at undo time, when the current tree decides the placement.
		case restore(id: HLC)
	}

	mutating func apply(_ edit: Edit, at stamp: HLC) -> Edit? {
		switch edit {
		case .set(let key, let value):
			let old = map.value(for: key)
			let changed: Bool
			if let value {
				changed = map.set(value, for: key, at: stamp)
			} else {
				changed = map.remove(for: key, at: stamp)
			}
			guard changed else { return nil }
			return .set(key: key, value: old)

		case .reparent(let node, let parent):
			let old = tree.parent(of: node)
			let before = tree.assignment(for: node)
			_ = tree.assign(parent, to: node, at: stamp)
			// the assignment is state even when the effective parent did not
			// move (a cycle resolution may have dropped another edge), so the op
			// must be broadcast whenever the winning assignment changed.
			guard tree.assignment(for: node) != before else { return nil }
			return .reparent(node: node, parent: old)

		case .insert(let node, _, _):
			guard sequence.apply(.insert(node)) else { return nil }
			return .delete(id: node.id)

		case .delete(let id):
			guard sequence.delete(id) else { return nil }
			return .restore(id: id)

		case .restore(let id):
			guard let restored = sequence.restore(id, at: stamp) else { return nil }
			return .delete(id: restored.id)
		}
	}

	func transform(_ edit: Edit, at stamp: HLC) -> Edit? {
		switch edit {
		case .set, .reparent:
			return edit

		case .insert(let node, let after, let before):
			guard let fresh = sequence.node(for: node.value, after: after, before: before, id: stamp) else {
				return nil
			}
			return .insert(node: fresh, after: after, before: before)

		case .delete(let id):
			return sequence.isDeleted(id) ? nil : edit

		case .restore(let id):
			guard let tombstone = sequence.node(id), sequence.isDeleted(id) else { return nil }
			let after: HLC? = id
			let before = sequence.successor(of: id)
			guard let fresh = sequence.node(for: tombstone.value, after: after, before: before, id: stamp) else {
				return nil
			}
			return .insert(node: fresh, after: after, before: before)
		}
	}
}

// MARK: - fuzz peers

struct CRDTFuzzOp {
	var edit: CRDTFuzzDocument.Edit
	var stamp: HLC
}

/// one replica: its document, its per-origin history, its delivered vector, and
/// the two queues a partition and a duplicate-delivery network need.
final class CRDTFuzzPeer {

	let id: UInt32
	var document: CRDTFuzzDocument
	var history: EditHistory<CRDTFuzzDocument>
	var vector = StateVector()
	var inbox: [CRDTFuzzOp] = []
	var held: [CRDTFuzzOp] = []
	var clock: UInt32 = 0

	init(id: UInt32) {
		self.id = id
		self.document = CRDTFuzzDocument()
		self.history = EditHistory(origin: id)
		// every peer knows the same eight root nodes from the start; a reparent
		// op moves one, and the root set itself is not an op.
		for node in UInt32(0)..<8 {
			document.tree.assign(nil, to: node, at: HLC.zero)
		}
	}

	func nextStamp() -> HLC {
		let stamp = HLC(epochSeconds: 1_700_000_000, counter: clock, peerID: id)
		clock &+= 1
		return stamp
	}

	func absorb(_ op: CRDTFuzzOp) {
		_ = document.apply(op.edit, at: op.stamp)
		vector.observe(op.stamp)
	}
}

// MARK: - state comparison

struct CRDTFuzzState: Equatable, CustomStringConvertible {

	var mapValues: [Int?]
	var mapTombstones: Int
	var parents: [UInt32?]
	var sequence: [String]

	var description: String {
		let values = mapValues.map { $0.map { String($0) } ?? "-" }
		let parentNames = parents.map { $0.map { String($0) } ?? "root" }
		return "map \(values) tombstones \(mapTombstones) parents \(parentNames) seq \(sequence)"
	}
}

func crdtSnapshot(_ document: CRDTFuzzDocument) -> CRDTFuzzState {
	var values: [Int?] = []
	for key in ["a", "b", "c", "d"] {
		values.append(document.map.value(for: key))
	}
	var parents: [UInt32?] = []
	for node in UInt32(0)..<8 {
		parents.append(document.tree.parent(of: node))
	}
	return CRDTFuzzState(
		mapValues: values,
		mapTombstones: document.map.tombstoneCount,
		parents: parents,
		sequence: document.sequence.values
	)
}

/// walk every node's parent chain and report a revisit. `hasCycle` is the
/// resolver's own claim; this independent walk keeps the test from trusting it.
func crdtTreeHasCycle(_ tree: CycleFreeTree<UInt32>) -> Bool {
	if tree.hasCycle { return true }
	for node in UInt32(0)..<8 {
		var seen: Set<UInt32> = []
		var current: UInt32? = tree.parent(of: node)
		while let step = current {
			guard seen.insert(step).inserted else { return true }
			current = tree.parent(of: step)
		}
	}
	return false
}

// MARK: - one trial

/// run one randomized trial. returns nil on success, or a failure description
/// that names the seed.
func crdtRunTrial(seed: UInt64) -> String? {
	var rng = CRDTSplitMix64(seed: seed)
	let peers = (0..<5).map { CRDTFuzzPeer(id: UInt32($0)) }
	let keys = ["a", "b", "c", "d"]
	var log: [CRDTFuzzOp] = []
	let steps = 24 + rng.int(12)

	for _ in 0..<steps {
		let peer = peers[rng.int(5)]
		let roll = rng.int(100)
		var produced: [CRDTFuzzOp] = []

		if roll < 60 {
			// a local edit: recorded through the history, so it is undoable.
			let stamp = peer.nextStamp()
			let kind = rng.int(100)
			var edit: CRDTFuzzDocument.Edit?
			if kind < 32 {
				let key = keys[rng.int(keys.count)]
				let value: Int? = rng.chance(3, outOf: 4) ? rng.int(10) : nil
				edit = .set(key: key, value: value)
			} else if kind < 58 {
				let node = UInt32(rng.int(8))
				var parent = UInt32(rng.int(8))
				if parent == node { parent = (parent &+ 1) % 8 }
				let optionalParent: UInt32? = rng.chance(3, outOf: 4) ? parent : nil
				edit = .reparent(node: node, parent: optionalParent)
			} else if kind < 84 {
				let visible = peer.document.sequence.visibleIDs
				let index = rng.int(visible.count + 1)
				let after: HLC? = index == 0 ? nil : visible[index - 1]
				let before = peer.document.sequence.successor(of: after)
				if let node = peer.document.sequence.node(
					for: "t\(rng.int(10))",
					after: after,
					before: before,
					id: stamp
				) {
					edit = .insert(node: node, after: after, before: before)
				}
			} else {
				let visible = peer.document.sequence.visibleIDs
				if !visible.isEmpty {
					edit = .delete(id: visible[rng.int(visible.count)])
				}
			}
			if let edit, peer.history.record(edit, origin: peer.id, in: &peer.document, at: stamp) {
				produced = [CRDTFuzzOp(edit: edit, stamp: stamp)]
			}
		} else if roll < 76 {
			// undo: the inverse ops are broadcast like any other op.
			let stamp = peer.nextStamp()
			let applied = peer.history.undo(in: &peer.document, at: stamp)
			produced = applied.map { CRDTFuzzOp(edit: $0.edit, stamp: $0.stamp) }
			for record in applied where record.stamp.counter >= peer.clock {
				peer.clock = record.stamp.counter &+ 1
			}
		} else if roll < 84 {
			// redo: the forward edits, re-derived against the current state.
			let stamp = peer.nextStamp()
			let applied = peer.history.redo(in: &peer.document, at: stamp)
			produced = applied.map { CRDTFuzzOp(edit: $0.edit, stamp: $0.stamp) }
			for record in applied where record.stamp.counter >= peer.clock {
				peer.clock = record.stamp.counter &+ 1
			}
		}

		// broadcast: some peers are partitioned (held), some get a duplicate.
		for op in produced {
			log.append(op)
			for target in peers {
				let choice = rng.int(10)
				if choice < 2 {
					target.held.append(op)
				} else if choice < 4 {
					target.inbox.append(op)
					target.inbox.append(op)
				} else {
					target.inbox.append(op)
				}
			}
		}
	}

	// heal: deliver every held op, shuffled together with the inbox, so the
	// delivery order across peers is unrelated.
	for peer in peers {
		var deliveries = peer.inbox + peer.held
		peer.inbox = []
		peer.held = []
		for index in stride(from: deliveries.count - 1, through: 1, by: -1) {
			deliveries.swapAt(index, rng.int(index + 1))
		}
		for op in deliveries {
			peer.absorb(op)
		}
	}

	let reference = crdtSnapshot(peers[0].document)
	for peer in peers {
		let state = crdtSnapshot(peer.document)
		if state != reference {
			return "seed \(seed): peer \(peer.id) diverged\n  got  \(state)\n  want \(reference)"
		}
		if crdtTreeHasCycle(peer.document.tree) {
			return "seed \(seed): peer \(peer.id) has a tree cycle"
		}
		if peer.vector != peers[0].vector {
			return "seed \(seed): peer \(peer.id) state vector differs from peer \(peers[0].id)"
		}
	}

	// idempotence: replay every op in a fresh order. an op that is already
	// applied must report a no-op and leave the state untouched.
	var replay = log
	for index in stride(from: replay.count - 1, through: 1, by: -1) {
		replay.swapAt(index, rng.int(index + 1))
	}
	for peer in peers {
		let before = crdtSnapshot(peer.document)
		for op in replay {
			if peer.document.apply(op.edit, at: op.stamp) != nil {
				return "seed \(seed): duplicate delivery of \(op.stamp) changed peer \(peer.id)"
			}
		}
		if crdtSnapshot(peer.document) != before {
			return "seed \(seed): duplicate delivery changed peer \(peer.id)'s state"
		}
	}

	return nil
}

// MARK: - the gate

@Suite struct CRDTFuzzTests {

	/// the slice's gate: 10,000 trials, five peers each.
	@Test func tenThousandTrials() {
		let trialCount = 10_000
		let baseSeed: UInt64 = 0xD10_5EED_0000_0001
		var executed = 0
		var failures = 0
		for trial in 0..<trialCount {
			let seed = baseSeed &+ UInt64(trial) &* 0x9E37_79B9_7F4A_7C15
			executed += 1
			if let failure = crdtRunTrial(seed: seed) {
				failures += 1
				Issue.record("trial \(trial): \(failure)")
				if failures >= 3 { break }
			}
		}
		print("CRDTFuzzTests: executed \(executed) of \(trialCount) trials, 5 peers each, base seed \(baseSeed)")
		#expect(executed == trialCount)
		#expect(failures == 0)
	}

	/// a focused version of the same promise: undoing through the history must
	/// land where applying the transformed inverse directly lands, even when a
	/// remote edit arrived between the edit and the undo.
	@Test func undoMatchesDirectInverse() {
		var rng = CRDTSplitMix64(seed: 0x1DEA_0000_0000_0001)
		for trial in 0..<500 {
			let stamp = HLC(epochSeconds: 1_700_000_000, counter: UInt32(trial), peerID: 1)
			let undoStamp = HLC(epochSeconds: 1_700_000_001, counter: UInt32(trial), peerID: 1)
			let remoteStamp = HLC(epochSeconds: 1_700_000_000, counter: UInt32(trial), peerID: 2)

			var a = CRDTFuzzDocument()
			var b = CRDTFuzzDocument()
			for node in UInt32(0)..<8 {
				a.tree.assign(nil, to: node, at: HLC.zero)
				b.tree.assign(nil, to: node, at: HLC.zero)
			}
			var history = EditHistory<CRDTFuzzDocument>(origin: 1)

			let edit: CRDTFuzzDocument.Edit
			switch rng.int(3) {
			case 0:
				edit = .set(key: "a", value: rng.int(10))
			case 1:
				let node = UInt32(rng.int(8))
				var parent = UInt32(rng.int(8))
				if parent == node { parent = (parent &+ 1) % 8 }
				edit = .reparent(node: node, parent: parent)
			default:
				edit = .insert(
					node: FugueSequence<String>.Node(id: stamp, parent: nil, side: .right, value: "x"),
					after: nil,
					before: nil
				)
			}

			// A records the edit (undoable); B applies it directly.
			_ = history.record(edit, origin: 1, in: &a, at: stamp)
			let inverse = b.apply(edit, at: stamp)

			// a remote edit lands on both replicas before the undo.
			let remote = CRDTFuzzDocument.Edit.set(key: "a", value: 99)
			_ = a.apply(remote, at: remoteStamp)
			_ = b.apply(remote, at: remoteStamp)

			let undone = history.undo(in: &a, at: undoStamp)
			#expect(!undone.isEmpty, "trial \(trial): the recorded edit was not undoable")
			if let inverse, let transformed = b.transform(inverse, at: undoStamp) {
				_ = b.apply(transformed, at: undoStamp)
			}
			if crdtSnapshot(a) != crdtSnapshot(b) {
				Issue.record("trial \(trial): undo \(crdtSnapshot(a)) != inverse \(crdtSnapshot(b))")
			}
		}
	}

	/// the Pi 5 history cap, transaction grouping, and per-origin isolation.
	@Test func editHistoryBoundsAndTransactions() {
		var document = CRDTFuzzDocument()
		var history = EditHistory<CRDTFuzzDocument>(origin: 7)
		var counter: UInt32 = 0
		func next() -> HLC {
			let stamp = HLC(epochSeconds: 1, counter: counter, peerID: 7)
			counter &+= 1
			return stamp
		}
		/// undo/redo tick their own stamps internally; the caller's clock has to
		/// advance past every stamp the history consumed.
		func advance(_ records: [EditRecord<CRDTFuzzDocument.Edit>]) {
			for record in records where record.stamp.counter >= counter {
				counter = record.stamp.counter &+ 1
			}
		}

		// a transaction groups three edits into one undo step.
		history.beginTransaction()
		for value in 0..<3 {
			_ = history.record(.set(key: "a", value: value), origin: 7, in: &document, at: next())
		}
		#expect(history.isTransactionOpen)
		let committed = history.commitTransaction()
		#expect(committed)
		#expect(history.undoCount == 1)
		#expect(document.map.value(for: "a") == 2)

		let undone = history.undo(in: &document, at: next())
		advance(undone)
		#expect(undone.count == 3)
		#expect(document.map.value(for: "a") == nil)
		#expect(history.canRedo)

		let redone = history.redo(in: &document, at: next())
		advance(redone)
		#expect(redone.count == 3)
		#expect(document.map.value(for: "a") == 2)

		// a foreign origin is applied but never enters this peer's stack.
		let steps = history.undoCount
		_ = history.record(.set(key: "b", value: 9), origin: 8, in: &document, at: next())
		#expect(document.map.value(for: "b") == 9)
		#expect(history.undoCount == steps)

		// the cap is exactly 200: the oldest steps are evicted.
		for value in 0..<250 {
			_ = history.record(.set(key: "c", value: value), origin: 7, in: &document, at: next())
		}
		#expect(history.undoCount == EditHistory<CRDTFuzzDocument>.stepLimit)
		#expect(history.undoCount == 200)
	}

	/// the wire contract: 16 bytes, big-endian, time first, total order.
	@Test func hlcWireLayout() {
		let stamp = HLC(
			epochSeconds: 0x0102_0304_0506_0708,
			counter: 0x090A_0B0C,
			peerID: 0x0D0E_0F10
		)
		let bytes = stamp.encoded
		#expect(bytes.count == HLC.byteCount)
		#expect(bytes == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])
		#expect(HLC.decode(bytes) == stamp)
		#expect(HLC.decode(Array(bytes.dropLast())) == nil)
		#expect(HLC.decode(bytes, at: 1) == nil)
		#expect(HLC.zero < stamp)
		#expect(stamp.tick() > stamp)
		#expect(stamp.merged(with: stamp.tick()) > stamp.tick())
		#expect(stamp.merged(with: stamp).peerID == stamp.peerID)
	}

	/// the ordering key: every minted key is strictly between its bounds, and a
	/// list of 2,000 of them stays strictly sorted and unique.
	@Test func fractionalKeyOrdering() {
		#expect(FractionalKey.between(nil, nil) != nil)
		#expect(FractionalKey.between(.minimum, .minimum) == nil)
		#expect(FractionalKey.between(FractionalKey(bytes: [1]), FractionalKey(bytes: [1])) == nil)
		#expect(FractionalKey.between(nil, .minimum) == nil)

		var rng = CRDTSplitMix64(seed: 0xF00D_0000_0000_0001)
		var keys: [FractionalKey] = []
		for _ in 0..<2_000 {
			let index = rng.int(keys.count + 1)
			let lower: FractionalKey? = index == 0 ? nil : keys[index - 1]
			let upper: FractionalKey? = index < keys.count ? keys[index] : nil
			guard let key = FractionalKey.between(lower, upper) else {
				Issue.record("between returned nil at index \(index) of \(keys.count)")
				return
			}
			if let lower { #expect(lower < key) }
			if let upper { #expect(key < upper) }
			keys.insert(key, at: index)
		}
		for index in 1..<keys.count {
			#expect(keys[index - 1] < keys[index])
		}
		#expect(Set(keys).count == keys.count)
	}

	/// a cycle is broken deterministically, and a self-parent is always rejected.
	@Test func treeRejectsCycles() {
		var tree = CycleFreeTree<UInt32>()
		let base = HLC(epochSeconds: 10, counter: 0, peerID: 1)
		tree.assign(nil, to: 0, at: base)
		tree.assign(0, to: 1, at: base.tick())
		tree.assign(1, to: 2, at: base.tick().tick())
		#expect(tree.parent(of: 2) == 1)
		#expect(tree.isAncestor(0, of: 2))

		// closing the loop drops the oldest edge, not whichever edge arrived last.
		tree.assign(2, to: 0, at: base.tick().tick().tick())
		#expect(!tree.hasCycle)
		#expect(tree.parent(of: 1) == nil)
		#expect(tree.parent(of: 0) == 2)
		#expect(tree.parent(of: 2) == 1)

		// a self-parent can never survive.
		let selfParent = tree.assign(3, to: 3, at: base.tick().tick().tick().tick())
		#expect(selfParent == false)
		#expect(tree.parent(of: 3) == nil)
	}

	/// the equal-stamp tie-break: a tombstone beats a live value in either
	/// merge direction, and both write orders at one stamp end tombstoned.
	@Test func equalStampTieBreakIsDeterministic() {
		let stamp = HLC(epochSeconds: 1_700_000_000, counter: 7, peerID: 3)

		var liveMap = LWWMap<String, Int>()
		liveMap.set(1, for: "k", at: stamp)
		var tombstoneMap = LWWMap<String, Int>()
		tombstoneMap.remove(for: "k", at: stamp)

		var liveThenTombstone = liveMap
		liveThenTombstone.merge(tombstoneMap)
		var tombstoneThenLive = tombstoneMap
		tombstoneThenLive.merge(liveMap)

		#expect(liveThenTombstone == tombstoneThenLive)
		#expect(liveThenTombstone.value(for: "k") == nil)
		#expect(liveThenTombstone.entry(for: "k")?.isTombstone == true)
		#expect(tombstoneThenLive.entry(for: "k")?.isTombstone == true)
		#expect(liveThenTombstone.stamp(for: "k") == stamp)

		// set-then-remove and remove-then-set at one stamp both end tombstoned.
		var setThenRemove = LWWMap<String, Int>()
		setThenRemove.set(1, for: "k", at: stamp)
		setThenRemove.remove(for: "k", at: stamp)
		#expect(setThenRemove.entry(for: "k")?.isTombstone == true)

		var removeThenSet = LWWMap<String, Int>()
		removeThenSet.remove(for: "k", at: stamp)
		removeThenSet.set(1, for: "k", at: stamp)
		#expect(removeThenSet.entry(for: "k")?.isTombstone == true)
		#expect(removeThenSet == setThenRemove)
	}

	/// the state vector's join is a pointwise max, and its bytes round-trip.
	@Test func stateVectorJoin() {
		var a = StateVector()
		a.observe(1, 5)
		a.observe(2, 3)
		var b = StateVector()
		b.observe(1, 7)
		b.observe(3, 1)

		var joined = a
		joined.merge(b)
		#expect(joined[1] == 7)
		#expect(joined[2] == 3)
		#expect(joined[3] == 1)
		#expect(joined.dominates(a))
		#expect(joined.dominates(b))
		#expect(a.concurrent(with: b))
		#expect(a.missingCounts(from: b) == [1: 2, 3: 1])
		#expect(StateVector.decode(joined.encoded) == joined)
		#expect(StateVector.decode(Array(joined.encoded.dropLast())) == nil)

		var duplicate = joined
		let changed = duplicate.merge(b)
		#expect(changed == 0)
		#expect(duplicate == joined)
	}
}
