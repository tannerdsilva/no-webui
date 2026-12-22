import Foundation
import RAW_sha256
import Testing

// regression pins for the 8 shipped island artifacts (C0-C): each artifact's
// export surface, its import pairs, its data-section content hash and the
// libswiftUnicodeDataTables block the embedded stdlib drags in. the pins are
// checked-in Swift literals measured at the post-C2-A build (HEAD e137948) and
// re-pinned after WA-07/WA-08 (HEAD ff3bb1b): all 8 artifacts grew +32 B in
// data segment 2 (2,064 -> 2,096 B) from the new public WebUIWire types'
// metadata — code section and the unicode core unchanged; re-pinned again at
// S-B01 (host-only ColorToken/StyleDecl/CSSColor additions: byte sizes
// unchanged, data-section content hash moved with the source hashes). the
// artifact sha256 and data_content_sha256 are build-history dependent — a cold
// scratch rebuild of the same sources reproduces the size but not the digest
// (measured S-B01: 375,545 B at two different shas) — so they are re-pinned by
// scratch/repin/repin.py after every `wasm-island` rebuild. the
// machine-readable twin is <run>/metrics/c0c-pins.json.
//
// the artifact tests read `.build/out/Products/Release-webassembly-wasm32/`
// and are gated with `.enabled(if:)`: a fresh checkout without the built
// artifacts records a skip for every artifact case instead of a silent pass.
// `WEBUI_ANATOMY_ARTIFACT_DIR` overrides the root (used to verify the skip
// path without touching `.build`); `WEBUI_ANATOMY_SCRATCH_DIR` overrides the
// unstripped scratch root.
struct IslandAnatomyPinsTests {

	// MARK: - pin table

	struct ProductPin: Sendable, CustomTestStringConvertible {
		let product: String
		let bytes: Int
		let sha256: String
		let exports: [String]
		let imports: [String]
		let dataSectionBytes: Int
		let dataContentSHA256: String
		let unicodeBytes: Int
		let unicodeOffset: Int
		let unicodeSHA256: String
		let unicodeCoreSHA256: String
		let wireStringsBytes: Int

		var artifactFileName: String { product + ".wasm" }
		var testDescription: String { product }
	}

	/// the export shape a product's capability grant produces. mirror of
	/// `WebUIIslandPlugin.auditExports` / `abiSurface(for:)`: a static island
	/// (empty grant) exports the wire set; a capability island adds the ABI
	/// doors, and `webui_worker_exec` only when `.worker` is granted.
	enum ExportShape: Sendable {
		case wireOnly
		case abi
		case abiWorker
	}

	static let shapes: [String: ExportShape] = [
		"WebUIWidthProbeIsland": .wireOnly,
		"WebUIValidateIsland": .wireOnly,
		"WebUICounterIsland": .wireOnly,
		"WebUIChartIsland": .wireOnly,
		"WebUISignatureIsland": .abi,
		"WebUICanvaWorkspaceIsland": .abi,
		"WebUIEditorIsland": .abi,
		"WebUIWorkspacesIsland": .abiWorker,
	]

	/// mirror of `WebUIIslandPlugin.wireExports` (the five wire entry points).
	static let wireExports: Set<String> = [
		"webui_input_ptr", "webui_frame_ptr", "webui_frame_len",
		"webui_render_region", "webui_dispatch_event",
	]

	/// mirror of `WebUIIslandPlugin.abiExports`.
	static let abiExports: Set<String> = [
		"webui_alloc", "webui_free", "webui_boot", "webui_frame", "webui_event",
		"webui_pump", "webui_alloc_table", "webui_worker_exec",
	]

	/// wasm/wasi baseline exports, not source declarations.
	static let baselineExports: Set<String> = ["memory", "_start"]

	/// the four unicode-rich islands carry the extra contiguous scalar-props
	/// table tail (76,833 B instead of the 74,628 B core).
	static let unicodeRichProducts: Set<String> = [
		"WebUISignatureIsland", "WebUICanvaWorkspaceIsland",
		"WebUIWorkspacesIsland", "WebUIEditorIsland",
	]

	/// the shared libswiftUnicodeDataTables core digest (74,628 B).
	static let unicodeCoreSHA256 = "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99"
	static let unicodeCoreBytes = 74628
	static let unicodeRichBytes = 76833

