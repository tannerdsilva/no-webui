import Testing
import Foundation
import WebUIAuth

// MARK: - AsyncSemaphore

@Suite("AsyncSemaphore")
struct AsyncSemaphoreTests {

	@Test("concurrent holders never exceed the permit count")
	func capsConcurrency() async {
		let semaphore = AsyncSemaphore(permits: 2)
		let counter = ConcurrencyCounter()
		await withTaskGroup(of: Void.self) { group in
			for _ in 0..<10 {
				group.addTask {
					await semaphore.wait()
					let observed = await counter.enter()
					#expect(observed <= 2)
					try? await Task.sleep(for: .milliseconds(20))
					await counter.exit()
					semaphore.signal()
				}
			}
		}
		let ran = await counter.total
		#expect(ran == 10)
	}

	@Test("signal without waiters releases a permit for a later wait")
	func signalLeavesPermit() async {
		let semaphore = AsyncSemaphore(permits: 1)
		await semaphore.wait()
		semaphore.signal()
		// a second acquire succeeds immediately because the permit was returned.
		await semaphore.wait()
		semaphore.signal()
	}

	@Test("waiters are resumed in order")
	func resumesWaiters() async {
		let semaphore = AsyncSemaphore(permits: 1)
		_ = await semaphore.waitThenHold() // hold the single permit
		let order = OrderRecorder()
		// stage the parks deterministically: wait until `a` is provably
		// parked (count == 1) before starting `b`, so enqueue order is
		// guaranteed a-before-b and the fifo wakeup is predictable.
		async let a: Void = {
			await semaphore.wait()
			await order.record("a")
			semaphore.signal()
		}()
		while semaphore.waiterCount < 1 {
			await Task.yield()
		}
		async let b: Void = {
			await semaphore.wait()
			await order.record("b")
			semaphore.signal()
		}()
		while semaphore.waiterCount < 2 {
			await Task.yield()
		}
		semaphore.signal() // releases a (fifo)
		_ = await (a, b)
		let recorded = await order.sequence
		#expect(recorded == ["a", "b"])
	}

	@Test("5000 wait/signal cycles under two permits never drop a wakeup")
	func highContentionWaitSignalNeverDropsWakeup() async {
		let semaphore = AsyncSemaphore(permits: 2)
		let progress = ProgressCounter()
		let finished = await completesWithin(seconds: 20) {
			await withTaskGroup(of: Void.self) { group in
				for _ in 0..<5_000 {
					group.addTask {
						await semaphore.wait()
						await progress.enter()
						try? await Task.sleep(for: .microseconds(50))
						await progress.exit()
						semaphore.signal()
						await progress.completeOne()
					}
				}
			}
		}
		#expect(finished, "5000 wait/signal cycles did not finish in time: a wakeup was dropped")
		guard finished else { return }
		let completed = await progress.completed
		let peak = await progress.peak
		#expect(completed == 5_000)
		#expect(peak <= 2)
		#expect(semaphore.waiterCount == 0)
	}

	@Test("acquire on a pre-cancelled task throws without consuming a permit")
	func acquireRespectsPreCancelledTask() async {
		let semaphore = AsyncSemaphore(permits: 2)
		let outcome = OutcomeBox()
		let finished = await completesWithin(seconds: 5) {
			let task = Task<Void, any Error> {
				withUnsafeCurrentTask { $0?.cancel() }
				try await semaphore.acquire()
			}
			do {
				try await task.value
				await outcome.set(.acquired)
			} catch is CancellationError {
				await outcome.set(.cancelled)
			} catch {
				await outcome.set(.other)
			}
		}
		#expect(finished)
		#expect(await outcome.value == .cancelled)
		#expect(semaphore.waiterCount == 0)
		// both permits are still free: two acquires succeed without parking.
		let reacquired = await completesWithin(seconds: 5) {
			_ = try? await semaphore.acquire()
			_ = try? await semaphore.acquire()
		}
		#expect(reacquired)
		#expect(semaphore.waiterCount == 0)
		semaphore.signal()
		semaphore.signal()
	}

	@Test("acquire unparks and throws when cancelled mid-wait")
	func acquireUnparksAndThrowsOnMidWaitCancel() async {
		let semaphore = AsyncSemaphore(permits: 1)
		_ = try? await semaphore.acquire() // hold the only permit
		let outcome = OutcomeBox()
		let task = Task<Void, any Error> {
			do {
				try await semaphore.acquire()
				await outcome.set(.acquired)
			} catch is CancellationError {
				await outcome.set(.cancelled)
			} catch {
				await outcome.set(.other)
			}
		}
		let parked = await waitForWaiterCount(semaphore, 1, seconds: 5)
		#expect(parked)
		task.cancel()
		let finished = await completesWithin(seconds: 5) {
			_ = try? await task.value
		}
		#expect(finished)
		#expect(await outcome.value == .cancelled)
		#expect(semaphore.waiterCount == 0)
		// the parked waiter never consumed the permit: returning it makes the
		// next acquire immediate.
		semaphore.signal()
		let reacquired = await completesWithin(seconds: 5) {
			_ = try? await semaphore.acquire()
		}
		#expect(reacquired)
		semaphore.signal()
	}

