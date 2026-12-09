import Testing
@testable import WebUIServer
import WebUICanvaWorkspace
import WebUISync
import WebUIWire
import WebUI

// the n4a proof: the two new wire modules and the consolidation that moved the
// tree's byte, hex, json-quote and math helpers onto them.
//
// the vectors are fixed, not derived from the implementation: the trigonometric
// answers come from libm's published values, the decimal answers from the
// double's stored bits, and every byte layout is spelled out beside the helper
// that writes it. `ChartScaleEngineTests` keeps its own libm diff — this file's
// job is the new surface and the one behaviour change (presence endianness).

// MARK: - math

@Suite("webui math")
struct WebUIMathTests {

	@Test("squareRoot matches the published vectors")
	func squareRootVectors() {
		#expect(WebUIMath.squareRoot(0) == 0)
		#expect(WebUIMath.squareRoot(1) == 1)
		#expect(WebUIMath.squareRoot(4) == 2)
		#expect(WebUIMath.squareRoot(1e6) == 1000)
		#expect(near(WebUIMath.squareRoot(2), 1.4142135623730951, within: 1e-15))
		#expect(near(WebUIMath.squareRoot(1e-12), 1e-6, within: 1e-15))
		#expect(near(WebUIMath.squareRoot(1.2345e10), 111_108.055_513_540_52, within: 1e-8))
	}

	@Test("squareRoot documents its out-of-domain answers")
	func squareRootDomainEdges() {
		#expect(WebUIMath.squareRoot(.nan).isNaN)
		#expect(WebUIMath.squareRoot(-1).isNaN)
		#expect(WebUIMath.squareRoot(-.infinity).isNaN)
		#expect(WebUIMath.squareRoot(.infinity) == .infinity)
		#expect(WebUIMath.squareRoot(-0).isZero)
		#expect(WebUIMath.squareRoot(-0).sign == .plus)
	}

	@Test("squareRoot lifts a subnormal before iterating")
	func squareRootSubnormal() {
		let root = WebUIMath.squareRoot(Double.leastNonzeroMagnitude)
		#expect(root > 0)
		#expect(near(root, 2.222_758_749_485_077_5e-162, within: 1e-15))
	}

	@Test("power matches the published vectors")
	func powerVectors() {
		#expect(WebUIMath.power(2, 10) == 1024)
		#expect(near(WebUIMath.power(9, 0.5), 3, within: 1e-15))
		#expect(near(WebUIMath.power(10, 3), 1000, within: 1e-12))
		#expect(near(WebUIMath.power(2.718_281_828_459_045, 1), 2.718_281_828_459_045, within: 1e-15))
	}

	@Test("power documents its out-of-domain answers")
	func powerDomainEdges() {
		#expect(WebUIMath.power(0, 0) == 1)
		#expect(WebUIMath.power(0, 3).isZero)
		#expect(WebUIMath.power(0, -1) == .infinity)
		#expect(WebUIMath.power(-2, 0.5).isNaN)
		#expect(WebUIMath.power(.nan, 2).isNaN)
		#expect(WebUIMath.power(2, .nan).isNaN)
	}

	@Test("sine matches the published vectors")
	func sineVectors() {
		#expect(WebUIMath.sine(0) == 0)
		#expect(near(WebUIMath.sine(Double.pi / 6), 0.5, within: 1e-15))
		#expect(near(WebUIMath.sine(Double.pi / 2), 1, within: 1e-15))
		#expect(near(WebUIMath.sine(Double.pi), 0, within: 1e-15))
		#expect(near(WebUIMath.sine(3 * Double.pi / 2), -1, within: 1e-15))
		#expect(near(WebUIMath.sine(-Double.pi / 2), -1, within: 1e-15))
		#expect(WebUIMath.sine(.nan).isNaN)
		#expect(WebUIMath.sine(.infinity).isNaN)
	}

	@Test("sine reduces a full turn without drifting")
	func sinePeriodicReduction() {
		let base = WebUIMath.sine(0.5)
		#expect(near(WebUIMath.sine(2 * Double.pi + 0.5), base, within: 1e-15))
		#expect(near(WebUIMath.sine(4 * Double.pi + 0.5), base, within: 1e-14))
		#expect(near(WebUIMath.sine(-2 * Double.pi + 0.5), base, within: 1e-14))
	}

