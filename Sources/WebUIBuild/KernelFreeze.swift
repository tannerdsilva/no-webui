import Foundation

// MARK: - kernel freeze
//
// the hard ci freeze on the shipped javascript surfaces (wave-a journal §3.4). one
// checked-in manifest records, for every file the framework ships as javascript plus the
// passkeys asset, its role, whether it is frozen, its source sha-256 and bytes, its served
// (minified) sha-256 and bytes, the compressed sizes, and — for the frozen drivers — the
// export surface it must keep. it also pins the minifier it was measured with: the
// semantic `minifierVersion` (`jsmin/1`) plus `minifierSha256`, the sha-256 of the
// minifier source file (`minifierSourcePath`) — any change to that file, comments
// included, is a new minifier and needs the re-emit ceremony (schema 2).
// `verify` recomputes what it can from disk and refuses any drift; `emit` is the one
// writer (the `WEBUI_KERNEL_FREEZE_EMIT=1` ceremony).
//
// `routes` is the complete `/ui/*.js` route table the server answers: every route is
// declared, every route names a measured row basename, and every row that has its own
// route is covered. the seven feature shards are the exception with a reason: they are
// not individually routed — `ClientAssets` assembles them into a per-page
// content-addressed shard served by the `/__assets/client.<tag>.js` prefix route — so
// `Role.hasOwnRoute` is false for them and their bytes are frozen through the rows.
//
// the manifest is canonical json: sorted keys, two-space indent, rows sorted by path,
// export arrays sorted, one trailing newline. a re-emit that changes no bytes therefore
// produces no diff, and `verify` can prove the checked-in file is the canonical form — a
// hand-shuffled manifest is refused with the line that drifted.
//
// foundation is here for file reads and `URL`; the compression helpers (`gzip`, `brotli`)
// are this module's own (they shell out to the build host's `gzip -n -9` / `brotli -q 11`).
// the json reader and writer are local and byte-ordered — no `JSONSerialization`, whose
// key order is not stable.
//
// `state` is the manifest's own honesty flag: `placeholder` means the real kernel has not
// landed yet (WA-20), so only the schema, versions, duplicates, export map and canonical
// form are checked and the disk/aggregate/routes checks are skipped with a note. `measured`
// is the real freeze. a build must not fail against a placeholder; it must fail against a
// stale measured manifest.

public enum KernelFreeze {

	// MARK: - schema constants

	/// the checked-in manifest, relative to the repo root.
	public static let manifestPath = "designer/assets/engine/kernel-freeze.json"

	/// the only environment variable that unlocks the write path: `=1` writes, anything
	/// else (including unset) never rewrites the manifest.
	public static let emitEnvironmentKey = "WEBUI_KERNEL_FREEZE_EMIT"

	/// schema 2 added `minifierSha256` (WA-22); schema 1 is refused.
	public static let schemaVersion = 2

	/// bumped when exports, routes or wire ops change; a byte-only edit leaves it alone.
	public static let kernelVersion = "webui-kernel/1"

	/// the one javascript file outside `designer/assets/` that still ships: the passkeys
	/// asset. it is a manifest row so the unknown-file scan has one rule, not two.
	public static let passkeysPath = "Sources/WebUIAuth/Assets/passkeys.js"

	/// the minifier source the manifest hashes into `minifierSha256`. the whole file is
	/// hashed (not an extracted function): a one-line edit to the scanner or the emitter
	/// changes the digest, and so does a comment edit — re-emit after any change here.
	public static let minifierSourcePath = "Sources/WebUIBuild/JSMinify.swift"

	/// the client shard route the seven feature shards are served through: the build
	/// assembles the page's selected modules plus the installer into one content-addressed
	/// shard at this prefix (`AssetRoutes.swift`), so no `Role` path owns a `/ui/*.js`
	/// route of its own. `KernelFreezeTests` pins the prefix against the route source.
	public static let clientShardRoutePrefix = "/__assets/client."

	/// the aggregate ceilings, pinned in code rather than trusted from the manifest: a
	/// manifest that re-pins its own ceiling is refused, not obeyed.
	///
	/// measured 2026-12-23 (WA-22) over the 15 measured rows plus the 508/221/171 B
	/// installer overhead: served 298,457 B / gzip 83,273 B / brotli 73,203 B. re-pinned
	/// from 231,000 / 67,200 / 59,200 (the pre-role-fold placeholder ceilings, ~30%
	/// low) with the WA-HR3 L1 headroom policy: smallest hundred at or above
	/// `max(measured + 100, ceil(1% of measured))` -> 301,500 (+3,043) / 84,200 (+927) /
	/// 74,000 (+797). the budget's whole-js fold (299,289 B) is 832 B higher because it
	/// measures the seven feature modules inside their `ClientAssets` envelope; the
	/// freeze measures the bare shard files. `Documentation/KERNEL.md` records both.
	///
	/// re-measured 2026-12-24 (round 2): D-C5-fix (the kernel's shard-guard fallback
	/// stylesheet link) moved the fold +419 raw / +124 gz / +140 br to
	/// 298,876 / 83,397 / 73,343; D-C9-fix (the kernel's fallback-link hoist into
	/// document.head) moved it +946 raw / +200 gz / +187 br to the current fold
	/// 299,822 B / gzip 83,597 B / brotli 73,530 B. re-pinned with the same WA-HR3 L1
	/// policy: `headroomPin(299,822 / 83,597 / 73,530)` = 302,900 (+1,678) / 84,500
	/// (+603) / 74,300 (+470). `verify` refuses any aggregate ceiling that is not
	/// `headroomPin` of its measured fold (D-B5-4: equality, not an additive window)
	/// or that exceeds these code-pinned constants. the checked-in manifest is
	/// canonical data; this source comment is where its round-2 attribution lives.
	///
	/// re-measured 2026-12-26 (post-r2 remediation, R3-PIN): R4-K (constrained-tier
	/// view-transition guard, warnUnwiredControl exemptions, multi-event focus
	/// normalisation, upload.js sha256 forwarding) moved the fold +383 raw / +74 gz /
	/// +59 br to 300,205 / 83,671 / 73,589. re-pinned with the same WA-HR3 L1 policy:
	/// `headroomPin(300,205 / 83,671 / 73,589)` = 303,300 (+3,095) / 84,600 (+929) /
	/// 74,400 (+811).
	/// re-measured 2026-12-27 (14.1.0 API fit, G1-UPLOAD): M-F8's upload-shard
	/// custom-header forwarding (`data-upload-headers`) moved the fold +303 raw /
	/// +104 gz / +81 br to 300,508 / 83,775 / 73,670. re-pinned with the same
	/// WA-HR3 L1 policy: `headroomPin(300,508 / 83,775 / 73,670)` = 303,600 (+300)
	/// / 84,700 (+100) / 74,500 (+100).
	/// re-measured 2026-12-28 (14.1.1 ws scheme fix): the kernel's
	/// `createWSClient.connect` derives `wss://` from `location.protocol` on https
	/// and wraps `new WebSocket` in try/catch, moving the fold +121 raw / +39 gz /
	/// +23 br to 300,629 / 83,814 / 73,693. re-pinned with the same WA-HR3 L1
	/// policy: `headroomPin(300,629 / 83,814 / 73,693)` = 303,700 (+3,071) /
	/// 84,700 (+886) / 74,500 (+807).
	/// re-measured 2026-12-29 (14.2.0 ios resume): the kernel's
	/// `visibilitychange`/`pageshow` fast reconnect, 4 s resume-pong deadline and
	/// `reloadWhenServerReachable` (2 refused opens, 15 s cooldown) moved the fold
	/// +2,162 raw / +598 gz / +506 br to 302,791 / 84,412 / 74,199. re-pinned with
	/// the same WA-HR3 L1 policy: `headroomPin(302,791 / 84,412 / 74,199)` =
	/// 305,900 / 85,300 / 75,000.
	public static let ceilingBytes = 305_900
	public static let ceilingGzipBytes = 85_300
	public static let ceilingBrotliBytes = 75_000

