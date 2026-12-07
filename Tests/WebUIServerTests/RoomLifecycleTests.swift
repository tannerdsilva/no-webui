import Foundation
import Logging
import ServiceLifecycle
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
}
