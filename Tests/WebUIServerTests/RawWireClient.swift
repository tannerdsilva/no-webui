import Foundation
import NIOCore
import NIOPosix

// MARK: - RawWireClient
//
// the raw HTTP/1.1 instrument the wire tests read with: it writes the exact
// request bytes it means and hands back what came off the socket — the status
// line, the header fields, and the body octets, undecompressed and unframed.
//
// it replaced two blocking shapes that parked a cooperative-pool thread while
// a server running in the same process needed that pool to answer: a raw
// `connect`/`send`/blocking `recv` loop with a `SO_RCVTIMEO` window, and a
// `Process` running curl with `readDataToEndOfFile` + `waitUntilExit`. under a
// full-suite run the pool starved and localhost requests timed out. here every
// syscall runs on a nio event-loop thread and the test task only awaits a
// future.
//
// the read is bounded three ways: a `firstByteTimeout` ceiling before the
// first byte, an `idleTimeout` window once a reply declares no length (or
// switches protocols), and a `bodyTimeout` watchdog per read while a declared
// `Content-Length` body is still in flight. a reply completes on its own
// framing — a head-only answer (HEAD, 204, 304, a 1xx other than 101) at the
// head, a `Content-Length` body once that many bytes follow the head — and the
// idle window ends anything that frames itself no other way, so the body
// length is measured, never assumed.

/// one raw exchange: the status code, the head text (without the blank line
/// that ends it), the body octets, and the header fields (lowercased names,
/// first value wins).
struct RawWireReply: Sendable {
	let status: Int
	let head: String
	let body: [UInt8]
	let fields: [String: String]

	/// the first value for `name`, case-insensitive.
	func header(_ name: String) -> String? { fields[name.lowercased()] }

	var bodyText: String { String(decoding: body, as: UTF8.self) }
}

enum RawWireError: Error, Sendable, CustomStringConvertible {
	/// the connection could not be opened (refused, reset, unreachable).
	case unreachable(port: Int, reason: String)
	/// the request bytes could not be written.
	case notWritten(reason: String)
	/// no complete response head arrived inside the bound.
	case noReply(String)

	var description: String {
		switch self {
		case .unreachable(let port, let reason):
			return "raw wire: cannot reach 127.0.0.1:\(port) — \(reason)"
		case .notWritten(let reason):
			return "raw wire: the request bytes were not written — \(reason)"
		case .noReply(let what):
			return "raw wire: no complete response head for \(what)"
		}
	}
}

enum RawWireClient {
	/// the ceiling before the first response byte arrives.
	static let firstByteTimeout: TimeAmount = .seconds(5)
	/// the quiet window that ends a reply which declares no length (and a
	/// protocol switch, whose head is all the client reads).
	static let idleTimeout: TimeAmount = .milliseconds(400)
	/// the per-read watchdog while a declared `Content-Length` body is still
	/// arriving: a slow body under load is not an idle socket.
	static let bodyTimeout: TimeAmount = .seconds(20)

	/// one raw HTTP/1.1 exchange with a loopback listener.
	///
	/// the request bytes are exactly: `METHOD path HTTP/1.1`, `Host: 127.0.0.1`,
	/// `Connection: close` (unless the caller brought its own `Connection`
	/// header), the caller's headers in order, a `Content-Length` when a body
	/// is given, the blank line, and the body bytes.
	///
	/// throws ``RawWireError`` when the connection cannot be made, the request
	/// cannot be written, or no complete response head arrived inside the bound.
	static func send(
		port: Int,
		method: String = "GET",
		path: String,
		headers: [(String, String)] = [],
		body: [UInt8]? = nil,
		firstByteTimeout: TimeAmount = RawWireClient.firstByteTimeout,
		idleTimeout: TimeAmount = RawWireClient.idleTimeout,
		bodyTimeout: TimeAmount = RawWireClient.bodyTimeout
	) async throws -> RawWireReply {
		let received = try await exchange(
			port: port,
			request: requestBytes(method: method, path: path, headers: headers, body: body),
			method: method,
			firstByteTimeout: firstByteTimeout,
			idleTimeout: idleTimeout,
			bodyTimeout: bodyTimeout
		)
		guard let reply = parse(received) else {
			throw RawWireError.noReply("\(method) \(path)")
		}
		return reply
	}

	// MARK: the exchange