	/// the WA-HR3 L1 headroom policy: the smallest hundred at or above
	/// `max(measured + 100, ceil(1% of measured))`. internal — the policy the
	/// aggregate ceilings are pinned to (D-B5-4); the public ceilings stay the
	/// constants above.
	static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	/// the shard installer's share of the js aggregate (§4.2), measured from
	/// `ClientAssets.assemble` for the three active modules (islands, extensions, upload):
	/// the installer text — 505 b — plus the three newline separators that join it to its
	/// fragments, so `sum(rows) + overhead` is the assembled shard's size. gzip/brotli are
	/// the compressed size of those 508 bytes (`gzip -n -9`, `brotli -q 11`).
	/// `KernelFreezeTests` re-derives the installer text from the `ClientAssets` formula
	/// and fails when this constant drifts. a module-set change re-pins it (no hash
	/// ceremony; the installer is not a row).
	public static let installerOverheadBytes = 508
	public static let installerOverheadGzipBytes = 221
	public static let installerOverheadBrotliBytes = 171

	/// the complete `/ui/*.js` route table: every url the framework serves javascript at,
	/// mapped to the measured row basename whose bytes answer it. aliases share the row's
	/// bytes; they never add to the aggregate. `/ui/passkeys.js` is the host-registered
	/// `WebUIAuth` asset (`PasskeyRuntime.scriptPath`), not an `AssetRoutes` row.
	/// `verify` refuses a missing route, an extra route, a route naming no measured row,
	/// and a routed row with no route.
	public static let routes: [String: String] = [
		"/ui/passkeys.js": "passkeys.js",
		"/ui/webui-abi-link.js": "webui-abi-link.js",
		"/ui/webui-abi-surface.js": "webui-abi-surface.js",
		"/ui/webui-anchor-fallback.js": "webui-anchor-fallback.js",
		"/ui/webui-dev-hud.js": "webui-dev-hud.js",
		"/ui/webui-engine.js": "webui-kernel.js",
		"/ui/webui-kernel.js": "webui-kernel.js",
		"/ui/webui-shell.js": "webui-shell.js",
		"/ui/webui-worker.js": "webui-worker.js",
	]

	// MARK: - the shipped set

	/// one row of the freeze set. the raw value is the manifest's `role` string, unique
	/// across rows; the case also pins the file's path, whether it is frozen and (for the
	/// frozen drivers) the export surface it must keep.
	public enum Role: String, CaseIterable, Sendable, Equatable {
		// frozen: hash + export surface + ceremony.
		case kernel = "kernel"
		case anchorFallback = "anchor-fallback"
		case surface = "surface"
		case link = "link"
		case worker = "worker"
		// ratcheted: still in the manifest and aggregate, but only its ceiling matters.
		case shell = "shell"
		case devHud = "dev-hud"
		case featureIslands = "feature-islands"
		case featureExtensions = "feature-extensions"
		case featureUpload = "feature-upload"
		// the four remaining live feature shards (WA-20 declared them: the
		// role set now names every `.js` under designer/assets/**, so a measured
		// verify no longer trips unknownFile on them).
		case featureA11yExt = "feature-a11y-ext"
		case featureDnd = "feature-dnd"
		case featureSelection = "feature-selection"
		case featureSplit = "feature-split"
		case passkeys = "passkeys"

		/// the file's path, relative to the repo root.
		public var path: String {
			switch self {
			case .kernel: return "designer/assets/webui-kernel.js"
			case .anchorFallback: return "designer/assets/webui-anchor-fallback.js"
			case .surface: return "designer/assets/webui-abi-surface.js"
			case .link: return "designer/assets/webui-abi-link.js"
			case .worker: return "designer/assets/webui-worker.js"
			case .shell: return "designer/assets/webui-shell.js"
			case .devHud: return "designer/assets/webui-dev-hud.js"
			case .featureIslands: return "designer/assets/engine/features/islands.js"
			case .featureExtensions: return "designer/assets/engine/features/extensions.js"
			case .featureUpload: return "designer/assets/engine/features/upload.js"
			case .featureA11yExt: return "designer/assets/engine/features/a11y-ext.js"
			case .featureDnd: return "designer/assets/engine/features/dnd.js"
			case .featureSelection: return "designer/assets/engine/features/selection.js"
			case .featureSplit: return "designer/assets/engine/features/split.js"
			case .passkeys: return KernelFreeze.passkeysPath
			}
		}

		/// the frozen drivers. their bytes and export surface cannot move without the
		/// ceremony; a ratcheted file only has to stay under its ceiling.
		public var isFrozen: Bool {
			switch self {
			case .kernel, .anchorFallback, .surface, .link, .worker: return true
			case .shell, .devHud, .featureIslands, .featureExtensions, .featureUpload,
			     .featureA11yExt, .featureDnd, .featureSelection, .featureSplit, .passkeys:
				return false
			}
		}

		/// whether the role owns a `/ui/*.js` route of its own in `KernelFreeze.routes`.
		/// the drivers, the shell, the dev hud and passkeys each answer one exact path;
		/// the seven feature shards do not — `ClientAssets` assembles them into the
		/// content-addressed `/__assets/client.<tag>.js` shard, so their bytes are
		/// frozen through the row, not through a route.
		public var hasOwnRoute: Bool {
			switch self {
			case .kernel, .anchorFallback, .surface, .link, .worker, .shell, .devHud, .passkeys:
				return true
			case .featureIslands, .featureExtensions, .featureUpload,
			     .featureA11yExt, .featureDnd, .featureSelection, .featureSplit:
				return false
			}
		}

		/// the global names a frozen driver must keep exporting (§3.4), sorted. a
		/// ratcheted file has no frozen export contract. the worker's surface is its
		/// message protocol with no globals, so its frozen export list is empty — a
		/// non-empty one (a leaked global) is a regression `verify` refuses.
		public var expectedExports: [String] {
			switch self {
			case .kernel:
				return [
					"WebUIEngine", "WebUIEngineExt", "WebUIEngineExtModules",
					"WebUIEngineHost", "WebUIEngineIslands", "ws_send_binary",
				]
			case .anchorFallback:
				return ["WebUIAnchorFallback"]
			case .surface:
				return ["WebUIABISurface", "WebUIEngineGfx"]
			case .link:
				return ["WebUIABILink"]
			case .worker:
				return []
			case .shell, .devHud, .featureIslands, .featureExtensions, .featureUpload,
			     .featureA11yExt, .featureDnd, .featureSelection, .featureSplit, .passkeys:
				return []
			}
		}
	}

	// MARK: - manifest model

	public enum State: String, Sendable, Equatable {
		/// schema-only: the measured kernel is not on disk yet.
		case placeholder
		/// the real freeze: every check runs.
		case measured
	}

	/// one file's row.
	public struct Row: Sendable, Equatable {
		public let path: String
		public let role: String
		public let frozen: Bool
		public let sourceSha256: String
		public let servedSha256: String
		public let sourceBytes: Int
		public let servedBytes: Int
		public let gzipBytes: Int
		public let brotliBytes: Int
		public let exports: [String]

		public init(
			path: String,
			role: String,
			frozen: Bool,
			sourceSha256: String,
			servedSha256: String,
			sourceBytes: Int,
			servedBytes: Int,
			gzipBytes: Int,
			brotliBytes: Int,
			exports: [String]
		) {
			self.path = path
			self.role = role
			self.frozen = frozen
			self.sourceSha256 = sourceSha256
			self.servedSha256 = servedSha256
			self.sourceBytes = sourceBytes
			self.servedBytes = servedBytes
			self.gzipBytes = gzipBytes
			self.brotliBytes = brotliBytes
			self.exports = exports
		}

		/// a ratcheted row with all-zero counts, empty hashes and no file on disk: a
		/// retired module that is kept in the manifest so it cannot reappear silently.
		public var isRetired: Bool {
			!frozen
				&& sourceSha256.isEmpty && servedSha256.isEmpty
				&& sourceBytes == 0 && servedBytes == 0 && gzipBytes == 0 && brotliBytes == 0
				&& exports.isEmpty
		}
	}

	public struct Aggregate: Sendable, Equatable {
		public let servedBytes: Int
		public let gzipBytes: Int
		public let brotliBytes: Int
		public let ceilingBytes: Int
		public let ceilingGzipBytes: Int
		public let ceilingBrotliBytes: Int

