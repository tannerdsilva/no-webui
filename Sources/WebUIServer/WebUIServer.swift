import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import Synchronization
import WebUI
import WebUIWire
import WebUIDesignSystem

// MARK: - cached assets

/// pre-encoded response bytes for the framework's own assets. they are fixed
/// for the life of the process, and the stylesheet is 320 KB — re-encoding it
/// per request would copy it twice for nothing.
private enum CachedAssets {
	static let css = ByteBuffer(string: DesignSystemAssets.minifiedCss)
	static let engine = ByteBuffer(string: WebUIAssets.engine)
	static let engineExt = ByteBuffer(string: WebUIAssets.engineExt)
	static let surface = ByteBuffer(string: WebUIAssets.surface)
	static let link = ByteBuffer(string: WebUIAssets.link)
	static let shell = ByteBuffer(string: WebUIAssets.shell)
	static let worker = ByteBuffer(string: WebUIAssets.worker)
	static let devHUD = ByteBuffer(string: WebUIAssets.devHUD)
	/// the build-time pre-compressed variants, served when the client accepts gzip.
	/// `nil` when the build host had no `gzip`, in which case the raw bytes serve.
	/// the runtime never compresses anything — see `WebUIAssetTool.gzipBase64`.
	static let cssGzip = WebUIAssets.cssGzip.map { ByteBuffer(bytes: $0) }
	static let engineGzip = WebUIAssets.engineGzip.map { ByteBuffer(bytes: $0) }
	static let engineExtGzip = WebUIAssets.engineExtGzip.map { ByteBuffer(bytes: $0) }
	static let surfaceGzip = WebUIAssets.surfaceGzip.map { ByteBuffer(bytes: $0) }
	static let linkGzip = WebUIAssets.linkGzip.map { ByteBuffer(bytes: $0) }
	static let shellGzip = WebUIAssets.shellGzip.map { ByteBuffer(bytes: $0) }
	static let workerGzip = WebUIAssets.workerGzip.map { ByteBuffer(bytes: $0) }
	static let devHUDGzip = WebUIAssets.devHUDGzip.map { ByteBuffer(bytes: $0) }
	/// the build-time brotli variants (D19), preferred over gzip when the client
	/// accepts `br`. `nil` when the build host had no `brotli`, in which case the
	/// gzip variant (or the raw bytes) serves.
	static let cssBrotli = WebUIAssets.cssBrotli.map { ByteBuffer(bytes: $0) }
	static let engineBrotli = WebUIAssets.engineBrotli.map { ByteBuffer(bytes: $0) }
	static let engineExtBrotli = WebUIAssets.engineExtBrotli.map { ByteBuffer(bytes: $0) }
	static let surfaceBrotli = WebUIAssets.surfaceBrotli.map { ByteBuffer(bytes: $0) }
	static let linkBrotli = WebUIAssets.linkBrotli.map { ByteBuffer(bytes: $0) }
	static let shellBrotli = WebUIAssets.shellBrotli.map { ByteBuffer(bytes: $0) }
	static let workerBrotli = WebUIAssets.workerBrotli.map { ByteBuffer(bytes: $0) }
	static let devHUDBrotli = WebUIAssets.devHUDBrotli.map { ByteBuffer(bytes: $0) }

	/// one strong validator per representation, computed once: hashing the 320 kb sheet on
	/// every request would cost more than serving it. the gzip variant gets its own tag
	/// because a range over it addresses gzip octets.
	static let cssTag = entityTag(css)
	static let cssGzipTag = cssGzip.map(entityTag)
	static let cssBrotliTag = cssBrotli.map(entityTag)
	static let engineTag = entityTag(engine)
	static let engineGzipTag = engineGzip.map(entityTag)
	static let engineBrotliTag = engineBrotli.map(entityTag)
	static let engineExtTag = entityTag(engineExt)
	static let engineExtGzipTag = engineExtGzip.map(entityTag)
	static let engineExtBrotliTag = engineExtBrotli.map(entityTag)
	static let surfaceTag = entityTag(surface)
	static let surfaceGzipTag = surfaceGzip.map(entityTag)
	static let surfaceBrotliTag = surfaceBrotli.map(entityTag)
	static let linkTag = entityTag(link)
	static let linkGzipTag = linkGzip.map(entityTag)
	static let linkBrotliTag = linkBrotli.map(entityTag)
	static let workerTag = entityTag(worker)
	static let workerGzipTag = workerGzip.map(entityTag)
	static let workerBrotliTag = workerBrotli.map(entityTag)
	static let devHUDTag = entityTag(devHUD)
	static let devHUDGzipTag = devHUDGzip.map(entityTag)
	static let devHUDBrotliTag = devHUDBrotli.map(entityTag)

	/// one strong validator per representation of a *sheet variant* (the full
	/// sheet and each pruned shard). hashed once, on first request, because a
	/// shard's etag is derived from its bytes rather than pinned at build time —
	/// and a 130 kb rehash on every request would cost more than the response.
	struct SheetTags {
		let plain: String
		let gzip: String?
		let brotli: String?
	}

	private static let sheetTags = Mutex<[String: SheetTags]>([:])

	static func tags(for sheet: DesignSystemAssets.Sheet) -> SheetTags {
		if let cached = sheetTags.withLock({ $0[sheet.tag] }) { return cached }
		let plain = ByteBuffer(string: sheet.css)
		let computed = SheetTags(
			plain: entityTag(plain),
			gzip: sheet.gzip.map { entityTag(ByteBuffer(bytes: $0)) },
			brotli: sheet.brotli.map { entityTag(ByteBuffer(bytes: $0)) }
		)
		sheetTags.withLock { $0[sheet.tag] = computed }
		return computed
	}
}

// MARK: - host assets

/// one asset a host serves alongside the framework's own.
///
/// `WebUIServer` already serves the design-system stylesheet, the engine, and
/// the shell. this is the seam for everything else an app ships — vendor
/// css/js, woff2 fonts, app scripts — so a host never keeps a second http
/// server just to answer asset paths.
///
/// the framework routes win: a host asset whose path collides with
/// `/__assets/css`, `/__assets/css.<sha>`, `/ui/webui-engine.js`,
/// `/ui/webui-engine-ext.js`, `/ui/webui-abi-surface.js`,
/// `/ui/webui-abi-link.js`, `/ui/webui-worker.js`,
/// or `/ui/webui-shell.js` is never reached.
public struct WebUIServerAsset: Sendable {
	/// the response body. `text` covers css/js/html; `bytes` covers binary
	/// payloads (fonts) that must not round-trip through `String`.
	public enum Body: Sendable {
		case text(String)
		case bytes([UInt8])
	}

	/// the exact request path, e.g. `/ui/vendor/katex/katex.min.css`. matched
	/// after the query string is stripped, so a cache-busting `?v=41` still
	/// resolves.
	public var path: String
	public var body: Body
	/// the `Content-Type` header value.
	public var contentType: String
	/// `Cache-Control: max-age=<seconds>`. `nil` emits `no-store`.
	public var cacheSeconds: Int?
	/// append `, immutable` to the cache policy. for a content-addressed response — a
	/// ``WebUIAsset`` registration, whose url carries the stamp of the bytes it serves —
	/// revalidation can never find anything new, so it is pure overhead. has no effect when
	/// ``cacheSeconds`` is `nil`: without a policy there is nothing to extend, and the
	/// response is `no-store`.
	public var immutable: Bool
	/// a **pre-compressed** variant of ``body`` (gzip bytes), served when the client's
	/// `Accept-Encoding` allows it; `nil` serves ``body`` to every client.
	///
	/// the compression happens at the host's build time, never in this server: the runtime
	/// links no compressor, so a host that wants the smaller transfer ships both forms —
	/// the same arrangement the framework's own sheet and engine use.
	public var gzip: [UInt8]?

	public init(
		path: String, body: Body, contentType: String,
		cacheSeconds: Int? = nil, immutable: Bool = false, gzip: [UInt8]? = nil
	) {
		self.path = path
		self.body = body
		self.contentType = contentType
		self.cacheSeconds = cacheSeconds
		self.immutable = immutable
		self.gzip = gzip
	}

	/// a utf-8 text asset (css, js, html).
	public static func text(
		_ path: String,
		_ text: String,
		contentType: String,
		cacheSeconds: Int? = nil,
		immutable: Bool = false,
		gzip: [UInt8]? = nil
	) -> WebUIServerAsset {
		WebUIServerAsset(
			path: path, body: .text(text), contentType: contentType,
			cacheSeconds: cacheSeconds, immutable: immutable, gzip: gzip
		)
	}

	/// a binary asset (fonts, images).
	public static func bytes(
		_ path: String,
		_ bytes: [UInt8],
		contentType: String,
		cacheSeconds: Int? = nil,
		immutable: Bool = false,
		gzip: [UInt8]? = nil
	) -> WebUIServerAsset {
		WebUIServerAsset(
			path: path, body: .bytes(bytes), contentType: contentType,
			cacheSeconds: cacheSeconds, immutable: immutable, gzip: gzip
		)
	}
}

// MARK: - shipped asset (runtime value)

/// one value that owns a shipped asset's bytes, address, variant and cache policy.
///
/// the pairing that used to be hand-maintained per asset — the url a document links and the
/// path the server registers — is derived from this single value instead: ``url`` is
/// ``registration``'s path plus the `?v=` stamp, and ``registration`` always registers the
/// *bare* path. the server matches host assets after stripping the query, so a registration
/// carrying its stamp would answer 404 for the whole asset (the failure mode is pinned as a
/// test, not a comment). immutable caching is part of the value rather than something a host
/// remembers to ask for, for the same reason: the url changes exactly when the bytes do.
///
/// a host builds one per served asset and hands `url` to the document and `registration` to
/// ``WebUIServerConfig/assets``.
public struct WebUIAsset: Sendable {
	/// the bare request path, e.g. `/ui/style.css`. the stamp rides the url, never this.
	public let path: String
	/// the payload, exactly as it ships.
	public let bytes: [UInt8]
	/// the pre-compressed variant, or `nil` when the build host had no `gzip`.
	public let gzip: [UInt8]?
	/// the `Content-Type` header value.
	public let contentType: String
	/// the address the url carries: the first 12 hex characters of the sha256 of ``bytes``,
	/// computed once at init — the same convention ``WebUIShippedAsset/stamp`` declares.
	public let stamp: String

	public init(path: String, bytes: [UInt8], gzip: [UInt8]? = nil, contentType: String) {
		self.path = path
		self.bytes = bytes
		self.gzip = gzip
		self.contentType = contentType
		self.stamp = String(SHA256Digest.hex(bytes).prefix(12))
	}

	/// a utf-8 text asset.
	public init(path: String, text: String, gzip: [UInt8]? = nil, contentType: String) {
		self.init(path: path, bytes: Array(text.utf8), gzip: gzip, contentType: contentType)
	}

	/// what a document links: the bare path plus the `?v=<12 hex>` stamp.
	public var url: String { "\(path)?v=\(stamp)" }

	/// what the server registers: the bare path, a year-long immutable cache, the
	/// pre-compressed variant attached.
	public var registration: WebUIServerAsset {
		WebUIServerAsset(
			path: path, body: .bytes(bytes), contentType: contentType,
			cacheSeconds: 31536000, immutable: true, gzip: gzip
		)
	}
}

public extension WebUIAsset {
	/// the runtime value for a build-produced conformance — the shape generated code hands
	/// the server: the conformance's bytes, variant and content type, served at `path`.
	///
	/// the stamp is recomputed from ``WebUIShippedAsset/body``, not copied from the
	/// conformance's declared ``WebUIShippedAsset/stamp``. the two agree for every
	/// in-contract conformance — ``WebUIBuild`` pins the literal against the bytes it emits —
	/// and recomputing means a payload edited without its literal cannot keep an old url
	/// alive in a year-long cache.
	init(_ shipped: any WebUIShippedAsset.Type, path: String) {
		self.init(
			path: path, bytes: shipped.body, gzip: shipped.gzip, contentType: shipped.contentType
		)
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
public actor WebUIServer {
	public typealias Render = @Sendable () throws -> String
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

	/// the element id a document's page region carries for in-place
	/// navigation: the `navigate` answer patches this element. a page without
	/// it is still answered (the engine skips an element it cannot find); a
	/// path the router cannot answer is answered with a full-page redirect.
	///
	/// the typed door is ``pageRegion``: a page names the region once and the
	/// id renders from its token. this string spelling stays for the wave-2–4
	/// consumers that still hand it to `Div(id:)`; `U30` deprecates it once
	/// every page adopts ``pageRegion``.
	public static let pageRegionID = "webui-page"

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
	private var runner: Runner?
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
				let upgrader = NIOTypedWebSocketServerUpgrader<ServerUpgradeResult>(
					// the frame budget the server declares and the page is told
					// about: a control-plane message, never a file. nio's own
					// default is 16 KiB, which a form payload can exceed.
					maxFrameSize: cfg.maxFrameSize,
					shouldUpgrade: { channel, head in
						guard head.method == .GET, head.uri == "/ws" else {
							return channel.eventLoop.makeSucceededFuture(nil)
						}
						// only when something would read it: a config with no
						// observer has no session to announce, so the unconfigured
						// path does no extra work and allocates nothing.
						if cfg.socketObserver != nil, cfg.authorizer != nil {
							upgradeRequest.withLock { $0 = Runner.upgradeRequest(head) }
						}
						return channel.eventLoop.makeSucceededFuture(HTTPHeaders())
					},
					upgradePipelineHandler: { channel, _ in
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
								FrameBudgetObserver(refused: { Task { await self.recordRefusedFrame() } })
							)
							let ws = try NIOAsyncChannel<WebSocketFrame, WebSocketFrame>(
								wrappingChannelSynchronously: channel
							)
							return ServerUpgradeResult.websocket(
								ws,
								request: upgradeRequest.withLock { $0 }
							)
						}
					}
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
				return try channel.pipeline.syncOperations.configureUpgradableHTTPServerPipeline(
					configuration: pipelineConfig
				)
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
		// children, which is what lets a server with a connected page exit.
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
					await self.shutdown.wait()
				}
				// whichever finishes first wins; the other is cancelled so the
				// scope can exit.
				_ = try await group.next()
				group.cancelAll()
			}
			try await group.shutdownGracefully()
		} catch {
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
		await sinks.broadcast(WSOutgoing.update(fragments: updates).jsonBytes)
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

// MARK: - deprecated render inits

extension WebUIServer {
	/// the single-route router the deprecated `render:`/`requestRender:` inits
	/// stand on: the page at `config.pagePath`, plus the historic
	/// `/index.html` alias, answered through the given string-rendering
	/// closure.
	private static func deprecatedPageRouter(
		config: WebUIServerConfig,
		render: @escaping RequestRender
	) -> Router {
		Router {
			Route(
				method: .get,
				pattern: PathPattern(config.pagePath),
				responder: LegacyPageResponder(render: render)
			)
			// "/index.html" was an alias for the page before the router
			// existed and stays one, so a deep link keeps resolving.
			if config.pagePath != "/index.html" {
				Route(
					method: .get,
					pattern: PathPattern("/index.html"),
					responder: LegacyPageResponder(render: render)
				)
			}
		}
	}
}

/// the responder behind the deprecated render inits: adapt the typed request
/// to the request-aware render closure and hand its string out as html.
private struct LegacyPageResponder: Responder {
	let render: WebUIServer.RequestRender

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let pageRequest = WebUIServerRequest(
			path: request.path,
			query: request.query,
			renderToken: request.renderToken
		)
		// the 1.x compat boundary: a `Render`/`RequestRender` closure answers a
		// String by contract (public typealias, frozen). this is the one place
		// that string becomes a page, and it is the framework — not a host —
		// that takes responsibility for it here. a host on the typed surface
		// never passes through this line.
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(try await render(pageRequest))))
	}
}

