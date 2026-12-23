// MARK: - the feature channel vocabulary
//
// a client feature owns binary `webui_event` channels, and the wire numbers
// are a global namespace: the engine's own `EventChannel` occupies 1…15, so a
// feature channel starts at 16. the typed vocabulary names the channels the
// engine actually produces; `custom(_:)` is the escape hatch for an advanced
// channel a consumer produces itself.

/// a binary `webui_event` channel a client feature owns.
///
/// the engine delivers every `data-island-action` dispatch (the `{region,
/// action, value}` request json) on ``domAction`` (16) to the region's bundle
/// module after the island's own dispatch, alongside the link-sink channels
/// (9/10/11/12) it already delivers to the module. the raw value is the wire
/// number `webui_event` carries in its first argument, so it is pinned here
/// rather than derived from declaration order.
public struct FeatureChannel: RawRepresentable, Hashable, Sendable {
	/// the wire number `webui_event` carries.
	public let rawValue: Int32

	/// a feature channel over a wire number.
	public init(rawValue: Int32) {
		self.rawValue = rawValue
	}

	/// the first feature channel, past the engine's `EventChannel` 1…15: the
	/// engine delivers every `data-island-action` dispatch to the region's
	/// module on this channel as the `{region, action, value}` request json,
	/// after the island dispatch and patch. a `.domOps` feature that declares
	/// no ``ClientFeature/channels`` is bound to this channel automatically.
	public static let domAction = FeatureChannel(rawValue: 16)

	/// an advanced channel a consumer produces itself (the engine does not
	/// deliver it; the feature must be driven through the client ABI).
	public static func custom(_ rawValue: Int32) -> FeatureChannel {
		FeatureChannel(rawValue: rawValue)
	}
}