		public init(
			servedBytes: Int,
			gzipBytes: Int,
			brotliBytes: Int,
			ceilingBytes: Int = KernelFreeze.ceilingBytes,
			ceilingGzipBytes: Int = KernelFreeze.ceilingGzipBytes,
			ceilingBrotliBytes: Int = KernelFreeze.ceilingBrotliBytes
		) {
			self.servedBytes = servedBytes
			self.gzipBytes = gzipBytes
			self.brotliBytes = brotliBytes
			self.ceilingBytes = ceilingBytes
			self.ceilingGzipBytes = ceilingGzipBytes
			self.ceilingBrotliBytes = ceilingBrotliBytes
		}
	}

	public struct Manifest: Sendable, Equatable {
		public let schema: Int
		public let state: State
		public let kernelVersion: String
		public let minifierVersion: String
		/// sha-256 of the minifier source file (`minifierSourcePath`) the manifest was
		/// measured with. empty only on a placeholder manifest (schema-only: no file is
		/// hashed and `verify` stops before the measured checks).
		public let minifierSha256: String
		public let files: [Row]
		public let routes: [String: String]
		public let aggregate: Aggregate

		public init(
			schema: Int = KernelFreeze.schemaVersion,
			state: State,
			kernelVersion: String = KernelFreeze.kernelVersion,
			minifierVersion: String,
			minifierSha256: String,
			files: [Row],
			routes: [String: String],
			aggregate: Aggregate
		) {
			self.schema = schema
			self.state = state
			self.kernelVersion = kernelVersion
			self.minifierVersion = minifierVersion
			self.minifierSha256 = minifierSha256
			self.files = files
			self.routes = routes
			self.aggregate = aggregate
		}
	}

	/// what `verify` concluded: the state it verified and the notes a caller should print
	/// (a placeholder's note says which checks were skipped).
	public struct Verification: Sendable, Equatable {
		public let state: State
		public let rowCount: Int
		public let notes: [String]

		public init(state: State, rowCount: Int, notes: [String]) {
			self.state = state
			self.rowCount = rowCount
			self.notes = notes
		}
	}

	// MARK: - failure

	public enum Failure: Error, CustomStringConvertible, Equatable, Sendable {
		case unreadable(path: String, detail: String)
		case malformedJSON(String)
		case malformedManifest(String)
		case unsupportedSchema(Int)
		case duplicatePath(String)
		case duplicateRole(String)
		case unknownRole(String)
		case unknownFile(String)
		case unsafePath(String)
		case missingFile(String)
		case missingRole(String)
		case frozenFlagMismatch(role: String, expected: Bool, found: Bool)
		case minifierVersionMismatch(expected: String, found: String)
		case kernelVersionMismatch(expected: String, found: String)
		case minifierHashMismatch(expected: String, found: String)
		case sourceHashMismatch(path: String, expected: String, actual: String)
		case servedHashMismatch(path: String, expected: String, actual: String)
		case sourceBytesMismatch(path: String, expected: Int, actual: Int)
		case servedBytesMismatch(path: String, expected: Int, actual: Int)
		case compressedBytesMismatch(path: String, field: String, expected: Int, actual: Int)
		case aggregateMismatch(field: String, expected: Int, found: Int)
		case ceilingMismatch(field: String, expected: Int, found: Int)
		case ceilingExceeded(field: String, measured: Int, ceiling: Int)
		case exportMismatch(role: String, expected: [String], found: [String])
		case routeTargetMissing(url: String, target: String)
		case routeMissing(url: String)
		case routeUnknown(url: String)
		case rowHasNoRoute(role: String)
		case retiredFilePresent(String)
		case minifyFailed(path: String, detail: String)
		case compressionUnavailable(path: String)
		case nonCanonical(String)

		/// the ceremony hint every hash/byte mismatch carries, so the failure itself says
		/// what to run (§3.4: "file, expected/actual hash, and the ceremony hint").
		static let ceremonyHint = " — if the change is intended, re-emit with `env \(KernelFreeze.emitEnvironmentKey)=1 swift run WebUITool assets --write-kernel-manifest \(KernelFreeze.manifestPath)` and commit the diff"

		public var description: String {
			switch self {
			case .unreadable(let path, let detail):
				return "kernel freeze: cannot read \(path) — \(detail)"
			case .malformedJSON(let message):
				return "kernel freeze manifest: invalid json — \(message)"
			case .malformedManifest(let message):
				return "kernel freeze manifest: \(message)"
			case .unsupportedSchema(let schema):
				return "kernel freeze manifest: schema \(schema) is not supported (expected \(KernelFreeze.schemaVersion))"
			case .duplicatePath(let path):
				return "kernel freeze manifest: duplicate path '\(path)'"
			case .duplicateRole(let role):
				return "kernel freeze manifest: duplicate role '\(role)'"
			case .unknownRole(let role):
				return "kernel freeze manifest: unknown role '\(role)'"
			case .unknownFile(let path):
				return "kernel freeze manifest: \(path) ships javascript but has no manifest row — add a row or stop shipping it"
			case .unsafePath(let path):
				return "kernel freeze manifest: path '\(path)' is not a shipped path"
			case .missingFile(let path):
				return "kernel freeze manifest: row names \(path), which is not on disk"
			case .missingRole(let role):
				return "kernel freeze manifest: frozen role '\(role)' has no row"
			case .frozenFlagMismatch(let role, let expected, let found):
				return "kernel freeze manifest: role '\(role)' must carry frozen \(expected) (found \(found))"
			case .minifierVersionMismatch(let expected, let found):
				return "kernel freeze manifest: minifierVersion is '\(found)' but JSMinify.version is '\(expected)' — bump the manifest with the minifier"
			case .kernelVersionMismatch(let expected, let found):
				return "kernel freeze manifest: kernelVersion is '\(found)' but the contract is '\(expected)' — bump KernelFreeze.kernelVersion when exports, routes or wire ops change"
			case .minifierHashMismatch(let expected, let found):
				return "kernel freeze: minifier source \(KernelFreeze.minifierSourcePath) sha256 is \(found), manifest pins \(expected)\(Self.ceremonyHint)"
			case .sourceHashMismatch(let path, let expected, let actual):
				return "kernel freeze: \(path) source sha256 is \(actual), manifest pins \(expected)\(Self.ceremonyHint)"
			case .servedHashMismatch(let path, let expected, let actual):
				return "kernel freeze: \(path) served sha256 is \(actual), manifest pins \(expected)\(Self.ceremonyHint)"
			case .sourceBytesMismatch(let path, let expected, let actual):
				return "kernel freeze: \(path) source is \(actual) bytes, manifest pins \(expected)\(Self.ceremonyHint)"
			case .servedBytesMismatch(let path, let expected, let actual):
				return "kernel freeze: \(path) served is \(actual) bytes, manifest pins \(expected)\(Self.ceremonyHint)"
			case .compressedBytesMismatch(let path, let field, let expected, let actual):
				return "kernel freeze: \(path) \(field) is \(actual) bytes, manifest pins \(expected)\(Self.ceremonyHint)"
			case .aggregateMismatch(let field, let expected, let found):
				return "kernel freeze manifest: aggregate '\(field)' is \(found), the rows plus installer overhead sum to \(expected)\(Self.ceremonyHint)"
			case .ceilingMismatch(let field, let expected, let found):
				return "kernel freeze manifest: aggregate '\(field)' is \(found), the pinned ceiling in code is \(expected)\(Self.ceremonyHint)"
			case .ceilingExceeded(let field, let measured, let ceiling):
				return "kernel freeze: aggregate '\(field)' is \(measured) bytes, over the pinned ceiling of \(ceiling) — shrink the payload or re-pin deliberately"
			case .exportMismatch(let role, let expected, let found):
				return "kernel freeze: role '\(role)' exports \(found), the frozen surface is \(expected)\(Self.ceremonyHint)"
			case .routeTargetMissing(let url, let target):
				return "kernel freeze manifest: route '\(url)' names '\(target)', which is not the basename of a measured row"
			case .routeMissing(let url):
				return "kernel freeze manifest: required route '\(url)' is missing — every /ui/*.js route must be declared\(Self.ceremonyHint)"
			case .routeUnknown(let url):
				return "kernel freeze manifest: route '\(url)' is not in the pinned route table — add it to KernelFreeze.routes or stop serving it\(Self.ceremonyHint)"
			case .rowHasNoRoute(let role):
				return "kernel freeze manifest: role '\(role)' owns a /ui/*.js route but has none in the routes table\(Self.ceremonyHint)"
			case .retiredFilePresent(let path):
				return "kernel freeze: \(path) is a retired zero row but the file is on disk again — a retired module cannot reappear silently"
			case .minifyFailed(let path, let detail):
				return "kernel freeze: \(path) failed to minify — \(detail)"
			case .compressionUnavailable(let path):
				return "kernel freeze: cannot measure gzip/brotli of \(path) — the build host has no working `gzip`/`brotli`"
			case .nonCanonical(let drift):
				return "kernel freeze manifest: not in canonical form (\(drift)) — re-emit rather than hand-edit"
			}
		}
	}

