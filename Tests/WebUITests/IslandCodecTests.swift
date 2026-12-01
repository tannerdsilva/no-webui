import Testing
import WebUIIslandWire
import WebUIChartSpec

// the codec is the wire contract: a value goes in, a fixed byte layout comes
// out, and the same bytes come back as the same value — or the decode fails.
// every rejection here is a region that keeps its server-rendered fallback
// instead of rendering garbage.

// MARK: - the payloads under test

@IslandPayload
struct EveryScalar: Sendable, Equatable {
	var flag: Bool
	var count: Int
	var unsigned: UInt
	var small: UInt8
	var medium: UInt16
	var large: UInt32
	var huge: UInt64
	var signed32: Int32
	var signed64: Int64
	var ratio: Double
}

@IslandPayload
struct LayoutSample: Sendable, Equatable {
	var medium: UInt16
	var ratio: Double
	var label: String
}

@IslandPayload
struct OptionalSample: Sendable, Equatable {
	var label: String?
	var ratio: Double?
	var flags: [Bool]?
}

@IslandPayload
struct SeriesSample: Sendable, Equatable {
	var values: [Double]
	var labels: [String]
	var matrix: [[UInt8]]
}

@IslandPayload
struct NestedPoint: Sendable, Equatable {
	var x: Double
	var y: Double
}

@IslandPayload
struct NestedSample: Sendable, Equatable {
	var name: String
	var points: [NestedPoint]
	var origin: NestedPoint
}

@IslandPayload
enum Severity: UInt8, Sendable {
	case low
	case high = 9
}

@IslandPayload
struct EnumSample: Sendable, Equatable {
	var severity: Severity
	var severities: [Severity]
}

/// the macro's twin of the hand-rolled chart spec: same fields, same order,
/// same types — so a byte difference is the macro's, not the shape's.
@IslandPayload
struct GeneratedChartSpec: Sendable, Equatable {
	var title: String
	var values: [Double]
}

// MARK: - helpers

private func payloadBytes<T: IslandPayloadEncodable>(_ value: T) -> [UInt8] {
	var count = 0
	value.islandEncode(count: &count)
	var bytes = [UInt8](repeating: 0, count: count)
	bytes.withUnsafeMutableBytes { raw in
		guard let base = raw.baseAddress else { return }
		_ = value.islandEncode(UnsafeMutableRawPointer.self, destination: base)
	}
	return bytes
}

private func generatedBytes<T: IslandPayloadWritable>(_ value: T) -> [UInt8] {
	let count = value.islandEncodedByteCount()
	var bytes = [UInt8](repeating: 0, count: count)
	bytes.withUnsafeMutableBytes { raw in
		guard let base = raw.baseAddress else { return }
		value.islandEncode(into: base, capacity: count)
	}
	return bytes
}

private func decoded<T: IslandPayloadReadable>(_ type: T.Type, _ bytes: [UInt8]) -> T? {
	bytes.withUnsafeBytes { raw in T.islandDecoded(from: raw) }
}

private func decodedChartSpec(_ bytes: [UInt8]) -> ChartSpec? {
	bytes.withUnsafeBytes { raw in ChartSpec(islandDecode: raw) }
}

// MARK: - round trips

@Suite("island codec")
struct IslandCodecTests {
	@Test("every supported scalar round-trips")
	func everyScalarRoundTrips() {
		let value = EveryScalar(
			flag: true,
			count: -42,
			unsigned: 42,
			small: 255,
			medium: 65_535,
			large: 4_294_967_295,
			huge: 18_446_744_073_709_551_615,
			signed32: -2_147_483_648,
			signed64: .min,
			ratio: 1.5
		)
		let bytes = generatedBytes(value)
		#expect(bytes.count == 1 + 8 + 8 + 1 + 2 + 4 + 8 + 4 + 8 + 8)
		#expect(decoded(EveryScalar.self, bytes) == value)
	}

