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
	/// extra assets this host serves (see ``WebUIServerAsset``). the framework
	/// routes and the page route are matched first, so an entry here can
	/// neither shadow nor disable them. duplicate paths: the last entry wins.
	public var assets: [WebUIServerAsset]

	/// when true, a websocket `event`/`ping` whose render token is absent or
	/// unknown is answered with a `token` error frame and the socket is closed
	/// (AGENTS.md security invariant 11).
	///
	/// defaults to false so a 1.x host that never threaded a token keeps working
	/// unchanged; it flips to true at the 2.0 cut. a host that threads the token
	/// today — pass `WebUIServerRequest.renderToken.value` into the document's
	/// `renderToken:` — can turn it on now.
	public var requireRenderToken: Bool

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

	/// how every server diff collapses a re-render into frames.
	///
	/// `.default` — coarse coverage, component-attribute identity, a full page
	/// for an insertion — is the contract every host already has. a host opts in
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
		assets: [WebUIServerAsset] = [],
		requireRenderToken: Bool = false,
		handlerFailurePolicy: HandlerFailurePolicy = .notifyClient,
		onRenderFailure: (@Sendable (any Error) -> String)? = nil,
		maxBodyBytes: Int = 1 << 20,
		maxMultipartParts: Int = 64,
		maxFrameSize: Int = 256 * 1024,
		authorizer: (any RequestAuthorizer)? = nil,
		socketObserver: (any SocketLifecycleObserver)? = nil,
		refreshPolicy: RegionPolicy = .default,
		crossOriginIsolation: Bool = false
	) {
		// the decoder's own bound, refused here the way nio refuses it there
		// (a `precondition`, not a clamp): a frame length above `UInt32.max` is
		// not a budget any client could honour, and silently accepting it would
		// mean the number the page is told and the number enforced differ.
		precondition(maxFrameSize <= UInt32.max, "invalid overlarge max frame size")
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
		self.handlerFailurePolicy = handlerFailurePolicy
		self.onRenderFailure = onRenderFailure
		self.maxBodyBytes = maxBodyBytes
		self.maxMultipartParts = maxMultipartParts
		self.maxFrameSize = maxFrameSize
		self.authorizer = authorizer
		self.socketObserver = socketObserver
		self.refreshPolicy = refreshPolicy
		self.crossOriginIsolation = crossOriginIsolation
	}
}
