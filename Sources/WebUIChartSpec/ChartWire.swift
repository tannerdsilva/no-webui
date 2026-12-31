// MARK: - the chart spec's WUI1 binary codec
//
// one fixed layout for the whole declaration, so a chart reaches the island
// without a json parse and both sides agree byte for byte. every scalar is
// written at its pinned width, big-endian; every enum is one tag byte; every
// optional is a presence tag; every array is a u16 count. the cursors
// (`IslandWriter` / `IslandReader`) own the widths and the bounds checks, so
// this file only names the grammar's order.
//
// the tag table — one byte per enum case, contiguous from zero, so a byte
// above the last case is `invalidEnumCase` and the region degrades to its
// server-rendered fallback:
//
//	Plottable             0 number | 1 timestamp | 2 category
//	ChartScaleKind        0 linear | 1 timestamp | 2 categorical
//	ChartColor            0 automatic | 1 slot | 2 token
//	ChartAxis             0 x | 1 y
//	AxisPosition          0 automatic | 1 leading | 2 trailing | 3 top | 4 bottom
//	AxisLabelFormat       0 automatic | 1 integer | 2 decimal | 3 percent
//	                      4 currency | 5 numberCompact | 6 timestampShort
//	                      7 timestampMonthYear | 8 timestampWeekday
//	                      9 timestampHourMinute | 10 hidden
//	LegendPosition        0 automatic | 1 top | 2 bottom | 3 leading | 4 trailing | 5 hidden
//	DonutCenterConfig     0 automatic | 1 custom | 2 hidden
//	ChartScaleType        0 automatic | 1 linear | 2 logarithmic | 3 timestamp | 4 categorical
//	MarkDimension         0 ratio | 1 fixed | 2 automatic
//	MarkStackingMethod    0 stacked | 1 normalized | 2 centered | 3 unstacked
//	InterpolationMethod   0 linear | 1 catmullRom | 2 monotone | 3 cardinal
//	                      4 stepStart | 5 stepEnd
//	ChartSymbolShape      0 circle | 1 square | 2 triangle | 3 diamond | 4 cross
//	                      5 asterisk | 6 none
//	AnnotationPosition    0 automatic | 1 top | 2 bottom | 3 leading | 4 trailing | 5 overlay
//	MarkExtent            0 value | 1 range
//	BarOrientation        0 vertical | 1 horizontal
//	RuleLine              0 horizontal | 1 horizontalSegment | 2 vertical | 3 verticalSegment
//	ChartMarkPayload      0 bar | 1 line | 2 area | 3 point | 4 rect | 5 rule
//	                      6 sector | 7 radar | 8 radial
//
// the struct order below is the declaration order of the types' fields, which
// is the wire order. a range is a presence tag then two bounds; a dictionary
// is a u16 count then key-sorted entries (utf-8 byte order), so the same
// mapping always writes the same bytes. a closed range whose bounds invert —
// or whose bounds are nan — is refused rather than constructed, because
// `lower ... upper` traps on a malformed frame.
//
// this file is foundation-free and logging-free by construction.

import WebUIWire

// MARK: - cursors

/// one enum tag, refusing any byte above the enum's last case.
private func readTag(_ reader: inout IslandReader, upTo last: UInt8) throws(IslandCodecError) -> UInt8 {
	let start = reader.offset
	let tag = try reader.readUInt8()
	guard tag <= last else {
		throw IslandCodecError(reason: .invalidEnumCase, offset: start)
	}
	return tag
}

/// a `Double?`: presence tag, then the ieee-754 bits.
private func readOptionalDouble(_ reader: inout IslandReader) throws(IslandCodecError) -> Double? {
	guard try reader.readPresence() else { return nil }
	return try reader.readDouble()
}

/// an `Int?` at the pinned 8-byte width.
private func readOptionalInt(_ reader: inout IslandReader) throws(IslandCodecError) -> Int? {
	guard try reader.readPresence() else { return nil }
	return try reader.readInt()
}

