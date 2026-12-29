import Foundation
import Logging
import NIOHTTP1
import ServiceLifecycle
import Synchronization
import WebUI

// MARK: - WebPage
//
// a plain page: the document a route serves, rendered from the request. the
// door is `static` because a scene names a type — the app's route table is a
// list of pages, not a list of instances, and a page that needs per-request
// values reads them off the request it is handed.
//
// a page that needs a knob the app chose (a title, a stylesheet, a locale)
// stores it on the type; a page that needs request state (a render token, the
// path parameters, the session) reads it from `request` or from the `runtime`
// the app hands over.

/// a page a ``WebSceneItem`` serves: one document, rendered per request.
public protocol WebPage: Sendable {
	/// the whole document this page answers `request` with.
	///
	/// `runtime` is the app's own client config for this render: the render
	/// token the server minted, the build stamp, the island capabilities the app
	/// declares. a page folds it into its document (`WebUIDocument`/`HTMLDocument`
	/// take it verbatim) or, for a document that sets its own knobs, merges it —
	/// never drops it, because a page without the render token is a page whose
	/// socket cannot route.
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering
}

// MARK: - stateful scenes
//
// a `StatefulPage` renders a *body*; a scene serves a *document*. the two extra
// facts a scene needs are therefore the document a body is wrapped in and — for
// an app whose state belongs to the process rather than to one tab — the store
// it renders from.

/// a stateful page a scene can construct.
///
/// the one requirement above ``StatefulPage`` is `init()`: a scene names a type,
/// so the app must be able to mint the value the render loop drives.
public protocol SceneStatefulPage: StatefulPage {
	init()
}

/// the store a stateful scene renders from, type-erased.
///
/// ``Store`` is the only conformer: `nil` in a scene means "one store per render
/// session, seeded from `initialState()`", and a store means "the app's own
/// state, shared by every session" — the demo/single-room shape, where two tabs
/// are two views of one model.
public protocol SceneStore: Sendable {}

extension Store: SceneStore {}

/// how a scene turns a rendered body into the document a client receives.
public typealias SceneDocument = @Sendable (String, RuntimeConfig) -> String

/// how a scene turns a rendered **body node** into the document a client
/// receives.
///
/// the node-preserving counterpart of ``SceneDocument``: the render loop hands
/// over the body's `ViewNode`, and the document materializes it inside its own
/// render — the same arena walk a `WebUIDocument`/`HTMLDocument` `@ViewBuilder`
/// body takes — instead of accepting bytes it must re-trust. a page declared
/// this way renders the same bytes as the same page declared the other way: the
/// document is the only variable, and a node materializes to exactly the bytes
/// the string carried.
public typealias ViewSceneDocument = @Sendable (ViewNode, RuntimeConfig) -> any BufferRendering

/// how a scene turns a rendered **body** into the document a client receives.
///
/// the manifest-preserving counterpart of ``SceneDocument`` and the
/// body-preserving twin of ``ViewSceneDocument``: the render loop hands over
/// the bytes it rendered with the manifest the same walk harvested, so the
/// document folds the styles, island mounts and framework markup without
/// re-walking (or scanning) the body it was given — no `Raw` to re-trust.
public typealias RenderedSceneDocument = @Sendable (RenderedBody, RuntimeConfig) -> any BufferRendering

// MARK: - WebSceneItem

/// one entry in a ``WebApp``'s route table.
///
/// every case answers one typed path — the app's scenes are a route table, so the
/// route is part of the scene and not a convention the server has to guess, and
/// the pattern is the same value a link's href derives from.
public enum WebSceneItem: Sendable {
	/// a plain page: it renders its own document.
	case page(any RoutePath.Type, any WebPage.Type)
	/// a stateful page: the app hosts one store + render loop per render
	/// session, and hands the rendered body to `document`.
	case stateful(any RoutePath.Type, any SceneStatefulPage.Type, store: (any SceneStore)?, document: SceneDocument)
	/// a stateful page whose document keeps the body as a `ViewNode`: the same
	/// loop, the same store, and a document that materializes the node instead
	/// of accepting the body's bytes.
	///
	/// the arm ``WebSceneItem/stateful(_:_:store:document:)-(_,_,_,ViewSceneDocument)``
	/// builds. it is a case of its own because a scene row carries one document
	/// value and the two doors are different types — the `String` arm above
	/// stays exactly what it was, so no existing scene changes shape.
	case viewStateful(any RoutePath.Type, any SceneStatefulPage.Type, store: (any SceneStore)?, document: ViewSceneDocument)
	/// a stateful page whose document is handed the rendered body: the same
	/// loop, the same store, and a document that receives the body bytes with
	/// the manifest the render walk harvested.
	///
	/// the arm ``WebSceneItem/rendered(_:_:store:document:)`` builds. the
	/// manifest-preserving door: the document folds what the walk
	/// recorded instead of re-scanning the bytes, and no `Raw` re-trusts the
	/// body. the `String` arm above stays the legacy door.
	case renderedStateful(any RoutePath.Type, any SceneStatefulPage.Type, store: (any SceneStore)?, document: RenderedSceneDocument)
	/// an island-backed page: `island` names the capability the app grants every
	/// page it serves, `page` renders the document that mounts it.
	case island(any RoutePath.Type, any Island.Type, page: any WebPage.Type)
	/// a POST answered by a handler.
	case post(any RoutePath.Type, @Sendable (HTTPRequest) async throws -> HTTPResponse)
	/// a streamed upload: the handler pulls the body as it arrives.
	case upload(any RoutePath.Type, @Sendable (UploadHead, consuming UploadBody) async throws -> HTTPResponse)
	/// a server-sent-event stream.
	case sse(any RoutePath.Type, @Sendable (HTTPRequest) -> AsyncStream<SSEEvent>)
	/// an arbitrary responder at a route, for the app whose route table is a
	/// runtime value rather than a type: one responder per declaration,
	/// answering from the request's own session.
	///
	/// this is the door a host needs — an authenticated host answers each
	/// declaration by resolving the request's cookie and picking that session's
	/// store, which no static `WebPage.Type` can express — and the door a probe
	/// needs for a route that carries response headers or a non-GET method.
	/// `.page`/`.stateful`/`.post`/`.upload` stay the typed spellings; this is
	/// the general one, and it is the only scene that can answer `DELETE`/
	/// `PATCH` or attach headers to a rendered document.
	case responder(_ method: HTTPMethod, _ path: any RoutePath.Type, _ responder: any Responder)
	/// a route table that already exists — the door for a framework-provided
	/// family whose handlers are internal but whose routes are complete.
	///
	/// a chunked-upload family is the motivating case: it spans GET, DELETE and
	/// a streaming `PATCH` with its own byte budget, so no per-route scene can
	/// spell it, and re-implementing it in the caller would fork a framework
	/// contract. the table is adopted verbatim, which is why this is a scene and
	/// not a second server.
	case routes([Route])
	/// declare that this app mounts the durable room services
	/// (`WALThreadPoolService`, `DiskWALStore`, `PresenceBeacon`,
	/// `RoomDirectory`) and the default `room` transport they back. a scene set
	/// without one serves pages and nothing else: no room directory, no WAL, no
	/// beacon, no binary ingress.
	case durable

}

