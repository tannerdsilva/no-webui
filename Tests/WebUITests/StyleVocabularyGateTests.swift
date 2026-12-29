import Testing
import Foundation
import WebUIWire

// the B-D1 style-vocabulary gate: the B1 additions (S-B01 + S-B02) stay on the
// host side of the embedded fence, their declarations project and emit what
// they name, and the `StyleDecl` / `CSSLength` / `CSSProperty` vocabulary keeps
// its measured shape.
//
// the suite is self-contained: the source scan reads the repository through
// `#filePath`, and the emit checks go through the one byte sink (`writeCSS`).
// a failure here names the offending identifier, line, or declaration — never
// a bare false.

// MARK: - harness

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

/// the property the declaration's byte sink writes.
private func propertyBytes(_ declaration: StyleDecl) -> String {
	var bytes: [UInt8] = []
	declaration.writeProperty(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

/// the value the declaration's byte sink writes.
private func valueBytes(_ declaration: StyleDecl) -> String {
	var bytes: [UInt8] = []
	declaration.writeValue(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

/// the css text of one writable value, through its own byte sink.
private func written<V: CSSWritable>(_ value: V) -> String {
	var bytes: [UInt8] = []
	value.writeCSS(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

/// the declaration as a style attribute spells it: `property: value;`.
private func attributeText(_ declaration: StyleDecl) -> String {
	declaration.property + ": " + declaration.value + ";"
}

/// the repository root: walk up from this test file to the manifest.
private func packageRoot() -> URL {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return url
		}
	}
	return url
}

// MARK: - T1: the embedded fence audit

/// the host-only identifiers B1 introduced — the set the embedded build must
/// never compile. the types first, then the enum members (`ColorToken`'s 13
/// added roles, the three viewport-height units, `PositionValue.static`,
/// `OutlineValue.dashed`).
private enum FenceAudit {
	/// the 19 host-only types S-B01 / S-B02 added.
	static let types: [String] = [
		"CSSColor", "HexColor", "GridRepeat", "FontVariantNumericValue", "WordBreakValue",
		"OverflowWrapValue", "TextOverflowValue", "TextDecorationValue", "ObjectFitValue",
		"PointerEventsValue", "BorderStyleValue", "PlaceItemsValue", "ResizeValue",
		"BorderCollapseValue", "TransitionEasing", "FilterValue", "Transition",
		"CSSColorStop", "CSSImage",
	]

	/// the host-only enum members B1 added.
	static let members: [String] = [
		"primarySoft", "primaryStrong", "successSoft", "successStrong", "warningSoft",
		"warningStrong", "dangerSoft", "dangerStrong", "infoSoft", "infoStrong",
		"textSecondary", "white", "surface", "dvh", "svh", "lvh", "`static`", "dashed",
	]

	/// the audit set: 19 types + 18 members.
	static let identifiers: [String] = types + members

	/// the files the fence audit scans.
	static let files: [String] = [
		"Sources/WebUIWire/StyleDecl+Composites.swift",
		"Sources/WebUIWire/StyleDecl+Embedded.swift",
		"Sources/WebUIWire/StyleDecl+Factories.swift",
		"Sources/WebUIWire/StyleDecl+Vocabularies.swift",
		"Sources/WebUIWire/StyleDecl.swift",
		"Sources/WebUIWire/Tokens.swift",
		"Sources/WebUIWire/CSSLength.swift",
		"Sources/WebUIWire/SurfacePalette.swift",
	]
}

/// one `#if` frame on the source scanner's stack.
private struct FenceFrame {
	enum Polarity {
		case notEmbedded
		case embedded
		case other
	}

	var polarity: Polarity
	/// whether the currently active branch is the `#if` branch (`#else` flips
	/// it and swaps the polarity).
	var trueBranch: Bool
}

/// one code occurrence of an audit identifier in a scanned source file.
private struct FenceOccurrence {
	let file: String
	let line: Int
	let identifier: String
	let embeddedVisible: Bool
}

/// per-identifier occurrence counts for one file.
private struct ScanCounts {
	var visible = 0
	var excluded = 0
}

/// strip `//` comments and string-literal contents from one line of swift, so
/// the scan reads identifiers in code only: prose in a doc comment or a css
/// keyword inside a string literal is not a symbol the embedded build compiles.
private func codeOnly(_ line: String) -> String {
	var out: [Character] = []
	out.reserveCapacity(line.count)
	let chars = Array(line)
	var i = 0
	var inString = false
	while i < chars.count {
		let c = chars[i]
		if inString {
			if c == "\\" {
				i += 2
				continue
			}
			if c == "\"" { inString = false }
			i += 1
			continue
		}
		if c == "/", i + 1 < chars.count, chars[i + 1] == "/" { break }
		if c == "\"" {
			inString = true
			i += 1
			continue
		}
		out.append(c)
		i += 1
	}
	return String(out)
}

/// whether `character` can sit inside a swift identifier.
private func isIdentifierCharacter(_ character: Character) -> Bool {
	character == "_" || character.isLetter || character.isNumber
}

/// whether `identifier` occurs in `code` as a whole identifier (never inside a
/// longer one); a backticked identifier (`\`static\``) matches its backticked
/// spelling verbatim.
private func containsIdentifier(_ identifier: String, in code: String) -> Bool {
	if identifier.hasPrefix("`") {
		return code.contains(identifier)
	}
	guard code.contains(identifier) else { return false }
	let chars = Array(code)
	let target = Array(identifier)
	guard !target.isEmpty, chars.count >= target.count else { return false }
	var i = 0
	while i <= chars.count - target.count {
		if Array(chars[i..<(i + target.count)]) == target {
			let before: Character = i > 0 ? chars[i - 1] : " "
			let after: Character = i + target.count < chars.count ? chars[i + target.count] : " "
			if !isIdentifierCharacter(before), !isIdentifierCharacter(after) { return true }
		}
		i += 1
	}
	return false
}

/// scan one source file for the audit identifiers and the embedded visibility
/// of every line, tracking `#if !hasFeature(Embedded)`, `#if hasFeature(Embedded)`,
/// `#else` and `#endif` nesting of either polarity.
///
/// a line is embedded-visible iff every enclosing frame's active branch is
/// compiled in an embedded build: inside `#if !hasFeature(Embedded)` the true
/// branch is excluded (the `#else` branch is visible), and inside
/// `#if hasFeature(Embedded)` the true branch is visible (the `#else` branch is
/// excluded). an unknown condition is treated as embedded-visible, so a new
/// `#if` cannot hide a violation.
private func scanFence(file: String, source: String) -> [FenceOccurrence] {
	var occurrences: [FenceOccurrence] = []
	var stack: [FenceFrame] = []
	let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
	for (index, raw) in lines.enumerated() {
		let trimmed = raw.trimmingCharacters(in: .whitespaces)
		if trimmed.hasPrefix("#if") {
			let condition = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
			if condition == "!hasFeature(Embedded)" {
				stack.append(FenceFrame(polarity: .notEmbedded, trueBranch: true))
			} else if condition == "hasFeature(Embedded)" {
				stack.append(FenceFrame(polarity: .embedded, trueBranch: true))
			} else {
				stack.append(FenceFrame(polarity: .other, trueBranch: true))
			}
			continue
		}
		if trimmed.hasPrefix("#elseif") {
			if !stack.isEmpty { stack[stack.count - 1].trueBranch = false }
			continue
		}
		if trimmed.hasPrefix("#else") {
			if !stack.isEmpty {
				switch stack[stack.count - 1].polarity {
					case .notEmbedded: stack[stack.count - 1].polarity = .embedded
					case .embedded: stack[stack.count - 1].polarity = .notEmbedded
					case .other: stack[stack.count - 1].polarity = .other
				}
			}
			continue
		}
		if trimmed.hasPrefix("#endif") {
			if !stack.isEmpty { stack.removeLast() }
			continue
		}
		var embeddedVisible = true
		for frame in stack {
			switch frame.polarity {
				case .notEmbedded:
					if frame.trueBranch { embeddedVisible = false }
				case .embedded:
					if !frame.trueBranch { embeddedVisible = false }
				case .other:
					break
			}
		}
		let code = codeOnly(String(raw))
		if code.isEmpty { continue }
		for identifier in FenceAudit.identifiers {
			if containsIdentifier(identifier, in: code) {
				occurrences.append(
					FenceOccurrence(
						file: file,
						line: index + 1,
						identifier: identifier,
						embeddedVisible: embeddedVisible
					)
				)
			}
		}
	}
	return occurrences
}

@Suite("StyleVocabularyGate")
struct StyleVocabularyGateTests {

	// MARK: - T1: embedded fence audit

	@Test("T1 every B1 host-only identifier stays inside the embedded fence")
	func embeddedFenceAudit() throws {
		#expect(!FenceAudit.identifiers.isEmpty, "the audit set must not be empty")
		#expect(FenceAudit.identifiers.count == 37, "audit set count was \(FenceAudit.identifiers.count)")

		let root = packageRoot()
		var occurrences: [FenceOccurrence] = []
		for file in FenceAudit.files {
			let url = root.appendingPathComponent(file)
			let source = try String(contentsOf: url, encoding: .utf8)
			#expect(!source.isEmpty, "\(file) was empty")
			occurrences.append(contentsOf: scanFence(file: file, source: source))
		}

		var counts: [String: [String: ScanCounts]] = [:]
		for occurrence in occurrences {
			var perFile = counts[occurrence.file] ?? [:]
			var entry = perFile[occurrence.identifier] ?? ScanCounts()
			if occurrence.embeddedVisible {
				entry.visible += 1
			} else {
				entry.excluded += 1
			}
			perFile[occurrence.identifier] = entry
			counts[occurrence.file] = perFile
		}

		// every identifier must be found at least once, so the gate cannot pass
		// vacuously when a declaration is renamed or moved out of the scan.
		let found = Set(occurrences.map(\.identifier))
		let missing = FenceAudit.identifiers.filter { !found.contains($0) }

		// the full per-file / per-identifier count table rides the failure message.
		var table: [String] = []
		for file in FenceAudit.files {
			let perFile = counts[file] ?? [:]
			for identifier in FenceAudit.identifiers {
				let entry = perFile[identifier] ?? ScanCounts()
				table.append("\(file) \(identifier): visible=\(entry.visible) excluded=\(entry.excluded)")
			}
		}
		let tableText = table.joined(separator: "\n")

		let violations = occurrences.filter(\.embeddedVisible)
		let violationText = violations
			.map { "\($0.file):\($0.line) \($0.identifier)" }
			.joined(separator: ", ")

		#expect(
			missing.isEmpty,
			"audit identifiers never found in the scanned files: \(missing.joined(separator: ", "))\nper-file/per-identifier counts:\n\(tableText)"
		)
		#expect(
			violations.isEmpty,
			"embedded-visible occurrences of host-only identifiers: [\(violationText)]\nper-file/per-identifier counts:\n\(tableText)"
		)
	}

	// MARK: - T2: declaration projection / emit matrix

	@Test("T2 every new B1 declaration projects and emits exactly")
	func declarationProjectionMatrix() {
		// every new S-B01 + S-B02 declaration, its label, and whether the closed
		// `CSSProperty` vocabulary does not carry its name (so `cssProperty` is
		// `.custom(<property>)`). the `.custom` projections are: the physical
		// border edge (`border-top` / `border-right` / `border-bottom` /
		// `border-left`), `position` (`PositionValue.static`) and `outline`
		// (`OutlineValue`). `background` is a named case again (B1 veto fix), so
		// `.background(...)` projects `.background`.
		let matrix: [(label: String, declaration: StyleDecl, customProjection: Bool)] = [
			// grid tracks
			(
				"gridTemplateColumns(.adaptive(minimum: 320))",
				.gridTemplateColumns(.adaptive(minimum: 320)),
				false
			),
			(
				"gridColumns(.adaptive(minimum: 320, maximum: 2, fill: true))",
				.gridColumns(.adaptive(minimum: 320, maximum: 2, fill: true)),
				false
			),
			(
				"gridTemplateColumns([.rem(7.5), .minmax(.px(0), .fr(1))])",
				.gridTemplateColumns(GridTemplate([.rem(7.5), .minmax(.px(0), .fr(1))])),
				false
			),
			// typed colours
			("color(.token(.primary))", .color(.token(.primary)), false),
			("color(.token(.white))", .color(.token(.white)), false),
			("background(.hex(HexColor(\"#0b1120\")))", .background(.hex(HexColor(validating: "#0b1120")!)), false),
			("background(.token(.surface))", .background(.token(.surface)), false),
			(
				"backgroundColor(.rgba(r: 6, g: 9, b: 16, a: 0.72))",
				.backgroundColor(.rgba(r: 6, g: 9, b: 16, a: 0.72)),
				false
			),
			("borderColor(.transparent)", .borderColor(.transparent), false),
			("color(.inherit)", .color(.inherit), false),
			("backgroundColor(.current)", .backgroundColor(.current), false),
			// spacing pairs
			("margin(vertical: .zero, horizontal: .auto)", .margin(vertical: .zero, horizontal: .auto), false),
			(
				"padding(vertical: .px(4), horizontal: .pxDouble(8.5))",
				.padding(vertical: .px(4), horizontal: .pxDouble(8.5)),
				false
			),
			// numeric font weight
			("fontWeight(650)", .fontWeight(650), false),
			// viewport-height units
			("height(.dvh(100))", .height(.dvh(100)), false),
			("minHeight(.svh(50))", .minHeight(.svh(50)), false),
			("maxHeight(.lvh(2))", .maxHeight(.lvh(2)), false),
			// typography flow
			("fontVariantNumeric(.tabularNums)", .fontVariantNumeric(.tabularNums), false),
			("fontFamilyInherit()", .fontFamilyInherit(), false),
			("fontInherit()", .fontInherit(), false),
			("wordBreak(.breakAll)", .wordBreak(.breakAll), false),
			("overflowWrap(.anywhere)", .overflowWrap(.anywhere), false),
			("textOverflow(.ellipsis)", .textOverflow(.ellipsis), false),
			("textDecoration(.lineThrough)", .textDecoration(.lineThrough), false),
			("overflowX(.auto)", .overflowX(.auto), false),
			("overflowY(.auto)", .overflowY(.auto), false),
			("overflow(x: .hidden, y: .auto)", .overflow(x: .hidden, y: .auto), false),
			("objectFit(.cover)", .objectFit(.cover), false),
			("pointerEvents(.none)", .pointerEvents(.none), false),
			("aspectRatio(1.5)", .aspectRatio(1.5), false),
			("aspectRatio(width: 4, height: 3)", .aspectRatio(width: 4, height: 3), false),
			// borders, outline, shadows
			("border(.px(1), .solid, .token(.border))", .border(.px(1), .solid, .token(.border)), false),
			(
				"border(.top, .hairline, .dashed, .token(.danger))",
				.border(.top, .hairline, .dashed, .token(.danger)),
				true
			),
			(
				"border(.left, .thick, .dotted, .hex(HexColor(\"#a5b4fc\")))",
				.border(.left, .thick, .dotted, .hex(HexColor(validating: "#a5b4fc")!)),
				true
			),
			("borderNone()", .borderNone(), false),
			("outline(.dashed(.px(2), .token(.primary)))", .outline(.dashed(.px(2), .token(.primary))), true),
			("outlineOffset(.px(2))", .outlineOffset(.px(2)), false),
			(
				"shadow(x: 0, y: 0, blur: 0, spread: 1, color: .token(.primary))",
				.shadow(x: 0, y: 0, blur: 0, spread: 1, color: .token(.primary)),
				false
			),
			(
				"shadow(x: 2, y: 0, blur: 0, spread: 0, color: .hex(#000000), inset: true)",
				.shadow(x: 2, y: 0, blur: 0, spread: 0, color: .hex(HexColor(validating: "#000000")!), inset: true),
				false
			),
			// layout, filter, transition, background-image
			("placeItems(.center)", .placeItems(.center), false),
			("resize(.vertical)", .resize(.vertical), false),
			("borderCollapse(.collapse)", .borderCollapse(.collapse), false),
			("position(.static)", .position(.static), true),
			(
				"filter([.blur(.px(4)), .brightness(1.06)])",
				.filter([.blur(.px(4)), .brightness(1.06)]),
				false
			),
			(
				"transition([Transition(property: .transform, durationMs: 150, easing: .ease)])",
				.transition([Transition(property: .transform, durationMs: 150, easing: .ease)]),
				false
			),
			("backgroundImage(.none)", .backgroundImage(.none), false),
			(
				"backgroundImage(.linear(angle: 180, stops: [...]))",
				.backgroundImage(.linear(angle: 180, stops: [
					CSSColorStop(color: .hex(HexColor(validating: "#0b1120")!), position: .zero),
					CSSColorStop(color: .hex(HexColor(validating: "#1e293b")!), position: .percent(100)),
				])),
				false
			),
		]
		#expect(matrix.count == 47, "matrix case count was \(matrix.count)")

		for (label, declaration, customProjection) in matrix {
			#expect(!declaration.property.isEmpty, "\(label): empty property")
			#expect(!declaration.value.isEmpty, "\(label): empty value")

			// the typed projection: a named property must agree with its rawValue;
			// a `.custom` projection carries the declaration's own name.
			if customProjection {
				#expect(
					declaration.cssProperty == .custom(declaration.property),
					"\(label): cssProperty was .\(declaration.cssProperty.rawValue), expected .custom(\(declaration.property))"
				)
				#expect(
					declaration.cssProperty.rawValue == declaration.property,
					"\(label): cssProperty.rawValue was \(declaration.cssProperty.rawValue)"
				)
			} else {
				#expect(
					declaration.property == declaration.cssProperty.rawValue,
					"\(label): property \(declaration.property) != cssProperty.rawValue \(declaration.cssProperty.rawValue)"
				)
				#expect(
					declaration.names(declaration.cssProperty),
					"\(label): \(declaration.property) does not name its projected property .\(declaration.cssProperty.rawValue)"
				)
			}

			// the byte doors reconstruct the string projections exactly.
			let property = propertyBytes(declaration)
			let value = valueBytes(declaration)
			#expect(property == declaration.property, "\(label): writeProperty wrote \(property), property is \(declaration.property)")
			#expect(value == declaration.value, "\(label): writeValue wrote \(value), value is \(declaration.value)")

			// the canonical declaration bytes are the property, a colon, the
			// value and a semicolon (no space); the style-attribute spelling is
			// the same pair with the `: ` separator.
			#expect(
				text(declaration) == declaration.property + ":" + declaration.value + ";",
				"\(label): writeCSS wrote \(text(declaration))"
			)
			#expect(
				attributeText(declaration) == declaration.property + ": " + declaration.value + ";",
				"\(label): attributeText wrote \(attributeText(declaration))"
			)
		}
	}

	// MARK: - T3: stride / layout pins

	@Test("T3 the declaration layout keeps the stride budget")
	func layoutStridePins() {
		let styleSize = MemoryLayout<StyleDecl>.size
		let styleStride = MemoryLayout<StyleDecl>.stride
		let lengthSize = MemoryLayout<CSSLength>.size
		let lengthStride = MemoryLayout<CSSLength>.stride
		let outlineSize = MemoryLayout<OutlineValue>.size
		let outlineStride = MemoryLayout<OutlineValue>.stride
		let tokenSize = MemoryLayout<ColorToken>.size
		let tokenStride = MemoryLayout<ColorToken>.stride
		let borderWidthSize = MemoryLayout<BorderWidth>.size
		let borderWidthStride = MemoryLayout<BorderWidth>.stride

		// the measured numbers ride every failure message and the gate log.
		let measured = "StyleDecl size=\(styleSize) stride=\(styleStride); "
			+ "CSSLength size=\(lengthSize) stride=\(lengthStride); "
			+ "OutlineValue size=\(outlineSize) stride=\(outlineStride); "
			+ "ColorToken size=\(tokenSize) stride=\(tokenStride); "
			+ "BorderWidth size=\(borderWidthSize) stride=\(borderWidthStride)"
		print("StyleVocabularyGate layout: \(measured)")

		#expect(styleSize <= 17, "StyleDecl.size was \(styleSize) (budget <= 17) — \(measured)")
		#expect(styleStride <= 24, "StyleDecl.stride was \(styleStride) (budget <= 24) — \(measured)")
		#expect(lengthSize == 9, "CSSLength.size was \(lengthSize) (pinned 9) — \(measured)")
		#expect(lengthStride == 16, "CSSLength.stride was \(lengthStride) (pinned 16) — \(measured)")

		// the host-only value types that ride a NON-indirect `StyleDecl` payload:
		// `OutlineValue` (`outlineValue`), `ColorToken` (the `*Token` colour
		// cases, `fontSizeToken`, ...), `BorderWidth` (`borderLine`,
		// `borderTopLine`, ...). each must stay inside the 24-byte stride the
		// indirect cases are sized for.
		#expect(outlineStride <= 24, "OutlineValue.stride was \(outlineStride) (budget <= 24) — \(measured)")
		#expect(tokenStride <= 24, "ColorToken.stride was \(tokenStride) (budget <= 24) — \(measured)")
		#expect(
			borderWidthStride <= 24,
			"BorderWidth.stride was \(borderWidthStride) (budget <= 24) — \(measured)"
		)
	}

	// MARK: - T4: CSSProperty vocabulary

	@Test("T4 the CSSProperty vocabulary is kebab-case and mirrors the new declarations")
	func cssPropertyVocabulary() throws {
		// the enum is not CaseIterable, so the count is re-measured from the
		// host enum declaration: every named case must have a rawValue arm and
		// every rawValue must be kebab-case; `.custom` is the one indirect door
		// and its rawValue is whatever name the caller passes.
		let root = packageRoot()
		let url = root.appendingPathComponent("Sources/WebUIWire/CSSProperty.swift")
		let source = try String(contentsOf: url, encoding: .utf8)
		let hostLines = try #require(hostEnumLines(source), "CSSProperty.swift did not expose a host enum block")

		var caseNames: [String] = []
		var rawValues: [String: String] = [:]
		for rawLine in hostLines {
			let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
			if trimmed.hasPrefix("indirect case ") {
				let name = leadingName(trimmed.dropFirst("indirect case ".count))
				if !name.isEmpty { caseNames.append(name) }
			} else if trimmed.hasPrefix("case "), !trimmed.hasPrefix("case .") {
				let name = leadingName(trimmed.dropFirst("case ".count))
				if !name.isEmpty { caseNames.append(name) }
			}
			if trimmed.hasPrefix("case ."), trimmed.contains("return \"") {
				guard let colon = trimmed.firstIndex(of: ":") else { continue }
				let name = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 6)..<colon])
				if name.contains("(") { continue }
				let rest = trimmed[trimmed.index(after: colon)...]
				guard let open = rest.firstIndex(of: "\""),
					let close = rest.lastIndex(of: "\""), open < close
				else { continue }
				rawValues[name] = String(rest[rest.index(after: open)..<close])
			}
		}

		// the measured count: 59 named cases + `.custom(String)` = 60.
		#expect(caseNames.count == 60, "CSSProperty case count was \(caseNames.count): \(caseNames)")
		#expect(caseNames.contains("custom"), "CSSProperty lost its .custom door")
		#expect(rawValues.count == 59, "rawValue arm count was \(rawValues.count)")

		let named = caseNames.filter { $0 != "custom" }
		let unarmed = named.filter { rawValues[$0] == nil }
		#expect(unarmed.isEmpty, "CSSProperty cases with no rawValue arm: \(unarmed.joined(separator: ", "))")

		let kebab = /[a-z][a-z0-9]*(-[a-z0-9]+)*/
		var badSpellings: [String] = []
		var seen: [String: String] = [:]
		for (name, rawValue) in rawValues.sorted(by: { $0.key < $1.key }) {
			if rawValue.wholeMatch(of: kebab) == nil {
				badSpellings.append("\(name)=\(rawValue)")
			}
			if let other = seen[rawValue] {
				badSpellings.append("\(name) repeats \(other)=\(rawValue)")
			}
			seen[rawValue] = name
		}
		#expect(
			badSpellings.isEmpty,
			"CSSProperty rawValue spellings off the kebab-case vocabulary: \(badSpellings.joined(separator: ", "))"
		)

		// the 20 new B1 cases, exact spellings.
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
		for (property, spelling) in added {
			#expect(property.rawValue == spelling, "CSSProperty rawValue was \(property.rawValue), expected \(spelling)")
			#expect(rawValues[String(describing: property)] == spelling, "rawValue switch disagrees for .\(property)")
			#expect(written(property) == spelling, "writeCSS wrote \(written(property)) for \(spelling)")
		}

		// the matching StyleDecl cases project to them.
		let declarations: [(CSSProperty, StyleDecl)] = [
			(.font, .fontInherit()),
			(.fontVariantNumeric, .fontVariantNumeric(.tabularNums)),
			(.wordBreak, .wordBreak(.breakAll)),
			(.overflowWrap, .overflowWrap(.anywhere)),
			(.textOverflow, .textOverflow(.ellipsis)),
			(.textDecoration, .textDecoration(.none)),
			(.overflowX, .overflowX(.auto)),
			(.overflowY, .overflowY(.auto)),
			(.objectFit, .objectFit(.cover)),
			(.pointerEvents, .pointerEvents(.auto)),
			(.aspectRatio, .aspectRatio(1.5)),
			(.aspectRatio, .aspectRatio(width: 4, height: 3)),
			(.borderCollapse, .borderCollapse(.collapse)),
			(.resize, .resize(.vertical)),
			(.filter, .filter([.brightness(1.06)])),
			(.transition, .transition([Transition(property: .color, durationMs: 150)])),
			(.backgroundImage, .backgroundImage(.none)),
			(.outlineOffset, .outlineOffset(.px(2))),
			(.transform, .transform(.scale(2))),
			(.opacity, .opacity(0.5)),
			(.background, .background(.token(.primary))),
			(.background, .background(.hex("#0b1120"))),
		]
		for (property, declaration) in declarations {
			#expect(
				declaration.cssProperty == property,
				"\(declaration.property) projected to .\(declaration.cssProperty.rawValue), expected .\(property.rawValue)"
			)
			#expect(declaration.property == property.rawValue, "\(declaration.property) != \(property.rawValue)")
			#expect(declaration.names(property), "\(declaration.property) does not name .\(property.rawValue)")
		}
	}
}

/// the identifier that leads a `case` declaration, stopping at the first
/// delimiter (`=`, `(`, `:`, `,`, whitespace).
private func leadingName(_ text: Substring) -> String {
	var name = ""
	for character in text {
		if character == "=" || character == "(" || character == ":" || character == ","
			|| character == " " || character == "\t"
		{
			break
		}
		name.append(character)
	}
	return name
}

/// the lines of the host `CSSProperty` enum (between the first
/// `#if !hasFeature(Embedded)` and its `#else`).
private func hostEnumLines(_ source: String) -> [String]? {
	let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
	guard
		let start = lines.firstIndex(where: {
			$0.trimmingCharacters(in: .whitespaces) == "#if !hasFeature(Embedded)"
		})
	else { return nil }
	guard
		let end = lines[start...].firstIndex(where: {
			$0.trimmingCharacters(in: .whitespaces) == "#else"
		})
	else { return nil }
	return Array(lines[(start + 1)..<end])
}
