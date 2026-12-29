import Foundation
import Testing
import WebUIWire

// MARK: - package root
//
// the control-token test reads the *designer's working sheet*, not the embedded
// payload: the claim under test is that every token the wire vocabulary names is a
// selector that file declares. an unreadable path is a failure, never a skip.

/// the package root, found by walking up from this file until `Package.swift` sits beside it.
private func styleCorePackageRoot() -> URL? {
	var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
	for _ in 0..<8 {
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return url
		}
		url = url.deletingLastPathComponent()
	}
	return nil
}

/// the designer's working sheet, or `nil` when the package root could not be found.
private func styleCoreSheet() -> String? {
	guard let root = styleCorePackageRoot() else { return nil }
	let path = root.appendingPathComponent("designer/assets/design-system.css")
	return try? String(contentsOf: path, encoding: .utf8)
}

/// one package-root-relative swift source file, or `nil` when it cannot be read.
private func styleCoreSource(_ relativePath: String) -> String? {
	guard let root = styleCorePackageRoot() else { return nil }
	let path = root.appendingPathComponent(relativePath)
	return try? String(contentsOf: path, encoding: .utf8)
}

/// the split `StyleDecl` source group concatenated in sorted order.
private func styleCoreStyleDeclSource() -> String? {
	let names = [
		"StyleDecl+Composites.swift",
		"StyleDecl+Embedded.swift",
		"StyleDecl+Factories.swift",
		"StyleDecl+Vocabularies.swift",
		"StyleDecl.swift",
	]
	var parts: [String] = []
	for name in names {
		guard let part = styleCoreSource("Sources/WebUIWire/\(name)") else { return nil }
		parts.append(part)
	}
	return parts.joined(separator: "\n")
}

/// whether `css` declares a rule whose selector names `.token`, on a selector boundary.
///
/// a bare `contains(".button")` would pass on `button--primary`, so the character
/// after the token is the check.
private func sheetDeclares(_ token: String, in css: String) -> Bool {
	let needle = "." + token
	var searchRange = css.startIndex..<css.endIndex
	while let found = css.range(of: needle, range: searchRange) {
		let after = found.upperBound
		if after == css.endIndex { return true }
		let next = css[after]
		if !(next.isLetter || next.isNumber || next == "-" || next == "_") { return true }
		searchRange = found.upperBound..<css.endIndex
	}
	return false
}

// MARK: - style core

@Suite("style core")
struct StyleCoreTests {

	// MARK: layout of the wire values

	@Test("a style token is one 64-bit word")
	func styleTokenSize() {
		#expect(MemoryLayout<StyleToken>.size == 8)
	}

	@Test("the inherited control context fits the render frame")
	func inheritedStyleContextSize() {
		#expect(MemoryLayout<InheritedStyleContext>.size <= 12)
		#expect(MemoryLayout<ControlClassSet>.size == 4)
	}

	// MARK: determinism

	@Test("fnv-1a folds a known input to a fixed state and token")
	func fnvDeterminism() {
		// the expected literals are the published fnv-1a 64 values for these bytes
		// with the `0xff` terminator appended. a seed, a prime or a terminator change
		// moves them, which is exactly the regression this pins.
		var webui = StyleHash()
		webui.combine("webui")
		#expect(webui.state == 0x7107_bc38_372b_7a60)
		#expect(webui.token(prefix: "w-") == "w-32x1dt9c")

		var empty = StyleHash()
		empty.combine("")
		#expect(empty.state == 0xaf64_724c_8602_eb6e)

		var nonASCII = StyleHash()
		nonASCII.combine("héllo")
		#expect(nonASCII.state == 0x9e51_09ab_e5d2_f4ad)
	}

	@Test("the base36 suffix is always eight characters")
	func tokenWidth() {
		for prefix in ["w-", "--v-", "i-"] {
			for value in [UInt64(0), 1, 35, 36, 1_000_000, .max] {
				var hash = StyleHash()
				hash.combine("\(value)")
				let token = hash.token(prefix: prefix)
				#expect(token.hasPrefix(prefix))
				#expect(token.count == prefix.count + 8, "\(prefix) token was \(token)")
			}
		}
		// the low 41 bits are the whole suffix, so the top of the word cannot widen it.
		let saturated = StyleHash()
		#expect(saturated.token(prefix: "w-").count == 10)
	}

