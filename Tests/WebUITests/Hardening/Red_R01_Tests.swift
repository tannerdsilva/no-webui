import Testing
import WebUI
import WebUIDesignSystem

// hard red reproducer for `system-dark-prefers-color-scheme`.
//
// the engine writes `data-theme="system"` verbatim and never resolves it
// (`webui-engine.js` `reflect()`), so the stylesheet has to be the thing that
// turns an os dark preference into dark tokens. at `bb63333` the shipped
// `design-system.css` keys its dark tokens only on `[data-theme="dark"]` and
// carries no `@media (prefers-color-scheme: dark)` pass, and
// `WebUITheme.stylesheet(scope: .root)` emits only an unqualified `:root`
// inside the media query. these tests stay green only when both paths resolve
// system dark through css alone.

private struct CSSBlock {
	let prelude: String
	let body: String
}

private func trimmed(_ text: String) -> String {
	var start = text.startIndex
	var end = text.endIndex
	while start < end, text[start].isWhitespace { start = text.index(after: start) }
	while end > start {
		let before = text.index(before: end)
		if text[before].isWhitespace { end = before } else { break }
	}
	return String(text[start..<end])
}

private func compact(_ text: String) -> String {
	String(text.filter { !$0.isWhitespace })
}

private func strippedOfCSSComments(_ css: String) -> String {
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

/// the rule blocks at one nesting level: prelude (selector or at-rule header) paired
/// with the text between its braces.
private func topLevelBlocks(_ css: String) -> [CSSBlock] {
	var blocks: [CSSBlock] = []
	var index = css.startIndex
	var preludeStart = css.startIndex
	var depth = 0
	var bodyStart: String.Index?
	var prelude = ""
	while index < css.endIndex {
		let character = css[index]
		if character == "{" {
			if depth == 0 {
				prelude = trimmed(String(css[preludeStart..<index]))
				bodyStart = css.index(after: index)
				depth = 1
			} else {
				depth += 1
			}
		} else if character == "}" {
			if depth == 1, let start = bodyStart {
				blocks.append(CSSBlock(prelude: prelude, body: String(css[start..<index])))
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
/// sheet wraps its rules in `@layer webui { … }`). plain selector blocks are leaves.
private func nestedBlocks(_ css: String) -> [CSSBlock] {
	var all: [CSSBlock] = []
	for block in topLevelBlocks(css) {
		all.append(block)
		if block.prelude.hasPrefix("@") {
			all.append(contentsOf: nestedBlocks(block.body))
		}
	}
	return all
}

private func declarationValue(_ name: String, in body: String) -> String? {
	guard let range = body.range(of: name + ":") else { return nil }
	let rest = body[range.upperBound...]
	let end = rest.firstIndex(of: ";") ?? rest.endIndex
	return trimmed(String(rest[..<end]))
}

private let darkMediaPrelude = "@media(prefers-color-scheme:dark)"
private let darkRootSelector = #":root[data-theme="dark"]"#
private let systemDarkSelector = #":root:not([data-theme="light"])"#

private func isDarkMedia(_ prelude: String) -> Bool {
	compact(prelude) == darkMediaPrelude
}

private let reproducerBasePalette = ThemePalette(tokens: [
	.colorBg: "#FFFFFF",
	.colorText: "#111111",
])
private let reproducerDarkPalette = ThemePalette(tokens: [
	.colorBg: "#101014",
	.colorText: "#F2F2F2",
])

@Suite("HardeningRedR01Tests")
struct HardeningRedR01Tests {

	@Test("the shipped sheet resolves data-theme=\"system\" dark through pure css media")
	func shippedSheetResolvesSystemDark() {
		// the shipped bytes are the served sheet: the working file authors the
		// `[data-theme="dark"]` rules only and the build derives this media pass from
		// them (`WebUIWire.expandDarkThemeRules`), so the pass is proven where a
		// client meets it.
		let css = strippedOfCSSComments(DesignSystemAssets.minifiedCss)
		let blocks = nestedBlocks(css)

		let darkRootRules = blocks.filter { compact($0.prelude) == darkRootSelector }
		let darkRoot = darkRootRules.first { declarationValue("--color-bg", in: $0.body) != nil }
		#expect(darkRoot != nil, "expected a :root[data-theme=\"dark\"] token block declaring --color-bg in the shipped sheet, found \(darkRootRules.count) dark root blocks")
		guard let darkRoot, let darkBackground = declarationValue("--color-bg", in: darkRoot.body) else { return }

		let darkMediaBlocks = blocks.filter { isDarkMedia($0.prelude) }
		#expect(darkMediaBlocks.count == 1, "the shipped sheet has \(darkMediaBlocks.count) '@media (prefers-color-scheme: dark)' blocks; a client on data-theme=\"system\" with an os dark preference stays on the light :root tokens")
		guard let media = darkMediaBlocks.first else { return }

		let systemRules = topLevelBlocks(media.body).filter { compact($0.prelude) == systemDarkSelector }
		#expect(systemRules.count == 1, "the shipped sheet's prefers-color-scheme: dark pass has \(systemRules.count) ':root:not([data-theme=\"light\"])' rules, so data-theme=\"system\" never resolves to dark")
		guard let systemRule = systemRules.first else { return }

		#expect(declarationValue("--color-bg", in: systemRule.body) == darkBackground,
			"the system-dark rule must carry the same --color-bg as the explicit dark rule (\(darkBackground))")
	}

	@Test("WebUITheme.stylesheet(scope: .root) keys system dark on :root:not([data-theme=\"light\"])")
	func themeRootScopeResolvesSystemDark() {
		let css = WebUITheme(palette: reproducerBasePalette, dark: reproducerDarkPalette).stylesheet(scope: .root)
		let blocks = nestedBlocks(css)

		let darkMediaBlocks = blocks.filter { isDarkMedia($0.prelude) }
		#expect(darkMediaBlocks.count == 1, "expected one '@media (prefers-color-scheme: dark)' block, found \(darkMediaBlocks.count)")
		guard let media = darkMediaBlocks.first else { return }

		let innerRules = topLevelBlocks(media.body)
		let systemRules = innerRules.filter { compact($0.prelude) == systemDarkSelector }
		#expect(systemRules.count == 1, "the .root prefers-color-scheme: dark pass targets \(innerRules.map(\.prelude)) instead of ':root:not([data-theme=\"light\"])', so data-theme=\"system\" is not resolved cleanly against a forced light theme")
		guard let systemRule = systemRules.first,
			let mediaBackground = declarationValue("--color-bg", in: systemRule.body) else { return }

		let darkRootRules = blocks.filter { compact($0.prelude) == darkRootSelector }
		#expect(darkRootRules.count == 1, "the .root stylesheet emits \(darkRootRules.count) ':root[data-theme=\"dark\"]' blocks: an explicit dark choice cannot override an os light preference")
		guard let darkRoot = darkRootRules.first,
			let darkBackground = declarationValue("--color-bg", in: darkRoot.body) else { return }

		#expect(mediaBackground == darkBackground,
			"the system-dark media rule must carry the dark palette (\(darkBackground)), got \(mediaBackground)")
	}
}
