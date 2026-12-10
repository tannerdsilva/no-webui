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

// MARK: - SheetsPageStyle

/// the sheets page's own style vocabulary, co-located with the markup it dresses.
///
/// the sheet's chrome is `SheetsStyle`'s catalog, declared with `SheetsLite`:
/// the region renders one `Style` token per element, so the page carries no rule
/// for any `.sheet…` class — the nine this page used to list stopped matching
/// anything when the region moved onto that scope, and they are deleted here
/// rather than kept as bytes that name nothing. what is left is the page frame's
/// own vocabulary, in the order the deleted `rawStyles` table carried it; the
/// selectors are the catalog's tokens, so no page rule can collide with a class
/// the shipped sheet also declares.
enum SheetsPageStyle: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [page, bar, title, note, main, workspace, island] }

	/// the page frame: a column that fills the viewport.
	static let page = Style([
		.display(.flex),
		decl(.flexDirection, "column"),
		.height(.custom("100vh")),
		.minHeight(.zero),
	])

	/// the header strip above the workspace.
	static let bar = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		decl(.gap, "var(--space-3)"),
		decl(.padding, "var(--space-2) var(--space-3)"),
		decl(.custom("border-bottom"), "var(--border-width) solid var(--color-border)"),
		decl(.custom("background"), "var(--color-bg-raised)"),
	])

	/// the page title in the header.
	static let title = Style([
		.margin(.zero),
		.fontSize(.sm),
		.fontWeight(.semibold),
	])

	/// the readout beside the title.
	static let note = Style([
		.color(.textMuted),
		.fontSize(.xs),
	])

	/// the workspace row: the region fills what the header leaves.
	static let main = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
	])

	/// the region's mount column, inset off the page's own edges.
	static let workspace = Style([
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minWidth(.zero),
		.minHeight(.zero),
		.display(.flex),
		decl(.padding, "var(--space-2)"),
	])

	/// the island mount: the region is the mount's whole box.
	///
	/// the rule the page used to write as `.sheets-page__workspace > [data-webui-island]`
	/// now lands on the mount element itself, so the selector names a node this
	/// page renders instead of an attribute a later wave might rename.
	static let island = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minWidth(.zero),
		.minHeight(.zero),
	])

	/// one declaration the typed factory list does not name, through the audited
	/// `raw` door.
	///
	/// the value is a literal, so a rejection is a programming error rather than a
	/// runtime input: it traps at the first render instead of shipping a rule that
	/// silently lost a declaration.
	private static func decl(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = StyleDecl.raw(property, value) else {
			preconditionFailure("SheetsPageStyle: a raw declaration is not legal css")
		}
		return declaration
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
			)
		)
	}

	/// the page body: the header and the sheet region.
	var sheetsBody: ViewNode {
		let input = "{\"rows\":1000000,\"columns\":100}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = SheetsLite.body(input, width: nil)
		return Div {
			Div {
				Heading("SheetsLite · 1,000,000 × 100", level: .h1).styled(SheetsPageStyle.title)
				Element(.span, [
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas 2d · wdl1")
				}.styled(SheetsPageStyle.note)
			}.styled(SheetsPageStyle.bar)
			Div {
				Div {
					Element(.div, [
						.custom(name: "data-webui-island", value: "workspaces"),
						.custom(name: "data-webui-island-resize", value: "true"),
						.custom(name: "data-webui-args", value: args),
					]) {
						fallback
					}.styled(SheetsPageStyle.island)
				}.styled(SheetsPageStyle.workspace)
			}.styled(SheetsPageStyle.main)
		}.styled(SheetsPageStyle.page).styleScope(SheetsPageStyle.self)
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
