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
//
// since B06 the compiler is a byte sink: ``write(_:layer:into:)`` appends the
// sheet to a caller's buffer and nothing on the path builds a `String`.
// ``compile(_:layer:)`` is that sink over one buffer, kept because most readers
// still want the text.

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
/// pure and synchronous: no io, no cache, no state. `write` is called once per
/// document render with the styles a walk harvested, so the cost is
/// `O(styles)` with one class rule per distinct token.
public enum StyleCompiler {
	/// append `styles` compiled into a self-contained sheet in `layer` to
	/// `buffer`, and answer how many `.<token>` class rules that was.
	///
	/// dedupes by ``Style/token`` and keeps first-seen order, so the emitted
	/// rules follow the cascade order the body rendered them in. an empty (or
	/// fully duplicated) input appends nothing and answers `0` — no layer
	/// statement and no block, so a page with no styles ships no css bytes.
	@discardableResult
	public static func write(_ styles: [Style], layer: CascadeLayer = .host, into buffer: inout [UInt8]) -> Int {
		#if hasFeature(Embedded)
		// an island renders into a document the host compiled: it has no sheet
		// to build, so the compiler, its rule builders and its query scan strip
		// out of the artifact instead of shipping bytes nothing calls.
		_ = styles
		_ = layer
		return 0
		#else
		var seen: Set<StyleToken> = []
		seen.reserveCapacity(styles.count)
		var rules: [UInt8] = []
		rules.reserveCapacity(styles.count * 48)
		var ruleCount = 0
		for style in styles {
			guard seen.insert(style.token).inserted else { continue }
			// a style with no base declarations and no branches declares
			// nothing: it ships no bytes, so it is not a rule.
			guard !style.declarations.isEmpty || !style.branches.isEmpty else { continue }
			ruleCount += 1
			// an override-only style (a media-scoped delta) has no base
			// declarations, and an empty `.<token>{}` rule is bytes that say
			// nothing: the branch rules are the whole declaration.
			if !style.declarations.isEmpty {
				writeSelector(style.token, into: &rules)
				writeBlock(style.declarations, into: &rules)
			}
			for branch in style.branches {
				writeBranch(branch, token: style.token, declarations: style.declarations, into: &rules)
			}
		}
		guard ruleCount > 0 else { return 0 }
		buffer.append(contentsOf: CascadeLayer.orderStatement.utf8)
		writeStatic("@layer ", into: &buffer)
		buffer.append(contentsOf: layer.rawValue.utf8)
		buffer.append(UInt8(ascii: "{"))
		buffer.append(contentsOf: rules)
		buffer.append(UInt8(ascii: "}"))
		return ruleCount
		#endif
	}

	/// the same sheet as ``write(_:layer:into:)``, as a value.
	///
	/// derived over one buffer: the text is the sink's own bytes decoded, so the
	/// two doors cannot disagree about a single byte.
	public static func compile(_ styles: [Style], layer: CascadeLayer = .host) -> CompiledStyleSheet {
		var bytes: [UInt8] = []
		let ruleCount = write(styles, layer: layer, into: &bytes)
		guard ruleCount > 0 else { return .empty }
		return CompiledStyleSheet(css: String(decoding: bytes, as: UTF8.self), ruleCount: ruleCount)
	}

	#if !hasFeature(Embedded)
	/// `.<token>` — the class selector every rule of one style is addressed by.
	private static func writeSelector(_ token: StyleToken, into buffer: inout [UInt8]) {
		buffer.append(UInt8(ascii: "."))
		token.writeBytes(into: &buffer)
	}

	/// `{property:value;…}` — one declaration block, in emit order.
	private static func writeBlock(_ declarations: [StyleDecl], into buffer: inout [UInt8]) {
		buffer.append(UInt8(ascii: "{"))
		for declaration in declarations {
			declaration.writeCSS(into: &buffer)
		}
		buffer.append(UInt8(ascii: "}"))
	}

	/// one scoped branch rule, with the declarations the branch carries.
	///
	/// a branch is a selector scope plus a declaration list. the plain cases
	/// ride the style's own list — `Style` is one flat set of declarations plus
	/// the scopes they ride — while ``StyleRuleBranch/scoped(_:declarations:)``
	/// supplies its own, which is how a media-scoped override ships the delta
	/// instead of restating the base. a media or container query wraps the rule
	/// rather than joining the selector.
	private static func writeBranch(
		_ branch: StyleRuleBranch,
		token: StyleToken,
		declarations: [StyleDecl],
		into buffer: inout [UInt8]
	) {
		switch branch {
		case .state(let state):
			writeSelector(token, into: &buffer)
			buffer.append(UInt8(ascii: ":"))
			buffer.append(contentsOf: state.rawValue.utf8)
			writeBlock(declarations, into: &buffer)
		case .child(let target):
			writeSelector(token, into: &buffer)
			buffer.append(UInt8(ascii: ">"))
			target.writeSelector(into: &buffer)
			writeBlock(declarations, into: &buffer)
		case .descendant(let target):
			writeSelector(token, into: &buffer)
			buffer.append(UInt8(ascii: " "))
			target.writeSelector(into: &buffer)
			writeBlock(declarations, into: &buffer)
		case .media(let query):
			guard isSafeQuery(query) else { return }
			writeStatic("@media ", into: &buffer)
			buffer.append(contentsOf: query.utf8)
			buffer.append(UInt8(ascii: "{"))
			writeSelector(token, into: &buffer)
			writeBlock(declarations, into: &buffer)
			buffer.append(UInt8(ascii: "}"))
		case .container(let query):
			guard isSafeQuery(query) else { return }
			writeStatic("@container ", into: &buffer)
			buffer.append(contentsOf: query.utf8)
			buffer.append(UInt8(ascii: "{"))
			writeSelector(token, into: &buffer)
			writeBlock(declarations, into: &buffer)
			buffer.append(UInt8(ascii: "}"))
		case .scoped(let scope, let own):
			writeBranch(scope, token: token, declarations: own, into: &buffer)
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
