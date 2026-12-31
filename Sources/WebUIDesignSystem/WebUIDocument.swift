import Foundation
import Logging
import Synchronization
import WebUI

// MARK: - diagnostics

/// the document's log line: one label for the render diagnostics this target
/// emits.
private let documentLog = Logger(label: "webui.document")

/// whether the once-per-process unharvested style-class warning has fired.
private let unharvestedStyleWarningIssued = Mutex<Bool>(false)

// MARK: - StyleSharding

/// how a document links the design-system sheet.
///
/// `.full` (the default) links the full content-addressed sheet — today's
/// bytes, unchanged. `.automatic` prunes the sheet to the classes the rendered
/// body declares (the `DesignSystemAssets.stylesheetURL(declaring:)` path —
/// the engine's vocabulary, the framework's flat runtime-state classes and the
/// keyed runtime-state families whose witness the body declared ride along, so
/// a class applied after the first render is styled by the shard), registers
/// the shard under its content address, and links that shard and nothing else
/// on the clean path: zero ceremony at the call site.
///
/// a fragment branch that carries design-system classes the first paint cannot
/// witness (a dialog pane, a drawer, a command palette, an accordion body) is
/// declared through `.styleSharding(_:declaring:)` — the declared classes join
/// the body's own before the prune.
public enum StyleSharding: Sendable, Hashable {
	/// link the full sheet (the default).
	case full
	/// link a content-addressed pruned shard for the rendered body's classes.
	case automatic
}

// MARK: - WebUIDocument
public struct WebUIDocument: View {
	public let title: String
	public let body: UnsafeMarkup
	/// the typed body a `@ViewBuilder` initializer carried (see `HTMLDocument`).
	private(set) public var bodyNode: ViewNode?
	/// the manifest a rendered body arrived with: the facts its own walk
	/// harvested, which no `bodyNode` walk here would see. nil for every other
	/// door, whose manifest is the empty one or the walk's own.
	private let renderedManifest: DocumentManifest?
	/// Raw `<head>` markup, verbatim — the escape hatch; prefer ``headContent``.
	private(set) public var head: String
	/// typed head content (metas, open-graph, JSON-LD, links, scripts) — carried
	/// to `HTMLDocument`, which renders it with the render nonce.
	private(set) public var headContent: HeadContent?
	private(set) public var bodyAttributes: String
	private(set) public var lang: String
	/// the document's locale (BCP-47), feeding `<html lang>`; wins over ``lang``
	/// when both are set (W4.5).
	private(set) public var locale: String?
	/// the page's string catalog (W4.5). nil keeps every component's English
	/// default; set it (with ``locale`` and ``direction``) and the render pass
	/// resolves `RenderContext.currentStrings` to this catalog.
	private(set) public var strings: WebUIStrings?
	/// the document's base direction (`ltr` / `rtl`); nil omits the attribute.
	private(set) public var dir: String?
	/// the typed base direction; wins over ``dir`` when both are set.
	private(set) public var direction: Directionality?
	public let includeRuntime: Bool
	public let runtimeConfig: RuntimeConfig?
	private(set) public var contentSecurityPolicy: String?
	/// the typed content-security policy: rendered by `HTMLDocument` with this
	/// render's nonce, and winning over the string ``contentSecurityPolicy``
	/// when both are set. set it with the `.contentSecurityPolicy(_:)` modifier.
	private(set) public var typedContentSecurityPolicy: ContentSecurityPolicy?
	/// Directives merged per name into the effective policy (the framework's nonce-aware
	/// default, or ``contentSecurityPolicy`` when set) — see `HTMLDocument`.
	private(set) public var contentSecurityPolicyExtras: String?
	/// Capabilities this page declares, each contributing its own policy directives —
	/// see ``HTMLDocument/contentSecurityPolicyCapabilities``.
	private(set) public var contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability>
	private(set) public var theme: WebUITheme
	private(set) public var clientMode: ClientBoot?
	/// the client feature bits this page declares explicitly — the union for a
	/// deferred or fragment-rendered control whose `data-*` marker is not in the
	/// body walk. forwarded to `HTMLDocument(clientFeatures:)`, where the bits
	/// join the harvest and select the client shard. set it with the
	/// `.clientFeatures(_:)` modifier.
	private(set) public var clientFeatures: ClientFeatures?
	private(set) public var rawStyles: [String]
	/// Host-defined ``StyleSheet``s, forwarded to the document — emitted after
	/// the framework sheet and the theme, so a host component wins the cascade
	/// by origin. a page without any is byte-identical to one that never heard
	/// of the type.
	private(set) public var styleSheets: [StyleSheet]
	/// when set, the design-system sheet is emitted as a cacheable
	/// `<link rel="stylesheet">` instead of being inlined (default
	/// `/__assets/css` — hosts serve the same bytes via
	/// `DesignSystemAssets.minifiedCss`). pass `nil` to inline like before.
	private(set) public var stylesheetURL: String?
	/// the typed page scope this page declares (see ``PageScope``). when set, it
	/// names the same sheet ``stylesheetURL`` does; the typed name wins, so a
	/// page cannot link a scope it did not declare. `nil` keeps the untyped
	/// door's behavior.
	private(set) public var pageScope: PageScope?
	/// A content-addressed theme catalog (see ``ThemeSheet``) to LINK after the base sheet.
	///
	/// When set, the inline theme is skipped: the sheet is immutable-cached, so a second
	/// navigation transfers zero theme bytes. Pair it with a ``ThemeSheet``'s `url`, and hand
	/// the same sheet to `WebUIServerConfig.themeSheet` so the route exists.
	private(set) public var themeStylesheetURL: String?
	/// dev-time class validation: when true, the rendered document is scanned
	/// against the shipped sheet and every undefined class is routed through
	/// `HTMLClassValidator.onUndefined`. catches typo'd class names that
	/// otherwise render silently unstyled. default false.
	private(set) public var checkClasses: Bool
	/// the theme scheme id a server-rendered page starts on (`data-scheme` on `<html>`).
	private(set) public var scheme: String?
	/// how the page links the design-system sheet: `.full` (the default) links
	/// the full sheet unchanged; `.automatic` links a content-addressed pruned
	/// shard for the classes the rendered body declares. set it with the
	/// `.styleSharding(_:declaring:)` modifier.
	private(set) public var styleSharding: StyleSharding
	/// the classes a page declares beyond its rendered body for the
	/// `.automatic` shard: the design-system classes a fragment branch can
	/// carry without appearing in the first paint (a dialog pane, a drawer, a
	/// command palette, an accordion body). unioned into the body's declared
	/// classes before the prune (see ``DesignSystemAssets/usedClasses(declaring:)``).
	/// set it with `.styleSharding(_:declaring:)`. internal: the modifier is the
	/// public door, and the stored declaration is an implementation detail of
	/// the render pass (no public symbol).
	private(set) var declaredShardClasses: Set<String>