/// a `String?`.
private func readOptionalString(_ reader: inout IslandReader) throws(IslandCodecError) -> String? {
	guard try reader.readPresence() else { return nil }
	return try reader.readString()
}

/// a `ClosedRange<Double>?`, refusing inverted and nan bounds.
private func readOptionalDoubleRange(_ reader: inout IslandReader) throws(IslandCodecError) -> ClosedRange<Double>? {
	guard try reader.readPresence() else { return nil }
	let offset = reader.offset
	let lower = try reader.readDouble()
	let upper = try reader.readDouble()
	guard lower.isFinite, upper.isFinite, lower <= upper else {
		throw IslandCodecError(reason: .invalidRange, offset: offset)
	}
	return lower ... upper
}

/// a `ClosedRange<UInt64>?`, refusing inverted bounds.
private func readOptionalEpochRange(_ reader: inout IslandReader) throws(IslandCodecError) -> ClosedRange<UInt64>? {
	guard try reader.readPresence() else { return nil }
	let offset = reader.offset
	let lower = try reader.readUInt64()
	let upper = try reader.readUInt64()
	guard lower <= upper else {
		throw IslandCodecError(reason: .invalidRange, offset: offset)
	}
	return lower ... upper
}

/// a `[Double]?`.
private func readOptionalDoubleArray(_ reader: inout IslandReader) throws(IslandCodecError) -> [Double]? {
	guard try reader.readPresence() else { return nil }
	let count = try reader.readElementCount()
	var values: [Double] = []
	values.reserveCapacity(count)
	for _ in 0 ..< count {
		values.append(try reader.readDouble())
	}
	return values
}

private func writeOptionalDouble(_ value: Double?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value { writer.writeDouble(value) }
}

private func writeOptionalInt(_ value: Int?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value { writer.writeInt(value) }
}

private func writeOptionalString(_ value: String?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value { writer.writeString(value) }
}

private func writeOptionalDoubleRange(_ value: ClosedRange<Double>?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value {
		writer.writeDouble(value.lowerBound)
		writer.writeDouble(value.upperBound)
	}
}

private func writeOptionalEpochRange(_ value: ClosedRange<UInt64>?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value {
		writer.writeUInt64(value.lowerBound)
		writer.writeUInt64(value.upperBound)
	}
}

private func writeOptionalDoubleArray(_ value: [Double]?, into writer: inout IslandWriter) {
	writer.writePresence(value != nil)
	if let value {
		writer.writeElementCount(value.count)
		for item in value { writer.writeDouble(item) }
	}
}

/// utf-8 byte order, the dictionary's deterministic key order.
private func chartWireUTF8Less(_ lhs: String, _ rhs: String) -> Bool {
	let left = Array(lhs.utf8)
	let right = Array(rhs.utf8)
	var index = 0
	while index < left.count && index < right.count {
		if left[index] != right[index] { return left[index] < right[index] }
		index += 1
	}
	return left.count < right.count
}

// MARK: - the data grammar

extension Plottable: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .number(let value):
			writer.writeUInt8(0)
			writer.writeDouble(value)
		case .timestamp(let seconds):
			writer.writeUInt8(1)
			writer.writeUInt64(seconds)
		case .category(let label):
			writer.writeUInt8(2)
			writer.writeString(label)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 2) {
		case 0: self = .number(try reader.readDouble())
		case 1: self = .timestamp(try reader.readUInt64())
		default: self = .category(try reader.readString())
		}
	}
}

extension ChartScaleKind: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .linear: writer.writeUInt8(0)
		case .timestamp: writer.writeUInt8(1)
		case .categorical: writer.writeUInt8(2)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 2) {
		case 0: self = .linear
		case 1: self = .timestamp
		default: self = .categorical
		}
	}
}

extension PlottableValue: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeString(label)
		value.islandEncode(into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			label: try reader.readString(),
			value: try Plottable(islandDecoding: &reader)
		)
	}
}

