import NIOCore
import NIOHTTP1
import NIOWebSocket
import Synchronization
import WebUIWire

// MARK: - the /ws upgrade request and accept-time gate

extension Runner {
	/// the typed request a socket upgrade presents: method `.get`, path, decoded query,
	/// headers, and `cookies` parsed from the `cookie` header via
	/// `CookieParser.requestCookies`. moved here from WebUIServer.swift.
	///
	/// internal so `UpgradeIdentityTests` can drive the query/cookie parse directly.
	static func upgradeRequest(_ head: HTTPRequestHead) -> HTTPRequest {
		let uri = head.uri
		let path = String(uri.prefix(while: { $0 != "?" }))
		let queryText = uri.dropFirst(path.count).dropFirst()
		return HTTPRequest(
			method: .get,
			path: path,
			query: parseQuery(String(queryText)),
			headers: head.headers,
			cookies: CookieParser.requestCookies(head.headers.first(name: "cookie") ?? "")
		)
	}

	/// the former name of ``upgradeRequest(_:)``, kept as a one-line forward so
	/// `UpgradeIdentityTests` (outside this slice's write fence) still compiles;
	/// migrate that call and delete this seam.
	static func buildUpgradeRequest(_ head: HTTPRequestHead) -> HTTPRequest {
		upgradeRequest(head)
	}

	/// the /ws upgrader: path/method check, always-typed upgrade request, one
	/// authorizer call per upgrade, the accept-time session gate, the frame-budget
	/// observer (`onRefusedFrame`) and the non-optional upgraded request.
	///
	/// `upgradeRequest` is `consuming`: `Mutex` is a noncopyable value, and the
	/// two escaping nio closures share the box through a local binding.
	static func makeWebSocketUpgrader(
		config: WebUIServerConfig,
		upgradeRequest: consuming Mutex<HTTPRequest?>,
		onRefusedFrame: @escaping @Sendable () -> Void
	) -> NIOTypedWebSocketServerUpgrader<ServerUpgradeResult> {
		let box = upgradeRequest
		return NIOTypedWebSocketServerUpgrader<ServerUpgradeResult>(
			// the frame budget the server declares and the page is told
			// about: a control-plane message, never a file. nio's own
			// default is 16 KiB, which a form payload can exceed.
			maxFrameSize: config.maxFrameSize,
			shouldUpgrade: { channel, head in
				guard head.method == .GET, head.uri == "/ws" else {
					return channel.eventLoop.makeSucceededFuture(nil)
				}
				// the typed request is built always for `GET /ws`: the
				// upgrade handler and the accept-time gate both read it.
				let request = Runner.upgradeRequest(head)
				if let authorizer = config.authorizer {
					return channel.eventLoop.makeFutureWithTask { () -> HTTPHeaders? in
						let principal = await authorizer.authorize(request)
						if config.requireSessionAtUpgrade, principal == nil {
							return nil
						}
						var resolved = request
						resolved.principal = principal
						box.withLock { $0 = resolved }
						return HTTPHeaders()
					}
				}
				box.withLock { $0 = request }
				if config.requireSessionAtUpgrade {
					return channel.eventLoop.makeSucceededFuture(nil)
				}
				return channel.eventLoop.makeSucceededFuture(HTTPHeaders())
			},
			upgradePipelineHandler: { channel, head in
				channel.eventLoop.makeCompletedFuture {
					// the budget is observed where nio raises it: the
					// decoder throws on the frame's length word and the
					// protocol error handler answers 1009. that error is
					// not reliably visible from the read loop — the
					// handler closes the channel, and a close that lands
					// first ends the async stream cleanly — but it is
					// always forwarded through the pipeline, so this
					// handler sees every refusal exactly once.
					try channel.pipeline.syncOperations.addHandler(
						FrameBudgetObserver(refused: onRefusedFrame)
					)
					let ws = try NIOAsyncChannel<WebSocketFrame, WebSocketFrame>(
						wrappingChannelSynchronously: channel
					)
					return ServerUpgradeResult.websocket(
						ws,
						request: box.withLock { $0 } ?? Runner.upgradeRequest(head)
					)
				}
			}
		)
	}
}
