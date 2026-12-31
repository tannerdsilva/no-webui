import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem

// MARK: - T14: the fused document harvest
//
// `WebUIDocument.render(into:)` walks its body once: that pass writes the page
// bytes and records the document's facts — the style catalogs it passed, the
// islands it mounted, the framework markup it emitted (`DocumentManifest`) — so
// the document no longer re-reads its own output. these tests pin what the
// document does with those facts: one `@layer host` block of compiled rules,
// the island grant folded into the emitted `RuntimeConfig`, the
// framework-markup flags, and the byte-identity of a page that opts into none
// of it.

@Suite("webui document harvest")
struct WebUIDocumentHarvestTests {

	// MARK: - styles

	@Test("a body with two styled elements emits two @layer host rules")
	func twoStyledElementsEmitTwoRules() {
		let padding = Style([.padding(2)])
		let color = Style([.color(.text)])
		let document = WebUIDocument(
			body: ViewNode.group([
				Self.styled(padding, className: "first", text: "one"),
				Self.styled(color, className: "second", text: "two"),
			]),
			title: "harvest",
			stylesheetURL: nil
		)
		let page = document.markup.html

		#expect(document.harvestedManifest.compiledStyles.ruleCount == 2)
		// one host block for the page, one class rule per distinct style
		#expect(Self.count("@layer host{", in: page) == 1)
		#expect(Self.count("." + padding.token.cssClass + "{", in: page) == 1)
		#expect(Self.count("." + color.token.cssClass + "{", in: page) == 1)
		// the emitted block is exactly the compiler's sheet, order statement and all
		#expect(page.contains(StyleCompiler.compile([padding, color]).css))
	}

	@Test("chained styled attributes record both styles and emit both rules in walk order")
	func chainedStyledAttributesStand() throws {
		let padding = Style([.padding(2)])
		let color = Style([.color(.text)])
		let document = WebUIDocument(
			body: ViewNode.element(
				tag: .div,
				attributes: [.styled(padding), .styled(color)],
				children: .text("chained")
			),
			title: "harvest",
			stylesheetURL: nil
		)
		let page = document.markup.html

		// the deleted composite fold would have merged the two into one style;
		// both attributes stand, so the manifest records both in walk order
		#expect(document.harvestedManifest.styles == [padding, color])
		#expect(document.harvestedManifest.compiledStyles.ruleCount == 2)
		let paddingRule = try #require(page.range(of: "." + padding.token.cssClass + "{"))
		let colorRule = try #require(page.range(of: "." + color.token.cssClass + "{"))
		#expect(paddingRule.lowerBound < colorRule.lowerBound, "rules left walk order: \(page)")
		// and the element names both classes
		#expect(page.contains("class=\"\(padding.token.cssClass) \(color.token.cssClass)\""), "got: \(page)")
	}

	@Test("two elements carrying the same style emit one rule")
	func identicalStylesEmitOneRule() {
		let padding = Style([.padding(2)])
		let samePadding = Style([.padding(2)])
		#expect(padding.token == samePadding.token)

		let document = WebUIDocument(
			body: ViewNode.group([
				Self.styled(padding, className: "first", text: "one"),
				Self.styled(samePadding, className: "second", text: "two"),
			]),
			title: "harvest",
			stylesheetURL: nil
		)
		let page = document.markup.html

		#expect(document.harvestedManifest.compiledStyles.ruleCount == 1)
		#expect(Self.count("." + padding.token.cssClass + "{", in: page) == 1)
	}

	@Test("a body that declares no style emits no host layer at all")
	func noStylesNoHostLayer() {
		let document = WebUIDocument(
			body: ViewNode.element(tag: .p, attributes: [], children: .text("plain")),
			title: "harvest",
			stylesheetURL: nil
		)
		let page = document.markup.html

		#expect(document.harvestedManifest.compiledStyles.css.isEmpty)
		#expect(document.harvestedManifest.compiledStyles.ruleCount == 0)
		#expect(!page.contains("@layer host"))
	}

