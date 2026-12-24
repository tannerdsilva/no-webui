import WebUIDesignSystem
import WebUIWire

// MARK: - ShardGuard
//
// the server-side shard guard (D-C5).
//
// a page that links a pruned shard (`.styleSharding(.automatic)`, or a sheet
// declared through `DesignSystemAssets.stylesheetURL(declaring:)`) ships only
// the rules its own render could reach. an interaction can still render a
// class that render did not declare — a branch that appears only after state
// moves. the guard reads every server-side fragment destined for that session
// before it goes on the wire: when a fragment names a class the linked shard
// cannot style but the full sheet can, the fragment carries the full-sheet
// fallback `<link>` once per session, so the browser loads the full sheet and
// the missing rules apply. the full sheet loads asynchronously — the fragment's
// class is unstyled for a frame and lands once the sheet arrives.
//
// the flag is the session's, not the fragment's: once a miss has shipped the
// link the whole full sheet is on its way, so every later miss is already
// covered and no further link is sent. a session records a fresh link (flag
// cleared) when its document is rendered again.
//
// the type is pure: the caller (the server's Runner) owns the per-session state
// and the decision is a function of the fragments, the linked shard and the
// flag.

enum ShardGuard {
	/// the attribute that marks the prepended full-sheet fallback link. no page
	/// markup uses the name, so a test (or a later engine pass) can tell the
	/// guard's link from a page's own `<link>`.
	static let fallbackAttribute = "data-webui-shard-fallback"
	/// the path prefix every framework sheet link carries
	/// (`/__assets/css.<tag>`).
	static let sheetPathPrefix = "/__assets/css."

	// MARK: the fallback link

	/// the full-sheet fallback link for `href`.
	///
	/// `href` is always a sheet's ``DesignSystemAssets/Sheet/fallbackURL`` — the
	/// content-addressed `/__assets/css.<sha256>` path, never host input — so
	/// no character needs escaping.
	static func fallbackLink(href: String) -> String {
		"<link rel=\"stylesheet\" href=\"\(href)\" \(fallbackAttribute)>"
	}

	// MARK: the linked sheet

	/// the pruned shard a rendered document linked, or nil when the document
	/// links the full sheet (or no framework sheet at all).
	///
	/// the input is the document's own bytes — the
	/// `<link rel="stylesheet" href="/__assets/css.<tag>">` the browser
	/// receives, not a render-time flag — so a page that overrode its sheet
	/// through `head:`/`themeStylesheetURL` is read the way the browser reads
	/// it: the first framework sheet link in the `<head>` that names a
	/// registered sheet other than the full sheet. an unknown tag is ignored
	/// (the asset route answers the full sheet for it anyway, so there is
	/// nothing to guard).
	static func linkedShard(in markup: String) -> DesignSystemAssets.Sheet? {
		for href in stylesheetURLs(in: markup) {
			guard href.hasPrefix(sheetPathPrefix) else { continue }
			let tag = String(href.dropFirst(sheetPathPrefix.count))
			guard tag != DesignSystemAssets.fullSheet.tag,
				let sheet = DesignSystemAssets.sheet(tag: tag)
			else { continue }
			return sheet
		}
		return nil
	}

	/// every stylesheet link's `href` in the document's `<head>`, in document
	/// order. a link past `</head>` is body markup and is not read.
	///
	/// a single quote-aware byte pass: tag names and the `rel` value compare
	/// ascii case-insensitively, attribute values may be double- or
	/// single-quoted, comments and declarations carry no element.
	static func stylesheetURLs(in markup: String) -> [String] {
		let bytes = Array(markup.utf8)
		var urls: [String] = []
		var index = 0
		while index < bytes.count {
			guard bytes[index] == lt else { index += 1; continue }
			let afterAngle = index + 1
			guard afterAngle < bytes.count else { break }
			// a comment carries no element
			if bytes[afterAngle] == bang, afterAngle + 2 < bytes.count,
				bytes[afterAngle + 1] == dash, bytes[afterAngle + 2] == dash
			{
				guard let close = find([dash, dash, gt], in: bytes, from: afterAngle + 3) else { break }
				index = close + 3
				continue
			}
			// a declaration or processing instruction carries no element
			if bytes[afterAngle] == bang || bytes[afterAngle] == question {
				guard let close = tagEnd(in: bytes, from: afterAngle) else { break }
				index = close
				continue
			}
			let isClose = bytes[afterAngle] == slash
			let nameStart = isClose ? afterAngle + 1 : afterAngle
			var nameEnd = nameStart
			while nameEnd < bytes.count, !isSpace(bytes[nameEnd]), bytes[nameEnd] != gt,
				bytes[nameEnd] != slash
			{
				nameEnd += 1
			}
			guard nameEnd > nameStart, let close = tagEnd(in: bytes, from: nameEnd) else {
				index += 1
				continue
			}
			// the head ends at its close tag: nothing past it is a sheet link.
			if isClose {
				if equals(bytes, nameStart..<nameEnd, headName) { break }
				index = close
				continue
			}
			if equals(bytes, nameStart..<nameEnd, linkName) {
				// the tag's interior: after the name, before the closing `>`.
				let interior = nameEnd..<(close - 1)
				if let rel = attributeValue(named: relName, in: bytes, tag: interior),
					rel.lowercased() == "stylesheet",
					let href = attributeValue(named: hrefName, in: bytes, tag: interior)
				{
					urls.append(href)
				}
			}
			index = close
		}
		return urls
	}

