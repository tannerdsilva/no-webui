// MARK: - FragmentPatch
//
// one typed dom patch: which target to touch, how, and the view-node content
// to render into it. a handler carries this instead of a pre-rendered
// `(id, html)` pair, so a patch target is a compile-time declaration and the
// markup is produced by the same arena walk as the page.
//
// the payload is the target's id TOKEN, not `any DOMTarget`. the wire leaf
// builds for wasm32-wasi and embedded swift has no existentials, so a stored
// `any DOMTarget` would break every island artifact (the island cross-build
// caught it). the `some DOMTarget` doors below keep the caller's spelling
// typed; the erasure happens inside the factory, where the token is all the
// payload needs.
//
// the patch is the declaration; no server or websocket path consumes it in
// this slice (`T13` ships the wire form).

/// one typed fragment patch — the unit a handler answers with to change part
/// of an already-rendered page.
public enum FragmentPatch: Sendable {
	/// replace the target element with `content`.
	///
	/// the engine swaps the element itself (`outerHTML`), not only its children,
	/// so `content` must carry the id the target answers to when the element has
	/// to survive the patch.
	case replace(targetToken: String, content: ViewNode, transition: Bool? = nil)
	/// morph the target's subtree toward `content`, keeping nodes that match.
	case morph(targetToken: String, content: ViewNode, transition: Bool? = nil)
	/// insert `content` into the target, after `before` when one is named.
	case append(targetToken: String, content: ViewNode, before: String? = nil, transition: Bool? = nil)
	/// replace the target's text with `value`.
	case text(targetToken: String, value: String, transition: Bool? = nil)
	/// remove the target from the document.
	case remove(targetToken: String)

	/// the id token of this patch's target.
	public var targetToken: String {
		switch self {
		case .replace(let token, _, _), .morph(let token, _, _), .text(let token, _, _):
			return token
		case .append(let token, _, _, _), .remove(let token):
			return token
		}
	}
}

// MARK: - typed constructors

// these add the two things a call site wants on top of the cases — a leading
// `some DOMTarget` argument that is erased to its token here, and a
// view-builder block for the content cases — so `.replace(PageRegion.panel) {
// … }` reads like the element it patches.

extension FragmentPatch {
	/// replace the target element with a view block's content.
	///
	/// the engine swaps the element itself, so the block re-renders whatever the
	/// target must still answer to after the patch.
	public static func replace(
		_ target: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.replace(targetToken: target.idToken, content: content(), transition: transition)
	}

	/// morph the target's subtree toward a view block's content.
	public static func morph(
		_ target: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.morph(targetToken: target.idToken, content: content(), transition: transition)
	}

	/// append a view block's content to the target, after `before` when given.
	public static func append(
		_ target: some DOMTarget,
		before: String? = nil,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.append(targetToken: target.idToken, content: content(), before: before, transition: transition)
	}

	/// replace the target's text with `value`.
	public static func text(
		_ target: some DOMTarget,
		_ value: String,
		transition: Bool? = nil
	) -> FragmentPatch {
		.text(targetToken: target.idToken, value: value, transition: transition)
	}

	/// remove the target from the document.
	public static func remove(_ target: some DOMTarget) -> FragmentPatch {
		.remove(targetToken: target.idToken)
	}
}

// MARK: - the token and typed-sibling doors

// a caller that already holds the 8-byte token skips the `idToken` spelling
// above until the patch renders; a caller naming a sibling target gets the
// typed `before:` instead of a string. the string doors stay — they are the
// compatibility spelling until `U30`.

extension FragmentPatch {
	/// replace a target named by its token.
	public static func replace(
		_ token: IDToken,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.replace(targetToken: token.domID, content: content(), transition: transition)
	}

	/// morph a target named by its token.
	public static func morph(
		_ token: IDToken,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.morph(targetToken: token.domID, content: content(), transition: transition)
	}

	/// append a view block to a target named by its token, after `before` when given.
	public static func append(
		_ token: IDToken,
		before: String? = nil,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.append(targetToken: token.domID, content: content(), before: before, transition: transition)
	}

	/// append a view block to a target named by its token, before a typed sibling.
	public static func append(
		_ token: IDToken,
		before sibling: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.append(targetToken: token.domID, content: content(), before: sibling.idToken, transition: transition)
	}

	/// replace a token-named target's text with `value`.
	public static func text(
		_ token: IDToken,
		_ value: String,
		transition: Bool? = nil
	) -> FragmentPatch {
		.text(targetToken: token.domID, value: value, transition: transition)
	}

	/// remove a token-named target from the document.
	public static func remove(_ token: IDToken) -> FragmentPatch {
		.remove(targetToken: token.domID)
	}

	/// append a view block before a typed sibling target — the typed `before:`
	/// door beside the string one above.
	public static func append(
		_ target: some DOMTarget,
		before sibling: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.append(targetToken: target.idToken, content: content(), before: sibling.idToken, transition: transition)
	}
}
