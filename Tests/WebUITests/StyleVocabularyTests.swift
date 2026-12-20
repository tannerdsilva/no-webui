import Testing
import Foundation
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
		#expect(CSSColor.hex(HexColor("#a5b4fc")!).cssText == "#a5b4fc")
		#expect(CSSColor.rgba(r: 6, g: 9, b: 16, a: 0.72).cssText == "rgba(6, 9, 16, 0.72)")
		#expect(CSSColor.rgba(r: 255, g: 0, b: 0, a: 1).cssText == "rgba(255, 0, 0, 1)")
		#expect(CSSColor.transparent.cssText == "transparent")
		#expect(CSSColor.inherit.cssText == "inherit")
		#expect(CSSColor.current.cssText == "currentColor")

		let colors: [CSSColor] = [
			.token(.danger),
			.hex(HexColor("#0b1120")!),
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
		#expect(valueText(HexColor("#abc")!) == "#abc")
	}

	@Test("HexColor validates at init and canonicalises")
	func hexColorValidation() {
		#expect(HexColor("#abc")?.text == "#abc")
		#expect(HexColor("#aabbcc")?.text == "#aabbcc")
		#expect(HexColor("#aabbccdd")?.text == "#aabbccdd")
		#expect(HexColor("#A5B4FC")?.text == "#a5b4fc")
		#expect(HexColor("#aabbcc") == HexColor("#AABBCC"))
		#expect(HexColor("#aabbcc")?.cssText == "#aabbcc")

		// refused: wrong digit count, non-hex digits, no leading `#`
		#expect(HexColor("#12") == nil)
		#expect(HexColor("#gggggg") == nil)
		#expect(HexColor("abc") == nil)
		#expect(HexColor("#abcd") == nil)
		#expect(HexColor("") == nil)
		#expect(HexColor("#") == nil)
		#expect(HexColor("#1234567") == nil)
		#expect(HexColor("#12345g") == nil)
		#expect(HexColor("#12 3456") == nil)
		#expect(HexColor("##aabbcc") == nil)
	}

	@Test("the colour declarations take either door without ambiguity")
	func colorOverloads() {
		// the ColorToken door keeps working beside the CSSColor one.
		#expect(text(.color(.primary)) == "color:var(--color-primary-500);")
		#expect(text(.background(.backgroundSubtle)) == "background:var(--color-bg-subtle);")
		#expect(text(.backgroundColor(.success)) == "background-color:var(--color-success);")
		#expect(text(.borderColor(.border)) == "border-color:var(--color-border);")

		// the CSSColor door.
		#expect(text(.color(.hex(HexColor("#a5b4fc")!))) == "color:#a5b4fc;")
		#expect(text(.background(.hex(HexColor("#0b1120")!))) == "background:#0b1120;")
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
		#expect(StyleDecl.color(.hex(HexColor("#abc")!)).property == "color")
		#expect(StyleDecl.color(.hex(HexColor("#abc")!)).value == "#abc")
		#expect(StyleDecl.color(.hex(HexColor("#abc")!)).cssProperty == .color)
		#expect(StyleDecl.backgroundColor(.transparent).cssProperty == .backgroundColor)
		#expect(StyleDecl.borderColor(.inherit).cssProperty == .borderColor)
		#expect(StyleDecl.background(.hex(HexColor("#0b1120")!)).property == "background")

		let variable = StyleVar<CSSColor>("accent", file: "s-b01", line: 7)
		#expect(text(.set(variable, .hex(HexColor("#a5b4fc")!))) == "\(variable.cssName):#a5b4fc;")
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

	// MARK: - the layout budget

	@Test("a declaration keeps the one-word layout budget")
	func declarationFitsTheStride() {
		#expect(MemoryLayout<StyleDecl>.size <= 17, "size was \(MemoryLayout<StyleDecl>.size)")
		#expect(MemoryLayout<StyleDecl>.stride <= 24, "stride was \(MemoryLayout<StyleDecl>.stride)")
		#expect(MemoryLayout<CSSLength>.size == 9)
		#expect(MemoryLayout<CSSLength>.stride == 16)
	}
}
