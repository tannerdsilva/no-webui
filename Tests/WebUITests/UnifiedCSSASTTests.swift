import Testing
@testable import WebUI
import WebUIWire

// MARK: - the unified css ast (B11)
//
// `CSSRule`, `CSSStylesheet`, `CSSMediaQuery`, `CSSKeyframes` and `StyleSheet`
// now ride `StyleDecl` + `CSSWritable`, and the document's `<style>` block is one
// byte pass. every byte below was captured from the emitters *before* that
// change, so these are identity pins rather than new expectations: a diff here
// is a defect in the slice, not a spelling to accept.
//
// the two doors are pinned together on purpose — an artifact's `writeCSS` bytes
// and its `markup`/`css` text must be the same pass, or a caller reading one and
// a document streaming the other would ship different css for one value.

@Suite("unified css ast")
struct UnifiedCSSASTTests {

	// MARK: - stylesheet

	@Test("a stylesheet emits the bytes it emitted before the unification")
	func stylesheetBytes() {
		let two = CSSStylesheet([
			CSSRule(".a", [CSSDeclaration("color", "red")]),
			CSSRule(".b", [CSSDeclaration("padding", "1rem"), CSSDeclaration("gap", "2px")]),
		])
		#expect(two.markup.html == """
			.a {
			  color: red;
			}

			.b {
			  padding: 1rem;
			  gap: 2px;
			}
			""")

		let one = CSSStylesheet([CSSRule(".solo", [CSSDeclaration("display", "grid")])])
		#expect(one.markup.html == """
			.solo {
			  display: grid;
			}
			""")

		#expect(CSSStylesheet([]).markup.html.isEmpty)

		// a rule that declares nothing keeps its empty declaration line, and an
		// empty array literal still resolves to the typed door
		let bare = CSSStylesheet([CSSRule(".bare", [])])
		#expect(bare.declarationsAreEmpty)
		#expect(bare.markup.html == """
			.bare {

			}
			""")
	}

	// MARK: - media query

	@Test("a media query indents its rules and drops the blank line between them")
	func mediaQueryBytes() {
		let two = CSSMediaQuery("min-width: 600px", rules: [
			CSSRule(".m1", [CSSDeclaration("color", "red")]),
			CSSRule(".m2", [CSSDeclaration("padding", "1rem"), CSSDeclaration("gap", "2px")]),
		])
		#expect(two.markup.html == """
			@media (min-width: 600px) {
			  .m1 {
			    color: red;
			  }
			  .m2 {
			    padding: 1rem;
			    gap: 2px;
			  }
			}
			""")

		let one = CSSMediaQuery("print", rules: [CSSRule(".p", [CSSDeclaration("display", "none")])])
		#expect(one.markup.html == """
			@media (print) {
			  .p {
			    display: none;
			  }
			}
			""")

		let empty = CSSMediaQuery("print", rules: [])
		#expect(empty.markup.html == """
			@media (print) {

			}
			""")
	}

	// MARK: - keyframes

	@Test("a keyframes block emits the bytes it emitted before the unification")
	func keyframeBytes() {
		let two = CSSKeyframes("spin", [
			("from", [CSSDeclaration("transform", "rotate(0deg)")]),
			("to", [CSSDeclaration("transform", "rotate(360deg)"), CSSDeclaration("opacity", "0.5")]),
		])
		#expect(two.markup.html == """
			@keyframes spin {
			  from {
			    transform: rotate(0deg);
			  }
			  to {
			    transform: rotate(360deg);
			    opacity: 0.5;
			  }
			}
			""")

		let one = CSSKeyframes("fade", [("50%", [CSSDeclaration("opacity", "0.25")])])
		#expect(one.markup.html == """
			@keyframes fade {
			  50% {
			    opacity: 0.25;
			  }
			}
			""")
	}

	// MARK: - the host sheet

	@Test("a host sheet emits the bytes it emitted before the unification")
	func styleSheetBytes() {
		let two = StyleSheet(name: "probe") {
			CSSRule(".host-card", [CSSDeclaration("padding", "1rem")])
			CSSRule(".host-card__title", [CSSDeclaration("font-weight", "700")])
		}
		#expect(two.css == """
			@layer webui, webui.utilities, host;
			@layer host {
			  .host-card {
			    padding: 1rem;
			  }
			  .host-card__title {
			    font-weight: 700;
			  }
			}
			""")

		// an empty sheet still declares the layer — the shell must not mistake it
		// for nothing
		#expect(StyleSheet(name: "empty") { [] }.css == """
			@layer webui, webui.utilities, host;
			@layer host {

			}
			""")

		let utilities = StyleSheet(name: "util", layer: .utilities) {
			CSSRule(".util-x", [CSSDeclaration("display", "grid")])
		}
		#expect(utilities.css == """
			@layer webui, webui.utilities, host;
			@layer webui.utilities {
			  .util-x {
			    display: grid;
			  }
			}
			""")
	}

	// MARK: - the byte doors

	@Test("every css artifact's byte door and text door are one pass")
	func byteDoorsAgree() {
		let sheet = CSSStylesheet([CSSRule(".a", [CSSDeclaration("color", "red")])])
		#expect(Self.bytes(sheet) == Array(sheet.markup.html.utf8))

		let media = CSSMediaQuery("print", rules: [CSSRule(".p", [CSSDeclaration("display", "none")])])
		#expect(Self.bytes(media) == Array(media.markup.html.utf8))

		let frames = CSSKeyframes("fade", [("50%", [CSSDeclaration("opacity", "0.25")])])
		#expect(Self.bytes(frames) == Array(frames.markup.html.utf8))

		let host = StyleSheet(name: "probe") { CSSRule(".host", [CSSDeclaration("padding", "1rem")]) }
		#expect(Self.bytes(host) == Array(host.css.utf8))
	}

	// MARK: - the layout styles

	@Test("the layout rules emit the bytes they emitted before the StyleDecl conversion")
	func layoutStyleBytes() {
		#expect(CSSStylesheet(LayoutStyles.all).markup.html == """
			.vstack {
			  display: flex;
			  flex-direction: column;
			}

			.hstack {
			  display: flex;
			  flex-direction: row;
			}

			.zstack {
			  display: grid;
			  place-items: center center;
			}

			.zstack > * {
			  grid-area: 1 / 1;
			}

			.spacer {
			  flex: 1;
			}

			.scrollview {
			  overflow: auto;
			}

			.grid {
			  display: grid;
			}
			""")
		#expect(CSSStylesheet([LayoutStyles.vstack]).markup.html == """
			.vstack {
			  display: flex;
			  flex-direction: column;
			}
			""")
		// the spacing and alignment generators ride the same conversion
		#expect(CSSStylesheet(LayoutStyles.complete).markup.html == """
			.vstack {
			  display: flex;
			  flex-direction: column;
			}

			.hstack {
			  display: flex;
			  flex-direction: row;
			}

			.zstack {
			  display: grid;
			  place-items: center center;
			}

			.zstack > * {
			  grid-area: 1 / 1;
			}

			.spacer {
			  flex: 1;
			}

			.scrollview {
			  overflow: auto;
			}

			.grid {
			  display: grid;
			}

			.spacing-0 {
			  gap: 0px;
			}

			.spacing-2 {
			  gap: 2px;
			}

			.spacing-4 {
			  gap: 4px;
			}

			.spacing-8 {
			  gap: 8px;
			}

			.spacing-12 {
			  gap: 12px;
			}

			.spacing-16 {
			  gap: 16px;
			}

			.spacing-20 {
			  gap: 20px;
			}

			.spacing-24 {
			  gap: 24px;
			}

			.spacing-32 {
			  gap: 32px;
			}

			.align-flex-start {
			  align-items: flex-start;
			}

			.align-center {
			  align-items: center;
			}

			.align-flex-end {
			  align-items: flex-end;
			}
			""")

		// the raw declarations are the shorthands the vocabulary does not name
		#expect(LayoutStyles.spacer.declarations == [.custom(.flex, "1")])
		#expect(LayoutStyles.zstackOverlap.declarations == [.custom(.custom("grid-area"), "1 / 1")])
	}

	// MARK: - the document's style block

	@Test("a document streams the harvested sheet into one <style> block")
	func documentStreamsHarvestedStyles() throws {
		let doc = HTMLDocument(
			title: "b11",
			body: { Div { Text("x") }.background(.primary) },
			styles: CSSStylesheet([CSSRule(".fw", [CSSDeclaration("color", "red")])]),
			rawStyles: ["/* a note */\n.raw { color: red; }", ""],
			styleSheets: [StyleSheet(name: "probe") { CSSRule(".host", [CSSDeclaration("padding", "1rem")]) }],
			includeRuntime: false,
			themePrelude: false,
			icon: "",
			stylesheetURL: nil
		)
		let block = try #require(Self.styleBlock(in: doc.markup.html))
		#expect(block == """
			.fw {
			color: red;
			}
			.raw { color: red; }
			@layer webui, webui.utilities, host;@layer host{.w-fq2y7472{background-color:var(--color-primary-500);}}
			@layer webui, webui.utilities, host;
			@layer host {
			.host {
			padding: 1rem;
			}
			}
			""")

		// the harvested rule is the one the body's own modifiers minted: the
		// class token in the block is `Style([.backgroundColor(.primary)])`'s
		let harvested = Style([.backgroundColor(.primary)])
		#expect(block.contains(".\(harvested.token.cssClass){"))
		#expect(block.contains("background-color:var(--color-primary-500);"))
	}

	@Test("a pre-minified document joins its parts verbatim")
	func documentPreMinifiedStyles() throws {
		let doc = HTMLDocument(
			title: "b11",
			body: { Div { Text("x") } },
			styles: CSSStylesheet([CSSRule(".fw", [CSSDeclaration("color", "red")])]),
			rawStyles: [".a{color:red}"],
			includeRuntime: false,
			themePrelude: false,
			icon: "",
			preMinifiedStyles: true,
			stylesheetURL: nil
		)
		let block = try #require(Self.styleBlock(in: doc.markup.html))
		#expect(block == """
			.fw {
			  color: red;
			}

			.a{color:red}
			""")
	}

	@Test("a page with no css ships no style element")
	func documentWithoutStyles() {
		let doc = HTMLDocument(
			title: "b11",
			body: { Div { Text("x") } },
			includeRuntime: false,
			themePrelude: false,
			icon: "",
			stylesheetURL: nil
		)
		let html = doc.markup.html
		#expect(!html.contains("<style>"))
		#expect(html.contains("<title>b11</title>"))
	}

	@Test("the streamed block is what the string minifier produced for the same parts")
	func documentMatchesTheStringMinifier() throws {
		// the same parts, assembled the way the pre-B11 document assembled them:
		// joined on a blank line, then minified. the byte pass must agree.
		let framework = CSSRule(".fw", [CSSDeclaration("color", "red")])
		let host = StyleSheet(name: "probe") { CSSRule(".host", [CSSDeclaration("padding", "1rem")]) }
		let raw = "/* a note */\n.raw { color: red; }"
		let expected = minifyCSS([
			CSSStylesheet([framework]).markup.html,
			raw,
			host.css,
		].joined(separator: "\n\n"))

		let doc = HTMLDocument(
			title: "b11",
			body: { Div { Text("x") } },
			styles: CSSStylesheet([framework]),
			rawStyles: [raw],
			styleSheets: [host],
			includeRuntime: false,
			themePrelude: false,
			icon: "",
			stylesheetURL: nil
		)
		let block = try #require(Self.styleBlock(in: doc.markup.html))
		#expect(block == expected)
	}

	// MARK: - the static single-token tables

	@Test("every single-token table entry is the style the modifier used to build")
	func staticTablesMatchFreshStyles() {
		// the thirteen steps the sheet declares
		let steps: [UInt16] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24]
		#expect(SingleTokenStyles.paddings.count == steps.count)
		for step in steps {
			let space = Space(step)
			#expect(SingleTokenStyles.padding(space).token == Style([.padding(space)]).token, "step \(step)")
			#expect(SingleTokenStyles.padding(space).declarations == [.padding(space)])
		}
		// an off-scale step still settles correctly, just without the table
		#expect(SingleTokenStyles.padding(Space(7)).token == Style([.padding(Space(7))]).token)

		// every semantic colour, both shorthands
		#expect(SingleTokenStyles.foregrounds.count == ColorToken.allCases.count)
		#expect(SingleTokenStyles.backgrounds.count == ColorToken.allCases.count)
		for token in ColorToken.allCases {
			#expect(SingleTokenStyles.foreground(token).token == Style([.color(token)]).token, "\(token.rawValue)")
			#expect(SingleTokenStyles.background(token).token == Style([.backgroundColor(token)]).token, "\(token.rawValue)")
			#expect(SingleTokenStyles.foreground(token).declarations == [.color(token)])
			#expect(SingleTokenStyles.background(token).declarations == [.backgroundColor(token)])
		}

		// every sheet radius
		#expect(SingleTokenStyles.corners.count == RadiusToken.allCases.count)
		for token in RadiusToken.allCases {
			#expect(SingleTokenStyles.cornerRadius(token).token == Style([.cornerRadius(token)]).token, "\(token.rawValue)")
			#expect(SingleTokenStyles.cornerRadius(token).declarations == [.cornerRadius(token)])
		}

		// every named text style: size, then the weight or family it carries
		#expect(SingleTokenStyles.fonts.count == TextStyle.allCases.count)
		for style in TextStyle.allCases {
			var declarations: [StyleDecl] = [.fontSize(style.sizeToken)]
			if let weight = style.weightToken { declarations.append(.fontWeight(weight)) }
			if let family = style.familyToken { declarations.append(.fontFamily(family)) }
			#expect(SingleTokenStyles.font(style).token == Style(declarations).token, "\(style)")
			#expect(SingleTokenStyles.font(style).declarations == declarations)
		}
	}

	// MARK: - the legacy bridge

	@Test("the CSSDeclaration door emits the same bytes and retires with the type")
	func legacyDeclarationBridge() {
		let legacy = CSSRule(".x", [CSSDeclaration("gap", "2px"), CSSDeclaration("--bg", "#000")])
		#expect(legacy.declarations.count == 2)
		// the pair is stored as the audited raw case, text unchanged
		#expect(legacy.declarations[0] == CSSDeclaration("gap", "2px"))
		#expect(legacy.declarations[1] == CSSDeclaration("--bg", "#000"))
		#expect(Self.bytes(legacy) == Array(".x {\n  gap: 2px;\n  --bg: #000;\n}".utf8))

		// a typed declaration compares to the pair by the css it emits
		#expect(StyleDecl.gap(Space(2)) == CSSDeclaration("gap", "var(--space-2)"))
		#expect(!(StyleDecl.gap(Space(2)) == CSSDeclaration("gap", "2px")))
	}

	// MARK: - helpers

	/// the `CSSWritable` byte door of any css artifact.
	static func bytes(_ writable: some CSSWritable) -> [UInt8] {
		var bytes: [UInt8] = []
		writable.writeCSS(into: &bytes)
		return bytes
	}

	/// the css between the document's `<style>` and `</style>`.
	static func styleBlock(in html: String) -> String? {
		guard let open = html.range(of: "<style>\n") else { return nil }
		guard let close = html.range(of: "\n</style>", range: open.upperBound..<html.endIndex) else { return nil }
		return String(html[open.upperBound..<close.lowerBound])
	}
}

extension CSSStylesheet {
	/// whether every rule declares nothing — the empty literal `CSSRule("…", [])`
	/// resolves to the typed door, which is what makes this the regression guard
	/// for the two initializers.
	var declarationsAreEmpty: Bool { rules.allSatisfy { $0.declarations.isEmpty } }
}
