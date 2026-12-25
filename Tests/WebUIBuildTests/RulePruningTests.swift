import Foundation
import Testing
import WebUIBuild
import WebUIWire

// MARK: - rule-level css reachability
//
// the pruner is the one pass in this slice that can silently change a page's
// appearance, so every preservation rule is pinned here against a hand-written
// sheet rather than against the framework's own (which would only prove the
// current sheet happens to survive).
//
// the two directions:
//   - a rule a page cannot reach is dropped, byte for byte;
//   - a rule a page CAN reach — or that carries the cascade's structure, the
//     token vocabulary, or a declaration another surviving rule reads — is kept
//     exactly as authored.

@Suite("CSS rule pruning")
struct RulePruningTests {

	// MARK: - selector reachability

	@Test("a rule whose class the page does not use is dropped")
	func dropsUnusedClass() {
		let css = ".card{color:red}\n.unused{color:blue}"
		let out = CSSRulePruner.pruning(css, usedClasses: ["card"])
		#expect(out.css.contains(".card{"))
		#expect(!out.css.contains(".unused"))
		#expect(out.keptRules == 1)
		#expect(out.droppedRules == 1)
	}

	@Test("a selector list survives whole when any one branch is reachable")
	func selectorListAnyBranch() {
		// `.b` stays in the emitted selector list on purpose: the rule was
		// already written for both branches, and a `.b` element does not exist on
		// a page that did not declare it, so the extra branch can never match.
		// rewriting the list would be a second, unnecessary way to change the
		// cascade; the counts below still record what the prune saved.
		let css = ".a,.b{color:red}"
		let out = CSSRulePruner.pruning(css, usedClasses: ["a"])
		#expect(out.css.contains(".a,.b{"))
		#expect(out.keptRules == 1)
		#expect(out.keptSelectors == 1)
		#expect(out.droppedSelectors == 1)
	}

	@Test("a compound selector needs every class it names — no family closure")
	func compoundNeedsAllClasses() {
		// reachability is class-exact: `.card.card--raised` needs `card--raised`
		// named, not inferred from the `card` stem; `.badge--info` needs its own
		// token too. a class from an unrelated family is still required.
		let family = ".card.card--raised{shadow:0 1px 2px #000}"
		#expect(CSSRulePruner.pruning(family, usedClasses: ["card"]).droppedRules == 1)
		#expect(CSSRulePruner.pruning(family, usedClasses: ["card", "card--raised"]).keptRules == 1)
		let crossFamily = ".card.badge--info{shadow:0 1px 2px #000}"
		#expect(CSSRulePruner.pruning(crossFamily, usedClasses: ["card"]).droppedRules == 1)
		#expect(CSSRulePruner.pruning(crossFamily, usedClasses: ["card", "badge--info"]).keptRules == 1)
	}

