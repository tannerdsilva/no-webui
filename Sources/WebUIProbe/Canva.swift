import Foundation
import WebUI
import WebUICanvaWorkspace
import WebUIDesignSystem
import WebUIServer
import WebUISignaturePad

// MARK: - Phase 2 CanvaLite probe
//
// the proof page for the canvas pipeline: a ten-thousand-shape editing
// workspace hosted by a `.graphics` island, plus the design system's real
// signature surface — mounted as its own capability island.
// `designer/phase2-canva-gate.mjs` spawns `WebUIProbe --canva <port>` and drives
// this page in headless chromium.
//
// both island artifacts are served from `.build/out/…/` at the stable aliases
// (`/__assets/webui-canva-workspace.wasm`, `/__assets/webui-signature.wasm`).
// absent, an alias answers 404 and that region stays server-rendered — the
// engine's documented degrade path, which is why a fresh clone runs
// `plugin wasm-island` before this probe means anything.
//
// the meta tags below are the gate's server identity: a stale process on the
// port answers without them.

/// the wasm artifact path, package-relative.
let canvaArtifactPath = ".build/out/Products/Release-webassembly-wasm32/WebUICanvaWorkspaceIsland.wasm"

/// the signature pad's artifact path, package-relative.
let signatureArtifactPath = ".build/out/Products/Release-webassembly-wasm32/WebUISignatureIsland.wasm"

/// read a cross-built artifact at `path`, or `nil` when it has not been built.
func loadProbeArtifact(at path: String, label: String) -> [UInt8]? {
	let full = FileManager.default.currentDirectoryPath + "/" + path
	guard let data = FileManager.default.contents(atPath: full), !data.isEmpty else {
		print("WebUIProbe \(label): no artifact at \(path) — the region will stay server-rendered; run `swift package --disable-sandbox plugin wasm-island`")
		return nil
	}
	return [UInt8](data)
}

/// the canva page's artifacts, loaded once per process so the page's
/// `present`/`absent` metas and the served assets cannot disagree.
enum CanvaArtifacts {
	/// the selector that launched this process, for the absent-artifact note.
	static let label = CommandLine.arguments.contains("--canva-sync") ? "--canva-sync" : "--canva"
	static let workspace = loadProbeArtifact(at: canvaArtifactPath, label: label)
	static let signature = loadProbeArtifact(at: signatureArtifactPath, label: label)
}

/// the region div an `IslandView` emits, for a probe that renders an island's
/// fallback from the capability library (the product conformance that names the
/// island lives in the wasm-only target, which this host binary does not link).
struct RegionMount: View {
	let name: String
	let argsJSON: String
	let resize: Bool
	let fallback: ViewNode

	func render(into buffer: inout HTMLBuffer) {
		buffer.append(islandRegionMarkup(name: name, argsJSON: argsJSON, resize: resize, fallback: fallback.markup.html))
	}
}

/// the page: a toolbar strip, the workspace region and the sign-off panel.
struct CanvaDocument: View {
	/// the per-render token the server minted.
	let renderToken: String
	/// the gate's identity nonce, echoed into a head meta.
	let nonce: String
	/// whether the wasm artifact was found at startup.
	let artifactAvailable: Bool
	/// whether the signature pad's artifact was found at startup.
	let signatureAvailable: Bool
	/// whether the development HUD is mounted (`?hud=1`).
	let hud: Bool
	/// the build stamp the app minted, folded into the page's config.
	let buildStamp: String?

	init(
		renderToken: String = "",
		nonce: String = "",
		artifactAvailable: Bool = false,
		signatureAvailable: Bool = false,
		hud: Bool = false,
		buildStamp: String? = nil
	) {
		self.renderToken = renderToken
		self.nonce = nonce
		self.artifactAvailable = artifactAvailable
		self.signatureAvailable = signatureAvailable
		self.hud = hud
		self.buildStamp = buildStamp
	}