// MARK: - upgrade result

enum ServerUpgradeResult: Sendable {
	/// an upgraded socket, plus the request it upgraded from: the one identity
	/// a page presents before its first frame, and therefore what the lifecycle
	/// observer's session is resolved from.
	case websocket(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>, request: HTTPRequest?)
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

// MARK: - outbound ring

/// one frame queued for a socket's outbound ring.
struct OutboundFrame: Sendable, Equatable {
	/// which websocket opcode the frame is written with.
	enum Kind: Sendable, Equatable {
		case text
		case binary
	}

	/// the `(roomID, peerID)` slot an ephemeral presence frame occupies.
	/// one slot per peer: a newer presence frame replaces the pending one.
	struct PresenceKey: Sendable, Hashable {
		let roomID: UInt32
		let peerID: UInt32
	}

	let kind: Kind
	let bytes: [UInt8]
	/// `nil` for every frame that must not be coalesced (text and every
	/// non-presence binary lane).
	let presence: PresenceKey?
}

/// the bounded, per-socket outbound queue behind every websocket.
///
/// one socket, one ring, one drainer. producers enqueue; a drain task owned by
/// the socket's task group pops and writes. the ring is bounded by `maxBytes`
/// and `maxFrames` — whichever binds first — so a slow consumer cannot grow
/// the server's memory without bound.
///
/// **presence coalescing.** a frame whose ``OutboundFrame/presence`` slot is
/// set is queued once per `(roomID, peerID)`: a newer frame replaces the
/// pending one in place, so a cursor flood costs one slot per peer instead of
/// one frame per pointer move. ephemeral by definition — the newest state is
/// the whole value of the frame.
///
/// **wedged sockets.** `enqueue(_:within:)` waits up to `budget` for the drain
/// to make room. a ring that cannot make room inside that window returns
/// ``EnqueueResult/overflow``; the owner closes the socket with 1011 instead of
/// buffering forever. a single frame larger than `maxBytes` is accepted when
/// the ring is empty: the cap bounds queued work, not one frame's bytes, so a
/// maximum-size fragment can always be sent.
///
/// `final class` because the socket writer, the room fan-out and the drain task
/// must alias one queue: a value copy would fork queue depth and defeat the
/// per-socket bound (journal §6 heap table).
final class OutboundRing: Sendable {
	enum EnqueueResult: Sendable, Equatable {
		case enqueued
		case coalesced
		case overflow
		case closed
	}

	enum DrainOutcome: Sendable, Equatable {
		case closed
		case failed
	}

	private struct State: Sendable {
		/// the queued frames, oldest first. `head` is the first live index.
		var frames: [OutboundFrame] = []
		var head = 0
		/// presence slot → absolute frame index.
		var presenceSlots: [OutboundFrame.PresenceKey: Int] = [:]
		var byteCount = 0
		var closed = false
		var progress: UInt64 = 0
		var nextWaiterID: UInt64 = 0
		var waiters: [UInt64: CheckedContinuation<Bool, Never>] = [:]
	}

	let maxBytes: Int
	let maxFrames: Int
	/// how long an enqueue may wait for the drain before the socket is wedged.
	let budget: Duration
	private let state = Mutex(State())
	private let wake: AsyncStream<Void>
	private let wakeContinuation: AsyncStream<Void>.Continuation

	init(maxBytes: Int, maxFrames: Int, budget: Duration = .milliseconds(250)) {
		precondition(maxBytes > 0, "an outbound ring needs a byte budget")
		precondition(maxFrames > 0, "an outbound ring needs a frame budget")
		self.maxBytes = maxBytes
		self.maxFrames = maxFrames
		self.budget = budget
		var continuation: AsyncStream<Void>.Continuation!
		self.wake = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
		self.wakeContinuation = continuation
	}

	/// how many frames are queued right now.
	var pendingCount: Int {
		state.withLock { $0.frames.count - $0.head }
	}

	/// how many bytes the queued frames hold.
	var pendingBytes: Int {
		state.withLock { $0.byteCount }
	}

	var isClosed: Bool {
		state.withLock { $0.closed }
	}

	/// enqueue without waiting: the synchronous door tests use to pin the
	/// cap arithmetic. a producer on the serving path calls the budgeted form.
	func enqueue(_ frame: OutboundFrame) -> EnqueueResult {
		tryEnqueue(frame)
	}

	/// enqueue, waiting up to `budget` for the drain to make room.
	func enqueue(_ frame: OutboundFrame, within budget: Duration) async -> EnqueueResult {
		var observed = state.withLock { $0.progress }
		let deadline = ContinuousClock.now.advanced(by: budget)
		while true {
			let result = tryEnqueue(frame)
			if result != .overflow { return result }
			guard ContinuousClock.now < deadline else { return .overflow }
			guard await waitForProgress(since: observed, until: deadline) else {
				return isClosed ? .closed : .overflow
			}
			observed = state.withLock { $0.progress }
		}
	}

	/// stop the ring: finish the wake stream (a waiting drainer returns), and
	/// release every enqueue waiter with `false` so none parks forever.
	func close() {
		let waiters = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
			guard !state.closed else { return [] }
			state.closed = true
			let all = Array(state.waiters.values)
			state.waiters.removeAll()
			return all
		}
		for waiter in waiters { waiter.resume(returning: false) }
		wakeContinuation.finish()
	}

	/// pop and write every queued frame, waiting for the next one when the
	/// queue is empty. returns when the ring closes or a write fails.
	///
	/// exactly one drainer per ring: the socket's task group owns it, so a
	/// frame is written once and in queue order.
	func drain(_ write: @Sendable (OutboundFrame) async throws -> Void) async -> DrainOutcome {
		var iterator = wake.makeAsyncIterator()
		while true {
			if let frame = pop() {
				do {
					try await write(frame)
				} catch {
					close()
					return .failed
				}
				continue
			}
			if isClosed { return .closed }
			guard await iterator.next() != nil else { return .closed }
		}
	}

	// MARK: queue internals

	private func tryEnqueue(_ frame: OutboundFrame) -> EnqueueResult {
		var wakeDrainer = false
		let result: EnqueueResult = state.withLock { state in
			if state.closed { return .closed }
			if let key = frame.presence {
				if let index = state.presenceSlots[key],
				   index >= state.head,
				   index < state.frames.count {
					let old = state.frames[index]
					let delta = frame.bytes.count - old.bytes.count
					// one slot per peer, newest wins — but the slot must still
					// fit. a presence frame that cannot replace within the cap
					// is dropped; the pending one stays the newest that fits.
					guard state.byteCount + delta <= maxBytes else { return .coalesced }
					state.byteCount += delta
					state.frames[index] = frame
					return .coalesced
				}
			}
			let pending = state.frames.count - state.head
			// an empty ring accepts one frame of any size: a maximum-size
			// fragment must always have somewhere to go.
			let fitsBytes = pending == 0 || state.byteCount + frame.bytes.count <= maxBytes
			guard pending + 1 <= maxFrames, fitsBytes else { return .overflow }
			state.frames.append(frame)
			state.byteCount += frame.bytes.count
			if let key = frame.presence {
				state.presenceSlots[key] = state.frames.count - 1
			}
			wakeDrainer = pending == 0
			return .enqueued
		}
		if wakeDrainer { wakeContinuation.yield() }
		return result
	}

	private func pop() -> OutboundFrame? {
		var waiters: [CheckedContinuation<Bool, Never>] = []
		let frame: OutboundFrame? = state.withLock { state -> OutboundFrame? in
			guard state.head < state.frames.count else { return nil }
			let frame = state.frames[state.head]
			if let key = frame.presence, state.presenceSlots[key] == state.head {
				state.presenceSlots.removeValue(forKey: key)
			}
			state.head += 1
			state.byteCount -= frame.bytes.count
			state.progress &+= 1
			waiters = Array(state.waiters.values)
			state.waiters.removeAll()
			compact(&state)
			return frame
		}
		for waiter in waiters { waiter.resume(returning: true) }
		return frame
	}

	/// drop the consumed prefix once it is worth the copy, and rebase the
	/// presence slot indices onto the compacted array.
	private func compact(_ state: inout State) {
		guard state.head >= 64, state.head * 2 >= state.frames.count else { return }
		state.frames.removeFirst(state.head)
		var slots: [OutboundFrame.PresenceKey: Int] = [:]
		slots.reserveCapacity(state.presenceSlots.count)
		for (key, index) in state.presenceSlots where index >= state.head {
			slots[key] = index - state.head
		}
		state.presenceSlots = slots
		state.head = 0
	}

	/// park until the drain pops a frame (progress moves past `observed`) or
	/// the deadline passes. returns `true` when progress moved (or the ring
	/// closed), `false` on timeout.
	private func waitForProgress(since observed: UInt64, until deadline: ContinuousClock.Instant) async -> Bool {
		let id = state.withLock { state -> UInt64 in
			state.nextWaiterID &+= 1
			return state.nextWaiterID
		}
		return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			let immediate = state.withLock { state -> Bool in
				if state.closed || state.progress != observed { return true }
				state.waiters[id] = continuation
				return false
			}
			if immediate {
				continuation.resume(returning: true)
				return
			}
			Task { [weak self] in
				try? await Task.sleep(until: deadline, clock: .continuous)
				self?.expireWaiter(id)
			}
		}
	}

	private func expireWaiter(_ id: UInt64) {
		let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
		waiter?.resume(returning: false)
	}
}

/// a one-shot claim shared by two racing tasks: exactly one runs the close.
final class OnceClaim: Sendable {
	private let claimed = Mutex(false)

	func claim() -> Bool {
		claimed.withLock { value -> Bool in
			guard !value else { return false }
			value = true
			return true
		}
	}
}

// MARK: - connected pages

/// the live websocket outbound writers, keyed by connection id — the targets a
/// server-initiated push writes to. the accept side registers on upgrade and
/// removes on close; `Mutex`-backed and `Sendable`, matching the gate.
///
/// every socket owns one ``OutboundRing``. a push enqueues into each target's
/// ring rather than writing inline: a consumer that cannot drain is bounded by
/// its ring and disconnected with 1011, so one slow page cannot block a
/// broadcast or grow the server's memory.
///
/// a socket whose `render` token the server rejects is already closed, so a
/// push can never reach a stale page from a former session: the render-binding
/// invariant is enforced when the connection is admitted, not per message.
final class ConnectionSinks: Sendable {
	/// one live socket: the writer a push targets, its ring, and the way to
	/// close it. `close(nil)` is an immediate channel close (shutdown);
	/// `close(code)` makes a best-effort clean close with that websocket code.
	private struct Target: Sendable {
		let outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
		let ring: OutboundRing
		let close: @Sendable (UInt16?) -> Void
	}
	private let state = Mutex<[Int: Target]>([:])
	private let counter = Mutex<Int>(0)
	private let evictions = Mutex<Int>(0)
	private let logger: Logger

	init(logger: Logger) {
		self.logger = logger
	}

	/// register a connection and return its id.
	func register(
		_ outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>,
		ring: OutboundRing,
		close: @escaping @Sendable (UInt16?) -> Void
	) -> Int {
		let id = counter.withLock { value -> Int in
			value += 1
			return value
		}
		state.withLock { $0[id] = Target(outbound: outbound, ring: ring, close: close) }
		return id
	}

	func unregister(_ id: Int) {
		_ = state.withLock { $0.removeValue(forKey: id) }
	}

	/// how many pages are connected right now.
	var count: Int {
		state.withLock { $0.count }
	}

	/// how many sockets this table has evicted as slow consumers.
	var evictedCount: Int {
		evictions.withLock { $0 }
	}

	/// push `bytes` to every connected page.
	///
	/// the snapshot is taken under the lock and enqueued outside it: awaiting
	/// while holding a `Mutex` would deadlock. a page that accepts between the
	/// snapshot and the enqueue simply misses this push — it will be rendered
	/// from current state on its own first request.
	func broadcast(_ bytes: [UInt8]) async {
		await enqueue(OutboundFrame(kind: .text, bytes: bytes, presence: nil), to: snapshot())
	}

