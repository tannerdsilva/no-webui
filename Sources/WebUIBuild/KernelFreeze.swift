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
	/// 74,000 (+797). the budget's whole-js fold (303,623 B) is 832 B higher because it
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
}
