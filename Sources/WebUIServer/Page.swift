import WebUI
import Synchronization

// MARK: - Stateful page
//
// a page as a pure function of state. the body receives the only state it may
// see, so "a page body reads a mutable global" is unrepresentable: the type
// system carries the state, and the render loop hands it over by value.
//
// the loop itself (``StatefulPageSession``) is the render → revision-check →
// re-render shape: render once, compare the store's revision to the one the pass
// started from, and render again only when a commit raced the pass. that keeps
// the bytes a client receives consistent with a committed revision without
// storing any previous html.

/// a page as a pure function of state.
public protocol StatefulPage: Sendable {
	associatedtype State: Sendable
	associatedtype Body: View

	/// the state a fresh page instance starts from — the host seeds its store
	/// with this, once.
	func initialState() -> State

	/// the state a fresh page instance starts from when the host knows who is
	/// asking. the default forwards to ``initialState()``; a page that seeds
	/// from the principal implements this instead.
	func initialState(for seed: PageSeed) -> State

	/// the localized environment this page renders `state` under, or nil for
	/// the ambient one. the render loop reads it before the body renders — the
	/// default answers nil, so a page with no locale of its own is unchanged.
	func localization(for state: State) -> WebUILocalization?

	/// the page, rendered from `state`.
	///
	/// implement this door, or the binding one — a page implements ONE of the
	/// two, and each has a default that forwards to the other.
	func body(_ state: State) -> Body

	/// the page, rendered from a two-way binding to its state.
	///
	/// the render loop calls THIS door. the default below forwards it to
	/// `body(_ state: State)`, so a page written against the value form compiles
	/// and renders unchanged; a page written against this form is reached here
	/// directly, and `state.name` is a `Binding` to hand a `TextField`.
	func body(_ state: Binding<State>) -> Body
}

/// the re-entrancy sentinel behind ``StatefulPage/body(_:)-(State)``'s read-only
/// fallback.
///
/// a `@TaskLocal` and not actor or global state: the guard is per render tree,
/// so two pages rendering on two tasks never see each other's forwarding.
enum StatefulPageRenderGuard {
	/// true while the value door is forwarding the state it was handed to the
	/// binding door through a read-only binding. a conformer that implements
	/// neither door re-enters the value door with this set — that is the only
	/// way back, and the one case the door fails fast on.
	@TaskLocal static var forwarding = false
}

extension StatefulPage {
	/// the binding door's default: a page that never opted into bindings keeps
	/// rendering from the state the pass read.
	public func body(_ state: Binding<State>) -> Body {
		body(state.wrappedValue)
	}

	/// the value door's default: a page that writes only the binding form is
	/// reached from the value the pass rendered, forwarded to the live binding the
	/// pass installed.
	///
	/// a page that implements the value form never reaches this default — its own
	/// declaration is the witness the loop's call resolves to. outside a
	/// state-bound pass there is no live binding to hand over, so a
	/// binding-only page is given a read-only binding over the state this call
	/// carried and renders from it: a fragment re-render or a bare `.markup`
	/// renders the page instead of trapping. a conformer that implements neither
	/// door fails fast (it has no body at all — the read-only binding forwards
	/// straight back here, which the sentinel catches).
	public func body(_ state: State) -> Body {
		if let live = stateBinding { return body(live) }
		guard !StatefulPageRenderGuard.forwarding else {
			preconditionFailure(
				"\(Self.self) implements neither body(_ state: State) nor body(_ state: Binding<State>): one of the two doors must be implemented."
			)
		}
		return StatefulPageRenderGuard.$forwarding.withValue(true) {
			body(Binding(get: { state }, set: { _ in }))
		}
	}

	/// the store this render is bound to, as a typed door.
	///
	/// nil outside a state-bound render (a fragment re-render, a bare
	/// `.markup`), which is what lets a control's handler degrade loudly instead
	/// of mutating a store nobody observes.
	public var binding: StateBinding<State>? {
		StateRenderScope.binding(of: State.self)
	}