	@Test("the emitter path writes exactly the class name")
	func tokenWriteBytes() {
		let style = Style([.display(.flex), .padding(4)])
		var bytes: [UInt8] = []
		style.token.writeBytes(into: &bytes)
		#expect(bytes.count == 10)
		#expect(String(decoding: bytes, as: UTF8.self) == style.token.cssClass)
		#expect(style.token.cssClass.hasPrefix("w-"))
	}

	@Test("ten thousand distinct styles mint ten thousand distinct tokens")
	func tokenCollisions() {
		var styles: [Style] = []
		styles.reserveCapacity(10_000)
		for index in 0..<10_000 {
			let branches: [StyleRuleBranch] = index.isMultiple(of: 2) ? [] : [.state(.hover)]
			styles.append(Style([.zIndex(index), .opacity(Double(index % 100) / 100)], branches: branches))
		}
		let tokens = Set(styles.map(\.token))
		#expect(tokens.count == 10_000, "\(10_000 - tokens.count) token collisions")
		#expect(Set(styles).count == 10_000)
	}

	@Test("equal content is an equal style and an equal token")
	func equalContent() {
		let first = Style([.padding(4), .display(.flex)], branches: [.state(.hover)])
		let second = Style([.padding(4), .display(.flex)], branches: [.state(.hover)])
		#expect(first == second)
		#expect(first.token == second.token)
		#expect(first.token.cssClass == second.token.cssClass)
	}

	@Test("a different branch is a different token")
	func branchChangesToken() {
		let plain = Style([.display(.flex)])
		let hover = Style([.display(.flex)], branches: [.state(.hover)])
		let focused = Style([.display(.flex)], branches: [.state(.focus)])
		let child = Style([.display(.flex)], branches: [.child(.tag("span"))])
		let descendant = Style([.display(.flex)], branches: [.descendant(.tag("span"))])
		let tokens = Set([plain.token, hover.token, focused.token, child.token, descendant.token])
		#expect(tokens.count == 5)
	}

	// MARK: declarations

	@Test("the factories emit the declaration the modifiers emit")
	func declarationText() {
		#expect(StyleDecl.display(.flex).property == "display")
		#expect(StyleDecl.display(.flex).value == "flex")
		#expect(StyleDecl.padding(4).property == "padding")
		#expect(StyleDecl.padding(4).value == "var(--space-4)")
		#expect(StyleDecl.padding(.top, 2).property == "padding-top")
		#expect(StyleDecl.margin(.left, 2).property == "margin-left")
		#expect(StyleDecl.minWidth(.px(0)).property == "min-width")
		#expect(StyleDecl.maxHeight(.custom("40vh")).value == "40vh")
		#expect(StyleDecl.border(.hairline, color: .border).value == "var(--border-width) solid var(--color-border)")
		#expect(StyleDecl.cornerRadius(.md).value == "var(--radius-md)")
		#expect(StyleDecl.shadow(.lg).value == "var(--shadow-lg)")
		#expect(StyleDecl.shadow(x: 0, y: 1, blur: 2, color: .borderStrong).value == "0px 1px 2px var(--color-border-strong)")
		#expect(StyleDecl.flex(.fill).value == "1 1 0%")
		#expect(StyleDecl.opacity(1.0).value == "1")
		#expect(StyleDecl.opacity(4).value == "1", "opacity clamps above 1")
		#expect(StyleDecl.scale(1.5).value == "1.5")
		#expect(StyleDecl.rotate(90.0).value == "90deg")
		#expect(StyleDecl.transform(.translate(.percent(-50), .percent(-50))).value == "translate(-50%, -50%)")
		#expect(StyleDecl.clipPath(.inset(round: .full)).value == "inset(0 round var(--radius-full))")
		#expect(StyleDecl.accentColor(.primary).property == "accent-color")
		#expect(StyleDecl.lineClamp(3).value == "3")
		#expect(StyleDecl.boxOrient(.vertical).property == "-webkit-box-orient")
		#expect(StyleDecl.userSelect(.none).value == "none")
		#expect(StyleDecl.borderColor(.border).property == "border-color")
		#expect(StyleDecl.borderColor(.border).value == "var(--color-border)")
		#expect(StyleDecl.textTransform(.uppercase).property == "text-transform")
		#expect(StyleDecl.textTransform(.uppercase).value == "uppercase")
		#expect(StyleDecl.letterSpacing(.em(0.05)).property == "letter-spacing")
		#expect(StyleDecl.letterSpacing(.em(0.05)).value == "0.05em")
		#expect(StyleDecl.boxSizing(.borderBox).property == "box-sizing")
		#expect(StyleDecl.boxSizing(.borderBox).value == "border-box")
		#expect(StyleDecl.gridTemplateColumns(GridTemplate([.auto, .fr(1)])).property == "grid-template-columns")
		#expect(StyleDecl.gridTemplateColumns(GridTemplate([.auto, .fr(1)])).value == "auto 1fr")
		#expect(StyleDecl.margin(.left, CSSLength.px(8)).property == "margin-left")
		#expect(StyleDecl.margin(.left, CSSLength.px(8)).value == "8px")
		#expect(StyleDecl.padding(.right, CSSLength.rem(1.5)).property == "padding-right")
		#expect(StyleDecl.padding(.right, CSSLength.rem(1.5)).value == "1.5rem")
	}

