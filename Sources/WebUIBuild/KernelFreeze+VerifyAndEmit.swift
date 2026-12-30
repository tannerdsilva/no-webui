import Foundation

extension KernelFreeze {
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
}
