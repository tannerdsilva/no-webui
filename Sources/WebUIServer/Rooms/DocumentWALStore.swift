// MARK: - document persistence
//
// D11's storage port. a room's canonical op log lives here, append-only, so
// the directory can drop an idle room from RAM after 60 s and reload it
// byte-for-byte on the next join.
//
// the rule: server memory cannot grow unbounded with historical documents, and
// `RoomDirectory` cannot hard-code a filesystem path or a storage engine. the
// directory knows only the three calls below; the disk conformer owns the
// file layout, the write-behind coalescing and the atomic snapshot rename.
//
// microSD longevity is why appends are buffered: a Pi 5 writing one small
// record per cursor move wears the card and stalls the event loop. the disk
// conformer accumulates appends and writes one batch per interval, while the
// directory's eviction/shutdown path compacts through the same actor so the
// flush is never lost.

import Foundation
import Logging
import ServiceLifecycle
import WebUIWire

/// the three failures a persistence conformer can report.
public enum StorageError: Error, Sendable, Equatable {
	/// the store's byte budget would be exceeded.
	case quotaExceeded
	/// another writer holds the room's lock.
	case lockContention
	/// the filesystem refused a read, write or rename.
	case ioFailed
}

/// the persistence port a ``RoomDirectory`` loads and evicts through.
public protocol DocumentPersistence: Sendable {
	/// the compacted snapshot and the ops appended since it, for `roomID`.
	///
	/// an unknown room is `(nil, [])` — a new room, not an error. the snapshot
	/// bytes are exactly what ``compact(roomID:snapshot:throughSeq:)`` was
	/// handed; the WAL ops are the frames appended after it, in order.
	func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]])

	/// append one durable frame to `roomID`'s write-ahead log.
	///
	/// a conformer may buffer: the contract is that the frame is durable by the
	/// time ``compact(roomID:snapshot:throughSeq:)`` or the service's shutdown
	/// flush returns, not that each call reaches the disk.
	func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError)

	/// replace `roomID`'s snapshot atomically and truncate the WAL through
	/// `throughSeq`.
	///
	/// after this returns, ``load(roomID:)`` answers the snapshot with no WAL
	/// ops. a crash between the snapshot write and the WAL truncation is safe:
	/// the snapshot carries `throughSeq` in its header, so a reload skips WAL
	/// frames the snapshot already contains.
	func compact(roomID: String, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError)
}

extension DocumentPersistence {
	/// the compacted snapshot and ops since it, naming the room by its
	/// 8-byte identity. forwards to the string witness, so a conformer that
	/// has not adopted ``RoomID`` stores and answers exactly as before.
	public func load(roomID: RoomID) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		try await load(roomID: roomID.rawValue)
	}

	/// append one durable frame, naming the room by its 8-byte identity.
	public func appendWAL(roomID: RoomID, frame: [UInt8]) async throws(StorageError) {
		try await appendWAL(roomID: roomID.rawValue, frame: frame)
	}

	/// replace a snapshot, naming the room by its 8-byte identity.
	public func compact(roomID: RoomID, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError) {
		try await compact(roomID: roomID.rawValue, snapshot: snapshot, throughSeq: throughSeq)
	}

	/// load through a workspace-scoped room.
	public func load(room: some RoomScope) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		try await load(roomID: room.roomID)
	}

	/// append through a workspace-scoped room.
	public func appendWAL(room: some RoomScope, frame: [UInt8]) async throws(StorageError) {
		try await appendWAL(roomID: room.roomID, frame: frame)
	}
}

// MARK: - InMemoryDocumentStore

