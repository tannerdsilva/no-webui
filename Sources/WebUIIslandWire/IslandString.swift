// MARK: - `String` as a payload
//
// `Island.Input` defaults to `String`, and a default associated type must
// satisfy its own bound — so `String` conforms here, to the protocol pair the
// frame's encoder and decoder are written against.
//
// the layout is the one `@IslandPayload` emits for a `String` field, byte for
// byte: a u16 big-endian utf-8 byte count (clamped at `UInt16.max`) followed
// by the bytes, decoded strictly through `IslandUTF8.decode`. the decoder is
// all-or-nothing like every other payload: a truncated length, invalid utf-8,
// or a trailing byte rejects the value and the region keeps its server-side
// fallback.
//
// this conformance does *not* change a string island's wire: `IslandView`'s
// `Input == String` initializer still emits the engine's `{"input": …}` json
// envelope. the frame door exists for a typed payload, and `String` merely
// makes the default witness legal (and a `String` field in a `@IslandPayload`
// struct is written by the macro's own cursor code, not through this type).

extension String: IslandPayloadEncodable, IslandPayloadDecodable {
	/// a u16 byte count plus the utf-8 bytes, clamped at `UInt16.max`.
	public func islandEncode(count: inout Int) {
		count = 2 + min(utf8.count, Int(UInt16.max))
	}

	/// write the layout at `destination`; return the pointer advanced by it.
	@discardableResult
	public func islandEncode(_: UnsafeMutableRawPointer.Type, destination: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
		let clamped = min(utf8.count, Int(UInt16.max))
		var writer = IslandWriter(destination: destination, capacity: 2 + clamped)
		writer.writeString(self)
		return destination.advanced(by: writer.count)
	}

	/// decode one string from `buffer`, consuming every byte.
	public init?(islandDecode buffer: UnsafeRawBufferPointer) {
		var reader = IslandReader(buffer)
		guard let text = try? reader.readString(), reader.finish() else { return nil }
		self = text
	}
}
