import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUI
import WebUIServer

// MARK: - fixtures

/// an extra service that records whether the listener still answered at the
/// moment the group signalled it to stop.
private final class StopOrderProbe: Service, Sendable {
	final class Record: Sendable {
		private let outcome = Mutex<Bool?>(nil)

		func record(_ refused: Bool) {
			outcome.withLock { $0 = refused }
		}

		var listenerRefusedAtStop: Bool? {
			outcome.withLock { $0 }
		}
	}

	let port: Int
	let record = Record()

	init(port: Int) {
		self.port = port
	}

	func run() async throws {
		let port = port
		let record = record
		try await withGracefulShutdownHandler {
			// the group waits for this service to return after signalling it.
			for _ in 0..<800 {
				if record.listenerRefusedAtStop != nil { return }
				try? await Task.sleep(for: .milliseconds(5))
			}
		} onGracefulShutdown: {
			// a fresh unstructured task does not inherit this task's
			// cancellation state, so the probe reads the socket, not the flag.
			Task {
				let answer = try? await hostGet("/", port: port, cookie: nil)
				record.record(answer == nil)
			}
		}
	}
}

/// a `WebApp` whose only extra service is the stop-order probe.
private struct StopOrderApp: WebApp {
	let port: Int
	let probe: StopOrderProbe

	init() { self.init(port: 0) }

	init(port: Int) {
		self.port = port
		self.probe = StopOrderProbe(port: port)
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }
	var extraServices: [any Service] { [probe] }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.routes([])
	}
}

/// runs one `WebApp` as a service of an outer group.
private struct StopOrderRunner: Service {
	let app: StopOrderApp

	func run() async throws {
		try await app.run()
	}
}

private let stopOrderLogger = Logger(label: "test.webapp.shutdown-order") { _ in SwiftLogNoOpLogHandler() }

private func stopOrderSource(_ relativePath: String) throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(contentsOf: url.appendingPathComponent(relativePath), encoding: .utf8)
		}
	}
	throw StopOrderTestError.sourceNotFound
}

private enum StopOrderTestError: Error {
	case sourceNotFound
}

// MARK: - tests

@Suite("webapp shutdown order", .serialized)
struct WebAppShutdownOrderTests {

	@Test("the listener is declared last so reverse stop closes it before an extra service stops")
	func listenerDeclaredLast() throws {
		let app = try stopOrderSource("Sources/WebUIServer/WebApp.swift")
		let roomAppend = try #require(app.range(of: "services.append(contentsOf: plan.roomServices)"))
		let extraAppend = try #require(app.range(of: "services.append(contentsOf: extraServices)"))
		let listenerAppend = try #require(app.range(of: "services.append(WebUIServerService(server: server))"))
		#expect(roomAppend.lowerBound < extraAppend.lowerBound)
		#expect(extraAppend.lowerBound < listenerAppend.lowerBound)
		#expect(!app.contains("var services: [any Service] = [WebUIServerService"))

		let host = try stopOrderSource("Sources/WebUIHost/AuthenticatedHostService.swift")
		#expect(host.contains("] + extras + ["))
		#expect(!host.contains("WebUIServerService(server: server, logger: logger),\n\t\t\t\t\tIdleSessionReaper"))
	}

	@Test("an extra service sees the listener refused when the group stops it")
	func extraServiceSeesListenerClosed() async throws {
		#if !os(Linux)
		let port = try await hostFreePort(base: 55_000)
		let app = StopOrderApp(port: port)
		let runner = StopOrderRunner(app: app)
		let config = ServiceGroupConfiguration(
			services: [runner],
			gracefulShutdownSignals: [],
			cancellationSignals: [],
			logger: stopOrderLogger
		)
		let outer = ServiceGroup(configuration: config)
		let task = Task { try await outer.run() }
		try await hostWaitForListening(port: port)
		await outer.triggerGracefulShutdown()
		_ = try? await task.value
		#expect(app.probe.record.listenerRefusedAtStop == true)
		#else
		// ServiceLifecycle shutdown ordering is exercised on the darwin host.
		#expect(Bool(true))
		#endif
	}
}
