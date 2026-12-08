// MARK: - the general-purpose byte cursors
//
// one writer and one reader over `[UInt8]`, with the byte order chosen at
// construction. this is the tree's *general* buffer pair; the typed island
// payload keeps its own fixed-layout cursors (`IslandReader`/`IslandWriter` in
// `IslandCodec.swift`), which write into caller memory with no allocation and
// pin every width. those stay untouched — they are the zero-copy payload
// doors. this pair is for everything else: a host-event payload, a worker
// reply header, a test fixture, where a growing `[UInt8]` and a throwing read
// are the whole requirement.
//
// both orders are first class, because both already sit on the wire: the typed
// island payload ships big-endian (the house wire convention the chart spec
// established), and a wasm linear-memory reader (`u32 length` ahead of raw
// payload bytes) is little-endian. the default is big, so a caller that does
// not name an order gets the convention the rest of the wire uses.
//
// the reader is all-or-nothing in the same sense `IslandReader` is: a short
// buffer, a length that claims more than is left, a presence tag outside 0/1
// and an invalid utf-8 run all throw with the offset anchored at the failure,
// and `finish()` rejects a frame with bytes left over. every read is
// `throws(ByteCodecError)` — typed throws, so the embedded build never carries
// `any Error`.

// MARK: - the byte order

/// the order a cursor reads and writes its scalars in.
public enum ByteOrder: Sendable {
	/// most significant byte first — the house wire convention.
	case big
	/// least significant byte first — the wasm linear-memory convention.
	case little
}

// MARK: - the error

/// why a byte read failed.
///
/// the reasons are the reader's whole vocabulary: everything else the cursors
/// do is total. ``offset`` is the byte the failure is anchored at, which is the
/// start of the read that could not be honoured (never the end of it), so a
/// diagnostic names the field a caller has to look at.
public struct ByteCodecError: Error, Equatable, Sendable {
	/// which invariant the bytes broke.
	public enum Reason: Equatable, Sendable {
		/// the buffer ended inside a fixed-width read.
		case truncated
		/// a bool or a presence tag was neither 0 nor 1.
		case invalidBool
		/// a string's bytes were not valid utf-8.
		case invalidUTF8
		/// a length prefix claimed more bytes than are left.
		case lengthExceedsRemaining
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

// MARK: - the writer

/// a growing big- or little-endian byte sink.
///
/// there is no capacity and no destination: the writer owns its `[UInt8]` and
/// grows it, which is the shape a payload assembled field by field wants. a
/// caller that needs the exact length writes the layout, reads ``bytes``, and
/// hands those bytes to the frame it is building.
public struct ByteWriter: Sendable {
	/// the bytes written so far, in write order.
	public private(set) var bytes: [UInt8]
	/// the order every multi-byte scalar is written in.
	public let order: ByteOrder

	public init(order: ByteOrder = .big) {
		self.order = order
		self.bytes = []
	}

	public mutating func writeUInt8(_ value: UInt8) {
		bytes.append(value)
	}

	public mutating func writeUInt16(_ value: UInt16) {
		switch order {
		case .big:
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
			bytes.append(UInt8(truncatingIfNeeded: value))
		case .little:
			bytes.append(UInt8(truncatingIfNeeded: value))
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
		}
	}

	public mutating func writeUInt32(_ value: UInt32) {
		switch order {
		case .big:
			bytes.append(UInt8(truncatingIfNeeded: value >> 24))
			bytes.append(UInt8(truncatingIfNeeded: value >> 16))
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
			bytes.append(UInt8(truncatingIfNeeded: value))
		case .little:
			bytes.append(UInt8(truncatingIfNeeded: value))
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
			bytes.append(UInt8(truncatingIfNeeded: value >> 16))
			bytes.append(UInt8(truncatingIfNeeded: value >> 24))
		}
	}

	public mutating func writeUInt64(_ value: UInt64) {
		switch order {
		case .big:
			bytes.append(UInt8(truncatingIfNeeded: value >> 56))
			bytes.append(UInt8(truncatingIfNeeded: value >> 48))
			bytes.append(UInt8(truncatingIfNeeded: value >> 40))
			bytes.append(UInt8(truncatingIfNeeded: value >> 32))
			bytes.append(UInt8(truncatingIfNeeded: value >> 24))
			bytes.append(UInt8(truncatingIfNeeded: value >> 16))
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
			bytes.append(UInt8(truncatingIfNeeded: value))
		case .little:
			bytes.append(UInt8(truncatingIfNeeded: value))
			bytes.append(UInt8(truncatingIfNeeded: value >> 8))
			bytes.append(UInt8(truncatingIfNeeded: value >> 16))
			bytes.append(UInt8(truncatingIfNeeded: value >> 24))
			bytes.append(UInt8(truncatingIfNeeded: value >> 32))
			bytes.append(UInt8(truncatingIfNeeded: value >> 40))
			bytes.append(UInt8(truncatingIfNeeded: value >> 48))
			bytes.append(UInt8(truncatingIfNeeded: value >> 56))
		}
	}

