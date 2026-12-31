import WebUI
import WebUIDesignSystem

// MARK: - Configuration

/// tuning for `WebUIServer`. defaults match the reference servers: bind any
/// interface, 256-connection admission cap, 120 s read idle, one-hour asset
/// cache, 1 024 render sessions and 10 000 handlers per session — the caps
/// `EventRouter` enforces.
///
/// the three capacity numbers live here so one config value reaches the table
/// that enforces it: `maxConnections` bounds accepted sockets at admission
/// (`ConnectionGate`), and `maxSessions`/`maxHandlers` are handed to the router
/// the server owns. a server handed an `EventRouter` by its host keeps that
/// router's own limits — the host built it, so the host tunes it.
public struct WebUIServerConfig: Sendable {
	public var host: String
	public var port: Int
	public var maxConnections: Int
	/// the most render sessions the server's own router holds before reaping
	/// the least-recently-used. mirrors ``EventRouter/maxSessions``.
	public var maxSessions: Int
	/// the most handlers one render session may register. mirrors
	/// ``EventRouter/maxHandlers``; exceeding it is a
	/// ``WebUIFailure/handlerCapReached(session:limit:)``.
	public var maxHandlers: Int
	public var readIdleSeconds: Int64
	public var assetCacheSeconds: Int
	public var pagePath: String
	/// the host's rendered theme catalog (see ``ThemeSheet``), served at its
	/// content-addressed `url` with a year-long immutable cache. the same value's `url` is
	/// what a ``WebUIDocument`` links, so the page and the server agree by construction.
	public var themeSheet: ThemeSheet?
	/// extra assets this host serves (see ``WebUIAsset``). the framework
	/// routes and the page route are matched first, so an entry here can
	/// neither shadow nor disable them. duplicate paths: the last entry wins.
	public var assets: [WebUIAsset]

	/// when true, a websocket `event`/`ping` whose render token is absent or
	/// unknown is answered with a `token` error frame and the socket is closed
	/// (AGENTS.md security invariant 11).
	///
	/// the render token binds one frame to the render session that minted it —
	/// pass `WebUIServerRequest.renderToken.value` into the document's
	/// `renderToken:` so a page speaks as itself. defaults to true: the token
	/// binding is the contract at 2.0. a 1.x host that never threaded a token
	/// opts out explicitly with `requireRenderToken: false`.
	public var requireRenderToken: Bool

	/// when true, a `/ws` upgrade that resolves no session is declined before
	/// the `101`: no authorizer means no session can resolve, and an authorizer
	/// returning `nil` for the upgrade fails the gate. the declined request is
	/// answered `403 text/plain; charset=utf-8` with `Connection: close`.
	/// an accepted upgrade never reaches the http path.
	///
	/// defaults to false: an upgrade answers `101` and a tokenless frame is
	/// refused on the open socket. an authenticated host sets this true beside
	/// its ``authorizer`` to refuse an unauthenticated upgrade at accept time.
	public var requireSessionAtUpgrade: Bool

	/// what the server does when a handler throws.
	///
	/// defaults to ``HandlerFailurePolicy/notifyClient``: the page is told and,
	/// when the component registered a fallback, given something to render in the
	/// broken control's place. a silent failure is what made C3 invisible.
	public var handlerFailurePolicy: HandlerFailurePolicy
	/// what a failed page render answers over http: the host's error page for
	/// the thrown error. `nil` answers a plain-text 500 naming the failure.
	///
	/// a render throw used to surface as a dead page — the error propagated up
	/// and the connection was dropped. with this set, the request is answered
	/// with a 500 carrying `onRenderFailure(error)`, so the failure is visible
	/// and the connection survives. a swift trap is not an error and never
	/// reaches this closure (see `STABILITY.md`).
	public var onRenderFailure: (@Sendable (any Error) -> String)?

	/// lower a ``BufferRendering`` error page into ``onRenderFailure``'s
	/// string closure.
	///
	/// the typed spelling of an error page: the closure builds anything that
	/// renders into a buffer — an `HTMLDocument`, a view, a stylesheet — and
	/// this factory materializes it through ``BufferRendering/markup`` once
	/// per failure. no stored closure is added to the config: the returned
	/// value is the same `(@Sendable (any Error) -> String)?` that
	/// ``onRenderFailure`` already holds, so the property is unchanged.
	///
	/// ```swift
	/// let config = WebUIServerConfig(
	/// 	onRenderFailure: WebUIServerConfig.renderFailure { error in
	/// 		HTMLDocument(title: "Error") { Text("the page failed: \(error)") }
	/// 	}
	/// )
	/// ```
	public static func renderFailure(
		_ build: @escaping @Sendable (any Error) -> any BufferRendering
	) -> @Sendable (any Error) -> String {
		{ error in build(error).markup.html }
	}

