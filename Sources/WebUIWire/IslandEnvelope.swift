// MARK: - the typed island envelope
//
// a typed region ships its input as a versioned binary frame instead of the
// json args object a string island uses. the frame rides the same
// `data-webui-args` attribute — base64-armored inside `{"frame":"…"}` — so
// the engine stays byte-for-byte unchanged: it parses the args object, adds
// the measured width for resize-flagged regions, and hands the module the
// mount envelope. no javascript knows what a frame is.
//
//	frame := magic "WUI1" | u16be version | u16be schema | u32be length | payload
//	payload := the value's `IslandPayloadEncodable` bytes, exactly `length`
//
// the header exists for the same reason any wire format has one: a stale
// cached artifact and a fresh page can disagree about the payload layout, and
// the versioned magic turns that into a clean fallback instead of a decoder
// reading garbage. decode is all-or-nothing — a frame is accepted only when
// every byte is accounted for.
//
// the schema word (bytes 6..7, the reserved pair before the schema landed) is
// the *payload*'s version, one level finer than the frame format's: an island
// raises `schemaVersion` when the fields it encodes move, and a decoder that
// expects a version refuses a frame that does not carry it. `0` is the legacy
// wire — the zero reserved word every frame wrote before the schema existed —
// so an old frame decodes for a decoder that expects `0` or nothing, and only
// for those.
//
// (the original sketch called for rawdog frames; rawdog's module cannot
// compile for embedded wasm — `Codable` is unavailable there — so the payload
// contract is the wasm-safe `IslandPayloadEncodable`/`IslandPayloadDecodable`
// pair. the layout discipline, and the byte format, are unchanged.)

public enum IslandEnvelope {
	/// the frame's leading four bytes: `W` `U` `I` `1`.
	public static let magic: [UInt8] = [0x57, 0x55, 0x49, 0x31]
	/// the payload-layout version this build writes and reads.
	public static let version: UInt16 = 1
	/// magic (4) + version (2) + reserved (2) + payload length (4).
	public static let headerByteCount = 12
	/// the args-object key that carries the base64 frame.
	public static let argsKey = "frame"

	/// encode `value` as a base64-armored frame.
	///
	/// `schemaVersion` lands in the header's schema word (bytes 6..7). the
	/// default writes `0`, the legacy wire: a caller that names no schema
	/// produces the same bytes the pre-schema encoder did.
	public static func encode<T: IslandPayloadEncodable>(_ value: T, schemaVersion: UInt16 = 0) -> String {
		var payloadCount = 0
		value.islandEncode(count: &payloadCount)
		var bytes = [UInt8](repeating: 0, count: headerByteCount + payloadCount)
		bytes[0] = magic[0]
		bytes[1] = magic[1]
		bytes[2] = magic[2]
		bytes[3] = magic[3]
		bytes[4] = UInt8(truncatingIfNeeded: version >> 8)
		bytes[5] = UInt8(truncatingIfNeeded: version)
		bytes[6] = UInt8(truncatingIfNeeded: schemaVersion >> 8)
		bytes[7] = UInt8(truncatingIfNeeded: schemaVersion)
		bytes[8] = UInt8(truncatingIfNeeded: payloadCount >> 24)
		bytes[9] = UInt8(truncatingIfNeeded: payloadCount >> 16)
		bytes[10] = UInt8(truncatingIfNeeded: payloadCount >> 8)
		bytes[11] = UInt8(truncatingIfNeeded: payloadCount)
		bytes.withUnsafeMutableBytes { raw in
			guard let base = raw.baseAddress else { return }
			_ = value.islandEncode(UnsafeMutableRawPointer.self, destination: base.advanced(by: headerByteCount))
		}
		return IslandBase64.encode(bytes)
	}

	/// decode a base64-armored frame; `nil` on any header, version, schema,
	/// length, base64, or payload mismatch (the region then keeps its
	/// server-rendered fallback).
	///
	/// `expecting` is the payload schema the decoder speaks. `nil` accepts any
	/// schema; a number accepts only that number. a frame whose schema word is
	/// `0` carries the legacy wire and therefore matches an expectation of `0`
	/// (and, like every frame, an expectation of `nil`) — never a newer one: a
	/// decoder that expects schema `1` must refuse a layout it cannot read.
	public static func decode<T: IslandPayloadDecodable>(_ armored: String, expecting schemaVersion: UInt16? = nil) -> T? {
		guard let bytes = IslandBase64.decode(armored) else { return nil }
		guard bytes.count >= headerByteCount else { return nil }
		guard bytes[0] == magic[0], bytes[1] == magic[1],
		      bytes[2] == magic[2], bytes[3] == magic[3] else { return nil }
		let frameVersion = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
		guard frameVersion == version else { return nil }
		let frameSchema = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
		if let schemaVersion, frameSchema != schemaVersion { return nil }
		let declared = UInt32(bytes[8]) << 24 | UInt32(bytes[9]) << 16
			| UInt32(bytes[10]) << 8 | UInt32(bytes[11])
		guard let framePayloadCount = UInt32(exactly: bytes.count - headerByteCount),
		      declared == framePayloadCount else { return nil }
		return bytes.withUnsafeBytes { raw -> T? in
			guard let base = raw.baseAddress else { return nil }
			let payload = UnsafeRawBufferPointer(
				start: base.advanced(by: headerByteCount),
				count: bytes.count - headerByteCount
			)
			return T(islandDecode: payload)
		}
	}

	/// decode the mount envelope's args object: the typed payload plus the
	/// engine-measured container width when the region is resize-flagged.
	///
	/// `argsJSON` is the `args` payload the engine unwraps from `{name, args}`
	/// — `{"frame":"…"}` for a static region, `{"frame":"…","width":774}` once
	/// the engine has measured a resizable one. a non-positive or absurd width
	/// is not a measurement and decodes as `nil`. the wrapper is read by the
	/// ascii known-key scanner (`IslandEnvelopeScanner.typedMount`): the same
	/// object shape and width rule without building a `JSONValue` tree, so the
	/// island link keeps the general parser out of the typed doors too. the
	/// binary frame decode below is unchanged. `schemaVersion` forwards to
	/// ``decode(_:expecting:)``, so the artifact and the page agree about the
	/// payload layout before either reads a field.
	public static func decodeMount<T: IslandPayloadDecodable>(
		_ argsJSON: String,
		expecting schemaVersion: UInt16? = nil
	) -> (payload: T, width: Int?)? {
		guard let wrapper = IslandEnvelopeScanner.typedMount(argsJSON),
		      let payload: T = decode(wrapper.frame, expecting: schemaVersion) else {
			return nil
		}
		return (payload, wrapper.width)
	}
}