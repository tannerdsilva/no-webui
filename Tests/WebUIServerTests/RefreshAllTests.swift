import Foundation
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - the per-session fan-out suite
//
// `SessionPages.refreshAll()` re-renders every live loop against its own store
// and baseline; `AuthenticatedHostService.refreshAllSessions()` pushes each
// session's diff to that session's own sockets. the two facts pinned here:
// each session's diff carries only its own state (no cross-session byte bleed),
// and a session with no socket bound receives nothing.

/// a page whose only state is a number inside a patchable region — the shape a
/// differ can ship as one fragment.
private struct CounterPage: StatefulPage {
	struct State: Sendable {
		var count = 0
	}

	static let inert: OutcomeHandler = { _ in .fragments([]) }

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		let actions = self.actions
		return Div(id: "counter-value", class: "counter") {
			Div {
				Span { Text("\(state.count)") }
			}
			.on(.click, id: "counter-value", outcome: actions?.handler { $0.count += 1 } ?? Self.inert)
			.region(MintedDOMTarget("counter-value"))
		}
	}
}

private func principalRequest(
	token: String,
	identityID: String,
	hashByte: UInt8
) -> PageRequest {
	PageRequest(
		path: "/",
		query: [:],
		principal: AuthContext(session: AuthenticatedSession(
			id: [hashByte],
			tokenHash: [UInt8](repeating: hashByte, count: 32),
			identityID: identityID,
			csrfSeed: [0],
			createdAt: Date(),
			expiresAt: Date().addingTimeInterval(3600),
			lastSeenAt: Date()
		)),
		renderToken: RenderToken(token)
	)
}

private let fragmentOnlyDocument: SessionPages.DocumentBuilder = { doc in doc.body }

@Suite("session refresh fan-out")
struct RefreshAllTests {

	// MARK: - SessionPages.refreshAll

	@Test("refreshAll diffs each session against its own state and baseline")
	func refreshAllIsPerSession() async throws {
		let pages = SessionPages(events: EventRouter(), routers: RouterTable())
		let page = CounterPage()
		let alice = SessionKey(hash: [UInt8](repeating: 1, count: 32))
		let bob = SessionKey(hash: [UInt8](repeating: 2, count: 32))

		_ = try await pages.render(
			page,
			for: principalRequest(token: "tok-alice", identityID: "alice", hashByte: 1),
			document: fragmentOnlyDocument
		)
		_ = try await pages.render(
			page,
			for: principalRequest(token: "tok-bob", identityID: "bob", hashByte: 2),
			document: fragmentOnlyDocument
		)
		let aliceStore = try await pages.store(for: alice) { CounterPage.State() }
		let bobStore = try await pages.store(for: bob) { CounterPage.State() }

		// nothing changed yet: no session has bytes to ship.
		#expect(await pages.refreshAll().isEmpty)

		aliceStore.commit { $0.count = 5 }
		bobStore.commit { $0.count = 3 }
		let diffs = await pages.refreshAll()
		let byKey = Dictionary(uniqueKeysWithValues: diffs.map { ($0.0, $0.1) })

		let aliceHTML = try #require(byKey[alice]).map(\.html).joined()
		let bobHTML = try #require(byKey[bob]).map(\.html).joined()
		#expect(aliceHTML.contains("<span>5</span>"))
		#expect(!aliceHTML.contains("<span>3</span>"), "alice's diff must not carry bob's state")
		#expect(bobHTML.contains("<span>3</span>"))
		#expect(!bobHTML.contains("<span>5</span>"), "bob's diff must not carry alice's state")

		// the baseline advanced: a second pass with no commit ships nothing.
		#expect(await pages.refreshAll().isEmpty)
		// and the loop table kept one loop per session.
		#expect(pages.stores.sessions.count == 2)
	}

	@Test("refreshAll reports the render sessions a loop has rendered under")
	func refreshAllRemembersRenderSessions() async throws {
		let pages = SessionPages(events: EventRouter(), routers: RouterTable())
		let page = CounterPage()
		let alice = SessionKey(hash: [UInt8](repeating: 1, count: 32))

		_ = try await pages.render(
			page,
			for: principalRequest(token: "tok-one", identityID: "alice", hashByte: 1),
			document: fragmentOnlyDocument
		)
		// a second tab of the same session: a second render session on one loop.
		_ = try await pages.render(
			page,
			for: principalRequest(token: "tok-two", identityID: "alice", hashByte: 1),
			document: fragmentOnlyDocument
		)
		let sessions = pages.renderSessions(for: alice).map(\.rawValue)
		#expect(sessions.sorted() == ["tok-one", "tok-two"])
		#expect(pages.renderSessions(for: SessionKey(hash: [9])).isEmpty)
	}

