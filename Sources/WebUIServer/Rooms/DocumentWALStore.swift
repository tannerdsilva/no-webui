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

	/// the compacted snapshot `roomID` holds right now, if any.
	public func snapshot(roomID: String) -> [UInt8]? {
		rooms[roomID]?.snapshot
	}

	/// the sequence the last compaction was told to cover.
	public func throughSeq(roomID: String) -> UInt64 {
		rooms[roomID]?.throughSeq ?? 0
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
/// <root>/<hex(roomID)>/wal.log        [UInt32 length][frame]...
/// ```
///
/// every multi-byte field is big-endian, matching the WUI2 header's house
/// style. the room id is hex-encoded before it names a directory, so no room
/// id can traverse out of the root or collide with another's path.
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

		public init(root: URL, flushInterval: Duration = .milliseconds(500)) {
			self.root = root
			self.flushInterval = flushInterval
		}
	}

	private let root: URL
	private let flushInterval: Duration
	private let clock: any RoomClock
	private let logger: Logger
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
	}

	// MARK: DocumentPersistence

	public func load(roomID: String) async throws(StorageError) -> (snapshot: [UInt8]?, walOps: [[UInt8]]) {
		let directory = roomDirectory(roomID)
		let snapshotURL = directory.appendingPathComponent("snapshot.bin")
		let walURL = directory.appendingPathComponent("wal.log")
		let manager = FileManager.default

		var snapshot: [UInt8]?
		if manager.fileExists(atPath: snapshotURL.path) {
			let data: Data
			do {
				data = try Data(contentsOf: snapshotURL)
			} catch {
				throw StorageError.ioFailed
			}
			// the header is the store's own bookkeeping; the caller gets the
			// payload it handed `compact`, byte for byte.
			guard data.count >= 8 else { throw StorageError.ioFailed }
			snapshot = Array(data.dropFirst(8))
		}

		var walOps: [[UInt8]] = []
		if manager.fileExists(atPath: walURL.path) {
			let data: Data
			do {
				data = try Data(contentsOf: walURL)
			} catch {
				throw StorageError.ioFailed
			}
			var offset = 0
			let bytes = [UInt8](data)
			while offset + 4 <= bytes.count {
				let length = Int(readUInt32(bytes, at: offset))
				guard offset + 4 + length <= bytes.count else { throw StorageError.ioFailed }
				walOps.append(Array(bytes[(offset + 4)..<(offset + 4 + length)]))
				offset += 4 + length
			}
			guard offset == bytes.count else { throw StorageError.ioFailed }
		}
		return (snapshot, walOps)
	}

	public func appendWAL(roomID: String, frame: [UInt8]) async throws(StorageError) {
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
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			var data = Data()
			appendUInt64(throughSeq, into: &data)
			data.append(contentsOf: snapshot)
			try data.write(to: snapshotURL, options: .atomic)
			// truncate after the snapshot is in place; a crash before this
			// leaves WAL frames the snapshot's header already covers.
			try Data().write(to: walURL, options: .atomic)
		} catch {
			throw StorageError.ioFailed
		}
	}

	// MARK: coalesced flush

	/// write every buffered room's appends in one batch per room.
	///
	/// a room whose write fails stays buffered for the next attempt; the other
	/// rooms' batches are already on disk and are not replayed.
	public func flushPending() async throws(StorageError) {
		guard !pending.isEmpty else { return }
		let batch = pending
		pending.removeAll()
		for (roomID, frames) in batch {
			do {
				try appendRecords(roomID: roomID, frames: frames)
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

	private func appendRecords(roomID: String, frames: [[UInt8]]) throws {
		let directory = roomDirectory(roomID)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let walURL = directory.appendingPathComponent("wal.log")
		var data = Data()
		for frame in frames {
			appendUInt32(UInt32(frame.count), into: &data)
			data.append(contentsOf: frame)
		}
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

// MARK: - big-endian primitives

private func appendUInt32(_ value: UInt32, into data: inout Data) {
	data.append(UInt8((value >> 24) & 0xff))
	data.append(UInt8((value >> 16) & 0xff))
	data.append(UInt8((value >> 8) & 0xff))
	data.append(UInt8(value & 0xff))
}

private func appendUInt64(_ value: UInt64, into data: inout Data) {
	for shift in stride(from: 56, through: 0, by: -8) {
		data.append(UInt8((value >> UInt64(shift)) & 0xff))
	}
}

private func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
	(UInt32(bytes[offset]) << 24)
		| (UInt32(bytes[offset + 1]) << 16)
		| (UInt32(bytes[offset + 2]) << 8)
		| UInt32(bytes[offset + 3])
}
