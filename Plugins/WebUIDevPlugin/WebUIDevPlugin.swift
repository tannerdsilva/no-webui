import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PackagePlugin

// `dev` — one verb, four subcommands: `serve` (the smoke/demo server on
// :9123), `showcase-serve` (the live swift-generated showcase server on
// :9092), `probe` (a connect-based port check) and `watch` (the rebuild loop
// that keeps a server up while a source file changes). SwiftPM's command
// capability carries exactly one custom verb and `performCommand` never
// receives the invoking verb, so the subcommand is dispatched from the first
// argument here.
//
//   swift package --disable-sandbox plugin dev serve [--port 9123]
//   swift package --disable-sandbox plugin dev showcase-serve [--port 9092]
//   swift package plugin dev probe [port]
//   swift package --disable-sandbox plugin dev watch [--port 9123] [--product WebUISmokeTest]
//                                                      [--scratch .build/dev-watch] [--cycles N]
//                                                      [--interval-ms 250] [--timeout S]
//                                                      [--islands none|all|Product,...] [--dry-run]
//
// serve / showcase-serve bind, so the command-plugin sandbox must be disabled
// (bind() fails with EPERM even with the local network permission — that
// permission is outbound-only). probe only connects, so the declared
// local-network permission covers it.

// nonisolated(unsafe): signal handlers can't capture, and can't touch an
// actor-isolated global either. the var is written once before handlers are
// installed and only read by the c handlers that forward the signal.
nonisolated(unsafe) private var devChildPID: Int32 = -1
/// set by the watch loop's signal handlers; the loop polls it and shuts down.
nonisolated(unsafe) private var devWatchStop: Int32 = 0
/// the watch loop's current server child, so a signal can reach it too.
nonisolated(unsafe) private var devWatchChildPID: Int32 = -1

// c-convention handler for the watch loop: no captures, no allocation.
private func requestDevWatchStop(_ sig: Int32) {
	devWatchStop = 1
	if devWatchChildPID > 0 { kill(devWatchChildPID, SIGTERM) }
	_ = sig
}

// c-convention handlers (no captures allowed): forward the signal to the child
// server so a Ctrl+C / kill on the plugin invocation also stops the server.
private func forwardDevTermination(_ sig: Int32) {
	if devChildPID > 0 {
		kill(devChildPID, sig)
	}
	exit(0)
}

/// the dev reload door's wire names (N4b). the server's spelling lives in
/// `WebUIServer.DevReloadDoor`, which a command plugin cannot import (a plugin
/// target may depend on executables only), so the watcher restates the two
/// constants the wire *is*: the path it posts to and the header it proves
/// itself with.
private let DevReloadPath = "/__webui/dev-reload"
private let DevReloadHeader = "X-WebUI-Dev"

/// a `--islands` value that names nothing this package ships.
struct IslandSelectionError: Error, CustomStringConvertible {
	let description: String
}

/// the `--islands` selection: none (the default), every island product, or a
/// named list. parsing is separate from building so a typo fails before the
/// loop spends a cross-build on it.
enum IslandSelection: Equatable {
	case none
	case all
	case products([String])

	/// parse one `--islands` value against the island products this package
	/// declares. a value that names no product, or one the package does not
	/// ship, is a failure carrying the message to print.
	static func parse(_ value: String, available: [String]) -> Result<IslandSelection, IslandSelectionError> {
		let text = value.trimmingCharacters(in: .whitespaces)
		if text.isEmpty || text == "none" { return .success(.none) }
		if text == "all" { return .success(.all) }
		var products: [String] = []
		for piece in text.split(separator: ",") {
			let name = piece.trimmingCharacters(in: .whitespaces)
			guard !name.isEmpty else { continue }
			guard available.contains(name) else {
				return .failure(IslandSelectionError(
					description: "unknown island product '\(name)' — expected none, all, or a comma-separated list of: \(available.joined(separator: ", "))"
				))
			}
			if !products.contains(name) { products.append(name) }
		}
		guard !products.isEmpty else {
			return .failure(IslandSelectionError(description: "--islands needs none, all, or a comma-separated product list"))
		}
		return .success(.products(products))
	}

	/// one line naming the selection.
	var summary: String {
		switch self {
		case .none: return "none"
		case .all: return "all"
		case .products(let products): return products.joined(separator: ", ")
		}
	}

