import Testing
import WebUI

// MARK: - EventRouter frozen API (C1 §3.1) — outcome/fallback doors + localization memory
//
// `begin` resets only; `beginStrict` is the sole admission door. the routing
// table holds the outcome/fallback doors and the per-session localized catalog a
// fragment re-render resumed through `RenderContext.resuming` reads back.

private struct Boom: Error {}

@Suite("EventRouter liveness")
struct EventRouterLivenessTests {

	private func session(_ name: String) -> RenderSessionID { RenderSessionID(name) }

	// MARK: outcome / fallback doors

	@Test("outcome and fallback doors route on the session table")
	func sessionOutcomeAndFallbackDoors() async {
		let router = EventRouter()
		let session = session("i20-session")
		router.begin(session)
		let id = ComponentID(seed: "i20-session-control")
		router.register(
			outcome: { _ in .fragments([FragmentUpdate(id: "hit", html: "one")]) },
			for: id,
			in: session
		)
		let ok = await router.dispatch(EventData(component: id, event: .click), in: session)
		#expect(ok.fragments == [FragmentUpdate(id: "hit", html: "one")])

		let failing = ComponentID(seed: "i20-session-failing")
		router.register(outcome: { _ in throw Boom() }, for: failing, in: session)
		router.register(fallback: { _ in [FragmentUpdate(id: "fb", html: "fallback")] }, for: failing, in: session)
		let failed = await router.dispatch(EventData(component: failing, event: .click), in: session)
		guard case .fail(_, _, let fallback) = failed else {
			Issue.record("expected a fail outcome, got \(failed)")
			return
		}
		#expect(fallback == [FragmentUpdate(id: "fb", html: "fallback")])

		// the token doors register the same table entry through the 8-byte token
		let token = IDToken(seed: "i20-session-token")
		router.register(outcome: { _ in .fragments([FragmentUpdate(id: "tok", html: "token")]) }, for: token, in: session)
		let tokenOutcome = await router.dispatch(EventData(component: ComponentID(token), event: .click), in: session)
		#expect(tokenOutcome.fragments == [FragmentUpdate(id: "tok", html: "token")])
	}

	@Test("outcome and fallback doors route on the host table and token shapes")
	func hostOutcomeAndFallbackDoors() async {
		let router = EventRouter()
		let token = IDToken(seed: "i20-host-token")
		let id = ComponentID(token)
		let registeredOutcome = router.register(outcome: { _ in .fragments([FragmentUpdate(id: "t", html: "token")]) }, for: token)
		#expect(registeredOutcome)
		let outcome = await router.dispatch(EventData(component: id, event: .click))
		#expect(outcome.fragments == [FragmentUpdate(id: "t", html: "token")])

		let failingToken = IDToken(seed: "i20-host-token-fail")
		let registeredFailure = router.register(outcome: { _ in throw Boom() }, for: failingToken)
		let registeredFailureFallback = router.register(fallback: { _ in [FragmentUpdate(id: "tf", html: "token-fallback")] }, for: failingToken)
		#expect(registeredFailure)
		#expect(registeredFailureFallback)
		let failed = await router.dispatch(EventData(component: ComponentID(failingToken), event: .click))
		guard case .fail(_, _, let fallback) = failed else {
			Issue.record("expected a fail outcome, got \(failed)")
			return
		}
		#expect(fallback == [FragmentUpdate(id: "tf", html: "token-fallback")])

		let componentID = ComponentID(seed: "i20-host-component")
		let hostRegistered = router.register(outcome: { _ in .fragments([FragmentUpdate(id: "h", html: "host")]) }, for: componentID)
		let hostFallbackRegistered = router.register(fallback: { _ in [FragmentUpdate(id: "hf", html: "host-fallback")] }, for: componentID)
		#expect(hostRegistered)
		#expect(hostFallbackRegistered)
		let hostOutcome = await router.dispatch(EventData(component: componentID, event: .click))
		#expect(hostOutcome.fragments == [FragmentUpdate(id: "h", html: "host")])
	}

	// MARK: localized memory

