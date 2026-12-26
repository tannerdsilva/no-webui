import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// MARK: - contrast sweep
//
// the sweep is the subject here, not these palettes: a consumer supplies their own themes
// and the loop is the same. hand-built `WebUITheme` values rather than `@Theme` fixtures,
// because this target does not link the macro plugin.

private let goodLight = ThemePalette(tokens: [
	.colorBg: "#FFFFFF",
	.colorText: "#111111",
	.colorTextMuted: "#5A5A5A",
	.colorPrimarySolid: "#7A4F00",
	.colorOnPrimarySolid: "#FFFFFF",
])

private let goodDark = ThemePalette(tokens: [
	.colorBg: "#101014",
	.colorText: "#F2F2F2",
	.colorTextMuted: "#A8A8B0",
	.colorPrimarySolid: "#B9A0FF",
	.colorOnPrimarySolid: "#14121F",
])

/// `#EDEDED` text on white is about 1.17:1 — the kind of palette that ships a bug.
private let illegibleLight = ThemePalette(tokens: [
	.colorBg: "#FFFFFF",
	.colorText: "#EDEDED",
])

@Suite("ThemeContrast")
struct ThemeContrastTests {

	@Test("ratio matches the WCAG anchors, and shorthand hex expands")
	func anchors() {
		#expect(abs((ThemeContrast.ratio("#000000", "#FFFFFF") ?? 0) - 21.0) < 0.01)
		#expect(abs((ThemeContrast.ratio("#FFFFFF", "#FFFFFF") ?? 0) - 1.0) < 0.01)
		#expect(ThemeContrast.ratio("#000", "#fff") == ThemeContrast.ratio("#000000", "#FFFFFF"))
	}

	@Test("an unresolvable colour reports nothing rather than guessing")
	func unresolvable() {
		#expect(ThemeContrast.ratio("var(--color-bg)", "#FFFFFF") == nil)
		#expect(ThemeContrast.ratio("rgba(0,0,0,0.5)", "#FFFFFF") == nil)
		#expect(ThemeContrast.ratio("#12345", "#FFFFFF") == nil)
	}

	@Test("the sweep clears a well-formed theme on BOTH palettes")
	func sweepPassesGoodTheme() {
		#expect(ThemeContrast.audit(WebUITheme(palette: goodLight, dark: goodDark)).isEmpty)
	}