	/// whether a product is in this selection (the manifest walk asks).
	func selects(_ product: String) -> Bool {
		switch self {
		case .none: return false
		case .all: return true
		case .products(let products): return products.contains(product)
		}
	}

	/// the wasm-island invocations this selection becomes, one argument list each
	/// (`--product` takes exactly one product per invocation; `--all` is one run).
	var commands: [String] {
		switch self {
		case .none: return []
		case .all: return ["--all"]
		case .products(let products): return products.map { "--product \($0)" }
		}
	}
}

@main
struct WebUIDevPlugin: CommandPlugin {
	func performCommand(context: PluginContext, arguments: [String]) async throws {
		guard let subcommand = arguments.first else {
			Diagnostics.error("dev: missing subcommand — expected one of serve, showcase-serve, probe, watch")
			return
		}
		let rest = Array(arguments.dropFirst())
		switch subcommand {
		case "serve":
			try await serve(context: context, arguments: rest)
		case "showcase-serve":
			try await showcaseServe(context: context, arguments: rest)
		case "probe":
			probe(arguments: rest)
		case "watch":
			try await watch(context: context, arguments: rest)
		default:
			Diagnostics.error("dev: unknown subcommand '\(subcommand)' — expected one of serve, showcase-serve, probe, watch")
		}
	}

	// MARK: - serve

	// hosts the WebUISmokeTest server as a child: spawns it (resolved via
	// tool(named:)), waits for loopback readiness, keeps the process alive for
	// as long as the server runs, and forwards the child's stdout/stderr.
	// Ctrl+C on the invocation stops both.
	private func serve(context: PluginContext, arguments: [String]) async throws {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9123"
		let base = "http://127.0.0.1:\(port)"

		let server = try context.tool(named: "WebUISmokeTest")

		let process = Process()
		process.executableURL = server.url
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		try process.run()

		devChildPID = process.processIdentifier
		signal(SIGTERM, forwardDevTermination)
		signal(SIGINT, forwardDevTermination)

		var ready = false
		for _ in 0..<40 {
			if await httpOK("\(base)/") {
				ready = true
				break
			}
			if !process.isRunning { break }
			try await Task.sleep(for: .milliseconds(250))
		}

		guard ready else {
			Diagnostics.error("server did not become ready on :\(port) — run with --disable-sandbox")
			process.terminate()
			return
		}

		print("serve: \(base) (ws://127.0.0.1:\(port)/ws)")
		print("  host: swift package --disable-sandbox plugin dev serve")
		print("  Ctrl+C to stop")

		while process.isRunning {
			try await Task.sleep(for: .milliseconds(250))
		}
		print("server exited; serve plugin exiting")
	}

	// MARK: - showcase-serve

	// hosts the live swift-generated showcase server as a child, the same way
	// `serve` hosts the smoke server. the merged WebUIShowcase binary takes the
	// `--serve` selector; its port rides `--port`, which the readiness check
	// below already parses.
	private func showcaseServe(context: PluginContext, arguments: [String]) async throws {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9092"
		let base = "http://127.0.0.1:\(port)"

		let server = try context.tool(named: "WebUIShowcase")

		let process = Process()
		process.executableURL = server.url
		process.arguments = ["--serve", "--port", port]
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		try process.run()

		devChildPID = process.processIdentifier
		signal(SIGTERM, forwardDevTermination)
		signal(SIGINT, forwardDevTermination)

		var ready = false
		for _ in 0..<40 {
			if await httpOK("\(base)/") {
				ready = true
				break
			}
			if !process.isRunning { break }
			try await Task.sleep(for: .milliseconds(250))
		}

		guard ready else {
			Diagnostics.error("showcase server did not become ready on :\(port) — run with --disable-sandbox")
			process.terminate()
			return
		}

		print("showcase-serve: \(base) (ws://127.0.0.1:\(port)/ws)")
		print("  host: swift package --disable-sandbox plugin dev showcase-serve")
		print("  Ctrl+C to stop")

		while process.isRunning {
			try await Task.sleep(for: .milliseconds(250))
		}
		print("showcase server exited; showcase-serve plugin exiting")
	}

	// MARK: - watch

	/// print one progress line and flush it.
	///
	/// stdout is block-buffered when the invocation is piped (the audit gate
	/// reads these lines live), so an unflushed print would sit in a 4 KB
	/// buffer until exit — a watcher that looks hung while it is serving.
	/// `fflush(nil)` flushes every open output stream: glibc's `stdout` is a
	/// mutable global (a swift 6 strict concurrency error on linux), and
	/// naming no stream avoids it on both platforms.
	private func watchLog(_ text: String) {
		print(text)
		fflush(nil)
	}