	@Test("cosine matches the published vectors")
	func cosineVectors() {
		#expect(near(WebUIMath.cosine(0), 1, within: 1e-15))
		#expect(near(WebUIMath.cosine(Double.pi / 3), 0.5, within: 1e-15))
		#expect(near(WebUIMath.cosine(Double.pi / 2), 0, within: 1e-15))
		#expect(near(WebUIMath.cosine(Double.pi), -1, within: 1e-15))
		#expect(WebUIMath.cosine(.nan).isNaN)
	}

	@Test("tangent is the quotient of the two series")
	func tangentVectors() {
		#expect(WebUIMath.tangent(0) == 0)
		#expect(near(WebUIMath.tangent(Double.pi / 4), 1, within: 1e-15))
		#expect(near(WebUIMath.tangent(-Double.pi / 4), -1, within: 1e-15))
		// the reduced series reaches an exact zero cosine at π/2, so the pole
		// is the IEEE infinity rather than a huge finite quotient.
		#expect(WebUIMath.tangent(Double.pi / 2) == .infinity)
		#expect(WebUIMath.tangent(.nan).isNaN)
	}

	@Test("arcTangent2 picks the quadrant from both signs")
	func arcTangent2Quadrants() {
		#expect(WebUIMath.arcTangent2(0, 1) == 0)
		#expect(near(WebUIMath.arcTangent2(1, 1), Double.pi / 4, within: 1e-15))
		#expect(near(WebUIMath.arcTangent2(1, -1), 3 * Double.pi / 4, within: 1e-15))
		#expect(near(WebUIMath.arcTangent2(-1, -1), -3 * Double.pi / 4, within: 1e-15))
		#expect(near(WebUIMath.arcTangent2(1, 0), Double.pi / 2, within: 1e-15))
		#expect(near(WebUIMath.arcTangent2(-1, 0), -Double.pi / 2, within: 1e-15))
		#expect(WebUIMath.arcTangent2(0, 0) == 0)
		#expect(WebUIMath.arcTangent2(.nan, 1).isNaN)
	}

	@Test("exponential matches the published vectors and limits")
	func exponentialVectors() {
		#expect(WebUIMath.exponential(0) == 1)
		#expect(near(WebUIMath.exponential(1), 2.718_281_828_459_045, within: 1e-14))
		#expect(near(WebUIMath.exponential(-1), 0.367_879_441_171_442_33, within: 1e-14))
		#expect(WebUIMath.exponential(710) == .infinity)
		#expect(WebUIMath.exponential(-746) == 0)
		#expect(WebUIMath.exponential(.nan).isNaN)
		#expect(WebUIMath.exponential(-.infinity) == 0)
	}

	@Test("logarithm matches the published vectors and limits")
	func logarithmVectors() {
		#expect(WebUIMath.logarithm(1) == 0)
		#expect(near(WebUIMath.logarithm(2.718_281_828_459_045), 1, within: 1e-14))
		#expect(near(WebUIMath.logarithm(10), 2.302_585_092_994_046, within: 1e-14))
		#expect(near(WebUIMath.logarithm(1e-9), -20.723_265_836_946_41, within: 1e-13))
		#expect(WebUIMath.logarithm(0) == -.infinity)
		#expect(WebUIMath.logarithm(-1).isNaN)
		#expect(WebUIMath.logarithm(.infinity) == .infinity)
		#expect(WebUIMath.logarithm(.nan).isNaN)
	}

	private func near(_ value: Double, _ expected: Double, within epsilon: Double) -> Bool {
		abs(value - expected) <= epsilon
	}
}

// MARK: - number formatting

@Suite("number format")
struct NumberFormatTests {

	@Test("fixed rounds ties to even")
	func fixedRoundsTiesToEven() {
		#expect(NumberFormat.fixed(0.125, decimals: 2) == "0.12")
		#expect(NumberFormat.fixed(0.375, decimals: 2) == "0.38")
		#expect(NumberFormat.fixed(2.5, decimals: 0) == "2")
		#expect(NumberFormat.fixed(3.5, decimals: 0) == "4")
		#expect(NumberFormat.fixed(-2.5, decimals: 0) == "-2")
	}

	@Test("fixed rounds the exact binary value")
	func fixedUsesExactBinaryDigits() {
		#expect(NumberFormat.fixed(1.05, decimals: 2) == "1.05")
		#expect(NumberFormat.fixed(2.675, decimals: 2) == "2.67")
		#expect(NumberFormat.fixed(1.005, decimals: 2) == "1.00")
		#expect(NumberFormat.fixed(1234.5678, decimals: 2) == "1234.57")
		#expect(NumberFormat.fixed(1000, decimals: 0) == "1000")
	}

