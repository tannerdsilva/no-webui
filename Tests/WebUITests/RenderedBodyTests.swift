import Foundation
import Testing
import WebUI
import WebUIWire
import WebUICanvas
import WebUIDesignSystem
import WebUIServer

// MARK: - B-D2: the rendered-body document seam
//
// a render pass produces two things together: the body's bytes and the
// `DocumentManifest` the same walk harvested. `RenderedBody` carries both
// through one typed value — `UnsafeMarkup` has no public initializer, so only a
// render pass hands one over — and `WebUIDocument(rendered:)` folds the
// manifest's facts (compiled styles, island grants, the wasm CSP source) the
// way an equivalent `@ViewBuilder` body document folds its own walk. these
// tests pin the value, the document parity, the two host doors
// (`HostedDocument.renderedBody`, `plainDocument`), the scene document arm and
// the `CanvaSVG` view.

// MARK: - fixtures

/// the fixture body's one declared style: `padding: 4px`.
private let renderedFixtureStyle = Style([StyleDecl.padding(.px(4))])

/// the rule the walk's compiled sheet must carry for ``renderedFixtureStyle``.
private var renderedFixtureRule: String {
	".\(renderedFixtureStyle.token.cssClass){padding:4px;}"
}

/// a capability island the fixture body mounts, so one walk harvests a style
/// and an island descriptor together.
private struct RenderedProbeIsland: Island {
	static let name = "probe"
	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("probe \(input)"))
	}
}

/// the fixture body: a styled element beside an island mount.
private func renderedFixtureBody() -> ViewNode {
	ViewNode.group([
		ViewNode.styleScope(
			[renderedFixtureStyle],
			children: ViewNode.element(
				tag: .div,
				attributes: [.styled(renderedFixtureStyle)],
				children: .text("styled body")
			)
		),
		IslandView(RenderedProbeIsland.self, input: "seed").viewNode,
	])
}

/// one render walk of `node`: the body's bytes and the manifest it recorded.
private func renderedWalk(_ node: ViewNode) throws -> (bytes: String, manifest: DocumentManifest) {
	var manifest: DocumentManifest? = DocumentManifest()
	var buffer = HTMLBuffer()
	node.render(into: &buffer, harvesting: &manifest)
	return (buffer.finish(), try #require(manifest))
}

/// the per-render nonce, normalized so two documents compare byte for byte.
private func scrubbedNonces(_ html: String) -> String {
	html
		.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
		.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
}

/// the decoded `webui-config` meta content — what the engine reads.
private func decodedConfig(from html: String) -> String? {
	guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
	      let end = html[start...].range(of: #"">"#) else { return nil }
	return String(html[start..<end.lowerBound])
		.replacingOccurrences(of: "&quot;", with: "\"")
		.replacingOccurrences(of: "&#39;", with: "'")
		.replacingOccurrences(of: "&lt;", with: "<")
		.replacingOccurrences(of: "&gt;", with: ">")
		.replacingOccurrences(of: "&amp;", with: "&")
}

/// the source of the host's session-page file, for the no-`Raw` source pin.
private func sessionPagesSource() throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(
				contentsOf: url.appendingPathComponent("Sources/WebUIHost/SessionPages.swift"),
				encoding: .utf8
			)
		}
	}
	throw RenderedBodyTestError.sourceNotFound
}

private enum RenderedBodyTestError: Error {
	case sourceNotFound
}

// MARK: - scene fixtures

/// the page the rendered-body scene arm serves: one styled control reading its
/// state, so the document the route answers proves the loop's manifest arrived.
private struct RenderedScenePage: SceneStatefulPage {
	typealias State = Int

	func initialState() -> Int { 0 }

	func body(_ state: Binding<Int>) -> some View {
		Div {
			Span { Text("count: \(state.wrappedValue)") }.styled(renderedFixtureStyle)
			IslandView(RenderedProbeIsland.self, input: "seed")
		}
	}
}

