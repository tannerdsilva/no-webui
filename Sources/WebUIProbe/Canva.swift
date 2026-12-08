import Foundation
import ServiceLifecycle
import WebUI
import WebUICanvaWorkspace
import WebUIDesignSystem
import WebUIServer

// MARK: - Phase 2 CanvaLite probe
//
// the proof page for the canvas pipeline: a ten-thousand-shape editing
// workspace hosted by a `.graphics` island, plus the design system's real
// signature surface. `designer/phase2-canva-gate.mjs` spawns
// `WebUIProbe --canva <port>` and drives this page in headless chromium.
//
// the island artifact is served from `.build/out/…/WebUICanvaWorkspaceIsland.wasm`
// at the stable alias (`/__assets/webui-canva-workspace.wasm`). absent, the
// alias answers 404 and the region stays server-rendered — the engine's
// documented degrade path, which is why a fresh clone runs
// `plugin wasm-island` before this probe means anything.
//
// the meta tag below is the gate's server identity: a stale process on the
// port answers without it.

/// the wasm artifact path, package-relative.
let canvaArtifactPath = ".build/out/Products/Release-webassembly-wasm32/WebUICanvaWorkspaceIsland.wasm"

/// the page: a toolbar strip, the workspace region and the sign-off panel.
struct CanvaDocument: View {
	/// the per-render token the server minted.
	let renderToken: String
	/// the gate's identity nonce, echoed into a head meta.
	let nonce: String
	/// whether the wasm artifact was found at startup.
	let artifactAvailable: Bool
	/// whether the development HUD is mounted (`?hud=1`).
	let hud: Bool

	init(renderToken: String = "", nonce: String = "", artifactAvailable: Bool = false, hud: Bool = false) {
		self.renderToken = renderToken
		self.nonce = nonce
		self.artifactAvailable = artifactAvailable
		self.hud = hud
	}

	func render(into buffer: inout HTMLBuffer) {
		var head = "<meta name=\"webui-canva-nonce\" content=\"\(htmlEscape(nonce))\">"
		head += "<meta name=\"webui-canva-artifact\" content=\"\(artifactAvailable ? "present" : "absent")\">"
		let document = WebUIDocument(
			title: "CanvaLite · phase 2",
			body: .trusted(canvaBody()),
			head: head,
			runtimeConfig: renderToken.isEmpty && !hud ? nil : RuntimeConfig(
				renderToken: renderToken.isEmpty ? nil : renderToken,
				capabilities: ["canva-workspace"],
				islandURLs: ["canva-workspace": "/__assets/webui-canva-workspace.wasm"],
				devHUD: hud ? true : nil
			),
			rawStyles: Self.styles
		)
		buffer.append(document.markup.html)
	}