	@Test("fixed drops a negative zero and keeps a real sign")
	func fixedDropsNegativeZero() {
		#expect(NumberFormat.fixed(-0.001, decimals: 2) == "0.00")
		#expect(NumberFormat.fixed(-0.001, decimals: 0) == "0")
		#expect(NumberFormat.fixed(-1.25, decimals: 1) == "-1.2")
		#expect(NumberFormat.fixed(Double.leastNonzeroMagnitude, decimals: 0) == "0")
	}

	@Test("fixed clamps the requested decimals")
	func fixedClampsDecimals() {
		#expect(NumberFormat.fixed(1.5, decimals: -3) == "2")
		#expect(NumberFormat.fixed(1.5, decimals: 40) == "1.5")
		#expect(NumberFormat.fixed(2, decimals: 0) == "2")
	}

	@Test("fixed spells the non-finite values")
	func fixedNonFinite() {
		#expect(NumberFormat.fixed(.nan, decimals: 2) == "nan")
		#expect(NumberFormat.fixed(.infinity, decimals: 2) == "inf")
		#expect(NumberFormat.fixed(-.infinity, decimals: 2) == "-inf")
	}

	@Test("fixed falls back beyond the 64-bit scaled range")
	func fixedFallsBackBeyondUInt64Range() {
		#expect(NumberFormat.fixed(1e20, decimals: 2) == "1e+20")
		#expect(NumberFormat.fixed(1.2345678901234567, decimals: 40) == "1.2345678901234567")
	}

	@Test("grouped inserts a comma every three integer digits")
	func groupedInsertsSeparators() {
		#expect(NumberFormat.grouped(1_234_567.89, decimals: 2) == "1,234,567.89")
		#expect(NumberFormat.grouped(-1234.5, decimals: 1) == "-1,234.5")
		#expect(NumberFormat.grouped(999, decimals: 0) == "999")
		#expect(NumberFormat.grouped(1000, decimals: 0) == "1,000")
	}

	@Test("grouped leaves a non-decimal spelling alone")
	func groupedLeavesNonDecimalAlone() {
		#expect(NumberFormat.grouped(.nan, decimals: 2) == "nan")
		#expect(NumberFormat.grouped(1e20, decimals: 2) == "1e+20")
		#expect(NumberFormat.grouped(0, decimals: 2) == "0.00")
	}

	@Test("percent scales by one hundred")
	func percentScalesByHundred() {
		#expect(NumberFormat.percent(0.1234, decimals: 2) == "12.34%")
		#expect(NumberFormat.percent(1, decimals: 0) == "100%")
		#expect(NumberFormat.percent(-0.5, decimals: 0) == "-50%")
		#expect(NumberFormat.percent(0.005, decimals: 2) == "0.50%")
	}

	@Test("scientific normalizes the mantissa")
	func scientificNormalizesMantissa() {
		#expect(NumberFormat.scientific(123_456, decimals: 2) == "1.23e+05")
		#expect(NumberFormat.scientific(0.000_123_4, decimals: 2) == "1.23e-04")
		#expect(NumberFormat.scientific(9.996, decimals: 2) == "1.00e+01")
		#expect(NumberFormat.scientific(1.5, decimals: 1) == "1.5e+00")
	}

	@Test("scientific rounds the mantissa half to even and handles edges")
	func scientificCarryAndEdges() {
		#expect(NumberFormat.scientific(1250, decimals: 1) == "1.2e+03")
		#expect(NumberFormat.scientific(1350, decimals: 1) == "1.4e+03")
		#expect(NumberFormat.scientific(0, decimals: 2) == "0.00e+00")
		#expect(NumberFormat.scientific(-0, decimals: 2) == "0.00e+00")
		#expect(NumberFormat.scientific(1, decimals: 0) == "1e+00")
		#expect(NumberFormat.scientific(12_345, decimals: 0) == "1e+04")
		#expect(NumberFormat.scientific(.nan, decimals: 2) == "nan")
		#expect(NumberFormat.scientific(-.infinity, decimals: 2) == "-inf")
	}

