import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// hard red reproducer for `split-view-narrow-collapse`.
//
// at `bb63333` `WebUISplitView` has no narrow-viewport collapse and spells its
// split-* attributes as raw literals instead of generated `ClientAttribute`
// tokens:
//
// - the shipped sheet carries `.split-view__pane--leading { flex: 0 0
//   calc(var(--split-ratio) * 1%) }`, `.split-view__pane--trailing { flex: 1 1
//   0 }` and the `.split-view__sash` bar, and no `@media` block anywhere in
//   `design-system.css:9583-9654` mentions `.split-view`. at 375px the
//   horizontal split still reserves the trailing pane and the sash gutter, so
//   the shell collapses instead of the second pane receding.
// - `WebUISplitView.body` (`Sources/WebUIDesignSystem/WebUISplitView.swift`)
//   writes `data-split-pane`, `data-split-orientation`, `data-split-ratio`,
//   `data-split-default`, `data-split-min`, `data-split-max`, `data-split-
//   storage`, `data-split-grip`, `data-split-collapse` as literal strings. the
//   generated `ClientAttribute` tokens do not exist at base, so the shape gap
//   is pinned on the source spelling (the emitted bytes are identical before
//   and after, per `contracts/C4-ratified.md` §2.9).
//
// the wave 2 css slice (`W2-I23`: `@media (max-width: 40rem)` block on
// `.split-view--horizontal`) and the wave 3 swift slice (`W3-I12`: generated
// `ClientAttribute` tokens, attribute order and values unchanged) turn these
// green.

private struct R40CSSBlock {
	let prelude: String
	let body: String
}

private func r40Trimmed(_ text: String) -> String {
	var start = text.startIndex
	var end = text.endIndex
	while start < end, text[start].isWhitespace { start = text.index(after: start) }
	while end > start {
		let before = text.index(before: end)
		if text[before].isWhitespace { end = before } else { break }
	}
	return String(text[start..<end])
}

/// whitespace runs folded to one space, so `display: none` and `flex: 1 1 100%`
/// keep their token spacing regardless of formatting.
private func r40Collapsed(_ text: String) -> String {
	text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// all whitespace removed, for selector matching.
private func r40Compact(_ text: String) -> String {
	String(text.filter { !$0.isWhitespace })
}

private func r40StrippedCSSComments(_ css: String) -> String {
	var result = ""
	var index = css.startIndex
	var inComment = false
	var previous: Character = " "
	while index < css.endIndex {
		let character = css[index]
		if inComment {
			if previous == "*" && character == "/" {
				inComment = false
				previous = " "
			} else {
				previous = character
			}
			index = css.index(after: index)
			continue
		}
		if previous == "/" && character == "*" {
			inComment = true
			result.removeLast()
			previous = " "
			index = css.index(after: index)
			continue
		}
		result.append(character)
		previous = character
		index = css.index(after: index)
	}
	return result
}

/// the rule blocks at one nesting level: prelude (selector or at-rule header)
/// paired with the text between its braces.
private func r40CSSBlocks(_ css: String) -> [R40CSSBlock] {
	var blocks: [R40CSSBlock] = []
	var index = css.startIndex
	var preludeStart = css.startIndex
	var depth = 0
	var bodyStart: String.Index?
	var prelude = ""
	while index < css.endIndex {
		let character = css[index]
		if character == "{" {
			if depth == 0 {
				prelude = r40Trimmed(String(css[preludeStart..<index]))
				bodyStart = css.index(after: index)
				depth = 1
			} else {
				depth += 1
			}
		} else if character == "}" {
			if depth == 1, let start = bodyStart {
				blocks.append(R40CSSBlock(prelude: prelude, body: String(css[start..<index])))
				depth = 0
				bodyStart = nil
				preludeStart = css.index(after: index)
			} else if depth > 1 {
				depth -= 1
			}
		} else if character == ";", depth == 0 {
			preludeStart = css.index(after: index)
		}
		index = css.index(after: index)
	}
	return blocks
}

/// every rule block at any depth, descending through at-rule blocks (the shipped
/// sheet wraps its rules in `@layer webui { … }`).
private func r40AllBlocks(_ css: String) -> [R40CSSBlock] {
	var all: [R40CSSBlock] = []
	for block in r40CSSBlocks(css) {
		all.append(block)
		if block.prelude.hasPrefix("@") {
			all.append(contentsOf: r40AllBlocks(block.body))
		}
	}
	return all
}

/// the pixel width of an `@media (max-width: …)` prelude, or nil for any other
/// at-rule or condition shape.
private func r40MaxWidthPixels(_ prelude: String) -> Double? {
	let compact = r40Compact(prelude).lowercased()
	guard compact.hasPrefix("@media"), let marker = compact.range(of: "max-width:") else { return nil }
	let rest = compact[marker.upperBound...]
	var digits = ""
	var unit = ""
	for character in rest {
		if character.isNumber {
			digits.append(character)
		} else if character == ".", !digits.isEmpty {
			digits.append(character)
		} else if character.isLetter {
			unit.append(character)
		} else {
			break
		}
	}
	guard let value = Double(digits) else { return nil }
	switch unit {
	case "rem", "em": return value * 16
	case "px": return value
	default: return nil
	}
}

private func r40Declarations(in body: String) -> [String: String] {
	var result: [String: String] = [:]
	for part in r40Collapsed(body).split(separator: ";") {
		let piece = r40Trimmed(String(part))
		guard let colon = piece.firstIndex(of: ":") else { continue }
		let key = r40Trimmed(String(piece[..<colon])).lowercased()
		let value = r40Trimmed(String(piece[piece.index(after: colon)...]))
		if !key.isEmpty { result[key] = value }
	}
	return result
}

/// leaf selector rules that live inside an `@media (max-width: …)` block whose
/// breakpoint is at or below the contract's `40rem` (640px) narrow width.
private func r40NarrowRules(_ css: String) -> [R40CSSBlock] {
	var rules: [R40CSSBlock] = []
	for block in r40AllBlocks(css) where block.prelude.hasPrefix("@media") {
		guard let width = r40MaxWidthPixels(block.prelude), width > 0, width <= 640 else { continue }
		rules.append(contentsOf: r40AllBlocks(block.body).filter { !$0.prelude.hasPrefix("@") })
	}
	return rules
}

/// line comments removed (string literals respected) so doc comments naming
/// `data-split-*` do not read as code spelling.
private func r40StrippingSwiftLineComments(_ source: String) -> String {
	var output: [String] = []
	for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
		var quote: Character?
		var escaped = false
		var cut: String.Index?
		var index = line.startIndex
		while index < line.endIndex {
			let character = line[index]
			if let active = quote {
				if escaped {
					escaped = false
				} else if character == "\\" {
					escaped = true
				} else if character == active {
					quote = nil
				}
			} else if character == "\"" {
				quote = character
			} else if character == "/" {
				let next = line.index(after: index)
				if next < line.endIndex, line[next] == "/" {
					cut = index
					break
				}
			}
			index = line.index(after: index)
		}
		if let cut {
			output.append(String(line[..<cut]))
		} else {
			output.append(String(line))
		}
	}
	return output.joined(separator: "\n")
}

