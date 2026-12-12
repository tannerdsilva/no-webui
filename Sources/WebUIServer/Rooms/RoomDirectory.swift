// MARK: - the room directory
//
// D11's centre. a room is a live document scope: a canonical op log, a set of
// subscribed sessions, and an idle timestamp. the directory owns which rooms
// are resident, enforces the ACL on every durable commit, publishes committed
// frames to the backplane, and drops an idle room back to disk after 60 s so
// the Pi 5 server stays inside its 64 MiB room cache.
//
// laws this file obeys:
// - second law: `Service`, one loop inside `run()`, cleanup at the END of
//   `run()`, no `shutdown()` method anywhere.
// - first law: the actor is the isolation; the shared per-room state is a
//   `final class` behind `Synchronization.Mutex` because the binary ingress
//   path and the sweep both read it without awaiting each other.
// - value rule: `ActiveRoomState` is the only heap type here, and it is the
//   journal's heap-table row — copying a room would fork its canonical log.

import Logging
import ServiceLifecycle
import Synchronization
import WebUIWire

// MARK: - ActiveRoomState

/// one resident room's mutable state, shared between the ingress path and the
/// sweeper.
///
/// reference semantics on purpose (journal §6): the binary path appends an op
/// while the sweep reads the idle clock on another task. a struct copy would
/// fork the canonical op log — the exact split-brain the design forbids.
final class ActiveRoomState: Sendable {
	private struct State: Sendable {
		var subscribers: Set<String> = []
		var lastActivity: UInt64
		var lastSeq: UInt64 = 0
		var log: [[UInt8]] = []
		var residentBytes: Int = 0
	}

	let roomID: String
	private let state: Mutex<State>

	/// the room's identity as the typed door spells it.
	var room: RoomID { RoomID(roomID) }

	init(roomID: String, now: UInt64) {
		self.roomID = roomID
		self.state = Mutex(State(lastActivity: now))
	}

	var residentBytes: Int { state.withLock { $0.residentBytes } }
	var lastSequence: UInt64 { state.withLock { $0.lastSeq } }
	var subscriberCount: Int { state.withLock { $0.subscribers.count } }
	var lastActivityMilliseconds: UInt64 { state.withLock { $0.lastActivity } }

	func addSubscriber(_ sessionID: String, now: UInt64) {
		state.withLock {
			$0.subscribers.insert(sessionID)
			$0.lastActivity = now
		}
	}

	func removeSubscriber(_ sessionID: String, now: UInt64) {
		state.withLock {
			$0.subscribers.remove(sessionID)
			$0.lastActivity = now
		}
	}

	func append(seq: UInt64, frame: [UInt8], now: UInt64) {
		state.withLock {
			$0.log.append(frame)
			if seq > $0.lastSeq { $0.lastSeq = seq }
			$0.residentBytes += frame.count
			$0.lastActivity = now
		}
	}

	func isIdle(now: UInt64, after milliseconds: UInt64) -> Bool {
		state.withLock {
			guard now >= $0.lastActivity else { return false }
			return now - $0.lastActivity >= milliseconds
		}
	}

	/// the compacted form the persistence port stores: length-prefixed frames,
	/// plus the sequence the snapshot covers and the bytes it frees.
	func snapshot() -> (payload: [UInt8], throughSeq: UInt64, bytes: Int) {
		state.withLock {
			var payload: [UInt8] = []
			for frame in $0.log {
				let length = UInt32(frame.count)
				payload.append(UInt8((length >> 24) & 0xff))
				payload.append(UInt8((length >> 16) & 0xff))
				payload.append(UInt8((length >> 8) & 0xff))
				payload.append(UInt8(length & 0xff))
				payload.append(contentsOf: frame)
			}
			return (payload, $0.lastSeq, $0.residentBytes)
		}
	}

	/// the room's canonical log, oldest first, as the encoded frames it
	/// accepted.
	///
	/// a copy, taken under the same lock the append path holds: a catch-up
	/// reads one consistent prefix, never a log with a half-appended frame.
	func frames() -> [[UInt8]] {
		state.withLock { $0.log }
	}
}

// MARK: - RoomDirectory

