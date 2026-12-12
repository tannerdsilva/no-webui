import Testing
import WebUIWire

// MARK: - the island seam vocabulary
//
// one outer suite so the wave gate's `IslandHandleTests` filter covers every
// descriptor this file lands: the island grant identity, the gfx surface and
// verb vocabulary, the room id and its scope, and the two minted identifier
// families. the nested suites name the type each one exercises.

/// the compile-time seam descriptors a capability island, a gfx surface, a
/// collaboration room, a persisted key, and a drag board are named through.
@Suite("IslandHandle")
struct IslandHandleTests {

	// MARK: - IslandHandle

	/// the island grant identity a page, a document manifest and a wasm entry
	/// point carry. the asset url is the engine's own lazy-fetch path, so the
	/// default is pinned to the exact spelling the client builds.
	@Suite("IslandHandle identity")
	struct Handle {

		@Test("the default asset url is the engine's lazy-fetch path")
		func defaultAssetURL() {
			let handle = IslandHandle(name: "counter")
			#expect(handle.name == "counter")
			#expect(handle.assetURL == "/__assets/webui-counter.wasm")
			#expect(handle.assetURL == IslandHandle.assetURL(for: "counter"))
			#expect(handle.assetURL == IslandDescriptor.assetURL(for: "counter"))
		}

		@Test("an explicit asset url wins over the default")
		func explicitAssetURL() {
			let handle = IslandHandle(name: "counter", assetURL: "/static/counter.wasm")
			#expect(handle.assetURL == "/static/counter.wasm")
		}

		@Test("the default capabilities are empty and the default resize flag is false")
		func defaults() {
			let handle = IslandHandle(name: "validate")
			#expect(handle.capabilities.isEmpty)
			#expect(handle.capabilities == [])
			#expect(handle.resizes == false)
		}

		@Test("a handle carries the capabilities and resize flag it was built with")
		func declaredGrants() {
			let handle = IslandHandle(name: "canva", capabilities: [.domOps, .graphics], resizes: true)
			#expect(handle.capabilities == [.domOps, .graphics])
			#expect(handle.capabilities.contains(.graphics))
			#expect(!handle.capabilities.contains(.storage))
			#expect(handle.resizes)
		}

		@Test("an empty name is never grantable")
		func emptyNameIsNotGranted() {
			#expect(IslandHandle(name: "").isGrantable == false)
			#expect(IslandHandle(name: "counter").isGrantable)
		}

		@Test("a handle is a hashable value: equal fields are one handle")
		func valueSemantics() {
			let first = IslandHandle(name: "counter", capabilities: [.domOps], resizes: true)
			let second = IslandHandle(name: "counter", capabilities: [.domOps], resizes: true)
			let other = IslandHandle(name: "counter", capabilities: [.domOps], resizes: false)
			#expect(first == second)
			#expect(first != other)
			#expect(Set([first, second, other]).count == 2)
		}

		@Test("the asset url of a name is exactly one spelling")
		func assetURLSpelling() {
			#expect(IslandHandle.assetURL(for: "width-probe") == "/__assets/webui-width-probe.wasm")
			#expect(IslandHandle(name: "width-probe").assetURL.hasPrefix("/__assets/webui-"))
			#expect(IslandHandle(name: "width-probe").assetURL.hasSuffix(".wasm"))
		}
	}

	// MARK: - GfxSurfaceKind

	@Suite("GfxSurfaceKind")
	struct SurfaceKind {

		@Test("the vocabulary is the five declared surfaces, in plan order")
		func vocabulary() {
			#expect(GfxSurfaceKind.allCases == [.canva, .sheet, .doc, .webgl2, .signature])
			#expect(GfxSurfaceKind.allCases.count == 5)
		}

		@Test("the raw value is the wire spelling")
		func rawValues() {
			#expect(GfxSurfaceKind.canva.rawValue == "canva")
			#expect(GfxSurfaceKind.sheet.rawValue == "sheet")
			#expect(GfxSurfaceKind.doc.rawValue == "doc")
			#expect(GfxSurfaceKind.webgl2.rawValue == "webgl2")
			#expect(GfxSurfaceKind.signature.rawValue == "signature")
			#expect(GfxSurfaceKind(rawValue: "canva") == .canva)
			#expect(GfxSurfaceKind(rawValue: "canvas") == nil)
		}
	}

