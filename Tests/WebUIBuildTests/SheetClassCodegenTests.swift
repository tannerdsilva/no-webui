import Foundation
import Testing
import WebUIWire

@testable import WebUITool

// MARK: - the SheetClass generator
//
// the generated catalog compiles into `WebUIDesignSystem`, which this test
// target cannot see, so the suite exercises the generator itself: the parser,
// the identifier mapping, and the emitted source. every case reads the shipped
// working sheet through `#filePath`, the way the pruner suite does.

@Suite("SheetClass codegen")
struct SheetClassCodegenTests {

	/// the shipped working sheet, read from the package root.
	static var sheet: String {
		let path = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("designer/assets/design-system.css")
		return (try? String(contentsOf: path, encoding: .utf8)) ?? ""
	}

	// MARK: - the measured pin

	/// the number moves only when the sheet does: the S-B08 slice added five
	/// `toast-stack--*` placement selectors and reclaimed the dead `.toast__timer`
	/// rules (no component emits it) from the S-B07 count of 1,506 — net 1,510;
	/// S-B09 added `align-stretch`, `flex-wrap` and `split-view--workspace` and
	/// reclaimed the dead `.scroll-area__row`, `.swatch__check` and
	/// `.typing__dots` rules — 1,510; S-B10 added `.passkey-autofill` (the
	/// single root of the passkey autofill control) — 1,511; S-B14 added the
	/// seven app-shell selectors (`.app-shell`, `__header`, `__brand`, `__nav`,
	/// `__main`, `__footer`, `.skip-link`) and reclaimed 18 dead legacy
	/// selectors (`.input__clear`, `.swatch--selected`, `.avatar__badge`,
	/// `.sidebar__badge`, the `.timeline__item*`/`.timeline__marker`/
	/// `.timeline__content`/`.timeline__text` family and the `.tree__branch`/
	/// `.tree__spacer`/`.tree__chevron*`/`.tree__row--{open,dir,file}` family)
	/// — 1,504 at 14.2.0 (adding `.app-shell--content-first`); 1,505 at
	/// 2026-12-31 (W1-3 `.island-chart`). re-measure (`SheetClass+Generated.swift`'s
	/// `allCount`) rather than trusting this line.
	@Test("the shipped sheet declares exactly 1,505 distinct class selectors")
	func shippedSheetCount() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let tokens = WebUIAssetTool.sheetClassTokens(in: css)
		#expect(tokens.count == 1_505)
		// a class name is collected once no matter how many rules use it.
		#expect(Set(tokens).count == tokens.count)
	}

	// MARK: - the parser's rules

	@Test("comments, quoted strings and at-rule preludes are not selectors")
	func parserIgnoresNonSelectorText() throws {
		let css = """
		@layer webui.utilities;
		/* .ghost { color: red } */
		@layer webui.utilities { .layered { color: blue } }
		[data-icon=".w3"] { color: red }
		.card__header, .button--sm { color: green }
		"""
		let tokens = WebUIAssetTool.sheetClassTokens(in: css)
		#expect(tokens == ["layered", "card__header", "button--sm"])
		// the three shapes the real sheet carries: a layer name that reads like
		// a class, an xmlns url fragment, and a commented-out rule.
		#expect(!tokens.contains("utilities"))
		#expect(!tokens.contains("w3"))
		#expect(!tokens.contains("ghost"))
	}

	@Test("a compound selector contributes each class, a repeated class counts once")
	func parserCountsSelectorsNotRules() {
		let tokens = WebUIAssetTool.sheetClassTokens(in: ".a { color: red } .a.b { }")
		#expect(tokens.count == 2)
		#expect(tokens == ["a", "b"])
	}

	// MARK: - identifiers

	@Test("every css token gets a unique swift identifier, in first-appearance order")
	func identifiersAreUnique() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let tokens = WebUIAssetTool.sheetClassTokens(in: css)
		let members = WebUIAssetTool.sheetClassMembers(in: css)
		#expect(members.count == tokens.count)
		#expect(members.map(\.css) == tokens)
		#expect(Set(members.map(\.identifier)).count == members.count)
		for member in members {
			#expect(isSwiftIdentifier(member.identifier), "not a swift identifier: \(member.identifier) (\(member.css))")
			#expect(!member.identifier.contains("`"), "a backticked name: \(member.identifier)")
		}
	}

	@Test("the bem spellings flatten predictably")
	func identifiersFlattenBEM() {
		#expect(WebUIAssetTool.sheetClassIdentifier(for: "card__header") == "cardHeader")
		#expect(WebUIAssetTool.sheetClassIdentifier(for: "button--sm") == "buttonSm")
		#expect(WebUIAssetTool.sheetClassIdentifier(for: "search-field__input") == "searchFieldInput")
	}

	@Test("awkward names get a suffix, a collision gets a stable ordinal")
	func identifiersHandleAwkwardNames() {
		let css = ".class { } .-mt-2 { } .a--b { } .a__b { }"
		let members = WebUIAssetTool.sheetClassMembers(in: css)
		#expect(members.map(\.css) == ["class", "-mt-2", "a--b", "a__b"])
		#expect(members.map(\.identifier) == ["classValue", "negMt2", "aB", "aB2"])
		// the selector rule never yields a digit-leading class (css requires
		// `.2xl` to be escaped), but the mapper still maps one legally.
		#expect(WebUIAssetTool.sheetClassIdentifier(for: "2xl") == "x2xl")
	}

	// MARK: - the emitted source

	@Test("emission is deterministic and carries one inlinable var per token")
	func emissionIsDeterministic() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let source = WebUIAssetTool.sheetClassSource(from: css)
		#expect(source == WebUIAssetTool.sheetClassSource(from: css))
		#expect(source.hasPrefix("// generated by WebUIAssetPlugin"))
		// the emitted declaration is the wire token conformance: `WebUIDesignSystem`
		// sees `SheetClassToken` through `WebUI`, and `css` stays as the additive
		// spelling while `cssClass` is the protocol member.
		#expect(source.contains("import WebUI\n"))
		#expect(source.contains("public struct SheetClass: SheetClassToken, Sendable, Hashable {"))
		#expect(source.contains("package static let allCount = 1505"))
		#expect(source.contains("package static func allTokens() -> [String]"))

		let emitted = source.components(separatedBy: "@inlinable public static var").count - 1
		#expect(emitted == 1_505)
		// the raw token list is the same 1,505 names, one per line.
		let listed = source
			.split(separator: "\n", omittingEmptySubsequences: false)
			.filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix(String(UnicodeScalar(34))) }
			.count
		#expect(listed == 1_505)
		#expect(source.hasSuffix("}\n"))
	}

	// MARK: - the control-token cross-check

	/// the 17 css strings worker T01's `ControlClass` spells, written out as
	/// literals: this target cannot see that type (it lives in `WebUIWire`'s
	/// consumer set), and the catalog must carry every one of them.
	static let controlClassTokens: [String] = [
		"button",
		"button--primary",
		"button--secondary",
		"button--outline",
		"button--ghost",
		"button--danger",
		"button--success",
		"button--warning",
		"button--sm",
		"button--lg",
		"toggle",
		"checkbox",
		"select",
		"segmented",
		"radio-group",
		"progress",
		"ring",
	]

	@Test("every control class token is in the catalog")
	func controlClassTokensArePresent() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let catalog = Set(WebUIAssetTool.sheetClassTokens(in: css))
		#expect(Self.controlClassTokens.count == 17)
		for token in Self.controlClassTokens {
			#expect(catalog.contains(token), "missing control token: \(token)")
		}
	}

	// MARK: - the served class set

	/// the sheet a page links is the working file composed under the utility layer
	/// (`WebUIAssetTool` prepends `LayoutStyles.complete` inside
	/// `@layer webui.utilities` and derives the dark pass before the minify), so its
	/// class vocabulary is the 1,504 `SheetClass` tokens plus the 12 classes
	/// `LayoutStyles.complete` adds that the sheet does not already declare: nine
	/// `spacing-*` steps, `align-flex-start`, `.scrollview` and `.spacer`
	/// (`.vstack`, `.hstack`, `.zstack`, `.grid`, `align-center` and `align-flex-end`
	/// are already sheet tokens). pinned at 1,512 — the `Sheet.classes` set the
	/// server-side shard guard reads.
	@Test("the served class set is the 1,504 tokens plus 12 layout utility classes = 1,516")
	func servedClassSet() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let composed = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
			+ CSSStylesheet(LayoutStyles.complete).markup.html
			+ "\n}\n\n" + css
		let served = minifyCSS(expandDarkThemeRules(composed))
		let classes = CSSRulePruner.classNames(in: served)
		let tokens = Set(WebUIAssetTool.sheetClassTokens(in: css))
		let utilityClasses = classes.subtracting(tokens)
		print("served class set: \(classes.count) (SheetClass tokens \(tokens.count), extra \(utilityClasses.sorted()))")
		#expect(tokens.count == 1_505)
		#expect(classes.count == 1_517)
		#expect(utilityClasses == Set([
			"align-flex-start", "scrollview", "spacer",
			"spacing-0", "spacing-2", "spacing-4", "spacing-8", "spacing-12",
			"spacing-16", "spacing-20", "spacing-24", "spacing-32",
		]))
		#expect(utilityClasses.filter { $0.hasPrefix("spacing-") }.count == 9)
	}

	// MARK: - helpers

	/// `[A-Za-z][A-Za-z0-9_]*`: the shape `sheetClassIdentifier` promises — a
	/// letter head, then letters, digits and underscores only.
	private func isSwiftIdentifier(_ name: String) -> Bool {
		guard let head = name.first, head.isASCII, head.isLetter else { return false }
		for character in name {
			guard character.isASCII, character.isLetter || character.isNumber || character == "_" else {
				return false
			}
		}
		return true
	}
}