	/// the hard cap on one request body, in bytes. a declared `Content-Length`
	/// over the cap is refused before a single body byte is buffered, and a
	/// body that grows past it mid-stream is cut off — an upload endpoint
	/// without a cap is a DoS (plan w3.3). default 1 MiB.
	public var maxBodyBytes: Int
	/// the hard cap on one multipart body's parts. exceeding it is a 422 that
	/// names the limit. default 64.
	public var maxMultipartParts: Int

	/// the largest websocket frame the server's decoder accepts, in bytes.
	/// default 256 KiB.
	///
	/// a frame carries the control plane — events, pings, navigations — and
	/// never a file: bytes travel over the upload route, chunked, so the frame
	/// budget bounds one *message*, not what a page may send in total. before
	/// this knob the server inherited nio's 16 KiB default, which a form
	/// payload can exceed.
	///
	/// the same number is what a page publishes to the engine as
	/// ``RuntimeConfig/maxFrameBytes``: the engine refuses an over-budget frame
	/// locally instead of letting the server answer it with a 1009 close. a
	/// frame that is over budget anyway (a client that never read the budget)
	/// is refused by the decoder, counted in ``WebUIServer/refusedFrameCount``
	/// and logged once per refusal.
	public var maxFrameSize: Int

	/// the largest binary (WUI2) frame the server accepts, in bytes. default
	/// 128 KiB.
	///
	/// binary frames are additive beside the text path: a text frame keeps the
	/// ``maxFrameSize`` budget exactly as before, while a binary frame over
	/// this cap is refused by the server (not the decoder) with a 1009
	/// `messageTooLarge` close, counted once in
	/// ``WebUIServer/refusedBinaryFrameCount`` and logged once per refusal —
	/// never per byte.
	public var maxBinaryFrameSize: Int

	/// the most bytes one socket's outbound ring may hold. default 256 KiB.
	///
	/// the ring is the per-socket backpressure boundary: a page that cannot
	/// drain its frames is disconnected with 1011 after the ring stays over
	/// budget, rather than the server buffering without bound. one frame
	/// larger than the cap is still accepted when the ring is empty — the cap
	/// bounds queued work, not one frame's bytes, so a maximum-size fragment
	/// can always be sent.
	public var maxOutboundBytesPerSocket: Int

	/// the most frames one socket's outbound ring may hold. default 64.
	/// whichever of this and ``maxOutboundBytesPerSocket`` binds first wins.
	public var maxOutboundFramesPerSocket: Int

	/// opt-in cross-origin isolation.
	///
	/// `false` — the default — writes no isolation header, so a page is exactly
	/// the bytes it was before this seam existed. `true` adds three headers to
	/// every response this server writes:
	///
	/// - `Cross-Origin-Opener-Policy: same-origin`
	/// - `Cross-Origin-Embedder-Policy: require-corp`
	/// - `Cross-Origin-Resource-Policy: same-origin`
	///
	/// together they are what makes `crossOriginIsolated === true` in the
	/// browser, which is the precondition for `SharedArrayBuffer` and
	/// high-resolution timers — the workspace kernels D6 hosts need both.
	///
	/// it is opt-in because `require-corp` is a page-wide constraint: every
	/// subresource must be same-origin or carry its own CORP/CORS grant, so a
	/// host that embeds a third-party image or font must opt in deliberately.
	/// the document's ``HTMLDocument/crossOriginIsolation`` is the same switch
	/// for a page that renders its own response.
	public var crossOriginIsolation: Bool

	/// decides which session a request belongs to (see ``RequestAuthorizer``).
	///
	/// `nil` — the default — is "no authorizer": the server mints a render
	/// session per request exactly as it did before this seam existed, byte for
	/// byte. a host supplies one to bind a request to an already-authenticated
	/// session; composing a `Router` is the other, unchanged door.
	public var authorizer: (any RequestAuthorizer)?

	/// told when a page's socket opens and closes (see
	/// ``SocketLifecycleObserver``).
	///
	/// `nil` — the default — is "no observer", and the server's socket handling
	/// is unchanged.
	///
	/// the observer's vocabulary is a `SessionKey`, so it is only told about a
	/// socket whose session the ``authorizer`` resolved: the upgrade request is
	/// the only identity a page presents before its first frame. a config with
	/// an observer and no authorizer announces nothing.
	public var socketObserver: (any SocketLifecycleObserver)?

