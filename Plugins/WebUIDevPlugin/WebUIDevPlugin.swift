import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PackagePlugin

// `dev` — one verb, three subcommands: `serve` (the smoke/demo server on
// :9123), `showcase-serve` (the live swift-generated showcase server on
// :9092) and `probe` (a connect-based port check). SwiftPM's command
// capability carries exactly one custom verb and `performCommand` never
// receives the invoking verb, so the subcommand is dispatched from the first
// argument here.
//
//   swift package --disable-sandbox plugin dev serve [--port 9123]
//   swift package --disable-sandbox plugin dev showcase-serve [--port 9092]
//   swift package plugin dev probe [port]
//
// serve / showcase-serve bind, so the command-plugin sandbox must be disabled
// (bind() fails with EPERM even with the local network permission — that
// permission is outbound-only). probe only connects, so the declared
// local-network permission covers it.

// nonisolated(unsafe): signal handlers can't capture, and can't touch an
// actor-isolated global either. the var is written once before handlers are
// installed and only read by the c handlers that forward the signal.
nonisolated(unsafe) private var devChildPID: Int32 = -1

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
			Diagnostics.error("dev: missing subcommand — expected one of serve, showcase-serve, probe")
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
		default:
			Diagnostics.error("dev: unknown subcommand '\(subcommand)' — expected one of serve, showcase-serve, probe")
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
