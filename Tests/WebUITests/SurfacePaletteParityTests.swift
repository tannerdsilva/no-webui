import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// MARK: - a minimal `--color-*` index of the shipped sheet
//
// the parity gate: `ColorToken.rgba(for:)` is a transcription of
// `designer/assets/design-system.css`, and a transcription is only safe while
// something re-derives it from the file. this parser is deliberately independent
// of the asset generator (`WebUIAssetTool`) and of the token vocabulary: it walks
// the sheet's own blocks, resolves `var(...)` chains, and hands back the rgba the
// cascade produces for `:root` and for `[data-theme="dark"]`.

/// the sheet's semantic colors, as the cascade resolves them for each appearance.
struct DesignSheetColors {
	/// the `:root` declarations (the light palette).
	var light: [String: String] = [:]
	/// the `[data-theme="dark"]` declarations layered over ``light``.
	var dark: [String: String] = [:]
	/// the `@media (prefers-color-scheme: dark)` twin
	/// (`:root:not([data-theme="light"])`) declarations — the same dark palette
	/// keyed on the system preference instead of the attribute.
	var mediaDark: [String: String] = [:]

	/// resolve one custom property for `appearance`, following `var(...)` chains.
	func resolve(_ name: String, for appearance: ThemeAppearance) throws -> RGBA8 {
		let table = appearance == .dark ? dark : light
		return try resolve(name, in: table, depth: 0)
	}

	private func resolve(_ name: String, in table: [String: String], depth: Int) throws -> RGBA8 {
		guard depth < 8 else { throw CSSColorParseError.cycle(name) }
		guard let raw = table[name] else { throw CSSColorParseError.undeclared(name) }
		let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		if value.hasPrefix("var(") {
			guard let inner = value.dropFirst(4).split(separator: ")").first else {
				throw CSSColorParseError.unparsed(name, value)
			}
			let referenced = inner.split(separator: ",").first.map(String.init) ?? String(inner)
			return try resolve(referenced.trimmingCharacters(in: .whitespaces), in: table, depth: depth + 1)
		}
		if value.hasPrefix("#") { return try parseHex(name, value) }
		if value.hasPrefix("rgb") { return try parseRGB(name, value) }
		throw CSSColorParseError.unparsed(name, value)
	}

	private func parseHex(_ name: String, _ value: String) throws -> RGBA8 {
		let digits = value.dropFirst()
		guard digits.allSatisfy({ $0.isHexDigit }) else { throw CSSColorParseError.unparsed(name, value) }
		func channel(_ text: Substring) -> UInt8 { UInt8(text, radix: 16) ?? 0 }
		switch digits.count {
		case 3:
			let chars = Array(digits)
			return RGBA8(
				r: channel(Substring(String([chars[0], chars[0]]))),
				g: channel(Substring(String([chars[1], chars[1]]))),
				b: channel(Substring(String([chars[2], chars[2]]))),
				a: 255
			)
		case 6:
			let chars = Array(digits)
			return RGBA8(
				r: channel(Substring(String(chars[0...1]))),
				g: channel(Substring(String(chars[2...3]))),
				b: channel(Substring(String(chars[4...5]))),
				a: 255
			)
		case 8:
			let chars = Array(digits)
			return RGBA8(
				r: channel(Substring(String(chars[0...1]))),
				g: channel(Substring(String(chars[2...3]))),
				b: channel(Substring(String(chars[4...5]))),
				a: channel(Substring(String(chars[6...7])))
			)
		default:
			throw CSSColorParseError.unparsed(name, value)
		}
	}

	private func parseRGB(_ name: String, _ value: String) throws -> RGBA8 {
		guard let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")") else {
			throw CSSColorParseError.unparsed(name, value)
		}
		let body = value[value.index(after: open)..<close]
		let parts = body
			.split(separator: ",")
			.map { String($0).trimmingCharacters(in: .whitespaces) }
		guard parts.count == 3 || parts.count == 4 else { throw CSSColorParseError.unparsed(name, value) }
		guard
			let r = UInt8(parts[0]), let g = UInt8(parts[1]), let b = UInt8(parts[2])
		else { throw CSSColorParseError.unparsed(name, value) }
		var a: UInt8 = 255
		if parts.count == 4 {
			guard let fraction = Double(parts[3]) else { throw CSSColorParseError.unparsed(name, value) }
			a = UInt8((fraction * 255).rounded())
		}
		return RGBA8(r: r, g: g, b: b, a: a)
	}
}

