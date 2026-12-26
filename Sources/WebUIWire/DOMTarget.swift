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

/// a readable dom target: the slug the caller writes is the `id` the element
/// renders.
///
/// ``MintedDOMTarget`` hashes its seed, so its id can never be depended on;
/// this is the opposite door — the id is part of a contract someone else
/// wrote (a browser's autofill key, a stylesheet selector, a fragment that
/// names `#notes`), so the spelling is the declaration and the token is only
/// its opaque handle. ``ElementAttribute/id(_:)-(DOMTarget)`` already keeps a
/// non-minted spelling, so `.region(LiteralDOMTarget("notes")!)` emits
/// `id="notes"` where a minted target emits `id="i-…"`.
///
/// the slug is validated at init: `init?` answers nil for anything outside the
/// readable id grammar, the repo's failable-validation idiom
/// (`ComponentID(domID:)`, `IDToken(domID:)`).
public struct LiteralDOMTarget: DOMTarget {
	/// the readable `id="…"` spelling, as validated at init.
	public let slug: String

	/// the element id: the slug itself, unabridged.
	public var idToken: String { slug }

	/// the 8-byte identity, minted from the slug the way a
	/// ``MintedDOMTarget``'s is minted from its seed.
	public var token: IDToken { domTargetToken(for: slug) }

	/// make a readable target from `slug`, or nil when `slug` is not a valid
	/// readable dom id.
	///
	/// the grammar is `[A-Za-z][A-Za-z0-9_:-]*`: a leading ascii letter, then
	/// ascii letters, digits, `_`, `:` and `-`. it is the subset that needs no
	/// escaping in an html attribute, a css selector or a url fragment, and it
	/// rejects the empty string, a leading digit, whitespace, quotes and every
	/// non-ascii scalar.
	public init?(_ slug: String) {
		guard isReadableDOMID(slug) else { return nil }
		self.slug = slug
	}
}

/// whether `slug` is the readable dom id grammar `[A-Za-z][A-Za-z0-9_:-]*`.
///
/// checked over the utf8 view: the grammar is ascii-only, so the first
/// non-ascii scalar fails the byte test and the check allocates no `String`.
private func isReadableDOMID(_ slug: String) -> Bool {
	var first = true
	for byte in slug.utf8 {
		if first {
			guard (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) else { return false }
			first = false
			continue
		}
		switch byte {
		case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x5F, 0x3A, 0x2D:
			continue
		default:
			return false
		}
	}
	return !first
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