// MARK: - the node-preserving .stateful door

extension WebSceneItem {
	/// a stateful page whose document is handed the body's `ViewNode`.
	///
	/// the additive overload beside the `String` door: same page, same store,
	/// same render loop — the document simply receives the node the loop
	/// rendered rather than its bytes, so a document that takes a typed body
	/// (a `WebUIDocument`/`HTMLDocument` `@ViewBuilder` initializer) keeps the
	/// node all the way in and materializes it once, inside its own render.
	///
	/// the two doors agree on bytes: the same page declared either way renders
	/// the same document, because the body materializes to exactly the bytes the
	/// string door handed over.
	public static func stateful(
		_ path: any RoutePath.Type,
		_ page: any SceneStatefulPage.Type,
		store: (any SceneStore)?,
		document: @escaping ViewSceneDocument
	) -> WebSceneItem {
		.viewStateful(path, page, store: store, document: document)
	}

	/// a stateful page whose document is handed the rendered body and the
	/// manifest the render walk harvested.
	///
	/// the manifest-preserving door beside the `stateful` `String` and
	/// `ViewNode` forms: same page, same store, same render loop — the document
	/// receives the body bytes the loop settled on together with the manifest
	/// that pass's walk recorded, which is what a `WebUIDocument(rendered:)`
	/// document folds. a distinct base name (not a third same-label `stateful`
	/// overload) so a trailing closure's parameter type is never inferred across
	/// an overload set: `{ body, runtime in … rendered: body }` resolves here
	/// directly, and `stateful`'s closures stay unambiguous.
	///
	/// the arm ``WebSceneItem/renderedStateful(_:_:store:document:)`` builds.
	public static func rendered(
		_ path: any RoutePath.Type,
		_ page: any SceneStatefulPage.Type,
		store: (any SceneStore)?,
		document: @escaping RenderedSceneDocument
	) -> WebSceneItem {
		.renderedStateful(path, page, store: store, document: document)
	}
}

// MARK: - WebSceneBuilder

/// the scene list a ``WebApp/body`` builds.
///
/// one builder, not a second view builder: a scene produces routes, and the
/// markup DSL's `ViewBuilder` stays the only thing that produces views.
@resultBuilder public enum WebSceneBuilder {
	public static func buildExpression(_ item: WebSceneItem) -> [WebSceneItem] { [item] }
	public static func buildExpression(_ items: [WebSceneItem]) -> [WebSceneItem] { items }
	public static func buildBlock(_ components: [WebSceneItem]...) -> [WebSceneItem] {
		components.flatMap { $0 }
	}
	public static func buildOptional(_ items: [WebSceneItem]?) -> [WebSceneItem] { items ?? [] }
	public static func buildEither(first component: [WebSceneItem]) -> [WebSceneItem] { component }
	public static func buildEither(second component: [WebSceneItem]) -> [WebSceneItem] { component }
	public static func buildArray(_ components: [[WebSceneItem]]) -> [WebSceneItem] {
		components.flatMap { $0 }
	}
}

// MARK: - WebApp