	/// push `bytes` to the named connections only — the session-scoped arm.
	///
	/// a refresh fans out to the sockets that speak for one render session, so
	/// a page in another session is never woken by it. an id that closed
	/// between the snapshot and the enqueue is simply absent; a failed write
	/// drops the entry, exactly as a global push does.
	func send(_ bytes: [UInt8], to ids: [Int]) async {
		let targets = state.withLock { table in
			ids.compactMap { id in table[id].map { (id, $0) } }
		}
		await enqueue(OutboundFrame(kind: .text, bytes: bytes, presence: nil), to: targets)
	}

	/// push one binary frame to every connected page, coalescing ephemeral
	/// presence by `(roomID, peerID)` in each target's ring.
	func broadcastBinary(_ frame: WSBinaryFrame) async {
		let presence: OutboundFrame.PresenceKey? = frame.header.laneKind == .ephemeralPresence
			? frame.presencePeerID.map { OutboundFrame.PresenceKey(roomID: frame.header.roomID, peerID: $0) }
			: nil
		let queued = OutboundFrame(kind: .binary, bytes: frame.encoded, presence: presence)
		await enqueue(queued, to: snapshot())
	}

	/// push one binary frame to the named connections only — the room arm.
	///
	/// a room transport owns fan-out: the leader's socket is the one the room
	/// writes through, and the leader mirrors to its peers over their own
	/// channel. this is that write, and it keeps the same coalescing rule a
	/// broadcast has.
	func sendBinary(_ frame: WSBinaryFrame, to ids: [Int]) async {
		let presence: OutboundFrame.PresenceKey? = frame.header.laneKind == .ephemeralPresence
			? frame.presencePeerID.map { OutboundFrame.PresenceKey(roomID: frame.header.roomID, peerID: $0) }
			: nil
		let queued = OutboundFrame(kind: .binary, bytes: frame.encoded, presence: presence)
		let targets = state.withLock { table in
			ids.compactMap { id in table[id].map { (id, $0) } }
		}
		await enqueue(queued, to: targets)
	}

	private func snapshot() -> [(Int, Target)] {
		state.withLock { Array($0) }
	}

	private func enqueue(_ frame: OutboundFrame, to targets: [(Int, Target)]) async {
		for (id, target) in targets {
			let result = await target.ring.enqueue(frame, within: target.ring.budget)
			switch result {
			case .enqueued, .coalesced:
				break
			case .closed:
				_ = state.withLock { $0.removeValue(forKey: id) }
			case .overflow:
				evict(id: id, target: target)
			}
		}
	}

	/// a ring stayed over budget past its drain window: drop the target and
	/// close the socket with 1011 (`internal error`), not a silent buffer.
	private func evict(id: Int, target: Target) {
		_ = state.withLock { $0.removeValue(forKey: id) }
		target.ring.close()
		evictions.withLock { $0 += 1 }
		logger.warning(
			"WebUIServer: disconnected socket \(id) — its outbound ring stayed over budget (\(target.ring.maxBytes) bytes / \(target.ring.maxFrames) frames)"
		)
		target.close(1011)
	}

	/// close every live socket.
	///
	/// called on shutdown. a listener close alone does not end the process
	/// while a client is still connected: `shutdownGracefully` waits for every
	/// open channel, and an idle websocket never closes itself, so `stop()`
	/// returned but the event loop group never finished — the process stayed
	/// alive past SIGTERM until the browser went away. closing the channels is
	/// what lets the group drain.
	func closeAll() {
		let targets = state.withLock { Array($0.values) }
		for target in targets {
			target.outbound.finish()
			target.ring.close()
			target.close(nil)
		}
	}
}

// MARK: - inbound parts

/// the connection's one inbound iterator, boxed.
///
/// nio's upgraded http stream allows exactly one iterator per connection, and
/// two readers share it: the request loop for heads, and an upload route's
/// body for the parts between them. whoever asks next gets the next wire part.
/// a part read while serving an upload that is not the body's — a pipelined
/// head — is put back for the loop rather than consumed here.
final class InboundParts: UploadChunkSource {
	private var iterator: NIOAsyncChannelInboundStream<HTTPServerRequestPart>.AsyncIterator
	private var deferred: HTTPServerRequestPart?

	init(_ inbound: NIOAsyncChannelInboundStream<HTTPServerRequestPart>) {
		self.iterator = inbound.makeAsyncIterator()
	}

	/// the next wire part, from the put-back slot first.
	func next() async throws -> HTTPServerRequestPart? {
		if let deferred {
			self.deferred = nil
			return deferred
		}
		return try await iterator.next()
	}

	/// hand a part back to the request loop.
	func putBack(_ part: HTTPServerRequestPart) {
		deferred = part
	}

	/// one body chunk: a single wire read's bytes, and nothing more. the body
	/// ends at nio's `.end`; a head can only mean the body ended early — or
	/// that a pipelined request is already waiting — so it goes back to the
	/// loop untouched.
	///
	/// every other way the inbound stream can end is the peer leaving
	/// mid-body: nio finishes the stream when the channel goes away, and on
	/// some paths reports that as an error ("stream ended at an unexpected
	/// time") rather than a finish. a `nil` from the iterator is
	/// indistinguishable from a completed body — the defect a host cannot
	/// recover from, because it would seal a truncated file as a finished one —
	/// so both paths become one error here. the handler can then tell "the
	/// body ended" from "the body was cut off" the same way on every platform,
	/// and delete what it wrote.
	func nextChunk() async throws -> [UInt8]? {
		do {
			while let part = try await next() {
				switch part {
				case .body(let buffer):
					return Array(buffer.readableBytesView)
				case .end:
					return nil
				case .head(let head):
					putBack(.head(head))
					return nil
				}
			}
		} catch {
			throw UploadStreamError.cancelled(reason: "\(error)")
		}
		throw UploadStreamError.cancelled(reason: "the stream ended before the body's end")
	}
}

// MARK: - request runner

/// the connection-bound logic. `Sendable`: all state is immutable after init
/// (the gate is the only mutable piece and is Mutex-backed).
final class Runner: Sendable {
	private let router: EventRouter
	/// the typed route table that owns the page path and everything else the
	/// framework does not already answer.
	private let pageRouter: Router
	private let config: WebUIServerConfig
	/// the build this process serves: the stamp every socket's hello frame is
	/// compared against (`nil` — no handshake at all).
	private let buildStamp: String?
	private let logger: Logger
	let gate: ConnectionGate
	/// the admission seam: the slot decision and what a refusal looks like.
	/// it holds `gate`, so the releaser below and the decision share one counter.
	let admission: Admission
	/// the push targets this connection joins for its lifetime.
	let sinks: ConnectionSinks
	/// how many http requests this runner read, head by head — the number an
	/// offline reload must not move.
	private let requestCount = Mutex(Int(0))
	/// how many binary frames this runner accepted.
	private let binaryAccepted = Mutex(Int(0))
	/// how many binary frames it refused as oversized or malformed.
	private let binaryRefused = Mutex(Int(0))

	var servedRequestCount: Int {
		requestCount.withLock { $0 }
	}

	var receivedBinaryFrameCount: Int {
		binaryAccepted.withLock { $0 }
	}

	var refusedBinaryFrameCount: Int {
		binaryRefused.withLock { $0 }
	}

	/// host assets, pre-encoded: path → body + content type + cache policy.
	/// fixed for the life of the process, so each body is built exactly once
	/// instead of per request.
	private let assets: [String: HostAsset]

	/// the host's theme catalog, pre-encoded once like the framework assets. `nil` when the
	/// host has no catalog, in which case the route simply does not exist.
	private let themeSheet: ByteBuffer?
	/// the catalog's pre-compressed variant, when the host shipped one.
	private let themeSheetGzip: ByteBuffer?
	/// validators for the host's theme catalog — see `CachedAssets.cssTag`.
	private let themeSheetTag: String?
	private let themeSheetGzipTag: String?
	private let themeSheetPath: String?

	// MARK: region diff state (design E)

	/// the page a session last rendered — everything `HandlerOutcome.refresh`
	/// needs to re-render the page the session is already on, as the identity
	/// it was rendered for.
	private struct LastRender: Sendable {
		let path: String
		let query: [String: String]
		let principal: SessionKey?
	}

	/// a keyed table that remembers its newest `cap` entries and evicts the
	/// oldest first, without a sort.
	///
	/// the previous shape kept a `(value, tick)` per key and, once the table
	/// passed its cap, sorted the whole dictionary by tick to find the entries
	/// to drop — O(S log S) plus an array allocation on every render past the
	/// cap, under the same `Mutex` every other render takes.
	///
	/// this one keeps the map for O(1) lookup and an append-only order queue for
	/// eviction. ticks are handed out monotonically by the caller, so the queue
	/// is already oldest-first; `head` is how much of it has been consumed, and
	/// an entry is stale when the key has been set again since (its recorded
	/// tick no longer matches the live one). eviction skips stale entries and
	/// drops the first live one, so a session re-rendered a thousand times
	/// leaves a thousand dead queue entries behind but costs one eviction.
	///
	/// the queue is compacted only when it grows past `cap * 4` entries, and
	/// compaction keeps exactly the live entries in tick order — so the queue is
	/// bounded by the cap times a small constant and the amortised cost of a set
	/// is O(1).
	private struct BoundedTickTable<Key: Hashable & Sendable, Value: Sendable>: Sendable {
		/// the live entries: key → its value and the tick it was written at.
		private var live: [Key: (value: Value, tick: UInt64)] = [:]
		/// every write's `(key, tick)`, oldest first. entries are never removed
		/// in place; `head` consumes them and compaction rebuilds the rest.
		private var order: [(key: Key, tick: UInt64)] = []
		/// how many leading `order` entries have been consumed.
		private var head = 0
		/// how many live entries the table keeps.
		private let cap: Int

		init(cap: Int) {
			self.cap = max(1, cap)
		}

		subscript(key: Key) -> Value? {
			live[key]?.value
		}

		var count: Int { live.count }

		mutating func set(_ value: Value, for key: Key, tick: UInt64) {
			live[key] = (value, tick)
			order.append((key, tick))
			evictDownToCap()
			compactIfNeeded()
		}

		/// drop the oldest live entries until the table holds `cap`.
		///
		/// a stale entry — one whose key was written again after it — is
		/// skipped without touching the map: the key's newer entry is further
		/// down the queue and will be seen (or consumed) then.
		private mutating func evictDownToCap() {
			while live.count > cap, head < order.count {
				let entry = order[head]
				head += 1
				guard let current = live[entry.key], current.tick == entry.tick else { continue }
				live.removeValue(forKey: entry.key)
			}
		}

		/// rebuild the queue from the live entries when it has accumulated too
		/// many dead ones. filtering preserves tick order, so eviction still
		/// reads oldest-first afterwards.
		private mutating func compactIfNeeded() {
			// an absurd `maxSessions` must not trap on the multiply; the table
			// simply never compacts, which is the unbounded behaviour it had.
			let limit = cap > Int.max / 4 ? Int.max : cap * 4
			guard order.count > limit else { return }
			var kept: [(key: Key, tick: UInt64)] = []
			kept.reserveCapacity(live.count)
			for entry in order where live[entry.key]?.tick == entry.tick {
				kept.append(entry)
			}
			order = kept
			head = 0
		}
	}

	/// what a re-render is diffed against: the last render's region hashes per
	/// render session, the page each session last rendered, and the session
	/// each live socket has already spoken as.
	///
	/// hashes only — never html. 8 bytes per region per session is the whole
	/// reason a patch can be built without keeping the previous page.
	private struct DiffState: Sendable {
		/// the previous render's hashes per session, bounded oldest-first by
		/// `maxSessions`.
		var baselines: BoundedTickTable<RenderSessionID, RenderBaseline>
		/// the remembered page per session. bounded by `maxSessions` and evicted
		/// oldest-first beside the baselines: a page that fell off the router's
		/// session table cannot speak, so it cannot refresh either — which is
		/// what keeps this map from ever growing past the sessions that could
		/// use it (plan risk 6).
		var lastRenders: BoundedTickTable<RenderSessionID, LastRender>
		/// connection id → the render session its page belongs to. the engine's
		/// `navigate` frame carries no token (it is a client-side history
		/// event), so the socket's last token-bearing frame is what a navigate
		/// can be attributed to.
		var sessions: [Int: RenderSessionID] = [:]
		/// the reverse index, session → the sockets that currently speak for it:
		/// the refresh fan-out's targets. a connection is in exactly one set
		/// (`bind` moves it), an empty set is dropped, and both maps are cleaned
		/// on close — so the index is bounded by `maxConnections`, never by the
		/// frames a page sends.
		var connections: [RenderSessionID: Set<Int>] = [:]
		var tick: UInt64 = 0

		init(cap: Int) {
			self.baselines = BoundedTickTable(cap: cap)
			self.lastRenders = BoundedTickTable(cap: cap)
		}
	}

	private let diff: Mutex<DiffState>

	/// the size of the refresh state, for the server's diagnostics accessor.
	var refreshStateCounts: (renders: Int, baselines: Int, bindings: Int) {
		diff.withLock { ($0.lastRenders.count, $0.baselines.count, $0.sessions.count) }
	}

	/// the `id` a page's patchable root actually carries, if it carries one.
	///
	/// the typed door (``pageRegion``) and the legacy string
	/// (``pageRegionID``) are both accepted while the wave-2–4 pages migrate:
	/// whichever spelling the document rendered is the one the frame names, so
	/// a page that adopted the typed door is patched at its token and a page
	/// that still renders the literal is patched at the literal.
	private static func pageRegionElement(in html: String) -> String? {
		for candidate in [WebUIServer.pageRegionID, WebUIServer.pageRegion.idToken]
		where html.contains("id=\"\(candidate)\"") {
			return candidate
		}
		return nil
	}