	// MARK: - islands

	@Test("a mounted island appears in the emitted runtime config with its url and capabilities")
	func islandFoldsIntoConfig() throws {
		let descriptor = IslandDescriptor(
			name: "counter",
			entryURL: "/__assets/webui-counter.0a1b2c3d.wasm",
			capabilities: [.domOps, .graphics],
			resizes: true
		)
		let document = WebUIDocument(
			body: ViewNode.islandMount(
				descriptor,
				argsJSON: #"{"n":1}"#,
				resize: true,
				children: .text("fallback")
			),
			title: "harvest"
		)
		let config = try #require(Self.config(from: document.markup.html))

		// naming the region is the whole grant, and the descriptor carries the
		// artifact url the engine fetches — no hand-written table, no scan of
		// the rendered attribute.
		#expect(config.contains(#""capabilities":["counter"]"#))
		#expect(config.contains(#""islandURLs":{"counter":"/__assets/webui-counter.0a1b2c3d.wasm"}"#))
		// the page bytes are the region's fallback: the mount is transparent
		#expect(document.markup.html.contains("fallback"))

		// the hostcall grant and the resize flag stay on the descriptor; they
		// are the island plugin's vocabulary, never the page config's
		let harvested = document.harvestedManifest
		#expect(harvested.islands.count == 1)
		#expect(harvested.islands.first?.capabilities.contains(.graphics) == true)
		#expect(harvested.islands.first?.resizes == true)
	}

	@Test("a caller-published island url table wins over the descriptor's alias")
	func publishedIslandURLWins() throws {
		let published = "/__assets/webui-counter.9f8e7d6c.wasm"
		let config = RuntimeConfig(
			capabilities: ["offline"],
			islandURLs: ["counter": published]
		)
		let document = WebUIDocument(
			body: ViewNode.islandMount(IslandDescriptor(name: "counter"), children: .text("x")),
			title: "harvest",
			runtimeConfig: config
		)
		let emitted = try #require(Self.config(from: document.markup.html))

		// caller order first, then the mount; the host's content-addressed path
		// is the one the engine should fetch
		#expect(emitted.contains(#""capabilities":["offline","counter"]"#))
		#expect(emitted.contains(published))
		#expect(!emitted.contains("/__assets/webui-counter.wasm"))
	}

	// MARK: - framework markup

	@Test("usesIcons and usesDesignSystem flip on the class tokens the walk wrote")
	func frameworkMarkupFlags() {
		let icon = WebUIDocument(
			body: ViewNode.element(tag: .span, attributes: [.class(ClassName("icon"))], children: .text("x")),
			title: "harvest"
		)
		// the icon marker is one of the framework's own component classes, so it
		// sets both flags (see `DocumentManifest.usesDesignSystem`)
		#expect(icon.harvestedManifest.usesIcons)
		#expect(icon.harvestedManifest.usesDesignSystem)

		let control = WebUIDocument(
			body: ViewNode.element(tag: .button, attributes: [.class(ClassName("button--primary"))], children: .text("go")),
			title: "harvest"
		)
		#expect(control.harvestedManifest.usesDesignSystem)
		#expect(!control.harvestedManifest.usesIcons)

		// a host's own class names grant neither flag
		let host = WebUIDocument(
			body: ViewNode.element(tag: .div, attributes: [.class(ClassName("card"))], children: .text("x")),
			title: "harvest"
		)
		#expect(!host.harvestedManifest.usesIcons)
		#expect(!host.harvestedManifest.usesDesignSystem)
	}

	@Test("the framework-markup flags read the class bag, never a data- value")
	func flagsReadTheClassBagOnly() {
		let document = WebUIDocument(
			body: ViewNode.element(
				tag: .div,
				attributes: [.custom(name: "data-note", value: "icon button--primary")],
				children: .text("x")
			),
			title: "harvest"
		)
		#expect(!document.harvestedManifest.usesIcons)
		#expect(!document.harvestedManifest.usesDesignSystem)
	}

