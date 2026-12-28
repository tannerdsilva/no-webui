import WebUIDesignSystem
import WebUI

// MARK: - WebUIDocument(hosted:)

extension WebUIDocument {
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
	/// `includeRuntime: false` ships neither the client runtime nor a runtime
	/// config, mirroring the rendered door's own switch.
	public init(hosted: HostedDocument, title: String = "WebUI", includeRuntime: Bool = true) {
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