private struct RenderedScenePath: StaticRoutePath {
	static let pattern: PathPattern = "/rendered-scene"
}

/// the rendered-body document door: the body and its manifest straight into
/// `WebUIDocument`'s rendered initializer — no `Raw`, no hand-passed styles.
private func renderedSceneDocument(_ body: RenderedBody, _ runtime: RuntimeConfig) -> any BufferRendering {
	WebUIDocument(title: "rendered scene", runtimeConfig: runtime, rendered: body)
}

private struct RenderedSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.rendered(
			RenderedScenePath.self,
			RenderedScenePage.self,
			store: nil,
			document: renderedSceneDocument
		)
	}
}

private let renderedSceneStamp = "0123456789ab"

// MARK: - the suite

@Suite("rendered body")
struct RenderedBodyTests {

	// MARK: - RenderedBody

	@Test("RenderedBody carries its markup and manifest, and defaults to an empty manifest")
	func renderedBodyCarriesMarkupAndManifest() throws {
		let bare = RenderedBody(markup: .trusted("<p>x</p>"))
		#expect(bare.markup == .trusted("<p>x</p>"))
		#expect(bare.markup.html == "<p>x</p>")
		#expect(bare.manifest.styles.isEmpty)
		#expect(bare.manifest.islands.isEmpty)
		#expect(bare.manifest.compiledStyles.css.isEmpty)

		// a walked body carries the facts its own pass recorded
		let walked = try renderedWalk(renderedFixtureBody())
		let body = RenderedBody(markup: .trusted(walked.bytes), manifest: walked.manifest)
		#expect(body.markup.html == walked.bytes)
		#expect(body.manifest.styles == [renderedFixtureStyle])
		#expect(body.manifest.islands.map(\.name) == ["probe"])
		#expect(body.manifest.compiledStyles.css.contains(renderedFixtureRule))
		#expect(body.manifest.compiledStyles.ruleCount == 1)
	}

	// MARK: - WebUIDocument(rendered:)