/// a whole server as one value: the route table, the client config every page
/// carries, and one `ServiceGroup` that runs it.
///
/// ```swift
/// @main struct MyApp: WebApp {
///     var body: [WebSceneItem] {
///         WebSceneItem.page(HomePath.self, HomePage.self)
///         .post(PostPath.pattern) { request in … }
///     }
/// }
/// ```
///
/// `main()` is the only process launch door: it mints the build stamp, builds
/// the router with the render token / island capabilities / build stamp folded
/// into every page's ``RuntimeConfig``, mounts the durable room services only
/// when a scene asks for them (``WebSceneItem/durable``), and runs one
/// `ServiceGroup`. cleanup lives at the end of that group's `run()` — there is
/// no `shutdown()` on this type to call.
public protocol WebApp: Sendable {
	init()
	/// the server's tuning. the default is ``WebUIServerConfig``'s own.
	var configuration: WebUIServerConfig { get }
	/// long-lived services this app runs beside the server — a password work
	/// pool, a revocation bus, a beacon.
	///
	/// they are started and stopped by the same ``run()`` group as the server:
	/// declared before the listener, they are up before it binds and the
	/// group's reverse stop takes the listener down before them, so their
	/// cleanup is the group's: there is no
	/// `shutdown()` to call and no ad-hoc task to cancel by hand. a service with
	/// cleanup work must register a graceful-shutdown handler through
	/// `withGracefulShutdownHandler` — one that registers none leaves the group
	/// waiting for a completion that never arrives, until the finite
	/// ``maximumGracefulShutdownDuration`` bound escalates to cancellation. a
	/// simple periodic task can use ``PeriodicService`` instead of its own loop.
	var extraServices: [any Service] { get }
	/// the finite bound one graceful shutdown may take before ServiceLifecycle
	/// escalates to task cancellation. default 5 s; must be > .zero.
	var maximumGracefulShutdownDuration: Duration { get }
	/// wire something to the server this app just built, before it binds.
	///
	/// the door for an app that has to hand the server's own identity to a
	/// component — a room ingress reporting the request count a stats route
	/// publishes, a publisher that fans out through the socket. it runs once,
	/// after the server exists and before the group starts it, so the wiring is
	/// in place for the first request.
	func configure(server: WebUIServer) async
	@WebSceneBuilder var body: [WebSceneItem] { get }
}

extension WebApp {
	public var configuration: WebUIServerConfig { WebUIServerConfig() }
	/// no extra services by default: an app with nothing to run but the server.
	public var extraServices: [any Service] { [] }
	/// five seconds: one graceful shutdown may take at most five seconds before
	/// ServiceLifecycle escalates to task cancellation.
	public var maximumGracefulShutdownDuration: Duration { .seconds(5) }
	/// nothing to wire by default.
	public func configure(server: WebUIServer) async {}

	/// the room a `.durable` scene mounts when the app does not build its own
	/// ingress.
	///
	/// the name is the string an island's `syncRoom` has to hash: the client
	/// writes it into every WUI2 header, and a frame for another room is
	/// refused rather than folded into this one. an app whose island names a
	/// different room constructs its own ``RoomIngress`` and sets
	/// `configuration.binaryIngress` — `.durable` is the zero-configuration
	/// room, not the only one.
	public static var durableRoomID: String { "app" }

	/// where the durable room services keep their files: a `.webui-rooms`
	/// directory in the working directory, overridable per app.
	public var roomStorageRoot: URL {
		URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
			.appendingPathComponent(".webui-rooms", isDirectory: true)
	}
}

// MARK: - the plan

/// what one ``WebApp`` serves, built before anything binds: the route table, the
/// event router the server dispatches through, the config, the build stamp and
/// the room services a `.durable` scene asked for.
///
/// `package`, not `public`: `main()` is the launch door, and a test drives the
/// same construction through ``WebApp/plan()`` rather than through a second
/// public surface.
package struct WebAppPlan: Sendable {
	package let router: Router
	package let events: EventRouter
	package let configuration: WebUIServerConfig
	package let buildStamp: String
	/// the island names every page's config grants.
	package let capabilities: [String]
	/// the durable room services, in start order. empty unless a scene declared
	/// ``WebSceneItem/durable``.
	package let roomServices: [any Service]
	/// the stateful scene hosts whose observation tables receive the server's
	/// own socket fan-out in ``WebApp/run()``.
	package let observationHosts: [any ObservableSceneHost]
}

/// why a scene could not render.
public enum WebSceneError: Error, CustomStringConvertible {
	/// a stateful scene was rendered outside the server's render pass, so there
	/// is no render context to mint ids or register handlers in.
	case noRenderContext
	/// another pass was already rendering this session's page.
	case renderBusy

	public var description: String {
		switch self {
		case .noRenderContext:
			return "a stateful scene was rendered outside a render pass: serve it through WebApp.main()"
		case .renderBusy:
			return "another render pass is already in flight for this session"
		}
	}
}

// MARK: - the hosted stateful scene

/// one app's stateful scene, type-erased: a body rendered through a per-session
/// render loop and wrapped in the scene's document.
private protocol AnyScenePage: Sendable {
	func page(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering
}

// MARK: - the shared scene-host engine

/// the per-token row table both scene hosts share: one store per render token,
/// bounded at the host's `cap`, oldest row evicted past it.
///
/// reference semantics are the requirement — the store a request took has to
/// be the store the next request for the same token finds — so the table lives
/// behind one `Mutex` and its rows are built by the host's own `make` closure
/// from the token's seeded store.
private final class SceneHostTable<Page: SceneStatefulPage, Row: Sendable>: Sendable {
	private let page: Page
	/// the app's own store, or nil for one store per render session.
	private let shared: Store<Page.State>?
	/// render token → that session's row. one page per token, which is one page
	/// per open document (a reconnect re-presents its token).
	///
	/// the table is bounded: a page load mints a token, so an unbounded table
	/// would keep every document ever served. past the cap the oldest row is
	/// dropped — its token is one the server's own session table has already
	/// evicted, so no frame can reach it again. a token seen again keeps its
	/// place (``BoundedOrderTable/Reinsert/keepPlace``): the row is the session.
	private let live: Mutex<BoundedOrderTable<String, Row>>
	/// builds one row from the store the token resolved to.
	private let make: @Sendable (Store<Page.State>) -> Row