	// MARK: - placeholder

	/// the schema-valid placeholder manifest: no rows, the real route and version
	/// skeleton, an empty minifier hash (no file is hashed in the schema-only state),
	/// zero aggregate, the pinned ceilings. the checked-in manifest is measured since
	/// WA-22; the placeholder stays as the checker's schema-only contract.
	public static func placeholder() -> Manifest {
		Manifest(
			state: .placeholder,
			minifierVersion: JSMinify.version,
			minifierSha256: "",
			files: [],
			routes: routes,
			aggregate: Aggregate(servedBytes: 0, gzipBytes: 0, brotliBytes: 0)
		)
	}

	/// the canonical bytes of the placeholder — the exact text the checked-in file holds.
	public static var placeholderText: String {
		canonicalText(of: placeholder())
	}

	// MARK: - verify

	/// verify the checked-in manifest (`manifestPath`) against the tree at `root`.
	public static func verify(root: URL) throws -> Verification {
		try verify(root: root, manifestAt: root.appendingPathComponent(manifestPath))
	}

	/// verify the manifest at `manifestAt` against the tree at `root`.
	public static func verify(root: URL, manifestAt url: URL) throws -> Verification {
		let text: String
		do {
			text = try String(contentsOf: url, encoding: .utf8)
		} catch {
			throw Failure.unreadable(path: url.path, detail: "\(error)")
		}
		return try verify(manifestText: text, root: root)
	}

