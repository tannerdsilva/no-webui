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

// MARK: - CanvaPageStyle

/// the canva page's own style vocabulary, co-located with the markup it dresses.
///
/// every rule this page's own elements render is a `Style`, in the order the
/// deleted `rawStyles` table carried it, so the document's walk compiles them
/// into `@layer host` beside the sheet. the island mount the page builds carries
/// its own token instead of matching `[data-webui-island]`, so that rule names a
/// node this page renders rather than an attribute a later wave might rename.
///
/// the region's *own* classes are the one thing the page cannot address by
/// token: `CanvaStyle.Class` names them in `WebUICanvaWorkspace`, and a `Style`
/// is selected by its own token, so only that target can render the class its
/// rules are keyed on. ``regionStyles`` is that remaining selector table,
/// documented there.
enum CanvaPageStyle: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [page, bar, title, main, workspace, island, side, note] }

	/// the page frame: a column that fills the viewport.
	static let page = Style([
		.display(.flex),
		decl(.flexDirection, "column"),
		.height(.custom("100vh")),
		.minHeight(.zero),
	])

	/// the header strip: the title and the canvas-status readout.
	static let bar = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		decl(.gap, "var(--space-3)"),
		decl(.padding, "var(--space-2) var(--space-3)"),
		decl(.custom("border-bottom"), "var(--border-width) solid var(--color-border)"),
		decl(.custom("background"), "var(--color-bg-raised)"),
	])

	/// the page title in the header and the side panel's heading.
	static let title = Style([
		.margin(.zero),
		.fontSize(.sm),
		.fontWeight(.semibold),
	])

	/// the workspace row: the artboard column beside the sign-off panel.
	static let main = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
	])

	/// the artboard's mount column.
	static let workspace = Style([
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minWidth(.zero),
		.minHeight(.zero),
		.display(.flex),
	])

	/// the island mount: the artboard region is the mount's whole box.
	///
	/// the rule the page used to write as `.canva-page__workspace > [data-webui-island]`
	/// now lands on the mount element itself, so the selector names a node this
	/// page renders instead of an attribute a later wave might rename.
	static let island = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minWidth(.zero),
		.minHeight(.zero),
	])

	/// the sign-off panel beside the artboard.
	static let side = Style([
		.width(.rem(18)),
		.flex(FlexShorthand(grow: 0, shrink: 0, basis: .auto)),
		decl(.custom("border-inline-start"), "var(--border-width) solid var(--color-border)"),
		decl(.padding, "var(--space-3)"),
		.overflow(.auto),
		decl(.custom("background"), "var(--color-bg-subtle)"),
		.display(.flex),
		decl(.flexDirection, "column"),
		decl(.gap, "var(--space-3)"),
	])

	/// the muted caption under the header and in the panel.
	static let note = Style([
		.color(.textMuted),
		.fontSize(.xs),
		decl(.custom("line-height"), "1.5"),
	])

	/// the region's own rules, which only the region can name.
	///
	/// `WebUICanvaWorkspace` spells these seven classes (`CanvaStyle.Class`) and
	/// its `StyleScope` catalog is empty by that target's decision (T22): a `Style`
	/// is addressed by its own token, so a rule for `.canva__surface` cannot be
	/// written here — the region must render the token first. until
	/// `CanvaWorkspace` adopts `.styled(…)` for its chrome, this page keeps the
	/// declarations as a selector table; it is the one `[String]` css payload the
	/// four workspace probes still carry, and the declarations are byte-identical
	/// to the ones this page has always served.
	static let regionStyles: [String] = [
		".canva { display: flex; flex-direction: column; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".canva__toolbar { display: flex; align-items: center; gap: var(--space-2); padding: var(--space-2) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-raised); flex-wrap: wrap; }",
		".canva__title { font-size: var(--font-size-xs); font-weight: var(--font-weight-semibold); margin-inline-end: var(--space-2); }",
		".canva__stage { position: relative; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".canva__surface { display: block; width: 100%; height: 100%; touch-action: none; cursor: crosshair; outline: none; }",
		".canva__status { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-1) var(--space-3); border-top: var(--border-width) solid var(--color-border); color: var(--color-text-muted); font-size: var(--font-size-xs); background: var(--color-bg-raised); }",
		".canva__count { font-family: var(--font-mono); color: var(--color-text); }",
	]

	/// one declaration the typed factory list does not name, through the audited
	/// `raw` door.
	///
	/// the value is a literal, so a rejection is a programming error rather than a
	/// runtime input: it traps at the first render instead of shipping a rule that
	/// silently lost a declaration.
	private static func decl(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = StyleDecl.raw(property, value) else {
			preconditionFailure("CanvaPageStyle: a raw declaration is not legal css")
		}
		return declaration
	}
}

