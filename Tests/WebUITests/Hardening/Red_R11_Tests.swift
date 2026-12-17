import Testing
import WebUI
import WebUIDesignSystem

// hard red reproducer for `styled-fold-ruleless-class`.
//
// a chained `.styled` modifier folds two styles into one composite `Style`
// (`ElementAttribute.folding`, ElementAttribute.swift:902-909) whose class token
// is the fnv-1a of the concatenated declarations. the pre-folded `@StyleScope`
// sheet (`StyleScopeMacro.swift`) carries a rule only for each declared
// single-member style, never for the runtime composite, so the element ships a
// `w-…` class token no rule in the catalog sheet, manifest, or document names.
//
// these tests stay red while the composite fold exists and turn green once a
// chain keeps its two `.styled` attributes standing (`class="w-a w-b"`, both
// single-member rules shipped) or the composite is otherwise recorded.

@StyleScope
enum R11Catalog {
	static let page = Style([.padding(4)])
	static let banner = Style([.backgroundColor(.primary)])
}

@Suite("HardeningRedR11Tests")
struct HardeningRedR11Tests {

	// MARK: - helpers

	/// every `w-<8 base36>` class token spelled in `html`.
	private static func styledClassTokens(in html: String) -> [String] {
		let bytes = Array(html.utf8)
		var tokens: [String] = []
		var index = 0
		while index + 10 <= bytes.count {
			if bytes[index] == 0x77, bytes[index + 1] == 0x2d {
				var end = index + 2
				while end < bytes.count, isTokenByte(bytes[end]) { end += 1 }
				if end - index == 10 {
					tokens.append(String(decoding: bytes[index..<end], as: UTF8.self))
					index = end
					continue
				}
			}
			index += 1
		}
		return tokens
	}

	private static func isTokenByte(_ byte: UInt8) -> Bool {
		(0x30...0x39).contains(byte) || (0x61...0x7a).contains(byte)
	}

	/// the catalog's pre-folded sheet bytes, as the `@StyleScope` macro emits them.
	private static func preFoldedSheet() -> String {
		var bytes: [UInt8] = []
		R11Catalog.writeStyles(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	// MARK: - the red reproducer

	@Test("a folded .styled chain emits a class token with a rule in the pre-folded @StyleScope sheet")
	func foldedChainClassHasRuleInPreFoldedSheet() {
		let html = Div { Text("x") }.styled(R11Catalog.page).styled(R11Catalog.banner).markup.html
		let sheet = Self.preFoldedSheet()
		let tokens = Self.styledClassTokens(in: html)

		#expect(!tokens.isEmpty, "no w- class token emitted: \(html)")
		let ruleless = tokens.filter { !sheet.contains(".\($0){") }
		#expect(
			ruleless.isEmpty,
			"emitted class(es) \(ruleless.joined(separator: ", ")) have no rule in the pre-folded @StyleScope sheet; html=\(html) sheet=\(sheet)"
		)
	}

	@Test("the document manifest and served sheet carry a rule for every class a folded chain emits")
	func foldedChainClassHasRuleInDocumentManifest() {
		let rendered = Div { Text("x") }.styled(R11Catalog.page).styled(R11Catalog.banner).markup.html
		let document = WebUIDocument(
			body: Raw(.trusted(rendered)).styleScope(R11Catalog.self),
			title: "folded-red",
			includeRuntime: false,
			stylesheetURL: nil
		)
		let manifestSheet = document.harvestedManifest.compiledStyles.css
		let tokens = Self.styledClassTokens(in: rendered)

		#expect(!tokens.isEmpty, "no w- class token emitted: \(rendered)")
		let ruleless = tokens.filter { !manifestSheet.contains(".\($0){") }
		#expect(
			ruleless.isEmpty,
			"emitted class(es) \(ruleless.joined(separator: ", ")) have no rule in the harvested manifest; body=\(rendered) manifest=\(manifestSheet)"
		)
	}
}
