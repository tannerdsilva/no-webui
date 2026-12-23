import Foundation
import Testing
import WebUIClientRuntime
import WebUIWire

// N1b: the binary host event, the host sink, the empty action and the payload
// schema word. these are the four contract pieces the client platform rests on
// — a channel-typed event the engine can write without json, a sink an island
// draws through on the host, a default action that keeps a reducer-less island
// conforming, and a frame header that lets a page and a cached artifact
// disagree about a payload layout without decoding garbage.
//
// the conformers here are local to this file on purpose: the wire is about the
// shape of the contract, not about any particular fixture.

// MARK: - conformers

/// a typed payload for the envelope tests: one u32, so the frame's payload is
/// four bytes and the header can be checked field by field.
private struct SchemaProbe: IslandPayloadEncodable, IslandPayloadDecodable,
	IslandPayloadWritable, IslandPayloadReadable, Equatable
{
	var value: UInt32

	init(value: UInt32) {
		self.value = value
	}

	func islandEncode(into writer: inout IslandWriter) {
		writer.writeUInt32(value)
	}

	init(islandDecoding reader: inout IslandReader) throws(IslandCodecError) {
		self.value = try reader.readUInt32()
	}
}

/// an island whose one host event steps a counter and whose render asks the
/// host to flush a surface: both doors the rig drives, in one conformer.
private struct RigIsland: InteractiveIsland {
	static let name = "rig-probe"

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state.count)\">\(state.count)</b>")).viewNode
	}

	static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {
		if case .timer = event { state.count += 1 }
	}

	static func render(_ state: State, host: inout some HostSink) {
		_ = host.flushSurface(nil, length: 0)
	}
}

/// an island that names no action at all: `Action` takes its `Never` default,
/// and both the reducer and the action door are inert.
private struct InertIsland: InteractiveIsland {
	static let name = "inert"
	typealias State = Int

	static func initialState(from input: String) -> Int { 0 }

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<i>\(state)</i>")).viewNode
	}
}

/// an interactive island that also answers the generic compute door.
private struct WorkerIsland: InteractiveIsland, WorkerCompute {
	static let name = "worker-probe"
	typealias State = Int

	static func initialState(from input: String) -> Int { 0 }

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<u>\(state)</u>")).viewNode
	}

	/// reverse the request, so the answer is visibly derived from it.
	static func compute(_ request: [UInt8]) -> [UInt8] {
		Array(request.reversed())
	}
}

// MARK: - the suite

@Suite("interactive island host")
struct InteractiveIslandHostTests {
	// MARK: the channel table

	@Test("the fifteen channels keep their pinned wire numbers")
	func channelsKeepTheirWireNumbers() {
		#expect(EventChannel.allCases.count == 15)
		#expect(EventChannel.allCases.map(\.rawValue) == (1 ... 15).map { Int32($0) })
		#expect(EventChannel.pointer.rawValue == 1)
		#expect(EventChannel.action.rawValue == 8)
		#expect(EventChannel.imageReply.rawValue == 15)
	}

	@Test("every channel round-trips through encode and decode")
	func everyChannelRoundTrips() {
		let events: [HostEvent] = [
			.pointer(PointerSample(
				x: 12.5,
				y: -3.25,
				pressure: 0.75,
				kind: .touch,
				phase: .move,
				pointerID: 7,
				buttons: 0x01
			)),
			.wheel(dx: 1.5, dy: -2.5, deltaMode: 1, modifiers: 0x04),
			.key(key: "a", code: "KeyA", phase: 0, modifiers: 0x02, isRepeat: true),
			.ime(kind: 2, text: "入力", x: 10, y: 20, width: 30, height: 40),
			.clipboard(mime: "text/plain", bytes: [1, 2, 3]),
			.resize(width: 800, height: 600, dpr: 2),
			.a11y(bytes: [9, 8, 7]),
			.action(region: "r1", action: "counter~increment", value: nil),
			.linkFrame(bytes: [0x57, 0x55, 0x49, 0x32]),
			.logReplay(request: 3, origin: 7, bytes: [4, 5]),
			.blobReply(request: 9, ok: true, bytes: [6]),
			.workerReply(request: 11, ok: false, bytes: []),
			.timer(slot: -1),
			.fileReply(request: 12, ok: true, name: "a.txt", bytes: [13, 14]),
			.imageReply(request: 15, ok: true, handle: 16, width: 640, height: 480),
		]

		// the event order is the channel order, so one loop covers all fifteen
		#expect(events.map(\.channel) == EventChannel.allCases)

		for event in events {
			let bytes = event.encode()
			#expect(HostEvent.decode(channel: event.channel, bytes: bytes) == event, "\(event.channel) did not round-trip")
			#expect(HostEvent.decode(channel: event.channel, bytes: bytes[...]) == event, "\(event.channel) did not round-trip from a slice")
			let fromBuffer = bytes.withUnsafeBytes { raw in
				HostEvent.decode(channel: event.channel, bytes: raw)
			}
			#expect(fromBuffer == event, "\(event.channel) did not round-trip from a raw buffer")
		}
	}

