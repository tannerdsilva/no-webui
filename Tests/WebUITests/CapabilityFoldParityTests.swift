import Foundation
import Testing
import WebUI
import WebUIBuild
import WebUIChartSpec
import WebUIDesignSystem
import WebUIIslandFixtures

// MARK: - C5-B: capability fold parity
//
// the bundle-member fold must equal the standalone fold: a page that mounts an
// island whose artifact rides a multi-capability bundle folds the same
// `webui-config.capabilities` list, the same `islandURLs` join and the same
// `'wasm-unsafe-eval'` csp grant as a page mounting the same capability from a
// standalone artifact. the bundle's feature member (`smoke-dom-action`) is not
// an island region and never joins the page config unless the body mounts it;
// the config schema keys are unchanged.
//
// the html/webui document comparison records what each door owns: the mount
// fold is `WebUIDocument`'s (it is the layer that harvests the walk), the
// `clientFeatures:` door is shared, and one measured asymmetry between the two
// doors is pinned as the finding this slice reports (no behaviour change).

// MARK: - fixtures

/// the shipped manifest's table shape, as compiled-in constants: the smoke
/// bundle's member names and the standalone islands. the routes come from a
/// synthetic table (or the emitted table when the checkout has a manifest).
private enum ShippedTable {
	static let bundleName = "smoke"
	static let bundleMembers = ["counter", "smoke-dom-action", "validate", "width-probe"]
	static let standaloneIslands = ["canva-workspace", "chart", "editor", "signature", "workspaces"]
}

/// the synthetic bundle route the bundle-shaped table publishes: a hashed route
/// under the bundle's name, the shape `WebUIIslandAssets.urls` carries.
private let syntheticBundleRoute = "/__assets/webui-smoke.5a5a5a5a.wasm"

/// a table shaped like `WebUIIslandAssets.urls`: every bundle member answers at
/// the bundle's hashed route, every standalone island at its own.
private func bundleShapedTable() -> [String: String] {
	var table: [String: String] = [:]
	for island in ShippedTable.standaloneIslands {
		table[island] = "/__assets/webui-\(island).c0ffee00.wasm"
	}
	for member in ShippedTable.bundleMembers {
		table[member] = syntheticBundleRoute
	}
	return table
}

/// the routes a pre-bundle host published for the same names: each capability's
/// own artifact (the engine's stable alias).
private func standaloneTable(_ names: [String]) -> [String: String] {
	var table: [String: String] = [:]
	for name in names { table[name] = IslandHandle.assetURL(for: name) }
	return table
}

/// the three bundle-member islands the parity tests mount, in mount order.
@ViewBuilder private func memberMounts() -> some View {
	Div {
		IslandView(WebUIIslandFixtures.ValidateIsland.self, input: "a")
		IslandView(WebUIIslandFixtures.CounterIsland.self, input: "0")
		IslandView(WebUIIslandFixtures.WidthProbeIsland.self, input: "width probe")
	}
}

/// one non-resizing member mount (`validate`).
@ViewBuilder private func validateOnlyMount() -> some View {
	Div {
		IslandView(WebUIIslandFixtures.ValidateIsland.self, input: "a")
	}
}

/// one resizing mount (`width-probe`): the region carries `data-webui-island-resize`.
@ViewBuilder private func resizableMount() -> some View {
	Div {
		IslandView(WebUIIslandFixtures.WidthProbeIsland.self, input: "width probe")
	}
}

/// a standalone artifact island (`chart`) beside a bundle member (`validate`).
@ViewBuilder private func chartAndValidateMounts() -> some View {
	Div {
		IslandView(ChartIsland.self, input: .bars(title: "q", values: [1, 3, 2], interactive: true))
		IslandView(WebUIIslandFixtures.ValidateIsland.self, input: "a")
	}
}

/// the manifest `plugin wasm-island --all` leaves in this checkout, when it has
/// been run (the same gate the existing shipped-manifest tests use).
private var shippedManifestURL: URL {
	packageRootURL().appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
}