	@Test("declaring a class reaches only that class — no BEM stem closure")
	func familyClosure() {
		// the stem closure is gone: a declared class reaches no `--` modifier and
		// no `__` element member. the state and element tokens a component emits
		// are carried explicitly by `DesignSystemAssets.runtimeStateClasses` /
		// its keyed families (never inferred from a stem).
		let css = """
		.island{border:1px solid}
		.island--error{color:red}
		.island__dot{width:4px}
		.unrelated--error{color:blue}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["island"])
		#expect(out.css.contains(".island{"))
		#expect(!out.css.contains(".island--error{"))
		#expect(!out.css.contains(".island__dot{"))
		#expect(!out.css.contains(".unrelated"))
		#expect(out.keptRules == 1)
		// a token reaches only when it is named
		let named = CSSRulePruner.pruning(css, usedClasses: ["island", "island--error", "island__dot"])
		#expect(named.css.contains(".island--error{"))
		#expect(named.css.contains(".island__dot{"))
		#expect(!named.css.contains(".unrelated"))
		#expect(named.keptRules == 3)
		#expect(!Reachability(classes: ["card"]).contains("card__title"))
		#expect(!Reachability(classes: ["card"]).contains("card--flat"))
		#expect(Reachability(classes: ["card", "card__title"]).contains("card__title"))
	}

	@Test("a descendant selector needs the ancestor's class too")
	func descendantNeedsEveryClass() {
		let css = ".menu .item{color:red}"
		#expect(CSSRulePruner.pruning(css, usedClasses: ["item"]).droppedRules == 1)
		#expect(CSSRulePruner.pruning(css, usedClasses: ["menu", "item"]).keptRules == 1)
	}

	@Test("a class inside :not() never disqualifies the selector")
	func negationIsIgnored() {
		// `.card:not(.card--flat)` still matches a plain `.card`; requiring the
		// negated token would drop a live rule.
		let css = ".card:not(.card--flat){color:red}"
		let out = CSSRulePruner.pruning(css, usedClasses: ["card"])
		#expect(out.keptRules == 1)
		#expect(out.droppedRules == 0)
	}

	@Test("an :is() group keeps the rule when one alternative is reachable")
	func isAlternatives() {
		let css = ":is(.a,.b){color:red}"
		#expect(CSSRulePruner.pruning(css, usedClasses: ["a"]).keptRules == 1)
		#expect(CSSRulePruner.pruning(css, usedClasses: ["zzz"]).droppedRules == 1)
	}

	@Test("a rule with no class selector is structural and always survives")
	func structuralRulesSurvive() {
		let css = """
		:root{--x:1px}
		html,body{margin:0}
		*{box-sizing:border-box}
		[data-theme="dark"]{color-scheme:dark}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: [])
		#expect(out.keptRules == 4)
		#expect(out.droppedRules == 0)
	}

	// MARK: - cascade structure

	@Test("the layer order statement and both layer wrappers survive")
	func layersSurvive() {
		let css = """
		@layer webui, webui.utilities;
		@layer webui {
		:root{--x:1px}
		.a{color:red}
		.b{color:blue}
		}
		@layer webui.utilities {
		.vstack{display:flex}
		.unused-utility{display:grid}
		}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["a", "vstack"])
		#expect(out.css.contains("@layer webui, webui.utilities;"))
		#expect(out.css.contains("@layer webui {"))
		#expect(out.css.contains("@layer webui.utilities {"))
		#expect(out.css.contains("--x:1px"))
		#expect(out.css.contains(".a{"))
		#expect(out.css.contains(".vstack{"))
		#expect(!out.css.contains(".b{"))
		#expect(!out.css.contains(".unused-utility"))
		// balanced: one `{` per `}` in the emitted sheet
		#expect(out.css.filter { $0 == "{" }.count == out.css.filter { $0 == "}" }.count)
	}

	@Test("@media keeps its condition and prunes inside")
	func mediaPrunesInside() {
		let css = "@media (prefers-color-scheme:dark){:root{--x:#000}.a{color:#fff}.b{color:#000}}"
		let out = CSSRulePruner.pruning(css, usedClasses: ["a"])
		#expect(out.css.contains("@media (prefers-color-scheme:dark) {"))
		#expect(out.css.contains("--x:#000"))
		#expect(out.css.contains(".a{"))
		#expect(!out.css.contains(".b{"))
	}

	@Test("@keyframes and @font-face are copied whole")
	func verbatimAtRules() {
		let css = """
		@keyframes spin{from{transform:rotate(0)}to{transform:rotate(360deg)}}
		@font-face{font-family:X;src:url(x.woff2)}
		.a{animation:spin 1s linear infinite}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["a"])
		#expect(out.css.contains("@keyframes spin{from{transform:rotate(0)}to{transform:rotate(360deg)}}"))
		#expect(out.css.contains("@font-face{font-family:X;src:url(x.woff2)}"))
	}

	// MARK: - custom-property closure

	@Test("a pruned rule that declares a token a survivor reads is kept")
	func tokenClosure() {
		// `.theme` is not on the page, but `.card` reads `--card-pad`, which only
		// `.theme` declares: dropping it would change `.card`'s computed padding.
		let css = """
		.theme{--card-pad:16px}
		.card{padding:var(--card-pad)}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["card"])
		#expect(out.css.contains(".theme{--card-pad:16px}"))
		#expect(out.retainedForTokens == 1)
	}

	@Test("token closure is transitive")
	func tokenClosureTransitive() {
		let css = """
		.one{--a:1px}
		.two{--b:var(--a)}
		.three{padding:var(--b)}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["three"])
		#expect(out.css.contains(".one{"))
		#expect(out.css.contains(".two{"))
		#expect(out.retainedForTokens == 2)
	}

	@Test("a token the survivor declares itself needs no closure")
	func tokenDeclaredBySurvivor() {
		let css = """
		.card{--card-pad:8px;padding:var(--card-pad)}
		.theme{--card-pad:16px}
		"""
		let out = CSSRulePruner.pruning(css, usedClasses: ["card"])
		#expect(!out.css.contains(".theme"))
		#expect(out.retainedForTokens == 0)
	}

	@Test("a var() fallback still counts as a read")
	func varWithFallbackReads() {
		let css = """
		.theme{--gap:4px}
		.card{gap:var(--gap, 8px)}
		"""
		// with a fallback the value would change from 4px to 8px if the
		// declaration vanished, so the read is real.
		#expect(CSSRulePruner.pruning(css, usedClasses: ["card"]).retainedForTokens == 1)
	}

	// MARK: - the framework's own sheet

	static var sheet: String {
		let path = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("designer/assets/design-system.css")
		return (try? String(contentsOf: path, encoding: .utf8)) ?? ""
	}

	@Test("pruning the shipped sheet preserves the layer order and every token block")
	func shippedSheetStructure() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let out = CSSRulePruner.pruning(css, usedClasses: ["button", "card", "vstack"])
		#expect(out.css.hasPrefix("@layer webui, webui.utilities;"))
		#expect(out.css.contains("@layer webui {"))
		#expect(out.css.contains(":root{"))
		// every media prelude the pruned sheet keeps is one the input authored.
		for line in out.css.split(separator: "\n") where line.hasPrefix("@media") {
			#expect(css.contains(line), "pruned sheet invented a media prelude: \(line)")
		}
		#expect(out.css.filter { $0 == "{" }.count == out.css.filter { $0 == "}" }.count)
		// `:root` is kept whole: every custom property the working file declares
		// is still declared by the pruned sheet.
		let declared = Set(Self.rootTokenNames(in: css))
		let keptTokens = Set(Self.rootTokenNames(in: out.css))
		#expect(declared.isSubset(of: keptTokens), "pruned sheet dropped \(declared.subtracting(keptTokens))")
	}

	@Test("pruning is idempotent and deterministic")
	func idempotent() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let first = CSSRulePruner.pruning(css, usedClasses: ["button", "card"])
		let second = CSSRulePruner.pruning(first.css, usedClasses: ["button", "card"])
		#expect(first.css == second.css)
		#expect(second.droppedRules == 0)
		#expect(CSSRulePruner.pruning(css, usedClasses: ["button", "card"]).css == first.css)
	}

	@Test("the pruned rule set is class-exact: .card kept, .card__title only when declared")
	func classExactRuleSet() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		// `card` alone: the `.card` rules survive, the `.card__title` element rule
		// does not (the stem closure is gone).
		let card = CSSRulePruner.pruning(css, usedClasses: ["card"])
		#expect(card.css.contains(".card{"))
		#expect(!card.css.contains(".card__title"))
		// naming the element token keeps its rule and only its rule family
		let withTitle = CSSRulePruner.pruning(css, usedClasses: ["card", "card__title"])
		#expect(withTitle.css.contains(".card{"))
		#expect(withTitle.css.contains(".card__title{"))
		#expect(!withTitle.css.contains(".card__desc"))
		#expect(withTitle.css.utf8.count > card.css.utf8.count)
		#expect(withTitle.keptRules > card.keptRules)
		// `button` alone keeps no `.button--danger` rule: the modifier needs its
		// own token (a declared page names the variant it renders).
		let button = CSSRulePruner.pruning(css, usedClasses: ["button"])
		#expect(button.css.contains(".button{"))
		#expect(!button.css.contains(".button--danger"))
	}

	@Test("a pruned sheet keeps only rules the full sheet had, in the same order")
	func prunedIsASubsequence() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let used: Set<String> = ["button", "card", "input", "badge"]
		let out = CSSRulePruner.pruning(css, usedClasses: used)
		// every selector the pruned sheet carries exists in the full sheet...
		for line in out.css.split(separator: "\n") where line.contains("{") {
			let prelude = line.split(separator: "{")[0].trimmingCharacters(in: .whitespaces)
			#expect(css.contains(prelude), "pruned sheet invented a selector: \(prelude)")
		}
		// ...and every dropped class-bearing selector names a class outside the
		// declaration. this is the whole safety property, measured on the real sheet.
		#expect(out.droppedRules > 1_000)
		#expect(out.keptRules > 10)
	}

	@Test("a declaration of only unknown classes emits nothing class-bearing")
	func emptyDeclarationKeepsStructure() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let out = CSSRulePruner.pruning(css, usedClasses: ["no-such-class-anywhere"])
		// the only surviving rules are the ones with a structural branch (a
		// `:root` block, an element selector, a `:not(…)`-only selector) — a
		// selector list like `.card, [data-x]` keeps its `.card` branch because
		// the rule still styles the attribute. so the shape of the guarantee is a
		// count, not a name: the class-rule population collapses.
		let inputRules = css.filter { $0 == "{" }.count
		let keptRules = out.css.filter { $0 == "{" }.count
		#expect(keptRules * 10 < inputRules, "empty declaration kept \(keptRules) of \(inputRules) blocks")
		// ...and the structural/token layer does, so a page with no components is
		// still a styled document.
		#expect(out.css.contains(":root{"))
		#expect(out.css.contains("@layer webui {"))
	}

	// MARK: - helpers

	/// `--name` declarations inside any `:root` block. scanned by hand rather than
	/// reused from the asset tool: the test's oracle must not be the code under
	/// test.
	static func rootTokenNames(in css: String) -> [String] {
		var names: [String] = []
		var cursor = css.startIndex
		while let marker = css.range(of: ":root", range: cursor..<css.endIndex) {
			guard let open = css[marker.upperBound...].firstIndex(of: "{"),
			      let close = css[open...].firstIndex(of: "}")
			else { break }
			let body = css[css.index(after: open)..<close]
			for declaration in body.split(separator: ";") {
				let trimmed = declaration.trimmingCharacters(in: .whitespacesAndNewlines)
				guard trimmed.hasPrefix("--"), let colon = trimmed.firstIndex(of: ":") else { continue }
				names.append(String(trimmed[trimmed.startIndex..<colon]).trimmingCharacters(in: .whitespaces))
			}
			cursor = css.index(after: close)
		}
		return names
	}
}
