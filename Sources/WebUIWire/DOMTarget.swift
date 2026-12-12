// MARK: - DOMTarget
//
// compile-time identity for a dom element. one declaration names the id a
// fragment patch replaces, an aria attribute points at, and an in-page anchor
// deep-links to, so a mismatched string cannot drift away from the element
// that carries it.
//
// the identity is the 8-byte `IDToken`; the `id="…"` spelling is derived from
// it (`i-` + 8 base36 chars), so a target carries no string until it renders.
// the digest is `StyleHash` (the `0xff` terminator included), so a token stays
// identical across the host server and an embedded wasm island — one hasher for
// a style's class name and a dom target's id.

/// compile-time identity for a dom element: a fragment-patch target, an aria
/// cross-reference, or an in-page anchor.
///
/// the default token is deterministic and obfuscated (`i-<8-base36>`), so the
/// same declaration renders the same id on every pass, and no page can come to
/// depend on a readable spelling.
public protocol DOMTarget: Sendable, Hashable {
	/// the 8-byte identity this target renders as.
	var token: IDToken { get }
	/// the `id="…"` value this target renders as.
	///
	/// a requirement so a generic `some DOMTarget` dispatches to the conforming
	/// type's own spelling — ``AnchorTarget`` renders its readable slug, every
	/// other conformer inherits the default below.
	var idToken: String { get }
}

extension DOMTarget {
	/// the default spelling: the token's `i-<8 base36>` dom id.
	public var idToken: String { token.domID }
}

/// the default mint: a string raw value hashes to `i-` + 8 base36 chars.
///
/// this is the door an enum case conformance uses — declare the enum with
/// `String` raw values and `DOMTarget` already has its `token` witness.
extension DOMTarget where Self: RawRepresentable, RawValue == String {
	/// the minted token for the conforming case's raw value.
	@available(*, deprecated, message: "declare the target as an `@IDScope` case, a `MintedDOMTarget`, or an `ElementID` — a string raw value re-derives the id from a spelling the page can mistype")
	public var token: IDToken { domTargetToken(for: rawValue) }
}

/// a dom target minted from an arbitrary seed string.
///
/// the door for an identity that is not an enum case: a section key read from
/// data, a loop index, or a route segment. the seed is hashed, never rendered.
public struct MintedDOMTarget: DOMTarget {
	/// the seed the token is minted from.
	public let seed: String

	/// the deterministic token for ``seed``.
	public var token: IDToken { domTargetToken(for: seed) }

	/// mint a target from a seed string.
	public init(_ seed: String) { self.seed = seed }
}

// MARK: - AnchorScope

/// a readable in-page anchor (`#typography`) for deep links.
///
/// the slug is the one identity a url fragment may name without decoding, so it
/// is a separate opt-in: a dom target's id stays opaque unless its declaration
/// also conforms here.
public protocol AnchorScope: Sendable, Hashable {
	/// the url fragment this scope answers to, without the leading `#`.
	var fragmentSlug: String { get }
}

/// a readable in-page anchor (`#typography`) for deep links.
///
/// the slug is rendered verbatim as the element's `id`, so it is the one kind
/// of dom id a url fragment may name without decoding. the token is still
/// minted (under an anchor-only salt) so scoped identity has an 8-byte handle.
///
/// - note: this is the **link fragment** target. it shares a name with, and is
///   unrelated to, the text-selection anchor in `WebUIWorkspaces`
///   (`Document/Selection.swift`) — that type marks a range inside a document
///   selection; this one names an element a `#fragment` scrolls to. they live
///   in different modules and never meet in one scope.
public struct AnchorTarget: DOMTarget, AnchorScope {
	/// the url fragment this target answers to, without the leading `#`.
	public let fragmentSlug: String

	/// the element id: the slug itself, unabridged.
	public var idToken: String { fragmentSlug }

	/// the 8-byte identity, domain-separated from a minted target's token.
	public var token: IDToken { anchorToken(for: fragmentSlug) }

	/// make an anchor target from its fragment slug.
	public init(_ fragmentSlug: String) { self.fragmentSlug = fragmentSlug }
}

// MARK: - the mint

/// the minted token for a seed.
///
/// the digest is ``StyleHash``'s: fnv-1a over the seed's utf8 bytes, closed by
/// the `0xff` terminator `StyleHash.combine(_:)` appends.
private func domTargetToken(for seed: String) -> IDToken {
	var hash = StyleHash()
	hash.combine(seed)
	return IDToken(rawHash: hash.state)
}

/// the anchor domain salt: `anchor` in ascii, folded as a seed word.
private let anchorDomainSalt: UInt64 = 0x616e_6368_6f72

/// the token for an anchor slug, folded under ``anchorDomainSalt``.
private func anchorToken(for slug: String) -> IDToken {
	var hash = StyleHash(seed: anchorDomainSalt)
	hash.combine(slug)
	return IDToken(rawHash: hash.state)
}
