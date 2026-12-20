import Logging
import NIOCore
import NIOHTTP1
import WebUI
import WebUIWire

// MARK: - navigate session resolution, csp echo and the logged full-page fallback

extension Runner {
	/// the render session a navigate frame addresses: an explicit token wins
	/// (an unknown token is refused under requireRenderToken — never silently
	/// re-bound to another session), else the session the socket's last
	/// token-bearing frame bound, else the shared default only when tokens are
	/// not required.
	func navigableSession(token: String?, connection: Int, principal: SessionKey? = nil) async -> RenderSessionID? {
		if let token, !token.isEmpty {
			return await authorizedSession(token, principal: principal)
		}
		if let bound = session(ofConnection: connection) { return bound }
		return config.requireRenderToken ? nil : .default
	}

	/// extracts the policy a rendered document advertises in its
	/// `<meta http-equiv="Content-Security-Policy" content="…">` and echoes it as
	/// the response header. HTMLDocument emits the meta at HTMLDocument.swift:792.
	enum ContentSecurityPolicyEcho {
		static let headerName = "Content-Security-Policy"

		/// the content of the first non-empty CSP meta in `html`, with the five
		/// html entities unescaped (`&quot;` `"`, `&#39;` `'`, `&amp;` `&`,
		/// `&lt;` `<`, `&gt;` `>`); nil when the markup carries none.
		///
		/// deterministic byte scanner, no regex: a `<meta …>` tag whose
		/// attributes carry `http-equiv="Content-Security-Policy"` (either
		/// attribute order) is read for its quoted `content` value, to the
		/// closing quote.
		static func headerValue(inHTML html: String) -> String? {
			let bytes = Array(html.utf8)
			let metaOpen: [UInt8] = Array("<meta".utf8)
			let supEquiv: [UInt8] = Array("http-equiv=\"Content-Security-Policy\"".utf8)
			var index = 0
			while index < bytes.count {
				guard let tagStart = find(metaOpen, in: bytes, from: index) else { return nil }
				let nameEnd = tagStart + metaOpen.count
				guard nameEnd < bytes.count, isSpace(bytes[nameEnd]) else {
					index = nameEnd
					continue
				}
				// the tag runs to the first unquoted `>`; a quoted `>` inside an
				// attribute value is part of that value.
				var cursor = nameEnd
				var inQuote = false
				var tagEnd: Int?
				while cursor < bytes.count {
					let byte = bytes[cursor]
					if byte == 0x22 { inQuote.toggle() }
					if byte == 0x3E && !inQuote {
						tagEnd = cursor
						break
					}
					cursor += 1
				}
				guard let tagEnd else { return nil }
				index = tagEnd + 1
				let tag = Array(bytes[nameEnd..<tagEnd])
				guard findAttribute(supEquiv, in: tag) != nil else { continue }
				guard let valueStart = findAttribute(Array("content=\"".utf8), in: tag) else { continue }
				var valueEnd = valueStart
				while valueEnd < tag.count, tag[valueEnd] != 0x22 { valueEnd += 1 }
				guard valueEnd < tag.count else { continue }
				let value = String(decoding: tag[valueStart..<valueEnd], as: UTF8.self)
				guard !value.isEmpty else { continue }
				return unescape(value)
			}
			return nil
		}

		/// the first occurrence of `needle` in `bytes` at or after `from`.
		private static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
			guard !needle.isEmpty, bytes.count >= needle.count else { return nil }
			var index = max(0, from)
			while index + needle.count <= bytes.count {
				var matched = true
				for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
					matched = false
					break
				}
				if matched { return index }
				index += 1
			}
			return nil
		}

		/// the first occurrence of `needle` in `tag` that stands as an attribute
		/// name — at the start of the attribute span or right after whitespace.
		private static func findAttribute(_ needle: [UInt8], in tag: [UInt8]) -> Int? {
			var from = 0
			while let hit = find(needle, in: tag, from: from) {
				guard hit > 0 else {
					from = hit + 1
					continue
				}
				let previous = tag[hit - 1]
				if isSpace(previous) { return hit + needle.count }
				from = hit + 1
			}
			return nil
		}

		private static func isSpace(_ byte: UInt8) -> Bool {
			byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
		}

		/// single-pass entity unescape: the five html entities, each decoded
		/// once (`&amp;lt;` becomes `&lt;`, never `<`).
		private static func unescape(_ text: String) -> String {
			var out = ""
			out.reserveCapacity(text.count)
			var index = text.startIndex
			while index < text.endIndex {
				let rest = text[index...]
				if rest.hasPrefix("&quot;") {
					out.append("\"")
					index = text.index(index, offsetBy: 6)
				} else if rest.hasPrefix("&#39;") {
					out.append("'")
					index = text.index(index, offsetBy: 5)
				} else if rest.hasPrefix("&lt;") {
					out.append("<")
					index = text.index(index, offsetBy: 4)
				} else if rest.hasPrefix("&gt;") {
					out.append(">")
					index = text.index(index, offsetBy: 4)
				} else if rest.hasPrefix("&amp;") {
					out.append("&")
					index = text.index(index, offsetBy: 5)
				} else {
					out.append(text[index])
					index = text.index(after: index)
				}
			}
			return out
		}
	}

	/// the honest answer when a diff cannot be expressed as a patch: never a
	/// silent full-page reload. logs the session and the reason, then answers a
	/// document load at `url`.
	func fullPageFallback(session: RenderSessionID, url: String, reason: String) -> WSOutgoing {
		logger.warning("WebUIServer: full-page reload for session '\(session.rawValue)': \(reason)")
		return .redirect(url: url, replace: true)
	}
}