	/// the exact request bytes: method line, host, `Connection: close` unless the
	/// caller supplied one, the caller's headers in order, a `Content-Length`
	/// when a body is given, the blank line, and the body.
	fileprivate static func requestBytes(
		method: String,
		path: String,
		headers: [(String, String)],
		body: [UInt8]?
	) -> [UInt8] {
		var request = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n"
		let hasConnection = headers.contains { $0.0.lowercased() == "connection" }
		if !hasConnection { request += "Connection: close\r\n" }
		for (name, value) in headers { request += "\(name): \(value)\r\n" }
		if let body { request += "Content-Length: \(body.count)\r\n" }
		request += "\r\n"
		var bytes = Array(request.utf8)
		if let body { bytes.append(contentsOf: body) }
		return bytes
	}

	/// connect, write, read until the reply completes or the bound expires, and
	/// always release the channel and the event loop group.
	fileprivate static func exchange(
		port: Int,
		request: [UInt8],
		method: String,
		firstByteTimeout: TimeAmount,
		idleTimeout: TimeAmount,
		bodyTimeout: TimeAmount
	) async throws -> [UInt8] {
		let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
		let channel: any Channel
		do {
			channel = try await ClientBootstrap(group: group)
				.channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
				.connect(host: "127.0.0.1", port: port)
				.get()
		} catch {
			try? await group.shutdownGracefully()
			throw RawWireError.unreachable(port: port, reason: "\(error)")
		}
		do {
			let completion = channel.eventLoop.makePromise(of: [UInt8].self)
			let reader = RawWireExchange(
				method: method,
				firstByteTimeout: firstByteTimeout,
				idleTimeout: idleTimeout,
				bodyTimeout: bodyTimeout,
				completion: completion
			)
			try await channel.pipeline.addHandler(reader).get()
			var buffer = channel.allocator.buffer(capacity: request.count)
			buffer.writeBytes(request)
			try await channel.writeAndFlush(buffer).get()
			let received = try await completion.futureResult.get()
			try? await channel.close().get()
			try await group.shutdownGracefully()
			return received
		} catch {
			try? await channel.close().get()
			try? await group.shutdownGracefully()
			throw error
		}
	}

	// MARK: the reply's framing

	/// the index of the `\r\n\r\n` that ends the head, or nil when it has not
	/// all arrived.
	fileprivate static func headEnd(in bytes: [UInt8]) -> Int? {
		guard bytes.count >= 4 else { return nil }
		var index = 0
		while index + 3 < bytes.count {
			if bytes[index] == 0x0D, bytes[index + 1] == 0x0A,
				bytes[index + 2] == 0x0D, bytes[index + 3] == 0x0A
			{
				return index
			}
			index += 1
		}
		return nil
	}

	/// the status code on the response line, or 0 when the line does not parse.
	fileprivate static func status(of headText: String) -> Int {
		guard let first = headText.components(separatedBy: "\r\n").first else { return 0 }
		let parts = first.split(separator: " ")
		guard parts.count > 1, let code = Int(parts[1]) else { return 0 }
		return code
	}

	/// the head's header fields as `(lowercased name, value)` pairs, in order.
	fileprivate static func headerFields(in headText: String) -> [(String, String)] {
		var fields: [(String, String)] = []
		for line in headText.components(separatedBy: "\r\n").dropFirst() {
			guard let colon = line.firstIndex(of: ":") else { continue }
			let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
			let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
			fields.append((name, value))
		}
		return fields
	}

	/// what the head says about the body, once the blank line that ends it has
	/// arrived.
	fileprivate struct Shape: Sendable {
		/// the index of the `\r\n\r\n` that ends the head.
		let separator: Int
		/// the reply carries no body bytes: 204, 304, a 1xx that is not a
		/// protocol switch, or any answer to HEAD (the head keeps the GET's
		/// `Content-Length`).
		let noBody: Bool
		let chunked: Bool
		let contentLength: Int?
	}

	fileprivate static func framing(of bytes: [UInt8], method: String) -> Shape? {
		guard let separator = headEnd(in: bytes) else { return nil }
		let headText = String(decoding: bytes[0..<separator], as: UTF8.self)
		let code = status(of: headText)
		var contentLength: Int?
		var chunked = false
		for (name, value) in headerFields(in: headText) {
			if name == "content-length", contentLength == nil { contentLength = Int(value) }
			if name == "transfer-encoding", value.lowercased().contains("chunked") { chunked = true }
		}
		let noBody = code == 204 || code == 304
			|| ((100..<200).contains(code) && code != 101)
			|| method.uppercased() == "HEAD"
		return Shape(
			separator: separator,
			noBody: noBody,
			chunked: chunked,
			contentLength: noBody ? nil : contentLength
		)
	}

