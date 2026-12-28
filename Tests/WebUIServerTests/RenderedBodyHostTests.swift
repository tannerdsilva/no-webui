import Foundation
import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem
import WebUIServer
import WebUIHost

// MARK: - B-D2: the host doors for the rendered-body seam
//
// `HostedDocument.renderedBody` is the typed body a `SessionPages` document
// builder receives, and `SessionPages.plainDocument` is the host's default
// document: it now hands the rendered body to `WebUIDocument(rendered:)` with
// no `Raw` and keeps the page-region wrapper. this suite lives in the
// `WebUIServerTests` target because `WebUITests` does not depend on
// `WebUIHost`.

// MARK: - fixtures

/// the fixture body's one declared style: `padding: 4px`.
private let hostFixtureStyle = Style([StyleDecl.padding(.px(4))])

/// the rule the walk's compiled sheet must carry for ``hostFixtureStyle``.
private var hostFixtureRule: String {
	".\(hostFixtureStyle.token.cssClass){padding:4px;}"
}

/// a capability island the fixture body mounts, so one walk harvests a style
/// and an island descriptor together.
private struct HostProbeIsland: Island {
	static let name = "probe"
	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("probe \(input)"))
	}
}

/// the fixture body: a styled element beside an island mount.
private func hostFixtureBody() -> ViewNode {
	ViewNode.group([
		ViewNode.styleScope(
			[hostFixtureStyle],
			children: ViewNode.element(
				tag: .div,
				attributes: [.styled(hostFixtureStyle)],
				children: .text("styled body")
			)
		),
		IslandView(HostProbeIsland.self, input: "seed").viewNode,
	])
}

