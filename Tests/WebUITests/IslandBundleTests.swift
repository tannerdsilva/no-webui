import Foundation
import Testing
import WebUIClientRuntime
import WebUIWire

// C4-A: the bundle protocol and runtime. one artifact registering several
// islands behind the five wire exports — the builder collects each member's
// name, resize flag, interactivity and grant; the registry resolves a render
// envelope by member name and a dispatch frame by the region its render
// recorded; `webui_bundle_info` reports the members. these are host tests: the
// builder and the registry are compiled on the host, and the wasm exports are
// a thin door over the same routing functions.

// MARK: - conformers

/// a static string island with a grant and a resize flag.
private struct BundleProbeIsland: Island {
	static let name = "bundle-probe"
	static var resizes: Bool { true }
	static var capabilities: ClientCapabilities { .graphics }

	static func body(_ input: String, width: Int?) -> ViewNode {
		let measured = width.map(String.init) ?? "nil"
		return Raw(UnsafeMarkup.trusted(
			"<b data-input=\"\(input)\" data-width=\"\(measured)\">\(input)</b>"
		)).viewNode
	}
}

/// a static island that declares the same name as ``BundleProbeIsland``: its
/// markup differs so a registry test can see which declaration won.
private struct BundleShadowIsland: Island {
	static let name = "bundle-probe"

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<s>\(input)</s>")).viewNode
	}
}

/// a static island with no grant and no resize.
private struct BundlePlainIsland: Island {
	static let name = "bundle-plain"

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<i>\(input)</i>")).viewNode
	}
}

/// a static island whose name needs json escaping.
private struct BundleQuotedNameIsland: Island {
	static let name = "quote\"island"

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<q>\(input)</q>")).viewNode
	}
}

/// one `inc` verb: a counter the dispatch tests step.
private struct BundleCounterAction: DecodableAction {
	static let family = "bundle-counter"

	init?(parts: [ActionPart]) {
		guard let verb = parts.first?.decoded, verb == "inc" else { return nil }
	}
}

/// an interactive string island with a reducer, a resize flag and a grant.
private struct BundleCounterIsland: InteractiveIsland {
	static let name = "bundle-counter"
	static var resizes: Bool { true }
	static var capabilities: ClientCapabilities { .input }

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func reduce(_ state: inout State, action: BundleCounterAction) {
		state.count += 1
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<u data-count=\"\(state.count)\">\(state.count)</u>")).viewNode
	}
}

// MARK: - bundles

/// two members, one static and one interactive, with distinct grants.
private struct ProbeBundle: IslandBundle {
	static var islands: IslandList {
		BundleProbeIsland.self
		BundleCounterIsland.self
	}
}

/// an explicit capability override still compiles and replaces the derived union.
private struct OverrideBundle: IslandBundle {
	static var islands: IslandList {
		BundleProbeIsland.self
	}

	static var capabilities: ClientCapabilities { [.graphics, .storage] }
}

/// an optional block with its condition true.
private struct PresentOptionalBundle: IslandBundle {
	static let includeProbe = true

	static var islands: IslandList {
		if includeProbe {
			BundleProbeIsland.self
		}
		BundlePlainIsland.self
	}
}

/// an optional block with its condition false: the member disappears.
private struct AbsentOptionalBundle: IslandBundle {
	static let includeProbe = false

	static var islands: IslandList {
		if includeProbe {
			BundleProbeIsland.self
		}
		BundlePlainIsland.self
	}
}

/// an either block taking its first branch.
private struct FirstBranchBundle: IslandBundle {
	static let takeProbe = true

	static var islands: IslandList {
		if takeProbe {
			BundleProbeIsland.self
		} else {
			BundleCounterIsland.self
		}
	}
}

/// an either block taking its second branch.
private struct SecondBranchBundle: IslandBundle {
	static let takeProbe = false

	static var islands: IslandList {
		if takeProbe {
			BundleProbeIsland.self
		} else {
			BundleCounterIsland.self
		}
	}
}

/// an availability-guarded member.
private struct AvailableBundle: IslandBundle {
	static var islands: IslandList {
		if #available(macOS 13.0, *) {
			BundlePlainIsland.self
		}
	}
}

/// two members that declare the same name.
private struct DuplicateBundle: IslandBundle {
	static var islands: IslandList {
		BundleProbeIsland.self
		BundleShadowIsland.self
	}
}

