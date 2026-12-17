import Testing
import WebUI
import WebUIDesignSystem

// hard red reproducer for `lightbox-datasheet-css-drift`.
//
// `WebUILightbox` emits the canonical classes — `lightbox`, `lightbox__stage`,
// `lightbox__img`, `lightbox__toolbar`, `lightbox__tool`, `lightbox__close`,
// `lightbox__counter`, `lightbox__caption` — while the shipped stylesheet
// still carries the legacy `.lightbox__prev` / `.lightbox__next` rules the
// component never emits and an absolutely positioned `.lightbox__close` that
// paints the toolbar's close button in the top-right corner. these tests stay
// red until the sheet drops the dead nav selectors and styles `.lightbox__close`
// as a toolbar tool.

private struct LightboxCSSBlock {
	let prelude: String
	let body: String
}

private func lightboxTrimmed(_ text: String) -> String {
	var start = text.startIndex
	var end = text.endIndex
	while start < end, text[start].isWhitespace { start = text.index(after: start) }
	while end > start {
		let before = text.index(before: end)
		if text[before].isWhitespace { end = before } else { break }
	}
	return String(text[start..<end])
}

private func lightboxCompact(_ text: String) -> String {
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

/// the rule blocks at one nesting level: prelude (selector or at-rule header)
/// paired with the text between its braces.
private func lightboxTopLevelBlocks(_ css: String) -> [LightboxCSSBlock] {
	var blocks: [LightboxCSSBlock] = []
	var index = css.startIndex
	var preludeStart = css.startIndex
	var depth = 0
	var bodyStart: String.Index?
	var prelude = ""
	while index < css.endIndex {
		let character = css[index]
		if character == "{" {
			if depth == 0 {
				prelude = lightboxTrimmed(String(css[preludeStart..<index]))
				bodyStart = css.index(after: index)
				depth = 1
			} else {
				depth += 1
			}
		} else if character == "}" {
			if depth == 1, let start = bodyStart {
				blocks.append(LightboxCSSBlock(prelude: prelude, body: String(css[start..<index])))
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
private func lightboxNestedBlocks(_ css: String) -> [LightboxCSSBlock] {
	var all: [LightboxCSSBlock] = []
	for block in lightboxTopLevelBlocks(css) {
		all.append(block)
		if block.prelude.hasPrefix("@") {
			all.append(contentsOf: lightboxNestedBlocks(block.body))
		}
	}
	return all
}

private func lightboxDeclarationValue(_ name: String, in body: String) -> String? {
	guard let range = body.range(of: name + ":") else { return nil }
	let rest = body[range.upperBound...]
	let end = rest.firstIndex(of: ";") ?? rest.endIndex
	return lightboxTrimmed(String(rest[..<end]))
}

@Suite("HardeningRedR13Tests")
struct HardeningRedR13Tests {

	private static func shippedSheet() -> String {
		strippedOfCSSComments(WebUIAssets.css)
	}

	private static func lightboxHTML() -> String {
		WebUILightbox(image: "/i.png", caption: "Cap", count: "1/3", id: "lb").markup.html
	}

	@Test("the shipped sheet styles the classes WebUILightbox emits and drops dead lightbox__prev/__next selectors")
	func shippedSheetMatchesLightboxMarkup() {
		let html = Self.lightboxHTML()
		let emitted = Set(HTMLClassValidator.classes(in: html))
		#expect(emitted.contains("lightbox"), "WebUILightbox did not emit the lightbox class: \(html)")

		let css = Self.shippedSheet()
		let unstyled = emitted.filter { !css.contains("." + $0) }
		#expect(unstyled.isEmpty, "WebUILightbox emits classes the shipped sheet does not style: \(unstyled.sorted())")

		let deadSelectors = [".lightbox__prev", ".lightbox__next"].filter { css.contains($0) }
		#expect(
			deadSelectors.isEmpty,
			"shipped stylesheet still carries dead lightbox selectors the component never emits: \(deadSelectors.joined(separator: ", "))"
		)
	}

	@Test("the shipped sheet does not pin lightbox__close to an absolute corner")
	func lightboxCloseIsStyledAsToolbarTool() {
		let blocks = lightboxNestedBlocks(Self.shippedSheet())
		let closeRules = blocks.filter { block in
			!block.prelude.hasPrefix("@") && lightboxCompact(block.prelude).contains(".lightbox__close")
		}
		let cornerPinned = closeRules.filter { lightboxDeclarationValue("position", in: $0.body) != nil }
		#expect(
			cornerPinned.isEmpty,
			"shipped sheet still pins .lightbox__close absolutely: \(cornerPinned.map { lightboxCompact($0.prelude) + "{" + lightboxCompact($0.body) + "}" }.joined(separator: " "))"
		)
	}
}