	/// verify `manifestText` against the tree at `root`. pure over the text plus the
	/// filesystem: parse → canonical form → duplicates → versions → roles/exports →
	/// (placeholder stops here) → disk hashes/bytes → unknown js scan → routes → aggregate
	/// arithmetic → ceilings.
	public static func verify(manifestText: String, root: URL) throws -> Verification {
		let manifest = try parse(manifestText)

		let canonical = canonicalText(of: manifest)
		guard manifestText == canonical else {
			throw Failure.nonCanonical(describeDrift(manifestText, canonical))
		}

		// duplicate path first, then duplicate role: a row copied verbatim is the path
		// case; a row relabelled onto an existing role is the role case.
		var paths = Set<String>()
		var roles = Set<String>()
		for row in manifest.files {
			guard paths.insert(row.path).inserted else { throw Failure.duplicatePath(row.path) }
			guard roles.insert(row.role).inserted else { throw Failure.duplicateRole(row.role) }
		}

		guard manifest.minifierVersion == JSMinify.version else {
			throw Failure.minifierVersionMismatch(expected: JSMinify.version, found: manifest.minifierVersion)
		}
		guard manifest.kernelVersion == kernelVersion else {
			throw Failure.kernelVersionMismatch(expected: kernelVersion, found: manifest.kernelVersion)
		}

		// rows: safe path, known role, role↔path binding, frozen flag, frozen export map.
		for row in manifest.files {
			guard isSafePath(row.path) else { throw Failure.unsafePath(row.path) }
			guard let role = Role(rawValue: row.role) else { throw Failure.unknownRole(row.role) }
			guard row.path == role.path else {
				throw Failure.malformedManifest("role '\(role.rawValue)' must name \(role.path) (found '\(row.path)')")
			}
			guard row.frozen == role.isFrozen else {
				throw Failure.frozenFlagMismatch(role: row.role, expected: role.isFrozen, found: row.frozen)
			}
			if role.isFrozen {
				let expected = role.expectedExports.sorted(by: utf8Less)
				let found = row.exports.sorted(by: utf8Less)
				guard expected == found else {
					throw Failure.exportMismatch(role: row.role, expected: expected, found: found)
				}
			}
		}

		if manifest.state == .placeholder {
			return Verification(state: .placeholder, rowCount: manifest.files.count, notes: [
				"kernel freeze manifest is a placeholder (state: placeholder) — disk, unknown-file, route and aggregate checks are skipped until the kernel lands; re-emit with state measured after the freeze ceremony",
			])
		}

		// measured: every frozen role must have its row.
		let rolesPresent = Set(manifest.files.map(\.role))
		for role in Role.allCases where role.isFrozen && !rolesPresent.contains(role.rawValue) {
			throw Failure.missingRole(role.rawValue)
		}

		// the minifier the manifest was measured with: its source sha-256 must still match.
		let minifierSha = try minifierSourceHash(root: root)
		guard manifest.minifierSha256 == minifierSha else {
			throw Failure.minifierHashMismatch(expected: manifest.minifierSha256, found: minifierSha)
		}

		// unknown-file scan: every .js under designer/assets/** plus the passkeys asset
		// must be named by a row.
		let declared = Set(manifest.files.map(\.path))
		for path in try shippedScriptPaths(root: root) {
			guard declared.contains(path) else { throw Failure.unknownFile(path) }
		}

		// rows vs disk: source is raw, served is `JSMinify.minify(source)` — except the
		// passkeys asset, whose embed manifest carries no `minify` flag, so served IS the
		// source (WA-HR3 M4; the budget's whole-js fold reads the same contract).
		for row in manifest.files {
			let url = root.appendingPathComponent(row.path)
			let exists = FileManager.default.fileExists(atPath: url.path)
			if row.isRetired {
				guard !exists else { throw Failure.retiredFilePresent(row.path) }
				continue
			}
			guard exists else { throw Failure.missingFile(row.path) }
			let sourceBytes = try fileBytes(url, path: row.path)
			guard let source = String(bytes: sourceBytes, encoding: .utf8) else {
				throw Failure.unreadable(path: row.path, detail: "not valid utf-8")
			}
			let served: String
			if row.role == Role.passkeys.rawValue {
				served = source
			} else {
				do {
					served = try JSMinify.minify(source)
				} catch {
					throw Failure.minifyFailed(path: row.path, detail: "\(error)")
				}
			}
			let servedBytes = Array(served.utf8)
			let sourceSha = sha256Hex(sourceBytes)
			let servedSha = sha256Hex(servedBytes)
			guard row.sourceSha256 == sourceSha else {
				throw Failure.sourceHashMismatch(path: row.path, expected: row.sourceSha256, actual: sourceSha)
			}
			guard row.servedSha256 == servedSha else {
				throw Failure.servedHashMismatch(path: row.path, expected: row.servedSha256, actual: servedSha)
			}
			guard row.sourceBytes == sourceBytes.count else {
				throw Failure.sourceBytesMismatch(path: row.path, expected: row.sourceBytes, actual: sourceBytes.count)
			}
			guard row.servedBytes == servedBytes.count else {
				throw Failure.servedBytesMismatch(path: row.path, expected: row.servedBytes, actual: servedBytes.count)
			}
			// the compressed columns are recomputed from the served bytes too (WA-HR3
			// L3): a re-canonicalized manifest with understated gzip/brotli sizes would
			// otherwise verify green, because only the aggregate arithmetic and the
			// ceilings read them. the measurement is the one `measure` runs.
			guard let gz = gzip(served) else { throw Failure.compressionUnavailable(path: row.path) }
			guard let br = brotli(served) else { throw Failure.compressionUnavailable(path: row.path) }
			guard row.gzipBytes == gz.count else {
				throw Failure.compressedBytesMismatch(
					path: row.path, field: "gzipBytes", expected: row.gzipBytes, actual: gz.count
				)
			}
			guard row.brotliBytes == br.count else {
				throw Failure.compressedBytesMismatch(
					path: row.path, field: "brotliBytes", expected: row.brotliBytes, actual: br.count
				)
			}
		}

		// routes: the manifest's route table is the pinned /ui/*.js table, every route
		// names a measured row by basename (aliases share its bytes, never add to the
		// aggregate), and every row that owns a route is covered by at least one route.
		let basenames = Set(manifest.files.filter { !$0.isRetired }.map { basename($0.path) })
		for url in manifest.routes.keys.sorted(by: utf8Less) {
			guard url.hasPrefix("/ui/") else {
				throw Failure.malformedManifest("route '\(url)' is not under /ui/")
			}
			guard let target = manifest.routes[url], basenames.contains(target) else {
				throw Failure.routeTargetMissing(url: url, target: manifest.routes[url] ?? "")
			}
		}
		for row in manifest.files where !row.isRetired {
			guard let role = Role(rawValue: row.role), role.hasOwnRoute else { continue }
			let covered = manifest.routes.values.contains { $0 == basename(row.path) }
			guard covered else { throw Failure.rowHasNoRoute(role: row.role) }
		}
		for url in routes.keys.sorted(by: utf8Less) {
			guard let declared = manifest.routes[url] else {
				throw Failure.routeMissing(url: url)
			}
			guard let expected = routes[url], declared == expected else {
				throw Failure.routeTargetMissing(url: url, target: declared)
			}
		}
		for url in manifest.routes.keys.sorted(by: utf8Less) where routes[url] == nil {
			throw Failure.routeUnknown(url: url)
		}

		// aggregate = sum of rows + installer overhead; ceilings pinned in code.
		let expectedServed = manifest.files.reduce(0) { $0 + $1.servedBytes } + installerOverheadBytes
		let expectedGzip = manifest.files.reduce(0) { $0 + $1.gzipBytes } + installerOverheadGzipBytes
		let expectedBrotli = manifest.files.reduce(0) { $0 + $1.brotliBytes } + installerOverheadBrotliBytes
		guard manifest.aggregate.servedBytes == expectedServed else {
			throw Failure.aggregateMismatch(field: "servedBytes", expected: expectedServed, found: manifest.aggregate.servedBytes)
		}
		guard manifest.aggregate.gzipBytes == expectedGzip else {
			throw Failure.aggregateMismatch(field: "gzipBytes", expected: expectedGzip, found: manifest.aggregate.gzipBytes)
		}
		guard manifest.aggregate.brotliBytes == expectedBrotli else {
			throw Failure.aggregateMismatch(field: "brotliBytes", expected: expectedBrotli, found: manifest.aggregate.brotliBytes)
		}
		let aggregate = manifest.aggregate
		// WA-HR3 L1 / D-B5-4: the aggregate ceiling is `headroomPin` of the measured
		// fold — an equality, not an additive window. the code-pinned constants above
		// stay the absolute cap: a manifest may neither hold a ceiling off-policy
		// (looser or tighter) nor raise one past the code pin.
		let expectedCeiling = headroomPin(aggregate.servedBytes)
		let expectedCeilingGzip = headroomPin(aggregate.gzipBytes)
		let expectedCeilingBrotli = headroomPin(aggregate.brotliBytes)
		guard aggregate.ceilingBytes == expectedCeiling else {
			throw Failure.ceilingMismatch(field: "ceilingBytes", expected: expectedCeiling, found: aggregate.ceilingBytes)
		}
		guard aggregate.ceilingGzipBytes == expectedCeilingGzip else {
			throw Failure.ceilingMismatch(field: "ceilingGzipBytes", expected: expectedCeilingGzip, found: aggregate.ceilingGzipBytes)
		}
		guard aggregate.ceilingBrotliBytes == expectedCeilingBrotli else {
			throw Failure.ceilingMismatch(field: "ceilingBrotliBytes", expected: expectedCeilingBrotli, found: aggregate.ceilingBrotliBytes)
		}
		guard aggregate.servedBytes <= ceilingBytes else {
			throw Failure.ceilingExceeded(field: "servedBytes", measured: aggregate.servedBytes, ceiling: ceilingBytes)
		}
		guard aggregate.gzipBytes <= ceilingGzipBytes else {
			throw Failure.ceilingExceeded(field: "gzipBytes", measured: aggregate.gzipBytes, ceiling: ceilingGzipBytes)
		}
		guard aggregate.brotliBytes <= ceilingBrotliBytes else {
			throw Failure.ceilingExceeded(field: "brotliBytes", measured: aggregate.brotliBytes, ceiling: ceilingBrotliBytes)
		}
		guard aggregate.ceilingBytes <= ceilingBytes else {
			throw Failure.ceilingExceeded(field: "ceilingBytes", measured: aggregate.ceilingBytes, ceiling: ceilingBytes)
		}
		guard aggregate.ceilingGzipBytes <= ceilingGzipBytes else {
			throw Failure.ceilingExceeded(field: "ceilingGzipBytes", measured: aggregate.ceilingGzipBytes, ceiling: ceilingGzipBytes)
		}
		guard aggregate.ceilingBrotliBytes <= ceilingBrotliBytes else {
			throw Failure.ceilingExceeded(field: "ceilingBrotliBytes", measured: aggregate.ceilingBrotliBytes, ceiling: ceilingBrotliBytes)
		}

		return Verification(state: .measured, rowCount: manifest.files.count, notes: [
			"kernel freeze verified: \(manifest.files.count) rows, aggregate served \(aggregate.servedBytes)/\(aggregate.ceilingBytes) b, gzip \(aggregate.gzipBytes)/\(aggregate.ceilingGzipBytes) b, brotli \(aggregate.brotliBytes)/\(aggregate.ceilingBrotliBytes) b (incl. installer overhead \(installerOverheadBytes) b)",
		])
	}

	// MARK: - measure and emit

	/// measure the tree at `root` into a manifest: every role that exists on disk gets its
	/// hashes, byte counts and compressed sizes; a missing frozen file is a failure; a
	/// missing ratcheted file becomes a retired zero row.
	public static func measure(root: URL) throws -> Manifest {
		var rows: [Row] = []
		for role in Role.allCases {
			let path = role.path
			let url = root.appendingPathComponent(path)
			let exists = FileManager.default.fileExists(atPath: url.path)
			guard exists else {
				guard !role.isFrozen else { throw Failure.missingFile(path) }
				rows.append(Row(
					path: path, role: role.rawValue, frozen: false,
					sourceSha256: "", servedSha256: "",
					sourceBytes: 0, servedBytes: 0, gzipBytes: 0, brotliBytes: 0,
					exports: []
				))
				continue
			}
			let sourceBytes = try fileBytes(url, path: path)
			guard let source = String(bytes: sourceBytes, encoding: .utf8) else {
				throw Failure.unreadable(path: path, detail: "not valid utf-8")
			}
			let served: String
			if role == .passkeys {
				// M4: the embed manifest carries no `minify` flag for PasskeysJS, so the
				// served bytes ARE the source bytes — the freeze records what ships.
				served = source
			} else {
				do {
					served = try JSMinify.minify(source)
				} catch {
					throw Failure.minifyFailed(path: path, detail: "\(error)")
				}
			}
			let servedBytes = Array(served.utf8)
			guard let gz = gzip(served) else { throw Failure.compressionUnavailable(path: path) }
			guard let br = brotli(served) else { throw Failure.compressionUnavailable(path: path) }
			let exports = role.isFrozen ? role.expectedExports.sorted(by: utf8Less) : []
			rows.append(Row(
				path: path, role: role.rawValue, frozen: role.isFrozen,
				sourceSha256: sha256Hex(sourceBytes),
				servedSha256: sha256Hex(servedBytes),
				sourceBytes: sourceBytes.count,
				servedBytes: servedBytes.count,
				gzipBytes: gz.count,
				brotliBytes: br.count,
				exports: exports
			))
		}
		rows.sort { utf8Less($0.path, $1.path) }
		let served = rows.reduce(0) { $0 + $1.servedBytes } + installerOverheadBytes
		let gz = rows.reduce(0) { $0 + $1.gzipBytes } + installerOverheadGzipBytes
		let br = rows.reduce(0) { $0 + $1.brotliBytes } + installerOverheadBrotliBytes
		return Manifest(
			state: .measured,
			minifierVersion: JSMinify.version,
			minifierSha256: try minifierSourceHash(root: root),
			files: rows,
			routes: routes,
			aggregate: Aggregate(
				servedBytes: served,
				gzipBytes: gz,
				brotliBytes: br,
				ceilingBytes: headroomPin(served),
				ceilingGzipBytes: headroomPin(gz),
				ceilingBrotliBytes: headroomPin(br)
			)
		)
	}

