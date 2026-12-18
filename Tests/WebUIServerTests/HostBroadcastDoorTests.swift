import Foundation
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - W3-I20: the host doors
//
// C3 §2.13 gives the host three doors — `activeSessions` on `AuthenticatedHost`,
// `broadcast(_ patches:)` and `refresh(session:)` on `AuthenticatedHostService`
// — and C7 §2.10 wires `requireSessionAtUpgrade = true` into the primary
// initializer. this suite drives each door against the real composition:
// the session key order is `SessionStores.sessions`'s implementation order,
// broadcast reaches every connected socket, refresh re-renders one session and
// fans the diff out to that session's socket only, and `/ws` is gated at accept
// time (anonymous → 403, cookie → 101).

#if !os(Linux)

// MARK: - the raw upgrade probe

/// send a raw `/ws` upgrade request (with an optional cookie) and return the
/// response head — the way the accept-time gate reports 403 versus 101.
func hostRawUpgradeHead(port: Int, cookie: String?) async throws -> String {
	let probe = try await BinaryProbe.connect(port: port)
	do {
		var lines = [
			"GET /ws HTTP/1.1",
			"Host: 127.0.0.1:\(port)",
			"Upgrade: websocket",
			"Connection: Upgrade",
			"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
			"Sec-WebSocket-Version: 13",
		]
		if let cookie {
			lines.append("Cookie: auth=\(cookie)")
		}
		lines.append("")
		lines.append("")
		try await probe.write(Array(lines.joined(separator: "\r\n").utf8))
		var end = -1
		try await pollBinary("the upgrade response head") {
			end = BinaryProbe.headEnd(in: probe.received)
			return end >= 0
		}
		let head = String(decoding: probe.received[..<end], as: UTF8.self)
		await probe.shut()
		return head
	} catch {
		await probe.shut()
		throw error
	}
}

/// send a token-bearing ping on `socket` and wait for its pong, so the socket
/// is bound to the render session before any fan-out is asserted.
private func bindHostSocket(_ socket: HostSocket, token: String) async throws {
	try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
	let pong = try await socket.receiveText(bounded: .seconds(5))
	#expect(hostFrameType(pong) == "pong", "a bound ping must answer a pong; got \(pong.prefix(120))")
}

private func hostFrameObject(_ frame: String) -> [String: Any]? {
	guard let data = frame.data(using: .utf8),
		let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
	else { return nil }
	return object
}

func hostFrameType(_ frame: String) -> String? {
	hostFrameObject(frame)?["type"] as? String
}

private func hostFrameFragments(_ frame: String) -> [[String: Any]] {
	hostFrameObject(frame)?["fragments"] as? [[String: Any]] ?? []
}

/// resolves the cookie a page request carries, and — on the server's refresh
/// re-render request, which carries the remembered `SessionKey` stamped on
/// `request.principal` and no cookie — maps that key back through the store.
private struct StampedPrincipalResolver: PrincipalResolver {
	let base: CookieSessionResolver
	let store: InMemoryAuthSessionStore

	func principal(for request: HTTPRequest) async throws -> AuthContext? {
		if let viaCookie = try await base.principal(for: request) { return viaCookie }
		guard let stamped = request.principal else { return nil }
		guard let session = try await store.find(tokenHash: stamped.hash) else { return nil }
		return AuthContext(session: session, identity: Identity(id: session.identityID))
	}
}

/// a hosted fixture whose resolver also answers the server's stamped refresh
/// request, so `refresh(session:)` reaches a real re-render of the session's
/// page instead of degrading to the anonymous redirect.
private func stampedRefreshFixture(portBase: Int) async throws -> HostedFixture {
	let port = try await hostFreePort(base: portBase)
	let store = InMemoryAuthSessionStore()
	let table = RouterTable()
	let bus = SocketRevocationBus()
	let cookieResolver = CookieSessionResolver(store: store)
	let resolver = StampedPrincipalResolver(base: cookieResolver, store: store)
	let login = try await Fixture.logIn(store: store, identityID: "alice")
	let service = AuthenticatedHostService(
		resolver: resolver,
		routers: table,
		revocation: bus,
		sessions: cookieResolver,
		loginPath: "/login",
		secureCookies: false,
		config: WebUIServerConfig(
			host: "127.0.0.1",
			port: port,
			requireRenderToken: true
		),
		logger: hostedTestLogger
	) { pages in
		[pages.page(MemberDashboard(), at: "/", title: "Member Dashboard")]
	}
	return HostedFixture(
		service: service,
		store: store,
		table: table,
		bus: bus,
		login: login,
		port: port
	)
}

@Suite("host broadcast doors", .serialized)
struct HostBroadcastDoorTests {

	// MARK: 1. activeSessions

	@Test("activeSessions returns the store keys in the SessionStores order")
	func activeSessionsReturnsStoreKeysInFrozenOrder() async throws {
		let table = RouterTable()
		let host = AuthenticatedHost(
			resolver: FixedResolver(fixed: nil),
			catalog: StaticCatalog(pages: [:]),
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: NoopRevocation(),
			pages: SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		)
		#expect(host.activeSessions.isEmpty)

		// inserted out of order: the door must answer `SessionStores.sessions`'s
		// lexicographic key-hash order, not insertion order.
		for hash in [[UInt8]([0x03]), [0x01], [0x02]] {
			_ = try await host.store(for: SessionKey(hash: hash)) { MemberDashboard.State() }
		}

		#expect(host.activeSessions == host.stores.sessions)
		#expect(host.activeSessions.map(\.hash) == [[0x01], [0x02], [0x03]])

		host.stores.remove(SessionKey(hash: [0x02]))
		#expect(host.activeSessions.map(\.hash) == [[0x01], [0x03]])
	}

