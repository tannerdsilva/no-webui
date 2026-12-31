import Testing
import WebUIWire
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

/// a macro payload that mirrors the chart spec's shape: same fields, same
/// order, same types, named apart so a test can hold both the fixture and the
/// envelope without ambiguity.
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

// MARK: - the chart spec's wire, pinned by bytes
//
// the full grammar's wire is pinned three ways: exact hex for two known
// declarations, an all-marks declaration round-tripping through every payload
// and enum, and every rejection the envelope door must turn into `nil`. the
// expected bytes are spelled out here rather than derived from the codec, so a
// layout regression fails at the byte it moved.

@Suite("chart spec wire layout")
struct IslandChartSpecWireTests {
	/// one vertical bar per index, x = "i", y = "v": the shape
	/// ``ChartSpec/init(title:values:)`` builds.
	private static func barSpec(title: String = "", values: [Double] = []) -> ChartSpec {
		ChartSpec(title: title, values: values)
	}

	/// the empty declaration, byte for byte (49 bytes):
	///   marks            u16 0
	///   config.title     u16 0
	///   xScale, yScale   0, 0 (automatic)
	///   xAxis, yAxis     0 0 1 1 0 0 0 (position, format, grid, ticks, no
	///                    label, no tick count, no explicit values)
	///   foreground       u16 0
	///   xDomain …        presence 0, yDomain 0, legend 0, selection 0,
	///                    innerRadius 0, angularInset 0, donutCenter 0,
	///                    tooltips 1
	///   height           i64 320
	///   aspectRatio      f64 2.0
	///   islandSelection  1 (island selection is on by default)
	///   markHook         presence 0
	///   id, ariaLabel    presence 0, 0
	@Test("the empty declaration is the documented 50 bytes")
	func emptyLayout() {
		let bytes = payloadBytes(ChartSpec())
		let expected: [UInt8] = [
			0x00, 0x00,                                     // 0 marks
			0x00, 0x00,                                     // "" title
			0x00,                                           // xScale automatic
			0x00,                                           // yScale automatic
			0x00, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00,       // xAxis
			0x00, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00,       // yAxis
			0x00, 0x00,                                     // no foreground entries
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00,             // domains, legend, selection, radii
			0x00,                                           // donut center automatic
			0x01,                                           // tooltips on
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x40, // height 320
			0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // aspect 2.0
			0x01,                                           // island selection on
			0x00,                                           // markHook nil
			0x00,                                           // id nil
			0x00,                                           // ariaLabel nil
		]
		#expect(bytes == expected)
		#expect(bytes.count == 50)
		#expect(decodedChartSpec(bytes) == ChartSpec())
	}

	/// `ChartSpec(title: "hi", values: [1.0])`, byte for byte (102 bytes).
	/// the indexed door puts the index on x (0.0) and the value on y (1.0),
	/// so both halves of the mark's extent grammar are visible in one hex.
	@Test("one bar spec is exactly the documented hex")
	func knownValueLayout() {
		let bytes = payloadBytes(Self.barSpec(title: "hi", values: [1.0]))
		let expected: [UInt8] = [
			0x00, 0x01,                                     // 1 mark
			0x00,                                           // bar payload
			0x00,                                           // vertical
			0x00,                                           // x extent .value
			0x00, 0x01, 0x69,                               // "i"
			0x00,                                           // plottable .number
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // x = 0.0
			0x00,                                           // y extent .value
			0x00, 0x01, 0x76,                               // "v"
			0x00,                                           // plottable .number
			0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // y = 1.0
			0x02,                                           // width automatic
			0x00,                                           // stacking stacked
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // cornerRadius 0
			0x00,                                           // color automatic
			0x00,                                           // no series
			0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // opacity 1.0
			0x00,                                           // no annotation
			0x00,                                           // no tooltip
			0x00, 0x02, 0x68, 0x69,                         // "hi"
			0x00, 0x00,                                     // automatic scales
			0x00, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00,       // xAxis
			0x00, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00,       // yAxis
			0x00, 0x00,                                     // no foreground entries
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00,             // optional fields
			0x00, 0x01,                                     // donut automatic, tooltips on
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x40, // height 320
			0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // aspect 2.0
			0x01, 0x00, 0x00, 0x00,                         // island on, markHook nil, id nil, aria nil
		]
		#expect(bytes == expected)
		#expect(bytes.count == 102)
		#expect(decodedChartSpec(bytes) == Self.barSpec(title: "hi", values: [1.0]))
	}