	/// the document minus its `<head>` element: what a page-region fragment ships.
	///
	/// a fragment is parsed in the context of the element it replaces, so a
	/// document payload puts the head's nodes where body nodes belong — the
	/// charset and viewport metas, the csp meta, the styles and the engine
	/// script all land as siblings of the page region, and a csp delivered
	/// outside a head is not a policy at all. the served document keeps its
	/// head: only the fragment drops it, and an input without one (or with an
	/// unclosed one) is returned unchanged rather than truncated.
	private static func pageRegionFragment(_ html: String) -> String {
		guard let open = html.range(of: "<head"),
		      let close = html.range(of: "</head>", range: open.upperBound..<html.endIndex)
		else { return html }
		return String(html[..<open.lowerBound]) + String(html[close.upperBound...])
	}

	/// remember what a finished render looked like, so the next render of the
	/// same page can be diffed against it.
	///
	/// bounded by `maxSessions`, oldest first: a baseline is only useful while
	/// its page can still speak, and a page that cannot is exactly the one whose
	/// session the router reaped.
	private func recordBaseline(_ snapshot: RenderSnapshot, for session: RenderSessionID) {
		diff.withLock { state in
			state.tick &+= 1
			state.baselines.set(snapshot.baseline, for: session, tick: state.tick)
		}
	}

	/// remember the page a render just served, so `HandlerOutcome.refresh` can
	/// re-render it. bounded exactly like the baselines, by the same cap.
	private func recordLastRender(_ render: LastRender, for session: RenderSessionID) {
		diff.withLock { state in
			state.tick &+= 1
			state.lastRenders.set(render, for: session, tick: state.tick)
		}
	}

	/// the page `session` last rendered, or nil when no render of this server
	/// served it (an evicted session, or a session nothing ever rendered).
	private func lastRender(for session: RenderSessionID) -> LastRender? {
		diff.withLock { $0.lastRenders[session] }
	}

	/// the previous render's hashes for `session`, or nil when this session's
	/// page has not been rendered by this server.
	private func baseline(for session: RenderSessionID) -> RenderBaseline? {
		diff.withLock { $0.baselines[session] }
	}

	/// bind a socket to the render session its frames speak for.
	///
	/// one connection belongs to one session: a frame naming a different token
	/// MOVES the socket, so a refresh reaches the sockets that currently speak
	/// for the session and never one that has moved on.
	private func bind(_ connection: Int, to session: RenderSessionID) {
		diff.withLock { state in
			if let previous = state.sessions[connection], previous != session {
				state.connections[previous]?.remove(connection)
				if state.connections[previous]?.isEmpty == true {
					state.connections.removeValue(forKey: previous)
				}
			}
			state.sessions[connection] = session
			state.connections[session, default: []].insert(connection)
		}
	}

	private func session(ofConnection connection: Int) -> RenderSessionID? {
		diff.withLock { $0.sessions[connection] }
	}

	/// drop a closed connection from both directions of the index.
	private func releaseConnection(_ connection: Int) {
		diff.withLock { state in
			guard let session = state.sessions.removeValue(forKey: connection) else { return }
			state.connections[session]?.remove(connection)
			if state.connections[session]?.isEmpty == true {
				state.connections.removeValue(forKey: session)
			}
		}
	}

	/// every socket currently bound to `session` — the refresh fan-out's targets.
	private func connections(for session: RenderSessionID) -> [Int] {
		diff.withLock { Array($0.connections[session] ?? []) }
	}

	/// what an in-place re-render puts on the wire.
	///
	/// the regions whose bytes moved, in byte order — or the whole page when the
	/// diff cannot express the change (a first render, a change outside every
	/// region, a region that appeared or vanished). nil means nothing moved:
	/// a re-render that reproduces the page byte for byte sends no frame at all.
	private func diffFrame(
		after html: String,
		session: RenderSessionID,
		url: String
	) -> WSOutgoing? {
		// one policy for the baseline and the diff: `config.refreshPolicy`
		// decides which regions are tracked, and the snapshot recorded here is
		// compared under the same rule, so a session is never diffed under two
		// regimes (an exclusion that only one side knew about would read as a
		// residue change and escalate every refresh to a full page).
		let policy = config.refreshPolicy
		let snapshot = RenderSnapshot.derived(fromMarkup: html, policy: policy)
		let prior = baseline(for: session)
		let patch = RenderDiffer(previous: prior, policy: policy).patch(snapshot)
		recordBaseline(snapshot, for: session)
		if !patch.isFullPage {
			guard !patch.changed.isEmpty else { return nil }
			return .update(fragments: patch.changed)
		}
		// the whole page. patching the page region is a soft update for a page
		// that carries one; a page without it has no element to receive the
		// bytes (the engine drops an update to a missing id), so the honest
		// answer is a document load at the url the client navigated to.
		guard let region = Self.pageRegionElement(in: html) else {
			return .redirect(url: url, replace: true)
		}
		return .update(fragments: [
			FragmentUpdate(id: region, html: Self.pageRegionFragment(html))
		])
	}

	struct HostAsset: Sendable {
		let body: ByteBuffer
		/// the host's pre-compressed variant, when it shipped one.
		let gzip: ByteBuffer?
		let contentType: String
		let cacheControl: String
		/// one strong validator per representation, computed when the config is
		/// encoded rather than per request (see `entityTag`).
		let etag: String
		let etagGzip: String?
	}

	init(
		router: EventRouter,
		pageRouter: Router,
		config: WebUIServerConfig,
		buildStamp: String?,
		logger: Logger,
		sinks: ConnectionSinks
	) {
		self.router = router
		self.pageRouter = pageRouter
		self.config = config
		self.buildStamp = buildStamp
		self.logger = logger
		let gate = ConnectionGate(maximum: config.maxConnections)
		self.gate = gate
		self.admission = Admission(
			gate: gate,
			logger: logger,
			readIdleSeconds: config.readIdleSeconds
		)
		self.sinks = sinks
		self.diff = Mutex(DiffState(cap: max(1, config.maxSessions)))
		var encoded: [String: HostAsset] = [:]
		encoded.reserveCapacity(config.assets.count)
		for asset in config.assets {
			let bytes: [UInt8]
			switch asset.body {
			case .text(let text): bytes = Array(text.utf8)
			case .bytes(let raw): bytes = raw
			}
			// `immutable` extends a policy; without a max-age there is none to extend.
			let cacheControl = asset.cacheSeconds.map {
				"public, max-age=\($0)" + (asset.immutable ? ", immutable" : "")
			} ?? "no-store"
			let body = ByteBuffer(bytes: bytes)
			let gzip = asset.gzip.map { ByteBuffer(bytes: $0) }
			encoded[asset.path] = HostAsset(
				body: body,
				gzip: gzip,
				contentType: asset.contentType,
				cacheControl: cacheControl,
				etag: entityTag(body),
				etagGzip: gzip.map(entityTag)
			)
		}
		self.assets = encoded
		if let sheet = config.themeSheet, !sheet.isEmpty {
			let body = ByteBuffer(bytes: Array(sheet.css.utf8))
			let gzip = sheet.gzip.map { ByteBuffer(bytes: $0) }
			self.themeSheet = body
			self.themeSheetGzip = gzip
			self.themeSheetTag = entityTag(body)
			self.themeSheetGzipTag = gzip.map(entityTag)
			self.themeSheetPath = sheet.url
		} else {
			self.themeSheet = nil
			self.themeSheetGzip = nil
			self.themeSheetTag = nil
			self.themeSheetGzipTag = nil
			self.themeSheetPath = nil
		}
	}

	func handle(_ negotiationFuture: EventLoopFuture<ServerUpgradeResult>) async {
		do {
			switch try await negotiationFuture.get() {
			case .websocket(let ws, let request):
				try await handleWebsocket(ws, request: request)
			case .http(let http):
				try await handleHTTP(http)
			}
		} catch {
			// connection error or a refused admission (gate failure); ignore.
		}
	}

	// MARK: websocket

	/// the typed request a socket upgrade presents.
	///
	/// only the parts an authorizer can read are filled: the upgrade is a bare
	/// `GET /ws`, so there is no body and no render token — the identity is in
	/// the headers (a cookie, an authorization header), and this module does
	/// not parse them. a host's authorizer reads what it put there.
	static func upgradeRequest(_ head: HTTPRequestHead) -> HTTPRequest {
		let uri = head.uri
		let path = String(uri.prefix(while: { $0 != "?" }))
		let queryText = uri.dropFirst(path.count).dropFirst()
		return HTTPRequest(
			method: .get,
			path: path,
			query: parseQuery(String(queryText)),
			headers: head.headers
		)
	}

