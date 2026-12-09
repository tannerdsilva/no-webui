// the typed custom-property handle.
//
// a `StyleVar` is a css custom property whose Swift value type is part of its
// own name: `StyleVar<SpaceToken>` can only be written with a `SpaceToken` and
// only read back as one. the name is minted from the declaration site, so two
// variables declared in different places never collide, and the same declaration
// always mints the same name across processes — a host render and a wasm island
// re-render agree without exchanging a string.

// MARK: - StyleVar

/// a type-tagged, hash-scoped css custom property, spelled `--v-<8 base36>`.
///
/// the value type is the tag: ``StyleDecl/set(_:_:)`` writes only a `Value`, so a
/// colour cannot land in the length a sibling subtree reads. the name derives
/// from `file`, `line` and `key`, which is what makes it stable per declaration
/// site and distinct between sites without a registry.
public struct StyleVar<Value: StyleValue>: Sendable, Hashable {
	/// the custom property name, `--v-` plus eight base36 digits.
	public let cssName: String

	/// mint the variable for the declaration site `key` at `file`:`line`.
	///
	/// the defaults are the caller's own source location, so `StyleVar("gutter")`
	/// is already unique to the line it is written on.
	public init(_ key: StaticString, file: StaticString = #fileID, line: UInt = #line) {
		var hash = StyleHash()
		hash.combine("\(file):\(line):\(key)")
		self.cssName = hash.token(prefix: "--v-")
	}
}