	public mutating func writeInt32(_ value: Int32) {
		writeUInt32(UInt32(bitPattern: value))
	}

	public mutating func writeInt64(_ value: Int64) {
		writeUInt64(UInt64(bitPattern: value))
	}

	/// a 32-bit ieee-754 float, through its bit pattern.
	public mutating func writeFloat32(_ value: Float) {
		writeUInt32(value.bitPattern)
	}

	/// a 64-bit ieee-754 double, through its bit pattern (nan payloads survive).
	public mutating func writeDouble(_ value: Double) {
		writeUInt64(value.bitPattern)
	}

	public mutating func writeBool(_ value: Bool) {
		writeUInt8(value ? 1 : 0)
	}

	/// a u32 byte count followed by the bytes.
	public mutating func writeBytes(_ value: [UInt8]) {
		let declared = UInt32(clamping: value.count)
		writeUInt32(declared)
		var written: UInt32 = 0
		for byte in value {
			if written == declared { break }
			bytes.append(byte)
			written += 1
		}
	}

	/// the bytes verbatim, with no length prefix.
	public mutating func writeRawBytes(_ value: [UInt8]) {
		bytes.append(contentsOf: value)
	}

	/// a u32 utf-8 byte count followed by the utf-8 bytes.
	public mutating func writeString(_ value: String) {
		let declared = UInt32(clamping: value.utf8.count)
		writeUInt32(declared)
		var written: UInt32 = 0
		for byte in value.utf8 {
			if written == declared { break }
			bytes.append(byte)
			written += 1
		}
	}

	/// a u8 presence tag (0 absent, 1 present) followed by the string when
	/// present.
	public mutating func writeOptionalString(_ value: String?) {
		guard let value else {
			writeUInt8(0)
			return
		}
		writeUInt8(1)
		writeString(value)
	}
}

// MARK: - the reader

/// a bounds-checked big- or little-endian cursor over a byte array.
///
/// every read either advances by exactly its width or throws; there is no
/// partially-consumed state, because a throw aborts the whole payload decode.
/// the array is copied in, not borrowed: this is the general-purpose pair, and
/// a value that owns its bytes is what a test fixture and a decoded event both
/// want.
public struct ByteReader: Sendable {
	private let bytes: [UInt8]
	/// the order every multi-byte scalar is read in.
	public let order: ByteOrder
	/// the next byte to read.
	public private(set) var offset: Int

	public init(_ bytes: [UInt8], order: ByteOrder = .big) {
		self.bytes = bytes
		self.order = order
		self.offset = 0
	}

	/// the bytes the payload occupies in total.
	public var byteCount: Int { bytes.count }
	/// the bytes not read yet.
	public var remaining: Int { bytes.count - offset }
	/// whether every byte has been read.
	public var isAtEnd: Bool { offset == bytes.count }

	/// exact consumption: true only when no byte is left over.
	public func finish() -> Bool { offset == bytes.count }

	/// claim `width` bytes, returning the offset they start at.
	private mutating func claim(_ width: Int) throws(ByteCodecError) -> Int {
		guard width >= 0, remaining >= width else {
			throw ByteCodecError(reason: .truncated, offset: offset)
		}
		let start = offset
		offset += width
		return start
	}

	public mutating func readUInt8() throws(ByteCodecError) -> UInt8 {
		let start = try claim(1)
		return bytes[start]
	}

	public mutating func readUInt16() throws(ByteCodecError) -> UInt16 {
		let start = try claim(2)
		let first = UInt16(bytes[start])
		let second = UInt16(bytes[start + 1])
		switch order {
		case .big: return first << 8 | second
		case .little: return second << 8 | first
		}
	}

	public mutating func readUInt32() throws(ByteCodecError) -> UInt32 {
		let start = try claim(4)
		let a = UInt32(bytes[start])
		let b = UInt32(bytes[start + 1])
		let c = UInt32(bytes[start + 2])
		let d = UInt32(bytes[start + 3])
		switch order {
		case .big: return a << 24 | b << 16 | c << 8 | d
		case .little: return d << 24 | c << 16 | b << 8 | a
		}
	}

	public mutating func readUInt64() throws(ByteCodecError) -> UInt64 {
		let start = try claim(8)
		let b0 = UInt64(bytes[start])
		let b1 = UInt64(bytes[start + 1])
		let b2 = UInt64(bytes[start + 2])
		let b3 = UInt64(bytes[start + 3])
		let b4 = UInt64(bytes[start + 4])
		let b5 = UInt64(bytes[start + 5])
		let b6 = UInt64(bytes[start + 6])
		let b7 = UInt64(bytes[start + 7])
		switch order {
		case .big:
			return b0 << 56 | b1 << 48 | b2 << 40 | b3 << 32
				| b4 << 24 | b5 << 16 | b6 << 8 | b7
		case .little:
			return b7 << 56 | b6 << 48 | b5 << 40 | b4 << 32
				| b3 << 24 | b2 << 16 | b1 << 8 | b0
		}
	}