	/// append one machine-readable event to `<scratch>/watch.log`.
	///
	/// SwiftPM's plugin host buffers a plugin's stdout, so a gate that reads
	/// the invocation's output sees every line at exit, not when it happens.
	/// the log file is the live channel: the audit gate polls it to know when
	/// the server is up and when a touch finished rebuilding.
	private func watchRecord(_ scratch: URL, _ line: String) {
		let url = scratch.appendingPathComponent("watch.log")
		let text = line + "\n"
		if let handle = try? FileHandle(forWritingTo: url) {
			handle.seekToEndOfFile()
			handle.write(Data(text.utf8))
			try? handle.close()
		} else {
			try? text.write(to: url, atomically: true, encoding: .utf8)
		}
	}

	/// one file's identity in the watch snapshot.
	private struct FileStamp: Equatable {
		let modified: Double
		let size: Int
	}

	/// one build invocation's verdict.
	private struct BuildOutcome {
		let code: Int32
		let output: String
		let seconds: Double
	}

	/// the live-rebuild loop: build, serve, watch the tree, rebuild on change.
	///
	/// the loop deliberately does **not** build into the package's `.build`:
	/// this plugin invocation holds that scratch path's lock for its whole run,
	/// so a nested `swift build` there would wait forever (the documented
	/// SwiftPM lock). `--scratch-path` gives the loop its own build root — its
	/// own lock, its own products, and a server binary the loop can restart
	/// without touching the tree the plugin itself was built from.
	///
	/// a failed rebuild never stops the loop and never kills the running
	/// server: a developer sees the compiler's errors and keeps the last good
	/// page up until the next successful build. every child is terminated on
	/// the way out, including on SIGINT/SIGTERM, so no orphan server survives
	/// the invocation.
	///
	/// `--cycles N` counts completed build+serve rounds: the initial serve is
	/// round 1, each successful change-driven rebuild is one more. `--cycles 1`
	/// is therefore "build, serve once, and exit" — the shape a gate wants —
	/// while a developer watching a tree simply omits the flag.
	///
	/// `--islands` cross-builds islands after the host build (see
	/// `rebuildIslands`): the nested invocation runs on `<scratch>/wasm`, a
	/// scratch root of its own, for the reason above. the artifacts land in that
	/// directory as `webui-<name>.wasm`, which is what the server's dev island
	/// door serves in front of the embedded table.
	private func watch(context: PluginContext, arguments: [String]) async throws {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9123"
		let product = extractor.extractOption(named: "product").first ?? "WebUISmokeTest"
		let scratchOption = extractor.extractOption(named: "scratch").first ?? ".build/dev-watch"
		let intervalMS = max(50, Int(extractor.extractOption(named: "interval-ms").first ?? "250") ?? 250)
		let cycles = extractor.extractOption(named: "cycles").first.flatMap(Int.init)
		let timeoutSeconds = extractor.extractOption(named: "timeout").first.flatMap(Double.init) ?? 0
		let islandsOption = extractor.extractOption(named: "islands").first ?? "none"
		let dryRun = extractor.extractFlag(named: "dry-run") > 0

		let root = context.package.directoryURL
		let scratch = scratchOption.hasPrefix("/")
			? URL(fileURLWithPath: scratchOption)
			: root.appendingPathComponent(scratchOption)
		let base = "http://127.0.0.1:\(port)"

		// the island selection is parsed before anything is built, so a typo is a
		// usage error rather than a cross-build five minutes into the loop.
		let availableIslands = context.package.products
			.map(\.name)
			.filter { $0.hasSuffix("Island") }
			.sorted()
		let islands: IslandSelection
		switch IslandSelection.parse(islandsOption, available: availableIslands) {
		case .success(let selection):
			islands = selection
		case .failure(let message):
			Diagnostics.error("dev watch: \(message)")
			return
		}

		if dryRun {
			// the resolved plan, printed without building or serving. a gate (or a
			// developer) can read what the loop *would* do, so argument handling is
			// checkable without waiting on a cross-build.
			print("watch plan:")
			print("  product \(product) on :\(port)")
			print("  scratch \(scratch.path)")
			print("  islands \(islands.summary)")
			if islands != .none {
				print("  island scratch \(watchWasmDirectory(scratch).path) → artifacts at \(watchWasmDirectory(scratch).path)/webui-<name>.wasm")
				for command in islands.commands {
					print("  island command swift package --scratch-path \(watchWasmDirectory(scratch).path) --disable-sandbox plugin wasm-island --no-strip \(command)")
				}
			}
			print("  reload POST \(base)\(DevReloadPath) (header \(DevReloadHeader): 1)")
			print("  cycles \(cycles.map(String.init) ?? "unbounded")")
			return
		}

		try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		_ = FileManager.default.createFile(atPath: scratch.appendingPathComponent("watch.log").path, contents: nil)

		signal(SIGTERM, requestDevWatchStop)
		signal(SIGINT, requestDevWatchStop)

		var child: Process?
		defer {
			if let child { stopChild(child) }
			devWatchChildPID = -1
		}

		let wasmDirectory = islands == .none ? nil : watchWasmDirectory(scratch)
		watchLog("watch: \(product) · watching Sources/, Plugins/, designer/assets/, Package.swift")
		watchLog("watch: build scratch \(scratch.path) (the invocation holds .build; a nested build there would deadlock)")
		if let wasmDirectory {
			watchLog("watch: islands \(islands.summary) → \(wasmDirectory.path) (built there, served there — its own scratch root)")
		}

		let initial = await runBuild(root: root, scratch: scratch, product: product)
		watchRecord(scratch, "initial " + (initial.code == 0 ? "ok" : "failed") + " \(Int(initial.seconds * 1000))")
		var rounds = 0
		if initial.code == 0 {
			watchLog(String(format: "watch: initial build ok in %.0f ms", initial.seconds * 1000))
			if let wasmDirectory { await rebuildIslands(root: root, scratch: scratch, selection: islands) }
			if let next = try? spawnServer(
				scratch: scratch, product: product, port: port, wasmDirectory: wasmDirectory
			) {
				child = next
				devWatchChildPID = next.processIdentifier
				if await waitReady(base: base, process: next) {
					watchLog("watch: serving \(base)")
					watchRecord(scratch, "serving \(port)")
					await reload(port: port, scratch: scratch)
					rounds = 1
				} else {
					watchLog("watch: server did not become ready on :\(port) — run with --disable-sandbox")
					watchRecord(scratch, "not-ready \(port)")
					stopChild(next)
					child = nil
					devWatchChildPID = -1
				}
			} else {
				watchLog("watch: no \(product) binary at \(binaryPath(scratch: scratch, product: product).path)")
			}
		} else {
			watchLog(String(format: "watch: initial build FAILED in %.0f ms (exit %d); watching for a fix", initial.seconds * 1000, initial.code))
			watchLog(errorLines(initial.output))
		}
		if let cycles, rounds >= max(1, cycles) {
			if let child { stopChild(child) }
			devWatchChildPID = -1
			watchLog("watch: stopped after \(rounds) round(s)")
			watchRecord(scratch, "stopped \(rounds)")
			return
		}

		var last = snapshot(root: root)
		let started = Date()

		while devWatchStop == 0 {
			if timeoutSeconds > 0, Date().timeIntervalSince(started) > timeoutSeconds {
				watchLog("watch: timeout after \(Int(timeoutSeconds)) s")
				break
			}
			try await Task.sleep(for: .milliseconds(intervalMS))
			let current = snapshot(root: root)
			guard current != last else { continue }

			// debounce: an editor save is often several writes (write, rename,
			// fsync). wait for the tree to settle so one save is one rebuild.
			var settled = current
			for _ in 0..<8 {
				try await Task.sleep(for: .milliseconds(120))
				let again = snapshot(root: root)
				if again == settled { break }
				settled = again
			}
			let changed = changedPaths(old: last, new: settled)
			last = settled
			let preview = changed.prefix(3).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
			watchLog("watch: change detected — \(changed.count) file(s)\(preview.isEmpty ? "" : ": " + preview)")
			watchRecord(scratch, "change \(changed.count)")

			let rebuild = await runBuild(root: root, scratch: scratch, product: product)
			guard rebuild.code == 0 else {
				watchLog(String(format: "watch: rebuild FAILED in %.0f ms (exit %d); the previous server keeps serving", rebuild.seconds * 1000, rebuild.code))
				watchRecord(scratch, "rebuild failed \(rebuild.code)")
				watchLog(errorLines(rebuild.output))
				continue
			}
			watchLog(String(format: "watch: rebuilt in %.0f ms", rebuild.seconds * 1000))
			watchRecord(scratch, "rebuild ok \(Int(rebuild.seconds * 1000))")

			// islands ride the host rebuild: a failed island build keeps the last
			// good artifacts (and the running server) rather than stopping the loop.
			if let wasmDirectory { await rebuildIslands(root: root, scratch: scratch, selection: islands) }

			if let child { stopChild(child) }
			child = nil
			devWatchChildPID = -1
			if let next = try? spawnServer(
				scratch: scratch, product: product, port: port, wasmDirectory: wasmDirectory
			) {
				child = next
				devWatchChildPID = next.processIdentifier
				if await waitReady(base: base, process: next) {
					watchLog("watch: serving \(base)")
					watchRecord(scratch, "restart ok \(port)")
					await reload(port: port, scratch: scratch)
					rounds += 1
				} else {
					watchLog("watch: server did not become ready on :\(port) after the rebuild")
					watchRecord(scratch, "restart failed \(port)")
					stopChild(next)
					child = nil
					devWatchChildPID = -1
				}
			} else {
				watchLog("watch: rebuilt, but no \(product) binary at \(binaryPath(scratch: scratch, product: product).path)")
			}
			if let cycles, rounds >= max(1, cycles) { break }
		}

		if let child { stopChild(child) }
		devWatchChildPID = -1
		watchLog("watch: stopped (\(rounds) round(s))")
		watchRecord(scratch, "stopped \(rounds)")
	}