	@Test("the action payload carries an optional value")
	func actionCarriesAnOptionalValue() {
		for value in [nil, "", "hello world", "ünïcode"] as [String?] {
			let event = HostEvent.action(region: "r", action: "family~verb", value: value)
			#expect(HostEvent.decode(channel: .action, bytes: event.encode()) == event)
		}
	}

	// MARK: malformed payloads

	@Test("a truncated payload, a trailing byte and an empty payload all decode to nil")
	func malformedPayloadsDecodeToNil() {
		let bytes = HostEvent.timer(slot: 42).encode()
		#expect(bytes.count == 4)
		#expect(HostEvent.decode(channel: .timer, bytes: Array(bytes.dropLast())) == nil)
		#expect(HostEvent.decode(channel: .timer, bytes: bytes + [0]) == nil)
		#expect(HostEvent.decode(channel: .timer, bytes: []) == nil)
		#expect(HostEvent.decode(channel: .timer, pointer: nil, length: 4) == nil)

		// a pointer sample whose kind byte names no case: x/y/pressure are
		// bytes 0-11, so the kind sits at 12
		var sample = HostEvent
			.pointer(PointerSample(x: 0, y: 0, pressure: 0, kind: .mouse, phase: .down, pointerID: 0, buttons: 0))
			.encode()
		#expect(sample.count == 19)
		sample[12] = 9
		#expect(HostEvent.decode(channel: .pointer, bytes: sample) == nil)
	}

	// MARK: the schema word

	@Test("the envelope's schema word gates the payload it describes")
	func schemaVersionGatesTheFrame() {
		let probe = SchemaProbe(value: 7)
		let versioned = IslandEnvelope.encode(probe, schemaVersion: 2)

		// the header's schema word is bytes 6..7, big-endian
		let header = Data(base64Encoded: versioned)
		#expect(header?[6] == 0)
		#expect(header?[7] == 2)

		let matching: SchemaProbe? = IslandEnvelope.decode(versioned, expecting: 2)
		#expect(matching == probe)
		let mismatched: SchemaProbe? = IslandEnvelope.decode(versioned, expecting: 1)
		#expect(mismatched == nil)
		let unversioned: SchemaProbe? = IslandEnvelope.decode(versioned)
		#expect(unversioned == probe)

		// a legacy frame (schema 0) matches a `0` or `nil` expectation only
		let legacy = IslandEnvelope.encode(probe)
		let legacyHeader = Data(base64Encoded: legacy)
		#expect(legacyHeader?[6] == 0)
		#expect(legacyHeader?[7] == 0)
		let legacyAny: SchemaProbe? = IslandEnvelope.decode(legacy, expecting: nil)
		#expect(legacyAny == probe)
		let legacyZero: SchemaProbe? = IslandEnvelope.decode(legacy, expecting: 0)
		#expect(legacyZero == probe)
		let legacyNewer: SchemaProbe? = IslandEnvelope.decode(legacy, expecting: 1)
		#expect(legacyNewer == nil)

		// the mount door forwards the expectation
		let args = "{\"frame\":\"\(versioned)\"}"
		let mounted: (payload: SchemaProbe, width: Int?)? = IslandEnvelope.decodeMount(args, expecting: 2)
		#expect(mounted?.payload == probe)
		let refused: (payload: SchemaProbe, width: Int?)? = IslandEnvelope.decodeMount(args, expecting: 1)
		#expect(refused == nil)
	}

	@Test("a declared length at or above Int32.max decodes as nil without trapping")
	func declaredLengthHighBitRefused() {
		// 'WUI1' + version 1 + schema 0 + declared 0xFFFFFFFF (12 header bytes, no
		// payload). the bounds check compares UInt32 before any Int conversion, so
		// a wasm32 island (32-bit Int) cannot trap on the length word.
		var bytes: [UInt8] = [0x57, 0x55, 0x49, 0x31, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF]
		let maxRefused: SchemaProbe? = IslandEnvelope.decode(Data(bytes).base64EncodedString())
		#expect(maxRefused == nil)
		bytes[8] = 0x00
		bytes[9] = 0x00
		bytes[10] = 0x00
		bytes[11] = 0x80
		let highRefused: SchemaProbe? = IslandEnvelope.decode(Data(bytes).base64EncodedString())
		#expect(highRefused == nil)
		let mounted: (payload: SchemaProbe, width: Int?)? = IslandEnvelope.decodeMount(
			"{\"frame\":\"\(Data(bytes).base64EncodedString())\"}")
		#expect(mounted == nil)
		// the control: a well-formed frame still decodes through the UInt32 path.
		let good = IslandEnvelope.encode(SchemaProbe(value: 7))
		let decoded: SchemaProbe? = IslandEnvelope.decode(good)
		#expect(decoded == SchemaProbe(value: 7))
	}