	@Test("a rendered-body document emits the same bytes as the @ViewBuilder body document")
	func renderedDocumentMatchesBuilderDocument() throws {
		let node = renderedFixtureBody()
		let walked = try renderedWalk(node)
		let body = RenderedBody(markup: .trusted(walked.bytes), manifest: walked.manifest)

		let rendered = WebUIDocument(title: "fixture", includeRuntime: false, rendered: body).markup.html
		let builder = WebUIDocument(title: "fixture", body: { node }, includeRuntime: false).markup.html

		// the only per-render byte is the nonce each document mints
		#expect(scrubbedNonces(rendered) == scrubbedNonces(builder))
		#expect(rendered.contains("styled body"))
		#expect(rendered.contains("data-webui-island=\"probe\""))

		// the manifest's compiled styles land once, as one host-layer block
		#expect(rendered.contains("@layer host{"))
		#expect(rendered.components(separatedBy: "@layer host{").count == 2, "one host block for the page")
		#expect(rendered.contains(renderedFixtureRule))
		#expect(
			rendered.components(separatedBy: renderedFixtureRule).count == 2,
			"one rule for the style, not one per element or pass"
		)
		// and the rendered document's own report agrees with the builder's walk
		#expect(WebUIDocument(title: "fixture", includeRuntime: false, rendered: body).harvestedManifest.styles == [renderedFixtureStyle])
	}

	@Test("the rendered init folds the manifest's islands into the runtime config and the wasm CSP source")
	func renderedDocumentFoldsManifestIslands() throws {
		// the manifest alone grants: the bytes carry no `data-webui-island`
		// attribute for a scan to find, so only the folded descriptor can
		// produce the capability, the island url and `'wasm-unsafe-eval'`.
		var manifest = DocumentManifest()
		manifest.record(island: IslandDescriptor(name: "chart"), resizes: false)
		let html = WebUIDocument(
			title: "manifest grant",
			rendered: RenderedBody(markup: .trusted("<p>x</p>"), manifest: manifest)
		).markup.html

		#expect(!html.contains("data-webui-island"))
		let config = try #require(decodedConfig(from: html))
		#expect(config.contains(#""capabilities":["chart"]"#))
		#expect(config.contains("\"islandURLs\":{\"chart\":\"\(FrameworkIslands.chart.hashedPath)\"}"))
		#expect(html.contains("'wasm-unsafe-eval'"), "a manifest island grants the wasm CSP source")

		// the same bytes with an empty manifest fold nothing
		let bare = WebUIDocument(
			title: "manifest grant",
			rendered: RenderedBody(markup: .trusted("<p>x</p>"))
		).markup.html
		let bareConfig = try #require(decodedConfig(from: bare))
		#expect(!bareConfig.contains("chart"))
		#expect(!bare.contains("'wasm-unsafe-eval'"))
		#expect(!bare.contains("@layer host"))
	}

	@Test("a rendered-body document with includeRuntime false ships no runtime")
	func renderedDocumentWithoutRuntime() throws {
		// a body that mounts nothing: the island fold is its own grant (a
		// mounted island boots the config even with includeRuntime false), so
		// the plain page is the fixture here.
		let body = RenderedBody(markup: .trusted("<p>x</p>"))
		let html = WebUIDocument(title: "fixture", includeRuntime: false, rendered: body).markup.html

		#expect(!html.contains("webui-engine.js"))
		#expect(!html.contains("webui-config"))
		#expect(!html.contains("/ui/webui-shell.js"))
		#expect(!html.contains("wasm-unsafe-eval"))
		#expect(html.contains("<p>x</p>"))

		// the same body with the runtime on boots the engine
		let live = WebUIDocument(title: "fixture", rendered: body).markup.html
		#expect(live.contains("webui-engine.js"))
		#expect(live.contains("webui-config"))
	}

	// MARK: - SessionPages.plainDocument
	//
	// the host doors (`HostedDocument.renderedBody` and `plainDocument`) live
	// in `WebUIHost`, which `WebUITests` does not depend on; their behavioural
	// tests live in `Tests/WebUIServerTests/RenderedBodyHostTests.swift`. the
	// source pin below holds the no-`Raw` contract here.

	@Test("plainDocument's source hands the rendered body to WebUIDocument with no Raw")
	func plainDocumentSourceHasNoRawSeam() throws {
		let source = try sessionPagesSource()
		let start = try #require(
			source.range(of: "public static func plainDocument("),
			"plainDocument is gone from SessionPages.swift"
		)
		#expect(
			source.contains("styleSharding: StyleSharding = .full"),
			"plainDocument lost its defaulted styleSharding parameter"
		)
		let rest = source[start.lowerBound...]
		let end = try #require(rest.range(of: "// MARK: rendering"))
		let body = rest[..<end.lowerBound]

		#expect(!body.contains("Raw("), "plainDocument must not re-trust the body through Raw")
		#expect(body.contains("WebUIDocument("))
		#expect(body.contains("doc.renderedBody"))
		#expect(body.contains("inPageRegion()"))
	}

	// MARK: - CanvaSVG

	@Test("CanvaSVG renders the exact CanvaRenderer.svg bytes")
	func canvaSVGRendersRendererBytes() {
		let scene = CanvaScene(count: 4, seed: 7)
		let camera = CanvasCamera(viewport: SizeF(width: 320, height: 200), zoom: 1, dpr: 1)
		let expected = CanvaRenderer.svg(scene: scene, camera: camera)
		let view = CanvaSVG(scene: scene, camera: camera)

		#expect(view.markup == expected)
		#expect(view.markup.html == expected.html)
		#expect(view.markup.html.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\""))
		#expect(view.markup.html.contains("<rect "), "the fixture frame must draw a shape")

		// as a view it emits the same bytes at its place in the page
		let html = view.markup.html
		#expect(Div(id: "board") { view }.markup.html == "<div id=\"board\">\(html)</div>")

		// the accessibility label rides the root the same way the renderer puts it
		let labeled = CanvaSVG(scene: scene, camera: camera, accessibilityLabel: "Board <map>")
		#expect(labeled.markup.html.contains("role=\"img\""))
		#expect(labeled.markup.html.contains("aria-label=\"Board &lt;map&gt;\""))
		#expect(
			labeled.markup
				== CanvaRenderer.svg(scene: scene, camera: camera, accessibilityLabel: "Board <map>")
		)
	}

	// MARK: - RenderedSceneDocument

	@Test("a .renderedStateful scene route hands the document the rendered body and its manifest")
	func renderedStatefulRouteFoldsTheManifest() async throws {
		let plan = RenderedSceneApp.plan(
			app: RenderedSceneApp(),
			buildStamp: renderedSceneStamp,
			roomStorageRoot: FileManager.default.temporaryDirectory
		)
		#expect(plan.observationHosts.count == 1, "a .renderedStateful scene is an observable host")

		let token = RenderToken("tok-rendered-scene")
		let response = try await RenderContext.$current.withValue(
			RenderContext(router: plan.events, session: token.session)
		) {
			try await plan.router.respond(
				to: HTTPRequest(method: .get, path: RenderedScenePath.pattern.pattern, renderToken: token)
			)
		}
		guard case .html(let markup) = response.body else {
			Issue.record("the rendered scene route did not answer html")
			return
		}
		let html = markup.html

		#expect(html.contains("count: 0"))
		#expect(html.contains(token.value))
		// the loop's walk harvested the style and the island; the document
		// folded them without a byte being re-trusted
		#expect(html.contains(renderedFixtureRule))
		#expect(html.contains("@layer host{"))
		let config = try #require(decodedConfig(from: html))
		#expect(config.contains(#""capabilities":["probe"]"#))
		#expect(config.contains(#""islandURLs":{"probe":"/__assets/webui-probe.wasm"}"#))
	}

	// MARK: - overload resolution

	@Test("WebSceneItem.stateful resolves the String and ViewNode doors, rendered resolves the RenderedBody door")
	func statefulOverloadResolution() throws {
		let legacy: SceneDocument = { body, _ in "<!doctype html><html><body>\(body)</body></html>" }
		let node: ViewSceneDocument = { node, _ in HTMLDocument(title: "node", body: { node }) }
		let rendered: RenderedSceneDocument = { body, runtime in
			WebUIDocument(title: "rendered", runtimeConfig: runtime, rendered: body)
		}

		let legacyItem = WebSceneItem.stateful(RenderedScenePath.self, RenderedScenePage.self, store: nil, document: legacy)
		let nodeItem = WebSceneItem.stateful(RenderedScenePath.self, RenderedScenePage.self, store: nil, document: node)
		let renderedItem = WebSceneItem.rendered(RenderedScenePath.self, RenderedScenePage.self, store: nil, document: rendered)

		guard case .stateful(let legacyPath, let legacyPage, _, _) = legacyItem else {
			Issue.record("the String document did not resolve to the legacy .stateful arm")
			return
		}
		#expect(legacyPath is RenderedScenePath.Type)
		#expect(legacyPage is RenderedScenePage.Type)

		guard case .viewStateful(let nodePath, let nodePage, _, _) = nodeItem else {
			Issue.record("the ViewNode document did not resolve to the .viewStateful arm")
			return
		}
		#expect(nodePath is RenderedScenePath.Type)
		#expect(nodePage is RenderedScenePage.Type)

		guard case .renderedStateful(let path, let page, let store, let document) = renderedItem else {
			Issue.record("the RenderedBody document did not resolve to the .renderedStateful arm")
			return
		}
		#expect(path is RenderedScenePath.Type)
		#expect(page is RenderedScenePage.Type)
		#expect(store == nil)

		// the closure the arm carries receives the body and its manifest: its
		// document folds the compiled style the walk recorded
		let walked = try renderedWalk(renderedFixtureBody())
		let answer = document(
			RenderedBody(markup: .trusted(walked.bytes), manifest: walked.manifest),
			RuntimeConfig(renderToken: "tok-overload")
		).markup.html
		#expect(answer.contains(renderedFixtureRule))
		#expect(answer.contains("tok-overload"))

		// type-annotated closures at the call site resolve the same way
		let annotatedLegacy = WebSceneItem.stateful(
			RenderedScenePath.self,
			RenderedScenePage.self,
			store: nil,
			document: { (body: String, _: RuntimeConfig) in "<html>\(body)</html>" }
		)
		guard case .stateful = annotatedLegacy else {
			Issue.record("an annotated (String, RuntimeConfig) closure must pick the legacy arm")
			return
		}

		let annotatedNode = WebSceneItem.stateful(
			RenderedScenePath.self,
			RenderedScenePage.self,
			store: nil,
			document: { (node: ViewNode, _: RuntimeConfig) in HTMLDocument(title: "n", body: { node }) }
		)
		guard case .viewStateful = annotatedNode else {
			Issue.record("an annotated (ViewNode, RuntimeConfig) closure must pick the .viewStateful arm")
			return
		}

		let annotatedRendered = WebSceneItem.rendered(
			RenderedScenePath.self,
			RenderedScenePage.self,
			store: nil,
			document: { (body: RenderedBody, runtime: RuntimeConfig) in
				WebUIDocument(title: "r", runtimeConfig: runtime, rendered: body)
			}
		)
		guard case .renderedStateful = annotatedRendered else {
			Issue.record("an annotated (RenderedBody, RuntimeConfig) closure must pick the .renderedStateful arm")
			return
		}

		// an unannotated closure whose body is used as a RenderedBody resolves
		// to the rendered door too (only that door's body has the type)
		let inferred = WebSceneItem.rendered(
			RenderedScenePath.self,
			RenderedScenePage.self,
			store: nil,
			document: { body, runtime in WebUIDocument(title: "r", runtimeConfig: runtime, rendered: body) }
		)
		guard case .renderedStateful = inferred else {
			Issue.record("an unannotated closure rendering body as RenderedBody must pick the .renderedStateful arm")
			return
		}
	}

	@Test("trailing closures resolve unannotated on stateful and rendered")
	func trailingClosuresResolveUnannotated() {
		// the inline-closure shape a consumer writes: the body parameter is
		// elided, so the closure type must come from `stateful`'s own overloads
		let inlineView = WebSceneItem.stateful(RenderedScenePath.self, RenderedScenePage.self, store: nil) { _, rc in
			WebUIDocument(title: "T", runtimeConfig: rc) { Text("fixed") }
		}
		guard case .viewStateful = inlineView else {
			Issue.record("an inline `{ _, rc in … }` trailing closure must resolve to the .viewStateful arm")
			return
		}

		let inlineNode = WebSceneItem.stateful(RenderedScenePath.self, RenderedScenePage.self, store: nil) { node, rc in
			HTMLDocument(title: "T", body: { node })
		}
		guard case .viewStateful = inlineNode else {
			Issue.record("an inline `{ node, rc in … }` trailing closure must resolve to the .viewStateful arm")
			return
		}

		// the rendered door has its own base name, so its trailing closure
		// infers `body: RenderedBody` with no annotation or label
		let inlineRendered = WebSceneItem.rendered(RenderedScenePath.self, RenderedScenePage.self, store: nil) { body, rc in
			WebUIDocument(title: "T", runtimeConfig: rc, rendered: body)
		}
		guard case .renderedStateful = inlineRendered else {
			Issue.record("a `{ body, rc in … rendered: body }` trailing closure must resolve to the .renderedStateful arm")
			return
		}
	}
}
