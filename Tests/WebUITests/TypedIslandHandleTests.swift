import Synchronization
import Testing
import WebUI
import WebUIClientRuntime
import WebUIWire

// U10: an island's identity as a value, and the three doors that read it.
//
// the handle the capability island already was (`name` + the engine's url +
// the grant + the resize flag) becomes the *value* a page carries, a document
// records and an artifact seeds its rendered identities from. these tests drive
// the four seams: the default a conformer inherits, the descriptor a document
// harvests, the config a host derives from a handle table, and the `ComponentID`
// the client runtime hands a reducer — the one raw `ComponentID(seed: "island")`
// literal this slice retires.

// MARK: - conformers
//
// local to this file on purpose: the seams are about the shape of the
// contract, not about any shipped island.

/// a static island whose grant is wider than its body implies and whose
/// container is measured — the two fields a default handle must carry, not
/// just the name.
private struct HandleProbe: Island {
	static let name = "handle-probe"
	static let capabilities: ClientCapabilities = [.graphics, .input]
	static var resizes: Bool { true }

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-probe=\"\(input)\">\(input)</b>")).viewNode
	}
}

/// an island that pins its own handle: the artifact is served from a path the
/// engine would not guess, so the declared handle — not `name` — is the
/// identity a page carries.
private struct PinnedProbe: Island {
	static let name = "pinned-probe"
	static let handle = IslandHandle(
		name: "pinned-probe",
		assetURL: "/static/pinned-probe.wasm",
		capabilities: [.storage],
		resizes: false
	)

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<i>\(input)</i>")).viewNode
	}
}

/// an interactive island whose action records the event it decoded, so a test
/// reads the seeded `ComponentID` off the door that produces it.
private struct RecordingIsland: InteractiveIsland {
	static let name = "recording-probe"
	static let capabilities: ClientCapabilities = [.domOps]
	static var resizes: Bool { true }

	struct State: Sendable, Equatable {
		var count: Int
	}

	/// every component id the action door has decoded, in order.
	static let seen = Mutex<[ComponentID]>([])

	/// one verb, no payload: `recording~tick`.
	struct Tick: DecodableAction {
		static let family = "recording"

		var parts: [ActionPart] { [ActionPart("tick")] }

		init() {}

		init?(parts: [ActionPart]) {
			guard parts.first?.decoded == "tick" else { return nil }
			self.init()
		}

		/// the `init?(key:event:)` door: records the component the frame named,
		/// then defers to the slots-only decoder.
		init?(key: ActionKey, event: EventData) {
			guard key.family == Self.family else { return nil }
			RecordingIsland.seen.withLock { $0.append(event.component) }
			self.init(parts: key.parts)
		}
	}

	typealias Action = Tick

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func reduce(_ state: inout State, action: Tick) {
		state.count += 1
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state.count)\">\(state.count)</b>")).viewNode
	}
}

// MARK: - the suite

/// the island identity a page, a document, a host config and a wasm artifact
/// each read.
@Suite("TypedIslandHandleTests", .serialized)
struct TypedIslandHandleTests {

	// MARK: - the inherited default

	@Suite("the inherited handle")
	struct InheritedHandle {

		@Test("a static island that declares name, grant and resize already has a handle")
		func staticDefault() {
			let handle = HandleProbe.handle
			#expect(handle.name == HandleProbe.name)
			#expect(handle.name == "handle-probe")
			#expect(handle.assetURL == "/__assets/webui-handle-probe.wasm")
			#expect(handle.assetURL == IslandHandle.assetURL(for: HandleProbe.name))
			#expect(handle.capabilities == [.graphics, .input])
			#expect(handle.resizes)
			#expect(handle.isGrantable)
		}

		@Test("an interactive island inherits the same default, off its own grant")
		func interactiveDefault() {
			let handle = RecordingIsland.handle
			#expect(handle.name == "recording-probe")
			#expect(handle.assetURL == "/__assets/webui-recording-probe.wasm")
			#expect(handle.capabilities == [.domOps])
			#expect(handle.resizes)
		}

		@Test("an island with no grant and no resize derives the empty handle those mean")
		func bareDefault() {
			let handle = BareProbe.handle
			#expect(handle.name == "bare-probe")
			#expect(handle.capabilities.isEmpty)
			#expect(!handle.resizes)
			#expect(handle == IslandHandle(name: "bare-probe"))
		}

