// MARK: - diff exclusion
//
// `data-webui-diff="exclude"` marks a subtree the byte differ must never ship
// or let move its ancestors' own-bytes hashes. the scan side lives in the
// host's `MarkupScan`; this is the authoring door that emits the attribute.
//
// host-only compiled: an island never diffs and pays 0 B for this file.

#if !hasFeature(Embedded)
/// the diff-exclusion attribute a subtree opts out of patching with.
public enum DiffExclusion {
	/// `data-webui-diff` (emitted through `ElementAttribute.data(name:value:)`).
	public static let attributeName = "data-webui-diff"
	public static let attributeValue = "exclude"
}

extension ViewNode {
	/// emits `data-webui-diff="exclude"` through `ViewNode.adding(attributes:)`.
	public consuming func excludedFromDiff() -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.data(name: "webui-diff", value: DiffExclusion.attributeValue)])
	}
}

extension View {
	/// emits `data-webui-diff="exclude"` on this view's root element.
	public consuming func excludedFromDiff() -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.excludedFromDiff()
	}
}
#endif