	// MARK: - GfxAction

	/// a surface's own verb enum — the shape U24's `CanvaAction`/`SheetsAction`
	/// conformers take.
	private enum DemoSurfaceAction: String, GfxAction {
		case scrollTop = "scroll-top"
		case export = "signature-export"

		var wireVerb: String { rawValue }
	}

	@Suite("GfxAction")
	struct Actions {

		@Test("a conforming enum spells its verbs on the wire")
		func typedVerbs() {
			#expect(DemoSurfaceAction.scrollTop.wireVerb == "scroll-top")
			#expect(DemoSurfaceAction.export.wireVerb == "signature-export")
		}

		@Test("every action is dispatched through the one attribute name")
		func attributeName() {
			#expect(DemoSurfaceAction.scrollTop.attributeName == "data-gfx-action")
			#expect(GfxVerb("scroll-bottom").attributeName == "data-gfx-action")
		}

		@Test("the string door carries a verb unchanged")
		func verbDoor() {
			#expect(GfxVerb("scroll-bottom").wireVerb == "scroll-bottom")
			#expect(GfxVerb("scroll-bottom") == GfxVerb("scroll-bottom"))
			#expect(GfxVerb("scroll-bottom") != GfxVerb("scroll-top"))
		}
	}

	// MARK: - RoomID / RoomScope

	/// a workspace's room vocabulary — the shape U24's `CanvaRoom`/`DocsRoom`
	/// conformers take.
	private enum DemoRooms: RoomScope {
		case main
		case scratch

		static let namespace = "canva"

		var roomName: String {
			switch self {
			case .main: return "main"
			case .scratch: return "scratch"
			}
		}
	}

	/// a second namespace with the same room name, to prove a scope cannot
	/// collide with another workspace's room of the same name.
	private enum DemoTailRooms: RoomScope {
		case main

		static let namespace = "docs"

		var roomName: String { "main" }
	}

	@Suite("RoomID")
	struct Rooms {

		@Test("a bare room id keeps the server's own spelling")
		func bareRoom() {
			let room = RoomID("canva")
			#expect(room.rawValue == "canva")
			#expect(room.description == "canva")
			#expect(room.isEmpty == false)
		}

		@Test("a scoped room id is namespace:name")
		func scopedRoom() {
			let room = RoomID(namespace: "docs", name: "main")
			#expect(room.rawValue == "docs:main")
			#expect(room == "docs:main")
		}

		@Test("a room id is a string literal at the call site")
		func literalRoom() {
			let room: RoomID = "canva"
			#expect(room == RoomID(rawValue: "canva"))
		}

		@Test("an empty id names no room")
		func emptyRoom() {
			#expect(RoomID("").isEmpty)
			#expect(RoomID("").rawValue.isEmpty)
		}

		@Test("a room id hashes by its spelling")
		func hashableRoom() {
			#expect(Set([RoomID("canva"), RoomID("canva"), RoomID("docs")]).count == 2)
		}

		@Test("a scope derives its room ids from one namespace")
		func scopedRooms() {
			#expect(DemoRooms.main.roomID == RoomID("canva:main"))
			#expect(DemoRooms.scratch.roomID.rawValue == "canva:scratch")
			#expect(DemoRooms.main.roomID != DemoTailRooms.main.roomID)
		}
	}

	// MARK: - StorageKey

	/// a consumer's storage vocabulary — the shape U23's `DesktopStorage` takes.
	private enum DemoStorage: String, StorageKey {
		case draft
		case sidebarCollapsed = "sidebar-collapsed"
	}

	@Suite("StorageKey")
	struct Keys {

		@Test("a key is sk- plus eight base36 digits")
		func keyShape() {
			let key = StorageKeyName("draft").storageName
			#expect(key.hasPrefix("sk-"))
			#expect(key.count == 11)
			#expect(isMinted(key.dropFirst(3)))
		}

		@Test("the same seed mints the same key")
		func determinism() {
			#expect(StorageKeyName("draft").storageName == StorageKeyName("draft").storageName)
			#expect(StorageKeyName.mint("draft") == StorageKeyName("draft").storageName)
			#expect(DemoStorage.draft.storageName == StorageKeyName("draft").storageName)
		}

