import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import ServiceLifecycle
import Synchronization
import WebUI
import WebUIWire
import WebUIDesignSystem

// MARK: - transport security

/// whether a connection arrived over tls — the honest answer for every request
/// this server builds, asked once at the edge and threaded onto the request.
///
/// `WebUIServer` binds a plain-http listener: nothing in this module installs a
/// tls handler, and `WebUIServerConfig` carries no trusted-proxy switch, so a
/// request's own bytes — an `X-Forwarded-Proto` header a client can set to
/// anything — are never evidence of tls. trusting an unconfigured header would
/// let any caller claim https, so the header is not consulted at all.
///
/// the answer therefore comes from the connection alone: a host that terminates
/// tls on this channel installs a tls handler, and the pipeline is probed for
/// one. nio exposes no pipeline enumeration and this module links no tls
/// library, so the probe asks for the conventional handler names.
enum TransportSecurity {
	/// the names a tls handler is installed under, by the libraries that
	/// install one (swift-nio-ssl's `SSLHandler` and its server wrapper, and the
	/// conventional `sslContext` / `tls` a hand-built pipeline uses).
	private static let tlsHandlerNames = [
		"NIOSSLServerHandler", "SSLServerHandler", "SSLHandler", "sslContext", "tls",
	]

	/// whether `channel` is a tls transport. safe to call from any context: the
	/// pipeline lookups hop to the channel's event loop.
	static func isSecure(_ channel: Channel) async -> Bool {
		for name in tlsHandlerNames {
			if (try? await channel.pipeline.containsHandler(name: name).get()) != nil { return true }
		}
		return false
	}

	/// the same probe for a caller already on the channel's event loop — the
	/// websocket upgrader's `shouldUpgrade` runs there.
	static func isSecureOnEventLoop(_ channel: Channel) -> Bool {
		for name in tlsHandlerNames {
			if (try? channel.pipeline.syncOperations.context(name: name)) != nil { return true }
		}
		return false
	}
}

// MARK: - request

/// the request a page render answers: the path plus the decoded query, so a
/// host can render different content for `/index.html?s=<id>` (deep links)
/// without standing up a second server.
public struct WebUIServerRequest: Sendable {
	/// the request path, query string already stripped.
	public var path: String
	/// the decoded `?a=1&b=2` pairs. a repeated key keeps its first value.
	public var query: [String: String]
	/// the token minted for THIS render.
	///
	/// a page echoes it into `RuntimeConfig.renderToken` so the socket's frames
	/// can be bound back to this render's session. empty when the entropy source
	/// failed, in which case the page's events are refused under
	/// `WebUIServerConfig.requireRenderToken`.
	public var renderToken: RenderToken

	public init(
		path: String,
		query: [String: String] = [:],
		renderToken: RenderToken = RenderToken("")
	) {
		self.path = path
		self.query = query
		self.renderToken = renderToken
	}

	/// the percent-decoded value for `name`, or `nil`.
	public func value(_ name: String) -> String? {
		query[name]
	}
}

// MARK: - page region

/// the compile-time identity of the one element a document patches in place.
///
/// the page region is what a whole-page `refresh` and the `navigate` answer
/// replace. it is a `DOMTarget`, so a page names it once
/// (`.region(WebUIServer.pageRegion)`) and the id renders from the 8-byte
/// token — no call site spells the literal.
@IDScope
public enum ServerRegion {
	/// the element a document's in-place patch targets.
	case page
}

// MARK: - WebUIServer

