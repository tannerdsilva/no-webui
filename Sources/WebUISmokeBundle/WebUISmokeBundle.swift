import WebUIClientRuntime
import WebUIIslandFixtures

// the in-repo bundle fixture (C4-G): one artifact hosting the three smoke
// capabilities. `@main` without a `main.swift` — the `IslandBundle` extension in
// `WebUIClientRuntime` owns `main()` (`IslandEntry.run(Self.self)`), so the whole
// bundle is the member list below: the authoring-surface proof.
//
// the members have no capability grant (the union grant is empty), so the
// artifact exports the five wire doors plus `webui_bundle_info` and installs no
// client ABI. the manifest writer shadows the three standalone island entries
// whose names these members own (`counter`, `width-probe`, `validate`); the
// standalone products are still built and pinned as the per-island regression
// surface.
@main
struct WebUISmokeBundle: IslandBundle {
	static var islands: IslandList {
		CounterIsland.self
		WidthProbeIsland.self
		ValidateIsland.self
	}
}