	@Test("the raw door traps on author text and rawIfValid is the failable door")
	func rawDoorsSplit() {
		let declaration = StyleDecl.raw(.custom("--brand"), "var(--color-primary-500)")
		#expect(declaration.property == "--brand")
		#expect(declaration.value == "var(--color-primary-500)")
		#expect(StyleDecl.raw(.backgroundColor, "color-mix(in srgb, red 40%, blue)").property == "background-color")
		#expect(StyleDecl.rawIfValid(.custom("--brand"), "var(--color-primary-500)") == declaration)
		#expect(StyleDecl.rawIfValid(.color, "red;") == nil)
	}

	@Test("the raw door rejects every payload that ends a declaration or escapes the style element")
	func rawRejectsInjection() {
		let payloads = [
			"red;",
			"red }",
			"{ color: red",
			"red /* unterminated",
			"red</style><script>alert(1)</script>",
			"red</STYLE>",
		]
		for payload in payloads {
			#expect(StyleDecl.rawIfValid(.color, payload) == nil, "rawIfValid accepted \(payload)")
		}
		#expect(StyleDecl.rawIfValid(.color, "") == nil)
		#expect(StyleDecl.rawIfValid(.custom("bad name"), "red") == nil)
		#expect(StyleDecl.rawIfValid(.custom("9lives"), "red") == nil)
		#expect(StyleDecl.rawIfValid(.custom(""), "red") == nil)
		#expect(StyleDecl.rawIfValid(.custom("--"), "red") == nil)
	}

	@Test("the raw door accepts a value it can prove safe")
	func rawAcceptsBenign() {
		let declaration = StyleDecl.raw(.custom("--brand"), "var(--color-primary-500)")
		#expect(declaration.property == "--brand")
		#expect(declaration.value == "var(--color-primary-500)")
		#expect(StyleDecl.rawIfValid(.backgroundColor, "color-mix(in srgb, red 40%, blue)") != nil)
	}