/// one-call serving of a no-webui page: http page route, the framework asset
/// routes (engine, shell, client boot, css, wasm artifact) with cache
/// headers, `/ws` upgrade, `EventRouter` dispatch, ping/pong, read-idle
/// reaping, and an admission cap. replaces the per-executable NIO boilerplate
/// every reference host used to copy.
///
/// the `render` closure is called per request (fresh CSP nonce each time, the
/// documented best practice) and may inject a `RuntimeConfig` render token;
/// `router` is the same router the render registered into — re-rendering
/// replaces handler registrations idempotently (register is a dictionary
/// assignment), so a page can re-render with a stable router.
///
/// a `Service`: a host hands it to a `ServiceGroup` (or to
/// ``WebUIServerService``) and the group's graceful shutdown or cancellation
/// stops it through ``run()``.
public actor WebUIServer: Service {
	/// the request-aware render: receives the path and decoded query, so a page
	/// can vary by URL (deep links) as well as by router state.
	///
	/// async because a page that reflects live store state has to await it —
	/// a session store, a database, a filesystem scan. pre-rendering into a
	/// cache to satisfy a sync signature is how a page goes stale.
	///
	/// throwing: a render that throws is answered as a 500 carrying the host's
	/// error page (`WebUIServerConfig.onRenderFailure`) instead of dropping
	/// the connection. a closure that never throws needs no `try`.
	public typealias RequestRender = @Sendable (WebUIServerRequest) async throws -> String

	/// the typed page-region target: the element a whole-page `refresh` and
	/// the `navigate` answer replace.
	///
	/// a page renders it as `.region(WebUIServer.pageRegion)`, and the
	/// server's own page-region frame addresses the same token — so the two
	/// can never spell two ids.
	public static let pageRegion = ServerRegion.page

	private let config: WebUIServerConfig
	private let logger: Logger
	private var lifecycle: Lifecycle?
	/// the runner `start()` built — held so diagnostics (the refresh state's
	/// size) can be read without reaching into a serving process.
	var runner: Runner?
	/// how many websocket frames the decoder refused as over budget since this
	/// server started.
	///
	/// a refusal is answered before the frame reaches the router: nio's decoder
	/// throws on the length word, the protocol error handler writes a 1009
	/// (`messageTooLarge`) close and drops the connection. this counts those, so
	/// "the budget is enforced" is a number a test can read rather than a claim
	/// about a client's own behaviour. it counts refusals, not clean closes.
	public private(set) var refusedFrameCount = 0
	/// the typed route table that answers the page path (and, at the
	/// deprecated inits, nothing else). the framework's own asset routes are
	/// matched before it, so a route can neither shadow nor disable them.
	private let pageRouter: Router

	/// serve a typed route table, routing events through a host-owned ``EventRouter``.
	///
	/// additive beside ``init(router:config:logger:)``, which mints its own event
	/// router: that suits a host whose handlers all register during render
	/// (`.onX`/`controlAttributes`, which write into the server's router for the
	/// render's session). a host that wires handlers *explicitly* — the
	/// `router.register(_:for:)` shape, whose HOST table is the single-page
	/// host's path — must hand its router in, or every registration lands in a
	/// router nothing consults. the label is distinct, so the two inits never
	/// compete in overload resolution.
	///
	/// the router's host table is boot-time configuration: ``start()`` seals it
	/// before the listener accepts a frame, so a registration made after serve
	/// is refused (and logged) rather than silently landed. register here, in the
	/// host's own `init`, or inside a render pass with an explicit session.
	public init(
		router: Router,
		eventRouter: EventRouter,
		config: WebUIServerConfig = WebUIServerConfig(),
		buildStamp: String? = nil,
		logger: Logger = Logger(label: "webui.server")
	) {
		self.config = config
		self.logger = logger
		self.router = eventRouter
		self.pageRouter = router
		self.buildStamp = buildStamp
		self.sinks = ConnectionSinks(logger: logger)
	}

	/// serve a typed route table: many paths, path parameters, methods, and
	/// the engine's `navigate` answered. this actor owns its event router —
	/// handlers a page wires through `.onX`/`controlAttributes` register into
	/// it, exactly as they did with the render-closure inits.
	///
	/// the router this init builds carries the config's caps, so
	/// `WebUIServerConfig.maxSessions`/`maxHandlers` are the numbers the table
	/// actually enforces (the doc claim on ``RenderToken``). an init that takes
	/// a caller's `EventRouter` leaves those limits to the caller.
	public init(
		router: Router,
		config: WebUIServerConfig = WebUIServerConfig(),
		buildStamp: String? = nil,
		logger: Logger = Logger(label: "webui.server")
	) {
		self.config = config
		self.logger = logger
		self.router = EventRouter(maxHandlers: config.maxHandlers, maxSessions: config.maxSessions)
		self.pageRouter = router
		self.buildStamp = buildStamp
		self.sinks = ConnectionSinks(logger: logger)
	}

	private let router: EventRouter
	/// the build this process serves, compared against every socket's hello
	/// frame. `nil` — the default — answers no hello at all, so a host that
	/// never minted a stamp serves exactly the bytes it always did.
	private let buildStamp: String?
	/// the connected pages a push reaches. created at init, so a broadcast
	/// issued before `start()` is a no-op rather than a crash.
	private let sinks: ConnectionSinks
	/// fired by `stop()`; the accept loop races it so a connected page cannot
	/// hold the process open.
	private let shutdown = ShutdownSignal()

	/// serve until the lifecycle framework asks the server to stop — the
	/// `Service` door, so a host can hand a ``WebUIServer`` itself to a
	/// `ServiceGroup` instead of wrapping it in ``WebUIServerService``.
	///
	/// the graceful-shutdown handler and the cancellation handler are one
	/// action: both fire the same one-shot ``ShutdownSignal`` the accept loop
	/// inside ``start()`` races. the handler is synchronous and `@Sendable` by
	/// signature, and the signal's `fire()` is synchronous too, so no actor hop
	/// and no unstructured `Task` is involved — the race itself stays inside
	/// `start()`'s structured task group.
	public func run() async throws {
		let shutdown = self.shutdown
		try await withTaskCancellationOrGracefulShutdownHandler {
			try await start()
		} onCancelOrGracefulShutdown: {
			shutdown.fire()
		}
	}

	/// bind and serve until `stop()` or process exit.
	public func start() async throws {
		DesignSystemAssets.prewarm()
		let cfg = config
		let runner = Runner(router: router, pageRouter: pageRouter, config: cfg, buildStamp: buildStamp, logger: logger, sinks: sinks)
		self.runner = runner
		let group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)
		let bootstrap = ServerBootstrap(group: group)
			.serverChannelOption(ChannelOptions.backlog, value: 128)
			.serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
			// request/response traffic here is small and latency-shaped (a ws frame
			// is ~60 bytes), so nagle + delayed-ack can add tens of ms on a real
			// network. nio enables this for client channels but not for accepted
			// children, so set it explicitly.
			.childChannelOption(ChannelOptions.tcpOption(.tcp_nodelay), value: 1)

		// the host's boot wiring is complete by the time `start()` runs: every
		// registration made through `init(router:eventRouter:…)` (and every
		// `@WireGroup` registrar a host runs in its own init) has landed in the
		// host table. seal it BEFORE the listener accepts a frame, so a late
		// registration is a logged refusal instead of a table that grows under a
		// live server. `init`-time wiring is untouched: nothing seals at init.
		router.sealHostRegistrations()

		// a fail-closed upgrade gate with no authorizer refuses every socket;
		// say so once at boot rather than leave a silent 403 on every page.
		if cfg.requireSessionAtUpgrade, cfg.authorizer == nil {
			logger.warning("WebUIServer: requireSessionAtUpgrade is on with no authorizer — every /ws upgrade will be refused with 403")
		}

		let channel: NIOAsyncChannel<EventLoopFuture<ServerUpgradeResult>, Never> = try await bootstrap.bind(
			host: cfg.host,
			port: cfg.port
		) { channel in
			channel.eventLoop.makeCompletedFuture {
				// admission: bare connects count; at capacity the seam refuses.
				// the decision (and, when its disposition says so, the 503 the
				// client sees) lives in `Admission.swift` — not here — so a
				// later stage can own capacity policy without editing this
				// bootstrap.
				guard let pass = runner.admission.admit(channel) else {
					return channel.eventLoop.makeFailedFuture(ServerGateError.atCapacity)
				}
				try channel.pipeline.syncOperations.addHandler(
					IdleStateHandler(readTimeout: .seconds(cfg.readIdleSeconds))
				)
				try channel.pipeline.syncOperations.addHandler(ServerIdleCloseHandler())
				try channel.pipeline.syncOperations.addHandler(ServerGateReleaser(pass: pass))

				// the upgrade request belongs to this connection only, so it is
				// carried here rather than in a table: `shouldUpgrade` sees the
				// head, the pipeline handler sees the channel, and nothing else
				// sees either.
				let upgradeRequest = Mutex<HTTPRequest?>(nil)
				let upgrader = Runner.makeWebSocketUpgrader(
					config: cfg,
					upgradeRequest: upgradeRequest,
					onRefusedFrame: { Task { await self.recordRefusedFrame() } }
				)
				let upgradeConfig = NIOTypedHTTPServerUpgradeConfiguration(
					upgraders: [upgrader],
					notUpgradingCompletionHandler: { channel in
						channel.eventLoop.makeCompletedFuture {
							try channel.pipeline.syncOperations.addHandler(ServerHTTPResponsePartHandler())
							let http = try NIOAsyncChannel<
								HTTPServerRequestPart,
								HTTPPart<HTTPResponseHead, ByteBuffer>
							>(wrappingChannelSynchronously: channel)
							return ServerUpgradeResult.http(http)
						}
					}
				)
				let pipelineConfig = NIOUpgradableHTTPServerPipelineConfiguration(
					upgradeConfiguration: upgradeConfig
				)
				let upgradeFuture = try channel.pipeline.syncOperations.configureUpgradableHTTPServerPipeline(
					configuration: pipelineConfig
				)
				// a declined upgrade never reaches `handleHTTP`: nio's typed
				// upgrade handler does not buffer the request head while it
				// awaits an upgrader, so the refused request surfaces only as
				// an `unsupportedWebSocketTarget` error along the pipeline.
				// this responder catches that error and writes the same 403 the
				// accept-time gate in `handleHTTP` writes for a tokenless
				// `GET /ws`.
				if cfg.requireSessionAtUpgrade {
					try channel.pipeline.syncOperations.addHandler(
						ServerDeclinedUpgradeResponder()
					)
				}
				return upgradeFuture
			}
		}

		self.lifecycle = Lifecycle(channel: channel)
		logger.info(
			"WebUIServer serving \(config.pagePath) on http://\(config.host):\(config.port) (ws://\(config.host):\(config.port)/ws)"
		)

		// the accept loop owns the loop group's lifetime: the connections
		// already accepted drain first, and only then does the group stop.
		// shutting the group down from `stop()` instead races a handler that
		// is still running — swift-nio answers that with "Cannot schedule
		// tasks on an EventLoop that has already shut down", and upgrades the
		// race to a forced crash in a later release.
		//
		// the shutdown signal is raced against the accept loop because closing
		// the listener is not enough: the group scope waits for the connection
		// handlers, and a handler parked on an idle websocket has no reason to
		// leave on its own. cancelling the accept loop propagates to those
		// children, and closing the live sockets (the shutdown branch below, or
		// `stop()`) is what lets a handler whose ring is drained by an idle page
		// leave at once.
		//
		// both branches are children of this one group: the signal waiter closes
		// the sockets when it wins, so the teardown is structured rather than a
		// fire-and-forget close from the signal's own firing context.
		let signal = self.shutdown
		let sinks = self.sinks
		do {
			try await withThrowingTaskGroup(of: Void.self) { group in
				group.addTask {
					try await withThrowingDiscardingTaskGroup { children in
						try await channel.executeThenClose { inbound in
							for try await negotiationFuture in inbound {
								children.addTask {
									await runner.handle(negotiationFuture)
								}
							}
						}
					}
				}
				group.addTask {
					await signal.wait()
					// an idle websocket never leaves on its own: closing the
					// live sockets here is what lets the connection handlers
					// unwind once the accept loop is cancelled.
					sinks.closeAll()
				}
				// whichever finishes first wins; the other is cancelled so the
				// scope can exit.
				_ = try await group.next()
				group.cancelAll()
			}
			// the listener is closed and every connection drained: the server is
			// no longer serving, so a later `stop()` has nothing left to stop.
			self.lifecycle = nil
			try await group.shutdownGracefully()
		} catch {
			self.lifecycle = nil
			try? await group.shutdownGracefully()
			throw error
		}
	}

	/// close the listener and every live socket. the accept loop drains the
	/// connections already accepted and shuts the event loop group down itself,
	/// so a handler never schedules work on a loop that has already stopped.
	///
	/// sockets are closed first, deliberately: `shutdownGracefully` waits for
	/// every channel, and a connected page holds its websocket open indefinitely,
	/// so closing only the listener left the group waiting on a client that had
	/// no reason to leave. an idle socket is not in-flight work to drain.
	public func stop() async {
		guard let lifecycle else { return }
		self.lifecycle = nil
		// fire first: the accept loop is racing this, and the connection
		// handlers only unwind once it is cancelled.
		shutdown.fire()
		sinks.closeAll()
		try? await lifecycle.channel.channel.close().get()
	}

	// MARK: - server-initiated push

	/// push fragments to every connected page, with no inbound event to answer.
	///
	/// the engine applies an update by element id, so a page that does not
	/// render the id ignores it and one push reaches every page that does.
	/// this is how a host streams a turn, reports background progress, or
	/// refreshes a panel that changed on disk.
	public func broadcast(_ updates: [FragmentUpdate]) async {
		guard !updates.isEmpty else { return }
		let frame = WSOutgoing.update(fragments: updates)
		guard let runner else {
			await sinks.broadcast(frame.jsonBytes)
			return
		}
		await runner.broadcast(frame)
	}

	/// push one frame to every socket bound to `session` — the session-scoped
	/// push seam for a host that has no inbound event to answer. a no-op before
	/// `start()` and when no socket is bound to `session`; never reaches a
	/// socket bound to another session.
	func pushFrame(_ frame: WSOutgoing, to session: RenderSessionID) async {
		guard let runner else { return }
		await runner.fanOut(runner.guarded(frame, for: session), session: session)
	}

	/// push one binary (WUI2) frame to every connected page.
	///
	/// the binary analogue of ``broadcast(_:)``: a room or presence producer
	/// hands the frame here and each socket's outbound ring queues it. an
	/// ephemeral presence frame is coalesced per `(roomID, peerID)` — a newer
	/// frame replaces the pending one, so a cursor flood costs one slot per
	/// peer rather than one frame per move.
	public func broadcast(binary frame: WSBinaryFrame) async {
		await sinks.broadcastBinary(frame)
	}

	/// push one binary (WUI2) frame to the named connections only.
	///
	/// the room arm beside ``broadcast(binary:)``: a room leader's socket is the
	/// one a durable op or a coalesced presence frame travels through, and the
	/// leader mirrors it to its own peers. an id that closed between the
	/// snapshot and the enqueue is simply absent.
	public func send(binary frame: WSBinaryFrame, to connections: [Int]) async {
		guard !connections.isEmpty else { return }
		await sinks.sendBinary(frame, to: connections)
	}

	/// how many pages are connected right now (diagnostics and tests).
	public var connectedPages: Int {
		sinks.count
	}

	/// how many http requests this server has read (diagnostics: an offline
	/// reload is proven by this number not moving).
	public var servedRequestCount: Int {
		runner?.servedRequestCount ?? 0
	}

	/// how many binary (WUI2) frames the server accepted since it started.
	public var receivedBinaryFrameCount: Int {
		runner?.receivedBinaryFrameCount ?? 0
	}

	/// how many binary frames the server refused as oversized or malformed.
	public var refusedBinaryFrameCount: Int {
		runner?.refusedBinaryFrameCount ?? 0
	}

	/// how many sockets were disconnected as slow consumers — a ring that
	/// stayed over budget past its drain window.
	public var evictedSocketCount: Int {
		sinks.evictedCount
	}

	/// re-render the page `session` last rendered and fan the diff out to every
	/// socket bound to that session — the producer's door to the refresh
	/// `HandlerOutcome.refresh` performs.
	///
	/// an outcome carries **no session** (§22.2): the dispatch session is the
	/// authority, so no value a handler returns can name another page. a host
	/// that has no event to answer — a file landed, a background job finished, a
	/// store changed on disk — has no dispatch session to borrow, and this is the
	/// door it calls instead. it names the session whose page should be
	/// re-rendered, and nothing else changes: the render is the same one the
	/// outcome path performs.
	///
	/// **the remembered render's principal wins.** the request this builds
	/// carries `remembered.principal ?? nil`, exactly as the outcome path's does,
	/// so a producer refresh re-renders the page as the identity that rendered it
	/// — never as nobody, and never as whoever happens to be asking. a page
	/// rendered for one identity stays that identity's page across a refresh.
	///
	/// **no second baseline owner, no second differ.** the pass routes through
	/// the same `lastRender`/`diffFrame`/`fanOut` and the same
	/// `router.begin(session, preservingRegistrations: true)` a handler refresh
	/// takes, so the two doors cannot drift in what a refresh means: the bytes
	/// are diffed against this session's baseline, and a re-render that
	/// reproduces the page sends nothing at all.
	///
	/// **a session with no page answers its sockets.** an unknown session, or one
	/// whose remembered page was evicted at `WebUIServerConfig.maxSessions`, gets
	/// the existing `refresh` error frame (`code: "refresh"`, "this session has
	/// no page to refresh") on every socket bound to it — never silence, which a
	/// page cannot tell from a refresh that changed nothing.
	///
	/// - Parameter session: the render session whose page should be refreshed.
	public func refresh(session: RenderSessionID) async {
		// no runner means `start()` has not run: nothing has been rendered and no
		// socket can be bound, so there is nothing for a refresh to reach. it is
		// the same no-op `broadcast` is before start, not an error a host must
		// learn to handle.
		await runner?.refresh(session: session, principal: nil)
	}

	// MARK: - frame budget

	/// record one frame the websocket decoder refused as over budget: one
	/// count, one warning.
	///
	/// called from a socket's pipeline, which is why the counter is actor state
	/// and not a lock: the increment and the log line are one isolated step, so
	/// a test that reads `refusedFrameCount == 1` has also observed the warning
	/// that belongs to it.
	func recordRefusedFrame() {
		refusedFrameCount += 1
		logger.warning(
			"WebUIServer: refused a websocket frame over the \(config.maxFrameSize)-byte budget — closed with 1009 (message too large)"
		)
	}

	/// the router this server dispatches through: the one it built from
	/// `config.maxSessions`/`maxHandlers`, or the `EventRouter` its host passed
	/// in. package-visible so a test can assert the config caps reached the
	/// table without standing up a socket.
	package var eventRouter: EventRouter {
		router
	}

	/// the refresh state's size, for tests and diagnostics: how many sessions
	/// remember a page, how many hold a diff baseline, and how many sockets are
	/// bound to a session.
	///
	/// the first two are capped by `maxSessions` and the third by
	/// `maxConnections` — a test reads these to prove the refresh state is
	/// bounded, never to reach into it. zero before ``start()``.
	package var refreshStateCounts: (renders: Int, baselines: Int, bindings: Int) {
		runner?.refreshStateCounts ?? (0, 0, 0)
	}

	// MARK: - lifecycle state

	struct Lifecycle: Sendable {
		let channel: NIOAsyncChannel<EventLoopFuture<ServerUpgradeResult>, Never>
	}
}