	init(
		page: Page,
		store: Store<Page.State>?,
		cap: Int,
		make: @escaping @Sendable (Store<Page.State>) -> Row
	) {
		self.page = page
		self.shared = store
		self.live = Mutex(BoundedOrderTable(capacity: max(1, cap), reinsert: .keepPlace))
		self.make = make
	}

	/// the row for `token`, minting and inserting one on first sight.
	///
	/// `evicted` is the oldest token the insert dropped, if any — the caller
	/// tears down whatever it kept for that token.
	func row(for token: String) -> (fresh: Row, evicted: String?) {
		let (fresh, evicted) = live.withLock { table -> (Row, String?) in
			// a token this scene already holds keeps its row (and its place in the
			// eviction order — the row IS the session, not a cached page).
			if let existing = table[token] { return (existing, nil) }
			// an unauthenticated scene: the seed carries the token's session key
			// and no identity, which is exactly what `initialState(for:)`'s
			// default reduces to — `initialState()`.
			let store = shared ?? Store(page.initialState(for: seed(for: token)))
			let fresh = make(store)
			let dropped = table.insert(fresh, for: token)
			let evicted = dropped?.key
			return (fresh, evicted)
		}
		return (fresh, evicted)
	}

	/// the anonymous seed one scene render session starts from: the token's
	/// session key, no identity and no roles.
	private func seed(for token: String) -> PageSeed {
		PageSeed(sessionKey: SessionKey(hash: Array(token.utf8)))
	}
}

/// the shared render-settle loop of a scene host: render the page body under a
/// fresh state binding and re-render while a commit raced the pass, bounded by
/// `maxRenderPasses`.
///
/// the contract is ``StatefulPageSession``'s: a pass that a commit raced is
/// rendered again rather than served, so the bytes a client receives always
/// match a committed revision. each pass restarts the session's mint counters
/// (`context.router.begin`), reads the catalog off the state it renders, and
/// hands back the binding and catalog so the caller materializes the body in
/// the same environment.
private enum SceneRenderSettle {
	static func settle<Page: SceneStatefulPage, Value>(
		page: Page,
		store: Store<Page.State>,
		in context: RenderContext,
		maxRenderPasses: Int,
		render: (
			Binding<Page.State>,
			StateBinding<Page.State>,
			RenderContext,
			WebUILocalization?
		) -> Value
	) -> (value: Value, binding: StateBinding<Page.State>, localized: WebUILocalization?) {
		var passes = 0
		while true {
			passes += 1
			// restart the session's mint counters so a re-render of the same page
			// reuses the ids the first pass registered — the same contract the
			// string loop keeps, and what makes a patch routable across passes.
			context.router.begin(context.session)
			let revision = store.revision
			// the catalog is read off the state this pass renders, before the
			// body builds — the first render already speaks the locale.
			let localization = page.localization(for: store.read())
			var pass = context
			if let localization {
				pass.localized = localization
				pass.adopt(localization)
			}
			let binding = StateBinding<Page.State>(
				revision: revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			let state = Binding<Page.State>(
				get: { store.read() },
				set: { next in binding.mutate { $0 = next } }
			)
			let value = render(state, binding, pass, localization)
			if store.revision == revision || passes >= maxRenderPasses {
				return (value, binding, localization)
			}
		}
	}
}

/// one stateful scene's store + loop per render session.
///
/// reference semantics are the requirement — the handler a control registered in
/// pass N must find pass N's baseline in pass N+1 — so this is a final class
/// over the loop table's own lock, and its rows are the loops themselves.
private final class StatefulSceneHost<Page: SceneStatefulPage>: AnyScenePage, ObservableSceneHost, Sendable {
	private struct Row: Sendable {
		let store: Store<Page.State>
		let loop: StatefulPageSession<Page>
	}

	/// how the scene's document answers: the legacy string door or the
	/// rendered-body door (the body bytes plus the walk's manifest).
	private let document: SceneDocumentDoor
	/// render token → that session's store and loop, bounded at the host's cap.
	private let table: SceneHostTable<Page, Row>
	/// the observation table that turns this scene's committed patches into
	/// wire frames; bounded at the scene host's own `cap`.
	private let observation: SceneObservation<Page>

	init(page: Page, store: Store<Page.State>?, door: SceneDocumentDoor, cap: Int) {
		self.document = door
		self.table = SceneHostTable(page: page, store: store, cap: cap) { store in
			Row(store: store, loop: StatefulPageSession(page, store: store))
		}
		self.observation = SceneObservation(capacity: cap)
	}

	/// the legacy string-document host: the document takes the body's bytes.
	convenience init(page: Page, store: Store<Page.State>?, document: @escaping SceneDocument, cap: Int) {
		self.init(page: page, store: store, door: .string(document), cap: cap)
	}

	/// the rendered-body host: the document takes the body bytes with the
	/// manifest the render walk harvested.
	convenience init(page: Page, store: Store<Page.State>?, renderedDocument: @escaping RenderedSceneDocument, cap: Int) {
		self.init(page: page, store: store, door: .rendered(renderedDocument), cap: cap)
	}