	@Test("the sweep fails a theme that ships an illegible palette")
	func sweepFailsBadTheme() {
		let failures = ThemeContrast.audit(WebUITheme(palette: illegibleLight))
		#expect(!failures.isEmpty, "a ~1.17:1 pair must not pass AA")
		#expect(failures.contains { $0.contains("color-text") && $0.contains("light") },
			"the failure must name the mode and the pair: \(failures)")
	}

	@Test("a bad DARK palette is reported against the dark mode, not the light one")
	func darkFailuresAreAttributedToDark() {
		let failures = ThemeContrast.audit(WebUITheme(palette: goodLight, dark: illegibleLight))
		#expect(failures.allSatisfy { $0.hasPrefix("dark:") }, "got \(failures)")
	}

	@Test("a partial theme is audited only on the pairs it completes")
	func partialThemeSkipsIncompletePairs() {
		// only an accent: no ink-on-surface pair can be evaluated. substituting the shipped
		// sheet's values for the tokens it does not set would report failures the theme is
		// not responsible for, so nothing is reported.
		let accentOnly = WebUITheme(palette: ThemePalette(tokens: [.colorPrimarySolid: "#7A4F00"]))
		#expect(ThemeContrast.audit(accentOnly).isEmpty)
	}

	@Test("sweeping a catalog is a loop — which is the whole point of typing themes")
	func sweepOverACatalogIsALoop() {
		// arc's shape: many schemes, each with a light and a dark palette.
		let catalog: [WebUITheme] = [
			WebUITheme(palette: goodLight, dark: goodDark),
			WebUITheme(palette: goodLight),
			WebUITheme(palette: goodDark, defaultMode: .dark),
		]
		for (index, theme) in catalog.enumerated() {
			#expect(ThemeContrast.audit(theme).isEmpty, "scheme \(index) fails AA")
		}
		// and it still catches a bad one inside the same loop, so the sweep cannot pass
		// vacuously.
		let withBad: [WebUITheme] = catalog + [WebUITheme(palette: illegibleLight)]
		let failures = withBad.enumerated().flatMap { index, theme in
			ThemeContrast.audit(theme).map { "\(index): \($0)" }
		}
		#expect(failures.count == 1, "expected exactly one failing scheme, got \(failures)")
	}

	// MARK: - sheet-level contrast audit
	//
	// the sweep above checks consumer palettes; this audit checks the sheet the
	// library ships. every pair is resolved out of the working
	// `designer/assets/design-system.css` — ink and fill read from the rules
	// themselves, colours resolved through the `:root` tokens (light) and the
	// authored `[data-theme="dark"]` token block (dark, via the derived pass) —
	// so the numbers are the ones the browser paints, not hard-coded hexes.

	@Test("every library pair the sheet paints clears WCAG AA in light and dark")
	func sheetLibraryPairsClearAA() throws {
		let sheet = try auditSheet()
		let rules = sheetRules(sheet)
		let darkStart = sheet.range(of: ":root[data-theme=\"dark\"]")
		let darkScope = darkStart.map { String(sheet[$0.lowerBound...]) } ?? sheet

		let pairs: [SheetPair] = [
			SheetPair("gantt label on bar", ink: ".gantt__bar-label", on: ".gantt__bar"),
			SheetPair("gantt label on bar--2", ink: ".gantt__bar--2 .gantt__bar-label", on: ".gantt__bar--2"),
			SheetPair("gantt label on bar--3", ink: ".gantt__bar--3 .gantt__bar-label", on: ".gantt__bar--3"),
			SheetPair("gantt label on bar--4", ink: ".gantt__bar--4 .gantt__bar-label", on: ".gantt__bar--4"),
			SheetPair("gantt label on bar--done", ink: ".gantt__bar--done .gantt__bar-label", on: ".gantt__bar--done"),
			SheetPair("gantt label on bar--warn", ink: ".gantt__bar--warn .gantt__bar-label", on: ".gantt__bar--warn"),
			SheetPair("lightbox counter", ink: ".lightbox__toolbar .lightbox__counter", on: ".lightbox__toolbar"),
			SheetPair("bell badge", ink: ".bell__badge", on: ".bell__badge"),
			SheetPair("badge count", ink: ".badge-count__num", on: ".badge-count__num"),
			SheetPair("json tree punct", ink: ".json-tree__punct", on: ".json-tree"),
			SheetPair("json tree null", ink: ".json-tree__null", on: ".json-tree"),
			SheetPair("json tree toggle", ink: ".json-tree__toggle", on: ".json-tree"),
			SheetPair("validation success icon", ink: ".validation__icon", on: ".validation--success .validation__icon"),
			SheetPair("validation error icon", ink: ".validation__icon", on: ".validation--error .validation__icon"),
			SheetPair("validation warning icon", ink: ".validation__icon", on: ".validation--warning .validation__icon"),
			SheetPair("file-drop icon", ink: ".file-drop__icon", on: ".dropzone"),
			SheetPair("diff line number", ink: ".diff__lineno", on: ".diff"),
			SheetPair("diff line number on an added row", ink: ".diff__lineno", on: ".diff__line--add", over: ".diff"),
			SheetPair("diff line number on a removed row", ink: ".diff__lineno", on: ".diff__line--del", over: ".diff"),
			SheetPair("diff line number on a hunk row", ink: ".diff__lineno", on: ".diff__line--hunk", over: ".diff"),
			SheetPair("app-shell brand", ink: ".app-shell__header .app-shell__brand", on: ".app-shell__header .app-shell__brand"),
		]

		for (scopeName, tokenScope, tokenFallback) in [
			("light", sheet, sheet),
			("dark", darkScope, sheet),
		] {
			let dark = scopeName == "dark"
			for pair in pairs {
				guard let inkValue = sheetDeclaration(pair.inkProperty, of: pair.inkSelector, in: rules),
				      let fillValue = sheetDeclaration(pair.fillProperty, of: pair.fillSelector, in: rules, dark: dark) else {
					Issue.record("\(scopeName): \(pair.name) is not painted by the sheet")
					continue
				}
				var substrate: String?
				if let substrateSelector = pair.substrateSelector {
					substrate = sheetDeclaration("background", of: substrateSelector, in: rules, dark: dark)
						.flatMap { sheetColor($0, in: tokenScope, fallback: tokenFallback, over: nil) }
				}
				guard let ink = sheetColor(inkValue, in: tokenScope, fallback: tokenFallback, over: substrate),
				      let fill = sheetColor(fillValue, in: tokenScope, fallback: tokenFallback, over: substrate) else {
					Issue.record("\(scopeName): \(pair.name) did not resolve (\(inkValue) on \(fillValue))")
					continue
				}
				let ratio = wcagRatio(ink, fill)
				#expect(ratio >= 4.5, "\(scopeName): \(pair.name) paints \(ink) on \(fill) at \(String(format: "%.2f", ratio)):1")
			}
		}
	}

	@Test("the sheet paints each fixed pair with the token the fix names")
	func sheetPaintsTheFixedPairs() throws {
		let flat = flatSheet(try auditSheet())

		#expect(flat.contains(".gantt__bar{position:absolute;top:0.5rem;transform:translateY(-50%);height:1.75rem;background:var(--color-primary-solid);"),
			"the gantt bar lost its solid primary fill")
		#expect(flat.contains(".gantt__bar--2{background:var(--color-info-strong);}"), "the second gantt bar lost its strong fill")
		#expect(flat.contains(".gantt__bar--3{background:var(--color-warning-strong);}"), "the third gantt bar lost its strong fill")
		#expect(flat.contains(".gantt__bar--4{background:var(--color-success-strong);}"), "the fourth gantt bar lost its strong fill")
		#expect(flat.contains(".gantt__bar--done{background:var(--color-success-strong);}"), "the done gantt bar lost its strong fill")
		#expect(flat.contains(".gantt__bar--warn{background:var(--color-warning-strong);}"), "the warn gantt bar lost its strong fill")
		#expect(flat.contains(".gantt__bar--2.gantt__bar-label,.gantt__bar--3.gantt__bar-label,.gantt__bar--4.gantt__bar-label,.gantt__bar--done.gantt__bar-label,.gantt__bar--warn.gantt__bar-label{color:var(--color-on-color);}"),
			"the coloured gantt bars lost the on-color label ink")
		#expect(flat.contains(".lightbox__toolbar.lightbox__counter{color:var(--color-text-muted);}"),
			"the lightbox counter lost its muted ink inside the toolbar")
		#expect(flat.contains("color:var(--color-on-color);background:var(--color-danger-strong);border:2pxsolidvar(--color-bg-raised);"),
			"the bell badge / badge count lost the on-color-on-danger-strong pair")
		#expect(flat.contains(".json-tree__punct{color:#94a3b8;}"), "the json-tree punctuation ink moved")
		#expect(flat.contains(".json-tree__null{color:#94a3b8;font-style:italic;}"), "the json-tree null ink moved")
		#expect(flat.contains(".json-tree__toggle{width:1.1rem;flex:none;display:inline-grid;place-items:center;color:var(--color-neutral-400);"),
			"the json-tree toggle ink moved")
		#expect(flat.contains(".validation--success.validation__icon{background:var(--color-success-strong);}"),
			"the success validation icon lost its strong fill")
		#expect(flat.contains(".validation--error.validation__icon{background:var(--color-danger-strong);}"),
			"the error validation icon lost its strong fill")
		#expect(flat.contains(".validation--warning.validation__icon{background:var(--color-warning-strong);}"),
			"the warning validation icon lost its strong fill")
		#expect(flat.contains(".diff__lineno{flex:none;width:2.5rem;padding:0var(--space-2);text-align:end;color:var(--color-text-secondary);"),
			"the diff line-number lost its darker ink")
		#expect(flat.contains(".app-shell__header.app-shell__brand{display:inline-flex;align-items:center;padding:0.25rem0.625rem;border-radius:var(--radius-md);background:var(--color-primary-solid);color:var(--color-on-primary-solid);}"),
			"the app-shell brand lost its solid chip")
		#expect(flat.contains(".file-drop__icon{width:2.5rem;height:2.5rem;display:grid;place-items:center;color:var(--color-primary-strong);}"),
			"the file-drop icon lost its strong ink")
	}
}

