import Logging
import ServiceLifecycle

// MARK: - PeriodicService

/// the clock a ``PeriodicService`` sleeps on. injectable so a test drives the
/// loop without real time (mirrors `WebUIHost.LifecycleClock`).
public protocol PeriodicClock: Sendable {
	/// suspend for `interval`, throwing `CancellationError` when the task is
	/// cancelled while waiting.
	func sleep(for interval: Duration) async throws
}

/// the wall clock: one `Task.sleep` per interval.
public struct ContinuousPeriodicClock: PeriodicClock {
	/// the zero-configuration clock.
	public init() {}

	/// sleep for `interval` on the task's own clock.
	public func sleep(for interval: Duration) async throws {
		try await Task.sleep(for: interval)
	}
}

/// a `Service` that runs `body` every `interval`, graceful-shutdown-safe by
/// construction: shutdown ends `run()` without waiting out the group's
/// maximumGracefulShutdownDuration.
///
/// a body that must do final work does it inside `body` itself: there is no
/// `shutdown()` method and no process-exit hook, and no task outlives `run()`.
public struct PeriodicService: Service, Sendable {
	/// the interval between two `body` calls.
	public let interval: Duration

	private let clock: any PeriodicClock
	private let logger: Logger
	private let body: @Sendable () async throws -> Void

	/// precondition: `interval > .zero`.
	public init(
		every interval: Duration,
		clock: any PeriodicClock = ContinuousPeriodicClock(),
		logger: Logger = Logger(label: "webui.periodic"),
		_ body: @escaping @Sendable () async throws -> Void
	) {
		precondition(interval > .zero, "PeriodicService interval must be greater than zero")
		self.interval = interval
		self.clock = clock
		self.logger = logger
		self.body = body
	}

	/// run `body` every ``interval`` until shutdown or cancellation.
	///
	/// the loop and a `gracefulShutdown()` sibling race inside one task group:
	/// a `CancellationError` from either is a clean return, any other error
	/// cancels the sibling, drains it, and rethrows.
	public func run() async throws {
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask { try await self.loop() }
			group.addTask { try await gracefulShutdown() }
			do {
				try await group.next()
			} catch is CancellationError {
				// the group asked the service to stop: expected, not a failure
			} catch {
				group.cancelAll()
				while let _ = try? await group.next() {}
				throw error
			}
			group.cancelAll()
			while let _ = try? await group.next() {}
		}
	}

	private func loop() async throws {
		while true {
			do {
				try await clock.sleep(for: interval)
			} catch is CancellationError {
				return
			}
			if Task.isCancelled { return }
			do {
				try await body()
			} catch is CancellationError {
				return
			}
		}
	}
}