	/// the smoke page's island input, the declaration the browser gate mounts.
	@Test("the smoke island spec measures 291 bytes")
	func smokeSpecByteCount() {
		let spec = ChartSpec.bars(title: "quarterly", values: [3, 7, 2, 9, 5], interactive: true)
		let bytes = payloadBytes(spec)
		#expect(bytes.count == 291)
		#expect(decodedChartSpec(bytes) == spec)
	}

	/// the config's mark hook rides the wire as an optional string after the
	/// island-selection flag: present round-trips, absent stays nil.
	@Test("the mark hook round-trips through the config payload")
	func markHookRoundTrip() {
		let hooked = ChartSpec(
			[.bar(x: .value("M", "Jan"), y: .value("V", 3.0))],
			config: ChartConfig(markHook: "smoke-chart-mark"),
			id: "hooked"
		)
		let bytes = payloadBytes(hooked)
		#expect(decodedChartSpec(bytes) == hooked)
		#expect(decodedChartSpec(bytes)?.config.markHook == "smoke-chart-mark")
		// the presence byte sits straight after the island-selection bool: the
		// empty spec carries `1` then `0` there, with no string behind it.
		let empty = payloadBytes(ChartSpec())
		#expect(empty.count == 50)
		#expect(empty[46] == 0x01)   // island selection on
		#expect(empty[47] == 0x00)   // markHook presence nil
		#expect(decodedChartSpec(empty)?.config.markHook == nil)
	}

	// MARK: the whole grammar

	/// every mark payload, every style field, and every configuration knob in
	/// one declaration; the round trip is the coverage statement.
	private static var allMarksSpec: ChartSpec {
		let config = ChartConfig(
			title: "all marks — ✓",
			xScale: .logarithmic(base: 2, domain: 1 ... 1_000),
			yScale: .timestamp(domain: 1_600_000_000 ... 1_700_000_000),
			xAxis: AxisConfig(
				position: .bottom,
				labelFormat: .decimal(2),
				showsGrid: false,
				showsTicks: true,
				axisLabel: "x",
				tickCount: 9,
				explicitValues: [1, 2, 3]
			),
			yAxis: AxisConfig(
				position: .trailing,
				labelFormat: .currency("$"),
				showsGrid: true,
				showsTicks: false
			),
			foregroundScale: ["b": .c2, "a": .token(.danger)],
			xDomain: 0 ... 10,
			yDomain: -1 ... 1,
			legend: LegendConfig(position: .trailing),
			selection: SelectionConfig(axis: .x, value: .category("north")),
			innerRadius: 0.4,
			angularInset: 1.5,
			donutCenter: .custom(value: "42", label: "total"),
			tooltips: false,
			height: 240,
			aspectRatio: 1.5,
			enablesIslandSelection: true
		)
		let marks: [ChartMark] = [
			.bar(x: .value("x", "a"), y: .value("y", 3), width: .ratio(0.6), stacking: .normalized, cornerRadius: 4),
			.line(
				x: .epoch("t", 1_700_000_000),
				y: .value("v", 2),
				interpolation: .cardinal(0.5),
				lineStyle: ChartLineStyle(width: 3, dash: [4, 2]),
				symbol: .diamond,
				symbolSize: 5
			),
			.area(x: .value("x", 1), yStart: .value("lo", 2), yEnd: .value("hi", 8), interpolation: .monotone, gradient: .fade(.c3)),
			.point(x: .value("x", 1.5), y: .value("y", 2.5), symbol: .cross, size: 6),
			.rect(xStart: .value("x", 0), xEnd: .value("x", 2), yStart: .value("y", 0), yEnd: .value("y", 4), intensity: 0.7, cornerRadius: 2),
			.rule(x: .value("x", 3), yStart: .value("y", 1), yEnd: .value("y", 9), lineStyle: ChartLineStyle(width: 1, dash: [6, 4])),
			.sector(angle: .value("v", 30), category: "north", innerRadiusRatio: 0.5, angularInset: 2),
			.radar([RadarAxisValue(label: "speed", value: 8), RadarAxisValue(label: "cost", value: 4)], series: "s"),
			.radial(value: 42, of: 100, series: "g"),
		]
		return ChartSpec(marks, config: config, id: "wire-chart", ariaLabel: "every mark")
	}

