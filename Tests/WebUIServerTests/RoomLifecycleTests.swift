import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUIServer
import WebUIWire

/// the room lifecycle: ACL on every commit, idle eviction with a clean reload,
// 30 Hz presence coalescing, the cache budget, and the shutdown flush.
@Suite("room lifecycle")
struct RoomLifecycleTests {
	// MARK: helpers

	private func durableFrame(seq: UInt64, payloadBytes: Int = 32) -> [UInt8] {
		let header = WSBinaryHeader(lane: .durableOp, seq: seq)
		return WSBinaryFrame(header: header, payload: [UInt8](repeating: 7, count: payloadBytes)).encoded
	}

	private func makeDirectory(
		authorizer: any RoomAuthorizer,
		store: InMemoryDocumentStore,
		backplane: InMemoryPubSubBackplane = InMemoryPubSubBackplane(),
		clock: ManualRoomClock,
		budget: Int = 64 << 20
	) -> RoomDirectory {
		RoomDirectory(
			configuration: .init(cacheBudgetBytes: budget),
			authorizer: authorizer,
			persistence: store,
			backplane: backplane,
			clock: clock
		)
	}

	// MARK: ACL

	@Test("a viewer can join but never commits a durable op")
	func viewerCannotCommit() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let directory = makeDirectory(
			authorizer: StaticRoomAuthorizer(sessionID: "viewer", roomID: "r1", role: .viewer),
			store: store,
			clock: clock
		)

		let role = try await directory.join(roomID: "r1", sessionID: "viewer")
		#expect(role == .viewer)

