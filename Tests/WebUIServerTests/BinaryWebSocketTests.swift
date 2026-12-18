import Foundation
import Logging
import NIOCore
import NIOPosix
import NIOWebSocket
import Synchronization
import Testing
import WebUI
import WebUIWire
@testable import WebUIServer

// MARK: - binary websocket transport (D9)
//
// the gate, verbatim: the 16-byte WUI2 header layout; an oversized binary
// frame refused with 1009; presence coalescing (N rapid frames collapse to the
// newest per peer); slow-consumer eviction (a socket that never drains is
// closed, not buffered forever); and the pi5_2GB preset's numbers.
//
// ports: this suite owns the 55 000 band. `WebUIServerTests`' shared harness
// holds 52 000, the refresh contract holds 54 000-54 200, the cross-origin
// suite holds 53 400, and the host table holds 53 100 — a new suite picks a
// base nothing else probes, or two suites pick the same "free" port in the
// window before either binds.

// MARK: - instruments

enum BinaryTestError: Error, CustomStringConvertible {
	case timedOut(String)

	var description: String {
		switch self {
		case .timedOut(let step): return "timed out waiting for \(step)"
		}
	}
}

/// poll `condition` until it holds, or fail the step by name.
func pollBinary(
	_ step: String,
	seconds: Int = 5,
	_ condition: () async throws -> Bool
) async throws {
	let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
	while ContinuousClock.now < deadline {
		if try await condition() { return }
		try await Task.sleep(for: .milliseconds(10))
	}
	throw BinaryTestError.timedOut(step)
}

/// one captured log line.
struct BinaryLogLine: Sendable, Equatable {
	let level: Logger.Level
	let message: String
}

/// a `LogHandler` that keeps every line it is handed, so "logged once" is an
/// assertion rather than a claim about stdout.
final class BinaryLogCapture: LogHandler, Sendable {
	private struct Store: Sendable {
		var metadata: Logger.Metadata = [:]
		var lines: [BinaryLogLine] = []
	}

	private let store = Mutex(Store())
	private let level = Mutex(Logger.Level.trace)

	init() {}

	var metadata: Logger.Metadata {
		get { store.withLock { $0.metadata } }
		set { store.withLock { $0.metadata = newValue } }
	}

	var logLevel: Logger.Level {
		get { level.withLock { $0 } }
		set { level.withLock { $0 = newValue } }
	}

	subscript(metadataKey key: String) -> Logger.Metadata.Value? {
		get { store.withLock { $0.metadata[key] } }
		set { store.withLock { $0.metadata[key] = newValue } }
	}

	func log(event: LogEvent) {
		store.withLock { $0.lines.append(BinaryLogLine(level: event.level, message: event.message.description)) }
	}

	var lines: [BinaryLogLine] { store.withLock { $0.lines } }
}

/// a logger whose output a test can read back, plus the handler to read it from.
func binaryLogger(_ label: String) -> (Logger, BinaryLogCapture) {
	let capture = BinaryLogCapture()
	capture.logLevel = .trace
	return (Logger(label: label) { _ in capture }, capture)
}

/// the frames a drain task popped, shared between the drain closure and the
/// test (`Mutex` is noncopyable, so one owner is a reference, not a value).
final class BinaryFrameInbox: Sendable {
	private let frames = Mutex<[OutboundFrame]>([])

	func append(_ frame: OutboundFrame) { frames.withLock { $0.append(frame) } }

	var snapshot: [OutboundFrame] { frames.withLock { $0 } }
}

/// the bytes a probe socket received.
final class BinaryProbeInbox: Sendable {
	private let bytes = Mutex<[UInt8]>([])

	func append(_ chunk: [UInt8]) { bytes.withLock { $0.append(contentsOf: chunk) } }

	var snapshot: [UInt8] { bytes.withLock { $0 } }
}

/// the receiving half of a probe socket: everything the server writes lands here.
final class BinaryProbeSink: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = ByteBuffer

	private let inbox: BinaryProbeInbox

	init(inbox: BinaryProbeInbox) {
		self.inbox = inbox
	}

	func channelRead(context: ChannelHandlerContext, data: NIOAny) {
		inbox.append(Array(Self.unwrapInboundIn(data).readableBytesView))
	}
}

