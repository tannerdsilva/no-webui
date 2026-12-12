import Foundation
import WebUI

// MARK: - WebUIDocument
public struct WebUIDocument: View {
	public let title: String
	public let body: UnsafeMarkup
	/// the typed body a `@ViewBuilder` initializer carried (see `HTMLDocument`).
	private(set) public var bodyNode: ViewNode?
	public let scripts: String
	/// Raw `<head>` markup, verbatim — the escape hatch; prefer ``headContent``.
	public let head: String
	/// typed head content (metas, open-graph, JSON-LD, links, scripts) — carried
	/// to `HTMLDocument`, which renders it with the render nonce.
	public let headContent: HeadContent?
	public let bodyAttributes: String
	public let devMode: Bool
	public let lang: String
	/// the document's locale (BCP-47), feeding `<html lang>`; wins over ``lang``
	/// when both are set (W4.5).
	public let locale: String?
	/// the page's string catalog (W4.5). nil keeps every component's English
	/// default; set it (with ``locale`` and ``direction``) and the render pass
	/// resolves `RenderContext.currentStrings` to this catalog.
	public let strings: WebUIStrings?
	/// the document's base direction (`ltr` / `rtl`); nil omits the attribute.
	public let dir: String?
	/// the typed base direction; wins over ``dir`` when both are set.
	public let direction: Directionality?
	public let includeRuntime: Bool
	public let runtimeConfig: RuntimeConfig?
	public let contentSecurityPolicy: String?
	/// Directives merged per name into the effective policy (the framework's nonce-aware
	/// default, or ``contentSecurityPolicy`` when set) — see `HTMLDocument`.
	public let contentSecurityPolicyExtras: String?
	/// Capabilities this page declares, each contributing its own policy directives —
	/// see ``HTMLDocument/contentSecurityPolicyCapabilities``.
	public let contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability>
	public let theme: WebUITheme
	public let clientMode: ClientBoot?
	public let rawStyles: [String]
	/// Host-defined ``StyleSheet``s, forwarded to the document — emitted after
	/// the framework sheet and the theme, so a host component wins the cascade
	/// by origin. a page without any is byte-identical to one that never heard
	/// of the type.
	public let styleSheets: [StyleSheet]
	/// when set, the design-system sheet is emitted as a cacheable
	/// `<link rel="stylesheet">` instead of being inlined (default
	/// `/__assets/css` — hosts serve the same bytes via
	/// `DesignSystemAssets.minifiedCss`). pass `nil` to inline like before.
	public let stylesheetURL: String?
	/// the typed page scope this page declares (see ``PageScope``). when set, it
	/// names the same sheet ``stylesheetURL`` does; the typed name wins, so a
	/// page cannot link a scope it did not declare. `nil` keeps the untyped
	/// door's behavior.
	public let pageScope: PageScope?
	/// A content-addressed theme catalog (see ``ThemeSheet``) to LINK after the base sheet.
	///
	/// When set, the inline theme is skipped: the sheet is immutable-cached, so a second
	/// navigation transfers zero theme bytes. Pair it with a ``ThemeSheet``'s `url`, and hand
	/// the same sheet to `WebUIServerConfig.themeSheet` so the route exists.
	public let themeStylesheetURL: String?
	/// dev-time class validation: when true, the rendered document is scanned
	/// against the shipped sheet and every undefined class is routed through
	/// `HTMLClassValidator.onUndefined`. catches typo'd class names that
	/// otherwise render silently unstyled. default false.
	public let checkClasses: Bool
	@available(*, deprecated, message: "pass a @ViewBuilder body closure instead of a pre-rendered UnsafeMarkup body")
	public init(
		title: String = "WebUI",
		body: UnsafeMarkup,
		scripts: String = "",
		head: String = "",
		headContent: HeadContent? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
		devMode: Bool = false,
		lang: String = "en",
		locale: String? = nil,
		strings: WebUIStrings? = nil,
		dir: String? = nil,
		direction: Directionality? = nil,
		includeRuntime: Bool = true,
		runtimeConfig: RuntimeConfig? = nil,
		contentSecurityPolicy: String? = nil,
		contentSecurityPolicyExtras: String? = nil,
		contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
		theme: WebUITheme = .standard,
		rawStyles: [String] = [],
		styleSheets: [StyleSheet] = [],
		pageScope: PageScope? = nil,
		stylesheetURL: String? = DesignSystemAssets.stylesheetURL,
		themeStylesheetURL: String? = nil,
		checkClasses: Bool = false
	) {
		self.init(
			title: title,
			body: body,
			bodyNode: nil,
			scripts: scripts,
			head: head,
			headContent: headContent,
			bodyAttributes: bodyAttributes,
			clientMode: clientMode,
			devMode: devMode,
			lang: lang,
			locale: locale,
			strings: strings,
			dir: dir,
			direction: direction,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig,
			contentSecurityPolicy: contentSecurityPolicy,
			contentSecurityPolicyExtras: contentSecurityPolicyExtras,
			contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
			theme: theme,
			rawStyles: rawStyles,
			styleSheets: styleSheets,
			pageScope: pageScope,
			stylesheetURL: stylesheetURL,
			themeStylesheetURL: themeStylesheetURL,
			checkClasses: checkClasses
		)
	}