	// MARK: the miss

	/// the classes in a fragment that the linked `shard` cannot style but the
	/// full sheet can — the miss set.
	///
	/// the class vocabulary is the markup scanner (`HTMLClassValidator`, the
	/// same `class="…"` byte scan the document's own sheet declaration reads),
	/// compared against `Sheet.classes` (the pruner's selector vocabulary). a
	/// class the full sheet does not style either is not a miss: the full sheet
	/// would not help it, so no fallback is sent for it.
	static func missedClasses(
		in html: String,
		shard: DesignSystemAssets.Sheet,
		full: DesignSystemAssets.Sheet = DesignSystemAssets.fullSheet
	) -> Set<String> {
		HTMLClassValidator.classes(in: html)
			.subtracting(shard.classes)
			.intersection(full.classes)
	}

	/// what guarding one frame's fragments decided.
	struct Outcome: Sendable, Equatable {
		/// the fragments to put on the wire. the miss's html carries the
		/// fallback link when ``sendsFallback`` is true; every other fragment
		/// is byte-identical to the input.
		let fragments: [FragmentUpdate]
		/// true when the fallback link was added, so the caller marks the
		/// session's flag.
		let sendsFallback: Bool
	}

	/// guard one frame's fragments against the linked shard.
	///
	/// `fallbackSent` is the session's flag: once a miss has shipped the link
	/// every later fragment is already covered by the full sheet, so the
	/// fragments pass through byte-identical. the first fragment with a miss
	/// carries the link; a frame whose classes are all covered (or all unknown)
	/// carries none and leaves the flag for a later frame.
	static func guardFragments(
		_ fragments: [FragmentUpdate],
		shard: DesignSystemAssets.Sheet,
		full: DesignSystemAssets.Sheet = DesignSystemAssets.fullSheet,
		fallbackSent: Bool
	) -> Outcome {
		guard !fallbackSent else { return Outcome(fragments: fragments, sendsFallback: false) }
		guard let miss = fragments.firstIndex(where: {
			!missedClasses(in: $0.html, shard: shard, full: full).isEmpty
		}) else { return Outcome(fragments: fragments, sendsFallback: false) }
		var guarded = fragments
		guarded[miss] = carrying(miss: guarded[miss], link: fallbackLink(href: shard.fallbackURL))
		return Outcome(fragments: guarded, sendsFallback: true)
	}

	/// the fragment with `link` as the first child of its root element.
	///
	/// the engine replaces a region with the fragment's first element child and
	/// re-stamps the region id on that root when it lacks one, so the link
	/// rides INSIDE the root rather than before it: a sibling link would become
	/// the replacement root, take the region id, and leave the region
	/// unaddressable for every later patch. a void or self-closing root cannot
	/// hold a child, so the link follows it.
	static func carrying(miss fragment: FragmentUpdate, link: String) -> FragmentUpdate {
		let html = inserting(link: link, intoFragmentHTML: fragment.html)
		return FragmentUpdate(
			id: fragment.id,
			html: html,
			transition: fragment.transition,
			op: fragment.op,
			text: fragment.text,
			before: fragment.before,
			name: fragment.name,
			value: fragment.value,
			force: fragment.force,
			order: fragment.order
		)
	}

	/// insert `link` as the first child of the fragment's root element (or
	/// after a void/self-closing root, or before the bytes when the html carries
	/// no element at all).
	static func inserting(link: String, intoFragmentHTML html: String) -> String {
		let bytes = Array(html.utf8)
		guard let root = rootOpeningTag(in: bytes) else { return link + html }
		let cut = root.void ? bytes.count : root.end
		return String(decoding: bytes[0..<cut], as: UTF8.self) + link
			+ String(decoding: bytes[cut...], as: UTF8.self)
	}