	/// optional session-scoped render-token ownership check. when present alongside
	/// an ``authorizer``, a websocket frame carrying a render token minted for a
	/// different session is refused with a `token` error and the socket is closed.
	public var renderTokenAuthorizer: (any RenderTokenAuthorizer)?

	/// a host's room transport, mounted on the binary (WUI2) lane.
	///
	/// `nil` — the default — keeps the pre-D12 behaviour: a binary frame is
	/// decoded, bounded and counted, and a control ping is answered. a host
	/// that mounts rooms supplies a conformer and every other binary frame is
	/// handed to it with the connection it arrived on.
	public var binaryIngress: (any BinaryFrameIngress)?

	/// how every server diff collapses a re-render into frames.
	///
	/// `.default` — element-ID identity, coarse coverage, nearest-tracked-
	/// ancestor escalation — is the contract every host already has. a host opts in
	/// to `.finest` (ship the region whose own bytes moved) and/or an `excluded`
	/// set here, and the policy governs the **baseline** as well as the diff: a
	/// render is recorded under the same policy that will compare against it, so
	/// one session is never diffed under two regimes.
	///
	/// exclusions are what makes a refresh safe on a page another writer owns:
	/// a region carrying a streamed turn (`live-turn-text`, `live-turn-thinking`)
	/// changes on every token, and a refresh must not ship it back — nor let it
	/// make an ancestor look changed. naming it here is the way to say so.
	///
	/// applies to the navigate re-render and to `HandlerOutcome.refresh`, so
	/// the two in-place paths cannot disagree about which regions ship.
	public var refreshPolicy: RegionPolicy

	/// the development reload door (N4b).
	///
	/// `false` — the default — registers nothing and answers exactly the bytes
	/// it did before this seam existed: a production host cannot reach the
	/// route because it does not exist.
	///
	/// `true` registers `POST /__webui/dev-reload` on the same host and port.
	/// an accepted request (the `X-WebUI-Dev: 1` header from a loopback peer)
	/// answers `204` and broadcasts the text frame ``{"type":"dev-reload"}`` to
	/// every connected socket, which is how `dev watch` reloads a browser
	/// without a second connection. it is a development seam, not a control
	/// plane: the header is a nonce for the watcher, not authentication, and
	/// the loopback check is what keeps it off a shared interface.
	public var devReload: Bool

	/// a directory of freshly cross-built island artifacts to serve at
	/// `/__assets/<file>` **in front of** the embedded asset table (N4b).
	///
	/// `nil` — the default — serves only the embedded assets. `dev watch
	/// --islands` points it at its own `wasm/` scratch, so the page's
	/// `webui-<name>.wasm` fetch reaches the artifact that rebuild just wrote
	/// instead of the one the host binary embedded. it never changes the
	/// production asset path: only a file that exists in this directory and
	/// ends in `.wasm` is served from it, and only a dev config sets it.
	public var devIslandDirectory: String?

	/// whether the server serves the framework's vended capability islands
	/// (``FrameworkIslands``: the checked-in `designer/assets/islands/` table,
	/// embedded at host build time with no wasm sdk).
	///
	/// `true` — the default — appends one route per vended island: the
	/// content-addressed hashed path (`public, max-age=31536000, immutable`,
	/// gzip/brotli negotiated, strong ETag) and the stable alias (`no-store`).
	/// the vended rows sit **after** the host-asset table, so a host that registers
	/// the same path in ``assets`` wins; the framework copy answers when the host
	/// registered nothing. `false` builds the table without those rows, so a vended
	/// island path is a 404 (a host that ships its own island or serves it from
	/// another origin opts out).
	public var includeFrameworkIslands: Bool

