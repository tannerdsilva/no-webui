import Foundation
import Logging
import RAW

// MARK: - HTMLDocumentDiagnostic

/// a stylesheet-wiring misconfiguration ``HTMLDocument/render()`` reports
/// through the document logger.
///
/// the failures these catch are silent by construction: markup renders, the
/// page "works", and only individual glyphs detonate — an `<svg viewBox>` with
/// no sheet resolves to its container (measured: 240-718 px on the arc-agent
/// consumer). the check runs unconditionally, not only in debug builds; a host
/// that inlined the component sheet itself opts out with
/// ``HTMLDocument/inlinedComponentStyles``.
public enum HTMLDocumentDiagnostic: String, Sendable, CaseIterable {
    /// `head:` supplies a `<link rel="stylesheet">` while `stylesheetURL:` is
    /// nil: whatever the host brought is the only sheet on the page, and
    /// framework component markup gets no css.
    case headStylesheetWithoutBaseStylesheet
    /// the body emits framework component markup (`class="icon"`) while
    /// `stylesheetURL:` is nil: icons fall back to their `IconSize.em`
    /// dimensions and components render unstyled.
    case frameworkMarkupWithoutStylesheet

    /// the warning text `render()` logs for this diagnostic. hosts may restate
    /// it through their own logging pipeline.
    public var message: String {
        switch self {
        case .headStylesheetWithoutBaseStylesheet:
            return "head: carries a stylesheet link but stylesheetURL: is nil — no framework component sheet will be linked, so framework markup (icons, the engine status chip) renders unstyled. pass the design system sheet as stylesheetURL:, or a sheet that must win collisions as themeStylesheetURL:"
        case .frameworkMarkupWithoutStylesheet:
            return "the body renders framework component markup (class=\"icon\") but stylesheetURL: is nil — icons fall back to their em dimensions and components render unstyled. pass DesignSystemAssets.stylesheetURL as stylesheetURL:, or set inlinedComponentStyles: true when the sheet rides rawStyles"
        }
    }
}

// MARK: - DocumentThemeMode

/// the server-rendered default theme mode emitted on `<html data-theme="…">`.
public enum DocumentThemeMode: String, Sendable, Equatable, Hashable {
	case light
	case dark
	case system
}

