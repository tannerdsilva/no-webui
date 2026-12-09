// MARK: - FragmentPatch
//
// one typed dom patch: which target to touch, how, and the view-node content
// to render into it. a handler carries this instead of a pre-rendered
// `(id, html)` pair, so a patch target is a compile-time declaration and the
// markup is produced by the same arena walk as the page.
//
// the patch is the declaration; no server or websocket path consumes it in
// this slice (`T13` ships the wire form).

/// one typed fragment patch — the unit a handler answers with to change part
/// of an already-rendered page.
public enum FragmentPatch: Sendable {
	/// replace the target's whole subtree with `content`.
	case replace(target: any DOMTarget, content: ViewNode, transition: Bool? = nil)
	/// morph the target's subtree toward `content`, keeping nodes that match.
	case morph(target: any DOMTarget, content: ViewNode, transition: Bool? = nil)
	/// insert `content` into the target, after `before` when one is named.
	case append(target: any DOMTarget, content: ViewNode, before: String? = nil, transition: Bool? = nil)
	/// replace the target's text with `value`.
	case text(target: any DOMTarget, value: String, transition: Bool? = nil)
	/// remove the target from the document.
	case remove(target: any DOMTarget)

	/// the id token of this patch's target.
	public var targetToken: String {
		switch self {
		case .replace(let target, _, _), .morph(let target, _, _), .text(let target, _, _):
			return target.idToken
		case .append(let target, _, _, _), .remove(let target):
			return target.idToken
		}
	}
}

// MARK: - typed constructors

// the case constructors already take a `DOMTarget`; these add the two things
// a call site wants on top — a leading target argument and a view-builder
// block for the content cases — so `.replace(PageRegion.panel) { … }` reads
// like the element it patches.

extension FragmentPatch {
	/// replace the target's subtree with a view block's content.
	public static func replace(
		_ target: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.replace(target: target, content: content(), transition: transition)
	}

	/// morph the target's subtree toward a view block's content.
	public static func morph(
		_ target: some DOMTarget,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.morph(target: target, content: content(), transition: transition)
	}

	/// append a view block's content to the target, after `before` when given.
	public static func append(
		_ target: some DOMTarget,
		before: String? = nil,
		transition: Bool? = nil,
		@ViewBuilder content: () -> ViewNode
	) -> FragmentPatch {
		.append(target: target, content: content(), before: before, transition: transition)
	}

	/// replace the target's text with `value`.
	public static func text(
		_ target: some DOMTarget,
		_ value: String,
		transition: Bool? = nil
	) -> FragmentPatch {
		.text(target: target, value: value, transition: transition)
	}

	/// remove the target from the document.
	public static func remove(_ target: some DOMTarget) -> FragmentPatch {
		.remove(target: target)
	}
}
