import Logging
import Synchronization
import WebUI
import WebUIServer
import WebUIAuth
import WebUIDesignSystem

// MARK: - per-session pages
//
// the join `Package.swift` declared and no file used: `WebUIHost -> WebUIState`.
// the host owns one `SessionStores`, and every render pass is handed the store
// of the session that asked for it — so two signed-in people render the same
// page value against two stores, and one's mutation cannot move the other's.
//
// what the host adds above the registry is the *diff*: a `StatefulPageSession`
// per session, kept across passes, because the loop's `RenderBaseline` is the
// only thing that knows what the previous render looked like. the example
// rebuilt the loop on every pass, which is why every one of its patches was a
// full page: a fresh loop has no baseline, so `patch(in:)` answered
// `isFullPage` every time.
//
// makes unrepresentable: "a page ships the whole document for a one-control
// change" — a control's mutation runs through ``PageActions``, which commits
// and then renders the *same* loop in one call, so the bytes a socket receives
// are the ones the differ produced and not a second render's opinion.

// MARK: - what a render pass hands its controls

/// the type-erased shape of ``PageActions``: enough for a task-local to carry
/// one without naming the state it is bound to.
public protocol AnyPageActions: Sendable {
	/// the store's revision when these actions were made.
	var revision: UInt64 { get }
}

/// the door a control uses to mutate the page *and* ship what moved.
///
/// `StateBinding` commits and returns nothing, which is the right shape for a
/// page whose host re-renders it whole. a hosted page over a socket needs the
/// answer to be the patch itself — the server writes the fragments a handler
/// returns to the connection that sent the event, and nothing else — so this
/// value carries both halves: the commit and the render that follows it.
///
/// makes unrepresentable: "a control mutates state and the page never hears
/// about it" — there is no `mutate` without a patch on this door, and no patch
/// without the commit that caused it.
public struct PageActions<State: Sendable>: AnyPageActions, Sendable {
	/// the store's revision when this pass handed the actions out.
	public let revision: UInt64

	private let commit: @Sendable (@Sendable (inout State) -> Void) -> Void
	private let patch: @Sendable () -> [FragmentUpdate]

	public init(
		revision: UInt64,
		commit: @escaping @Sendable (@Sendable (inout State) -> Void) -> Void,
		patch: @escaping @Sendable () -> [FragmentUpdate]
	) {
		self.revision = revision
		self.commit = commit
		self.patch = patch
	}

	/// an event handler that mutates `State` and answers with the bytes the
	/// mutation moved.
	///
	/// the handler is synchronous work on the dispatching task — a store commit
	/// is an `inout` write and a render is a pure function — so it cannot be
	/// cancelled halfway and cannot leave the page half-updated.
	public func handler(_ mutation: @escaping @Sendable (inout State) -> Void) -> OutcomeHandler {
		{ _ in
			commit(mutation)
			return .fragments(patch())
		}
	}

	/// the same door for a handler that needs the event it answers.
	public func handler(
		_ mutation: @escaping @Sendable (EventData, inout State) -> Void
	) -> OutcomeHandler {
		{ event in
			commit { state in mutation(event, &state) }
			return .fragments(patch())
		}
	}
}

/// the actions the current render pass is bound to.
public enum PageScope {
	/// the host's door for the pass in flight, or nil outside a hosted render.
	///
	/// a task-local for the same reason ``StateRenderScope`` is one: the page
	/// body receives its state by value and cannot be handed anything else, so
	/// the pass installs what the body may reach.
	@TaskLocal public static var current: (any AnyPageActions)?

	/// the ambient actions as their concrete state type, or nil when this
	/// render is not bound to a store of that type.
	public static func actions<State: Sendable>(of _: State.Type) -> PageActions<State>? {
		current as? PageActions<State>
	}
}

extension StatefulPage {
	/// the hosted door for this pass's controls — mutate and ship in one call.
	///
	/// nil outside a render the host drove (a bare `.markup`, a test's own
	/// loop), which is what lets a page that also renders standalone degrade
	/// visibly instead of shipping dead controls.
	public var actions: PageActions<State>? {
		PageScope.actions(of: State.self)
	}
}