// MARK: - the typed patch answer
//
// a handler's answer is a ``HandlerOutcome``; the socket carries ``WSOutgoing``
// frames. a `FragmentPatch` is the typed spelling of one of those frames —
// `(id, html)` with the target declared as a `DOMTarget` and the content as a
// `ViewNode` — so the door onto the outcome is where the two meet.

extension HandlerOutcome {
	/// a handler answer that carries one typed ``FragmentPatch``.
	///
	/// the patch is serialized through ``FragmentUpdate/init(_:)`` — the one
	/// door that renders a patch's `ViewNode` into the frame's bytes, through the
	/// same arena walk the page renders — so an answer written this way produces
	/// exactly the frame a hand-built `FragmentUpdate(id:html:)` produces.
	///
	/// the patch's content is materialized here, when the handler answers,
	/// because the outcome vocabulary carries frames and not patches (changing
	/// that shape is the wire leaf's call, not this module's). a content node
	/// that carries an unnamed control therefore needs the answer to run inside a
	/// render pass — the same requirement a hand-built
	/// `FragmentUpdate(id:html:)` has, because both render the node where they
	/// are written.
	public static func patch(_ patch: FragmentPatch) -> HandlerOutcome {
		.fragments([FragmentUpdate(patch)])
	}
}

// MARK: - upgrade result

