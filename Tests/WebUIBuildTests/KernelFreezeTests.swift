import Foundation
import RAW_sha256
import Testing
import WebUIBuild

// MARK: - kernel freeze checker
//
// `KernelFreeze` is the hard ci freeze on the shipped js surfaces: one canonical manifest
// pins every javascript file's role, source/served sha-256 and byte counts, compressed
// sizes and — for the frozen drivers — the export surface it must keep; `verify`
// recomputes them from disk.
//
// the fixture is a scratch tree with one tiny distinct script per role (plus a stub
// minifier source at `KernelFreeze.minifierSourcePath`); its manifest is emitted
// canonically (`measure` → `canonicalText`), and each negative mutates the model
// and re-serializes, so a test asserts the semantic refusal rather than a hand-edited
// text shape. the checked-in manifest is the measured freeze and must verify against
// the repo tree (canonical, 15 rows, full route table, minifier hash, ceilings); the
// placeholder model stays exercised as the schema-only contract.

@Suite("kernel freeze")
struct KernelFreezeTests {

	// MARK: - fixtures

	static var repoRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // KernelFreezeTests.swift
			.deletingLastPathComponent() // WebUIBuildTests
			.deletingLastPathComponent() // Tests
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

	/// the mirror of `KernelFreeze`'s WA-HR3 L1 headroom policy (internal there):
	/// the smallest hundred at or above `max(measured + 100, ceil(1% of measured))`.
	static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	/// one distinct tiny script per role: a comment the minifier strips, a statement and a
	/// role-named marker, so source != served and every role hashes differently.
	static func script(for role: KernelFreeze.Role) -> String {
		let marker = role.rawValue.replacingOccurrences(of: "-", with: "_")
		return "// \(role.rawValue) fixture script\nwindow.WebUIProbe_\(marker) = { value: 1 };\n"
	}

	/// the stub minifier source every scratch fixture carries at
	/// `KernelFreeze.minifierSourcePath`: `measure` and `verify` hash that file for
	/// `minifierSha256`, so a fixture root must hold one.
	static let minifierFixture = "// jsmin fixture source\npublic enum JSMinify { public static let version = \"jsmin/1\" }\n"

	/// a scratch tree with `designer/assets/`, the passkeys asset and the minifier source,
	/// one script per role.
	static func fixture(kernel: String? = nil) throws -> URL {
		let root = try buildScratchDirectory(prefix: "webui-kernel-freeze")
		for role in KernelFreeze.Role.allCases {
			let url = root.appendingPathComponent(role.path)
			try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
			let text = role == .kernel ? (kernel ?? script(for: role)) : script(for: role)
			try text.write(to: url, atomically: true, encoding: .utf8)
		}
		let minifierURL = root.appendingPathComponent(KernelFreeze.minifierSourcePath)
		try FileManager.default.createDirectory(
			at: minifierURL.deletingLastPathComponent(), withIntermediateDirectories: true
		)
		try minifierFixture.write(to: minifierURL, atomically: true, encoding: .utf8)
		return root
	}

	/// a fixture plus its measured manifest and canonical text.
	static func emitted() throws -> (root: URL, manifest: KernelFreeze.Manifest, text: String) {
		let root = try Self.fixture()
		let manifest = try KernelFreeze.measure(root: root)
		return (root, manifest, KernelFreeze.canonicalText(of: manifest))
	}

	// MARK: - model copies

	static func copy(
		_ row: KernelFreeze.Row,
		path: String? = nil,
		role: String? = nil,
		frozen: Bool? = nil,
		sourceSha256: String? = nil,
		servedSha256: String? = nil,
		sourceBytes: Int? = nil,
		servedBytes: Int? = nil,
		gzipBytes: Int? = nil,
		brotliBytes: Int? = nil,
		exports: [String]? = nil
	) -> KernelFreeze.Row {
		KernelFreeze.Row(
			path: path ?? row.path,
			role: role ?? row.role,
			frozen: frozen ?? row.frozen,
			sourceSha256: sourceSha256 ?? row.sourceSha256,
			servedSha256: servedSha256 ?? row.servedSha256,
			sourceBytes: sourceBytes ?? row.sourceBytes,
			servedBytes: servedBytes ?? row.servedBytes,
			gzipBytes: gzipBytes ?? row.gzipBytes,
			brotliBytes: brotliBytes ?? row.brotliBytes,
			exports: exports ?? row.exports
		)
	}

	static func copy(
		_ aggregate: KernelFreeze.Aggregate,
		servedBytes: Int? = nil,
		gzipBytes: Int? = nil,
		brotliBytes: Int? = nil,
		ceilingBytes: Int? = nil,
		ceilingGzipBytes: Int? = nil,
		ceilingBrotliBytes: Int? = nil
	) -> KernelFreeze.Aggregate {
		KernelFreeze.Aggregate(
			servedBytes: servedBytes ?? aggregate.servedBytes,
			gzipBytes: gzipBytes ?? aggregate.gzipBytes,
			brotliBytes: brotliBytes ?? aggregate.brotliBytes,
			ceilingBytes: ceilingBytes ?? aggregate.ceilingBytes,
			ceilingGzipBytes: ceilingGzipBytes ?? aggregate.ceilingGzipBytes,
			ceilingBrotliBytes: ceilingBrotliBytes ?? aggregate.ceilingBrotliBytes
		)
	}

	static func copy(
		_ manifest: KernelFreeze.Manifest,
		state: KernelFreeze.State? = nil,
		kernelVersion: String? = nil,
		minifierVersion: String? = nil,
		minifierSha256: String? = nil,
		files: [KernelFreeze.Row]? = nil,
		routes: [String: String]? = nil,
		aggregate: KernelFreeze.Aggregate? = nil
	) -> KernelFreeze.Manifest {
		KernelFreeze.Manifest(
			state: state ?? manifest.state,
			kernelVersion: kernelVersion ?? manifest.kernelVersion,
			minifierVersion: minifierVersion ?? manifest.minifierVersion,
			minifierSha256: minifierSha256 ?? manifest.minifierSha256,
			files: files ?? manifest.files,
			routes: routes ?? manifest.routes,
			aggregate: aggregate ?? manifest.aggregate
		)
	}

	/// run verify and return the refusal, recording an issue when it unexpectedly passes.
	static func verifyFailure(_ text: String, root: URL) -> KernelFreeze.Failure? {
		do {
			_ = try KernelFreeze.verify(manifestText: text, root: root)
			Issue.record("expected verify to refuse the manifest")
			return nil
		} catch let error as KernelFreeze.Failure {
			return error
		} catch {
			Issue.record("unexpected error: \(error)")
			return nil
		}
	}

