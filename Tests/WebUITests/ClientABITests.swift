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
import WebUI
import WebUIBuild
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

	@Test("the allocator refuses a length past the 64 MiB ceiling before it grows")
	func allocatorRefusesPastTheCeiling() throws {
		#expect(MemoryAllocator.maxBytes == 67_108_864)
		let baseLive = MemoryAllocator.liveCount
		let baseBytes = MemoryAllocator.allocatedBytes
		#expect(MemoryAllocator.allocate(MemoryAllocator.maxBytes + 1) == nil)
		#expect(MemoryAllocator.allocate(Int.max) == nil)
		#expect(MemoryAllocator.liveCount == baseLive)
		#expect(MemoryAllocator.allocatedBytes == baseBytes)
		// the live-total cap refuses a second allocation that would cross the
		// ceiling, without touching linear memory or the audit table.
		let held = try #require(MemoryAllocator.allocate(16))
		#expect(MemoryAllocator.allocate(MemoryAllocator.maxBytes) == nil)
		#expect(MemoryAllocator.liveCount == baseLive + 1)
		MemoryAllocator.deallocate(held)
		#expect(MemoryAllocator.liveCount == baseLive)
		#expect(MemoryAllocator.allocatedBytes == baseBytes)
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

	@Test("the HostSink requirements and WasmHostSink forwards are pinned to the catalog")
	func hostSinkPinnedToCatalog() throws {
		let sink = try Self.source("Sources/WebUIWire/HostSink.swift")
		let protoStart = try #require(sink.range(of: "public protocol HostSink {"))
		let protoEnd = try #require(sink.range(of: "\n}\n", range: protoStart.upperBound..<sink.endIndex))
		let protocolBody = String(sink[protoStart.upperBound..<protoEnd.lowerBound])
		var pendingCall: String?
		var requirements: [(name: String, call: String?)] = []
		for rawLine in protocolBody.split(separator: "\n") {
			let line = rawLine.trimmingCharacters(in: .whitespaces)
			if let call = Self.hostcallInDocLine(line) { pendingCall = call }
			if line.hasPrefix("mutating func ") {
				let after = line.dropFirst("mutating func ".count)
				let name = after.prefix { $0 != "(" && $0 != " " }
				requirements.append((String(name), pendingCall))
				pendingCall = nil
			}
		}
		#expect(requirements.count == 28, "HostSink must declare 28 requirements, parsed \(requirements.count)")
		let catalogOrder = HostCallCatalog.all.map(\.qualifiedName)
		let catalog = Set(catalogOrder)
		#expect(requirements.allSatisfy { $0.call != nil }, "every HostSink requirement must name its hostcall")
		#expect(requirements.compactMap(\.call) == catalogOrder,
			"HostSink requirements must name the catalog 1:1 in order: \(requirements.compactMap(\.call))")
		#expect(Set(requirements.compactMap(\.call)) == catalog)

		// each WasmHostSink forward reaches its documented facade method
		let forwards: [(name: String, facade: String)] = [
			("nowMilliseconds", "WebUICore.nowMilliseconds()"),
			("requestFrame", "WebUICore.requestFrame()"),
			("setTimer", "WebUICore.timerSet("),
			("cancelTimer", "WebUICore.timerCancel("),
			("releaseHandle", "WebUICore.releaseHandle("),
			("applyDOMOps", "WebUICore.applyDOMOperation("),
			("measureDOMRect", "WebUICore.measureDOMElement("),
			("focusDOM", "WebUICore.focusDOMElement("),
			("flushSurface", "WebUIGraphics.flushCanvas("),
			("flushAccessibility", "WebUIGraphics.flushAccessibility("),
			("decodeImage", "WebUIGraphics.decodeImage("),
			("measureFont", "WebUIGraphics.measureFont("),
			("exportSurface", "WebUIGraphics.exportSurface("),
			("setIMERect", "WebUIHostInput.setIMERect("),
			("focusIME", "WebUIHostInput.focusIME("),
			("writeClipboard", "WebUIHostInput.writeClipboard("),
			("readClipboard", "WebUIHostInput.readClipboard("),
			("registerKeymap", "WebUIHostInput.registerKeymap("),
			("openFile", "WebUIHostInput.openFile("),
			("saveFile", "WebUIHostInput.saveFile("),
			("joinLink", "WebUILink.join("),
			("sendLink", "WebUILink.send("),
			("appendLog", "WebUILink.appendLog("),
			("replayLog", "WebUILink.replayLog("),
			("putBlob", "WebUILink.putBlob("),
			("getBlob", "WebUILink.getBlob("),
			("callWorker", "WebUIWorker.call("),
			("cancelWorker", "WebUIWorker.cancel("),
		]
		#expect(forwards.count == 28)
		#expect(Set(forwards.map(\.name)) == Set(requirements.map(\.name)))
		let structStart = try #require(sink.range(of: "public struct WasmHostSink: HostSink {"))
		let structEnd = try #require(sink.range(of: "// MARK: - the recording sink", range: structStart.upperBound..<sink.endIndex))
		let structBody = String(sink[structStart.upperBound..<structEnd.lowerBound])
		for forward in forwards {
			let marker = "public func " + forward.name + "("
			let start = try #require(structBody.range(of: marker),
				"WasmHostSink is missing the \(forward.name) forward")
			let tail = structBody[start.upperBound...]
			let open = try #require(tail.firstIndex(of: "{"),
				"WasmHostSink.\(forward.name) has no body")
			var depth = 0
			var index = open
			var end = open
			while index < structBody.endIndex {
				let character = structBody[index]
				if character == "{" { depth += 1 }
				else if character == "}" {
					depth -= 1
					if depth == 0 { end = index; break }
				}
				index = structBody.index(after: index)
			}
			let body = String(structBody[open..<end])
			#expect(body.contains(forward.facade),
				"WasmHostSink.\(forward.name) must forward to \(forward.facade)")
		}
	}

	@Test("the engine's declared host imports are 1:1 with the Swift catalog")
	func hostcallParityMatchesEngine() throws {
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		// the host-import table ships in the islands client module (the W2
		// modular tree); the flat legacy engine is not read here.
		let engine = WebUIClientModules.fragments["islands"] ?? ""
		#expect(!engine.isEmpty, "the islands client module is not generated")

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

	// MARK: - the Hard JS Boundary (Charter rules 3-5)

	/// Charter rule 3: `≤ 7` JS files total, `≤ 6` production, and every name on
	/// the 7-file allowlist. a new shim needs the slice that retires an old one.
	@Test("the JS asset count stays inside its declared allowlist")
	func jsAssetCountStaysInsideItsAllowlist() throws {
		let allowlist: [String: String] = [
			"webui-kernel.js": "the frozen client kernel — DOM morph + /ws",
			"webui-anchor-fallback.js": "the capability-miss css anchor fallback",
			"webui-shell.js": "the service worker (offline precache)",
			"webui-worker.js": "the one lazy compute/OPFS worker",
			"webui-dev-hud.js": "the dev-only HUD (never fetched in production)",
			"webui-abi-surface.js": "the graphics executor + input bridge",
			"webui-abi-link.js": "the leader-elected opaque transport",
		]
		let files = try Self.jsFiles()
		let undeclared = files.filter { allowlist[$0] == nil }
		let missing = allowlist.keys.filter { !files.contains($0) }.sorted()
		#expect(
			undeclared.isEmpty,
			"designer/assets has JS files outside the hard 7-file allowlist: \(undeclared)"
		)
		#expect(
			missing.isEmpty,
			"the allowlist names JS files that no longer exist: \(missing) — narrow the allowlist, never leave it stale"
		)
		#expect(
			files.count == 7,
			"designer/assets holds \(files.count) JS files; the Hard JS Boundary is exactly 7"
		)
		// the two files N3c retired are gone, not merely unreferenced; the two
		// flat files WA-05 retired (W3-C2-SERVE) are gone the same way.
		for retired in ["webui-abi-gfx.js", "webui-abi-editor.js", "webui-engine.js", "webui-engine-ext.js"] {
			#expect(!files.contains(retired), "\(retired) was deleted and must not return")
		}
	}

	/// W3-C2-SERVE source-scan guard (WA-05): the dead flat `webui-engine.js` was
	/// the only JS that carried the `.tree--interactive [role=treeitem]` click
	/// hack. no active client JS — the kernel, the shards, or the modular tree
	/// they are assembled from — may re-introduce it; the interactive tree is
	/// server-rendered markup (and the CSS hook in `design-system.css`), not a
	/// JS selector hack.
	@Test("no active client JS carries the retired treeitem selector hack")
	func activeJSCarriesNoTreeitemSelector() throws {
		let assets = Self.packageRoot.appendingPathComponent("designer/assets")
		var offenders: [String] = []
		if let enumerator = FileManager.default.enumerator(at: assets, includingPropertiesForKeys: nil) {
			for case let url as URL in enumerator where url.pathExtension == "js" {
				guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
				guard text.contains(".tree--interactive")
					|| text.contains("role=treeitem")
					|| text.contains("role=\"treeitem\"")
				else { continue }
				offenders.append(url.lastPathComponent)
			}
		}
		#expect(
			offenders.isEmpty,
			"active JS re-introduced the retired treeitem selector hack: \(offenders.sorted())"
		)
	}

	/// Charter rule 2: zero app nouns. the seven files bridge browser APIs and
	/// nothing else — no `canva`, `sheet`, `editor`, `signature`, `shape`,
	/// `card`, `pose` or per-app selector in an identifier or a selector.
	///
	/// two legitimate exceptions used to survive; none does now, and the slot
	/// stays named here so a new one cannot enter silently:
	///
	///   * (none at present — the `doc` exception retired with the flat
	///     `webui-engine-ext.js`'s sandboxed-frame protocol at WA-05)
	@Test("the JS assets carry no app nouns")
	func jsAssetsCarryNoAppNouns() throws {
		let nouns = ["canva", "sheet", "doc", "editor", "signature", "shape", "card", "pose", "cell"]
		let allowed: [String: Set<String>] = [:]
		var violations: [String] = []
		for file in try Self.jsFiles() {
			let text = try Self.source("designer/assets/\(file)")
			for noun in nouns {
				guard text.range(of: "\\b\(noun)\\b", options: .regularExpression) != nil else { continue }
				guard allowed[file]?.contains(noun) == true else {
					violations.append("\(file): \(noun)")
					continue
				}
				// the exception must be the *only* shape that carries the noun:
				// the iframe protocol's `data.doc` field.
				if noun == "doc" {
					let bare = text.replacingOccurrences(of: "data.doc", with: "")
					#expect(
						bare.range(of: "\\bdoc\\b", options: .regularExpression) == nil,
						"\(file) names 'doc' outside the iframe protocol's data.doc field"
					)
				}
			}
		}
		#expect(violations.isEmpty, "app nouns leaked into the JS boundary: \(violations)")
	}

	/// Charter rule 5 + the plan's §0.3: the whole-js aggregate ceiling (WA-21, WA-HR3
	/// M1; D-B5-6 added the gzip column). the fold is the seven surfaces (served
	/// minified) + the seven live client module fragments + passkeys (served == source,
	/// M4) + the 508 B shard installer: measured 301,461 raw / 84,079 gz / 73,929 br
	/// against ceilings 304,500 / 85,000 / 74,700 (`WebUIBudgetPlugin.jsAggregateRaw` /
	/// `jsAggregateGzip` / `jsAggregateBrotli`, `headroomPin`).
	@Test("the whole-js aggregate stays inside its raw, gzip and brotli ceilings")
	func jsAggregateStaysInsideItsCeiling() async throws {
		let rawCeiling = 304_500
		let gzipCeiling = 85_000
		let brotliCeiling = 74_700
		var rawBytes = 0
		var gzipBytes = 0
		var brotliBytes = 0
		var members = 0
		var missingGzip = 0
		var missingBrotli = 0
		func add(_ text: String) {
			rawBytes += text.utf8.count
			members += 1
			if let size = WebUIBuild.gzip(text)?.count { gzipBytes += size } else { missingGzip += 1 }
			if let size = WebUIBuild.brotli(text)?.count { brotliBytes += size } else { missingBrotli += 1 }
		}
		for surface in [WebUIAssets.kernel, WebUIAssets.anchorFallback, WebUIAssets.shell,
		                WebUIAssets.worker, WebUIAssets.surface, WebUIAssets.link, WebUIAssets.devHUD] {
			add(surface)
		}
		let fragments = WebUIClientModules.fragments.values.filter { !$0.isEmpty }
		#expect(fragments.count == 7, "live client fragments: \(fragments.count)")
		for fragment in fragments { add(fragment) }
		let passkeys = try String(
			contentsOf: Self.packageRoot.appendingPathComponent("Sources/WebUIAuth/Assets/passkeys.js"),
			encoding: .utf8
		)
		add(passkeys)
		#expect(members == 15, "fold members: 7 surfaces + 7 client modules + passkeys = 15")
		rawBytes += KernelFreeze.installerOverheadBytes
		gzipBytes += KernelFreeze.installerOverheadGzipBytes
		brotliBytes += KernelFreeze.installerOverheadBrotliBytes
		#expect(rawBytes == 303_623, "the whole-js fold measured \(rawBytes) raw bytes")
		#expect(rawBytes <= rawCeiling, "the whole-js fold totals \(rawBytes) raw bytes > \(rawCeiling)")
		if missingGzip > 0 {
			// no compressor on this host: the raw ceiling still enforced.
			#expect(missingGzip == 15, "gzip measured \(15 - missingGzip) of 15 members")
		} else {
			#expect(gzipBytes == 84_677, "the whole-js fold measured \(gzipBytes) gzip bytes")
			#expect(gzipBytes <= gzipCeiling, "the whole-js fold totals \(gzipBytes) gzip bytes > \(gzipCeiling)")
		}
		if missingBrotli > 0 {
			// no compressor on this host: the raw ceiling still enforced.
			#expect(missingBrotli == 15, "brotli measured \(15 - missingBrotli) of 15 members")
		} else {
			#expect(brotliBytes == 74_435, "the whole-js fold measured \(brotliBytes) brotli bytes")
			#expect(brotliBytes <= brotliCeiling, "the whole-js fold totals \(brotliBytes) brotli bytes > \(brotliCeiling)")
		}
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
				== "<div class=\"island island--counter\"><span id=\"island-counter-msg\" class=\"island__msg\">count 3</span><button class=\"button\" type=\"button\" data-island-action=\"counter~increment\">+1</button></div>"
		)
		#expect(WebUIIslandFixtures.CounterIsland.capabilities.isEmpty)
	}

	// MARK: - the plugin's audit contract

	@Test("the plugin's export sets are the sources' declared @_expose names")
	func pluginExportSetsMatchTheSources() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		let leaf = try Self.source("Sources/WebUIWire/HostCalls.swift")
		let runtime = try Self.source("Sources/WebUIClientRuntime/IslandEntry.swift")

		let pluginABI = Self.stringSet(in: plugin, marker: "static let abiExports: Set<String> = [")
		let pluginWire = Self.stringSet(in: plugin, marker: "static let wireExports: Set<String> = [")
		let pluginBundle = Self.stringSet(in: plugin, marker: "static let bundleExports: Set<String> = [")
		#expect(pluginABI == Self.exposedNames(in: leaf), "the plugin's ABI set drifted from WebUIWire's @_expose names")
		#expect(pluginWire.union(pluginBundle) == Self.exposedNames(in: runtime), "the plugin's wire ∪ bundle sets drifted from WebUIClientRuntime's @_expose names")
		#expect(pluginWire.count == 5)
		#expect(pluginBundle == ["webui_bundle_info"], "the bundle-only export set is exactly webui_bundle_info")
		#expect(runtime.contains("#if WEBUI_BUNDLE"), "the bundle export is compiled only under WEBUI_BUNDLE")
		#expect(runtime.contains("@_expose(wasm, \"webui_bundle_info\")"))
		#expect(pluginABI.count == 8)
		#expect(pluginABI.contains("webui_worker_exec"))
	}

	@Test("the plugin audits imports against the grant, and compiles the ABI only for a grant")
	func pluginAuditsImportsAndGatesTheABI() throws {
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		// the import audit reads the artifact's import section and refuses an
		// uncovered `webui_*` import.
		#expect(plugin.contains("static func importEntries("))
		#expect(plugin.contains("func auditImports("))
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
		#expect(plugin.contains("static func abiSurface(for capabilities: Set<String>) -> Set<String>"))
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
		#expect(plugin.contains("func declaredCapabilities(product: String, package: Package) throws -> Set<String>"))
		#expect(plugin.contains("private static func capabilityTokens(in text: String) throws -> [String]?"))
		#expect(plugin.contains("capabilities: ClientCapabilities"))
		// a multi-feature workspace product is allowed more than one capability
		// module, but never more than it declares.
		#expect(plugin.contains("owned.count <= 1 || owned.count <= grant.count"))
	}

	// MARK: - the export boundary (Charter rule 4)

	/// a capability island's export surface is exactly the canonical wire set
	/// (5) or the wire ∪ ABI set (7, plus `webui_worker_exec` when `.worker`).
	/// a product that adds its own `@_expose` — the four N3a-N3c retired
	/// (`webui_editor_call`, `webui_sheet_call`, `webui_worker_pump`,
	/// `webui_worker_result`) — is a per-app door the grant audit cannot see,
	/// and the island plugin fails that cross-build by name.
	///
	/// the bespoke set is empty across **all eight** island products. the last
	/// one, `webui_validate`, is gone: the validate region carries the rules
	/// envelope as its whole `data-webui-args`, and `IslandEntry.runArgs` hands
	/// that object to `body` verbatim, so a product-specific revalidation
	/// export has nothing left to answer. every product is proved one at a
	/// time below, and the product list is pinned against the source tree so a
	/// ninth cannot go uncovered.
	@Test("no island product exports a bespoke @_expose")
	func noIslandProductExportsABespokeExpose() throws {
		let canonical = Self.canonicalExports
		let sources = Self.swiftSources(under: "Sources")
		var all: Set<String> = []
		for path in sources {
			all.formUnion(Self.exposedNames(in: try Self.source(path)))
		}
		let bespoke = all.subtracting(canonical)
		#expect(
			bespoke.isEmpty,
			"bespoke @_expose names outside the canonical sets: \(bespoke.sorted()) — no island product may add one"
		)
		// every island product adds none, read out of its own target's sources.
		let directories = try FileManager.default
			.contentsOfDirectory(atPath: Self.packageRoot.appendingPathComponent("Sources").path)
			.filter { $0.hasSuffix("Island") }
			.sorted()
		#expect(
			directories == Self.islandProducts,
			"the island product list drifted from Sources/: \(directories)"
		)
		for product in Self.islandProducts {
			var names: Set<String> = []
			for path in sources where path.hasPrefix("Sources/\(product)/") {
				names.formUnion(Self.exposedNames(in: try Self.source(path)))
			}
			#expect(
				Self.customExports(productExposed: names, canonical: canonical).isEmpty,
				"\(product) adds a bespoke @_expose"
			)
			#expect(
				names.isSubset(of: canonical),
				"\(product) exports \(names.sorted()) — the canonical set is the whole surface"
			)
		}
		// the retired bespoke door is gone from the validate product, whose
		// entry is now the shared harness plus the whole-args door.
		let validate = try Self.source("Sources/WebUIValidateIsland/Main.swift")
		#expect(!validate.contains("@_expose"))
		#expect(validate.contains("IslandEntry.runArgs(ValidateIsland.self)"))
		#expect(
			!validate.contains("capabilities: ClientCapabilities"),
			"the validate product must stay grant-less — it declares no host door"
		)
		// the four per-app doors are gone, not renamed.
		for retired in ["webui_editor_call", "webui_sheet_call", "webui_worker_pump", "webui_worker_result"] {
			#expect(!all.contains(retired), "\(retired) is a retired per-app export")
		}
		// the predicate the plugin runs is also fed a fake export list, because
		// no product carries one now.
		#expect(Self.customExports(productExposed: ["webui_editor_call"], canonical: canonical) == ["webui_editor_call"])
		#expect(Self.customExports(productExposed: canonical, canonical: canonical).isEmpty)
		#expect(Self.customExports(productExposed: ["memory", "_start"], canonical: canonical).isEmpty)
		// and the plugin carries exactly this rule.
		let plugin = try Self.source("Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift")
		#expect(plugin.contains("static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String]"))
		#expect(plugin.contains("a capability island may not add a per-app @_expose"))
		#expect(plugin.contains("if !capabilities.isEmpty {"))
	}

	// MARK: - source access

	/// the eight island products, sorted — every target under `Sources/` whose
	/// directory name ends in `Island`. the export charter covers exactly this
	/// list, and pins the list against the tree.
	private static let islandProducts = [
		"WebUICanvaWorkspaceIsland", "WebUIChartIsland", "WebUICounterIsland",
		"WebUIEditorIsland", "WebUISignatureIsland", "WebUIValidateIsland",
		"WebUIWidthProbeIsland", "WebUIWorkspacesIsland",
	]

	/// the canonical export sets, as the sources declare them.
	private static var canonicalExports: Set<String> {
		let wire: Set<String> = [
			"webui_input_ptr", "webui_frame_ptr", "webui_frame_len", "webui_render_region",
			"webui_dispatch_event",
		]
		let abi: Set<String> = [
			"webui_alloc", "webui_free", "webui_boot", "webui_frame", "webui_event",
			"webui_pump", "webui_alloc_table", "webui_worker_exec",
		]
		// the bundle-only export (`IslandEntry.run(Bundle)`): declared in
		// `WebUIClientRuntime` under `#if WEBUI_BUNDLE`, absent from every plain
		// island artifact — canonical, not bespoke.
		let bundle: Set<String> = ["webui_bundle_info"]
		return wire.union(abi).union(bundle)
	}

	/// the plugin's `customExports` predicate: a product's names beyond the
	/// canonical set, minus the wasm/wasi baseline.
	private static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String] {
		productExposed.subtracting(canonical).subtracting(["memory", "_start"]).sorted()
	}

	/// a source read: the split monoliths (`WebUIIslandPlugin.swift`, `WebUIBudgetPlugin.swift`,
	/// `Assets.swift`, `KernelFreeze.swift`) are now `Name.swift` plus `Name+*.swift` siblings,
	/// so a monolith path returns its whole group in sorted filename order joined with a
	/// newline. every other path reads one file.
	private static func source(_ path: String) throws -> String {
		let url = packageRoot.appendingPathComponent(path)
		let dir = url.deletingLastPathComponent()
		let base = url.deletingPathExtension().lastPathComponent
		let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
		let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
		if group.count > 1 {
			return try group
				.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
				.joined(separator: "\n")
		}
		return try String(contentsOf: url, encoding: .utf8)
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

	/// the first backticked `webui_<ns>.<call>` token on a doc-comment line.
	private static func hostcallInDocLine(_ line: String) -> String? {
		guard let open = line.firstIndex(of: "`"),
		      let close = line[line.index(after: open)...].firstIndex(of: "`")
		else { return nil }
		let token = String(line[line.index(after: open)..<close])
		let parts = token.split(separator: ".")
		guard parts.count == 2, parts[0].hasPrefix("webui_") else { return nil }
		return token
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

	/// one `name: value` member of a JS object literal, with the span its value
	/// occupies in the character array.
	private struct TableEntry {
		let name: String
		let valueStart: Int
		let valueEnd: Int
	}

	/// every immediate `key:value` member of the object literal whose `{` is at
	/// `open` and whose matching `}` is at `close` (exclusive of `close`).
	///
	/// WA-04 minifies the client fragment, so the table is one line and the old
	/// indentation-based reader found nothing. brace depth carries the structure
	/// instead: a value is skipped over (nested braces/parens/brackets and
	/// quoted strings included) up to the next top-level comma.
	private static func tableEntries(in chars: [Character], open: Int, close: Int) -> [TableEntry] {
		var result: [TableEntry] = []
		var index = open + 1
		while index < close {
			while index < close, chars[index] == "," || chars[index].isWhitespace { index += 1 }
			guard index < close else { break }
			var keyEnd = index
			while keyEnd < close, isIdentifierChar(chars[keyEnd]) { keyEnd += 1 }
			guard keyEnd > index, keyEnd < close, chars[keyEnd] == ":" else {
				guard let next = valueEnd(in: chars, from: index, limit: close) else { break }
				index = max(next, index + 1)
				continue
			}
			let name = String(chars[index..<keyEnd])
			let valueStart = keyEnd + 1
			guard let end = valueEnd(in: chars, from: valueStart, limit: close), end > index else { break }
			result.append(TableEntry(name: name, valueStart: valueStart, valueEnd: end))
			index = end
		}
		return result
	}

	/// the index of the top-level `,` or the object's closing `}` at/after
	/// `start`, skipping quoted strings and nested `{}`/`()`/`[]` groups.
	private static func valueEnd(in chars: [Character], from start: Int, limit: Int) -> Int? {
		var index = start
		var depth = 0
		var quote: Character?
		while index < limit {
			let c = chars[index]
			if let active = quote {
				if c == "\\" { index += 2; continue }
				if c == active { quote = nil }
			} else if c == "'" || c == "\"" || c == "`" {
				quote = c
			} else if c == "{" || c == "(" || c == "[" {
				depth += 1
			} else if c == "}" || c == ")" || c == "]" {
				if depth == 0 { return index }
				depth -= 1
			} else if c == "," && depth == 0 {
				return index
			}
			index += 1
		}
		return limit
	}

	/// the index just past the `}` that closes the `{` at `open`, skipping
	/// quoted strings so a brace inside a literal cannot unbalance the count.
	private static func matchingBrace(in chars: [Character], open: Int) -> Int? {
		var depth = 0
		var index = open
		var quote: Character?
		while index < chars.count {
			let c = chars[index]
			if let active = quote {
				if c == "\\" { index += 2; continue }
				if c == active { quote = nil }
			} else if c == "'" || c == "\"" || c == "`" {
				quote = c
			} else if c == "{" {
				depth += 1
			} else if c == "}" {
				depth -= 1
				if depth == 0 { return index + 1 }
			}
			index += 1
		}
		return nil
	}

	private static func isIdentifierChar(_ c: Character) -> Bool {
		c.isLetter || c.isNumber || c == "_" || c == "$"
	}

	/// the `islandHostImports` table: module name → its `(name, value prefix)`
	/// entries, read structurally from the (minified) islands client module.
	private static func hostImportTable(in source: String) -> [(module: String, entries: [(name: String, value: String)])]? {
		guard let start = source.range(of: "function islandHostImports("),
		      let body = source.range(of: "return{", range: start.upperBound..<source.endIndex)
		else { return nil }
		let chars = Array(source[body.lowerBound...])
		// "return{" — the object's `{` is index 6
		let open = 6
		guard let close = matchingBrace(in: chars, open: open) else { return nil }
		var modules: [(module: String, entries: [(name: String, value: String)])] = []
		for member in tableEntries(in: chars, open: open, close: close - 1) {
			guard member.valueStart < member.valueEnd, chars[member.valueStart] == "{" else { continue }
			guard let moduleClose = matchingBrace(in: chars, open: member.valueStart) else { continue }
			let entries = tableEntries(in: chars, open: member.valueStart, close: moduleClose - 1).map { entry -> (name: String, value: String) in
				let prefixEnd = min(entry.valueStart + 16, entry.valueEnd)
				return (entry.name, String(chars[entry.valueStart..<prefixEnd]))
			}
			modules.append((member.name, entries))
		}
		return modules
	}

	/// every `module.name` the engine's `islandHostImports` table serves.
	///
	/// the table *is* the declaration (`islandHostImportNames` was deleted by
	/// N3c — a second list can only drift from the functions that answer).
	private static func declaredHostImports(in source: String) -> [String] {
		guard let table = hostImportTable(in: source) else { return [] }
		return table.flatMap { module in module.entries.map { module.module + "." + $0.name } }
	}

	/// whether `islandHostImports`' bucket for `qualified` defines that name as a
	/// function. the literal and the table can drift; this is what forbids it.
	private static func engineServesHostImport(_ qualified: String, in source: String) -> Bool {
		let parts = qualified.split(separator: ".")
		guard parts.count == 2, let table = hostImportTable(in: source) else { return false }
		guard let module = table.first(where: { $0.module == String(parts[0]) }),
		      let entry = module.entries.first(where: { $0.name == String(parts[1]) })
		else { return false }
		return entry.value.hasPrefix("function") || entry.value.hasPrefix("abiDoor(")
	}

	/// every `.js` file in `designer/assets`, sorted.
	private static func jsFiles() throws -> [String] {
		let directory = packageRoot.appendingPathComponent("designer/assets")
		return try FileManager.default
			.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
	}

	/// every `.swift` file under `root`, package-relative, sorted.
	private static func swiftSources(under root: String) -> [String] {
		let base = packageRoot.appendingPathComponent(root)
		guard let enumerator = FileManager.default.enumerator(atPath: base.path) else { return [] }
		var paths: [String] = []
		for case let path as String in enumerator where path.hasSuffix(".swift") {
			paths.append(root + "/" + path)
		}
		return paths.sorted()
	}

	/// brotli byte count for a file, or `nil` when the host has no compressor.
	private static func brotliSize(of path: String) async -> Int? {
		guard let result = try? await runProcess(
			executable: URL(fileURLWithPath: "/usr/bin/env"),
			arguments: ["brotli", "-q", "11", "-c", path]
		) else { return nil }
		guard result.code == 0, !result.out.isEmpty else { return nil }
		return result.out.count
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