/// one server frame, as the probe read it.
struct BinaryServerFrame: Sendable {
	let opcode: UInt8
	let payload: [UInt8]

	/// the close code a close frame carries, or `nil` for a non-close frame.
	var closeCode: Int? {
		guard opcode == 0x8, payload.count >= 2 else { return nil }
		return Int(payload[0]) << 8 | Int(payload[1])
	}

	var text: String { String(decoding: payload, as: UTF8.self) }
}

/// a frame writer/reader on a raw socket.
///
/// `URLSessionWebSocketTask` cannot say how many bytes it puts in one frame —
/// it may fragment — and it cannot report the close code it received, so the
/// probe writes the bytes it means and reads what comes back.
final class BinaryProbe: Sendable {
	private let group: MultiThreadedEventLoopGroup
	private let channel: any Channel
	private let inbox = BinaryProbeInbox()

	private init(group: MultiThreadedEventLoopGroup, channel: any Channel) {
		self.group = group
		self.channel = channel
	}

	static func connect(port: Int) async throws -> BinaryProbe {
		let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
		let channel: any Channel
		do {
			channel = try await ClientBootstrap(group: group)
				.channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
				.connect(host: "127.0.0.1", port: port)
				.get()
		} catch {
			try await group.shutdownGracefully()
			throw error
		}
		let probe = BinaryProbe(group: group, channel: channel)
		try await channel.pipeline.addHandler(BinaryProbeSink(inbox: probe.inbox)).get()
		return probe
	}

	func write(_ bytes: [UInt8]) async throws {
		var buffer = channel.allocator.buffer(capacity: bytes.count)
		buffer.writeBytes(bytes)
		try await channel.writeAndFlush(buffer).get()
	}

	var received: [UInt8] { inbox.snapshot }

	/// send the upgrade request and wait for its response head.
	func upgrade(port: Int) async throws -> String {
		let request = [
			"GET /ws HTTP/1.1",
			"Host: 127.0.0.1:\(port)",
			"Upgrade: websocket",
			"Connection: Upgrade",
			"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
			"Sec-WebSocket-Version: 13",
			"",
			"",
		].joined(separator: "\r\n")
		try await write(Array(request.utf8))
		var end = -1
		try await pollBinary("the upgrade response") {
			end = Self.headEnd(in: self.received)
			return end >= 0
		}
		return String(decoding: received[..<end], as: UTF8.self)
	}

	/// the first frame the server wrote after the upgrade head.
	func awaitFrame(seconds: Int = 5) async throws -> BinaryServerFrame {
		let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
		while ContinuousClock.now < deadline {
			if let frame = Self.serverFrame(in: received) { return frame }
			try await Task.sleep(for: .milliseconds(10))
		}
		throw BinaryTestError.timedOut("a frame from the server")
	}

	/// stop reading the socket: the kernel's receive buffer fills, then the
	/// server's sends stall — a slow consumer with no JS in the loop.
	func pauseReads() async throws {
		try await channel.setOption(ChannelOptions.autoRead, value: false).get()
	}

	func shut() async {
		try? await channel.close().get()
		try? await group.shutdownGracefully()
	}

	/// the index just past the response head's `\r\n\r\n`, or -1.
	static func headEnd(in bytes: [UInt8]) -> Int {
		let delimiter: [UInt8] = [0x0d, 0x0a, 0x0d, 0x0a]
		guard bytes.count >= delimiter.count else { return -1 }
		let last = bytes.count - delimiter.count
		for index in 0...last where Array(bytes[index..<(index + delimiter.count)]) == delimiter {
			return index + delimiter.count
		}
		return -1
	}

