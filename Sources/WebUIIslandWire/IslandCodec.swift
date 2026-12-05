// MARK: - the island payload cursors
//
// the wire layout `@IslandPayload` reproduces, byte for byte (big-endian, the
// house wire convention the chart spec already ships). every type is written
// at a *fixed* width, never at the platform's width, so a 64-bit host build
// and a 32-bit wasm island agree about the same value:
//
//	Bool      1 byte   0x00 false, 0x01 true — any other byte is a decode error
//	UInt8     1 byte
//	UInt16    2 bytes
//	UInt32    4 bytes
//	UInt64    8 bytes
//	Int32     4 bytes  two's complement
//	Int64     8 bytes  two's complement
//	Int       8 bytes  sign-extended from the platform width
//	UInt      8 bytes  zero-extended from the platform width
//	Double    8 bytes  the ieee-754 bit pattern (nan payloads survive)
//	String    2 bytes  utf-8 byte count, clamped at UInt16.max, then the bytes
//	[T]       2 bytes  element count, clamped at UInt16.max, then the elements
//	T?        1 byte   presence tag: 0x00 absent, 0x01 present, then the payload
//	nested    the nested payload's own bytes, in place (no length prefix)
//
// `Int`/`UInt` are the one platform-width trap: `Int` is 64 bits on the host
// and 32 on wasm32, so the wire width is pinned at 8 and the reader refuses a
// value the decoding platform cannot hold (`Int(exactly:)`) instead of
// truncating it. nothing on the wire depends on the decoding platform's width.
//
// the reader is all-or-nothing: a short buffer, a length that exceeds the
// bytes left, a malformed bool, an invalid utf-8 run, or an enum raw value
// with no case throws, and the caller (the buffer-level `init?(islandDecode:)`)
// turns that into `nil` — the region then keeps its server-rendered fallback.
// trailing bytes are rejected by `finish()`, never ignored.
//
// the writer is a *bounds-checked* cursor too: it is handed a capacity by its
// caller and drops any store that would leave it, so a layout bug can never
// write past the frame it was given. `IslandWriter()` with no destination is
// the measure mode — the same write code runs, the stores are skipped, and
// `count` is the exact byte length the same call writes for real.

// MARK: - the error

/// why a payload could not be decoded.
///
/// typed throws on the cursors (`throws(IslandCodecError)`) keep the embedded
/// build free of `any Error`, which that runtime does not carry.
public struct IslandCodecError: Error, Equatable, Sendable {
	/// which invariant the bytes broke.
	public enum Reason: Equatable, Sendable {
		/// the buffer ended inside a fixed-width read.
		case truncated
		/// a bool or presence tag was neither 0 nor 1.
		case invalidBool
		/// a presence tag was neither 0 nor 1.
		case invalidPresence
		/// a string's bytes were not valid utf-8.
		case invalidUTF8
		/// a string or element count claimed more bytes than are left.
		case lengthExceedsRemaining
		/// a 64-bit value does not fit the decoding platform's `Int`/`UInt`.
		case valueOutOfRange
		/// an enum raw value has no case.
		case invalidEnumCase
		/// a closed range's bounds were inverted or non-finite, so the value
		/// cannot be constructed (`lower ... upper` would trap).
		case invalidRange
		/// the value decoded, but bytes were left over.
		case trailingBytes
	}

	/// the invariant that broke.
	public let reason: Reason
	/// the byte offset the failure is anchored at.
	public let offset: Int

	public init(reason: Reason, offset: Int) {
		self.reason = reason
		self.offset = offset
	}
}

// MARK: - the reader

/// a bounds-checked, big-endian cursor over a payload's bytes.
///
/// every read either advances by exactly its width or throws; there is no
/// partially-consumed state, because a throw aborts the whole payload decode.
///
/// the stored view is marked `nonisolated(unsafe)` rather than the whole type
/// being `@unchecked Sendable`: a cursor is a *view*, so the `Sendable` claim
/// is about the value (an address, a length, an offset), never about the memory
/// outliving the buffer's owner. that one address is the only unchecked part.
public struct IslandReader: Sendable {
	nonisolated(unsafe) private let buffer: UnsafeRawBufferPointer
	/// the next byte to read.
	public private(set) var offset: Int

