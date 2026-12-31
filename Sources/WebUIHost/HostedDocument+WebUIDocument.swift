import Logging
import WebUIDesignSystem
import WebUI

/// the host's document log line: the same label the design-system document
/// assembly uses, so a hosted document build reads as one component.
private let documentLog = Logger(label: "webui.document")

// MARK: - WebUIDocument(hosted:)

extension WebUIDocument {
	/// the diagnostic sentence a hosted document build logs when the body
	/// mounts an island region its manifest did not record. names the fix, so
	/// the line is actionable on its own.
	private static let hostedIslandManifestWarningMessage =
		"WebUIHost: a hosted body carries data-webui-island regions but its DocumentManifest records no islands — the island grant, its artifact url and the .islands feature shard will not fold into the page. pass the manifest the render walk harvested to HostedDocument(body:renderToken:manifest:) instead of an empty DocumentManifest(); a page linking an external theme sheet calls themeStylesheet(_:includesAppStyles: true), which omits the harvested inline styles without discarding the island manifest"

	/// the warning a hosted document build logs, or nil when the body and its
	/// manifest agree.
	///
	/// the mismatch: a pre-rendered hosted body carries a `data-webui-island`
	/// region (double- or single-quoted) while the manifest records no island
	/// mounts — its harvest was blanked (an empty `DocumentManifest()`, the
	/// `Raw` seam). the page still emits `'wasm-unsafe-eval'` (the document
	/// scans the body for the attribute), so it boots and silently drops the
	/// capability grant, the content-addressed artifact url and the `.islands`
	/// feature shard.
	///
	/// a body with no island regions and an empty manifest is silent, and an
	/// island body carrying its harvested manifest is silent: only the mismatch
	/// warns. pure by construction so tests pin every arm without installing a
	/// process-global log handler;
	/// ``WebUIDocument/init(hosted:title:includeRuntime:)`` logs the answer
	/// when it is non-nil.
	package static func hostedIslandManifestWarning(html: String, manifest: DocumentManifest) -> String? {
		guard manifest.islands.isEmpty else { return nil }
		guard html.contains("data-webui-island=\"") || html.contains("data-webui-island='") else { return nil }
		return hostedIslandManifestWarningMessage
	}

	/// the design-system document for a hosted page: the rendered body with the
	/// manifest its render walk harvested, the render token the socket binds
	/// with, and the catalog the page named.
	///
	/// this is the manifest-safe door a ``SessionPages/DocumentBuilder``
	/// reaches for: the body enters as a `RenderedBody` (no `Raw` seam), so the
	/// harvested style catalogs, islands and framework markup fold exactly as
	/// they do for a typed body document. a custom builder composes the usual
	/// modifiers on top:
	///
	/// ```swift
	/// { doc in WebUIDocument(hosted: doc, title: title).theme(MyTheme.theme).styleSharding(.automatic).markup.html }
	/// ```
	///
	/// a page whose app styles live in an external theme sheet links it with
	/// ``themeStylesheet(_:includesAppStyles:)`` carrying
	/// `includesAppStyles: true`: the delivered page emits no inline `<style>`
	/// block (0 B of harvested app styles) while still folding
	/// `manifest.islands` (the capability, its artifact url and the
	/// `'wasm-unsafe-eval'` CSP source) and `manifest.features` (the client
	/// feature shard) — the sheet ships the styles, the manifest keeps the
	/// grant.
	///
	/// a hosted body whose markup carries `data-webui-island` regions while
	/// `hosted.manifest.islands` is empty has lost its harvest (an empty
	/// `DocumentManifest()` passed for a pre-rendered body): the build logs a
	/// structured warning naming the fix instead of dropping the island grant
	/// silently. pass the harvested manifest; when the app styles ride an
	/// external sheet use `themeStylesheet(_:includesAppStyles: true)` instead
	/// of discarding the manifest.
	///
	/// `includeRuntime: false` ships neither the client runtime nor a runtime
	/// config, mirroring the rendered door's own switch.
	public init(hosted: HostedDocument, title: String = "WebUI", includeRuntime: Bool = true) {
		if let warning = Self.hostedIslandManifestWarning(html: hosted.body, manifest: hosted.manifest) {
			documentLog.warning("\(warning)")
		}
		var doc = WebUIDocument(
			title: title,
			runtimeConfig: includeRuntime ? RuntimeConfig(renderToken: hosted.renderToken.value) : nil,
			includeRuntime: includeRuntime,
			rendered: hosted.renderedBody
		)
		if let localized = hosted.localized {
			doc = doc.locale(localized.locale, strings: localized.strings, direction: localized.direction)
		}
		self = doc
	}
}