	// MARK: - the checked-in measured manifest

	@Test("the checked-in manifest is the measured freeze: canonical, 15 rows, full routes, verifies on the repo tree")
	func checkedInMeasured() throws {
		let url = Self.repoRoot.appendingPathComponent(KernelFreeze.manifestPath)
		let text = try String(contentsOf: url, encoding: .utf8)
		let manifest = try KernelFreeze.parse(text)
		#expect(KernelFreeze.canonicalText(of: manifest) == text, "the checked-in manifest must be canonical")
		#expect(manifest.state == .measured)
		#expect(manifest.schema == 2)
		#expect(manifest.files.count == KernelFreeze.Role.allCases.count)
		#expect(manifest.files.count == 15)
		#expect(manifest.kernelVersion == "webui-kernel/1")
		#expect(manifest.minifierVersion == JSMinify.version)
		#expect(KernelFreeze.schemaVersion == 2)

		// the minifier hash is the whole `JSMinify.swift` file's sha-256.
		let minifierURL = Self.repoRoot.appendingPathComponent(KernelFreeze.minifierSourcePath)
		let minifierBytes = Array(try Data(contentsOf: minifierURL))
		#expect(manifest.minifierSha256 == Self.sha256Hex(minifierBytes))

		// the full /ui/*.js route table: nine routes over eight routed rows.
		#expect(manifest.routes == KernelFreeze.routes)
		#expect(manifest.routes.count == 9)
		#expect(manifest.routes["/ui/webui-kernel.js"] == "webui-kernel.js")
		#expect(manifest.routes["/ui/webui-engine.js"] == "webui-kernel.js")
		#expect(manifest.routes["/ui/webui-anchor-fallback.js"] == "webui-anchor-fallback.js")
		#expect(manifest.routes["/ui/webui-abi-surface.js"] == "webui-abi-surface.js")
		#expect(manifest.routes["/ui/webui-abi-link.js"] == "webui-abi-link.js")
		#expect(manifest.routes["/ui/webui-worker.js"] == "webui-worker.js")
		#expect(manifest.routes["/ui/webui-shell.js"] == "webui-shell.js")
		#expect(manifest.routes["/ui/webui-dev-hud.js"] == "webui-dev-hud.js")
		#expect(manifest.routes["/ui/passkeys.js"] == "passkeys.js")

		// the aggregate fold and the re-pinned ceilings (WA-HR3 L1 headroom policy;
		// round-2 growth is D-C5-fix (+419 raw / +124 gz / +140 br) then D-C9-fix
		// (+946 raw / +200 gz / +187 br), folded to 299,822 / 83,597 / 73,530 ->
		// headroomPin 302,900 / 84,500 / 74,300; post-r2 R4-K (+383 raw / +74 gz /
		// +59 br) folded to 300,205 / 83,671 / 73,589 -> headroomPin 303,300 /
		// 84,600 / 74,400; 14.1.0 G1-UPLOAD (+303 raw / +104 gz / +81 br) folded
		// to 300,508 / 83,775 / 73,670 -> headroomPin 303,600 / 84,700 / 74,500;
		// 14.1.1 ws scheme fix (+121 raw / +39 gz / +23 br) folded to 300,629 /
		// 83,814 / 73,693 -> headroomPin 303,700 / 84,700 / 74,500; 14.2.0 ios
		// resume (+2,162 raw / +598 gz / +506 br) folded to 302,791 / 84,412 /
		// 74,199 -> headroomPin 305,900 / 85,300 / 75,000; D-B5-3/D-B5-4).
		#expect(manifest.aggregate.servedBytes == 302_791)
		#expect(manifest.aggregate.gzipBytes == 84_412)
		#expect(manifest.aggregate.brotliBytes == 74_199)
		#expect(manifest.aggregate.ceilingBytes == KernelFreeze.ceilingBytes)
		#expect(manifest.aggregate.ceilingGzipBytes == KernelFreeze.ceilingGzipBytes)
		#expect(manifest.aggregate.ceilingBrotliBytes == KernelFreeze.ceilingBrotliBytes)
		#expect(KernelFreeze.ceilingBytes == 305_900)
		#expect(KernelFreeze.ceilingGzipBytes == 85_300)
		#expect(KernelFreeze.ceilingBrotliBytes == 75_000)
		// D-B5-4: the ceiling is the headroomPin of the measured fold — equality,
		// not an additive window.
		#expect(manifest.aggregate.ceilingBytes == Self.headroomPin(manifest.aggregate.servedBytes))
		#expect(manifest.aggregate.ceilingGzipBytes == Self.headroomPin(manifest.aggregate.gzipBytes))
		#expect(manifest.aggregate.ceilingBrotliBytes == Self.headroomPin(manifest.aggregate.brotliBytes))
		#expect(Self.headroomPin(302_791) == 305_900)
		#expect(Self.headroomPin(84_412) == 85_300)
		#expect(Self.headroomPin(74_199) == 75_000)

		// the checked-in bytes verify against the real tree — every disk hash, the
		// unknown-file scan, the route table, the aggregate and the minifier hash.
		let verification = try KernelFreeze.verify(root: Self.repoRoot)
		#expect(verification.state == .measured)
		#expect(verification.rowCount == 15)
		#expect(verification.notes.count == 1)
		#expect(verification.notes[0].contains("kernel freeze verified: 15 rows"))
		#expect(verification.notes[0].contains("302791/305900"))

		// a fresh measure of the repo tree is byte-identical: a re-emit is a no-op diff.
		let measured = try KernelFreeze.measure(root: Self.repoRoot)
		#expect(measured == manifest)
		#expect(KernelFreeze.canonicalText(of: measured) == text)
	}

	@Test("the placeholder stays a schema-only contract: no rows, empty minifier hash, routes pinned")
	func placeholderContract() throws {
		let manifest = KernelFreeze.placeholder()
		#expect(manifest.state == .placeholder)
		#expect(manifest.schema == 2)
		#expect(manifest.files.isEmpty)
		#expect(manifest.minifierSha256.isEmpty)
		#expect(manifest.kernelVersion == "webui-kernel/1")
		#expect(manifest.minifierVersion == JSMinify.version)
		#expect(manifest.routes == KernelFreeze.routes)
		#expect(manifest.aggregate.servedBytes == 0)
		#expect(manifest.aggregate.ceilingBytes == KernelFreeze.ceilingBytes)
		let text = KernelFreeze.placeholderText
		#expect(text == KernelFreeze.canonicalText(of: KernelFreeze.placeholder()))
		let verification = try KernelFreeze.verify(manifestText: text, root: Self.repoRoot)
		#expect(verification.state == .placeholder)
		#expect(verification.rowCount == 0)
		#expect(verification.notes.count == 1)
		#expect(verification.notes[0].contains("placeholder"))
	}

