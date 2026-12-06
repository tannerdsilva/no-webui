// MARK: - @IslandPayload
//
// the typed payload author writes the type and its stored properties; the
// codec is generated at compile time. this is the replacement for the 65 lines
// of `UnsafeMutableRawPointer` / `storeBytes` / `loadUnaligned` every typed
// island payload used to hand-roll:
//
//	@IslandPayload
//	public struct ChartSpec: Sendable, Equatable {
//	    public var title: String
//	    public var values: [Double]
//	}
//
// the expansion adds the four payload conformances and their five members:
// `IslandPayloadEncodable` / `IslandPayloadDecodable` (the buffer-level pair the
// envelope reads and writes) and `IslandPayloadWritable` / `IslandPayloadReadable`
// (the cursor-level pair a nested payload composes through). zero reflection,
// zero `Codable`, zero Foundation — the generated body is straight-line cursor
// calls, so it compiles for the embedded wasm stdlib unchanged.
//
// the wire layout is the one `IslandCodec.swift` documents, and is byte-for-byte
// what the hand-rolled chart-spec conformance writes: big-endian, `String` =
// u16 byte count + utf-8 bytes, `[T]` = u16 element count + elements,
// `Double` = its u64 bit pattern, `T?` = a one-byte presence tag (0 absent,
// 1 present) + the payload when present. a nested `@IslandPayload` struct is
// written in place with no length prefix; an integer raw-value enum is written
// as its raw value.
//
// supported stored-property types: `Bool`, `Int`, `UInt`, `Int32`, `Int64`,
// `UInt8`, `UInt16`, `UInt32`, `UInt64`, `Double`, `String`, `Optional<T>`,
// `[T]`, a nested `@IslandPayload` struct, and an integer raw-value enum. every
// other shape is refused at the declaration with a diagnostic, never with code
// that fails to compile elsewhere.
//
// declaration belongs here, in the wire module, not in `WebUIDesignSystem`: an
// island may import the shared layer only, so a macro declared in the host
// design-system module would be unreachable from exactly the code that needs it.
@attached(
	extension,
	conformances: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable,
	names: arbitrary
)
@attached(member, names: arbitrary)
public macro IslandPayload() = #externalMacro(module: "WebUIDesignSystemMacros", type: "IslandPayloadMacro")
