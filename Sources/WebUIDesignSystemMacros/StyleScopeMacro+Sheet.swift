import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - the compile-time sheet

/// one folded style member: its declaration list and its parsed branches.
struct FoldedStyle {
	/// the `property:value;` pairs, in emit order.
	let declarations: [(property: String, value: String)]
	/// the branch scopes the style rides, in emit order.
	let branches: [FoldedBranch]
}

/// one folded branch: the compile-time mirror of a supported
/// ``StyleRuleBranch`` case.
///
/// the mirror covers the branch shapes the fold reads — a pseudo-class
/// (`.state`), an at-rule query (`.media`, `.container`) and a scope carrying
/// its own declarations (`.scoped`). every case renders the canonical selector
/// text `StyleRuleBranch/writeSelector(into:)` writes (so the style token
/// matches) and the css `StyleCompiler/writeBranch` emits (so the sheet's
/// bytes match).
indirect enum FoldedBranch {
	/// `:<state raw value>` — `&:hover`.
	case state(String)
	/// `@media <query>`.
	case media(String)
	/// `@container <query>`.
	case container(String)
	/// `<scope>{<declarations>}` — a branch carrying its own declaration list.
	case scoped(FoldedBranch, declarations: [(property: String, value: String)])

	/// the branch's canonical text, marker included — the bytes the style token
	/// folds, mirrored from `StyleRuleBranch/canonicalText`.
	var canonicalText: String {
		switch self {
		case .state(let rawValue):
			return ":" + rawValue
		case .media(let query):
			return "@media " + query
		case .container(let query):
			return "@container " + query
		case .scoped(let scope, let declarations):
			var text = scope.canonicalText + "{"
			for declaration in declarations {
				text += declaration.property + ":" + declaration.value + ";"
			}
			return text + "}"
		}
	}

	/// the css `StyleCompiler/writeBranch` emits for this branch under `token`,
	/// or `nil` when the query is unsafe and the branch is dropped.
	func emittedCSS(token: String, declarations: [(property: String, value: String)]) -> String? {
		switch self {
		case .state(let rawValue):
			return "." + token + ":" + rawValue + SheetFold.block(declarations)
		case .media(let query):
			guard SheetFold.isSafeQuery(query) else { return nil }
			return "@media " + query + "{." + token + SheetFold.block(declarations) + "}"
		case .container(let query):
			guard SheetFold.isSafeQuery(query) else { return nil }
			return "@container " + query + "{." + token + SheetFold.block(declarations) + "}"
		case .scoped(let scope, let own):
			return scope.emittedCSS(token: token, declarations: own)
		}
	}
}

/// the sheet the member role folds over the scope members it could read.
enum SheetFold {
	/// the canonical document-wide layer order, mirrored from
	/// `CascadeLayer/orderStatement`: framework first, utilities second, host last.
	static let orderStatement = "@layer webui, webui.utilities, host;"
	/// the layer a host's own styles ride, mirrored from `CascadeLayer/host`.
	static let hostLayer = "host"

	/// the compiled sheet's bytes for `styles`, the scope's folded members.
	///
	/// the walk is `StyleCompiler/write(_:layer:into:)`'s: dedupe by class
	/// token in first-seen order, skip a style that declares nothing, emit the
	/// base rule only when the style has declarations, then one rule per
	/// branch, and ship no bytes at all when no rule survives.
	static func sheet(_ styles: [FoldedStyle]) -> String {
		var seen: Set<String> = []
		var rules = ""
		var ruleCount = 0
		for style in styles {
			let token = className(for: style.declarations, branches: style.branches)
			guard seen.insert(token).inserted else { continue }
			// an override-only style (a media-scoped delta) has no base
			// declarations, and an empty `.<token>{}` rule is bytes that say
			// nothing: the branch rules are the whole declaration.
			guard !style.declarations.isEmpty || !style.branches.isEmpty else { continue }
			ruleCount += 1
			if !style.declarations.isEmpty {
				rules += "." + token + block(style.declarations)
			}
			for branch in style.branches {
				if let emitted = branch.emittedCSS(token: token, declarations: style.declarations) {
					rules += emitted
				}
			}
		}
		guard ruleCount > 0 else { return "" }
		return orderStatement + "@layer " + hostLayer + "{" + rules + "}"
	}

	/// `{property:value;…}` — one declaration block, in emit order.
	static func block(_ declarations: [(String, String)]) -> String {
		var text = "{"
		for declaration in declarations {
			text += declaration.0 + ":" + declaration.1 + ";"
		}
		return text + "}"
	}

	/// whether an at-rule prelude can ship, mirrored from
	/// `StyleCompiler/isSafeQuery`: an empty query or one carrying `{`, `}`,
	/// `;`, `/*` or `</style` drops its branch.
	static func isSafeQuery(_ query: String) -> Bool {
		guard !query.isEmpty else { return false }
		for sequence in ["{", "}", ";", "/*", "</style"] where query.contains(sequence) {
			return false
		}
		return true
	}

	/// the `w-<8 base36>` class token `Style/init(_:branches:)` mints for a
	/// style: `property`, `:`, `value`, `;` per declaration — each text closed
	/// by the `0xff` terminator — then each branch's canonical text, then the
	/// low 41 bits as base36.
	static func className(
		for style: [(String, String)],
		branches: [FoldedBranch] = []
	) -> String {
		var stream = FNV1a.Stream()
		for declaration in style {
			stream.combine(declaration.0)
			stream.combine(":")
			stream.combine(declaration.1)
			stream.combine(";")
		}
		for branch in branches {
			stream.combine(branch.canonicalText)
		}
		return "w-" + base36(stream.state)
	}
}