	static func canonicalExports(for shape: ExportShape) -> [String] {
		var names = baselineExports.union(wireExports)
		switch shape {
		case .wireOnly:
			break
		case .abi:
			names.formUnion(abiExports.subtracting(["webui_worker_exec"]))
		case .abiWorker:
			names.formUnion(abiExports)
		}
		return names.sorted()
	}

	/// the host modules an island may import from: the wasi snapshot and the
	/// capability host seams. anything else is a new dependency creeping in
	/// (stdio, a stray host call) and fails the table check.
	static let allowedImportModules: Set<String> = [
		"wasi_snapshot_preview1", "webui_core", "webui_gfx", "webui_input",
		"webui_link", "webui_worker",
	]

	/// the symbols the embedded stdlib's `String ==`/`hash` path leaves
	/// behind — they reference the unicode normalization tables
	/// (`hasNormalizationBoundary`, `normalizedHash`, `_isScalarNFC`,
	/// `InternalNFC`, `stringCompareSlow`), so their presence in an
	/// unstripped artifact is the link-change tripwire for the table block.
	static let normalizationSymbolMarkers: [String] = [
		"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
		"$es14_isScalarNFCQCySbs7UnicodeO0B0V_s5UInt8VztF",
		"$es16_StringGutsSliceV15_normalizedHash4intoys6HasherVz_tF",
		"$es7UnicodeO12_InternalNFC",
		"$es18_stringCompareSlow",
	]

