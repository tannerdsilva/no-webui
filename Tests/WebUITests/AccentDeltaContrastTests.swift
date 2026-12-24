import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// accent-card delta contrast and token presence.
//
// measured on the indigo accent gradient (`--color-primary-900` #312e81 →
// `--color-primary-700` #4338ca):
//   --color-success-on-accent #a7f3d0: 8.91:1 on #312e81, 6.16:1 on #4338ca
//   --color-danger-on-accent  #fecaca: 7.90:1 on #312e81, 5.46:1 on #4338ca
// every stop clears WCAG AA (4.5:1); the 900 stop also clears 7:1.

private func shippedSheet() throws -> String {
	// the working file with its dark media pass derived — the authored sheet as the
	// build reads it (the media block in the file is a token stub; the pass is
	// generated from the `[data-theme="dark"]` rules, `expandDarkThemeRules`).
	let working = try String(
		contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
	return expandDarkThemeRules(working)
}

@Suite("accent delta contrast")
struct AccentDeltaContrastTests {

	@Test("on-accent delta colours clear WCAG AA on both indigo gradient stops (light and dark)")
	func accentDeltaContrast() throws {
		let css = try shippedSheet()
		let primary900 = cssTokenValue("color-primary-900", in: css) ?? ""
		let primary700 = cssTokenValue("color-primary-700", in: css) ?? ""
		#expect(primary900 == "#312e81")
		#expect(primary700 == "#4338ca")

		let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
		let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
		let mediaStart = css.range(of: "@media (prefers-color-scheme: dark)")
		let mediaDark = mediaStart.map { String(css[$0.lowerBound...]) } ?? css

		for (scopeName, scope) in [("light", css), ("dark", dark), ("media-dark", mediaDark)] {
			let success = cssTokenValue("color-success-on-accent", in: scope) ?? ""
			let danger = cssTokenValue("color-danger-on-accent", in: scope) ?? ""
			#expect(success == "#a7f3d0", "\(scopeName): success on-accent token")
			#expect(danger == "#fecaca", "\(scopeName): danger on-accent token")
			for stop in [primary900, primary700] {
				#expect(wcagRatio(success, stop) >= 4.5, "\(scopeName): success on-accent below AA on \(stop)")
				#expect(wcagRatio(danger, stop) >= 4.5, "\(scopeName): danger on-accent below AA on \(stop)")
			}
		}
	}

	@Test("the two on-accent tokens live in :root and both dark blocks, and the accent delta rules use them")
	func accentDeltaTokensAndRules() throws {
		let css = try shippedSheet()
		let successToken = "--color-success-on-accent: #a7f3d0;"
		let dangerToken = "--color-danger-on-accent: #fecaca;"
		for token in [successToken, dangerToken] {
			#expect(css.components(separatedBy: token).count - 1 == 3,
				"\(token) should be declared once in :root and once in each dark block")
		}

		if let rootStart = css.range(of: ":root {"),
		   let rootEnd = css.range(of: "\n}", range: rootStart.upperBound..<css.endIndex) {
			let root = String(css[rootStart.lowerBound..<rootEnd.lowerBound])
			#expect(root.contains(successToken))
			#expect(root.contains(dangerToken))
		} else {
			Issue.record("could not locate the :root block in the shipped sheet")
		}

		for selector in [":root[data-theme=\"dark\"]", "@media (prefers-color-scheme: dark)"] {
			guard let start = css.range(of: selector) else {
				Issue.record("missing \(selector) block")
				continue
			}
			let slice = String(css[start.lowerBound...])
			#expect(slice.contains(successToken), "\(selector) lacks the success on-accent token")
			#expect(slice.contains(dangerToken), "\(selector) lacks the danger on-accent token")
		}

		#expect(css.contains(".stat-card--accent .delta--up { color: var(--color-success-on-accent); }"))
		#expect(css.contains(".stat-card--accent .delta--down { color: var(--color-danger-on-accent); }"))
		#expect(WebUIAssets.css.contains(successToken))
		#expect(WebUIAssets.css.contains(dangerToken))
	}
}
