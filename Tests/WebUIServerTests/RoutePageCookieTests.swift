import Testing
import WebUI
import WebUIServer

// MARK: - Route.page headers and cookies
//
// the page door answers headers verbatim and asks the cookies closure for the
// session's `Set-Cookie` values; both default to empty, so an existing call site
// answers the same bytes.

@Suite("route page cookie door")
struct RoutePageCookieTests {

	private func probeBody() -> some View {
		Div { Text("page") }
	}

	private static let sessionCookie = HTTPCookie(
		name: "sid",
		value: "abc123",
		attributes: HTTPCookie.Attributes(path: "/", httpOnly: true, sameSite: .lax)
	)

	@Test("a sync Route.page answers its headers and cookies")
	func syncPageAnswersHeadersAndCookies() async throws {
		let router = Router {
			Route.page(
				"/with",
				headers: ["X-Probe": "yes", "Cache-Control": "no-store"],
				cookies: { _ in [Self.sessionCookie] }
			) { _ in probeBody() }
		}
		let response = try await router.respond(to: HTTPRequest(method: .get, path: "/with"))
		#expect(response.status.code == 200)
		#expect(response.headers["X-Probe"] == "yes")
		#expect(response.headers["Cache-Control"] == "no-store")
		#expect(response.cookies == [Self.sessionCookie])
		#expect(bodyText(response).contains("page"))
	}

	@Test("an async Route.page answers its headers and cookies")
	func asyncPageAnswersHeadersAndCookies() async throws {
		let router = Router {
			Route.page(
				"/with-async",
				headers: ["X-Probe": "async"],
				cookies: { _ in [Self.sessionCookie] }
			) { _ in probeBody() }
		}
		let response = try await router.respond(to: HTTPRequest(method: .get, path: "/with-async"))
		#expect(response.headers["X-Probe"] == "async")
		#expect(response.cookies == [Self.sessionCookie])
	}

	@Test("the cookies closure sees the request it answers")
	func cookiesClosureReceivesRequest() async throws {
		let router = Router {
			Route.page(
				"/echo",
				cookies: { request in
					guard let value = request.cookies["in"] else { return [] }
					return [HTTPCookie(name: "out", value: value)]
				}
			) { _ in probeBody() }
		}
		let withCookie = try await router.respond(to: HTTPRequest(
			method: .get,
			path: "/echo",
			cookies: ["in": "value"]
		))
		#expect(withCookie.cookies.map(\.name) == ["out"])
		#expect(withCookie.cookies.first?.value == "value")

		let without = try await router.respond(to: HTTPRequest(method: .get, path: "/echo"))
		#expect(without.cookies.isEmpty)
	}

	@Test("a default Route.page answers the same bytes with no headers or cookies")
	func defaultPageUnchanged() async throws {
		let router = Router {
			Route.page("/plain") { _ in probeBody() }
		}
		let response = try await router.respond(to: HTTPRequest(method: .get, path: "/plain"))
		#expect(response.status.code == 200)
		#expect(response.headers.isEmpty)
		#expect(response.cookies.isEmpty)
		#expect(bodyText(response).contains("page"))
	}
}