	/// measure `root` and write the canonical manifest to `url`. the only write path;
	/// `WebUITool assets --write-kernel-manifest` gates its call behind
	/// ``emitIfRequested(root:to:environment:)``.
	@discardableResult
	public static func emit(root: URL, to url: URL) throws -> Manifest {
		let manifest = try measure(root: root)
		let text = canonicalText(of: manifest)
		do {
			try Data(text.utf8).write(to: url, options: .atomic)
		} catch {
			throw Failure.unreadable(path: url.path, detail: "\(error)")
		}
		return manifest
	}

	/// the gated write path: writes only when `environment[emitEnvironmentKey] == "1"`,
	/// returns whether it wrote. the build plugin never sets the variable.
	@discardableResult
	public static func emitIfRequested(
		root: URL,
		to url: URL,
		environment: [String: String] = ProcessInfo.processInfo.environment
	) throws -> Bool {
		guard environment[emitEnvironmentKey] == "1" else { return false }
		_ = try emit(root: root, to: url)
		return true
	}

	// MARK: - parse

	static let manifestKeys: Set<String> = [
		"schema", "state", "kernelVersion", "minifierVersion", "minifierSha256",
		"files", "routes", "aggregate",
	]
	static let rowKeys: Set<String> = [
		"path", "role", "frozen", "sourceSha256", "servedSha256",
		"sourceBytes", "servedBytes", "gzipBytes", "brotliBytes", "exports",
	]
	static let aggregateKeys: Set<String> = [
		"servedBytes", "gzipBytes", "brotliBytes",
		"ceilingBytes", "ceilingGzipBytes", "ceilingBrotliBytes",
	]

	/// parse manifest text into the model. structural only — unknown keys, wrong types,
	/// missing keys and an unsupported schema fail here; duplicates, versions, exports,
	/// canonical form and everything on disk are `verify`'s checks.
	public static func parse(_ text: String) throws -> Manifest {
		var parser = JSONParser(text)
		let root = try parser.parse()
		guard case .object(let object) = root else {
			throw Failure.malformedManifest("manifest is not a json object")
		}
		try rejectUnknown(object, allowed: manifestKeys, context: "manifest")

		guard case .int(let schema)? = object["schema"] else {
			throw Failure.malformedManifest("'schema' must be an integer")
		}
		guard schema == schemaVersion else { throw Failure.unsupportedSchema(schema) }
		guard case .string(let stateRaw)? = object["state"], let state = State(rawValue: stateRaw) else {
			throw Failure.malformedManifest("'state' must be \"placeholder\" or \"measured\"")
		}
		guard case .string(let kernelVersion)? = object["kernelVersion"] else {
			throw Failure.malformedManifest("'kernelVersion' must be a string")
		}
		guard case .string(let minifierVersion)? = object["minifierVersion"] else {
			throw Failure.malformedManifest("'minifierVersion' must be a string")
		}
		guard case .string(let minifierSha256)? = object["minifierSha256"] else {
			throw Failure.malformedManifest("'minifierSha256' must be a string")
		}
		guard case .array(let fileValues)? = object["files"] else {
			throw Failure.malformedManifest("'files' must be an array")
		}
		var files: [Row] = []
		for (index, value) in fileValues.enumerated() {
			files.append(try decodeRow(value, index: index))
		}
		guard case .object(let routeValues)? = object["routes"] else {
			throw Failure.malformedManifest("'routes' must be an object")
		}
		var routes: [String: String] = [:]
		for (url, value) in routeValues {
			guard case .string(let target) = value else {
				throw Failure.malformedManifest("routes['\(url)'] must be a string")
			}
			routes[url] = target
		}
		guard let aggregateValue = object["aggregate"] else {
			throw Failure.malformedManifest("missing key 'aggregate'")
		}
		let aggregate = try decodeAggregate(aggregateValue)

		return Manifest(
			schema: schema,
			state: state,
			kernelVersion: kernelVersion,
			minifierVersion: minifierVersion,
			minifierSha256: minifierSha256,
			files: files,
			routes: routes,
			aggregate: aggregate
		)
	}

	static func decodeRow(_ value: JSONParser.JSON, index: Int) throws -> Row {
		guard case .object(let object) = value else {
			throw Failure.malformedManifest("files[\(index)] is not a json object")
		}
		guard case .string(let path)? = object["path"], !path.isEmpty else {
			throw Failure.malformedManifest("files[\(index)]: 'path' must be a non-empty string")
		}
		let context = "files[\(index)] (\(path))"
		try rejectUnknown(object, allowed: rowKeys, context: context)
		guard case .string(let role)? = object["role"] else {
			throw Failure.malformedManifest("\(context): 'role' must be a string")
		}
		guard case .bool(let frozen)? = object["frozen"] else {
			throw Failure.malformedManifest("\(context): 'frozen' must be a boolean")
		}
		guard case .string(let sourceSha)? = object["sourceSha256"] else {
			throw Failure.malformedManifest("\(context): 'sourceSha256' must be a string")
		}
		guard case .string(let servedSha)? = object["servedSha256"] else {
			throw Failure.malformedManifest("\(context): 'servedSha256' must be a string")
		}
		let sourceBytes = try intField(object, "sourceBytes", context: context)
		let servedBytes = try intField(object, "servedBytes", context: context)
		let gzipBytes = try intField(object, "gzipBytes", context: context)
		let brotliBytes = try intField(object, "brotliBytes", context: context)
		guard case .array(let exportValues)? = object["exports"] else {
			throw Failure.malformedManifest("\(context): 'exports' must be an array")
		}
		var exports: [String] = []
		for exportValue in exportValues {
			guard case .string(let name) = exportValue else {
				throw Failure.malformedManifest("\(context): 'exports' must be an array of strings")
			}
			exports.append(name)
		}
		return Row(
			path: path, role: role, frozen: frozen,
			sourceSha256: sourceSha, servedSha256: servedSha,
			sourceBytes: sourceBytes, servedBytes: servedBytes,
			gzipBytes: gzipBytes, brotliBytes: brotliBytes,
			exports: exports
		)
	}

	static func decodeAggregate(_ value: JSONParser.JSON) throws -> Aggregate {
		guard case .object(let object) = value else {
			throw Failure.malformedManifest("'aggregate' must be an object")
		}
		try rejectUnknown(object, allowed: aggregateKeys, context: "aggregate")
		return Aggregate(
			servedBytes: try intField(object, "servedBytes", context: "aggregate"),
			gzipBytes: try intField(object, "gzipBytes", context: "aggregate"),
			brotliBytes: try intField(object, "brotliBytes", context: "aggregate"),
			ceilingBytes: try intField(object, "ceilingBytes", context: "aggregate"),
			ceilingGzipBytes: try intField(object, "ceilingGzipBytes", context: "aggregate"),
			ceilingBrotliBytes: try intField(object, "ceilingBrotliBytes", context: "aggregate")
		)
	}

	static func intField(_ object: [String: JSONParser.JSON], _ key: String, context: String) throws -> Int {
		guard case .int(let value)? = object[key] else {
			throw Failure.malformedManifest("\(context): '\(key)' must be an integer")
		}
		guard value >= 0 else {
			throw Failure.malformedManifest("\(context): '\(key)' must not be negative")
		}
		return value
	}