// MARK: - HTMLDocument
public struct HTMLDocument: Sendable, BufferRendering {
    public let title: String
    public let body: UnsafeMarkup
    /// the typed body a `@ViewBuilder` initializer carried. materialized at
    /// render time (the render context is active then, so a component's ids and
    /// handlers mint correctly), and `body` stays the empty markup in that case.
    private(set) public var bodyNode: ViewNode?
    /// the manifest a pre-rendered body arrived with (the walk facts a caller
    /// already harvested — `WebUIDocument` forwards its own). a nil `bodyNode`
    /// has no render walk, so this answers the client-feature resolution, the
    /// csp capability grant and the framework-markup diagnostics the walk
    /// would have recorded (`.islands` for a mount, the manifest's client
    /// features, the wasm grant). the harvested styles stay with the caller:
    /// the pre-rendered body already emitted them from the same manifest, so
    /// `styleBlockBytes` keeps reading the walk's manifest only.
    package let bodyManifest: DocumentManifest?
    public let styles: CSSStylesheet
    public let rawStyles: [String]
    /// Host-defined ``StyleSheet``s, emitted after every other css so their
    /// ``StyleSheet/css`` — the order statement plus its `@layer` block — lands
    /// after the framework's layers. each sheet is self-contained, so the bytes
    /// are placement-independent by construction.
    public let styleSheets: [StyleSheet]
    public let scripts: String
    /// Raw `<head>` markup, verbatim — the escape hatch.
    ///
    /// prefer ``headContent``: it escapes what it can and makes what it cannot an
    /// explicit `UnsafeMarkup`. this stays for 1.x call sites and for the rare
    /// host that genuinely needs a tag the builder does not model.
    public let head: String
    /// Typed head content: metas, open-graph, JSON-LD, links and scripts.
    ///
    /// rendered after ``head`` and before the client-mode boot markup, and it
    /// carries the render nonce into every script it emits.
    public let headContent: HeadContent?
    public let bodyAttributes: String
    /// Attributes for the `<html>` element, verbatim — the mirror of ``bodyAttributes``.
    ///
    /// Exists for the pre-attribute case: a theme is scoped to `:root`, so a *server-rendered*
    /// default scheme has to land on `<html>` before the engine can override it from storage.
    /// Without it the only choices were to inline a script or to put the attribute somewhere the
    /// theme selectors do not look.
    public let htmlAttributes: String
    /// the client-mode boot: when set, the document emits the `webui-wasm`
    /// contract + external chamber/boot scripts and substitutes the client csp
    /// (`'wasm-unsafe-eval'`) for the default nonce policy; the inline server
    /// runtime is suppressed (the wasm chamber replaces it).
    public let clientMode: ClientBoot?
    public let devMode: Bool
    public let lang: String
    /// the document's base direction (`ltr` / `rtl`). nil omits the
    /// attribute entirely, so the default document stays byte-identical.
    public let dir: String?
    /// the typed base direction. wins over ``dir`` when both are set.
    public let direction: Directionality?
    public let includeRuntime: Bool
    /// Emit a pre-paint theme prelude: a one-line inline script that applies the stored
    /// scheme and mode to `<html>` before the first paint.
    ///
    /// Without it a client with a stored choice sees the *default* palette flash, because
    /// the engine applies the stored theme when it boots — after the first paint. Inline is
    /// the only option: `defer`/`async` scripts run too late by definition, so the prelude
    /// carries the render nonce to satisfy the csp invariant (#1).
    ///
    /// Only emitted when a client runtime is present: the engine owns the same storage keys,
    /// and without it nothing would honour what the prelude sets.
    public let themePrelude: Bool
    /// A content-addressed theme catalog to LINK, after the base sheet.
    ///
    /// The theme is not inlined when this is set: the sheet is cacheable, so a second
    /// navigation transfers zero theme bytes.
    public let themeStylesheetURL: String?
    public let runtimeConfig: RuntimeConfig?
    /// The policy for this document.
    ///
    /// When set it is used verbatim — after `contentSecurityPolicyExtras`, if any, merges
    /// into it. A policy that names no `'nonce-…'` source also disables the pre-paint theme
    /// prelude (`render()` logs a warning when that happens). A host that only needs
    /// additional directives should leave this nil and pass ``contentSecurityPolicyExtras``
    /// instead, which extends the framework's nonce-aware default.
    public let contentSecurityPolicy: String?
    /// The typed policy for this document — the twin of ``contentSecurityPolicy``,
    /// and the slot that wins when both are set.
    ///
    /// When non-nil it *is* the policy: ``ContentSecurityPolicy/render(nonce:)``
    /// becomes the `http-equiv` meta's `content`, with this document's render
    /// nonce threaded into `script-src` (the policy that names a nonce and the
    /// markup that carries it must agree). Nothing is merged into it —
    /// ``contentSecurityPolicyExtras`` and ``contentSecurityPolicyCapabilities``
    /// apply to the string door only, because a policy a host assembled from
    /// typed directives is already exactly what it meant.
    ///
    /// A policy that names no directive emits no meta at all — the same answer
    /// an empty ``contentSecurityPolicy`` string gives, rather than a
    /// `script-src 'nonce-…'`-only policy nobody declared.
    public let typedContentSecurityPolicy: ContentSecurityPolicy?
    /// Directives merged per name into the effective policy — ``contentSecurityPolicy``
    /// when set, otherwise the framework's nonce-aware default.
    ///
    /// The seam for the common case: a host needs `img-src … https:`, a `font-src`, or a
    /// `form-action` on top of the default. Restating the whole policy to get one of those
    /// is what drops the render nonce — and with it the pre-paint theme prelude, which the
    /// browser then refuses as an unauthorised inline script.
    public let contentSecurityPolicyExtras: String?
    /// Capabilities this page declares, each contributing its own directives to the
    /// policy (``ClientBoot/CSPCapability``).
    ///
    /// This is the typed door for the common policy extensions: local media needs
    /// `media-src 'self' blob: data:`, a blob worker needs `worker-src 'self' blob:`, and a
    /// page that embeds user content in a frame needs `frame-src <origin>`. Naming the
    /// capability instead of the directive keeps the default policy intact — nothing here
    /// can drop `default-src 'self'` or widen a directive to `*`.
    ///
    /// A declared origin is parsed and re-serialized
    /// (``ClientBoot/CSPCapability/normalizedOrigin(_:)``); an unparsable one is dropped
    /// and the page keeps the default. Host-authored ``contentSecurityPolicyExtras`` merge
    /// *over* these, so a host can still narrow or extend what a capability implies.
    public let contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability>
    /// the tab icon: a data-uri (2×-supersampled 32 px png of the accent
    /// rounded tile with the window glyph) so every host gets a branded tab
    /// without a `/favicon.ico` route — no http request, no 404, and the
    /// framework csp already permits `img-src data:`. pass an empty string to
    /// suppress it, or a full `<link ...>` element to override.
    public let icon: String
    /// the render nonce — bytes from rawdog's os entropy, base64-url encoded —
    /// or `nil` when the entropy source failed.
    ///
    /// optional because a page that cannot mint a nonce must still render: the
    /// nonce mints through a `throws` door (``mintNonce()``) rather than
    /// trapping the process, and a nil nonce suppresses every `nonce="…"`
    /// attribute and the pre-paint prelude instead of shipping a script no
    /// policy authorises.
    public let nonce: String?
    /// when `true`, the combined `styles` + `rawStyles` string is embedded
    /// verbatim instead of passed through `minifyCSS`. used by documents that
    /// pre-minify their (deterministic) stylesheet once at startup — hoisting
    /// the 300 kb design-system sheet out of every render removes the
    /// dominant per-request cost (measured ~10 ms in release).
    public let preMinifiedStyles: Bool
    /// when set, emitted as a cacheable `<link rel="stylesheet">` before the
    /// inline `<style>` (which keeps custom/page-scoped styles only).
    public let stylesheetURL: String?
    /// when true, the caller has inlined the framework component sheet itself
    /// (through `rawStyles`) — the ``HTMLDocumentDiagnostic`` warnings about a
    /// missing sheet are suppressed, because none is missing. ``WebUIDocument``'s
    /// inline mode (`stylesheetURL: nil`) sets this; a core host that inlines
    /// `DesignSystemAssets.minifiedCss` should too.
    public let inlinedComponentStyles: Bool
    /// opt-in cross-origin isolation for the page this document describes.
    ///
    /// a document renders markup, not an http response, so the three headers
    /// this switch stands for cannot ride the bytes. ``isolationHeaders`` is
    /// the emission door: a host that renders this document into its own
    /// route applies that dictionary, and a host serving through
    /// ``WebUIServer`` sets ``WebUIServerConfig/crossOriginIsolation`` instead
    /// (the server writes the same three values on every response).
    ///
    /// `false` — the default — returns an empty dictionary, so a page that
    /// never asked is byte-identical to what it was before this seam existed.
    public let crossOriginIsolation: Bool

    /// whether this document is expected to link the framework component
    /// sheet.
    ///
    /// `false` declares the omission intentional — a standalone print, pdf,
    /// email or error page that carries its own sheet — and suppresses the two
    /// ``HTMLDocumentDiagnostic`` stylesheet-wiring warnings. it never adds or
    /// removes a `<link>`: `stylesheetURL:` and `themeStylesheetURL:` still emit
    /// exactly what they name. `true` — the default — leaves the diagnostics on.
    public let linksFrameworkSheet: Bool

    /// the server-rendered default scheme id, emitted as `data-scheme="…"` on `<html>`.
    /// any non-empty value is emitted once, html-escaped; nil (and empty) emits nothing.
    public let scheme: String?

    /// the server-rendered default mode, emitted as `data-theme="…"` on `<html>`.
    public let themeMode: DocumentThemeMode?

    /// the client feature set the caller declared for this page. combined at
    /// render time with the features the body walk recorded and the `data-*`
    /// tokens a pre-rendered body carries — see ``ClientAssets/resolved(manifest:declared:bodyMarkup:)``.
    public let clientFeatures: ClientFeatures?