	/// true when the reply has every byte its framing declares. a chunked or
	/// close-delimited body (and a protocol switch) never completes by framing:
	/// the idle window or the peer's close ends them.
	fileprivate static func responseComplete(in bytes: [UInt8], method: String) -> Bool {
		guard let shape = framing(of: bytes, method: method) else { return false }
		if shape.noBody { return true }
		if shape.chunked { return false }
		guard let length = shape.contentLength else { return false }
		return bytes.count >= shape.separator + 4 + length
	}

	/// the watch to arm after a read that did not complete the reply.
	fileprivate static func nextWait(
		in bytes: [UInt8],
		method: String,
		idle: TimeAmount,
		body: TimeAmount
	) -> TimeAmount {
		guard let shape = framing(of: bytes, method: method) else { return idle }
		if !shape.noBody, !shape.chunked, shape.contentLength != nil { return body }
		return idle
	}

	/// parse a complete reply: status, head text, header fields (lowercased
	/// names, first value wins), and the body bytes after the head's blank line.
	fileprivate static func parse(_ bytes: [UInt8]) -> RawWireReply? {
		guard let separator = headEnd(in: bytes) else { return nil }
		let headText = String(decoding: bytes[0..<separator], as: UTF8.self)
		var fields: [String: String] = [:]
		for (name, value) in headerFields(in: headText) where fields[name] == nil {
			fields[name] = value
		}
		return RawWireReply(
			status: status(of: headText),
			head: headText,
			body: Array(bytes[(separator + 4)...]),
			fields: fields
		)
	}
}

/// the read half of one exchange: accumulates inbound bytes on the channel's
/// event loop, settles the completion promise exactly once, and bounds the
/// wait. its state is confined to that one event-loop thread — `@unchecked
/// Sendable` records the confinement, as the other nio probes in this target
/// do.
private final class RawWireExchange: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = ByteBuffer

	private let method: String
	private let firstByteTimeout: TimeAmount
	private let idleTimeout: TimeAmount
	private let bodyTimeout: TimeAmount
	private let completion: EventLoopPromise<[UInt8]>

	private var received: [UInt8] = []
	private var timer: Scheduled<Void>?
	private var finished = false

	init(
		method: String,
		firstByteTimeout: TimeAmount,
		idleTimeout: TimeAmount,
		bodyTimeout: TimeAmount,
		completion: EventLoopPromise<[UInt8]>
	) {
		self.method = method
		self.firstByteTimeout = firstByteTimeout
		self.idleTimeout = idleTimeout
		self.bodyTimeout = bodyTimeout
		self.completion = completion
	}

	func handlerAdded(context: ChannelHandlerContext) {
		arm(context, after: firstByteTimeout)
	}

	func channelRead(context: ChannelHandlerContext, data: NIOAny) {
		received.append(contentsOf: Self.unwrapInboundIn(data).readableBytesView)
		if RawWireClient.responseComplete(in: received, method: method) {
			settle()
			context.close(promise: nil)
			return
		}
		arm(context, after: RawWireClient.nextWait(
			in: received,
			method: method,
			idle: idleTimeout,
			body: bodyTimeout
		))
	}

	func channelInactive(context: ChannelHandlerContext) {
		settle()
		context.fireChannelInactive()
	}

	func errorCaught(context: ChannelHandlerContext, error: Error) {
		// a reset mid-response ends the read with the bytes that arrived: the
		// caller's framing decides whether that is a reply.
		settle()
		context.close(promise: nil)
	}

	/// replace the pending deadline with `delay` from now; when it fires the
	/// exchange ends with whatever arrived.
	private func arm(_ context: ChannelHandlerContext, after delay: TimeAmount) {
		timer?.cancel()
		let channel = context.channel
		timer = context.eventLoop.scheduleTask(in: delay) { [self] in
			self.settle()
			channel.close(promise: nil)
		}
	}

	/// settle the completion promise exactly once with everything received.
	private func settle() {
		guard !finished else { return }
		finished = true
		timer?.cancel()
		timer = nil
		completion.succeed(received)
	}
}