	/// whether the harvested `@layer host` styles are emitted inline (the
	/// default). `false` suppresses the block without discarding the manifest's
	/// islands or features: a page whose linked stylesheet ships the app's
	/// style catalog sets it with `.inlineHarvestedStyles(false)`, or
	/// `.themeStylesheet(_:includesAppStyles: true)` for the theme-sheet case.
	private(set) var inlineHarvestedStyles: Bool = true

	/// whether the linked ``themeStylesheetURL`` sheet already ships the app's
	/// `@StyleScope` catalog, so the harvested inline `@layer host` block is
	/// omitted. default false: every `.themeStylesheet(url)` caller keeps the
	/// block byte-identically. set it with
	/// `.themeStylesheet(_:includesAppStyles:)`.
	private(set) var themeSheetIncludesAppStyles: Bool = false

	/// the designated storage initializer: one body, either pre-rendered markup
	/// or a typed node materialized at render time. every public door forwards
	/// here, so no door is implemented in terms of another deprecated one.
	init(
		title: String = "WebUI",
		body: UnsafeMarkup,
		bodyNode: ViewNode?,
		renderedManifest: DocumentManifest? = nil,
		head: String = "",
		headContent: HeadContent? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
		clientFeatures: ClientFeatures? = nil,
		lang: String = "en",
		locale: String? = nil,
		strings: WebUIStrings? = nil,
		dir: String? = nil,
		direction: Directionality? = nil,
		includeRuntime: Bool = true,
		runtimeConfig: RuntimeConfig? = nil,
		contentSecurityPolicy: String? = nil,
		typedContentSecurityPolicy: ContentSecurityPolicy? = nil,
		contentSecurityPolicyExtras: String? = nil,
		contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
		theme: WebUITheme = .standard,
		rawStyles: [String] = [],
		styleSheets: [StyleSheet] = [],
		pageScope: PageScope? = nil,
		stylesheetURL: String? = DesignSystemAssets.stylesheetURL,
		themeStylesheetURL: String? = nil,
		checkClasses: Bool = false,
		scheme: String? = nil
	) {
		self.title = title
		self.body = body
		self.bodyNode = bodyNode
		self.renderedManifest = renderedManifest
		self.head = head
		self.headContent = headContent
		self.bodyAttributes = bodyAttributes
		self.clientMode = clientMode
		self.clientFeatures = clientFeatures
		self.lang = lang
		self.locale = locale
		self.strings = strings
		self.dir = dir
		self.direction = direction
		self.includeRuntime = includeRuntime
		self.runtimeConfig = runtimeConfig
		self.contentSecurityPolicy = contentSecurityPolicy
		self.typedContentSecurityPolicy = typedContentSecurityPolicy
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
		self.scheme = scheme
		self.styleSharding = .full
		self.declaredShardClasses = []
	}