	@Test("JSMinify.version parity: the manifest pins the minifier version and source the checker reads")
	func minifierParity() throws {
		#expect(JSMinify.version == "jsmin/1")
		#expect(KernelFreeze.placeholder().minifierVersion == JSMinify.version)
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		#expect(manifest.minifierVersion == JSMinify.version)
		#expect(manifest.minifierSha256 == Self.sha256Hex(Array(Self.minifierFixture.utf8)))
		#expect(manifest.minifierSha256.count == 64)
	}

	// MARK: - positive

	@Test("a measured manifest emitted from the tree verifies, every role measured")
	func measuredVerifies() throws {
		let (root, manifest, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		#expect(manifest.state == .measured)
		#expect(manifest.files.count == KernelFreeze.Role.allCases.count)
		let verification = try KernelFreeze.verify(manifestText: text, root: root)
		#expect(verification.state == .measured)
		#expect(verification.rowCount == KernelFreeze.Role.allCases.count)
		#expect(verification.notes.count == 1)

		// the kernel row: source is the raw script, served is JSMinify.minify(source).
		let kernelPath = KernelFreeze.Role.kernel.path
		let kernelRow = try #require(manifest.files.first { $0.role == "kernel" })
		let source = Self.script(for: .kernel)
		let served = try JSMinify.minify(source)
		#expect(kernelRow.path == kernelPath)
		#expect(kernelRow.frozen)
		#expect(kernelRow.sourceBytes == source.utf8.count)
		#expect(kernelRow.servedBytes == served.utf8.count)
		#expect(kernelRow.servedBytes < kernelRow.sourceBytes, "the minifier strips the comment")
		#expect(kernelRow.sourceSha256 == Self.sha256Hex(Array(source.utf8)))
		#expect(kernelRow.servedSha256 == Self.sha256Hex(Array(served.utf8)))
		#expect(kernelRow.gzipBytes > 0)
		#expect(kernelRow.brotliBytes > 0)
		#expect(kernelRow.exports == KernelFreeze.Role.kernel.expectedExports.sorted())

		// the same manifest verifies through the file door (`verify(root:)`).
		let manifestURL = root.appendingPathComponent(KernelFreeze.manifestPath)
		try FileManager.default.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		try text.write(to: manifestURL, atomically: true, encoding: .utf8)
		#expect(try KernelFreeze.verify(root: root) == verification)
	}

	@Test("aggregate is the sum of rows plus installer overhead")
	func aggregateArithmetic() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let rows = manifest.files
		#expect(manifest.aggregate.servedBytes == rows.reduce(0) { $0 + $1.servedBytes } + KernelFreeze.installerOverheadBytes)
		#expect(manifest.aggregate.gzipBytes == rows.reduce(0) { $0 + $1.gzipBytes } + KernelFreeze.installerOverheadGzipBytes)
		#expect(manifest.aggregate.brotliBytes == rows.reduce(0) { $0 + $1.brotliBytes } + KernelFreeze.installerOverheadBrotliBytes)
		#expect(manifest.aggregate.ceilingBytes == Self.headroomPin(manifest.aggregate.servedBytes))
		#expect(manifest.aggregate.ceilingGzipBytes == Self.headroomPin(manifest.aggregate.gzipBytes))
		#expect(manifest.aggregate.ceilingBrotliBytes == Self.headroomPin(manifest.aggregate.brotliBytes))
	}

	@Test("installer overhead is the 3-module shard installer plus its newline separators")
	func installerOverhead() throws {
		// the exact installer `ClientAssets.assemble` builds for the three active modules,
		// and the three `\n` separators that join it to its fragments.
		let base = "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
		let keys = ["islands", "extensions", "upload"]
		let lines = keys.map { key in
			"if(window.WebUIEngineExtModules[\"\(key)\"]){stops.push(window.WebUIEngineExtModules[\"\(key)\"](host));}"
		}
		let installer = base + lines.joined(separator: "\n")
			+ "\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		let overhead = installer + String(repeating: "\n", count: keys.count)
		#expect(overhead.utf8.count == KernelFreeze.installerOverheadBytes)
		let gz = try #require(gzip(overhead))
		let br = try #require(brotli(overhead))
		#expect(gz.count == KernelFreeze.installerOverheadGzipBytes)
		#expect(br.count == KernelFreeze.installerOverheadBrotliBytes)
	}

	// MARK: - roles

	@Test("the role set declares every shipped js surface: fifteen roles incl. the four live feature shards")
	func roleSetCoversEveryShippedScript() throws {
		// WA-20 deleted the joined kernel partials and declared the four live
		// feature shards WA-HR3 found undeclared; the role set now names every
		// `.js` under designer/assets/** plus passkeys.
		#expect(KernelFreeze.Role.allCases.count == 15)
		#expect(Set(KernelFreeze.Role.allCases.map(\.path)).count == KernelFreeze.Role.allCases.count,
			"two roles name one path")
		for role in [KernelFreeze.Role.featureA11yExt, .featureDnd, .featureSelection, .featureSplit] {
			#expect(role.rawValue.hasPrefix("feature-"))
			#expect(role.path.hasPrefix("designer/assets/engine/features/"))
			#expect(!role.isFrozen, "a feature shard is ratcheted, not frozen")
			#expect(role.expectedExports.isEmpty)
		}
		// a measured fixture manifest names every role path: the unknown-file scan
		// in verify only passes when the role set is complete.
		let root = try Self.fixture()
		defer { try? FileManager.default.removeItem(at: root) }
		let manifest = try KernelFreeze.measure(root: root)
		#expect(manifest.files.count == KernelFreeze.Role.allCases.count)
		#expect(Set(manifest.files.map(\.role)) == Set(KernelFreeze.Role.allCases.map(\.rawValue)))

