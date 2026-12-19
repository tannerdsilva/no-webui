#if !os(Linux)
import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer

// hardening red R22 — page-region-document-attributes
//
// at bb63333 a refresh that changes the document's `<html lang dir>` answers a
// page-region patch and nothing else: the update frame carries the region's
// html, `pageRegionFragment` strips the `<head>`, and the `<html>` tag is
// dropped by the parser in fragment context — no frame on the wire tells the
// engine to set `document.documentElement.lang` / `.dir`, so the document's
// attributes stay at their pre-refresh values until the next full load.
//
// C3-ratified §3.3 pins the repair: an update/page-region answer whose
// document attributes moved prepends `WSOutgoing.document(lang:dir:)`
// (`{"lang":…,"dir":…,"type":"document"}`, nil keys omitted) before the update.
// this file pins that frame over the real server seam: the refresh that flips
// lang en→ar and dir ltr→rtl must deliver a document frame carrying both
// before its patch. it fails at base — the page-region patch omits them.

/// one render's locale state: the language, the direction and a count the
/// control moves so the re-render differs in the region's bytes too.
private struct LocaleState: Sendable {
	var lang = "en"
	var dir = "ltr"
	var count = 0
}

private final class LocaleFixture: Sendable {
	private let state = Mutex(LocaleState())

	var snapshot: LocaleState { state.withLock { $0 } }

	/// flip the document to arabic + rtl and move the count.
	func switchToArabic() {
		state.withLock { current in
			current.lang = "ar"
			current.dir = "rtl"
			current.count += 1
		}
	}
}

/// the `switch-locale` control's minted identity: the served
/// `data-component-id` and the router registration read the same `i-…` spelling.
private let r22Switch = IDToken(seed: "switch-locale")

/// a page whose `switch-locale` control answers `.refresh` after flipping
/// `<html lang dir>`: one page region addressed by the typed door's token.
private struct LocalePage: Responder {
	let fixture: LocaleFixture
	let router: EventRouter

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let session = RenderSessionID(request.renderToken.value)
		router.begin(session)
		router.register(outcome: { _ in
			fixture.switchToArabic()
			return .refresh
		}, for: ComponentID(r22Switch), in: session)

		let state = fixture.snapshot
		let region = """
		<div id="\(WebUIServer.pageRegion.idToken)" data-component-id="\(WebUIServer.pageRegion.idToken)">\
		<span id="i-0000000a" data-component-id="i-0000000a">count: \(state.count)</span>\
		<button id="\(r22Switch.domID)" data-component-id="\(r22Switch.domID)" data-event="click">switch</button>\
		</div>
		"""
		let html = WebUIDocument(
			title: "locale",
			body: { Raw(.trusted(region)) },
			clientMode: ClientBoot(config: RuntimeConfig(renderToken: request.renderToken.value)),
			lang: state.lang,
			dir: state.dir
		).markup.html
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(html)))
	}
}

/// the fields of one ws frame this file reads: its type and any document
/// attributes it carried.
private struct FrameSummary: Sendable {
	let type: String
	let lang: String?
	let dir: String?

	init(_ text: String) {
		let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
		self.type = object?["type"] as? String ?? ""
		self.lang = object?["lang"] as? String
		self.dir = object?["dir"] as? String
	}
}

@Suite("hardening red R22 — page-region document attributes", .serialized)
struct HardeningRedR22Tests {

	/// the render token a served page published, read out of
	/// `<meta name="webui-config">` where the engine reads it.
	private func pageRenderToken(of body: String) throws -> String {
		let marker = "&quot;renderToken&quot;:&quot;"
		let start = try #require(body.range(of: marker), "the page published no render token")
		let rest = body[start.upperBound...]
		let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
		return String(rest[..<end.lowerBound])
	}

	@Test("a refresh that flips html lang and dir delivers the new document attributes")
	func refreshCarriesDocumentAttributes() async throws {
		let fixture = LocaleFixture()
		let router = EventRouter()
		let page = LocalePage(fixture: fixture, router: router)
		let port = try await hostFreePort(base: 59_000)
		let server = WebUIServer(
			router: Router { Route(method: .get, pattern: "/", responder: page) },
			eventRouter: router,
			config: WebUIServerConfig(host: "127.0.0.1", port: port)
		)
		let task = Task { try await server.start() }

		do {
			try await hostWaitForListening(port: port)
			let served = try await hostGet("/", port: port, cookie: nil)
			#expect(served.status == 200)
			#expect(
				served.body.contains(#"<html lang="en" dir="ltr">"#),
				"the served page must start at lang en / dir ltr"
			)
			let token = try pageRenderToken(of: served.body)

			let socket = try HostSocket(port: port, cookie: "")
			defer { socket.cancel() }

			// bind the socket to the render session the page minted.
			try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
			let pong = try await socket.receiveText(bounded: .seconds(10))
			#expect(pong.contains("pong"), "the socket never bound to the page session; got \(pong.prefix(160))")

			// the click answers `.refresh` after flipping lang en→ar and dir ltr→rtl.
			try await socket.send(hostEventFrame(component: r22Switch.domID, token: token))

			// the refresh fans its frames out through the socket's outbound ring
			// in order, so collecting through the first `update` is a deterministic
			// stop: a leading document frame would arrive before it. a direct
			// write (a ping's pong) can overtake the ring, so no ping sentinel here.
			var frames: [FrameSummary] = []
			for _ in 0..<4 {
				let frame = try await socket.receiveText(bounded: .seconds(10))
				let summary = FrameSummary(frame)
				frames.append(summary)
				if summary.type == "update" { break }
			}

			let updateIndex = frames.firstIndex { $0.type == "update" }
			#expect(updateIndex != nil, "the refresh must deliver a patch; got frames: \(frames)")

			let documentIndex = frames.firstIndex {
				$0.type == "document" && $0.lang == "ar" && $0.dir == "rtl"
			}
			#expect(
				documentIndex != nil,
				"""
				a page-region patch must carry the new <html lang dir> as a document \
				frame ({"dir":"rtl","lang":"ar","type":"document"}); at bb63333 the \
				page-region patch omitted them; frames seen: \(frames)
				"""
			)
			if let documentIndex, let updateIndex {
				#expect(
					documentIndex < updateIndex,
					"the document frame must precede the update it qualifies; frames seen: \(frames)"
				)
			}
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