// MARK: - errors

/// why a hosted render refused to produce a page.
public enum SessionPageError: Error, Sendable {
	/// the session already holds a store of another state type. one session
	/// key, one page: replacing the store would drop a live page's state.
	case stateTypeConflict

	/// another pass was still rendering this page's loop, so this one
	/// coalesced into it and has no bytes of its own.
	case renderBusy
}

// MARK: - the host boundary's seed

extension PageSeed {
	/// the seed one request's principal yields: its session key (the token
	/// hash the session registry is keyed by), its identity id and its roles.
	///
	/// this is the one place `WebUIAuth`'s `AuthContext` becomes the auth-free
	/// ``PageSeed`` — `WebUIServer` never links `WebUIAuth`, so the mapping
	/// lives here at the host boundary.
	public init(from principal: AuthContext) {
		self.init(
			sessionKey: SessionKey(hash: principal.session.tokenHash),
			identityID: principal.identity?.id,
			roles: principal.identity?.roles ?? []
		)
	}

	/// the view-facing principal this seed is for: the same identity id and
	/// roles, as `@Environment(\.principal)` reads them.
	public var principal: PagePrincipal {
		PagePrincipal(identityID: identityID, roles: roles)
	}
}

// MARK: - one session's loop

/// one session's render loop for one page value: the store the host resolved
/// and the loop that remembers what the last render looked like.
///
/// reference semantics are the requirement — the handler a control registers in
/// pass N must find pass N's baseline in pass N+1 — so this is a final class
/// over the loop's own lock, not a value the caller copies.
final class HostedPage<P: StatefulPage>: Sendable {
	let store: Store<P.State>
	private let loop: StatefulPageSession<P>
	/// the last pass's context: its router, its render session and the principal
	/// and locale it rendered under. a refresh outside a request (a background
	/// commit) re-renders through it, so the pass registers its controls on the
	/// same table the socket dispatches through.
	private let lastContext = Mutex<RenderContext?>(nil)
	/// every render session this loop has rendered under. one session can hold
	/// several (a tab each); a refresh fans out to every one of them.
	private let sessions = Mutex<Set<RenderSessionID>>([])

	init(page: P, store: Store<P.State>) {
		self.store = store
		self.loop = StatefulPageSession(page, store: store)
	}

	/// render this pass: the bytes, the revision they were rendered from, and
	/// the manifest the walk harvested.
	///
	/// the actions are installed *inside* the pass, not around it: every render
	/// re-wires the body, so a pass that rendered without them would re-register
	/// every control against the inert fallback — the page would look right and
	/// stop mutating on the next click. that is exactly the bug a
	/// once-installed-on-the-first-render door ships.
	func render(in context: RenderContext) -> PageRender? {
		remember(context)
		return PageScope.$current.withValue(actions(in: context), operation: { loop.render(in: context) })
	}

	/// swap the page value this session's loop renders, keeping its store and
	/// diff baseline.
	func updatePage(_ page: P) {
		loop.updatePage(page)
	}

	/// re-render this session's page under its own router and answer the bytes
	/// that moved — the same diff `patch(in:)` produces, as the fragment updates
	/// a socket takes. a full-page patch becomes the page-region fragment the
	/// loop wrapped it in (or nothing when the body carries no region: a full
	/// reload is the server's answer, not a fragment's).
	func refreshFragments() -> [FragmentUpdate] {
		guard let context = lastContext.withLock({ $0 }) else { return [] }
		guard let patch = PageScope.$current.withValue(actions(in: context), operation: {
			loop.patch(in: context)
		}) else { return [] }
		if patch.isFullPage {
			let region = WebUIServer.pageRegion.idToken
			guard patch.html.contains("id=\"\(region)\"") else { return [] }
			return [FragmentUpdate(id: region, html: patch.html)]
		}
		if patch.fragments.isEmpty, !patch.changedRegions.isEmpty {
			hostLog.warning(
				"""
				webui host: a mutation moved bytes outside every control, so the page \
				cannot be patched (session \(context.session.rawValue), revision \
				\(patch.revision)). give the state-bearing element an id and register \
				its handler with that same id, so the differ has a control to ship.
				"""
			)
		}
		return patch.fragments
	}