	// MARK: - watch: islands

	/// `<scratch>/wasm`: the nested island invocation's `--scratch-path` and the
	/// directory the dev island door serves from. one path, two roles, on
	/// purpose — the build root is the door's directory, so the bytes a rebuild
	/// writes are the bytes a reload fetches, with no copy in between.
	///
	/// it is separate from both the package's `.build` (the invocation's lock)
	/// and the loop's own `--scratch` (which the host build owns): two SwiftPM
	/// processes never share a build root, so neither waits on the other's lock.
	private func watchWasmDirectory(_ scratch: URL) -> URL {
		scratch.appendingPathComponent("wasm")
	}

	/// the package's shipped island state: the stripped artifacts the embed table
	/// and the budget gate read, plus the manifest that names them.
	///
	/// a dev cross-build overwrites both, so the loop snapshots them first and
	/// puts them back after it has copied the fresh (unstripped) bytes into its
	/// own directory. `restore` deletes an artifact the dev build created where
	/// no shipped one existed, so a first-ever `--islands` run on a fresh clone
	/// leaves no `--no-strip` artifact behind either.
	struct ShippedIslandArtifacts {
		let artifacts: [String: Data]
		let manifest: Data?

		static func artifactDirectory(_ root: URL) -> URL {
			root.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
		}

