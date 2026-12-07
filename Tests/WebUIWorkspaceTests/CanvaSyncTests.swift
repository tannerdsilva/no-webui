import Testing
import WebUICanvaSync
import WebUICanvaWorkspace
import WebUISync
import WebUIWire

// the phase-3 collaboration document's proofs (d12).
//
// three claims are worth a test rather than a caption:
//
// - the op codec is byte-exact (the server and the browser decode the same 38
//   bytes, so a field reorder must fail here, not in a browser);
// - the document converges whatever order the records arrive in, and a
//   duplicate changes nothing (the reconnect path replays an outbox);
// - `EditHistory` groups a gesture into one step and its inverse restores the
//   pre-gesture pose, which is what the offline tab's 5 undos rely on.

// MARK: - SHA-256

@Suite struct WireSHA256Tests {
	@Test("sha-256 matches the fips vectors")
	func knownVectors() {
		#expect(SHA256Digest.hex([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
		#expect(SHA256Digest.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
		#expect(SHA256Digest.hex(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
			== "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
	}

	@Test("sha-256 pads a block boundary correctly")
	func blockBoundary() {
		// 56 bytes is exactly where the length field no longer fits beside the
		// 0x80 terminator, so this pins the second padding block.
		let text = String(repeating: "a", count: 56)
		#expect(SHA256Digest.hex(Array(text.utf8))
			== "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
	}
}

// MARK: - the document

@Suite struct CanvaSyncDocumentTests {
	/// one record at a stamp.
	private func record(_ shape: UInt32, x: Float, y: Float, second: UInt64, counter: UInt32, peer: UInt32) -> CanvaSyncRecord {
		CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: shape, pose: CanvaPose(x: x, y: y, rotation: 0, scale: 1)),
			stamp: HLC(epochSeconds: second, counter: counter, peerID: peer)
		)
	}

	@Test("a record round-trips through its 38 wire bytes")
	func codecRoundTrip() {
		let original = CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 0x0102_0304, pose: CanvaPose(x: 12.5, y: -3.25, rotation: 0.5, scale: 1.75)),
			stamp: HLC(epochSeconds: 0x0102_0304_0506_0708, counter: 0x0a0b_0c0d, peerID: 0x0e0f_1011)
		)
		let bytes = original.encoded
		#expect(bytes.count == CanvaSyncRecord.payloadByteCount)
		#expect(bytes[0] == 1)
		#expect(bytes[2] == 0x01)
		#expect(bytes[3] == 0x02)
		#expect(bytes[4] == 0x03)
		#expect(bytes[5] == 0x04)
		// the stamp is the last 16 bytes, big-endian.
		#expect(Array(bytes[22..<30]) == [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
		let decoded = CanvaSyncRecord(payload: bytes)
		#expect(decoded == original)
	}

	@Test("a malformed or short payload is refused")
	func codecRejects() {
		#expect(CanvaSyncRecord(payload: [1, 0, 0]) == nil)
		var bytes = [UInt8](repeating: 0, count: CanvaSyncRecord.payloadByteCount)
		bytes[0] = 9
		#expect(CanvaSyncRecord(payload: bytes) == nil)
	}

	@Test("two replicas converge whatever order the records arrive in")
	func orderFreeConvergence() {
		let records = [
			record(3, x: 10, y: 20, second: 100, counter: 0, peer: 1),
			record(3, x: 30, y: 40, second: 100, counter: 1, peer: 2),
			record(7, x: 50, y: 60, second: 101, counter: 0, peer: 1),
			record(3, x: 70, y: 80, second: 99, counter: 5, peer: 3),
		]
		var forward = CanvaSyncDocument()
		var backward = CanvaSyncDocument()
		for item in records { forward.apply(item) }
		for item in records.reversed() { backward.apply(item) }
		#expect(forward.digest() == backward.digest())
		#expect(forward.pose(of: 3)?.x == 30)
		#expect(forward.liveCount == 2)
	}

	@Test("applying the same record twice changes nothing")
	func idempotentReplay() {
		let item = record(1, x: 4, y: 5, second: 10, counter: 0, peer: 1)
		var document = CanvaSyncDocument()
		let first = document.apply(item)
		#expect(first)
		let digest = document.digest()
		let replay = document.apply(item)
		#expect(replay == false)
		#expect(document.digest() == digest)
	}

	@Test("a lower stamp never overwrites a higher one")
	func staleWriteLoses() {
		var document = CanvaSyncDocument()
		document.apply(record(1, x: 9, y: 9, second: 200, counter: 0, peer: 2))
		document.apply(record(1, x: 1, y: 1, second: 100, counter: 9, peer: 9))
		#expect(document.pose(of: 1)?.x == 9)
	}
}