extension MarkExtent: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .value(let position):
			writer.writeUInt8(0)
			position.islandEncode(into: &writer)
		case .range(let start, let end):
			writer.writeUInt8(1)
			start.islandEncode(into: &writer)
			end.islandEncode(into: &writer)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 1) {
		case 0:
			self = .value(try PlottableValue(islandDecoding: &reader))
		default:
			let start = try PlottableValue(islandDecoding: &reader)
			let end = try PlottableValue(islandDecoding: &reader)
			self = .range(start: start, end: end)
		}
	}
}

// MARK: - the style vocabulary

extension ChartColor: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic:
			writer.writeUInt8(0)
		case .slot(let slot):
			writer.writeUInt8(1)
			writer.writeUInt8(slot.slotIndex)
		case .token(let token):
			writer.writeUInt8(2)
			writer.writeUInt8(token.wireIndex)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 2) {
		case 0:
			self = .automatic
		case 1:
			let start = reader.offset
			let index = try reader.readUInt8()
			guard let slot = ChartColorSlot(slotIndex: index) else {
				throw IslandCodecError(reason: .invalidEnumCase, offset: start)
			}
			self = .slot(slot)
		default:
			let start = reader.offset
			let index = try reader.readUInt8()
			guard let token = ColorToken(wireIndex: index) else {
				throw IslandCodecError(reason: .invalidEnumCase, offset: start)
			}
			self = .token(token)
		}
	}
}

extension ChartLineStyle: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeDouble(width)
		writer.writeElementCount(dash.count)
		for length in dash { writer.writeDouble(length) }
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let width = try reader.readDouble()
		let count = try reader.readElementCount()
		var dash: [Double] = []
		dash.reserveCapacity(count)
		for _ in 0 ..< count { dash.append(try reader.readDouble()) }
		self.init(width: width, dash: dash)
	}
}

extension ChartSymbolShape: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .circle: writer.writeUInt8(0)
		case .square: writer.writeUInt8(1)
		case .triangle: writer.writeUInt8(2)
		case .diamond: writer.writeUInt8(3)
		case .cross: writer.writeUInt8(4)
		case .asterisk: writer.writeUInt8(5)
		case .none: writer.writeUInt8(6)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 6) {
		case 0: self = .circle
		case 1: self = .square
		case 2: self = .triangle
		case 3: self = .diamond
		case 4: self = .cross
		case 5: self = .asterisk
		default: self = .none
		}
	}
}

extension InterpolationMethod: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .linear: writer.writeUInt8(0)
		case .catmullRom: writer.writeUInt8(1)
		case .monotone: writer.writeUInt8(2)
		case .cardinal(let tension):
			writer.writeUInt8(3)
			writer.writeDouble(tension)
		case .stepStart: writer.writeUInt8(4)
		case .stepEnd: writer.writeUInt8(5)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 5) {
		case 0: self = .linear
		case 1: self = .catmullRom
		case 2: self = .monotone
		case 3: self = .cardinal(try reader.readDouble())
		case 4: self = .stepStart
		default: self = .stepEnd
		}
	}
}

extension MarkStackingMethod: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .stacked: writer.writeUInt8(0)
		case .normalized: writer.writeUInt8(1)
		case .centered: writer.writeUInt8(2)
		case .unstacked: writer.writeUInt8(3)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 3) {
		case 0: self = .stacked
		case 1: self = .normalized
		case 2: self = .centered
		default: self = .unstacked
		}
	}
}

extension MarkDimension: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .ratio(let value):
			writer.writeUInt8(0)
			writer.writeDouble(value)
		case .fixed(let value):
			writer.writeUInt8(1)
			writer.writeDouble(value)
		case .automatic:
			writer.writeUInt8(2)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 2) {
		case 0: self = .ratio(try reader.readDouble())
		case 1: self = .fixed(try reader.readDouble())
		default: self = .automatic
		}
	}
}