	// MARK: the recording sink

	@Test("every host door has an inert default")
	func hostDoorDefaultsAreInert() {
		struct InertSink: HostSink {}
		var sink = InertSink()
		#expect(sink.nowMilliseconds() == 0)
		#expect(sink.applyDOMOps(nil, length: 0) == 0)
		#expect(sink.measureDOMRect(nil, length: 0, into: nil) == 0)
		#expect(sink.flushSurface(nil, length: 0) == 0)
		#expect(sink.registerKeymap(nil, length: 0) == 0)
		#expect(sink.callWorker(request: 0, nil, length: 0) == 0)
		#expect(sink.cancelWorker(request: 0) == 0)
		sink.requestFrame()
		sink.setTimer(slot: 0, milliseconds: 0)
		sink.cancelTimer(slot: 0)
		sink.releaseHandle(kind: .image, id: 1)
		sink.setIMERect(x: 0, y: 0, width: 0, height: 0)
		sink.focusIME(true)
	}

	@Test("the recording sink copies a byte payload out of the pointer")
	func recordingSinkCopiesBytes() {
		var host = RecordingHost()
		let payload: [UInt8] = [1, 2, 3, 4]
		let answer = payload.withUnsafeBytes { raw in
			host.flushSurface(raw.baseAddress, length: raw.count)
		}
		#expect(answer == 0)
		#expect(host.calls == [
			RecordingHost.RecordedCall(name: "flushSurface", detail: .bytes([1, 2, 3, 4])),
		])
		// the record outlived the buffer it was read from
		#expect(host.calls.first?.detail == .bytes(payload))

		// a call with no payload records `.none`, and a scalars call records them
		host.setTimer(slot: 3, milliseconds: 250)
		host.setIMERect(x: 1, y: 2, width: 3, height: 4)
		#expect(host.calls.last?.detail == .rect(1, 2, 3, 4))
		#expect(host.calls[host.calls.count - 2].detail == .scalars([3, 250]))
	}

	// MARK: the rig

	@Test("the host rig steps state through handle and records the render's host call")
	func rigStepsStateAndRecordsTheRenderCall() {
		var rig = HostTestRig<RigIsland>(input: "4")
		#expect(rig.state == RigIsland.State(count: 4))
		#expect(rig.host.calls.isEmpty)

		rig.dispatch(.timer(slot: 0))
		#expect(rig.state == RigIsland.State(count: 5))
		#expect(rig.host.calls.map(\.name) == ["flushSurface"])
		#expect(rig.host.calls.first?.detail == RecordingHost.RecordedCall.Detail.none)

		rig.dispatch(.timer(slot: 1))
		#expect(rig.state == RigIsland.State(count: 6))
		#expect(rig.host.calls.count == 2)

		// a channel the island does not model leaves the state alone but still
		// renders the state it reached
		rig.dispatch(.resize(width: 100, height: 50, dpr: 2))
		#expect(rig.state == RigIsland.State(count: 6))
		#expect(rig.host.calls.count == 3)

		#expect(rig.markup() == "<b data-count=\"6\">6</b>")
		#expect(rig.markup(width: 774) == "<b data-count=\"6\">6</b>")
	}

	// MARK: the empty action

	@Test("an island that names no action conforms with Never and stays inert")
	func neverIsTheDefaultAction() {
		#expect(InertIsland.schemaVersion == 1)
		#expect(InertIsland.Action.family == "never")
		#expect(InertIsland.Action(parts: []) == nil)
		#expect(InertIsland.Action(
			key: ActionKey("counter", [ActionPart("increment")]),
			event: EventData(component: ComponentID(seed: "island"), event: .click)
		) == nil)

		// the default `handle`/`render` are empty: an event changes nothing and
		// reaches no host door
		var rig = HostTestRig<InertIsland>(input: "")
		rig.dispatch(.timer(slot: 3))
		#expect(rig.state == 0)
		#expect(rig.host.calls.isEmpty)
		#expect(rig.markup() == "<i>0</i>")

		// the default reducer is inert at the one door that could reach it: a
		// dispatch frame finds no action to decode, so the region keeps its bytes
		let table = InteractiveRegionTable<InertIsland>()
		_ = table.render(region: "r", input: "", width: nil)
		#expect(table.dispatch(region: "r", wireAction: "counter~increment", value: nil) == nil)

		// the plain interactive overload is the one a `Never` action resolves to
		IslandEntry.run(InertIsland.self)
	}

	// MARK: the compute door

	@Test("a worker island answers through the module's compute door")
	func workerIslandAnswersThroughTheComputeDoor() {
		#expect(WorkerIsland.compute([1, 2, 3]) == [3, 2, 1])

		let table = InteractiveRegionTable<WorkerIsland>()
		let request = Array("abc".utf8)
		let pointer = request.withUnsafeBytes { raw in
			table.computeWorker(pointer: raw.baseAddress, length: raw.count)
		}
		// the answer is the module buffer's address, truncated to the ABI's
		// `Int32`; the bytes themselves are read through the buffer (a host
		// pointer does not survive that truncation, which is why the door is
		// only ever *read* on wasm32)
		let buffer = WorkerOutput.buffer
		#expect(pointer == Int32(truncatingIfNeeded: Int(bitPattern: buffer)))
		let declared = declaredLength(buffer)
		#expect(declared == 3)
		let answer = UnsafeRawBufferPointer(start: buffer, count: 4 + Int(declared))
		#expect(Array(answer[4...]) == Array("cba".utf8))

		// an empty request is a request: compute answers `[]` in the same buffer
		#expect(table.computeWorker(pointer: nil, length: 0) == pointer)
		#expect(declaredLength(buffer) == 0)

		// the constrained overload is the one overload resolution picks
		IslandEntry.run(WorkerIsland.self)
	}

	/// the little-endian u32 length the worker buffer declares right now.
	private func declaredLength(_ buffer: UnsafeMutableRawPointer) -> UInt32 {
		UInt32(buffer.load(fromByteOffset: 0, as: UInt8.self))
			| UInt32(buffer.load(fromByteOffset: 1, as: UInt8.self)) << 8
			| UInt32(buffer.load(fromByteOffset: 2, as: UInt8.self)) << 16
			| UInt32(buffer.load(fromByteOffset: 3, as: UInt8.self)) << 24
	}

	// MARK: the byte cursors

	@Test("the byte cursors agree across orders")
	func byteCursorsAgreeAcrossOrders() throws {
		for order in [ByteOrder.big, ByteOrder.little] {
			var writer = ByteWriter(order: order)
			writer.writeUInt8(0x01)
			writer.writeUInt16(0x0203)
			writer.writeUInt32(0x0405_0607)
			writer.writeUInt64(0x0809_0A0B_0C0D_0E0F)
			writer.writeInt32(-2)
			writer.writeInt64(-3)
			writer.writeFloat32(1.5)
			writer.writeDouble(-0.25)
			writer.writeBool(true)
			writer.writeBytes([9, 9])
			writer.writeRawBytes([7])
			writer.writeString("héllo")
			writer.writeOptionalString(nil)
			writer.writeOptionalString("x")

			var reader = ByteReader(writer.bytes, order: order)
			#expect(try reader.readUInt8() == 0x01)
			#expect(try reader.readUInt16() == 0x0203)
			#expect(try reader.readUInt32() == 0x0405_0607)
			#expect(try reader.readUInt64() == 0x0809_0A0B_0C0D_0E0F)
			#expect(try reader.readInt32() == -2)
			#expect(try reader.readInt64() == -3)
			#expect(try reader.readFloat32() == 1.5)
			#expect(try reader.readDouble() == -0.25)
			#expect(try reader.readBool() == true)
			#expect(try reader.readBytes() == [9, 9])
			#expect(try reader.readRawBytes(count: 1) == [7])
			#expect(try reader.readString() == "héllo")
			#expect(try reader.readOptionalString() == nil)
			#expect(try reader.readOptionalString() == "x")
			#expect(reader.remaining == 0)
			#expect(reader.isAtEnd)
			#expect(reader.finish())
		}

		// a short read throws with the offset anchored at the read
		var short = ByteReader([0x01, 0x02])
		#expect(throws: ByteCodecError(reason: .truncated, offset: 0)) {
			_ = try short.readUInt32()
		}
	}

	@Test("hex round-trips, lowercase, and rejects anything else")
	func hexRoundTrips() {
		#expect(HexCodec.encode([0x00, 0x0F, 0xFF]) == "000fff")
		#expect(HexCodec.decode("000fff") == [0x00, 0x0F, 0xFF])
		#expect(HexCodec.decode("00FF") == [0x00, 0xFF])
		#expect(HexCodec.decode("") == [])
		#expect(HexCodec.decode("0") == nil)
		#expect(HexCodec.decode("zz") == nil)
	}
}