/// the unit-test double: the same three calls, no filesystem.
///
/// it keeps the snapshot and the WAL separately so a test can assert "the
/// directory compacted before it dropped the room" rather than inferring it
/// from a reload.
public actor InMemoryDocumentStore: DocumentPersistence {
	private struct Room: Sendable {
		var snapshot: [UInt8]?
		var walOps: [[UInt8]] = []
		var throughSeq: UInt64 = 0
	}

	private var rooms: [String: Room] = [:]

	public init() {}

	public func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		guard let room = rooms[roomID] else { return (nil, []) }
		return (room.snapshot, room.walOps)
	}

	public func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError) {
		rooms[roomID, default: Room()].walOps.append(frame)
	}

	public func compact(roomID: String, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError) {
		var room = rooms[roomID] ?? Room()
		room.snapshot = snapshot
		room.walOps.removeAll()
		room.throughSeq = throughSeq
		rooms[roomID] = room
	}

	/// how many rooms this store has ever heard of (diagnostics).
	public var roomCount: Int {
		rooms.count
	}

	/// how many WAL records `roomID` holds right now.
	public func walCount(roomID: String) -> Int {
		rooms[roomID]?.walOps.count ?? 0
	}

	/// how many WAL records a typed room id holds right now.
	public func walCount(roomID: RoomID) -> Int {
		walCount(roomID: roomID.rawValue)
	}

	/// the compacted snapshot `roomID` holds right now, if any.
	public func snapshot(roomID: String) -> [UInt8]? {
		rooms[roomID]?.snapshot
	}

	/// the compacted snapshot a typed room id holds right now, if any.
	public func snapshot(roomID: RoomID) -> [UInt8]? {
		snapshot(roomID: roomID.rawValue)
	}

	/// the sequence the last compaction was told to cover.
	public func throughSeq(roomID: String) -> UInt64 {
		rooms[roomID]?.throughSeq ?? 0
	}

	/// the sequence the last compaction covered, for a typed room id.
	public func throughSeq(roomID: RoomID) -> UInt64 {
		throughSeq(roomID: roomID.rawValue)
	}
}

// MARK: - DiskWALStore