	/// the designated storage initializer: one body, either pre-rendered markup
	/// or a typed node materialized at render time. both public doors forward
	/// here, so neither door is deprecated in the other's implementation.
	init(
		title: String = "WebUI",
		body: UnsafeMarkup,
		bodyNode: ViewNode?,
		scripts: String = "",
		head: String = "",
		headContent: HeadContent? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
		devMode: Bool = false,
		lang: String = "en",
		locale: String? = nil,
		strings: WebUIStrings? = nil,
		dir: String? = nil,
		direction: Directionality? = nil,
		includeRuntime: Bool = true,
		runtimeConfig: RuntimeConfig? = nil,
		contentSecurityPolicy: String? = nil,
		contentSecurityPolicyExtras: String? = nil,
		contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
		theme: WebUITheme = .standard,
		rawStyles: [String] = [],
		styleSheets: [StyleSheet] = [],
		pageScope: PageScope? = nil,
		stylesheetURL: String? = DesignSystemAssets.stylesheetURL,
		themeStylesheetURL: String? = nil,
		checkClasses: Bool = false
	) {
		self.title = title
		self.body = body
		self.bodyNode = bodyNode
		self.scripts = scripts
		self.head = head
		self.headContent = headContent
		self.bodyAttributes = bodyAttributes
		self.clientMode = clientMode
		self.devMode = devMode
		self.lang = lang
		self.locale = locale
		self.strings = strings
		self.dir = dir
		self.direction = direction
		self.includeRuntime = includeRuntime
		self.runtimeConfig = runtimeConfig
		self.contentSecurityPolicy = contentSecurityPolicy
		self.contentSecurityPolicyExtras = contentSecurityPolicyExtras
		self.contentSecurityPolicyCapabilities = contentSecurityPolicyCapabilities
		self.theme = theme
		self.rawStyles = rawStyles
		self.styleSheets = styleSheets
		self.pageScope = pageScope
		// the typed scope wins: the two doors name the same sheet, and the typed
		// name is the one that cannot drift.
		self.stylesheetURL = pageScope.map { DesignSystemAssets.stylesheetURL(for: $0) } ?? stylesheetURL
		self.themeStylesheetURL = themeStylesheetURL
		self.checkClasses = checkClasses
	}