/// the resident room set, as a long-lived service.
public actor RoomDirectory: Service {
	public struct Configuration: Sendable {
		/// the Pi 5 room cache ceiling (journal §0.2: 64 MiB).
		public var cacheBudgetBytes: Int
		/// how long a room may sit untouched before it is flushed and dropped.
		public var idleEvictionMilliseconds: UInt64
		/// how often the sweep looks for idle rooms.
		public var sweepInterval: Duration

		public init(
			cacheBudgetBytes: Int = 64 << 20,
			idleEvictionMilliseconds: UInt64 = 60_000,
			sweepInterval: Duration = .milliseconds(250)
		) {
			self.cacheBudgetBytes = cacheBudgetBytes
			self.idleEvictionMilliseconds = idleEvictionMilliseconds
			self.sweepInterval = sweepInterval
		}
	}

	/// why a room call was refused.
	public enum RoomError: Error, Sendable, Equatable {
		/// the session holds no grant in this room.
		case notAdmitted
		/// the session is a viewer; viewers never commit durable ops.
		case viewerCannotCommit
		/// the persistence conformer failed.
		case storage(StorageError)
	}

	private let configuration: Configuration
	private let authorizer: any RoomAuthorizer
	private let persistence: any DocumentPersistence
	private let backplane: any PubSubBackplane
	private let clock: any RoomClock
	private let logger: Logger

	private var rooms: [String: ActiveRoomState] = [:]
	private var residentBytes = 0
	private var evictedRooms: UInt64 = 0

	public init(
		configuration: Configuration = Configuration(),
		authorizer: any RoomAuthorizer,
		persistence: any DocumentPersistence,
		backplane: any PubSubBackplane,
		clock: any RoomClock = ContinuousRoomClock(),
		logger: Logger = Logger(label: "webui.rooms")
	) {
		self.configuration = configuration
		self.authorizer = authorizer
		self.persistence = persistence
		self.backplane = backplane
		self.clock = clock
		self.logger = logger
	}

	// MARK: the room doors

	/// authorize a session for a room, load the room if it is not resident,
	/// and register the session as a subscriber.
	@discardableResult
	public func join(roomID: String, sessionID: String) async throws -> RoomRole {
		guard let role = await authorizer.role(for: sessionID, roomID: roomID) else {
			throw RoomError.notAdmitted
		}
		try await loadIfNeeded(roomID)
		rooms[roomID]?.addSubscriber(sessionID, now: clock.now())
		return role
	}

	public func leave(roomID: String, sessionID: String) {
		rooms[roomID]?.removeSubscriber(sessionID, now: clock.now())
	}

	/// append a durable op for an authorized session.
	///
	/// the ACL is re-checked HERE, not only at join: a socket that outlives a
	/// revocation must not keep committing. the frame is appended to the
	/// canonical log, handed to the WAL, and only then published — a peer that
	/// hears the frame can rely on it being durable.
	public func commit(roomID: String, sessionID: String, frame: [UInt8]) async throws {
		guard let role = await authorizer.role(for: sessionID, roomID: roomID) else {
			throw RoomError.notAdmitted
		}
		guard role.canCommitDurableOps else {
			throw RoomError.viewerCannotCommit
		}
		try await loadIfNeeded(roomID)
		let now = clock.now()
		let seq = WSBinaryHeader.decode(frame)?.seq ?? 0
		rooms[roomID]?.append(seq: seq, frame: frame, now: now)
		residentBytes = rooms.values.reduce(0) { $0 + $1.residentBytes }
		do {
			try await persistence.appendWAL(roomID: roomID, frame: frame)
		} catch let error {
			throw RoomError.storage(error)
		}
		await backplane.publish(roomID: roomID, frame: frame)
		try await enforceCacheBudget()
	}

	// MARK: the typed room doors
	//
	// every string door above stays: these forward to it, so the typed and
	// untyped spellings reach one implementation and answer identically. a
	// workspace adopts `RoomScope` once and its `main` room can never collide
	// with another workspace's.

	/// authorize and join, naming the room by its 8-byte identity.
	@discardableResult
	public func join(roomID: RoomID, sessionID: String) async throws -> RoomRole {
		try await join(roomID: roomID.rawValue, sessionID: sessionID)
	}

	/// authorize and join, naming the room through its workspace scope.
	@discardableResult
	public func join(room: some RoomScope, sessionID: String) async throws -> RoomRole {
		try await join(roomID: room.roomID, sessionID: sessionID)
	}

	/// drop a subscriber, naming the room by its 8-byte identity.
	public func leave(roomID: RoomID, sessionID: String) {
		leave(roomID: roomID.rawValue, sessionID: sessionID)
	}

	/// append a durable op, naming the room by its 8-byte identity.
	public func commit(roomID: RoomID, sessionID: String, frame: [UInt8]) async throws {
		try await commit(roomID: roomID.rawValue, sessionID: sessionID, frame: frame)
	}

	/// append a durable op, naming the room through its workspace scope.
	public func commit(room: some RoomScope, sessionID: String, frame: [UInt8]) async throws {
		try await commit(roomID: room.roomID, sessionID: sessionID, frame: frame)
	}

	/// whether the room is resident, named by its 8-byte identity.
	public func isResident(roomID: RoomID) -> Bool {
		isResident(roomID: roomID.rawValue)
	}

	/// the room's last accepted sequence, named by its 8-byte identity.
	public func lastSequence(roomID: RoomID) -> UInt64? {
		lastSequence(roomID: roomID.rawValue)
	}

	/// the room's canonical log, named by its 8-byte identity.
	public func history(roomID: RoomID) -> [[UInt8]] {
		history(roomID: roomID.rawValue)
	}

	/// the resident rooms as identities, for a diagnostics route or a sweep
	/// that speaks `RoomID` rather than strings.
	public func residentRooms() -> [RoomID] {
		rooms.keys.sorted().map { RoomID($0) }
	}

	// MARK: diagnostics

	public func residentRoomCount() -> Int { rooms.count }
	public func residentByteCount() -> Int { rooms.values.reduce(0) { $0 + $1.residentBytes } }
	public func isResident(roomID: String) -> Bool { rooms[roomID] != nil }
	public var evictedRoomCount: UInt64 { evictedRooms }
	public func lastSequence(roomID: String) -> UInt64? { rooms[roomID]?.lastSequence }

	/// the room's canonical log, oldest first, as the encoded frames it
	/// accepted — what a reconnecting peer is replayed.
	///
	/// an unknown (or evicted and not yet reloaded) room is empty. the caller
	/// that needs a resident room joins first, which is what ``RoomIngress``'s
	/// bind does before it asks.
	public func history(roomID: String) -> [[UInt8]] {
		rooms[roomID]?.frames() ?? []
	}

	// MARK: eviction

	/// flush and drop every room that has been idle past the threshold.
	public func evictIdleRooms() async throws {
		let now = clock.now()
		let idle = rooms.values
			.filter { $0.isIdle(now: now, after: configuration.idleEvictionMilliseconds) }
			.map(\.roomID)
		for roomID in idle {
			try await evict(roomID: roomID)
		}
	}

	/// flush every resident room and drop it. the shutdown path.
	public func flushAll() async throws {
		for roomID in Array(rooms.keys) {
			try await evict(roomID: roomID)
		}
	}

	private func evict(roomID: String) async throws {
		guard let room = rooms.removeValue(forKey: roomID) else { return }
		let snapshot = room.snapshot()
		do {
			try await persistence.compact(
				roomID: roomID,
				snapshot: snapshot.payload,
				throughSeq: snapshot.throughSeq
			)
		} catch let error {
			rooms[roomID] = room
			throw RoomError.storage(error)
		}
		residentBytes = rooms.values.reduce(0) { $0 + $1.residentBytes }
		evictedRooms &+= 1
		logger.debug("webui rooms: evicted \(roomID) (\(snapshot.bytes) B, through \(snapshot.throughSeq))")
	}

	private func enforceCacheBudget() async throws {
		guard residentBytes > configuration.cacheBudgetBytes else { return }
		// least-recently-touched first: the cache is an LRU by idle time.
		let byAge = rooms.values.sorted { $0.lastActivityMilliseconds < $1.lastActivityMilliseconds }
		for room in byAge {
			guard residentBytes > configuration.cacheBudgetBytes else { break }
			try await evict(roomID: room.roomID)
		}
	}

	// MARK: loading

	private func loadIfNeeded(_ roomID: String) async throws {
		guard rooms[roomID] == nil else { return }
		let loaded: (snapshot: [UInt8]?, walOps: [[UInt8]])
		do {
			loaded = try await persistence.load(roomID: roomID)
		} catch let error {
			throw RoomError.storage(error)
		}
		let room = ActiveRoomState(roomID: roomID, now: clock.now())
		for frame in Self.frames(fromSnapshot: loaded.snapshot ?? []) {
			room.append(seq: WSBinaryHeader.decode(frame)?.seq ?? 0, frame: frame, now: clock.now())
		}
		for frame in loaded.walOps {
			room.append(seq: WSBinaryHeader.decode(frame)?.seq ?? 0, frame: frame, now: clock.now())
		}
		rooms[roomID] = room
		logger.debug("webui rooms: loaded \(roomID) (\(room.residentBytes) B)")
	}

	/// the snapshot payload is length-prefixed frames; a malformed payload
	/// yields no frames rather than a crash (a corrupt snapshot is a storage
	/// problem, not a reason to fault the server).
	static func frames(fromSnapshot payload: [UInt8]) -> [[UInt8]] {
		var frames: [[UInt8]] = []
		var offset = 0
		while offset + 4 <= payload.count {
			let length = Int(payload[offset]) << 24
				| Int(payload[offset + 1]) << 16
				| Int(payload[offset + 2]) << 8
				| Int(payload[offset + 3])
			guard length >= 0, offset + 4 + length <= payload.count else { break }
			frames.append(Array(payload[(offset + 4)..<(offset + 4 + length)]))
			offset += 4 + length
		}
		return frames
	}

	// MARK: Service

	public func run() async throws {
		logger.info("webui rooms: directory started (budget \(configuration.cacheBudgetBytes) B)")
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask { await self.sweepLoop() }
			group.addTask { try await gracefulShutdown() }
			do {
				try await group.next()
			} catch is CancellationError {
				// the group asked for exactly this.
			}
			group.cancelAll()
			while let _ = try? await group.next() {}
		}
		// the cleanup, at the end of `run()`: every resident room reaches disk
		// before the service returns.
		do {
			try await flushAll()
		} catch {
			logger.warning("webui rooms: final flush failed: \(error)")
		}
		logger.info("webui rooms: directory stopped")
	}

	private func sweepLoop() async {
		while !Task.isCancelled {
			do {
				try await clock.sleep(for: configuration.sweepInterval)
			} catch {
				break
			}
			do {
				try await evictIdleRooms()
			} catch {
				logger.warning("webui rooms: idle sweep failed: \(error)")
			}
		}
	}
}
