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

	/// `html` with a redundant OUTER page-region wrapper collapsed.
	///
	/// the loop wraps every stateful body in the page region; a document builder
	/// that STILL wraps that body in its own `<div … id="<pageRegion>">` — the
	/// shape every app wrote before the loop owned the region — would ship two
	/// elements with one id. the document's outer wrapper directly around the
	/// loop's wrapper is dropped and the inner (the loop's) stays.
	///
	/// structural, not body-matched: a body string recovered by re-rendering the
	/// node would mint fresh component ids for unnamed controls and no longer
	/// match the bytes the document emitted. whitespace between the outer open
	/// tag and the inner element (and before the outer close) is tolerated.
	public static func strippingDuplicatePageRegion(in html: String) -> String {
		let token = WebUIServer.pageRegion.idToken
		var bytes = Array(html.utf8)
		var guardCount = 0
		while guardCount < 4, pageRegionCount(in: String(decoding: bytes, as: UTF8.self)) > 1 {
			guardCount += 1
			guard let outer = pageRegionOpenTag(in: bytes, from: 0, idToken: token),
				let inner = pageRegionOpenTag(in: bytes, from: outer.end, idToken: token),
				whitespaceOnly(bytes[outer.end..<inner.start]),
				let innerEnd = divElementEnd(in: bytes, openEnd: inner.end)
			else { break }
			var closeStart = innerEnd
			while closeStart < bytes.count, isSpace(bytes[closeStart]) { closeStart += 1 }
			guard bytes[closeStart...].starts(with: Array("</div>".utf8)) else { break }
			let outerCloseEnd = closeStart + 6
			bytes = Array(bytes[..<outer.start]) + Array(bytes[outer.end..<innerEnd]) + Array(bytes[outerCloseEnd...])
		}
		return String(decoding: bytes, as: UTF8.self)
	}

	private static func whitespaceOnly(_ slice: ArraySlice<UInt8>) -> Bool {
		slice.allSatisfy(isSpace)
	}

	/// the range of the first `<div …>` open tag carrying `id="<idToken>"` at or
	/// after `from` (byte offsets).
	private static func pageRegionOpenTag(
		in bytes: [UInt8], from: Int, idToken: String
	) -> (start: Int, end: Int)? {
		let marker = Array(" id=\"\(idToken)\"".utf8)
		var index = from
		while index + 4 < bytes.count {
			guard bytes[index] == UInt8(ascii: "<"),
				bytes[index + 1] == UInt8(ascii: "d"),
				bytes[index + 2] == UInt8(ascii: "i"),
				bytes[index + 3] == UInt8(ascii: "v"),
				bytes[index + 4] == UInt8(ascii: " ") || bytes[index + 4] == UInt8(ascii: ">")
			else {
				index += 1
				continue
			}
			guard let tagEnd = tagEnd(in: bytes, from: index + 4) else { return nil }
			let tag = Array(bytes[index..<tagEnd])
			if contains(tag, marker) { return (index, tagEnd) }
			index = tagEnd
		}
		return nil
	}

	/// the byte offset just past the `>` closing the tag whose scan starts at
	/// `from`, respecting quoted attribute values.
	private static func tagEnd(in bytes: [UInt8], from: Int) -> Int? {
		var index = from
		var quote: UInt8?
		while index < bytes.count {
			let byte = bytes[index]
			if let current = quote {
				if byte == current { quote = nil }
			} else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
				quote = byte
			} else if byte == UInt8(ascii: ">") {
				return index + 1
			}
			index += 1
		}
		return nil
	}

	/// the byte offset just past the `</div>` matching the `<div …>` tag whose
	/// open tag ends at `openEnd`, skipping comments and `script`/`style` bodies.
	private static func divElementEnd(in bytes: [UInt8], openEnd: Int) -> Int? {
		var depth = 1
		var index = openEnd
		while index < bytes.count {
			while index < bytes.count, bytes[index] != UInt8(ascii: "<") { index += 1 }
			guard index + 1 < bytes.count else { return nil }
			// a comment is skipped whole
			if bytes[index + 1] == UInt8(ascii: "!"), index + 3 < bytes.count,
				bytes[index + 2] == UInt8(ascii: "-"), bytes[index + 3] == UInt8(ascii: "-")
			{
				guard let close = find(Array("-->".utf8), in: bytes, from: index + 4) else { return nil }
				index = close + 3
				continue
			}
			if bytes[index + 1] == UInt8(ascii: "!") {
				guard let end = tagEnd(in: bytes, from: index + 2) else { return nil }
				index = end
				continue
			}
			let isClose = bytes[index + 1] == UInt8(ascii: "/")
			let nameStart = isClose ? index + 2 : index + 1
			var nameEnd = nameStart
			while nameEnd < bytes.count, !isSpace(bytes[nameEnd]), bytes[nameEnd] != UInt8(ascii: ">") {
				nameEnd += 1
			}
			guard let end = tagEnd(in: bytes, from: nameEnd) else { return nil }
			let name = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self).lowercased()
			if name == "div" {
				depth += isClose ? -1 : 1
				if depth == 0 { return end }
				index = end
				continue
			}
			if !isClose && (name == "script" || name == "style") {
				// raw-text element: its body is not markup — skip to its close tag
				guard let close = find(Array("</\(name)".utf8), in: bytes, from: end),
					let closeEnd = tagEnd(in: bytes, from: close)
				else { return nil }
				index = closeEnd
				continue
			}
			index = end
		}
		return nil
	}

		private static func isSpace(_ byte: UInt8) -> Bool {
			byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
		}

	/// the first occurrence of `needle` in `bytes` at or after `from`.
	private static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
		guard !needle.isEmpty, from <= bytes.count - needle.count else { return nil }
		var index = from
		while index <= bytes.count - needle.count {
			if bytes[index] == needle[0], Array(bytes[index..<(index + needle.count)]) == needle {
				return index
			}
			index += 1
		}
		return nil
	}

	private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
		find(needle, in: haystack, from: 0) != nil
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
