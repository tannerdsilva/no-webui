import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Testing
import WebUI
import WebUIServer

// MARK: - cross-origin isolation (D6)
//
// COOP/COEP/CORP are http headers, so the two directions are proved on the
// wire: a default page answers without them, and an opted-in page answers with
// the strict trio that makes `crossOriginIsolated === true` in the browser.
//
// `HTMLDocument` renders markup, not a response, so its half is the
// `isolationHeaders` dictionary a host applies to its own route. the server's
// half is `WebUIServerConfig.crossOriginIsolation`, which writes the same
// three values on every response — page, asset and stream — from one function.

@Suite(.serialized)
struct CrossOriginIsolationTests {

	// MARK: document

	@Test("a default document is not cross-origin isolated")
	func defaultDocumentIsNotIsolated() {
		let document = HTMLDocument(title: "probe", body: UnsafeMarkup.trusted("<p>ok</p>"))
		#expect(document.crossOriginIsolation == false)
		#expect(document.isolationHeaders.isEmpty)
		#expect(!document.markup.html.contains("Cross-Origin-Opener-Policy"))
		#expect(!document.markup.html.contains("Cross-Origin-Embedder-Policy"))
		#expect(!document.markup.html.contains("Cross-Origin-Resource-Policy"))
	}

	@Test("an isolated document emits the strict trio")
	func isolatedDocumentEmitsTheTrio() {
		let document = HTMLDocument(
			title: "probe",
			body: UnsafeMarkup.trusted("<p>ok</p>"),
			crossOriginIsolation: true
		)
		#expect(document.crossOriginIsolation)
		#expect(document.isolationHeaders == [
			"Cross-Origin-Opener-Policy": "same-origin",
			"Cross-Origin-Embedder-Policy": "require-corp",
			"Cross-Origin-Resource-Policy": "same-origin",
		])
		// headers never become markup: the document's bytes stay the document's
		// bytes, and only the host's response carries the isolation.
		#expect(!document.markup.html.contains("Cross-Origin-Opener-Policy"))
	}

	@Test("the isolation trio is not smuggled into a meta tag")
	func isolationIsNeverAMetaTag() {
		let document = HTMLDocument(
			title: "probe",
			body: UnsafeMarkup.trusted("<p>ok</p>"),
			crossOriginIsolation: true
		)
		let html = document.markup.html
		#expect(!html.contains("http-equiv=\"Cross-Origin"))
		#expect(!html.contains("require-corp"))
	}

	// MARK: server

	@Test("a default server writes no isolation header")
	func defaultServerIsNotIsolated() async throws {
		let headers = try await pageHeaders(crossOriginIsolation: false)
		#expect(headers.openerPolicy == nil)
		#expect(headers.embedderPolicy == nil)
		#expect(headers.resourcePolicy == nil)
	}

	@Test("an isolated server writes COOP, COEP and CORP on the page")
	func isolatedServerWritesTheTrioOnThePage() async throws {
		let headers = try await pageHeaders(crossOriginIsolation: true)
		#expect(headers.openerPolicy == "same-origin")
		#expect(headers.embedderPolicy == "require-corp")
		#expect(headers.resourcePolicy == "same-origin")
	}

	@Test("an isolated server writes CORP on a host asset too")
	func isolatedServerCoversHostAssets() async throws {
		let headers = try await assetHeaders(crossOriginIsolation: true)
		#expect(headers.openerPolicy == "same-origin")
		#expect(headers.embedderPolicy == "require-corp")
		#expect(headers.resourcePolicy == "same-origin")
	}

	@Test("a default server's host asset carries no isolation header")
	func defaultServerAssetIsNotIsolated() async throws {
		let headers = try await assetHeaders(crossOriginIsolation: false)
		#expect(headers.openerPolicy == nil)
		#expect(headers.embedderPolicy == nil)
		#expect(headers.resourcePolicy == nil)
	}
}

// MARK: - fixtures

private struct IsolationPage: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		HTTPResponse(body: .html(UnsafeMarkup.trusted("<!doctype html><html><body>probe</body></html>")))
	}
}

/// the three isolation headers as the wire carried them.
private struct IsolationHeaderSet: Sendable {
	var openerPolicy: String?
	var embedderPolicy: String?
	var resourcePolicy: String?
}

private func isolationHeaders(port: Int, path: String) async throws -> IsolationHeaderSet {
	guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
		Issue.record("bad url for \(path)")
		throw IsolationProbeError.badURL
	}
	var request = URLRequest(url: url)
	request.timeoutInterval = 5
	let configuration = URLSessionConfiguration.ephemeral
	configuration.httpShouldSetCookies = false
	configuration.httpCookieStorage = nil
	let session = URLSession(configuration: configuration)
	defer { session.finishTasksAndInvalidate() }
	let (_, response) = try await session.data(for: request)
	let http = try #require(response as? HTTPURLResponse)
	return IsolationHeaderSet(
		openerPolicy: http.value(forHTTPHeaderField: "Cross-Origin-Opener-Policy"),
		embedderPolicy: http.value(forHTTPHeaderField: "Cross-Origin-Embedder-Policy"),
		resourcePolicy: http.value(forHTTPHeaderField: "Cross-Origin-Resource-Policy")
	)
}

private enum IsolationProbeError: Error {
	case badURL
}

private func pageHeaders(crossOriginIsolation: Bool) async throws -> IsolationHeaderSet {
	try await withIsolationServer(crossOriginIsolation: crossOriginIsolation) { port in
		try await isolationHeaders(port: port, path: "/")
	}
}

private func assetHeaders(crossOriginIsolation: Bool) async throws -> IsolationHeaderSet {
	try await withIsolationServer(crossOriginIsolation: crossOriginIsolation) { port in
		try await isolationHeaders(port: port, path: "/probe.txt")
	}
}

/// boot a real listener with the page route and one host asset, run `body`,
/// and always stop it.
private func withIsolationServer<T: Sendable>(
	crossOriginIsolation: Bool,
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: 53_400)
	var config = WebUIServerConfig(
		assets: [WebUIServerAsset.text("/probe.txt", "probe", contentType: "text/plain")],
		crossOriginIsolation: crossOriginIsolation
	)
	config.host = "127.0.0.1"
	config.port = port
	let router = Router {
		Route(method: .get, pattern: PathPattern("/"), responder: IsolationPage())
	}
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "coop-coep") { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(port)
		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
		return value
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
}