	/// a typed body: the closure builds one node, rendered when the document
	/// renders. the spelling every in-tree page uses.
	public init(
		title: String = "WebUI",
		@ViewBuilder body: () -> some View,
		scripts: String = "",
		head: String = "",
		headContent: HeadContent? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
		devMode: Bool = false,
		lang: String = "en",
		locale: String? = nil,
		strings: WebUIStrings? = nil,
		dir: String? = nil,
		direction: Directionality? = nil,
		includeRuntime: Bool = true,
		runtimeConfig: RuntimeConfig? = nil,
		contentSecurityPolicy: String? = nil,
		contentSecurityPolicyExtras: String? = nil,
		contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
		theme: WebUITheme = .standard,
		rawStyles: [String] = [],
		styleSheets: [StyleSheet] = [],
		pageScope: PageScope? = nil,
		stylesheetURL: String? = DesignSystemAssets.stylesheetURL,
		themeStylesheetURL: String? = nil,
		checkClasses: Bool = false
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body().viewNode,
			scripts: scripts,
			head: head,
			headContent: headContent,
			bodyAttributes: bodyAttributes,
			clientMode: clientMode,
			devMode: devMode,
			lang: lang,
			locale: locale,
			strings: strings,
			dir: dir,
			direction: direction,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig,
			contentSecurityPolicy: contentSecurityPolicy,
			contentSecurityPolicyExtras: contentSecurityPolicyExtras,
			contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
			theme: theme,
			rawStyles: rawStyles,
			styleSheets: styleSheets,
			pageScope: pageScope,
			stylesheetURL: stylesheetURL,
			themeStylesheetURL: themeStylesheetURL,
			checkClasses: checkClasses
		)
	}

	/// a typed body, a typed head, and a typed content-security policy.
	///
	/// the door for a page that keeps its `<head>` and its policy as values
	/// instead of markup: `body` renders once and the same walk harvests the
	/// document's facts (islands, styles, framework markup — see
	/// ``DocumentManifest``), `head` joins the document's typed head content
	/// (``HeadContent``), and a non-nil `contentSecurityPolicy` is rendered into
	/// the policy the document emits. every other parameter is the one the other
	/// initializers carry, with the same default and the same meaning.
	///
	/// `nil` — and an empty policy, which renders no directive — keeps today's
	/// bytes: the document derives its policy exactly as it does for a page that
	/// never named one. a policy that names no `'nonce-…'` source suppresses the
	/// inline theme prelude, because this door cannot see the document's render
	/// nonce — the framework's existing rule (see `HTMLDocument`).
	public init(
		body: ViewNode,
		title: String = "WebUI",
		head: [HeadContent.Node] = [],
		contentSecurityPolicy: ContentSecurityPolicy? = nil,
		scripts: String = "",
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
		devMode: Bool = false,
		lang: String = "en",
		locale: String? = nil,
		strings: WebUIStrings? = nil,
		dir: String? = nil,
		direction: Directionality? = nil,
		includeRuntime: Bool = true,
		runtimeConfig: RuntimeConfig? = nil,
		contentSecurityPolicyExtras: String? = nil,
		contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
		theme: WebUITheme = .standard,
		rawStyles: [String] = [],
		styleSheets: [StyleSheet] = [],
		pageScope: PageScope? = nil,
		stylesheetURL: String? = DesignSystemAssets.stylesheetURL,
		themeStylesheetURL: String? = nil,
		checkClasses: Bool = false
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body,
			scripts: scripts,
			head: "",
			headContent: head.isEmpty ? nil : HeadContent(nodes: head),
			bodyAttributes: bodyAttributes,
			clientMode: clientMode,
			devMode: devMode,
			lang: lang,
			locale: locale,
			strings: strings,
			dir: dir,
			direction: direction,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig,
			contentSecurityPolicy: contentSecurityPolicy.flatMap { Self.renderedPolicy($0) },
			contentSecurityPolicyExtras: contentSecurityPolicyExtras,
			contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
			theme: theme,
			rawStyles: rawStyles,
			styleSheets: styleSheets,
			pageScope: pageScope,
			stylesheetURL: stylesheetURL,
			themeStylesheetURL: themeStylesheetURL,
			checkClasses: checkClasses
		)
	}

	/// the policy string a typed policy contributes to the document.
	///
	/// `nil` for a policy that names no directive: an empty string is not "no
	/// directives", it is the document's "no policy" — which would drop the
	/// derived default along with it, so the nil door is the honest one.
	private static func renderedPolicy(_ policy: ContentSecurityPolicy) -> String? {
		guard !policy.isEmpty else { return nil }
		let rendered = policy.render()
		return rendered.isEmpty ? nil : rendered
	}

	/// the body bytes this render emits and the document facts the same walk
	/// harvested.
	///
	/// a typed body renders once, into the buffer whose bytes become the page,
	/// with the manifest attached — so the harvest costs no second pass over
	/// finished markup. the plain markup door has no arena to walk: it carries
	/// the caller's bytes and an empty manifest, and those bytes are the ones it
	/// always emitted.
	private func resolvedBody() -> (markup: UnsafeMarkup, manifest: DocumentManifest) {
		guard let bodyNode else { return (body, DocumentManifest()) }
		var harvest: DocumentManifest? = DocumentManifest()
		var bodyBuffer = HTMLBuffer()
		bodyNode.render(into: &bodyBuffer, harvesting: &harvest)
		return (.rendered(bodyBuffer.finish()), harvest ?? DocumentManifest())
	}

	/// what this document's body declares, harvested from one render walk.
	///
	/// the walk writes the body into a discarded buffer and records the style
	/// catalogs, island mounts and framework markup it passed — the facts
	/// ``render(into:)`` folds into the page it emits. a diagnostic door: it
	/// renders the body, so a caller reads it once (a test, a lint), never per
	/// request.
	public var harvestedManifest: DocumentManifest { resolvedBody().manifest }

	/// `config` with every mounted island folded in.
	///
	/// mounting a region is the whole grant, so the island's name joins
	/// ``RuntimeConfig/capabilities`` (caller order first, then first-seen mount
	/// order, deduped) and its `entryURL` joins ``RuntimeConfig/islandURLs``.
	/// a table the caller already published wins: a host's content-addressed
	/// path is the one the engine should fetch, and the descriptor only knows
	/// the stable alias.
	private static func folding(_ islands: [IslandDescriptor], into config: RuntimeConfig) -> RuntimeConfig {
		var folded = config.addingCapabilities(islands.map(\.name))
		var urls = folded.islandURLs ?? [:]
		for island in islands where urls[island.name] == nil {
			urls[island.name] = island.entryURL
		}
		folded.islandURLs = urls
		return folded
	}

	/// the design-system sheet (layout rules + embedded css), minified once —
	/// the same bytes the servers serve on `/__assets/css` (see
	/// `DesignSystemAssets.minifiedCss`), so a page that links instead of
	/// inlining is byte-equivalent.
	public static let minifiedDesignStyles: String = DesignSystemAssets.minifiedCss

	public func render(into buffer: inout HTMLBuffer) {
		let (body, manifest) = resolvedBody()
		// the theme block lands after the base sheet, so its `:root`
		// overrides win the cascade. `.standard` contributes nothing and the
		// document stays byte-identical to the unthemed one.
		// a LINKED theme sheet wins over an inline one: it is content-addressed, so the
		// browser caches it and a second navigation transfers zero theme bytes. inlining is
		// what made the theme ride every page (the plan's B7).
		let linksThemeSheet = themeStylesheetURL != nil
		let themeCSS = linksThemeSheet ? "" : theme.stylesheet()
		// the styles the body harvested, compiled once by the walk into one
		// `@layer host` block. the sheet is self-contained — its order statement
		// fixes `host` last wherever the bytes land — so it rides right after the
		// framework sheet. a page that declared no styles ships none of this and
		// stays byte-identical.
		let compiledStyles = manifest.compiledStyles.css
		var rawStyles: [String]
		if stylesheetURL != nil {
			// linked sheet mode: only theme + page-scoped styles stay inline.
			rawStyles = []
			if !compiledStyles.isEmpty { rawStyles.append(compiledStyles) }
			if !themeCSS.isEmpty { rawStyles.append(themeCSS) }
			rawStyles.append(contentsOf: self.rawStyles)
		} else {
			rawStyles = [Self.minifiedDesignStyles]
			if !compiledStyles.isEmpty { rawStyles.append(compiledStyles) }
			if !themeCSS.isEmpty { rawStyles.append(themeCSS) }
			rawStyles.append(contentsOf: self.rawStyles)
		}
		// the island wiring: a mounted capability island declares its own
		// grant, and declaring it is the whole grant. the walk recorded every
		// mount, so this reads descriptors instead of scanning the finished
		// markup for a `data-webui-island` attribute. a body that mounts nothing
		// stays byte-identical: no islands, no config touched.
		let islands = manifest.islands
		let effectiveRuntimeConfig: RuntimeConfig?
		let effectiveClientMode: ClientBoot?
		if islands.isEmpty {
			effectiveRuntimeConfig = runtimeConfig
			effectiveClientMode = clientMode
		} else if let clientMode {
			effectiveRuntimeConfig = runtimeConfig.map { Self.folding(islands, into: $0) }
			effectiveClientMode = ClientBoot(
				config: Self.folding(islands, into: clientMode.config ?? RuntimeConfig())
			)
		} else if let runtimeConfig {
			// a declaration with an explicit config and no clientMode still
			// grants: the config the engine boots is the caller's, folded.
			effectiveRuntimeConfig = Self.folding(islands, into: runtimeConfig)
			effectiveClientMode = nil
		} else {
			// a bare mount with no config at all still grants: the engine boots
			// with a config carrying the names and the artifact urls.
			effectiveRuntimeConfig = nil
			effectiveClientMode = ClientBoot(config: Self.folding(islands, into: RuntimeConfig()))
		}

		let doc = HTMLDocument(
			title: title,
			body: body,
			bodyNode: nil,
			styles: CSSStylesheet([]),
			rawStyles: rawStyles,
			styleSheets: styleSheets,
			scripts: scripts,
			head: head,
			headContent: headContent,
			bodyAttributes: bodyAttributes,
			clientMode: effectiveClientMode,
			devMode: devMode,
			lang: locale ?? lang,
			dir: dir,
			direction: direction,
			includeRuntime: includeRuntime,
			runtimeConfig: effectiveRuntimeConfig,
			contentSecurityPolicy: contentSecurityPolicy,
			contentSecurityPolicyExtras: contentSecurityPolicyExtras,
			contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
			preMinifiedStyles: true,
			stylesheetURL: stylesheetURL,
			themeStylesheetURL: themeStylesheetURL,
			// inline mode carries the sheet in rawStyles (see the rawStyles
			// block above) — the missing-sheet diagnostics must stay quiet
			inlinedComponentStyles: stylesheetURL == nil
		)
		let html = doc.markup.html
		if checkClasses {
			// the page's own `@layer host` rules declare the `w-…` tokens its
			// elements name, so those tokens are DECLARED by this document — the
			// shipped sheet never carries them. without this the validator
			// reports every folded modifier as an undefined design-system class
			// (`[WebUIShowcase] undefined design-system class on showcase: w-…`).
			let ownTokens = Set(manifest.styles.map { $0.token.cssClass })
			HTMLClassValidator.report(html: html, extra: ownTokens)
		}
		buffer.append(html)
	}



	/// render this document and hand it out as the body of a typed response —
	/// the bridge a page render uses now that renders answer with
	/// ``HTTPResponse``. a page that must set a cookie (or a status, or a
	/// header) on GET builds its document and enriches the response here, so
	/// the cookie rides the same response as the page itself.
	///
	/// the parameter is spelled `WebUIWire.HTTPCookie` because this file
	/// imports Foundation, which would make the bare name ambiguous with
	/// `NSHTTPCookie`.
	public func renderedResponse(
		status: HTTPStatus = .ok,
		headers: [String: String] = [:],
		cookies: [WebUIWire.HTTPCookie] = []
	) -> HTTPResponse {
		HTTPResponse(
			status: status,
			headers: headers,
			cookies: cookies,
			body: .html(markup)
		)
	}
}