	@Test("a scalar's layout is big-endian at its fixed width")
	func scalarLayout() {
		let bytes = generatedBytes(LayoutSample(medium: 0x0102, ratio: 1.0, label: "hi"))
		var expected: [UInt8] = [0x01, 0x02]
		expected += [0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
		expected += [0x00, 0x02, 0x68, 0x69]
		#expect(bytes == expected)
	}

	@Test("a string is a u16 byte count and its utf-8 bytes")
	func stringLayout() {
		let bytes = generatedBytes(LayoutSample(medium: 0, ratio: 0, label: "é"))
		// u16 medium, f64 ratio, then the string.
		#expect(Array(bytes.suffix(from: 10)) == [0x00, 0x02, 0xC3, 0xA9])
	}

	@Test("an absent optional is a single zero tag")
	func absentOptionalLayout() {
		let bytes = generatedBytes(OptionalSample(label: nil, ratio: nil, flags: nil))
		#expect(bytes == [0x00, 0x00, 0x00])
		#expect(decoded(OptionalSample.self, bytes) == OptionalSample(label: nil, ratio: nil, flags: nil))
	}

	@Test("a present optional is a one tag followed by its payload")
	func presentOptionalLayout() {
		let bytes = generatedBytes(OptionalSample(label: "a", ratio: 2.0, flags: [true]))
		var expected: [UInt8] = [0x01, 0x00, 0x01, 0x61]
		expected += [0x01, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
		expected += [0x01, 0x00, 0x01, 0x01]
		#expect(bytes == expected)
		#expect(decoded(
			OptionalSample.self,
			bytes
		) == OptionalSample(label: "a", ratio: 2.0, flags: [true]))
	}