	/// the lean door: a title, an optional runtime config, whether to ship the
	/// client runtime, and a typed body. every other document field is a
	/// copy-returning modifier (see the modifier extension at the bottom of this
	/// file), so a caller chains `.theme(…)`, `.clientFeatures(…)`, … instead
	/// of naming 26 parameters here.
	///
	/// the body is built once, here, and the node it yields is the designated
	/// storage's `bodyNode` — the same value the legacy builder init forwards.
	public init(
		title: String = "WebUI",
		runtimeConfig: RuntimeConfig? = nil,
		includeRuntime: Bool = true,
		@ViewBuilder body: () -> some View
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body().viewNode,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig
		)
	}

	/// the lean door for a body that is already a node: a builder that answers
	/// a `ViewNode` — a `ViewSceneDocument` closure, a `ForEach` over data — hands
	/// it here instead of the 26-parameter forwarding init.
	///
	/// the node becomes the designated storage's `bodyNode`, exactly the value
	/// the `@ViewBuilder` door above stores. the two lean doors cannot meet at a
	/// call site: one takes a closure, the other a `ViewNode`.
	public init(
		title: String = "WebUI",
		runtimeConfig: RuntimeConfig? = nil,
		includeRuntime: Bool = true,
		body: ViewNode
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig
		)
	}


	/// a typed body: the closure builds one node, rendered when the document
	/// renders. kept as a forwarding overload for existing call sites — the
	/// lean 4-parameter init + the fluent modifiers is the spelling new code
	/// uses. no `@available(*, deprecated)` marker: the zero-legacy census
	/// pins `Sources/` at zero deprecated declarations (`ZeroLegacySurfaceTests`),
	/// and the migration guide names this door instead.
	public init(
		title: String = "WebUI",
		@ViewBuilder body: () -> some View,
		head: String = "",
		headContent: HeadContent? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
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
		checkClasses: Bool = false,
		scheme: String? = nil
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body().viewNode,
			head: head,
			headContent: headContent,
			bodyAttributes: bodyAttributes,
			clientMode: clientMode,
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
			checkClasses: checkClasses,
			scheme: scheme
		)
	}

	/// a rendered body: the bytes a render pass produced and the manifest the
	/// same walk harvested.
	///
	/// the typed counterpart of a pre-rendered `Raw` body. the body enters
	/// verbatim, and ``resolvedBody()`` answers the manifest it carries, so
	/// ``render(into:)`` folds exactly the facts a `@ViewBuilder` body document
	/// would have folded from its own walk: the compiled `@layer host` sheet,
	/// the island mounts (their grants in `runtimeConfig.capabilities` /
	/// `islandURLs`, the `ClientBoot` fold, and the `'wasm-unsafe-eval'` grant
	/// that follows), and the style tokens `checkClasses` treats as declared.
	public init(
		title: String = "WebUI",
		runtimeConfig: RuntimeConfig? = nil,
		includeRuntime: Bool = true,
		rendered: RenderedBody
	) {
		self.init(
			title: title,
			body: rendered.markup,
			bodyNode: nil,
			renderedManifest: rendered.manifest,
			includeRuntime: includeRuntime,
			runtimeConfig: runtimeConfig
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
	///
	/// kept as a forwarding overload for existing call sites — the lean
	/// 4-parameter init + the modifiers is the spelling new code uses. no
	/// `@available(*, deprecated)` marker (the zero-legacy census pins
	/// `Sources/` at zero deprecated declarations).
	public init(
		body: ViewNode,
		title: String = "WebUI",
		head: [HeadContent.Node] = [],
		contentSecurityPolicy: ContentSecurityPolicy? = nil,
		bodyAttributes: String = "",
		clientMode: ClientBoot? = nil,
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
		checkClasses: Bool = false,
		scheme: String? = nil
	) {
		self.init(
			title: title,
			body: .rendered(""),
			bodyNode: body,
			head: "",
			headContent: head.isEmpty ? nil : HeadContent(nodes: head),
			bodyAttributes: bodyAttributes,
			clientMode: clientMode,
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
			checkClasses: checkClasses,
			scheme: scheme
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

	/// the localization this document binds; nil when it sets none of the fields,
	/// so an ambient localized context is never silently overridden.
	private var localizedOverride: WebUILocalization? {
		guard strings != nil || locale != nil || direction != nil || dir != nil else { return nil }
		let ambient = RenderContext.current?.localized
		let resolvedDirection: Directionality = direction
			?? (dir?.lowercased() == "rtl" ? .rtl : (dir?.lowercased() == "ltr" ? .ltr : (ambient?.direction ?? .ltr)))
		return WebUILocalization(
			strings: strings ?? ambient?.strings ?? .english,
			locale: locale ?? lang,
			direction: resolvedDirection
		)
	}

	/// the body bytes this render emits and the document facts the same walk
	/// harvested.
	///
	/// a typed body renders once, into the buffer whose bytes become the page,
	/// with the manifest attached — so the harvest costs no second pass over
	/// finished markup. a rendered body carries the manifest its own render
	/// walk harvested, and answers it here. the plain markup door has no arena
	/// to walk and carries no manifest: it carries the caller's bytes and an
	/// empty manifest, and those bytes are the ones it always emitted.
	private func resolvedBody() -> (markup: UnsafeMarkup, manifest: DocumentManifest) {
		guard let bodyNode else {
			let manifest = renderedManifest ?? DocumentManifest()
			// the empty-manifest diagnostic: a pre-rendered body whose bytes
			// name `w-*` style classes but whose manifest records none lost its
			// harvest (the `Raw(.trusted(…))` seam). the non-empty-manifest
			// path never reads the body's text.
			if manifest.styles.isEmpty,
			   Self.hasUnharvestedStyleClasses(in: body.html, manifest: manifest) {
				Self.warnUnharvestedStyleClassesOnce()
			}
			return (body, manifest)
		}
		var harvest: DocumentManifest? = DocumentManifest()
		var bodyBuffer = HTMLBuffer()
		if let override = localizedOverride {
			// record the catalog in the router's per-session store, so a later
			// `RenderContext.resuming` fragment render resumes it; this never
			// installs a `RenderContext`.
			RenderContext.current?.adopt(override)
			RenderContext.$documentLocalized.withValue(override) {
				bodyNode.render(into: &bodyBuffer, harvesting: &harvest)
			}
		} else {
			bodyNode.render(into: &bodyBuffer, harvesting: &harvest)
		}
		return (.rendered(bodyBuffer.finish()), harvest ?? DocumentManifest())
	}

	/// whether `html` names a compiled `w-<8 base36>` style class token while
	/// `manifest` records no styles.
	///
	/// the signature of a pre-rendered body that lost its `DocumentManifest`
	/// through `Raw(.trusted(…))`: the bytes still carry a style class, but no
	/// `@layer host` rule can reach it because the harvest never travelled with
	/// the markup. the check is package-visible so tests can pin both arms.
	package static func hasUnharvestedStyleClasses(in html: String, manifest: DocumentManifest) -> Bool {
		guard manifest.styles.isEmpty else { return false }
		return html.firstMatch(of: /class="[^"]*w-[0-9a-z]{8}/) != nil
	}

	/// emit the unharvested style-class warning once per process.
	private static func warnUnharvestedStyleClassesOnce() {
		let alreadyIssued = unharvestedStyleWarningIssued.withLock { issued -> Bool in
			if issued { return true }
			issued = true
			return false
		}
		guard !alreadyIssued else { return }
		documentLog.warning(
			"WebUIDocument body carries w-* style classes with an empty DocumentManifest — the sheet rules were stripped; build the document through WebUIDocument(hosted:title:) or WebUIDocument(rendered:) so the harvested manifest travels with the bytes"
		)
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
	/// order, deduped) and its url joins ``RuntimeConfig/islandURLs``: the
	/// framework-vended island table's content-addressed path when the island is
	/// vended (`FrameworkIslands.urls`), else the descriptor's stable alias.
	/// a table the caller already published wins: a host's content-addressed
	/// path is the one the engine should fetch.
	private static func folding(_ islands: [IslandDescriptor], into config: RuntimeConfig) -> RuntimeConfig {
		var folded = config.addingCapabilities(islands.map(\.name))
		var urls = folded.islandURLs ?? [:]
		for island in islands where urls[island.name] == nil {
			// a vended framework island answers at its immutable content-addressed
			// path (`/__assets/webui-<name>.<sha8>.wasm`); an island the framework
			// does not vend keeps the descriptor's stable alias.
			urls[island.name] = FrameworkIslands.urls[island.name] ?? island.entryURL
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
		// the sheet this render links: `.full` keeps the document's url
		// unchanged; `.automatic` prunes and registers the shard for the
		// classes the rendered body declares (a steady page pays one prune for
		// the process — the declared-sheet memo answers every later render). an
		// explicit `.stylesheetURL(nil)` still inlines.
		let linkedStylesheetURL: String?
		switch styleSharding {
		case .full:
			linkedStylesheetURL = stylesheetURL
		case .automatic:
			// the body's declared classes plus the classes the page declared for
			// its fragment branches: a branch that only renders after an event
			// cannot witness its classes at the first paint, so the door names
			// them. `stylesheetURL(declaring:)` unions the engine vocabulary and
			// the runtime-state table on top.
			linkedStylesheetURL = stylesheetURL == nil
				? nil
				: DesignSystemAssets.stylesheetURL(
					declaring: HTMLClassValidator.classes(in: body.html).union(declaredShardClasses)
				)
		}
		// the theme block lands after the base sheet, so its `:root`
		// overrides win the cascade. `.standard` contributes nothing and the
		// document stays byte-identical to the unthemed one.
		// a LINKED theme sheet wins over an inline one: it is content-addressed, so the
		// browser caches it and a second navigation transfers zero theme bytes. inlining is
		// what made the theme ride every page (the plan's B7).
		let linksThemeSheet = themeStylesheetURL != nil
		// whether the harvested `@layer host` styles ride the page inline:
		// the default emits them; `.inlineHarvestedStyles(false)` turns the
		// block off outright, and `.themeStylesheet(_:includesAppStyles: true)`
		// turns it off for the linked-sheet case because that sheet already
		// ships the app's `@StyleScope` catalog. the manifest keeps its islands,
		// features and framework-markup facts either way — `withoutStyles()`
		// clears only the styles — so the island grant and the client feature
		// shard below still fold.
		let emitsHarvestedStyles =
			inlineHarvestedStyles && !(linksThemeSheet && themeSheetIncludesAppStyles)
		let emittedManifest = emitsHarvestedStyles ? manifest : manifest.withoutStyles()
		// the styles the body harvested, compiled once by the walk into one
		// `@layer host` block. the sheet is self-contained — its order statement
		// fixes `host` last wherever the bytes land — so it rides right after the
		// framework sheet. a page that declared no styles ships none of this and
		// stays byte-identical.
		//
		// the harvest and the theme are streamed as bytes into one block and
		// decoded once: `compiledStyles.css` would materialise the harvest's text
		// and `theme.stylesheet()` the theme's, and the document assembly joins
		// sibling parts with a blank line anyway. a part that wrote no bytes
		// contributes no separator, so an empty harvest or a `.standard` theme
		// still renders the page byte-identically.
		var inlineSheets: [UInt8] = []
		var inlineParts = 0
		let compiledStart = inlineSheets.count
		emittedManifest.writeCompiledStyles(into: &inlineSheets)
		if inlineSheets.count > compiledStart { inlineParts += 1 }
		if !linksThemeSheet {
			let themeStart = inlineSheets.count
			theme.writeStylesheet(into: &inlineSheets)
			if inlineSheets.count > themeStart {
				if themeStart > 0 { inlineSheets.insert(contentsOf: [0x0A, 0x0A], at: themeStart) }
				inlineParts += 1
			}
		}
		var rawStyles: [String]
		if linkedStylesheetURL != nil {
			// linked sheet mode: only theme + page-scoped styles stay inline.
			rawStyles = []
		} else {
			rawStyles = [Self.minifiedDesignStyles]
		}
		if inlineParts > 0 { rawStyles.append(String(decoding: inlineSheets, as: UTF8.self)) }
		rawStyles.append(contentsOf: self.rawStyles)
		// the island wiring: a mounted capability island declares its own
		// grant, and declaring it is the whole grant. the walk recorded every
		// mount, so this reads descriptors instead of scanning the finished
		// markup for a `data-webui-island` attribute. a body that mounts nothing
		// stays byte-identical: no islands, no config touched. `emittedManifest`
		// carries the same islands/features as `manifest` — omitting the
		// harvested styles never drops them.
		let islands = emittedManifest.islands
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

		// the catalog a localized pass installed for the document itself: a
		// document that declares no locale of its own (a pre-rendered body
		// materialized inside `RenderContext.$documentLocalized`, a stateful
		// scene whose lease carries the catalog) still emits `<html lang dir>`
		// from it — one locale call, never a second one on the document.
		let ambientLocalized: WebUILocalization? =
			(locale == nil && dir == nil && direction == nil) ? RenderContext.documentLocalized : nil
		let documentLocale = locale ?? ambientLocalized?.locale
		let documentDirection = direction ?? (dir == nil ? ambientLocalized?.direction : nil)
		let documentDir = dir ?? (direction == nil ? ambientLocalized?.direction.rawValue : nil)
		let doc = HTMLDocument(
			title: title,
			body: body,
			bodyNode: nil,
			// a pre-rendered body has no walk in HTMLDocument: forward the
			// manifest this document harvested so the client features (.islands
			// and the manifest's declared features), the wasm csp grant and the
			// framework-markup diagnostics resolve exactly as a typed body's.
			// the emitted manifest: harvested styles cleared when this page
			// opted out, islands/features/usesIcons/usesDesignSystem intact.
			bodyManifest: emittedManifest,
			styles: CSSStylesheet([]),
			rawStyles: rawStyles,
			styleSheets: styleSheets,
			head: head,
			headContent: headContent,
			bodyAttributes: bodyAttributes,
			clientMode: effectiveClientMode,
			lang: documentLocale ?? lang,
			dir: documentDir,
			direction: documentDirection,
			includeRuntime: includeRuntime,
			runtimeConfig: effectiveRuntimeConfig,
			contentSecurityPolicy: contentSecurityPolicy,
			typedContentSecurityPolicy: typedContentSecurityPolicy,
			contentSecurityPolicyExtras: contentSecurityPolicyExtras,
			contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
			preMinifiedStyles: true,
			stylesheetURL: linkedStylesheetURL,
			themeStylesheetURL: themeStylesheetURL,
			// inline mode carries the sheet in rawStyles (see the rawStyles
			// block above) — the missing-sheet diagnostics must stay quiet
			inlinedComponentStyles: linkedStylesheetURL == nil,
			clientFeatures: clientFeatures,
			scheme: scheme,
			themeMode: Self.documentThemeMode(theme.defaultMode, scheme: scheme)
		)
		let html = doc.markup.html
		if checkClasses {
			// the page's own `@layer host` rules declare the `w-…` tokens its
			// elements name, so those tokens are DECLARED by this document — the
			// shipped sheet never carries them. without this the validator
			// reports every folded modifier as an undefined design-system class
			// (`[WebUIShowcase] undefined design-system class on showcase: w-…`).
			let ownTokens = Set(emittedManifest.styles.map { $0.token.cssClass })
			let extra = ownTokens.union(Self.sheetClasses(styleSheets))
			HTMLClassValidator.report(html: html, extra: extra)
		}
		buffer.append(html)
	}

	/// `.light` → `.light`, `.dark` → `.dark`; `.automatic` emits nothing unless the
	/// server pinned a catalog scheme, where the attribute-scoped sheet needs
	/// `data-theme="system"` to match before script runs.
	private static func documentThemeMode(_ mode: ThemeMode, scheme: String?) -> DocumentThemeMode? {
		switch mode {
		case .light: return .light
		case .dark: return .dark
		case .automatic: return scheme == nil ? nil : .system
		}
	}

	/// the classes an attached ``StyleSheet`` declares, read with the validator's
	/// own `.token` rule so an attached sheet's classes are never reported undefined.
	private static func sheetClasses(_ styleSheets: [StyleSheet]) -> Set<String> {
		let candidate = /\.([A-Za-z_][A-Za-z0-9_-]*)/
		var classes = Set<String>()
		for sheet in styleSheets {
			let css = sheet.css
			let bytes = Array(css.utf8)
			for match in css.matches(of: candidate) {
				guard let lower = String.UTF8View.Index(match.range.lowerBound, within: css) else { continue }
				let pos = css.utf8.distance(from: css.utf8.startIndex, to: lower)
				if pos > 0 {
					let prev = bytes[pos - 1]
					if prev == 46 || (prev >= 48 && prev <= 57) { continue }
				}
				classes.insert(String(match.output.1))
			}
		}
		return classes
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

// MARK: - the modifier chain

/// the copy-returning modifier surface: each modifier answers a new document
/// with one field replaced — the value a caller chains is never mutated, and a
/// second call for the same field replaces the first (the rule every modifier
/// here follows, list fields included: `.rawStyles([a]).rawStyles([b])` keeps
/// only `b`, and `.stylesheets([x]).stylesheets([y])` ships only `y`). the
/// exceptions are the doors that name one logical field: `.locale` sets locale,
/// strings and the base direction together (mirroring the direction into
/// `dir`), `.pageScope` recomputes the stylesheet url the typed scope names,
/// and `.stylesheetURL` clears a typed page scope so the untyped url wins.
extension WebUIDocument {

	/// the document's theme (the inline theme sheet — or, with
	/// `.themeStylesheet(_:)`, the linked one). `.standard` contributes
	/// nothing and renders byte-identical to an unthemed page.
	public func theme(_ theme: WebUITheme) -> WebUIDocument {
		var copy = self
		copy.theme = theme
		return copy
	}

	/// the document's locale, string catalog and base direction in one call:
	/// `locale` feeds `<html lang>` and wins over `.lang(_:)`, `strings` binds
	/// the render catalog, and a non-nil `direction` is the `<html dir>`
	/// attribute (mirrored into `dir`, so the raw field agrees with the typed
	/// one). a nil `direction` leaves the document's direction as it is, so
	/// `.dir("rtl").locale("fr")` keeps `rtl`.
	public func locale(
		_ locale: String,
		strings: WebUIStrings? = nil,
		direction: Directionality? = nil
	) -> WebUIDocument {
		var copy = self
		copy.locale = locale
		copy.strings = strings
		if let direction {
			copy.direction = direction
			copy.dir = direction.rawValue
		}
		return copy
	}

	/// the client feature bits this page declares explicitly, unioned with the
	/// features the body walk and the manifest record — the door for deferred
	/// or fragment content whose `data-*` marker is not in the walk.
	public func clientFeatures(_ features: ClientFeatures) -> WebUIDocument {
		var copy = self
		copy.clientFeatures = features
		return copy
	}

	/// the host ``StyleSheet``s the document emits after the framework sheet
	/// and the theme. replaces, never appends: the last `.stylesheets(…)` call
	/// is the list the page ships.
	public func stylesheets(_ sheets: [StyleSheet]) -> WebUIDocument {
		var copy = self
		copy.styleSheets = sheets
		return copy
	}

	/// the typed page scope this page declares. the typed name wins: the
	/// document's stylesheet url becomes the shard url the scope names
	/// (`DesignSystemAssets.stylesheetURL(for:)`).
	public func pageScope(_ scope: PageScope) -> WebUIDocument {
		var copy = self
		copy.pageScope = scope
		copy.stylesheetURL = DesignSystemAssets.stylesheetURL(for: scope)
		return copy
	}

	/// the typed head content (metas, open-graph, JSON-LD, links, scripts),
	/// rendered with the document's render nonce.
	public func head(_ content: HeadContent) -> WebUIDocument {
		var copy = self
		copy.headContent = content
		return copy
	}

	/// raw `<head>` markup, verbatim — the escape hatch; prefer `head(_:)`
	/// with a ``HeadContent`` value, which escapes and sanitizes.
	public func head(raw markup: String) -> WebUIDocument {
		var copy = self
		copy.head = markup
		return copy
	}

	/// the typed content-security policy: rendered with the render nonce, and
	/// winning over the string door when both are set.
	public func contentSecurityPolicy(_ policy: ContentSecurityPolicy) -> WebUIDocument {
		var copy = self
		copy.typedContentSecurityPolicy = policy
		return copy
	}

	/// a raw content-security policy string (the legacy door). directives are
	/// merged per name with ``contentSecurityPolicyExtras``; the typed
	/// `contentSecurityPolicy(_: ContentSecurityPolicy)` door wins when both
	/// are set. labeled `raw:` so a string literal cannot silently pick this
	/// door over the typed one.
	public func contentSecurityPolicy(raw: String) -> WebUIDocument {
		var copy = self
		copy.contentSecurityPolicy = raw
		return copy
	}

	/// the `<body>` attributes, verbatim.
	public func bodyAttributes(_ attributes: String) -> WebUIDocument {
		var copy = self
		copy.bodyAttributes = attributes
		return copy
	}

	/// dev-time class validation: when true the rendered document is scanned
	/// against the shipped sheet and every undefined class is routed through
	/// `HTMLClassValidator.onUndefined`.
	public func checkClasses(_ enabled: Bool = true) -> WebUIDocument {
		var copy = self
		copy.checkClasses = enabled
		return copy
	}

	/// the theme scheme id the page starts on (`data-scheme` on `<html>`).
	public func scheme(_ scheme: String) -> WebUIDocument {
		var copy = self
		copy.scheme = scheme
		return copy
	}

	/// a content-addressed theme catalog url to LINK after the base sheet; the
	/// inline theme is skipped when set.
	///
	/// pass `includesAppStyles: true` when the external sheet already ships the
	/// app's `@StyleScope` catalog: the harvested inline `@layer host` styles
	/// are then omitted, WITHOUT discarding `manifest.islands` or
	/// `manifest.features` (the island grant and the client feature shard still
	/// fold into the page). the default `false` keeps the harvested block, so
	/// every existing `.themeStylesheet(url)` call renders byte-identically.
	public func themeStylesheet(_ url: String?, includesAppStyles: Bool = false) -> WebUIDocument {
		var copy = self
		copy.themeStylesheetURL = url
		copy.themeSheetIncludesAppStyles = includesAppStyles
		return copy
	}

	/// whether the harvested inline `@layer host` styles are emitted (the
	/// default). `false` suppresses the block regardless of whether a theme
	/// sheet url is set — for a page whose own external stylesheet already
	/// ships the app's style catalog — while the manifest's islands, features
	/// and framework-markup facts still fold into the page.
	public func inlineHarvestedStyles(_ enabled: Bool) -> WebUIDocument {
		var copy = self
		copy.inlineHarvestedStyles = enabled
		return copy
	}

	/// caller raw css payloads, emitted verbatim after the framework sheet.
	/// replaces, never appends.
	public func rawStyles(_ styles: [String]) -> WebUIDocument {
		var copy = self
		copy.rawStyles = styles
		return copy
	}

	/// the document's `lang` attribute (the catalog locale still wins when
	/// ``locale`` is set).
	public func lang(_ lang: String) -> WebUIDocument {
		var copy = self
		copy.lang = lang
		return copy
	}

	/// the raw `<html dir>` attribute (`ltr` / `rtl`); the typed direction set
	/// by `.locale(… direction:)` wins when both are set.
	public func dir(_ dir: String?) -> WebUIDocument {
		var copy = self
		copy.dir = dir
		return copy
	}

	/// the design-system sheet url (the default is the content-addressed build
	/// sheet). pass `nil` to inline the sheet instead of linking it. clears a
	/// typed page scope, so the untyped url is the one that wins.
	public func stylesheetURL(_ url: String?) -> WebUIDocument {
		var copy = self
		copy.pageScope = nil
		copy.stylesheetURL = url
		return copy
	}

	/// how the page links the design-system sheet. `.full` (the default) links
	/// the full content-addressed sheet, unchanged; `.automatic` prunes the
	/// sheet to the classes the rendered body declares, registers the shard
	/// under its content address (so `/__assets/css.<tag>` serves it), and
	/// links that shard and nothing else on the clean path. an explicit
	/// `.stylesheetURL(nil)` still inlines.
	///
	/// `declaring:` names design-system classes the page can put on screen
	/// without them appearing in the first paint — a fragment branch such as a
	/// dialog pane (`modal`, `modal__header`, `modal__body`), a drawer, a
	/// command palette or an accordion body. the classes join the body's own
	/// declared classes before the prune (the engine vocabulary and the
	/// framework's runtime-state table union on top), so the linked shard styles
	/// the branch and the server-side shard guard ships no full-sheet fallback.
	/// the default (`[]`) leaves the declaration equal to the body's classes;
	/// existing `.styleSharding(.automatic)` call sites compile unchanged.
	///
	/// prefer the typed `declaring:` overload with the generated ``SheetClass``
	/// vocabulary — a misspelt class name is then a compile error instead of a
	/// silent full-sheet fallback. the `Set<String>` form stays for class names
	/// derived at runtime.
	///
	/// ```swift
	/// document.styleSharding(.automatic, declaring: [SheetClass.modal, SheetClass.modalHeader, SheetClass.modalBody])
	/// ```
	public func styleSharding(_ sharding: StyleSharding, declaring classes: Set<String> = []) -> WebUIDocument {
		var copy = self
		copy.styleSharding = sharding
		copy.declaredShardClasses = classes
		return copy
	}

	/// the typed `declaring:` door: names the fragment-branch classes with the
	/// generated ``SheetClass`` vocabulary (`[SheetClass.modal, SheetClass.modalHeader]`,
	/// `Set<SheetClass>`, …) instead of raw strings. a class the sheet does not
	/// declare cannot be spelled, so a typo is a compile error rather than a
	/// silently pruned rule and a full-sheet fallback. resolves to the same
	/// class set (and the same pruned bytes) as the string form.
	public func styleSharding<C: Sequence>(_ sharding: StyleSharding, declaring classes: C) -> WebUIDocument where C.Element: SheetClassToken {
		styleSharding(sharding, declaring: Set(classes.map(\.cssClass)))
	}

	/// the client boot declaration: the runtime config the engine boots with.
	public func clientMode(_ mode: ClientBoot) -> WebUIDocument {
		var copy = self
		copy.clientMode = mode
		return copy
	}

	/// raw directives merged per name into the effective policy (the
	/// framework's nonce-aware default, or the string policy when set).
	public func contentSecurityPolicyExtras(_ extras: String?) -> WebUIDocument {
		var copy = self
		copy.contentSecurityPolicyExtras = extras
		return copy
	}

	/// capabilities this page declares, each contributing its own policy
	/// directives to the default policy.
	public func contentSecurityPolicyCapabilities(_ capabilities: Set<ClientBoot.CSPCapability>) -> WebUIDocument {
		var copy = self
		copy.contentSecurityPolicyCapabilities = capabilities
		return copy
	}
}

/// the typed class tokens for the rules extracted out of the shared sheet, so a
/// showcase token keeps the generated `SheetClass` spelling it had in the shared sheet.
extension SheetClass {
	/// the `.demo-box` class.
	@inlinable public static var demoBox: SheetClass { SheetClass("demo-box") }
	/// the `.demo-box--full` class.
	@inlinable public static var demoBoxFull: SheetClass { SheetClass("demo-box--full") }
	/// the `.demo-box--wide` class.
	@inlinable public static var demoBoxWide: SheetClass { SheetClass("demo-box--wide") }
	/// the `.demo-box--narrow` class.
	@inlinable public static var demoBoxNarrow: SheetClass { SheetClass("demo-box--narrow") }
	/// the `.demo-box--large` class.
	@inlinable public static var demoBoxLarge: SheetClass { SheetClass("demo-box--large") }
	/// the `.demo-box--accent` class.
	@inlinable public static var demoBoxAccent: SheetClass { SheetClass("demo-box--accent") }
	/// the `.showcase-header` class.
	@inlinable public static var showcaseHeader: SheetClass { SheetClass("showcase-header") }
	/// the `.showcase-title` class.
	@inlinable public static var showcaseTitle: SheetClass { SheetClass("showcase-title") }
	/// the `.showcase-badge` class.
	@inlinable public static var showcaseBadge: SheetClass { SheetClass("showcase-badge") }
	/// the `.showcase-status` class.
	@inlinable public static var showcaseStatus: SheetClass { SheetClass("showcase-status") }
	/// the `.showcase-sidebar` class.
	@inlinable public static var showcaseSidebar: SheetClass { SheetClass("showcase-sidebar") }
	/// the `.showcase-sidebar-link` class.
	@inlinable public static var showcaseSidebarLink: SheetClass { SheetClass("showcase-sidebar-link") }
	/// the `.showcase-content` class.
	@inlinable public static var showcaseContent: SheetClass { SheetClass("showcase-content") }
	/// the `.showcase-section` class.
	@inlinable public static var showcaseSection: SheetClass { SheetClass("showcase-section") }
	/// the `.demo-card-title` class.
	@inlinable public static var demoCardTitle: SheetClass { SheetClass("demo-card-title") }
	/// the `.demo-label` class.
	@inlinable public static var demoLabel: SheetClass { SheetClass("demo-label") }
	/// the `.demo-image` class.
	@inlinable public static var demoImage: SheetClass { SheetClass("demo-image") }
	/// the `.demo-image--sanitized` class.
	@inlinable public static var demoImageSanitized: SheetClass { SheetClass("demo-image--sanitized") }
	/// the `.demo-list` class.
	@inlinable public static var demoList: SheetClass { SheetClass("demo-list") }
	/// the `.demo-nav` class.
	@inlinable public static var demoNav: SheetClass { SheetClass("demo-nav") }
	/// the `.demo-semantic` class.
	@inlinable public static var demoSemantic: SheetClass { SheetClass("demo-semantic") }
	/// the `.demo-table` class.
	@inlinable public static var demoTable: SheetClass { SheetClass("demo-table") }
	/// the `.demo-overlay` class.
	@inlinable public static var demoOverlay: SheetClass { SheetClass("demo-overlay") }
	/// the `.demo-highlight` class.
	@inlinable public static var demoHighlight: SheetClass { SheetClass("demo-highlight") }
	/// the `.text-escaped` class.
	@inlinable public static var textEscaped: SheetClass { SheetClass("text-escaped") }
	/// the `.highlight-box` class.
	@inlinable public static var highlightBox: SheetClass { SheetClass("highlight-box") }
	/// the `.counter-display` class.
	@inlinable public static var counterDisplay: SheetClass { SheetClass("counter-display") }
	/// the `.counter-number` class.
	@inlinable public static var counterNumber: SheetClass { SheetClass("counter-number") }
	/// the `.preview-box` class.
	@inlinable public static var previewBox: SheetClass { SheetClass("preview-box") }
	/// the `.tab-content-box` class.
	@inlinable public static var tabContentBox: SheetClass { SheetClass("tab-content-box") }
	/// the `.swatch-primary` class.
	@inlinable public static var swatchPrimary: SheetClass { SheetClass("swatch-primary") }
	/// the `.swatch-success` class.
	@inlinable public static var swatchSuccess: SheetClass { SheetClass("swatch-success") }
	/// the `.swatch-warning` class.
	@inlinable public static var swatchWarning: SheetClass { SheetClass("swatch-warning") }
	/// the `.swatch-danger` class.
	@inlinable public static var swatchDanger: SheetClass { SheetClass("swatch-danger") }
	/// the `.swatch-info` class.
	@inlinable public static var swatchInfo: SheetClass { SheetClass("swatch-info") }
	/// the `.swatch-neutral` class.
	@inlinable public static var swatchNeutral: SheetClass { SheetClass("swatch-neutral") }
	/// the `.swatch-primary-50` class.
	@inlinable public static var swatchPrimary50: SheetClass { SheetClass("swatch-primary-50") }
	/// the `.swatch-primary-100` class.
	@inlinable public static var swatchPrimary100: SheetClass { SheetClass("swatch-primary-100") }
	/// the `.swatch-primary-200` class.
	@inlinable public static var swatchPrimary200: SheetClass { SheetClass("swatch-primary-200") }
	/// the `.swatch-primary-300` class.
	@inlinable public static var swatchPrimary300: SheetClass { SheetClass("swatch-primary-300") }
	/// the `.swatch-primary-400` class.
	@inlinable public static var swatchPrimary400: SheetClass { SheetClass("swatch-primary-400") }
	/// the `.swatch-primary-600` class.
	@inlinable public static var swatchPrimary600: SheetClass { SheetClass("swatch-primary-600") }
	/// the `.swatch-primary-700` class.
	@inlinable public static var swatchPrimary700: SheetClass { SheetClass("swatch-primary-700") }
	/// the `.swatch-primary-800` class.
	@inlinable public static var swatchPrimary800: SheetClass { SheetClass("swatch-primary-800") }
	/// the `.swatch-primary-900` class.
	@inlinable public static var swatchPrimary900: SheetClass { SheetClass("swatch-primary-900") }
	/// the `.swatch-primary-950` class.
	@inlinable public static var swatchPrimary950: SheetClass { SheetClass("swatch-primary-950") }
	/// the `.spacing-sample` class.
	@inlinable public static var spacingSample: SheetClass { SheetClass("spacing-sample") }
	/// the `.radius-sample` class.
	@inlinable public static var radiusSample: SheetClass { SheetClass("radius-sample") }
	/// the `.shadow-sample` class.
	@inlinable public static var shadowSample: SheetClass { SheetClass("shadow-sample") }
	/// the `.showcase-shell` class.
	@inlinable public static var showcaseShell: SheetClass { SheetClass("showcase-shell") }
}