	// MARK: 2. the accept-time gate

	@Test("the primary init sets requireSessionAtUpgrade and gates /ws at accept time")
	func primaryInitGatesUpgradeAtAcceptTime() async throws {
		let fixture = try await HostedFixture.make(portBase: 61_000)
		#expect(WebUIServerConfig().requireSessionAtUpgrade == false)
		#expect(fixture.service.config.requireSessionAtUpgrade, "the primary init turns the accept-time gate on")

		let task = try await fixture.start()
		do {
			let anonymous = try await hostRawUpgradeHead(port: fixture.port, cookie: nil)
			#expect(
				anonymous.hasPrefix("HTTP/1.1 403"),
				"an anonymous upgrade is refused at accept time; got: \(anonymous)"
			)

			let authenticated = try await hostRawUpgradeHead(port: fixture.port, cookie: fixture.cookie)
			#expect(
				authenticated.hasPrefix("HTTP/1.1 101"),
				"a cookie-authenticated upgrade opens the socket; got: \(authenticated)"
			)

			try await fixture.stop(task)
		} catch {
			try? await fixture.stop(task)
			throw error
		}
	}

	// MARK: 3. broadcast

	@Test("broadcast(_ patches:) reaches every connected socket")
	func broadcastReachesEveryConnectedSocket() async throws {
		let fixture = try await HostedFixture.make(portBase: 61_200)
		let task = try await fixture.start()
		do {
			let served = try await fixture.page()
			#expect(served.status == 200)
			let aliceToken = try await fixture.renderToken()

			// a second session proves the door is not scoped to one page.
			let bob = try await Fixture.logIn(store: fixture.store, identityID: "bob")
			let bobPage = try await hostGet("/", port: fixture.port, cookie: bob.cookie)
			#expect(bobPage.status == 200)
			let bobToken = try #require(fixture.table.renderTokens(for: bob.sessionKey).last?.value)

			let aliceSocket = try HostSocket(port: fixture.port, cookie: fixture.cookie)
			defer { aliceSocket.cancel() }
			let bobSocket = try HostSocket(port: fixture.port, cookie: bob.cookie)
			defer { bobSocket.cancel() }
			try await bindHostSocket(aliceSocket, token: aliceToken)
			try await bindHostSocket(bobSocket, token: bobToken)

			let target = RegionID(seed: "tick").rawValue
			await fixture.service.broadcast([FragmentPatch.text(targetToken: target, value: "both")])

			for (label, socket) in [("alice", aliceSocket), ("bob", bobSocket)] {
				let frame = try await socket.receiveText(bounded: .seconds(5))
				#expect(hostFrameType(frame) == "update", "\(label): got \(frame.prefix(120))")
				let shipped = hostFrameFragments(frame)
				#expect(shipped.count == 1, "\(label): got \(shipped)")
				#expect(shipped.first?["id"] as? String == target, "\(label): got \(shipped)")
				#expect(shipped.first?["op"] as? String == "text", "\(label): got \(shipped)")
				#expect(shipped.first?["text"] as? String == "both", "\(label): got \(shipped)")
			}

			try await fixture.stop(task)
		} catch {
			try? await fixture.stop(task)
			throw error
		}
	}

	// MARK: 4. refresh

	@Test("refresh(session:) re-renders and fans the diff to that session's socket only")
	func refreshFansOutToItsSessionOnly() async throws {
		let fixture = try await stampedRefreshFixture(portBase: 61_400)
		let task = try await fixture.start()
		do {
			let alicePage = try await fixture.page()
			#expect(alicePage.status == 200)
			let aliceToken = try await fixture.renderToken()

			let bob = try await Fixture.logIn(store: fixture.store, identityID: "bob")
			let bobPage = try await hostGet("/", port: fixture.port, cookie: bob.cookie)
			#expect(bobPage.status == 200)
			let bobToken = try #require(fixture.table.renderTokens(for: bob.sessionKey).last?.value)
			#expect(bobToken != aliceToken)

			let aliceSocket = try HostSocket(port: fixture.port, cookie: fixture.cookie)
			defer { aliceSocket.cancel() }
			let bobSocket = try HostSocket(port: fixture.port, cookie: bob.cookie)
			defer { bobSocket.cancel() }
			try await bindHostSocket(aliceSocket, token: aliceToken)
			try await bindHostSocket(bobSocket, token: bobToken)

			let store = try await fixture.host.store(for: fixture.login.sessionKey) { MemberDashboard.State() }
			store.commit { $0.count = 5 }

			await fixture.service.refresh(session: RenderSessionID(aliceToken))

			let frame = try await aliceSocket.receiveText(bounded: .seconds(5))
			let update = try #require(try wireUpdate(frame), "expected an update frame; got \(frame.prefix(120))")
			#expect(update.fragments.count == 1)
			// the server diffs the document, whose outer page region wraps the
			// control, so the coarse contract ships the page region carrying the
			// re-rendered body with the new value.
			#expect(update.fragments.first?.id == WebUIServer.pageRegion.idToken)
			#expect(update.fragments.first?.html.contains("<span>5</span>") == true)

			// bob's socket received nothing: its next frame is its own pong.
			try await bobSocket.send("{\"type\":\"ping\",\"token\":\"\(bobToken)\"}")
			let bobFrame = try await bobSocket.receiveText(bounded: .seconds(5))
			#expect(
				hostFrameType(bobFrame) == "pong",
				"refresh for alice's session must not reach bob's socket; got \(bobFrame.prefix(120))"
			)

			try await fixture.stop(task)
		} catch {
			try? await fixture.stop(task)
			throw error
		}
	}
}

#endif
