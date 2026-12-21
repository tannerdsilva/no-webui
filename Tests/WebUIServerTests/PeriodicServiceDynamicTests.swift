import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUIServer

// MARK: - the dynamic PeriodicService cadence
//
// the second initializer asks `next()` for each cycle's interval: the loop
// sleeps exactly what it was told (measured on the fake clock, no elapsed-time
// gate), a non-positive answer is floored to one millisecond, and shutdown ends
// the run between cycles.

/// a clock that records each requested interval and parks until the test fires.
private final class CadenceClock: PeriodicClock, Sendable {
	private struct State: Sendable {
		var intervals: [Duration] = []
		var waiting: CheckedContinuation<Void, any Error>?
		var pending = 0
		var cancelled = false
		var waiters: [CheckedContinuation<Void, Never>] = []
	}

	private let state = Mutex(State())

	func sleep(for interval: Duration) async throws {
		if Task.isCancelled { throw CancellationError() }
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
				let (arrival, waiters) = state.withLock { state -> (Int, [CheckedContinuation<Void, Never>]) in
					state.intervals.append(interval)
					let waiters = state.waiters
					state.waiters = []
					if state.cancelled { return (2, waiters) }
					if state.pending > 0 {
						state.pending -= 1
						return (0, waiters)
					}
					state.waiting = continuation
					return (1, waiters)
				}
				for waiter in waiters { waiter.resume() }
				switch arrival {
				case 0: continuation.resume()
				case 2: continuation.resume(throwing: CancellationError())
				default: break
				}
			}
		} onCancel: {
			let waiting = state.withLock { state -> CheckedContinuation<Void, any Error>? in
				state.cancelled = true
				let waiting = state.waiting
				state.waiting = nil
				return waiting
			}
			waiting?.resume(throwing: CancellationError())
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

	/// wait until the loop has asked the clock to sleep `count` times.
	func waitForSleeps(_ count: Int = 1) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let already = state.withLock { state -> Bool in
				guard state.intervals.count < count else { return true }
				state.waiters.append(continuation)
				return false
			}
			if already { continuation.resume() }
		}
	}

	/// the intervals the loop asked to sleep, in order.
	var intervals: [Duration] { state.withLock { $0.intervals } }
}

private let quietPeriodic = Logger(label: "test.periodic.dynamic") { _ in SwiftLogNoOpLogHandler() }

@Suite("periodic service dynamic cadence")
struct PeriodicServiceDynamicTests {

	@Test("cadences 100/250/500/1000 ms are what the loop sleeps, cycle by cycle")
	func dynamicCadences() async throws {
		let clock = CadenceClock()
		let cadence = Mutex([
			Duration.milliseconds(100),
			.milliseconds(250),
			.milliseconds(500),
			.milliseconds(1000),
		])
		let runs = Mutex(0)
		let service = PeriodicService(
			clock: clock,
			logger: quietPeriodic,
			interval: {
				cadence.withLock { list in
					list.isEmpty ? Duration.milliseconds(100) : list.removeFirst()
				}
			}
		) {
			runs.withLock { $0 += 1 }
		}

		let task = Task { try await service.run() }
		let expected: [Duration] = [.milliseconds(100), .milliseconds(250), .milliseconds(500), .milliseconds(1000)]
		for (index, duration) in expected.enumerated() {
			await clock.waitForSleeps(index + 1)
			#expect(clock.intervals[index] == duration, "cycle \(index + 1) must sleep \(duration)")
			clock.fire()
		}
		await clock.waitForSleeps(5)
		#expect(runs.withLock { $0 } == 4, "four ticks, four body runs")
		// the cadence list is spent: the fallback cadence is used after it.
		#expect(clock.intervals[4] == .milliseconds(100))

		task.cancel()
		try await task.value
	}

	@Test("a non-positive interval is floored to one millisecond")
	func nonPositiveIntervalIsFloored() async throws {
		let clock = CadenceClock()
		let asked = Mutex([Duration.zero, Duration.milliseconds(-5), Duration.milliseconds(250)])
		let service = PeriodicService(
			clock: clock,
			logger: quietPeriodic,
			interval: { asked.withLock { list in list.isEmpty ? .milliseconds(250) : list.removeFirst() } }
		) {}

		let task = Task { try await service.run() }
		await clock.waitForSleeps(1)
		#expect(clock.intervals[0] == .milliseconds(1), "zero is floored to 1 ms")
		clock.fire()
		await clock.waitForSleeps(2)
		#expect(clock.intervals[1] == .milliseconds(1), "a negative interval is floored to 1 ms")
		clock.fire()
		await clock.waitForSleeps(3)
		#expect(clock.intervals[2] == .milliseconds(250), "a positive interval is used verbatim")

		task.cancel()
		try await task.value
	}

	@Test("shutdown between cycles ends run() cleanly")
	func shutdownBetweenCycles() async throws {
		let clock = CadenceClock()
		let runs = Mutex(0)
		let service = PeriodicService(
			clock: clock,
			logger: quietPeriodic,
			interval: { .milliseconds(50) }
		) {
			runs.withLock { $0 += 1 }
		}
		var config = ServiceGroupConfiguration(
			services: [service],
			gracefulShutdownSignals: [],
			cancellationSignals: [],
			logger: quietPeriodic
		)
		config.maximumGracefulShutdownDuration = .seconds(3_600)
		let group = ServiceGroup(configuration: config)
		let task = Task { try await group.run() }

		await clock.waitForSleeps(1)
		clock.fire()
		await clock.waitForSleeps(2)
		#expect(runs.withLock { $0 } == 1)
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
		#expect(finished, "graceful shutdown must end run() between cycles")
		if !finished {
			task.cancel()
			_ = try? await task.value
		}
		// no cycle ran after the shutdown: the parked sleep never fired again.
		#expect(runs.withLock { $0 } == 1)
	}

	@Test("the dynamic init reports no fixed interval")
	func dynamicIntervalIsZero() {
		let service = PeriodicService(
			clock: CadenceClock(),
			logger: quietPeriodic,
			interval: { .milliseconds(10) }
		) {}
		#expect(service.interval == .zero)
	}
}
