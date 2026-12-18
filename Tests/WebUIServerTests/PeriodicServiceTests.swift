import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUIServer

// MARK: - fixtures

private enum PeriodicTestError: Error, Equatable {
	case bodyFailed
	case clockFailed
	case sourceNotFound
}

/// a clock that only moves when the test says so.
///
/// `sleep` parks on a continuation; `fire()` hands it one tick, and a `fire()`
/// that lands before the loop asks for a tick is remembered and delivered
/// immediately — the same handshake `LifecycleTests`' clock uses.
private final class ManualPeriodicClock: PeriodicClock, Sendable {
	private enum Arrival {
		case deliverNow
		case cancelNow
		case park
	}

	private struct State: Sendable {
		var waiting: CheckedContinuation<Void, any Error>?
		var pending = 0
		/// how many times the loop has asked to sleep — the loop's heartbeat.
		var waits = 0
		var cancelled = false
		var waiters: [CheckedContinuation<Void, Never>] = []
	}

	private let state = Mutex(State())

	func sleep(for interval: Duration) async throws {
		if Task.isCancelled { throw CancellationError() }
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
				let (arrival, waiters) = state.withLock { state -> (Arrival, [CheckedContinuation<Void, Never>]) in
					state.waits += 1
					let waiters = state.waiters
					state.waiters = []
					if state.cancelled { return (.cancelNow, waiters) }
					if state.pending > 0 {
						state.pending -= 1
						return (.deliverNow, waiters)
					}
					state.waiting = continuation
					return (.park, waiters)
				}
				for waiter in waiters { waiter.resume() }
				switch arrival {
				case .deliverNow: continuation.resume()
				case .cancelNow: continuation.resume(throwing: CancellationError())
				case .park: break
				}
			}
		} onCancel: {
			self.resumeWaiting(throwing: CancellationError())
		}
	}

	func fire() {
		let continuation = state.withLock { state -> CheckedContinuation<Void, any Error>? in
			guard let waiting = state.waiting else {
				state.pending += 1
				return nil
			}
			state.waiting = nil
			return waiting
		}
		continuation?.resume()
	}

	/// wait until the loop has parked on the clock `count` times.
	func waitForSleeps(_ count: Int = 1) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let already = state.withLock { state -> Bool in
				guard state.waits < count else { return true }
				state.waiters.append(continuation)
				return false
			}
			if already { continuation.resume() }
		}
	}

	private func resumeWaiting(throwing error: any Error) {
		let continuation = state.withLock { state -> CheckedContinuation<Void, any Error>? in
			state.cancelled = true
			let waiting = state.waiting
			state.waiting = nil
			return waiting
		}
		continuation?.resume(throwing: error)
	}
}

/// a clock that throws a non-cancellation error out of its first sleep.
private struct FailingClock: PeriodicClock {
	func sleep(for interval: Duration) async throws {
		throw PeriodicTestError.clockFailed
	}
}

/// a clock whose first sleep ends in cancellation.
private struct CancelledClock: PeriodicClock {
	func sleep(for interval: Duration) async throws {
		throw CancellationError()
	}
}

private let quiet = Logger(label: "test.periodic") { _ in SwiftLogNoOpLogHandler() }

private func periodicServiceSource() throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return try String(
				contentsOf: url.appendingPathComponent("Sources/WebUIServer/PeriodicService.swift"),
				encoding: .utf8
			)
		}
	}
	throw PeriodicTestError.sourceNotFound
}

// MARK: - tests

@Suite("periodic service")
struct PeriodicServiceTests {

	@Test("the interval is exposed and the continuous clock sleeps")
	func intervalAndContinuousClock() async throws {
		let service = PeriodicService(every: .milliseconds(250), logger: quiet) {}
		#expect(service.interval == .milliseconds(250))
		try await ContinuousPeriodicClock().sleep(for: .milliseconds(1))
	}

	@Test("the body runs once per interval tick")
	func bodyRunsEveryTick() async throws {
		let clock = ManualPeriodicClock()
		let runs = Mutex(0)
		let service = PeriodicService(every: .seconds(60), clock: clock, logger: quiet) {
			runs.withLock { $0 += 1 }
		}
		let task = Task { try await service.run() }
		await clock.waitForSleeps(1)
		clock.fire()
		await clock.waitForSleeps(2)
		#expect(runs.withLock { $0 } == 1)

		clock.fire()
		await clock.waitForSleeps(3)
		#expect(runs.withLock { $0 } == 2)

		task.cancel()
		try await task.value
	}

