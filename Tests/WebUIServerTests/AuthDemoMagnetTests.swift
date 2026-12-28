import Foundation
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost
@testable import WebUIExample

// MARK: - G2-DOGFOOD-AUTH magnet
//
// the auth demo dogfoods the composable host doors: the service it builds
// carries all four security seams, an anonymous page request is answered with
// a `?next=`-preserving redirect, a cookie-less synthetic refresh resolves
// through the demo's own resolver, and the dashboard renders through
// `WebUIDocument(hosted:title:)` with its state seeded from the page seed.
// the LOC measurement (`wc -l Sources/WebUIExample/AuthDemo.swift`) is recorded
// in the slice report rather than asserted here.

@Suite("auth demo magnet")
struct AuthDemoMagnetTests {

	/// one demo over an unstarted pool: `PasswordThreadPoolService` starts no
	/// thread until `run()`, so a test that only builds the service leaks none.
	private func demo(port: Int = 0) throws -> AuthDemo {
		try AuthDemo(
			passwordService: PasswordThreadPoolService(numberOfThreads: 1),
			port: port,
			passkeyRPID: "localhost"
		)
	}

	@Test("the demo's built config carries all four security seams")
	func builtConfigCarriesEverySecuritySeam() async throws {
		let port = try await hostFreePort()
		let service = try demo(port: port).makeService(port: port, maxConnections: 16)

		#expect(service.config.authorizer != nil)
		#expect(service.config.socketObserver != nil)
		#expect(service.config.renderTokenAuthorizer != nil)
		#expect(service.config.requireSessionAtUpgrade)
		#expect(service.config.requireRenderToken)
		#expect(service.config.assets.contains { $0.path == PasskeyRuntime.scriptPath })
	}

	@Test("an anonymous page request is answered with a ?next=-preserving redirect")
	func anonymousPageRequestPreservesNext() async throws {
		let port = try await hostFreePort()
		let service = try demo(port: port).makeService(port: port, maxConnections: 16)

		let response = try await service.host.respond(
			to: HTTPRequest(method: .get, path: "/", query: ["tab": "1"])
		)
		#expect(response.status.code == 303)
		#expect(location(of: response) == "/login?next=%2F%3Ftab%3D1")
		#expect(bodyText(response).isEmpty)
	}

	@Test("a cookie-less synthetic refresh resolves the demo's session")
	func syntheticRefreshResolves() async throws {
		let port = try await hostFreePort()
		let demo = try demo(port: port)
		let login = try await Fixture.logIn(store: demo.store, identityID: AuthDemo.username)
		let synthetic = HTTPRequest(method: .get, path: "/", principal: login.sessionKey)

		let resolved = try #require(try await demo.resolver.principal(for: synthetic))
		#expect(resolved.session.tokenHash == login.session.tokenHash)
		#expect(resolved.identity?.id == AuthDemo.username)
		#expect(resolved.identity?.roles == Set([Role.member, Role.admin]))
	}

	@Test("the dashboard renders through WebUIDocument(hosted:title:) with its seeded principal")
	func hostedDashboardDocumentSeedsFromPrincipal() async throws {
		let port = try await hostFreePort()
		let demo = try demo(port: port)
		let service = demo.makeService(port: port, maxConnections: 16)
		let login = try await Fixture.logIn(store: demo.store, identityID: AuthDemo.username)

		let response = try await service.host.respond(to: Fixture.request("/", cookie: login.cookie))
		#expect(response.status.code == 200)
		let html = bodyText(response)
		#expect(html.contains("<html"))
		#expect(html.contains("signed in as admin"))
		#expect(html.contains("roles: admin, member"))
		#expect(html.contains("data-testid=\"app-session\""))
	}

	@Test("the composed service serves the ceremony routes and the redirect over a real listener")
	func liveServiceServesCeremonyRoutes() async throws {
		let port = try await hostFreePort()
		let demo = try demo(port: port)
		let service = demo.makeService(port: port, maxConnections: 16)
		let task = Task { try await service.run() }
		do {
			try await hostWaitForListening(port: port)

			// the anonymous policy rides the host's catalog; the login page is
			// one of the ceremony routes the composable initializer appended.
			let anonymous = try await hostGet("/", port: port, cookie: nil)
			#expect(anonymous.status == 303)
			#expect(anonymous.location == "/login?next=%2F")

			let loginPage = try await hostGet("/login", port: port, cookie: nil)
			#expect(loginPage.status == 200)
			#expect(loginPage.body.contains("Sign in"))
			#expect(loginPage.body.contains("data-testid=\"login-submit\""))

			task.cancel()
			try await hostRun(bounded: .seconds(10), "the auth demo service to stop") {
				try await task.value
			}
		} catch {
			task.cancel()
			_ = try? await task.value
			throw error
		}
		try await hostAssertClosed(port: port)
	}
}
