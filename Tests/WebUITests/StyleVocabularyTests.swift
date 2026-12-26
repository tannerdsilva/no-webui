import Testing
import Foundation
import WebUI
import WebUIDesignSystem
import WebUIWire

// the colour / track / length vocabulary of the B-D1 style slice.
//
// every expectation here is an emitted byte string, not a projection: the
// declarations go through `StyleDecl.writeCSS(into:)` and the value types
// through their own `writeCSS(into:)` — the one emitter the sheet, the token
// fold and the served attribute all read.

/// the declaration's css bytes.
private func bytes(_ declaration: StyleDecl) -> [UInt8] {
	var bytes: [UInt8] = []
	declaration.writeCSS(into: &bytes)
	return bytes
}

/// the declaration's css text, through the byte sink.
private func text(_ declaration: StyleDecl) -> String {
	String(decoding: bytes(declaration), as: UTF8.self)
}

/// the css text of one writable value, through its own byte sink.
private func valueText<V: CSSWritable>(_ value: V) -> String {
	var bytes: [UInt8] = []
	value.writeCSS(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

/// the declaration as a style attribute spells it: `property: value;`.
private func attributeText(_ declaration: StyleDecl) -> String {
	declaration.property + ": " + declaration.value + ";"
}

@Suite("StyleVocabulary")
struct StyleVocabularyTests {

	// MARK: - grid tracks

	@Test("adaptive grid templates emit the clamped tile")
	func adaptiveTemplateBytes() {
		let defaulted = GridTemplate.adaptive(minimum: 320)
		#expect(defaulted.cssText == "repeat(auto-fit,minmax(min(320px, 100%),1fr))")
		#expect(
			text(.gridTemplateColumns(defaulted))
				== "grid-template-columns:repeat(auto-fit,minmax(min(320px, 100%),1fr));"
		)

		let explicit = GridTemplate.adaptive(minimum: 380, maximum: 1)
		#expect(explicit.cssText == "repeat(auto-fit,minmax(min(380px, 100%),1fr))")

		let filled = GridTemplate.adaptive(minimum: 210, maximum: 2, fill: true)
		#expect(filled.cssText == "repeat(auto-fill,minmax(min(210px, 100%),2fr))")
		#expect(
			text(.gridColumns(filled))
				== "grid-template-columns:repeat(auto-fill,minmax(min(210px, 100%),2fr));"
		)
		// the clamp is always emitted, so a minimum wider than the column still
		// fits it.
		#expect(filled.cssText.contains("min(210px, 100%)"))
	}

	@Test("gridColumns is the gridTemplateColumns declaration")
	func gridColumnsAlias() {
		let adaptive = GridTemplate.adaptive(minimum: 260)
		#expect(text(.gridColumns(adaptive)) == text(.gridTemplateColumns(adaptive)))
		#expect(
			text(.gridColumns(adaptive))
				== "grid-template-columns:repeat(auto-fit,minmax(min(260px, 100%),1fr));"
		)
		#expect(StyleDecl.gridColumns(adaptive) == StyleDecl.gridTemplateColumns(adaptive))
		#expect(text(.gridColumns(GridTemplate([.auto, .fr(1)]))) == "grid-template-columns:auto 1fr;")
	}

	@Test("new grid track cases emit their tracks")
	func newTrackCases() {
		#expect(GridTrack.rem(7.5).cssText == "7.5rem")
		#expect(GridTrack.rem(2).cssText == "2rem")
		#expect(GridTrack.em(2).cssText == "2em")
		#expect(GridTrack.length(.px(4)).cssText == "4px")
		#expect(GridTrack.length(.custom("min(520px, 100%)")).cssText == "min(520px, 100%)")
		#expect(GridTrack.repeated(.autoFill, .px(210)).cssText == "repeat(auto-fill,210px)")
		#expect(
			GridTrack.repeated(.autoFit, .minmax(.px(320), .fr(1))).cssText
				== "repeat(auto-fit,minmax(320px,1fr))"
		)
		#expect(GridRepeat.autoFit.rawValue == "auto-fit")
		#expect(GridRepeat.autoFill.rawValue == "auto-fill")
		#expect(valueText(GridRepeat.autoFill) == "auto-fill")
		#expect(
			text(.gridTemplateColumns(GridTemplate([.rem(7.5), .minmax(.px(0), .fr(1))])))
				== "grid-template-columns:7.5rem minmax(0px,1fr);"
		)
	}

	// MARK: - typed colours

	@Test("CSSColor emits each case")
	func cssColorBytes() {
		#expect(CSSColor.token(.primary).cssText == "var(--color-primary-500)")
		#expect(CSSColor.hex(HexColor(validating: "#a5b4fc")!).cssText == "#a5b4fc")
		#expect(CSSColor.rgba(r: 6, g: 9, b: 16, a: 0.72).cssText == "rgba(6, 9, 16, 0.72)")
		#expect(CSSColor.rgba(r: 255, g: 0, b: 0, a: 1).cssText == "rgba(255, 0, 0, 1)")
		#expect(CSSColor.transparent.cssText == "transparent")
		#expect(CSSColor.inherit.cssText == "inherit")
		#expect(CSSColor.current.cssText == "currentColor")

		// a string literal is an authored hex (validated through HexColor's
		// literal initializer, no force unwrap at the call site).
		#expect(CSSColor.hex("#a5b4fc") == CSSColor.hex(HexColor(validating: "#a5b4fc")!))
		#expect(text(.color(.hex("#a5b4fc"))) == "color:#a5b4fc;")

		// rgba channels clamp to 0...255 and alpha clamps to 0...1; a
		// non-finite alpha snaps to its bound.
		#expect(CSSColor.rgba(r: 300, g: -1, b: 16, a: 2).cssText == "rgba(255, 0, 16, 1)")
		#expect(CSSColor.rgba(r: 0, g: 0, b: 0, a: -0.5).cssText == "rgba(0, 0, 0, 0)")
		#expect(CSSColor.rgba(r: 0, g: 0, b: 0, a: .nan).cssText == "rgba(0, 0, 0, 0)")
		#expect(CSSColor.rgba(r: 0, g: 0, b: 0, a: .infinity).cssText == "rgba(0, 0, 0, 1)")

		// color-mix.
		#expect(
			CSSColor.mix(space: .srgb, color: .token(.primary), percent: 22, with: .transparent).cssText
				== "color-mix(in srgb, var(--color-primary-500) 22%, transparent)"
		)
		#expect(CSSColorSpace.allCases == [.srgb])

		let colors: [CSSColor] = [
			.token(.danger),
			.hex(HexColor(validating: "#0b1120")!),
			.rgba(r: 6, g: 9, b: 16, a: 0.72),
			.transparent,
			.inherit,
			.current,
		]
		for color in colors {
			// `cssText` is the byte sink decoded, so the two doors cannot drift.
			#expect(valueText(color) == color.cssText)
		}
		#expect(valueText(CSSColor.rgba(r: 6, g: 9, b: 16, a: 0.72)) == "rgba(6, 9, 16, 0.72)")
		#expect(valueText(HexColor(validating: "#abc")!) == "#abc")
	}

	@Test("HexColor validates at init and canonicalises")
	func hexColorValidation() {
		#expect(HexColor(validating: "#abc")?.text == "#abc")
		#expect(HexColor(validating: "#aabbcc")?.text == "#aabbcc")
		#expect(HexColor(validating: "#aabbccdd")?.text == "#aabbccdd")
		#expect(HexColor(validating: "#A5B4FC")?.text == "#a5b4fc")
		#expect(HexColor(validating: "#aabbcc") == HexColor(validating: "#AABBCC"))
		#expect(HexColor(validating: "#aabbcc")?.cssText == "#aabbcc")

		// refused: wrong digit count, non-hex digits, no leading `#`
		#expect(HexColor(validating: "#12") == nil)
		#expect(HexColor(validating: "#gggggg") == nil)
		#expect(HexColor(validating: "abc") == nil)
		#expect(HexColor(validating: "#abcd") == nil)
		#expect(HexColor(validating: "") == nil)
		#expect(HexColor(validating: "#") == nil)
		#expect(HexColor(validating: "#1234567") == nil)
		#expect(HexColor(validating: "#12345g") == nil)
		#expect(HexColor(validating: "#12 3456") == nil)
		#expect(HexColor(validating: "##aabbcc") == nil)
	}

	@Test("the colour declarations take either door without ambiguity")
	func colorOverloads() {
		// the ColorToken door keeps working beside the CSSColor one.
		#expect(text(.color(.primary)) == "color:var(--color-primary-500);")
		#expect(text(.background(.backgroundSubtle)) == "background:var(--color-bg-subtle);")
		#expect(text(.backgroundColor(.success)) == "background-color:var(--color-success);")
		#expect(text(.borderColor(.border)) == "border-color:var(--color-border);")

		// the CSSColor door.
		#expect(text(.color(.hex(HexColor(validating: "#a5b4fc")!))) == "color:#a5b4fc;")
		#expect(text(.background(.hex(HexColor(validating: "#0b1120")!))) == "background:#0b1120;")
		#expect(
			text(.backgroundColor(.rgba(r: 6, g: 9, b: 16, a: 0.72)))
				== "background-color:rgba(6, 9, 16, 0.72);"
		)
		#expect(
			text(.borderColor(.rgba(r: 99, g: 102, b: 241, a: 0.4)))
				== "border-color:rgba(99, 102, 241, 0.4);"
		)
		#expect(text(.color(.transparent)) == "color:transparent;")
		#expect(text(.background(.inherit)) == "background:inherit;")
		#expect(text(.backgroundColor(.current)) == "background-color:currentColor;")
		#expect(text(.color(.token(.info))) == "color:var(--color-info);")
	}

	@Test("a typed colour projects its property and rides a typed custom property")
	func colorProjections() {
		#expect(StyleDecl.color(.hex(HexColor(validating: "#abc")!)).property == "color")
		#expect(StyleDecl.color(.hex(HexColor(validating: "#abc")!)).value == "#abc")
		#expect(StyleDecl.color(.hex(HexColor(validating: "#abc")!)).cssProperty == .color)
		#expect(StyleDecl.backgroundColor(.transparent).cssProperty == .backgroundColor)
		#expect(StyleDecl.borderColor(.inherit).cssProperty == .borderColor)
		#expect(StyleDecl.background(.hex(HexColor(validating: "#0b1120")!)).property == "background")

		let variable = StyleVar<CSSColor>("accent", file: "s-b01", line: 7)
		#expect(text(.set(variable, .hex(HexColor(validating: "#a5b4fc")!))) == "\(variable.cssName):#a5b4fc;")
		#expect(
			StyleDecl.set(variable, .rgba(r: 6, g: 9, b: 16, a: 0.72)).value
				== "rgba(6, 9, 16, 0.72)"
		)
	}

	// MARK: - spacing pairs

	@Test("the two-value length shorthands emit one declaration")
	func spacingPairs() {
		let centred = StyleDecl.margin(vertical: .zero, horizontal: .auto)
		#expect(attributeText(centred) == "margin: 0 auto;")
		#expect(text(centred) == "margin:0 auto;")
		#expect(centred.property == "margin")
		#expect(centred.value == "0 auto")
		#expect(centred.cssProperty == .margin)

		let padded = StyleDecl.padding(vertical: .px(4), horizontal: .pxDouble(8.5))
		#expect(attributeText(padded) == "padding: 4px 8.5px;")
		#expect(text(padded) == "padding:4px 8.5px;")
		#expect(padded.property == "padding")
		#expect(padded.value == "4px 8.5px")
		#expect(padded.cssProperty == .padding)

		#expect(text(.padding(vertical: .zero, horizontal: .zero)) == "padding:0 0;")
		#expect(text(.margin(vertical: .rem(1.5), horizontal: .zero)) == "margin:1.5rem 0;")
		#expect(text(.margin(vertical: .percent(50), horizontal: .custom("auto"))) == "margin:50% auto;")

		// the Space padding pair still works and keeps its bytes.
		#expect(text(.padding(vertical: Space(2), horizontal: Space(4))) == "padding:var(--space-2) var(--space-4);")
	}

	// MARK: - numeric font weight

	@Test("the numeric fontWeight door clamps to 1...1000")
	func numericFontWeight() {
		let medium = StyleDecl.fontWeight(650)
		#expect(attributeText(medium) == "font-weight: 650;")
		#expect(text(medium) == "font-weight:650;")
		#expect(medium.property == "font-weight")
		#expect(medium.value == "650")
		#expect(medium.cssProperty == .fontWeight)

		// the range is closed: 1 and 1000 are accepted as written.
		#expect(text(.fontWeight(1)) == "font-weight:1;")
		#expect(text(.fontWeight(1000)) == "font-weight:1000;")

		// outside it the weight clamps — the opacity(_:) convention, so a value
		// css cannot show never reaches the bytes.
		#expect(text(.fontWeight(0)) == "font-weight:1;")
		#expect(text(.fontWeight(1001)) == "font-weight:1000;")
		#expect(text(.fontWeight(-20)) == "font-weight:1;")
		#expect(text(.fontWeight(5000)) == "font-weight:1000;")

		// the token door is unchanged.
		#expect(text(.fontWeight(.semibold)) == "font-weight:var(--font-weight-semibold);")
		#expect(text(.fontWeight(.bold)) == "font-weight:var(--font-weight-bold);")
	}

	// MARK: - viewport-height units

	@Test("the viewport-height units carry their unit")
	func viewportHeightUnits() {
		#expect(CSSLength.dvh(100).cssText == "100dvh")
		#expect(CSSLength.svh(50).cssText == "50svh")
		#expect(CSSLength.lvh(2).cssText == "2lvh")
		#expect(CSSLength.dvh(33.5).cssText == "33.5dvh")

		#expect(text(.height(.dvh(100))) == "height:100dvh;")
		#expect(text(.minHeight(.svh(50))) == "min-height:50svh;")
		#expect(text(.maxHeight(.lvh(2))) == "max-height:2lvh;")

		// the pre-existing units are unchanged.
		#expect(CSSLength.rem(1.5).cssText == "1.5rem")
		#expect(CSSLength.em(2).cssText == "2em")
		#expect(CSSLength.percent(42).cssText == "42%")
		#expect(CSSLength.zero.cssText == "0")
		#expect(CSSLength.auto.cssText == "auto")
	}

	// MARK: - the ColorToken wire tags and the sheet

	@Test("every ColorToken wire tag round-trips and stays unique")
	func colorTokenWireRoundTrip() {
		var seen: Set<UInt8> = []
		for token in ColorToken.allCases {
			let index = token.wireIndex
			#expect(seen.insert(index).inserted, "duplicate wire index \(index) for \(token)")
			#expect(ColorToken(wireIndex: index) == token, "wire index \(index) did not round-trip")
			#expect(token.cssVariable == "--" + token.rawValue)
		}
		// the tag space is a byte; nothing past the vocabulary decodes.
		#expect(ColorToken(wireIndex: 200) == nil)
		#expect(ColorToken(wireIndex: 255) == nil)
	}

	@Test("the 13 host-only ColorToken roles carry their wire tags and sheet names")
	func hostOnlyColorTokenRoles() {
		let added: [(ColorToken, UInt8, String)] = [
			(.primarySoft, 17, "--color-primary-soft"),
			(.primaryStrong, 18, "--color-primary-strong"),
			(.successSoft, 19, "--color-success-soft"),
			(.successStrong, 20, "--color-success-strong"),
			(.warningSoft, 21, "--color-warning-soft"),
			(.warningStrong, 22, "--color-warning-strong"),
			(.dangerSoft, 23, "--color-danger-soft"),
			(.dangerStrong, 24, "--color-danger-strong"),
			(.infoSoft, 25, "--color-info-soft"),
			(.infoStrong, 26, "--color-info-strong"),
			(.textSecondary, 27, "--color-text-secondary"),
			(.white, 28, "--color-white"),
			(.surface, 29, "--color-surface"),
		]
		for (token, index, variable) in added {
			#expect(token.wireIndex == index)
			#expect(ColorToken(wireIndex: index) == token)
			#expect(token.cssVariable == variable)
		}
		#expect(ColorToken.allCases.count == 30)
		// the base 17 keep their tags.
		#expect(ColorToken(wireIndex: 0) == .primary)
		#expect(ColorToken(wireIndex: 16) == .info)
	}

	@Test("every ColorToken's variable is declared in the shipped sheet")
	func colorTokensMatchTheSheet() throws {
		let root = FrozenSurface.packageRoot()
		let url = root.appendingPathComponent("designer/assets/design-system.css")
		let sheet = try String(contentsOf: url, encoding: .utf8)
		#expect(sheet.contains("--color-primary-500:"), "design-system.css did not load")
		for token in ColorToken.allCases {
			#expect(
				sheet.contains("--\(token.rawValue):"),
				"--\(token.rawValue) is not declared in designer/assets/design-system.css"
			)
		}
	}

	// MARK: - typography: font-variant-numeric and the inherit doors

	@Test("fontVariantNumeric emits every case and tabular-nums is the tabular door")
	func fontVariantNumericBytes() {
		let cases: [(FontVariantNumericValue, String)] = [
			(.normal, "normal"),
			(.tabularNums, "tabular-nums"),
			(.liningNums, "lining-nums"),
			(.oldstyleNums, "oldstyle-nums"),
			(.slashedZero, "slashed-zero"),
			(.diagonalFractions, "diagonal-fractions"),
		]
		#expect(FontVariantNumericValue.allCases.count == cases.count)
		for (value, keyword) in cases {
			#expect(value.rawValue == keyword)
			#expect(valueText(value) == keyword)
			let declaration = StyleDecl.fontVariantNumeric(value)
			#expect(declaration.property == "font-variant-numeric")
			#expect(declaration.value == keyword)
			#expect(text(declaration) == "font-variant-numeric:\(keyword);")
			#expect(declaration.cssProperty == .fontVariantNumeric)
		}
		#expect(attributeText(.fontVariantNumeric(.tabularNums)) == "font-variant-numeric: tabular-nums;")
	}

	@Test("monospacedDigit folds one font-variant-numeric declaration")
	func monospacedDigitSugar() {
		// the view modifier folds a one-declaration style, like the other
		// `node.styled(Style([...]))` sugar on the same surface.
		let node = Div { Text("x") }.monospacedDigit()
		let page = WebUIDocument(body: node, title: "digit", includeRuntime: false, stylesheetURL: nil)
		let style = Style([.fontVariantNumeric(.tabularNums)])
		#expect(node.markup.html == "<div class=\"\(style.token.cssClass)\">x</div>")
		#expect(page.harvestedManifest.compiledStyles.css.contains(".\(style.token.cssClass){font-variant-numeric:tabular-nums;}"))
	}

	@Test("the inherit doors emit the keyword for font-family and font")
	func fontInheritDoors() {
		let family = StyleDecl.fontFamilyInherit()
		#expect(text(family) == "font-family:inherit;")
		#expect(attributeText(family) == "font-family: inherit;")
		#expect(family.property == "font-family")
		#expect(family.value == "inherit")
		#expect(family.cssProperty == .fontFamily)
		#expect(CSSProperty.fontFamily.rawValue == "font-family")

		let shorthand = StyleDecl.fontInherit()
		#expect(text(shorthand) == "font:inherit;")
		#expect(attributeText(shorthand) == "font: inherit;")
		#expect(shorthand.property == "font")
		#expect(shorthand.value == "inherit")
		#expect(shorthand.cssProperty == .font)
		#expect(CSSProperty.font.rawValue == "font")
	}

	// MARK: - text flow and box fit

	@Test("text-flow vocabularies emit their raw keyword")
	func textFlowBytes() {
		let wordBreaks: [(WordBreakValue, String)] = [
			(.normal, "normal"), (.breakAll, "break-all"), (.keepAll, "keep-all"), (.breakWord, "break-word"),
		]
		for (value, keyword) in wordBreaks {
			#expect(text(.wordBreak(value)) == "word-break:\(keyword);")
		}
		let wraps: [(OverflowWrapValue, String)] = [
			(.normal, "normal"), (.breakWord, "break-word"), (.anywhere, "anywhere"),
		]
		for (value, keyword) in wraps {
			#expect(text(.overflowWrap(value)) == "overflow-wrap:\(keyword);")
		}
		let overflows: [(TextOverflowValue, String)] = [(.clip, "clip"), (.ellipsis, "ellipsis")]
		for (value, keyword) in overflows {
			#expect(text(.textOverflow(value)) == "text-overflow:\(keyword);")
		}
		let decorations: [(TextDecorationValue, String)] = [
			(.none, "none"), (.underline, "underline"), (.lineThrough, "line-through"), (.overline, "overline"),
		]
		for (value, keyword) in decorations {
			#expect(text(.textDecoration(value)) == "text-decoration:\(keyword);")
		}
		let fits: [(ObjectFitValue, String)] = [
			(.contain, "contain"), (.cover, "cover"), (.fill, "fill"), (.none, "none"), (.scaleDown, "scale-down"),
		]
		for (value, keyword) in fits {
			#expect(text(.objectFit(value)) == "object-fit:\(keyword);")
		}
		let pointers: [(PointerEventsValue, String)] = [(.auto, "auto"), (.none, "none")]
		for (value, keyword) in pointers {
			#expect(text(.pointerEvents(value)) == "pointer-events:\(keyword);")
		}
		#expect(WordBreakValue.allCases.count == 4)
		#expect(OverflowWrapValue.allCases.count == 3)
		#expect(TextOverflowValue.allCases.count == 2)
		#expect(TextDecorationValue.allCases.count == 4)
		#expect(ObjectFitValue.allCases.count == 5)
		#expect(PointerEventsValue.allCases.count == 2)
	}

	@Test("the overflow axes and the two-axis shorthand emit their bytes")
	func overflowAxes() {
		#expect(text(.overflowX(.auto)) == "overflow-x:auto;")
		#expect(text(.overflowY(.auto)) == "overflow-y:auto;")
		#expect(text(.overflowX(.hidden)) == "overflow-x:hidden;")
		#expect(text(.overflowY(.scroll)) == "overflow-y:scroll;")
		#expect(text(.overflow(x: .hidden, y: .auto)) == "overflow:hidden auto;")
		#expect(attributeText(.overflow(x: .hidden, y: .auto)) == "overflow: hidden auto;")
		// the one-value overflow keeps its bytes.
		#expect(text(.overflow(.hidden)) == "overflow:hidden;")
		#expect(StyleDecl.overflow(x: .hidden, y: .auto).cssProperty == .overflow)
		#expect(StyleDecl.overflowX(.auto).cssProperty == .overflowX)
		#expect(StyleDecl.overflowY(.auto).cssProperty == .overflowY)
	}

	@Test("aspectRatio pins both the decimal and the fraction form")
	func aspectRatioBytes() {
		let decimal = StyleDecl.aspectRatio(1.5)
		#expect(text(decimal) == "aspect-ratio:1.5;")
		#expect(attributeText(decimal) == "aspect-ratio: 1.5;")
		#expect(decimal.property == "aspect-ratio")
		#expect(decimal.value == "1.5")
		#expect(decimal.cssProperty == .aspectRatio)

		// the corpus spells the ratio as a fraction: `4/3`.
		let fraction = StyleDecl.aspectRatio(width: 4, height: 3)
		#expect(text(fraction) == "aspect-ratio:4/3;")
		#expect(attributeText(fraction) == "aspect-ratio: 4/3;")
		#expect(fraction.property == "aspect-ratio")
		#expect(fraction.value == "4/3")
		#expect(fraction.cssProperty == .aspectRatio)

		#expect(text(.aspectRatio(1)) == "aspect-ratio:1;")
		#expect(text(.aspectRatio(width: 16, height: 9)) == "aspect-ratio:16/9;")
	}

	// MARK: - borders, outline and shadows

	@Test("the styled border doors emit the width, style and typed colour")
	func styledBorderBytes() {
		#expect(BorderStyleValue.allCases.map(\.rawValue) == ["none", "solid", "dashed", "dotted"])

		let solid = StyleDecl.border(.hairline, .solid, .token(.borderStrong))
		#expect(text(solid) == "border:var(--border-width) solid var(--color-border-strong);")
		#expect(solid.property == "border")
		#expect(solid.value == "var(--border-width) solid var(--color-border-strong)")
		#expect(solid.cssProperty == .border)

		#expect(
			text(.border(.px(1), .dashed, .hex(HexColor(validating: "#cbd5e1")!)))
				== "border:1px dashed #cbd5e1;"
		)
		#expect(text(.border(.thick, .dotted, .transparent)) == "border:var(--border-width-2) dotted transparent;")

		// the physical edge form names `border-<edge>`.
		#expect(
			text(.border(.top, .hairline, .dashed, .token(.danger)))
				== "border-top:var(--border-width) dashed var(--color-danger);"
		)
		#expect(text(.border(.right, .px(2), .solid, .token(.border))) == "border-right:2px solid var(--color-border);")
		#expect(text(.border(.bottom, .px(1), .dotted, .inherit)) == "border-bottom:1px dotted inherit;")
		#expect(text(.border(.left, .thick, .dashed, .hex(HexColor(validating: "#a5b4fc")!))) == "border-left:var(--border-width-2) dashed #a5b4fc;")
		#expect(StyleDecl.border(.top, .hairline, .dashed, .token(.danger)).cssProperty == .custom("border-top"))
		#expect(StyleDecl.border(.left, .thick, .dotted, .token(.border)).cssProperty == .custom("border-left"))

		#expect(text(.borderNone()) == "border:none;")
		#expect(StyleDecl.borderNone().property == "border")
		#expect(StyleDecl.borderNone().value == "none")
		#expect(StyleDecl.borderNone().cssProperty == .border)

		// the solid token overloads keep their bytes.
		#expect(text(.border(.hairline, color: .border)) == "border:var(--border-width) solid var(--color-border);")
		#expect(text(.borderTop(.hairline, color: .border)) == "border-top:var(--border-width) solid var(--color-border);")
		#expect(text(.borderBottom(.thick, color: .danger)) == "border-bottom:var(--border-width-2) solid var(--color-danger);")
		#expect(
			text(.borderInlineStart(.hairline, color: .border))
				== "border-inline-start:var(--border-width) solid var(--color-border);"
		)
	}

	@Test("the outline gains a dashed ring and an offset")
	func outlineDashedAndOffset() {
		#expect(text(.outline(.none)) == "outline:none;")
		#expect(text(.outline(.solid(.hairline, .primary))) == "outline:var(--border-width) solid var(--color-primary-500);")
		#expect(
			text(.outline(.dashed(.px(2), .token(.primary))))
				== "outline:2px dashed var(--color-primary-500);"
		)
		#expect(
			text(.outline(.dashed(.hairline, .hex(HexColor(validating: "#a5b4fc")!))))
				== "outline:var(--border-width) dashed #a5b4fc;"
		)

		let offset = StyleDecl.outlineOffset(.px(2))
		#expect(text(offset) == "outline-offset:2px;")
		#expect(attributeText(offset) == "outline-offset: 2px;")
		#expect(offset.property == "outline-offset")
		#expect(offset.value == "2px")
		#expect(offset.cssProperty == .outlineOffset)
		#expect(text(.outlineOffset(.zero)) == "outline-offset:0;")
		#expect(text(.outlineOffset(.rem(0.25))) == "outline-offset:0.25rem;")
	}

	@Test("the four shadow spellings resolve without ambiguity and emit exact bytes")
	func shadowOverloadResolution() {
		// the default door and the token door are unchanged.
		#expect(text(.shadow()) == "box-shadow:0px 0px 4px var(--color-border-strong);")
		#expect(text(.shadow(x: 0, y: 2, blur: 4)) == "box-shadow:0px 2px 4px var(--color-border-strong);")
		#expect(text(.shadow(.sm)) == "box-shadow:var(--shadow-sm);")
		#expect(
			text(.shadow(x: 0, y: 1, blur: 2, color: .borderStrong))
				== "box-shadow:0px 1px 2px var(--color-border-strong);"
		)

		// the spread + CSSColor door: `color` carries no default (so the shorter
		// ColorToken doors stay unambiguous) and `spread` defaults to 0.
		#expect(
			text(.shadow(x: 0, y: 0, blur: 0, spread: 1, color: .token(.primary)))
				== "box-shadow:0px 0px 0px 1px var(--color-primary-500);"
		)
		#expect(
			text(.shadow(x: 0, y: 0, blur: 0, color: .hex("#000000")))
				== "box-shadow:0px 0px 0px 0px #000000;"
		)
		#expect(
			text(.shadow(x: 0, y: 0, blur: 0, color: .token(.success), inset: true))
				== "box-shadow:inset 0px 0px 0px 0px var(--color-success);"
		)
		#expect(
			text(.shadow(x: 2, y: 0, blur: 0, spread: 0, color: .hex(HexColor(validating: "#000000")!), inset: true))
				== "box-shadow:inset 2px 0px 0px 0px #000000;"
		)
		#expect(
			text(.shadow(spread: 3, color: .token(.infoSoft)))
				== "box-shadow:0px 0px 4px 3px var(--color-info-soft);"
		)
		#expect(
			text(.shadow(x: 0, y: 0, blur: 0, spread: 1, color: .rgba(r: 99, g: 102, b: 241, a: 0.4), inset: false))
				== "box-shadow:0px 0px 0px 1px rgba(99, 102, 241, 0.4);"
		)
		#expect(StyleDecl.shadow(x: 0, y: 0, blur: 0, spread: 1, color: .token(.primary)).cssProperty == .boxShadow)
	}

	// MARK: - layout, filter, transition and background-image

	@Test("position static projects its keyword")
	func positionStatic() {
		#expect(PositionValue.static.rawValue == "static")
		#expect(valueText(PositionValue.static) == "static")
		#expect(text(.position(.static)) == "position:static;")
		#expect(attributeText(.position(.static)) == "position: static;")
		#expect(StyleDecl.position(.static).cssProperty == .custom("position"))
		#expect(PositionValue.allCases.contains(.static))
	}

	@Test("placeItems, resize and borderCollapse emit their keywords")
	func layoutEffectValues() {
		let placed: [(PlaceItemsValue, String)] = [
			(.normal, "normal"), (.stretch, "stretch"), (.center, "center"), (.start, "start"), (.end, "end"),
		]
		for (value, keyword) in placed {
			#expect(text(.placeItems(value)) == "place-items:\(keyword);")
		}
		let resizes: [(ResizeValue, String)] = [
			(.none, "none"), (.both, "both"), (.horizontal, "horizontal"), (.vertical, "vertical"),
		]
		for (value, keyword) in resizes {
			#expect(text(.resize(value)) == "resize:\(keyword);")
		}
		let collapses: [(BorderCollapseValue, String)] = [(.collapse, "collapse"), (.separate, "separate")]
		for (value, keyword) in collapses {
			#expect(text(.borderCollapse(value)) == "border-collapse:\(keyword);")
		}
		#expect(StyleDecl.placeItems(.center).cssProperty == .placeItems)
		#expect(StyleDecl.resize(.vertical).cssProperty == .resize)
		#expect(StyleDecl.borderCollapse(.collapse).cssProperty == .borderCollapse)
	}

	@Test("the filter list emits comma-space separated functions")
	func filterBytes() {
		#expect(FilterValue.blur(.px(4)).cssText == "blur(4px)")
		#expect(FilterValue.brightness(1.06).cssText == "brightness(1.06)")
		#expect(FilterValue.saturate(1.2).cssText == "saturate(1.2)")
		#expect(FilterValue.contrast(0.9).cssText == "contrast(0.9)")
		#expect(FilterValue.grayscale(0.5).cssText == "grayscale(0.5)")
		#expect(FilterValue.opacity(0.8).cssText == "opacity(0.8)")
		#expect(FilterValue.brightness(1).cssText == "brightness(1)")
		#expect(valueText(FilterValue.blur(.px(4))) == "blur(4px)")

		let single = StyleDecl.filter([.brightness(1.06)])
		#expect(text(single) == "filter:brightness(1.06);")
		#expect(attributeText(single) == "filter: brightness(1.06);")
		#expect(single.property == "filter")
		#expect(single.value == "brightness(1.06)")
		#expect(single.cssProperty == .filter)

		// the one-filter convenience needs no brackets.
		#expect(text(.filter(.brightness(1.06))) == "filter:brightness(1.06);")
		#expect(StyleDecl.filter(.brightness(1.06)) == single)

		// a negative or non-finite factor clamps to 0 — css cannot apply it.
		#expect(FilterValue.brightness(-1).cssText == "brightness(0)")
		#expect(FilterValue.saturate(.nan).cssText == "saturate(0)")
		#expect(FilterValue.contrast(.infinity).cssText == "contrast(0)")

		let many = StyleDecl.filter([.blur(.px(4)), .brightness(1.06), .saturate(1.2), .contrast(0.9), .grayscale(0.5), .opacity(0.8)])
		#expect(
			text(many)
				== "filter:blur(4px), brightness(1.06), saturate(1.2), contrast(0.9), grayscale(0.5), opacity(0.8);"
		)
	}

	@Test("the transition list emits milliseconds and the easing keyword")
	func transitionBytes() {
		#expect(TransitionEasing.allCases.map(\.rawValue) == ["ease", "linear", "ease-in", "ease-out", "ease-in-out"])
		#expect(valueText(TransitionEasing.easeInOut) == "ease-in-out")

		// the corpus spells `.15s`; the vocabulary picks milliseconds and emits
		// `150ms`, so a duration is one integer and never a decimal string.
		let corpus = StyleDecl.transition([
			Transition(property: .transform, durationMs: 150, easing: .ease),
			Transition(property: .borderColor, durationMs: 150, easing: .ease),
		])
		#expect(text(corpus) == "transition:transform 150ms ease, border-color 150ms ease;")
		#expect(attributeText(corpus) == "transition: transform 150ms ease, border-color 150ms ease;")
		#expect(corpus.property == "transition")
		#expect(corpus.value == "transform 150ms ease, border-color 150ms ease")
		#expect(corpus.cssProperty == .transition)

		let one = StyleDecl.transition([Transition(property: .backgroundColor, durationMs: 200, easing: .easeInOut)])
		#expect(text(one) == "transition:background-color 200ms ease-in-out;")

		let entry = Transition(property: .color, durationMs: 0, easing: .linear)
		#expect(entry.cssText == "color 0ms linear")
		#expect(Transition(property: .color, durationMs: 100).easing == .ease)
		// a negative duration clamps to 0 — a transition cannot run backwards.
		#expect(Transition(property: .color, durationMs: -5).durationMs == 0)
		#expect(text(.transition([Transition(property: .color, durationMs: -5)])) == "transition:color 0ms ease;")
		#expect(entry.property == .color)
		#expect(entry.durationMs == 0)
	}

	@Test("CSSImage emits none, the linear gradient and the radial gradient")
	func backgroundImageBytes() {
		let stop = CSSColorStop(color: .token(.primary), position: .zero)
		#expect(stop.cssText == "var(--color-primary-500) 0")
		#expect(CSSColorStop(color: .transparent, position: .percent(70)).cssText == "transparent 70%")

		#expect(CSSImage.none.cssText == "none")
		let none = StyleDecl.backgroundImage(.none)
		#expect(text(none) == "background-image:none;")
		#expect(none.property == "background-image")
		#expect(none.value == "none")
		#expect(none.cssProperty == .backgroundImage)

		let radial = StyleDecl.backgroundImage(.radial(
			radiusX: .px(900),
			radiusY: .px(320),
			centerX: .percent(8),
			centerY: .percent(-20),
			stops: [
				CSSColorStop(color: .token(.primary), position: .zero),
				CSSColorStop(color: .transparent, position: .percent(70)),
			]
		))
		#expect(
			text(radial)
				== "background-image:radial-gradient(900px 320px at 8% -20%, var(--color-primary-500) 0, transparent 70%);"
		)
		#expect(radial.cssProperty == .backgroundImage)

		let linear = StyleDecl.backgroundImage(.linear(angle: 180, stops: [
			CSSColorStop(color: .hex(HexColor(validating: "#0b1120")!), position: .zero),
			CSSColorStop(color: .hex(HexColor(validating: "#1e293b")!), position: .percent(100)),
		]))
		#expect(text(linear) == "background-image:linear-gradient(180deg, #0b1120 0, #1e293b 100%);")

		// a stop without a position emits its colour alone, and a color-mix stop
		// covers slot 08's corpus gradient (Styles.swift:95).
		#expect(CSSColorStop(color: .transparent).cssText == "transparent")
		let slot08 = StyleDecl.backgroundImage(.radial(
			radiusX: .px(900),
			radiusY: .px(320),
			centerX: .percent(8),
			centerY: .percent(-20),
			stops: [
				CSSColorStop(color: .mix(space: .srgb, color: .token(.primary), percent: 22, with: .transparent)),
				CSSColorStop(color: .transparent, position: .percent(70)),
			]
		))
		#expect(
			text(slot08)
				== "background-image:radial-gradient(900px 320px at 8% -20%, color-mix(in srgb, var(--color-primary-500) 22%, transparent), transparent 70%);"
		)
		// the mix weight clamps to 0...100.
		#expect(CSSColor.mix(space: .srgb, color: .token(.primary), percent: 150, with: .transparent).cssText
			== "color-mix(in srgb, var(--color-primary-500) 100%, transparent)")
	}

	// MARK: - the CSSProperty mirror

	@Test("every new CSSProperty case is kebab-case and its declaration projects to it")
	func newCSSPropertyMirror() {
		let added: [(CSSProperty, String)] = [
			(.font, "font"),
			(.fontVariantNumeric, "font-variant-numeric"),
			(.wordBreak, "word-break"),
			(.overflowWrap, "overflow-wrap"),
			(.textOverflow, "text-overflow"),
			(.textDecoration, "text-decoration"),
			(.overflowX, "overflow-x"),
			(.overflowY, "overflow-y"),
			(.objectFit, "object-fit"),
			(.pointerEvents, "pointer-events"),
			(.aspectRatio, "aspect-ratio"),
			(.borderCollapse, "border-collapse"),
			(.resize, "resize"),
			(.filter, "filter"),
			(.transition, "transition"),
			(.backgroundImage, "background-image"),
			(.outlineOffset, "outline-offset"),
			(.transform, "transform"),
			(.opacity, "opacity"),
			(.background, "background"),
		]
		#expect(added.count == 20)
		for (property, rawValue) in added {
			#expect(property.rawValue == rawValue)
			#expect(
				rawValue.wholeMatch(of: /[a-z]+(-[a-z]+)*/) != nil,
				"\(rawValue) is not kebab-case"
			)
			// the property writes its raw value through the byte sink.
			#expect(valueText(property) == rawValue)
		}

		let declarations: [(CSSProperty, StyleDecl)] = [
			(.fontVariantNumeric, .fontVariantNumeric(.tabularNums)),
			(.fontFamily, .fontFamilyInherit()),
			(.font, .fontInherit()),
			(.wordBreak, .wordBreak(.breakAll)),
			(.overflowWrap, .overflowWrap(.anywhere)),
			(.textOverflow, .textOverflow(.ellipsis)),
			(.textDecoration, .textDecoration(.none)),
			(.objectFit, .objectFit(.cover)),
			(.pointerEvents, .pointerEvents(.auto)),
			(.aspectRatio, .aspectRatio(1.5)),
			(.aspectRatio, .aspectRatio(width: 4, height: 3)),
			(.overflowX, .overflowX(.auto)),
			(.overflowY, .overflowY(.auto)),
			(.overflow, .overflow(x: .hidden, y: .auto)),
			(.placeItems, .placeItems(.center)),
			(.resize, .resize(.vertical)),
			(.borderCollapse, .borderCollapse(.collapse)),
			(.border, .border(.px(1), .solid, .token(.border))),
			(.border, .borderNone()),
			(.custom("border-top"), .border(.top, .px(1), .dashed, .token(.border))),
			(.custom("border-right"), .border(.right, .px(1), .dashed, .token(.border))),
			(.custom("border-bottom"), .border(.bottom, .px(1), .dashed, .token(.border))),
			(.custom("border-left"), .border(.left, .px(1), .dashed, .token(.border))),
			(.outlineOffset, .outlineOffset(.px(2))),
			(.boxShadow, .shadow(x: 0, y: 0, blur: 0, spread: 1, color: .token(.primary))),
			(.filter, .filter([.brightness(1.06)])),
			(.transition, .transition([Transition(property: .color, durationMs: 150)])),
			(.backgroundImage, .backgroundImage(.none)),
			(.transform, .transform(.scale(2))),
			(.opacity, .opacity(0.5)),
			(.background, .background(.token(.primary))),
			(.background, .background(.hex("#0b1120"))),
		]
		for (property, declaration) in declarations {
			#expect(declaration.cssProperty == property, "\(declaration.property) answered .\(declaration.cssProperty.rawValue)")
			#expect(declaration.names(declaration.cssProperty), "\(declaration.property) does not name its projected property")
			#expect(declaration.property == property.rawValue, "\(declaration.property) != \(property.rawValue)")
		}
	}

	// MARK: - the layout budget

	@Test("a declaration keeps the one-word layout budget")
	func declarationFitsTheStride() {
		#expect(MemoryLayout<StyleDecl>.size <= 17, "size was \(MemoryLayout<StyleDecl>.size)")
		#expect(MemoryLayout<StyleDecl>.stride <= 24, "stride was \(MemoryLayout<StyleDecl>.stride)")
		#expect(MemoryLayout<CSSLength>.size == 9)
		#expect(MemoryLayout<CSSLength>.stride == 16)
	}

	// MARK: - MediaQuery

	@Test("MediaQuery renders the one canonical spelling of each condition")
	func mediaQueryText() {
		#expect(MediaQuery.maxWidth(.rem(48)).cssText == "(max-width: 48rem)")
		#expect(MediaQuery.minWidth(.px(768)).cssText == "(min-width: 768px)")
		#expect(MediaQuery.minWidth(.rem(30)).cssText == "(min-width: 30rem)")
		#expect(MediaQuery.maxWidth(.pxDouble(1.5)).cssText == "(max-width: 1.5px)")
		#expect(MediaQuery.prefersColorSchemeDark.cssText == "(prefers-color-scheme: dark)")
		#expect(MediaQuery.prefersReducedMotion.cssText == "(prefers-reduced-motion: reduce)")
		#expect(
			MediaQuery.and(.minWidth(.rem(30)), .maxWidth(.rem(48))).cssText
				== "(min-width: 30rem) and (max-width: 48rem)"
		)
		#expect(
			MediaQuery.and(.and(.minWidth(.rem(30)), .maxWidth(.rem(48))), .prefersColorSchemeDark).cssText
				== "(min-width: 30rem) and (max-width: 48rem) and (prefers-color-scheme: dark)"
		)
		// the query is a value: a breakpoint's unit is a CSSLength, not a typo.
		#expect(MediaQuery.maxWidth(.rem(48)) == MediaQuery.maxWidth(.rem(48)))
		#expect(MediaQuery.maxWidth(.rem(48)) != MediaQuery.maxWidth(.rem(47)))
	}

	@Test("StyleRuleBranch.media(MediaQuery) forwards to the string door byte for byte")
	func typedMediaBranchForwards() {
		let typed = StyleRuleBranch.media(MediaQuery.maxWidth(.rem(48)))
		let raw = StyleRuleBranch.media("(max-width: 48rem)")
		#expect(typed == raw, "the typed branch must fold with its raw spelling")
		#expect(typed.canonicalText == "@media (max-width: 48rem)", "got: \(typed.canonicalText)")
		#expect(typed.canonicalText == raw.canonicalText)

		let dark = StyleRuleBranch.media(.prefersColorSchemeDark)
		#expect(dark.canonicalText == "@media (prefers-color-scheme: dark)", "got: \(dark.canonicalText)")

		// the typed query rides the scoped override the same way the string did:
		// one style, one token, identical bytes.
		let typedStyle = Style([], branches: [.scoped(.media(MediaQuery.maxWidth(.rem(48))), declarations: [.padding(2)])])
		let rawStyle = Style([], branches: [.scoped(.media("(max-width: 48rem)"), declarations: [.padding(2)])])
		#expect(typedStyle == rawStyle)
		#expect(typedStyle.token == rawStyle.token)
		let compiled = StyleCompiler.compile([typedStyle]).css
		#expect(
			compiled == StyleCompiler.compile([rawStyle]).css,
			"the typed branch must compile to the same bytes as its raw spelling"
		)
		#expect(
			compiled.contains("@media (max-width: 48rem){.\(typedStyle.token.cssClass){padding:var(--space-2);}}"),
			"got: \(compiled)"
		)
	}
}
