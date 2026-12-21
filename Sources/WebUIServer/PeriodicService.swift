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
	/// the interval between two `body` calls. for the dynamic initializer there
	/// is no fixed interval — it reads `.zero`.
	public let interval: Duration

	private enum Cadence: Sendable {
		/// one fixed interval, every cycle.
		case fixed(Duration)
		/// the interval the next cycle asks for, read after each body run.
		case dynamic(@Sendable () async -> Duration)
	}

	private let cadence: Cadence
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
		self.cadence = .fixed(interval)
		self.clock = clock
		self.logger = logger
		self.body = body
	}

	/// the dynamic cadence: `next()` is asked for the interval before every
	/// sleep, so a service can follow a rate that changes while it runs (a
	/// config reload, a rate limit the host just learned about).
	///
	/// `next()` answers a `Duration` each cycle; a non-positive answer is
	/// treated as `.milliseconds(1)` rather than spinning with no sleep or
	/// trapping the clock — a zero-interval cadence would busy-loop the body.
	/// `interval` reads `.zero` on this door: there is no fixed interval.
	public init(
		clock: any PeriodicClock = ContinuousPeriodicClock(),
		logger: Logger = Logger(label: "webui.periodic"),
		interval next: @escaping @Sendable () async -> Duration,
		_ body: @escaping @Sendable () async throws -> Void
	) {
		self.interval = .zero
		self.cadence = .dynamic(next)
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

	/// the interval the next cycle sleeps for: the fixed value, or the cadence
	/// asked for on the spot with a non-positive answer floored to one
	/// millisecond.
	private func nextInterval() async -> Duration {
		switch cadence {
		case .fixed(let interval):
			return interval
		case .dynamic(let next):
			let asked = await next()
			return asked > .zero ? asked : .milliseconds(1)
		}
	}

	private func loop() async throws {
		while true {
			let interval = await nextInterval()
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