// MARK: - sheet reading

/// the working sheet with its dark token pass derived — what the build ships.
private func auditSheet() throws -> String {
	let working = try String(
		contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
	return expandDarkThemeRules(working)
}

private func flatSheet(_ css: String) -> String { css.filter { !$0.isWhitespace } }

/// one qualified rule of the sheet: its selector list (whitespace collapsed,
/// no spaces around the commas) and its declarations, last write wins.
private struct SheetRule {
	let selector: String
	let declarations: [String: String]
}

private func sheetRules(_ text: String) -> [SheetRule] {
	let chars = Array(withoutComments(text))
	var out: [SheetRule] = []
	collectRules(chars, from: 0, to: chars.count, into: &out)
	return out
}

private func collectRules(_ chars: [Character], from start: Int, to end: Int, into out: inout [SheetRule]) {
	var index = start
	var preludeStart = start
	while index < end {
		let character = chars[index]
		if character == "{" {
			var depth = 0
			var cursor = index
			var close = end
			while cursor < end {
				if chars[cursor] == "{" { depth += 1 }
				if chars[cursor] == "}" {
					depth -= 1
					if depth == 0 { close = cursor; break }
				}
				cursor += 1
			}
			let prelude = normalizedSelector(String(chars[preludeStart..<index]))
			let body = String(chars[(index + 1)..<min(close, end)])
			if prelude.hasPrefix("@") {
				collectRules(chars, from: index + 1, to: min(close, end), into: &out)
			} else if !prelude.isEmpty {
				out.append(SheetRule(selector: prelude, declarations: ruleDeclarations(body)))
			}
			index = close + 1
			preludeStart = index
			continue
		}
		if character == ";" { preludeStart = index + 1 }
		index += 1
	}
}

private func withoutComments(_ text: String) -> String {
	let chars = Array(text)
	var out = ""
	var index = 0
	while index < chars.count {
		if chars[index] == "/", index + 1 < chars.count, chars[index + 1] == "*" {
			var cursor = index + 2
			while cursor + 1 < chars.count, !(chars[cursor] == "*" && chars[cursor + 1] == "/") { cursor += 1 }
			index = cursor + 2
			continue
		}
		out.append(chars[index])
		index += 1
	}
	return out
}

private func normalizedSelector(_ text: String) -> String {
	text.components(separatedBy: ",")
		.map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
		.joined(separator: ",")
}

private func ruleDeclarations(_ body: String) -> [String: String] {
	var out: [String: String] = [:]
	for part in body.components(separatedBy: ";") {
		guard let colon = part.firstIndex(of: ":") else { continue }
		let name = part[part.startIndex..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
		let value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty, !value.isEmpty else { continue }
		out[name] = value
	}
	return out
}

/// the value of `property` on the first rule that names `selector` as one of its
/// selector-list branches.
private func sheetDeclaration(_ property: String, of selector: String, in rules: [SheetRule]) -> String? {
	let wanted = normalizedSelector(selector)
	for rule in rules where rule.selector.components(separatedBy: ",").contains(wanted) {
		if let value = rule.declarations[property] { return value }
	}
	return nil
}

/// the same, honouring the authored dark component override `[data-theme="dark"] X`
/// when the dark pass carries one for this selector.
private func sheetDeclaration(_ property: String, of selector: String, in rules: [SheetRule], dark: Bool) -> String? {
	if dark, let override = sheetDeclaration(property, of: "[data-theme=\"dark\"] \(selector)", in: rules) {
		return override
	}
	return sheetDeclaration(property, of: selector, in: rules)
}

private func sheetChannels(_ hex: String) -> [Int]? {
	var h = hex
	if h.hasPrefix("#") { h.removeFirst() }
	if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
	guard h.count == 6 else { return nil }
	var channels: [Int] = []
	var index = h.startIndex
	while index < h.endIndex {
		guard let next = h.index(index, offsetBy: 2, limitedBy: h.endIndex),
		      let channel = Int(h[index..<next], radix: 16) else { return nil }
		channels.append(channel)
		index = next
	}
	return channels
}

private func sheetHex(_ channels: [Int]) -> String {
	"#" + channels.map { String(format: "%02x", max(0, min(255, $0))) }.joined()
}

/// composite `rgba(...)` over `background` at its own alpha — what the browser paints.
private func sheetComposite(_ rgba: String, over background: String) -> String? {
	let numbers = rgba.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
		.filter { !$0.isEmpty }
		.compactMap(Double.init)
	guard numbers.count >= 4, let back = sheetChannels(background) else { return nil }
	let alpha = numbers[3]
	return sheetHex((0..<3).map { Int((numbers[$0] * alpha + Double(back[$0]) * (1 - alpha)).rounded()) })
}

/// mix `foreground` over `background` at `alpha` — `color-mix(in srgb, X 8%, transparent)`.
private func sheetBlend(_ foreground: String, over background: String, alpha: Double) -> String? {
	guard let front = sheetChannels(foreground), let back = sheetChannels(background) else { return nil }
	return sheetHex((0..<3).map { Int((Double(front[$0]) * alpha + Double(back[$0]) * (1 - alpha)).rounded()) })
}

/// resolve a colour as written in the sheet (`#hex`, `var(--token)` chains,
/// `color-mix(in srgb, var(--token) N%, transparent)`, `rgba(...)`) against the
/// token block in `scope` (with `fallback` — the `:root` block — for a token the
/// dark pass does not remap). `substrate` is the surface below a translucent fill.
private func sheetColor(_ value: String, in scope: String, fallback: String, over substrate: String?, depth: Int = 0) -> String? {
	let trimmed = value.trimmingCharacters(in: .whitespaces)
	guard depth <= 8 else { return nil }
	if trimmed.hasPrefix("#") { return trimmed }
	if trimmed.hasPrefix("rgb(") || trimmed.hasPrefix("rgba(") {
		guard let substrate else { return nil }
		return sheetComposite(trimmed, over: substrate)
	}
	if trimmed.hasPrefix("color-mix(") {
		guard let substrate,
		      let tokenRange = trimmed.range(of: "var(--"),
		      let tokenEnd = trimmed[tokenRange.upperBound...].firstIndex(of: ")"),
		      let percent = trimmed.range(of: "%") else { return nil }
		let name = String(trimmed[tokenRange.upperBound..<tokenEnd])
		let digits = trimmed[..<percent.lowerBound].reversed().prefix { $0.isNumber || $0 == "." }
		guard let fraction = Double(String(digits.reversed())),
		      let raw = cssTokenValue(name, in: scope) ?? cssTokenValue(name, in: fallback),
		      let base = sheetColor(raw, in: scope, fallback: fallback, over: substrate, depth: depth + 1) else { return nil }
		return sheetBlend(base, over: substrate, alpha: fraction / 100)
	}
	if let tokenRange = trimmed.range(of: "var(--") {
		let rest = trimmed[tokenRange.upperBound...]
		let end = rest.firstIndex(where: { $0 == ")" || $0 == "," }) ?? rest.endIndex
		let name = String(rest[..<end])
		guard let raw = cssTokenValue(name, in: scope) ?? cssTokenValue(name, in: fallback) else { return nil }
		return sheetColor(raw, in: scope, fallback: fallback, over: substrate, depth: depth + 1)
	}
	return nil
}

/// one painted pair: the ink painted on a fill. `substrateSelector` names the
/// surface below a translucent fill (a diff row sits on the diff body).
private struct SheetPair {
	let name: String
	let inkSelector: String
	let inkProperty: String
	let fillSelector: String
	let fillProperty: String
	let substrateSelector: String?

	init(
		_ name: String,
		ink: String,
		_ inkProperty: String = "color",
		on fill: String,
		_ fillProperty: String = "background",
		over substrate: String? = nil
	) {
		self.name = name
		self.inkSelector = ink
		self.inkProperty = inkProperty
		self.fillSelector = fill
		self.fillProperty = fillProperty
		self.substrateSelector = substrate
	}
}