	package func attachObservation(_ sink: any SessionPatchSink) {
		observation.attach(sink)
	}

	func page(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		// the render pass the server established: its router and the session the
		// minted token names. without one there is nowhere to register a handler.
		guard let context = RenderContext.current else { throw WebSceneError.noRenderContext }
		let row = row(for: request.renderToken.value)
		// register before the render pass so the baseline patch is observed
		// under this token's subscription.
		observation.register(
			token: request.renderToken.value,
			loop: row.loop,
			store: row.store,
			context: context,
			runtime: runtime,
			door: document
		)
		guard let patch = row.loop.patch(in: context) else {
			throw WebSceneError.renderBusy
		}
		let lastRender = row.loop.lastRender
		let answer = {
			self.document.answer(
				body: patch.html,
				manifest: lastRender?.manifest ?? DocumentManifest(),
				runtime: runtime
			)
		}
		// the page's catalog rides the document's own build too: a document
		// that sets no locale (`WebUIDocument(title:, rendered:)`) still emits
		// `<html lang dir>` from the catalog the loop resolved.
		let html: String
		if let localized = lastRender?.localized {
			html = RenderContext.$documentLocalized.withValue(localized) { answer() }
		} else {
			html = answer()
		}
		return TrustedPage(html: html)
	}

	private func row(for token: String) -> Row {
		let (fresh, evicted) = table.row(for: token)
		if let evicted { observation.remove(token: evicted) }
		return fresh
	}
}

/// one app's stateful scene, type-erased, whose document keeps the body as a
/// `ViewNode`.
///
/// the loop is ``StatefulPageSession``'s shape — render, settle against the
/// store's revision, bounded by `maxRenderPasses` — with one difference: its
/// product is the body's node, not its bytes. that is what a
/// ``ViewSceneDocument`` receives, and it is why this cannot reuse
/// `StatefulPageSession`, whose consumer door (`PagePatch`) is a string.
///
/// the pass a render runs under is returned with the node: the document
/// materializes the body, so the store binding must still be installed while it
/// does — a control that reads the render environment reads it then, not when
/// the arena was built.
private final class ViewStatefulSceneHost<Page: SceneStatefulPage>: AnyScenePage, Sendable {
	/// one render session's store and its render claim.
	///
	/// reference semantics, exactly like the string host's rows: the claim a
	/// request takes has to be visible to the next request for the same token,
	/// and the store is the page instance the two requests share.
	private final class Row: Sendable {
		let store: Store<Page.State>
		/// true while a render for this token is in flight.
		private let rendering = Mutex(false)

		init(store: Store<Page.State>) {
			self.store = store
		}

		/// take the row's render claim, or false when one is already in flight.
		func claim() -> Bool {
			rendering.withLock { busy in
				guard !busy else { return false }
				busy = true
				return true
			}
		}

		func release() {
			rendering.withLock { $0 = false }
		}
	}

	/// one scene render's document, holding the row's claim until the response
	/// that carries it has been rendered.
	///
	/// materializing the body mints component ids in this session, so a second
	/// render must not restart the mint counters underneath the first: the claim
	/// is released when this value is, which is the moment the rendered response
	/// leaves the responder — not when the node was built.
	private final class LeasedPage: BufferRendering {
		private let document: any BufferRendering
		/// the store binding the body rendered under, still in force while the
		/// document materializes the node.
		private let binding: StateBinding<Page.State>
		/// the catalog the page named for the state it rendered, installed for
		/// the materializing walk so the document's body speaks it too.
		private let localized: WebUILocalization?
		private let release: @Sendable () -> Void

		init(
			document: any BufferRendering,
			binding: StateBinding<Page.State>,
			localized: WebUILocalization?,
			release: @escaping @Sendable () -> Void
		) {
			self.document = document
			self.binding = binding
			self.localized = localized
			self.release = release
		}

		func render(into buffer: inout HTMLBuffer) {
			StateRenderScope.$current.withValue(binding) {
				var rendered = HTMLBuffer()
				if let localized {
					RenderContext.$documentLocalized.withValue(localized) {
						document.render(into: &rendered)
					}
				} else {
					document.render(into: &rendered)
				}
				let html = rendered.finish()
				if WebUIServer.pageRegionCount(in: html) > 1 {
					// the document wrapped the loop's already-wrapped body in its
					// own page-region element: drop the outer wrapper, keep one.
					// structural — no second node render (unnamed controls mint
					// fresh ids on a re-walk).
					buffer.append(WebUIServer.strippingDuplicatePageRegion(in: html))
				} else {
					buffer.append(html)
				}
			}
		}

		deinit {
			release()
		}
	}

	private let page: Page
	private let document: ViewSceneDocument
	/// render token → that session's store and claim, bounded at
	/// `WebUIServerConfig.maxSessions` exactly like the string host's table. a
	/// token seen again keeps its row and its place in the eviction order.
	private let table: SceneHostTable<Page, Row>
	/// how many passes one render may spend settling; the same default the
	/// string loop takes.
	private let maxRenderPasses: Int

	init(
		page: Page,
		store: Store<Page.State>?,
		document: @escaping ViewSceneDocument,
		cap: Int,
		maxRenderPasses: Int = 3
	) {
		self.page = page
		self.document = document
		self.table = SceneHostTable(page: page, store: store, cap: cap) { Row(store: $0) }
		self.maxRenderPasses = max(1, maxRenderPasses)
	}