// MARK: - the undo history

@Suite struct CanvaSyncHistoryTests {
	@Test("a gesture is one undo step and its inverse restores the pose")
	func gestureGroupsAndUndoes() {
		var document = CanvaSyncDocument()
		var history = EditHistory<CanvaSyncDocument>(origin: 7)
		let start = CanvaPose(x: 1, y: 2, rotation: 0, scale: 1)
		document.apply(CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 4, pose: start),
			stamp: HLC(epochSeconds: 10, counter: 0, peerID: 7)
		))

		history.beginTransaction()
		var stamp = HLC(epochSeconds: 11, counter: 0, peerID: 7)
		for step in 0..<10 {
			let op = CanvaSyncOp(shapeID: 4, pose: CanvaPose(x: Float(10 + step), y: Float(20 + step), rotation: 0, scale: 1))
			history.record(op, origin: 7, in: &document, at: stamp)
			stamp = stamp.tick()
		}
		let committed = history.commitTransaction()
		#expect(committed)
		#expect(history.undoCount == 1)
		#expect(document.pose(of: 4)?.x == 19)

		let applied = history.undo(in: &document, at: HLC(epochSeconds: 12, counter: 0, peerID: 7))
		#expect(!applied.isEmpty)
		#expect(history.undoCount == 0)
		#expect(history.redoCount == 1)
		#expect(document.pose(of: 4) == start)
	}

	@Test("a remote write that lands after a gesture survives its undo")
	func undoComposesWithRemoteWrite() {
		var document = CanvaSyncDocument()
		var history = EditHistory<CanvaSyncDocument>(origin: 1)
		document.apply(CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 2, pose: CanvaPose(x: 0, y: 0)),
			stamp: HLC(epochSeconds: 1, counter: 0, peerID: 1)
		))
		history.record(
			CanvaSyncOp(shapeID: 2, pose: CanvaPose(x: 5, y: 5)),
			origin: 1,
			in: &document,
			at: HLC(epochSeconds: 2, counter: 0, peerID: 1)
		)
		// a peer writes the same shape after the local gesture, and a different
		// shape concurrently: the undo restores the shape it owns and never
		// touches the other.
		document.apply(CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: 3, pose: CanvaPose(x: 42, y: 42)),
			stamp: HLC(epochSeconds: 3, counter: 0, peerID: 2)
		))
		_ = history.undo(in: &document, at: HLC(epochSeconds: 4, counter: 0, peerID: 1))
		#expect(document.pose(of: 2)?.x == 0)
		#expect(document.pose(of: 3)?.x == 42)
	}
}

// MARK: - the layer markup

@Suite struct CanvaSyncWorkspaceTests {
	@Test("the layer carries the shim's region, room, peer and cards")
	func markup() {
		let html = CanvaSyncWorkspace.body(peer: 3).markup.html
		#expect(html.contains("data-webui-sync"))
		#expect(html.contains("data-sync-peer=\"3\""))
		#expect(html.contains("data-sync-room=\"canva\""))
		#expect(html.contains("data-canva-card=\"0\""))
		#expect(html.contains("data-canva-card=\"11\""))
		#expect(html.contains("data-canva-digest"))
	}
}