	public mutating func readInt32() throws(ByteCodecError) -> Int32 {
		Int32(bitPattern: try readUInt32())
	}

	public mutating func readInt64() throws(ByteCodecError) -> Int64 {
		Int64(bitPattern: try readUInt64())
	}

	/// a 32-bit ieee-754 float, rebuilt from its bit pattern.
	public mutating func readFloat32() throws(ByteCodecError) -> Float {
		Float(bitPattern: try readUInt32())
	}

	/// a 64-bit ieee-754 double, rebuilt from its bit pattern.
	public mutating func readDouble() throws(ByteCodecError) -> Double {
		Double(bitPattern: try readUInt64())
	}

	public mutating func readBool() throws(ByteCodecError) -> Bool {
		let start = offset
		switch try readUInt8() {
		case 0: return false
		case 1: return true
		default: throw ByteCodecError(reason: .invalidBool, offset: start)
		}
	}

	/// `count` bytes verbatim; a short buffer throws.
	public mutating func readRawBytes(count: Int) throws(ByteCodecError) -> [UInt8] {
		let start = try claim(count)
		return Array(bytes[start ..< start + count])
	}

	/// a u32 byte count followed by that many bytes.
	public mutating func readBytes() throws(ByteCodecError) -> [UInt8] {
		let declared = try readUInt32()
		guard let count = Int(exactly: declared), count <= remaining else {
			throw ByteCodecError(reason: .lengthExceedsRemaining, offset: offset)
		}
		return try readRawBytes(count: count)
	}

	/// a u32 utf-8 byte count followed by that many utf-8 bytes, decoded
	/// strictly — an invalid run throws rather than becoming U+FFFD.
	public mutating func readString() throws(ByteCodecError) -> String {
		let declared = try readUInt32()
		guard let count = Int(exactly: declared), count <= remaining else {
			throw ByteCodecError(reason: .lengthExceedsRemaining, offset: offset)
		}
		let start = try claim(count)
		let text = bytes.withUnsafeBytes { raw -> String? in
			IslandUTF8.decode(UnsafeRawBufferPointer(rebasing: raw[start ..< start + count]))
		}
		guard let text else {
			throw ByteCodecError(reason: .invalidUTF8, offset: start)
		}
		return text
	}

	/// a u8 presence tag, then the string when present.
	public mutating func readOptionalString() throws(ByteCodecError) -> String? {
		let start = offset
		switch try readUInt8() {
		case 0: return nil
		case 1: return try readString()
		default: throw ByteCodecError(reason: .invalidBool, offset: start)
		}
	}
}

// MARK: - hex

/// lowercase hex text, and its strict inverse.
///
/// the encoding a byte blob takes when it has to ride a place that only speaks
/// text (an attribute, a log line, a test pin). the decoder accepts either
/// case and rejects everything else — an odd length, a non-hex character, an
/// empty string is `[]` rather than `nil`.
public enum HexCodec {
	private static let digits: [UInt8] = Array("0123456789abcdef".utf8)

	/// two lowercase hex digits per byte.
	public static func encode(_ bytes: [UInt8]) -> String {
		var out: [UInt8] = []
		out.reserveCapacity(bytes.count * 2)
		for byte in bytes {
			out.append(digits[Int(byte >> 4)])
			out.append(digits[Int(byte & 0x0F)])
		}
		// scalar-append, not `String(decoding:as:)`: the latter canonicalizes
		// through the normalization tables the embedded runtime omits.
		var text = ""
		text.reserveCapacity(out.count)
		for byte in out {
			text.unicodeScalars.append(Unicode.Scalar(byte))
		}
		return text
	}

	/// the bytes `text` spells, or `nil` when it is not whole hex bytes.
	public static func decode(_ text: String) -> [UInt8]? {
		let scalars = Array(text.utf8)
		guard scalars.count % 2 == 0 else { return nil }
		var out: [UInt8] = []
		out.reserveCapacity(scalars.count / 2)
		var index = 0
		while index < scalars.count {
			guard let high = nibble(scalars[index]), let low = nibble(scalars[index + 1]) else {
				return nil
			}
			out.append(high << 4 | low)
			index += 2
		}
		return out
	}

	private static func nibble(_ ascii: UInt8) -> UInt8? {
		switch ascii {
		case 48 ... 57: return ascii - 48            // 0-9
		case 97 ... 102: return ascii - 87           // a-f
		case 65 ... 70: return ascii - 55            // A-F
		default: return nil
		}
	}
}
