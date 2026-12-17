import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import WebUI
import WebUIServer

// hardening red R36 — csp-response-header-missing
//
// at bb63333 a served `.html` response carries the document's
// `<meta http-equiv="Content-Security-Policy">` in its body, and nothing in
// `Runner.respond(channel:response:)` (`Sources/WebUIServer/WebUIServer.swift:2873-2948`)
// echoes that resolved policy as a `Content-Security-Policy` response header.
// `HTMLDocument.resolvedContentSecurityPolicy()` exists so a host can send it
// by hand, but the server never does. C7-ratified §1.7 / §2.7 pins the repair
// (owned by `W3-I07`): every `.html` response echoes the policy unless the
// responder already set the header.
//
// this file pins that echo over a real listener: the served document's meta
// policy must also arrive as the `Content-Security-Policy` header. it fails at
// base — the header is absent.

/// one page whose `.html` response body is a document that emits the default
/// csp meta.
private struct CSPPage: Responder {
	let document: HTMLDocument

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		HTTPResponse(body: .html(UnsafeMarkup.trusted(document.markup.html)))
	}
}

@Suite("hardening red R36 — csp response header", .serialized)
struct HardeningRedR36Tests {

	@Test("an html response echoes the document's resolved csp as a response header")
	func htmlResponseEchoesCSPHeader() async throws {
		let document = HTMLDocument(
			title: "csp",
			body: { Raw(.trusted("<p>ok</p>")) }
		)
		let expected = try #require(
			document.resolvedContentSecurityPolicy(),
			"the fixture document must resolve a csp policy"
		)
		let page = CSPPage(document: document)

		let port = try await hostFreePort(base: 59_800)
		let server = WebUIServer(
			router: Router { Route(method: .get, pattern: "/", responder: page) },
			config: WebUIServerConfig(host: "127.0.0.1", port: port)
		)
		let task = Task { try await server.start() }

		do {
			try await hostWaitForListening(port: port)

			guard let url = URL(string: "http://127.0.0.1:\(port)/") else {
				Issue.record("bad url for /")
				return
			}
			var request = URLRequest(url: url)
			request.timeoutInterval = 5
			let configuration = URLSessionConfiguration.ephemeral
			configuration.httpShouldSetCookies = false
			configuration.httpCookieStorage = nil
			let session = URLSession(configuration: configuration)
			defer { session.finishTasksAndInvalidate() }

			let (data, response) = try await session.data(for: request)
			let http = try #require(response as? HTTPURLResponse)
			let body = String(decoding: data, as: UTF8.self)

			// positive control: the served markup carries the csp meta, so the
			// missing header below is the server's omission, not a page that
			// declared no policy.
			#expect(
				body.contains("http-equiv=\"Content-Security-Policy\""),
				"the served page must carry the csp meta; got \(body.prefix(300))"
			)

			let header = http.value(forHTTPHeaderField: "Content-Security-Policy")
			#expect(
				header == expected,
				"""
				an .html response must echo its resolved csp as a \
				Content-Security-Policy header; at bb63333 the header is \
				\(header ?? "absent") while the meta policy is \(expected)
				"""
			)
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}

		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
	}
}
