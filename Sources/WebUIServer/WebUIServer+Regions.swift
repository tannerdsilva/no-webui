import Foundation

// MARK: - page region helpers
//
// the document-level half of page-region patching: the typed page-region
// lookup and the `<head>`-stripping fragment door. both live on `WebUIServer`
// so scene observation wraps a full-page body patch the same way the server
// answers a navigate or refresh.

extension WebUIServer {
	/// the document minus its `<head>` element: what a page-region fragment
	/// ships.
	///
	/// a fragment is parsed in the context of the element it replaces, so a
	/// document payload puts the head's nodes where body nodes belong — the
	/// charset and viewport metas, the csp meta, the styles and the engine
	/// script all land as siblings of the page region, and a csp delivered
	/// outside a head is not a policy at all. the served document keeps its
	/// head: only the fragment drops it, and an input without one (or with an
	/// unclosed one) is returned unchanged rather than truncated.
	///
	/// moved verbatim from `WebUIServer.swift`'s private helper; internal so
	/// scene observation wraps a full-page body patch the same way.
	static func pageRegionFragment(_ html: String) -> String {
		guard let open = html.range(of: "<head"),
		      let close = html.range(of: "</head>", range: open.upperBound..<html.endIndex)
		else { return html }
		return String(html[..<open.lowerBound]) + String(html[close.upperBound...])
	}

	/// typed-only: the page region's DOM id when the render carries it, else nil.
	///
	/// searches only `WebUIServer.pageRegion.idToken`; a document that still
	/// renders a readable id carries no page region to patch.
	static func pageRegionElement(in html: String) -> String? {
		let candidate = WebUIServer.pageRegion.idToken
		return html.contains("id=\"\(candidate)\"") ? candidate : nil
	}
}