/// the `urls` map the shipped table publishes, decoded from the source the embed
/// builder emits for this checkout's manifest.
private func shippedIslandURLs() throws -> [String: String] {
	let manifest = try IslandsManifest.load(from: shippedManifestURL)
	let output = FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-c5b-shipped-\(UUID().uuidString)/IslandAssets+Generated.swift")
	_ = try WebUIIslandAssetsBuilder.embed(
		manifest: manifest,
		packageRoot: packageRootURL(),
		to: output
	)
	let source = try String(contentsOf: output, encoding: .utf8)
	let start = try #require(source.range(of: "public static let urls: [String: String] = [")?.upperBound)
	let end = try #require(source[start...].range(of: "\n\t]"))
	var table: [String: String] = [:]
	for match in String(source[start..<end.lowerBound]).matches(of: /"([^"]+)": "([^"]+)"/) {
		table[String(match.output.1)] = String(match.output.2)
	}
	return table
}

/// every key the page config schema can carry — pinned as one set so a new knob
/// (or a fold that invents a key) fails here rather than shipping silently.
private let pinnedConfigKeys: Set<String> = [
	"wsUrl", "wsReconnect", "wsMaxReconnectDelay", "wsPingInterval", "wsPongTimeout",
	"maxQueueSize", "debounceInputMs", "debounceMaxWaitMs", "optimisticSettleMs", "logLevel",
	"renderToken", "capabilities", "persistence", "maxFrameBytes", "islandURLs", "platform",
	"keymap", "devHUD", "buildStamp",
]

// MARK: - helpers