	/// parse the first server frame out of `bytes`, after the upgrade head.
	static func serverFrame(in bytes: [UInt8]) -> BinaryServerFrame? {
		let end = headEnd(in: bytes)
		guard end >= 0 else { return nil }
		guard bytes.count >= end + 2 else { return nil }
		let opcode = bytes[end] & 0x0f
		let masked = (bytes[end + 1] & 0x80) != 0
		var length = Int(bytes[end + 1] & 0x7f)
		var cursor = end + 2
		if length == 126 {
			guard bytes.count >= cursor + 2 else { return nil }
			length = Int(bytes[cursor]) << 8 | Int(bytes[cursor + 1])
			cursor += 2
		} else if length == 127 {
			guard bytes.count >= cursor + 8 else { return nil }
			length = 0
			for index in cursor..<(cursor + 8) { length = length << 8 | Int(bytes[index]) }
			cursor += 8
		}
		var mask: [UInt8] = []
		if masked {
			guard bytes.count >= cursor + 4 else { return nil }
			mask = Array(bytes[cursor..<(cursor + 4)])
			cursor += 4
		}
		guard bytes.count >= cursor + length else { return nil }
		var payload = Array(bytes[cursor..<(cursor + length)])
		if masked {
			for index in payload.indices { payload[index] ^= mask[index % 4] }
		}
		return BinaryServerFrame(opcode: opcode, payload: payload)
	}
}

/// the wire form of one client frame: final, masked, one length encoding.
enum BinaryClientFrame {
	static func masked(opcode: UInt8, payload: [UInt8]) -> [UInt8] {
		let mask: [UInt8] = [0x1a, 0x2b, 0x3c, 0x4d]
		var out: [UInt8] = [0x80 | opcode]
		switch payload.count {
		case ..<126:
			out.append(0x80 | UInt8(payload.count))
		case ...0xffff:
			out.append(0x80 | 126)
			out.append(UInt8((payload.count >> 8) & 0xff))
			out.append(UInt8(payload.count & 0xff))
		default:
			out.append(0x80 | 127)
			let length = UInt64(payload.count)
			for shift in stride(from: 56, through: 0, by: -8) {
				out.append(UInt8((length >> UInt64(shift)) & 0xff))
			}
		}
		out.append(contentsOf: mask)
		for (index, byte) in payload.enumerated() {
			out.append(byte ^ mask[index % 4])
		}
		return out
	}

	static func maskedText(_ payload: [UInt8]) -> [UInt8] {
		masked(opcode: 0x1, payload: payload)
	}

	static func maskedBinary(_ payload: [UInt8]) -> [UInt8] {
		masked(opcode: 0x2, payload: payload)
	}
}

// MARK: - the harness

func binaryRouter() -> Router {
	Router {
		Route.get("/") { _ in
			HTTPResponse(body: .text("ok"))
		}
	}
}