	@Test("2000 withPermit tasks with one third cancelled leave no state behind")
	func acquireRandomCancelStressLeavesZeroLeaks() async {
		let permits = 3
		let semaphore = AsyncSemaphore(permits: permits)
		let progress = ProgressCounter()
		let finished = await completesWithin(seconds: 30) {
			await withTaskGroup(of: Void.self) { group in
				for index in 0..<2_000 {
					group.addTask {
						// deterministic one-in-three cancellation, no shared rng.
						let cancelWork = index % 3 == 0
						let worker = Task {
							try? await semaphore.withPermit {
								await progress.enter()
								try? await Task.sleep(for: .microseconds(50))
								await progress.exit()
							}
						}
						if cancelWork {
							worker.cancel()
						}
						_ = await worker.value
						await progress.completeOne()
					}
				}
			}
		}
		#expect(finished, "2000 withPermit tasks did not finish in time")
		guard finished else { return }
		let completed = await progress.completed
		let peak = await progress.peak
		#expect(completed == 2_000)
		#expect(peak <= permits)
		#expect(semaphore.waiterCount == 0)
		let reacquired = await completesWithin(seconds: 5) {
			for _ in 0..<permits {
				_ = try? await semaphore.acquire()
			}
		}
		#expect(reacquired)
		#expect(semaphore.waiterCount == 0)
		for _ in 0..<permits {
			semaphore.signal()
		}
	}

	@Test("a throwing withPermit body still returns the permit")
	func withPermitSignalsOnThrow() async {
		let semaphore = AsyncSemaphore(permits: 1)
		var threw = false
		do {
			try await semaphore.withPermit { () async throws -> Void in throw PermitBoom() }
		} catch is PermitBoom {
			threw = true
		} catch {
		}
		#expect(threw)
		#expect(semaphore.waiterCount == 0)
		// the permit came back: a fresh acquire succeeds immediately.
		let reacquired = await completesWithin(seconds: 5) {
			_ = try? await semaphore.acquire()
		}
		#expect(reacquired)
		semaphore.signal()
	}
}

private actor ConcurrencyCounter {
	private var _active = 0
	private var _total = 0
	func enter() -> Int {
		_active += 1
		_total += 1
		return _active
	}
	func exit() {
		_active -= 1
	}
	var total: Int { _total }
}

private actor OrderRecorder {
	private var _sequence: [String] = []
	func record(_ name: String) { _sequence.append(name) }
	var sequence: [String] { _sequence }
}

private extension AsyncSemaphore {
	func waitThenHold() async -> Bool {
		await wait()
		return true
	}
}

private actor ProgressCounter {
	private var _active = 0
	private var _peak = 0
	private var _completed = 0
	func enter() {
		_active += 1
		if _active > _peak { _peak = _active }
	}
	func exit() {
		_active -= 1
	}
	func completeOne() {
		_completed += 1
	}
	var completed: Int { _completed }
	var peak: Int { _peak }
}

private enum AcquireOutcome: Sendable, Equatable {
	case acquired
	case cancelled
	case other
}

private actor OutcomeBox {
	private var _value: AcquireOutcome?
	func set(_ outcome: AcquireOutcome) { _value = outcome }
	var value: AcquireOutcome? { _value }
}

private actor CompletionFlag {
	private var marked = false
	func mark() { marked = true }
	var isMarked: Bool { marked }
}

private struct PermitBoom: Error {}

/// runs `operation` and reports whether it finished before the deadline. on
/// timeout the operation is cancelled but never awaited, so a wedged
/// continuation cannot hang the test executable.
private func completesWithin(
	seconds: Int,
	_ operation: @escaping @Sendable () async -> Void
) async -> Bool {
	let flag = CompletionFlag()
	let work = Task {
		await operation()
		await flag.mark()
	}
	let clock = ContinuousClock()
	let deadline = clock.now.advanced(by: .seconds(seconds))
	while clock.now < deadline {
		if await flag.isMarked {
			await work.value
			return true
		}
		try? await Task.sleep(for: .milliseconds(2))
	}
	work.cancel()
	return false
}

private func waitForWaiterCount(_ semaphore: AsyncSemaphore, _ target: Int, seconds: Int) async -> Bool {
	let clock = ContinuousClock()
	let deadline = clock.now.advanced(by: .seconds(seconds))
	while clock.now < deadline {
		if semaphore.waiterCount >= target { return true }
		try? await Task.sleep(for: .milliseconds(2))
	}
	return semaphore.waiterCount >= target
}