@Suite("HardeningRedR40Tests")
struct HardeningRedR40Tests {

	private static let splitViewSource = "Sources/WebUIDesignSystem/WebUISplitView.swift"

	@Test("the shipped sheet collapses a horizontal split view at a narrow viewport")
	func shippedSheetCollapsesHorizontalSplitViewAtNarrowWidth() {
		// the collapse selectors must address what the component actually emits.
		let html = WebUISplitView(ratio: 0.4) { Text("lead") } trailing: { Text("trail") }.markup.html
		#expect(html.contains("split-view--horizontal"), "WebUISplitView did not emit split-view--horizontal: \(html)")
		#expect(html.contains("split-view__sash"), "WebUISplitView did not emit split-view__sash: \(html)")
		#expect(html.contains("split-view__pane--leading"), "WebUISplitView did not emit split-view__pane--leading: \(html)")
		#expect(html.contains("split-view__pane--trailing"), "WebUISplitView did not emit split-view__pane--trailing: \(html)")

		let css = r40StrippedCSSComments(WebUIAssets.css)
		let narrow = r40NarrowRules(css)

		let sashHidden = narrow.contains { rule in
			let selector = r40Compact(rule.prelude)
			return selector.contains(".split-view--horizontal")
				&& selector.contains(".split-view__sash")
				&& r40Declarations(in: rule.body)["display"] == "none"
		}
		#expect(
			sashHidden,
			"the shipped sheet has no @media (max-width: 40rem) rule hiding .split-view--horizontal > .split-view__sash; the sash gutter still consumes width at a narrow viewport (`design-system.css:9583-9654` has no split-view media block)"
		)

		let trailingHidden = narrow.contains { rule in
			let selector = r40Compact(rule.prelude)
			return selector.contains(".split-view--horizontal")
				&& selector.contains(".split-view__pane--trailing")
				&& r40Declarations(in: rule.body)["display"] == "none"
		}
		#expect(
			trailingHidden,
			"the shipped sheet has no @media (max-width: 40rem) rule hiding .split-view--horizontal > .split-view__pane--trailing; the trailing pane stays in flow and squeezes the leading pane at a narrow viewport"
		)

		let leadingSpansFullWidth = narrow.contains { rule in
			let selector = r40Compact(rule.prelude)
			return selector.contains(".split-view--horizontal")
				&& selector.contains(".split-view__pane--leading")
				&& r40Declarations(in: rule.body)["flex"] == "1 1 100%"
		}
		#expect(
			leadingSpansFullWidth,
			"the shipped sheet has no @media (max-width: 40rem) rule giving .split-view--horizontal > .split-view__pane--leading `flex: 1 1 100%`; the leading pane keeps its ratio-sized basis after the trailing pane collapses"
		)
	}

	@Test("WebUISplitView spells its split-* attributes with generated ClientAttribute tokens")
	func splitViewUsesGeneratedClientAttributeTokens() throws {
		let url = FrozenSurface.packageRoot().appendingPathComponent(Self.splitViewSource)
		let source = try String(contentsOf: url, encoding: .utf8)
		let code = r40StrippingSwiftLineComments(source)

		let rawSpellings = [
			".data(name: \"split-",
			".behavior(name: \"data-split-",
		].filter { code.contains($0) }
		#expect(
			rawSpellings.isEmpty,
			"\(Self.splitViewSource) still spells split-* attribute names as raw literals (\(rawSpellings.joined(separator: ", "))); the generated ClientAttribute tokens exist in WebUIWire and the body should use them (`contracts/C4-ratified.md` §2.9)"
		)

		let tokens = [
			"splitPane", "splitOrientation", "splitRatio", "splitDefault",
			"splitMin", "splitMax", "splitStorage", "splitGrip", "splitCollapse",
		]
		let missing = tokens.filter { !code.contains("ClientAttribute." + $0) }
		#expect(
			missing.isEmpty,
			"\(Self.splitViewSource) does not reference the generated ClientAttribute tokens: \(missing.map { "ClientAttribute." + $0 }.joined(separator: ", "))"
		)
	}
}
