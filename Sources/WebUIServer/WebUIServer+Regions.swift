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

	/// how many elements in `html` carry the page-region id.
	static func pageRegionCount(in html: String) -> Int {
		let needle = " id=\"\(WebUIServer.pageRegion.idToken)\""
		var count = 0
		var search = html.startIndex..<html.endIndex
		while let range = html.range(of: needle, range: search) {
			count += 1
			search = range.upperBound..<html.endIndex
		}
		return count
	}

	/// `html` with a redundant page-region wrapper around `body` collapsed.
	///
	/// the loop wraps every stateful body in the page region, so `body` is that
	/// wrapped markup; a document builder that STILL wraps the body in its own
	/// `<div id="<pageRegion>">` — the shape every app wrote before the loop
	/// owned the region — would ship two elements with one id. the outer wrapper
	/// directly around `body` is dropped and the loop's stays, so the delivered
	/// page always carries exactly one page-region element.
	static func strippingDuplicatePageRegion(in html: String, body: String) -> String {
		guard !body.isEmpty, html.contains(body) else { return html }
		let token = WebUIServer.pageRegion.idToken
		var result = html
		for _ in 0..<4 {
			guard let bodyRange = result.range(of: body) else { break }
			guard
				let openStart = divOpenTagStart(endingAt: bodyRange.lowerBound, in: result, idToken: token),
				result[bodyRange.upperBound...].hasPrefix("</div>")
			else { break }
			let closeEnd = result.index(bodyRange.upperBound, offsetBy: "</div>".count)
			result.replaceSubrange(openStart..<closeEnd, with: body)
		}
		return result
	}

	/// the start of the `<div …>` open tag whose `>` sits immediately before
	/// `end`, when that tag carries `id="<idToken>"`; nil otherwise.
	private static func divOpenTagStart(
		endingAt end: String.Index, in html: String, idToken: String
	) -> String.Index? {
		guard end > html.startIndex else { return nil }
		let gt = html.index(before: end)
		guard html[gt] == ">" else { return nil }
		var cursor = gt
		while cursor > html.startIndex {
			cursor = html.index(before: cursor)
			if html[cursor] == "<" {
				let tag = html[cursor...gt]
				guard tag.hasPrefix("<div"), tag.contains(" id=\"\(idToken)\"") else { return nil }
				return cursor
			}
			if html[cursor] == ">" { return nil }
		}
		return nil
	}
}

extension RenderedBody {
	/// the body wrapped in the page region (`WebUIServer.pageRegion`) unless it
	/// already renders one — one wrapper, never a nested second element with the
	/// same id.
	///
	/// the typed replacement for the `Div(id: WebUIServer.pageRegion) { body }`
	/// `@ViewBuilder` wrap a pre-rendered body used to need: `RenderedBody` is
	/// not a `View`, so the manifest always travels with the bytes through
	/// `WebUIDocument(rendered:)`.
	public func inPageRegion() -> RenderedBody {
		let token = WebUIServer.pageRegion.idToken
		if markup.html.contains(" id=\"\(token)\"") { return self }
		return RenderedBody(
			markup: .trusted("<div id=\"\(token)\">" + markup.html + "</div>"),
			manifest: manifest
		)
	}
}
