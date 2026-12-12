// MARK: - @IDScope
//
// a plain enum becomes a compile-time dom-id scope. the author writes the cases;
// the macro writes the witness:
//
//	@IDScope
//	public enum PageRegion {
//	    case hero
//	    case footer
//	}
//
// every case folds to a 64-bit fnv-1a constant over
// `"<lexicalTypeChain>.<caseName>"`, so `token` is one `switch` of inline
// `IDToken(rawHash: 0x…)` arms: no string, no reflection, and no allocation on
// the host or in an embedded wasm island. two enums that both declare
// `case panel` mint different tokens because the type chain is part of the seed.
//
// the declaration lives here, in the wire leaf, for the same reason
// `@IslandPayload` does: an island may import the shared layer only, so a macro
// declared in the host design-system module would be unreachable from exactly
// the code that needs it. a macro target is compile-time only — it contributes
// no symbol to an island artifact.
//
// the implementation is `WebUIDesignSystemMacros.IDScopeMacro` (U02): a member
// role that emits `token` and an extension role that attaches `DOMTarget`. the
// `idToken` requirement of `DOMTarget` is satisfied by the protocol's own
// default (`token.domID`), so the host writes neither witness.
@attached(member, names: named(token))
@attached(extension, conformances: DOMTarget)
public macro IDScope() = #externalMacro(module: "WebUIDesignSystemMacros", type: "IDScopeMacro")

// MARK: - @AnchorScope
//
// a plain enum becomes a readable url-fragment scope:
//
//	@AnchorScope
//	public enum Section {
//	    case typography
//	    case dataNav
//	}
//
// the member role emits `fragmentSlug`, one arm per case, with the case name
// mapped from camelCase to kebab-case (`dataNav` -> `"data-nav"`) unless the
// case declares an explicit `String` raw value, which is rendered verbatim. this
// is the one opt-in for a human-readable `#fragment`: a dom target's id is an
// opaque minted token, and only an anchor is meant to be read out of a url.
//
// the extension role attaches `AnchorScope`, so a generated scope reads through
// the same protocol a hand-written conformance does.
@attached(member, names: named(fragmentSlug))
@attached(extension, conformances: AnchorScope)
public macro AnchorScope() = #externalMacro(module: "WebUIDesignSystemMacros", type: "AnchorScopeMacro")
