// the closed catalog of styles a component, page or island can render.
//
// the point is the *closed* part. a style a component might emit on a branch the
// server never took is still declared here, so the host document can ship every
// rule the client might ask for — a conditional view branch and a hydrated wasm
// island both address classes the first response already carried.

// MARK: - StyleScope

/// a component, page, or island's closed catalog of styles.
///
/// every ``Style`` a conforming type can render across all its branches belongs in
/// ``allStyles``. the catalog is static because it is a compile-time fact about the
/// type, not a run-time collection: a page's scope is known before its first render.
public protocol StyleScope: Sendable {
	/// every style the scope can render, across every branch.
	static var allStyles: [Style] { get }

	/// append the scope's compiled `@layer` sheet into `buffer`.
	///
	/// the byte door of the catalog. a `@StyleScope` enum ships a body that folds
	/// the sheet at compile time and appends the pre-folded bytes; this default is
	/// what a hand-written scope and ``EmptyStyleScope`` get, and it compiles the
	/// same sheet at run time — the same bytes either way, only slower.
	static func writeStyles(into buffer: inout [UInt8])
}

// MARK: - the runtime default

extension StyleScope {
	/// compile the catalog and stream it into `buffer`.
	public static func writeStyles(into buffer: inout [UInt8]) {
		_ = StyleCompiler.write(allStyles, into: &buffer)
	}
}

// MARK: - EmptyStyleScope

/// the scope of a type that renders no styles of its own.
///
/// it is the default for a view, island or page that only uses the sheet's own
/// classes, so "no styles" is a spelling rather than an absence.
public enum EmptyStyleScope: StyleScope {
	/// no styles.
	public static var allStyles: [Style] { [] }
}

// MARK: - @StyleScope

/// a plain enum becomes a compile-time ``StyleScope`` catalog.
///
/// the member role emits ``StyleScope/allStyles`` and the byte-sink
/// `writeStyles(into:)`; the extension role attaches the conformance. a scope
/// whose every member is a closed `Style([...])` literal folds its sheet at
/// compile time and falls back to ``StyleCompiler`` (with a note) otherwise.
@attached(member, names: named(allStyles), named(writeStyles))
@attached(extension, conformances: StyleScope)
public macro StyleScope() = #externalMacro(module: "WebUIDesignSystemMacros", type: "StyleScopeMacro")