	/// the render sessions this loop has rendered under, in first-seen order.
	var renderSessions: [RenderSessionID] {
		sessions.withLock { $0.sorted { $0.rawValue < $1.rawValue } }
	}

	private func remember(_ context: RenderContext) {
		lastContext.withLock { $0 = context }
		_ = sessions.withLock { $0.insert(context.session) }
	}

	/// the fragments a mutation produced, rendered in `context`.
	///
	/// empty when the loop coalesced into a pass already in flight (nil), and
	/// empty when nothing moved at all — a handler that answered without
	/// changing state ships nothing, which is the pre-patch behaviour kept.
	///
	/// the one case worth a warning is a change the *wire* cannot express: the
	/// body's bytes moved but no control did, so the differ answered a full
	/// page. that is a page authoring error — a heading bound to state looks
	/// fine and never updates — and it is logged rather than silently dropped.
	func patchFragments(in context: RenderContext) -> [FragmentUpdate] {
		PageScope.$current.withValue(actions(in: context), operation: {
			guard let patch = loop.patch(in: context) else { return [] }
			if patch.fragments.isEmpty, !patch.changedRegions.isEmpty {
				hostLog.warning(
					"""
					webui host: a mutation moved bytes outside every control, so the page \
					cannot be patched (session \(context.session.rawValue), revision \
					\(patch.revision)). give the state-bearing element an id and register \
					its handler with that same id, so the differ has a control to ship.
					"""
				)
			}
			return patch.fragments
		})
	}

	/// the door this pass hands its controls: the store's commit, and the patch
	/// rendered in this pass's own context.
	///
	/// `revision` is the pass's baseline: a handler whose mutation left the
	/// store where it found it has nothing to ship, so the render is skipped
	/// rather than run to discover the same bytes.
	private func actions(in context: RenderContext) -> PageActions<P.State> {
		let baseline = store.revision
		return PageActions(
			revision: baseline,
			commit: { [store] mutation in _ = store.commit(mutation) },
			patch: { [self] in
				guard store.revision != baseline else { return [] }
				return patchFragments(in: context)
			}
		)
	}
}

/// the host's log line. one label for the target: a socket's patch and a
/// session's reap read as the same component.
private let hostLog = Logger(label: "webui.host")

// MARK: - the session page table

/// what a hosted document builder receives: the rendered body, the render token,
/// the manifest the render walk harvested and the catalog the page named.
public struct HostedDocument: Sendable {
	/// the rendered page body, verbatim. kept as a normal accessor for a
	/// builder that reads the bytes; `renderedBody` is the typed door.
	public let body: String
	/// the render token the socket binds with.
	public let renderToken: RenderToken
	/// the style catalogs, islands and framework markup the render walk harvested.
	public let manifest: DocumentManifest
	/// the catalog the page named for the state it rendered
	/// (`StatefulPage.localization(for:)`), or nil for the ambient one — the
	/// catalog the document renders `<html lang dir>` from when it sets no
	/// locale of its own.
	public let localized: WebUILocalization?

	/// the rendered body as the typed door: the bytes and the manifest the
	/// render walk harvested, in one value.
	///
	/// this is what a `WebUIDocument(rendered:)` builder folds — it carries
	/// the document facts a raw byte string loses. (`UnsafeMarkup.trusted` is
	/// public, so this is a typed wrapper, not a capability.)
	public var renderedBody: RenderedBody {
		RenderedBody(markup: .trusted(body), manifest: manifest)
	}

	public init(
		body: String,
		renderToken: RenderToken,
		manifest: DocumentManifest = DocumentManifest(),
		localized: WebUILocalization? = nil
	) {
		self.body = body
		self.renderToken = renderToken
		self.manifest = manifest
		self.localized = localized
	}
}