enum ServerUpgradeResult: Sendable {
	/// an upgraded socket, plus the request it upgraded from: the one identity
	/// a page presents before its first frame, and therefore what the lifecycle
	/// observer's session is resolved from.
	case websocket(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>, request: HTTPRequest)
	case http(NIOAsyncChannel<HTTPServerRequestPart, HTTPPart<HTTPResponseHead, ByteBuffer>>)
}

enum ServerGateError: Error {
	case atCapacity
}

// MARK: - frame budget observation

/// sees an over-budget frame where nio raises it, once per refusal.
///
/// the decoder throws `NIOWebSocketError.invalidFrameLength` on the frame's
/// length word and nio's protocol error handler answers it with a 1009 close
/// and drops the connection. that close races the error for the socket's async
/// stream — a close that completes synchronously finishes the stream cleanly,
/// and the error then has no reader — so a `catch` around the read loop sees a
/// refusal only sometimes. errors are always forwarded toward the tail of the
/// pipeline, so this handler sees all of them, and is the server's one place
/// that counts one.
final class FrameBudgetObserver: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = WebSocketFrame

	private let refused: @Sendable () -> Void

	init(refused: @escaping @Sendable () -> Void) {
		self.refused = refused
	}

	func errorCaught(context: ChannelHandlerContext, error: Error) {
		if let webSocketError = error as? NIOWebSocketError,
			case .invalidFrameLength = webSocketError
		{
			refused()
		}
		context.fireErrorCaught(error)
	}
}