	@Test("rounded and fixed agree on the plain decimal")
	func roundedMatchesFixed() {
		#expect(NumberFormat.rounded(1234.5678, decimals: 2) == 1234.57)
		#expect(NumberFormat.fixed(1234.5678, decimals: 2) == "1234.57")
		#expect(NumberFormat.rounded(.infinity, decimals: 2) == .infinity)
	}
}

// MARK: - byte codec

@Suite("byte codec and cursor")
struct ByteCodecTests {

	@Test("the growing writer and reader round-trip big-endian")
	func writerReaderRoundTripBigEndian() throws {
		var writer = ByteWriter()
		writer.writeUInt8(0xAB)
		writer.writeUInt16(0xBEEF)
		writer.writeUInt32(0x0102_0304)
		writer.writeUInt64(0x0102_0304_0506_0708)
		writer.writeFloat32(1.5)
		writer.writeBool(true)
		#expect(writer.bytes == [
			0xAB, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04,
			0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
			0x3F, 0xC0, 0x00, 0x00, 0x01,
		])
		var reader = ByteReader(writer.bytes)
		#expect(try reader.readUInt8() == 0xAB)
		#expect(try reader.readUInt16() == 0xBEEF)
		#expect(try reader.readUInt32() == 0x0102_0304)
		#expect(try reader.readUInt64() == 0x0102_0304_0506_0708)
		#expect(try reader.readFloat32() == 1.5)
		#expect(try reader.readBool())
		#expect(reader.finish())
	}

	@Test("the growing writer and reader round-trip little-endian")
	func writerReaderRoundTripLittleEndian() throws {
		var writer = ByteWriter(order: .little)
		writer.writeUInt32(0x0102_0304)
		#expect(writer.bytes == [0x04, 0x03, 0x02, 0x01])
		var reader = ByteReader(writer.bytes, order: .little)
		#expect(try reader.readUInt32() == 0x0102_0304)
	}

	@Test("the in-place primitives write and read the house bytes")
	func inPlacePrimitivesRoundTrip() {
		var bytes: [UInt8] = []
		ByteCodec.appendUInt16(0xBEEF, into: &bytes)
		ByteCodec.appendUInt32(0x0102_0304, into: &bytes)
		ByteCodec.appendUInt64(0x0102_0304_0506_0708, into: &bytes)
		ByteCodec.appendFloat32(1.5, into: &bytes)
		#expect(bytes == [
			0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04,
			0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
			0x3F, 0xC0, 0x00, 0x00,
		])
		#expect(ByteCodec.readUInt16(bytes, at: 0) == 0xBEEF)
		#expect(ByteCodec.readUInt32(bytes, at: 2) == 0x0102_0304)
		#expect(ByteCodec.readUInt64(bytes, at: 6) == 0x0102_0304_0506_0708)
		#expect(ByteCodec.readFloat32(bytes, at: 14) == 1.5)
	}

	@Test("a capacity cursor hands back exactly the bytes it fills")
	func cursorExactFit() {
		var cursor = ByteCursor(capacity: 8)
		cursor.writeUInt32(0x0102_0304)
		cursor.writeUInt32(0x0506_0708)
		#expect(cursor.count == 8)
		#expect(cursor.isFull)
		#expect(cursor.remaining == 0)
		#expect(cursor.bytes == [1, 2, 3, 4, 5, 6, 7, 8])
	}

	@Test("a capacity cursor drops a write past its end")
	func cursorOneByteShort() {
		var cursor = ByteCursor(capacity: 3)
		cursor.writeUInt32(0x0102_0304)
		#expect(cursor.count == 3)
		#expect(cursor.bytes == [1, 2, 3])
	}

	@Test("a zero-capacity cursor writes nothing")
	func cursorZeroCapacity() {
		var cursor = ByteCursor(capacity: 0)
		cursor.writeUInt32(0x0102_0304)
		#expect(cursor.count == 0)
		#expect(cursor.bytes.isEmpty)
		#expect(cursor.isFull)
	}

	@Test("a capacity cursor honours the little order")
	func cursorLittleEndian() {
		var cursor = ByteCursor(capacity: 4, order: .little)
		cursor.writeUInt32(0x0102_0304)
		#expect(cursor.bytes == [4, 3, 2, 1])
	}

	@Test("hex round-trips every byte value")
	func hexRoundTripsEveryByte() {
		for value in 0...255 {
			let byte = UInt8(value)
			let text = HexCodec.encode([byte])
			#expect(text.count == 2)
			#expect(HexCodec.decode(text) == [byte])
		}
		#expect(HexCodec.encode(UInt64.max) == "ffffffffffffffff")
		#expect(HexCodec.encode(UInt64(0)) == "0000000000000000")
		#expect(HexCodec.encode([0x00, 0x0F, 0xFF]) == "000fff")
	}

	@Test("hex rejects a malformed string")
	func hexRejectsMalformed() {
		#expect(HexCodec.decode("0") == nil)
		#expect(HexCodec.decode("zz") == nil)
		#expect(HexCodec.decode("0g") == nil)
		#expect(HexCodec.decode("00FF") == [0x00, 0xFF])
		#expect(HexCodec.decode("") == [])
		#expect(HexCodec.nibble(0x37) == 7)
		#expect(HexCodec.nibble(0x66) == 15)
		#expect(HexCodec.nibble(0x47) == nil)
	}
}