	/// where the fragment's root element's opening tag ends (the byte offset
	/// just past its `>`), and whether that element can hold children — a void
	/// tag or a self-closing `/`-ended one cannot. nil when the markup carries
	/// no opening element tag before any text (or opens with a close tag).
	static func rootOpeningTag(in bytes: [UInt8]) -> (end: Int, void: Bool)? {
		var index = 0
		while index < bytes.count {
			guard bytes[index] == lt, index + 1 < bytes.count else { index += 1; continue }
			let afterAngle = index + 1
			// a comment carries no element
			if bytes[afterAngle] == bang, afterAngle + 2 < bytes.count,
				bytes[afterAngle + 1] == dash, bytes[afterAngle + 2] == dash
			{
				guard let close = find([dash, dash, gt], in: bytes, from: afterAngle + 3) else { return nil }
				index = close + 3
				continue
			}
			if bytes[afterAngle] == bang || bytes[afterAngle] == question {
				guard let close = tagEnd(in: bytes, from: afterAngle) else { return nil }
				index = close
				continue
			}
			// a leading close tag names no root: the caller falls back to a
			// preceding link.
			guard bytes[afterAngle] != slash else { return nil }
			var nameEnd = afterAngle
			while nameEnd < bytes.count, !isSpace(bytes[nameEnd]), bytes[nameEnd] != gt,
				bytes[nameEnd] != slash
			{
				nameEnd += 1
			}
			guard nameEnd > afterAngle, let end = tagEnd(in: bytes, from: nameEnd) else { return nil }
			let selfClosing = end >= 2 && bytes[end - 2] == slash
			let isVoid = selfClosing || voidTags.contains { equals(bytes, afterAngle..<nameEnd, $0) }
			return (end, isVoid)
		}
		return nil
	}

	// MARK: bytes

	private static let lt = UInt8(ascii: "<")
	private static let gt = UInt8(ascii: ">")
	private static let slash = UInt8(ascii: "/")
	private static let bang = UInt8(ascii: "!")
	private static let question = UInt8(ascii: "?")
	private static let dash = UInt8(ascii: "-")
	private static let quote = UInt8(ascii: "\"")
	private static let apostrophe = UInt8(ascii: "'")

	private static let linkName = Array("link".utf8)
	private static let headName = Array("head".utf8)
	private static let relName = "rel"
	private static let hrefName = "href"

	/// elements that never have a closing tag.
	private static let voidTags: [[UInt8]] = [
		"area", "base", "br", "col", "embed", "hr", "img", "input",
		"link", "meta", "param", "source", "track", "wbr",
	].map { Array($0.utf8) }

	/// the quoted value of attribute `name` in a tag's interior (after the tag
	/// name, before the closing `>`). the match is anchored to an
	/// attribute-name boundary — `<rel="stylesheet"` is not `rel=`.
	private static func attributeValue(
		named name: String, in bytes: [UInt8], tag: Range<Int>
	) -> String? {
		let needle = Array("\(name)=".utf8)
		var from = tag.lowerBound
		while let hit = find(needle, in: bytes, from: from, limit: tag.upperBound) {
			from = hit + 1
			guard hit > tag.lowerBound, isSpace(bytes[hit - 1]) else { continue }
			var valueStart = hit + needle.count
			while valueStart < tag.upperBound, isSpace(bytes[valueStart]) { valueStart += 1 }
			guard valueStart < tag.upperBound,
				bytes[valueStart] == quote || bytes[valueStart] == apostrophe
			else { continue }
			let quoteByte = bytes[valueStart]
			valueStart += 1
			var valueEnd = valueStart
			while valueEnd < tag.upperBound, bytes[valueEnd] != quoteByte { valueEnd += 1 }
			guard valueEnd < tag.upperBound else { return nil }
			return String(decoding: bytes[valueStart..<valueEnd], as: UTF8.self)
		}
		return nil
	}

	/// the byte offset just past the `>` closing the tag whose scan starts at
	/// `from`, respecting quoted attribute values.
	private static func tagEnd(in bytes: [UInt8], from: Int) -> Int? {
		var index = from
		var activeQuote: UInt8?
		while index < bytes.count {
			let byte = bytes[index]
			if let active = activeQuote {
				if byte == active { activeQuote = nil }
			} else if byte == quote || byte == apostrophe {
				activeQuote = byte
			} else if byte == gt {
				return index + 1
			}
			index += 1
		}
		return nil
	}

	/// the first index of `needle` at or after `from`, before `limit`.
	private static func find(
		_ needle: [UInt8], in bytes: [UInt8], from: Int, limit: Int? = nil
	) -> Int? {
		let end = limit ?? bytes.count
		guard !needle.isEmpty, from <= end else { return nil }
		var index = from
		while index + needle.count <= end {
			if bytes[index] == needle[0] {
				var offset = 1
				var matched = true
				while offset < needle.count {
					if bytes[index + offset] != needle[offset] {
						matched = false
						break
					}
					offset += 1
				}
				if matched { return index }
			}
			index += 1
		}
		return nil
	}

	/// true when `bytes[range]` is `tag`, comparing ascii case-insensitively.
	private static func equals(_ bytes: [UInt8], _ range: Range<Int>, _ tag: [UInt8]) -> Bool {
		guard range.count == tag.count, range.upperBound <= bytes.count else { return false }
		var index = range.lowerBound
		var offset = 0
		while offset < tag.count {
			var byte = bytes[index]
			if byte >= 65, byte <= 90 { byte += 32 }
			if byte != tag[offset] { return false }
			index += 1
			offset += 1
		}
		return true
	}

	private static func isSpace(_ byte: UInt8) -> Bool {
		byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d
	}
}