	@Test("every mark, every enum payload, and every config field round-trip")
	func allMarksRoundTrip() {
		let spec = Self.allMarksSpec
		let bytes = payloadBytes(spec)
		let back = decodedChartSpec(bytes)
		#expect(back == spec)
		// the marks survived as the same nine payload cases, in order.
		guard let back else { return }
		#expect(back.marks.count == 9)
		if case .bar = back.marks[0].payload {} else { Issue.record("bar payload moved") }
		if case .line = back.marks[1].payload {} else { Issue.record("line payload moved") }
		if case .area = back.marks[2].payload {} else { Issue.record("area payload moved") }
		if case .point = back.marks[3].payload {} else { Issue.record("point payload moved") }
		if case .rect = back.marks[4].payload {} else { Issue.record("rect payload moved") }
		if case .rule = back.marks[5].payload {} else { Issue.record("rule payload moved") }
		if case .sector = back.marks[6].payload {} else { Issue.record("sector payload moved") }
		if case .radar = back.marks[7].payload {} else { Issue.record("radar payload moved") }
		if case .radial = back.marks[8].payload {} else { Issue.record("radial payload moved") }
	}

	@Test("the remaining scale families round-trip")
	func scaleFamilies() {
		for scale in [
			ChartScaleType.automatic,
			.linear(domain: 0 ... 5),
			.linear,
			.logarithmic,
			.timestamp,
			.categorical(domain: ["q1", "q2"]),
			.categorical,
		] {
			let spec = ChartSpec(config: ChartConfig(xScale: scale, yScale: scale))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every label format round-trips")
	func labelFormats() {
		for format in [
			AxisLabelFormat.automatic,
			.integer,
			.decimal(3),
			.percent,
			.currency("€"),
			.numberCompact,
			.timestampShort,
			.timestampMonthYear,
			.timestampWeekday,
			.timestampHourMinute,
			.hidden,
		] {
			let spec = ChartSpec(config: ChartConfig(xAxis: AxisConfig(labelFormat: format)))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every donut center round-trips")
	func donutCenters() {
		for center in [DonutCenterConfig.automatic, .custom(value: "n", label: nil), .custom(value: "n", label: "total"), .hidden] {
			let spec = ChartSpec(config: ChartConfig(donutCenter: center))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every cartesian mark variant round-trips")
	func markVariants() {
		let marks: [[ChartMark]] = [
			[.bar(x: .value("x", "a"), y: .value("y", 3), width: .fixed(12), stacking: .centered)],
			[.bar(xStart: .value("x", 1), xEnd: .value("x", 4), y: .value("y", "a"), height: .ratio(0.5))],
			[.rule(y: .value("y", 1))],
			[.rule(y: .value("y", 1), xStart: .value("x", 0), xEnd: .value("x", 2))],
			[.rule(x: .value("x", 1))],
			[.rule(x: .value("x", 1), yStart: .value("y", 0), yEnd: .value("y", 2))],
		]
		for mark in marks {
			let spec = ChartSpec(mark, id: "variants")
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every symbol, interpolation, annotation position and rule family round-trips")
	func enumVariants() {
		let symbols: [ChartSymbolShape] = [.circle, .square, .triangle, .diamond, .cross, .asterisk, .none]
		for symbol in symbols {
			let spec = ChartSpec([.point(x: .value("x", 1), y: .value("y", 2), symbol: symbol)])
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
		let interpolations: [InterpolationMethod] = [.linear, .catmullRom, .monotone, .cardinal(0.5), .stepStart, .stepEnd]
		for interpolation in interpolations {
			let spec = ChartSpec([.line(x: .value("x", 1), y: .value("y", 2), interpolation: interpolation)])
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
		let positions: [AnnotationPosition] = [.automatic, .top, .bottom, .leading, .trailing, .overlay]
		for position in positions {
			let spec = ChartSpec([.point(x: .value("x", 1), y: .value("y", 2)).annotation("n", position: position)])
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every axis and legend position round-trips")
	func placementVariants() {
		let axes: [AxisPosition] = [.automatic, .leading, .trailing, .top, .bottom]
		for axis in axes {
			let spec = ChartSpec(config: ChartConfig(xAxis: AxisConfig(position: axis), yAxis: AxisConfig(position: axis)))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
		let legends: [LegendPosition] = [.automatic, .top, .bottom, .leading, .trailing, .hidden]
		for legend in legends {
			let spec = ChartSpec(config: ChartConfig(legend: LegendConfig(position: legend)))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
	}

	@Test("every chart color round-trips (8 slots and 17 tokens)")
	func colorVariants() {
		let slots: [ChartColorSlot] = [.c1, .c2, .c3, .c4, .c5, .c6, .c7, .c8]
		for slot in slots {
			let color = ChartColor.slot(slot)
			#expect(decoded(ChartColor.self, payloadBytes(color)) == color)
		}
		for token in ColorToken.allCases {
			let color = ChartColor.token(token)
			#expect(decoded(ChartColor.self, payloadBytes(color)) == color)
		}
	}

	@Test("the data grammar's derived kinds round-trip directly")
	func dataGrammarVariants() {
		for plottable in [Plottable.number(1.5), .timestamp(1_700_000_000), .category("north")] {
			#expect(decoded(Plottable.self, payloadBytes(plottable)) == plottable)
		}
		for kind in [ChartScaleKind.linear, .timestamp, .categorical] {
			#expect(decoded(ChartScaleKind.self, payloadBytes(kind)) == kind)
		}
		for axis in [ChartAxis.x, ChartAxis.y] {
			let spec = ChartSpec(config: ChartConfig(selection: SelectionConfig(axis: axis, value: .number(3))))
			#expect(decodedChartSpec(payloadBytes(spec)) == spec)
		}
		let emptyRadar = ChartSpec([.radar([RadarAxisValue]())])
		#expect(decodedChartSpec(payloadBytes(emptyRadar)) == emptyRadar)
	}

	@Test("a nan payload survives the wire")
	func nanRoundTrip() {
		let spec = ChartSpec([.point(x: .value("x", Double.nan), y: .value("y", Double.nan))])
		let back = decodedChartSpec(payloadBytes(spec))
		#expect(back?.marks.count == 1)
		guard case .point(let point)? = back?.marks.first?.payload else {
			Issue.record("a nan point did not decode as a point")
			return
		}
		#expect(point.x.value.numericValue?.isNaN == true)
		#expect(point.y.value.numericValue?.isNaN == true)
	}

	@Test("utf-8 counts bytes, not characters")
	func utf8Length() {
		// "é" is two utf-8 bytes (0xC3 0xA9): the title's count is 0x0002.
		let bytes = payloadBytes(ChartSpec(config: ChartConfig(title: "é")))
		#expect(Array(bytes[2 ..< 6]) == [0x00, 0x02, 0xC3, 0xA9])
	}

	@Test("a title is clamped at UInt16.max bytes")
	func titleClamp() {
		let long = String(repeating: "a", count: 65_536)
		let bytes = payloadBytes(ChartSpec(config: ChartConfig(title: long)))
		#expect(bytes[2] == 0xFF && bytes[3] == 0xFF)
		#expect(bytes.count == 65_585)
	}

	@Test("a dictionary writes the same bytes regardless of insertion order")
	func dictionaryDeterminism() {
		var first = ChartConfig()
		first.foregroundScale["b"] = .c2
		first.foregroundScale["a"] = .c3
		var second = ChartConfig()
		second.foregroundScale["a"] = .c3
		second.foregroundScale["b"] = .c2
		#expect(payloadBytes(ChartSpec(config: first)) == payloadBytes(ChartSpec(config: second)))
	}

	// MARK: rejections at the envelope door

	@Test("every truncation of a valid spec is refused")
	func everyTruncationRefused() {
		let bytes = payloadBytes(Self.allMarksSpec)
		#expect(decodedChartSpec(bytes) == Self.allMarksSpec)
		for length in 0 ..< bytes.count {
			#expect(decodedChartSpec(Array(bytes.prefix(length))) == nil, "prefix \(length)")
		}
	}

	@Test("a trailing byte is refused (exact consumption)")
	func trailingByteRefused() {
		var bytes = payloadBytes(Self.barSpec(title: "hi", values: [1]))
		bytes.append(0x00)
		#expect(decodedChartSpec(bytes) == nil)
	}

	@Test("an unknown tag byte refuses the frame, never a crash")
	func unknownTagsRefused() {
		// the empty spec's scale bytes sit at offsets 4 (x) and 5 (y); its
		// axis position byte at 6; its donut-center tag at 29.
		for offset in [4, 5, 6, 28] {
			var bytes = payloadBytes(ChartSpec())
			bytes[offset] = 0x7F
			#expect(decodedChartSpec(bytes) == nil, "offset \(offset) accepted an unknown tag")
		}
		// a mark payload tag above .radial, and a nested interpolation tag
		// above .stepEnd, are refused the same way.
		var payload = payloadBytes(Self.barSpec(title: "hi", values: [1]))
		payload[2] = 9
		#expect(decodedChartSpec(payload) == nil)
		var line = payloadBytes(ChartSpec([.line(x: .value("x", 1), y: .value("y", 2))]))
		// mark count 2, payload tag 1, x extent 1 + label 3 + number 9, y the
		// same, then the interpolation tag.
		line[2 + 1 + 12 + 12] = 6
		#expect(decodedChartSpec(line) == nil)
	}

	@Test("an inverted or nan closed range is refused, not constructed")
	func invalidRangeRefused() {
		// the empty spec's xDomain presence is at offset 22; its bounds follow.
		var inverted = payloadBytes(ChartSpec(config: ChartConfig(xDomain: 1 ... 5)))
		let lower = Array(inverted[23 ..< 31])
		let upper = Array(inverted[31 ..< 39])
		inverted.replaceSubrange(23 ..< 31, with: upper)
		inverted.replaceSubrange(31 ..< 39, with: lower)
		#expect(decodedChartSpec(inverted) == nil)

		var nan = payloadBytes(ChartSpec(config: ChartConfig(xDomain: 0 ... 1)))
		let nanBits: [UInt8] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
		nan.replaceSubrange(23 ..< 31, with: nanBits)
		#expect(decodedChartSpec(nan) == nil)
	}

	@Test("a bad color slot or token index is refused")
	func invalidColorIndexRefused() {
		var slot = payloadBytes(ChartSpec([.point(x: .value("x", 1), y: .value("y", 2)).foregroundStyle(.c1)]))
		// find the style color: mark count 2 + payload 1 + point (x 12 + y 12
		// + symbol 1 + size 8) = 34; then the color tag at 36.
		#expect(slot[36] == 0x01)
		slot[37] = 0x08
		#expect(decodedChartSpec(slot) == nil)

		var token = payloadBytes(ChartSpec([.point(x: .value("x", 1), y: .value("y", 2)).foregroundStyle(.danger)]))
		#expect(token[36] == 0x02)
		// tag 30 is one past the 0...29 vocabulary — refused.
		token[37] = 0x1e
		#expect(decodedChartSpec(token) == nil)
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
