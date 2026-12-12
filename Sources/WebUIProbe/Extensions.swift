import Foundation
import WebUI
import WebUIDesignSystem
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
//
// the page names no dom id freehand: every element the gate addresses is an
// ``ExtensionRegion`` case with an ``ExtensionHook`` beside it, and the
// extension's own identity is an ``ExtensionID``.

// MARK: - the page's identity vocabulary

/// every element on the probe page the gate addresses.
@IDScope
enum ExtensionRegion {
	/// the paragraph the hostile frame tries to read.
	case docSource
	/// the live status readout.
	case status
	/// the sanitizer's output container.
	case output
	/// the missing-manifest line.
	case missing
}

/// the readable names `extension-rpc-probe.mjs` addresses: the exact names the
/// page shipped before its ids were minted.
enum ExtensionHook: String, TestHook {
	case docSource = "doc-source"
	case status = "ext-status"
	case output = "ext-output"
	case missing = "ext-missing"
}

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

	/// the extension's identity: the slug the host counters and the page's
	/// container both carry.
	static let extensionID = ExtensionID("probe.ext")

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
		try await ExtensionProbeApp(port: port).run()
	}

	/// one probe page. `origin` is the extension document's origin (the gate's
	/// own fixture server); the manifest is built through its failable
	/// initializer, so an unusable origin renders no frame at all rather than a
	/// widened one.
	static func page(kind: PageKind, origin: String?, grantsFrames: Bool) -> HTTPResponse {
		let manifest = origin.flatMap { base in
			ExtensionManifest(
				extensionID: extensionID,
				title: kind.title,
				source: base + "/" + kind.file,
				capabilities: [.readDocument, .writeSelection, .notify]
			)
		}

		var capabilities: Set<ClientBoot.CSPCapability> = []
		if grantsFrames, let manifest {
			capabilities.insert(manifest.cspCapability)
		}
		let document = HTMLDocument(
			title: "extension host",
			body: { ExtensionPageBody(kind: kind, manifest: manifest) },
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

// MARK: - the app

/// one typed path per destination: the pattern is spelled once.
struct ExtRootPath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct ExtHostilePath: StaticRoutePath { static let pattern: PathPattern = "/hostile" }
struct ExtUndeclaredPath: StaticRoutePath { static let pattern: PathPattern = "/undeclared" }
struct ExtSecretPath: StaticRoutePath { static let pattern: PathPattern = "/__ext/secret" }
struct ExtStatsPath: StaticRoutePath { static let pattern: PathPattern = "/__ext/stats" }

/// one probe page, answered by its scene. `origin` comes off the request's
/// query — the gate names its own fixture server there — so a page that names
/// no origin renders no frame.
struct ExtPageResponder: Responder {
	let kind: ExtensionProbe.PageKind
	let grantsFrames: Bool

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		ExtensionProbe.page(kind: kind, origin: request.query["origin"], grantsFrames: grantsFrames)
	}
}

/// the host-origin resource the hostile frame tries to read cross-origin.
struct ExtSecretResponder: Responder {
	let escapes: ExtensionEscapeLog

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		await escapes.record(cookie: request.headers.first(name: "Cookie"))
		return HTTPResponse(
			headers: ["Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store"],
			body: .text("host secret")
		)
	}
}

/// the escape counters the gate reads.
struct ExtStatsResponder: Responder {
	let escapes: ExtensionEscapeLog

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let stats = await escapes.snapshot()
		let json = "{\"hits\":\(stats.hits),\"cookies\":\(stats.cookies)}"
		return HTTPResponse(
			headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
			body: .text(json)
		)
	}
}

/// the extension probe as one `WebApp`: five responder scenes, the CSP header
/// on each page carried by the responder that renders it.
struct ExtensionProbeApp: WebApp {
	let port: Int
	/// the counters the `/__ext/secret` and `/__ext/stats` scenes share.
	let escapes: ExtensionEscapeLog

	/// the protocol door; the probe door takes its port.
	init() { self.init(port: ExtensionProbe.defaultPort) }

	init(port: Int) {
		self.port = port
		self.escapes = ExtensionEscapeLog()
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.responder(.get, ExtRootPath.self, ExtPageResponder(kind: .legitimate, grantsFrames: true))
		WebSceneItem.responder(.get, ExtHostilePath.self, ExtPageResponder(kind: .hostile, grantsFrames: true))
		WebSceneItem.responder(.get, ExtUndeclaredPath.self, ExtPageResponder(kind: .legitimate, grantsFrames: false))
		WebSceneItem.responder(.get, ExtSecretPath.self, ExtSecretResponder(escapes: escapes))
		WebSceneItem.responder(.get, ExtStatsPath.self, ExtStatsResponder(escapes: escapes))
	}
}

/// the extension-host page body, typed: the probe's own ids, then the framed
/// document (or the missing-manifest line).
struct ExtensionPageBody: View {
	let kind: ExtensionProbe.PageKind
	let manifest: ExtensionManifest?

	var body: some View {
		Element(.main, [.sheetClass(SheetClass.stack)]) {
			Heading("extension host", level: .h1)
			Element(.p, [.id(ExtensionRegion.docSource), .testHook(ExtensionHook.docSource)]) {
				Text("the quick brown fox jumps over the lazy dog")
			}
			Element(.div, [
				.id(ExtensionRegion.status),
				.testHook(ExtensionHook.status),
				.custom(name: "data-webui-extension-status", value: ExtensionProbe.extensionID.value),
				.role(.status),
				.aria([.live(.polite)]),
			]) {
				Text("waiting")
			}
			Element(.div, [
				.id(ExtensionRegion.output),
				.testHook(ExtensionHook.output),
				.custom(name: "data-webui-extension-output", value: ExtensionProbe.extensionID.value),
			])
			if let manifest {
				ExtensionHostView(manifest: manifest)
			} else {
				Element(.p, [.id(ExtensionRegion.missing), .testHook(ExtensionHook.missing)]) { Text("no manifest") }
			}
		}
	}
}
