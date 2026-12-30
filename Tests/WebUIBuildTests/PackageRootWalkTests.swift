import Foundation
import Testing

/// the asset tool's package-root walk (WA-HR3 L8): a build-tool manifest under a custom
/// scratch (`--scratch-path .build/release-gate`) sits nine levels below the package
/// root, so the walk must reach it instead of falling back to the working directory.
///
/// the probe is the islands embed mode: its failure wording distinguishes the two
/// outcomes — a resolved artifact with a stale digest reports `artifact sha-256`, while
/// a cwd fallback reports a missing artifact at `<cwd>/.build/out/…`.
@Suite("asset tool package root walk")
struct PackageRootWalkTests {

	@Test("a release-gate scratch manifest resolves the package root from an unrelated cwd (WA-HR3 L8)",
	      .enabled(if: assetToolAvailable, assetToolUnavailableNote))
	func releaseGateScratchResolvesPackageRoot() throws {
		let scratch = try assetToolScratch(prefix: "webui-package-root")
		defer { try? FileManager.default.removeItem(atPath: scratch) }

		let pkg = scratch + "/pkg"
		let cwd = scratch + "/cwd"
		try FileManager.default.createDirectory(atPath: pkg, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(atPath: cwd, withIntermediateDirectories: true)
		// the anchor: a Package.swift at the package root, and none in the cwd.
		try writeAssetToolInput("// swift-tools-version: 6.0\n", to: pkg + "/Package.swift")

		let artifactRelative = ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm"
		let artifact = pkg + "/" + artifactRelative
		try FileManager.default.createDirectory(
			atPath: (artifact as NSString).deletingLastPathComponent,
			withIntermediateDirectories: true
		)
		let payload = Data("package-root-walk".utf8)
		try payload.write(to: URL(fileURLWithPath: artifact))

		// the manifest the build tool writes under the release-gate scratch: nine
		// levels below the package root (`.build/release-gate/plugins/outputs/<pkg>/
		// WebUI/destination/WebUIBuildPlugin/IslandsManifest.json`).
		let manifest = pkg
			+ "/.build/release-gate/plugins/outputs/demo/WebUI/destination/WebUIBuildPlugin/IslandsManifest.json"
		try FileManager.default.createDirectory(
			atPath: (manifest as NSString).deletingLastPathComponent,
			withIntermediateDirectories: true
		)
		// the digest is deliberately stale: a resolved artifact reports `artifact sha-256`,
		// a cwd fallback reports `missing artifact`.
		try Self.manifest(size: payload.count, digest: String(repeating: "0", count: 64), artifact: artifactRelative)
			.write(to: URL(fileURLWithPath: manifest), atomically: true, encoding: .utf8)

		let result = try Self.run(in: cwd, ["--islands-manifest", manifest, "--islands-output", scratch + "/out.swift"])
		#expect(result.status == 1, "the stale digest must fail the embed: \(result.out)")
		#expect(result.out.contains("artifact sha-256"), "the walk did not resolve the package root: \(result.out)")
		#expect(!result.out.contains("missing artifact"), "the walk fell back to the cwd: \(result.out)")
	}

	@Test("the default .build manifest layout also resolves the package root (WA-HR3 L8)",
	      .enabled(if: assetToolAvailable, assetToolUnavailableNote))
	func defaultScratchResolvesPackageRoot() throws {
		let scratch = try assetToolScratch(prefix: "webui-package-root-default")
		defer { try? FileManager.default.removeItem(atPath: scratch) }

		let pkg = scratch + "/pkg"
		let cwd = scratch + "/cwd"
		try FileManager.default.createDirectory(atPath: pkg, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(atPath: cwd, withIntermediateDirectories: true)
		try writeAssetToolInput("// swift-tools-version: 6.0\n", to: pkg + "/Package.swift")

		let artifactRelative = ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm"
		let artifact = pkg + "/" + artifactRelative
		try FileManager.default.createDirectory(
			atPath: (artifact as NSString).deletingLastPathComponent,
			withIntermediateDirectories: true
		)
		let payload = Data("package-root-walk-default".utf8)
		try payload.write(to: URL(fileURLWithPath: artifact))

		let manifest = pkg
			+ "/.build/plugins/outputs/demo/WebUI/destination/WebUIBuildPlugin/IslandsManifest.json"
		try FileManager.default.createDirectory(
			atPath: (manifest as NSString).deletingLastPathComponent,
			withIntermediateDirectories: true
		)
		try Self.manifest(size: payload.count, digest: String(repeating: "0", count: 64), artifact: artifactRelative)
			.write(to: URL(fileURLWithPath: manifest), atomically: true, encoding: .utf8)

		let result = try Self.run(in: cwd, ["--islands-manifest", manifest, "--islands-output", scratch + "/out.swift"])
		#expect(result.status == 1, "the stale digest must fail the embed: \(result.out)")
		#expect(result.out.contains("artifact sha-256"), "the walk did not resolve the package root: \(result.out)")
		#expect(!result.out.contains("missing artifact"), "the walk fell back to the cwd: \(result.out)")
	}

	@Test("the walk covers at least 16 ancestors so a deep scratch cannot fall back to cwd")
	func walkDepthPin() throws {
		// `Sources/WebUITool/Assets.swift` is split into `Assets.swift` plus sibling
		// `Assets+*.swift` files: read the group in sorted filename order.
		let assetsDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
			.appendingPathComponent("Sources/WebUITool")
		let assetsNames = try FileManager.default.contentsOfDirectory(atPath: assetsDir.path)
			.filter { $0.hasPrefix("Assets") && $0.hasSuffix(".swift") }
			.sorted()
		let source = try assetsNames
			.map { try String(contentsOf: assetsDir.appendingPathComponent($0), encoding: .utf8) }
			.joined(separator: "\n")
		#expect(source.contains("for _ in 0...16 {"))
		#expect(source.contains("if FileManager.default.fileExists(atPath: directory.appendingPathComponent(\"Package.swift\").path) {"))
		// the working directory stays the first anchor: a consumer's build runs the
		// framework's asset tool with the manifest in the consumer's scratch and the
		// freeze hook must verify the framework tree it was invoked from.
		let cwdCheck = try #require(source.range(of: "if FileManager.default.fileExists(atPath: cwd.appendingPathComponent(\"Package.swift\").path) {"))
		let manifestWalk = try #require(source.range(of: "var directory = manifest.deletingLastPathComponent()\n\t\tfor _ in 0...16 {"))
		#expect(cwdCheck.lowerBound < manifestWalk.lowerBound)
	}

	// MARK: - helpers

	/// a schema-1 manifest naming one island whose artifact lives under the out dir.
	private static func manifest(size: Int, digest: String, artifact: String) -> String {
		let entry: [String: Any] = [
			"name": "chart",
			"product": "WebUIChartIsland",
			"artifact": artifact,
			"bytes": size,
			"sha256": digest,
			"gzip": artifact,
			"gzipBytes": size,
			"gzipSha256": digest,
			"exports": [],
			"sdk": "fixture",
			"stripped": true,
		]
		let root: [String: Any] = ["schema": 1, "sdk": "fixture", "islands": [entry]]
		let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
		return String(decoding: data ?? Data(), as: UTF8.self)
	}

	private static func run(in directory: String, _ arguments: [String]) throws -> (status: Int32, out: String) {
		let url = try #require(assetToolURL(), "\(assetToolUnavailableNote)")
		let process = Process()
		process.executableURL = url
		process.arguments = ["assets"] + arguments
		process.currentDirectoryURL = URL(fileURLWithPath: directory)
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return (process.terminationStatus, String(decoding: data, as: UTF8.self))
	}
}