/// the per-session render table: one store per session, one loop per session
/// and page, and the router every pass registers into.
///
/// ``events`` is the router the *server* dispatches through. it is handed to
/// the server at construction (`WebUIServer.init(router:eventRouter:…)`), so a
/// control registered in a render pass is reachable by the socket that page
/// opened — the composition the two halves were missing.
///
/// makes unrepresentable: "two sessions render the same store" — the store is
/// resolved by `SessionKey`, and the loop is keyed by it too, so a session's
/// baseline never mixes with another's.
public final class SessionPages: Sendable {
	/// the registry every session's store lives in.
	public let stores: SessionStores

	/// the router a render pass registers into when it runs *outside* a server
	/// pass, and the router a host hands its server so both agree.
	///
	/// a hosted render never installs this router: the server establishes a
	/// ``RenderContext`` for every page request, and that context's router is the
	/// table the socket dispatches through. this one is the fallback for a
	/// render the server is not driving — a test's own loop, a background job, an
	/// embedded channel — which is exactly the case ``render(_:for:document:)``
	/// serves when it finds no pass around it.
	public let events: EventRouter

	private let routers: any SessionRouterTable

	/// the loop per session. one entry per session: a session renders one page
	/// (the registry's own rule), so a second page type is a caller error that
	/// the store's type check already refuses.
	private let live = Mutex<[SessionKey: any AnyHostedPage]>([:])

	public init(
		stores: SessionStores = SessionStores(),
		events: EventRouter,
		routers: any SessionRouterTable
	) {
		self.stores = stores
		self.events = events
		self.routers = routers
	}

	// MARK: declaring

	/// the document a hosted page is wrapped in: the body, the render token and
	/// the manifest the render walk harvested.
	///
	/// a builder that reaches for ``WebUIDocument/init(hosted:title:includeRuntime:)``
	/// keeps the harvested manifest. when the app's styles ride an external theme
	/// sheet, call `themeStylesheet(_:includesAppStyles: true)` on that document:
	/// the page then emits no inline `<style>` block (0 B of harvested app styles)
	/// while the manifest's islands (capability, artifact url,
	/// `'wasm-unsafe-eval'`) and client feature shard still fold. passing an
	/// empty `DocumentManifest()` for a body carrying `data-webui-island`
	/// regions logs a structured warning naming that fix instead of dropping the
	/// island manifest silently.
	public typealias DocumentBuilder = @Sendable (HostedDocument) -> String

	/// the route declaration for `page`: a `Page` that renders the session's
	/// own store, wrapped in a document carrying this pass's render token.
	///
	/// `document` wraps the rendered body in the page a client receives. the
	/// host's default is a plain `HTMLDocument` carrying the render walk's
	/// harvested style catalog — this target owns no design sheet, so a
	/// deployment that ships one passes `WebUIDocument`'s builder here and the
	/// host never learns about it.
	///
	/// a page's style catalogs must be re-declared by the delivered document:
	/// the body's styles are harvested into `HostedDocument.manifest` and never
	/// reach the document unless the builder emits them. a custom builder reads
	/// `doc.manifest.compiledStyles.css` (and the manifest's islands) or the
	/// page ships with every style it declared missing.
	public func page<P: StatefulPage>(
		_ page: P,
		at pattern: PathPattern,
		title: String,
		requiresRole: String? = nil,
		document: DocumentBuilder? = nil
	) -> Page {
		let build = document ?? Self.plainDocument(title: title)
		return Page(pattern: pattern, requiresRole: requiresRole) { request in
			try await self.render(page, for: request, document: build)
		}
	}