	/// page-scoped styles: the stage fills the viewport and the canvas owns the
	/// pointer surface, so the browser never scrolls under a drag.
	static let styles: [String] = [
		".canva-page { display: flex; flex-direction: column; height: 100vh; min-height: 0; }",
		".canva-page__bar { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-2) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-raised); }",
		".canva-page__title { margin: 0; font-size: var(--font-size-sm); font-weight: var(--font-weight-semibold); }",
		".canva-page__main { display: flex; flex: 1 1 auto; min-height: 0; }",
		".canva-page__workspace { flex: 1 1 auto; min-width: 0; min-height: 0; display: flex; }",
		".canva-page__workspace > [data-webui-island] { display: flex; flex: 1 1 auto; min-width: 0; min-height: 0; }",
		".canva-page__side { width: 18rem; flex: 0 0 auto; border-inline-start: var(--border-width) solid var(--color-border); padding: var(--space-3); overflow: auto; background: var(--color-bg-subtle); display: flex; flex-direction: column; gap: var(--space-3); }",
		".canva { display: flex; flex-direction: column; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".canva__toolbar { display: flex; align-items: center; gap: var(--space-2); padding: var(--space-2) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-raised); flex-wrap: wrap; }",
		".canva__title { font-size: var(--font-size-xs); font-weight: var(--font-weight-semibold); margin-inline-end: var(--space-2); }",
		".canva__stage { position: relative; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".canva__surface { display: block; width: 100%; height: 100%; touch-action: none; cursor: crosshair; outline: none; }",
		".canva__status { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-1) var(--space-3); border-top: var(--border-width) solid var(--color-border); color: var(--color-text-muted); font-size: var(--font-size-xs); background: var(--color-bg-raised); }",
		".canva__count { font-family: var(--font-mono); color: var(--color-text); }",
		".canva-page__note { color: var(--color-text-muted); font-size: var(--font-size-xs); line-height: 1.5; }",
		".sigpad { max-width: none; }",
	]

	/// the page body: the workspace island beside the signature panel.
	func canvaBody() -> String {
		let input = "{\"count\":10000,\"seed\":7}"
		let args = "{\"input\":\(jsonString(input))}"
		let fallback = CanvaWorkspace.region(CanvaWorkspace.seed(input), width: nil).markup.html
		var html = "<div class=\"canva-page\">"
		html += "<div class=\"canva-page__bar\"><h1 class=\"canva-page__title\">CanvaLite · 10,000 shapes</h1>"
		html += "<span class=\"canva-page__note\" data-gfx-status>canvas 2d · wdl1</span></div>"
		html += "<div class=\"canva-page__main\">"
		html += "<div class=\"canva-page__workspace\">"
		html += "<div data-webui-island=\"canva-workspace\" data-webui-island-resize=\"true\" data-webui-args=\"\(htmlEscape(args))\">"
		html += fallback
		html += "</div>"
		html += "</div>"
		html += "<div class=\"canva-page__side\">"
		html += "<h2 class=\"canva-page__title\">Sign-off</h2>"
		html += WebUISignature("Sign here").markup.html
		html += "<p class=\"canva-page__note\">Pressure-aware smoothing, pointer capture, exported png.</p>"
		html += "</div>"
		html += "</div>"
		html += "</div>"
		return html
	}
}

/// one json string literal, escaped.
func jsonString(_ value: String) -> String {
	var result = "\""
	for scalar in value.unicodeScalars {
		switch scalar {
		case "\\": result += "\\\\"
		case "\"": result += "\\\""
		case "\n": result += "\\n"
		case "\r": result += "\\r"
		case "\t": result += "\\t"
		default:
			if scalar.value < 0x20 {
				result += String(format: "\\u%04x", scalar.value)
			} else {
				result.unicodeScalars.append(scalar)
			}
		}
	}
	return result + "\""
}

// MARK: - CanvaProbe

/// `WebUIProbe --canva [port]` — the phase-2 proof server.
enum CanvaProbe {
	/// the default port: :9127 is deliberate, every other gate owns its own.
	static let defaultPort = 9127

	static func run(port: Int) async throws {
		let nonce = ProcessInfo.processInfo.environment["WEBUI_CANVA_NONCE"] ?? ""
		let artifact = loadArtifact()
		var assets: [WebUIServerAsset] = []
		if let artifact {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-canva-workspace.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		} else {
			print("WebUIProbe --canva: no artifact at \(canvaArtifactPath) — the region will stay server-rendered; run `swift package --disable-sandbox plugin wasm-island`")
		}
		let router = Router {
			Route.page("/") { request in
				CanvaDocument(
					renderToken: request.renderToken.value,
					nonce: nonce,
					artifactAvailable: artifact != nil,
					hud: request.query["hud"] == "1"
				)
			}
		}
		let server = WebUIServer(
			router: router,
			config: WebUIServerConfig(port: port, assets: assets)
		)
		let group = ServiceGroup(
			services: [WebUIServerService(server: server)],
			gracefulShutdownSignals: [.sigterm, .sigint]
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this: the listener is already down.
		}
	}

	/// read the cross-built artifact, or `nil` when it has not been built.
	private static func loadArtifact() -> [UInt8]? {
		let path = FileManager.default.currentDirectoryPath + "/" + canvaArtifactPath
		guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
		return [UInt8](data)
	}
}
