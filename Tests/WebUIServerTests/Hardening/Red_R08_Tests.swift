#if !os(Linux)
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer

// hardening red R08 — region-policy-redirect-reload
//
// at bb63333 the default `RegionPolicy` keys regions by `data-component-id`
// and escalates any vanished region to a full page. on a page that does not
// carry the undocumented `webui-page` region, `diffFrame` answers that full
// page with `.redirect(url: url, replace: true)` — the client reloads the
// document instead of receiving a patch, and island-local state is wiped.
//
// this file pins the repaired default: a region that disappears from a
// re-render is answered with a patch for the nearest ancestor region tracked
// in both renders (addressed by the token id both sides carry), never a
// silent redirect-reload. the page deliberately renders no `webui-page`
// region and uses the server's default `refreshPolicy`.

/// one render's state: whether the nested region has vanished yet.
private final class VanishedRegionFixture: Sendable {
	private let collapsed = Mutex(false)

	var isCollapsed: Bool { collapsed.withLock { $0 } }

	func collapse() { collapsed.withLock { $0 = true } }
}

/// the `bump` control's minted identity: the served `data-component-id` and
/// the router registration read the same `i-…` spelling.
private let r08Bump = IDToken(seed: "bump")

/// a page with an id'd ancestor region wrapping an id'd inner region that the
/// `bump` control removes on refresh. every region carries both the token id
/// (`id=`) and the component attribute, so the markup is a region under the
/// base `data-component-id` default and under the repaired `elementID` default.
private struct VanishedRegionPage: Responder {
	let fixture: VanishedRegionFixture
	let router: EventRouter

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let session = RenderSessionID(request.renderToken.value)
		router.begin(session)
		router.register(outcome: { _ in
			fixture.collapse()
			return .refresh
		}, for: ComponentID(r08Bump), in: session)

		var regions = #"<div id="i-0000000a" data-component-id="i-0000000a">"#
		if !fixture.isCollapsed {
			regions += #"<span id="i-0000000b" data-component-id="i-0000000b">detail: 0</span>"#
		}
		regions += #"<span id="i-0000000c" data-component-id="i-0000000c">steady</span></div>"#
		regions += #"<button id="\#(r08Bump.domID)" data-component-id="\#(r08Bump.domID)" data-event="click">bump</button>"#

		let html = WebUIDocument(
			title: "region policy",
			body: { Raw(.trusted(regions)) },
			clientMode: ClientBoot(config: RuntimeConfig(renderToken: request.renderToken.value))
		).markup.html
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(html)))
	}
}

/// the render token a served page published, read out of `<meta name="webui-config">`
/// where the engine reads it.
private func pageRenderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

@Suite("hardening red R08 — region policy redirect reload", .serialized)
struct HardeningRedR08Tests {

	@Test("a vanished region patches its nearest tracked ancestor instead of redirect-reloading")
	func vanishedRegionPatchesAncestorInsteadOfRedirect() async throws {
		let fixture = VanishedRegionFixture()
		let router = EventRouter()
		let page = VanishedRegionPage(fixture: fixture, router: router)
		let port = try await hostFreePort(base: 57_200)
		let config = WebUIServerConfig(host: "127.0.0.1", port: port)
		let server = WebUIServer(
			router: Router { Route(method: .get, pattern: "/", responder: page) },
			eventRouter: router,
			config: config
		)
		let task = Task { try await server.start() }

		do {
			try await hostWaitForListening(port: port)
			let served = try await hostGet("/", port: port, cookie: nil)
			#expect(served.status == 200)
			let token = try pageRenderToken(of: served.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }

			// bind the socket to the render session the page minted.
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
			let pong = try await socket.receiveText(bounded: .seconds(10))
			#expect(pong.contains("pong"), "the socket never bound to the page session; got \(pong.prefix(160))")

			// clicking `bump` removes the inner id'd region and asks for a refresh.
			try await socket.send(hostEventFrame(component: r08Bump.domID, token: token))
			let frame = try await socket.receiveText(bounded: .seconds(10))

			#expect(
				try wireUpdate(frame) != nil,
				"default RegionPolicy must patch the nearest tracked ancestor when an id'd region vanishes; base answered a redirect-reload frame: \(frame.prefix(240))"
			)
			let update = try #require(try wireUpdate(frame))
			#expect(
				update.fragments.map(\.id) == ["i-0000000a"],
				"the patch must address the ancestor region id; got \(update.fragments.map(\.id))"
			)
			#expect(update.fragments.first?.html.contains("steady") == true)
			#expect(update.fragments.first?.html.contains("detail: 0") == false)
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
#endif
