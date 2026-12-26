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
// the kernel's fragment apply path hoists the fallback link out of the
// fragment into `document.head` (``designer/assets/webui-kernel.js``), so the
// link lives in the head and no later patch to the region can strip it: the
// browser keeps the full sheet for the rest of the session. the server inserts
// the link as the fragment root's first child because the fragment root is the
// region; the head placement is the kernel's.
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
	/// order. a link past `</head>`, in `<body>`, or past `</html>` is body
	/// markup and is not read.
	///
	/// the pass is ``HTMLTagScanner`` — the same tag grammar a browser opens
	/// elements with: tag and attribute names compare ascii case-insensitively,
	/// attribute values may be double-quoted, single-quoted or unquoted with
	/// optional whitespace around `=`, `rel` is a whitespace-separated token
	/// list that must contain `stylesheet`, and comments, raw-text element
	/// content (`script`, `style`, `textarea`, `title`) and `<template>`
	/// content carry no element, so a literal `<link>` in their text is not a
	/// sheet link.
	static func stylesheetURLs(in markup: String) -> [String] {
		var urls: [String] = []
		var scanner = HTMLTagScanner(markup)
		while let tag = scanner.next() {
			if tag.isClose {
				// the head ends at its close tag: nothing past it is a sheet
				// link, and a document that closes the root (or never closes
				// the head and opens a body) has no earlier head link to read.
				if tag.name == headName || tag.name == htmlName { break }
				continue
			}
			if tag.name == bodyName { break }
			guard tag.name == linkName else { continue }
			guard let rel = scanner.value(of: "rel", in: tag),
				relAllowsStylesheet(rel),
				let href = scanner.value(of: "href", in: tag)
			else { continue }
			urls.append(href)
		}
		return urls
	}

	/// whether a `rel` attribute value names `stylesheet` — the browser reads
	/// `rel` as an ascii-case-insensitive whitespace-separated token list, so
	/// `" stylesheet "` and `"stylesheet preload"` both link the sheet.
	static func relAllowsStylesheet(_ value: String) -> Bool {
		for token in value.split(whereSeparator: { character in
			character == " " || character == "\t" || character == "\n" || character == "\r"
				|| character == "\u{0C}"
		}) {
			if token.lowercased() == "stylesheet" { return true }
		}
		return false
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
		missClasses(HTMLClassValidator.classes(in: html), shard: shard, full: full)
	}

	/// the classes a fragment applies: its html's class attributes plus the
	/// classes an op payload names without markup — `setAttr(name: "class",
	/// value:)` split on whitespace and `toggleClass(name:)` when the op is not
	/// removing the class (`force == false`).
	static func classes(in fragment: FragmentUpdate) -> Set<String> {
		var classes = HTMLClassValidator.classes(in: fragment.html)
		switch fragment.op {
		case .setAttr:
			if let name = fragment.name, name.lowercased() == "class", let value = fragment.value {
				for token in value.split(whereSeparator: { character in
					character == " " || character == "\t" || character == "\n" || character == "\r"
						|| character == "\u{0B}" || character == "\u{0C}"
				}) {
					classes.insert(String(token))
				}
			}
		case .toggleClass:
			if let name = fragment.name, !name.isEmpty, fragment.force != false {
				classes.insert(name)
			}
		default:
			break
		}
		return classes
	}

	/// the miss set of one fragment: every class it applies that `shard` cannot
	/// style but the full sheet can.
	static func missedClasses(
		in fragment: FragmentUpdate,
		shard: DesignSystemAssets.Sheet,
		full: DesignSystemAssets.Sheet = DesignSystemAssets.fullSheet
	) -> Set<String> {
		missClasses(classes(in: fragment), shard: shard, full: full)
	}

	private static func missClasses(
		_ classes: Set<String>, shard: DesignSystemAssets.Sheet, full: DesignSystemAssets.Sheet
	) -> Set<String> {
		classes.subtracting(shard.classes).intersection(full.classes)
	}

	/// what guarding one frame's fragments decided.
	struct Outcome: Sendable, Equatable {
		/// the fragments to put on the wire. the miss's html carries the
		/// fallback link when ``sendsFallback`` is true; a miss carried by a
		/// class op (no html to carry it) adds one `.append` companion
		/// fragment whose html is the link — the kernel's apply path hoists a
		/// fallback link to the document head. every other fragment is
		/// byte-identical to the input.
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
		guardFragments(
			fragments,
			precomputedClasses: fragments.map(classes(in:)),
			shard: shard,
			full: full,
			fallbackSent: fallbackSent
		)
	}

	/// guard one frame's fragments with each fragment's class set already
	/// scanned — the same decision as ``guardFragments(_:shard:full:fallbackSent:)``
	/// with the HTML scan done once by the caller, outside any lock, so a
	/// broadcast fan-out over many sessions scans each fragment once instead
	/// of once per session.
	///
	/// `precomputedClasses` is parallel to `fragments` (`classes(in:)` per
	/// fragment). a short array falls back to scanning the fragment.
	static func guardFragments(
		_ fragments: [FragmentUpdate],
		precomputedClasses: [Set<String>],
		shard: DesignSystemAssets.Sheet,
		full: DesignSystemAssets.Sheet = DesignSystemAssets.fullSheet,
		fallbackSent: Bool
	) -> Outcome {
		guard !fallbackSent else { return Outcome(fragments: fragments, sendsFallback: false) }
		guard let miss = fragments.indices.first(where: { index in
			let scanned = index < precomputedClasses.count
				? precomputedClasses[index]
				: Self.classes(in: fragments[index])
			return !missClasses(scanned, shard: shard, full: full).isEmpty
		}) else { return Outcome(fragments: fragments, sendsFallback: false) }
		let link = fallbackLink(href: shard.fallbackURL)
		var guarded = fragments
		if appliesHTML(guarded[miss]) {
			guarded[miss] = carrying(miss: guarded[miss], link: link)
		} else {
			// a class op (setAttr/toggleClass) has no html to carry the link:
			// a companion append fragment with the link alone rides the same
			// frame. the kernel hoists the link to document.head and the
			// append then has nothing left to insert — the op is untouched.
			guarded.append(FragmentUpdate.append(id: guarded[miss].id, html: link))
		}
		return Outcome(fragments: guarded, sendsFallback: true)
	}

	/// whether the fragment's link can ride its own html: the ops that apply
	/// markup (replace, morph, append) do; a class op carries no html.
	private static func appliesHTML(_ fragment: FragmentUpdate) -> Bool {
		switch fragment.op {
		case nil, .replace, .morph, .append: return true
		default: return false
		}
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
	private static let bodyName = Array("body".utf8)
	private static let htmlName = Array("html".utf8)

	/// elements that never have a closing tag.
	private static let voidTags: [[UInt8]] = [
		"area", "base", "br", "col", "embed", "hr", "img", "input",
		"link", "meta", "param", "source", "track", "wbr",
	].map { Array($0.utf8) }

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

	/// the first index of `needle` at or after `from`.
	private static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
		guard !needle.isEmpty, from <= bytes.count else { return nil }
		var index = from
		while index + needle.count <= bytes.count {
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