enum CSSColorParseError: Error, CustomStringConvertible {
	case undeclared(String)
	case cycle(String)
	case unparsed(String, String)

	var description: String {
		switch self {
		case .undeclared(let name): return "\(name) is not declared in this appearance"
		case .cycle(let name): return "\(name) resolves through a cycle"
		case .unparsed(let name, let value): return "\(name): '\(value)' is not a plain color"
		}
	}
}

/// index the sheet's `--color-*` declarations by walking blocks and their
/// selector stack. declarations inside a `:root` block land in the light table;
/// declarations inside a `:root[data-theme="dark"]` block override it; the
/// `@media (prefers-color-scheme: dark)` twin (`:root:not([data-theme="light"])`)
/// is collected into ``DesignSheetColors/mediaDark`` — it is dark, never light,
/// so it must not overwrite the light fold.
func indexDesignSystemColors(_ css: String) -> DesignSheetColors {
	var colors = DesignSheetColors()
	var stack: [String] = []
	var pending = ""
	let text = stripCSSComments(css)
	var i = text.startIndex
	while i < text.endIndex {
		let character = text[i]
		switch character {
		case "{":
			stack.append(pending.trimmingCharacters(in: .whitespacesAndNewlines))
			pending = ""
		case "}":
			if !stack.isEmpty { stack.removeLast() }
			pending = ""
		case ";":
			let declaration = pending.trimmingCharacters(in: .whitespacesAndNewlines)
			pending = ""
			// only a bare root selector carries palette tokens — a scoped rule
			// like `:root:not([data-theme="light"]) .button { --btn-bg-active: … }`
			// sets a component-local variable, not the root table.
			if let selector = stack.last, selector.hasPrefix(":root"), !selector.contains(" ") {
				if let (name, value) = parseCSSDeclaration(declaration) {
					if selector.contains("[data-theme=\"dark\"]") {
						colors.dark[name] = value
					} else if selector.contains(":not([data-theme=\"light\"])") {
						colors.mediaDark[name] = value
					} else {
						colors.light[name] = value
					}
				}
			}
		default:
			pending.append(character)
		}
		i = text.index(after: i)
	}
	// a dark block inherits every property it does not override from `:root`, so
	// the dark table starts as a copy of the light one and is then overridden.
	for (name, value) in colors.light where colors.dark[name] == nil {
		colors.dark[name] = value
	}
	for (name, value) in colors.light where colors.mediaDark[name] == nil {
		colors.mediaDark[name] = value
	}
	return colors
}

/// strip `/* … */` comments, which is the one place a `--name:` spelling may
/// appear in prose.
func stripCSSComments(_ css: String) -> String {
	var out = ""
	var i = css.startIndex
	while i < css.endIndex {
		if css[i] == "/", css.index(after: i) != css.endIndex, css[css.index(after: i)] == "*" {
			var j = css.index(after: i)
			j = css.index(after: j)
			while j != css.endIndex {
				if css[j] == "*", css.index(after: j) != css.endIndex, css[css.index(after: j)] == "/" {
					j = css.index(after: j)
					j = css.index(after: j)
					break
				}
				j = css.index(after: j)
			}
			i = j
			continue
		}
		out.append(css[i])
		i = css.index(after: i)
	}
	return out
}

/// `--name: value`, or nil for a declaration that is not a custom property.
func parseCSSDeclaration(_ declaration: String) -> (String, String)? {
	guard let colon = declaration.firstIndex(of: ":") else { return nil }
	let name = String(declaration[declaration.startIndex..<colon])
		.trimmingCharacters(in: .whitespacesAndNewlines)
	guard name.hasPrefix("--") else { return nil }
	let value = String(declaration[declaration.index(after: colon)...])
		.trimmingCharacters(in: .whitespacesAndNewlines)
	guard !value.isEmpty else { return nil }
	return (name, value)
}

