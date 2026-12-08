import Foundation
import ServiceLifecycle
import WebUI
import WebUIServer

// the extension-rpc probe (d20).
//
// one server that exercises the sandboxed host the slice adds, so a browser
// gate can drive it end to end rather than against a mock:
//
//   * `/` frames a well-behaved extension and grants all three capabilities;
//   * `/hostile` frames an extension that tries same-origin access,
//     `parent.document`, a top navigation, an undeclared method and a markup
//     injection — every attempt is expected to fail;
//   * `/undeclared` frames the same document but composes no
//     `.sandboxedExtensions` capability, so the page keeps the framework's
//     default policy and the browser refuses the frame;
//   * `/__ext/secret` is the host-origin resource the hostile frame tries to
//     read cross-origin. the route records whether any request carried a cookie.
//
// the pages carry no inline script: the gate drives them through the browser's
// own api and reads the host's counters, so what it measures is the served page
// and the engine asset, not a fixture that could pass on its own.

actor ExtensionEscapeLog {
	private var hits = 0
	private var cookieHeaders = 0

	func record(cookie: String?) {
		hits += 1
		if cookie != nil { cookieHeaders += 1 }
	}

	func snapshot() -> (hits: Int, cookies: Int) {
		(hits, cookieHeaders)
	}
}

enum ExtensionProbe {
	static let defaultPort = 9132

	/// the extension ids the gate reads back from the host counters.
	static let extensionID = "probe.ext"

	enum PageKind {
		case legitimate
		case hostile

		var title: String {
			switch self {
			case .legitimate: return "probe extension"
			case .hostile: return "hostile extension"
			}
		}

		var file: String {
			switch self {
			case .legitimate: return "legit.html"
			case .hostile: return "hostile.html"
			}
		}
	}

	static func run(port: Int) async throws {
		let escapes = ExtensionEscapeLog()

		let router = Router {
			Route.get("/") { request in
				page(kind: .legitimate, origin: request.query["origin"], grantsFrames: true)
			}
			Route.get("/hostile") { request in
				page(kind: .hostile, origin: request.query["origin"], grantsFrames: true)
			}
			Route.get("/undeclared") { request in
				page(kind: .legitimate, origin: request.query["origin"], grantsFrames: false)
			}
			Route.get("/__ext/secret") { request in
				await escapes.record(cookie: request.headers.first(name: "Cookie"))
				return HTTPResponse(
					headers: ["Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store"],
					body: .text("host secret")
				)
			}
			Route.get("/__ext/stats") { _ in
				let stats = await escapes.snapshot()
				let json = "{\"hits\":\(stats.hits),\"cookies\":\(stats.cookies)}"
				return HTTPResponse(
					headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
					body: .text(json)
				)
			}
		}

		let server = WebUIServer(router: router, config: WebUIServerConfig(port: port))
		let group = ServiceGroup(
			services: [WebUIServerService(server: server)],
			gracefulShutdownSignals: [.sigterm, .sigint]
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this.
		}
	}

	/// one probe page. `origin` is the extension document's origin (the gate's
	/// own fixture server); the manifest is built through its failable
	/// initializer, so an unusable origin renders no frame at all rather than a
	/// widened one.
	static func page(kind: PageKind, origin: String?, grantsFrames: Bool) -> HTTPResponse {
		let manifest = origin.flatMap { base in
			ExtensionManifest(
				id: extensionID,
				title: kind.title,
				source: base + "/" + kind.file,
				capabilities: [.readDocument, .writeSelection, .notify]
			)
		}

		var body = """
		<main class="stack">
		  <h1>extension host</h1>
		  <p id="doc-source">the quick brown fox jumps over the lazy dog</p>
		  <div id="ext-status" data-webui-extension-status="\(extensionID)" role="status" aria-live="polite">waiting</div>
		  <div id="ext-output" data-webui-extension-output="\(extensionID)"></div>
		"""
		if let manifest {
			body += "\n" + ExtensionHostView(manifest: manifest).markup.html
		} else {
			body += "\n<p id=\"ext-missing\">no manifest</p>"
		}
		body += "\n</main>"

		var capabilities: Set<ClientBoot.CSPCapability> = []
		if grantsFrames, let manifest {
			capabilities.insert(manifest.cspCapability)
		}
		let document = HTMLDocument(
			title: "extension host",
			body: UnsafeMarkup.trusted(body),
			includeRuntime: true,
			contentSecurityPolicyCapabilities: capabilities
		)
		var headers: [String: String] = ["Cache-Control": "no-store"]
		if let policy = document.resolvedContentSecurityPolicy() {
			headers["Content-Security-Policy"] = policy
		}
		return HTTPResponse(document.markup, headers: headers)
	}
}