		@Test("a declared handle wins over the default derived from name")
		func declaredHandleWins() {
			#expect(PinnedProbe.handle.assetURL == "/static/pinned-probe.wasm")
			#expect(PinnedProbe.handle.assetURL != IslandHandle.assetURL(for: PinnedProbe.name))
			#expect(PinnedProbe.handle.capabilities == [.storage])
			#expect(!PinnedProbe.handle.resizes)
			// the region the page emits still names the grant, not the url.
			#expect(PinnedProbe.handle.name == PinnedProbe.name)
		}
	}

	// MARK: - the descriptor

	@Suite("the descriptor")
	struct Descriptor {

		@Test("a descriptor from a handle carries every field the handle declares")
		func fieldsFromHandle() {
			let descriptor = IslandDescriptor(handle: PinnedProbe.handle)
			#expect(descriptor.name == "pinned-probe")
			#expect(descriptor.entryURL == "/static/pinned-probe.wasm")
			#expect(descriptor.capabilities == [.storage])
			#expect(!descriptor.resizes)
			#expect(descriptor == IslandDescriptor(
				name: "pinned-probe",
				entryURL: "/static/pinned-probe.wasm",
				capabilities: [.storage],
				resizes: false
			))
		}

		@Test("a default handle's descriptor pins the engine's lazy-fetch url")
		func defaultURL() {
			let descriptor = IslandDescriptor(handle: HandleProbe.handle)
			#expect(descriptor.entryURL == "/__assets/webui-handle-probe.wasm")
			#expect(descriptor.entryURL == IslandDescriptor.assetURL(for: "handle-probe"))
			#expect(descriptor.resizes)
			#expect(descriptor.capabilities == [.graphics, .input])
		}
	}

	// MARK: - the seeded region identity

	@Suite("the seeded region identity")
	struct RegionIdentity {

		@Test("the same island and region mint the same id every time")
		func deterministic() {
			let first = HandleProbe.handle.componentID(region: "r1")
			let second = HandleProbe.handle.componentID(region: "r1")
			#expect(first == second)
			#expect(first.value == second.value)
		}

		@Test("two regions of one island are two identities")
		func regionsDiffer() {
			let first = HandleProbe.handle.componentID(region: "r1")
			let second = HandleProbe.handle.componentID(region: "r2")
			#expect(first != second)
			#expect(first.value != second.value)
		}

		@Test("two islands in one region are two identities")
		func islandsDiffer() {
			#expect(HandleProbe.handle.componentID(region: "r1")
				!= RecordingIsland.handle.componentID(region: "r1"))
		}

		@Test("the empty region is the single-region artifact's root identity")
		func emptyRegion() {
			#expect(HandleProbe.handle.componentID(region: "")
				== ComponentID(HandleProbe.handle.componentToken(region: "")))
			#expect(HandleProbe.handle.componentID(region: "") != HandleProbe.handle.componentID(region: "r1"))
			// a region key can never concatenate into another key's seed: the
			// fold closes each string with `0xff`.
			#expect(HandleProbe.handle.componentID(region: "a") != HandleProbe.handle.componentID(region: "ab"))
			#expect(HandleProbe.handle.componentID(region: "") != HandleProbe.handle.componentID(region: "0"))
		}

		@Test("the id spells as the token's i- plus eight base36 digits")
		func spelling() {
			let token = HandleProbe.handle.componentToken(region: "r7")
			let id = HandleProbe.handle.componentID(region: "r7")
			#expect(id.value == token.domID)
			#expect(id.value.hasPrefix("i-"))
			#expect(id.value.count == 10)
			let digits = id.value.dropFirst(2)
			#expect(digits.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "z") })
			// the token storage and the rendered spelling are one identity, so a
			// frame decoded under either compares equal.
			#expect(id == ComponentID(token))
			#expect(id == ComponentID(domID: id.value))
		}

		@Test("the retired constant is not the identity any island mints")
		func retiredConstant() {
			#expect(HandleProbe.handle.componentID(region: "r1") != ComponentID(seed: "island"))
			#expect(HandleProbe.handle.componentID(region: "") != ComponentID(seed: "island"))
			#expect(RecordingIsland.handle.componentID(region: "r1") != ComponentID(seed: "island"))
		}

		@Test("the fold is domain-separated from a minted dom target")
		func domainSeparated() {
			// `DOMTarget` mints the bare seed; the island folds an `island` salt
			// first, so the same name is two different ids.
			#expect(HandleProbe.handle.componentToken(region: "r1")
				!= MintedDOMTarget("handle-probe").token)
			#expect(HandleProbe.handle.componentToken(region: "handle-probe")
				!= MintedDOMTarget("handle-probe").token)
		}
	}

	// MARK: - the client runtime's seed

	@Suite("the client runtime's seed")
	struct ClientRuntimeSeed {

		@Test("a dispatched action names the region's seeded identity, not a constant")
		func dispatchNamesTheSeededIdentity() throws {
			let table = InteractiveRegionTable<RecordingIsland>()
			#expect(table.render(region: "r7", input: "3", width: nil).contains("data-count=\"3\""))
			let next = try #require(table.dispatch(region: "r7", wireAction: "recording~tick", value: nil))
			#expect(next.contains("data-count=\"4\""))
			let seen = try #require(RecordingIsland.seen.withLock { $0.last })
			#expect(seen == RecordingIsland.handle.componentID(region: "r7"))
			#expect(seen != ComponentID(seed: "island"))
			#expect(seen.value.hasPrefix("i-"))
		}

		@Test("a second region's action names that region's identity")
		func dispatchPerRegion() throws {
			let table = InteractiveRegionTable<RecordingIsland>()
			_ = table.render(region: "r1", input: "0", width: nil)
			_ = table.render(region: "r2", input: "0", width: nil)
			_ = table.dispatch(region: "r1", wireAction: "recording~tick", value: nil)
			_ = table.dispatch(region: "r2", wireAction: "recording~tick", value: nil)
			let seen = RecordingIsland.seen.withLock { $0 }
			#expect(seen.count >= 2)
			#expect(seen[seen.count - 2] == RecordingIsland.handle.componentID(region: "r1"))
			#expect(seen[seen.count - 1] == RecordingIsland.handle.componentID(region: "r2"))
			#expect(seen[seen.count - 2] != seen[seen.count - 1])
		}

		@Test("a re-render of one region keeps its identity")
		func remountKeepsIdentity() throws {
			let table = InteractiveRegionTable<RecordingIsland>()
			_ = table.render(region: "r9", input: "0", width: nil)
			_ = table.dispatch(region: "r9", wireAction: "recording~tick", value: nil)
			_ = table.render(region: "r9", input: "5", width: 320)
			_ = table.dispatch(region: "r9", wireAction: "recording~tick", value: nil)
			let seen = RecordingIsland.seen.withLock { $0 }
			#expect(seen.count >= 2)
			#expect(seen[seen.count - 2] == seen[seen.count - 1])
			#expect(seen[seen.count - 1] == RecordingIsland.handle.componentID(region: "r9"))
		}
	}

	// MARK: - the host config's islands door

	@Suite("the runtime config's islands door")
	struct IslandsDoor {

		@Test("a handle table derives the capability grant and the url table")
		func derivesBothTables() {
			let base = RuntimeConfig(renderToken: "t0", buildStamp: "abc123")
			let folded = RuntimeConfig(islands: [HandleProbe.handle, PinnedProbe.handle], base: base)
			#expect(folded.capabilities == ["handle-probe", "pinned-probe"])
			#expect(folded.islandURLs == [
				"handle-probe": "/__assets/webui-handle-probe.wasm",
				"pinned-probe": "/static/pinned-probe.wasm",
			])
			// every other knob is the base's: the door folds, it does not replace.
			#expect(folded.renderToken == "t0")
			#expect(folded.buildStamp == "abc123")
		}

		@Test("omitting the door leaves the config's bytes exactly as they were")
		func omittedIsByteIdentical() {
			let base = RuntimeConfig(renderToken: "t0", maxFrameBytes: 4096, buildStamp: "abc123")
			#expect(RuntimeConfig(islands: [], base: base).encodedJSON() == base.encodedJSON())
			#expect(base.addingIslands([]).encodedJSON() == base.encodedJSON())
			#expect(!base.encodedJSON().contains("islandURLs"))
			#expect(!base.encodedJSON().contains("capabilities"))
		}

		@Test("a caller's published url wins over the handle's stable alias")
		func publishedURLWins() {
			let hashed = "/__assets/webui-handle-probe.0123abcd.wasm"
			let base = RuntimeConfig(islandURLs: ["handle-probe": hashed])
			let folded = base.addingIslands([HandleProbe.handle])
			#expect(folded.islandURLs == ["handle-probe": hashed])
			#expect(folded.islandURLs?["handle-probe"] != HandleProbe.handle.assetURL)
		}

		@Test("capabilities keep the caller's order, then first-seen order, deduped")
		func capabilityOrder() {
			let base = RuntimeConfig(capabilities: ["app", "handle-probe"])
			let folded = base.addingIslands([HandleProbe.handle, HandleProbe.handle, PinnedProbe.handle])
			#expect(folded.capabilities == ["app", "handle-probe", "pinned-probe"])
			#expect(folded.islandURLs?.count == 2)
		}

		@Test("an un-grantable handle grants nothing")
		func emptyNameSkipped() {
			let base = RuntimeConfig(renderToken: "t0")
			#expect(RuntimeConfig(islands: [IslandHandle(name: "")], base: base).encodedJSON() == base.encodedJSON())
			#expect(base.addingIslands([IslandHandle(name: "")]).capabilities == nil)
		}

		@Test("the emitted meta spells the derived tables deterministically")
		func emittedJSON() {
			let folded = RuntimeConfig(islands: [HandleProbe.handle, PinnedProbe.handle])
			let json = folded.encodedJSON()
			#expect(json.contains("\"capabilities\":[\"handle-probe\",\"pinned-probe\"]"))
			// keys sorted, so the page's bytes are a test surface.
			#expect(json.contains(
				"\"islandURLs\":{\"handle-probe\":\"/__assets/webui-handle-probe.wasm\","
					+ "\"pinned-probe\":\"/static/pinned-probe.wasm\"}"
			))
		}
	}

	// MARK: - the handle-backed mount

	@Suite("the handle-backed mount")
	struct HandleMount {

		@Test("IslandMount emits the same region bytes IslandView does")
		func byteIdenticalToTheTypedDoor() {
			let typed = IslandView(HandleProbe.self, input: "7").markup.html
			let mounted = IslandMount(
				HandleProbe.handle,
				argsJSON: islandArgsJSON("7"),
				fallback: HandleProbe.body("7", width: nil)
			).markup.html
			#expect(mounted == typed)
			#expect(mounted.contains("data-webui-island=\"handle-probe\""))
			#expect(mounted.contains("data-webui-island-resize=\"true\""))
			#expect(mounted.contains("data-probe=\"7\""))
		}

		@Test("the resize flag is the handle's, and an unmeasured island omits it")
		func resizeFlagFromHandle() {
			let measured = IslandMount(
				HandleProbe.handle,
				argsJSON: islandArgsJSON("7"),
				fallback: HandleProbe.body("7", width: nil)
			).markup.html
			let staticMount = IslandMount(
				PinnedProbe.handle,
				argsJSON: islandArgsJSON("7"),
				fallback: PinnedProbe.body("7", width: nil)
			).markup.html
			#expect(measured.contains("data-webui-island-resize=\"true\""))
			#expect(!staticMount.contains("data-webui-island-resize"))
			#expect(staticMount.contains("data-webui-island=\"pinned-probe\""))
		}

		@Test("the mount records the descriptor a document harvests")
		func recordsTheDescriptor() {
			let mounted = IslandMount(
				PinnedProbe.handle,
				argsJSON: islandArgsJSON("7"),
				fallback: PinnedProbe.body("7", width: nil)
			)
			// the same fused walk a page render takes, so this is the door the
			// document's capability fold reads. a nil manifest is the wasm
			// path — the walk records nothing — so the door starts it.
			var manifest: DocumentManifest? = DocumentManifest()
			var buffer = HTMLBuffer()
			mounted.viewNode.render(into: &buffer, harvesting: &manifest)
			let islands = manifest?.islands ?? []
			#expect(islands.count == 1)
			#expect(islands.first == IslandDescriptor(handle: PinnedProbe.handle))
			#expect(islands.first?.entryURL == "/static/pinned-probe.wasm")
		}
	}
}

/// the emptiest conformer: no grant, no resize, one text body.
private struct BareProbe: Island {
	static let name = "bare-probe"

	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<p>\(input)</p>")).viewNode
	}
}