// MARK: - json string

@Suite("json string")
struct JSONStringTests {

	@Test("quote escapes the named controls")
	func quoteEscapesNamedControls() {
		#expect(JSONString.quote("a\"b\\c\nd\re\tf") == "\"a\\\"b\\\\c\\nd\\re\\tf\"")
	}

	@Test("quote escapes every other control as lowercase hex")
	func quoteEscapesOtherControls() {
		#expect(JSONString.quote("\u{01}\u{1F}\u{00}") == "\"\\u0001\\u001f\\u0000\"")
		#expect(JSONString.quote("\u{0B}") == "\"\\u000b\"")
	}

	@Test("quote leaves unicode and the solidus verbatim")
	func quoteLeavesUnicodeVerbatim() {
		#expect(JSONString.quote("é/'😀\u{7F}") == "\"é/'😀\u{7F}\"")
	}

	@Test("quote spells the empty string as two quotes")
	func quoteEmptyString() {
		#expect(JSONString.quote("") == "\"\"")
	}
}

// MARK: - consolidated wire helpers

@Suite("consolidated wire helpers")
struct WireConsolidationTests {

	@Test("the WUI2 header round-trips its sixteen bytes")
	func wsBinaryHeaderRoundTrips() {
		let header = WSBinaryHeader(
			lane: .durableOp,
			roomID: 0x0102_0304,
			seq: 0x0102_0304_0506_0708
		)
		#expect(header.encoded == [2, 0, 0, 0, 1, 2, 3, 4, 1, 2, 3, 4, 5, 6, 7, 8])
		let decoded = WSBinaryHeader.decode(header.encoded)
		#expect(decoded == header)
		let presence = WSBinaryFrame.presence(roomID: 9, peerID: 0x1122_3344, seq: 0)
		#expect(presence.presencePeerID == 0x1122_3344)
		#expect(WSBinaryFrame.decode(presence.encoded)?.presencePeerID == 0x1122_3344)
	}