		static let pins: [ProductPin] = [
			ProductPin(
				product: "WebUICanvaWorkspaceIsland",
				bytes: 562216,
				sha256: "deee9b65d399ab37f21bcf078fa394f800f303319ddf31156b3066401177487a",
				exports: [
					"_start",
					"memory",
					"webui_alloc",
					"webui_alloc_table",
					"webui_boot",
					"webui_dispatch_event",
					"webui_event",
					"webui_frame",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_free",
					"webui_input_ptr",
					"webui_pump",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.clock_time_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.poll_oneoff",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
					"webui_core.now_ms",
					"webui_gfx.a11y_flush",
					"webui_gfx.surface_export",
					"webui_gfx.surface_flush",
					"webui_link.link_join",
					"webui_link.link_send",
					"webui_link.log_append",
					"webui_link.log_replay",
				],
				dataSectionBytes: 89646,
				dataContentSHA256: "12cd4ea95d6a051bf2fb6a6030a2f2e34d437ff3848b69a38e6da9639fa539c7",
				unicodeBytes: 76833,
				unicodeOffset: 7744,
				unicodeSHA256: "1e16476a0eb81b389c9ccb42b17e4359008e104da11dcfdd381827f1f015f7f4",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 7744
			),
			ProductPin(
				product: "WebUIChartIsland",
				bytes: 694676,
				sha256: "580f8d2def54b8fbb707e04340c53702a0ee501d6a15ba7362fa0bd3bbb9fb8d",
				exports: [
					"_start",
					"memory",
					"webui_dispatch_event",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_input_ptr",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
				],
				dataSectionBytes: 88769,
				dataContentSHA256: "d4e4beefa481b0ce6bd33dbb6f1c2637236445438c0c318bddfc31a30e0fb0ae",
				unicodeBytes: 74628,
				unicodeOffset: 8560,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 8560
			),
			ProductPin(
				product: "WebUICounterIsland",
				bytes: 400972,
				sha256: "d57298340d85757f832c090f6051b6cffc44111ac96a85a14fd2a042d3cc3661",
				exports: [
					"_start",
					"memory",
					"webui_dispatch_event",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_input_ptr",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
				],
				dataSectionBytes: 84257,
				dataContentSHA256: "859607b53fe3d78677556bb6c21e9f2853e27cb21befceb04b6220c3dedb8991",
				unicodeBytes: 74628,
				unicodeOffset: 5472,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5472
			),
			ProductPin(
				product: "WebUIEditorIsland",
				bytes: 697679,
				sha256: "338950e7414979f327d3a6ffdb9c79ca85a9e71fa837c07242691fffd23336c1",
				exports: [
					"_start",
					"memory",
					"webui_alloc",
					"webui_alloc_table",
					"webui_boot",
					"webui_dispatch_event",
					"webui_event",
					"webui_frame",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_free",
					"webui_input_ptr",
					"webui_pump",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.clock_time_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.poll_oneoff",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
					"webui_gfx.a11y_flush",
					"webui_gfx.surface_flush",
					"webui_input.clipboard_read",
					"webui_input.clipboard_write",
					"webui_input.ime_focus",
					"webui_input.ime_set_rect",
					"webui_input.keymap_register",
					"webui_link.link_join",
					"webui_link.link_send",
					"webui_link.log_append",
					"webui_link.log_replay",
				],
				dataSectionBytes: 92078,
				dataContentSHA256: "ef6482a31c8af6c8f3f8140825a103f31985fb876223741e360a8486dae0e326",
				unicodeBytes: 76833,
				unicodeOffset: 8656,
				unicodeSHA256: "3047d9747127e013a73713d2cb7b10aad858c0c18069690cf8879a9ae14e63c1",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 8656
			),
			ProductPin(
				product: "WebUISignatureIsland",
				bytes: 442465,
				sha256: "f157f1c45059f9b9bc182a13cbefc4f8e710784c45bf2b83aaa6d089e6758752",
				exports: [
					"_start",
					"memory",
					"webui_alloc",
					"webui_alloc_table",
					"webui_boot",
					"webui_dispatch_event",
					"webui_event",
					"webui_frame",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_free",
					"webui_input_ptr",
					"webui_pump",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.clock_time_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.poll_oneoff",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
					"webui_gfx.surface_export",
					"webui_gfx.surface_flush",
				],
				dataSectionBytes: 87310,
				dataContentSHA256: "f06165eefa94a6e54a1e534ec1ec99931871bafe141fb406ea57fbac356dc7d5",
				unicodeBytes: 76833,
				unicodeOffset: 6016,
				unicodeSHA256: "ef9ff95f7b98e4496915cc3a2eee38aa8a5a53e4519a0d646bd9f4dff7146546",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 6016
			),
			ProductPin(
				product: "WebUIValidateIsland",
				bytes: 397927,
				sha256: "240fa58115858f3a4a6433b2f581a073f33e0828ca7bc96863544af9fb3dd2e5",
				exports: [
					"_start",
					"memory",
					"webui_dispatch_event",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_input_ptr",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
				],
				dataSectionBytes: 84289,
				dataContentSHA256: "ab501452c2dfd798583d45fe74056266d55b6514363528f67e63c6b0c7ae4c6f",
				unicodeBytes: 74628,
				unicodeOffset: 5472,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5472
			),
			ProductPin(
				product: "WebUIWidthProbeIsland",
				bytes: 363946,
				sha256: "0206c84cdcc21901ef4634093aa7de580473b9b83d927d6a5befcd70516b5010",
				exports: [
					"_start",
					"memory",
					"webui_dispatch_event",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_input_ptr",
					"webui_render_region",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
				],
				dataSectionBytes: 83889,
				dataContentSHA256: "b851e9c2a8281d634f2740d66c54cb709dbdb02f74ac4a66fec74e99a6468abc",
				unicodeBytes: 74628,
				unicodeOffset: 5248,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5248
			),
			ProductPin(
				product: "WebUIWorkspacesIsland",
				bytes: 670272,
				sha256: "910de42f5afc8295e0ea2fc4cb6cdaade1135f0930671880dca43bd288f41652",
				exports: [
					"_start",
					"memory",
					"webui_alloc",
					"webui_alloc_table",
					"webui_boot",
					"webui_dispatch_event",
					"webui_event",
					"webui_frame",
					"webui_frame_len",
					"webui_frame_ptr",
					"webui_free",
					"webui_input_ptr",
					"webui_pump",
					"webui_render_region",
					"webui_worker_exec",
				],
				imports: [
					"wasi_snapshot_preview1.args_get",
					"wasi_snapshot_preview1.args_sizes_get",
					"wasi_snapshot_preview1.clock_time_get",
					"wasi_snapshot_preview1.fd_close",
					"wasi_snapshot_preview1.fd_fdstat_get",
					"wasi_snapshot_preview1.fd_seek",
					"wasi_snapshot_preview1.fd_write",
					"wasi_snapshot_preview1.poll_oneoff",
					"wasi_snapshot_preview1.proc_exit",
					"wasi_snapshot_preview1.random_get",
					"webui_gfx.a11y_flush",
					"webui_gfx.surface_flush",
					"webui_input.clipboard_read",
					"webui_input.clipboard_write",
					"webui_input.keymap_register",
					"webui_worker.worker_call",
				],
				dataSectionBytes: 91822,
				dataContentSHA256: "03fd68c0ddfd73939b6a21c96e4438d84607f3b47cb9e5b79a7a708f5a011147",
				unicodeBytes: 76833,
				unicodeOffset: 8768,
				unicodeSHA256: "8bf88a11b5ed89b06fc2b97bd3a5a2f6b866e783970dc34f0f89e985afc414e8",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 8768
			),
	]