extension AnnotationPosition: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic: writer.writeUInt8(0)
		case .top: writer.writeUInt8(1)
		case .bottom: writer.writeUInt8(2)
		case .leading: writer.writeUInt8(3)
		case .trailing: writer.writeUInt8(4)
		case .overlay: writer.writeUInt8(5)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 5) {
		case 0: self = .automatic
		case 1: self = .top
		case 2: self = .bottom
		case 3: self = .leading
		case 4: self = .trailing
		default: self = .overlay
		}
	}
}

extension ChartAnnotation: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeString(text)
		position.islandEncode(into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			text: try reader.readString(),
			position: try AnnotationPosition(islandDecoding: &reader)
		)
	}
}

extension ChartGradientStop: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		color.islandEncode(into: &writer)
		writer.writeDouble(opacity)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			color: try ChartColor(islandDecoding: &reader),
			opacity: try reader.readDouble()
		)
	}
}

extension ChartGradient: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeElementCount(stops.count)
		for stop in stops { stop.islandEncode(into: &writer) }
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let count = try reader.readElementCount()
		var stops: [ChartGradientStop] = []
		stops.reserveCapacity(count)
		for _ in 0 ..< count { stops.append(try ChartGradientStop(islandDecoding: &reader)) }
		self.init(stops)
	}
}

extension MarkStyle: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		color.islandEncode(into: &writer)
		writeOptionalString(series, into: &writer)
		writer.writeDouble(opacity)
		writer.writePresence(annotation != nil)
		if let annotation { annotation.islandEncode(into: &writer) }
		writeOptionalString(tooltip, into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let color = try ChartColor(islandDecoding: &reader)
		let series = try readOptionalString(&reader)
		let opacity = try reader.readDouble()
		let annotation: ChartAnnotation? = try reader.readPresence()
			? ChartAnnotation(islandDecoding: &reader)
			: nil
		let tooltip = try readOptionalString(&reader)
		self.init(color: color, series: series, opacity: opacity, annotation: annotation, tooltip: tooltip)
	}
}

// MARK: - the mark geometry

extension BarOrientation: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeUInt8(self == .vertical ? 0 : 1)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self = try readTag(&reader, upTo: 1) == 0 ? .vertical : .horizontal
	}
}

extension BarMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		orientation.islandEncode(into: &writer)
		x.islandEncode(into: &writer)
		y.islandEncode(into: &writer)
		width.islandEncode(into: &writer)
		stacking.islandEncode(into: &writer)
		writer.writeDouble(cornerRadius)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			orientation: try BarOrientation(islandDecoding: &reader),
			x: try MarkExtent(islandDecoding: &reader),
			y: try MarkExtent(islandDecoding: &reader),
			width: try MarkDimension(islandDecoding: &reader),
			stacking: try MarkStackingMethod(islandDecoding: &reader),
			cornerRadius: try reader.readDouble()
		)
	}
}

extension LineMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		x.islandEncode(into: &writer)
		y.islandEncode(into: &writer)
		interpolation.islandEncode(into: &writer)
		lineStyle.islandEncode(into: &writer)
		symbol.islandEncode(into: &writer)
		writer.writeDouble(symbolSize)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			x: try PlottableValue(islandDecoding: &reader),
			y: try PlottableValue(islandDecoding: &reader),
			interpolation: try InterpolationMethod(islandDecoding: &reader),
			lineStyle: try ChartLineStyle(islandDecoding: &reader),
			symbol: try ChartSymbolShape(islandDecoding: &reader),
			symbolSize: try reader.readDouble()
		)
	}
}

extension AreaMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		x.islandEncode(into: &writer)
		y.islandEncode(into: &writer)
		interpolation.islandEncode(into: &writer)
		stacking.islandEncode(into: &writer)
		writer.writePresence(gradient != nil)
		if let gradient { gradient.islandEncode(into: &writer) }
		symbol.islandEncode(into: &writer)
		writer.writeDouble(symbolSize)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let x = try PlottableValue(islandDecoding: &reader)
		let y = try MarkExtent(islandDecoding: &reader)
		let interpolation = try InterpolationMethod(islandDecoding: &reader)
		let stacking = try MarkStackingMethod(islandDecoding: &reader)
		let gradient: ChartGradient? = try reader.readPresence()
			? ChartGradient(islandDecoding: &reader)
			: nil
		let symbol = try ChartSymbolShape(islandDecoding: &reader)
		let symbolSize = try reader.readDouble()
		self.init(
			x: x,
			y: y,
			interpolation: interpolation,
			stacking: stacking,
			gradient: gradient,
			symbol: symbol,
			symbolSize: symbolSize
		)
	}
}

