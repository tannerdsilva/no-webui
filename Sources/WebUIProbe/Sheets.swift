import Foundation
import ServiceLifecycle
import WebUI
import WebUIDesignSystem
import WebUIWorkspaces
import WebUIServer

// MARK: - Phase 4 SheetsLite probe
//
// the proof page for the grid engine: a million-row canvas spreadsheet hosted
// by a `.graphics` + `.worker` island. `designer/phase4-sheets-gate.mjs`
// spawns `WebUIProbe --sheets <port>` and drives this page in headless
// chromium.
//
// the artifact is served at `/__assets/webui-workspaces.wasm`. absent, the
// alias answers 404 and the region stays server-rendered — the engine's
// documented degrade path, which is why a fresh clone runs `plugin wasm-island`
// before this probe means anything.
//
// the meta tag is the gate's server identity: a stale process on the port
// answers without it.

/// the wasm artifact path, package-relative.
let sheetsArtifactPath = ".build/out/Products/Release-webassembly-wasm32/WebUIWorkspacesIsland.wasm"

/// `WebUIProbe --sheets [port]` — the phase-4 proof server.
enum SheetsProbe {
	/// :9128 is deliberate: every other gate owns its own port.
	static let defaultPort = 9128

	static func run(port: Int) async throws {
		let nonce = ProcessInfo.processInfo.environment["WEBUI_SHEETS_NONCE"] ?? ""
		let artifact = loadArtifact()
		var assets: [WebUIServerAsset] = []
		if let artifact {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-workspaces.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		} else {
			print("WebUIProbe --sheets: no artifact at \(sheetsArtifactPath) — the region will stay server-rendered; run `swift package --disable-sandbox plugin wasm-island`")
		}
		let router = Router {
			Route.page("/") { request in
				SheetsDocument(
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
		let path = FileManager.default.currentDirectoryPath + "/" + sheetsArtifactPath
		guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
		return [UInt8](data)
	}
}

// MARK: - SheetsDocument

/// the page: a header, the sheet region and a footer.
struct SheetsDocument: View {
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
		var head = "<meta name=\"webui-sheets-nonce\" content=\"\(htmlEscape(nonce))\">"
		head += "<meta name=\"webui-sheets-artifact\" content=\"\(artifactAvailable ? "present" : "absent")\">"
		let document = WebUIDocument(
			title: "SheetsLite · phase 4",
			body: .trusted(sheetsBody()),
			head: head,
			runtimeConfig: renderToken.isEmpty && !hud ? nil : RuntimeConfig(
				renderToken: renderToken.isEmpty ? nil : renderToken,
				// the island's name mounts it; `input` is the grant that makes the
				// engine load the domain-agnostic surface shim (clipboard, IME,
				// keymap) instead of the legacy gfx interpreter.
				capabilities: ["workspaces", "input"],
				islandURLs: ["workspaces": "/__assets/webui-workspaces.wasm"],
				devHUD: hud ? true : nil
			),
			rawStyles: Self.styles
		)
		buffer.append(document.markup.html)
	}

	/// page-scoped styles: the sheet fills the viewport, and the canvas owns the
	/// pointer surface so the browser never scrolls under a wheel.
	static let styles: [String] = [
		".sheets-page { display: flex; flex-direction: column; height: 100vh; min-height: 0; }",
		".sheets-page__bar { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-2) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-raised); }",
		".sheets-page__title { margin: 0; font-size: var(--font-size-sm); font-weight: var(--font-weight-semibold); }",
		".sheets-page__note { color: var(--color-text-muted); font-size: var(--font-size-xs); }",
		".sheets-page__main { display: flex; flex: 1 1 auto; min-height: 0; }",
		".sheets-page__workspace { flex: 1 1 auto; min-width: 0; min-height: 0; display: flex; padding: var(--space-2); }",
		".sheets-page__workspace > [data-webui-island] { display: flex; flex: 1 1 auto; min-width: 0; min-height: 0; }",
		".sheet { display: flex; flex-direction: column; flex: 1 1 auto; min-height: 0; min-width: 0; border: var(--border-width) solid var(--color-border); border-radius: var(--radius-md); overflow: hidden; background: var(--color-bg-raised); }",
		".sheet__bar { display: flex; align-items: center; gap: var(--space-2); padding: var(--space-1) var(--space-2); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-subtle); flex-wrap: wrap; }",
		".sheet__title { font-size: var(--font-size-xs); font-weight: var(--font-weight-semibold); }",
		".sheet__meta { color: var(--color-text-muted); font-size: var(--font-size-xs); font-family: var(--font-mono); margin-inline-end: auto; }",
		".sheet__surface { position: relative; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".sheet__canvas { display: block; width: 100%; height: 100%; touch-action: none; cursor: cell; outline: none; }",
		".sheet__status { display: flex; align-items: center; justify-content: space-between; gap: var(--space-2); padding: var(--space-1) var(--space-2); border-top: var(--border-width) solid var(--color-border); font-size: var(--font-size-xs); color: var(--color-text-muted); background: var(--color-bg-raised); }",
		".sheet__stat { font-family: var(--font-mono); color: var(--color-text); }",
		".sheet__hint { color: var(--color-text-muted); }",
	]

	/// the page body: the header and the sheet region.
	func sheetsBody() -> String {
		let input = "{\"rows\":1000000,\"columns\":100}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = SheetsLite.body(input, width: nil).markup.html
		var html = "<div class=\"sheets-page\">"
		html += "<div class=\"sheets-page__bar\"><h1 class=\"sheets-page__title\">SheetsLite · 1,000,000 × 100</h1>"
		html += "<span class=\"sheets-page__note\" data-gfx-status>canvas 2d · wdl1</span></div>"
		html += "<div class=\"sheets-page__main\">"
		html += "<div class=\"sheets-page__workspace\">"
		html += "<div data-webui-island=\"workspaces\" data-webui-island-resize=\"true\" data-webui-args=\"\(htmlEscape(args))\">"
		html += fallback
		html += "</div>"
		html += "</div>"
		html += "</div>"
		html += "</div>"
		return html
	}
}