	/// the default document: a body, a title, the render token the client
	/// echoes back on its socket, and the harvested style catalog.
	///
	/// the body arrives as a ``RenderedBody`` — the pass's bytes and the
	/// manifest its render walk harvested — and enters the design-system
	/// document through its rendered initializer: no `Raw`, and the manifest's
	/// compiled styles, island mounts and style tokens fold exactly as a typed
	/// body document folds its own walk's facts.
	///
	/// the wrapper is `WebUIServer.pageRegion`, the typed target the server's
	/// in-place `navigate` and whole-page `refresh` patch. the render loop
	/// already wraps every stateful body in that region, so the wrapper is
	/// added here only for a body that carries none (a document builder handed
	/// bare bytes): a delivered page ships exactly one page region, and the
	/// element the page renders and the element the transport addresses are one
	/// declaration, so a hosted page cannot be answered with a full reload
	/// because two files spelled the region differently.
	/// the document is built with `styleSharding` — `.full` by default, so an
	/// existing caller's bytes do not move; `.automatic` prunes the sheet to
	/// the rendered body's classes (plus the engine's vocabulary and the
	/// framework's runtime-state classes) and links that content-addressed
	/// shard alone.
	///
	/// this default builder emits the harvested catalog inline. a page whose
	/// app styles live in an external theme sheet replaces it with a
	/// `DocumentBuilder` over ``WebUIDocument/init(hosted:title:includeRuntime:)``
	/// and `.themeStylesheet(_:includesAppStyles: true)`: that door emits no
	/// inline `<style>` block (0 B of harvested app styles) while the manifest's
	/// islands and features still fold into the page. a hosted body carrying
	/// `data-webui-island` regions while its manifest records no islands has
	/// lost its harvest (an empty `DocumentManifest()`), and the hosted document
	/// build logs a structured warning naming the fix rather than dropping the
	/// island grant silently.
	public static func plainDocument(
		title: String,
		styleSharding: StyleSharding = .full
	) -> DocumentBuilder {
		{ doc in
			var document = WebUIDocument(
				title: title,
				runtimeConfig: RuntimeConfig(renderToken: doc.renderToken.value),
				rendered: Self.regionWrapped(doc)
			).styleSharding(styleSharding)
			if let localized = doc.localized {
				// the page's catalog reaches the document too, so `<html lang dir>`
				// agrees with the body — one call, no second locale on the document.
				document = document.locale(
					localized.locale,
					strings: localized.strings,
					direction: localized.direction
				)
			}
			return document.markup.html
		}
	}

	/// `doc`'s body with the page region around it — unless the body already
	/// renders one (the loop's own wrapper), in which case it passes through:
	/// one wrapper, never a nested second element with the same id.
	private static func regionWrapped(_ doc: HostedDocument) -> RenderedBody {
		doc.renderedBody.inPageRegion()
	}

	// MARK: rendering

	/// render `page` for the session that asked, from that session's store.
	///
	/// the pass: resolve the store (creating it from the page's seed — its
	/// `initialState(for:)` for the request's principal — on first use), take
	/// the session's loop, install the actions a control uses, and let the loop
	/// diff. a first render is a full page by definition; every later pass
	/// ships only what moved.
	///
	/// the context is the ambient one when a server established it for this
	/// request, and the host's own ``events`` router otherwise. one pass, one
	/// router: the server opened `request.renderSession` on the table its socket
	/// dispatches through, so registering anywhere else would ship controls the
	/// transport can never reach. the context carries the request's principal,
	/// so `@Environment(\.principal)` reads it on the first render and on every
	/// patch.
	public func render<P: StatefulPage>(
		_ page: P,
		for request: PageRequest,
		document: DocumentBuilder = SessionPages.plainDocument(title: "WebUI")
	) async throws -> RenderedPage {
		let seed = PageSeed(from: request.principal)
		let key = seed.sessionKey
		let resolution = stores.resolve(for: key) { page.initialState(for: seed) }
		// a reaped store whose session still routes is a leak: the handlers
		// that pass registered hold the store's binding. drop both.
		for evicted in resolution.evicted {
			_ = live.withLock { $0.removeValue(forKey: evicted) }
			await routers.drop(session: evicted)
		}
		guard let store = resolution.store else { throw SessionPageError.stateTypeConflict }

		let loop = hostedPage(for: key, page: page, store: store)
		let context: RenderContext
		if let ambient = RenderContext.current, ambient.session == request.renderSession {
			context = ambient
		} else {
			context = RenderContext(router: events, session: request.renderSession)
		}
		var pass = context
		pass.principal = seed.principal
		guard let patch = loop.render(in: pass) else { throw SessionPageError.renderBusy }

		let hosted = HostedDocument(
			body: patch.html,
			renderToken: request.renderToken,
			manifest: patch.manifest,
			localized: patch.localized
		)
		// the page's catalog rides the builder's own document build too: a custom
		// DocumentBuilder that sets no locale on its `WebUIDocument` still emits
		// `<html lang dir>` from the pass's catalog.
		let markup: String
		if let localized = patch.localized {
			markup = RenderContext.$documentLocalized.withValue(localized) { document(hosted) }
		} else {
			markup = document(hosted)
		}
		// a custom builder that still wraps the loop's body in its own page-region
		// element ships one page-region id, not two.
		let html = WebUIServer.strippingDuplicatePageRegion(in: markup)
		// bind the render token here, not only in the catalog: a caller that
		// bypasses `AuthenticatedCatalog` still lands a live entry in the table
		// the socket dispatches through, so its controls are never silently
		// dead. `RouterTable.bind` is idempotent for the same triple, so the
		// catalog's later bind is harmless.
		await routers.bind(
			context.router,
			session: key,
			renderToken: RenderKey(value: request.renderToken.value)
		)
		return RenderedPage(html: .trusted(html), router: context.router, renderToken: request.renderToken)
	}