	static func rejectUnknown(_ object: [String: JSONParser.JSON], allowed: Set<String>, context: String) throws {
		let unknown = object.keys.filter { !allowed.contains($0) }.sorted(by: utf8Less)
		guard unknown.isEmpty else {
			let names = unknown.map { "'\($0)'" }.joined(separator: ", ")
			throw Failure.malformedManifest("\(context): unknown key(s) \(names)")
		}
	}

	// MARK: - canonical serialization

	/// the canonical text of a manifest: sorted keys, two-space indent, rows sorted by
	/// path, export arrays sorted, one trailing newline. byte-for-byte deterministic.
	public static func canonicalText(of manifest: Manifest) -> String {
		render(json(of: manifest)) + "\n"
	}

	/// canonical form of any manifest value — `serialize` is the name the tools call.
	public static func serialize(_ manifest: Manifest) -> String {
		canonicalText(of: manifest)
	}

	static func json(of manifest: Manifest) -> JSONParser.JSON {
		let rows = manifest.files.sorted { lhs, rhs in
			lhs.path == rhs.path ? utf8Less(lhs.role, rhs.role) : utf8Less(lhs.path, rhs.path)
		}
		var routeObject: [String: JSONParser.JSON] = [:]
		for (url, target) in manifest.routes {
			routeObject[url] = .string(target)
		}
		return .object([
			"schema": .int(manifest.schema),
			"state": .string(manifest.state.rawValue),
			"kernelVersion": .string(manifest.kernelVersion),
			"minifierVersion": .string(manifest.minifierVersion),
			"minifierSha256": .string(manifest.minifierSha256),
			"files": .array(rows.map(json(of:))),
			"routes": .object(routeObject),
			"aggregate": .object([
				"servedBytes": .int(manifest.aggregate.servedBytes),
				"gzipBytes": .int(manifest.aggregate.gzipBytes),
				"brotliBytes": .int(manifest.aggregate.brotliBytes),
				"ceilingBytes": .int(manifest.aggregate.ceilingBytes),
				"ceilingGzipBytes": .int(manifest.aggregate.ceilingGzipBytes),
				"ceilingBrotliBytes": .int(manifest.aggregate.ceilingBrotliBytes),
			]),
		])
	}

	static func json(of row: Row) -> JSONParser.JSON {
		.object([
			"path": .string(row.path),
			"role": .string(row.role),
			"frozen": .bool(row.frozen),
			"sourceSha256": .string(row.sourceSha256),
			"servedSha256": .string(row.servedSha256),
			"sourceBytes": .int(row.sourceBytes),
			"servedBytes": .int(row.servedBytes),
			"gzipBytes": .int(row.gzipBytes),
			"brotliBytes": .int(row.brotliBytes),
			"exports": .array(row.exports.sorted(by: utf8Less).map { .string($0) }),
		])
	}

	static func render(_ value: JSONParser.JSON, indent: Int = 0) -> String {
		let pad = String(repeating: " ", count: indent)
		switch value {
		case .null:
			return "null"
		case .bool(let flag):
			return flag ? "true" : "false"
		case .int(let number):
			return String(number)
		case .double(let number):
			return "\(number)"
		case .string(let text):
			return "\"\(escape(text))\""
		case .array(let items):
			guard !items.isEmpty else { return "[]" }
			let inner = String(repeating: " ", count: indent + 2)
			var lines: [String] = []
			for item in items {
				lines.append(inner + render(item, indent: indent + 2))
			}
			return "[\n" + lines.joined(separator: ",\n") + "\n" + pad + "]"
		case .object(let object):
			guard !object.isEmpty else { return "{}" }
			let inner = String(repeating: " ", count: indent + 2)
			let sorted = object.sorted { utf8Less($0.key, $1.key) }
			var lines: [String] = []
			for (key, member) in sorted {
				lines.append(inner + "\"\(escape(key))\": " + render(member, indent: indent + 2))
			}
			return "{\n" + lines.joined(separator: ",\n") + "\n" + pad + "}"
		}
	}

	static func escape(_ text: String) -> String {
		var out = ""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\"": out += "\\\""
			case "\\": out += "\\\\"
			case "\n": out += "\\n"
			case "\r": out += "\\r"
			case "\t": out += "\\t"
			case "\u{08}": out += "\\b"
			case "\u{0C}": out += "\\f"
			default:
				if scalar.value < 0x20 {
					let hex = String(scalar.value, radix: 16)
					out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
				} else {
					out.unicodeScalars.append(scalar)
				}
			}
		}
		return out
	}

	// MARK: - helpers

	/// utf-8 byte order — stable across platforms and locales, unlike `String` ordering
	/// on non-ascii keys.
	static func utf8Less(_ lhs: String, _ rhs: String) -> Bool {
		lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
	}

	static func basename(_ path: String) -> String {
		path.split(separator: "/").last.map(String.init) ?? path
	}

	/// a manifest path stays inside the shipped tree: relative, no `..` component, no
	/// leading slash, no backslash, no empty component.
	static func isSafePath(_ path: String) -> Bool {
		guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
		let parts = path.split(separator: "/", omittingEmptySubsequences: false)
		guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
		return path == passkeysPath || path.hasPrefix("designer/assets/")
	}

	static func fileBytes(_ url: URL, path: String) throws -> [UInt8] {
		do {
			return Array(try Data(contentsOf: url))
		} catch {
			throw Failure.unreadable(path: path, detail: "\(error)")
		}
	}

	/// the sha-256 of the minifier source file (`minifierSourcePath`) under `root`: the
	/// whole file's bytes, no extraction. a missing file is an unreadable failure.
	static func minifierSourceHash(root: URL) throws -> String {
		let url = root.appendingPathComponent(minifierSourcePath)
		guard FileManager.default.fileExists(atPath: url.path) else {
			throw Failure.unreadable(
				path: minifierSourcePath,
				detail: "missing minifier source under \(root.path)"
			)
		}
		return sha256Hex(try fileBytes(url, path: minifierSourcePath))
	}

	/// every `.js` file under `designer/assets/**` plus the passkeys asset when present,
	/// as sorted root-relative paths.
	static func shippedScriptPaths(root: URL) throws -> [String] {
		let assets = root.appendingPathComponent("designer/assets")
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: assets.path, isDirectory: &isDirectory), isDirectory.boolValue else {
			throw Failure.unreadable(path: "designer/assets", detail: "missing directory under \(root.path)")
		}
		var found: [String] = []
		func walk(_ directory: URL, relative: String) throws {
			let names: [String]
			do {
				names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(by: utf8Less)
			} catch {
				throw Failure.unreadable(path: relative, detail: "\(error)")
			}
			for name in names {
				let child = directory.appendingPathComponent(name)
				var childIsDirectory: ObjCBool = false
				guard FileManager.default.fileExists(atPath: child.path, isDirectory: &childIsDirectory) else { continue }
				let childRelative = relative + "/" + name
				if childIsDirectory.boolValue {
					try walk(child, relative: childRelative)
				} else if name.hasSuffix(".js") {
					found.append(childRelative)
				}
			}
		}
		try walk(assets, relative: "designer/assets")
		let passkeys = root.appendingPathComponent(passkeysPath)
		if FileManager.default.fileExists(atPath: passkeys.path) {
			found.append(passkeysPath)
		}
		return found.sorted(by: utf8Less)
	}

	/// the first line where `actual` and `canonical` differ, for the nonCanonical message.
	static func describeDrift(_ actual: String, _ canonical: String) -> String {
		let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		let canonicalLines = canonical.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		let shared = min(actualLines.count, canonicalLines.count)
		for index in 0..<shared where actualLines[index] != canonicalLines[index] {
			return "line \(index + 1) is \(String(reflecting: actualLines[index])), canonical is \(String(reflecting: canonicalLines[index]))"
		}
		if actualLines.count != canonicalLines.count {
			return "file has \(actualLines.count) line(s), canonical has \(canonicalLines.count)"
		}
		return "bytes differ from canonical form"
	}
}

// MARK: - the local json reader
//
// a tiny recursive-descent json parser over utf-8 bytes: objects, arrays, strings
// (escapes and surrogate pairs), integers and doubles, booleans and null. duplicate
// object keys and nesting deeper than 32 are refused. nothing here depends on
// `JSONSerialization`, so parse errors carry an offset and object order is the file's.