	@Test("a state vector round-trips canonically")
	func stateVectorRoundTrips() {
		let vector = StateVector([3: 5, 1: 2])
		#expect(vector.encoded == [
			0, 0, 0, 2,
			0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2,
			0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 5,
		])
		#expect(StateVector.decode(vector.encoded) == vector)
		#expect(StateVector.decode([0, 0, 0]) == nil)
	}

	@Test("an HLC round-trips its sixteen big-endian bytes")
	func hlcRoundTrips() {
		let stamp = HLC(epochSeconds: 1, counter: 2, peerID: 3)
		#expect(stamp.encoded == [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 3])
		#expect(HLC.decode(stamp.encoded) == stamp)
		#expect(HLC.decode([0, 0, 0]) == nil)
	}

	@Test("a canva sync record round-trips its thirty-eight bytes")
	func canvaSyncRecordRoundTrips() {
		let record = CanvaSyncRecord(
			op: CanvaSyncOp(
				shapeID: 0x0102_0304,
				pose: CanvaPose(x: 1.5, y: -2.25, rotation: 0.5, scale: 1)
			),
			stamp: HLC(epochSeconds: 5, counter: 6, peerID: 7)
		)
		let encoded = record.encoded
		#expect(encoded.count == CanvaSyncRecord.payloadByteCount)
		#expect(encoded[0] == 1)
		#expect(encoded[1] == 0)
		#expect(Array(encoded[2..<6]) == [1, 2, 3, 4])
		#expect(Array(encoded[6..<10]) == [0x3F, 0xC0, 0x00, 0x00])
		#expect(CanvaSyncRecord(payload: encoded) == record)
	}

	@Test("a coalesced WAL batch is one pre-sized cursor of length-prefixed frames")
	func walRecordLayoutRoundTrips() {
		let frames: [[UInt8]] = [[1, 2, 3], [], [9, 8]]
		var capacity = 0
		for frame in frames { capacity += 4 + frame.count }
		#expect(capacity == 17)
		var cursor = ByteCursor(capacity: capacity)
		for frame in frames {
			cursor.writeUInt32(UInt32(frame.count))
			cursor.writeRawBytes(frame)
		}
		#expect(cursor.count == capacity)
		let bytes = cursor.bytes
		#expect(ByteCodec.readUInt32(bytes, at: 0) == 3)
		#expect(Array(bytes[4..<7]) == [1, 2, 3])
		#expect(ByteCodec.readUInt32(bytes, at: 7) == 0)
		#expect(ByteCodec.readUInt32(bytes, at: 11) == 2)
		#expect(Array(bytes[15..<17]) == [9, 8])
	}

	@Test("presence floats go out in the peer's byte order, not the host's")
	func presencePayloadIsBigEndian() async {
		let backplane = InMemoryPubSubBackplane()
		let beacon = PresenceBeacon(backplane: backplane, clock: ManualRoomClock())
		let stream = await backplane.subscribe(roomID: "room")
		await beacon.update(roomID: "room", peerID: 7, x: 1.5, y: -2.25)
		await beacon.broadcastTick()
		var frame: [UInt8] = []
		for await candidate in stream {
			frame = candidate
			break
		}
		#expect(frame.count == 16 + 20)
		let payload = Array(frame.dropFirst(16))
		// the js peer reads with `new DataView(buffer).getFloat32(offset, false)`,
		// which is big-endian; `RoomHub.readFloat` decodes the same order.
		#expect(Array(payload[0..<4]) == [0, 0, 0, 7])
		#expect(Array(payload[4..<8]) == [0x3F, 0xC0, 0x00, 0x00])       // 1.5
		#expect(Array(payload[8..<12]) == [0xC0, 0x10, 0x00, 0x00])     // -2.25
		#expect(ByteCodec.readFloat32(payload, at: 4) == 1.5)
		#expect(ByteCodec.readFloat32(payload, at: 8) == -2.25)
		// the old double swap wrote these bytes instead; the pin names the bug.
		#expect(Array(payload[4..<8]) != [0x00, 0x00, 0xC0, 0x3F])
		#expect(Array(payload[8..<12]) != [0x00, 0x00, 0x10, 0xC0])
	}

	@Test("a presence payload carries the selection count, ids and stamp")
	func presencePayloadCarriesSelectionAndStamp() async {
		let backplane = InMemoryPubSubBackplane()
		let beacon = PresenceBeacon(backplane: backplane, clock: ManualRoomClock())
		let stream = await backplane.subscribe(roomID: "room")
		await beacon.update(
			roomID: "room",
			peerID: 0x0A0B_0C0D,
			x: 0,
			y: 0,
			selection: [9, 11],
			stamp: 0x0102_0304
		)
		await beacon.broadcastTick()
		var frame: [UInt8] = []
		for await candidate in stream {
			frame = candidate
			break
		}
		let payload = Array(frame.dropFirst(16))
		#expect(ByteCodec.readUInt32(payload, at: 0) == 0x0A0B_0C0D)
		#expect(ByteCodec.readUInt32(payload, at: 12) == 2)
		#expect(ByteCodec.readUInt32(payload, at: 16) == 9)
		#expect(ByteCodec.readUInt32(payload, at: 20) == 11)
		#expect(ByteCodec.readUInt32(payload, at: 24) == 0x0102_0304)
	}

	@Test("percent decoding accepts both hex cases through the shared nibble")
	func percentDecodeAcceptsBothCases() {
		#expect(percentDecode("%41%42%6a%4A") == "ABjJ")
		#expect(percentDecode("a+b") == "a b")
		#expect(percentDecode("%zz") == "%zz")
		#expect(percentDecode("plain") == "plain")
	}

	@Test("the consolidated quoters emit the shared encoder's bytes")
	func quotersShareTheWireEncoder() {
		#expect(islandArgsJSON("a\"b\n") == "{\"input\":\"a\\\"b\\n\"}")
		let config = RuntimeConfig(buildStamp: "a\"b")
		#expect(config.encodedJSON() == "{\"buildStamp\":\"a\\\"b\"}")
	}
}
