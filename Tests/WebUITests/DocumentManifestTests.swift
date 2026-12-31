import Testing
import WebUI

// MARK: - the fused render walk (T10)
//
// a page's assembly needs three facts the body only knows while it renders: the
// styles it might address, the islands it mounts, and whether it emitted
// framework markup. each used to be recovered by re-reading the finished html
// (`body.contains("class=\"icon\")`, a `data-webui-island="…"` regex) — a second
// pass over bytes the renderer had just written.
//
// `ViewNode.render(into:harvesting:)` is one pass instead: the walk that writes
// the bytes records what it wrote into a `DocumentManifest`, and the document
// reads the manifest. these tests assert through `render()` where they can —
// the manifest is a seam, the bytes are the contract — and read the manifest
// directly where the fact is otherwise invisible.

@Suite("document manifest")
struct DocumentManifestTests {

	/// the body's one declared style: `padding: 4px`, addressed by its own
	/// content hash (`w-<8 base36>`), so two elements that stack it share a rule.
	private static let pinned = Style([StyleDecl.padding(.px(4))])

	/// render a document whose only css is what the walk harvested.
	private static func rendered(_ node: ViewNode) -> String {
		HTMLDocument(title: "manifest", body: { node }, stylesheetURL: nil).markup.html
	}

	/// the manifest one walk of `node` produced — the same walk a document's
	/// render runs.
	private static func harvested(_ node: ViewNode) throws -> DocumentManifest {
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		node.render(into: &buffer, harvesting: &manifest)
		return try #require(manifest)
	}

	private static func scrubbed(_ html: String) -> String {
		html
			.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
			.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
	}

	// MARK: - the harvested sheet

	@Test("a styled body emits its @layer host rule and no inline style attribute")
	func styledBodyEmitsTheHostLayer() {
		let style = Self.pinned
		let token = style.token.cssClass
		let node = ViewNode.styleScope(
			[style],
			children: ViewNode.element(tag: .div, attributes: [.styled(style)], children: .text("x"))
		)
		let html = Self.rendered(node)

		// the class the element carries …
		#expect(html.contains("class=\"\(token)\""), "the element is addressed by the style token")
		// … and the rule that answers it, inside the host layer, with the
		// canonical order statement in front (so the layer's position is fixed
		// even on a page whose only css is this block).
		#expect(html.contains(".\(token){padding:4px}"))
		#expect(html.contains("@layer webui, webui.utilities, host;@layer host{"))
		// the declarations live in the sheet, never inline on the element
		#expect(!html.contains("style=\""), "a declared style must not reach the element as an inline attribute")
		#expect(html.components(separatedBy: ".\(token){").count == 2, "one rule for one style")
	}

	@Test("1,000 identical styled elements compile to one rule")
	func identicalStylesCompileOnce() throws {
		let style = Self.pinned
		var node = ViewNode.element(tag: .div, attributes: [.styled(style)], children: .text("leaf"))
		for _ in 0..<999 {
			node = ViewNode.element(tag: .div, attributes: [.styled(style)], children: node)
		}
		node = ViewNode.styleScope([style], children: node)

		let manifest = try Self.harvested(node)
		#expect(manifest.styles.count == 1, "one distinct style, however many elements stack it")
		#expect(manifest.compiledStyles.ruleCount == 1)

		let token = style.token.cssClass
		let html = Self.rendered(node)
		#expect(html.components(separatedBy: "class=\"\(token)\"").count == 1001, "every element carries the class")
		#expect(html.components(separatedBy: ".\(token){").count == 2, "and the sheet carries exactly one rule for it")
	}

	// MARK: - the framework markup flag

	@Test("a typed sheetClass door marks the design-system flag too")
	func typedSheetClassIsHarvested() throws {
		// `.sheetClass` is the *preferred* typed door, and it stores a resolved
		// selector rather than a `.class` bag. the harvest used to read only
		// `.class`, so every page that took the typed door silently lost the
		// flag — three workers hit this independently in wave 3, which is what
		// makes it the framework's bug and not theirs.
		let typed = ViewNode.element(tag: .div, attributes: [.sheetClass("alert")], children: .text("x"))
		#expect(try Self.harvested(typed).usesDesignSystem, "the typed door was invisible to the harvest")

		// the icon marker travels through the same door.
		let icon = ViewNode.element(tag: .div, attributes: [.sheetClass("icon")], children: .text("x"))
		#expect(try Self.harvested(icon).usesIcons)
		#expect(try Self.harvested(icon).usesDesignSystem)
	}