/// the decoded `webui-config` meta content — what the engine reads.
private func decodedConfig(from html: String) -> String? {
	guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
	      let end = html[start...].range(of: #"">"#) else { return nil }
	return String(html[start..<end.lowerBound])
		.replacingOccurrences(of: "&quot;", with: "\"")
		.replacingOccurrences(of: "&#39;", with: "'")
		.replacingOccurrences(of: "&lt;", with: "<")
		.replacingOccurrences(of: "&gt;", with: ">")
		.replacingOccurrences(of: "&amp;", with: "&")
}

/// the decoded meta as the json object the engine parses.
private func configObject(from html: String) throws -> [String: Any] {
	let text = try #require(decodedConfig(from: html), "the page carries no webui-config meta")
	return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

/// the emitted `capabilities` list; `[]` when the meta names none.
private func capabilities(from html: String) throws -> [String] {
	try (configObject(from: html)["capabilities"] as? [String]) ?? []
}

/// the emitted `islandURLs` table; `[:]` when the meta names none.
private func islandURLs(from html: String) throws -> [String: String] {
	try (configObject(from: html)["islandURLs"] as? [String: String]) ?? [:]
}

/// the meta's top-level keys — the page config schema as the engine sees it.
private func configKeys(from html: String) throws -> Set<String> {
	Set(try configObject(from: html).keys)
}

/// the rendered content-security-policy meta line.
private func policy(_ html: String) -> String {
	guard let range = html.range(
		of: #"<meta http-equiv="Content-Security-Policy" content="[^"]*""#,
		options: .regularExpression
	) else { return "" }
	return String(html[range])
}

/// the one per-render byte two pages cannot share: the minted nonce.
private func scrubbed(_ html: String) -> String {
	html
		.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
		.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
}

/// the client feature shard script tag the head carries, if any.
private func clientShardTag(in html: String) -> String? {
	guard let range = html.range(
		of: #"<script src="/__assets/client\.[0-9a-f]{8}\.js" data-webui-client></script>"#,
		options: .regularExpression
	) else { return nil }
	return String(html[range])
}

/// the shard tag a feature set resolves to, or nil when it selects no bytes.
private func expectedShardTag(_ features: ClientFeatures) -> String? {
	let tag = ClientAssets.scriptTag(for: features)
	return tag.isEmpty ? nil : tag
}

// MARK: - the suite

@Suite("capability fold parity")
struct CapabilityFoldParityTests {

	// MARK: - bundle member vs standalone fold

	@Test("a bundle-member fold equals the standalone fold: same capabilities, same routes, same wasm grant")
	func bundleMemberFoldMatchesStandaloneFold() throws {
		let bundleTable = bundleShapedTable()
		let standalone = standaloneTable(["validate", "counter", "width-probe"])
		let bundlePage = WebUIDocument(
			title: "parity",
			runtimeConfig: RuntimeConfig(capabilities: ["offline"], islandURLs: bundleTable),
			body: memberMounts
		).markup.html
		let standalonePage = WebUIDocument(
			title: "parity",
			runtimeConfig: RuntimeConfig(capabilities: ["offline"], islandURLs: standalone),
			body: memberMounts
		).markup.html

		// caller order first, then first-seen mount order, deduped — the same list
		// whichever artifact layout the published table describes.
		let expected = ["offline", "validate", "counter", "width-probe"]
		#expect(try capabilities(from: bundlePage) == expected)
		#expect(try capabilities(from: standalonePage) == expected)
		#expect(try Set(capabilities(from: bundlePage)) == Set(capabilities(from: standalonePage)))

		// the fold never rewrites a caller-published route: the bundle members keep
		// the bundle's hashed route, the standalone table keeps each artifact's own.
		#expect(try islandURLs(from: bundlePage) == bundleTable)
		#expect(try islandURLs(from: standalonePage) == standalone)
		for member in ["counter", "validate", "width-probe"] {
			#expect(try islandURLs(from: bundlePage)[member] == syntheticBundleRoute)
			#expect(try islandURLs(from: standalonePage)[member] == IslandHandle.assetURL(for: member))
		}

		// the wasm grant is a render fact, and it rides both pages identically.
		#expect(policy(bundlePage).contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-"))
		#expect(policy(standalonePage).contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-"))
		#expect(scrubbed(policy(bundlePage)) == scrubbed(policy(standalonePage)))
	}

	@Test("the shipped table's bundle members fold like the same names on standalone artifacts",
	      .enabled(if: strictTestGuard(FileManager.default.fileExists(atPath: shippedManifestURL.path))))
	func shippedTableMemberFoldMatchesStandaloneFold() throws {
		let shipped = try shippedIslandURLs()
		#expect(Set(shipped.keys) == Set(ShippedTable.bundleMembers + ShippedTable.standaloneIslands))
		// the shipped table maps every bundle member to the bundle's one hashed
		// route, and the standalone chart to its own route.
		let memberRoutes = ShippedTable.bundleMembers.map { shipped[$0] ?? "" }
		#expect(Set(memberRoutes).count == 1, "the shipped members must share one bundle route")
		let bundleRoute = try #require(memberRoutes.first)
		#expect(bundleRoute.hasPrefix("/__assets/webui-\(ShippedTable.bundleName)."))
		#expect(bundleRoute.hasSuffix(".wasm"))
		let chartRoute = try #require(shipped["chart"])
		#expect(chartRoute.hasPrefix("/__assets/webui-chart."))
		#expect(chartRoute.hasSuffix(".wasm"))
		#expect(chartRoute != bundleRoute)

		// mounting the three member islands against the shipped table folds the same
		// capability set as mounting them against a standalone alias table.
		let names = ["validate", "counter", "width-probe"]
		let standalone = standaloneTable(names)
		let bundlePage = WebUIDocument(
			title: "shipped",
			runtimeConfig: RuntimeConfig(islandURLs: shipped),
			body: memberMounts
		).markup.html
		let standalonePage = WebUIDocument(
			title: "shipped",
			runtimeConfig: RuntimeConfig(islandURLs: standalone),
			body: memberMounts
		).markup.html
		#expect(try capabilities(from: bundlePage) == names)
		#expect(try capabilities(from: standalonePage) == names)
		#expect(try islandURLs(from: bundlePage) == shipped)
		#expect(try islandURLs(from: standalonePage) == standalone)
		#expect(policy(bundlePage).contains("'wasm-unsafe-eval'"))
		#expect(scrubbed(policy(bundlePage)) == scrubbed(policy(standalonePage)))

		// the shipped table publishes `smoke-dom-action`, yet a page mounting only
		// validate folds validate alone.
		let validateOnly = WebUIDocument(
			title: "shipped",
			runtimeConfig: RuntimeConfig(islandURLs: shipped),
			body: validateOnlyMount
		).markup.html
		#expect(try capabilities(from: validateOnly) == ["validate"])
		#expect(!(try capabilities(from: validateOnly)).contains("smoke-dom-action"))
	}

	@Test("a standalone artifact island and a bundle member fold into the same config")
	func chartStandaloneAndBundleMemberFoldTogether() throws {
		let table = bundleShapedTable()
		let page = WebUIDocument(
			title: "mixed",
			runtimeConfig: RuntimeConfig(islandURLs: table),
			body: chartAndValidateMounts
		).markup.html
		#expect(try capabilities(from: page) == ["chart", "validate"])
		#expect(try islandURLs(from: page)["chart"] == table["chart"])
		#expect(try islandURLs(from: page)["validate"] == syntheticBundleRoute)
		#expect(policy(page).contains("'wasm-unsafe-eval'"))
	}

	// MARK: - the feature member is not folded

	@Test("the bundle's feature member is not folded into the page config unless the body mounts it")
	func bundleFeatureMemberIsNotFolded() throws {
		let table = bundleShapedTable()
		let feature = "smoke-dom-action"

		// the smoke page's own config shape: capabilities + the shipped table, with
		// only validate mounted. the feature member rides the table, never the grant.
		let config = RuntimeConfig(
			renderToken: "rt-smoke",
			capabilities: ["validate", "never-built", "offline"],
			islandURLs: table
		)
		let validateOnly = WebUIDocument(title: "smoke", body: validateOnlyMount)
			.clientMode(ClientBoot(config: config)).markup.html
		#expect(try capabilities(from: validateOnly) == ["validate", "never-built", "offline"])
		#expect(!(try capabilities(from: validateOnly)).contains(feature))
		#expect(!(try capabilities(from: validateOnly)).contains("counter"))
		#expect(!(try capabilities(from: validateOnly)).contains("width-probe"))
		// the published table rides verbatim: the fold adds no entry for the
		// unmounted member and removes none it published.
		#expect(try islandURLs(from: validateOnly) == table)
		#expect(try configKeys(from: validateOnly) == ["renderToken", "capabilities", "islandURLs"])

		// mounting counter and width-probe folds only those names, in mount order,
		// after the caller's list — the feature member still is not a capability.
		let mounted = WebUIDocument(title: "smoke", body: memberMounts)
			.clientMode(ClientBoot(config: RuntimeConfig(
				renderToken: "rt-smoke",
				capabilities: ["validate", "never-built", "offline"],
				islandURLs: table
			))).markup.html
		#expect(try capabilities(from: mounted) == ["validate", "never-built", "offline", "counter", "width-probe"])
		#expect(!(try capabilities(from: mounted)).contains(feature))
	}

	// MARK: - html document vs webui document

	@Test("both doors emit the same webui-config and csp for the same body and config")
	func sameConfigSameMetaAndCsp() throws {
		let table = bundleShapedTable()
		let config = RuntimeConfig(
			renderToken: "rt-parity",
			capabilities: ["offline", "never-built"],
			islandURLs: table
		)
		let body = { Text("plain") }
		let web = WebUIDocument(title: "parity", runtimeConfig: config, body: body).markup.html
		let html = HTMLDocument(title: "parity", body: body, runtimeConfig: config).markup.html
		#expect(decodedConfig(from: web) == decodedConfig(from: html))
		#expect(scrubbed(policy(web)) == scrubbed(policy(html)))
		#expect(policy(web).contains("'wasm-unsafe-eval'"))

		// the clientMode door agrees the same way.
		let boot = ClientBoot(config: config)
		let webBoot = WebUIDocument(title: "parity", body: body).clientMode(boot).markup.html
		let htmlBoot = HTMLDocument(title: "parity", body: body, clientMode: boot).markup.html
		#expect(decodedConfig(from: webBoot) == decodedConfig(from: htmlBoot))
		#expect(scrubbed(policy(webBoot)) == scrubbed(policy(htmlBoot)))
	}

	@Test("the wasm-unsafe-eval grant and the capability extras are identical on both doors")
	func wasmGrantAndExtrasParity() throws {
		// an island mount grants wasm on both doors: the walk and the manifest agree.
		let webIsland = WebUIDocument(title: "t", body: validateOnlyMount).markup.html
		let htmlIsland = HTMLDocument(title: "t", body: validateOnlyMount).markup.html
		#expect(policy(webIsland).contains("'wasm-unsafe-eval'"))
		#expect(policy(htmlIsland).contains("'wasm-unsafe-eval'"))

		// no mount and no capability: neither door carries it.
		let webPlain = WebUIDocument(title: "t", body: { Text("x") }).markup.html
		let htmlPlain = HTMLDocument(title: "t", body: { Text("x") }).markup.html
		#expect(!policy(webPlain).contains("wasm-unsafe-eval"))
		#expect(!policy(htmlPlain).contains("wasm-unsafe-eval"))
		#expect(scrubbed(policy(webPlain)) == scrubbed(policy(htmlPlain)))

		// a declared .wasm CSP capability grants it on both, with no island markup.
		let webWasm = WebUIDocument(title: "t", body: { Text("x") })
			.contentSecurityPolicyCapabilities([.wasm]).markup.html
		let htmlWasm = HTMLDocument(
			title: "t", body: { Text("x") },
			contentSecurityPolicyCapabilities: [.wasm]
		).markup.html
		#expect(policy(webWasm).contains("'wasm-unsafe-eval'"))
		#expect(policy(htmlWasm).contains("'wasm-unsafe-eval'"))
		#expect(scrubbed(policy(webWasm)) == scrubbed(policy(htmlWasm)))

		// the typed capability extras merge identically.
		let webExtras = WebUIDocument(title: "t", body: { Text("x") })
			.contentSecurityPolicyCapabilities([.workers, .localMedia]).markup.html
		let htmlExtras = HTMLDocument(
			title: "t", body: { Text("x") },
			contentSecurityPolicyCapabilities: [.workers, .localMedia]
		).markup.html
		let extras = scrubbed(policy(webExtras))
		#expect(extras == scrubbed(policy(htmlExtras)))
		#expect(extras.contains("worker-src 'self' blob:"))
		#expect(extras.contains("media-src 'self' blob: data:"))

		// includeRuntime: false ships no client csp on either door.
		let webQuiet = WebUIDocument(title: "t", includeRuntime: false, body: { Text("x") }).markup.html
		let htmlQuiet = HTMLDocument(title: "t", body: { Text("x") }, includeRuntime: false).markup.html
		#expect(!policy(webQuiet).contains("wasm-unsafe-eval"))
		#expect(!policy(htmlQuiet).contains("wasm-unsafe-eval"))
		#expect(scrubbed(policy(webQuiet)) == scrubbed(policy(htmlQuiet)))
	}

	@Test("the mounted-region config fold is WebUIDocument's: HTMLDocument emits the caller config verbatim")
	func mountedRegionFoldIsWebUIDocumentOnly() throws {
		let table = ["width-probe": syntheticBundleRoute]
		let config = RuntimeConfig(capabilities: ["offline"], islandURLs: table)
		let web = WebUIDocument(title: "t", runtimeConfig: config, body: memberMounts).markup.html
		let html = HTMLDocument(title: "t", body: memberMounts, runtimeConfig: config).markup.html

		// WebUIDocument folds every mounted name and joins each descriptor's entry
		// url when the caller's table does not already publish one.
		#expect(try capabilities(from: web) == ["offline", "validate", "counter", "width-probe"])
		#expect(try islandURLs(from: web) == [
			"width-probe": syntheticBundleRoute,
			"validate": IslandHandle.assetURL(for: "validate"),
			"counter": IslandHandle.assetURL(for: "counter"),
		])
		// HTMLDocument is the raw door: the caller config rides verbatim, no fold.
		#expect(try capabilities(from: html) == ["offline"])
		#expect(try islandURLs(from: html) == table)
		// both still carry the wasm grant: the mount is a render fact on both.
		#expect(policy(web).contains("'wasm-unsafe-eval'"))
		#expect(policy(html).contains("'wasm-unsafe-eval'"))
	}

	// MARK: - clientFeatures parity

	@Test("clientFeatures resolves the same shard and config on both doors without islands")
	func clientFeaturesParityWithoutIslands() throws {
		let sets: [ClientFeatures] = [[.upload], [.forms]]
		for features in sets {
			let web = WebUIDocument(title: "t", body: { Text("x") }).clientFeatures(features).markup.html
			let html = HTMLDocument(title: "t", body: { Text("x") }, clientFeatures: features).markup.html
			#expect(decodedConfig(from: web) == decodedConfig(from: html))
			#expect(clientShardTag(in: web) == clientShardTag(in: html))
			#expect(clientShardTag(in: web) == expectedShardTag(features.union(.core)))
		}
		// the upload shard ships bytes and is the tag the existing tests pin.
		let upload = WebUIDocument(title: "t", body: { Text("x") }).clientFeatures([.upload]).markup.html
		#expect(clientShardTag(in: upload) == expectedShardTag([.core, .upload]))
		#expect(clientShardTag(in: upload) != nil)

		// the legacy builder init takes the same modifier chain to the same bytes.
		let legacy = WebUIDocument(title: "t", body: { Text("x") }).clientFeatures([.upload]).markup.html
		#expect(scrubbed(legacy) == scrubbed(upload))
	}

	@Test("clientFeatures parity holds for a resizing island mount (the body scan recovers the islands bit)")
	func clientFeaturesParityWithResizingIsland() throws {
		let web = WebUIDocument(title: "t", body: resizableMount).clientFeatures([.upload]).markup.html
		let html = HTMLDocument(title: "t", body: resizableMount, clientFeatures: [.upload]).markup.html
		// the shard is what clientFeatures selects; the config meta differs here
		// because the mount fold is WebUIDocument's (see the fold-asymmetry test).
		#expect(clientShardTag(in: web) == expectedShardTag([.core, .islands, .upload]))
		#expect(clientShardTag(in: web) == clientShardTag(in: html))

		// with no declared features both doors still ship the islands shard.
		let webPlain = WebUIDocument(title: "t", body: resizableMount).markup.html
		let htmlPlain = HTMLDocument(title: "t", body: resizableMount).markup.html
		#expect(clientShardTag(in: webPlain) == expectedShardTag([.core, .islands]))
		#expect(clientShardTag(in: webPlain) == clientShardTag(in: htmlPlain))
	}

	@Test("a non-resizing island mount resolves the manifest-derived islands feature on both doors")
	func clientFeaturesParityOnNonResizingIslandMount() throws {
		// both doors read the walk facts: HTMLDocument walks the body itself;
		// WebUIDocument forwards its harvested manifest as `bodyManifest` — so
		// ClientAssets.resolved inserts .islands for a validate-only (non-
		// resizing) mount and both pages link the same shard. (C5-B-F1 fixed:
		// before the `bodyManifest` forward, WebUIDocument emitted no shard tag
		// at all for this page.)
		let html = HTMLDocument(title: "t", body: validateOnlyMount).markup.html
		#expect(clientShardTag(in: html) == expectedShardTag([.core, .islands]))
		let web = WebUIDocument(title: "t", body: validateOnlyMount).markup.html
		#expect(clientShardTag(in: web) == expectedShardTag([.core, .islands]))
		#expect(clientShardTag(in: web) == clientShardTag(in: html))

		// with a declared feature the doors resolve the same shard: upload + islands.
		let webUpload = WebUIDocument(title: "t", body: validateOnlyMount).clientFeatures([.upload]).markup.html
		let htmlUpload = HTMLDocument(title: "t", body: validateOnlyMount, clientFeatures: [.upload]).markup.html
		#expect(clientShardTag(in: webUpload) == expectedShardTag([.core, .islands, .upload]))
		#expect(clientShardTag(in: webUpload) == clientShardTag(in: htmlUpload))
		// the webui-config fold itself is unchanged: WebUIDocument still folds validate,
		// HTMLDocument leaves the config empty (the raw door).
		#expect(try capabilities(from: webUpload) == ["validate"])
		#expect(try capabilities(from: htmlUpload) == [])
	}

	// MARK: - the config schema

	@Test("the webui-config meta keys are the pinned schema — the fold adds none")
	func configSchemaKeysPinned() throws {
		let foldPage = WebUIDocument(
			title: "schema",
			runtimeConfig: RuntimeConfig(capabilities: ["offline"], islandURLs: bundleShapedTable()),
			body: memberMounts
		).markup.html
		#expect(try configKeys(from: foldPage) == ["capabilities", "islandURLs"])

		let smokeShape = WebUIDocument(title: "schema", body: validateOnlyMount)
			.clientMode(ClientBoot(config: RuntimeConfig(
				renderToken: "rt",
				capabilities: ["validate"],
				islandURLs: bundleShapedTable()
			))).markup.html
		#expect(try configKeys(from: smokeShape) == ["renderToken", "capabilities", "islandURLs"])

		// the full config exercises every key the vocabulary declares: the set is
		// pinned, so a new knob (or a fold that invents one) fails here.
		let full = RuntimeConfig(
			wsUrl: "ws://x/ws", wsReconnect: true, wsMaxReconnectDelayMs: 1, wsPingIntervalMs: 2,
			wsPongTimeoutMs: 3, maxQueueSize: 4, debounceInputMs: 5, debounceMaxWaitMs: 6,
			optimisticSettleMs: 7, logLevel: "info", renderToken: "rt", capabilities: ["a"],
			persistence: "localstorage", maxFrameBytes: 8, islandURLs: ["a": "/a.wasm"],
			platform: "macos", keymap: Keymap([]), devHUD: true, buildStamp: "abc123"
		)
		let object = try #require(
			try JSONSerialization.jsonObject(with: Data(full.encodedJSON().utf8)) as? [String: Any]
		)
		#expect(Set(object.keys) == pinnedConfigKeys)
		#expect(Set(try configObject(from: foldPage).keys).isSubset(of: pinnedConfigKeys))
		#expect(Set(try configObject(from: smokeShape).keys).isSubset(of: pinnedConfigKeys))
	}
}