	public init(
		host: String = "0.0.0.0",
		port: Int = 9090,
		maxConnections: Int = 256,
		maxSessions: Int = 1_024,
		maxHandlers: Int = 10_000,
		readIdleSeconds: Int64 = 120,
		assetCacheSeconds: Int = 3600,
		pagePath: String = "/",
		themeSheet: ThemeSheet? = nil,
		assets: [WebUIAsset] = [],
		requireRenderToken: Bool = true,
		requireSessionAtUpgrade: Bool = false,
		handlerFailurePolicy: HandlerFailurePolicy = .notifyClient,
		onRenderFailure: (@Sendable (any Error) -> String)? = nil,
		maxBodyBytes: Int = 1 << 20,
		maxMultipartParts: Int = 64,
		maxFrameSize: Int = 256 * 1024,
		maxBinaryFrameSize: Int = 128 * 1024,
		maxOutboundBytesPerSocket: Int = 256 * 1024,
		maxOutboundFramesPerSocket: Int = 64,
		authorizer: (any RequestAuthorizer)? = nil,
		socketObserver: (any SocketLifecycleObserver)? = nil,
		renderTokenAuthorizer: (any RenderTokenAuthorizer)? = nil,
		binaryIngress: (any BinaryFrameIngress)? = nil,
		refreshPolicy: RegionPolicy = .default,
		crossOriginIsolation: Bool = false,
		devReload: Bool = false,
		devIslandDirectory: String? = nil,
		includeFrameworkIslands: Bool = true
	) {
		// the decoder's own bound, refused here the way nio refuses it there
		// (a `precondition`, not a clamp): a frame length above `UInt32.max` is
		// not a budget any client could honour, and silently accepting it would
		// mean the number the page is told and the number enforced differ.
		precondition(maxFrameSize <= UInt32.max, "invalid overlarge max frame size")
		precondition(maxBinaryFrameSize > 0, "invalid binary frame size")
		precondition(maxOutboundBytesPerSocket > 0, "invalid outbound ring byte budget")
		precondition(maxOutboundFramesPerSocket > 0, "invalid outbound ring frame budget")
		self.host = host
		self.port = port
		self.maxConnections = maxConnections
		self.maxSessions = maxSessions
		self.maxHandlers = maxHandlers
		self.readIdleSeconds = readIdleSeconds
		self.assetCacheSeconds = assetCacheSeconds
		self.pagePath = pagePath
		self.themeSheet = themeSheet
		self.assets = assets
		self.requireRenderToken = requireRenderToken
		self.requireSessionAtUpgrade = requireSessionAtUpgrade
		self.handlerFailurePolicy = handlerFailurePolicy
		self.onRenderFailure = onRenderFailure
		self.maxBodyBytes = maxBodyBytes
		self.maxMultipartParts = maxMultipartParts
		self.maxFrameSize = maxFrameSize
		self.maxBinaryFrameSize = maxBinaryFrameSize
		self.maxOutboundBytesPerSocket = maxOutboundBytesPerSocket
		self.maxOutboundFramesPerSocket = maxOutboundFramesPerSocket
		self.authorizer = authorizer
		self.socketObserver = socketObserver
		self.renderTokenAuthorizer = renderTokenAuthorizer
		self.binaryIngress = binaryIngress
		self.refreshPolicy = refreshPolicy
		self.crossOriginIsolation = crossOriginIsolation
		self.devReload = devReload
		self.devIslandDirectory = devIslandDirectory
		self.includeFrameworkIslands = includeFrameworkIslands
	}

	/// the 2 GB Raspberry Pi 5 server preset (F16).
	///
	/// the default config plus the documented §0.2 hard budgets for a
	/// server-only 2 GB Pi 5 (`Documentation/PI5_2GB_BUDGETS.md`):
	///
	/// - 64 concurrent sockets — `ConnectionGate`'s admission cap;
	/// - 128 render sessions — `EventRouter`'s LRU bound;
	/// - a 128 KiB websocket frame cap — the text budget; the binary (WUI2)
	///   budget keeps its 128 KiB default, the same number on this tier;
	/// - a 256 KiB buffered POST body cap — `maxBodyBytes`, the §0.2
	///   buffered-POST ceiling (`documentation/pi5_2gb_budgets.md:61`);
	///   streaming uploads take the chunked route under the same cap.
	///
	/// host, port, page, theme, assets and the seams stay caller-supplied:
	/// a preset pins the budgets, not the deployment's identity. every other
	/// knob keeps its documented default (the 256 KiB / 64-frame per-socket
	/// outbound ring among them), so the preset is the default config with the
	/// overrides below rather than a second config surface.
	public static func pi5_2GB(
		host: String = "0.0.0.0",
		port: Int = 9090,
		pagePath: String = "/",
		themeSheet: ThemeSheet? = nil,
		assets: [WebUIAsset] = [],
		authorizer: (any RequestAuthorizer)? = nil,
		socketObserver: (any SocketLifecycleObserver)? = nil,
		renderTokenAuthorizer: (any RenderTokenAuthorizer)? = nil,
		includeFrameworkIslands: Bool = true
	) -> WebUIServerConfig {
		var config = WebUIServerConfig(
			host: host,
			port: port,
			pagePath: pagePath,
			themeSheet: themeSheet,
			assets: assets,
			authorizer: authorizer,
			socketObserver: socketObserver,
			renderTokenAuthorizer: renderTokenAuthorizer,
			includeFrameworkIslands: includeFrameworkIslands
		)
		// only the budgets that differ from the default config.
		config.maxConnections = 64
		config.maxSessions = 128
		config.maxBodyBytes = 256 * 1024
		config.maxFrameSize = 128 * 1024
		return config
	}
}