	/// the same door as a SwiftUI ``Binding``, for a body that writes state
	/// directly rather than through the state it was handed.
	///
	/// it is ``Binding/page(_:as:)`` projected onto the whole state (`\.self`), so
	/// the two ways into the store's binding cannot drift.
	///
	/// the spelling is `stateBinding`, not `$state`: swift reserves a `$` prefix
	/// for the members a property wrapper synthesizes, so a hand-written `$state`
	/// is rejected by the compiler ("cannot declare entity named '$state'").
	/// inside the binding body overload the author already holds a
	/// `Binding<State>`, whose own `projectedValue` is the same projection, so the
	/// SwiftUI reading (`state.name` for a control, `state.name.wrappedValue` for
	/// a direct write) is unchanged for the one place a page body writes state.
	public var stateBinding: Binding<State>? {
		Binding.page(\.self, as: State.self)
	}
}

/// a mutation a control may perform. the handler names intent, not markup.
public struct Mutation<State: Sendable>: Sendable {
	public let apply: @Sendable (inout State) -> Void

	public init(_ apply: @escaping @Sendable (inout State) -> Void) {
		self.apply = apply
	}
}

// MARK: - the seed and the page's own catalog

/// who a page's store is seeded for, as the host knows it: auth-free strings.
///
/// the host builds one at its boundary — `WebUIHost` maps its `AuthContext`
/// onto this value — so `WebUIServer` never links `WebUIAuth`. a page that
/// needs its first state to know who is asking reads the seed in
/// ``StatefulPage/initialState(for:)``; a page that does not keeps
/// `initialState()` and inherits the default below.
public struct PageSeed: Sendable {
	/// the session the store belongs to.
	public let sessionKey: SessionKey
	/// the identity the pass renders for, or nil when anonymous.
	public let identityID: String?
	/// the roles the identity carries; empty when anonymous or role-less.
	public let roles: Set<String>

	public init(sessionKey: SessionKey, identityID: String? = nil, roles: Set<String> = []) {
		self.sessionKey = sessionKey
		self.identityID = identityID
		self.roles = roles
	}
}

extension StatefulPage {
	/// the state a fresh session starts from, when the host knows who is asking.
	///
	/// the default ignores the seed and answers ``initialState()``: a page
	/// written against the zero-argument door keeps it, and one that seeds from
	/// the principal overrides this and reads `seed.identityID` / `seed.roles`.
	public func initialState(for seed: PageSeed) -> State { initialState() }

	/// the localized environment this page renders `state` under, or nil for
	/// the ambient one.
	///
	/// the render loop reads the state it is about to render, asks this, and —
	/// when it answers a catalog — installs it before the body renders, so the
	/// *first* render already speaks the locale: `RenderContext.$documentLocalized`
	/// wraps the body walk and the pass's `RenderContext.localized` carries the
	/// same catalog, which is what `WebUIDocument.localizedOverride` and
	/// `RenderContext.currentStrings` both resolve. a page that sets the locale
	/// inside its body is one render behind; this door exists so it need not.
	public func localization(for state: State) -> WebUILocalization? { nil }
}

// MARK: - Renders and patches

/// one render of a page: the bytes, the revision they were rendered from, and
/// whether a commit raced the pass.
///
/// `package`, not `public`: nothing outside this module reads it. the wire door
/// a host drives is ``PagePatch`` — the loop's whole-page render is the settling
/// step that produces it, and the package door keeps a type with no consumer off
/// the frozen surface.
package struct PageRender: Sendable {
	/// the page's html for this revision.
	package let html: String
	/// the revision the bytes were rendered from.
	package let revision: UInt64
	/// how many passes the loop spent settling; 1 when nothing raced.
	package let passes: Int
	/// false when `maxRenderPasses` ran out with the store still moving — the
	/// bytes are honest about a revision, but a newer one already exists.
	package let settled: Bool
	/// per-region hashes of this render, for the next patch's comparison.
	package let digest: RenderDigest
	/// the render walk's harvested document facts (styles, islands, features).
	package let manifest: DocumentManifest
	/// the catalog the page named for the state it rendered
	/// (`StatefulPage.localization(for:)`), or nil for the ambient one — the
	/// catalog the document carries so its `<html lang dir>` agrees with the
	/// body's locale.
	package let localized: WebUILocalization?
}