	func page(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		// the render pass the server established: its router and the session the
		// minted token names. without one there is nowhere to register a handler.
		guard let context = RenderContext.current else { throw WebSceneError.noRenderContext }
		let row = row(for: request.renderToken.value)
		guard row.claim() else { throw WebSceneError.renderBusy }
		let rendered = render(row, in: context)
		return LeasedPage(
			document: document(rendered.node, runtime),
			binding: rendered.binding,
			localized: rendered.localized,
			release: { row.release() }
		)
	}

	/// render → revision check → re-render, bounded by `maxRenderPasses`.
	///
	/// the settle contract is ``StatefulPageSession``'s: a pass that a commit
	/// raced is rendered again rather than served, so the bytes a client receives
	/// always match a committed revision. what it answers is the body's node —
	/// and the binding it was built under, so the document can materialize it in
	/// the same environment.
	private func render(
		_ row: Row,
		in context: RenderContext
	) -> (node: ViewNode, binding: StateBinding<Page.State>, localized: WebUILocalization?) {
		let page = self.page
		let settled = SceneRenderSettle.settle(
			page: page,
			store: row.store,
			in: context,
			maxRenderPasses: maxRenderPasses
		) { state, binding, pass, localization in
			StateRenderScope.$current.withValue(binding) {
				RenderContext.$current.withValue(pass) {
					RenderContext.$documentLocalized.withValue(localization) {
						// the body node carries the page region the same way the
						// string loop wraps its bytes: the document that
						// materializes the node receives one region to patch, so a
						// whole-page refresh is a region update, not a reload. a
						// body that already renders the region itself
						// (`.region(WebUIServer.pageRegion)`) is left as it is —
						// one wrapper, never two elements with the same id.
						let body = page.body(state).viewNode
						if body.declaresID(WebUIServer.pageRegion.idToken) { return body }
						return Div(id: WebUIServer.pageRegion) { body }.viewNode
					}
				}
			}
		}
		return (settled.value, settled.binding, settled.localized)
	}

	private func row(for token: String) -> Row {
		table.row(for: token).fresh
	}
}

/// bytes the framework produced, as a ``BufferRendering`` — the seam a scene's
/// document closure returns through.
private struct TrustedPage: BufferRendering {
	let html: String
	func render(into buffer: inout HTMLBuffer) { buffer.append(html) }
}

/// one route answered by a throwing closure: the shape ``Route/init(method:pattern:responder:)``
/// takes, so a page that throws reaches the server's failure answer instead of
/// having its error swallowed by a non-throwing adapter.
private struct SceneResponder: Responder {
	let body: @Sendable (HTTPRequest) async throws -> HTTPResponse
	func respond(to request: HTTPRequest) async throws -> HTTPResponse { try await body(request) }
}

// MARK: - the build stamp

/// the rolling-deploy identity of one build: 12 lowercase hex characters,
/// derived from the client bytes this process serves.
///
/// hashing the assets rather than a timestamp is what makes the stamp mean
/// something: two runs of one build agree (so a restart is not an upgrade), and
/// a deploy that changes one byte of the engine disagrees (so the tabs holding
/// the old bytes are told). the sheet is included because a css-only deploy is
/// exactly the case a cached page keeps painting stale.
public enum BuildStamp {
	/// the stamp for the client bytes this process serves.
	///
	/// the asset list is fixed and ordered — the order is part of the derivation,
	/// which is what makes the digest stable across processes of one build.
	///
	/// WA-05: the retired flat extension asset is gone; the frozen kernel and
	/// the anchor fallback are the minified bytes the server serves, and the
	/// remaining drivers are hashed as their embedded (minified) strings.
	public static func mint() -> String {
		let assets = [
			WebUIAssets.kernel,
			WebUIAssets.anchorFallback,
			WebUIAssets.shell,
			WebUIAssets.surface,
			WebUIAssets.link,
			WebUIAssets.worker,
			WebUIAssets.cssMinified,
		]
		var bytes: [UInt8] = []
		for asset in assets {
			bytes.append(contentsOf: asset.utf8)
			// a separator, so a boundary shift between two assets cannot collide
			// with a byte inside either of them.
			bytes.append(0x0a)
		}
		return String(SHA256Digest.hex(bytes).prefix(12))
	}
}

// MARK: - the handshake

/// the rolling-deploy handshake, as bytes: what a page says when its socket
/// opens, and what the server says back to a page whose build has moved on.
///
/// one frame in each direction, no second handshake: the stamp rides the
/// connection's first frame (there is no earlier one), and the server answers a
/// stale stamp with exactly one upgrade frame on the socket that asked.
package enum BuildStampHandshake {
	/// the stamp a hello frame carries, or nil when `text` is not one.
	///
	/// parsed off the wire rather than through ``WSIncoming``: the hello is a
	/// pre-session frame (it carries no render token), it is additive beside the
	/// event/ping/navigate vocabulary, and a server that does not serve a
	/// `WebApp` must answer it exactly as it answered an unknown type before —
	/// which is what happens when this returns nil.
	package static func helloStamp(in text: String) -> String? {
		// the hot-path guard: this runs before every socket frame's typed parse,
		// and a hello is ~50 bytes. an event frame is parsed only when it could
		// be one — a length bound plus one substring scan, not a second json
		// parse of every click.
		guard text.utf8.count < 160, text.contains("\"hello\"") else { return nil }
		guard case .object(let object) = (try? JSONValue.parse(text)) ?? .null,
			case .string(let type) = object["type"], type == "hello",
			case .string(let stamp) = object["buildStamp"]
		else { return nil }
		return stamp
	}

	/// the frame a stale page receives.
	package static func upgradeFrame(buildStamp: String) -> String {
		JSONValue.object([
			"type": .string("upgrade"),
			"buildStamp": .string(buildStamp),
		]).serialize()
	}
}

// MARK: - the launch door

extension WebApp {
	/// run this app: build the plan, then host it in one `ServiceGroup`.
	///
	/// the cancellation `ServiceGroup.run()` reports is the shutdown a caller
	/// asked for — the listener is already down by the time it lands here — so it
	/// is swallowed, exactly as the reference servers do. everything else
	/// propagates: a bind failure must fail the process.
	public func run() async throws {
		let plan = Self.plan(
			app: self,
			buildStamp: BuildStamp.mint(),
			roomStorageRoot: roomStorageRoot
		)
		let server = WebUIServer(
			router: plan.router,
			eventRouter: plan.events,
			config: plan.configuration,
			buildStamp: plan.buildStamp
		)
		// every stateful scene's observation table receives the server's own
		// socket fan-out, so a committed scene change reaches its tab.
		for host in plan.observationHosts {
			host.attachObservation(server)
		}
		var services: [any Service] = []
		// the app's own wiring exists before the first request: a stats route
		// must read a counter that is already incrementing.
		await configure(server: server)
		// the listener is declared last: the group starts services in
		// declaration order and stops them in reverse, so room and app services
		// are running before the listener binds and the listener is down before
		// a room or pool a request might still use stops.
		services.append(contentsOf: plan.roomServices)
		services.append(contentsOf: extraServices)
		services.append(WebUIServerService(server: server))
		precondition(maximumGracefulShutdownDuration > .zero, "invalid maximum graceful shutdown duration")
		var groupConfig = ServiceGroupConfiguration(
			services: services,
			gracefulShutdownSignals: [.sigterm, .sigint],
			logger: Logger(label: "webui.app")
		)
		groupConfig.maximumGracefulShutdownDuration = maximumGracefulShutdownDuration
		let group = ServiceGroup(configuration: groupConfig)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this: the listener is already down.
		}
	}