// MARK: - the parity suite

@Suite("SurfacePalette parity with design-system.css")
struct SurfacePaletteParityTests {

	/// tokens whose sheet value is not a plain color (a gradient, a `color-mix`,
	/// a shadow) and therefore needs a recorded equivalent instead of a parse.
	///
	/// empty at 11.0 base: every semantic token is a plain hex or `var(...)` to
	/// one. the suite asserts this stays empty, so adding a token whose value the
	/// canvas cannot read is a deliberate edit rather than a silent drift.
	static let nonColorAllowlist: [ColorToken: RGBA8] = [:]

	/// the shipped sheet, parsed once per suite run: the served bytes — the working
	/// file minified with the dark media pass derived from the authored
	/// `[data-theme="dark"]` rules (`expandDarkThemeRules`), so both dark blocks the
	/// cascade resolves are the shipped ones.
	static let sheet: DesignSheetColors = {
		indexDesignSystemColors(DesignSystemAssets.minifiedCss)
	}()

	@Test("the sheet parses to a non-empty light and dark palette")
	func sheetParses() {
		let sheet = Self.sheet
		#expect(!sheet.light.isEmpty, "designer/assets/design-system.css did not parse")
		#expect(sheet.light.count >= ColorToken.allCases.count)
		#expect(sheet.light["--color-text"] != sheet.dark["--color-text"], "the dark block did not override --color-text")
		#expect(sheet.light["--color-bg"] != sheet.dark["--color-bg"])
	}

	@Test("the prefers-color-scheme dark twin declares the same palette as the attribute dark block")
	func mediaDarkTwinMatches() {
		let sheet = Self.sheet
		#expect(!sheet.mediaDark.isEmpty, "the prefers-color-scheme dark block did not parse")
		#expect(sheet.mediaDark == sheet.dark, "the media-query dark tokens drift from the [data-theme=\"dark\"] block")
		#expect(sheet.mediaDark["--color-text"] != nil, "the dark twin does not override --color-text")
	}

	@Test("the vocabulary is the sheet's thirty semantic tokens")
	func vocabularyCount() {
		// the sheet declares more `--color-*` variables than the framework names
		// (the neutral ramp, the primary ramp, the ring pairs); the semantic
		// vocabulary is the thirty `ColorToken` cases — the 17 base roles plus
		// the 13 host-only soft/strong/secondary/white/surface roles — and
		// `ColorToken.rgba(for:)` has to cover every one.
		#expect(ColorToken.allCases.count == 30)
		for token in ColorToken.allCases {
			#expect(token.cssVariable.hasPrefix("--color-"))
			#expect(token.cssVariable == "--" + token.rawValue)
		}
	}

	@Test("every semantic token resolves in both appearances")
	func everyTokenCovered() throws {
		let sheet = Self.sheet
		for token in ColorToken.allCases {
			for appearance in ThemeAppearance.allCases {
				do {
					_ = try sheet.resolve(token.cssVariable, for: appearance)
				} catch {
					// a token the parser cannot read must be named in the allowlist
					// with its computed equivalent, never skipped.
					if Self.nonColorAllowlist[token] == nil {
						Issue.record("\(token.cssVariable) (\(appearance)): \(error)")
					}
				}
			}
		}
		#expect(Self.nonColorAllowlist.isEmpty, "a token needs an allowlisted equivalent")
	}

	@Test("ColorToken.rgba(for:) matches the sheet, token by token, in both appearances")
	func parity() {
		let sheet = Self.sheet
		var mismatches: [String] = []
		for token in ColorToken.allCases {
			for appearance in ThemeAppearance.allCases {
				let resolved = try? sheet.resolve(token.cssVariable, for: appearance)
				let expected: RGBA8
				if let resolved {
					expected = resolved
				} else if let allowlisted = Self.nonColorAllowlist[token] {
					expected = allowlisted
				} else {
					mismatches.append("\(token.cssVariable) (\(appearance)): unparsed and not allowlisted")
					continue
				}
				let actual = token.rgba(for: appearance)
				if actual != expected {
					mismatches.append(
						"\(token.cssVariable) (\(appearance)): css rgba(\(expected.r), \(expected.g), \(expected.b), \(expected.a)) "
							+ "!= swift rgba(\(actual.r), \(actual.g), \(actual.b), \(actual.a))"
					)
				}
			}
		}
		#expect(mismatches.isEmpty, "\(mismatches.count) parity mismatches:\n\(mismatches.joined(separator: "\n"))")
	}