	@Test("an array is a u16 element count followed by its elements")
	func arrayLayout() {
		let bytes = generatedBytes(SeriesSample(values: [1.0, 2.0], labels: [], matrix: []))
		var expected: [UInt8] = [0x00, 0x02]
		expected += [0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
		expected += [0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
		expected += [0x00, 0x00, 0x00, 0x00]
		#expect(bytes == expected)
	}

	@Test("nested arrays and strings round-trip")
	func compoundRoundTrip() {
		let value = SeriesSample(
			values: [0, -1.5, .nan],
			labels: ["a", "", "héllo"],
			matrix: [[1, 2], [], [255]]
		)
		let bytes = generatedBytes(value)
		let back = decoded(SeriesSample.self, bytes)
		#expect(back?.values.count == 3)
		#expect(back?.values[0] == 0)
		#expect(back?.values[1] == -1.5)
		#expect(back?.values[2].isNaN == true)
		#expect(back?.labels == value.labels)
		#expect(back?.matrix == value.matrix)
	}

	@Test("a nested payload is written in place, with no length prefix")
	func nestedPayload() {
		let value = NestedSample(
			name: "n",
			points: [NestedPoint(x: 1, y: 2)],
			origin: NestedPoint(x: 0, y: 0)
		)
		let bytes = generatedBytes(value)
		// 2 + 1 name, 2 + 1 point of 16, 16 for the origin: nothing else.
		#expect(bytes.count == 3 + 18 + 16)
		#expect(decoded(NestedSample.self, bytes) == value)
	}

	@Test("an integer raw-value enum round-trips as its raw value")
	func enumRoundTrip() {
		let value = EnumSample(severity: .high, severities: [.low, .high])
		let bytes = generatedBytes(value)
		#expect(bytes == [0x09, 0x00, 0x02, 0x00, 0x09])
		#expect(decoded(EnumSample.self, bytes) == value)
	}

	@Test("an enum raw value with no case is refused")
	func enumInvalidRawValue() {
		#expect(decoded(EnumSample.self, [0x07, 0x00, 0x00]) == nil)
	}
}

// MARK: - rejections

@Suite("island codec rejection")
struct IslandCodecRejectionTests {
	private static let sample = LayoutSample(medium: 7, ratio: 1.5, label: "ab")
	private static var sampleBytes: [UInt8] { generatedBytes(sample) }

	@Test("every truncation of a valid payload is refused")
	func everyTruncationRefused() {
		let bytes = Self.sampleBytes
		#expect(decoded(LayoutSample.self, bytes) == Self.sample)
		for length in 0 ..< bytes.count {
			#expect(decoded(LayoutSample.self, Array(bytes.prefix(length))) == nil, "prefix \(length)")
		}
	}

	@Test("a trailing byte is refused (exact consumption)")
	func trailingByteRefused() {
		var bytes = Self.sampleBytes
		bytes.append(0x00)
		#expect(decoded(LayoutSample.self, bytes) == nil)
	}

	@Test("a string length beyond the buffer is refused before it is read")
	func stringLengthBeyondBuffer() {
		// u16 10 with two bytes left: claim would run past the end.
		#expect(decoded(LayoutSample.self, [0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0x00, 0x0A, 0x41, 0x42]) == nil)
	}

	@Test("an element count beyond the buffer is refused before any element is read")
	func elementCountBeyondBuffer() {
		#expect(decoded(SeriesSample.self, [0x00, 0x05]) == nil)
	}

	@Test("a bool byte other than zero or one is refused")
	func invalidBoolRefused() {
		#expect(decoded(EveryScalar.self, [0x02]) == nil)
	}

	@Test("a presence tag other than zero or one is refused")
	func invalidPresenceRefused() {
		#expect(decoded(OptionalSample.self, [0x02]) == nil)
	}

	@Test("invalid utf-8 is refused, not replaced")
	func invalidUTF8Refused() {
		// a lone continuation byte is not a string.
		#expect(decoded(OptionalSample.self, [0x01, 0x00, 0x01, 0x80]) == nil)
	}

	@Test("a truncated utf-8 sequence is refused")
	func truncatedUTF8Refused() {
		// the first byte of a two-byte sequence with the buffer ending.
		#expect(decoded(OptionalSample.self, [0x01, 0x00, 0x01, 0xC3]) == nil)
	}

	@Test("an empty buffer decodes nothing")
	func emptyBufferRefused() {
		#expect(decoded(LayoutSample.self, []) == nil)
	}

	@Test("a payload that decodes to nothing is refused")
	func emptyArrayPayloadIsExact() {
		#expect(decoded(SeriesSample.self, [0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) != nil)
	}
}

// MARK: - the writer

@Suite("island writer")
struct IslandWriterTests {
	@Test("the measure pass reports exactly the bytes the write pass stores")
	func measureMatchesWrite() {
		let value = NestedSample(
			name: "measuring",
			points: [NestedPoint(x: 1, y: 2), NestedPoint(x: 3, y: 4)],
			origin: NestedPoint(x: -1, y: -2)
		)
		var measure = IslandWriter()
		value.islandEncode(into: &measure)
		#expect(measure.count == generatedBytes(value).count)
	}

	@Test("a writer never stores past its capacity and still counts the layout")
	func capacityGuard() {
		let value = SeriesSample(values: [1, 2, 3], labels: [], matrix: [])
		let full = generatedBytes(value)

		// two bytes of headroom, then a canary the writer must not touch.
		var memory = [UInt8](repeating: 0xAA, count: 4)
		memory.withUnsafeMutableBytes { raw in
			guard let base = raw.baseAddress else { return }
			var writer = IslandWriter(destination: base, capacity: 2)
			value.islandEncode(into: &writer)
			#expect(writer.count == full.count)
		}
		#expect(memory == [full[0], full[1], 0xAA, 0xAA])
	}

	@Test("a zero-capacity writer is the measure mode")
	func zeroCapacityMeasures() {
		let value = LayoutSample(medium: 1, ratio: 0, label: "x")
		var writer = IslandWriter(destination: nil, capacity: 0)
		value.islandEncode(into: &writer)
		#expect(writer.isMeasuring)
		#expect(writer.count == generatedBytes(value).count)
	}
}

// MARK: - parity with the hand-rolled chart spec

@Suite("island codec parity with the chart spec")
struct IslandCodecParityTests {
	private static let spec = ChartSpec(title: "revenue — q3 ✓", values: [0, 1.5, 2, 1000])

	@Test("the macro writes the same bytes the hand-rolled spec writes")
	func bytesAreIdentical() {
		let handRolled = payloadBytes(Self.spec)
		let generated = generatedBytes(GeneratedChartSpec(title: Self.spec.title, values: Self.spec.values))
		#expect(generated == handRolled)
	}

	@Test("the hand-rolled spec decodes the macro's bytes")
	func handRolledDecodesGeneratedBytes() {
		let generated = generatedBytes(GeneratedChartSpec(title: Self.spec.title, values: Self.spec.values))
		#expect(decodedChartSpec(generated) == Self.spec)
	}

	@Test("the macro decodes the hand-rolled spec's bytes")
	func generatedDecodesHandRolledBytes() {
		let handRolled = payloadBytes(Self.spec)
		#expect(decoded(GeneratedChartSpec.self, handRolled) == GeneratedChartSpec(
			title: Self.spec.title,
			values: Self.spec.values
		))
	}