/// the bytes that moved since a page's previous render: at most one per call.
public struct PagePatch: Sendable {
	/// the page's html at ``revision``.
	///
	/// always the whole page, so a caller whose change ``fragments`` cannot
	/// express (a first render, a value outside every control) has the bytes it
	/// needs without a second render.
	public let html: String
	public let revision: UInt64
	/// region ids whose bytes moved, sorted by id.
	///
	/// the loop's own mark, not the scan: this is the digest the render buffer
	/// recorded, which is one region for the whole body. it stays because a
	/// caller that predates ``fragments`` reads it; the per-control ids that can
	/// actually be patched are ``fragments``'.
	public let changedRegions: [RegionID]
	/// the per-region bytes that moved, in byte order.
	///
	/// one entry per region the session's policy tracks whose bytes moved, and
	/// nothing for a change the wire cannot express: a first render, a value
	/// outside every region (the differ's `residue`), or a region that appeared
	/// or vanished with no tracked ancestor. ``html`` is the answer in every one
	/// of those cases, which is why it is never absent.
	public let fragments: [FragmentUpdate]
	/// true when the whole page must be sent: a first render (there is no
	/// previous render to compare), or a diff the wire cannot express as
	/// fragments. a full-page answer carries `fragments: []`.
	public let isFullPage: Bool
	/// the passes the loop spent settling this patch.
	public let passes: Int
}

// MARK: - The render loop

/// one page instance bound to one store: the loop a host drives.
///
/// `patch(in:)` is what a host calls after an interaction or a background
/// mutation. it renders, diffs the region digest against the previous render,
/// and describes what moved — one patch for one committed revision, no handler
/// authoring a fragment.
///
/// the loop begins the router session itself (restarting its mint counters) on
/// every pass, so a caller must not wrap the call in `EventRouter.begin` and
/// registrations made *outside* a render pass are not preserved — the page body
/// is the only thing that registers, and a re-render re-registers it under the
/// same ids.
public final class StatefulPageSession<Page: StatefulPage>: Sendable {
	public let store: Store<Page.State>
	/// how many render passes the loop may spend settling one render. a mutation
	/// that keeps racing the render (a hot background writer) is bounded here
	/// rather than looping forever; `PageRender.settled` says which happened.
	public let maxRenderPasses: Int
	/// how the loop's fragments are derived and diffed: identity, coverage,
	/// escalation, exclusions and transition flag. fixed at construction, so
	/// the baseline and every diff are derived under one rule.
	public let policy: RegionPolicy

	private struct Loop: Sendable {
		/// the live page value this loop renders. mutable so a host can swap
		/// the declaration (a different captured payload) without dropping the
		/// store or the diff baseline.
		var page: Page
		var previous: PageRender?
		/// what the next patch's fragment diff compares against: one hash per
		/// region plus the residue hash. never the page's bytes — a session's
		/// diff state is 8 bytes per region, which is the whole reason a patch
		/// can be built without keeping the previous page.
		var baseline: RenderBaseline?
		/// true while a pass is settling on some thread. a second caller
		/// coalesces into that pass instead of interlacing with it: two passes
		/// over one session would mint the same component ids twice and register
		/// the second pass's handlers over the first's.
		var rendering = false
		/// callers parked on ``patchWhenIdle(in:)`` waiting for the pass in
		/// flight to release its claim, keyed by registration order.
		var waiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
		/// the next waiter id, monotonic so two waiters cannot collide.
		var nextWaiter: UInt64 = 0
	}