// MARK: - CanvaSignatureStyle

/// the signature pad's frame inside this page, as its own scope.
///
/// it is not part of ``CanvaPageStyle`` because the phase-3 page renders the same
/// chrome without a pad, and a catalog is shipped whole: a rule in the shared
/// scope that no phase-3 element names would be exactly the bytes-matching-
/// nothing the type system exists to prevent.
///
/// the sheet gives `.sigpad` a `26rem` ceiling; the panel the pad rides is
/// narrower than that, and the pad is the panel's whole width. the override is a
/// `.descendant` branch of the wrapper this scope names, so it reaches the pad
/// inside this page and no other `.sigpad` on the document — the declaration the
/// page used to leak globally as a bare selector.
enum CanvaSignatureStyle: StyleScope {
	/// every style the pad's mount can render, in emit order.
	static var allStyles: [Style] { [pad] }

	/// the pad's frame: the sheet's ceiling lifted, and only under this wrapper.
	static let pad = Style([
		decl(.maxWidth, "none"),
	], branches: [
		.descendant(.sheet(SheetClass.sigpad)),
	])

	/// one declaration the typed factory list does not name, through the audited
	/// `raw` door.
	private static func decl(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = StyleDecl.raw(property, value) else {
			preconditionFailure("CanvaSignatureStyle: a raw declaration is not legal css")
		}
		return declaration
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
			// the region's own selectors, which only the region can name — see
			// ``CanvaPageStyle/regionStyles``.
			rawStyles: CanvaPageStyle.regionStyles
		)
	}

	/// the page body: the workspace island beside the signature panel.
	var canvaBody: ViewNode {
		let input = "{\"count\":10000,\"seed\":7}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = CanvaWorkspace.region(CanvaWorkspace.seed(input), width: nil)
		return Div {
			Div {
				Heading("CanvaLite · 10,000 shapes", level: .h1).styled(CanvaPageStyle.title)
				Element(.span, [
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas 2d · wdl1")
				}.styled(CanvaPageStyle.note)
			}.styled(CanvaPageStyle.bar)
			Div {
				Div {
					// the workspace mount: the same region markup `IslandView`
					// emits, seeded from the same body the artifact runs.
					Element(.div, [
						.custom(name: "data-webui-island", value: CanvaWorkspace.islandName),
						.custom(name: "data-webui-island-resize", value: "true"),
						.custom(name: "data-webui-args", value: args),
					]) {
						fallback
					}.styled(CanvaPageStyle.island)
				}.styled(CanvaPageStyle.workspace)
				Div {
					Heading("Sign-off", level: .h2).styled(CanvaPageStyle.title)
					// the pad is a capability island, not a static view: the engine
					// fetches `/__assets/webui-signature.wasm` and mounts the region,
					// and the region's first paint is the same `region` markup an
					// absent artifact leaves in place. the wrapper is what scopes the
					// page's `.sigpad` override to this panel.
					Div {
						RegionMount(
							name: SignaturePad.islandName,
							argsJSON: islandArgsJSON("Sign here"),
							resize: true,
							fallback: SignaturePad.region(SignaturePad.initialState(from: "Sign here"), width: nil)
						)
					}.styled(CanvaSignatureStyle.pad)
					Element(.p, []) {
						Text("Pressure-aware smoothing, pointer capture, exported png.")
					}.styled(CanvaPageStyle.note)
				}.styled(CanvaPageStyle.side)
			}.styled(CanvaPageStyle.main)
		}.styled(CanvaPageStyle.page).styleScope(CanvaPageStyle.self)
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