    /// the http headers that make this document cross-origin isolated.
    ///
    /// empty unless ``crossOriginIsolation`` is true. when true:
    ///
    /// - `Cross-Origin-Opener-Policy: same-origin`
    /// - `Cross-Origin-Embedder-Policy: require-corp`
    /// - `Cross-Origin-Resource-Policy: same-origin`
    ///
    /// the values are the strict trio the browser requires for
    /// `crossOriginIsolated === true`; `require-corp` is page-wide, which is
    /// why the switch is opt-in rather than a default.
    public var isolationHeaders: [String: String] {
        guard crossOriginIsolation else { return [:] }
        return [
            "Cross-Origin-Opener-Policy": "same-origin",
            "Cross-Origin-Embedder-Policy": "require-corp",
            "Cross-Origin-Resource-Policy": "same-origin",
        ]
    }
    /// mint a render nonce: 16 bytes from rawdog's os entropy, base64-url
    /// encoded.
    ///
    /// one door, one failure policy: this `throws` on entropy failure the way
    /// every other minting site in the layer does, instead of trapping the
    /// process. the caller (``init``) logs and renders without a nonce, which
    /// is the same suppression path a host policy naming no `'nonce-…'` source
    /// takes — never a weaker nonce, never a page whose csp and markup disagree.
    static func mintNonce() throws -> String {
        do {
            return Base64.encodeURL(try generateSecureRandomBytes(count: 16))
        } catch {
            throw CSRFError.entropyUnavailable
        }
    }
    /// the default branded tab icon: a 2×-supersampled 32 px png of the accent
    /// rounded tile with the window glyph, inlined as a data-uri. inlined (not
    /// a route) so a bare host gets a branded tab with no `/favicon.ico` to
    /// serve — the browser never issues the request that would otherwise 404,
    /// and every framework csp already permits `img-src data:`.
    public static let defaultIcon = "<link rel=\"icon\" type=\"image/png\" href=\"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAApklEQVR4nO2XwQ2AIAxF2ahDeWQZb07idkINCQejECgpfDSS/BvQ118C1JhZB1lmsuyVxNLAjiwfynJFkBhcO/BdaYhBwfMQnWzPlgOZ/dOFeFJHA/h3AWy7TKoAzG1SAQjZhM2Wtd7eMDesKTghA5DW+HsA0kOoDtCib5XgB4ADwC4iQl/FVydgj1EnzQWA/ZIZ9KcU4AK0N6jqjjCtWQJkfHM6epyUsxUEgyvS4gAAAABJRU5ErkJggg==\">"
    /// the default client boot emitted when the caller omits `clientMode`.
    /// the engine is the default client runtime for server-rendered pages
    /// (next architecture, `NEXT_ARCHITECTURE.md`). capability islands are
    /// declared per page.
    public static let defaultBoot = ClientBoot()
    /// ` dir="rtl"` when a base direction is set. only `ltr`/`rtl` are ever
    /// emitted: anything else is dropped rather than written into the page.
    private var dirAttribute: String {
        // the typed slot wins. the raw string stays for 1.x call sites and is
        // still validated, so an unusable value is dropped rather than written.
        if let direction { return " dir=\"\(direction.rawValue)\"" }
        guard let dir else { return "" }
        let value = dir.lowercased()
        guard value == "ltr" || value == "rtl" else { return "" }
        return " dir=\"\(value)\""
    }

    /// ` data-scheme="…"` when ``scheme`` is set and non-empty; empty otherwise.
    private var schemeAttribute: String {
        guard let scheme, !scheme.isEmpty else { return "" }
        return " data-scheme=\"\(htmlEscape(scheme))\""
    }

    /// ` data-theme="…"` when ``themeMode`` is set; empty otherwise.
    private var themeModeAttribute: String {
        guard let themeMode else { return "" }
        return " data-theme=\"\(themeMode.rawValue)\""
    }

    /// the boot this document emits: an explicit `clientMode` wins regardless of
    /// `includeRuntime` (its contract meta + scripts are pinned by the client-surface
    /// tests), a runtime config with anything in it boots the engine with that config, and
    /// `includeRuntime: false` ships no client at all — no `webui-config` meta, no engine
    /// script tag, no wasm-permissive csp.
    ///
    /// one function so `render` and ``resolvedContentSecurityPolicy()`` cannot disagree
    /// about which policy a document has.
    private func resolvedBoot() -> ClientBoot? {
        if let clientMode { return clientMode }
        guard includeRuntime else { return nil }
        if let cfg = runtimeConfig, !cfg.isEmpty { return ClientBoot(config: cfg) }
        return Self.defaultBoot
    }

    /// whether this document declares a wasm capability island: an explicit
    /// `capabilities` grant in the boot config, an island the render walk
    /// mounted, or a `data-webui-island` region in the body (declaring a region
    /// is the whole grant — see `WebUIDocument.declaredIslandNames`). the csp's
    /// `'wasm-unsafe-eval'` rides only such a page, so a page that mounts no
    /// island cannot compile wasm even if its own script tried.
    ///
    /// the manifest answers for a typed body — the walk recorded every
    /// `.islandMount` it passed through — and the markup is read only when it
    /// cannot: a pre-rendered body has no walk at all, and a region emitted as
    /// raw bytes (`islandRegionMarkup`, e.g. the probe's `RegionMount` in
    /// `Sources/WebUIProbe/Canva.swift`) is raw markup to the arena. `IslandView`
    /// itself records an `islandMount`, so it never needs this read. the scan is
    /// skipped outright as soon as the walk recorded an island.
    ///
    /// the markup read stays, and that is a decision rather than an omission
    /// (debt sweep C). a pre-rendered body is bytes and nothing else, so
    /// carrying the attribute is the only way one can declare an island: there
    /// is no walk to record a mount and no descriptor to read. deleting the
    /// scan turns `WasmCSPScopingTests` red in exactly the three cases that
    /// mount through `.trusted(...)` — "an island region carries
    /// 'wasm-unsafe-eval'", "the scoping is a render fact, not a constant",
    /// "WebUIDocument folds a declared island into the grant" (measured: 8
    /// tests, 3 issues) — which is the failure a page would see: an island page
    /// serving no `'wasm-unsafe-eval'`, so the artifact cannot instantiate.
    /// the live caller is the probe's `RegionMount` (a raw `islandRegionMarkup`
    /// append — no `islandMount` node for the walk to record) plus every
    /// `.trusted(...)` host. the alternative — an `islands:` door on the
    /// pre-rendered init — only moves the obligation onto those callers, and a
    /// forgotten name is a silent csp loss rather than a compile error, so the
    /// scan is the safer door until pre-rendered bodies go away.
    private func declaresWasm(_ boot: ClientBoot?, manifest: DocumentManifest?, bodyMarkup: String) -> Bool {
        if contentSecurityPolicyCapabilities.contains(.wasm) { return true }
        if let capabilities = boot?.config?.capabilities, !capabilities.isEmpty { return true }
        if let capabilities = runtimeConfig?.capabilities, !capabilities.isEmpty { return true }
        if let manifest, !manifest.islands.isEmpty { return true }
        // the scan the comment above argues for: skipped whenever the walk
        // recorded an island, and the only declaration a pre-rendered body has.
        return bodyMarkup.contains("data-webui-island=\"")
    }