	/// serve one upgraded socket.
	///
	/// the lifecycle observer is told exactly once at each end: `socketOpened`
	/// before a frame is read, `socketClosed` after the last one — in that
	/// order, on every exit path, and never at all for a connection that did
	/// not upgrade (this function is only reached from a `.websocket` result).
	private func handleWebsocket(
		_ channel: NIOAsyncChannel<WebSocketFrame, WebSocketFrame>,
		request: HTTPRequest?
	) async throws {
		// the socket's session, resolved before it speaks: this is the same
		// authorizer the page route used, asked about the same request — the
		// upgrade — so a host resolves a user once and its pages and sockets
		// agree by construction.
		let principal: SessionKey?
		if let request, let authorizer = config.authorizer {
			principal = await authorizer.authorize(request)
		} else {
			principal = nil
		}
		let observer = config.socketObserver
		try await channel.executeThenClose { inbound, outbound in
			// a connected page is a push target for the life of the socket,
			// and every push lands in this socket's bounded ring first.
			let ring = OutboundRing(
				maxBytes: config.maxOutboundBytesPerSocket,
				maxFrames: config.maxOutboundFramesPerSocket
			)
			let close: @Sendable (UInt16?) -> Void = { code in
				guard let code else {
					channel.channel.close(promise: nil)
					return
				}
				var buffer = ByteBuffer()
				buffer.writeInteger(code)
				let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: buffer)
				// best-effort clean close: give the close frame one write
				// window, then end the channel either way. a peer that never
				// drains must not hold the socket open past its ring budget.
				let claim = OnceClaim()
				Task {
					try? await outbound.write(frame)
					if claim.claim() { channel.channel.close(promise: nil) }
				}
				Task {
					try? await Task.sleep(for: .milliseconds(100))
					if claim.claim() { channel.channel.close(promise: nil) }
				}
			}
			let connectionID = sinks.register(outbound, ring: ring, close: close)
			defer {
				ring.close()
				sinks.unregister(connectionID)
				releaseConnection(connectionID)
				if let ingress = config.binaryIngress {
					Task { await ingress.disconnected(connection: connectionID) }
				}
			}
			// once, before a frame is read: the socket is up and the socket
			// has an owner. nothing is announced for a socket that never
			// reached this point, which is exactly the connection that failed
			// before upgrading.
			if let principal, let observer {
				await observer.socketOpened(
					session: principal,
					connection: UInt64(connectionID),
					close: { channel.channel.close(promise: nil) }
				)
			}
			do {
				try await withThrowingTaskGroup(of: Void.self) { tg in
					tg.addTask {
						for try await frame in inbound {
							switch frame.opcode {
							case .text:
								let payload = String(buffer: frame.unmaskedData)
								// a frame the server refuses (an unknown render token)
								// ends the connection: that page can no longer be
								// trusted to drive this router.
								let keepGoing = await self.dispatch(
									eventText: payload,
									outbound: outbound,
									connection: connectionID,
									principal: principal
								)
								if !keepGoing { return }
							case .binary:
								let payload = Array(frame.unmaskedData.readableBytesView)
								let keepGoing = await self.receiveBinary(payload, connection: connectionID, outbound: outbound)
								if !keepGoing { return }
							case .ping:
								let buf = ByteBuffer()
								let pong = WebSocketFrame(fin: true, opcode: .pong, data: buf)
								try await outbound.write(pong)
							case .connectionClose:
								var data = frame.unmaskedData
								let code = data.readSlice(length: 2) ?? ByteBuffer()
								let close = WebSocketFrame(fin: true, opcode: .connectionClose, data: code)
								try await outbound.write(close)
								return
							default:
								break
							}
						}
					}
					tg.addTask {
						_ = await ring.drain { frame in
							var buffer = ByteBufferAllocator().buffer(capacity: frame.bytes.count)
							buffer.writeBytes(frame.bytes)
							let opcode: WebSocketOpcode = frame.kind == .text ? .text : .binary
							try await outbound.write(WebSocketFrame(fin: true, opcode: opcode, data: buffer))
						}
					}
					try await tg.next()
					tg.cancelAll()
				}
			} catch {
				// the socket ended badly, and it still ended: the owner is told
				// exactly once on this path too, before the error leaves.
				if let principal, let observer {
					await observer.socketClosed(session: principal, connection: UInt64(connectionID))
				}
				throw error
			}
			// once, after the last frame: the session has no socket again.
			if let principal, let observer {
				await observer.socketClosed(session: principal, connection: UInt64(connectionID))
			}
		}
	}

	private func dispatch(
		eventText payload: String,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>,
		connection: Int,
		principal: SessionKey?
	) async -> Bool {
		// the rolling-deploy handshake's inbound half: the page's first frame
		// names the build its bytes came from. a socket that names this build is
		// answered with nothing at all (it is current); a socket that names
		// another one is answered with exactly one upgrade frame, so the page can
		// drain its outbox and reload onto the bytes this process now serves. a
		// server without a stamp (`nil`) never answers — the frame is a no-op,
		// byte for byte, on every pre-WebApp host.
		if let hello = BuildStampHandshake.helloStamp(in: payload) {
			guard let buildStamp, hello != buildStamp else { return true }
			try? await writeText(
				BuildStampHandshake.upgradeFrame(buildStamp: buildStamp),
				outbound: outbound
			)
			return true
		}
		do {
			let msg = try WSIncoming(jsonText: payload)
			switch msg {
			case .event(let component, let event, let data, let token):
				guard let session = boundSession(token) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				// this socket speaks for that render from here on: the navigate
				// frame carries no token, so this is the binding it answers on.
				bind(connection, to: session)
				let eventData = EventData(component: ComponentID(component), event: event, data: data)
				let outcome = await router.dispatch(eventData, in: session)
				if case .refresh = outcome {
					// the outcome carries no session: it is applied to the one
					// this event was dispatched in, and that is also the one
					// whose sockets receive the fan-out.
					await refresh(session: session, principal: principal)
					return true
				}
				for frame in frames(of: outcome) {
					try await writeJSON(frame, outbound: outbound)
				}
			case .ping(let token):
				guard let session = boundSession(token) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				bind(connection, to: session)
				try await writeJSON(WSOutgoing.pong, outbound: outbound)
			case .navigate(let url):
				// a client-side navigation (the engine reports popstate):
				// answer it instead of discarding it. an in-scope path
				// re-renders the matched route and patches the page region;
				// anything the router cannot answer is a full-page redirect
				// to the url itself.
				//
				// the frame carries no render token, so the socket's last
				// token-bearing frame is what attributes it to a page — and
				// therefore to that page's diff baseline.
				guard let session = session(ofConnection: connection) ?? boundSession(nil) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				await answerNavigate(
					url: url,
					session: session,
					principal: principal,
					outbound: outbound
				)
			}
		} catch {
			let err = WSOutgoing.error(code: "decode", message: "bad event: \(error)")
			try? await writeJSON(err, outbound: outbound)
		}
		return true
	}

	/// handle one binary websocket frame.
	///
	/// the WUI2 header is decoded once; an oversized frame is refused with
	/// 1009 before its payload is copied further, and a malformed header is a
	/// protocol error (1002). the control lane's ping is answered with a
	/// binary pong carrying the same room and sequence; the durable, presence
	/// and sync lanes are accepted and counted here — D10/D11 own what a
	/// kernel or a room does with them.
	private func receiveBinary(
		_ bytes: [UInt8],
		connection: Int,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async -> Bool {
		guard bytes.count <= config.maxBinaryFrameSize else {
			binaryRefused.withLock { $0 += 1 }
			logger.warning(
				"WebUIServer: refused a \(bytes.count)-byte binary frame over the \(config.maxBinaryFrameSize)-byte WUI2 budget — closed with 1009 (message too large)"
			)
			return await closeSocket(code: 1009, outbound: outbound)
		}
		guard let frame = WSBinaryFrame.decode(bytes),
			frame.header.version == WSBinaryHeader.currentVersion
		else {
			binaryRefused.withLock { $0 += 1 }
			logger.warning(
				"WebUIServer: refused a malformed binary frame (\(bytes.count) bytes) — closed with 1002 (protocol error)"
			)
			return await closeSocket(code: 1002, outbound: outbound)
		}
		binaryAccepted.withLock { $0 += 1 }
		if frame.header.laneKind == .control,
			frame.header.msgKind == WSBinaryControlKind.ping.rawValue {
			let pong = WSBinaryFrame(
				header: WSBinaryHeader(
					lane: .control,
					msgKind: WSBinaryControlKind.pong.rawValue,
					flags: frame.header.flags,
					roomID: frame.header.roomID,
					seq: frame.header.seq
				)
			)
			var buffer = ByteBufferAllocator().buffer(capacity: pong.byteCount)
			buffer.writeBytes(pong.encoded)
			try? await outbound.write(WebSocketFrame(fin: true, opcode: .binary, data: buffer))
			return true
		}
		// a host that mounts a room transport gets the decoded frame here. the
		// replies go back to this socket only; fan-out is the room's decision.
		if let ingress = config.binaryIngress {
			let replies = await ingress.receive(frame, connection: connection)
			for reply in replies {
				var buffer = ByteBufferAllocator().buffer(capacity: reply.byteCount)
				buffer.writeBytes(reply.encoded)
				try? await outbound.write(WebSocketFrame(fin: true, opcode: .binary, data: buffer))
			}
		}
		return true
	}

	/// write one close frame and report "do not keep reading". the caller
	/// returns from the read loop, which ends the socket cleanly.
	private func closeSocket(
		code: UInt16,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async -> Bool {
		var buffer = ByteBuffer()
		buffer.writeInteger(code)
		let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: buffer)
		try? await outbound.write(frame)
		return false
	}

	/// the frames to send for `outcome`, after applying the failure policy.
	///
	/// the router reports every failure through the observer funnel regardless;
	/// this decides whether the page learns about it and whether it reaches the
	/// server's log.
	private func frames(of outcome: HandlerOutcome) -> [WSOutgoing] {
		guard case .fail(let code, let message, _) = outcome else {
			return outcome.wireMessages
		}
		if config.handlerFailurePolicy != .silent {
			logger.warning("WebUIServer: handler failed (\(code)): \(message)")
		}
		return config.handlerFailurePolicy == .notifyClient ? outcome.wireMessages : []
	}

	/// resolve the render session a frame's token names.
	///
	/// `nil` means "refuse and close". a frame with no token — or with a token
	/// this server never minted — is refused only while
	/// ``WebUIServerConfig/requireRenderToken`` is on; otherwise it routes to the
	/// shared default session, which is exactly the pre-session behaviour.
	private func boundSession(_ token: String?) -> RenderSessionID? {
		guard let token, !token.isEmpty else {
			return config.requireRenderToken ? nil : .default
		}
		let session = RenderSessionID(token)
		guard router.contains(session) else {
			return config.requireRenderToken ? nil : .default
		}
		return session
	}

	// MARK: navigate

	/// answer the engine's `navigate` frame: re-render the matched route in
	/// the socket's session and patch the page region, or fall back to a
	/// full-page redirect when the router cannot answer the path.
	private func answerNavigate(
		url: String,
		session: RenderSessionID,
		principal: SessionKey?,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async {
		// the engine reports `location.pathname + location.search`; derive
		// the routed path and query the same way an http request is derived.
		let pathPart = navigatePath(url)
		// the principal the socket was authorized with at upgrade, carried
		// onto the re-render: a navigate frame has no headers of its own, and
		// a host that renders per-identity content needs the identity the
		// socket already proved rather than a second, weaker resolution.
		var request = HTTPRequest(
			method: .get,
			path: pathPart,
			query: parseQuery(navigateQuery(url)),
			renderToken: RenderToken(""),
			principal: principal
		)
		// the re-render is a navigate, not a load: a host that arms a
		// load-only side effect (scroll-to-bottom, a history push) must not
		// replay it here.
		request.renderIntent = .navigate
		// this is the page the session is on now, and what a later
		// `HandlerOutcome.refresh` re-renders.
		recordLastRender(
			LastRender(path: pathPart, query: request.query, principal: principal),
			for: session
		)
		// the re-render takes the same path a fresh page request takes: a
		// session pass, the render context established for its duration — but
		// PRESERVING, because this is an IN-PLACE re-render of a page that was
		// never left. the navigate frame carries no token, so `session` may be
		// the shared `.default` a tokenless page routes in; a plain reset here
		// would drop every control that session holds server-wide, and `dispatch`
		// answers a dropped handler with an empty fragment list — nothing on the
		// wire, so the page would just stop reacting with no error to show. the
		// mint counters still restart, so a render-time host keeps its
		// idempotence. (handlers a host wired by hand live in the router's HOST
		// table, which no session reset can touch.)
		router.begin(session, preservingRegistrations: true)
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext(router: router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			// a render throw has nowhere to carry a 500 on a websocket — the page
			// is told by frame instead, and the socket stays open.
			logger.error("WebUIServer: navigate re-render failed for \(url): \(error)")
			try? await writeJSON(
				WSOutgoing.error(code: "render", message: "re-render failed: \(error)"),
				outbound: outbound
			)
			return
		}
		let frame: WSOutgoing?
		switch response.body {
		case .html(let markup):
			// design E: ship only the regions whose bytes moved. a re-render
			// that reproduces the page sends nothing at all, and a change the
			// region set cannot express is answered with the whole page.
			frame = diffFrame(after: markup.html, session: session, url: url)
		case .redirect(let to, _):
			frame = .redirect(url: to, replace: true)
		default:
			// no page markup matched and no redirect was declared: the path
			// is outside the router's scope, so answer with a full-page
			// redirect to the url the engine navigated to.
			frame = .redirect(url: url, replace: true)
		}
		guard let frame else { return }
		try? await writeJSON(frame, outbound: outbound)
	}

	// MARK: refresh

	/// answer `HandlerOutcome.refresh`: re-render the dispatch session's page
	/// and fan the diff out to every socket that session holds.
	///
	/// authority is the dispatch context, never a value a handler returns
	/// (§22.2): `session` is the session the event was routed in, so no handler
	/// can name another page. the re-render is the navigate path's shape —
	/// `begin(preservingRegistrations:)`, the render context for the pass, the
	/// page router — and the bytes are diffed against this session's baseline,
	/// so a refresh ships the regions an interaction would and never a document.
	///
	/// every failure answers the session's sockets: a refresh that throws must
	/// not leave a page waiting for a frame that will not come.
	fileprivate func refresh(session: RenderSessionID, principal: SessionKey?) async {
		guard let remembered = lastRender(for: session) else {
			logger.error(
				"WebUIServer: refresh asked in session '\(session.rawValue)' with no remembered page"
			)
			await fanOut(
				.error(code: "refresh", message: "this session has no page to refresh"),
				session: session
			)
			return
		}
		let url = Self.urlString(path: remembered.path, query: remembered.query)
		// the token the page already publishes: `RenderSessionID` IS the token
		// value a page was rendered under, so re-rendering with it keeps a page
		// that echoes the token into its body byte-identical across a refresh.
		// a tokenless page routes in `.default`, whose name is not a token.
		var request = HTTPRequest(
			method: .get,
			path: remembered.path,
			query: remembered.query,
			renderToken: session == .default ? RenderToken("") : RenderToken(session.rawValue),
			principal: remembered.principal ?? principal
		)
		request.renderIntent = .refresh
		router.begin(session, preservingRegistrations: true)
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext(router: router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			logger.error("WebUIServer: refresh re-render failed for \(url): \(error)")
			await fanOut(
				.error(code: "render", message: "refresh failed: \(error)"),
				session: session
			)
			return
		}
		let frame: WSOutgoing?
		switch response.body {
		case .html(let markup):
			frame = diffFrame(after: markup.html, session: session, url: url)
		case .redirect(let to, _):
			frame = .redirect(url: to, replace: true)
		default:
			// the remembered path no longer renders a page (a route removed, a
			// handler that answered text): answer the document load it would
			// take to get one.
			frame = .redirect(url: url, replace: true)
		}
		guard let frame else { return }
		await fanOut(frame, session: session)
	}

	/// send one frame to every socket bound to `session` — and to none other.
	private func fanOut(_ frame: WSOutgoing, session: RenderSessionID) async {
		let targets = connections(for: session)
		guard !targets.isEmpty else { return }
		await sinks.send(frame.jsonBytes, to: targets)
	}

	/// a rendered path + query as one url: the fallback a refresh answers with
	/// when the remembered path is no longer a page.
	private static func urlString(path: String, query: [String: String]) -> String {
		guard !query.isEmpty else { return path }
		let pairs = query
			.sorted { $0.key < $1.key }
			.map { "\(percentEncode($0.key))=\(percentEncode($0.value))" }
			.joined(separator: "&")
		return "\(path)?\(pairs)"
	}

	/// percent-encode one query component: unreserved characters stay literal,
	/// everything else becomes `%XX` over its utf-8 bytes.
	private static func percentEncode(_ text: String) -> String {
		var out = ""
		out.reserveCapacity(text.utf8.count)
		for byte in text.utf8 {
			switch byte {
			case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, // A-Z a-z 0-9
				 0x2D, 0x2E, 0x5F, 0x7E:               // - . _ ~
				out.append(Character(UnicodeScalar(byte)))
			default:
				out += String(format: "%%%02X", byte)
			}
		}
		return out
	}

	/// the routed path of a navigate url: everything before '?' and '#', with
	/// a scheme+host stripped so an absolute url routes as its path.
	private func navigatePath(_ url: String) -> String {
		var rest = url
		if let qi = rest.firstIndex(of: "?"), qi > rest.startIndex { rest = String(rest[..<qi]) }
		if let hi = rest.firstIndex(of: "#"), hi > rest.startIndex { rest = String(rest[..<hi]) }
		if let scheme = rest.range(of: "://") {
			if let slash = rest[scheme.upperBound...].firstIndex(of: "/") {
				rest = String(rest[slash...])
			} else {
				rest = "/"
			}
		}
		return rest.isEmpty ? "/" : rest
	}

	/// the query text of a navigate url ("" when absent).
	private func navigateQuery(_ url: String) -> String {
		guard let qi = url.firstIndex(of: "?") else { return "" }
		return String(url[url.index(after: qi)...].prefix(while: { $0 != "#" }))
	}

	/// write one frame through the typed wire's byte door.
	///
	/// `WSOutgoing.writeJSON(into:)` is the single encoder: it appends the
	/// frame's utf-8 bytes straight into a buffer, and `jsonBytes` is that one
	/// pass. the socket therefore takes the bytes rather than the `String` the
	/// frame would have spelled and then re-encoded — same bytes on the wire,
	/// one fewer copy on the hot update path.
	private func writeJSON(_ msg: WSOutgoing, outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>) async throws {
		try await writeBytes(msg.jsonBytes, outbound: outbound)
	}

	/// write one already-encoded text frame.
	///
	/// the seam a frame the typed wire does not carry (the build-stamp upgrade)
	/// is written through: one text frame, no envelope, exactly the bytes the
	/// client reads.
	private func writeText(
		_ text: String,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async throws {
		try await writeBytes(Array(text.utf8), outbound: outbound)
	}

	/// write one utf-8 frame's bytes as a single fin text frame.
	///
	/// the one place a socket write happens: every text frame this server sends
	/// is already bytes by the time it reaches here.
	private func writeBytes(
		_ bytes: [UInt8],
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async throws {
		var buf = ByteBuffer()
		buf.reserveCapacity(bytes.count)
		buf.writeBytes(bytes)
		let frame = WebSocketFrame(fin: true, opcode: .text, data: buf)
		try await outbound.write(frame)
	}

	// MARK: - the precache manifest

	/// the shell's body with a content-hashed precache manifest substituted for
	/// the template's marker.
	///
	/// the manifest names every framework surface the offline shell must answer
	/// from cache and every `.wasm` module this host serves — a granted
	/// capability island, never a guess. each entry carries the sha-256 of the
	/// bytes this server actually sends, so the worker's install verifies the
	/// cache rather than trusting it.
	private let precacheManifest = Mutex<String?>(nil)

	private func shellSource() -> String {
		if let cached = precacheManifest.withLock({ $0 }) {
			return WebUIAssets.shell.replacingOccurrences(
				of: "\"__WEBUI_PRECACHE__\"",
				with: cached
			)
		}
		var entries: [(String, String)] = [
			("/ui/webui-engine.js", SHA256Digest.hex(Array(WebUIAssets.engine.utf8))),
			("/ui/webui-engine-ext.js", SHA256Digest.hex(Array(WebUIAssets.engineExt.utf8))),
			("/ui/webui-abi-surface.js", SHA256Digest.hex(Array(WebUIAssets.surface.utf8))),
			("/ui/webui-abi-link.js", SHA256Digest.hex(Array(WebUIAssets.link.utf8))),
			("/ui/webui-worker.js", SHA256Digest.hex(Array(WebUIAssets.worker.utf8))),
			("/__assets/css", SHA256Digest.hex(Array(DesignSystemAssets.minifiedCss.utf8))),
		]
		for asset in config.assets where asset.contentType == "application/wasm" {
			switch asset.body {
			case .bytes(let bytes) where !bytes.isEmpty:
				entries.append((asset.path, SHA256Digest.hex(bytes)))
			case .text(let text) where !text.isEmpty:
				entries.append((asset.path, SHA256Digest.hex(Array(text.utf8))))
			default:
				break
			}
		}
		var seen: [String: Bool] = [:]
		var manifest: [String] = []
		for (url, hash) in entries where seen[url] == nil {
			seen[url] = true
			manifest.append("{\"u\":\"\(url)\",\"h\":\"\(hash)\"}")
		}
		let json = "[" + manifest.joined(separator: ",") + "]"
		precacheManifest.withLock { $0 = json }
		return WebUIAssets.shell.replacingOccurrences(
			of: "\"__WEBUI_PRECACHE__\"",
			with: json
		)
	}

	// MARK: http

	private func handleHTTP(
		_ channel: NIOAsyncChannel<HTTPServerRequestPart, HTTPPart<HTTPResponseHead, ByteBuffer>>
	) async throws {
		try await channel.executeThenClose { inbound, outbound in
			// nio's upgraded http stream allows exactly ONE iterator per
			// connection, so the whole request loop — the head, the bounded body
			// read, the next request's head — shares this one. an upload route
			// reads its body through the same cursor (`InboundParts`), which is
			// why the cursor is a value the loop holds rather than a local
			// iterator.
			let parts = InboundParts(inbound)
			// a streaming response runs as a lease alongside this loop: the
			// response is written by its own task, so a pipelined request is
			// simply deferred until the stream's response completes (http/1.1
			// answers in order). `StreamingReadKeeper` keeps the socket's reads
			// armed so a mid-stream disconnect cancels the lease.
			var streaming: Task<Void, Never>? = nil

			while let part = try await parts.next() {
				guard case .head(let head) = part else { continue }
				requestCount.withLock { $0 += 1 }
				// a request that arrived while a stream is still answering the
				// previous one cannot be answered out of order (http/1.1), so
				// defer it until the stream's response is complete.
				if let lease = streaming {
					await lease.value
					streaming = nil
				}
				// a wire verb the typed model cannot name (trace, connect,
				// custom): answer the old blanket 405 rather than routing a
				// verb the model has no case for.
				guard let method = HTTPMethod(rawValue: head.method.rawValue.lowercased()) else {
					try await respond405(channel: channel.channel)
					return
				}
				let uri = head.uri
				// read once; every asset response below negotiates against it
				let acceptEncoding = head.headers.first(name: "Accept-Encoding")
				// the conditional request inputs (`Range`, `If-Range`, `If-None-Match`),
				// read once per request and handed to every asset branch below. a page
				// response never sees it: the byte responder only advertises ranges when
				// it is given one of these.
				let conditions = AssetConditions(headers: head.headers)
				// strip the query once: routing and the host-asset table both
				// key on the bare path, so a cache-busting `?v=41` still
				// resolves, and the bare page path accepts `?s=<id>`.
				let path = String(uri.prefix(while: { $0 != "?" }))
				let queryText = uri.dropFirst(path.count).dropFirst()
				// the framework asset chain is get-only (that is how browsers
				// fetch it); every other request — a non-get included — is the
				// typed router's (plan w3.2). a non-get body is read under the
				// byte cap: a declared `Content-Length` over the cap is refused
				// BEFORE any buffering, and a body that outgrows the cap
				// mid-stream is refused the moment it does — the bounded-parse
				// discipline, applied to request bodies (plan w3.3).
				if method != .get {
					// an upload route consumes the body as it arrives, so it is
					// matched BEFORE the buffering read below: the server hands
					// the connection's cursor to the handler and never holds a
					// body byte of its own. every other non-get keeps the
					// bounded buffer, byte for byte.
					if let upload = pageRouter.uploadRoute(method: method, path: path) {
						let uploadHead = UploadHead(
							path: path,
							headers: head.headers,
							contentLength: BodyReader.contentLength(head.headers)
						)
						do {
							let response = try await upload.respond(
								uploadHead,
								body: UploadBody(source: parts)
							)
							streaming = try await respond(channel: channel.channel, response: response)
						} catch let failure as UploadStreamError {
							// the route's own refusal, not a handler bug: an
							// overrun is the one 413 the client can act on, and
							// a client that left mid-body has nobody left to
							// answer. neither belongs in the 500 below.
							switch failure {
							case .overLimit(let limit, let received):
								try await respond(
									channel: channel.channel,
									body: "413 — request body too large: Route.upload(limit:) is \(limit) bytes; received \(received)",
									contentType: "text/plain; charset=utf-8",
									status: .payloadTooLarge
								)
							case .cancelled(let reason):
								// the handler has already seen the body fail, and
								// the peer is gone: there is no one to answer.
								logger.debug(
									"WebUIServer: client left mid-upload for \(path): \(reason)"
								)
							}
						} catch {
							// the handler may have read part of the body: the
							// connection still owes the client an answer, so the
							// failure becomes a 500 rather than a dropped socket.
							logger.error("WebUIServer: upload handler failed for \(path): \(error)")
							try await respond(
								channel: channel.channel,
								body: "500 — the upload handler failed: \(error)",
								contentType: "text/plain; charset=utf-8",
								status: .internalServerError
							)
						}
						continue
					}
					let declaredLength = BodyReader.contentLength(head.headers)
					var bodyBytes: [UInt8] = []
					var received: Int = 0
					if let declaredLength, declaredLength > config.maxBodyBytes {
						received = declaredLength
					} else {
						while let bodyPart = try await parts.next() {
							guard case .body(let buffer) = bodyPart else { break }
							if received != 0 { continue }
							bodyBytes.append(contentsOf: buffer.readableBytesView)
							if bodyBytes.count > config.maxBodyBytes {
								received = bodyBytes.count
							}
						}
					}
					if received != 0 {
						try await respond(
							channel: channel.channel,
							body: "413 — request body too large: WebUIServerConfig.maxBodyBytes is \(config.maxBodyBytes) bytes; received \(received)",
							contentType: "text/plain; charset=utf-8",
							status: .payloadTooLarge
						)
						continue
					}
					if let declaredLength, declaredLength != bodyBytes.count {
						// a declared length that contradicts the received byte
						// count is a smuggling red flag, never something to route.
						try await respond(
							channel: channel.channel,
							body: "400 — Content-Length declares \(declaredLength) bytes, but \(bodyBytes.count) arrived; the body is refused",
							contentType: "text/plain; charset=utf-8",
							status: .badRequest
						)
						continue
					}
					// the dev reload door (N4b): a loopback `POST` from `dev watch`
					// answers 204 and broadcasts the reload frame to every connected
					// page. the whole decision is `DevReloadDoor`'s, so a production
					// config (`devReload == false`) is `.absent` here and the request
					// takes the ordinary route path — the route does not exist.
					switch DevReloadDoor.verdict(
						devReload: config.devReload,
						method: method,
						path: path,
						header: head.headers.first(name: DevReloadDoor.header),
						isLoopback: isLoopbackPeer(channel.channel.remoteAddress)
					) {
					case .absent:
						break
					case .refused:
						logger.warning(
							"WebUIServer: refused a dev-reload request from \(channel.channel.remoteAddress.map { "\($0)" } ?? "an unknown peer") — the door is loopback-only and requires \(DevReloadDoor.header): 1"
						)
						try await respond(
							channel: channel.channel,
							body: "403 — the dev reload door is loopback-only and requires \(DevReloadDoor.header): 1",
							contentType: "text/plain; charset=utf-8",
							status: .forbidden
						)
						continue
					case .accepted:
						await sinks.broadcast(Array(DevReloadDoor.frame.utf8))
						try await respond(
							channel: channel.channel,
							body: "",
							contentType: "text/plain; charset=utf-8",
							status: .noContent
						)
						continue
					}
					streaming = try await routePage(
						channel: channel.channel,
						method: method,
						path: path,
						queryText: queryText,
						headers: head.headers,
						body: bodyBytes
					)
					continue
				}
				if path == "/__assets/css" {
					// legacy stable path (old pages / old cache) — short cache.
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.css,
						gzip: CachedAssets.cssGzip,
						brotli: CachedAssets.cssBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/css; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.cssTag,
						etagGzip: CachedAssets.cssGzipTag,
						etagBrotli: CachedAssets.cssBrotliTag,
						conditions: conditions,
					)
				} else if path.hasPrefix("/__assets/css.") {
					// content-addressed sheet: a rebuilt sheet is a new url, so
					// the response is immutable — a year-long, revalidation-free
					// cache with no stale-sheet window.
					//
					// the tag names a *sheet*, not just the full one: the build
					// emits one pruned shard per declared page scope (D19), and a
					// page that declared its classes registered its own. an
					// unknown tag serves the full sheet, so a url minted before
					// the pruned sheets existed keeps working.
					let tag = String(path.dropFirst("/__assets/css.".count))
					if let sheet = DesignSystemAssets.sheet(tag: tag) {
						let tags = CachedAssets.tags(for: sheet)
						try await respond(
							channel: channel.channel,
							bytes: ByteBuffer(string: sheet.css),
							gzip: sheet.gzip.map { ByteBuffer(bytes: $0) },
							brotli: sheet.brotli.map { ByteBuffer(bytes: $0) },
							acceptEncoding: acceptEncoding,
							contentType: "text/css; charset=utf-8",
							cacheControl: "public, max-age=31536000, immutable",
							etag: tags.plain,
							etagGzip: tags.gzip,
							etagBrotli: tags.brotli,
							conditions: conditions,
						)
					} else {
						try await respond(
							channel: channel.channel,
							bytes: CachedAssets.css,
							gzip: CachedAssets.cssGzip,
							brotli: CachedAssets.cssBrotli,
							acceptEncoding: acceptEncoding,
							contentType: "text/css; charset=utf-8",
							cacheControl: "public, max-age=31536000, immutable",
							etag: CachedAssets.cssTag,
							etagGzip: CachedAssets.cssGzipTag,
							etagBrotli: CachedAssets.cssBrotliTag,
							conditions: conditions,
						)
					}
				} else if let sheet = themeSheet, path == themeSheetPath {
					// the host's theme catalog. content-addressed, so immutable: a rebuilt
					// sheet is a different url and no cache invalidation is ever needed. it
					// negotiates like every other asset route when the host built a variant.
					try await respond(
						channel: channel.channel,
						bytes: sheet,
						gzip: themeSheetGzip,
						acceptEncoding: acceptEncoding,
						contentType: "text/css; charset=utf-8",
						cacheControl: "public, max-age=31536000, immutable",
						etag: themeSheetTag,
						etagGzip: themeSheetGzipTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-engine.js" {
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.engine,
						gzip: CachedAssets.engineGzip,
						brotli: CachedAssets.engineBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.engineTag,
						etagGzip: CachedAssets.engineGzipTag,
						etagBrotli: CachedAssets.engineBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-engine-ext.js" {
					// the engine's second asset: same cache policy as the engine, because the
					// two are versioned together and a page that pairs them wrongly has no
					// dispatch table. the engine fetches it once at boot.
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.engineExt,
						gzip: CachedAssets.engineExtGzip,
						brotli: CachedAssets.engineExtBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.engineExtTag,
						etagGzip: CachedAssets.engineExtGzipTag,
						etagBrotli: CachedAssets.engineExtBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-abi-surface.js" {
					// the domain-agnostic surface shim (N2a-2): the graphics
					// executor and the generic input bridge. the engine routes the
					// `webui_gfx`/`webui_input` doors to `window.WebUIABISurface`, so
					// the cache policy matches the engine the shim speaks to.
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.surface,
						gzip: CachedAssets.surfaceGzip,
						brotli: CachedAssets.surfaceBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.surfaceTag,
						etagGzip: CachedAssets.surfaceGzipTag,
						etagBrotli: CachedAssets.surfaceBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-abi-link.js" {
					// the leader-elected opaque transport (N2b-1): the leader
					// holds the room's web lock and owns the one `/ws` socket;
					// followers relay through `BroadcastChannel`. lazy-loaded by
					// a page whose runtime names `.sync`/`.storage`.
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.link,
						gzip: CachedAssets.linkGzip,
						brotli: CachedAssets.linkBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.linkTag,
						etagGzip: CachedAssets.linkGzipTag,
						etagBrotli: CachedAssets.linkBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-worker.js" {
					// the compute worker (D14): the one lazy worker a `.worker`
					// island posts to. a same-origin static script so the CSP's
					// worker-src stays 'self' (a blob worker would need blob:).
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.worker,
						gzip: CachedAssets.workerGzip,
						brotli: CachedAssets.workerBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "public, max-age=\(config.assetCacheSeconds)",
						etag: CachedAssets.workerTag,
						etagGzip: CachedAssets.workerGzipTag,
						etagBrotli: CachedAssets.workerBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-dev-hud.js" {
					// the development hud (D21): fetched only by an engine whose
					// runtime config sets `devHUD`. no-cache, because a rebuild
					// must be visible on the next reload and the file is never
					// part of a production page's bytes.
					try await respond(
						channel: channel.channel,
						bytes: CachedAssets.devHUD,
						gzip: CachedAssets.devHUDGzip,
						brotli: CachedAssets.devHUDBrotli,
						acceptEncoding: acceptEncoding,
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "no-cache",
						etag: CachedAssets.devHUDTag,
						etagGzip: CachedAssets.devHUDGzipTag,
						etagBrotli: CachedAssets.devHUDBrotliTag,
						conditions: conditions,
					)
				} else if path == "/ui/webui-shell.js" {
					// the service worker (D12 v2): the precache manifest is minted
					// from the bytes this server actually serves, so an install
					// verifies every entry by sha-256 before it caches it. the body
					// is therefore dynamic and must not be cached by the browser —
					// a cached worker never updates.
					try await respond(
						channel: channel.channel,
						body: shellSource(),
						contentType: "text/javascript; charset=utf-8",
						cacheControl: "no-cache"
					)
				} else if let directory = config.devIslandDirectory,
					let artifact = DevIslandDirectory.artifact(directory: directory, path: path) {
					// a rebuilt island artifact from `dev watch --islands`: served
					// ahead of the embedded table so a reload picks up the bytes the
					// rebuild just wrote, and `no-store` because the next rebuild
					// replaces them under the same URL. only a dev config sets the
					// directory, so a production page's island URL resolves exactly
					// as before.
					var buffer = channel.channel.allocator.buffer(capacity: artifact.count)
					buffer.writeBytes(artifact)
					try await respond(
						channel: channel.channel,
						bytes: buffer,
						contentType: "application/wasm",
						cacheControl: "no-store"
					)
				} else if let asset = assets[path] {
					// host asset: vendor css/js, fonts, app scripts. the
					// framework routes above win, so a host asset can never
					// shadow the stylesheet, the engine, or the shell. a host
					// that shipped a pre-compressed variant gets the same
					// negotiation the framework's own assets use.
					try await respond(
						channel: channel.channel,
						bytes: asset.body,
						gzip: asset.gzip,
						acceptEncoding: acceptEncoding,
						contentType: asset.contentType,
						cacheControl: asset.cacheControl,
						etag: asset.etag,
						etagGzip: asset.etagGzip,
						conditions: conditions
					)
				} else {
					// everything the asset chain does not answer is the router's:
					// the page route became a responder in plan w3.2, so this is
					// the ONLY path into the page. a path no route matches is the
					// router's 404; a matched pattern with an unmatched method is
					// its 405 with an Allow header.
					streaming = try await routePage(
						channel: channel.channel,
						method: method,
						path: path,
						queryText: queryText,
						headers: head.headers
					)
				}
			}
			if let lease = streaming { await lease.value }
		}
	}

	/// whether a peer address is loopback: `127.0.0.0/8`, `::1`, or the
	/// IPv4-mapped form of a v4 loopback. the dev reload door's only network
	/// bound — an interface-bound server still refuses a remote caller.
	private func isLoopbackPeer(_ address: SocketAddress?) -> Bool {
		guard let address, let ip = address.ipAddress else { return false }
		if ip == "::1" || ip.hasPrefix("127.") { return true }
		let lower = ip.lowercased()
		guard lower.hasPrefix("::ffff:") else { return false }
		return lower.dropFirst("::ffff:".count).hasPrefix("127.")
	}

	/// route one request through the typed ``Router``.
	///
	/// the server owns the render context: handlers a page wires through
	/// `.onX`/`controlAttributes` register into THIS server's router, so hosts
	/// never juggle a second router (the classic page-local vs server-router
	/// mismatch). a page that wraps its own context still wins (the inner
	/// `withValue` takes precedence), so existing hosts are unaffected.
	///
	/// every render also mints a token and opens a render session for it. the
	/// session is what bounds the router: a page's auto-minted ids are minted
	/// *within* it, so re-rendering overwrites the same keys instead of
	/// appending new ones, and two page instances can reuse one id space
	/// without ever sharing a handler.
	private func routePage(
		channel: Channel,
		method: HTTPMethod,
		path: String,
		queryText: Substring,
		headers: HTTPHeaders,
		body: [UInt8] = []
	) async throws -> Task<Void, Never>? {
		let token = RenderToken.mint() ?? RenderToken("")
		if token.value.isEmpty {
			logger.error("WebUIServer: entropy unavailable — this render's events cannot be token-bound")
		}
		let session = token.session
		router.begin(session)

		// parse the bounded body into a typed shape. a refusal here — the
		// byte cap, the part cap, a lying content length, a malformed
		// boundary — is answered with a status that names the limit, never
		// routed (plan w3.3).
		var requestBody: RequestBody = body.isEmpty ? .none : .bytes(body)
		if !body.isEmpty {
			let contentType = headers.first(name: "Content-Type") ?? ""
			let reader = BodyReader(
				maxBodyBytes: config.maxBodyBytes,
				maxMultipartParts: config.maxMultipartParts
			)
			do {
				if contentType.hasPrefix("application/x-www-form-urlencoded") {
					requestBody = .form(reader.urlencoded(body))
				} else if contentType.hasPrefix("multipart/form-data") {
					requestBody = .multipart(try reader.multipart(body, contentType: contentType))
				}
			} catch let error as BodyParseError {
				switch error {
				case .tooLarge(let limit, let actual):
					try await respond(
						channel: channel,
						body: "413 — request body too large: WebUIServerConfig.maxBodyBytes is \(limit) bytes; received \(actual)",
						contentType: "text/plain; charset=utf-8",
						status: .payloadTooLarge
					)
				case .tooManyParts(let limit, let actual):
					try await respond(
						channel: channel,
						body: "422 — multipart body has too many parts: WebUIServerConfig.maxMultipartParts is \(limit); received \(actual) parts",
						contentType: "text/plain; charset=utf-8",
						status: .unprocessableEntity
					)
				case .lengthMismatch(let declared, let actual):
					try await respond(
						channel: channel,
						body: "400 — Content-Length declares \(declared) bytes, but \(actual) arrived; the body is refused",
						contentType: "text/plain; charset=utf-8",
						status: .badRequest
					)
				case .malformedMultipart:
					try await respond(
						channel: channel,
						body: "400 — malformed multipart body",
						contentType: "text/plain; charset=utf-8",
						status: .badRequest
					)
				}
				return nil
			}
		}

		var request = HTTPRequest(
			method: method,
			path: path,
			query: parseQuery(String(queryText)),
			headers: headers,
			body: requestBody,
			renderToken: token
		)
		// an http page request is a load; the two re-render paths annotate
		// their own requests (`.navigate`, `.refresh`) and nothing else writes
		// this field.
		request.renderIntent = .load
		// the authorizer is asked here — once, before the router sees the
		// request — and its answer is stamped on the request rather than kept
		// by the server. that is the whole seam: a responder reads identity
		// off `principal`, and this module never learns what a session is
		// made of. no authorizer leaves `principal` nil, which is the same
		// request every host handed the server before the seam existed.
		if let authorizer = config.authorizer {
			request.principal = await authorizer.authorize(request)
		}
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext(router: router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			// a render throw used to drop the connection — the error surfaced as a
			// dead page with no explanation. now it is a 500 carrying the host's
			// error page (or a plain naming of the failure), and the connection
			// survives. a swift trap is not an error and never lands here.
			logger.error("WebUIServer: page render failed for \(path): \(error)")
			let body: HTTPResponse.Body
			if let page = config.onRenderFailure {
				// the error-page boundary: `onRenderFailure` is a host closure
				// that answers a String by contract (a frozen public config
				// property — `WebUIServerConfig.onRenderFailure`), so this is
				// where that string becomes a page. the framework — not the
				// host — takes responsibility for it here; a host on the typed
				// surface never passes through this line.
				body = .html(UnsafeMarkup.trusted(page(error)))
			} else {
				body = .text("500 — the page failed to render: \(error)")
			}
			response = HTTPResponse(status: 500, body: body)
		}
		// design E's baseline: what this render looked like, so the next render
		// of the same page can be diffed against it and an interaction ships
		// only the regions that moved. hashes only — the page's bytes are not
		// retained. one byte scan per page render, and nothing after it.
		//
		// remembered under `refreshPolicy` too, because that is the policy the
		// next diff will compare with — one baseline, one regime.
		if case .html(let markup) = response.body, !token.value.isEmpty {
			recordBaseline(
				RenderSnapshot.derived(fromMarkup: markup.html, policy: config.refreshPolicy),
				for: session
			)
		}
		// and the page this session is on, so `HandlerOutcome.refresh` knows
		// what to re-render. a GET is a page; a POST's response is not a page a
		// later refresh can ask for again.
		if method == .get {
			recordLastRender(
				LastRender(path: path, query: request.query, principal: request.principal),
				for: session
			)
		}
		return try await respond(channel: channel, response: response)
	}

	/// encode a typed ``HTTPResponse`` onto the wire — status, headers,
	/// cookies, and one body shape — through the same byte responder the
	/// cached assets use, so the security-header block and the cache policy
	/// stay in one place.
	///
	/// a `Body.stream` response is not awaited here: it returns a lease the
	/// connection's request loop defers subsequent requests to while the
	/// stream runs (see `handleHTTP` and `respondStream`). every other body
	/// shape returns nil.
	private func respond(
		channel: Channel,
		response: HTTPResponse
	) async throws -> Task<Void, Never>? {
		let contentType: String
		let status: HTTPResponseStatus
		var extraHeaders: [(name: String, value: String)] = []
		let body: ByteBuffer

		switch response.body {
		case .html(let markup):
			contentType = "text/html; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			var buf = channel.allocator.buffer(capacity: markup.html.utf8.count)
			buf.writeString(markup.html)
			body = buf
		case .text(let text):
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			var buf = channel.allocator.buffer(capacity: text.utf8.count)
			buf.writeString(text)
			body = buf
		case .bytes(let bytes, let bytesContentType):
			contentType = bytesContentType
			status = HTTPResponseStatus(statusCode: response.status.code)
			body = channel.allocator.buffer(bytes: bytes)
		case .stream(let chunks, let streamContentType):
			// a streaming body takes a different writer: chunked framing, a
			// flush per chunk, and the producer cancelled on disconnect. the
			// byte responder below would impose a content-length, which a
			// stream cannot honor.
			//
			// the stream runs as a background lease: the connection's request
			// loop must keep reading while it is in flight or a mid-stream
			// disconnect would never surface (nio pauses the socket's reads the
			// moment the loop stops demanding), so this hands the lease back
			// instead of awaiting the stream's end.
			let lease = Task<Void, Never> { _ = try? await respondStream(
				channel: channel,
				chunks: chunks,
				contentType: streamContentType,
				status: HTTPResponseStatus(statusCode: response.status.code),
				extraHeaders: streamHeaders(response.headers),
				cookies: response.cookies
			) }
			return lease
		case .empty:
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			body = ByteBuffer()
		case .redirect(let to, let redirectStatus):
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: redirectStatus.code)
			extraHeaders.append(("Location", to))
			body = ByteBuffer()
		}

		// response headers and cookies are extras: applied after the
		// framework's own block, so a handler can set any header it pleases.
		extraHeaders.append(contentsOf: response.headers.map { (name: $0.key, value: $0.value) })
		for cookie in response.cookies {
			if let header = try? cookie.setCookieHeaderValue() {
				extraHeaders.append(("Set-Cookie", header))
			}
		}

		try await respond(
			channel: channel,
			bytes: body,
			contentType: contentType,
			status: status,
			cacheControl: "no-store",
		extraHeaders: extraHeaders
	)
	return nil
}

	/// stream a `Body.stream` response: `Transfer-Encoding: chunked`, one flush
	/// per chunk, and the producing stream cancelled the moment the connection
	/// goes away.
	///
	/// the cancellation wiring mirrors `WebUIServerService.run()`. each stream
	/// gets one task that owns the iteration, and every signal that says "the
	/// client is gone" — the channel closing, or the outer request task being
	/// cancelled — cancels that task. the cancellation propagates into the chunk
	/// stream's storage (sse's async cancellation contract: a cancelled consumer
	/// ends the `for await` and fires the producer's termination hook), which
	/// lets a producer that never finishes be wound down on disconnect instead
	/// of leaking. the registration order is safe by construction: a channel
	/// that already closed has a complete close future, whose callback fires
	/// immediately and cancels the task before its first iteration can write.
	///
	/// the lease runs detached from the request loop (see `respond`); the loop
	/// defers pipelined requests to it, and `StreamingReadKeeper` keeps the
	/// socket's reads armed past nio's response-pending gate, so a mid-stream
	/// disconnect shows up as an eof that completes the close future and
	/// cancels the iterate task. no timer or polling is involved.
	///
	/// there is no `defer` here — `await` is forbidden in `defer` — so the
	/// terminal chunk is written on the success path and the error path simply
	/// lets the closed channel swallow whatever could not be written.
private func respondStream(
	channel: Channel,
	chunks: AsyncStream<[UInt8]>,
	contentType: String,
	status: HTTPResponseStatus,
	extraHeaders: [String: String],
	cookies: [WebUIWire.HTTPCookie]
) async throws {
	var head = HTTPResponseHead(version: .http1_1, status: status)
	// chunked framing instead of a content-length: nio's http encoder frames
	// each flushed body part once this header is present.
	head.headers.replaceOrAdd(name: "Transfer-Encoding", value: "chunked")
	head.headers.replaceOrAdd(name: "Content-Type", value: contentType)
	// security headers — parity with the plain-http responder.
	head.headers.replaceOrAdd(name: "X-Frame-Options", value: "SAMEORIGIN")
	head.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
	head.headers.replaceOrAdd(name: "Service-Worker-Allowed", value: "/")
	head.headers.replaceOrAdd(name: "Cache-Control", value: "no-store")
	for (name, value) in extraHeaders {
		head.headers.replaceOrAdd(name: name, value: value)
	}
	for cookie in cookies {
		if let header = try? cookie.setCookieHeaderValue() {
			head.headers.replaceOrAdd(name: "Set-Cookie", value: header)
		}
	}
	// the head goes out before the first chunk, so the client establishes
	// the stream on the headers instead of waiting for the first event.
	try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head)).get()

	// a mid-stream disconnect is only observable if the socket keeps
	// reading: nio's http pipeline swallows `read()` while a response is in
	// flight, so the client's fin would otherwise sit unseen until the
	// connection is reused or reaped. the keeper below re-arms the socket's
	// reads from the head of the pipeline — past that gate — on demand.
	try await channel.pipeline.addHandler(StreamingReadKeeper(), position: .first).get()
	channel.pipeline.fireUserInboundEventTriggered(KeepReading())

	// the iterate task owns the chunk consumption. it is cancelled from the
	// channel's close future and from outer cancellation; both paths end the
	// `for await`, which lets the producer's termination hook fire.
	let iteration = Task { () -> Void in
		do {
			for await chunk in chunks {
				try Task.checkCancellation()
				var buffer = channel.allocator.buffer(capacity: chunk.count)
				buffer.writeBytes(chunk)
				try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.body(buffer)).get()
				// keep the read armed across read cycles: the eof observed
				// here is what cancels the producing stream.
				channel.pipeline.fireUserInboundEventTriggered(KeepReading())
			}
		} catch {
			// the channel died or the task was cancelled mid-write: every
			// byte after the failure is lost, so there is no terminator to
			// write and nothing to unwind.
		}
	}
	channel.closeFuture.whenComplete { _ in iteration.cancel() }
	await withTaskCancellationHandler {
		await iteration.value
	} onCancel: {
		iteration.cancel()
	}
	// the stream ended on its own: close the chunked framing with the
	// zero-length terminal chunk.
	try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
}

	private func respond(
		channel: Channel,
		body: String,
		contentType: String,
		status: HTTPResponseStatus = .ok,
		cacheControl: String = "no-store",
		extraHeaders: [(name: String, value: String)] = []
	) async throws {
		// one copy: the utf-8 view goes straight into the channel's buffer.
		var buf = channel.allocator.buffer(capacity: body.utf8.count)
		buf.writeString(body)
		try await respond(
			channel: channel,
			bytes: buf,
			contentType: contentType,
			status: status,
			cacheControl: cacheControl,
			extraHeaders: extraHeaders
		)
	}

	/// the byte-level responder — cached assets skip the string path entirely.
	/// http/1.1 keep-alive is the default here (no `Connection: close`): the
	/// read-idle handler still reaps an abandoned connection after
	/// `readIdleSeconds`, and the admission gate still bounds the total.
	///
	/// `conditions` is the asset door: pass a value and the response carries
	/// `Accept-Ranges`, a variant-specific `ETag`, and honours `If-None-Match`
	/// (304), `If-Range` and `Range` (206/416). leave it nil and the response is
	/// byte-identical to the pre-D18 one — a page body is not a cacheable
	/// entity and must not advertise byte ranges it cannot serve.
	private func respond(
		channel: Channel,
		bytes: ByteBuffer,
		gzip: ByteBuffer? = nil,
		brotli: ByteBuffer? = nil,
		acceptEncoding: String? = nil,
		contentType: String,
		status: HTTPResponseStatus = .ok,
		cacheControl: String = "no-store",
		etag: String? = nil,
		etagGzip: String? = nil,
		etagBrotli: String? = nil,
		conditions: AssetConditions? = nil,
		extraHeaders: [(name: String, value: String)] = []
	) async throws {
		// negotiate once. the client's `Accept-Encoding` picks among the variants
		// this server actually holds (`br` before `gzip` on a tie), and `Vary` goes
		// out whenever ANY variant exists — not only when one was chosen — or a
		// shared cache would hand the compressed body to the next client that did
		// not ask.
		var available: [ContentEncoding] = [.identity]
		if gzip != nil { available.append(.gzip) }
		if brotli != nil { available.append(.brotli) }
		let chosen = AcceptEncoding.preferred(from: acceptEncoding, available: available)
		let body: ByteBuffer
		switch chosen {
		case .brotli: body = brotli ?? bytes
		case .gzip: body = gzip ?? bytes
		case .identity: body = bytes
		}
		// the validator identifies the representation, not the resource: a range over
		// the compressed variant addresses compressed octets, so the variants must
		// never share a tag. a caller that supplied only one tag gets no validator on
		// the other variants rather than a wrong one.
		let variantTag: String?
		switch chosen {
		case .brotli: variantTag = etagBrotli
		case .gzip: variantTag = etagGzip
		case .identity: variantTag = etag
		}
		var head = HTTPResponseHead(version: .http1_1, status: status)
		head.headers.replaceOrAdd(name: "Content-Type", value: contentType)
		if gzip != nil || brotli != nil {
			head.headers.replaceOrAdd(name: "Vary", value: "Accept-Encoding")
		}
		if chosen != .identity {
			head.headers.replaceOrAdd(name: "Content-Encoding", value: chosen.rawValue)
		}
		// security headers — parity with the reference servers.
		head.headers.replaceOrAdd(name: "X-Frame-Options", value: "SAMEORIGIN")
		head.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
		head.headers.replaceOrAdd(name: "Service-Worker-Allowed", value: "/")
		head.headers.replaceOrAdd(name: "Cache-Control", value: cacheControl)
		// opt-in cross-origin isolation: the trio is what the browser requires
		// for `crossOriginIsolated === true`. absent by default so a page that
		// never asked ships exactly the bytes it did before this seam existed.
		for header in isolationHeaders() {
			head.headers.replaceOrAdd(name: header.name, value: header.value)
		}

		var outbound = body
		if let conditions {
			head.headers.replaceOrAdd(name: "Accept-Ranges", value: "bytes")
			if let variantTag { head.headers.replaceOrAdd(name: "ETag", value: variantTag) }
			if conditions.matchesTag(variantTag) {
				// 304: no body, and the validators a cache needs to refresh its entry.
				head.status = .notModified
				head.headers.remove(name: "Content-Length")
				head.headers.remove(name: "Content-Encoding")
				for header in extraHeaders {
					head.headers.replaceOrAdd(name: header.name, value: header.value)
				}
				_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head))
				try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
				return
			}
			// an `If-Range` that does not name the chosen variant means the client's
			// copy is stale: send the whole representation, never a slice of a
			// different entity.
			let mayRange = conditions.rangeIsFresh(tag: variantTag)
			// resolve once: the same `total` decides satisfiable and unsatisfiable,
			// and resolving twice would be one parser run per response twice over.
			if mayRange {
				switch HTTPByteRange.resolve(conditions.range, total: body.readableBytes) {
				case .satisfiable(let range):
					head.status = .partialContent
					head.headers.replaceOrAdd(
						name: "Content-Range",
						value: "bytes \(range.start)-\(range.end)/\(range.total)"
					)
					// `getSlice(at:)` is an absolute storage index, so the reader's
					// own offset has to be added — every buffer here starts at 0,
					// but a slice of a slice would not.
					outbound = body.getSlice(at: body.readerIndex + range.start, length: range.length) ?? ByteBuffer()
				case .unsatisfiable:
					head.status = .rangeNotSatisfiable
					head.headers.replaceOrAdd(name: "Content-Range", value: "bytes */\(body.readableBytes)")
					outbound = ByteBuffer()
				case .ignored:
					break
				}
			}
		}
		head.headers.replaceOrAdd(name: "Content-Length", value: "\(outbound.readableBytes)")
		// per-response extras, applied last so a caller cannot have one silently
		// overwritten by the block above.
		for header in extraHeaders {
			head.headers.replaceOrAdd(name: header.name, value: header.value)
		}
		// await the terminal write promise: the async channel writer does not
		// await write promises, and a response larger than the socket send
		// buffer would otherwise lose its tail when the connection closes
		// right after writing (probe-verified truncation).
		_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head))
		_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.body(outbound))
		try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
	}

	/// the isolation trio when ``WebUIServerConfig/crossOriginIsolation`` is on,
	/// empty otherwise. one function so the byte responder and the stream
	/// responder cannot disagree about the values.
	private func isolationHeaders() -> [(name: String, value: String)] {
		guard config.crossOriginIsolation else { return [] }
		return [
			(name: "Cross-Origin-Opener-Policy", value: "same-origin"),
			(name: "Cross-Origin-Embedder-Policy", value: "require-corp"),
			(name: "Cross-Origin-Resource-Policy", value: "same-origin"),
		]
	}

	/// the stream responder takes a dictionary; merge the isolation trio over
	/// the response's own headers so a streamed page is isolated like a byte one.
	private func streamHeaders(_ headers: [String: String]) -> [String: String] {
		var merged = headers
		for header in isolationHeaders() { merged[header.name] = header.value }
		return merged
	}

	/// the fallback for wire verbs the typed model cannot name. the router
	/// answers every routed 405 with its own Allow list; this one exists only
	/// for verbs that never reach a route.
	private func respond405(channel: Channel) async throws {
		try await respond(
			channel: channel,
			body: Router.methodNotAllowedBody,
			contentType: "text/plain; charset=utf-8",
			status: .methodNotAllowed,
			extraHeaders: [("Allow", "GET")]
		)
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

// MARK: - pipeline helpers

/// a marker fired through the pipeline to ask `StreamingReadKeeper` to
/// re-arm the socket's read interest.
private struct KeepReading: Hashable {}

/// sits at the head of the pipeline and starts a socket read on demand.
///
/// nio's http pipeline deliberately swallows `read()` while a response is in
/// flight (`HTTPServerPipelineHandler` parks it until the response ends), so
/// a client that vanishes mid-stream would otherwise never be noticed. a
/// read begun from this handler's position reaches the socket without
/// crossing that gate, so the peer's fin is seen as an eof, the close future
/// completes, and the producing stream is cancelled (see `respondStream`).
final class StreamingReadKeeper: ChannelInboundHandler, Sendable {
	typealias InboundIn = Never
	func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
		if event is KeepReading {
			context.read()
		} else {
			context.fireUserInboundEventTriggered(event)
		}
	}
}

