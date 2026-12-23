// the module allocator (D5).
//
// the ABI's one memory door: the host asks the module for `len` bytes
// (`webui_alloc`), writes into the returned linear-memory pointer, and hands
// the pointer back (`webui_free`). the allocation is the module's own — a
// `UnsafeMutableRawPointer.allocate` over the wasm heap — so the host never
// guesses at the module's layout, and a kernel never has to trust a pointer it
// did not mint.
//
// beside the pair sits the *audit table*: a fixed, raw layout the host can read
// out of linear memory after any call. offset 0 is the live count (a u32
// little-endian); entries follow at 4 + i * 8, each a u32 offset and a u32
// length. the table is what makes "the module leaks nothing" a measurement
// rather than a claim: a host reads the count before and after a frame, and a
// kernel test reads the same bytes in-process.
//
// the table is bounded (`tableCapacity` entries). a module that holds more live
// allocations than that still allocates — the Swift-side view is unbounded —
// but the exported table shows the first `tableCapacity`, and ``liveCount``
// reports the true number. 64 covers the long-lived buffers a kernel keeps
// (surfaces, scratch frames, staging buffers); a per-frame transient is freed
// before the next one.

import Synchronization

/// the module's allocator and its host-auditable allocation table.
public enum MemoryAllocator {
	/// one live allocation: its linear-memory offset and its length in bytes.
	public struct Entry: Sendable, Hashable {
		/// the pointer's offset in linear memory, truncated to 32 bits — the
		/// width the table carries. a wasm32 pointer always fits.
		public let offset: UInt32
		/// the allocation's length in bytes.
		public let length: UInt32

		public init(offset: UInt32, length: UInt32) {
			self.offset = offset
			self.length = length
		}
	}

	/// how many live allocations the exported table can describe.
	public static let tableCapacity = 64
	/// the exported table's bytes per entry: offset then length, both u32.
	public static let entryStride = 8
	/// the hard ceiling for one allocation and for the live total: 64 MiB,
	/// matching the host's `ISLAND_MEMORY_CEILING` and the wasm-ld
	/// `--max-memory=67108864` the island artifacts are linked with. a length
	/// that would cross it is refused (`nil`) before linear memory is touched.
	public static let maxBytes = 67_108_864

	private struct State: Sendable {
		var entries: [Entry] = []
		var bytes = 0
		var peak = 0
	}

	private static let state = Mutex(State())

	/// the exported table's storage: a u32 count, then `tableCapacity` entries.
	///
	/// allocated once, over linear memory, so its address is stable for the
	/// module's whole lifetime — the host resolves it once and re-reads it.
	nonisolated(unsafe) private static let table = UnsafeMutableRawPointer.allocate(
		byteCount: tableCapacity * entryStride + 4,
		alignment: 4
	)

	/// allocate `length` bytes over the module's linear memory.
	///
	/// `nil` for a non-positive length, or for a length that would take the
	/// live total past ``maxBytes`` (64 MiB) — the allocation cap refuses
	/// before the module's linear memory grows. the pointer is recorded in the
	/// audit table before it is returned, so a host that reads the table right
	/// after `webui_alloc` returns always sees the allocation.
	public static func allocate(_ length: Int) -> UnsafeMutableRawPointer? {
		guard length > 0, length <= maxBytes else { return nil }
		let reserved = state.withLock { state -> Bool in
			guard state.bytes + length <= maxBytes else { return false }
			state.bytes += length
			return true
		}
		guard reserved else { return nil }
		let pointer = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 8)
		let entry = Entry(
			offset: UInt32(truncatingIfNeeded: Int(bitPattern: pointer)),
			length: UInt32(truncatingIfNeeded: length)
		)
		state.withLock { state in
			state.entries.append(entry)
			state.peak = max(state.peak, state.entries.count)
			writeTable(state.entries)
		}
		return pointer
	}

	/// free a pointer this allocator minted.
	///
	/// a pointer that is not in the table is a no-op, not a trap: a double free
	/// or a foreign pointer must not take the module down, and the table is the
	/// only record of what this allocator owns.
	public static func deallocate(_ pointer: UnsafeMutableRawPointer?) {
		guard let pointer else { return }
		let offset = UInt32(truncatingIfNeeded: Int(bitPattern: pointer))
		let removed: Entry? = state.withLock { state in
			guard let index = state.entries.firstIndex(where: { $0.offset == offset }) else {
				return nil
			}
			let entry = state.entries.remove(at: index)
			state.bytes -= Int(entry.length)
			writeTable(state.entries)
			return entry
		}
		guard removed != nil else { return }
		pointer.deallocate()
	}

	/// the number of live allocations.
	public static var liveCount: Int {
		state.withLock { $0.entries.count }
	}

	/// the largest number of allocations that have been live at once.
	public static var peakCount: Int {
		state.withLock { $0.peak }
	}

	/// the bytes currently held by live allocations.
	public static var allocatedBytes: Int {
		state.withLock { $0.bytes }
	}

	/// a snapshot of the live allocations, oldest first.
	public static func entries() -> [Entry] {
		state.withLock { $0.entries }
	}

	/// the exported table's base address — the value `webui_alloc_table`
	/// returns to the host.
	public static var tablePointer: UnsafeMutableRawPointer {
		table
	}

	/// rewrite the raw table from `entries`: count, then the first
	/// `tableCapacity` entries. called under the lock.
	private static func writeTable(_ entries: [Entry]) {
		let count = min(entries.count, tableCapacity)
		table.storeBytes(of: UInt32(count), toByteOffset: 0, as: UInt32.self)
		for index in 0..<count {
			let entry = entries[index]
			table.storeBytes(of: entry.offset, toByteOffset: 4 + index * entryStride, as: UInt32.self)
			table.storeBytes(of: entry.length, toByteOffset: 8 + index * entryStride, as: UInt32.self)
		}
	}
}