extension PointMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		x.islandEncode(into: &writer)
		y.islandEncode(into: &writer)
		symbol.islandEncode(into: &writer)
		writer.writeDouble(size)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			x: try PlottableValue(islandDecoding: &reader),
			y: try PlottableValue(islandDecoding: &reader),
			symbol: try ChartSymbolShape(islandDecoding: &reader),
			size: try reader.readDouble()
		)
	}
}

extension RectMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		x.islandEncode(into: &writer)
		y.islandEncode(into: &writer)
		writeOptionalDouble(intensity, into: &writer)
		writer.writeDouble(cornerRadius)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			x: try MarkExtent(islandDecoding: &reader),
			y: try MarkExtent(islandDecoding: &reader),
			intensity: try readOptionalDouble(&reader),
			cornerRadius: try reader.readDouble()
		)
	}
}

extension RuleLine: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .horizontal(let y):
			writer.writeUInt8(0)
			y.islandEncode(into: &writer)
		case .horizontalSegment(let y, let xStart, let xEnd):
			writer.writeUInt8(1)
			y.islandEncode(into: &writer)
			xStart.islandEncode(into: &writer)
			xEnd.islandEncode(into: &writer)
		case .vertical(let x):
			writer.writeUInt8(2)
			x.islandEncode(into: &writer)
		case .verticalSegment(let x, let yStart, let yEnd):
			writer.writeUInt8(3)
			x.islandEncode(into: &writer)
			yStart.islandEncode(into: &writer)
			yEnd.islandEncode(into: &writer)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 3) {
		case 0:
			self = .horizontal(y: try PlottableValue(islandDecoding: &reader))
		case 1:
			let y = try PlottableValue(islandDecoding: &reader)
			let xStart = try PlottableValue(islandDecoding: &reader)
			let xEnd = try PlottableValue(islandDecoding: &reader)
			self = .horizontalSegment(y: y, xStart: xStart, xEnd: xEnd)
		case 2:
			self = .vertical(x: try PlottableValue(islandDecoding: &reader))
		default:
			let x = try PlottableValue(islandDecoding: &reader)
			let yStart = try PlottableValue(islandDecoding: &reader)
			let yEnd = try PlottableValue(islandDecoding: &reader)
			self = .verticalSegment(x: x, yStart: yStart, yEnd: yEnd)
		}
	}
}

extension RuleMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		line.islandEncode(into: &writer)
		lineStyle.islandEncode(into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			line: try RuleLine(islandDecoding: &reader),
			lineStyle: try ChartLineStyle(islandDecoding: &reader)
		)
	}
}

extension SectorMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		angle.islandEncode(into: &writer)
		writer.writeString(category)
		writeOptionalDouble(innerRadiusRatio, into: &writer)
		writeOptionalDouble(angularInset, into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			angle: try PlottableValue(islandDecoding: &reader),
			category: try reader.readString(),
			innerRadiusRatio: try readOptionalDouble(&reader),
			angularInset: try readOptionalDouble(&reader)
		)
	}
}

extension RadarAxisValue: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeString(label)
		writer.writeDouble(value)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			label: try reader.readString(),
			value: try reader.readDouble()
		)
	}
}

extension RadialMarkSpec: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeDouble(value)
		writer.writeDouble(total)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			value: try reader.readDouble(),
			total: try reader.readDouble()
		)
	}
}

// MARK: - the marks