		// route ownership: the five frozen drivers, shell, dev hud and passkeys each
		// own a /ui/*.js route; the seven feature shards ship through the client shard.
		let routed = KernelFreeze.Role.allCases.filter(\.hasOwnRoute)
		let shardOnly = KernelFreeze.Role.allCases.filter { !$0.hasOwnRoute }
		#expect(routed.count == 8)
		#expect(shardOnly.count == 7)
		for role in shardOnly { #expect(role.rawValue.hasPrefix("feature-")) }
		let routeTargets = Set(KernelFreeze.routes.values)
		for role in routed {
			let name = role.path.split(separator: "/").last.map(String.init) ?? role.path
			#expect(routeTargets.contains(name), "routed role \(role.rawValue) has no route")
		}
		#expect(routeTargets.count == 8)
		for target in routeTargets {
			#expect(!shardOnly.contains { $0.path.hasSuffix("/" + target) },
				"feature shard \(target) must not own a /ui route")
		}
	}

	@Test("the route table matches every /ui route the server answers and the client shard prefix covers the feature rows")
	func routeTableMatchesServerSource() throws {
		// read the actual route table: eight exact /ui/*.js routes in AssetRoutes.swift
		// plus the host-registered passkeys route; the feature shards are assembled into
		// the /__assets/client.<tag>.js prefix route instead of one route each.
		let assetRoutes = try String(
			contentsOf: Self.repoRoot.appendingPathComponent("Sources/WebUIServer/AssetRoutes.swift"),
			encoding: .utf8
		)
		let passkeyViews = try String(
			contentsOf: Self.repoRoot.appendingPathComponent("Sources/WebUIAuth/PasskeyViews.swift"),
			encoding: .utf8
		)
		#expect(assetRoutes.contains(".exact(\"/ui/webui-kernel.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-engine.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-anchor-fallback.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-abi-surface.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-abi-link.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-worker.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-dev-hud.js\")"))
		#expect(assetRoutes.contains(".exact(\"/ui/webui-shell.js\")"))
		#expect(assetRoutes.contains(".prefix(\"/__assets/client.\")"))
		#expect(KernelFreeze.clientShardRoutePrefix == "/__assets/client.")
		#expect(passkeyViews.contains("public static let scriptPath = \"/ui/passkeys.js\""))
		// every server exact route is declared, and the only route without an
		// AssetRoutes `.exact` row is the host-registered passkeys path.
		var serverRoutes: Set<String> = []
		for url in KernelFreeze.routes.keys where url != "/ui/passkeys.js" {
			serverRoutes.insert(url)
			#expect(assetRoutes.contains(".exact(\"\(url)\")"), "\(url) is declared but not routed")
		}
		#expect(serverRoutes.count == 8)
		#expect(KernelFreeze.routes.keys.contains("/ui/passkeys.js"))

		// WA-HR3 L4 reverse scan: every `.exact("/ui/*.js")` route the server source
		// declares must be pinned — a new alias to an existing measured row would
		// otherwise be served outside `KernelFreeze.routes` where verify never sees it.
		var declaredExact: Set<String> = []
		for match in assetRoutes.matches(of: /\.exact\("(\/ui\/[^"]+\.js)"\)/) {
			declaredExact.insert(String(match.output.1))
		}
		#expect(declaredExact.count == 8, "AssetRoutes declares \(declaredExact.count) /ui/*.js exact routes: \(declaredExact.sorted())")
		#expect(!declaredExact.contains("/ui/passkeys.js"), "passkeys is host-registered, not an AssetRoutes row")
		let pinnedExceptPasskeys = Set(KernelFreeze.routes.keys.filter { $0 != "/ui/passkeys.js" })
		#expect(
			declaredExact == pinnedExceptPasskeys,
			"server /ui/*.js routes \(declaredExact.sorted()) != pinned \(pinnedExceptPasskeys.sorted())"
		)
	}

	// MARK: - determinism

	@Test("emit twice is byte-identical: rows sorted by path, keys sorted, exports sorted")
	func emitDeterministic() throws {
		let root = try Self.fixture()
		defer { try? FileManager.default.removeItem(at: root) }
		let first = root.appendingPathComponent("one.json")
		let second = root.appendingPathComponent("two.json")
		let one = try KernelFreeze.emit(root: root, to: first)
		let two = try KernelFreeze.emit(root: root, to: second)
		#expect(one == two)
		#expect(try Data(contentsOf: first) == (try Data(contentsOf: second)))
		#expect(one.files.map(\.path) == one.files.map(\.path).sorted())
		for row in one.files {
			#expect(row.exports == row.exports.sorted())
		}

		let text = try String(contentsOf: first, encoding: .utf8)
		#expect(text == KernelFreeze.canonicalText(of: one))
		#expect(text.hasPrefix("{\n  \"aggregate\": {\n"))
		#expect(text.hasSuffix("}\n"))
		// top-level keys appear in utf-8 sorted order.
		var cursor = text.startIndex
		for key in ["\"aggregate\"", "\"files\"", "\"kernelVersion\"", "\"minifierSha256\"", "\"minifierVersion\"", "\"routes\"", "\"schema\"", "\"state\""] {
			guard let range = text.range(of: key, range: cursor..<text.endIndex) else {
				Issue.record("missing key \(key)")
				return
			}
			cursor = range.upperBound
		}
	}

	@Test("the write path is gated on WEBUI_KERNEL_FREEZE_EMIT=1")
	func emitGate() throws {
		let root = try Self.fixture()
		defer { try? FileManager.default.removeItem(at: root) }
		let target = root.appendingPathComponent("out.json")
		#expect(try KernelFreeze.emitIfRequested(root: root, to: target, environment: [:]) == false)
		#expect(!FileManager.default.fileExists(atPath: target.path))
		#expect(try KernelFreeze.emitIfRequested(
			root: root, to: target, environment: [KernelFreeze.emitEnvironmentKey: "0"]
		) == false)
		#expect(!FileManager.default.fileExists(atPath: target.path))
		#expect(try KernelFreeze.emitIfRequested(
			root: root, to: target, environment: [KernelFreeze.emitEnvironmentKey: "1"]
		) == true)
		let written = try String(contentsOf: target, encoding: .utf8)
		#expect(written == KernelFreeze.canonicalText(of: try KernelFreeze.measure(root: root)))
	}

	// MARK: - negatives: hashes and bytes

	@Test("a source hash mismatch is refused naming file, expected and actual")
	func sourceHashMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let kernelPath = KernelFreeze.Role.kernel.path
		let actual = Self.sha256Hex(Array(Self.script(for: .kernel).utf8))
		let zero = String(repeating: "0", count: 64)
		let tampered = Self.copy(manifest, files: manifest.files.map {
			$0.role == "kernel" ? Self.copy($0, sourceSha256: zero) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root)
			== .sourceHashMismatch(path: kernelPath, expected: zero, actual: actual))
	}

	@Test("a served hash mismatch is refused naming file, expected and actual")
	func servedHashMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let linkPath = KernelFreeze.Role.link.path
		let actual = Self.sha256Hex(Array(try JSMinify.minify(Self.script(for: .link)).utf8))
		let zero = String(repeating: "0", count: 64)
		let tampered = Self.copy(manifest, files: manifest.files.map {
			$0.role == "link" ? Self.copy($0, servedSha256: zero) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root)
			== .servedHashMismatch(path: linkPath, expected: zero, actual: actual))
	}

	@Test("source and served byte counts are recomputed and refused when stale")
	func byteCountMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let surfacePath = KernelFreeze.Role.surface.path
		let surface = try #require(manifest.files.first { $0.role == "surface" })
		let sourceTampered = Self.copy(manifest, files: manifest.files.map {
			$0.role == "surface" ? Self.copy($0, sourceBytes: $0.sourceBytes + 1) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: sourceTampered), root: root)
			== .sourceBytesMismatch(path: surfacePath, expected: surface.sourceBytes + 1, actual: surface.sourceBytes))
		let servedTampered = Self.copy(manifest, files: manifest.files.map {
			$0.role == "surface" ? Self.copy($0, servedBytes: $0.servedBytes + 1) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: servedTampered), root: root)
			== .servedBytesMismatch(path: surfacePath, expected: surface.servedBytes + 1, actual: surface.servedBytes))
	}

	@Test("the compressed columns are recomputed from the served bytes and refused when understated (WA-HR3 L3)")
	func compressedBytesMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let linkPath = KernelFreeze.Role.link.path
		let link = try #require(manifest.files.first { $0.role == "link" })
		#expect(link.gzipBytes > 0 && link.brotliBytes > 0)
		// an understated gzip size is refused naming the row, the column and both values.
		let gzipTampered = Self.copy(manifest, files: manifest.files.map {
			$0.role == "link" ? Self.copy($0, gzipBytes: $0.gzipBytes - 1) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: gzipTampered), root: root)
			== .compressedBytesMismatch(
				path: linkPath,
				field: "gzipBytes",
				expected: link.gzipBytes - 1,
				actual: link.gzipBytes
			))
		// zeroing every row's compressed columns (the re-canonicalized manifest that
		// used to verify green) is refused on the first row that carries bytes.
		let zeroed = Self.copy(manifest, files: manifest.files.map {
			Self.copy($0, gzipBytes: 0, brotliBytes: 0)
		})
		let zeroFailure = Self.verifyFailure(KernelFreeze.canonicalText(of: zeroed), root: root)
		guard case .compressedBytesMismatch(let path, let field, let expected, let actual) = zeroFailure else {
			Issue.record("expected compressedBytesMismatch for a zeroed compressed column, got \(String(describing: zeroFailure))")
			return
		}
		#expect(path == manifest.files[0].path)
		#expect(field == "gzipBytes")
		#expect(expected == 0)
		#expect(actual > 0)
	}

	@Test("a manifest whose row names a file that is not on disk is refused")
	func missingFile() throws {
		let (root, _, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let workerPath = KernelFreeze.Role.worker.path
		try FileManager.default.removeItem(at: root.appendingPathComponent(workerPath))
		#expect(Self.verifyFailure(text, root: root) == .missingFile(workerPath))
		// and measure refuses a missing *frozen* driver outright (the ratcheted case is a
		// retired zero row, tested below).
		let kernelPath = KernelFreeze.Role.kernel.path
		let missingRoot = try Self.fixture()
		defer { try? FileManager.default.removeItem(at: missingRoot) }
		try FileManager.default.removeItem(at: missingRoot.appendingPathComponent(kernelPath))
		#expect(throws: KernelFreeze.Failure.missingFile(kernelPath)) {
			_ = try KernelFreeze.measure(root: missingRoot)
		}
	}

	// MARK: - negatives: uniqueness and identity

	@Test("a duplicate path is refused")
	func duplicatePath() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let shell = try #require(manifest.files.first { $0.role == "shell" })
		let tampered = Self.copy(manifest, files: manifest.files + [shell])
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root) == .duplicatePath(shell.path))
	}

	@Test("a duplicate role is refused")
	func duplicateRole() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let shell = try #require(manifest.files.first { $0.role == "shell" })
		let renamed = Self.copy(shell, path: "designer/assets/webui-shell-copy.js")
		let tampered = Self.copy(manifest, files: manifest.files + [renamed])
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root) == .duplicateRole("shell"))
	}

	@Test("an unknown role, a role/path mismatch, a frozen-flag mismatch and a traversal path are refused")
	func rowIdentityRefusals() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		let stranger = KernelFreeze.Row(
			path: "designer/assets/mystery.js", role: "mystery", frozen: false,
			sourceSha256: "", servedSha256: "", sourceBytes: 0, servedBytes: 0,
			gzipBytes: 0, brotliBytes: 0, exports: []
		)
		let unknown = Self.copy(manifest, files: manifest.files + [stranger])
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: unknown), root: root) == .unknownRole("mystery"))

		let moved = Self.copy(manifest, files: manifest.files.map {
			$0.role == "shell" ? Self.copy($0, path: "designer/assets/webui-shell-moved.js") : $0
		})
		guard case .malformedManifest? = Self.verifyFailure(KernelFreeze.canonicalText(of: moved), root: root) else {
			Issue.record("expected malformedManifest for a role/path mismatch")
			return
		}

		let unfrozen = Self.copy(manifest, files: manifest.files.map {
			$0.role == "kernel" ? Self.copy($0, frozen: false) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: unfrozen), root: root)
			== .frozenFlagMismatch(role: "kernel", expected: true, found: false))

		let traversal = Self.copy(manifest, files: manifest.files.map {
			$0.role == "shell" ? Self.copy($0, path: "designer/assets/../webui-shell.js") : $0
		})
		let traversalFailure = Self.verifyFailure(KernelFreeze.canonicalText(of: traversal), root: root)
		guard case .unsafePath? = traversalFailure else {
			Issue.record("expected unsafePath for a traversal path, got \(String(describing: traversalFailure))")
			return
		}
	}

	@Test("a measured manifest missing a frozen role is refused")
	func missingFrozenRole() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let withoutKernel = Self.copy(manifest, files: manifest.files.filter { $0.role != "kernel" })
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: withoutKernel), root: root) == .missingRole("kernel"))
	}

	// MARK: - negatives: unknown files

	@Test("a js file under designer/assets not in the manifest is refused; non-js files are ignored")
	func unknownFileOnDisk() throws {
		let (root, _, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		// a non-js file (and the manifest itself, which is json) never trips the scan.
		try "not javascript".write(to: root.appendingPathComponent("designer/assets/notes.txt"), atomically: true, encoding: .utf8)
		try FileManager.default.createDirectory(
			at: root.appendingPathComponent("designer/assets/engine/features"), withIntermediateDirectories: true
		)
		try "{}\n".write(
			to: root.appendingPathComponent("designer/assets/engine/kernel-notes.json"),
			atomically: true, encoding: .utf8
		)
		#expect(try KernelFreeze.verify(manifestText: text, root: root).state == .measured)

		// a stray js file in a nested directory is refused by its path.
		let strayPath = "designer/assets/engine/features/00-extra.js"
		try "window.stray = 1;\n".write(to: root.appendingPathComponent(strayPath), atomically: true, encoding: .utf8)
		#expect(Self.verifyFailure(text, root: root) == .unknownFile(strayPath))

		// a stray js file at the assets root is refused too.
		try FileManager.default.removeItem(at: root.appendingPathComponent(strayPath))
		try "window.stray = 1;\n".write(to: root.appendingPathComponent("designer/assets/stray.js"), atomically: true, encoding: .utf8)
		#expect(Self.verifyFailure(text, root: root) == .unknownFile("designer/assets/stray.js"))
	}

	@Test("the passkeys asset must be a manifest row when it exists on disk")
	func passkeysUnknown() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let withoutPasskeys = Self.copy(manifest, files: manifest.files.filter { $0.role != "passkeys" })
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: withoutPasskeys), root: root)
			== .unknownFile(KernelFreeze.passkeysPath))
	}

	@Test("the passkeys row is served as its source bytes — served == source (WA-HR3 M4)")
	func passkeysServedEqualsSource() throws {
		let (root, manifest, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let row = try #require(manifest.files.first { $0.role == "passkeys" })
		let source = Self.script(for: .passkeys)
		let minified = try JSMinify.minify(source)
		// the fixture script has a comment the minifier strips, so the two differ: the
		// passkeys row must record the SOURCE bytes, not the minified ones.
		#expect(minified.utf8.count < source.utf8.count)
		#expect(row.sourceBytes == source.utf8.count)
		#expect(row.servedBytes == source.utf8.count)
		#expect(row.servedBytes == row.sourceBytes)
		#expect(row.servedSha256 == row.sourceSha256)
		#expect(row.servedSha256 == Self.sha256Hex(Array(source.utf8)))
		#expect(row.servedSha256 != Self.sha256Hex(Array(minified.utf8)))
		#expect(row.gzipBytes > 0 && row.brotliBytes > 0)
		// every other row still ships minified: the kernel differs from its source.
		let kernelRow = try #require(manifest.files.first { $0.role == "kernel" })
		#expect(kernelRow.servedBytes < kernelRow.sourceBytes)
		// the manifest verifies against the tree with the served == source contract.
		let verification = try KernelFreeze.verify(manifestText: text, root: root)
		#expect(verification.state == .measured)
		// a manifest that recorded the minified passkeys bytes is refused.
		let minifiedRow = Self.copy(
			row,
			servedSha256: Self.sha256Hex(Array(minified.utf8)),
			servedBytes: minified.utf8.count
		)
		let wrong = Self.copy(
			manifest,
			files: manifest.files.map { $0.role == "passkeys" ? minifiedRow : $0 },
			aggregate: Self.copy(
				manifest.aggregate,
				servedBytes: manifest.aggregate.servedBytes - (row.servedBytes - minified.utf8.count)
			)
		)
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: wrong), root: root)
			== .servedHashMismatch(
				path: KernelFreeze.passkeysPath,
				expected: Self.sha256Hex(Array(minified.utf8)),
				actual: Self.sha256Hex(Array(source.utf8))
			))
	}

	@Test("a retired ratcheted module is a zero row: absent passes, a reappearing file is refused")
	func retiredModule() throws {
		let root = try Self.fixture()
		defer { try? FileManager.default.removeItem(at: root) }
		let islandsPath = KernelFreeze.Role.featureIslands.path
		try FileManager.default.removeItem(at: root.appendingPathComponent(islandsPath))
		let manifest = try KernelFreeze.measure(root: root)
		let row = try #require(manifest.files.first { $0.role == "feature-islands" })
		#expect(row.isRetired)
		#expect(row.sourceBytes == 0 && row.servedBytes == 0 && row.gzipBytes == 0 && row.brotliBytes == 0)
		#expect(row.sourceSha256.isEmpty && row.servedSha256.isEmpty)
		let text = KernelFreeze.canonicalText(of: manifest)
		#expect(try KernelFreeze.verify(manifestText: text, root: root).state == .measured)

		// the file reappears: the retired zero row refuses it (it is declared, so this is
		// not the unknown-file case).
		try Self.script(for: .featureIslands).write(to: root.appendingPathComponent(islandsPath), atomically: true, encoding: .utf8)
		#expect(Self.verifyFailure(text, root: root) == .retiredFilePresent(islandsPath))
	}

	// MARK: - negatives: exports and versions

	@Test("a frozen export list that drifts from the static map is refused")
	func frozenExportMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		let expectedKernel = KernelFreeze.Role.kernel.expectedExports.sorted()
		let trimmed = expectedKernel.filter { $0 != "ws_send_binary" }
		let kernelDrift = Self.copy(manifest, files: manifest.files.map {
			$0.role == "kernel" ? Self.copy($0, exports: trimmed) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: kernelDrift), root: root)
			== .exportMismatch(role: "kernel", expected: expectedKernel, found: trimmed))

		// the surface alias `WebUIEngineGfx` is part of the frozen surface.
		let expectedSurface = KernelFreeze.Role.surface.expectedExports.sorted()
		let withoutAlias = expectedSurface.filter { $0 != "WebUIEngineGfx" }
		let surfaceDrift = Self.copy(manifest, files: manifest.files.map {
			$0.role == "surface" ? Self.copy($0, exports: withoutAlias) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: surfaceDrift), root: root)
			== .exportMismatch(role: "surface", expected: expectedSurface, found: withoutAlias))

		// the worker's frozen surface is "no globals": a leaked global is refused.
		let workerDrift = Self.copy(manifest, files: manifest.files.map {
			$0.role == "worker" ? Self.copy($0, exports: ["leakedGlobal"]) : $0
		})
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: workerDrift), root: root)
			== .exportMismatch(role: "worker", expected: [], found: ["leakedGlobal"]))

		// a ratcheted row has no frozen export contract; its list is not compared.
		let ratcheted = Self.copy(manifest, files: manifest.files.map {
			$0.role == "shell" ? Self.copy($0, exports: ["anything"]) : $0
		})
		#expect(try KernelFreeze.verify(manifestText: KernelFreeze.canonicalText(of: ratcheted), root: root).state == .measured)
	}

	@Test("a stale minifier source sha-256 is refused naming the source file")
	func minifierHashMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let zero = String(repeating: "0", count: 64)
		let tampered = Self.copy(manifest, minifierSha256: zero)
		let actual = Self.sha256Hex(Array(Self.minifierFixture.utf8))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root)
			== .minifierHashMismatch(expected: zero, found: actual))

		// the other direction: the minifier source moved under a manifest that pins the old
		// digest — the failure names the same source and carries the ceremony hint.
		let minifierURL = root.appendingPathComponent(KernelFreeze.minifierSourcePath)
		try "// edited minifier source\n".write(to: minifierURL, atomically: true, encoding: .utf8)
		let edited = Self.sha256Hex(Array("// edited minifier source\n".utf8))
		let failure = Self.verifyFailure(KernelFreeze.canonicalText(of: manifest), root: root)
		#expect(failure == .minifierHashMismatch(expected: manifest.minifierSha256, found: edited))
		#expect(failure?.description.contains("Sources/WebUIBuild/JSMinify.swift") == true)
		#expect(failure?.description.contains(KernelFreeze.emitEnvironmentKey) == true)
	}

	@Test("a stale minifierVersion or kernelVersion is refused")
	func versionMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		let staleMinifier = Self.copy(manifest, minifierVersion: "jsmin/0")
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: staleMinifier), root: root)
			== .minifierVersionMismatch(expected: JSMinify.version, found: "jsmin/0"))

		let staleKernel = Self.copy(manifest, kernelVersion: "webui-kernel/0")
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: staleKernel), root: root)
			== .kernelVersionMismatch(expected: KernelFreeze.kernelVersion, found: "webui-kernel/0"))
	}

	// MARK: - negatives: aggregate arithmetic and ceilings

	@Test("aggregate arithmetic is checked: a re-pinned sum, gzip or brotli is refused")
	func aggregateMismatch() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let aggregate = manifest.aggregate

		let served = Self.copy(manifest, aggregate: Self.copy(aggregate, servedBytes: aggregate.servedBytes + 1))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: served), root: root)
			== .aggregateMismatch(field: "servedBytes", expected: aggregate.servedBytes, found: aggregate.servedBytes + 1))

		let gzip = Self.copy(manifest, aggregate: Self.copy(aggregate, gzipBytes: aggregate.gzipBytes + 7))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: gzip), root: root)
			== .aggregateMismatch(field: "gzipBytes", expected: aggregate.gzipBytes, found: aggregate.gzipBytes + 7))

		let brotli = Self.copy(manifest, aggregate: Self.copy(aggregate, brotliBytes: aggregate.brotliBytes + 3))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: brotli), root: root)
			== .aggregateMismatch(field: "brotliBytes", expected: aggregate.brotliBytes, found: aggregate.brotliBytes + 3))

		// dropping a row and rebalancing the aggregate keeps the arithmetic true, but the
		// file is still on disk and no longer declared: the unknown-file scan refuses it.
		let devHud = try #require(manifest.files.first { $0.role == "dev-hud" })
		let rebalanced = Self.copy(
			manifest,
			files: manifest.files.filter { $0.role != "dev-hud" },
			aggregate: Self.copy(aggregate, servedBytes: aggregate.servedBytes - devHud.servedBytes)
		)
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: rebalanced), root: root)
			== .unknownFile(KernelFreeze.Role.devHud.path))
	}

	@Test("ceilings are pinned to the headroom policy and capped in code: a re-pinned or off-policy ceiling is refused")
	func ceilingRepinned() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		let aggregate = manifest.aggregate
		let repinned = Self.copy(manifest, aggregate: Self.copy(aggregate, ceilingBytes: 999_999))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: repinned), root: root)
			== .ceilingMismatch(field: "ceilingBytes", expected: Self.headroomPin(aggregate.servedBytes), found: 999_999))
		let repinnedGzip = Self.copy(manifest, aggregate: Self.copy(aggregate, ceilingGzipBytes: 1))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: repinnedGzip), root: root)
			== .ceilingMismatch(field: "ceilingGzipBytes", expected: Self.headroomPin(aggregate.gzipBytes), found: 1))
		let repinnedBrotli = Self.copy(manifest, aggregate: Self.copy(aggregate, ceilingBrotliBytes: 1))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: repinnedBrotli), root: root)
			== .ceilingMismatch(field: "ceilingBrotliBytes", expected: Self.headroomPin(aggregate.brotliBytes), found: 1))
		// D-B5-4: a ceiling held TIGHTER than headroomPin is also off-policy and refused
		// (the old WA-22 301,500 held ceiling is no longer accepted).
		let held = Self.copy(manifest, aggregate: Self.copy(aggregate, ceilingBytes: Self.headroomPin(aggregate.servedBytes) - 100))
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: held), root: root)
			== .ceilingMismatch(field: "ceilingBytes", expected: Self.headroomPin(aggregate.servedBytes), found: Self.headroomPin(aggregate.servedBytes) - 100))
	}

	@Test("an aggregate over its ceiling fails even with correct arithmetic")
	func ceilingExceeded() throws {
		// a big kernel pushes the served aggregate over its pinned ceiling.
		let big = String(repeating: "window.big=1;", count: 40_000)
		let root = try Self.fixture(kernel: big)
		defer { try? FileManager.default.removeItem(at: root) }
		let manifest = try KernelFreeze.measure(root: root)
		#expect(manifest.aggregate.servedBytes > KernelFreeze.ceilingBytes)
		let text = KernelFreeze.canonicalText(of: manifest)
		#expect(Self.verifyFailure(text, root: root)
			== .ceilingExceeded(field: "servedBytes", measured: manifest.aggregate.servedBytes, ceiling: KernelFreeze.ceilingBytes))
	}

	// MARK: - negatives: routes

	@Test("a route that names no measured row basename is refused")
	func routeTargetMissing() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		var routes = manifest.routes
		routes["/ui/ghost.js"] = "ghost.js"
		let tampered = Self.copy(manifest, routes: routes)
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root)
			== .routeTargetMissing(url: "/ui/ghost.js", target: "ghost.js"))
	}

	@Test("a missing required route is refused: an unrouted row names the row, a dropped alias names the route")
	func routeMissing() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		// dropping the shell's only route leaves the shell row unrouted.
		var withoutShell = manifest.routes
		withoutShell.removeValue(forKey: "/ui/webui-shell.js")
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: Self.copy(manifest, routes: withoutShell)), root: root)
			== .rowHasNoRoute(role: "shell"))

		// the kernel answers two routes; dropping the alias still leaves it covered, so
		// the completeness check names the missing route.
		var withoutAlias = manifest.routes
		withoutAlias.removeValue(forKey: "/ui/webui-engine.js")
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: Self.copy(manifest, routes: withoutAlias)), root: root)
			== .routeMissing(url: "/ui/webui-engine.js"))

		// retargeting a route away from its row leaves that row unrouted.
		var retargeted = manifest.routes
		retargeted["/ui/webui-shell.js"] = "webui-kernel.js"
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: Self.copy(manifest, routes: retargeted)), root: root)
			== .rowHasNoRoute(role: "shell"))

		// an empty route table is refused: the first routed row (passkeys, sorted by
		// path) is uncovered before the completeness check.
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: Self.copy(manifest, routes: [:])), root: root)
			== .rowHasNoRoute(role: "passkeys"))
	}

	@Test("an extra route outside the pinned table is refused even when it names a measured row")
	func routeUnknown() throws {
		let (root, manifest, _) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }
		var routes = manifest.routes
		routes["/ui/webui-extra.js"] = "webui-kernel.js"
		let tampered = Self.copy(manifest, routes: routes)
		#expect(Self.verifyFailure(KernelFreeze.canonicalText(of: tampered), root: root)
			== .routeUnknown(url: "/ui/webui-extra.js"))
	}

	// MARK: - negatives: canonical form

	@Test("a non-canonical manifest is refused: shuffled keys, unsorted rows, missing newline")
	func nonCanonicalRefusals() throws {
		let (root, manifest, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		// two top-level keys swapped: still valid json, not the canonical byte order.
		let kernelLine = "  \"kernelVersion\": \"webui-kernel/1\",\n"
		let minifierLine = "  \"minifierSha256\": \"\(manifest.minifierSha256)\",\n"
		#expect(text.contains(kernelLine + minifierLine))
		let swappedKeys = text.replacingOccurrences(of: kernelLine + minifierLine, with: minifierLine + kernelLine)
		#expect(swappedKeys != text)
		let keyFailure = Self.verifyFailure(swappedKeys, root: root)
		guard case .nonCanonical? = keyFailure else {
			Issue.record("expected nonCanonical for shuffled keys, got \(String(describing: keyFailure))")
			return
		}

		// rows in reverse order: same rows, same semantics, unsorted bytes.
		guard let filesStart = text.range(of: "\"files\": [\n"),
			let filesEnd = text.range(of: "\n  ],\n") else {
			Issue.record("could not locate the files array in the canonical text")
			return
		}
		let body = String(text[filesStart.upperBound..<filesEnd.lowerBound])
		var rows: [String] = []
		var current: [String] = []
		for line in body.components(separatedBy: "\n") {
			current.append(line)
			if line == "    }," || line == "    }" {
				rows.append(current.joined(separator: "\n"))
				current = []
			}
		}
		#expect(rows.count == KernelFreeze.Role.allCases.count)
		let stripped = rows.map { $0.hasSuffix(",") ? String($0.dropLast()) : $0 }
		let unsortedBody = stripped.reversed().joined(separator: ",\n")
		let unsortedRows = String(text[..<filesStart.upperBound]) + unsortedBody + String(text[filesEnd.lowerBound...])
		#expect(unsortedRows != text)
		let rowFailure = Self.verifyFailure(unsortedRows, root: root)
		guard case .nonCanonical? = rowFailure else {
			Issue.record("expected nonCanonical for unsorted rows, got \(String(describing: rowFailure))")
			return
		}

		// a missing trailing newline is not canon.
		let noNewline = String(text.dropLast())
		let newlineFailure = Self.verifyFailure(noNewline, root: root)
		guard case .nonCanonical? = newlineFailure else {
			Issue.record("expected nonCanonical for a missing newline, got \(String(describing: newlineFailure))")
			return
		}
	}

	// MARK: - negatives: structure

	@Test("structural refusals: bad json, unknown keys, wrong types, unsupported schema, unknown state")
	func structuralRefusals() throws {
		let (root, _, text) = try Self.emitted()
		defer { try? FileManager.default.removeItem(at: root) }

		guard case .malformedJSON? = Self.verifyFailure("{ \"schema\": 2", root: root) else {
			Issue.record("expected malformedJSON for a truncated object")
			return
		}
		guard case .malformedJSON? = Self.verifyFailure(text + " trailing", root: root) else {
			Issue.record("expected malformedJSON for trailing bytes")
			return
		}
		guard case .malformedManifest? = Self.verifyFailure(text.replacingOccurrences(
			of: "\"schema\": 2", with: "\"schema\": 2, \"extra\": 1"
		), root: root) else {
			Issue.record("expected malformedManifest for an unknown top-level key")
			return
		}
		guard case .malformedManifest? = Self.verifyFailure(text.replacingOccurrences(
			of: "\"state\": \"measured\"", with: "\"state\": \"draft\""
		), root: root) else {
			Issue.record("expected malformedManifest for an unknown state")
			return
		}
		#expect(Self.verifyFailure(text.replacingOccurrences(of: "\"schema\": 2", with: "\"schema\": 3"), root: root)
			== .unsupportedSchema(3))
		guard case .malformedManifest? = Self.verifyFailure(text.replacingOccurrences(
			of: "\"schema\": 2", with: "\"schema\": \"2\""
		), root: root) else {
			Issue.record("expected malformedManifest for a string schema")
			return
		}
		guard case .malformedManifest? = Self.verifyFailure(text.replacingOccurrences(
			of: "\"minifierSha256\": \"", with: "\"minifierSha256\": 7, \"x\": \""
		), root: root) else {
			Issue.record("expected malformedManifest for a non-string minifierSha256")
			return
		}
		let parsed = try KernelFreeze.parse(text)
		let served = parsed.aggregate.servedBytes
		guard case .malformedManifest? = Self.verifyFailure(text.replacingOccurrences(
			of: "\"servedBytes\": \(served)",
			with: "\"servedBytes\": \"0\""
		), root: root) else {
			Issue.record("expected malformedManifest for a string aggregate field")
			return
		}
		// an unknown top-level key fails parse directly, before verify.
		#expect(throws: KernelFreeze.Failure.self) {
			_ = try KernelFreeze.parse(text.replacingOccurrences(of: "\"schema\": 2", with: "\"schema\": 2, \"extra\": 1"))
		}
	}
}