	public init(_ buffer: UnsafeRawBufferPointer) {
		self.buffer = buffer
		self.offset = 0
	}

	/// the bytes the payload occupies in total.
	public var byteCount: Int { buffer.count }
	/// the bytes not read yet.
	public var remaining: Int { buffer.count - offset }
	/// whether every byte has been read.
	public var isAtEnd: Bool { offset == buffer.count }

	/// exact consumption: true only when no byte is left over.
	///
	/// the buffer-level `init?(islandDecode:)` calls this after the value
	/// decodes, so a frame carrying more bytes than its type describes is
	/// rejected rather than silently truncated.
	public func finish() -> Bool { offset == buffer.count }

	/// claim `width` bytes, returning the offset they start at.
	private mutating func claim(_ width: Int) throws(IslandCodecError) -> Int {
		guard width >= 0, remaining >= width else {
			throw IslandCodecError(reason: .truncated, offset: offset)
		}
		let start = offset
		offset += width
		return start
	}

	public mutating func readUInt8() throws(IslandCodecError) -> UInt8 {
		let start = try claim(1)
		return buffer[start]
	}

	public mutating func readUInt16() throws(IslandCodecError) -> UInt16 {
		let start = try claim(2)
		return UInt16(bigEndian: buffer.loadUnaligned(fromByteOffset: start, as: UInt16.self))
	}

	public mutating func readUInt32() throws(IslandCodecError) -> UInt32 {
		let start = try claim(4)
		return UInt32(bigEndian: buffer.loadUnaligned(fromByteOffset: start, as: UInt32.self))
	}

	public mutating func readUInt64() throws(IslandCodecError) -> UInt64 {
		let start = try claim(8)
		return UInt64(bigEndian: buffer.loadUnaligned(fromByteOffset: start, as: UInt64.self))
	}

	public mutating func readInt32() throws(IslandCodecError) -> Int32 {
		Int32(bitPattern: try readUInt32())
	}

	public mutating func readInt64() throws(IslandCodecError) -> Int64 {
		Int64(bitPattern: try readUInt64())
	}

	/// an 8-byte signed value, narrowed to this platform's `Int`.
	public mutating func readInt() throws(IslandCodecError) -> Int {
		let start = offset
		let raw = try readUInt64()
		guard let value = Int(exactly: Int64(bitPattern: raw)) else {
			throw IslandCodecError(reason: .valueOutOfRange, offset: start)
		}
		return value
	}

	/// an 8-byte unsigned value, narrowed to this platform's `UInt`.
	public mutating func readUInt() throws(IslandCodecError) -> UInt {
		let start = offset
		let raw = try readUInt64()
		guard let value = UInt(exactly: raw) else {
			throw IslandCodecError(reason: .valueOutOfRange, offset: start)
		}
		return value
	}

	public mutating func readDouble() throws(IslandCodecError) -> Double {
		Double(bitPattern: try readUInt64())
	}

	public mutating func readBool() throws(IslandCodecError) -> Bool {
		let start = offset
		switch try readUInt8() {
		case 0: return false
		case 1: return true
		default: throw IslandCodecError(reason: .invalidBool, offset: start)
		}
	}

	/// the presence tag that prefixes an `Optional` payload.
	public mutating func readPresence() throws(IslandCodecError) -> Bool {
		let start = offset
		switch try readUInt8() {
		case 0: return false
		case 1: return true
		default: throw IslandCodecError(reason: .invalidPresence, offset: start)
		}
	}