extension ChartMarkPayload: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .bar(let bar):
			writer.writeUInt8(0)
			bar.islandEncode(into: &writer)
		case .line(let line):
			writer.writeUInt8(1)
			line.islandEncode(into: &writer)
		case .area(let area):
			writer.writeUInt8(2)
			area.islandEncode(into: &writer)
		case .point(let point):
			writer.writeUInt8(3)
			point.islandEncode(into: &writer)
		case .rect(let rect):
			writer.writeUInt8(4)
			rect.islandEncode(into: &writer)
		case .rule(let rule):
			writer.writeUInt8(5)
			rule.islandEncode(into: &writer)
		case .sector(let sector):
			writer.writeUInt8(6)
			sector.islandEncode(into: &writer)
		case .radar(let axes):
			writer.writeUInt8(7)
			writer.writeElementCount(axes.count)
			for axis in axes { axis.islandEncode(into: &writer) }
		case .radial(let radial):
			writer.writeUInt8(8)
			radial.islandEncode(into: &writer)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 8) {
		case 0: self = .bar(try BarMarkSpec(islandDecoding: &reader))
		case 1: self = .line(try LineMarkSpec(islandDecoding: &reader))
		case 2: self = .area(try AreaMarkSpec(islandDecoding: &reader))
		case 3: self = .point(try PointMarkSpec(islandDecoding: &reader))
		case 4: self = .rect(try RectMarkSpec(islandDecoding: &reader))
		case 5: self = .rule(try RuleMarkSpec(islandDecoding: &reader))
		case 6: self = .sector(try SectorMarkSpec(islandDecoding: &reader))
		case 7:
			let count = try reader.readElementCount()
			var axes: [RadarAxisValue] = []
			axes.reserveCapacity(count)
			for _ in 0 ..< count { axes.append(try RadarAxisValue(islandDecoding: &reader)) }
			self = .radar(axes)
		default: self = .radial(try RadialMarkSpec(islandDecoding: &reader))
		}
	}
}

extension ChartMark: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		payload.islandEncode(into: &writer)
		style.islandEncode(into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			payload: try ChartMarkPayload(islandDecoding: &reader),
			style: try MarkStyle(islandDecoding: &reader)
		)
	}
}

// MARK: - the scales

extension ChartScaleType: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic:
			writer.writeUInt8(0)
		case .linear(let domain):
			writer.writeUInt8(1)
			writeOptionalDoubleRange(domain, into: &writer)
		case .logarithmic(let base, let domain):
			writer.writeUInt8(2)
			writer.writeDouble(base)
			writeOptionalDoubleRange(domain, into: &writer)
		case .timestamp(let domain):
			writer.writeUInt8(3)
			writeOptionalEpochRange(domain, into: &writer)
		case .categorical(let domain):
			writer.writeUInt8(4)
			writer.writePresence(domain != nil)
			if let domain {
				writer.writeElementCount(domain.count)
				for label in domain { writer.writeString(label) }
			}
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 4) {
		case 0:
			self = .automatic
		case 1:
			self = .linear(domain: try readOptionalDoubleRange(&reader))
		case 2:
			let base = try reader.readDouble()
			self = .logarithmic(base: base, domain: try readOptionalDoubleRange(&reader))
		case 3:
			self = .timestamp(domain: try readOptionalEpochRange(&reader))
		default:
			guard try reader.readPresence() else {
				self = .categorical(domain: nil)
				return
			}
			let count = try reader.readElementCount()
			var domain: [String] = []
			domain.reserveCapacity(count)
			for _ in 0 ..< count { domain.append(try reader.readString()) }
			self = .categorical(domain: domain)
		}
	}
}

// MARK: - the axes

extension AxisPosition: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic: writer.writeUInt8(0)
		case .leading: writer.writeUInt8(1)
		case .trailing: writer.writeUInt8(2)
		case .top: writer.writeUInt8(3)
		case .bottom: writer.writeUInt8(4)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 4) {
		case 0: self = .automatic
		case 1: self = .leading
		case 2: self = .trailing
		case 3: self = .top
		default: self = .bottom
		}
	}
}

