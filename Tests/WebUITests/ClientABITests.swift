// the client ABI (D5): the capability vocabulary, the browser handle, the
// module allocator, the async pump, the hostcall catalog, the Swift↔JS parity
// the ABI charter requires, and the island plugin's audit contract.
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
			"domOps", "graphics", "sync", "storage", "input", "worker",
		])
		// the static constants and `orderedNames` must agree by bit: the plugin
		// parses the array, and `named` maps its index back to the bit.
		let expected: [(String, UInt16)] = [
			("domOps", 1 << 0), ("graphics", 1 << 1), ("sync", 1 << 2),
			("storage", 1 << 3), ("input", 1 << 4), ("worker", 1 << 5),
		]
		for (index, entry) in expected.enumerated() {
			let capability = try #require(ClientCapabilities.named(entry.0))
			#expect(capability.rawValue == entry.1)
			#expect(ClientCapabilities.orderedNames[index] == entry.0)
		}
		#expect(ClientCapabilities.all.rawValue == 0b0011_1111)
		#expect(ClientCapabilities.named("nope") == nil)
		// the retired names are gone: `.input` absorbed both of them.
		#expect(ClientCapabilities.named("keymaps") == nil)
		#expect(ClientCapabilities.named("editor") == nil)
		// `.any` is the empty grant — the "no grant required" spelling a catalog
		// entry carries.
		#expect(ClientCapabilities.any == [])
		#expect(ClientCapabilities.any.rawValue == 0)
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
		#expect(ClientCapabilities.all.spelling == "domOps,graphics,sync,storage,input,worker")
	}

	@Test("a grant names its capabilities in bit order")
	func grantNamesInBitOrder() {
		let grant: ClientCapabilities = [.worker, .input, .domOps]
		#expect(grant.names == ["domOps", "input", "worker"])
		#expect(ClientCapabilities([]).names.isEmpty)
	}

	// MARK: - the handle

	@Test("a browser handle carries a kind and a slot, and release consumes it")
	func browserHandleCarriesKindAndSlot() {
		#expect(BrowserHandle.Kind.dom.rawValue == 0)
		#expect(BrowserHandle.Kind.surface.rawValue == 1)
		#expect(BrowserHandle.Kind.image.rawValue == 2)
		#expect(BrowserHandle.Kind.timer.rawValue == 3)
		#expect(BrowserHandle.Kind.worker.rawValue == 4)
		#expect(BrowserHandle.Kind.file.rawValue == 5)
		#expect(BrowserHandle.Kind.allCases.count == 6)

		let handle = BrowserHandle(kind: .surface, id: 7)
		#expect(handle.kind == .surface)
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

	@Test("the handle release is wired to the hostcall door, not a stub")
	func handleReleaseIsWiredToTheCatalog() throws {
		// the host build compiles the call away, so the pin is the source: the
		// helper reaches `WebUICore.releaseHandle`, and that facade calls the
		// `webui_core.handle_release` extern.
		let handle = try Self.source("Sources/WebUIWire/BrowserHandle.swift")
		#expect(handle.contains("WebUICore.releaseHandle(Int32(kind.rawValue), id: Int32(bitPattern: id))"))
		#expect(handle.contains("public consuming func release()"))
		#expect(handle.contains("deinit {"))
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		#expect(leaf.contains("@_extern(wasm, module: \"webui_core\", name: \"handle_release\")"))
		#expect(HostCallCatalog.capability(module: "webui_core", name: "handle_release") == .any)
	}

	// MARK: - the ABI doors

	@Test("the client ABI is inert until it is installed")
	func clientABIIsInertUntilInstalled() {
		#expect(ClientABI.isInstalled == false)
		#expect(ClientABI.boot() == 0)
		#expect(ClientABI.allocate(16) == nil)
		#expect(ClientABI.frame(0) == 0)
		#expect(ClientABI.event(0, nil, 0) == 0)
		#expect(ClientABI.worker(nil, 0) == 0)
		#expect(ClientABI.pump() == 0)
		#expect(ClientABI.allocationTable() == 0)
	}

	@Test("install turns the doors on: boot reports the version and alloc/free work")
	func installTurnsTheDoorsOn() throws {
		ClientABI.install()
		#expect(ClientABI.isInstalled)
		#expect(ClientABI.boot() == ClientABI.version)
		#expect(ClientABI.boot() == 2)

		let live = MemoryAllocator.liveCount
		let pointer = try #require(ClientABI.allocate(24))
		#expect(MemoryAllocator.liveCount == live + 1)
		ClientABI.deallocate(pointer)
		#expect(MemoryAllocator.liveCount == live)
		#expect(ClientABI.allocate(0) == nil)
		#expect(ClientABI.allocate(-4) == nil)
	}

	@Test("a frame, an event and a worker request route through the installed hooks")
	func frameAndEventRouteThroughHooks() throws {
		ClientABI.install()
		#expect(ClientABI.frame(3) == 0, "no hook is installed, so the tick door degrades to 0")

		ClientABI.frameHook = { now in Int32(now) * 2 }
		ClientABI.eventHook = { channel, pointer, length in pointer == nil ? 0 : channel + Int32(length) }
		ClientABI.workerHook = { pointer, length in pointer == nil ? 0 : Int32(length) }
		defer {
			ClientABI.frameHook = nil
			ClientABI.eventHook = nil
			ClientABI.workerHook = nil
		}
		#expect(ClientABI.frame(3) == 6)
		#expect(ClientABI.frame(12.5) == 24)
		let byte: UInt8 = 1
		#expect(withUnsafeBytes(of: byte) { ClientABI.event(8, $0.baseAddress, 1) } == 9)
		#expect(ClientABI.event(8, nil, 0) == 0)
		#expect(withUnsafeBytes(of: byte) { ClientABI.worker($0.baseAddress, 1) } == 1)
		#expect(ClientABI.worker(nil, 0) == 0)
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

	@Test("the catalog is 28 hostcalls across the five namespaces")
	func catalogIsTwentyEightCallsAcrossFiveNamespaces() throws {
		#expect(HostCallCatalog.namespaces == [
			"webui_core", "webui_gfx", "webui_input", "webui_link", "webui_worker",
		])
		#expect(HostCallCatalog.all.count == 28)
		// per namespace: 8 + 5 + 7 + 6 + 2.
		let counts = HostCallCatalog.namespaces.map { namespace in
			HostCallCatalog.all.filter { $0.module == namespace }.count
		}
		#expect(counts == [8, 5, 7, 6, 2])
		// `capability: .any` is the "no grant required" spelling.
		#expect(HostCallCatalog.capability(module: "webui_core", name: "now_ms") == .any)
		#expect(HostCallCatalog.capability(module: "webui_core", name: "request_frame") == .any)
		#expect(HostCallCatalog.capability(module: "webui_core", name: "handle_release") == .any)
		#expect(HostCallCatalog.capability(module: "webui_worker", name: "worker_call") == .worker)
		#expect(HostCallCatalog.capability(module: "webui_gfx", name: "surface_flush") == .graphics)
		#expect(HostCallCatalog.capability(module: "webui_input", name: "keymap_register") == .input)
		#expect(HostCallCatalog.capability(module: "webui_link", name: "blob_get") == .storage)
		// the retired v1 names are gone, not aliased.
		#expect(HostCallCatalog.capability(module: "webui_gfx", name: "canvas_flush") == nil)
		#expect(HostCallCatalog.capability(module: "webui_io", name: "worker_post") == nil)
		#expect(HostCallCatalog.capability(module: "webui_core", name: "timer_after_ms") == nil)
		#expect(HostCallCatalog.isHostNamespace("webui_io") == false)
	}

	@Test("the catalog maps every capability to at least one host door")
	func catalogMapsEveryCapability() throws {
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

	@Test("the engine's declared host imports are 1:1 with the Swift catalog")
	func hostcallParityMatchesEngine() throws {
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		let engine = try Self.source("designer/assets/webui-engine.js")

		let swiftNames = Set(Self.descriptorNames(in: leaf))
		let jsNames = Set(Self.declaredHostImports(in: engine))
		let swiftOnly = swiftNames.subtracting(jsNames).sorted()
		let jsOnly = jsNames.subtracting(swiftNames).sorted()

		#expect(swiftNames.count == 28, "the Swift catalog parsed \(swiftNames.count) descriptor lines, not 28")
		#expect(jsNames.count == 28, "the engine declared \(jsNames.count) host imports, not 28")
		#expect(
			swiftOnly.isEmpty && jsOnly.isEmpty,
			"hostcall parity broke — Swift only: \(swiftOnly); JS only: \(jsOnly)"
		)
		// the declared literal must also be the table the engine actually serves:
		// every named call has a function in `islandHostImports`.
		for name in jsNames.sorted() {
			#expect(
				Self.engineServesHostImport(name, in: engine),
				"the engine declares \(name) but its islandHostImports table does not implement it — the buildImports fallback would answer 0"
			)
		}
	}

	// MARK: - the JS boundary's file cap

	@Test("the JS asset count stays inside its declared allowlist")
	func jsAssetCountStaysInsideItsAllowlist() throws {
		// the eleven files the hard boundary tolerates at N2b-1, each annotated
		// with the slice that retires it. N3c narrows this same test to the hard
		// seven (surface + link replace sync/sync-opfs/gfx/editor) — do not
		// pre-empt that here.
		let allowlist: [String: String] = [
			"webui-engine.js": "runtime — stays",
			"webui-engine-ext.js": "runtime — stays",
			"webui-shell.js": "runtime — stays",
			"webui-worker.js": "runtime — stays (N2b makes it the unified worker)",
			"webui-dev-hud.js": "runtime — stays (dev-only)",
			"webui-abi-sync.js": "retires in N3a",
			"webui-abi-sync-opfs.js": "retires in N3a",
			"webui-abi-surface.js": "arrives in N2a-2; replaces gfx + editor in N3c",
			"webui-abi-link.js": "retires nothing; replaces webui-abi-sync.js in N3a",
			"webui-abi-gfx.js": "retires in N3c",
			"webui-abi-editor.js": "retires in N3c",
		]
		let directory = Self.packageRoot.appendingPathComponent("designer/assets")
		let files = try FileManager.default
			.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		let undeclared = files.filter { allowlist[$0] == nil }
		let missing = allowlist.keys.filter { !files.contains($0) }.sorted()
		#expect(
			undeclared.isEmpty,
			"designer/assets has JS files outside the 11-file allowlist: \(undeclared) — a new shim needs the slice that retires an old one"
		)
		#expect(
			missing.isEmpty,
			"the allowlist names JS files that no longer exist: \(missing) — narrow the allowlist, never leave it stale"
		)
		#expect(
			files.count == 11,
			"designer/assets holds \(files.count) JS files; the N2b-1 allowlist is exactly 11 (N3c narrows it to the hard 7)"
		)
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
		#expect(pluginABI.count == 8)
		#expect(pluginABI.contains("webui_worker_exec"))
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
		// `.any` is covered by any grant, including the empty one.
		#expect(plugin.contains("if capability != \"any\", !capabilities.contains(capability)"))
		// the catalog and the vocabulary are parsed out of the wire sources, not
		// mirrored here.
		#expect(plugin.contains("HostCallDescriptor(module:"))
		#expect(plugin.contains("orderedNames: [String] = ["))
		// the ABI flag is defined exactly for a product whose grant is non-empty,
		// and the worker entry is a second gate.
		#expect(plugin.contains("-DWEBUI_CLIENT_ABI"))
		#expect(plugin.contains("if !capabilities.isEmpty {"))
		#expect(plugin.contains("-DWEBUI_CLIENT_WORKER"))
		#expect(plugin.contains("private static func abiSurface(for capabilities: Set<String>) -> Set<String>"))
		// and the runtime compiles its exports behind that same flag.
		let runtime = try Self.source("Sources/WebUIClientRuntime/IslandEntry.swift")
		#expect(runtime.contains("if !I.capabilities.isEmpty { ClientABI.install() }"))
		#expect(runtime.contains("#if WEBUI_CLIENT_ABI"))
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		#expect(leaf.contains("#if os(WASI) && WEBUI_CLIENT_ABI"))
		#expect(leaf.contains("#if os(WASI) && WEBUI_CLIENT_ABI && WEBUI_CLIENT_WORKER"))
		#expect(leaf.contains("@_expose(wasm, \"webui_pump\")"))
		#expect(leaf.contains("@_expose(wasm, \"webui_worker_exec\")"))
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

	/// every `module.name` a `HostCallDescriptor(module:name:capability:)` line
	/// declares — the same shape the island plugin parses.
	private static func descriptorNames(in source: String) -> [String] {
		var names: [String] = []
		for line in source.split(separator: "\n") {
			guard line.contains("HostCallDescriptor(module:"),
			      let moduleStart = line.firstIndex(of: "\""),
			      let moduleEnd = line[line.index(after: moduleStart)...].firstIndex(of: "\""),
			      let nameMarker = line.range(of: "name: \""),
			      let nameEnd = line[nameMarker.upperBound...].firstIndex(of: "\"")
			else { continue }
			let module = String(line[line.index(after: moduleStart)..<moduleEnd])
			let name = String(line[nameMarker.upperBound..<nameEnd])
			names.append(module + "." + name)
		}
		return names
	}

	/// every quoted name in the engine's declared `islandHostImportNames` array.
	private static func declaredHostImports(in source: String) -> [String] {
		guard let open = source.range(of: "var islandHostImportNames = ["),
		      let close = source.range(of: "];", range: open.upperBound..<source.endIndex)
		else { return [] }
		var names: [String] = []
		var cursor = open.upperBound
		while cursor < close.lowerBound {
			guard let single = source[cursor..<close.lowerBound].firstIndex(of: "'") else { break }
			guard let end = source[source.index(after: single)..<close.lowerBound].firstIndex(of: "'") else { break }
			names.append(String(source[source.index(after: single)..<end]))
			cursor = source.index(after: end)
		}
		return names
	}

	/// whether `islandHostImports`' bucket for `qualified` defines that name as a
	/// function. the literal and the table can drift; this is what forbids it.
	private static func engineServesHostImport(_ qualified: String, in source: String) -> Bool {
		let parts = qualified.split(separator: ".")
		guard parts.count == 2 else { return false }
		guard let bucket = source.range(of: "      \(parts[0]): {") else { return false }
		// the bucket ends at the next `      }` — a two-space-deeper close.
		guard let end = source.range(of: "\n      }", range: bucket.upperBound..<source.endIndex) else { return false }
		let body = source[bucket.upperBound..<end.lowerBound]
		guard let entry = body.range(of: "        \(parts[1]): ") else { return false }
		return body[entry.upperBound...].hasPrefix("function")
			|| body[entry.upperBound...].hasPrefix("abiDoor(")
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