    /// the host's raw extras with this page's capability directives underneath them.
    /// capabilities first, host extras over — both through the same per-name merge, so
    /// neither can produce a duplicate directive and neither is concatenated as text.
    private var effectiveExtras: String? {
        let fromCapabilities = ClientBoot.CSPCapability.extras(for: contentSecurityPolicyCapabilities)
        guard let fromCapabilities else { return contentSecurityPolicyExtras }
        return ClientBoot.merging(policy: fromCapabilities, extras: contentSecurityPolicyExtras)
    }

    private func effectiveCSP(
        nonce: String?,
        clientMode: ClientBoot?,
        manifest: DocumentManifest?,
        bodyMarkup: String
    ) -> String? {
        // the typed door is the whole policy: rendered verbatim, with this
        // render's nonce threaded into `script-src`. no extras merge — a host
        // that assembled typed directives has already said what it means — and
        // a policy that names no directive is no policy at all: `render` would
        // otherwise answer with nothing but the nonce source (`script-src
        // 'nonce-…'`), which is not a policy any host declared.
        if let typedContentSecurityPolicy {
            guard !typedContentSecurityPolicy.isEmpty else { return nil }
            let rendered = typedContentSecurityPolicy.render(nonce: nonce)
            return rendered.isEmpty ? nil : rendered
        }
        if let csp = contentSecurityPolicy {
            guard !csp.isEmpty else { return nil }
            return ClientBoot.merging(policy: csp, extras: effectiveExtras)
        }
        guard clientMode != nil else {
            // a document with no client runtime needs no wasm-unsafe-eval and
            // no ws connect-src: scripts are external same-origin only
            // (default-src 'self'), inline styles stay permitted for the
            // page-scoped sheet.
            return ClientBoot.merging(
                policy: "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:;",
                extras: effectiveExtras
            )
        }
        let wasm = declaresWasm(clientMode, manifest: manifest, bodyMarkup: bodyMarkup)
        guard let nonce else {
            // no nonce could be minted, so the policy may not name a
            // `'nonce-…'` source: no markup carries one, and naming it would
            // buy nothing. this is the layer's existing nonce-less client
            // policy — the directives a client boot always had — and the same
            // `inlineScriptsAllowed` check below suppresses the prelude.
            return ClientBoot.merging(
                policy: wasm ? ClientBoot.defaultCSP : ClientBoot.defaultCSPNoWasm,
                extras: effectiveExtras
            )
        }
        // the client runtime needs wasm-unsafe-eval only when it may mount a
        // capability island, plus the render's nonce: the pre-paint prelude is
        // an inline script, and a policy that names no nonce source blocks it.
        return ClientBoot.csp(nonce: nonce, wasm: wasm, extras: effectiveExtras)
    }

    /// The policy this document will render into its `http-equiv` meta, for a host that
    /// wants to send the same policy as a header (a header covers the directives a meta
    /// cannot carry, e.g. `frame-ancestors`).
    ///
    /// Computed from the same inputs `render` uses — the same boot resolution, the same
    /// capability assembly, the same nonce, and for a typed body the same render walk
    /// (the islands it mounts decide `'wasm-unsafe-eval'`, so the body is walked into a
    /// throwaway buffer exactly as `render` would) — so the header and the meta cannot
    /// disagree. `nil` when this document carries no policy at all.
    public func resolvedContentSecurityPolicy() -> String? {
        let resolved = resolveBody()
        return effectiveCSP(
            nonce: nonce,
            clientMode: resolvedBoot(),
            manifest: resolved.manifest,
            bodyMarkup: resolved.markup
        )
    }

    /// the designated storage initializer: one body, either pre-rendered markup
    /// or a typed node materialized at render time. every surviving door forwards
    /// here, so no door is implemented in terms of another.
    package init(
        title: String = "WebUI",
        body: UnsafeMarkup,
        bodyNode: ViewNode?,
        bodyManifest: DocumentManifest? = nil,
        styles: CSSStylesheet = CSSStylesheet([]),
        rawStyles: [String] = [],
        styleSheets: [StyleSheet] = [],
        scripts: String = "",
        head: String = "",
        headContent: HeadContent? = nil,
        bodyAttributes: String = "",
        htmlAttributes: String = "",
        clientMode: ClientBoot? = nil,
        devMode: Bool = false,
        lang: String = "en",
        dir: String? = nil,
        direction: Directionality? = nil,
        includeRuntime: Bool = true,
        themePrelude: Bool = true,
        runtimeConfig: RuntimeConfig? = nil,
        contentSecurityPolicy: String? = nil,
        typedContentSecurityPolicy: ContentSecurityPolicy? = nil,
        contentSecurityPolicyExtras: String? = nil,
        contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
        icon: String = Self.defaultIcon,
        preMinifiedStyles: Bool = false,
        stylesheetURL: String? = nil,
        themeStylesheetURL: String? = nil,
        inlinedComponentStyles: Bool = false,
        crossOriginIsolation: Bool = false,
        clientFeatures: ClientFeatures? = nil,
        scheme: String? = nil,
        themeMode: DocumentThemeMode? = nil,
        linksFrameworkSheet: Bool = true
    ) {
        self.title = title
        self.body = body
        self.bodyNode = bodyNode
        self.bodyManifest = bodyManifest
        self.styles = styles
        self.rawStyles = rawStyles
        self.styleSheets = styleSheets
        self.scripts = scripts
        self.head = head
        self.headContent = headContent
        self.bodyAttributes = bodyAttributes
        self.htmlAttributes = htmlAttributes
        self.clientMode = clientMode
        self.devMode = devMode
        self.lang = lang
        self.dir = dir
        self.direction = direction
        self.includeRuntime = includeRuntime
        self.themePrelude = themePrelude
        self.runtimeConfig = runtimeConfig
        self.contentSecurityPolicy = contentSecurityPolicy
        self.typedContentSecurityPolicy = typedContentSecurityPolicy
        self.contentSecurityPolicyExtras = contentSecurityPolicyExtras
        self.contentSecurityPolicyCapabilities = contentSecurityPolicyCapabilities
        self.icon = icon
        self.preMinifiedStyles = preMinifiedStyles
        self.themeStylesheetURL = themeStylesheetURL
        self.stylesheetURL = stylesheetURL
        self.inlinedComponentStyles = inlinedComponentStyles
        self.crossOriginIsolation = crossOriginIsolation
        self.clientFeatures = clientFeatures
        self.scheme = scheme
        self.themeMode = themeMode
        self.linksFrameworkSheet = linksFrameworkSheet
        // entropy failure must not take the process down: a page that cannot
        // mint a nonce still renders, with the prelude and every `nonce="…"`
        // attribute suppressed (the same degrade path a policy naming no
        // `'nonce-…'` source takes) and one error logged.
        do {
            self.nonce = try Self.mintNonce()
        } catch {
            self.nonce = nil
            Self.documentLogger.error(
                "render nonce unavailable: the os entropy source failed, so this page ships no prelude and no `nonce=\"…\"` attribute; its csp names no nonce source. the page renders — no prng fallback is ever attempted"
            )
        }
    }