/// boot a server on this suite's port band, hand it (and its port) to `body`,
/// then stop it and prove the listener is gone.
func withBinaryServer(
	config: WebUIServerConfig,
	logger: Logger,
	_ body: (Int, WebUIServer) async throws -> Void
) async throws {
	let port = try await hostFreePort(base: 55_000)
	var serverConfig = config
	serverConfig.host = "127.0.0.1"
	serverConfig.port = port
	let server = WebUIServer(router: binaryRouter(), config: serverConfig, logger: logger)
	let task = Task { try await server.start() }
	_ = try await hostWaitForListening(port: port)
	do {
		try await body(port, server)
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
	await server.stop()
	task.cancel()
	try await hostAssertClosed(port: port)
}

func withBinaryProbe<T>(port: Int, _ body: (BinaryProbe) async throws -> T) async throws -> T {
	let probe = try await BinaryProbe.connect(port: port)
	do {
		let value = try await body(probe)
		await probe.shut()
		return value
	} catch {
		await probe.shut()
		throw error
	}
}

// MARK: - the suite

@Suite("binary websocket transport", .serialized)
struct BinaryWebSocketTests {

	@Test("the WUI2 header is exactly 16 bytes, big-endian, time-first")
	func headerLayoutPin() {
		let header = WSBinaryHeader(
			version: 2,
			lane: 1,
			msgKind: 7,
			flags: 0x81,
			roomID: 0x0102_0304,
			seq: 0x0102_0304_0506_0708
		)
		let expected: [UInt8] = [
			0x02, 0x01, 0x07, 0x81,
			0x01, 0x02, 0x03, 0x04,
			0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
		]
		#expect(WSBinaryHeader.byteCount == 16)
		#expect(WSBinaryHeader.currentVersion == 2)
		#expect(header.encoded == expected)
		#expect(header.encoded.count == 16)
		#expect(WSBinaryHeader.decode(expected) == header)
		#expect(WSBinaryHeader.decode(expected, at: 0) == header)
		#expect(WSBinaryHeader.decode(ArraySlice(expected)) == header)
		#expect(WSBinaryHeader.decode(Array(expected.dropLast())) == nil)
		#expect(WSBinaryHeader.decode(expected + [0xff], at: 2) == nil)
		#expect(WSBinaryHeader.decode([0xff] + expected, at: 1) == header)
		#expect(header.laneKind == .ephemeralPresence)
	}

	@Test("a frame is the header followed by an opaque payload")
	func frameEncodeDecode() {
		let frame = WSBinaryFrame(
			header: WSBinaryHeader(lane: .durableOp, roomID: 9, seq: 3),
			payload: [0xde, 0xad, 0xbe, 0xef]
		)
		#expect(frame.byteCount == 20)
		#expect(frame.encoded.count == 20)
		#expect(WSBinaryFrame.decode(frame.encoded) == frame)
		#expect(WSBinaryFrame.decode(frame.encoded)?.header.laneKind == .durableOp)
		#expect(WSBinaryFrame.decode([0x02, 0x00]) == nil)

		let presence = WSBinaryFrame.presence(roomID: 4, peerID: 0x0102_0304, seq: 11, body: [0xaa])
		#expect(presence.presencePeerID == 0x0102_0304)
		#expect(presence.payload == [0x01, 0x02, 0x03, 0x04, 0xaa])
		#expect(WSBinaryFrame.decode(presence.encoded)?.presencePeerID == 0x0102_0304)
		#expect(WSBinaryFrame(header: WSBinaryHeader(lane: .control)).presencePeerID == nil)
	}

	@Test("rapid presence frames collapse to one slot per peer, newest wins")
	func presenceCoalescing() async throws {
		let ring = OutboundRing(maxBytes: 256 * 1024, maxFrames: 64, budget: .milliseconds(50))
		for seq in 1...8 {
			let frame = OutboundFrame(
				kind: .binary,
				bytes: WSBinaryFrame.presence(roomID: 7, peerID: 42, seq: UInt64(seq), body: [UInt8(seq)]).encoded,
				presence: OutboundFrame.PresenceKey(roomID: 7, peerID: 42)
			)
			let result = ring.enqueue(frame)
			#expect(result == .enqueued || result == .coalesced)
		}
		#expect(ring.pendingCount == 1, "one slot per peer")
		let newest = WSBinaryFrame.presence(roomID: 7, peerID: 42, seq: 8, body: [8]).encoded
		#expect(ring.pendingBytes == newest.count)

		// close first: drain writes what is queued, then reports the closed
		// ring instead of parking for the next frame.
		ring.close()
		let drained = BinaryFrameInbox()
		_ = await ring.drain { frame in drained.append(frame) }
		let frames = drained.snapshot
		#expect(frames.count == 1)
		#expect(frames.first?.bytes == newest)
		let decoded = frames.first.flatMap { WSBinaryFrame.decode($0.bytes) }
		#expect(decoded?.header.seq == 8)
		#expect(decoded?.presencePeerID == 42)
	}

	@Test("coalescing is per peer, not per room: two peers keep two slots")
	func presenceCoalescingPerPeer() async throws {
		let ring = OutboundRing(maxBytes: 256 * 1024, maxFrames: 64, budget: .milliseconds(50))
		for peerID in [42, 43] {
			for seq in 1...4 {
				let frame = OutboundFrame(
					kind: .binary,
					bytes: WSBinaryFrame.presence(roomID: 7, peerID: UInt32(peerID), seq: UInt64(seq)).encoded,
					presence: OutboundFrame.PresenceKey(roomID: 7, peerID: UInt32(peerID))
				)
				#expect(ring.enqueue(frame) == (seq == 1 ? .enqueued : .coalesced))
			}
		}
		#expect(ring.pendingCount == 2)

		ring.close()
		let drained = BinaryFrameInbox()
		_ = await ring.drain { frame in drained.append(frame) }
		let decoded = drained.snapshot.compactMap { WSBinaryFrame.decode($0.bytes) }
		#expect(decoded.count == 2)
		#expect(Set(decoded.compactMap(\.presencePeerID)) == [42, 43])
		#expect(decoded.allSatisfy { $0.header.seq == 4 })
	}

	@Test("the frame cap and the byte cap each bind: whichever comes first wins")
	func ringCapsBindFirst() {
		let frameCap = OutboundRing(maxBytes: 1 << 20, maxFrames: 4, budget: .milliseconds(10))
		let frame = OutboundFrame(kind: .text, bytes: Array(repeating: 0x61, count: 8), presence: nil)
		for _ in 0..<4 { #expect(frameCap.enqueue(frame) == .enqueued) }
		#expect(frameCap.pendingCount == 4)
		#expect(frameCap.enqueue(frame) == .overflow)
		#expect(frameCap.pendingCount == 4, "the ring never grows past its frame cap")

		let byteCap = OutboundRing(maxBytes: 100, maxFrames: 64, budget: .milliseconds(10))
		let sixty = OutboundFrame(kind: .text, bytes: Array(repeating: 0x62, count: 60), presence: nil)
		#expect(byteCap.enqueue(sixty) == .enqueued)
		#expect(byteCap.enqueue(sixty) == .overflow)
		#expect(byteCap.pendingCount == 1)
		#expect(byteCap.pendingBytes == 60, "the ring never grows past its byte cap")

		// a single frame larger than the byte cap still fits an empty ring:
		// a maximum-size fragment must always have somewhere to go.
		let empty = OutboundRing(maxBytes: 100, maxFrames: 64, budget: .milliseconds(10))
		let big = OutboundFrame(kind: .text, bytes: Array(repeating: 0x63, count: 150), presence: nil)
		#expect(empty.enqueue(big) == .enqueued)
		#expect(empty.pendingBytes == 150)
	}

	@Test("a socket that never drains is bounded and closed, not buffered forever")
	func wedgedRingIsBoundedAndClosed() async throws {
		let ring = OutboundRing(maxBytes: 1024, maxFrames: 2, budget: .milliseconds(30))
		let frame = OutboundFrame(kind: .text, bytes: Array(repeating: 0x61, count: 16), presence: nil)
		#expect(ring.enqueue(frame) == .enqueued)
		#expect(ring.enqueue(frame) == .enqueued)
		let overflow = await ring.enqueue(frame, within: .milliseconds(30))
		#expect(overflow == .overflow, "a ring that cannot make room inside its budget reports the wedge")
		#expect(ring.pendingCount == 2)
		#expect(ring.pendingBytes == 32)

		ring.close()
		#expect(ring.isClosed)
		#expect(ring.enqueue(frame) == .closed)
	}

	@Test("a wedged socket is evicted from the sink table and closed with 1011")
	func slowConsumerEviction() async throws {
		let logger = Logger(label: "webui.tests.binary.eviction")
		let sinks = ConnectionSinks(logger: logger)
		let ring = OutboundRing(maxBytes: 64, maxFrames: 1, budget: .milliseconds(20))
		let (outbound, sink) = NIOAsyncChannelOutboundWriter<WebSocketFrame>.makeTestingWriter()
		_ = sink
		let closedCode = Mutex<UInt16?>(nil)
		let id = sinks.register(outbound, ring: ring, close: { code in
			closedCode.withLock { $0 = code }
		})
		#expect(sinks.count == 1)

		await sinks.send(Array(repeating: 0x61, count: 32), to: [id])
		#expect(sinks.count == 1)
		#expect(ring.pendingCount == 1)

		// nothing drains this ring, so the second frame cannot fit inside the
		// ring's budget: the sink table must evict, not buffer.
		await sinks.send(Array(repeating: 0x62, count: 32), to: [id])
		#expect(sinks.evictedCount == 1)
		#expect(sinks.count == 0)
		#expect(closedCode.withLock { $0 } == 1011)
		#expect(ring.isClosed)
		#expect(ring.enqueue(OutboundFrame(kind: .text, bytes: [0x63], presence: nil)) == .closed)
	}

	@Test("an oversized binary frame is refused with 1009, counted once, logged once")
	func oversizedBinaryRefused() async throws {
		let cap = 1024
		let (logger, capture) = binaryLogger("webui.tests.binary.oversize")
		try await withBinaryServer(
			config: WebUIServerConfig(maxFrameSize: 64 * 1024, maxBinaryFrameSize: cap),
			logger: logger
		) { port, server in
			#expect(await server.refusedBinaryFrameCount == 0)
			#expect(await server.receivedBinaryFrameCount == 0)

			let closeCode: Int? = try await withBinaryProbe(port: port) { probe in
				let head = try await probe.upgrade(port: port)
				#expect(head.hasPrefix("HTTP/1.1 101"), "the socket must upgrade: \(head)")

				let payload = Array(repeating: UInt8(0x41), count: cap + 1)
				try await probe.write(BinaryClientFrame.maskedBinary(payload))

				let frame = try await probe.awaitFrame()
				#expect(frame.opcode == 0x8, "a refused binary frame is answered with a close: \(frame)")
				return frame.closeCode
			}
			#expect(closeCode == 1009, "the close names messageTooLarge (1009): got \(String(describing: closeCode))")

			try await pollBinary("the binary refusal counter") {
				await server.refusedBinaryFrameCount >= 1
			}
			#expect(await server.refusedBinaryFrameCount == 1)
			#expect(await server.receivedBinaryFrameCount == 0, "a refused frame is never accepted")

			let warnings = capture.lines.filter { $0.level == .warning }
			#expect(warnings.count == 1, "one warning per refusal: \(warnings.map(\.message))")
			#expect(warnings.first?.message.contains("1009") == true)
			#expect(warnings.first?.message.contains("\(cap)-byte") == true)
		}
	}

	@Test("a binary control ping is answered with a binary pong in the same room and sequence")
	func binaryControlPingPong() async throws {
		let logger = Logger(label: "webui.tests.binary.ping")
		try await withBinaryServer(config: WebUIServerConfig(), logger: logger) { port, server in
			try await withBinaryProbe(port: port) { probe in
				let head = try await probe.upgrade(port: port)
				#expect(head.hasPrefix("HTTP/1.1 101"), "the socket must upgrade: \(head)")

				let ping = WSBinaryFrame(header: WSBinaryHeader(
					lane: .control,
					msgKind: WSBinaryControlKind.ping.rawValue,
					flags: 0x05,
					roomID: 0x0bad_f00d,
					seq: 0x0102_0304_0506_0708
				))
				try await probe.write(BinaryClientFrame.maskedBinary(ping.encoded))

				let frame = try await probe.awaitFrame()
				#expect(frame.opcode == 0x2, "the answer is a binary frame: \(frame)")
				let pong = WSBinaryFrame.decode(frame.payload)
				#expect(pong?.header.laneKind == .control)
				#expect(pong?.header.msgKind == WSBinaryControlKind.pong.rawValue)
				#expect(pong?.header.roomID == 0x0bad_f00d)
				#expect(pong?.header.seq == 0x0102_0304_0506_0708)
				#expect(pong?.header.flags == 0x05)
				#expect(pong?.payload.isEmpty == true)
			}
			try await pollBinary("the accepted binary counter") {
				await server.receivedBinaryFrameCount == 1
			}
			#expect(await server.refusedBinaryFrameCount == 0)
		}
	}

	@Test("the text path is unchanged: a text ping is still answered with a text pong")
	func textPathUnregressed() async throws {
		let logger = Logger(label: "webui.tests.binary.text")
		// a tokenless text ping: this suite is about the binary lane beside the
		// text path, so token enforcement is opted out explicitly.
		try await withBinaryServer(config: WebUIServerConfig(requireRenderToken: false), logger: logger) { port, _ in
			try await withBinaryProbe(port: port) { probe in
				_ = try await probe.upgrade(port: port)
				try await probe.write(BinaryClientFrame.maskedText(Array(#"{"type":"ping"}"#.utf8)))
				let frame = try await probe.awaitFrame()
				#expect(frame.opcode == 0x1)
				#expect(frame.text == #"{"type":"pong"}"#)
			}
		}
	}

	@Test("the pi5_2GB preset pins every documented 2 GB budget")
	func pi5PresetNumbers() {
		let config = WebUIServerConfig.pi5_2GB()
		#expect(config.maxConnections == 64)
		#expect(config.maxSessions == 128)
		#expect(config.maxFrameSize == 128 * 1024)
		#expect(config.maxBinaryFrameSize == 128 * 1024)
		#expect(config.maxOutboundBytesPerSocket == 256 * 1024)
		#expect(config.maxOutboundFramesPerSocket == 64)
		#expect(config.maxRoomCacheBytes == 64 * 1024 * 1024)

		let deployed = WebUIServerConfig.pi5_2GB(host: "127.0.0.1", port: 8123, pagePath: "/app")
		#expect(deployed.host == "127.0.0.1")
		#expect(deployed.port == 8123)
		#expect(deployed.pagePath == "/app")
		#expect(deployed.maxConnections == 64)
		#expect(deployed.maxSessions == 128)
		#expect(deployed.maxFrameSize == 128 * 1024)
		#expect(deployed.maxOutboundBytesPerSocket == 256 * 1024)
		#expect(deployed.maxOutboundFramesPerSocket == 64)
		#expect(deployed.maxRoomCacheBytes == 64 * 1024 * 1024)

		let standard = WebUIServerConfig()
		#expect(standard.maxOutboundBytesPerSocket == 256 * 1024)
		#expect(standard.maxOutboundFramesPerSocket == 64)
		#expect(standard.maxBinaryFrameSize == 128 * 1024)
	}

	@Test("the embedded engine routes binary frames by WUI2 lane without a json parse")
	func engineBinaryPathPins() {
		// the modular engine keeps the transport in the core and the WUI2 lane in
		// the islands shard, so the binary path is pinned across both fragments.
		let engine = WebUIAssets.engine
		let islands = WebUIClientModules.fragments["islands"] ?? ""
		#expect(!islands.isEmpty, "the islands shard must be generated into the client modules")
		#expect(engine.contains("ws.binaryType = 'arraybuffer';"))
		#expect(islands.contains("function handleBinaryFrame(bytes, passedLog)"))
		#expect(islands.contains("function readWUI2Header(bytes)"))
		#expect(engine.contains("function sendBinary(header, payload)"))
		#expect(engine.contains("window.ws_send_binary = function (header, payload)"))
		#expect(engine.contains("if (transmit(frame.buffer)) return true;"))
		#expect(
			!engine.contains("webui_io: {"),
			"the import table must expose only the five declared hostcall namespaces — webui_io was retired with HostABI v2"
		)
		#expect(islands.contains("webui_event"))

		guard let binaryAt = engine.range(of: "if (e.data instanceof ArrayBuffer)"),
			let parseAt = engine.range(of: "var msg = JSON.parse(e.data);")
		else {
			Issue.record("the engine has no binary branch or no json branch")
			return
		}
		#expect(
			binaryAt.lowerBound < parseAt.lowerBound,
			"the binary branch must precede the json parse — otherwise a binary frame is parsed as json"
		)

		guard let fnAt = islands.range(of: "function handleBinaryFrame(bytes, passedLog)") else { return }
		let tail = islands[fnAt.lowerBound...]
		let end = tail.range(of: "\n  function ")?.lowerBound ?? tail.endIndex
		let body = tail[..<end]
		#expect(!body.contains("JSON.parse"), "the binary path must not parse json: \(body)")
		#expect(body.contains("readWUI2Header"))
		#expect(body.contains("deliverBinaryToKernels"))
	}
}
