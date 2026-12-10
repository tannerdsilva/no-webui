// MARK: - DOMTarget
//
// compile-time identity for a dom element. one declaration names the id a
// fragment patch replaces, an aria attribute points at, and an in-page anchor
// deep-links to, so a mismatched string cannot drift away from the element
// that carries it.
//
// the default mint is deterministic and obfuscated: fnv-1a over the declaring
// case's raw value, formatted `id-` + 8 base36 chars. the digest is `StyleHash`
// (the `0xff` terminator included), so an id stays identical across the host
// server and an embedded wasm island — one hasher for a style's class name and a
// dom target's id.

/// compile-time identity for a dom element: a fragment-patch target, an aria
/// cross-reference, or an in-page anchor.
///
/// the default token is deterministic and obfuscated (`id-<8-base36>`), so the
/// same declaration renders the same id on every pass, and no page can come to
/// depend on a readable spelling.
public protocol DOMTarget: Sendable, Hashable {
	/// the `id="…"` value this target renders as.
	var idToken: String { get }
}

/// the default mint: a string raw value hashes to `id-` + 8 base36 chars.
///
/// this is the door an enum case conformance uses — declare the enum with
/// `String` raw values and `DOMTarget` already has its `idToken` witness.
extension DOMTarget where Self: RawRepresentable, RawValue == String {
	/// the minted token for the conforming case's raw value.
	public var idToken: String { domTargetToken(for: rawValue) }
}

/// a dom target minted from an arbitrary seed string.
///
/// the door for an identity that is not an enum case: a section key read from
/// data, a loop index, or a route segment. the seed is hashed, never rendered.
public struct MintedDOMTarget: DOMTarget {
	/// the seed the token is minted from.
	public let seed: String

	/// the deterministic `id-<8-base36>` token for ``seed``.
	public var idToken: String { domTargetToken(for: seed) }

	/// mint a target from a seed string.
	public init(_ seed: String) { self.seed = seed }
}

/// a readable in-page anchor (`#typography`) for deep links.
///
/// the slug is rendered verbatim as the element's `id`, so it is the one kind
/// of dom id a url fragment may name without decoding.
///
/// - note: this is the **link fragment** target. it shares a name with, and is
///   unrelated to, the text-selection anchor in `WebUIWorkspaces`
///   (`Document/Selection.swift`) — that type marks a range inside a document
///   selection; this one names an element a `#fragment` scrolls to. they live
///   in different modules and never meet in one scope.
public struct AnchorTarget: DOMTarget {
	/// the url fragment this target answers to, without the leading `#`.
	public let fragmentSlug: String

	/// the element id: the slug itself, unabridged.
	public var idToken: String { fragmentSlug }

	/// make an anchor target from its fragment slug.
	public init(_ fragmentSlug: String) { self.fragmentSlug = fragmentSlug }
}

// MARK: - the mint

/// the minted `id-` token for a seed.
///
/// the digest is ``StyleHash``'s: fnv-1a over the seed's utf8 bytes, closed by
/// the `0xff` terminator `StyleHash.combine(_:)` appends. this file owns no
/// hash arithmetic — only the digit spelling stays local, because
/// ``StyleHash/token(prefix:)`` emits the low *41* bits and eight base36 digits
/// hold up to 41.36: folding the state to 41 bits first would move the token for
/// roughly a fifth of all seeds, and the mint is a contract the wire pins.
private func domTargetToken(for seed: String) -> String {
	var hash = StyleHash()
	hash.combine(seed)
	return "id-" + base36(hash.state)
}

/// the low 8 base36 digits of a 64-bit value.
///
/// 36^8 is about 2^41.4, so 8 digits keep roughly 41 bits — enough that a
/// page's worth of targets does not collide, and short enough to read.
private func base36(_ value: UInt64) -> String {
	let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz".utf8)
	var remaining = value
	var digits = [UInt8](repeating: 48, count: 8)
	for index in stride(from: digits.count - 1, through: 0, by: -1) {
		digits[index] = alphabet[Int(remaining % 36)]
		remaining /= 36
	}
	return String(decoding: digits, as: UTF8.self)
}