struct JSONParser {
	indirect enum JSON: Equatable, Sendable {
		case null
		case bool(Bool)
		case int(Int)
		case double(Double)
		case string(String)
		case array([JSON])
		case object([String: JSON])
	}

	static let maxDepth = 32

	let bytes: [UInt8]
	var index = 0
	var depth = 0

	init(_ text: String) {
		bytes = Array(text.utf8)
	}

	mutating func parse() throws -> JSON {
		skipWhitespace()
		let value = try parseValue()
		skipWhitespace()
		guard index == bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("trailing bytes at offset \(index)")
		}
		return value
	}

	mutating func skipWhitespace() {
		while index < bytes.count {
			switch bytes[index] {
			case 0x20, 0x09, 0x0A, 0x0D: index += 1
			default: return
			}
		}
	}

	mutating func parseValue() throws -> JSON {
		guard index < bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("unexpected end of input")
		}
		switch bytes[index] {
		case 0x7B: return try parseObject()
		case 0x5B: return try parseArray()
		case 0x22: return .string(try parseString())
		case 0x74: try expect("true"); return .bool(true)
		case 0x66: try expect("false"); return .bool(false)
		case 0x6E: try expect("null"); return .null
		case 0x2D, 0x30...0x39: return try parseNumber()
		default:
			let hex = String(bytes[index], radix: 16)
			throw KernelFreeze.Failure.malformedJSON("unexpected byte 0x\(hex) at offset \(index)")
		}
	}

	mutating func expect(_ literal: String) throws {
		for byte in literal.utf8 {
			guard index < bytes.count, bytes[index] == byte else {
				throw KernelFreeze.Failure.malformedJSON("expected '\(literal)' at offset \(index)")
			}
			index += 1
		}
	}

	mutating func parseObject() throws -> JSON {
		depth += 1
		guard depth <= Self.maxDepth else {
			throw KernelFreeze.Failure.malformedJSON("nesting deeper than \(Self.maxDepth)")
		}
		defer { depth -= 1 }
		index += 1
		skipWhitespace()
		var object: [String: JSON] = [:]
		if index < bytes.count, bytes[index] == 0x7D {
			index += 1
			return .object(object)
		}
		while true {
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x22 else {
				throw KernelFreeze.Failure.malformedJSON("expected object key at offset \(index)")
			}
			let key = try parseString()
			guard object[key] == nil else {
				throw KernelFreeze.Failure.malformedJSON("duplicate object key '\(key)'")
			}
			skipWhitespace()
			guard index < bytes.count, bytes[index] == 0x3A else {
				throw KernelFreeze.Failure.malformedJSON("expected ':' at offset \(index)")
			}
			index += 1
			skipWhitespace()
			object[key] = try parseValue()
			skipWhitespace()
			guard index < bytes.count else {
				throw KernelFreeze.Failure.malformedJSON("unterminated object")
			}
			if bytes[index] == 0x2C { index += 1; continue }
			if bytes[index] == 0x7D { index += 1; return .object(object) }
			throw KernelFreeze.Failure.malformedJSON("expected ',' or '}' at offset \(index)")
		}
	}

	mutating func parseArray() throws -> JSON {
		depth += 1
		guard depth <= Self.maxDepth else {
			throw KernelFreeze.Failure.malformedJSON("nesting deeper than \(Self.maxDepth)")
		}
		defer { depth -= 1 }
		index += 1
		skipWhitespace()
		var array: [JSON] = []
		if index < bytes.count, bytes[index] == 0x5D {
			index += 1
			return .array(array)
		}
		while true {
			skipWhitespace()
			array.append(try parseValue())
			skipWhitespace()
			guard index < bytes.count else {
				throw KernelFreeze.Failure.malformedJSON("unterminated array")
			}
			if bytes[index] == 0x2C { index += 1; continue }
			if bytes[index] == 0x5D { index += 1; return .array(array) }
			throw KernelFreeze.Failure.malformedJSON("expected ',' or ']' at offset \(index)")
		}
	}

	mutating func parseString() throws -> String {
		index += 1
		var out: [UInt8] = []
		while index < bytes.count {
			let byte = bytes[index]
			if byte == 0x22 {
				index += 1
				return String(decoding: out, as: UTF8.self)
			}
			if byte == 0x5C {
				index += 1
				guard index < bytes.count else {
					throw KernelFreeze.Failure.malformedJSON("unterminated escape")
				}
				let escapeByte = bytes[index]
				index += 1
				switch escapeByte {
				case 0x22: out.append(0x22)
				case 0x5C: out.append(0x5C)
				case 0x2F: out.append(0x2F)
				case 0x62: out.append(0x08)
				case 0x66: out.append(0x0C)
				case 0x6E: out.append(0x0A)
				case 0x72: out.append(0x0D)
				case 0x74: out.append(0x09)
				case 0x75:
					let scalar = try parseUnicodeEscape()
					out.append(contentsOf: Array(String(scalar).utf8))
				default:
					throw KernelFreeze.Failure.malformedJSON("unknown escape at offset \(index - 1)")
				}
				continue
			}
			if byte < 0x20 {
				throw KernelFreeze.Failure.malformedJSON("raw control byte in string at offset \(index)")
			}
			out.append(byte)
			index += 1
		}
		throw KernelFreeze.Failure.malformedJSON("unterminated string")
	}

	mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
		let unit = try parseHex4()
		if unit >= 0xD800, unit <= 0xDBFF {
			guard index + 2 <= bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
				throw KernelFreeze.Failure.malformedJSON("lone high surrogate in \\u escape")
			}
			index += 2
			let low = try parseHex4()
			guard low >= 0xDC00, low <= 0xDFFF else {
				throw KernelFreeze.Failure.malformedJSON("bad surrogate pair in \\u escape")
			}
			let value = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
			guard let scalar = Unicode.Scalar(value) else {
				throw KernelFreeze.Failure.malformedJSON("bad scalar in \\u escape")
			}
			return scalar
		}
		guard let scalar = Unicode.Scalar(unit) else {
			throw KernelFreeze.Failure.malformedJSON("bad scalar in \\u escape")
		}
		return scalar
	}

	mutating func parseHex4() throws -> UInt32 {
		guard index + 4 <= bytes.count else {
			throw KernelFreeze.Failure.malformedJSON("short \\u escape at offset \(index)")
		}
		var value: UInt32 = 0
		for _ in 0..<4 {
			let byte = bytes[index]
			index += 1
			let digit: UInt32
			switch byte {
			case 0x30...0x39: digit = UInt32(byte - 0x30)
			case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
			case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
			default:
				throw KernelFreeze.Failure.malformedJSON("bad hex digit in \\u escape at offset \(index - 1)")
			}
			value = (value << 4) | digit
		}
		return value
	}

	mutating func parseNumber() throws -> JSON {
		let start = index
		if index < bytes.count, bytes[index] == 0x2D { index += 1 }
		guard index < bytes.count, Self.isDigit(bytes[index]) else {
			throw KernelFreeze.Failure.malformedJSON("bad number at offset \(start)")
		}
		var isInteger = true
		if bytes[index] == 0x30 {
			index += 1
		} else {
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		if index < bytes.count, bytes[index] == 0x2E {
			isInteger = false
			index += 1
			guard index < bytes.count, Self.isDigit(bytes[index]) else {
				throw KernelFreeze.Failure.malformedJSON("bad fraction at offset \(start)")
			}
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
			isInteger = false
			index += 1
			if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
			guard index < bytes.count, Self.isDigit(bytes[index]) else {
				throw KernelFreeze.Failure.malformedJSON("bad exponent at offset \(start)")
			}
			while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
		}
		let token = String(decoding: bytes[start..<index], as: UTF8.self)
		if isInteger, let value = Int(token) { return .int(value) }
		guard let value = Double(token) else {
			throw KernelFreeze.Failure.malformedJSON("bad number '\(token)'")
		}
		return .double(value)
	}

	static func isDigit(_ byte: UInt8) -> Bool {
		byte >= 0x30 && byte <= 0x39
	}
}