/// one member whose name quotes a json delimiter.
private struct EscapingBundle: IslandBundle {
	static var islands: IslandList {
		BundleQuotedNameIsland.self
	}
}

// MARK: - the suite

@Suite("island bundle", .serialized)
struct IslandBundleTests {
	private static let probeHTML = "<b data-input=\"hi\" data-width=\"300\">hi</b>"

	// MARK: the builder

	@Test("the builder collects a static and an interactive member")
	func builderCollectsMembers() {
		BundleRegistryTestLock.withLock {
			let list = ProbeBundle.islands
			#expect(list.members.map(\.name) == ["bundle-probe", "bundle-counter"])
			#expect(list.members.map(\.isInteractive) == [false, true])
			#expect(list.members.map(\.resizes) == [true, true])
			#expect(list.members.map(\.grant) == [.graphics, .input])
			#expect(IslandList.empty.members.isEmpty)
		}
	}

	@Test("capabilities is the union of every member's grant")
	func capabilitiesUnionTheGrants() {
		BundleRegistryTestLock.withLock {
			#expect(ProbeBundle.capabilities == [.graphics, .input])
			// an explicit override replaces the derived union
			#expect(OverrideBundle.capabilities == [.graphics, .storage])
			#expect(AvailableBundle.capabilities.isEmpty)
		}
	}

	@Test("buildOptional, buildEither and buildLimitedAvailability select their members")
	func builderBranchesSelectMembers() {
		BundleRegistryTestLock.withLock {
			#expect(PresentOptionalBundle.islands.members.map(\.name) == ["bundle-probe", "bundle-plain"])
			#expect(AbsentOptionalBundle.islands.members.map(\.name) == ["bundle-plain"])
			#expect(FirstBranchBundle.islands.members.map(\.name) == ["bundle-probe"])
			#expect(SecondBranchBundle.islands.members.map(\.name) == ["bundle-counter"])
			#expect(AvailableBundle.islands.members.map(\.name) == ["bundle-plain"])
		}
	}

