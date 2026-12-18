import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUI
import WebUIServer

// MARK: - fixtures

/// an app that keeps the protocol's default bound.
private struct DefaultBoundApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.routes([])
	}
}

/// an app that overrides the bound and carries one service that refuses to stop
/// on graceful shutdown: only the group's escalation to cancellation ends it.
private struct BoundedApp: WebApp {
	final class StallingService: Service, Sendable {
		private let cancelled = Mutex(false)

		func run() async throws {
			// registers no graceful-shutdown handler on purpose: the group waits
			// for it until the configured bound escalates to task cancellation.
			while !Task.isCancelled {
				try? await Task.sleep(for: .milliseconds(5))
			}
			cancelled.withLock { $0 = true }
		}

		var wasCancelled: Bool { cancelled.withLock { $0 } }
	}

	let port: Int
	let bound: Duration
	let stall: StallingService

	init() { self.init(port: 0, bound: .seconds(5)) }
	init(port: Int, bound: Duration) {
		self.port = port
		self.bound = bound
		self.stall = StallingService()
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }
	var extraServices: [any Service] { [stall] }
	var maximumGracefulShutdownDuration: Duration { bound }
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.routes([])
	}
}

/// runs one `WebApp` as a service of an outer group, so the outer group's
/// graceful shutdown reaches the app's own group as an inherited graceful signal.
private struct AppRunner: Service {
	let app: BoundedApp

	func run() async throws {
		try await app.run()
	}
}

private let quiet = Logger(label: "test.webapp.bound") { _ in SwiftLogNoOpLogHandler() }

private func webAppSource() throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(
				contentsOf: url.appendingPathComponent("Sources/WebUIServer/WebApp.swift"),
				encoding: .utf8
			)
		}
	}
	throw WebAppBoundTestError.sourceNotFound
}

private enum WebAppBoundTestError: Error {
	case sourceNotFound
}

// MARK: - tests

@Suite("webapp shutdown bound", .serialized)
struct WebAppShutdownBoundTests {

	@Test("maximumGracefulShutdownDuration defaults to five seconds and an override is honoured")
	func defaultAndOverride() {
		#expect(DefaultBoundApp().maximumGracefulShutdownDuration == .seconds(5))
		#expect(BoundedApp().maximumGracefulShutdownDuration == .seconds(5))
		#expect(
			BoundedApp(port: 0, bound: .milliseconds(400)).maximumGracefulShutdownDuration == .milliseconds(400)
		)
	}

	@Test("run() applies the app's bound to the ServiceGroup configuration")
	func runAppliesBoundStructurally() throws {
		// the bound reaches ServiceGroup only through this wiring; a source pin
		// keeps the precondition and the configuration assignment from drifting.
		let source = try webAppSource()
		#expect(source.contains("import Logging"))
		#expect(source.contains("var maximumGracefulShutdownDuration: Duration { get }"))
		#expect(source.contains("public var maximumGracefulShutdownDuration: Duration { .seconds(5) }"))
		#expect(
			source.contains(
				"precondition(maximumGracefulShutdownDuration > .zero, \"invalid maximum graceful shutdown duration\")"
			),
			"run() lost the positive-bound precondition"
		)
		#expect(
			source.contains("groupConfig.maximumGracefulShutdownDuration = maximumGracefulShutdownDuration"),
			"run() no longer pins the group's graceful-shutdown bound to the app's value"
		)
		#expect(source.contains("let group = ServiceGroup(configuration: groupConfig)"))
	}

	@Test("WebApp.run() terminates within its bound when an extra service refuses to stop")
	func runTerminatesWithinBound() async throws {
		#if !os(Linux)
		let port = try await hostFreePort(base: 54_000)
		let bound = Duration.milliseconds(400)
		let app = BoundedApp(port: port, bound: bound)
		let runner = AppRunner(app: app)
		let config = ServiceGroupConfiguration(
			services: [runner],
			gracefulShutdownSignals: [],
			cancellationSignals: [],
			logger: quiet
		)
		let outer = ServiceGroup(configuration: config)
		let task = Task { try await outer.run() }
		try await hostWaitForListening(port: port)
		// let the stalling service enter its run loop before the signal.
		try await Task.sleep(for: .milliseconds(50))

		let clock = ContinuousClock()
		let start = clock.now
		await outer.triggerGracefulShutdown()
		let finished = await withTaskGroup(of: Bool.self) { race in
			race.addTask {
				_ = try? await task.value
				return true
			}
			race.addTask {
				try? await Task.sleep(for: .seconds(5))
				return false
			}
			let first = await race.next() ?? false
			race.cancelAll()
			return first
		}
		let elapsed = clock.now - start
		#expect(finished, "the app's group must finish within its finite graceful-shutdown bound")
		if finished {
			#expect(elapsed >= .milliseconds(250), "shutdown escalated before the bound elapsed: \(elapsed)")
			#expect(elapsed < .seconds(4), "shutdown waited past the configured bound: \(elapsed)")
			#expect(app.stall.wasCancelled, "the stalling service ends only when the bound escalates to cancellation")
		} else {
			task.cancel()
			_ = try? await task.value
		}
		#endif
	}
}
