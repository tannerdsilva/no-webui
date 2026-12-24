import Foundation
import Testing
import WebUI
import WebUIBuild

// pins for the WA-HR2 re-audit LOW findings: the per-channel island link sink
// cap (F1), the owner-aware mounted region scope (F2) and the worker rebuild
// timestamp + orphan temp cleanup (F3). the behavioural half lives in
// `designer/runtime-bounds-probe.mjs` (sink channels 9/10/11/12, worker rebuild
// + trim order) and `designer/dom-apply-scope-probe.mjs` (nested foreign
// regions, chromium + webkit); this suite pins the shipped bytes those probes
// drive.

@Suite("island scope and caps")
struct IslandScopeCapPinsTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
	}

	@Test("islandLinkSink caps channel 9 at 1 MiB and local 10/11/12 only at the ceiling")
	func islandLinkSinkPerChannelCap() throws {
		let islands = try Self.read("designer/assets/engine/features/islands.js")
		let sink = try Self.functionBody(named: "islandLinkSink", in: islands)
		#expect(sink.contains("var cap = channel === 9 ? ISLAND_INBOUND_BINARY_CAP : ISLAND_MEMORY_CEILING;"),
		        "the 1 MiB inbound cap must apply to channel 9 only: \(sink)")
		#expect(sink.contains("if (payload.length > cap) { return 0; }"), "the sink must refuse past the per-channel cap")
		#expect(!sink.contains("payload.length > ISLAND_INBOUND_BINARY_CAP || payload.length > ISLAND_MEMORY_CEILING"),
		        "the over-broad combined 1 MiB check must not return")
		#expect(sink.components(separatedBy: "islandOverCeiling(mod)").count - 1 == 3,
		        "the ceiling check must run before webui_alloc, after the copy and again after the event on every channel: \(sink)")
		let ceiling = try #require(sink.range(of: "islandOverCeiling(mod)"))
		let alloc = try #require(sink.range(of: "'webui_alloc'"))
		#expect(ceiling.lowerBound < alloc.lowerBound, "the ceiling check must precede webui_alloc")
	}

	@Test("islandRegionRoots scopes only mounted regions")
	func islandRegionRootsMountedOnly() throws {
		let islands = try Self.read("designer/assets/engine/features/islands.js")
		let roots = try Self.functionBody(named: "islandRegionRoots", in: islands)
		let mounted = roots.components(separatedBy: "getAttribute('data-webui-island-state') === 'mounted'").count - 1
		#expect(mounted == 2, "both the kernel-regions branch and the name branch must require mounted: \(roots)")
		#expect(roots.contains("region.isConnected"), "a kernel region must still be connected")
	}

	@Test("scopeAllows refuses a nested [data-webui-island] region that is not in scope")
	func scopeAllowsRefusesForeignNestedRegions() throws {
		let kernel = WebUIAssets.kernel
		let allows = try Self.functionBody(named: "scopeAllows", in: kernel)
		#expect(allows.contains("closest('[data-webui-island]')"), "scopeAllows must consult the nearest island region: \(allows)")
		#expect(allows.contains("if (!owned) { return false; }") || allows.contains("if(!owned){return false;}"),
		        "an unowned nearest region must refuse the element: \(allows)")
		let region = try #require(allows.range(of: "closest('[data-webui-island]')"))
		let contains = try #require(allows.range(of: "root.contains"))
		#expect(region.lowerBound < contains.lowerBound, "the region-ownership check must run before the containment walk")
		let partial = try Self.read("designer/assets/webui-kernel.js")
		let raw = try Self.functionBody(named: "scopeAllows", in: partial)
		#expect(raw.contains("closest('[data-webui-island]')"), "the kernel source must carry the nested-region refusal too")
		#expect(raw.contains("if (!owned) { return false; }"), "the kernel source must refuse an unowned nearest region")
	}

	@Test("the worker rebuild takes `at` from file.lastModified and deletes orphan .bin.tmp files")
	func workerRebuildUsesLastModifiedAndReclaimsTemp() throws {
		let worker = try Self.read("designer/assets/webui-worker.js")
		let rebuild = try Self.functionBody(named: "rebuild", in: worker)
		#expect(rebuild.contains("file.lastModified"), "rebuild must stamp `at` from file.lastModified: \(rebuild)")
		#expect(!rebuild.contains("at: ++clock"), "rebuild must not stamp iteration order")
		#expect(rebuild.contains("'.bin.tmp'") && rebuild.contains("removeEntry(name)"), "rebuild must delete orphan temp files")
		let put = try Self.functionBody(named: "put", in: worker)
		#expect(put.contains("root.removeEntry(path(id) + '.tmp')"), "a failed temp write must remove its own temp file")
		// the temp→target move is cross-engine: WebKit 26.5's
		// FileSystemFileHandle.move only accepts the two-argument form
		// move(destinationDirectory, newName), so the rename prefers the two-arg
		// call when the handle takes it and retries it after a one-arg refusal.
		let rename = try Self.functionBody(named: "renameTemp", in: worker)
		#expect(rename.contains("file.move.length >= 2"), "the rename must prefer the two-argument move: \(rename)")
		#expect(rename.contains("file.move(root, target)") && rename.contains("file.move(target)"),
		        "the rename must issue both move signatures")
		#expect(rename.contains("'TypeError'") && rename.contains("'NotSupportedError'"),
		        "a refused one-argument move must fall back to the two-argument form: \(rename)")
		let served = WebUIAssets.worker
		#expect(served.contains("lastModified"), "the served worker lost the lastModified rebuild stamp")
		#expect(served.contains(".bin.tmp"), "the served worker lost the orphan temp cleanup")
	}

	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw PinError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw PinError.missing("the body of `\(name)`")
		}
		var depth = 0
		var quote: Character?
		var index = open
		while index < source.endIndex {
			let character = source[index]
			if let active = quote {
				if character == "\\" {
					index = source.index(after: index)
					if index < source.endIndex { index = source.index(after: index) }
					continue
				}
				if character == active { quote = nil }
			} else if character == "\"" || character == "'" || character == "`" {
				quote = character
			} else if character == "{" {
				depth += 1
			} else if character == "}" {
				depth -= 1
				if depth == 0 { return String(source[source.index(after: declaration.upperBound)...index]) }
			}
			index = source.index(after: index)
		}
		throw PinError.missing("the closing brace of `\(name)`")
	}

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
			case .missing(let what): return "the source is missing \(what)"
			}
		}
	}
}