		@Test("different seeds mint different keys")
		func distinctness() {
			#expect(StorageKeyName("draft").storageName != StorageKeyName("sidebar").storageName)
			#expect(DemoStorage.draft.storageName != DemoStorage.sidebarCollapsed.storageName)
		}

		@Test("minting an already-minted key is idempotent")
		func idempotence() {
			let minted = StorageKeyName.mint("draft")
			#expect(StorageKeyName.mint(minted) == minted)
			#expect(StorageKeyName(minted).storageName == minted)
		}

		@Test("a key that does not look minted is minted, not passed through")
		func malformedKey() {
			#expect(StorageKeyName.mint("sk-short").hasPrefix("sk-"))
			#expect(StorageKeyName.mint("sk-short").count == 11)
			#expect(StorageKeyName.mint("sk-zzzzzzzz") == "sk-zzzzzzzz")
		}

		@Test("a key's description is its minted spelling")
		func descriptionIsMinted() {
			#expect(StorageKeyName("draft").description == StorageKeyName.mint("draft"))
		}
	}

	// MARK: - DragGroup

	/// a consumer's board vocabulary — the shape the kanban board takes.
	private enum DemoBoards: String, DragGroup {
		case cards
		case columns
	}

	@Suite("DragGroup")
	struct Boards {

		@Test("a group is dg- plus eight base36 digits")
		func groupShape() {
			let group = DragGroupName("cards").groupName
			#expect(group.hasPrefix("dg-"))
			#expect(group.count == 11)
			#expect(isMinted(group.dropFirst(3)))
		}

		@Test("the minted spelling of cards is the plan's probed vector")
		func knownVector() {
			// the 11.0 plan recorded `DragGroup` (`dg-ih32wxfl`) from compile probe 2;
			// the vector is the fnv-1a fold of `cards`, so it pins the mint arithmetic.
			#expect(DragGroupName("cards").groupName == "dg-ih32wxfl")
			#expect(DemoBoards.cards.groupName == "dg-ih32wxfl")
		}

		@Test("the same seed mints the same group")
		func determinism() {
			#expect(DragGroupName.mint("cards") == DragGroupName("cards").groupName)
			#expect(DragGroupName.mint("cards") != DragGroupName.mint("columns"))
			#expect(DemoBoards.cards.groupName != DemoBoards.columns.groupName)
		}

		@Test("minting an already-minted group is idempotent")
		func idempotence() {
			let minted = DragGroupName.mint("cards")
			#expect(DragGroupName.mint(minted) == minted)
			#expect(DragGroupName(minted).groupName == minted)
		}

		@Test("the two identifier families cannot share a spelling")
		func familiesDoNotCollide() {
			#expect(DragGroupName.mint("cards").hasPrefix("dg-"))
			#expect(StorageKeyName.mint("cards").hasPrefix("sk-"))
			#expect(DragGroupName.mint("cards") != StorageKeyName.mint("cards"))
		}
	}
}

// MARK: - the room-scope witness

/// a scope that must keep a legacy wire spelling: it overrides `roomID`.
private struct LegacyWireRoom: RoomScope {
	static let namespace = "canva"
	var roomName: String { "main" }
	var roomID: RoomID { RoomID("canva") }
}

/// a scope that takes the derived `<namespace>:<name>` spelling.
private struct DerivedWireRoom: RoomScope {
	static let namespace = "docs"
	var roomName: String { "main" }
}

@Suite("room scope witness")
struct RoomScopeWitnessTests {
	/// a generic caller is exactly what `RoomIngress(room:)` is: it reads the
	/// protocol witness, so a conformer's override must be the value it sees.
	@Test("a room scope's own wire spelling survives the generic door")
	func overrideIsTheWitness() {
		func wireID(_ scope: some RoomScope) -> String { scope.roomID.rawValue }
		#expect(wireID(LegacyWireRoom()) == "canva")
		#expect(wireID(DerivedWireRoom()) == "docs:main")
	}
}

// MARK: - helpers

/// whether `digits` is exactly eight lowercase base36 characters.
private func isMinted(_ digits: Substring) -> Bool {
	digits.count == 8 && digits.allSatisfy { character in
		switch character {
		case "0"..."9", "a"..."z": return true
		default: return false
		}
	}
}