	// MARK: - artifact roots and tooling

	static let artifactRelative = ".build/out/Products/Release-webassembly-wasm32"
	static let scratchRelative = ".build/wasm-island-scratch/swift-6.4.0-RELEASE_wasm-embedded"
	static let scratchRoots = ["plain", "abi", "abi-worker"]

	static var artifactDirectory: String {
		let override = ProcessInfo.processInfo.environment["WEBUI_ANATOMY_ARTIFACT_DIR"]
		return (override?.isEmpty == false) ? override! : artifactRelative
	}

	static var scratchDirectory: String {
		let override = ProcessInfo.processInfo.environment["WEBUI_ANATOMY_SCRATCH_DIR"]
		return (override?.isEmpty == false) ? override! : scratchRelative
	}

	static func artifactPath(for product: String) -> String {
		artifactDirectory + "/" + product + ".wasm"
	}

	static func unstrippedPath(for product: String) -> String? {
		for root in scratchRoots {
			let candidate = scratchDirectory + "/" + root
				+ "/out/Products/Release-webassembly-wasm32/" + product + ".wasm"
			if FileManager.default.fileExists(atPath: candidate) { return candidate }
		}
		return nil
	}

	static func presentUnstrippedProducts() -> [String] {
		pins.compactMap { unstrippedPath(for: $0.product) != nil ? $0.product : nil }
	}

	static var toolAvailable: Bool { toolURL() != nil }
	static let unavailableTool: Comment = "WebUITool not built — run `swift build` first"

	static func toolURL() -> URL? {
		let root = ".build/out/Products"
		if let entries = try? FileManager.default.contentsOfDirectory(atPath: root) {
			for dir in entries.sorted() {
				let candidate = root + "/" + dir + "/WebUITool"
				if FileManager.default.isExecutableFile(atPath: candidate) {
					return URL(fileURLWithPath: candidate)
				}
			}
		}
		for legacy in [".build/debug/WebUITool", ".build/release/WebUITool"] {
			if FileManager.default.isExecutableFile(atPath: legacy) {
				return URL(fileURLWithPath: legacy)
			}
		}
		return nil
	}

	/// every one of the 8 shipped artifacts exists under the (overridable)
	/// artifact root — the `.enabled(if:)` predicate for the artifact tests.
	static var artifactsAvailable: Bool {
		guard toolAvailable else { return false }
		for pin in pins {
			guard FileManager.default.fileExists(atPath: artifactPath(for: pin.product)) else { return false }
		}
		return true
	}
	static let noArtifacts: Comment = "shipped island artifacts not built under .build/out/Products/Release-webassembly-wasm32"

	/// llvm-nm resolves like the plugin's `llvmNM(swiftBin:)`.
	static func llvmNM() -> String? {
		let environment = ProcessInfo.processInfo.environment
		var candidates: [String] = []
		if let override = environment["WEBUI_LLVM_NM"], !override.isEmpty { candidates.append(override) }
		for probe in [("/usr/bin/which", ["llvm-nm"]), ("/usr/bin/xcrun", ["--find", "llvm-nm"])] {
			if let out = try? captureOutput(probe.0, probe.1) {
				let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmed.isEmpty { candidates.append(trimmed) }
			}
		}
		let toolchains = (environment["HOME"] ?? "") + "/Library/Developer/Toolchains"
		for entry in (try? FileManager.default.contentsOfDirectory(atPath: toolchains)) ?? [] {
			candidates.append(toolchains + "/" + entry + "/usr/bin/llvm-nm")
		}
		return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
	}

