import WebUIClientRuntime
import WebUIIslandFixtures
import WebUISmokeFeatures

// the in-repo bundle fixture (C4-G, extended by C4-K-fix): one artifact
// hosting the three smoke capabilities plus the smoke DOM-action feature.
// `@main` without a `main.swift` — the `IslandBundle` extension in
// `WebUIClientRuntime` owns `main()` (`IslandEntry.run(Self.self)`), so the
// whole bundle is the member list below: the authoring-surface proof.
//
// the feature grants `.domOps` and declares no channel (the builder binds it
// to `FeatureChannel.domAction`, 16), so the bundle's union grant is
// `.domOps`: the artifact exports the client ABI's seven doors beside the five
// wire doors and `webui_bundle_info`. the manifest writer shadows the three
// standalone island entries whose names these members own (`counter`,
// `width-probe`, `validate`); the standalone products are still built and
// pinned as the per-island regression surface.
@main
struct WebUISmokeBundle: IslandBundle {
	static var islands: IslandList {
		CounterIsland.self
		WidthProbeIsland.self
		ValidateIsland.self
		SmokeDomActionFeature.self
	}
}
