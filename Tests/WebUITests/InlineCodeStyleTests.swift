import Foundation
import Testing

@Suite("InlineCode chip style")
struct InlineCodeStyleTests {
	static var sheet: String {
		let url = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("designer/assets/design-system.css")
		return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
	}

	@Test("the shared sheet styles the bare <code> element InlineCode emits")
	func bareCodeKeepsItsChipStyle() throws {
		let css = Self.sheet
		#expect(!css.isEmpty)
		let light = css.firstMatch(of: /(?m)^code\s*\{([^}]*)\}/)?.output.1
		let lightBody = try #require(
			light.map(String.init),
			"design-system.css styles no bare `code` element; InlineCode emits <code> with no class"
		)
		#expect(lightBody.contains("background: var(--color-bg-inset)"))
		#expect(lightBody.contains("border: var(--border-width) solid var(--color-border)"))
		#expect(lightBody.contains("border-radius: var(--radius-sm)"))
		#expect(lightBody.contains("color: var(--color-primary-800)"))
		let dark = css.firstMatch(of: /(?m)^\[data-theme="dark"\] code\s*\{([^}]*)\}/)?.output.1
		let darkBody = try #require(
			dark.map(String.init),
			"design-system.css styles no dark-mode bare `code` element"
		)
		#expect(darkBody.contains("color: var(--color-primary-400)"))
	}
}