	/// the process entry point: `main()` is this call, and this call is the only
	/// door that constructs the services.
	public static func main() async throws {
		try await Self().run()
	}

	/// build everything this app serves, without binding.
	///
	/// `package`: `main()`'s own first step, kept reachable so a test can assert
	/// the router a `WebApp` builds (the render token every page carries, the
	/// capabilities it grants, the stamp it folds in) without a socket.
	package static func plan(
		app: Self,
		buildStamp: String,
		roomStorageRoot: URL
	) -> WebAppPlan {
		let scenes = app.body
		var configuration = app.configuration
		var capabilities: [String] = []
		var durable = false
		for scene in scenes {
			switch scene {
			case .island(_, let island, _) where !capabilities.contains(island.name):
				capabilities.append(island.name)
			case .durable:
				durable = true
			default:
				break
			}
		}
		// a `.durable` scene mounts the four room services and hands the
		// server the transport they back. the ingress is not a `Service` — it
		// has nothing to start — so it rides the configuration, not the group.
		var roomServices: [any Service] = []
		if durable {
			let mount = Self.roomMount(root: roomStorageRoot)
			configuration.binaryIngress = mount.ingress
			roomServices = mount.services
		}
		let built = Self.routes(
			for: scenes,
			stamp: buildStamp,
			capabilities: capabilities,
			configuration: configuration
		)
		return WebAppPlan(
			router: Router { built.routes },
			events: EventRouter(
				maxHandlers: configuration.maxHandlers,
				maxSessions: configuration.maxSessions
			),
			configuration: configuration,
			buildStamp: buildStamp,
			capabilities: capabilities,
			roomServices: roomServices,
			observationHosts: built.hosts
		)
	}

	/// the client config one page render hands its page: this render's token, the
	/// build's stamp, and every capability the app declares.
	package static func runtimeConfig(
		for request: HTTPRequest,
		stamp: String,
		capabilities: [String]
	) -> RuntimeConfig {
		let runtime = RuntimeConfig(renderToken: request.renderToken.value, buildStamp: stamp)
		// an app with no island scene emits no `capabilities` key at all: the
		// meta is the bytes it was before this door existed.
		return capabilities.isEmpty ? runtime : runtime.addingCapabilities(capabilities)
	}