	/// the store `session` holds, created from `initial` when it holds none.
	///
	/// the door a test or a background job uses to reach a session's state
	/// through the host — the same registry the render path reads, so a
	/// mutation here is what the next pass renders.
	public func store<State: Sendable>(
		for session: SessionKey,
		initial: @Sendable () -> State
	) async throws -> Store<State> {
		let resolution = stores.resolve(for: session, initial: initial)
		for evicted in resolution.evicted {
			_ = live.withLock { $0.removeValue(forKey: evicted) }
			await routers.drop(session: evicted)
		}
		guard let store = resolution.store else { throw SessionPageError.stateTypeConflict }
		return store
	}

	/// forget a session's loop. called by the host when it ends a session: a
	/// store is dropped by the registry, and the baseline that outlived it must
	/// go with it.
	func forget(_ session: SessionKey) {
		_ = live.withLock { $0.removeValue(forKey: session) }
	}

	// MARK: the per-session fan-out

	/// re-render every live session's page under its own router and answer what
	/// moved, one entry per session that has bytes to ship.
	///
	/// each loop is rendered against its own store and its own baseline, so one
	/// session's change can never appear in another session's diff: the bytes
	/// are computed per session by construction, and a session whose page did
	/// not move is absent from the answer. a loop that is busy (a render in
	/// flight) is skipped rather than awaited — the pass in flight ships its
	/// own bytes.
	public func refreshAll() async -> [(SessionKey, [FragmentUpdate])] {
		let entries = live.withLock { table in
			table.sorted { $0.key.hash.lexicographicallyPrecedes($1.key.hash) }
		}
		var results: [(SessionKey, [FragmentUpdate])] = []
		for (key, page) in entries {
			let fragments = page.refreshFragments()
			guard !fragments.isEmpty else { continue }
			results.append((key, fragments))
		}
		return results
	}

	/// the render sessions a live loop has rendered under, so the host's fan-out
	/// can address each socket that speaks for this session. empty for a session
	/// this table holds no loop for.
	package func renderSessions(for session: SessionKey) -> [RenderSessionID] {
		guard let page = live.withLock({ $0[session] }) else { return [] }
		return page.renderSessions
	}

	// MARK: the loop registry

	private func hostedPage<P: StatefulPage>(
		for key: SessionKey,
		page: P,
		store: Store<P.State>
	) -> HostedPage<P> {
		live.withLock { table in
			if let existing = table[key] as? HostedPage<P>, existing.store === store {
				existing.updatePage(page)
				return existing
			}
			let fresh = HostedPage(page: page, store: store)
			table[key] = fresh
			return fresh
		}
	}
}

/// the type-erased loop a session holds, so one table can carry every page
/// type a host serves.
protocol AnyHostedPage: Sendable {
	/// re-render this loop's session and answer the fragments that moved.
	func refreshFragments() -> [FragmentUpdate]
	/// the render sessions this loop has rendered under.
	var renderSessions: [RenderSessionID] { get }
}
extension HostedPage: AnyHostedPage {}