    /// a typed body: the closure builds one node, rendered when this document
    /// renders. this is the spelling every in-tree page uses — `.trusted(...)`
    /// and `.markup` stay the compatibility door for a caller holding bytes.
    public init(
        title: String = "WebUI",
        @ViewBuilder body: () -> some View,
        styles: CSSStylesheet = CSSStylesheet([]),
        rawStyles: [String] = [],
        styleSheets: [StyleSheet] = [],
        scripts: String = "",
        head: String = "",
        headContent: HeadContent? = nil,
        bodyAttributes: String = "",
        htmlAttributes: String = "",
        clientMode: ClientBoot? = nil,
        devMode: Bool = false,
        lang: String = "en",
        dir: String? = nil,
        direction: Directionality? = nil,
        includeRuntime: Bool = true,
        themePrelude: Bool = true,
        runtimeConfig: RuntimeConfig? = nil,
        contentSecurityPolicy: String? = nil,
        typedContentSecurityPolicy: ContentSecurityPolicy? = nil,
        contentSecurityPolicyExtras: String? = nil,
        contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
        icon: String = Self.defaultIcon,
        preMinifiedStyles: Bool = false,
        stylesheetURL: String? = nil,
        themeStylesheetURL: String? = nil,
        inlinedComponentStyles: Bool = false,
        crossOriginIsolation: Bool = false,
        clientFeatures: ClientFeatures? = nil,
        scheme: String? = nil,
        themeMode: DocumentThemeMode? = nil,
        linksFrameworkSheet: Bool = true
    ) {
        self.init(
            title: title,
            body: .rendered(""),
            bodyNode: body().viewNode,
            styles: styles,
            rawStyles: rawStyles,
            styleSheets: styleSheets,
            scripts: scripts,
            head: head,
            headContent: headContent,
            bodyAttributes: bodyAttributes,
            htmlAttributes: htmlAttributes,
            clientMode: clientMode,
            devMode: devMode,
            lang: lang,
            dir: dir,
            direction: direction,
            includeRuntime: includeRuntime,
            themePrelude: themePrelude,
            runtimeConfig: runtimeConfig,
            contentSecurityPolicy: contentSecurityPolicy,
            typedContentSecurityPolicy: typedContentSecurityPolicy,
            contentSecurityPolicyExtras: contentSecurityPolicyExtras,
            contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
            icon: icon,
            preMinifiedStyles: preMinifiedStyles,
            stylesheetURL: stylesheetURL,
            themeStylesheetURL: themeStylesheetURL,
            inlinedComponentStyles: inlinedComponentStyles,
            crossOriginIsolation: crossOriginIsolation,
            clientFeatures: clientFeatures,
            scheme: scheme,
            themeMode: themeMode,
            linksFrameworkSheet: linksFrameworkSheet
        )
    }

    /// a typed body and a typed head assembled as a list of pieces.
    ///
    /// `head` has no default here (the string door keeps its own), so the two
    /// doors never compete for a call that names no head at all, and the label
    /// keeps the position it has in every other initializer. the pieces are
    /// ``HeadItem`` — which *is* ``HeadContent/Node`` — and they render through
    /// exactly the `headContent:` path, so a `[HeadItem]` head and a
    /// `@HeadContentBuilder` head carrying the same nodes produce the same
    /// bytes. a `headContent:` passed beside the array renders after it.
    public init(
        title: String = "WebUI",
        @ViewBuilder body: () -> some View,
        styles: CSSStylesheet = CSSStylesheet([]),
        rawStyles: [String] = [],
        styleSheets: [StyleSheet] = [],
        scripts: String = "",
        head: [HeadItem],
        headContent: HeadContent? = nil,
        bodyAttributes: String = "",
        htmlAttributes: String = "",
        clientMode: ClientBoot? = nil,
        devMode: Bool = false,
        lang: String = "en",
        dir: String? = nil,
        direction: Directionality? = nil,
        includeRuntime: Bool = true,
        themePrelude: Bool = true,
        runtimeConfig: RuntimeConfig? = nil,
        contentSecurityPolicy: String? = nil,
        typedContentSecurityPolicy: ContentSecurityPolicy? = nil,
        contentSecurityPolicyExtras: String? = nil,
        contentSecurityPolicyCapabilities: Set<ClientBoot.CSPCapability> = [],
        icon: String = Self.defaultIcon,
        preMinifiedStyles: Bool = false,
        stylesheetURL: String? = nil,
        themeStylesheetURL: String? = nil,
        inlinedComponentStyles: Bool = false,
        crossOriginIsolation: Bool = false,
        clientFeatures: ClientFeatures? = nil,
        scheme: String? = nil,
        themeMode: DocumentThemeMode? = nil,
        linksFrameworkSheet: Bool = true
    ) {
        self.init(
            title: title,
            body: .rendered(""),
            bodyNode: body().viewNode,
            styles: styles,
            rawStyles: rawStyles,
            styleSheets: styleSheets,
            scripts: scripts,
            head: "",
            headContent: HeadContent(nodes: head + (headContent?.nodes ?? [])),
            bodyAttributes: bodyAttributes,
            htmlAttributes: htmlAttributes,
            clientMode: clientMode,
            devMode: devMode,
            lang: lang,
            dir: dir,
            direction: direction,
            includeRuntime: includeRuntime,
            themePrelude: themePrelude,
            runtimeConfig: runtimeConfig,
            contentSecurityPolicy: contentSecurityPolicy,
            typedContentSecurityPolicy: typedContentSecurityPolicy,
            contentSecurityPolicyExtras: contentSecurityPolicyExtras,
            contentSecurityPolicyCapabilities: contentSecurityPolicyCapabilities,
            icon: icon,
            preMinifiedStyles: preMinifiedStyles,
            stylesheetURL: stylesheetURL,
            themeStylesheetURL: themeStylesheetURL,
            inlinedComponentStyles: inlinedComponentStyles,
            crossOriginIsolation: crossOriginIsolation,
            clientFeatures: clientFeatures,
            scheme: scheme,
            themeMode: themeMode,
            linksFrameworkSheet: linksFrameworkSheet
        )
    }

