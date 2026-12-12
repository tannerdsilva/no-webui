// the style compiler: declared `Style` values in, one cascade-layer sheet out.
//
// a style is addressed by its own content hash (`.` + ``Style/token``), so two
// `Style` values built from the same declarations are the same class and one
// rule serves both. the compiler is where that dedupe happens: a document that
// stacks six styles on 50,000 rows carries six rules, not 300,000.
//
// the sheet is self-contained: it opens with the document-wide layer order and
// puts every rule inside one `@layer <layer>` block, so its bytes mean the same
// thing wherever they land in the document (`CascadeLayer/orderStatement` fixes
// the position from the first statement that names a layer).

// MARK: - CompiledStyleSheet

/// one compiled sheet: its css text and the number of class rules it carries.
///
/// `ruleCount` counts the `.<token>` class rules — one per distinct style that
/// declares something, whether that is a base rule or only the branch rules of
/// a media-scoped override — not the branch rules those styles additionally
/// declare. it is the dedupe pin: a 50,000-row body carrying six styles reports
/// `6`.
public struct CompiledStyleSheet: Sendable, Hashable {
	/// the css text: the layer order statement, then the `@layer` block.
	public let css: String
	/// how many distinct `.<token>` class rules the sheet declares.
	public let ruleCount: Int

	/// one compiled sheet from its parts.
	public init(css: String, ruleCount: Int) {
		self.css = css
		self.ruleCount = ruleCount
	}

	/// the sheet with no rules: no bytes, nothing to emit.
	public static var empty: CompiledStyleSheet { CompiledStyleSheet(css: "", ruleCount: 0) }
}

// MARK: - StyleCompiler

/// compiles declared styles into one `@layer` sheet.
///
/// pure and synchronous: no io, no cache, no state. `compile` is called once per
/// document render with the styles a walk harvested, so the cost is
/// `O(styles)` with one class rule per distinct token.
public enum StyleCompiler {
	/// compile `styles` into a self-contained sheet in `layer`.
	///
	/// dedupes by ``Style/token`` and keeps first-seen order, so the emitted
	/// rules follow the cascade order the body rendered them in. an empty (or
	/// fully duplicated) input yields ``CompiledStyleSheet/empty`` — no layer
	/// statement and no block, so a page with no styles ships no css bytes.
	public static func compile(_ styles: [Style], layer: CascadeLayer = .host) -> CompiledStyleSheet {
		#if hasFeature(Embedded)
		// an island renders into a document the host compiled: it has no sheet
		// to build, so the compiler, its rule builders and its query scan strip
		// out of the artifact instead of shipping bytes nothing calls.
		_ = styles
		_ = layer
		return .empty
		#else
		var seen: Set<StyleToken> = []
		seen.reserveCapacity(styles.count)
		var rules = ""
		var ruleCount = 0
		for style in styles {
			guard seen.insert(style.token).inserted else { continue }
			// a style with no base declarations and no branches declares
			// nothing: it ships no bytes, so it is not a rule.
			guard !style.declarations.isEmpty || !style.branches.isEmpty else { continue }
			ruleCount += 1
			let selector = "." + style.token.cssClass
			// an override-only style (a media-scoped delta) has no base
			// declarations, and an empty `.<token>{}` rule is bytes that say
			// nothing: the branch rules are the whole declaration.
			if !style.declarations.isEmpty {
				rules += rule(selector: selector, declarations: style.declarations)
			}
			for branch in style.branches {
				rules += branchRule(branch, selector: selector, declarations: style.declarations)
			}
		}
		guard ruleCount > 0 else { return .empty }
		return CompiledStyleSheet(
			css: CascadeLayer.orderStatement + "@layer " + layer.rawValue + "{" + rules + "}",
			ruleCount: ruleCount
		)
		#endif
	}

	#if !hasFeature(Embedded)
	/// one class rule: `<selector>{property:value;…}`.
	private static func rule(selector: String, declarations: [StyleDecl]) -> String {
		var text = selector
		text += "{"
		for declaration in declarations {
			text += declaration.property
			text += ":"
			text += declaration.value
			text += ";"
		}
		text += "}"
		return text
	}

	/// one scoped branch rule, with the declarations the branch carries.
	///
	/// a branch is a selector scope plus a declaration list. the plain cases
	/// ride the style's own list — `Style` is one flat set of declarations plus
	/// the scopes they ride — while ``StyleRuleBranch/scoped(_:declarations:)``
	/// supplies its own, which is how a media-scoped override ships the delta
	/// instead of restating the base. a media or container query wraps the rule
	/// rather than joining the selector.
	private static func branchRule(
		_ branch: StyleRuleBranch,
		selector: String,
		declarations: [StyleDecl]
	) -> String {
		switch branch {
		case .state(let state):
			return rule(selector: selector + ":" + state.rawValue, declarations: declarations)
		case .child(let target):
			return rule(selector: selector + ">" + target.cssText, declarations: declarations)
		case .descendant(let target):
			return rule(selector: selector + " " + target.cssText, declarations: declarations)
		case .media(let query):
			guard isSafeQuery(query) else { return "" }
			return "@media " + query + "{" + rule(selector: selector, declarations: declarations) + "}"
		case .container(let query):
			guard isSafeQuery(query) else { return "" }
			return "@container " + query + "{" + rule(selector: selector, declarations: declarations) + "}"
		case .scoped(let scope, let own):
			return branchRule(scope, selector: selector, declarations: own)
		}
	}

	/// whether an at-rule prelude can ship.
	///
	/// a query carrying `{`, `}`, `;` or `</style` would end the block, the
	/// declaration or the document's style element from inside it. a rejected
	/// query drops its branch rather than rewriting it: a rewritten query would
	/// silently ship css nobody declared.
	private static func isSafeQuery(_ query: String) -> Bool {
		guard !query.isEmpty else { return false }
		for sequence in ["{", "}", ";", "/*", "</style"] where containsUTF8(query, sequence) {
			return false
		}
		return true
	}
	#endif
}