/// one render walk of `node`: the body's bytes and the manifest it recorded.
private func hostWalk(_ node: ViewNode) throws -> (bytes: String, manifest: DocumentManifest) {
	var manifest: DocumentManifest? = DocumentManifest()
	var buffer = HTMLBuffer()
	node.render(into: &buffer, harvesting: &manifest)
	return (buffer.finish(), try #require(manifest))
}

/// the per-render nonce, normalized so two documents compare byte for byte.
private func hostScrubbedNonces(_ html: String) -> String {
	html
		.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
		.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
}

/// the decoded `webui-config` meta content — what the engine reads.
private func hostDecodedConfig(from html: String) -> String? {
	guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
	      let end = html[start...].range(of: #"">"#) else { return nil }
	return String(html[start..<end.lowerBound])
		.replacingOccurrences(of: "&quot;", with: "\"")
		.replacingOccurrences(of: "&#39;", with: "'")
		.replacingOccurrences(of: "&lt;", with: "<")
		.replacingOccurrences(of: "&gt;", with: ">")
		.replacingOccurrences(of: "&amp;", with: "&")
}

/// the one line `WebUIDocument` adds to a document the old `HTMLDocument`
/// builder spelled: the linked design-system sheet. `HTMLDocument`'s
/// `stylesheetURL: nil` left the two-space placeholder the template writes
/// when no sheet tag is set, so replacing the link line with that placeholder
/// restores the old bytes exactly.
private let hostDesignLinkLine = "    <link rel=\"stylesheet\" href=\"\(DesignSystemAssets.stylesheetURL)\">\n"

// MARK: - the suite

@Suite("rendered body host")
struct RenderedBodyHostTests {

	// MARK: - HostedDocument.renderedBody

	@Test("HostedDocument.renderedBody is the body bytes with the harvested manifest")
	func hostedDocumentRenderedBody() throws {
		let token = RenderToken("tok-hosted-body")
		let walked = try hostWalk(hostFixtureBody())
		let doc = HostedDocument(body: walked.bytes, renderToken: token, manifest: walked.manifest)
		let rendered = doc.renderedBody

		#expect(rendered.markup == .trusted(walked.bytes))
		#expect(rendered.markup.html == doc.body)
		#expect(rendered.manifest.styles == walked.manifest.styles)
		#expect(rendered.manifest.islands.map(\.name) == ["probe"])
		#expect(rendered.manifest.compiledStyles.css == walked.manifest.compiledStyles.css)
		#expect(rendered.manifest.compiledStyles.ruleCount == 1)

		// `body` stays a plain accessor and still reads the same bytes
		#expect(doc.body == walked.bytes)
		#expect(doc.renderToken == token)
	}

	// MARK: - SessionPages.plainDocument

	@Test("plainDocument renders through the rendered door with no Raw seam and keeps the page region")
	func plainDocumentRendersThroughRenderedDoor() throws {
		let token = RenderToken("plain-rendered")
		let body = "<span data-body=\"marker\">payload</span>"
		let walked = try hostWalk(hostFixtureBody())
		let html = SessionPages.plainDocument(title: "Plain Rendered")(
			HostedDocument(body: body, renderToken: token, manifest: walked.manifest)
		)

		#expect(html.contains("<title>Plain Rendered</title>"))
		#expect(html.contains(body))
		#expect(html.contains("id=\"\(WebUIServer.pageRegion.idToken)\""))
		#expect(html.contains("renderToken"))
		#expect(html.contains(token.value))
		// the manifest's compiled styles and its island grant fold
		#expect(html.contains(hostFixtureRule))
		#expect(html.contains("@layer host{"))
		let config = try #require(hostDecodedConfig(from: html))
		#expect(config.contains(#""capabilities":["probe"]"#))
		#expect(config.contains(#""islandURLs":{"probe":"/__assets/webui-probe.wasm"}"#))

		// the design-system document is the default: it links the sheet
		#expect(html.contains("<link rel=\"stylesheet\" href=\"\(DesignSystemAssets.stylesheetURL)\">"))
	}

	@Test("plainDocument's bytes are the prior HTMLDocument bytes plus the linked design sheet and the manifest folds")
	func plainDocumentMatchesPriorBytesPlusDesignSheet() throws {
		let token = RenderToken("plain-prior")
		let body = "<span>payload</span>"
		let walked = try hostWalk(hostFixtureBody())
		let css = walked.manifest.compiledStyles.css

		let html = SessionPages.plainDocument(title: "Plain Prior")(
			HostedDocument(body: body, renderToken: token, manifest: walked.manifest)
		)
		// the document the contract's plain builder spelled before this door:
		// `HTMLDocument` with the harvested sheet in `rawStyles`.
		let prior = HTMLDocument(
			title: "Plain Prior",
			body: { Div(id: WebUIServer.pageRegion) { Raw(UnsafeMarkup.trusted(body)) } },
			rawStyles: [css],
			runtimeConfig: RuntimeConfig(renderToken: token.value),
			preMinifiedStyles: true
		).markup.html
		// the prior document with the manifest's other facts folded by hand:
		// the island grant in the config, the wasm CSP source and the
		// manifest-derived client feature (`.islands`, since the walked
		// manifest mounts one — a pre-rendered body forwards its manifest so
		// ClientAssets.resolved inserts it, C5-B-F1).
		let folded = HTMLDocument(
			title: "Plain Prior",
			body: { Div(id: WebUIServer.pageRegion) { Raw(UnsafeMarkup.trusted(body)) } },
			rawStyles: [css],
			runtimeConfig: RuntimeConfig(
				renderToken: token.value,
				capabilities: ["probe"],
				islandURLs: ["probe": "/__assets/webui-probe.wasm"]
			),
			contentSecurityPolicyCapabilities: [.wasm],
			preMinifiedStyles: true,
			clientFeatures: [.islands]
		).markup.html

		#expect(prior.contains(css), "the prior document carried the compiled sheet verbatim")
		#expect(!prior.contains("wasm-unsafe-eval"))
		#expect(html.contains(hostDesignLinkLine))
		// the old bytes never linked the design sheet (its placeholder was a
		// two-space line); replacing the one link line with that placeholder
		// restores the old template: the compiled sheet, the island grant and
		// the wasm CSP source — the manifest's folds — then match a prior
		// document built with those three facts by hand, byte for byte
		let unfolded = html.replacingOccurrences(of: hostDesignLinkLine, with: "  ")
		#expect(hostScrubbedNonces(unfolded) == hostScrubbedNonces(folded))
		// without the hand-folded facts the prior document differs only by
		// them: the CSP source and the config keys, never the body
		#expect(!prior.contains(#""capabilities""#))
		#expect(unfolded.contains(#"&quot;capabilities&quot;:[&quot;probe&quot;]"#))
		#expect(hostScrubbedNonces(unfolded).contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-N'"))

		// a plain page (empty manifest) differs by the design-sheet link alone
		let bare = SessionPages.plainDocument(title: "Plain Bare")(
			HostedDocument(body: body, renderToken: token)
		)
		let barePrior = HTMLDocument(
			title: "Plain Bare",
			body: { Div(id: WebUIServer.pageRegion) { Raw(UnsafeMarkup.trusted(body)) } },
			rawStyles: [],
			runtimeConfig: RuntimeConfig(renderToken: token.value),
			preMinifiedStyles: true
		).markup.html
		let bareUnfolded = bare.replacingOccurrences(of: hostDesignLinkLine, with: "  ")
		#expect(hostScrubbedNonces(bareUnfolded) == hostScrubbedNonces(barePrior))
		#expect(bare.contains("id=\"\(WebUIServer.pageRegion.idToken)\""))
	}

	// MARK: - WebUIDocument(hosted:)

	@Test("WebUIDocument(hosted:title:) folds the manifest, the render token and the page locale")
	func hostedDocumentFoldsManifestTokenAndLocale() throws {
		let token = RenderToken("hosted-door")
		let walked = try hostWalk(hostFixtureBody())
		let localized = WebUILocalization(strings: .arabic, locale: "ar-SA", direction: .rtl)
		let hosted = HostedDocument(
			body: walked.bytes,
			renderToken: token,
			manifest: walked.manifest,
			localized: localized
		)

		let doc = WebUIDocument(hosted: hosted, title: "Demo").styleSharding(.automatic)
		#expect(doc.title == "Demo")
		#expect(doc.runtimeConfig?.renderToken == token.value)
		#expect(doc.includeRuntime)
		#expect(doc.locale == "ar-SA")
		#expect(doc.dir == "rtl")
		#expect(doc.direction == .rtl)
		#expect(doc.harvestedManifest.styles == walked.manifest.styles)

		let html = doc.markup.html
		#expect(html.contains("<title>Demo</title>"))
		#expect(html.contains(walked.bytes))
		// the manifest's compiled @layer host .w-* rules ride the page
		#expect(html.contains("@layer host{"))
		#expect(html.contains(hostFixtureRule))
		#expect(html.contains(hostFixtureStyle.token.cssClass))
		// the render token rides the client config
		#expect(html.contains(token.value))
		// the page's WebUILocalization lands on <html lang dir>
		let tag = hostOpenTag(html)
		#expect(tag.contains("lang=\"ar-SA\""))
		#expect(tag.contains("dir=\"rtl\""))

		// includeRuntime false ships no runtime config, like the rendered door
		let quiet = WebUIDocument(hosted: hosted, title: "Demo", includeRuntime: false)
		#expect(!quiet.includeRuntime)
		#expect(quiet.runtimeConfig == nil)
		let quietHTML = quiet.markup.html
		// the manifest fold and locale still land without the runtime flag (the
		// manifest's island mount still grants its config, as the rendered door does)
		#expect(quietHTML.contains(hostFixtureRule))
		#expect(hostOpenTag(quietHTML).contains("lang=\"ar-SA\""))

		// a hosted body with no island mount ships no client runtime at all
		let plain = WebUIDocument(
			hosted: HostedDocument(body: "<p>x</p>", renderToken: token),
			title: "Demo",
			includeRuntime: false
		)
		let plainHTML = plain.markup.html
		#expect(!plainHTML.contains("webui-engine.js"))
		#expect(!plainHTML.contains("webui-config"))

		// no catalog leaves the document's default lang untouched
		let bare = WebUIDocument(
			hosted: HostedDocument(body: "<p>x</p>", renderToken: token, manifest: walked.manifest),
			title: "Demo"
		)
		#expect(bare.locale == nil)
		#expect(!hostOpenTag(bare.markup.html).contains("dir="))
	}
}

/// the `<html …>` open tag of a rendered document.
private func hostOpenTag(_ html: String) -> String {
	guard let start = html.range(of: "<html"),
	      let end = html.range(of: ">", range: start.upperBound..<html.endIndex)
	else { return "" }
	return String(html[start.lowerBound..<end.upperBound])
}
