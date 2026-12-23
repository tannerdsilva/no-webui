// MARK: - the smoke DOM-action feature
//
// the in-repo proof that a `.domOps` feature declares no channel: the builder
// binds it to `FeatureChannel.domAction` (16), the engine delivers every
// `data-island-action` dispatch to the region's bundle module on that channel
// as the `{region, action, value}` request json, and the feature patches the
// region through a version-1 `dom_apply` frame. `frame` sets a marker on the
// smoke page's stable `smoke-chart` region at the boot tick.

import WebUIClientRuntime
import WebUIWire

/// a `.domOps` feature with **no** `channels` declaration: the builder's
/// default binds it to `FeatureChannel.domAction` (16).
public enum SmokeDomActionFeature: ClientFeature {
	/// the declared name — the literal the plugin's name audit reads.
	public static let name = "smoke-dom-action"

	/// the grant the artifact's union grant and import audit read.
	public static var capabilities: ClientCapabilities { [.domOps] }

	/// handle the action request json the engine delivers on channel 16:
	/// `{region, action, value}` → set `data-feature-action` on the region
	/// element to the action's wire identity.
	public static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		guard let request = IslandDispatchRequest(json: event.text) else { return nil }
		return .ops([.setAttr(id: request.region, name: "data-feature-action", value: request.action)])
	}

	/// the smoke page's counter message id: the span the counter island renders
	/// inside its own mounted region, so the boot-tick op stays inside the
	/// bundle's region scope (the dom_apply door resolves only owned regions).
	private static let frameTarget = AnchorTarget("island-counter-msg")

	/// the boot frame tick: stamp `data-feature-frame="1"` on the counter
	/// island's stable message span (idempotent across repeated ticks).
	public static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome? {
		.ops([.setAttr(id: frameTarget.idToken, name: "data-feature-frame", value: "1")])
	}
}