extension AxisLabelFormat: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic: writer.writeUInt8(0)
		case .integer: writer.writeUInt8(1)
		case .decimal(let places):
			writer.writeUInt8(2)
			writer.writeInt(places)
		case .percent: writer.writeUInt8(3)
		case .currency(let code):
			writer.writeUInt8(4)
			writer.writeString(code)
		case .numberCompact: writer.writeUInt8(5)
		case .timestampShort: writer.writeUInt8(6)
		case .timestampMonthYear: writer.writeUInt8(7)
		case .timestampWeekday: writer.writeUInt8(8)
		case .timestampHourMinute: writer.writeUInt8(9)
		case .hidden: writer.writeUInt8(10)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 10) {
		case 0: self = .automatic
		case 1: self = .integer
		case 2: self = .decimal(try reader.readInt())
		case 3: self = .percent
		case 4: self = .currency(try reader.readString())
		case 5: self = .numberCompact
		case 6: self = .timestampShort
		case 7: self = .timestampMonthYear
		case 8: self = .timestampWeekday
		case 9: self = .timestampHourMinute
		default: self = .hidden
		}
	}
}

extension AxisConfig: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		position.islandEncode(into: &writer)
		labelFormat.islandEncode(into: &writer)
		writer.writeBool(showsGrid)
		writer.writeBool(showsTicks)
		writeOptionalString(axisLabel, into: &writer)
		writeOptionalInt(tickCount, into: &writer)
		writeOptionalDoubleArray(explicitValues, into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(
			position: try AxisPosition(islandDecoding: &reader),
			labelFormat: try AxisLabelFormat(islandDecoding: &reader),
			showsGrid: try reader.readBool(),
			showsTicks: try reader.readBool(),
			axisLabel: try readOptionalString(&reader),
			tickCount: try readOptionalInt(&reader),
			explicitValues: try readOptionalDoubleArray(&reader)
		)
	}
}

// MARK: - legend, selection, donut center

extension LegendPosition: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic: writer.writeUInt8(0)
		case .top: writer.writeUInt8(1)
		case .bottom: writer.writeUInt8(2)
		case .leading: writer.writeUInt8(3)
		case .trailing: writer.writeUInt8(4)
		case .hidden: writer.writeUInt8(5)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 5) {
		case 0: self = .automatic
		case 1: self = .top
		case 2: self = .bottom
		case 3: self = .leading
		case 4: self = .trailing
		default: self = .hidden
		}
	}
}

extension LegendConfig: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		position.islandEncode(into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.init(position: try LegendPosition(islandDecoding: &reader))
	}
}

extension ChartAxis: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeUInt8(self == .x ? 0 : 1)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self = try readTag(&reader, upTo: 1) == 0 ? .x : .y
	}
}

extension SelectionConfig: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		axis.islandEncode(into: &writer)
		writer.writePresence(value != nil)
		if let value { value.islandEncode(into: &writer) }
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let axis = try ChartAxis(islandDecoding: &reader)
		let value: Plottable? = try reader.readPresence()
			? Plottable(islandDecoding: &reader)
			: nil
		self.init(axis: axis, value: value)
	}
}

extension DonutCenterConfig: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		switch self {
		case .automatic:
			writer.writeUInt8(0)
		case .custom(let value, let label):
			writer.writeUInt8(1)
			writer.writeString(value)
			writeOptionalString(label, into: &writer)
		case .hidden:
			writer.writeUInt8(2)
		}
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		switch try readTag(&reader, upTo: 2) {
		case 0:
			self = .automatic
		case 1:
			let value = try reader.readString()
			self = .custom(value: value, label: try readOptionalString(&reader))
		default:
			self = .hidden
		}
	}
}

// MARK: - the configuration