	/// a u16 byte count followed by that many utf-8 bytes, decoded strictly.
	public mutating func readString() throws(IslandCodecError) -> String {
		let byteCount = Int(try readUInt16())
		guard byteCount <= remaining else {
			throw IslandCodecError(reason: .lengthExceedsRemaining, offset: offset)
		}
		let start = try claim(byteCount)
		guard let text = IslandUTF8.decode(
			UnsafeRawBufferPointer(rebasing: buffer[start ..< start + byteCount])
		) else {
			throw IslandCodecError(reason: .invalidUTF8, offset: start)
		}
		return text
	}

	/// a u16 element count, checked against the bytes left.
	///
	/// every element occupies at least one byte, so a count above `remaining`
	/// can never be honoured — refuse it up front instead of looping into a
	/// guaranteed truncation on the first element.
	public mutating func readElementCount() throws(IslandCodecError) -> Int {
		let count = Int(try readUInt16())
		guard count <= remaining else {
			throw IslandCodecError(reason: .lengthExceedsRemaining, offset: offset)
		}
		return count
	}
}

// MARK: - the writer

/// a bounds-checked, big-endian cursor that writes into caller-owned memory —
/// or, with no destination, measures without writing.
///
/// the caller allocates exactly the `count` the value reported and hands that
/// count back as `capacity`; a store that would exceed it is dropped and
/// `count` still advances, so the writer can never write outside the frame it
/// was given and `count` always describes the full layout.
public struct IslandWriter: Sendable {
	nonisolated(unsafe) private let destination: UnsafeMutableRawPointer?
	private let capacity: Int
	/// the bytes the layout occupies so far.
	public private(set) var count: Int

	/// `destination == nil` measures: the layout runs, the stores are skipped.
	public init(destination: UnsafeMutableRawPointer? = nil, capacity: Int = 0) {
		self.destination = destination
		self.capacity = capacity
		self.count = 0
	}

	/// whether this writer measures instead of writing.
	public var isMeasuring: Bool { destination == nil }

	private mutating func put(_ value: UInt8) {
		if let destination, count >= 0, count + 1 <= capacity {
			destination.storeBytes(of: value, toByteOffset: count, as: UInt8.self)
		}
		count += 1
	}

	public mutating func writeUInt8(_ value: UInt8) {
		put(value)
	}

	public mutating func writeUInt16(_ value: UInt16) {
		put(UInt8(truncatingIfNeeded: value >> 8))
		put(UInt8(truncatingIfNeeded: value))
	}

	public mutating func writeUInt32(_ value: UInt32) {
		put(UInt8(truncatingIfNeeded: value >> 24))
		put(UInt8(truncatingIfNeeded: value >> 16))
		put(UInt8(truncatingIfNeeded: value >> 8))
		put(UInt8(truncatingIfNeeded: value))
	}

	public mutating func writeUInt64(_ value: UInt64) {
		put(UInt8(truncatingIfNeeded: value >> 56))
		put(UInt8(truncatingIfNeeded: value >> 48))
		put(UInt8(truncatingIfNeeded: value >> 40))
		put(UInt8(truncatingIfNeeded: value >> 32))
		put(UInt8(truncatingIfNeeded: value >> 24))
		put(UInt8(truncatingIfNeeded: value >> 16))
		put(UInt8(truncatingIfNeeded: value >> 8))
		put(UInt8(truncatingIfNeeded: value))
	}

	public mutating func writeInt32(_ value: Int32) {
		writeUInt32(UInt32(bitPattern: value))
	}

	public mutating func writeInt64(_ value: Int64) {
		writeUInt64(UInt64(bitPattern: value))
	}

	/// an `Int` at the pinned 8-byte width, sign-extended from this platform's.
	public mutating func writeInt(_ value: Int) {
		writeUInt64(UInt64(bitPattern: Int64(value)))
	}

	/// a `UInt` at the pinned 8-byte width, zero-extended from this platform's.
	public mutating func writeUInt(_ value: UInt) {
		writeUInt64(UInt64(value))
	}

	public mutating func writeDouble(_ value: Double) {
		writeUInt64(value.bitPattern)
	}

	public mutating func writeBool(_ value: Bool) {
		writeUInt8(value ? 1 : 0)
	}