	@Test("the light and dark tables agree exactly on the tokens the sheet does not re-key")
	func appearanceDeltaIsIntentional() {
		// `--color-primary-500`, `--color-primary-solid` and `--color-on-primary-solid`
		// are not remapped for dark (and `--color-white` resolves through the fixed
		// neutral ramp), so those tokens are identical in both appearances; every
		// other semantic token is re-keyed. pinning both facts makes an accidental
		// dark override (or an accidental missing one) visible.
		let identical: Set<ColorToken> = [.primary, .primarySolid, .onPrimarySolid, .white]
		for token in ColorToken.allCases {
			let light = token.rgba(for: .light)
			let dark = token.rgba(for: .dark)
			if identical.contains(token) {
				#expect(light == dark, "\(token) unexpectedly differs between appearances")
			} else {
				#expect(light != dark, "\(token) was not re-keyed for dark")
			}
		}
	}

	@Test("a SurfacePalette slot is the token it names, in both appearances")
	func paletteSlots() {
		for appearance in ThemeAppearance.allCases {
			let palette = SurfacePalette(appearance: appearance)
			#expect(palette.appearance == appearance)
			#expect(palette.background == ColorToken.background.rgba(for: appearance))
			#expect(palette.backgroundRaised == ColorToken.backgroundRaised.rgba(for: appearance))
			#expect(palette.backgroundInset == ColorToken.backgroundInset.rgba(for: appearance))
			#expect(palette.border == ColorToken.border.rgba(for: appearance))
			#expect(palette.borderStrong == ColorToken.borderStrong.rgba(for: appearance))
			#expect(palette.text == ColorToken.text.rgba(for: appearance))
			#expect(palette.textMuted == ColorToken.textMuted.rgba(for: appearance))
			#expect(palette.accent == ColorToken.primary.rgba(for: appearance))
			for token in ColorToken.allCases {
				#expect(palette.color(token) == token.rgba(for: appearance))
			}
		}
	}

	@Test("the palette is a pod value under the byte ceiling")
	func paletteFootprint() {
		// eight 8-bit rgba slots plus the appearance byte; the 11.0 contract pins
		// the ceiling at 48 bytes and the probe measured 33.
		#expect(MemoryLayout<SurfacePalette>.size <= 48, "SurfacePalette grew to \(MemoryLayout<SurfacePalette>.size) bytes")
		#expect(MemoryLayout<SurfacePalette>.size == 33)
		#expect(_isPOD(SurfacePalette.self), "SurfacePalette carries a reference")
	}

	@Test("a translucent surface keeps the token's channels")
	func translucentSlot() {
		let palette = SurfacePalette(appearance: .light)
		let ink = palette.translucent(.primary, alpha: 38)
		#expect(ink.r == palette.accent.r)
		#expect(ink.g == palette.accent.g)
		#expect(ink.b == palette.accent.b)
		#expect(ink.a == 38)
		#expect(ink.packed == (palette.accent.packed & 0x00ff_ffff) | (UInt32(38) << 24))
		#expect(SurfacePalette(appearance: .dark).translucent(.primary, alpha: 38).a == 38)
	}

	@Test("the appearance names the attribute the sheet keys dark rules on")
	func themeAttribute() {
		#expect(ThemeAppearance.light.themeAttribute == nil)
		#expect(ThemeAppearance.dark.themeAttribute == "dark")
		#expect(ThemeAppearance.light.isDark == false)
		#expect(ThemeAppearance.dark.isDark)
		#expect(ThemeAppearance.allCases == [.light, .dark])
	}
}