    /// the body bytes this render emits, and the document facts the same pass
    /// harvested.
    ///
    /// one walk: a typed body renders through
    /// ``ViewNode/render(into:harvesting:)``, which writes the bytes *and*
    /// records what it wrote (``DocumentManifest``: the style catalogs, the
    /// island mounts, the framework classes). nothing downstream re-reads the
    /// rendered bytes to recover those facts. a pre-rendered body is already
    /// bytes — it has no walk, so it has no manifest — and is passed through
    /// verbatim.
    private func resolveBody() -> (markup: String, manifest: DocumentManifest?) {
        guard let bodyNode else { return (body.html, nil) }
        var manifest: DocumentManifest? = DocumentManifest()
        var buffer = HTMLBuffer()
        bodyNode.render(into: &buffer, harvesting: &manifest)
        return (buffer.finish(), manifest)
    }

    private static let documentLogger = Logger(label: "webui.document")

    /// the diagnostics that apply to a document whose body facts are already
    /// known — the door ``render(into:)`` takes.
    ///
    /// pure, so hosts and tests can assert what a render will report without
    /// capturing the logger. `usesFrameworkMarkup` is the render walk's answer
    /// (``DocumentManifest/usesIcons`` / ``DocumentManifest/usesDesignSystem``):
    /// the walk read the class tokens it was about to write, so nothing here
    /// inspects rendered bytes.
    static func diagnostics(
        usesFrameworkMarkup: Bool,
        head: String,
        stylesheetURL: String?,
        inlinedComponentStyles: Bool = false,
        linksFrameworkSheet: Bool = true
    ) -> [HTMLDocumentDiagnostic] {
        guard stylesheetURL == nil, !inlinedComponentStyles, linksFrameworkSheet else { return [] }
        var found: [HTMLDocumentDiagnostic] = []
        if head.contains("rel=\"stylesheet\"") || head.contains("rel='stylesheet'") {
            found.append(.headStylesheetWithoutBaseStylesheet)
        }
        if usesFrameworkMarkup {
            found.append(.frameworkMarkupWithoutStylesheet)
        }
        return found
    }

    /// the diagnostics that apply to this document's stylesheet wiring, for a
    /// caller holding the body as bytes. pure, so hosts and tests can assert
    /// what ``render()`` would report without capturing the logger.
    ///
    /// a caller that holds only markup has no walk to consult, so the body is
    /// tokenized here — the class attribute is split on whitespace and compared
    /// token by token, the same vocabulary the walk reads off an attribute bag.
    /// a `data-` value or a longer class name that merely contains a framework
    /// token does not count, and never did mean anything.
    public static func diagnostics(
        body: String,
        head: String,
        stylesheetURL: String?,
        inlinedComponentStyles: Bool = false,
        linksFrameworkSheet: Bool = true
    ) -> [HTMLDocumentDiagnostic] {
        diagnostics(
            usesFrameworkMarkup: markupCarriesFrameworkClass(body),
            head: head,
            stylesheetURL: stylesheetURL,
            inlinedComponentStyles: inlinedComponentStyles,
            linksFrameworkSheet: linksFrameworkSheet
        )
    }

    /// whether markup carries a class token the framework's own sheet styles —
    /// the `icon` marker or a measured ``ControlClass`` token.
    ///
    /// the string door's only option: `DocumentManifest` is filled by the render
    /// walk, and markup a caller already holds never went through one. the
    /// `class` attribute is tokenized rather than substring-matched, so
    /// `class="iconography"` (which the old `class="icon` prefix test counted)
    /// and a `data-` value spelling `icon` do not.
    static func markupCarriesFrameworkClass(_ markup: String) -> Bool {
        var search = markup[...]
        while let open = search.range(of: "class=\"") {
            let rest = search[open.upperBound...]
            guard let close = rest.firstIndex(of: "\"") else { return false }
            for token in rest[..<close].split(whereSeparator: { $0.isWhitespace }) {
                if token == "icon" { return true }
                for control in ControlClass.allCases where control.cssClass == token {
                    return true
                }
            }
            search = rest[close...]
        }
        return false
    }

    /// The pre-paint prelude, verbatim.
    ///
    /// One line, no comments: this is bytes the client parses before it can paint anything
    /// (the first law applies to every shipped web asset, and this one is on the critical
    /// path). The storage keys and attribute names are the **engine's**; `ThemePreludeTests`
    /// reads the engine asset and asserts they still agree, so the two cannot drift apart
    /// without a test failing.
    static let themePreludeScript =
        "(function(){try{var r=document.documentElement,"
        + "m=localStorage.getItem('webui-theme'),s=localStorage.getItem('webui-scheme');"
        + "if(m)r.setAttribute('data-theme',m);if(s)r.setAttribute('data-scheme',s);}"
        + "catch(e){}})();"

