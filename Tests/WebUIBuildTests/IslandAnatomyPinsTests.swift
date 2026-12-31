import Foundation
import RAW_sha256
import Testing
import WebUIBuild

// regression pins for the 9 shipped island/bundle artifacts (C0-C): each artifact's
// export surface, its import pairs, its memory limits (min 4 / max 1024 pages —
// the 64 MiB wasm-ld memory maximum), its data-section content hash and the
// libswiftUnicodeDataTables block the embedded stdlib drags in. the pins are
// checked-in Swift literals measured at the post-C2-A build (HEAD e137948) and
// re-pinned after WA-07/WA-08 (HEAD ff3bb1b): all 8 artifacts grew +32 B in
// data segment 2 (2,064 -> 2,096 B) from the new public WebUIWire types'
// metadata — code section and the unicode core unchanged; re-pinned again at
// S-B01 (host-only ColorToken/StyleDecl/CSSColor additions: byte sizes
// unchanged, data-section content hash moved with the source hashes); re-pinned
// at C4-K-fix (the public WebUIWire `FeatureChannel` struct added +16 B to
// every island's data section — the type's metadata survives dead-stripping;
// exports, imports and the unicode block are unchanged). the
// artifact sha256 and data_content_sha256 are build-history dependent — a cold
// scratch rebuild of the same sources reproduces the size but not the digest
// (measured S-B01: 375,545 B at two different shas) — so they are re-pinned by
// scratch/repin/repin.py after every `wasm-island` rebuild. the
// machine-readable twin is <run>/metrics/c0c-pins.json. re-pinned at C5-C-fix
// after the typed IslandBundleBuilder arms / typed IslandMember inits landed in
// WebUIClientRuntime: all 8 artifacts keep their bytes, exports, imports, data
// section size and unicode block; only the artifact sha256 and
// data_content_sha256 moved on the rebuild. re-pinned at WA-11b (round 2): the
// generated `WebUIWire` client-feature vocabulary gained `ClientAttribute.popover`
// (`data-popover` moved into `designer/assets/client-features.txt`'s core row),
// which the wire leaf compiles into every island — all 8 artifacts keep their
// byte sizes, exports, imports, data-section size and unicode block; only
// sha256 and data_content_sha256 moved on the rebuild.
// re-pinned at WA-HR2-fix: the allocator cap (MemoryAllocator.maxBytes), the
// DOMApply name validation and the wasm-ld `--max-memory=67108864` link changed
// every artifact (canva/editor/signature/workspaces +79 B, chart/counter/
// validate/width-probe +2 B, smoke bundle +1,781 B) and every artifact now
// declares a 1024-page (64 MiB) memory maximum, pinned as memoryMinPages 4 /
// memoryMaxPages 1024. the smoke bundle (the 9th artifact) joined the pin table
// with its own ProductPin.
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
		let memoryMinPages: Int
		let memoryMaxPages: Int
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
	/// doors, `webui_worker_exec` only when `.worker` is granted, and a bundle
	/// adds the ABI surface of its union grant plus `webui_bundle_info`.
	enum ExportShape: Sendable {
		case wireOnly
		case abi
		case abiWorker
		case bundle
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
		"WebUISmokeBundle": .bundle,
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

	/// mirror of `WebUIIslandPlugin.bundleExports`.
	static let bundleExports: Set<String> = ["webui_bundle_info"]

	/// the wasm/wasi baseline exports, not source declarations.
	static let baselineExports: Set<String> = ["memory", "_start"]

	/// the four unicode-rich islands (plus the smoke bundle) carry the extra
	/// contiguous scalar-props table tail (76,833 B instead of the 74,628 B core).
	static let unicodeRichProducts: Set<String> = [
		"WebUISignatureIsland", "WebUICanvaWorkspaceIsland",
		"WebUIWorkspacesIsland", "WebUIEditorIsland", "WebUISmokeBundle",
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
		case .bundle:
			names.formUnion(abiExports.subtracting(["webui_worker_exec"]))
			names.formUnion(bundleExports)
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

	/// `WebUIWidthProbeIsland` is the minimal wire-only probe: it runs no non-ASCII
	/// `String ==`/hash, so the linker dead-strips `_isScalarNFC` and `normalizedHash`
	/// from its unstripped artifact. it still links the shared normalization core, so the
	/// unicode-table tripwire holds with these three markers (measured at the post-B2
	/// scratch build — the other eight artifacts carry all five).
	static let probeNormalizationSymbolMarkers: [String] = [
		"$eSRss5UInt8VRszlE24hasNormalizationBoundary6beforeSbSi_tF",
		"$es7UnicodeO12_InternalNFC",
		"$es18_stringCompareSlow",
	]

	/// the markers an unstripped product's artifact must link.
	static func expectedNormalizationSymbolMarkers(for product: String) -> [String] {
		product == "WebUIWidthProbeIsland" ? probeNormalizationSymbolMarkers : normalizationSymbolMarkers
	}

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
				bytes: 517683,
				sha256: "ed9732a4e44d01f3cf5ba284daee10c674b559fec29df05193c5d341241f92cd",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 90174,
				dataContentSHA256: "c9192315795b660ba14b17abda24fff71af509453bd076af48eef6e1715731e3",
				unicodeBytes: 76833,
				unicodeOffset: 8192,
				unicodeSHA256: "3c3977fec0072d09a3a63cae160032c5086ff4f24422dc83d5dcdf184ac91f23",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 8192
			),
			ProductPin(
				product: "WebUIChartIsland",
				bytes: 663773,
				sha256: "b104b549309869950a6da33e944947cddf82854935ce379feb46e40062054166",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 89265,
				dataContentSHA256: "febc32293358424eb00dba01cd670507b95a88e9ae37f4e5cdbd3d1b4af5262e",
				unicodeBytes: 74628,
				unicodeOffset: 8928,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 8928
			),
			ProductPin(
				product: "WebUICounterIsland",
				bytes: 352895,
				sha256: "cbd59a204a53053ca123310b82c1d01fd45eb77115e9946260362a0f6b123e44",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 84657,
				dataContentSHA256: "d623a8c29695d2e8877a4061196a5ec2215a908a1894a30cb4ff7e297ea53284",
				unicodeBytes: 74628,
				unicodeOffset: 5872,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5872
			),
			ProductPin(
				product: "WebUIEditorIsland",
				bytes: 653794,
				sha256: "5e4d8d0c5cc7b4fd99212e3699d7cb0b1d1537bcc876924278274f010512c8b9",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 92542,
				dataContentSHA256: "3b82a2e359cd1211ee292fd74e1f52f9ef5b417be153eef3cab7fa559f6ee324",
				unicodeBytes: 76833,
				unicodeOffset: 9040,
				unicodeSHA256: "570e02d7cc14fc2b35e987b2153dd5edd3bf3fb34057d74c7ea6d577474a6053",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 9040
			),
			ProductPin(
				product: "WebUISignatureIsland",
				bytes: 400150,
				sha256: "7e75fbaaad8b1017532fe193d649d84b58a12006559b72176e2fede9f3e7653c",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 87774,
				dataContentSHA256: "36bdea2ff2a564d149f186d124035101d5605c5da5aefc54601c6ef050d5c694",
				unicodeBytes: 76833,
				unicodeOffset: 6464,
				unicodeSHA256: "2ed9731465cddf9836f826fac797d590f7d62c0813f5799d4c1731f19405c41c",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 6464
			),
			ProductPin(
				product: "WebUISmokeBundle",
				bytes: 475501,
				sha256: "10cfc2ac3d020ab4531b78dfb93b22c9c502bd70fff2963ec8a1614676af761d",
				exports: [
					"_start",
					"memory",
					"webui_alloc",
					"webui_alloc_table",
					"webui_boot",
					"webui_bundle_info",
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
					"webui_core.dom_apply",
				],
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 88510,
				dataContentSHA256: "fd6e4ae7f60112880cde803c81ac6e317fae66a778bd58e81ba2ef6160bb26ca",
				unicodeBytes: 76833,
				unicodeOffset: 6912,
				unicodeSHA256: "2d36c51326019e9670a3ab6f84643f8f6d2cc1c470602080589811701ac85905",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 6912
			),
			ProductPin(
				product: "WebUIValidateIsland",
				bytes: 353496,
				sha256: "2c5a584661c6bdf6c978f5fda2680f0f59322be28ff48b863dbbde4d81463584",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 84753,
				dataContentSHA256: "a40dfac9291d8cd5021c5f464f8b88859d6d56ffdef470e02358d92176b4f74e",
				unicodeBytes: 74628,
				unicodeOffset: 5904,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5904
			),
			ProductPin(
				product: "WebUIWidthProbeIsland",
				bytes: 310907,
				sha256: "3b66f54d57662d8cc38ea1277eca8252efb2502041ffc560f1e6d2aa20a1d4de",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 84225,
				dataContentSHA256: "6e346589a2f4cfe6a45a7e7fe6bdb8799514a35b27dd2cb7c1f9f1c3b8c4cf97",
				unicodeBytes: 74628,
				unicodeOffset: 5664,
				unicodeSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 5664
			),
			ProductPin(
				product: "WebUIWorkspacesIsland",
				bytes: 618135,
				sha256: "df7a0cfb1a5de9e20cfec3865efa7d766f7bf6b72f9503168860f70c45392f3a",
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
				memoryMinPages: 4,
				memoryMaxPages: 1024,
				dataSectionBytes: 92302,
				dataContentSHA256: "a150e23fffb460b7e0bc2c554ad588e33c32adfb8103ad09fdf323730e60d503",
				unicodeBytes: 76833,
				unicodeOffset: 9216,
				unicodeSHA256: "064f54060b1b7fa5e62aaa10e71756b156c20ed781f7704de0881857ac935ae1",
				unicodeCoreSHA256: "c4de83e4dc65bd28bb8a044f86aae57baa2369a1a652ca574bdbbbee95554b99",
				wireStringsBytes: 9216
			),
	]

	// MARK: - artifact roots and tooling

	static let artifactRelative = ".build/out/Products/Release-webassembly-wasm32"
	static let scratchRelative = ".build/wasm-island-scratch/swift-6.4.0-RELEASE_wasm-embedded"
	static let scratchRoots = ["plain", "abi", "abi-worker", "bundle"]

	/// the plugin builds each sdk under `.build/wasm-island-scratch/<sdk>-wasm-embedded`, and the
	/// sdk id moves with the toolchain (6.4.0 -> 6.4.4), so read the newest sdk directory that
	/// actually carries a shape build root instead of pinning one name.
	static var discoveredScratchRelative: String? {
		let root = ".build/wasm-island-scratch"
		let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
		let sdks = entries
			.filter { $0.hasPrefix("swift-") && $0.hasSuffix("_wasm-embedded") }
			.sorted(by: >)
		for sdk in sdks {
			for shape in scratchRoots {
				let products = "\(root)/\(sdk)/\(shape)/out/Products/Release-webassembly-wasm32"
				if FileManager.default.fileExists(atPath: products) { return "\(root)/\(sdk)" }
			}
		}
		return nil
	}

	static var artifactDirectory: String {
		let override = ProcessInfo.processInfo.environment["WEBUI_ANATOMY_ARTIFACT_DIR"]
		return (override?.isEmpty == false) ? override! : artifactRelative
	}

	static var scratchDirectory: String {
		let override = ProcessInfo.processInfo.environment["WEBUI_ANATOMY_SCRATCH_DIR"]
		if let override, !override.isEmpty { return override }
		return discoveredScratchRelative ?? scratchRelative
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

	static var toolAvailable: Bool { strictTestGuard(toolURL() != nil) }
	static let unavailableTool: Comment = strictGuardNote("WebUITool not built — run `swift build` first")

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

	/// every one of the 9 shipped artifacts exists under the (overridable)
	/// artifact root — the `.enabled(if:)` predicate for the artifact tests.
	static var artifactsAvailable: Bool { strictTestGuard(artifactsPresent) }
	static var artifactsPresent: Bool {
		guard toolURL() != nil else { return false }
		for pin in pins {
			guard FileManager.default.fileExists(atPath: artifactPath(for: pin.product)) else { return false }
		}
		return true
	}
	static let noArtifacts: Comment = strictGuardNote("shipped island artifacts not built under .build/out/Products/Release-webassembly-wasm32")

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
		strictTestGuard(toolURL() != nil && llvmNM() != nil && !presentUnstrippedProducts().isEmpty)
	}
	static let noUnstripped: Comment = strictGuardNote("unstripped scratch island artifacts not present")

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

	@Test("the pin table covers all 9 products with canonical export shapes and a 64 MiB memory maximum")
	func pinTableIsCanonical() throws {
		#expect(Self.pins.count == 9)
		#expect(Set(Self.pins.map(\.product)).count == 9)
		#expect(Self.shapes.count == 9)
		for pin in Self.pins {
			let shape = try #require(Self.shapes[pin.product], "no export shape for \(pin.product)")
			let canonical = Self.canonicalExports(for: shape)
			#expect(pin.exports == canonical,
				"\(pin.product) pin exports drift from the canonical wire/ABI set: pin=\(pin.exports) canonical=\(canonical)")
			let expectedUnicodeBytes = Self.unicodeRichProducts.contains(pin.product)
				? Self.unicodeRichBytes : Self.unicodeCoreBytes
			#expect(pin.unicodeBytes == expectedUnicodeBytes,
				"\(pin.product) unicode pin \(pin.unicodeBytes) != expected \(expectedUnicodeBytes)")
			#expect(pin.memoryMinPages == 4, "\(pin.product) memory minimum must be 4 pages")
			#expect(pin.memoryMaxPages == 1024, "\(pin.product) memory maximum must be 1024 pages (64 MiB)")
			#expect(pin.memoryMaxPages * 65536 == 67_108_864)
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

		let memory = try #require(doc.object("memory"), "\(pin.product) anatomy has no memory object")
		#expect(memory.int("count") == 1, "\(pin.product) must declare exactly one memory")
		#expect(memory.int("min_pages") == pin.memoryMinPages,
			"\(pin.product) memory min pages \(memory.int("min_pages") ?? -1) != pinned \(pin.memoryMinPages)")
		#expect(memory.int("max_pages") == pin.memoryMaxPages,
			"\(pin.product) memory max pages \(memory.int("max_pages") ?? -1) != pinned \(pin.memoryMaxPages)")
		#expect(memory.int("max_bytes") == pin.memoryMaxPages * 65536,
			"\(pin.product) memory max bytes must be the 64 MiB ceiling")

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
			for marker in Self.expectedNormalizationSymbolMarkers(for: product) {
				#expect(listing.contains(marker),
					"\(product) unstripped artifact is missing normalization symbol \(marker)")
			}
			checked.append(product)
		}
		#expect(checked == present, "every present unstripped artifact must be checked")
	}

	// MARK: - the vended framework island (designer/assets/islands/)

	static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}

	@Test("the vended chart island matches its manifest: schema 2, sizes, digests and the 670,500 B ceiling")
	func vendedChartIslandMatchesManifest() throws {
		let dir = Self.packageRoot.appendingPathComponent(IslandBudgetModel.vendedIslandsDirectory)
		let manifestURL = dir.appendingPathComponent("manifest.json")
		let root = try #require(
			try JSONSerialization.jsonObject(with: try Data(contentsOf: manifestURL)) as? [String: Any],
			"designer/assets/islands/manifest.json is missing or not a json object"
		)
		#expect(root["schema"] as? Int == 1)
		let entries = try #require(root["islands"] as? [[String: Any]])
		#expect(entries.count == 1)
		let entry = try #require(entries.first)
		#expect(entry["name"] as? String == "chart")
		#expect(entry["product"] as? String == "WebUIChartIsland")
		#expect(entry["schemaVersion"] as? Int == 2, "the vended chart artifact is the schema-2 contract")
		let rawBytes = try #require(entry["rawBytes"] as? Int)
		let gzipBytes = try #require(entry["gzipBytes"] as? Int)
		let rawSha = try #require(entry["rawSha256"] as? String)
		let gzipSha = try #require(entry["gzipSha256"] as? String)
		let pin = try #require(Self.pins.first { $0.product == "WebUIChartIsland" })
		#expect(pin.exports.count == 7, "the v2 chart island exports the 7-member wire surface")

		// the gzip twin on disk matches the record byte for byte.
		let gzData = try Data(contentsOf: dir.appendingPathComponent("webui-chart.wasm.gz"))
		let gz = [UInt8](gzData)
		#expect(gz.count == gzipBytes)
		#expect(Self.sha256Hex(gz) == gzipSha)

		// gunzipped, the raw bytes match the record, the pin and the ceiling.
		let inflated = try #require(gunzip(gzData), "webui-chart.wasm.gz does not gunzip")
		let raw = [UInt8](inflated)
		#expect(raw.count == rawBytes)
		#expect(Self.sha256Hex(raw) == rawSha)
		#expect(raw.count == pin.bytes, "the vended raw size drifted from the WebUIChartIsland pin")
		#expect(rawSha == pin.sha256, "the vended raw digest drifted from the WebUIChartIsland pin")
		#expect(raw.count <= IslandBudgetModel.vendedChartCeiling,
			"the vended chart artifact \(raw.count) B exceeds its \(IslandBudgetModel.vendedChartCeiling) B ceiling")
		#expect(IslandBudgetModel.vendedChartCeiling == IslandBudgetModel.artifactOverrides["WebUIChartIsland.wasm"])

		// when the fresh cross-build is on disk, the vended copy is its exact bytes.
		let fresh = Self.artifactPath(for: "WebUIChartIsland")
		if FileManager.default.fileExists(atPath: fresh) {
			let freshBytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: fresh)))
			#expect(
				Self.sha256Hex(freshBytes) == rawSha,
				"designer/assets/islands/webui-chart.wasm.gz drifted from \(fresh) — re-run `swift package --disable-sandbox plugin wasm-island --product WebUIChartIsland`"
			)
			#expect(freshBytes == raw, "the vended chart artifact is not the fresh WebUIChartIsland.wasm")
		}
	}
}
