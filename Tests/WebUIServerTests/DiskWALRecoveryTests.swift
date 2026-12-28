import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUIServer
import WebUIWire

#if canImport(Darwin)
import Darwin
#endif

/// the current thread's identity as a `UInt`.
/// darwin's `pthread_self()` is a pointer, glibc's is already an integer.
private func currentThreadIdentity() -> UInt {
	#if canImport(Darwin)
	return UInt(bitPattern: UnsafeRawPointer(pthread_self()))
	#else
	return UInt(pthread_self())
	#endif
}

// MARK: - the WAL's two failure modes
//
// the store writes `u32 length | u32 crc32 | bytes` records. a crash can leave
// two kinds of damage, and the recovery rules treat them differently on
// purpose:
//
//   * a torn tail — the trailing record is short (its header, or its body).
//     the bytes were never a record, so they are truncated and the valid prefix
//     loads. this is the crash a power cut produces.
//   * a bad checksum — the record is complete but its bytes disagree with the
//     CRC. that is corruption, not an interrupted write, so the file is NOT
//     repaired: the load stops at the last valid record, reports the offset,
//     and leaves the damage in place.
//
// the executor tests pin the other half of the contract: a blocking write runs
// on a pool thread, never on the cooperative executor, and the pool's lifetime
// is the service's `run()`.

@Suite("disk WAL recovery")
struct DiskWALRecoveryTests {
	// MARK: harness

	private func makeRoot() -> URL {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("wal-\(UUID().uuidString)", isDirectory: true)
	}

	private func makeStore(root: URL, executor: any WALWorkExecutor = InlineWALWorkExecutor()) -> DiskWALStore {
		DiskWALStore(
			configuration: .init(root: root, flushInterval: .milliseconds(10), executor: executor),
			logger: Logger(label: "test.wal") { _ in SwiftLogNoOpLogHandler() }
		)
	}

	private func walURL(root: URL, roomID: String) -> URL {
		root
			.appendingPathComponent(RoomSessionID.encode(Array(roomID.utf8)), isDirectory: true)
			.appendingPathComponent("wal.log")
	}

	private func frame(_ seed: UInt8, bytes: Int = 24) -> [UInt8] {
		var out = [UInt8](repeating: seed, count: bytes)
		out[0] = seed
		return out
	}

	/// the record a store would write for `frame`, byte for byte: its length
	/// prefix, its checksum and its body.
	private func record(_ frame: [UInt8]) -> [UInt8] {
		var out: [UInt8] = []
		ByteCodec.appendUInt32(UInt32(frame.count), into: &out)
		ByteCodec.appendUInt32(CRC32.checksum(frame), into: &out)
		out.append(contentsOf: frame)
		return out
	}

	private func append(_ bytes: [UInt8], to url: URL) throws {
		let handle = try FileHandle(forWritingTo: url)
		try handle.seekToEnd()
		try handle.write(contentsOf: Data(bytes))
		try handle.close()
	}

	// MARK: the checksum

	@Test("IEEE 802.3 CRC-32 matches the published vectors")
	func crc32KnownVectors() {
		#expect(CRC32.checksum(Array("123456789".utf8)) == 0xCBF4_3926)
		#expect(CRC32.checksum([UInt8]()) == 0)
		#expect(CRC32.checksum(Array("abc".utf8)) == 0x3524_41C2)
		#expect(CRC32.checksum(Array("The quick brown fox jumps over the lazy dog".utf8)) == 0x414F_A339)
		// one flipped bit is a different checksum: the property the WAL relies on.
		var bytes = Array("123456789".utf8)
		bytes[0] ^= 0x01
		#expect(CRC32.checksum(bytes) != 0xCBF4_3926)
	}

	// MARK: the clean path

	@Test("a clean store round-trips the snapshot and the ops through the inline executor")
	func cleanRoundTrip() async throws {
		let root = makeRoot()
		defer { try? FileManager.default.removeItem(at: root) }
		let store = makeStore(root: root)

		let first = frame(1)
		let second = frame(2, bytes: 40)
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.appendWAL(roomID: "r1", frame: second)
		try await store.flushPending()

		let loaded = try await store.load(roomID: "r1")
		#expect(loaded.snapshot == nil)
		#expect(loaded.walOps == [first, second])

		// the compact point: snapshot + an empty WAL, and the snapshot loads
		// back byte for byte.
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.compact(roomID: "r1", snapshot: [9, 8, 7], throughSeq: 3)
		let compacted = try await store.load(roomID: "r1")
		#expect(compacted.snapshot == [9, 8, 7])
		#expect(compacted.walOps.isEmpty)
	}

	// MARK: the torn tail