		static func manifestURL(_ root: URL) -> URL {
			root.appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
		}

		static func capture(root: URL) -> ShippedIslandArtifacts {
			var artifacts: [String: Data] = [:]
			let directory = Self.artifactDirectory(root)
			if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
				for name in names where name.hasSuffix(".wasm") || name.hasSuffix(".wasm.gz") {
					let path = directory.appendingPathComponent(name).path
					if let bytes = FileManager.default.contents(atPath: path) { artifacts[path] = bytes }
				}
			}
			return ShippedIslandArtifacts(
				artifacts: artifacts,
				manifest: FileManager.default.contents(atPath: Self.manifestURL(root).path)
			)
		}

		func restore(root: URL) {
			let directory = Self.artifactDirectory(root)
			let current = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
			for name in current where name.hasSuffix(".wasm") || name.hasSuffix(".wasm.gz") {
				let path = directory.appendingPathComponent(name).path
				if artifacts[path] == nil { try? FileManager.default.removeItem(atPath: path) }
			}
			for (path, bytes) in artifacts {
				try? bytes.write(to: URL(fileURLWithPath: path), options: .atomic)
			}
			if let manifest {
				try? FileManager.default.createDirectory(
					at: Self.manifestURL(root).deletingLastPathComponent(), withIntermediateDirectories: true
				)
				try? manifest.write(to: Self.manifestURL(root), options: .atomic)
			}
		}
	}

	/// cross-build the selected islands after a host build, copy each artifact to
	/// `<scratch>/wasm/webui-<name>.wasm`, and log its bytes.
	///
	/// every failure is logged and swallowed: the loop keeps serving the last good
	/// artifacts, because an island mid-edit is the normal case this loop exists
	/// for.
	///
	/// **the shipped-artifact directory is restored afterwards.** the island verb
	/// writes into the package's `.build/out/Products/Release-webassembly-wasm32/`
	/// and patches `.build/wasm-islands/IslandsManifest.json`; a `--no-strip` dev
	/// artifact is 4 MB where the stripped one is 480 KB, so leaving it there
	/// would trip the budget gate and embed debug sections into the next host
	/// build. the dev loop takes a snapshot, copies the fresh bytes into its own
	/// directory, and puts the shipped state back — the dev artifact never
	/// escapes `<scratch>/wasm/`.
	private func rebuildIslands(root: URL, scratch: URL, selection: IslandSelection) async {
		let directory = watchWasmDirectory(scratch)
		try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let shipped = ShippedIslandArtifacts.capture(root: root)
		defer { shipped.restore(root: root) }
		let logURL = scratch.appendingPathComponent("watch-islands.log")
		_ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
		let logHandle = try? FileHandle(forWritingTo: logURL)
		defer { try? logHandle?.close() }

		let started = Date()
		var invocations: [[String]] = []
		switch selection {
		case .none:
			return
		case .all:
			invocations.append(["--all"])
		case .products(let products):
			invocations = products.map { ["--product", $0] }
		}
		var failed: [String] = []
		for extra in invocations {
			let process = Process()
			process.currentDirectoryURL = root
			process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
			// one nested invocation per product (or one `--all`), each on the
			// island plugin's own scratch path: `--disable-sandbox` lifts the
			// sandbox for the nested plugin invocation, and `--scratch-path`
			// gives it a build root the outer invocation does not hold.
			process.arguments = [
				"swift", "package",
				"--package-path", root.path,
				"--scratch-path", directory.path,
				"--disable-sandbox",
				"plugin", "wasm-island",
				"--no-strip",
			] + extra
			let sink = logHandle ?? FileHandle.standardOutput
			process.standardOutput = sink
			process.standardError = sink
			do {
				try process.run()
			} catch {
				failed.append(extra.last ?? extra.joined(separator: " "))
				watchLog("watch: island build could not start: \(error)")
				continue
			}
			process.waitUntilExit()
			if process.terminationStatus != 0 {
				failed.append(extra.last ?? extra.joined(separator: " "))
			}
		}

		let names = islandCapabilityNames(root: root)
		var copied: [(name: String, bytes: Int)] = []
		for (product, name) in names.sorted(by: { $0.key < $1.key }) {
			guard selection.selects(product) else { continue }
			let source = root
				.appendingPathComponent(".build/out/Products/Release-webassembly-wasm32")
				.appendingPathComponent(product + ".wasm")
				let destination = directory.appendingPathComponent("webui-\(name).wasm")
			guard let bytes = try? Data(contentsOf: source) else {
				watchLog("watch: island \(product) has no artifact at \(source.path) — the last good copy keeps serving")
				continue
			}
			do {
				try bytes.write(to: destination, options: .atomic)
				copied.append((name, bytes.count))
			} catch {
				watchLog("watch: island \(product) could not be copied: \(error)")
			}
		}

		let elapsed = Int(Date().timeIntervalSince(started) * 1000)
		if failed.isEmpty {
			let summary = copied.map { "\($0.name) \($0.bytes) B" }.joined(separator: ", ")
			watchLog(String(format: "watch: islands ok in %d ms — ", elapsed) + (summary.isEmpty ? "no artifacts" : summary))
			watchRecord(scratch, "islands ok \(copied.count) \(copied.reduce(0) { $0 + $1.bytes })")
		} else {
			watchLog(String(format: "watch: islands FAILED in %d ms", elapsed) + " — \(failed.joined(separator: ", ")); the last good artifacts keep serving")
			watchRecord(scratch, "islands failed \(failed.count)")
		}
	}

	/// product → capability name, read from the manifest the island plugin writes.
	///
	/// the name is not guessable from the product without re-deriving the
	/// plugin's camelCase → kebab-case rule, and a page asks for the name, not the
	/// product: reading the manifest keeps the dev directory's filenames and the
	/// page's URLs the same single source of truth.
	private func islandCapabilityNames(root: URL) -> [String: String] {
		let manifest = root.appendingPathComponent(".build/wasm-islands/IslandsManifest.json")
		guard let data = try? Data(contentsOf: manifest),
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let islands = object["islands"] as? [[String: Any]]
		else { return [:] }
		var names: [String: String] = [:]
		for island in islands {
			guard let product = island["product"] as? String, let name = island["name"] as? String else { continue }
			names[product] = name
		}
		return names
	}

	/// ask a freshly restarted server to reload every page it has.
	///
	/// a plain `URLSession` POST with the watcher's header: the same Foundation
	/// stack the readiness probe already uses (`FoundationNetworking` on Linux,
	/// imported at the top of this file), so the loop needs no extra socket code.
	/// a server that does not answer 204 (an older host, or one built without the
	/// dev door) is a logged note, not a failure: the loop restarted it anyway.
	private func reload(port: String, scratch: URL) async {
		guard let url = URL(string: "http://127.0.0.1:\(port)\(DevReloadPath)") else { return }
		var request = URLRequest(url: url)
		request.httpMethod = "POST"
		request.setValue("1", forHTTPHeaderField: DevReloadHeader)
		request.setValue("0", forHTTPHeaderField: "Content-Length")
		request.httpBody = Data()
		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }
		guard let (_, response) = try? await session.data(for: request),
			let http = response as? HTTPURLResponse, http.statusCode == 204
		else {
			watchLog("watch: dev reload not acknowledged on :\(port) (the server has no dev-reload door)")
			watchRecord(scratch, "reload ignored \(port)")
			return
		}
		watchLog("watch: dev reload broadcast on :\(port)")
		watchRecord(scratch, "reload \(port)")
	}

	/// run one `swift build` into the loop's own scratch root.
	private func runBuild(root: URL, scratch: URL, product: String) async -> BuildOutcome {
		let logURL = scratch.appendingPathComponent("watch-build.log")
		_ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
		let logHandle = try? FileHandle(forWritingTo: logURL)
		let process = Process()
		process.currentDirectoryURL = root
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		process.arguments = [
			"swift", "build",
			"--package-path", root.path,
			"--scratch-path", scratch.path,
			"--product", product,
		]
		let sink = logHandle ?? FileHandle.standardOutput
		process.standardOutput = sink
		process.standardError = sink
		let started = Date()
		do {
			try process.run()
		} catch {
			try? logHandle?.close()
			return BuildOutcome(code: -1, output: "spawn failed: \(error)", seconds: Date().timeIntervalSince(started))
		}
		process.waitUntilExit()
		try? logHandle?.close()
		let output = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
		return BuildOutcome(code: process.terminationStatus, output: output, seconds: Date().timeIntervalSince(started))
	}

	/// the server binary a build into `scratch` produces.
	private func binaryPath(scratch: URL, product: String) -> URL {
		scratch.appendingPathComponent("debug").appendingPathComponent(product)
	}

	private func spawnServer(
		scratch: URL,
		product: String,
		port: String,
		wasmDirectory: URL?
	) throws -> Process? {
		let binary = binaryPath(scratch: scratch, product: product)
		guard FileManager.default.isExecutableFile(atPath: binary.path) else { return nil }
		let process = Process()
		process.executableURL = binary
		process.arguments = ["--port", port]
		// the two development doors ride the environment, so the spawned host
		// needs no new flag: `WEBUI_DEV_RELOAD` registers the reload route and
		// `WEBUI_DEV_ISLAND_DIR` points the island artifact door at the
		// directory the island rebuild just wrote. a host that reads neither
		// (anything but `WebUISmokeTest`) behaves exactly as before.
		var environment = ProcessInfo.processInfo.environment
		environment["WEBUI_DEV_RELOAD"] = "1"
		if let wasmDirectory { environment["WEBUI_DEV_ISLAND_DIR"] = wasmDirectory.path }
		process.environment = environment
		process.standardOutput = FileHandle.standardOutput
		process.standardError = FileHandle.standardError
		try process.run()
		return process
	}

	private func waitReady(base: String, process: Process) async -> Bool {
		for _ in 0..<80 {
			if await httpOK("\(base)/") { return true }
			if !process.isRunning { return false }
			try? await Task.sleep(for: .milliseconds(250))
		}
		return false
	}

	/// terminate a child and reap it: SIGTERM first (the service group's clean
	/// shutdown), SIGKILL after two seconds. never leave an orphan.
	private func stopChild(_ process: Process) {
		guard process.isRunning else { return }
		process.terminate()
		var waited = 0
		while process.isRunning, waited < 40 {
			usleep(50_000)
			waited += 1
		}
		if process.isRunning {
			kill(process.processIdentifier, SIGKILL)
		}
		process.waitUntilExit()
	}

	/// the files a change should rebuild for: swift sources, the designer's
	/// working assets, and the manifest.
	private func snapshot(root: URL) -> [String: FileStamp] {
		let manager = FileManager.default
		var stamps: [String: FileStamp] = [:]
		var bases = ["Sources", "Plugins", "designer/assets"].map { root.appendingPathComponent($0) }
		bases.append(root.appendingPathComponent("Package.swift"))
		for base in bases {
			var isDirectory: ObjCBool = false
			guard manager.fileExists(atPath: base.path, isDirectory: &isDirectory) else { continue }
			if !isDirectory.boolValue {
				if let stamp = fileStamp(base) { stamps[base.path] = stamp }
				continue
			}
			guard let walker = manager.enumerator(
				at: base,
				includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
				options: [.skipsHiddenFiles]
			) else { continue }
			for case let url as URL in walker {
				guard ["swift", "js", "css", "txt"].contains(url.pathExtension) else { continue }
				if let stamp = fileStamp(url) { stamps[url.path] = stamp }
			}
		}
		return stamps
	}

	private func fileStamp(_ url: URL) -> FileStamp? {
		guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
			let modified = values.contentModificationDate else { return nil }
		return FileStamp(modified: modified.timeIntervalSince1970, size: values.fileSize ?? 0)
	}

	private func changedPaths(old: [String: FileStamp], new: [String: FileStamp]) -> [String] {
		var changed: [String] = []
		for (path, stamp) in new where old[path] != stamp { changed.append(path) }
		for (path, _) in old where new[path] == nil { changed.append(path) }
		return changed.sorted()
	}

	/// the compiler's own lines, so a failed rebuild reports the error rather
	/// than a wall of build log.
	private func errorLines(_ output: String) -> String {
		let lines = output.split(separator: "\n", omittingEmptySubsequences: true)
			.filter { $0.contains("error:") || $0.contains("warning:") }
		let chosen = lines.suffix(8)
		return chosen.isEmpty ? output.suffix(1600).description : chosen.joined(separator: "\n")
	}

	// MARK: - probe

	// connect-based port probe. reports whether something is listening on
	// 127.0.0.1:<port>. a bind-based check is impossible inside the sandbox
	// (bind() is denied with EPERM); a client connect is allowed.
	private func probe(arguments: [String]) {
		let portText = arguments.first ?? "9123"
		let port = Int(portText) ?? 9123

		let fd = socket(AF_INET, streamSockType, 0)
		guard fd >= 0 else {
			Diagnostics.error("socket() failed errno=\(errno)")
			return
		}
		defer { close(fd) }
		// keep the probe socket out of any child's descriptor table; darwin's
		// overlay does not import SOCK_CLOEXEC, so set it after the fact (this
		// probe is single-threaded, so the gap is immaterial).
		_ = fcntl(fd, F_SETFD, FD_CLOEXEC)

		var addr = sockaddr_in()
		addr.sin_family = sa_family_t(AF_INET)
		addr.sin_port = in_port_t(UInt16(port).bigEndian)
		addr.sin_addr.s_addr = inet_addr("127.0.0.1")

		let r = withUnsafePointer(to: &addr) { ptr in
			ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
				connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
			}
		}
		if r == 0 {
			print("IN USE on :\(port) (connect succeeded)")
		} else {
			print("FREE on :\(port) (connect refused, errno=\(errno))")
		}
	}

	// glibc types sock_type as a c enum; darwin keeps it an Int32.
	private var streamSockType: Int32 {
		#if os(Linux)
		return Int32(SOCK_STREAM.rawValue)
		#else
		return SOCK_STREAM
		#endif
	}

	// MARK: - readiness

	private func httpOK(_ urlString: String) async -> Bool {
		guard let url = URL(string: urlString) else { return false }
		let session = URLSession(configuration: .ephemeral)
		defer { session.invalidateAndCancel() }
		guard let (_, response) = try? await session.data(from: url) else { return false }
		return (response as? HTTPURLResponse)?.statusCode == 200
	}
}
