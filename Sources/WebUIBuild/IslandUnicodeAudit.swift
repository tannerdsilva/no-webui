// MARK: - unicode-free audit
//
// the unicode-free symbol gate (C1-C): a product that opts into the
// unicode-free build contract (`webui-islands.json` `unicodeFree` or the
// `--unicode-free` verb flag) compiles with `-DWEBUI_UNICODE_FREE` and must
// link zero unicode-data-table symbols. the embedded stdlib's normalization-
// aware String compare/hash path (`_stringCompareSlow`, `normalizedHash`,
// `hasNormalizationBoundary`) and the `_swift_stdlib_*` table accessors it
// calls are what pull the four table families into an island artifact; the
// audit reads the unstripped name section (`llvm-nm --defined-only`) because
// stripping removes the symbol names.
//
// matching is prefix + substring, not a data-block sha: a partial-table leaf
// pulls only one of the four families (normalization, scalar-props, grapheme,
// emoji), so the full four-family block digest does not match it (measured in
// the C1-A spike: leaf b/e/f/g all report `unicode_block.found=false`).
//
// `llvm-nm` prints a defined GOT stub as `GOT.data.internal.<symbol>`; the
// wrapper is stripped before matching so the stub matches its own symbol's
// prefix (`GOT.data.internal._swift_stdlib_nfd_decompositions`).
//
// the signature is stable: `LeanSymbolAudit`'s `unicode-table` row carries
// these two arrays and its matcher calls `matches(_:prefixes:substrings:)`
// (C1-D), and the island plugin mirrors the same two arrays (a command
// plugin cannot import a library) — `IslandUnicodeOptInTests` pins the mirror.

/// the unicode-table symbol oracle for the unicode-free opt-in.
package enum IslandUnicodeAudit {

	/// symbol prefixes that name a unicode table accessor: the
	/// `_swift_stdlib_*` normalization/scalar-props/grapheme/emoji accessors
	/// and the stdlib hashing seed compiled beside them
	/// (`$es32_swift_stdlib_Hashing_parameters`, listed with the family in the
	/// C1-A baseline).
	package static let forbiddenPrefixes: [String] = [
		"_swift_stdlib_",
		"$es32_swift_stdlib_",
	]

	/// symbol substrings that name a normalization path: the slow comparison,
	/// the normalized hash, and the normalization-boundary probe.
	package static let forbiddenSubstrings: [String] = [
		"stringCompareSlow",
		"normalizedHash",
		"hasNormalizationBoundary",
	]

	/// the `llvm-nm` wrapper a defined GOT stub carries.
	private static let gotWrapper = "GOT.data.internal."

	/// whether one `llvm-nm` symbol matches the `prefixes` + `substrings`
	/// families: the GOT wrapper is stripped, then a prefix or substring hit
	/// flags it. `isViolation` passes the canonical tables; the
	/// `unicode-table` rule row passes the lists it carries.
	package static func matches(_ symbol: String, prefixes: [String], substrings: [String]) -> Bool {
		var name = symbol
		if name.hasPrefix(gotWrapper) { name.removeFirst(gotWrapper.count) }
		if prefixes.contains(where: { name.hasPrefix($0) }) { return true }
		return substrings.contains(where: { name.contains($0) })
	}

	/// whether one `llvm-nm` symbol names a unicode table.
	package static func isViolation(_ symbol: String) -> Bool {
		matches(symbol, prefixes: forbiddenPrefixes, substrings: forbiddenSubstrings)
	}

	/// the offending symbols among `symbols`, deduplicated and sorted so the
	/// result is independent of `llvm-nm`'s output order.
	package static func violations(in symbols: [String]) -> [String] {
		var hits: Set<String> = []
		for symbol in symbols where isViolation(symbol) {
			hits.insert(symbol)
		}
		return hits.sorted()
	}
}