		await #expect(throws: RoomDirectory.RoomError.viewerCannotCommit) {
			try await directory.commit(roomID: "r1", sessionID: "viewer", frame: durableFrame(seq: 1))
		}
		// nothing reached the WAL
		#expect(await store.walCount(roomID: "r1") == 0)
	}

	@Test("an editor's commit reaches the WAL and the backplane")
	func editorCommitIsDurableAndPublished() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let backplane = InMemoryPubSubBackplane()
		let directory = makeDirectory(
			authorizer: StaticRoomAuthorizer(sessionID: "editor", roomID: "r1", role: .editor),
			store: store,
			backplane: backplane,
			clock: clock
		)
		let stream = await backplane.subscribe(roomID: "r1")

		_ = try await directory.join(roomID: "r1", sessionID: "editor")
		try await directory.commit(roomID: "r1", sessionID: "editor", frame: durableFrame(seq: 1))

		#expect(await store.walCount(roomID: "r1") == 1)
		var received = 0
		for await _ in stream {
			received += 1
			break
		}
		#expect(received == 1)
		#expect(await directory.lastSequence(roomID: "r1") == 1)
	}

	@Test("a session with no grant is refused at join")
	func unknownSessionIsRefused() async throws {
		let directory = makeDirectory(
			authorizer: StaticRoomAuthorizer(),
			store: InMemoryDocumentStore(),
			clock: ManualRoomClock()
		)
		await #expect(throws: RoomDirectory.RoomError.notAdmitted) {
			try await directory.join(roomID: "r1", sessionID: "stranger")
		}
	}

	// MARK: eviction

	@Test("an idle room flushes to the WAL, leaves RAM, and reloads cleanly")
	func idleRoomEvictsAndReloads() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let directory = makeDirectory(
			authorizer: StaticRoomAuthorizer(sessionID: "editor", roomID: "r1", role: .editor),
			store: store,
			clock: clock
		)

		_ = try await directory.join(roomID: "r1", sessionID: "editor")
		try await directory.commit(roomID: "r1", sessionID: "editor", frame: durableFrame(seq: 1))
		try await directory.commit(roomID: "r1", sessionID: "editor", frame: durableFrame(seq: 2))
		#expect(await directory.isResident(roomID: "r1"))

		// 60 s and one millisecond later the sweep drops it.
		clock.advance(byMilliseconds: 60_001)
		try await directory.evictIdleRooms()
		#expect(await directory.isResident(roomID: "r1") == false)
		#expect(await store.snapshot(roomID: "r1") != nil)
		#expect(await store.walCount(roomID: "r1") == 0) // compacted, not duplicated

		// the next join reloads the snapshot: the sequence survived.
		_ = try await directory.join(roomID: "r1", sessionID: "editor")
		#expect(await directory.isResident(roomID: "r1"))
		#expect(await directory.lastSequence(roomID: "r1") == 2)
	}

	@Test("the cache budget evicts the least recently touched room")
	func budgetEvictsLeastRecentlyUsed() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let grants = StaticRoomAuthorizer([
			.init(sessionID: "editor", roomID: "r1", role: .editor),
			.init(sessionID: "editor", roomID: "r2", role: .editor),
		])
		let directory = makeDirectory(authorizer: grants, store: store, clock: clock, budget: 1_024)

		_ = try await directory.join(roomID: "r1", sessionID: "editor")
		try await directory.commit(roomID: "r1", sessionID: "editor", frame: durableFrame(seq: 1, payloadBytes: 800))
		clock.advance(byMilliseconds: 10)
		_ = try await directory.join(roomID: "r2", sessionID: "editor")
		try await directory.commit(roomID: "r2", sessionID: "editor", frame: durableFrame(seq: 1, payloadBytes: 800))

		// 1,600 B of room state against a 1,024 B budget drops the older room.
		#expect(await directory.isResident(roomID: "r1") == false)
		#expect(await directory.isResident(roomID: "r2"))
		#expect(await directory.residentByteCount() <= 1_024)
	}

	// MARK: presence

	@Test("eight presence updates in one tick publish one frame with one slot per peer")
	func presenceCoalesces() async throws {
		let clock = ManualRoomClock()
		let backplane = InMemoryPubSubBackplane()
		let beacon = PresenceBeacon(backplane: backplane, clock: clock)
		let stream = await backplane.subscribe(roomID: "r1")

		for step in 0..<8 {
			await beacon.update(roomID: "r1", peerID: 7, x: Float(step), y: Float(step))
		}
		await beacon.broadcastTick()

		#expect(await beacon.publishedFrameCount == 1)
		#expect(await beacon.slotCount(roomID: "r1") == 1)
		var frames = 0
		for await _ in stream {
			frames += 1
			break
		}
		#expect(frames == 1)

		// a second peer adds a slot but still rides the same tick frame.
		await beacon.update(roomID: "r1", peerID: 9, x: 1, y: 1)
		await beacon.broadcastTick()
		#expect(await beacon.publishedFrameCount == 2)
		#expect(await beacon.slotCount(roomID: "r1") == 2)
	}

	@Test("a peer that stops updating is reaped by TTL")
	func presenceReapsDisconnectedPeers() async throws {
		let clock = ManualRoomClock()
		let beacon = PresenceBeacon(
			configuration: .init(ttlMilliseconds: 100),
			backplane: InMemoryPubSubBackplane(),
			clock: clock
		)
		await beacon.update(roomID: "r1", peerID: 1, x: 0, y: 0)
		#expect(await beacon.slotCount(roomID: "r1") == 1)

		clock.advance(byMilliseconds: 101)
		await beacon.broadcastTick()
		#expect(await beacon.slotCount(roomID: "r1") == 0)
	}

	// MARK: shutdown

	@Test("a graceful shutdown flushes every resident room to the WAL")
	func shutdownFlushesRooms() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let directory = makeDirectory(
			authorizer: StaticRoomAuthorizer(sessionID: "editor", roomID: "r1", role: .editor),
			store: store,
			clock: clock
		)

		let group = ServiceGroup(
			services: [directory],
			logger: Logger(label: "test.rooms")
		)
		let running = Task { try await group.run() }
		try await Task.sleep(for: .milliseconds(50))

		_ = try await directory.join(roomID: "r1", sessionID: "editor")
		try await directory.commit(roomID: "r1", sessionID: "editor", frame: durableFrame(seq: 5))

		await group.triggerGracefulShutdown()
		_ = try? await running.value

		#expect(await store.snapshot(roomID: "r1") != nil)
		#expect(await directory.isResident(roomID: "r1") == false)
	}

	// MARK: the ingress

	private func uint32(_ value: UInt32) -> [UInt8] {
		var out: [UInt8] = []
		ByteCodec.appendUInt32(value, into: &out)
		return out
	}

	private func ingressFrame(
		room: String,
		lane: WSBinaryLane,
		kind: UInt8 = 1,
		seq: UInt64 = 1,
		payload: [UInt8] = []
	) -> WSBinaryFrame {
		WSBinaryFrame(
			header: WSBinaryHeader(lane: lane, msgKind: kind, roomID: RoomIngress.roomHash(room), seq: seq),
			payload: payload
		)
	}

	private func bindFrame(room: String, peer: UInt32) -> WSBinaryFrame {
		ingressFrame(room: room, lane: .control, kind: 4, payload: uint32(peer))
	}

	private func presencePayload(
		peer: UInt32,
		x: Float,
		y: Float,
		selection: [UInt32],
		stamp: UInt32
	) -> [UInt8] {
		var out: [UInt8] = []
		ByteCodec.appendUInt32(peer, into: &out)
		ByteCodec.appendUInt32(x.bitPattern, into: &out)
		ByteCodec.appendUInt32(y.bitPattern, into: &out)
		ByteCodec.appendUInt32(UInt32(selection.count), into: &out)
		for id in selection { ByteCodec.appendUInt32(id, into: &out) }
		ByteCodec.appendUInt32(stamp, into: &out)
		return out
	}

	/// the ingress's whole vocabulary, on one room: bind → presence → durable →
	/// catch-up → disconnect.
	@Test("the ingress binds, relays presence, commits, catches up and unbinds")
	func ingressLifecycle() async throws {
		let clock = ManualRoomClock()
		let store = InMemoryDocumentStore()
		let backplane = InMemoryPubSubBackplane()
		let presence = PresenceBeacon(backplane: backplane, clock: clock)
		let authorizer = StaticRoomAuthorizer([
			.init(sessionID: "peer-1", roomID: "r1", role: .editor),
			.init(sessionID: "peer-2", roomID: "r1", role: .editor),
		])
		let directory = RoomDirectory(
			authorizer: authorizer,
			persistence: store,
			backplane: backplane,
			clock: clock
		)
		let projected = Mutex<[[UInt8]]>([])
		let published = Mutex<[(WSBinaryFrame, [Int])]>([])
		let ingress = RoomIngress(
			roomID: "r1",
			rooms: directory,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			projected.withLock { $0.append(frame.payload) }
			return []
		}
		await ingress.attach { frame, connections in
			published.withLock { $0.append((frame, connections)) }
		}

		// bind: one control ack, no history yet.
		let bound = await ingress.receive(bindFrame(room: "r1", peer: 1), connection: 7)
		#expect(bound.count == 1)
		#expect(bound.first?.header.laneKind == .control)
		#expect(bound.first?.header.msgKind == 5)
		#expect(bound.first?.payload == uint32(1))
		var stats = await ingress.stats()
		#expect(stats.boundPeers == 1)
		#expect(stats.leaderBound)
		#expect(stats.leaderConnection == 7)

		// presence: the beacon slot takes the update and the frame is relayed to
		// the leader socket, so a mirror behind it sees the cursor.
		let presenceFrame = ingressFrame(
			room: "r1",
			lane: .ephemeralPresence,
			payload: presencePayload(peer: 2, x: 1.5, y: -2.5, selection: [42], stamp: 9)
		)
		#expect(await ingress.receive(presenceFrame, connection: 7).isEmpty)
		#expect(await presence.slotCount(roomID: "r1") == 1)
		#expect(published.withLock { $0.count } == 1)
		#expect(published.withLock { $0.last?.1 } == [7], "presence goes to the leader socket")
		stats = await ingress.stats()
		#expect(stats.presenceUpdates == 1)
		#expect(stats.presenceFrames == 1)

		// durable: the app's step runs, the frame lands in the room's log, and
		// the fan-out is the committed frame itself (the closure returned []).
		let durable = ingressFrame(
			room: "r1",
			lane: .durableOp,
			payload: [UInt8](repeating: 5, count: 38)
		)
		#expect(await ingress.receive(durable, connection: 7).isEmpty, "the author is answered []")
		#expect(projected.withLock { $0 } == [durable.payload])
		#expect(published.withLock { $0.last?.0 } == durable)
		#expect(published.withLock { $0.last?.1 } == [7])
		#expect(await directory.history(roomID: "r1") == [durable.encoded])
		stats = await ingress.stats()
		#expect(stats.commits == 1)
		#expect(stats.logCount == 1)
		#expect(stats.lastSequence == 1)

		// catch-up: the room's log, one sync frame per record, payload intact.
		let caughtUp = await ingress.receive(
			ingressFrame(room: "r1", lane: .syncCatchup),
			connection: 7
		)
		#expect(caughtUp.count == 1)
		#expect(caughtUp.first?.header.laneKind == .syncCatchup)
		#expect(caughtUp.first?.payload == durable.payload)

		// disconnect: the binding is gone, and a durable frame from the same
		// connection is refused as unbound.
		await ingress.disconnected(connection: 7)
		stats = await ingress.stats()
		#expect(stats.boundPeers == 0)
		#expect(stats.leaderBound == false)
		let refused = await ingress.receive(
			ingressFrame(room: "r1", lane: .durableOp, seq: 2, payload: [1, 2, 3]),
			connection: 7
		)
		#expect(refused.count == 1)
		#expect(refused.first?.header.laneKind == .control)
		#expect(refused.first?.header.msgKind == 6)
		#expect(refused.first?.payload == [RoomIngress.Refusal.notBound.rawValue])
	}

	@Test("an unbound socket, a foreign room and an unknown lane each get their refusal bytes")
	func ingressRefusals() async throws {
		let clock = ManualRoomClock()
		let backplane = InMemoryPubSubBackplane()
		let presence = PresenceBeacon(backplane: backplane, clock: clock)
		let authorizer = StaticRoomAuthorizer(sessionID: "peer-1", roomID: "r1", role: .editor)
		let directory = RoomDirectory(
			authorizer: authorizer,
			persistence: InMemoryDocumentStore(),
			backplane: backplane,
			clock: clock
		)
		let ingress = RoomIngress(
			roomID: "r1",
			rooms: directory,
			presence: presence,
			authorizer: authorizer
		) { _, _ in [] }

		// an unbound socket's durable frame: control 6, `notBound` (1).
		let unbound = await ingress.receive(
			ingressFrame(room: "r1", lane: .durableOp, payload: [1, 2, 3]),
			connection: 99
		)
		#expect(unbound.first?.header.laneKind == .control)
		#expect(unbound.first?.header.msgKind == 6)
		#expect(unbound.first?.payload == [RoomIngress.Refusal.notBound.rawValue])

		// a frame that names another room is refused before it is routed.
		let foreign = await ingress.receive(
			ingressFrame(room: "r2", lane: .durableOp, payload: [1]),
			connection: 99
		)
		#expect(foreign.first?.payload == [RoomIngress.Refusal.wrongRoom.rawValue])

		// a lane this build does not name is malformed, not a crash.
		let unknownLane = WSBinaryFrame(
			header: WSBinaryHeader(version: 2, lane: 9, msgKind: 1, roomID: RoomIngress.roomHash("r1")),
			payload: []
		)
		let malformed = await ingress.receive(unknownLane, connection: 99)
		#expect(malformed.first?.payload == [RoomIngress.Refusal.malformed.rawValue])

		// a peer the ACL does not admit is refused at bind, and counted.
		let refusedBind = await ingress.receive(bindFrame(room: "r1", peer: 3), connection: 100)
		#expect(refusedBind.first?.payload == [RoomIngress.Refusal.notAuthorized.rawValue])
		var stats = await ingress.stats()
		#expect(stats.aclRefusals == 1)
		#expect(stats.boundPeers == 0)

		// the self-check is a door a host calls, and it sees the ACL refuse.
		#expect(await ingress.runACLSelfCheck())
		stats = await ingress.stats()
		#expect(stats.aclSelfCheck)
		#expect(stats.aclRefusals == 2)
	}

	@Test("the commit closure names the fan-out: a returned frame replaces the committed one")
	func ingressCommitClosureNamesFanOut() async throws {
		let clock = ManualRoomClock()
		let backplane = InMemoryPubSubBackplane()
		let presence = PresenceBeacon(backplane: backplane, clock: clock)
		let authorizer = StaticRoomAuthorizer(sessionID: "peer-1", roomID: "r1", role: .editor)
		let directory = RoomDirectory(
			authorizer: authorizer,
			persistence: InMemoryDocumentStore(),
			backplane: backplane,
			clock: clock
		)
		let published = Mutex<[WSBinaryFrame]>([])
		let ingress = RoomIngress(
			roomID: "r1",
			rooms: directory,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			// a projection that rewrites the wire shape: the room still logs the
			// frame it accepted, and the fan-out is the app's frame.
			var rewritten = frame
			rewritten.header = WSBinaryHeader(lane: .durableOp, msgKind: 2, roomID: frame.header.roomID)
			return [rewritten]
		}
		await ingress.attach { frame, _ in
			published.withLock { $0.append(frame) }
		}
		_ = await ingress.receive(bindFrame(room: "r1", peer: 1), connection: 4)
		let durable = ingressFrame(room: "r1", lane: .durableOp, payload: [7, 7, 7])
		#expect(await ingress.receive(durable, connection: 4).isEmpty)
		#expect(published.withLock { $0.count } == 1)
		#expect(published.withLock { $0.first?.header.msgKind } == 2)
		#expect(published.withLock { $0.first?.payload } == [7, 7, 7])
		#expect(await directory.history(roomID: "r1") == [durable.encoded])
	}
}