/// close the channel when the read-idle window elapses (guards plain http
/// keep-alive, slow readers, and websockets alike).
final class ServerIdleCloseHandler: ChannelInboundHandler {
	typealias InboundIn = IOData
	func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
		if event is IdleStateHandler.IdleStateEvent {
			context.close(promise: nil)
		} else {
			context.fireUserInboundEventTriggered(event)
		}
	}
}

/// release a `ConnectionGate` slot when the channel closes.
///
/// the pass owns the slot: dropping the reference in `channelInactive` is the
/// release. the handler's mutable state is confined to its channel's event
/// loop — the same guarantee every nio handler relies on.
final class ServerGateReleaser: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = IOData
	private var pass: ConnectionGate.GatePass?
	init(pass: ConnectionGate.GatePass) { self.pass = pass }
	func channelInactive(context: ChannelHandlerContext) {
		pass = nil
		context.fireChannelInactive()
	}
}

final class ServerHTTPResponsePartHandler: ChannelOutboundHandler {
	typealias OutboundIn = HTTPPart<HTTPResponseHead, ByteBuffer>
	typealias OutboundOut = HTTPServerResponsePart
	func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
		let part = Self.unwrapOutboundIn(data)
		switch part {
		case .head(let head):
			context.write(Self.wrapOutboundOut(.head(head)), promise: promise)
		case .body(let buffer):
			context.write(Self.wrapOutboundOut(.body(.byteBuffer(buffer))), promise: promise)
		case .end(let trailers):
			context.write(Self.wrapOutboundOut(.end(trailers)), promise: promise)
		}
	}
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

