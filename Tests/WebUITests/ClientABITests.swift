// the client ABI (D5): the capability vocabulary, the browser handle, the
// module allocator, the async pump, the hostcall catalog, and the island
// plugin's audit contract.
//
// the suite is serialized because three of the surfaces are module-level state
// by design — the allocator's audit table and the ABI's install flag are the
// artifact's, not a test's — and the inert-doors test must observe them before
// `install()` runs. declaration order is the order a serialized suite runs in.

import Foundation
import Testing
import WebUIClientRuntime
import WebUIIslandFixtures
import WebUIWire

@Suite(.serialized)
struct ClientABITests {

	// MARK: - the vocabulary

	@Test("the capability vocabulary is one ordered spelling")
	func capabilityVocabularyIsOneOrderedSpelling() throws {
		#expect(ClientCapabilities.orderedNames == [
			"domOps", "graphics", "sync", "storage", "keymaps", "worker", "editor",
		])
		// the static constants and `orderedNames` must agree by bit: the plugin
		// parses the array, and `named` maps its index back to the bit.
		let expected: [(String, UInt8)] = [
			("domOps", 1 << 0), ("graphics", 1 << 1), ("sync", 1 << 2),
			("storage", 1 << 3), ("keymaps", 1 << 4), ("worker", 1 << 5),
			("editor", 1 << 6),
		]
		for (index, entry) in expected.enumerated() {
			let capability = try #require(ClientCapabilities.named(entry.0))
			#expect(capability.rawValue == entry.1)
			#expect(ClientCapabilities.orderedNames[index] == entry.0)
		}
		#expect(ClientCapabilities.all.rawValue == 0b0111_1111)
		#expect(ClientCapabilities.named("nope") == nil)
	}

	@Test("a grant round-trips through its stable spelling")
	func grantRoundTripsThroughSpelling() throws {
		let grant: ClientCapabilities = [.graphics, .domOps, .sync]
		// bit order, not declaration order in the literal
		#expect(grant.spelling == "domOps,graphics,sync")
		let decoded = try #require(ClientCapabilities(spelling: "domOps,graphics,sync"))
		#expect(decoded == grant)
		#expect(ClientCapabilities(spelling: "") == [])
		#expect(ClientCapabilities(spelling: "domOps, graphics") == [.domOps, .graphics])
		#expect(ClientCapabilities(spelling: "domOps,bogus") == nil)
		#expect(ClientCapabilities.all.spelling == "domOps,graphics,sync,storage,keymaps,worker,editor")
	}

	@Test("a grant names its capabilities in bit order")
	func grantNamesInBitOrder() {
		let grant: ClientCapabilities = [.editor, .keymaps, .domOps]
		#expect(grant.names == ["domOps", "keymaps", "editor"])
		#expect(ClientCapabilities([]).names.isEmpty)
	}

	// MARK: - the handle

	@Test("a browser handle carries a kind and a slot, and release consumes it")
	func browserHandleCarriesKindAndSlot() {
		#expect(BrowserHandle.Kind.dom.rawValue == 0)
		#expect(BrowserHandle.Kind.canvas.rawValue == 1)
		#expect(BrowserHandle.Kind.image.rawValue == 2)
		#expect(BrowserHandle.Kind.timer.rawValue == 3)
		#expect(BrowserHandle.Kind.worker.rawValue == 4)
		#expect(BrowserHandle.Kind.editor.rawValue == 5)

		let handle = BrowserHandle(kind: .canvas, id: 7)
		#expect(handle.kind == .canvas)
		#expect(handle.id == 7)
		// consuming: the value is spent by the release, so the slot cannot be
		// released twice through one handle.
		handle.release()

		// the deinit backstop: a handle dropped without a release still ends.
		do {
			let dropped = BrowserHandle(kind: .image, id: 9)
			#expect(dropped.id == 9)
		}
	}

	// MARK: - the ABI doors

	@Test("the client ABI is inert until it is installed")
	func clientABIIsInertUntilInstalled() {
		#expect(ClientABI.isInstalled == false)
		#expect(ClientABI.boot() == 0)
		#expect(ClientABI.allocate(16) == nil)
		#expect(ClientABI.frame(0) == 0)
		#expect(ClientABI.event(nil, 0) == 0)
		#expect(ClientABI.pump() == 0)
		#expect(ClientABI.allocationTable() == 0)
	}

	@Test("install turns the doors on: boot reports the version and alloc/free work")
	func installTurnsTheDoorsOn() throws {
		ClientABI.install()
		#expect(ClientABI.isInstalled)
		#expect(ClientABI.boot() == ClientABI.version)
		#expect(ClientABI.boot() == 1)

		let live = MemoryAllocator.liveCount
		let pointer = try #require(ClientABI.allocate(24))
		#expect(MemoryAllocator.liveCount == live + 1)
		ClientABI.deallocate(pointer)
		#expect(MemoryAllocator.liveCount == live)
		#expect(ClientABI.allocate(0) == nil)
		#expect(ClientABI.allocate(-4) == nil)
	}

	@Test("a frame and an event route through the installed hooks")
	func frameAndEventRouteThroughHooks() throws {
		ClientABI.install()
		#expect(ClientABI.frame(3) == 0, "no hook is installed, so the tick door degrades to 0")

		ClientABI.frameHook = { tick in tick * 2 }
		ClientABI.eventHook = { pointer, length in pointer == nil ? 0 : Int32(length) }
		defer {
			ClientABI.frameHook = nil
			ClientABI.eventHook = nil
		}
		#expect(ClientABI.frame(3) == 6)
		let byte: UInt8 = 1
		#expect(withUnsafeBytes(of: byte) { ClientABI.event($0.baseAddress, 1) } == 1)
		#expect(ClientABI.event(nil, 0) == 0)
	}

	// MARK: - the allocator

	@Test("the allocator records, frees, and reports its peak")
	func allocatorRecordsFreesAndReportsPeak() throws {
		let base = MemoryAllocator.liveCount
		let bytes = MemoryAllocator.allocatedBytes
		let first = try #require(MemoryAllocator.allocate(32))
		let second = try #require(MemoryAllocator.allocate(64))
		#expect(MemoryAllocator.liveCount == base + 2)
		#expect(MemoryAllocator.allocatedBytes == bytes + 96)
		#expect(MemoryAllocator.entries().suffix(2).map(\.length) == [32, 64])

		MemoryAllocator.deallocate(first)
		#expect(MemoryAllocator.liveCount == base + 1)
		MemoryAllocator.deallocate(second)
		#expect(MemoryAllocator.liveCount == base)
		#expect(MemoryAllocator.allocatedBytes == bytes)
		#expect(MemoryAllocator.peakCount >= base + 2)
	}

	@Test("a foreign pointer free is a no-op, not a trap")
	func foreignFreeIsANoOp() {
		let base = MemoryAllocator.liveCount
		let foreign = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
		MemoryAllocator.deallocate(foreign)
		#expect(MemoryAllocator.liveCount == base)
		foreign.deallocate()
		MemoryAllocator.deallocate(nil)
		#expect(MemoryAllocator.liveCount == base)
	}

	@Test("the allocation table is a raw u32 count followed by offset/length pairs")
	func allocationTableIsRawLayout() throws {
		let base = MemoryAllocator.liveCount
		let pointer = try #require(MemoryAllocator.allocate(24))
		let table = MemoryAllocator.tablePointer
		#expect(table.load(fromByteOffset: 0, as: UInt32.self) == UInt32(MemoryAllocator.liveCount))
		// the newest entry is last in the Swift-side list, and the table's
		// entries are written in that same order.
		let index = MemoryAllocator.liveCount - 1
		let offset = table.load(fromByteOffset: 4 + index * MemoryAllocator.entryStride, as: UInt32.self)
		let length = table.load(fromByteOffset: 8 + index * MemoryAllocator.entryStride, as: UInt32.self)
		#expect(length == 24)
		#expect(offset == UInt32(truncatingIfNeeded: Int(bitPattern: pointer)))
		MemoryAllocator.deallocate(pointer)
		#expect(MemoryAllocator.liveCount == base)
		#expect(table.load(fromByteOffset: 0, as: UInt32.self) == UInt32(base))
	}

	@Test("the allocator table address is what the ABI door returns")
	func allocatorTableAddressIsTheDoorValue() {
		ClientABI.install()
		#expect(ClientABI.allocationTable() == Int32(truncatingIfNeeded: Int(bitPattern: MemoryAllocator.tablePointer)))
		#expect(ClientABI.allocationTable() != 0)
	}

	// MARK: - the pump

	@Test("the host pump is a documented no-op that still counts")
	func hostPumpIsANoOpThatCounts() {
		let before = AsyncPump.pumpCount
		let after = AsyncPump.pump()
		#expect(after == before + 1)
		#expect(AsyncPump.pumpCount == after)
		#expect(ClientABI.pump() == after + 1)
	}

	// MARK: - the hostcall catalog

	@Test("the catalog maps every capability to at least one host door")
	func catalogMapsEveryCapability() throws {
		#expect(HostCallCatalog.namespaces == ["webui_core", "webui_gfx", "webui_io"])
		for name in ClientCapabilities.orderedNames {
			let capability = try #require(ClientCapabilities.named(name))
			#expect(
				HostCallCatalog.all.contains { $0.capability == capability },
				"no hostcall is mapped to \(name) — the audit would have nothing to grant"
			)
		}
		for descriptor in HostCallCatalog.all {
			#expect(HostCallCatalog.namespaces.contains(descriptor.module))
			#expect(HostCallCatalog.isHostNamespace(descriptor.module))
			#expect(HostCallCatalog.descriptor(module: descriptor.module, name: descriptor.name) == descriptor)
			#expect(HostCallCatalog.capability(module: descriptor.module, name: descriptor.name) == descriptor.capability)
		}
		#expect(HostCallCatalog.capability(module: "webui_gfx", name: "canvas_flush") == .graphics)
		#expect(HostCallCatalog.capability(module: "webui_io", name: "storage_get") == .storage)
		#expect(HostCallCatalog.capability(module: "webui_gfx", name: "nope") == nil)
		#expect(HostCallCatalog.isHostNamespace("wasi_snapshot_preview1") == false)
	}

	@Test("every @_extern declaration is in the catalog, and every catalog entry is declared")
	func externDeclarationsMatchTheCatalog() throws {
		let source = try Self.source("Sources/WebUIWire/HostCalls.swift")
		let declared = Self.externPairs(in: source)
		let catalogued = Set(HostCallCatalog.all.map(\.qualifiedName))
		#expect(declared == catalogued, "HostCalls.swift declares \(declared.sorted()) but the catalog is \(catalogued.sorted())")
	}

	// MARK: - the island grant

	@Test("an island's grant defaults to the empty set")
	func islandGrantDefaultsToEmpty() throws {
		struct PlainIsland: Island {
			static let name = "plain"
			static func body(_ input: String, width: Int?) -> ViewNode {
				Div(class: "plain") { Text(input) }.viewNode
			}
		}
		#expect(PlainIsland.capabilities.isEmpty)
		#expect(PlainIsland.capabilities.spelling == "")
	}

	@Test("an interactive island's grant defaults to the empty set")
	func interactiveIslandGrantDefaultsToEmpty() throws {
		struct PlainInteractive: InteractiveIsland {
			typealias State = Int
			typealias Action = NoAction
			static let name = "plain-interactive"
			static func initialState(from input: String) -> Int { 0 }
			static func reduce(_ state: inout Int, action: NoAction) {}
			static func body(_ state: Int, width: Int?) -> ViewNode {
				Div(class: "plain") { Text("\(state)") }.viewNode
			}
		}
		#expect(PlainInteractive.capabilities.isEmpty)
	}

	@Test("an ordinary island's rendered frame is unchanged by the ABI")
	func ordinaryIslandFrameIsUnchanged() {
		// the counter is the reference interactive island; its `body` is the
		// server-rendered fallback and the artifact's first paint, so this pin
		// is the byte-identity claim D5 makes for a grant-less island.
		#expect(
			WebUIIslandFixtures.CounterIsland.body(3, width: nil).markup.html
				== "<div class=\"island island--counter\"><span class=\"island__msg\">count 3</span><button class=\"button\" type=\"button\" data-island-action=\"counter~increment\">+1</button></div>"
		)
		#expect(WebUIIslandFixtures.CounterIsland.capabilities.isEmpty)
	}

	// MARK: - the plugin's audit contract

	@Test("the plugin's export sets are the sources' declared @_expose names")
	func pluginExportSetsMatchTheSources() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		let runtime = try Self.source("Sources/WebUIClientRuntime/IslandEntry.swift")

		let pluginABI = Self.stringSet(in: plugin, marker: "private static let abiExports: Set<String> = [")
		let pluginWire = Self.stringSet(in: plugin, marker: "private static let wireExports: Set<String> = [")
		#expect(pluginABI == Self.exposedNames(in: leaf), "the plugin's ABI set drifted from WebUIWire's @_expose names")
		#expect(pluginWire == Self.exposedNames(in: runtime), "the plugin's wire set drifted from WebUIClientRuntime's @_expose names")
		#expect(pluginWire.count == 5)
		#expect(pluginABI.count == 7)
	}

	@Test("the plugin audits imports against the grant, and compiles the ABI only for a grant")
	func pluginAuditsImportsAndGatesTheABI() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		// the import audit reads the artifact's import section and refuses an
		// uncovered `webui_*` import.
		#expect(plugin.contains("private static func importEntries("))
		#expect(plugin.contains("private func auditImports("))
		#expect(plugin.contains("entry.module.hasPrefix(\"webui_\")"))
		#expect(plugin.contains("is not declared in HostCalls.swift"))
		#expect(plugin.contains("needs '."))
		// the catalog and the vocabulary are parsed out of the wire sources, not
		// mirrored here.
		#expect(plugin.contains("HostCallDescriptor(module:"))
		#expect(plugin.contains("orderedNames: [String] = ["))
		// the ABI flag is defined exactly for a product whose grant is non-empty.
		#expect(plugin.contains("-DWEBUI_CLIENT_ABI"))
		#expect(plugin.contains("if !capabilities.isEmpty {"))
		// and the runtime compiles its exports behind that same flag.
		let runtime = try Self.source("Sources/WebUIClientRuntime/IslandEntry.swift")
		#expect(runtime.contains("if !I.capabilities.isEmpty { ClientABI.install() }"))
		#expect(runtime.contains("#if WEBUI_CLIENT_ABI"))
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		#expect(leaf.contains("#if os(WASI) && WEBUI_CLIENT_ABI"))
		#expect(leaf.contains("@_expose(wasm, \"webui_pump\")"))
	}

	@Test("the plugin reads a product's grant from its own sources")
	func pluginReadsTheGrantFromTheProduct() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		#expect(plugin.contains("private func declaredCapabilities(product: String, package: Package) throws -> Set<String>"))
		#expect(plugin.contains("private static func capabilityTokens(in text: String) throws -> [String]?"))
		#expect(plugin.contains("capabilities: ClientCapabilities"))
		// a multi-feature workspace product is allowed more than one capability
		// module, but never more than it declares.
		#expect(plugin.contains("owned.count <= 1 || owned.count <= grant.count"))
	}

	// MARK: - source access

	private static func source(_ path: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}

	/// every `@_expose(wasm, "name")` in `source`.
	private static func exposedNames(in source: String) -> Set<String> {
		var names: Set<String> = []
		var remainder = Substring(source)
		while let marker = remainder.range(of: "@_expose(wasm,") {
			remainder = remainder[marker.upperBound...]
			guard let open = remainder.firstIndex(of: "\""),
			      let close = remainder[remainder.index(after: open)...].firstIndex(of: "\"")
			else { break }
			names.insert(String(remainder[remainder.index(after: open)..<close]))
			remainder = remainder[close...]
		}
		return names
	}

	/// every `module.name` pair a `@_extern(wasm, module: "m", name: "n")` declares.
	private static func externPairs(in source: String) -> Set<String> {
		var pairs: Set<String> = []
		var remainder = Substring(source)
		// the marker carries the opening quote so a doc comment that merely
		// names the attribute (`module:name:`) cannot be read as a declaration.
		while let marker = remainder.range(of: "@_extern(wasm, module: \"") {
			remainder = remainder[marker.upperBound...]
			guard let moduleClose = remainder.firstIndex(of: "\""),
			      let nameMarker = remainder.range(of: "name: \""),
			      let nameClose = remainder[nameMarker.upperBound...].firstIndex(of: "\"")
			else { break }
			let module = String(remainder[..<moduleClose])
			let name = String(remainder[nameMarker.upperBound..<nameClose])
			pairs.insert(module + "." + name)
			remainder = remainder[nameClose...]
		}
		return pairs
	}

	/// the quoted strings inside the `[...]` that follows `marker`.
	private static func stringSet(in source: String, marker: String) -> Set<String> {
		guard let range = source.range(of: marker) else { return [] }
		let remainder = source[range.upperBound...]
		guard let close = remainder.firstIndex(of: "]") else { return [] }
		var names: Set<String> = []
		var cursor = remainder.startIndex
		while cursor < close {
			guard let open = remainder[cursor..<close].firstIndex(of: "\"") else { break }
			guard let end = remainder[remainder.index(after: open)..<close].firstIndex(of: "\"") else { break }
			names.insert(String(remainder[remainder.index(after: open)..<end]))
			cursor = remainder.index(after: end)
		}
		return names
	}
}

/// the interactive island test's reducer needs an action type; this one models
/// nothing, which is the point — the grant default is what is under test.
private struct NoAction: DecodableAction {
	static let family = "none"
	init?(parts: [ActionPart]) { self.init() }
	init() {}
}