	@Test("localized(in:) defaults to english and tracks bindLocalized")
	func localizedDefaultsAndBinds() {
		let router = EventRouter()
		let locale = session("i20-locale")
		#expect(router.localized(in: locale).locale == "en")
		#expect(router.localized(in: locale).direction == .ltr)
		#expect(router.localized(in: locale).strings.theme == "Theme")

		router.bindLocalized(WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl), in: locale)
		#expect(router.localized(in: locale).locale == "ar-SA")
		#expect(router.localized(in: locale).direction == .rtl)
		#expect(router.localized(in: locale).strings.theme == "المظهر")
	}

	@Test("begin keeps the bound catalog; end, sessionClosed and reset drop it")
	func localizedLifecycle() {
		let router = EventRouter()
		let locale = session("i20-locale-life")
		let arabic = WebUILocalization(strings: .arabic, locale: "ar", direction: .rtl)

		router.bindLocalized(arabic, in: locale)
		router.begin(locale)
		#expect(router.localized(in: locale).locale == "ar", "a re-render keeps the page's catalog")

		router.end(locale)
		#expect(router.localized(in: locale).locale == "en", "end drops the session's catalog")

		router.bindLocalized(arabic, in: locale)
		router.sessionClosed(locale)
		#expect(router.localized(in: locale).locale == "en", "sessionClosed drops the session's catalog")

		router.bindLocalized(arabic, in: locale)
		router.reset()
		#expect(router.localized(in: locale).locale == "en", "reset clears every catalog")
	}

	@Test("adopt records the catalog through the router store")
	func adoptRecordsCatalog() {
		let router = EventRouter()
		let locale = session("i20-adopt")
		let context = RenderContext(router: router, session: locale)
		context.adopt(WebUILocalization(strings: .arabic, locale: "ar", direction: .rtl))
		let resumed = RenderContext.resuming(router, session: locale)
		#expect(resumed.localized.locale == "ar")
		#expect(resumed.strings.theme == "المظهر")
	}

	@Test("resuming carries the router-localized environment for the session")
	func resumingCarriesLocalized() {
		let router = EventRouter()
		let locale = session("i20-resume")
		router.bindLocalized(WebUILocalization(strings: .arabic, locale: "ar", direction: .rtl), in: locale)
		let context = RenderContext.resuming(router, session: locale)
		#expect(context.session == locale)
		#expect(context.router === router)
		#expect(context.localized.locale == "ar")
		#expect(context.strings.theme == "المظهر")
		#expect(context.direction == .rtl)

		let fresh = RenderContext.resuming(router, session: session("i20-resume-empty"))
		#expect(fresh.localized.locale == "en")
		#expect(fresh.strings.theme == "Theme")
	}

	@Test("currentStrings prefers documentLocalized, then the current context, then english")
	func currentStringsPrecedence() {
		let router = EventRouter()
		#expect(RenderContext.currentStrings.theme == "Theme")

		let arabicContext = RenderContext(router: router, localized: WebUILocalization(strings: .arabic))
		RenderContext.$current.withValue(arabicContext) {
			#expect(RenderContext.currentStrings.theme == "المظهر")
			RenderContext.$documentLocalized.withValue(WebUILocalization(strings: .english)) {
				#expect(RenderContext.currentStrings.theme == "Theme")
			}
			#expect(RenderContext.currentStrings.theme == "المظهر")
		}
		#expect(RenderContext.currentStrings.theme == "Theme")
	}

	// MARK: liveness (unchanged by the begin sweep deletion)

	@Test("a re-render keeps liveness and ending clears it")
	func livenessSurvivesBeginAndEnd() {
		let router = EventRouter(maxSessions: 4)
		let page = session("i20-live-page")
		router.begin(page)
		router.markLive(page)
		router.begin(page, preservingRegistrations: true)
		#expect(router.isLive(page))
		#expect(router.contains(page))
		router.end(page)
		#expect(!router.contains(page))
		#expect(!router.isLive(page))
	}

	@Test("liveness is per session, not per router")
	func livenessIsPerSession() {
		let router = EventRouter(maxSessions: 8)
		let live = session("i20-live")
		let idle = session("i20-idle")
		router.begin(live)
		router.begin(idle)
		router.markLive(live)
		#expect(router.isLive(live))
		#expect(!router.isLive(idle))
		// marking an unknown session is a no-op rather than a crash
		router.markLive(session("i20-unknown"))
		router.markClosed(session("i20-unknown"))
		#expect(!router.isLive(session("i20-unknown")))
	}

	@Test("the strict door reaps a closed session and never a live one")
	func strictDoorReapsClosedOnly() throws {
		let router = EventRouter(maxSessions: 1)
		let page = session("i20-strict-page")
		try router.beginStrict(page)
		router.markLive(page)
		#expect(throws: WebUIFailure.self) { try router.beginStrict(session("i20-strict-newcomer")) }
		router.markClosed(page)
		try router.beginStrict(session("i20-strict-newcomer"))
		#expect(router.contains(session("i20-strict-newcomer")))
		#expect(!router.contains(page))
		#expect(router.sessionCount == 1)
	}
}