	/// one `Route` per scene, in declaration order.
	private static func routes(
		for scenes: [WebSceneItem],
		stamp: String,
		capabilities: [String],
		configuration: WebUIServerConfig
	) -> (routes: [Route], hosts: [any ObservableSceneHost]) {
		var routes: [Route] = []
		var hosts: [any ObservableSceneHost] = []
		for scene in scenes {
			switch scene {
			case .page(let path, let page), .island(let path, _, let page):
				// an island scene is a page whose island capability the plan
				// grants: same route, same document door.
				routes.append(Route(
					method: .get,
					pattern: path.pattern,
					responder: SceneResponder { request in
						let runtime = Self.runtimeConfig(for: request, stamp: stamp, capabilities: capabilities)
						return HTTPResponse(try page.document(for: request, runtime: runtime).markup)
					}
				))
			case .stateful(let path, let page, let store, let document):
				let host = Self.sceneHost(
					page,
					store: store,
					document: document,
					cap: configuration.maxSessions
				)
				// the host's observation table is attached to the server by `run()`.
				hosts.append(host)
				routes.append(Route(
					method: .get,
					pattern: path.pattern,
					responder: SceneResponder { request in
						let runtime = Self.runtimeConfig(for: request, stamp: stamp, capabilities: capabilities)
						return HTTPResponse(try host.page(for: request, runtime: runtime).markup)
					}
				))
			case .viewStateful(let path, let page, let store, let document):
				// the node-preserving arm: same route, same loop, and a document
				// that receives the body's node instead of its bytes.
				let host = Self.viewSceneHost(
					page,
					store: store,
					document: document,
					cap: configuration.maxSessions
				)
				routes.append(Route(
					method: .get,
					pattern: path.pattern,
					responder: SceneResponder { request in
						let runtime = Self.runtimeConfig(for: request, stamp: stamp, capabilities: capabilities)
						return HTTPResponse(try host.page(for: request, runtime: runtime).markup)
					}
				))
			case .renderedStateful(let path, let page, let store, let document):
				// the rendered-body arm: same route, same loop, same observation,
				// and a document that receives the body bytes with the manifest
				// the render walk harvested.
				let host = Self.renderedSceneHost(
					page,
					store: store,
					document: document,
					cap: configuration.maxSessions
				)
				hosts.append(host)
				routes.append(Route(
					method: .get,
					pattern: path.pattern,
					responder: SceneResponder { request in
						let runtime = Self.runtimeConfig(for: request, stamp: stamp, capabilities: capabilities)
						return HTTPResponse(try host.page(for: request, runtime: runtime).markup)
					}
				))
			case .post(let path, let handler):
				routes.append(Route(
					method: .post,
					pattern: path.pattern,
					responder: SceneResponder { try await handler($0) }
				))
			case .upload(let path, let handler):
				// the route's budget is the host's own request-body budget: an
				// upload that could exceed what the server buffers is a route the
				// server would refuse before the handler ran.
				routes.append(Route.upload(path.pattern, limit: configuration.maxBodyBytes) { head, body in
					try await handler(head, body)
				})
			case .sse(let path, let stream):
				routes.append(Route.get(path.pattern) { request in SSE.response(stream(request)) })
			case .responder(let method, let path, let responder):
				// the general door: the responder owns its method, headers and
				// body, so a host or a probe route is one scene row rather than
				// a second server.
				routes.append(Route(method: method, pattern: path.pattern, responder: responder))
			case .routes(let table):
				// a complete table, adopted verbatim (a chunked-upload family).
				routes.append(contentsOf: table)
			case .durable:
				// a declaration, not a route: the services it asks for are mounted
				// by `plan(_:buildStamp:roomStorageRoot:)`.
				continue
			}
		}
		return (routes, hosts)
	}

	/// mint the type-erased host for one stateful scene.
	private static func sceneHost<Page: SceneStatefulPage>(
		_ page: Page.Type,
		store: (any SceneStore)?,
		document: @escaping SceneDocument,
		cap: Int
	) -> any AnyScenePage & ObservableSceneHost {
		StatefulSceneHost(
			page: page.init(),
			store: store as? Store<Page.State>,
			document: document,
			cap: cap
		)
	}

	/// mint the type-erased host for one rendered-body stateful scene.
	private static func renderedSceneHost<Page: SceneStatefulPage>(
		_ page: Page.Type,
		store: (any SceneStore)?,
		document: @escaping RenderedSceneDocument,
		cap: Int
	) -> any AnyScenePage & ObservableSceneHost {
		StatefulSceneHost(
			page: page.init(),
			store: store as? Store<Page.State>,
			renderedDocument: document,
			cap: cap
		)
	}

	/// mint the type-erased host for one node-preserving stateful scene.
	private static func viewSceneHost<Page: SceneStatefulPage>(
		_ page: Page.Type,
		store: (any SceneStore)?,
		document: @escaping ViewSceneDocument,
		cap: Int
	) -> any AnyScenePage {
		ViewStatefulSceneHost(
			page: page.init(),
			store: store as? Store<Page.State>,
			document: document,
			cap: cap
		)
	}

	/// the durable room services, in start order, and the ingress they back:
	/// the pool the WAL's blocking calls run on, the WAL the rooms persist
	/// through, the beacon that coalesces presence, and the directory that owns
	/// both.
	///
	/// the pool comes first because the store it serves is started behind it,
	/// and a shutdown unwinds the group in reverse — the store's final flush
	/// runs while the pool it dispatches onto is still up.
	private static func roomMount(root: URL) -> (services: [any Service], ingress: RoomIngress) {
		let pool = WALThreadPoolService()
		let store = DiskWALStore(
			configuration: DiskWALStore.Configuration(root: root, executor: pool.executor)
		)
		let backplane = InMemoryPubSubBackplane()
		let presence = PresenceBeacon(backplane: backplane)
		let authorizer = PeerRoomAuthorizer()
		let rooms = RoomDirectory(
			authorizer: authorizer,
			persistence: store,
			backplane: backplane
		)
		let ingress = RoomIngress(
			roomID: Self.durableRoomID,
			rooms: rooms,
			presence: presence,
			authorizer: authorizer
		) { _, _ in
			// the zero-configuration room has no domain projection: the frame is
			// already in the room's log, and the fan-out is the frame itself.
			[]
		}
		return ([pool, store, presence, rooms], ingress)
	}
}