	var body: some View {
		WebUIDocument(
			title: "CanvaLite · phase 2",
			body: { canvaBody },
			headContent: HeadContent {
				HeadContent.meta(name: "webui-canva-nonce", content: nonce)
				HeadContent.meta(name: "webui-canva-artifact", content: artifactAvailable ? "present" : "absent")
				HeadContent.meta(name: "webui-signature-artifact", content: signatureAvailable ? "present" : "absent")
			},
			runtimeConfig: renderToken.isEmpty && !hud ? nil : RuntimeConfig(
				renderToken: renderToken.isEmpty ? nil : renderToken,
				capabilities: [CanvaWorkspace.islandName, SignaturePad.islandName],
				islandURLs: [
					CanvaWorkspace.islandName: "/__assets/webui-canva-workspace.wasm",
					SignaturePad.islandName: "/__assets/webui-signature.wasm",
				],
				devHUD: hud ? true : nil,
				buildStamp: buildStamp
			),
			rawStyles: Self.styles
		)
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
	var canvaBody: ViewNode {
		let input = "{\"count\":10000,\"seed\":7}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = CanvaWorkspace.region(CanvaWorkspace.seed(input), width: nil)
		return Div(class: "canva-page") {
			Div(class: "canva-page__bar") {
				Heading("CanvaLite · 10,000 shapes", level: .h1, class: "canva-page__title")
				Element(.span, [
					.class(ClassName("canva-page__note")),
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas 2d · wdl1")
				}
			}
			Div(class: "canva-page__main") {
				Div(class: "canva-page__workspace") {
					// the workspace mount: the same region markup `IslandView`
					// emits, seeded from the same body the artifact runs.
					Element(.div, [
						.custom(name: "data-webui-island", value: CanvaWorkspace.islandName),
						.custom(name: "data-webui-island-resize", value: "true"),
						.custom(name: "data-webui-args", value: args),
					]) {
						fallback
					}
				}
				Div(class: "canva-page__side") {
					Heading("Sign-off", level: .h2, class: "canva-page__title")
					// the pad is a capability island, not a static view: the engine
					// fetches `/__assets/webui-signature.wasm` and mounts the region,
					// and the region's first paint is the same `region` markup an
					// absent artifact leaves in place.
					RegionMount(
						name: SignaturePad.islandName,
						argsJSON: islandArgsJSON("Sign here"),
						resize: true,
						fallback: SignaturePad.region(SignaturePad.initialState(from: "Sign here"), width: nil)
					)
					Element(.p, [.class(ClassName("canva-page__note"))]) {
						Text("Pressure-aware smoothing, pointer capture, exported png.")
					}
				}
			}
		}.viewNode
	}
}

// MARK: - page and app

/// `/` — the canva document, rendered per request.
struct CanvaPage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		CanvaDocument(
			renderToken: runtime.renderToken ?? request.renderToken.value,
			nonce: ProcessInfo.processInfo.environment["WEBUI_CANVA_NONCE"] ?? "",
			artifactAvailable: CanvaArtifacts.workspace != nil,
			signatureAvailable: CanvaArtifacts.signature != nil,
			hud: request.query["hud"] == "1",
			buildStamp: runtime.buildStamp
		)
	}
}

struct CanvaPath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// `WebUIProbe --canva [port]` — the phase-2 proof server.
struct CanvaProbeApp: WebApp {
	/// the default port: :9127 is deliberate, every other gate owns its own.
	static let defaultPort = 9127

	let port: Int

	init() {
		self.port = selectorPort("--canva", default: CanvaProbeApp.defaultPort)
	}

	var configuration: WebUIServerConfig {
		var assets: [WebUIServerAsset] = []
		if let artifact = CanvaArtifacts.workspace {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-canva-workspace.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		}
		if let signature = CanvaArtifacts.signature {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-signature.wasm",
				signature,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		}
		return WebUIServerConfig(port: port, assets: assets)
	}

	var body: [WebSceneItem] {
		WebSceneItem.page(CanvaPath.self, CanvaPage.self)
	}
}