	static var unstrippedAvailable: Bool {
		toolAvailable && llvmNM() != nil && !presentUnstrippedProducts().isEmpty
	}
	static let noUnstripped: Comment = "unstripped scratch island artifacts not present"

	static func captureOutput(_ executable: String, _ arguments: [String]) throws -> String {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: executable)
		process.arguments = arguments
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return String(data: data, encoding: .utf8) ?? ""
	}

	static func runNM(_ nm: String, _ path: String) throws -> (status: Int32, out: String) {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: nm)
		process.arguments = ["--defined-only", path]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
	}

	// MARK: - helpers

	struct JSONObject {
		let raw: [String: Any]
		func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }
		func string(_ key: String) -> String? { raw[key] as? String }
		func bool(_ key: String) -> Bool? { raw[key] as? Bool }
		func object(_ key: String) -> JSONObject? { (raw[key] as? [String: Any]).map(JSONObject.init) }
		func array(_ key: String) -> [Any]? { raw[key] as? [Any] }
	}

	func runTool(_ arguments: [String]) throws -> (status: Int32, out: String) {
		let url = try #require(Self.toolURL(), "\(Self.unavailableTool)")
		let process = Process()
		process.executableURL = url
		process.arguments = ["wasm"] + arguments
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
	}

	func anatomy(_ path: String) throws -> JSONObject {
		let (status, out) = try runTool(["--anatomy", path, "--json"])
		#expect(status == 0, "anatomy failed for \(path): \(out)")
		let parsed = try JSONSerialization.jsonObject(with: Data(out.utf8))
		let object = try #require(parsed as? [String: Any])
		return JSONObject(raw: object)
	}

	static func sha256Hex(_ bytes: [UInt8]) -> String {
		var hasher = RAW_sha256.Hasher()
		bytes.withUnsafeBytes { hasher.update($0) }
		var digest = [UInt8](repeating: 0, count: 32)
		let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
			guard let base = buffer.baseAddress else { return false }
			do {
				try hasher.finish(into: base)
				return true
			} catch {
				return false
			}
		}
		guard finished else { return "" }
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	/// the data-section segment payloads of a wasm module as
	/// `(index, fileOffset, length)` — the minimal slice of the section grammar
	/// needed to hash the unicode block straight out of the artifact bytes
	/// instead of trusting the anatomy detector's word for it. handles the
	/// active (0), passive (1) and active-with-memidx (2) segment encodings.
	static func dataSegments(in fileBytes: [UInt8]) -> [(index: Int, offset: Int, length: Int)] {
		var cursor = 8  // magic + version
		func uleb() -> Int? {
			var result = 0
			var shift = 0
			while cursor < fileBytes.count {
				let byte = fileBytes[cursor]
				cursor += 1
				result |= Int(byte & 0x7f) << shift
				if byte & 0x80 == 0 { return result }
				shift += 7
				if shift > 63 { return nil }
			}
			return nil
		}
		func skipInitExpr() {
			// `0x41 <sleb> 0x0b` (i32.const + end); any other opcode falls back
			// to scanning for the end byte.
			guard cursor < fileBytes.count, fileBytes[cursor] == 0x41 else {
				while cursor < fileBytes.count, fileBytes[cursor] != 0x0b { cursor += 1 }
				if cursor < fileBytes.count { cursor += 1 }
				return
			}
			cursor += 1
			while cursor < fileBytes.count {
				let byte = fileBytes[cursor]
				cursor += 1
				if byte & 0x80 == 0 { break }
			}
			if cursor < fileBytes.count, fileBytes[cursor] == 0x0b { cursor += 1 }
		}
		while cursor < fileBytes.count {
			let id = fileBytes[cursor]
			cursor += 1
			guard let size = uleb() else { return [] }
			let payloadEnd = cursor + size
			if id != 11 {
				cursor = payloadEnd
				continue
			}
			guard let count = uleb() else { return [] }
			var segments: [(index: Int, offset: Int, length: Int)] = []
			for index in 0..<count {
				guard let flags = uleb() else { return [] }
				switch flags {
				case 0:
					skipInitExpr()
				case 1:
					break
				case 2:
					_ = uleb()
					skipInitExpr()
				default:
					return []
				}
				guard let length = uleb() else { return [] }
				segments.append((index, cursor, length))
				cursor += length
			}
			return segments
		}
		return []
	}

	// MARK: - pin-table invariants (run even without built artifacts)

	@Test("the pin table covers all 8 products with canonical export shapes")
	func pinTableIsCanonical() throws {
		#expect(Self.pins.count == 8)
		#expect(Set(Self.pins.map(\.product)).count == 8)
		#expect(Self.shapes.count == 8)
		for pin in Self.pins {
			let shape = try #require(Self.shapes[pin.product], "no export shape for \(pin.product)")
			let canonical = Self.canonicalExports(for: shape)
			#expect(pin.exports == canonical,
				"\(pin.product) pin exports drift from the canonical wire/ABI set: pin=\(pin.exports) canonical=\(canonical)")
			let expectedUnicodeBytes = Self.unicodeRichProducts.contains(pin.product)
				? Self.unicodeRichBytes : Self.unicodeCoreBytes
			#expect(pin.unicodeBytes == expectedUnicodeBytes,
				"\(pin.product) unicode pin \(pin.unicodeBytes) != expected \(expectedUnicodeBytes)")
			#expect(pin.unicodeCoreSHA256 == Self.unicodeCoreSHA256)
			#expect(pin.unicodeSHA256.count == 64)
			#expect(pin.dataContentSHA256.count == 64)
			#expect(pin.sha256.count == 64)
			#expect(pin.unicodeOffset == pin.wireStringsBytes,
				"\(pin.product) unicode offset should follow the wire-string rodata prefix")
			#expect(pin.exports == pin.exports.sorted(), "\(pin.product) export pins must be sorted")
			#expect(pin.imports == pin.imports.sorted(), "\(pin.product) import pins must be sorted")
			for entry in pin.imports {
				let module = entry.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
				#expect(Self.allowedImportModules.contains(module),
					"\(pin.product) pins an import from an unexpected module: \(entry)")
			}
		}
		for product in Self.pins.map(\.product) {
			#expect(Self.shapes[product] != nil, "no export shape pinned for \(product)")
		}
	}

	// MARK: - shipped artifact pins (skipped without the built artifacts)

	@Test("shipped artifact exports equal the pinned set",
	      .enabled(if: artifactsAvailable, noArtifacts),
	      arguments: pins)
	func shippedExportsMatchPins(pin: ProductPin) throws {
		let doc = try anatomy(Self.artifactPath(for: pin.product))
		let raw = try #require(doc.array("exports") as? [String],
			"\(pin.product) anatomy has no exports array")
		let measured = raw.sorted()
		let missing = Set(pin.exports).subtracting(Set(measured)).sorted()
		let extra = Set(measured).subtracting(Set(pin.exports)).sorted()
		#expect(missing.isEmpty,
			"\(pin.product) lost pinned exports: \(missing.joined(separator: ", "))")
		#expect(extra.isEmpty,
			"\(pin.product) gained undeclared exports: \(extra.joined(separator: ", "))")
		#expect(measured == pin.exports,
			"\(pin.product) export surface drifted: measured=\(measured) pinned=\(pin.exports)")
	}

	@Test("shipped artifact imports equal the pinned module.name pairs",
	      .enabled(if: artifactsAvailable, noArtifacts),
	      arguments: pins)
	func shippedImportsMatchPins(pin: ProductPin) throws {
		let doc = try anatomy(Self.artifactPath(for: pin.product))
		let raw = try #require(doc.array("imports") as? [String],
			"\(pin.product) anatomy has no imports array")
		let measured = raw.sorted()
		let missing = Set(pin.imports).subtracting(Set(measured)).sorted()
		let extra = Set(measured).subtracting(Set(pin.imports)).sorted()
		#expect(missing.isEmpty,
			"\(pin.product) lost pinned imports: \(missing.joined(separator: ", "))")
		#expect(extra.isEmpty,
			"\(pin.product) gained unexpected imports: \(extra.joined(separator: ", "))")
		#expect(measured == pin.imports,
			"\(pin.product) import surface drifted: measured=\(measured) pinned=\(pin.imports)")
	}

	@Test("shipped artifact data section and unicode block match the pins by content",
	      .enabled(if: artifactsAvailable, noArtifacts),
	      arguments: pins)
	func shippedUnicodeBlockMatchesPins(pin: ProductPin) throws {
		let path = Self.artifactPath(for: pin.product)
		let doc = try anatomy(path)
		#expect(doc.int("bytes") == pin.bytes, "\(pin.product) artifact byte size drifted")
		#expect(doc.string("sha256") == pin.sha256, "\(pin.product) artifact sha256 drifted")

		let data = try #require(doc.object("data"), "\(pin.product) anatomy has no data object")
		#expect(data.int("section_bytes") == pin.dataSectionBytes,
			"\(pin.product) data section size drifted")
		#expect(data.string("data_content_sha256") == pin.dataContentSHA256,
			"\(pin.product) data_content_sha256 drifted")
		#expect(data.int("unicode_data_bytes") == pin.unicodeBytes)
		#expect(data.int("wire_strings_bytes") == pin.wireStringsBytes)

		let unicode = try #require(data.object("unicode_block"),
			"\(pin.product) anatomy has no unicode_block")
		#expect(unicode.bool("found") == true, "\(pin.product) unicode block not detected")
		#expect(unicode.int("bytes") == pin.unicodeBytes,
			"\(pin.product) unicode block extent \(unicode.int("bytes") ?? -1) != pinned \(pin.unicodeBytes)")
		#expect(unicode.int("offset") == pin.unicodeOffset)
		#expect(unicode.int("core_bytes") == Self.unicodeCoreBytes)
		#expect(unicode.string("core_sha256") == pin.unicodeCoreSHA256)
		#expect(unicode.string("sha256") == pin.unicodeSHA256)

		// prove the block by its bytes, not by the detector's word: parse the
		// data section out of the raw artifact, slice the reported segment at
		// the reported block offset, and hash both the extent and the core.
		let segmentIndex = try #require(unicode.int("segment_index"),
			"\(pin.product) unicode_block has no segment_index")
		let fileBytes = Array(try Data(contentsOf: URL(fileURLWithPath: path)))
		#expect(fileBytes.count == pin.bytes)
		#expect(Self.sha256Hex(fileBytes) == pin.sha256)
		let segments = Self.dataSegments(in: fileBytes)
		let segment = try #require(segments.first { $0.index == segmentIndex },
			"\(pin.product) data segment \(segmentIndex) not found in the artifact bytes")
		#expect(pin.unicodeOffset + pin.unicodeBytes == segment.length,
			"\(pin.product) unicode extent \(pin.unicodeOffset + pin.unicodeBytes) != segment \(segmentIndex) length \(segment.length)")
		let blockStart = segment.offset + pin.unicodeOffset
		let blockEnd = blockStart + pin.unicodeBytes
		#expect(blockEnd <= segment.offset + segment.length,
			"\(pin.product) unicode extent runs past data segment \(segmentIndex)")
		if blockEnd <= fileBytes.count, blockStart <= blockEnd {
			let block = Array(fileBytes[blockStart..<blockEnd])
			let digest = Self.sha256Hex(block)
			#expect(digest == pin.unicodeSHA256,
				"\(pin.product) raw block sha256 \(digest) != pinned \(pin.unicodeSHA256)")
			let core = Array(block.prefix(Self.unicodeCoreBytes))
			let coreDigest = Self.sha256Hex(core)
			#expect(coreDigest == Self.unicodeCoreSHA256,
				"\(pin.product) unicode core sha256 \(coreDigest) != shared core \(Self.unicodeCoreSHA256)")
		}
	}

	// MARK: - unstripped artifact symbols (skipped without the scratch build)

	@Test("unstripped artifacts link the string-comparison normalization symbols",
	      .enabled(if: unstrippedAvailable, noUnstripped))
	func unstrippedNormalizationSymbolsLinked() throws {
		let nm = try #require(Self.llvmNM(), "llvm-nm not found")
		let present = Self.presentUnstrippedProducts()
		#expect(!present.isEmpty, "no unstripped scratch artifact present")
		var checked: [String] = []
		for product in present {
			let path = try #require(Self.unstrippedPath(for: product))
			let (status, listing) = try Self.runNM(nm, path)
			#expect(status == 0, "llvm-nm failed for \(product): \(listing)")
			for marker in Self.normalizationSymbolMarkers {
				#expect(listing.contains(marker),
					"\(product) unstripped artifact is missing normalization symbol \(marker)")
			}
			checked.append(product)
		}
		#expect(checked == present, "every present unstripped artifact must be checked")
	}
}