// MARK: - shutdown signal

/// a one-shot signal. `fire()` releases every waiter, and a waiter that arrives
/// after the signal returns immediately — so a `stop()` that lands before
/// `start()` still stops the server, and a second `stop()` is harmless.
final class ShutdownSignal: Sendable {
	private struct State {
		var fired = false
		var waiters: [CheckedContinuation<Void, Never>] = []
	}
	private let state = Mutex<State>(State())

	func wait() async {
		// `CheckedContinuation` is not cancellation-aware: a waiter that is
		// cancelled while suspended would never resume, and a task group cannot
		// leave its scope while a child is still suspended. cancelling the wait
		// is a shutdown request, so the cancellation handler fires the signal.
		await withTaskCancellationHandler {
			await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
				let alreadyFired = state.withLock { s -> Bool in
					guard !s.fired else { return true }
					s.waiters.append(continuation)
					return false
				}
				if alreadyFired { continuation.resume() }
			}
		} onCancel: {
			fire()
		}
	}

	func fire() {
		let pending = state.withLock { s -> [CheckedContinuation<Void, Never>] in
			s.fired = true
			let all = s.waiters
			s.waiters.removeAll()
			return all
		}
		for continuation in pending { continuation.resume() }
	}
}

// MARK: - query parsing

/// parse an `a=1&b=2` query string into decoded pairs. `+` decodes to a space
/// (form encoding) and `%XX` to its byte; a malformed escape stays verbatim
/// rather than being dropped, so a bad parameter cannot silently vanish. the
/// first value wins for a repeated key.
func parseQuery(_ text: String) -> [String: String] {
	guard !text.isEmpty else { return [:] }
	var out: [String: String] = [:]
	for pair in text.split(separator: "&", omittingEmptySubsequences: true) {
		let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
		let name = percentDecode(parts[0])
		guard !name.isEmpty, out[name] == nil else { continue }
		out[name] = parts.count == 2 ? percentDecode(parts[1]) : ""
	}
	return out
}

