import Foundation
import Synchronization
import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem

// MARK: - B-D2: the lean document init + the fluent modifier chain
//
// `WebUIDocument`'s canonical typed-body door is four parameters; every other
// document field is a copy-returning modifier that answers a new document with
// one field replaced (list fields replace too — a second call keeps only its
// own value). these tests pin each modifier's rendered effect, the
// `.clientFeatures` shard, the overload resolution of the lean init against
// the deprecated legacy builder init, and the rendered-body document's chain.

// MARK: - fixtures

/// a primitive view: its bytes are written during the document's render walk,
/// so it observes the document-level localization binding.
private struct LocalizedProbe: View {
	func render(into buffer: inout HTMLBuffer) {
		let strings = RenderContext.currentStrings
		let bound = RenderContext.documentLocalized
		buffer.append(
			"<probe data-dismiss=\"\(strings.dismiss)\" data-locale=\"\(bound?.locale ?? "ambient")\" data-direction=\"\(bound?.direction.rawValue ?? "ambient")\"></probe>"
		)
	}
}

/// the per-render nonce, normalized so two documents compare byte for byte.
private func scrubbed(_ html: String) -> String {
	html
		.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
		.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
}

/// the `<html …>` open tag of a rendered document.
private func openTag(_ html: String) -> String {
	guard let start = html.range(of: "<html"),
	      let end = html.range(of: ">", range: start.upperBound..<html.endIndex)
	else { return "" }
	return String(html[start.lowerBound..<end.upperBound])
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

/// a thread-safe sink for the class validator hook, so the serialized gate can
/// observe what the render routed through `HTMLClassValidator.onUndefined`.
private final class HookRecorder: Sendable {
	private let storage = Mutex<[String]>([])

	func record(_ value: String) { storage.withLock { $0.append(value) } }

	var recorded: [String] { storage.withLock { $0 } }
}

/// a theme with one token override, so its inline sheet is observable.
private let probeTheme = WebUITheme(palette: ThemePalette(tokens: [.colorBg: "#FAFAFA"]))

/// a host sheet with one class rule, so its attachment is observable.
private let probeSheet = StyleSheet(name: "modifier-probe") {
	CSSRule(".modifier-probe", [.padding(.px(2))])
}

/// one declared style, so its compiled `w-…` class token is observable.
private let probeStyle = Style([StyleDecl.padding(.px(4))])

// MARK: - the suite

@Suite("WebUIDocument modifiers")
struct WebUIDocumentModifierTests {

	// MARK: - the lean init

	@Test("the lean init resolves both spellings and the explicit 4-parameter call")
	func leanInitResolvesBothSpellings() {
		let trailing = WebUIDocument(title: "T") { Text("body") }
		let literal = WebUIDocument(title: "T", body: { Text("body") })
		let explicit = WebUIDocument(
			title: "T",
			runtimeConfig: nil,
			includeRuntime: true,
			body: { Text("body") }
		)

		#expect(scrubbed(trailing.markup.html) == scrubbed(literal.markup.html))
		#expect(scrubbed(literal.markup.html) == scrubbed(explicit.markup.html))
		#expect(trailing.title == "T")
		#expect(trailing.includeRuntime)
		#expect(trailing.runtimeConfig == nil)
		#expect(trailing.bodyNode != nil)
		#expect(trailing.markup.html.contains("body"))

		// the default title is the lean init's, and every field starts unset
		let bare = WebUIDocument { Text("bare") }
		#expect(bare.title == "WebUI")
		#expect(bare.theme == .standard)
		#expect(bare.clientFeatures == nil)
		#expect(bare.typedContentSecurityPolicy == nil)
		#expect(bare.locale == nil)
		#expect(bare.strings == nil)
		#expect(bare.dir == nil)
		#expect(bare.direction == nil)
	}

	@Test("the lean init carries runtimeConfig and includeRuntime")
	func leanInitCarriesRuntimeConfigAndIncludeRuntime() {
		let config = RuntimeConfig(renderToken: "rt-lean")
		let quiet = WebUIDocument(title: "L", runtimeConfig: config, includeRuntime: false) { Text("x") }
		#expect(quiet.runtimeConfig?.renderToken == "rt-lean")
		#expect(!quiet.includeRuntime)
		#expect(!quiet.markup.html.contains("webui-engine.js"))
		#expect(!quiet.markup.html.contains("webui-config"))

		let live = WebUIDocument(title: "L", runtimeConfig: config) { Text("x") }
		#expect(live.includeRuntime)
		let html = live.markup.html
		#expect(html.contains("webui-engine.js"))
		#expect(decodedConfig(from: html)?.contains("rt-lean") == true)
	}

	// MARK: - the modifiers

	@Test("theme modifier inlines the theme sheet")
	func themeModifier() {
		let doc = WebUIDocument(title: "t") { Raw(.trusted("<p>x</p>")) }.theme(probeTheme)
		#expect(doc.theme == probeTheme)
		#expect(doc.markup.html.contains("--color-bg: #FAFAFA;"))

		// the base document is untouched: the modifier returns a copy
		let base = WebUIDocument(title: "t") { Raw(.trusted("<p>x</p>")) }
		_ = base.theme(probeTheme)
		#expect(base.theme == .standard)
		#expect(!base.markup.html.contains("--color-bg: #FAFAFA;"))
	}

	@Test("themeStylesheet modifier links the theme sheet and skips the inline one")
	func themeStylesheetModifier() {
		let url = "/__assets/theme.modifier-probe.js"
		let doc = WebUIDocument(title: "t") { Raw(.trusted("<p>x</p>")) }
			.theme(probeTheme)
			.themeStylesheet(url)
		#expect(doc.themeStylesheetURL == url)
		let html = doc.markup.html
		#expect(html.contains("href=\"\(url)\""))
		#expect(!html.contains("--color-bg: #FAFAFA;"), "a linked theme sheet must not also be inlined")
	}

	@Test("themeStylesheet(includesAppStyles: true) drops the harvested @layer host block")
	func themeStylesheetIncludesAppStyles() {
		let style = probeStyle
		let body = ViewNode.styleScope(
			[style],
			children: ViewNode.element(
				tag: .div,
				attributes: [.class(ClassName("probe"))],
				children: .text("x")
			)
		)
		let url = "/__assets/theme.app-styles.js"

		// the default keeps the harvested block: existing callers are unchanged
		let plain = WebUIDocument(body: body, title: "t").themeStylesheet(url)
		#expect(plain.themeStylesheetURL == url)
		#expect(plain.markup.html.contains("@layer host{"))
		#expect(plain.markup.html.contains(".\(style.token.cssClass){"))

		// the external sheet ships the app catalog: no inline style block at all
		let external = WebUIDocument(body: body, title: "t").themeStylesheet(url, includesAppStyles: true)
		let html = external.markup.html
		#expect(external.themeStylesheetURL == url)
		#expect(html.contains("href=\"\(url)\""))
		#expect(!html.contains("<style"), "the harvested block must not be inlined when the linked sheet ships it")
		#expect(!html.contains("@layer host"))
		#expect(!html.contains(style.token.cssClass))
	}

	@Test("inlineHarvestedStyles(false) suppresses the harvested block with or without a theme sheet")
	func inlineHarvestedStylesToggle() {
		let style = probeStyle
		let body = ViewNode.styleScope(
			[style],
			children: ViewNode.element(
				tag: .div,
				attributes: [.class(ClassName("probe"))],
				children: .text("x")
			)
		)

		// no theme sheet at all: the toggle alone drops the block
		let bare = WebUIDocument(body: body, title: "t").inlineHarvestedStyles(false)
		#expect(!bare.markup.html.contains("@layer host"))
		#expect(!bare.markup.html.contains(style.token.cssClass))

		// with a linked theme sheet: still dropped
		let themed = WebUIDocument(body: body, title: "t")
			.themeStylesheet("/__assets/theme.probe.js")
			.inlineHarvestedStyles(false)
		let html = themed.markup.html
		#expect(html.contains("href=\"/__assets/theme.probe.js\""))
		#expect(!html.contains("@layer host"))

		// the default (true) is the pre-toggle render
		let kept = WebUIDocument(body: body, title: "t").inlineHarvestedStyles(true).markup.html
		#expect(kept.contains("@layer host{"))
		#expect(kept.contains(".\(style.token.cssClass){"))
	}

	@Test("locale modifier sets locale, strings and direction in one call")
	func localeModifier() {
		let doc = WebUIDocument(title: "t") { LocalizedProbe() }
			.locale("ar-SA", strings: .arabic, direction: .rtl)
		#expect(doc.locale == "ar-SA")
		#expect(doc.strings != nil)
		#expect(doc.direction == .rtl)
		#expect(doc.dir == "rtl")
		let html = doc.markup.html
		#expect(html.contains("data-dismiss=\"\(WebUIStrings.arabic.dismiss)\""))
		#expect(html.contains("data-locale=\"ar-SA\""))
		#expect(html.contains("data-direction=\"rtl\""))
		let tag = openTag(html)
		#expect(tag.contains("lang=\"ar-SA\""))
		#expect(tag.contains("dir=\"rtl\""))
		#expect(RenderContext.documentLocalized == nil, "the binding is scoped to the walk")

		// a nil direction leaves the document's direction untouched (the default
		// is no explicit dir; the html renders ltr), so `.dir("rtl")` before
		// `.locale(...)` keeps rtl
		let fr = WebUIDocument(title: "t") { Text("x") }.locale("fr")
		#expect(fr.locale == "fr")
		#expect(fr.strings == nil)
		#expect(fr.direction == nil)
		#expect(fr.dir == nil)
		#expect(openTag(fr.markup.html).contains("lang=\"fr\""))
		#expect(!openTag(fr.markup.html).contains("dir=\"ltr\""))
		let kept = WebUIDocument(title: "t") { Text("x") }.dir("rtl").locale("fr")
		#expect(kept.dir == "rtl")
		#expect(openTag(kept.markup.html).contains("dir=\"rtl\""))
	}

	@Test("stylesheets modifier attaches host sheets and replaces on the second call")
	func stylesheetsModifierReplaces() {
		let attached = WebUIDocument(title: "t") { Text("x") }.stylesheets([probeSheet])
		#expect(attached.styleSheets == [probeSheet])
		#expect(attached.markup.html.contains(".modifier-probe"))

		let second = StyleSheet(name: "modifier-second") { CSSRule(".modifier-second", [.padding(.px(4))]) }
		let replaced = attached.stylesheets([second])
		#expect(replaced.styleSheets == [second])
		let html = replaced.markup.html
		#expect(html.contains(".modifier-second"))
		#expect(!html.contains(".modifier-probe"), "a second .stylesheets call replaces, never appends")
	}

	@Test("pageScope modifier names the scope's stylesheet shard")
	func pageScopeModifier() {
		let scope = PageScope.showcase
		let doc = WebUIDocument(title: "t") { Text("x") }.pageScope(scope)
		#expect(doc.pageScope == scope)
		let expected = DesignSystemAssets.stylesheetURL(for: scope)
		#expect(doc.stylesheetURL == expected)
		#expect(doc.markup.html.contains("href=\"\(expected)\""))

		// the untyped door clears the typed scope and wins
		let untyped = doc.stylesheetURL("/custom/modifier.css")
		#expect(untyped.pageScope == nil)
		#expect(untyped.stylesheetURL == "/custom/modifier.css")
		#expect(untyped.markup.html.contains("href=\"/custom/modifier.css\""))
		#expect(!untyped.markup.html.contains("href=\"\(expected)\""))
	}

	@Test("head modifiers carry typed head content and raw markup")
	func headModifiers() {
		let typed = WebUIDocument(title: "t") { Text("x") }.head(.meta(name: "modifier-probe", content: "1"))
		#expect(typed.headContent?.nodes.isEmpty == false)
		#expect(typed.markup.html.contains("<meta name=\"modifier-probe\" content=\"1\">"))

		let raw = WebUIDocument(title: "t") { Text("x") }
			.head(raw: "<meta name=\"raw-modifier-probe\" content=\"2\">")
		#expect(raw.head == "<meta name=\"raw-modifier-probe\" content=\"2\">")
		#expect(raw.markup.html.contains("<meta name=\"raw-modifier-probe\" content=\"2\">"))
		#expect(raw.headContent == nil)
	}

	@Test("contentSecurityPolicy modifiers set the typed and string doors")
	func contentSecurityPolicyModifiers() {
		var policy = ContentSecurityPolicy()
		policy.add(.selfSource, to: .defaultSrc)
		let typed = WebUIDocument(title: "t") { Text("x") }.contentSecurityPolicy(policy)
		#expect(typed.typedContentSecurityPolicy == policy)
		#expect(typed.contentSecurityPolicy == nil)
		let typedHTML = scrubbed(typed.markup.html)
		#expect(typedHTML.contains("<meta http-equiv=\"Content-Security-Policy\""))
		#expect(typedHTML.contains("default-src 'self'; script-src 'nonce-N'"))

		// the string overload is the legacy door: merged per name with extras
		let raw = WebUIDocument(title: "t") { Text("x") }.contentSecurityPolicy(raw: "default-src 'none'")
		#expect(raw.contentSecurityPolicy == "default-src 'none'")
		#expect(raw.typedContentSecurityPolicy == nil)
		#expect(scrubbed(raw.markup.html).contains("default-src 'none'"))

		// when both are set the typed door is the whole policy
		let both = WebUIDocument(title: "t") { Text("x") }
			.contentSecurityPolicy(raw: "default-src 'none'")
			.contentSecurityPolicy(policy)
		#expect(both.typedContentSecurityPolicy == policy)
		#expect(both.contentSecurityPolicy == "default-src 'none'")
		let bothHTML = scrubbed(both.markup.html)
		#expect(bothHTML.contains("default-src 'self'; script-src 'nonce-N'"))
		#expect(!bothHTML.contains("default-src 'none'"))
	}

	@Test("bodyAttributes, scheme and lang/dir modifiers land on the document tags")
	func tagModifiers() {
		let body = WebUIDocument(title: "t") { Text("x") }.bodyAttributes("data-modifier=\"body\"")
		#expect(body.bodyAttributes == "data-modifier=\"body\"")
		#expect(body.markup.html.contains("<body data-modifier=\"body\">"))

		let scheme = WebUIDocument(title: "t") { Text("x") }.scheme("nebula")
		#expect(scheme.scheme == "nebula")
		#expect(openTag(scheme.markup.html).contains("data-scheme=\"nebula\""))

		let lang = WebUIDocument(title: "t") { Text("x") }.lang("de")
		#expect(lang.lang == "de")
		#expect(openTag(lang.markup.html).contains("lang=\"de\""))
		// the catalog locale wins over the raw lang
		let localized = lang.locale("fr")
		#expect(localized.lang == "de")
		#expect(openTag(localized.markup.html).contains("lang=\"fr\""))

		let dir = WebUIDocument(title: "t") { Text("x") }.dir("rtl")
		#expect(dir.dir == "rtl")
		#expect(openTag(dir.markup.html).contains("dir=\"rtl\""))
		// the typed direction wins over the raw dir
		let typedDirection = dir.locale("fr", direction: .ltr)
		#expect(typedDirection.dir == "ltr")
		#expect(openTag(typedDirection.markup.html).contains("dir=\"ltr\""))
		let cleared = dir.dir(nil)
		#expect(cleared.dir == nil)
		#expect(!openTag(cleared.markup.html).contains("dir="))
	}

	@Test("checkClasses modifier routes undefined classes through the validator hook")
	func checkClassesModifier() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let seen = HookRecorder()
			HTMLClassValidator.onUndefined = { seen.record($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let doc = WebUIDocument(title: "t") {
				Raw(.trusted("<div class=\"totally-bogus-modifier\">x</div>"))
			}.checkClasses()
			#expect(doc.checkClasses)
			_ = doc.markup.html
			#expect(seen.recorded.contains("totally-bogus-modifier"))

			// without the modifier the validator does not run
			let quiet = HookRecorder()
			HTMLClassValidator.onUndefined = { quiet.record($0) }
			let plain = WebUIDocument(title: "t") {
				Raw(.trusted("<div class=\"other-bogus-modifier\">x</div>"))
			}
			#expect(!plain.checkClasses)
			_ = plain.markup.html
			#expect(quiet.recorded.isEmpty)

			// the explicit off spelling answers false
			#expect(!WebUIDocument(title: "t") { Text("x") }.checkClasses(false).checkClasses)
		}
	}

	@Test("rawStyles modifier stores raw css and replaces on the second call")
	func rawStylesModifierReplaces() {
		let first = ".modifier-raw-a { color: red; }"
		let second = ".modifier-raw-b { color: blue; }"
		let doc = WebUIDocument(title: "t") { Text("x") }.rawStyles([first])
		#expect(doc.rawStyles == [first])
		#expect(doc.markup.html.contains(first))

		let replaced = doc.rawStyles([second])
		#expect(replaced.rawStyles == [second])
		let html = replaced.markup.html
		#expect(html.contains(second))
		#expect(!html.contains(first), "a second .rawStyles call replaces, never appends")
	}

	@Test("stylesheetURL modifier links, inlines on nil, and clears a typed page scope")
	func stylesheetURLModifier() {
		let linked = WebUIDocument(title: "t") { Text("x") }.stylesheetURL("/custom/modifier.css")
		#expect(linked.stylesheetURL == "/custom/modifier.css")
		#expect(linked.markup.html.contains("<link rel=\"stylesheet\" href=\"/custom/modifier.css\">"))

		let inlined = WebUIDocument(title: "t") { Text("x") }.stylesheetURL(nil)
		#expect(inlined.stylesheetURL == nil)
		let html = inlined.markup.html
		#expect(html.contains("<style>"))
		#expect(!html.contains("href=\"\(DesignSystemAssets.stylesheetURL)\""))

		let scoped = WebUIDocument(title: "t") { Text("x") }
			.pageScope(.showcase)
			.stylesheetURL("/custom/modifier.css")
		#expect(scoped.pageScope == nil)
		#expect(scoped.stylesheetURL == "/custom/modifier.css")
		#expect(scoped.markup.html.contains("href=\"/custom/modifier.css\""))
	}

	@Test("clientMode modifier boots the engine with the declared config")
	func clientModeModifier() {
		let boot = ClientBoot(config: RuntimeConfig(wsUrl: "ws://modifier.example/ws"))
		let doc = WebUIDocument(title: "t") { Text("x") }.clientMode(boot)
		#expect(doc.clientMode != nil)
		let config = decodedConfig(from: doc.markup.html)
		#expect(config?.contains("ws://modifier.example/ws") == true)

		let bare = WebUIDocument(title: "t") { Text("x") }
		#expect(bare.clientMode == nil)
		#expect(decodedConfig(from: bare.markup.html).map { $0.contains("ws://modifier.example/ws") } == false)
	}

	@Test("contentSecurityPolicyExtras and capabilities modifiers join the derived policy")
	func contentSecurityPolicyExtrasAndCapabilitiesModifiers() {
		let extras = "img-src 'self' https://cdn.modifier.example"
		let withExtras = WebUIDocument(title: "t") { Text("x") }.contentSecurityPolicyExtras(extras)
		#expect(withExtras.contentSecurityPolicyExtras == extras)
		#expect(withExtras.markup.html.contains("https://cdn.modifier.example"))

		let withCapabilities = WebUIDocument(title: "t") { Text("x") }
			.contentSecurityPolicyCapabilities([.workers])
		#expect(withCapabilities.contentSecurityPolicyCapabilities == [.workers])
		#expect(withCapabilities.markup.html.contains("worker-src 'self' blob:"))
		#expect(!WebUIDocument(title: "t") { Text("x") }.markup.html.contains("worker-src"))
	}

	// MARK: - clientFeatures

	@Test("clientFeatures modifier rides the client shard in the served html")
	func clientFeaturesModifier() throws {
		let doc = WebUIDocument(title: "t") { Text("x") }.clientFeatures([.upload])
		#expect(doc.clientFeatures == [.upload])

		let shardTag = ClientAssets.scriptTag(for: [.upload])
		#expect(!shardTag.isEmpty)
		let html = doc.markup.html
		let shardRange = try #require(html.range(of: shardTag), "the declared upload shard tag is missing")
		let engineRange = try #require(html.range(of: "<script src=\"/ui/webui-engine.js\"></script>"))
		#expect(shardRange.lowerBound < engineRange.lowerBound)

		// a bit whose fragment is retired still resolves into the feature set,
		// even when the body carries no marker at all
		let declaredOnly = WebUIDocument(title: "t") { Text("x") }.clientFeatures([.forms])
		#expect(declaredOnly.clientFeatures == [.forms])
		let resolved = ClientAssets.resolved(
			manifest: declaredOnly.harvestedManifest,
			declared: declaredOnly.clientFeatures,
			bodyMarkup: ""
		)
		#expect(resolved.contains(.forms))
		#expect(resolved == [.core, .forms])
	}

	@Test("clientFeatures unions with the body walk's harvested bits")
	func clientFeaturesUnionAndAutoHarvest() {
		let zone = UploadZone(destination: .attachments, route: "/upload") { Text("drop") }
		let auto = WebUIDocument(title: "t") { zone }
		#expect(auto.clientFeatures == nil)
		#expect(auto.harvestedManifest.features.contains(.upload))
		#expect(auto.markup.html.contains(ClientAssets.scriptTag(for: [.upload])))

		let unioned = WebUIDocument(title: "t") { zone }.clientFeatures([.forms])
		let resolved = ClientAssets.resolved(
			manifest: unioned.harvestedManifest,
			declared: unioned.clientFeatures,
			bodyMarkup: ""
		)
		#expect(resolved == [.core, .forms, .upload])
		// upload is the only present fragment, so the page links its shard
		#expect(unioned.markup.html.contains(ClientAssets.scriptTag(for: [.forms, .upload])))
	}

	@Test("a legacy builder-init document with no clientFeatures keeps its bytes")
	func legacyClientFeaturesNilKeepsBehaviour() {
		let legacy = WebUIDocument(title: "t", body: { Text("x") })
		#expect(legacy.clientFeatures == nil)
		let html = legacy.markup.html
		#expect(!html.contains("/__assets/client."))
		#expect(!html.contains("data-webui-client"))

		let lean = WebUIDocument(title: "t") { Text("x") }
		#expect(scrubbed(html) == scrubbed(lean.markup.html))
	}

	// MARK: - chaining

	@Test("a five-modifier chain equals the same document built with the legacy init")
	func modifierChainEqualsLegacyInit() {
		let chained = WebUIDocument(title: "Chain") { Raw(.trusted("<p>chain</p>")) }
			.theme(probeTheme)
			.stylesheets([probeSheet])
			.locale("fr", strings: .arabic, direction: .rtl)
			.bodyAttributes("data-chain=\"1\"")
			.scheme("nebula")
		let legacy = WebUIDocument(
			title: "Chain",
			body: { Raw(.trusted("<p>chain</p>")) },
			bodyAttributes: "data-chain=\"1\"",
			lang: "fr",
			locale: "fr",
			strings: .arabic,
			dir: "rtl",
			direction: .rtl,
			theme: probeTheme,
			styleSheets: [probeSheet],
			scheme: "nebula"
		)
		#expect(scrubbed(chained.markup.html) == scrubbed(legacy.markup.html))

		// and the chain's stored fields are the ones the legacy init set
		#expect(chained.theme == legacy.theme)
		#expect(chained.styleSheets == legacy.styleSheets)
		#expect(chained.locale == legacy.locale)
		#expect(chained.strings != nil)
		#expect(chained.direction == legacy.direction)
		#expect(chained.bodyAttributes == legacy.bodyAttributes)
		#expect(chained.scheme == legacy.scheme)
	}

	@Test("a rendered-body document chains every modifier off its four-parameter door")
	func renderedBodyChainsModifiers() throws {
		let body = RenderedBody(markup: .trusted("<p>rendered</p>"))
		let doc = WebUIDocument(title: "R", rendered: body)
			.clientFeatures([.upload])
			.head(.meta(name: "rendered-modifier-probe", content: "1"))
		#expect(doc.clientFeatures == [.upload])
		let html = doc.markup.html
		#expect(html.contains("<p>rendered</p>"))
		#expect(html.contains(ClientAssets.scriptTag(for: [.upload])))
		#expect(html.contains("<meta name=\"rendered-modifier-probe\" content=\"1\">"))

		// the bare rendered door is the same bytes as the same body through the lean init
		let bare = WebUIDocument(title: "R", rendered: body).markup.html
		let builder = WebUIDocument(title: "R") { Raw(.trusted("<p>rendered</p>")) }.markup.html
		#expect(scrubbed(bare) == scrubbed(builder))
	}

	@Test("a ViewNode body takes the lean init and renders the closure door's bytes")
	func leanViewNodeInit() {
		let node = Div { Text("x") }.viewNode
		let lean = WebUIDocument(title: "t", body: node)
		let builder = WebUIDocument(title: "t") { Div { Text("x") } }
		#expect(lean.title == "t")
		#expect(lean.bodyNode != nil, "the node is stored as the designated bodyNode")
		#expect(lean.includeRuntime == builder.includeRuntime)
		#expect(scrubbed(lean.markup.html) == scrubbed(builder.markup.html))

		// the runtime switch forwards the way the closure door's does
		let bare = WebUIDocument(title: "t", includeRuntime: false, body: node)
		#expect(!bare.includeRuntime)
		#expect(
			scrubbed(bare.markup.html)
				== scrubbed(WebUIDocument(title: "t", includeRuntime: false) { Div { Text("x") } }.markup.html)
		)

		// and the lean node door chains the same modifiers
		let themed = WebUIDocument(title: "t", body: node).theme(probeTheme)
		#expect(themed.theme == probeTheme)
		#expect(scrubbed(themed.markup.html) == scrubbed(WebUIDocument(title: "t") { Div { Text("x") } }.theme(probeTheme).markup.html))
	}

	@Test("a body:-first call still resolves to the forwarding init")
	func bodyFirstResolvesToForwardingInit() {
		let node = Div { Text("x") }.viewNode
		let forwarding = WebUIDocument(body: node)
		#expect(forwarding.clientFeatures == nil, "the 26-parameter forwarding door, not the lean node init")
		#expect(scrubbed(forwarding.markup.html) == scrubbed(WebUIDocument(title: "WebUI", body: { Div { Text("x") } }).markup.html))
	}

	@Test("every modifier returns a copy — the receiver is never mutated")
	func modifiersReturnCopies() {
		let base = WebUIDocument(title: "t") { Text("x") }
		let modified: WebUIDocument = base
			.theme(probeTheme)
			.clientFeatures([.upload])
			.stylesheets([probeSheet])
			.pageScope(.showcase)
			.scheme("nebula")
			.rawStyles([".copied { color: red; }"])
			.checkClasses()
		#expect(base.theme == .standard)
		#expect(base.clientFeatures == nil)
		#expect(base.styleSheets.isEmpty)
		#expect(base.pageScope == nil)
		#expect(base.scheme == nil)
		#expect(base.rawStyles.isEmpty)
		#expect(!base.checkClasses)
		#expect(modified.title == base.title)
		#expect(modified.theme == probeTheme)
		// a repeat of the same modifier is idempotent
		let twice = base.theme(probeTheme).theme(probeTheme)
		#expect(scrubbed(twice.markup.html) == scrubbed(base.theme(probeTheme).markup.html))
	}

	// MARK: - empty-manifest w-* diagnostic

	@Test("hasUnharvestedStyleClasses flags a Raw body that lost its manifest and clears a harvested body")
	func unharvestedStyleClassesDiagnostic() {
		let classToken = probeStyle.token.cssClass
		#expect(classToken.hasPrefix("w-"))
		let html = "<div class=\"\(classToken)\">styled</div>"

		// wrapping a .w-* body in Raw(.trusted(…)) drops the harvest: the helper fires
		let rawDocument = WebUIDocument(title: "t") { Raw(.trusted(html)) }
		let rawManifest = rawDocument.harvestedManifest
		#expect(rawManifest.styles.isEmpty)
		#expect(WebUIDocument.hasUnharvestedStyleClasses(in: html, manifest: rawManifest))
		// and the rendered page carries the class with no compiled rule behind it
		let rawHTML = rawDocument.markup.html
		#expect(rawHTML.contains(classToken))
		#expect(!rawHTML.contains("@layer host{"))

		// the rendered door with an empty manifest is the bodyNode == nil path
		// the once-per-process warning fires on
		let stripped = WebUIDocument(title: "t", rendered: RenderedBody(markup: .trusted(html)))
		#expect(stripped.harvestedManifest.styles.isEmpty)
		#expect(stripped.harvestedManifest.compiledStyles.css.isEmpty)
		#expect(!stripped.markup.html.contains("@layer host{"))

		// a body whose manifest carries styles answers false: nothing is unharvested
		var manifest = DocumentManifest()
		manifest.record(styles: [probeStyle])
		manifest.compileStyles()
		let kept = RenderedBody(markup: .trusted(html), manifest: manifest)
		#expect(!WebUIDocument.hasUnharvestedStyleClasses(in: html, manifest: kept.manifest))
		let keptHTML = WebUIDocument(title: "t", rendered: kept).markup.html
		#expect(keptHTML.contains("@layer host{"))
		#expect(keptHTML.contains(".\(classToken){padding:4px;}"))

		// plain markup with no w- token stays quiet even with an empty manifest
		#expect(!WebUIDocument.hasUnharvestedStyleClasses(
			in: "<div class=\"banner\">x</div>",
			manifest: DocumentManifest()
		))
		// a w- token outside a class attribute is not a style class
		#expect(!WebUIDocument.hasUnharvestedStyleClasses(
			in: "<p>w-01234567</p>",
			manifest: DocumentManifest()
		))
	}
}
