import Logging
import NIOCore
import NIOHTTP1
import WebUI
import WebUIWire

// MARK: - DocumentHeadEnvelope (W1-3)

/// the capability/CSP/shard envelope a rendered document's `<head>` declares.
///
/// a WS `navigate` is an in-place region morph, valid only while the target
/// page's head envelope is one the booted document already satisfies. the
/// server records the envelope of each session's initial HTTP page render and
/// compares the navigate target's against it.
package struct DocumentHeadEnvelope: Sendable, Equatable {
	package let capabilities: Set<String>
	package let clientShardURL: String?
	package let allowsWasm: Bool

	package init(capabilities: Set<String>, clientShardURL: String?, allowsWasm: Bool) {
		self.capabilities = capabilities
		self.clientShardURL = clientShardURL
		self.allowsWasm = allowsWasm
	}

	/// deterministic byte scan over `<head>…</head>` of rendered HTML:
	/// - reads `webui-config` meta JSON `"capabilities":[...]`
	/// - reads `<script src="/__assets/client.<tag>.js" data-webui-client>`
	/// - checks the `Content-Security-Policy` meta for `'wasm-unsafe-eval'`
	package static func parse(fromHTML html: String) -> DocumentHeadEnvelope {
		let bytes = headBytes(Array(html.utf8))
		return DocumentHeadEnvelope(
			capabilities: configCapabilities(in: bytes),
			clientShardURL: clientShardURL(in: bytes),
			allowsWasm: Runner.ContentSecurityPolicyEcho
				.headerValue(inHTML: html)?
				.contains("'wasm-unsafe-eval'") ?? false
		)
	}

	/// whether a document that booted with this envelope can morph in place
	/// to a page whose head declares `target` without a fresh document load.
	package func satisfies(_ target: DocumentHeadEnvelope) -> Bool {
		if target.allowsWasm && !allowsWasm { return false }
		if !target.capabilities.isSubset(of: capabilities) { return false }
		if let targetShard = target.clientShardURL, targetShard != clientShardURL { return false }
		return true
	}

	// MARK: - the byte scan

	/// the bytes between `<head>` and `</head>`, or the whole document when
	/// either tag is absent.
	private static func headBytes(_ bytes: [UInt8]) -> [UInt8] {
		guard let open = findBytes(Array("<head".utf8), in: bytes),
			let close = findBytes(Array("</head>".utf8), in: bytes, from: open)
		else { return bytes }
		return Array(bytes[open..<close])
	}

	/// the unescaped json the `webui-config` meta carries, or nil when the
	/// head carries no such meta.
	private static func configJSON(in bytes: [UInt8]) -> String? {
		var index = 0
		while let tag = readTag(name: Array("<meta".utf8), in: bytes, from: &index) {
			guard findAttributeIndex(Array("name=\"webui-config\"".utf8), in: tag) != nil else { continue }
			guard let valueStart = findAttributeIndex(Array("content=\"".utf8), in: tag) else { continue }
			var valueEnd = valueStart
			while valueEnd < tag.count, tag[valueEnd] != 0x22 { valueEnd += 1 }
			guard valueEnd < tag.count else { continue }
			let raw = String(decoding: tag[valueStart..<valueEnd], as: UTF8.self)
			return Runner.ContentSecurityPolicyEcho.unescape(raw)
		}
		return nil
	}

	/// the capability names `webui-config`'s `"capabilities":[…]` array lists.
	private static func configCapabilities(in bytes: [UInt8]) -> Set<String> {
		guard let json = configJSON(in: bytes),
			let key = json.range(of: "\"capabilities\":")
		else { return [] }
		var index = key.upperBound
		while index < json.endIndex, json[index].isWhitespace { index = json.index(after: index) }
		guard index < json.endIndex, json[index] == "[" else { return [] }
		index = json.index(after: index)
		var result: Set<String> = []
		while index < json.endIndex {
			let character = json[index]
			if character == "]" { break }
			guard character == "\"" else {
				index = json.index(after: index)
				continue
			}
			index = json.index(after: index)
			var name = ""
			var closed = false
			while index < json.endIndex {
				let byte = json[index]
				if byte == "\\" {
					let next = json.index(after: index)
					if next < json.endIndex {
						name.append(json[next])
						index = json.index(after: next)
					} else {
						index = next
					}
					continue
				}
				if byte == "\"" {
					index = json.index(after: index)
					closed = true
					break
				}
				name.append(byte)
				index = json.index(after: index)
			}
			if closed, !name.isEmpty { result.insert(name) }
		}
		return result
	}

	/// the `src` of the first `<script … data-webui-client>` tag in `bytes`,
	/// or nil when the document links no feature shard.
	private static func clientShardURL(in bytes: [UInt8]) -> String? {
		var index = 0
		while let tag = readTag(name: Array("<script".utf8), in: bytes, from: &index) {
			guard findAttributeIndex(Array("data-webui-client".utf8), in: tag) != nil else { continue }
			guard let valueStart = findAttributeIndex(Array("src=\"".utf8), in: tag) else { continue }
			var valueEnd = valueStart
			while valueEnd < tag.count, tag[valueEnd] != 0x22 { valueEnd += 1 }
			guard valueEnd < tag.count else { continue }
			let raw = String(decoding: tag[valueStart..<valueEnd], as: UTF8.self)
			return raw.isEmpty ? nil : raw
		}
		return nil
	}

	/// the attribute bytes of the next `<name …>` tag at or after `index`,
	/// advancing `index` past its closing `>`; a quoted `>` stays in the tag.
	private static func readTag(
		name: [UInt8], in bytes: [UInt8], from index: inout Int
	) -> [UInt8]? {
		while let start = findBytes(name, in: bytes, from: index) {
			let nameEnd = start + name.count
			guard nameEnd < bytes.count, isSpaceByte(bytes[nameEnd]) else {
				index = nameEnd
				continue
			}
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
			guard let tagEnd else { index = bytes.count; return nil }
			index = tagEnd + 1
			return Array(bytes[nameEnd..<tagEnd])
		}
		return nil
	}

	/// the first occurrence of `needle` in `bytes` at or after `from`.
	private static func findBytes(_ needle: [UInt8], in bytes: [UInt8], from: Int = 0) -> Int? {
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
	/// name — at the start of the attribute span or right after whitespace —
	/// plus the needle's length so a caller reads the value after it.
	private static func findAttributeIndex(_ needle: [UInt8], in tag: [UInt8]) -> Int? {
		var from = 0
		while let hit = findBytes(needle, in: tag, from: from) {
			if hit > 0, isSpaceByte(tag[hit - 1]) { return hit + needle.count }
			from = hit + 1
		}
		return nil
	}

	private static func isSpaceByte(_ byte: UInt8) -> Bool {
		byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
	}
}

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
		static func unescape(_ text: String) -> String {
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