	private let loop: Mutex<Loop>

	/// the coarse mark the render buffer records around the whole body.
	///
	/// it is not the wire's region set: ``patch(in:)`` derives regions from the
	/// finished bytes under ``policy``. this mark is what
	/// ``PagePatch/changedRegions`` reports, kept for a caller written against
	/// the digest the buffer records.
	private static var bodyRegion: RegionID { RegionID(seed: "body") }

	/// the page-region wrapper every rendered body carries: the element a
	/// whole-page refresh patches in place (`WebUIServer.pageRegion`).
	private static var pageRegionOpen: String { "<div id=\"\(WebUIServer.pageRegion.idToken)\">" }
	private static var pageRegionClose: String { "</div>" }

	/// whether `html` already renders the page region, so the loop's own
	/// wrapper is not nested inside a second element of the same id.
	private static func carriesPageRegion(_ html: String) -> Bool {
		html.contains("id=\"\(WebUIServer.pageRegion.idToken)\"")
	}

	/// the bytes the loop diffs: the body it rendered, without the page-region
	/// wrapper the loop put around it.
	///
	/// the wrapper is the transport's container, not a content region: under
	/// the default coarse coverage an outer tracked region swallows every
	/// change inside it, so a loop that diffed its own wrapper would answer
	/// every control's change with the whole page region. the region itself is
	/// patched at document level (`plainDocument`, the server's `refresh` and
	/// `navigate` answers), never from inside itself — so the loop's diff is
	/// over what the page rendered.
	private static func diffMarkup(_ html: String) -> String {
		guard html.hasPrefix(pageRegionOpen), html.hasSuffix(pageRegionClose),
			html.count > pageRegionOpen.count + pageRegionClose.count
		else { return html }
		return String(html.dropFirst(pageRegionOpen.count).dropLast(pageRegionClose.count))
	}

	public init(
		_ page: Page,
		store: Store<Page.State>,
		maxRenderPasses: Int = 3,
		policy: RegionPolicy = .default
	) {
		self.loop = Mutex(Loop(page: page))
		self.store = store
		self.maxRenderPasses = maxRenderPasses
		self.policy = policy
	}

	/// the page value this loop currently renders.
	public var page: Page {
		loop.withLock { $0.page }
	}

	/// swap the page declaration this loop renders, keeping the store and the
	/// diff baseline. the next pass reads the new value; nothing about
	/// `previous` or `baseline` is reset.
	public func updatePage(_ next: Page) {
		loop.withLock { $0.page = next }
	}

	/// a session whose store is seeded from ``StatefulPage/initialState()``.
	public convenience init(
		_ page: Page,
		maxRenderPasses: Int = 3,
		policy: RegionPolicy = .default
	) {
		self.init(
			page, store: Store(page.initialState()),
			maxRenderPasses: maxRenderPasses, policy: policy)
	}

	/// the most recent render this loop produced.
	package var lastRender: PageRender? {
		loop.withLock { $0.previous }
	}

	/// render the page, settling against the store's revision.
	///
	/// returns nil when another thread is already rendering this page. that is
	/// coalescing, not a failure: the pass in flight re-reads the revision after
	/// rendering (the settle loop), so the bytes it produces already include this
	/// caller's commit and there is nothing for a second pass to add.
	///
	/// `package`: the consumer-facing door is ``patch(in:)``, which carries the
	/// same bytes plus the fragments. this one exists for the settling step and
	/// for a caller inside the package that only wants the render.
	@discardableResult
	package func render(in context: RenderContext) -> PageRender? {
		guard claimRender() else { return nil }
		let rendered = renderSettled(in: context)
		// the same scan a patch takes, so "the last render" means one thing
		// whichever door produced it: a render followed by a patch diffs against
		// this render, not against nothing.
		let baseline = RenderSnapshot.derived(fromMarkup: Self.diffMarkup(rendered.html), policy: policy).baseline
		finishRender { state in
			state.previous = rendered
			state.baseline = baseline
		}
		return rendered
	}