	@Test("usesIcons is true for a page with an icon and false without")
	func usesIconsIsHarvested() throws {
		let withIcon = ViewNode.element(tag: .div, attributes: [.class("icon icon--md")], children: .text("x"))
		#expect(try Self.harvested(withIcon).usesIcons)
		#expect(try Self.harvested(withIcon).usesDesignSystem)

		let without = ViewNode.element(tag: .div, attributes: [.class("card")], children: .text("x"))
		let plain = try Self.harvested(without)
		#expect(plain.usesIcons == false)
		#expect(plain.usesDesignSystem == false)

		// the string door — a caller holding markup no walk produced — reads the
		// same token vocabulary, on the framework's own icon output.
		#expect(
			HTMLDocument.diagnostics(body: WebUIIcon(.check).markup.html, head: "", stylesheetURL: nil)
				== [.frameworkMarkupWithoutStylesheet]
		)
		#expect(HTMLDocument.diagnostics(body: "<p>x</p>", head: "", stylesheetURL: nil).isEmpty)
	}

	// MARK: - islands

	@Test("an island mount is harvested into manifest.islands, and its policy follows")
	func islandMountIsHarvested() throws {
		let node = ViewNode.islandMount(
			IslandDescriptor(name: "chart"),
			argsJSON: "{}",
			resize: true,
			children: .text("fallback")
		)
		let manifest = try Self.harvested(node)
		#expect(manifest.islands.count == 1)
		#expect(manifest.islands.first?.name == "chart")
		#expect(manifest.islands.first?.entryURL == "/__assets/webui-chart.wasm")
		#expect(manifest.islands.first?.resizes == true)

		// the walk's island is what grants `'wasm-unsafe-eval'` — the body
		// carries no `data-webui-island` attribute of its own to read.
		let html = Self.rendered(node)
		#expect(!html.contains("data-webui-island"), "the typed mount writes no region attribute")
		#expect(html.contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-"), "the harvested island grants wasm")
	}

	// MARK: - the typed policy

	@Test("a typed ContentSecurityPolicy renders with the document's nonce")
	func typedPolicyCarriesTheNonce() throws {
		var policy = ContentSecurityPolicy()
		policy[.defaultSrc] = [.selfSource]
		policy[.scriptSrc] = [.selfSource]
		policy[.styleSrc] = [.selfSource, .unsafeInline]
		policy[.imgSrc] = [.selfSource, .scheme("data:")]

		let doc = HTMLDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }, typedContentSecurityPolicy: policy)
		let nonce = try #require(doc.nonce)
		let expected = "default-src 'self'; script-src 'self' 'nonce-\(nonce)'; style-src 'self' 'unsafe-inline'; img-src 'self' data:"
		let html = doc.markup.html

		#expect(html.contains("content=\"\(expected)\""), "the meta carries the typed policy, nonce threaded in")
		#expect(doc.resolvedContentSecurityPolicy() == expected, "the header door agrees with the meta")
		// the policy names the nonce, so the pre-paint prelude is authorised
		#expect(html.contains("<script nonce=\"\(nonce)\">"))
	}

	@Test("the typed policy wins over the string door and never merges extras")
	func typedPolicyWins() throws {
		var policy = ContentSecurityPolicy()
		policy[.defaultSrc] = [.selfSource]
		policy[.scriptSrc] = [.selfSource]

		let doc = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			contentSecurityPolicy: "default-src 'none'",
			typedContentSecurityPolicy: policy,
			contentSecurityPolicyExtras: "img-src 'self' https:"
		)
		let resolved = try #require(doc.resolvedContentSecurityPolicy())
		#expect(resolved.hasPrefix("default-src 'self'"))
		#expect(resolved.contains("script-src 'self' 'nonce-"))
		#expect(!resolved.contains("default-src 'none'"))
		#expect(!resolved.contains("img-src"), "a typed policy is the whole policy")

		// an empty policy is no policy at all, which emits no meta
		let empty = HTMLDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }, typedContentSecurityPolicy: ContentSecurityPolicy())
		#expect(!empty.markup.html.contains("Content-Security-Policy"))
	}

	@Test("a typed policy folds 'wasm-unsafe-eval' from a mounted island and drops it for a plain body")
	func typedPolicyFoldsWasm() throws {
		var policy = ContentSecurityPolicy()
		policy[.defaultSrc] = [.selfSource]
		policy[.scriptSrc] = [.selfSource]

		let islandNode = ViewNode.islandMount(IslandDescriptor(name: "chart"), children: .text("x"))
		let island = HTMLDocument(title: "t", body: { islandNode }, typedContentSecurityPolicy: policy)
		let nonce = try #require(island.nonce)
		let expected = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)'"
		#expect(island.markup.html.contains("content=\"\(expected)\""), "the meta carries the wasm grant")
		#expect(island.resolvedContentSecurityPolicy() == expected, "the header agrees with the meta")

		// no island, no grant: the typed policy keeps the pre-wasm bytes
		let plain = HTMLDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }, typedContentSecurityPolicy: policy)
		let plainNonce = try #require(plain.nonce)
		let plainExpected = "default-src 'self'; script-src 'self' 'nonce-\(plainNonce)'"
		#expect(plain.resolvedContentSecurityPolicy() == plainExpected)
		#expect(!plain.markup.html.contains("wasm-unsafe-eval"))
	}

	// MARK: - withoutStyles

	@Test("withoutStyles() clears the harvested styles and compiled sheet, keeping islands and features")
	func withoutStylesKeepsIslandsAndFeatures() throws {
		let node = ViewNode.group([
			ViewNode.styleScope(
				[Self.pinned],
				children: ViewNode.element(
					tag: .div,
					attributes: [.class(ClassName("icon"))],
					children: .text("x")
				)
			),
			ViewNode.islandMount(IslandDescriptor(name: "chart"), children: .text("y")),
			ViewNode.element(
				tag: .div,
				attributes: [.custom(name: "data-upload-to", value: "bucket")],
				children: .text("z")
			),
		])
		let full = try Self.harvested(node)
		#expect(!full.styles.isEmpty)
		#expect(full.compiledStyles.ruleCount > 0)
		#expect(!full.compiledStyles.css.isEmpty)
		#expect(full.islands.map(\.name) == ["chart"])
		#expect(full.usesIcons)
		#expect(full.usesDesignSystem)
		#expect(!full.features.isEmpty)

		let stripped = full.withoutStyles()
		#expect(stripped.styles.isEmpty)
		#expect(stripped.compiledStyles.ruleCount == 0)
		#expect(stripped.compiledStyles.css.isEmpty)
		#expect(stripped.islands == full.islands)
		#expect(stripped.features == full.features)
		#expect(stripped.usesIcons == full.usesIcons)
		#expect(stripped.usesDesignSystem == full.usesDesignSystem)

		// the receiver is a value: the original manifest is untouched
		#expect(!full.styles.isEmpty)
		#expect(full.compiledStyles.ruleCount > 0)
	}

	// MARK: - the array head door

	@Test("[HeadItem] and the @HeadContentBuilder head produce the same bytes")
	func headItemDoorMatchesTheBuilder() {
		let items: [HeadItem] = [
			.markup("<meta name=\"pin\" content=\"1\">"),
			.externalScript(src: "/pin.js", module: false),
		]
		let arrayHead = HTMLDocument(
			title: "t",
			body: { ViewNode.text("x") },
			head: items,
			includeRuntime: false
		).markup.html
		let builderHead = HTMLDocument(
			title: "t",
			body: { ViewNode.text("x") },
			headContent: HeadContent {
				HeadContent.meta(name: "pin", content: "1")
				HeadContent.script(src: "/pin.js")
			},
			includeRuntime: false
		).markup.html
		#expect(Self.scrubbed(arrayHead) == Self.scrubbed(builderHead))
		#expect(arrayHead.contains("<meta name=\"pin\" content=\"1\"><script src=\"/pin.js\" nonce=\""))
	}

	// MARK: - the byte pin

	/// the exact document this file's fixture produced before the fused harvest
	/// landed — no typed policy, no typed body style — so a nil policy and an
	/// untstyled body still emit byte-for-byte what they did. the nonce is the
	/// one thing a render may not repeat, so both its sites are scrubbed.
	@Test("a nil policy is byte-identical to the pre-manifest document")
	func nilPolicyIsByteIdentical() {
		let node = ViewNode.element(tag: .div, attributes: [.class("pin-row")], children: .text("pinned"))
		let doc = HTMLDocument(
			title: "T10 pin",
			body: { node },
			styles: CSSStylesheet([CSSRule(".pinned", [.custom(.custom("color"), .authored("red"))])]),
			rawStyles: ["/* raw */ .raw { color: blue; }"],
			styleSheets: [StyleSheet(name: "pin") { CSSRule(".host-pin", [.padding(.rem(1))]) }],
			head: "<meta name=\"pin\" content=\"1\">",
			headContent: .script(src: "/pin.js"),
			bodyAttributes: "data-pin=\"body\"",
			htmlAttributes: "data-pin=\"html\"",
			clientMode: ClientBoot(config: RuntimeConfig(wsUrl: "ws://pin.example/ws")),
			dir: "rtl"
		)
		#expect(doc.typedContentSecurityPolicy == nil)
		#expect(Self.scrubbed(doc.markup.html) == Self.pinnedDocument)
	}

	private static let pinnedDocument: String = [
		"<!DOCTYPE html>",
		"<html lang=\"en\" data-pin=\"html\" dir=\"rtl\">",
		"<head>",
		"  <meta charset=\"UTF-8\">",
		"  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">",
		"          <meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'self'; script-src 'self' 'nonce-N'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' ws: wss:;\">  \(HTMLDocument.defaultIcon)",
		"  <title>T10 pin</title>",
		"  <meta name=\"pin\" content=\"1\"><script src=\"/pin.js\" nonce=\"N\"></script>",
		"<meta name=\"webui-config\" content=\"{&quot;wsUrl&quot;:&quot;ws://pin.example/ws&quot;}\">",
		"<script src=\"/ui/webui-engine.js\"></script>",
		"          <script nonce=\"N\">(function(){try{var r=document.documentElement,m=localStorage.getItem('webui-theme'),s=localStorage.getItem('webui-scheme');if(m)r.setAttribute('data-theme',m);if(s)r.setAttribute('data-scheme',s);}catch(e){}})();</script>",
		"  <style>",
		".pinned{color:red}.raw{color:blue}@layer webui, webui.utilities, host;@layer host{.host-pin{padding:1rem}}",
		"</style>",
		"</head>",
		"<body data-pin=\"body\">",
		"  <div class=\"pin-row\">pinned</div>",
		"  ",
		"</body>",
		"</html>",
	].joined(separator: "\n")
}