    /// the inline `<style>` block's css, as one byte pass.
    ///
    /// the parts are the placement order the page has always had — the framework
    /// sheet, the caller's raw styles, the harvested `@layer host` sheet, then the
    /// host sheets — and the harvested one is written straight from the
    /// manifest's stored bytes, so no part of the block is materialised as a
    /// `String` on the way to the page.
    ///
    /// the body's own declared styles are ONE `@layer host` sheet: the walk
    /// harvested every style catalog it passed through and compiled them with
    /// the canonical order statement included, so the host layer is placed even
    /// on a page whose only css is that block. it is emitted after the framework
    /// sheet and before the host `StyleSheet`s, so the statement that fixes
    /// `host`'s position still lands after the framework's own and a host sheet
    /// still comes last.
    private func styleBlockBytes(manifest: DocumentManifest?) -> [UInt8] {
        var parts = StyleByteParts(verbatim: preMinifiedStyles)
        if !styles.rules.isEmpty {
            var frameworkSheet: [UInt8] = []
            frameworkSheet.reserveCapacity(4096)
            styles.writeCSS(into: &frameworkSheet)
            parts.append(frameworkSheet)
        }
        for raw in rawStyles {
            parts.append(Array(raw.utf8))
        }
        if let manifest {
            var harvested: [UInt8] = []
            harvested.reserveCapacity(1024)
            manifest.writeCompiledStyles(into: &harvested)
            if !harvested.isEmpty { parts.append(harvested) }
        }
        // host sheets come last: their order statement re-states the framework
        // layers (a no-op) and appends `host`, so the host block — first
        // mentioned here, after the framework's own statement — wins the cascade
        // by origin. a host `StyleSheet` is written formatted for reading
        // (`StyleSheet.writeCSS` indents lines and separates rules), so its part
        // is minified here even when the document pre-minified its framework
        // sheet: the layout whitespace is never bytes a client needs.
        for sheet in styleSheets {
            var sheetBytes: [UInt8] = []
            sheetBytes.reserveCapacity(512)
            sheet.writeCSS(into: &sheetBytes)
            parts.appendMinified(sheetBytes)
        }
        return parts.bytes
    }

    public func render(into buffer: inout HTMLBuffer) {
        // one pass over the body, and it is the only pass: the walk writes the
        // bytes and harvests the document facts this assembly needs
        // (`DocumentManifest`) — the style catalogs it passed through, the
        // islands it mounted, the framework classes it emitted. no later step
        // reads the rendered body to recover them.
        let resolved = resolveBody()
        let bodyMarkup = resolved.markup
        let manifest = resolved.manifest
        // the walk facts: a typed body's own walk manifest, else the manifest
        // a pre-rendered body arrived with. the style block below keeps the
        // walk manifest only (a pre-rendered body already emitted its harvested
        // styles from the same manifest); every other fact — client features
        // (.islands, manifest.features), the wasm csp grant, framework-markup
        // diagnostics — reads the resolved facts so a pre-rendered body folds
        // exactly like a typed one.
        let walkFacts = manifest ?? bodyManifest
        let boot = resolvedBoot()
        let styleTag: String
        // the inline `<style>` block's css bytes; empty when the page ships no
        // css at all. assembled as bytes so the harvested sheet is streamed from
        // the manifest rather than materialised as a `String`.
        var styleCSS: [UInt8] = []
        let scriptTag: String
        let cspValue = effectiveCSP(
            nonce: nonce,
            clientMode: boot,
            manifest: walkFacts,
            bodyMarkup: bodyMarkup
        )
        // the boot head (webui-config meta + engine/chamber scripts) is
        // appended to the caller's head slot when a runtime is present.
        // the typed head sits after the raw one and before the boot markup: it
        // needs the render nonce, which does not exist until now.
        let features = ClientAssets.resolved(
            manifest: walkFacts,
            declared: clientFeatures,
            bodyMarkup: bodyMarkup
        )
        let typedHead = headContent.map { $0.render(nonce: nonce) } ?? ""
        let resolvedHead = head + typedHead + (boot.map { "\n" + $0.headMarkup(features: features) } ?? "")

        if devMode {
            styleTag = "<link rel=\"stylesheet\" href=\"/ui/styles.css\">"
            let appSrc = scripts.isEmpty ? "" : "<script src=\"/ui/app.js\"></script>"
            scriptTag = appSrc
        } else {
            styleTag = ""
            styleCSS = styleBlockBytes(manifest: manifest)

            // wasm-only client runtime: no inline server runtime is emitted
            // (the wasm chamber owns client behavior; caller raw `scripts` do
            // not run under the client csp).
            scriptTag = ""
        }

        let bodyAttr = bodyAttributes.isEmpty ? "" : " \(bodyAttributes)"
        let cspTag: String
        if let csp = cspValue {
            cspTag = "\n          <meta http-equiv=\"Content-Security-Policy\" content=\"\(csp)\">"
        } else {
            cspTag = ""
        }
        // the tab icon: a caller-supplied `<link>` wins (override); the
        // default brand mark lands otherwise; an empty string suppresses it.
        let iconTag = icon.isEmpty ? "" : "  \(icon)"
        let preludeTag: String
        // an inline script only runs when the effective policy names its nonce (a
        // nil policy allows it). suppressing the prelude beats emitting a script the
        // browser refuses: the failure is otherwise a console error plus a silent
        // theme flash, which is exactly how this went unnoticed.
        let inlineScriptsAllowed = cspValue.map { $0.contains("'nonce-") } ?? true
        if themePrelude, boot != nil, inlineScriptsAllowed, let nonce {
            preludeTag = "<script nonce=\"\(htmlEscape(nonce))\">\(Self.themePreludeScript)</script>"
        } else {
            // the entropy-failure case was already reported at .error by `init`;
            // here only the policy mismatch is news.
            if themePrelude, boot != nil, nonce != nil, !inlineScriptsAllowed {
                Self.documentLogger.warning(
                    "theme prelude suppressed: the effective Content-Security-Policy names no nonce source, so inline scripts cannot run — a stored theme choice will flash on first paint. add `'nonce-…'` to script-src (see ClientBoot.csp(nonce:)), extend the default policy with `contentSecurityPolicyExtras:` instead of restating it, or pass themePrelude: false"
                )
            }
            preludeTag = ""
        }
        let stylesheetTag: String
        if let url = stylesheetURL {
            stylesheetTag = "  <link rel=\"stylesheet\" href=\"\(htmlEscape(url))\">\n"
        } else {
            stylesheetTag = ""
        }
        // the theme sheet links AFTER the base one: same specificity, later source order, so
        // its `:root` tokens win the cascade. emitted here rather than through `head` for
        // exactly that reason — `head` renders before the base sheet.
        let themeStylesheetTag: String
        if let url = themeStylesheetURL {
            themeStylesheetTag = "  <link rel=\"stylesheet\" href=\"\(htmlEscape(url))\">\n"
        } else {
            themeStylesheetTag = ""
        }

        // the stylesheet wiring is checked at render time: the failure mode is
        // silent (unstyled markup renders "fine" until a glyph detonates), so it
        // warns unconditionally rather than only in debug builds. a typed body's
        // facts come from the walk; a pre-rendered body — which has no walk — is
        // tokenized, the same answer the public `diagnostics(body:…)` door gives.
        let usesFrameworkMarkup = walkFacts.map { $0.usesIcons || $0.usesDesignSystem }
            ?? Self.markupCarriesFrameworkClass(bodyMarkup)
        for diagnostic in Self.diagnostics(
            usesFrameworkMarkup: usesFrameworkMarkup,
            head: head + typedHead,
            stylesheetURL: stylesheetURL,
            inlinedComponentStyles: inlinedComponentStyles,
            linksFrameworkSheet: linksFrameworkSheet
        ) {
            Self.documentLogger.warning("\(diagnostic.message)")
        }

        buffer.append("""
        <!DOCTYPE html>
        <html lang="\(lang)"\(htmlAttributes.isEmpty ? "" : " " + htmlAttributes)\(dirAttribute)\(schemeAttribute)\(themeModeAttribute)>
        <head>
          <meta charset="UTF-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0">\(cspTag)\(iconTag)
          <title>\(htmlEscape(title))</title>
          \(resolvedHead)\(preludeTag.isEmpty ? "" : "\n          " + preludeTag)
          \(stylesheetTag)\(themeStylesheetTag)
        """)
        // the style slot: a dev-mode `<link>` (already a tag), or the inline
        // block whose css is the bytes just assembled — streamed into the
        // document's own storage, never round-tripped through a `String`.
        if !styleTag.isEmpty { buffer.append(styleTag) }
        if !styleCSS.isEmpty {
            buffer.append("<style>\n")
            buffer.appendBytes(styleCSS)
            buffer.append("\n</style>")
        }
        buffer.append("\n</head>\n<body\(bodyAttr)>\n  \(bodyMarkup)\n  \(scriptTag)\n</body>\n</html>")
    }
}