extension ChartConfig: IslandPayloadWritable, IslandPayloadReadable, IslandPayloadEncodable, IslandPayloadDecodable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeString(title)
		xScale.islandEncode(into: &writer)
		yScale.islandEncode(into: &writer)
		xAxis.islandEncode(into: &writer)
		yAxis.islandEncode(into: &writer)
		// key-sorted: dictionary iteration order is seeded per process, so an
		// unsorted write would make the same mapping produce different bytes.
		let keys = foregroundScale.keys.sorted(by: chartWireUTF8Less)
		writer.writeElementCount(keys.count)
		for key in keys {
			writer.writeString(key)
			foregroundScale[key]?.islandEncode(into: &writer)
		}
		writeOptionalDoubleRange(xDomain, into: &writer)
		writeOptionalDoubleRange(yDomain, into: &writer)
		legend.islandEncode(into: &writer)
		writer.writePresence(selection != nil)
		if let selection { selection.islandEncode(into: &writer) }
		writeOptionalDouble(innerRadius, into: &writer)
		writeOptionalDouble(angularInset, into: &writer)
		donutCenter.islandEncode(into: &writer)
		writer.writeBool(tooltips)
		writer.writeInt(height)
		writer.writeDouble(aspectRatio)
		writer.writeBool(enablesIslandSelection)
		writeOptionalString(markHook, into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let title = try reader.readString()
		let xScale = try ChartScaleType(islandDecoding: &reader)
		let yScale = try ChartScaleType(islandDecoding: &reader)
		let xAxis = try AxisConfig(islandDecoding: &reader)
		let yAxis = try AxisConfig(islandDecoding: &reader)
		let mapCount = try reader.readElementCount()
		var foregroundScale: [String: ChartColor] = [:]
		foregroundScale.reserveCapacity(mapCount)
		for _ in 0 ..< mapCount {
			let key = try reader.readString()
			foregroundScale[key] = try ChartColor(islandDecoding: &reader)
		}
		let xDomain = try readOptionalDoubleRange(&reader)
		let yDomain = try readOptionalDoubleRange(&reader)
		let legend = try LegendConfig(islandDecoding: &reader)
		let selection: SelectionConfig? = try reader.readPresence()
			? SelectionConfig(islandDecoding: &reader)
			: nil
		let innerRadius = try readOptionalDouble(&reader)
		let angularInset = try readOptionalDouble(&reader)
		let donutCenter = try DonutCenterConfig(islandDecoding: &reader)
		let tooltips = try reader.readBool()
		let height = try reader.readInt()
		let aspectRatio = try reader.readDouble()
		let enablesIslandSelection = try reader.readBool()
		let markHook = try readOptionalString(&reader)
		self.init(
			title: title,
			xScale: xScale,
			yScale: yScale,
			xAxis: xAxis,
			yAxis: yAxis,
			foregroundScale: foregroundScale,
			xDomain: xDomain,
			yDomain: yDomain,
			legend: legend,
			selection: selection,
			innerRadius: innerRadius,
			angularInset: angularInset,
			donutCenter: donutCenter,
			tooltips: tooltips,
			height: height,
			aspectRatio: aspectRatio,
			enablesIslandSelection: enablesIslandSelection,
			markHook: markHook
		)
	}
}

// MARK: - the declaration

extension ChartSpec: IslandPayloadEncodable, IslandPayloadDecodable, IslandPayloadWritable, IslandPayloadReadable {
	public func islandEncode(into writer: inout IslandWriter) {
		writer.writeElementCount(marks.count)
		for mark in marks { mark.islandEncode(into: &writer) }
		config.islandEncode(into: &writer)
		writeOptionalString(id, into: &writer)
		writeOptionalString(ariaLabel, into: &writer)
	}

	public init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		let markCount = try reader.readElementCount()
		var marks: [ChartMark] = []
		marks.reserveCapacity(markCount)
		for _ in 0 ..< markCount { marks.append(try ChartMark(islandDecoding: &reader)) }
		let config = try ChartConfig(islandDecoding: &reader)
		let id = try readOptionalString(&reader)
		let ariaLabel = try readOptionalString(&reader)
		self.init(marks, config: config, id: id, ariaLabel: ariaLabel)
	}
}