	@Test("a member renders its island through the string door")
	func memberRenderMatchesTheIsland() throws {
		try BundleRegistryTestLock.withLock {
			let list = ProbeBundle.islands
			let probe = list.members[0]
			#expect(probe.render("{\"input\":\"hi\",\"width\":300}") == Self.probeHTML)
			#expect(probe.render("not json") == "<b data-input=\"\" data-width=\"nil\"></b>",
				"a malformed mount degrades to the empty input, as the single-island door does")
			#expect(probe.dispatch == nil, "a static member answers no dispatch")

			let counter = list.members[1]
			#expect(counter.render("{\"input\":\"4\",\"region\":\"r1\"}") == "<u data-count=\"4\">4</u>")
			let step = try #require(counter.dispatch?("r1", "bundle-counter~inc", nil))
			#expect(step == "<u data-count=\"5\">5</u>")
			#expect(counter.dispatch?("r1", "nope~inc", nil) == nil)
			#expect(counter.dispatch?("r9", "bundle-counter~inc", nil) == nil)
		}
	}

	// MARK: the registry

	@Test("install registers every member by name; an unknown name is nil")
	func registryInstallsMembers() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			#expect(BundleRegistry.member(named: "bundle-probe")?.name == "bundle-probe")
			#expect(BundleRegistry.member(named: "bundle-probe")?.isInteractive == false)
			#expect(BundleRegistry.member(named: "bundle-probe")?.resizes == true)
			#expect(BundleRegistry.member(named: "bundle-probe")?.grant == .graphics)
			#expect(BundleRegistry.member(named: "bundle-counter")?.isInteractive == true)
			#expect(BundleRegistry.member(named: "nope") == nil)
			#expect(BundleRegistry.member(named: "") == nil)
			#expect(BundleRegistry.member(forRegion: "r1") == nil)
		}
	}

	@Test("a duplicate member name keeps the first declaration")
	func registryKeepsTheFirstDuplicate() {
		BundleRegistryTestLock.withLock {
			#expect(DuplicateBundle.islands.members.count == 2, "the builder collects both declarations")
			BundleRegistry.install(DuplicateBundle.islands)
			let member = BundleRegistry.member(named: "bundle-probe")
			#expect(member?.render("{\"input\":\"x\"}") == "<b data-input=\"x\" data-width=\"nil\">x</b>",
				"the first declaration keeps the name")
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"bundle-probe\",\"resizes\":true,\"grants\":[\"graphics\"],\"channels\":[]}]}")
		}
	}

	@Test("register binds a region to a member; an unknown region or name is nil")
	func registryRegionTable() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			#expect(BundleRegistry.member(forRegion: "r1") == nil)
			BundleRegistry.register(region: "r1", member: "bundle-counter")
			#expect(BundleRegistry.member(forRegion: "r1")?.name == "bundle-counter")
			#expect(BundleRegistry.member(forRegion: "r2") == nil)

			// an unknown member name and an empty region are refused
			BundleRegistry.register(region: "r3", member: "nope")
			#expect(BundleRegistry.member(forRegion: "r3") == nil)
			BundleRegistry.register(region: "", member: "bundle-counter")
			#expect(BundleRegistry.member(forRegion: "") == nil)
		}
	}

	@Test("the channel table is a round-trip seam for feature routing")
	func registryChannelSeam() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			#expect(BundleRegistry.member(forChannel: "dom") == nil)
			BundleRegistry.register(channel: "dom", member: "bundle-probe")
			#expect(BundleRegistry.member(forChannel: "dom")?.name == "bundle-probe")
			BundleRegistry.register(channel: "dom2", member: "nope")
			#expect(BundleRegistry.member(forChannel: "dom2") == nil)
			BundleRegistry.register(channel: "", member: "bundle-probe")
			#expect(BundleRegistry.member(forChannel: "") == nil)
		}
	}

	@Test("the info payload is the pinned schema, sorted by name")
	func infoJSONShape() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"bundle-counter\",\"resizes\":true,\"grants\":[\"input\"],\"channels\":[]},{\"name\":\"bundle-probe\",\"resizes\":true,\"grants\":[\"graphics\"],\"channels\":[]}]}")

			// no grants serializes as an empty array, and declaration order does
			// not move the list
			BundleRegistry.install(PresentOptionalBundle.islands)
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"bundle-plain\",\"resizes\":false,\"grants\":[],\"channels\":[]},{\"name\":\"bundle-probe\",\"resizes\":true,\"grants\":[\"graphics\"],\"channels\":[]}]}")

			// the empty table is an empty island list
			BundleRegistry.install(IslandList.empty)
			#expect(BundleRegistry.infoJSON == "{\"schema\":1,\"islands\":[]}")
			#expect(BundleRegistry.member(named: "bundle-probe") == nil)
		}
	}

	@Test("the info payload escapes a name that needs json escaping")
	func infoJSONEscapes() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(EscapingBundle.islands)
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"quote\\\"island\",\"resizes\":false,\"grants\":[],\"channels\":[]}]}")
		}
	}

	// MARK: the routing doors

	@Test("the envelope scanner reads the routing name")
	func envelopeScannerReadsName() {
		BundleRegistryTestLock.withLock {
			#expect(IslandEnvelopeScanner.envelopeName("{\"name\":\"counter\",\"args\":{},\"region\":\"r1\"}") == "counter")
			#expect(IslandEnvelopeScanner.envelopeName("{\"name\":\"a b\",\"args\":{}}") == "a b")
			#expect(IslandEnvelopeScanner.envelopeName("{\"args\":{}}") == "")
			#expect(IslandEnvelopeScanner.envelopeName("{\"name\":5}") == "")
			#expect(IslandEnvelopeScanner.envelopeName("nope") == "")
		}
	}

	@Test("a render envelope routes by name to the member's renderer")
	func routeRendersByMemberName() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			let envelope = "{\"name\":\"bundle-probe\",\"args\":{\"input\":\"hi\",\"width\":300},\"region\":\"r1\"}"
			#expect(BundleRegistry.render(envelope: envelope) == Self.probeHTML)

			// an unknown name and a malformed envelope resolve to nil (the export answers 0)
			#expect(BundleRegistry.render(envelope: "{\"name\":\"nope\",\"args\":{\"input\":\"hi\"},\"region\":\"r2\"}") == nil)
			#expect(BundleRegistry.render(envelope: "{\"args\":{\"input\":\"hi\"}}") == nil)
			#expect(BundleRegistry.render(envelope: "not json") == nil)
			#expect(BundleRegistry.render(envelope: "{\"name\":42,\"args\":{}}") == nil)

			// a static member records no region: it answers no dispatch
			#expect(BundleRegistry.member(forRegion: "r1") == nil)
			#expect(BundleRegistry.dispatch(region: "r1", action: "bundle-counter~inc", value: nil) == nil)
		}
	}

	@Test("an interactive envelope records its region and dispatch routes back to it")
	func routeInteractiveByRegion() throws {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ProbeBundle.islands)
			let first = "{\"name\":\"bundle-counter\",\"args\":{\"input\":\"4\"},\"region\":\"r1\"}"
			#expect(BundleRegistry.render(envelope: first) == "<u data-count=\"4\">4</u>")
			#expect(BundleRegistry.member(forRegion: "r1")?.name == "bundle-counter")

			// a second region of the same member keeps its own state
			let second = "{\"name\":\"bundle-counter\",\"args\":{\"input\":\"10\"},\"region\":\"r2\"}"
			#expect(BundleRegistry.render(envelope: second) == "<u data-count=\"10\">10</u>")
			#expect(BundleRegistry.member(forRegion: "r2")?.name == "bundle-counter")

			#expect(BundleRegistry.dispatch(region: "r1", action: "bundle-counter~inc", value: nil)
				== "<u data-count=\"5\">5</u>")
			#expect(BundleRegistry.dispatch(region: "r2", action: "bundle-counter~inc", value: nil)
				== "<u data-count=\"11\">11</u>")

			// a resize re-renders at the measured width without losing the state
			let resized = "{\"name\":\"bundle-counter\",\"args\":{\"input\":\"4\",\"width\":640},\"region\":\"r1\"}"
			#expect(BundleRegistry.render(envelope: resized) == "<u data-count=\"5\">5</u>")

			// an unknown region, an unmodelled action and a static member's region
			// all answer nil
			#expect(BundleRegistry.dispatch(region: "r9", action: "bundle-counter~inc", value: nil) == nil)
			#expect(BundleRegistry.dispatch(region: "r1", action: "nope~inc", value: nil) == nil)
			BundleRegistry.register(region: "r5", member: "bundle-probe")
			#expect(BundleRegistry.dispatch(region: "r5", action: "bundle-counter~inc", value: nil) == nil)

			// a re-render of a region routes dispatch to the latest member that
			// claimed it (region ids are engine-minted and page-unique)
			#expect(BundleRegistry.render(envelope: first) == "<u data-count=\"5\">5</u>")
			#expect(BundleRegistry.dispatch(region: "r1", action: "bundle-counter~inc", value: nil)
				== "<u data-count=\"6\">6</u>")
		}
	}

	// MARK: the entry point

	@Test("run(Island) and run(Bundle) resolve unambiguously and are host no-ops")
	func entryPointOverloadsResolve() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(IslandList.empty)
			// both call shapes type-check against their disjoint protocols
			IslandEntry.run(BundleProbeIsland.self)
			IslandEntry.run(BundleCounterIsland.self)
			IslandEntry.run(ProbeBundle.self)
			// the @main default forwards to the bundle entry point
			ProbeBundle.main()
			// the host build installs nothing
			#expect(BundleRegistry.member(named: "bundle-probe") == nil)
			#expect(BundleRegistry.infoJSON == "{\"schema\":1,\"islands\":[]}")
		}
	}

	// MARK: the export guard

	@Test("webui_bundle_info is exported only under the WEBUI_BUNDLE guard")
	func bundleInfoExportIsGuarded() throws {
		try BundleRegistryTestLock.withLock {
			let source = try String(
				contentsOf: Self.packageRoot.appendingPathComponent("Sources/WebUIClientRuntime/IslandEntry.swift"),
				encoding: .utf8
			)
			let marker = "@_expose(wasm, \"webui_bundle_info\")"
			#expect(source.components(separatedBy: marker).count == 2,
				"the bundle info export must be declared exactly once")
			let exportRange = try #require(source.range(of: marker))
			let prefix = source[..<exportRange.lowerBound]
			let guardRange = try #require(prefix.range(of: "#if WEBUI_BUNDLE", options: .backwards),
				"the bundle info export must sit under a WEBUI_BUNDLE guard")
			let between = prefix[guardRange.upperBound...]
			#expect(!between.contains("#endif"),
				"webui_bundle_info must be inside the WEBUI_BUNDLE block, not after one")
		}
	}

	// MARK: - source access

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
	}
}