// MARK: - the dev island directory

/// the dev-only island artifact door (N4b): a rebuilt `.wasm` in the watcher's
/// scratch directory is served at the same `/__assets/<file>` URL the embedded
/// artifact answers, so a page's island fetch picks up the rebuild on reload.
///
/// the watcher names each artifact after its capability (`webui-<name>.wasm`),
/// and the door resolves both the stable alias (`webui-<name>.wasm`) and the
/// content-addressed form (`webui-<name>.<sha8>.wasm`) to that one file — a
/// rebuild changes the hash the page publishes, so a hashed-only door would
/// miss exactly the reload it exists for. only a `webui-<name>[.<sha8>].wasm`
/// basename is eligible (no separator, no `..`, no other extension), so the
/// door cannot be walked out of, and an absent file is `nil` so the embedded
/// table answers unchanged.
package enum DevIslandDirectory {
	/// the file a request asks for, or nil when the door does not serve it.
	package static func artifact(directory: String, path: String) -> [UInt8]? {
		guard let name = assetName(path: path) else { return nil }
		let file = (directory.hasSuffix("/") ? directory : directory + "/") + name + ".wasm"
		guard let bytes = FileManager.default.contents(atPath: file), !bytes.isEmpty else { return nil }
		return Array(bytes)
	}

	/// `webui-<name>` out of `/__assets/webui-<name>[.<sha8>].wasm`, or nil when
	/// the path is not an island artifact URL.
	package static func assetName(path: String) -> String? {
		let prefix = "/__assets/"
		guard path.hasPrefix(prefix) else { return nil }
		var name = String(path.dropFirst(prefix.count))
		guard name.hasSuffix(".wasm") else { return nil }
		name = String(name.dropLast(".wasm".count))
		if let dot = name.lastIndex(of: ".") {
			let tag = name[name.index(after: dot)...]
			if tag.count == 8, tag.allSatisfy({ $0.isHexDigit }) {
				name = String(name[..<dot])
			}
		}
		guard name.hasPrefix("webui-"), name.count > "webui-".count else { return nil }
		guard name.allSatisfy({ $0.isLowercase || $0.isNumber || $0 == "-" }) else { return nil }
		return name
	}
}