/// percent-decode one url component. invalid escapes pass through unchanged.
func percentDecode(_ text: Substring) -> String {
	guard text.contains("%") || text.contains("+") else { return String(text) }
	let input = Array(text.utf8)
	var bytes: [UInt8] = []
	bytes.reserveCapacity(input.count)
	var i = 0
	while i < input.count {
		let byte = input[i]
		if byte == 0x2B {                                    // '+'
			bytes.append(0x20)
			i += 1
		} else if byte == 0x25, i + 2 < input.count,         // '%XX'
			let hi = HexCodec.nibble(input[i + 1]), let lo = HexCodec.nibble(input[i + 2]) {
			bytes.append(hi << 4 | lo)
			i += 3
		} else {
			bytes.append(byte)
			i += 1
		}
	}
	return String(decoding: bytes, as: UTF8.self)
}

// MARK: - the dev reload door

/// the dev-only reload door (N4b): one loopback `POST`, one broadcast.
///
/// the decision is a value function rather than three conditions inline, so the
/// guard has one spelling and a test can drive it without a socket. a
/// production config (`devReload == false`) answers ``Verdict/absent`` for
/// every request — the same path that leaves an unmatched request to the
/// router — so the route does not exist rather than existing and refusing.
package enum DevReloadDoor {
	/// the route `dev watch` posts to.
	package static let path = "/__webui/dev-reload"
	/// the header the watcher sends. a nonce for the watcher, not
	/// authentication: the loopback check is what bounds the door.
	package static let header = "X-WebUI-Dev"
	/// the frame every connected page receives, byte for byte — a plain object
	/// with a `type`, the shape the engine's dispatcher already parses.
	package static let frame = "{\"type\":\"dev-reload\"}"

	package enum Verdict: Equatable, Sendable {
		/// not this door: the request takes the ordinary path (router → 404).
		case absent
		/// the door, but the guard failed: answer 403 and broadcast nothing.
		case refused
		/// the door, admitted: answer 204 and broadcast.
		case accepted
	}

	/// the whole guard: the door must be enabled, the request must be the
	/// door's `POST`, the watcher's header must be present, and the peer must
	/// be loopback.
	package static func verdict(
		devReload: Bool,
		method: HTTPMethod,
		path: String,
		header: String?,
		isLoopback: Bool
	) -> Verdict {
		guard devReload, method == .post, path == DevReloadDoor.path else { return .absent }
		guard header == "1", isLoopback else { return .refused }
		return .accepted
	}
}