// MARK: - the inline style block's bytes
//
// the document's `<style>` block is assembled as bytes: a part is a sheet's own
// `writeCSS` pass, and the block is the parts joined. that is what keeps the
// harvested host layer — a page's largest css payload after the framework sheet —
// off the `String` path entirely.

/// the parts of an inline style block, joined as the document ships them.
private struct StyleByteParts {
    private(set) var bytes: [UInt8] = []
    /// how many parts have been appended. it counts the empty parts too, so the
    /// verbatim join is `joined(separator:)`'s — separators are positional, not
    /// a function of what came before.
    private var partCount = 0
    /// join the parts verbatim on one blank line instead of minifying each.
    /// a document that pre-minified its sheet opts out of the minify pass.
    private let verbatim: Bool

    init(verbatim: Bool) {
        self.verbatim = verbatim
        bytes.reserveCapacity(4096)
    }

    var isEmpty: Bool { bytes.isEmpty }

    /// append one part.
    ///
    /// each part is minified on its own and the results are concatenated, which
    /// is byte-for-byte what minifying the parts' joined text produces: the
    /// minifier drops the whitespace a block ends with, so the `"\n\n"`
    /// separator between parts reached the page as nothing.
    mutating func append(_ part: [UInt8]) {
        if verbatim {
            if partCount > 0 {
                bytes.append(UInt8(ascii: "\n"))
                bytes.append(UInt8(ascii: "\n"))
            }
            partCount += 1
            bytes.append(contentsOf: part)
            return
        }
        let minified = minifiedCSSBytes(part)
        guard !minified.isEmpty else { return }
        partCount += 1
        bytes.append(contentsOf: minified)
    }

    /// append one part with its layout whitespace minified, even when the block
    /// is in verbatim mode.
    ///
    /// a host `StyleSheet` is written formatted for reading (indented lines,
    /// blank lines between rules) by `StyleSheet.writeCSS`; a document that
    /// pre-minified its framework sheet still has no reason to send that layout
    /// to a client. the part is minified by the same wire-leaf pass the inline
    /// block uses, and the verbatim separator is kept so the part's placement in
    /// the block is unchanged. in non-verbatim mode every part is minified
    /// already, so this is ``append(_:)``.
    mutating func appendMinified(_ part: [UInt8]) {
        guard verbatim else { append(part); return }
        let minified = minifiedCSSBytes(part)
        guard !minified.isEmpty else { return }
        if partCount > 0 {
            bytes.append(UInt8(ascii: "\n"))
            bytes.append(UInt8(ascii: "\n"))
        }
        partCount += 1
        bytes.append(contentsOf: minified)
    }
}

/// ``minifyCSS`` over bytes — the one implementation lives in the wire leaf
/// (`WebUIWire.minifyCSSBytes`, `Sources/WebUIWire/CSSMinify.swift`), so the
/// inline `<style>` block this file assembles and the shipped sheet the asset
/// tool embeds are the same grammar. `UnifiedCSSASTTests` pins the byte door
/// and the string door byte-identical; no `String` is built on either door.
///
/// the inline pass carries the OS-dark media token rule from the one authored
/// source: a `@media (prefers-color-scheme: dark)` stub is filled with the token
/// rule derived from the `:root[data-theme="dark"]` rule before the minify
/// (`WebUIWire.expandingDarkThemeRules`), so a page that inlines the working sheet
/// gets the same sheet the build derives for the served one. the explicit
/// `[data-theme="dark"]` component overrides ship once under the attribute. an
/// already-complete sheet — the served one, a host theme sheet — is returned
/// untouched by the byte door's stub test.
private func minifiedCSSBytes(_ css: [UInt8]) -> [UInt8] {
    minifyCSSBytes(expandingDarkThemeRules(css))
}
