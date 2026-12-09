import Foundation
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

/// the sheets page's artifact, loaded once per process.
enum SheetsArtifacts {
	static let workspaces = loadProbeArtifact(at: sheetsArtifactPath, label: "--sheets")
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
	/// the build stamp the app minted, folded into the page's config.
	let buildStamp: String?

	init(
		renderToken: String = "",
		nonce: String = "",
		artifactAvailable: Bool = false,
		hud: Bool = false,
		buildStamp: String? = nil
	) {
		self.renderToken = renderToken
		self.nonce = nonce
		self.artifactAvailable = artifactAvailable
		self.hud = hud
		self.buildStamp = buildStamp
	}

	var body: some View {
		WebUIDocument(
			title: "SheetsLite · phase 4",
			body: { sheetsBody },
			headContent: HeadContent {
				HeadContent.meta(name: "webui-sheets-nonce", content: nonce)
				HeadContent.meta(name: "webui-sheets-artifact", content: artifactAvailable ? "present" : "absent")
			},
			runtimeConfig: renderToken.isEmpty && !hud ? nil : RuntimeConfig(
				renderToken: renderToken.isEmpty ? nil : renderToken,
				// the island's name mounts it; `input` is the grant that makes the
				// engine load the domain-agnostic surface shim (clipboard, IME,
				// keymap) instead of the legacy gfx interpreter.
				capabilities: ["workspaces", "input"],
				islandURLs: ["workspaces": "/__assets/webui-workspaces.wasm"],
				devHUD: hud ? true : nil,
				buildStamp: buildStamp
			),
			rawStyles: Self.styles
		)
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
	var sheetsBody: ViewNode {
		let input = "{\"rows\":1000000,\"columns\":100}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = SheetsLite.body(input, width: nil)
		return Div(class: "sheets-page") {
			Div(class: "sheets-page__bar") {
				Heading("SheetsLite · 1,000,000 × 100", level: .h1, class: "sheets-page__title")
				Element(.span, [
					.class(ClassName("sheets-page__note")),
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas 2d · wdl1")
				}
			}
			Div(class: "sheets-page__main") {
				Div(class: "sheets-page__workspace") {
					Element(.div, [
						.custom(name: "data-webui-island", value: "workspaces"),
						.custom(name: "data-webui-island-resize", value: "true"),
						.custom(name: "data-webui-args", value: args),
					]) {
						fallback
					}
				}
			}
		}.viewNode
	}
}

// MARK: - page and app

/// `/` — the sheets document, rendered per request.
struct SheetsPage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		SheetsDocument(
			renderToken: runtime.renderToken ?? request.renderToken.value,
			nonce: ProcessInfo.processInfo.environment["WEBUI_SHEETS_NONCE"] ?? "",
			artifactAvailable: SheetsArtifacts.workspaces != nil,
			hud: request.query["hud"] == "1",
			buildStamp: runtime.buildStamp
		)
	}
}

struct SheetsPath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// `WebUIProbe --sheets [port]` — the phase-4 proof server.
struct SheetsProbeApp: WebApp {
	/// :9128 is deliberate: every other gate owns its own port.
	static let defaultPort = 9128

	let port: Int

	init() {
		self.port = selectorPort("--sheets", default: SheetsProbeApp.defaultPort)
	}

	var configuration: WebUIServerConfig {
		var assets: [WebUIServerAsset] = []
		if let artifact = SheetsArtifacts.workspaces {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-workspaces.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		}
		return WebUIServerConfig(port: port, assets: assets)
	}

	var body: [WebSceneItem] {
		WebSceneItem.page(SheetsPath.self, SheetsPage.self)
	}
}