	@Test("the authored raw door traps through a precondition over the failable validator")
	func rawDoorTrapsOnUnsafeAuthorship() throws {
		// the trap aborts the process, and this suite has no subprocess
		// fixture to catch it, so the door's shape is pinned structurally: the
		// non-optional `raw` guards on `rawIfValid` and traps in its else
		// branch, and the failable twin is the optional door. the rejection
		// table itself is pinned behaviourally above.
		let source = try #require(
			styleCoreStyleDeclSource(),
			"could not read the Sources/WebUIWire/StyleDecl*.swift group from the package root"
		)
		let signature = "public static func raw(_ property: CSSProperty, _ value: String) -> StyleDecl {"
		let start = try #require(source.range(of: signature), "the non-optional raw door signature is gone")
		let rest = source[start.upperBound...]
		let lines = rest.split(separator: "\n", omittingEmptySubsequences: false)
		let closingIndex = try #require(
			lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "}" && $0.count == 2 }),
			"the raw door body did not close where expected"
		)
		let body = lines[..<closingIndex].joined(separator: "\n")
		#expect(body.contains("rawIfValid(property, value)"), "raw no longer consults rawIfValid: \(body)")
		#expect(body.contains("preconditionFailure("), "raw no longer traps on invalid authorship: \(body)")
		#expect(
			source.contains("public static func rawIfValid(_ property: CSSProperty, _ value: String) -> StyleDecl?"),
			"the failable raw door is no longer optional"
		)
	}

	// MARK: the expanded property vocabulary

	@Test("cssProperty is total and names the emitted property")
	func cssPropertyIsTotalAndTruthful() {
		let edgeCases: [(property: CSSProperty, declaration: StyleDecl)] = [
			(.borderColor, .borderColor(.border)),
			(.textTransform, .textTransform(.capitalize)),
			(.letterSpacing, .letterSpacing(.rem(0.1))),
			(.boxSizing, .boxSizing(.contentBox)),
			(.gridTemplateColumns, .gridTemplateColumns(GridTemplate([.auto, .fr(1)]))),
			(.minWidth, .minWidth(.px(4))),
			(.minHeight, .minHeight(.px(4))),
			(.maxWidth, .maxWidth(.px(4))),
			(.flexWrap, .flexWrap(.wrap)),
			(.boxShadow, .shadow(.sm)),
			(.boxShadow, .shadow(x: 0, y: 1, blur: 2, color: .borderStrong)),
			(.lineHeight, .lineHeight(1.5)),
			(.whiteSpace, .whiteSpace(.nowrap)),
			(.border, .border(.hairline, color: .border)),
			(.padding, .padding(4)),
			(.padding, .padding(.px(4))),
			(.padding, .padding(vertical: 2, horizontal: 4)),
			(.paddingTop, .padding(.top, 2)),
			(.paddingRight, .padding(.right, CSSLength.px(2))),
			(.paddingBottom, .padding(.bottom, 2)),
			(.paddingLeft, .padding(.left, CSSLength.rem(1))),
			(.margin, .margin(2)),
			(.margin, .margin(.px(2))),
			(.marginTop, .margin(.top, 2)),
			(.marginRight, .margin(.right, CSSLength.px(2))),
			(.marginBottom, .margin(.bottom, 2)),
			(.marginLeft, .margin(.left, CSSLength.rem(1))),
		]
		for entry in edgeCases {
			#expect(entry.declaration.names(entry.declaration.cssProperty), "\(entry.declaration.property) answered .\(entry.declaration.cssProperty.rawValue)")
			#expect(entry.declaration.cssProperty == entry.property, "\(entry.declaration.property) answered .\(entry.declaration.cssProperty.rawValue)")
		}

		let customCases: [(CSSProperty, StyleDecl)] = [
			(.custom("max-height"), .maxHeight(.px(4))),
			(.custom("border-top"), .borderTop(.hairline, color: .border)),
			(.custom("border-bottom"), .borderBottom(.hairline, color: .border)),
			(.custom("border-inline-start"), .borderInlineStart(.hairline, color: .border)),
			(.custom("margin-inline-start"), .marginInlineStart(2)),
			(.custom("margin-inline-end"), .marginInlineEnd(2)),
			(.custom("top"), .top(.px(0))),
			(.custom("right"), .right(.px(0))),
			(.custom("bottom"), .bottom(.px(0))),
			(.custom("left"), .left(.px(0))),
			(.custom("--brand"), .raw(.custom("--brand"), "red")),
		]
		for (property, declaration) in customCases {
			#expect(declaration.names(declaration.cssProperty), "\(declaration.property) answered .\(declaration.cssProperty.rawValue)")
			#expect(declaration.cssProperty == property, "\(declaration.property) answered .\(declaration.cssProperty.rawValue)")
		}

		let allCases: [StyleDecl] = [
			.background(.background), .backgroundColor(.primary), .color(.primary), .accentColor(.primary),
			.fontSize(.xs), .fontSize(.px(12)), .fontWeight(.semibold), .fontFamily(.mono),
			.fontStyle(.italic), .textAlign(.center), .gap(2), .gap(.px(2)),
			.display(.flex), .flex(.fill), .flexShrink(2), .flexDirection(.column),
			.alignItems(.center), .alignSelf(.center), .justifyContent(.center),
			.position(.relative), .zIndex(2), .cornerRadius(.md), .cornerRadius(.px(4)),
			.clipPath(.inset(round: .full)), .transform(.none), .translate(x: .px(1), y: .px(2)),
			.scale(1), .rotate(0), .opacity(0.5), .blur(.px(2)),
			.lineClamp(2), .boxOrient(.vertical), .userSelect(.none), .cursor(.pointer),
			.touchAction(.manipulation), .outline(.none), .set(StyleVar<Space>("gutter", file: "style-core", line: 1), 2),
		]
		for declaration in allCases {
			#expect(declaration.names(declaration.cssProperty), "\(declaration.property) answered .\(declaration.cssProperty.rawValue)")
		}
	}

	@Test("edge margin and padding declarations answer the per-edge property")
	func edgePropertiesPerEdge() {
		let edges: [(edge: Edge, name: String, margin: CSSProperty, padding: CSSProperty)] = [
			(.top, "top", .marginTop, .paddingTop),
			(.right, "right", .marginRight, .paddingRight),
			(.bottom, "bottom", .marginBottom, .paddingBottom),
			(.left, "left", .marginLeft, .paddingLeft),
		]
		for entry in edges {
			let marginSpace = StyleDecl.margin(entry.edge, Space(2))
			let marginLength = StyleDecl.margin(entry.edge, CSSLength.px(8))
			let paddingSpace = StyleDecl.padding(entry.edge, Space(2))
			let paddingLength = StyleDecl.padding(entry.edge, CSSLength.px(8))
			#expect(marginSpace.property == "margin-\(entry.name)")
			#expect(marginLength.property == "margin-\(entry.name)")
			#expect(paddingSpace.property == "padding-\(entry.name)")
			#expect(paddingLength.property == "padding-\(entry.name)")
			// both the space and the length variant of each edge answer that
			// edge's enum case, never the shorthand and never another side.
			#expect(marginSpace.cssProperty == entry.margin)
			#expect(marginLength.cssProperty == entry.margin)
			#expect(marginSpace.names(entry.margin))
			#expect(marginLength.names(entry.margin))
			#expect(paddingSpace.cssProperty == entry.padding)
			#expect(paddingLength.cssProperty == entry.padding)
			#expect(paddingSpace.names(entry.padding))
			#expect(paddingLength.names(entry.padding))
		}
	}

	@Test("the property vocabulary carries thirty-nine named cases and the custom door")
	func cssPropertyVocabulary() {
		let named: [(CSSProperty, String)] = [
			(.backgroundColor, "background-color"), (.color, "color"), (.fontSize, "font-size"),
			(.fontWeight, "font-weight"), (.fontFamily, "font-family"), (.textAlign, "text-align"),
			(.padding, "padding"), (.margin, "margin"), (.width, "width"), (.height, "height"),
			(.maxWidth, "max-width"), (.display, "display"), (.flex, "flex"),
			(.flexDirection, "flex-direction"), (.border, "border"), (.borderRadius, "border-radius"),
			(.gap, "gap"), (.alignItems, "align-items"), (.placeItems, "place-items"),
			(.overflow, "overflow"), (.gridTemplateColumns, "grid-template-columns"),
			(.borderColor, "border-color"), (.boxShadow, "box-shadow"), (.lineHeight, "line-height"),
			(.minWidth, "min-width"), (.minHeight, "min-height"), (.whiteSpace, "white-space"),
			(.textTransform, "text-transform"), (.letterSpacing, "letter-spacing"),
			(.boxSizing, "box-sizing"), (.flexWrap, "flex-wrap"),
			(.marginTop, "margin-top"), (.marginRight, "margin-right"),
			(.marginBottom, "margin-bottom"), (.marginLeft, "margin-left"),
			(.paddingTop, "padding-top"), (.paddingRight, "padding-right"),
			(.paddingBottom, "padding-bottom"), (.paddingLeft, "padding-left"),
		]
		#expect(named.count == 39)
		for (property, rawValue) in named {
			#expect(property.rawValue == rawValue)
		}
		#expect(CSSProperty.custom("--brand").rawValue == "--brand")
	}

	@Test("grid tracks spell every shape through writeCSS")
	func gridTracks() {
		#expect(GridTrack.auto.cssText == "auto")
		#expect(GridTrack.minContent.cssText == "min-content")
		#expect(GridTrack.maxContent.cssText == "max-content")
		#expect(GridTrack.px(120).cssText == "120px")
		#expect(GridTrack.percent(50).cssText == "50%")
		#expect(GridTrack.fr(1).cssText == "1fr")
		#expect(GridTrack.fr(2.5).cssText == "2.5fr")
		#expect(GridTrack.minmax(.px(120), .fr(1)).cssText == "minmax(120px,1fr)")
		#expect(GridTrack.repeatCount(3, .fr(1)).cssText == "repeat(3,1fr)")
		#expect(GridTemplate([.auto, .minmax(.px(120), .fr(1)), .repeatCount(2, .percent(25))]).cssText
			== "auto minmax(120px,1fr) repeat(2,25%)")
		#expect(GridTemplate([]).cssText == "")
	}

	@Test("text transform and box sizing spell their raw css words")
	func textTransformAndBoxSizingValues() {
		let transforms: [(TextTransformValue, String)] = [
			(.none, "none"), (.capitalize, "capitalize"), (.uppercase, "uppercase"), (.lowercase, "lowercase"),
		]
		#expect(TextTransformValue.allCases.count == transforms.count)
		for (value, expected) in transforms {
			#expect(value.rawValue == expected)
			var bytes: [UInt8] = []
			value.writeCSS(into: &bytes)
			#expect(String(decoding: bytes, as: UTF8.self) == expected)
			let declaration = StyleDecl.textTransform(value)
			#expect(declaration.property == "text-transform")
			#expect(declaration.value == expected)
			#expect(declaration.cssProperty == .textTransform)
		}

		let sizings: [(BoxSizingValue, String)] = [
			(.contentBox, "content-box"), (.borderBox, "border-box"),
		]
		#expect(BoxSizingValue.allCases.count == sizings.count)
		for (value, expected) in sizings {
			#expect(value.rawValue == expected)
			var bytes: [UInt8] = []
			value.writeCSS(into: &bytes)
			#expect(String(decoding: bytes, as: UTF8.self) == expected)
			let declaration = StyleDecl.boxSizing(value)
			#expect(declaration.property == "box-sizing")
			#expect(declaration.value == expected)
			#expect(declaration.cssProperty == .boxSizing)
		}
	}

	// MARK: style variables

	@Test("a style variable is a typed --v- custom property")
	func styleVarName() {
		let gutter = StyleVar<Space>("gutter")
		#expect(gutter.cssName.hasPrefix("--v-"))
		#expect(gutter.cssName.count == 12)

		// the same site mints the same name; a different key at the same site does not.
		let sameSite = StyleVar<Space>("gutter", file: #fileID, line: 7)
		let sameAgain = StyleVar<Space>("gutter", file: #fileID, line: 7)
		let otherKey = StyleVar<Space>("padding", file: #fileID, line: 7)
		let otherLine = StyleVar<Space>("gutter", file: #fileID, line: 8)
		#expect(sameSite.cssName == sameAgain.cssName)
		#expect(otherKey.cssName != sameSite.cssName)
		#expect(otherLine.cssName != sameSite.cssName)

		let declaration = StyleDecl.set(sameSite, 4)
		#expect(declaration.property == sameSite.cssName)
		#expect(declaration.value == "var(--space-4)")
	}

	// MARK: control vocabulary

	@Test("all seventeen control tokens are declared by the design-system sheet")
	func controlTokensExistInSheet() throws {
		guard let css = styleCoreSheet() else {
			#expect(Bool(false), "could not read designer/assets/design-system.css from the package root")
			return
		}
		#expect(ControlClass.allCases.count == 17)
		for token in ControlClass.allCases {
			#expect(css.contains(token.cssClass), "\(token.cssClass) is not literally in design-system.css")
			#expect(sheetDeclares(token.cssClass, in: css), "\(token.cssClass) is not a declared selector")
		}
		// the class the host copy invented: the sheet has never declared it, which is
		// why the wire conformance must not emit it.
		#expect(!sheetDeclares("toggle--button", in: css))
	}

	@Test("the control class set packs, tests and unions tokens")
	func controlClassSet() {
		let set: ControlClassSet = [.button, .buttonGhost]
		#expect(set.contains(.button))
		#expect(set.contains(.buttonGhost))
		#expect(!set.contains(.buttonPrimary))
		#expect(set.rawValue == (1 << 0) | (1 << 4))
		#expect(ControlClassSet([.button, .buttonGhost]) == set)
		#expect(set.union(.buttonSmall).contains(.buttonSmall))
		#expect(set.classes == [.button, .buttonGhost])
		#expect(ControlClassSet().rawValue == 0)
	}

	@Test("every control style emits only declared tokens")
	func controlStyleTokens() throws {
		guard let css = styleCoreSheet() else {
			#expect(Bool(false), "could not read designer/assets/design-system.css from the package root")
			return
		}
		let buttonStyles: [any ButtonStyle] = [
			PrimaryButtonStyle(), SecondaryButtonStyle(), OutlineButtonStyle(),
			GhostButtonStyle(), DangerButtonStyle(), SuccessButtonStyle(),
			WarningButtonStyle(), BorderedProminentButtonStyle(), BorderedButtonStyle(),
			PlainButtonStyle(),
		]
		let toggleStyles: [any ToggleStyle] = [
			SwitchToggleStyle(), CheckboxToggleStyle(), ButtonToggleStyle(),
		]
		let pickerStyles: [any PickerStyle] = [
			MenuPickerStyle(), SegmentedPickerStyle(), InlinePickerStyle(), RadioGroupPickerStyle(),
		]
		let progressStyles: [any ProgressViewStyle] = [
			LinearProgressViewStyle(), CircularProgressViewStyle(),
		]
		let all = buttonStyles.flatMap { $0.controlClasses }
			+ toggleStyles.flatMap { $0.controlClasses }
			+ pickerStyles.flatMap { $0.controlClasses }
			+ progressStyles.flatMap { $0.controlClasses }
		#expect(!all.isEmpty)
		for token in all {
			#expect(css.contains(token.cssClass), "\(token.cssClass) is not literally in design-system.css")
			#expect(sheetDeclares(token.cssClass, in: css), "\(token.cssClass) is not a declared selector")
		}
		#expect(ButtonToggleStyle().controlClasses == [.toggle, .button])
	}

	@Test("a control size round-trips through its one-byte wire code")
	func controlSizeWireIndex() {
		for size in ControlSize.allCases {
			#expect(size.wireIndex != 0)
			#expect(ControlSize(wireIndex: size.wireIndex) == size)
		}
		#expect(ControlSize(wireIndex: 0) == nil)
		#expect(ControlSize(wireIndex: 255) == nil)
	}

	// MARK: selectors, scopes and layers

	@Test("a sheet class token resolves into a stored selector")
	func selectorTargetFromSheetToken() {
		#expect(SelectorTarget.sheet(ControlClass.button).cssText == ".button")
		#expect(SelectorTarget.any.cssText == "*")
		#expect(SelectorTarget.tag("span").cssText == "span")
		#expect(SelectorTarget.attribute(.equals("data-state", "open")).cssText == "[data-state=open]")
		#expect(SelectorTarget.attribute(.present("disabled")).cssText == "[disabled]")
		#expect(SelectorTarget.style(Style([.display(.flex)])).cssText.hasPrefix(".w-"))
	}

	@Test("the cascade layer order places the host layer last")
	func cascadeLayerOrder() {
		#expect(CascadeLayer.orderStatement == "@layer webui, webui.utilities, host;")
		#expect(CascadeLayer.utilities.rawValue == "webui.utilities")
		#expect(CascadeLayer.allCases == [.webui, .utilities, .host])
	}

	@Test("the empty scope declares no styles")
	func emptyScope() {
		#expect(EmptyStyleScope.allStyles.isEmpty)
	}
}