	@Test("an empty series and an empty title agree byte for byte")
	func emptySpecParity() {
		let spec = ChartSpec(title: "", values: [])
		#expect(generatedBytes(GeneratedChartSpec(title: "", values: [])) == payloadBytes(spec))
	}

	@Test("both sides clamp an over-long title at the same boundary")
	func titleClampParity() {
		let long = String(repeating: "a", count: 65_536)
		let handRolled = payloadBytes(ChartSpec(title: long, values: []))
		let generated = generatedBytes(GeneratedChartSpec(title: long, values: []))
		#expect(handRolled == generated)
		#expect(handRolled.count == 2 + 65_535 + 2)
	}

	@Test("a nan payload survives both codecs")
	func nanParity() {
		let spec = ChartSpec(title: "x", values: [.nan, 1])
		let generated = generatedBytes(GeneratedChartSpec(title: "x", values: [.nan, 1]))
		#expect(generated == payloadBytes(spec))
		#expect(decodedChartSpec(generated)?.values.first?.isNaN == true)
	}
}

// MARK: - the envelope

@Suite("island codec through the envelope")
struct IslandCodecEnvelopeTests {
	@Test("a macro payload survives the base64 frame round trip")
	func envelopeRoundTrip() {
		let value = EnumSample(severity: .high, severities: [.low])
		let armored = IslandEnvelope.encode(value)
		let back: EnumSample? = IslandEnvelope.decode(armored)
		#expect(back == value)
	}

	@Test("a torn frame carrying a macro payload decodes nothing")
	func envelopeRejectsTrailingBytes() {
		let value = GeneratedChartSpec(title: "t", values: [1])
		var frame = IslandBase64.decode(IslandEnvelope.encode(value)) ?? []
		frame.append(0x00)
		let declared = frame.count - IslandEnvelope.headerByteCount
		frame[IslandEnvelope.headerByteCount - 4] = UInt8(truncatingIfNeeded: declared >> 24)
		frame[IslandEnvelope.headerByteCount - 3] = UInt8(truncatingIfNeeded: declared >> 16)
		frame[IslandEnvelope.headerByteCount - 2] = UInt8(truncatingIfNeeded: declared >> 8)
		frame[IslandEnvelope.headerByteCount - 1] = UInt8(truncatingIfNeeded: declared)
		let decoded: GeneratedChartSpec? = IslandEnvelope.decode(IslandBase64.encode(frame))
		#expect(decoded == nil)
	}
}