	@Test("a torn trailing record is truncated and the valid prefix loads")
	func tornTailIsTruncated() async throws {
		let root = makeRoot()
		defer { try? FileManager.default.removeItem(at: root) }
		let store = makeStore(root: root)

		let first = frame(1)
		let second = frame(2)
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.appendWAL(roomID: "r1", frame: second)
		try await store.flushPending()

		let url = walURL(root: root, roomID: "r1")
		let cleanSize = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
		#expect(cleanSize == record(first).count + record(second).count)

		// a crash inside the third record's header: four bytes, no length, no
		// checksum, no body.
		try append([0x00, 0x00, 0x00, 0x20], to: url)

		let loaded = try await store.load(roomID: "r1")
		#expect(loaded.walOps == [first, second], "the valid prefix is what a torn tail leaves")

		// the tail is gone from the file, not just from the answer: the next
		// append starts at a record boundary.
		let repairedSize = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
		#expect(repairedSize == cleanSize)

		try await store.appendWAL(roomID: "r1", frame: frame(3))
		try await store.flushPending()
		let after = try await store.load(roomID: "r1")
		#expect(after.walOps == [first, second, frame(3)])
	}

	@Test("a torn body (a complete header, a short frame) is a torn tail too")
	func tornBodyIsTruncated() async throws {
		let root = makeRoot()
		defer { try? FileManager.default.removeItem(at: root) }
		let store = makeStore(root: root)

		let first = frame(1)
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.flushPending()

		// a header that claims 64 bytes, followed by 8: the write was cut in
		// half, so the length survived and the frame did not.
		var torn: [UInt8] = []
		ByteCodec.appendUInt32(64, into: &torn)
		ByteCodec.appendUInt32(0xDEAD_BEEF, into: &torn)
		torn.append(contentsOf: [UInt8](repeating: 3, count: 8))
		try append(torn, to: walURL(root: root, roomID: "r1"))

		let loaded = try await store.load(roomID: "r1")
		#expect(loaded.walOps == [first])
	}

	// MARK: corruption

	@Test("a bad checksum stops at the last valid record and leaves the damage in place")
	func badChecksumIsReportedNotRepaired() async throws {
		let root = makeRoot()
		defer { try? FileManager.default.removeItem(at: root) }
		let store = makeStore(root: root)

		let first = frame(1)
		let second = frame(2)
		let third = frame(3)
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.appendWAL(roomID: "r1", frame: second)
		try await store.appendWAL(roomID: "r1", frame: third)
		try await store.flushPending()

		let url = walURL(root: root, roomID: "r1")
		var bytes = [UInt8](try Data(contentsOf: url))
		let originalSize = bytes.count
		// flip a byte inside the SECOND record's body (not its header), so the
		// record is complete and its length still parses.
		let secondBodyStart = record(first).count + 8
		bytes[secondBodyStart] ^= 0xFF
		try Data(bytes).write(to: url)

		let loaded = try await store.load(roomID: "r1")
		#expect(loaded.walOps == [first], "the load stops at the last valid record")

		// corruption is evidence, not a torn write: the bytes are still there.
		let sizeAfter = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
		#expect(sizeAfter == originalSize)
	}

	// MARK: the executor

	@Test("the NIO executor runs a write off the caller's thread, and the service stops the pool")
	func nioExecutorRunsOffThreadAndStops() async throws {
		let root = makeRoot()
		defer { try? FileManager.default.removeItem(at: root) }
		let service = WALThreadPoolService(numberOfThreads: 1)
		let group = ServiceGroup(services: [service], logger: hostedTestLogger)
		let running = Task { try await group.run() }

		let caller = currentThreadIdentity()
		// the group starts the service asynchronously, so the first dispatch can
		// race the pool's `start()`: retry inside one bounded wait.
		let offThread = try await hostRun(bounded: .seconds(10), "the WAL pool to accept a job") {
			for _ in 0..<400 {
				if let same = try? await service.executor.perform({
					currentThreadIdentity() == caller
				}) {
					return same
				}
				try await Task.sleep(for: .milliseconds(10))
			}
			throw WALRecoveryTestError.poolNeverStarted
		}
		#expect(offThread == false, "the work ran on a pool thread, not the caller's cooperative thread")

		// the store's blocking path through the same executor still round-trips.
		let store = makeStore(root: root, executor: service.executor)
		let first = frame(1)
		try await store.appendWAL(roomID: "r1", frame: first)
		try await store.flushPending()
		#expect(try await store.load(roomID: "r1").walOps == [first])

		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the WAL pool group to finish shutting down") {
			try await running.value
		}
		// the pool died with `run()`: there is no other stop door.
		await #expect(throws: (any Error).self) {
			try await service.executor.perform { 1 }
		}
	}
}

private enum WALRecoveryTestError: Error {
	case poolNeverStarted
}