	@Test("graceful shutdown ends run() cleanly without waiting out the group bound")
	func gracefulShutdownEndsRunPromptly() async throws {
		let clock = ManualPeriodicClock()
		let service = PeriodicService(every: .seconds(60), clock: clock, logger: quiet) {}
		var config = ServiceGroupConfiguration(
			services: [service],
			gracefulShutdownSignals: [],
			cancellationSignals: [],
			logger: quiet
		)
		// far longer than the race allows: a service that waited out the bound
		// instead of returning on graceful shutdown would time out here.
		config.maximumGracefulShutdownDuration = .seconds(3_600)
		let group = ServiceGroup(configuration: config)
		let task = Task { try await group.run() }
		await clock.waitForSleeps(1)
		await group.triggerGracefulShutdown()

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
		#expect(finished, "graceful shutdown must end run() instead of waiting out the group bound")
		if !finished {
			task.cancel()
			_ = try? await task.value
		}
	}

	@Test("a body error propagates out of run after draining the shutdown sibling")
	func bodyErrorPropagates() async throws {
		let clock = ManualPeriodicClock()
		let calls = Mutex(0)
		let service = PeriodicService(every: .seconds(60), clock: clock, logger: quiet) {
			calls.withLock { $0 += 1 }
			throw PeriodicTestError.bodyFailed
		}
		let task = Task { try await service.run() }
		await clock.waitForSleeps(1)
		clock.fire()
		await #expect(throws: PeriodicTestError.bodyFailed) {
			try await task.value
		}
		#expect(calls.withLock { $0 } == 1)
	}

	@Test("a clock error propagates out of run")
	func clockErrorPropagates() async {
		let service = PeriodicService(every: .seconds(60), clock: FailingClock(), logger: quiet) {}
		await #expect(throws: PeriodicTestError.clockFailed) {
			try await service.run()
		}
	}

	@Test("a CancellationError from the body is a clean return")
	func bodyCancellationIsClean() async throws {
		let clock = ManualPeriodicClock()
		let calls = Mutex(0)
		let service = PeriodicService(every: .seconds(60), clock: clock, logger: quiet) {
			calls.withLock { $0 += 1 }
			throw CancellationError()
		}
		let task = Task { try await service.run() }
		await clock.waitForSleeps(1)
		clock.fire()
		try await task.value
		#expect(calls.withLock { $0 } == 1)
	}

	@Test("a CancellationError from the clock is a clean return")
	func clockCancellationIsClean() async throws {
		let calls = Mutex(0)
		let service = PeriodicService(every: .seconds(60), clock: CancelledClock(), logger: quiet) {
			calls.withLock { $0 += 1 }
		}
		try await service.run()
		#expect(calls.withLock { $0 } == 0)
	}

	@Test("cancelling a parked service ends run() cleanly")
	func cancellationWhileParkedIsClean() async throws {
		let clock = ManualPeriodicClock()
		let runs = Mutex(0)
		let service = PeriodicService(every: .seconds(60), clock: clock, logger: quiet) {
			runs.withLock { $0 += 1 }
		}
		let task = Task { try await service.run() }
		await clock.waitForSleeps(1)
		task.cancel()
		try await task.value
		#expect(runs.withLock { $0 } == 0)
	}

	@Test("the init preconditions a strictly positive interval")
	func positiveIntervalPrecondition() throws {
		// a precondition aborts the process and this target has no subprocess
		// fixture to catch it, so the door's shape is pinned structurally (the
		// same idiom `StyleCoreTests` uses for `StyleDecl.raw`).
		let source = try periodicServiceSource()
		#expect(
			source.contains("precondition(interval > .zero"),
			"PeriodicService.init no longer preconditions a positive interval"
		)
		#expect(
			source.contains("group.addTask { try await gracefulShutdown() }"),
			"PeriodicService.run() lost its gracefulShutdown sibling"
		)
		#expect(
			source.contains("withThrowingTaskGroup(of: Void.self)"),
			"PeriodicService.run() lost the structured task group"
		)
	}
}