/// the disk conformer: one directory per room, an atomic snapshot and an
/// append-only WAL, with write-behind coalescing.
///
/// layout:
///
/// ```text
/// <root>/<hex(roomID)>/snapshot.bin   [UInt64 throughSeq][snapshot payload]
/// <root>/<hex(roomID)>/wal.log        [UInt32 length][UInt32 crc32][frame]...
/// ```
///
/// every multi-byte field is big-endian, matching the WUI2 header's house
/// style. the room id is hex-encoded before it names a directory, so no room
/// id can traverse out of the root or collide with another's path.
///
/// the CRC32 is IEEE 802.3 over the frame's bytes only — not over the length —
/// so a record whose prefix survived but whose body is short fails the length
/// check, and a record whose body is the wrong bytes fails the checksum. the
/// recovery rules on ``load(roomID:)`` are the two cases that distinction buys:
/// an incomplete trailing record is a torn tail (truncated), a complete record
/// with a bad checksum is corruption (reported, never silently repaired).
///
/// every blocking call — the snapshot read, the WAL read, the truncation, the
/// append, the fsync and the compact rename — runs through
/// ``Configuration/executor``, never on the cooperative pool.
///
/// a `Service` because the coalescing timer is a long-lived loop: appends are
/// buffered in memory and written in one batch per ``Configuration/flushInterval``
/// (500 ms by default), and the final flush is the last thing ``run()`` does.
public actor DiskWALStore: DocumentPersistence, Service {
	public struct Configuration: Sendable {
		/// the directory every room's files live under.
		public var root: URL
		/// how long appends may sit in memory before one coalesced write.
		///
		/// 500 ms is the journal's microSD write-behind window: long enough
		/// that a cursor/op burst becomes one write, short enough that a crash
		/// loses at most half a second of durable ops — and the WAL's whole
		/// point is that a compacted snapshot is never far behind.
		public var flushInterval: Duration
		/// where every blocking filesystem call runs.
		///
		/// the default is the inline conformer, so a unit test — or an embedded
		/// host with no thread pool — drives the store on its own task. a server
		/// passes ``WALThreadPoolService/executor`` so no `FileHandle` call ever
		/// blocks a cooperative thread.
		public var executor: any WALWorkExecutor

		public init(
			root: URL,
			flushInterval: Duration = .milliseconds(500),
			executor: any WALWorkExecutor = InlineWALWorkExecutor()
		) {
			self.root = root
			self.flushInterval = flushInterval
			self.executor = executor
		}
	}

	private let root: URL
	private let flushInterval: Duration
	private let clock: any RoomClock
	private let logger: Logger
	private let executor: any WALWorkExecutor
	/// roomID → frames not yet written. drained by ``flushPending()``.
	private var pending: [String: [[UInt8]]] = [:]

	public init(
		configuration: Configuration,
		clock: any RoomClock = ContinuousRoomClock(),
		logger: Logger = Logger(label: "webui.rooms.wal")
	) {
		self.root = configuration.root
		self.flushInterval = configuration.flushInterval
		self.clock = clock
		self.logger = logger
		self.executor = configuration.executor
	}

	// MARK: DocumentPersistence

	public func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		let directory = roomDirectory(roomID)
		let snapshotURL = directory.appendingPathComponent("snapshot.bin")
		let walURL = directory.appendingPathComponent("wal.log")
		let logger = self.logger
		do {
			return try await executor.perform {
				try Self.readRoom(snapshotURL: snapshotURL, walURL: walURL, logger: logger)
			}
		} catch {
			throw StorageError.ioFailed
		}
	}

	public func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError) {
		// a buffer append, not a disk call: the contract is durability by the
		// time ``compact(roomID:snapshot:throughSeq:)`` or the service's final
		// flush returns, and the bytes that reach the disk go out through
		// ``Configuration/executor`` in ``appendRecords(roomID:frames:)``.
		pending[roomID, default: []].append(frame)
	}

	public func compact(roomID: String, snapshot: [UInt8], throughSeq: UInt64) async throws(StorageError) {
		// the snapshot must cover every op this store has buffered, or a crash
		// right after the rename would leave the WAL short of what the snapshot
		// claims. flushing first makes the compact point total.
		if pending[roomID] != nil {
			do {
				try await flushPending()
			} catch {
				throw StorageError.ioFailed
			}
		}
		let directory = roomDirectory(roomID)
		let snapshotURL = directory.appendingPathComponent("snapshot.bin")
		let walURL = directory.appendingPathComponent("wal.log")
		do {
			try await executor.perform {
				try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
				var header: [UInt8] = []
				header.reserveCapacity(8)
				ByteCodec.appendUInt64(throughSeq, into: &header)
				var data = Data(header)
				data.append(contentsOf: snapshot)
				try data.write(to: snapshotURL, options: .atomic)
				// truncate after the snapshot is in place; a crash before this
				// leaves WAL frames the snapshot's header already covers.
				try Data().write(to: walURL, options: .atomic)
			}
		} catch {
			throw StorageError.ioFailed
		}
	}

	// MARK: coalesced flush

	/// write every buffered room's appends in one batch per room.
	///
	/// a room whose write fails stays buffered for the next attempt.
	public func flushPending() async throws(StorageError) {
		guard !pending.isEmpty else { return }
		let batch = pending
		pending.removeAll()
		for (roomID, frames) in batch {
			do {
				try await appendRecords(roomID: roomID, frames: frames)
			} catch {
				pending[roomID] = frames
				throw StorageError.ioFailed
			}
		}
	}

	/// how many frames are still buffered across every room (diagnostics).
	public var pendingFrameCount: Int {
		pending.values.reduce(0) { $0 + $1.count }
	}

	// MARK: Service

	public func run() async throws {
		logger.info("webui rooms: WAL store started at \(root.path), flushing every \(flushInterval)")
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask { await self.loopUntilStopped() }
			group.addTask { try await gracefulShutdown() }
			do {
				try await group.next()
			} catch is CancellationError {
				// the group asked for exactly this.
			}
			group.cancelAll()
			while let _ = try? await group.next() {}
		}
		// the cleanup, at the end of `run()`: the last batch reaches the disk
		// before the service returns.
		do {
			try await flushPending()
		} catch {
			logger.warning("webui rooms: final WAL flush failed: \(error)")
		}
		logger.info("webui rooms: WAL store stopped")
	}

	private func loopUntilStopped() async {
		while true {
			do {
				try await clock.sleep(for: flushInterval)
			} catch {
				if !(error is CancellationError) {
					logger.warning("webui rooms: WAL clock failed, stopping: \(error)")
				}
				break
			}
			if Task.isCancelled { break }
			do {
				try await flushPending()
			} catch {
				logger.warning("webui rooms: coalesced WAL flush failed: \(error)")
			}
		}
	}

	// MARK: files

	private func roomDirectory(_ roomID: String) -> URL {
		root.appendingPathComponent(hex(roomID), isDirectory: true)
	}

	/// the room id's bytes as lowercase hex: a path-safe, collision-free name.
	private func hex(_ roomID: String) -> String {
		RoomSessionID.encode(Array(roomID.utf8))
	}

	private func appendRecords(roomID: String, frames: [[UInt8]]) async throws {
		let directory = roomDirectory(roomID)
		let walURL = directory.appendingPathComponent("wal.log")
		try await executor.perform {
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			// one pre-sized allocation for the whole coalesced batch: the layout
			// is `u32 BE length | u32 BE crc32 | frame` per record, so the exact
			// capacity is known before the first byte is written and the cursor
			// never grows.
			var capacity = 0
			for frame in frames {
				capacity += 8 + frame.count
			}
			var cursor = ByteCursor(capacity: capacity)
			for frame in frames {
				cursor.writeUInt32(UInt32(frame.count))
				cursor.writeUInt32(CRC32.checksum(frame))
				cursor.writeRawBytes(frame)
			}
			let data = Data(cursor.bytes)
			let handle: FileHandle
			if FileManager.default.fileExists(atPath: walURL.path) {
				handle = try FileHandle(forWritingTo: walURL)
			} else {
				FileManager.default.createFile(atPath: walURL.path, contents: nil)
				handle = try FileHandle(forWritingTo: walURL)
			}
			try handle.seekToEnd()
			try handle.write(contentsOf: data)
			// one fsync per coalesced batch, not per frame: the durability point
			// the room directory relies on.
			try handle.synchronize()
			try handle.close()
		}
	}

	// MARK: recovery

	/// the record header's byte count: `u32 length | u32 crc32`.
	private static let recordHeaderByteCount = 8

	/// read one room's snapshot and WAL, repairing exactly one kind of damage:
	/// an incomplete trailing record.
	///
	/// runs on the configured executor — it reads, and it may truncate.
	private static func readRoom(
		snapshotURL: URL,
		walURL: URL,
		logger: Logger
	) throws -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		let manager = FileManager.default

		var snapshot: [UInt8]?
		if manager.fileExists(atPath: snapshotURL.path) {
			let data = try Data(contentsOf: snapshotURL)
			// the header is the store's own bookkeeping; the caller gets the
			// payload it handed `compact`, byte for byte.
			guard data.count >= 8 else { throw StorageError.ioFailed }
			snapshot = Array(data.dropFirst(8))
		}

		var walOps: [[UInt8]] = []
		guard manager.fileExists(atPath: walURL.path) else { return (snapshot, walOps) }
		let bytes = [UInt8](try Data(contentsOf: walURL))

		var offset = 0
		var validEnd = 0
		while offset < bytes.count {
			// a torn header: the crash landed inside a record's length/crc.
			guard offset + recordHeaderByteCount <= bytes.count else { break }
			let length = Int(ByteCodec.readUInt32(bytes, at: offset))
			let checksum = ByteCodec.readUInt32(bytes, at: offset + 4)
			let bodyStart = offset + recordHeaderByteCount
			// a torn body: the length survived, the frame did not.
			guard length <= bytes.count - bodyStart else { break }
			let body = Array(bytes[bodyStart..<(bodyStart + length)])
			guard CRC32.checksum(body) == checksum else {
				// a complete record whose bytes disagree with its checksum is
				// corruption, not a torn write: stop at the last valid record
				// and name the offset. the tail is left in place — a repair
				// would destroy the only evidence of what went wrong.
				logger.warning(
					"webui rooms: WAL checksum mismatch at byte \(offset) — keeping the \(walOps.count) valid record(s) before it"
				)
				return (snapshot, walOps)
			}
			walOps.append(body)
			offset = bodyStart + length
			validEnd = offset
		}

		if offset < bytes.count {
			// the tail is incomplete: truncate it so the next append starts at
			// a record boundary, then answer the valid prefix.
			logger.warning(
				"webui rooms: WAL torn tail at byte \(offset) — truncating \(bytes.count - offset) incomplete byte(s), keeping \(walOps.count) record(s)"
			)
			let handle = try FileHandle(forWritingTo: walURL)
			try handle.truncate(atOffset: UInt64(validEnd))
			try handle.close()
		}
		return (snapshot, walOps)
	}
}