	// MARK: - AuthenticatedHostService.refreshAllSessions

#if !os(Linux)
	@Test("refreshAllSessions pushes each session's diff to its own socket only", .timeLimit(.minutes(1)))
	func refreshAllSessionsFansOutPerSession() async throws {
		let fixture = try await HostedFixture.make()
		let task = try await fixture.start()
		do {
			let alicePage = try await fixture.page()
			#expect(alicePage.status == 200)
			let aliceToken = try await fixture.renderToken()

			let bob = try await Fixture.logIn(store: fixture.store, identityID: "bob")
			let bobPage = try await hostGet("/", port: fixture.port, cookie: bob.cookie)
			#expect(bobPage.status == 200)
			let bobToken = try #require(fixture.table.renderTokens(for: bob.sessionKey).last?.value)
			#expect(aliceToken != bobToken)

			// a third session with a page and no socket: it must receive nothing.
			let carol = try await Fixture.logIn(store: fixture.store, identityID: "carol")
			let carolPage = try await hostGet("/", port: fixture.port, cookie: carol.cookie)
			#expect(carolPage.status == 200)

			let aliceSocket = try HostSocket(port: fixture.port, cookie: fixture.cookie)
			defer { aliceSocket.cancel() }
			let bobSocket = try HostSocket(port: fixture.port, cookie: bob.cookie)
			defer { bobSocket.cancel() }
			try await bindSocket(aliceSocket, token: aliceToken)
			try await bindSocket(bobSocket, token: bobToken)

			let aliceStore = try await fixture.host.store(for: fixture.login.sessionKey) { MemberDashboard.State() }
			let bobStore = try await fixture.host.store(for: bob.sessionKey) { MemberDashboard.State() }
			let carolStore = try await fixture.host.store(for: carol.sessionKey) { MemberDashboard.State() }
			let sessionsBefore = fixture.host.activeSessions.count

			aliceStore.commit { $0.count = 5 }
			bobStore.commit { $0.count = 3 }
			carolStore.commit { $0.count = 7 }

			await fixture.service.refreshAllSessions()

			let aliceFrame = try await aliceSocket.receiveText(bounded: .seconds(5))
			let aliceUpdate = try #require(try wireUpdate(aliceFrame), "expected an update frame; got \(aliceFrame.prefix(120))")
			let aliceHTML = aliceUpdate.fragments.map(\.html).joined()
			#expect(aliceHTML.contains("<span>5</span>"))
			#expect(!aliceHTML.contains("<span>3</span>"), "alice must not receive bob's diff")
			#expect(!aliceHTML.contains("<span>7</span>"), "alice must not receive carol's diff")

			let bobFrame = try await bobSocket.receiveText(bounded: .seconds(5))
			let bobUpdate = try #require(try wireUpdate(bobFrame), "expected an update frame; got \(bobFrame.prefix(120))")
			let bobHTML = bobUpdate.fragments.map(\.html).joined()
			#expect(bobHTML.contains("<span>3</span>"))
			#expect(!bobHTML.contains("<span>5</span>"), "bob must not receive alice's diff")
			#expect(!bobHTML.contains("<span>7</span>"), "bob must not receive carol's diff")

			// carol has no socket; alice's next frame is her own pong, not more data.
			try await aliceSocket.send("{\"type\":\"ping\",\"token\":\"\(aliceToken)\"}")
			let next = try await aliceSocket.receiveText(bounded: .seconds(5))
			#expect(hostFrameType(next) == "pong", "no second frame may arrive; got \(next.prefix(120))")

			// one loop per session, before and after the fan-out.
			#expect(fixture.host.activeSessions.count == sessionsBefore)

			try await fixture.stop(task)
		} catch {
			try? await fixture.stop(task)
			throw error
		}
	}
#endif
}

#if !os(Linux)
/// send a token-bearing ping and wait for its pong, binding the socket to the
/// render session.
private func bindSocket(_ socket: HostSocket, token: String) async throws {
	try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
	let pong = try await socket.receiveText(bounded: .seconds(5))
	#expect(hostFrameType(pong) == "pong", "a bound ping must answer a pong; got \(pong.prefix(120))")
}
#endif