	// MARK: - the typed body/head/csp door

	@Test("a nil content-security policy is byte-identical to the document the old door builds")
	func nilPolicyIsByteIdentical() {
		let body = ViewNode.group([
			ViewNode.element(tag: .p, attributes: [.class(ClassName("card"))], children: .text("hi")),
			Self.styled(Style([.padding(2)]), className: "lead", text: "styled"),
		])

		// no runtime, so no minted nonce: the fixture is fully deterministic and
		// the comparison below is byte for byte, not nonce-scrubbed
		let typed = WebUIDocument(
			body: body,
			title: "fixture",
			includeRuntime: false,
			stylesheetURL: nil
		).markup.html
		let builder = WebUIDocument(
			title: "fixture",
			body: { body },
			includeRuntime: false,
			stylesheetURL: nil
		).markup.html
		#expect(typed == builder)
		#expect(!typed.contains("nonce"))

		// and with a runtime the two doors still agree once the one per-render
		// byte — the minted nonce — is neutralized
		let typedLive = WebUIDocument(body: body, title: "fixture").markup.html
		let builderLive = WebUIDocument(title: "fixture") { body }.markup.html
		#expect(Self.scrubbedNonces(typedLive) == Self.scrubbedNonces(builderLive))
	}

	@Test("typed head nodes render into the head")
	func typedHeadRenders() {
		let document = WebUIDocument(
			body: .text("body"),
			title: "harvest",
			head: [
				.markup(#"<meta name="fixture" content="yes">"#),
				.externalScript(src: "/fixture.js", module: true),
			],
			includeRuntime: false
		)
		let page = document.markup.html

		#expect(page.contains(#"<meta name="fixture" content="yes">"#))
		// the document adds the module type and the render nonce, as it does for
		// every typed head script
		#expect(page.contains(#"<script src="/fixture.js" type="module" nonce=""#))
	}

	@Test("a typed policy renders into the emitted meta")
	func typedPolicyRenders() {
		var policy = ContentSecurityPolicy()
		policy.add(.selfSource, to: .defaultSrc)
		policy.add(.selfSource, to: .imgSrc)

		let document = WebUIDocument(
			body: .text("x"),
			title: "harvest",
			contentSecurityPolicy: policy,
			includeRuntime: false
		)
		#expect(document.markup.html.contains(#"content="default-src 'self'; img-src 'self'""#))
	}

	@Test("an empty typed policy keeps the derived default bytes")
	func emptyPolicyKeepsDefault() {
		let typed = WebUIDocument(
			body: .text("x"),
			title: "harvest",
			contentSecurityPolicy: ContentSecurityPolicy(),
			includeRuntime: false
		).markup.html
		let plain = WebUIDocument(body: .text("x"), title: "harvest", includeRuntime: false).markup.html

		// an empty policy names no directive: it must not be emitted as "no
		// policy", which would drop the derived default with it
		#expect(typed == plain)
		#expect(plain.contains("Content-Security-Policy"))
	}

	@Test("the typed door carries the existing parameters through")
	func typedDoorCarriesParameters() {
		let document = WebUIDocument(
			body: .text("x"),
			title: "carried",
			includeRuntime: false,
			rawStyles: ["p{color:red}"],
			stylesheetURL: nil
		)
		let page = document.markup.html

		#expect(page.contains("<title>carried</title>"))
		#expect(page.contains("p{color:red}"))
	}

	// MARK: - the external theme sheet's app styles

	@Test("includesAppStyles omits the harvested @layer host block but keeps the island grant and feature shard")
	func includesAppStylesKeepsIslandAndFeatures() throws {
		let style = Style([.padding(2)])
		var manifest = DocumentManifest()
		manifest.record(styles: [style])
		manifest.compileStyles()
		manifest.record(island: IslandDescriptor(name: "chart"), resizes: false)
		manifest.record(feature: .upload)
		let rendered = RenderedBody(markup: .trusted("<p>x</p>"), manifest: manifest)
		let url = "/__assets/theme.app-styles.js"

		let document = WebUIDocument(title: "harvest", rendered: rendered)
			.themeStylesheet(url, includesAppStyles: true)
		let html = document.markup.html
		#expect(!html.contains("@layer host"), "the app styles belong to the linked sheet")
		#expect(!html.contains(style.token.cssClass))
		#expect(html.contains("href=\"\(url)\""))

		// the manifest's islands and features still fold into the page
		let config = try #require(Self.config(from: html))
		#expect(config.contains(#""capabilities":["chart"]"#))
		#expect(config.contains("\"islandURLs\":{\"chart\":\"\(FrameworkIslands.chart.hashedPath)\"}"))
		let shard = ClientAssets.shard(for: [.upload, .islands, .core])
		#expect(!shard.js.isEmpty)
		#expect(html.contains(shard.url), "the client feature shard still links")

		// the default keeps the harvested block: existing callers are unchanged
		let kept = WebUIDocument(title: "harvest", rendered: rendered).themeStylesheet(url).markup.html
		#expect(kept.contains("@layer host{"))
		#expect(kept.contains("." + style.token.cssClass + "{"))
	}

	// MARK: - helpers

	/// one element carrying one style catalog — the shape a component's
	/// `StyleScope` renders as.
	private static func styled(_ style: Style, className: String, text: String) -> ViewNode {
		ViewNode.styleScope(
			[style],
			children: ViewNode.element(
				tag: .div,
				attributes: [.class(ClassName(className))],
				children: .text(text)
			)
		)
	}

	/// how many times `needle` occurs in `haystack`.
	private static func count(_ needle: String, in haystack: String) -> Int {
		guard !needle.isEmpty else { return 0 }
		var total = 0
		var rest = haystack[...]
		while let range = rest.range(of: needle) {
			total += 1
			rest = rest[range.upperBound...]
		}
		return total
	}

	/// the one per-render byte two renders cannot share: the minted nonce.
	private static func scrubbedNonces(_ html: String) -> String {
		html
			.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
			.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
	}

	// MARK: - the class validator and the page's own styles

	@Test("a page's own style tokens are declared, not reported undefined")
	func ownStyleTokensAreNotUndefined() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			// the runtime warning this pins: a page that folds a modifier ships
			// `class="w-…"`, and the rule lives in the page's own `@layer host`
			// block — so the token is DECLARED by the document. the validator only
			// knew the shipped sheet, and reported every folded class as undefined
			// (`[WebUIShowcase] undefined design-system class on showcase: w-…`).
			let seen = Mutex<[String]>([])
			HTMLClassValidator.onUndefined = { name in seen.withLock { $0.append(name) } }
			defer { HTMLClassValidator.onUndefined = nil }

			let style = Style([.padding(4)])
			let body = ViewNode.element(tag: .div, attributes: [.styled(style)], children: .text("x"))
			let html = WebUIDocument(
				body: body,
				title: "validator",
				includeRuntime: false,
				stylesheetURL: nil,
				checkClasses: true
			).markup.html

			#expect(html.contains("class=\"\(style.token.cssClass)\""), "the token did not ship: \(html)")
			let reported = seen.withLock { $0 }
			#expect(reported.isEmpty, "the page's own token was reported undefined: \(reported)")
		}
	}

	/// the decoded `webui-config` meta content — what the engine reads from the
	/// served document.
	private static func config(from html: String) -> String? {
		guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
		      let end = html[start...].range(of: #"">"#) else { return nil }
		let raw = String(html[start..<end.lowerBound])
		return raw
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "&lt;", with: "<")
			.replacingOccurrences(of: "&gt;", with: ">")
			.replacingOccurrences(of: "&amp;", with: "&")
	}
}