	/// render the page and describe what moved since the previous render.
	///
	/// one call, one patch: the loop renders at most `maxRenderPasses` times to
	/// settle, then derives the page's regions from the finished bytes under
	/// ``policy`` and diffs them against the baseline this session keeps. the
	/// default policy tracks elements whose `id` is a token spelling — the same
	/// scan the server runs — so a region's change ships as that region's bytes
	/// and nothing else. nil when another pass is already in flight — see
	/// ``render(in:)``.
	@discardableResult
	public func patch(in context: RenderContext) -> PagePatch? {
		guard claimRender() else { return nil }
		let (before, prior) = loop.withLock { ($0.previous, $0.baseline) }
		let rendered = renderSettled(in: context)
		let snapshot = RenderSnapshot.derived(fromMarkup: Self.diffMarkup(rendered.html), policy: policy)
		let moved = RenderDiffer(previous: prior, policy: policy).patch(snapshot)
		finishRender { state in
			state.previous = rendered
			state.baseline = snapshot.baseline
		}
		return PagePatch(
			html: rendered.html,
			revision: rendered.revision,
			changedRegions: Self.changed(from: before?.digest, to: rendered.digest),
			fragments: moved.isFullPage ? [] : moved.changed,
			isFullPage: before == nil || moved.isFullPage,
			passes: rendered.passes
		)
	}

	/// render and describe what moved, waiting for a pass in flight to release
	/// its claim instead of coalescing into it.
	///
	/// `patch(in:)` answers nil to a caller that arrived mid-render, because the
	/// pass in flight will re-read the revision and ship the newer state. a
	/// caller that must *itself* deliver the bytes — the scene observation's
	/// busy path — has no pass to lean on, so it parks on a continuation the
	/// loop resumes when the claim is released, and then patches. no polling and
	/// no `Task.yield()` spin: the waiter is woken by the release, once per
	/// release, and a waiter that loses the claim to a sibling re-parks.
	///
	/// returns nil only for a task cancelled while waiting (the observation's
	/// task is never cancelled by its owner, so this is the shutdown door).
	public func patchWhenIdle(in context: RenderContext) async -> PagePatch? {
		while true {
			if Task.isCancelled { return nil }
			if let patch = patch(in: context) { return patch }
			await waitForRenderRelease()
		}
	}

