import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire
@testable import WebUIServer

// MARK: - W1-3: the WS navigate capability-boundary guard (F8)
//
// the engine's `navigate` frame is an in-place region morph: the server
// re-renders the target route and sends only the regions whose bytes moved.
// that contract holds while the target page's `<head>` envelope — the
// capability grants in `webui-config`, the client feature shard the page
// links, and the policy's `'wasm-unsafe-eval'` grant — is one the booted
// document already satisfies. a chartless page that navigates to an island
// page is not: the booted document has no wasm grant, no island capability
// and no client shard, so a region morph would leave an artifact the page
// cannot instantiate. the guard answers that boundary with a full-page
// redirect (`replace: false`, preserving history) instead of a broken morph.

// MARK: - fixtures

/// the capability island the reports page mounts. named `chart` — the grant
/// the guard reads off the rendered `webui-config` meta.
private struct ChartProbeIsland: Island {
	static let name = "chart"
	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("chart \(input)"))
	}
}

/// a chartless page: a heading inside the page region, no island, no shard.
private func chartlessPage(token: String, heading: String) -> String {
	WebUIDocument(
		title: heading,
		runtimeConfig: RuntimeConfig(renderToken: token)
	) {
		Div(id: WebUIServer.pageRegion) {
			VStack {
				Text(heading)
			}
		}
	}.markup.html
}

/// an island page: the same region carrying a capability island, which folds
/// the `chart` grant and `islandURLs` into `webui-config`, adds `.islands` to
/// the client feature shard and scopes `'wasm-unsafe-eval'` into the policy.
private func islandPage(token: String, heading: String) -> String {
	WebUIDocument(
		title: heading,
		runtimeConfig: RuntimeConfig(renderToken: token)
	) {
		Div(id: WebUIServer.pageRegion) {
			VStack {
				Text(heading)
				IslandView(ChartProbeIsland.self, input: "chart")
			}
		}
	}.markup.html
}

/// the pages the navigate routes render. `/reports` reads `?filter=` so a
/// same-envelope navigate actually moves bytes and produces an update frame.
private func boundaryRouter() -> Router {
	Router {
		Route.render("/") { request in
			HTTPResponse(
				body: .html(UnsafeMarkup.trusted(
					chartlessPage(token: request.renderToken.value, heading: "home")
				))
			)
		}
		Route.render("/reports") { request in
			let filter = request.query["filter"]
			let heading = filter.map { "reports — \($0)" } ?? "reports — all"
			return HTTPResponse(
				body: .html(UnsafeMarkup.trusted(
					islandPage(token: request.renderToken.value, heading: heading)
				))
			)
		}
	}
}

/// the render token a served page published in its `webui-config` meta.
private func boundaryRenderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

// MARK: - unit: DocumentHeadEnvelope parsing

@Suite("navigate capability boundary")
struct NavigateCapabilityBoundaryTests {

	@Test("DocumentHeadEnvelope.parse reads capabilities, client shard and wasm grant from rendered HTML")
	func parsesEnvelopeFromRenderedDocument() throws {
		let home = chartlessPage(token: "tok-home", heading: "home")
		let homeEnvelope = DocumentHeadEnvelope.parse(fromHTML: home)
		#expect(homeEnvelope.capabilities.isEmpty)
		#expect(homeEnvelope.clientShardURL == nil)
		#expect(homeEnvelope.allowsWasm == false)

		let reports = islandPage(token: "tok-reports", heading: "reports — all")
		let reportsEnvelope = DocumentHeadEnvelope.parse(fromHTML: reports)
		#expect(reportsEnvelope.capabilities == ["chart"])
		#expect(reportsEnvelope.allowsWasm)
		let shard = try #require(
			reportsEnvelope.clientShardURL,
			"the island page must link a client feature shard"
		)
		#expect(shard.hasPrefix("/__assets/client."), "got \(shard)")
		#expect(shard.hasSuffix(".js"), "got \(shard)")

		// deterministic: the same bytes parse to the same envelope.
		#expect(DocumentHeadEnvelope.parse(fromHTML: reports) == reportsEnvelope)
		#expect(DocumentHeadEnvelope.parse(fromHTML: home) == homeEnvelope)

		// the boundary predicate: the island envelope satisfies itself and the
		// chartless one, the chartless envelope cannot satisfy the island one.
		#expect(reportsEnvelope.satisfies(reportsEnvelope))
		#expect(reportsEnvelope.satisfies(homeEnvelope))
		#expect(!homeEnvelope.satisfies(reportsEnvelope))
		#expect(homeEnvelope.satisfies(homeEnvelope))
	}
}

// MARK: - live server: the navigate boundary

#if !os(Linux)

private func withBoundaryServer<T: Sendable>(
	_ label: String,
	pageRouter: Router,
	eventRouter: EventRouter = EventRouter(),
	config: WebUIServerConfig = WebUIServerConfig(),
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort()
	var cfg = config
	cfg.host = "127.0.0.1"
	cfg.port = port
	let server = WebUIServer(
		router: pageRouter,
		eventRouter: eventRouter,
		config: cfg,
		logger: Logger(label: label) { _ in SwiftLogNoOpLogHandler() }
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

extension NavigateCapabilityBoundaryTests {
	@Test("navigate from a chartless page to an island page answers a redirect, not a region morph")
	func navigateAcrossCapabilityBoundaryRedirects() async throws {
		try await withBoundaryServer("nav.boundary.redirect", pageRouter: boundaryRouter()) { port in
			let home = try await hostGet("/", port: port, cookie: "")
			#expect(home.status == 200)
			let token = try boundaryRenderToken(of: home.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			// the token-bearing frame binds the connection to the session.
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
			#expect(try await socket.receiveText(bounded: .seconds(3)).contains("pong"))

			try await socket.send("{\"type\":\"navigate\",\"url\":\"/reports\"}")
			let answer = try await socket.receiveText(bounded: .seconds(3))
			#expect(
				answer.contains("\"type\":\"redirect\""),
				"a cross-boundary navigate must answer a redirect; got \(answer.prefix(240))"
			)
			#expect(answer.contains("\"url\":\"/reports\""), "got \(answer.prefix(240))")
			#expect(answer.contains("\"replace\":false"), "got \(answer.prefix(240))")
			#expect(
				!answer.contains("\"type\":\"update\""),
				"a cross-boundary navigate must not morph the page region; got \(answer.prefix(240))"
			)
		}
	}

	@Test("navigate within the same capability envelope answers an in-place update")
	func navigateWithinEnvelopeUpdatesInPlace() async throws {
		try await withBoundaryServer("nav.boundary.update", pageRouter: boundaryRouter()) { port in
			let reports = try await hostGet("/reports", port: port, cookie: "")
			#expect(reports.status == 200)
			let token = try boundaryRenderToken(of: reports.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
			#expect(try await socket.receiveText(bounded: .seconds(3)).contains("pong"))

			try await socket.send("{\"type\":\"navigate\",\"url\":\"/reports?filter=eng\"}")
			let answer = try await socket.receiveText(bounded: .seconds(3))
			#expect(
				!answer.contains("\"type\":\"redirect\""),
				"a same-envelope navigate must not reload; got \(answer.prefix(240))"
			)
			let update = try #require(
				try wireUpdate(answer),
				"expected an update frame; got \(answer.prefix(240))"
			)
			#expect(!update.fragments.isEmpty, "the update carries a changed region")
			#expect(
				update.fragments.contains { $0.html.contains("eng") },
				"the changed heading must reach the page region; got \(answer.prefix(240))"
			)
		}
	}
}

#endif
