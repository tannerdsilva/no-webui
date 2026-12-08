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
	private func watchLog(_ text: String) {
		print(text)
		fflush(stdout)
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
	private func watch(context: PluginContext, arguments: [String]) async throws {
		var extractor = ArgumentExtractor(arguments)
		let port = extractor.extractOption(named: "port").first ?? "9123"
		let product = extractor.extractOption(named: "product").first ?? "WebUISmokeTest"
		let scratchOption = extractor.extractOption(named: "scratch").first ?? ".build/dev-watch"
		let intervalMS = max(50, Int(extractor.extractOption(named: "interval-ms").first ?? "250") ?? 250)
		let cycles = extractor.extractOption(named: "cycles").first.flatMap(Int.init)
		let timeoutSeconds = extractor.extractOption(named: "timeout").first.flatMap(Double.init) ?? 0

		let root = context.package.directoryURL
		let scratch = scratchOption.hasPrefix("/")
			? URL(fileURLWithPath: scratchOption)
			: root.appendingPathComponent(scratchOption)
		let base = "http://127.0.0.1:\(port)"

		try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		_ = FileManager.default.createFile(atPath: scratch.appendingPathComponent("watch.log").path, contents: nil)

		signal(SIGTERM, requestDevWatchStop)
		signal(SIGINT, requestDevWatchStop)

		var child: Process?
		defer {
			if let child { stopChild(child) }
			devWatchChildPID = -1
		}

		watchLog("watch: \(product) · watching Sources/, Plugins/, designer/assets/, Package.swift")
		watchLog("watch: build scratch \(scratch.path) (the invocation holds .build; a nested build there would deadlock)")

		let initial = await runBuild(root: root, scratch: scratch, product: product)
		watchRecord(scratch, "initial " + (initial.code == 0 ? "ok" : "failed") + " \(Int(initial.seconds * 1000))")
		if initial.code == 0 {
			watchLog(String(format: "watch: initial build ok in %.0f ms", initial.seconds * 1000))
			if let next = try? spawnServer(scratch: scratch, product: product, port: port) {
				child = next
				devWatchChildPID = next.processIdentifier
				if await waitReady(base: base, process: next) {
					watchLog("watch: serving \(base)")
					watchRecord(scratch, "serving \(port)")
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

		var last = snapshot(root: root)
		let started = Date()
		var rebuilds = 0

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
			rebuilds += 1
			watchLog(String(format: "watch: rebuilt in %.0f ms", rebuild.seconds * 1000))
			watchRecord(scratch, "rebuild ok \(Int(rebuild.seconds * 1000))")

			if let child { stopChild(child) }
			child = nil
			devWatchChildPID = -1
			if let next = try? spawnServer(scratch: scratch, product: product, port: port) {
				child = next
				devWatchChildPID = next.processIdentifier
				if await waitReady(base: base, process: next) {
					watchLog("watch: serving \(base)")
					watchRecord(scratch, "restart ok \(port)")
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
			if let cycles, rebuilds >= cycles { break }
		}

		if let child { stopChild(child) }
		devWatchChildPID = -1
		watchLog("watch: stopped (\(rebuilds) rebuild(s))")
		watchRecord(scratch, "stopped \(rebuilds)")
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

	private func spawnServer(scratch: URL, product: String, port: String) throws -> Process? {
		let binary = binaryPath(scratch: scratch, product: product)
		guard FileManager.default.isExecutableFile(atPath: binary.path) else { return nil }
		let process = Process()
		process.executableURL = binary
		process.arguments = ["--port", port]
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