	/// the presence tag that prefixes an `Optional` payload.
	public mutating func writePresence(_ present: Bool) {
		writeUInt8(present ? 1 : 0)
	}

	/// a u16 byte count followed by the utf-8 bytes, clamped at `UInt16.max`.
	public mutating func writeString(_ value: String) {
		let clamped = min(value.utf8.count, Int(UInt16.max))
		writeUInt16(UInt16(clamped))
		var written = 0
		for byte in value.utf8 {
			if written == clamped { break }
			writeUInt8(byte)
			written += 1
		}
	}

	/// a u16 element count, clamped at `UInt16.max`.
	public mutating func writeElementCount(_ value: Int) {
		writeUInt16(UInt16(min(max(value, 0), Int(UInt16.max))))
	}
}

// MARK: - the cursor-level payload protocols

/// a payload that writes itself into a cursor.
///
/// this is the seam a nested `@IslandPayload` field composes through: the
/// enclosing payload hands every field the same cursor, so a nested struct's
/// bytes land in place with no length prefix and no intermediate allocation.
public protocol IslandPayloadWritable: Sendable {
	func islandEncode(into writer: inout IslandWriter)
}

/// a payload that reads itself from a cursor.
public protocol IslandPayloadReadable: Sendable {
	init(islandDecoding reader: inout IslandReader) throws(IslandCodecError)
}

extension IslandPayloadWritable {
	/// the exact byte length this value writes.
	public func islandEncodedByteCount() -> Int {
		var measure = IslandWriter()
		islandEncode(into: &measure)
		return measure.count
	}

	/// write into caller memory holding `capacity` bytes; returns the bytes
	/// written, which is always the value's full layout.
	@discardableResult
	public func islandEncode(into destination: UnsafeMutableRawPointer, capacity: Int) -> Int {
		var writer = IslandWriter(destination: destination, capacity: capacity)
		islandEncode(into: &writer)
		return writer.count
	}
}

extension IslandPayloadReadable {
	/// decode one value from `buffer`, consuming every byte.
	///
	/// the one place the all-or-nothing rule lives: a value that decodes with
	/// bytes left over is not the value that was encoded.
	public static func islandDecoded(from buffer: UnsafeRawBufferPointer) -> Self? {
		var reader = IslandReader(buffer)
		guard let value = try? Self(islandDecoding: &reader) else { return nil }
		guard reader.finish() else { return nil }
		return value
	}
}

// MARK: - cursor-backed buffer doors
//
// a payload declared over the cursor pair (`IslandPayloadWritable` +
// `IslandPayloadReadable`) already has the whole layout: the buffer doors are
// the same code with the cursor constructed for them. these two constrained
// defaults let a conformer declare all four protocols and write the layout
// once — the measure pass is the write pass with no destination, which is the
// writer's own contract, so the reported count and the written bytes cannot
// disagree.

extension IslandPayloadEncodable where Self: IslandPayloadWritable {
	/// the cursor's measure pass is the count door.
	public func islandEncode(count: inout Int) {
		var measure = IslandWriter()
		islandEncode(into: &measure)
		count = measure.count
	}

	/// measure, allocate nothing, and write the layout the count described.
	@discardableResult
	public func islandEncode(
		_: UnsafeMutableRawPointer.Type,
		destination: UnsafeMutableRawPointer
	) -> UnsafeMutableRawPointer {
		var count = 0
		islandEncode(count: &count)
		var writer = IslandWriter(destination: destination, capacity: count)
		islandEncode(into: &writer)
		return destination.advanced(by: writer.count)
	}
}

extension IslandPayloadDecodable where Self: IslandPayloadReadable {
	/// one cursor over the buffer, exact consumption.
	public init?(islandDecode buffer: UnsafeRawBufferPointer) {
		var reader = IslandReader(buffer)
		guard let value = try? Self(islandDecoding: &reader) else { return nil }
		guard reader.finish() else { return nil }
		self = value
	}
}