	/// suspend until the in-flight render releases its claim.
	///
	/// the registration is atomic with the busy check under the loop's lock: a
	/// release that landed between `patch(in:)` answering nil and this call is
	/// seen as "not rendering" and woken immediately rather than parked forever.
	private func waitForRenderRelease() async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let alreadyIdle = loop.withLock { state -> Bool in
				guard state.rendering else { return true }
				let id = state.nextWaiter
				state.nextWaiter &+= 1
				state.waiters[id] = continuation
				return false
			}
			if alreadyIdle { continuation.resume() }
		}
	}

	/// store the finished pass, release the render claim and wake every waiter.
	///
	/// resuming runs after the lock is released: a woken waiter re-enters
	/// `patch(in:)` on another thread and takes the lock itself.
	private func finishRender(_ store: (inout Loop) -> Void) {
		let waiters = loop.withLock { state -> [CheckedContinuation<Void, Never>] in
			store(&state)
			state.rendering = false
			let pending = Array(state.waiters.values)
			state.waiters.removeAll()
			return pending
		}
		for waiter in waiters { waiter.resume() }
	}

	/// take the loop's render claim, or false when one is already in flight.
	///
	/// the claim is taken *before* the render and released *after* the pass is
	/// stored, so a mutation that arrives mid-render either coalesces here or is
	/// caught by the settle loop's revision check — never interlaced.
	private func claimRender() -> Bool {
		loop.withLock { state in
			guard !state.rendering else { return false }
			state.rendering = true
			return true
		}
	}

	// MARK: the loop

	/// render → revision check → re-render, bounded by `maxRenderPasses`.
	private func renderSettled(in context: RenderContext) -> PageRender {
		// one local: the closures below are `@Sendable` and escaping, so they
		// capture the store itself rather than reaching for `self.store`.
		let store = self.store
		var passes = 0
		while true {
			passes += 1
			// read the live page each pass: a host may swap the declaration
			// between renders without dropping the store or the baseline.
			let page = self.page
			// restart the session's mint counters so a re-render of the same page
			// reuses the ids the first pass registered. that is what keeps a
			// patch's controls routing to the handlers the page built, and it is
			// why one click is one patch rather than a re-registration storm.
			context.router.begin(context.session)
			let revision = store.revision
			// the state this pass is about to render: the page's own catalog is
			// read off it *before* the body renders, so the first render already
			// speaks the locale instead of the one after it.
			let state = store.read()
			let localization = page.localization(for: state)
			// the pass's context, carrying the catalog and the principal the
			// session renders under. recorded on the router store too, so a
			// fragment render resumed later reads them back.
			var pass = context
			if let localization {
				pass.localized = localization
				pass.adopt(localization)
			}
			pass.adopt(principal: pass.principal)
			// the pass's binding carries a reader as well as the writer: a
			// projected `state.field` getter reads the store's committed state,
			// and its setter is a key-path write through the store's own commit
			// door, so a control cannot write a stale copy of the fields it does
			// not name.
			let scope = StateBinding(
				revision: revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			let binding = Binding<Page.State>(
				get: { store.read() },
				set: { next in scope.mutate { $0 = next } }
			)
			// the body renders into its own buffer first: the page region wraps
			// it unless the page already renders one, and a wrapper cannot be
			// prepended to bytes already written.
			var body = HTMLBuffer()
			var manifest: DocumentManifest? = DocumentManifest()
			StateRenderScope.$current.withValue(scope) {
				RenderContext.$current.withValue(pass) {
					if let localization {
						// the document-level catalog: `currentStrings` reads it
						// first, so a component in the body speaks it on this pass.
						RenderContext.$documentLocalized.withValue(localization) {
							page.body(binding).viewNode.render(into: &body, harvesting: &manifest)
						}
					} else {
						page.body(binding).viewNode.render(into: &body, harvesting: &manifest)
					}
				}
			}
			let renderedBody = body.finish()
			var buffer = HTMLBuffer()
			let mark = buffer.beginRegion(Self.bodyRegion)
			if Self.carriesPageRegion(renderedBody) {
				buffer.append(renderedBody)
			} else {
				buffer.append(Self.pageRegionOpen + renderedBody + Self.pageRegionClose)
			}
			buffer.endRegion(Self.bodyRegion, from: mark)
			let rendered = PageRender(
				html: buffer.finish(),
				revision: revision,
				passes: passes,
				settled: store.revision == revision,
				digest: buffer.renderDigest,
				manifest: manifest ?? DocumentManifest(),
				localized: localization
			)
			if rendered.settled || passes >= maxRenderPasses {
				return rendered
			}
		}
	}

	/// region ids whose hash moved between two renders, sorted for determinism.
	private static func changed(from before: RenderDigest?, to after: RenderDigest) -> [RegionID] {
		guard let before else { return [] }
		var moved: [RegionID] = []
		for (id, hash) in after.regions where before.regions[id] != hash {
			moved.append(id)
		}
		for id in before.regions.keys where after.regions[id] == nil {
			moved.append(id)
		}
		return moved.sorted { $0.rawValue < $1.rawValue }
	}
}
