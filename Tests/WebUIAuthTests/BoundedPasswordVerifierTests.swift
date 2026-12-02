import Foundation
import Testing
import WebUIAuth

// MARK: - BoundedPasswordVerifier
//
// the seam this suite pins: argon2id work is gated by an `AsyncSemaphore` and
// dispatched through a `PasswordWorkExecutor`, so a caller's concurrency is
// bounded and the KDF never runs on the cooperative pool by accident. the
// executor is a fake everywhere except the one real-path smoke case, which uses
// the cheapest usable argon2 cost so the suite stays fast.

@Suite("BoundedPasswordVerifier")
struct BoundedPasswordVerifierTests {

	/// 64 KiB, one pass: the cheapest record that still exercises the real KDF.
	private static let cheap = Argon2Parameters(timeCost: 1, memoryCostKiB: 64, parallelism: 1)
	private static let password = [UInt8]("correct horse battery staple".utf8)

	/// a real hash at `cheap`, so a fake executor's `work()` answers true.
	private static func cheapRecord() throws -> PasswordRecord {
		let salt = try PasswordVerifier.makeSalt()
		let hash = try PasswordVerifier.hash(password: password, salt: salt, parameters: cheap)
		return PasswordRecord(salt: salt, hash: hash, parameters: cheap)
	}

	@Test("concurrent verifies never exceed the permit count")
	func capsConcurrency() async throws {
		let record = try Self.cheapRecord()
		let executor = RecordingPasswordExecutor(dwell: .milliseconds(50))
		let verifier = BoundedPasswordVerifier(permits: 2, executor: executor)

		let outcomes = try await bounded("eight concurrent verifies") {
			await withTaskGroup(of: Bool.self) { group in
				for _ in 0..<8 {
					group.addTask {
						(try? await verifier.verify(password: Self.password, record: record)) ?? false
					}
				}
				var results: [Bool] = []
				for await result in group { results.append(result) }
				return results
			}
		}

		#expect(outcomes.count == 8)
		#expect(outcomes.allSatisfy { $0 }, "every verify must return the KDF's answer")

		let peak = await executor.peakInFlight
		let calls = await executor.callCount
		#expect(peak <= 2, "peak in-flight \(peak) exceeded the two permits")
		#expect(peak >= 2, "the harness never overlapped, so the cap was not exercised")
		#expect(calls == 8)
		#expect(verifier.semaphore.waiterCount == 0)
	}

	@Test("every verify dispatches through the executor")
	func dispatchesThroughExecutor() async throws {
		let record = try Self.cheapRecord()
		let executor = RecordingPasswordExecutor()
		let verifier = BoundedPasswordVerifier(permits: 1, executor: executor)

		let valid = try await bounded("one verify") {
			try await verifier.verify(password: Self.password, record: record)
		}
		#expect(valid)

		let calls = await executor.callCount
		#expect(calls == 1, "the KDF ran inline instead of through the executor seam")
	}

	@Test("a pre-cancelled verify throws without dispatching")
	func cancelledBeforeAcquire() async throws {
		let record = try Self.cheapRecord()
		let executor = RecordingPasswordExecutor(dwell: .milliseconds(20))
		let verifier = BoundedPasswordVerifier(permits: 2, executor: executor)
		let probe = CancelledVerifyProbe()

		let task = Task {
			// only reach `verify` once cancellation has landed: this is the
			// pre-cancelled case, not a mid-wait cancel.
			while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
			do {
				await probe.record(.returned(try await verifier.verify(password: Self.password, record: record)))
			} catch is CancellationError {
				await probe.record(.cancelled)
			} catch {
				await probe.record(.threwOther)
			}
		}
		task.cancel()

		let outcome = try await probe.outcome(within: .seconds(10))
		#expect(outcome == .cancelled, "a cancelled verify must throw CancellationError")

		let calls = await executor.callCount
		#expect(calls == 0, "a cancelled verify must never reach the executor")
		#expect(verifier.semaphore.waiterCount == 0)
	}

	@Test("a throwing executor returns its permit")
	func releasesPermitOnExecutorThrow() async throws {
		let record = try Self.cheapRecord()
		let executor = RecordingPasswordExecutor(throwsError: true)
		let verifier = BoundedPasswordVerifier(permits: 1, executor: executor)

		let threw = try await bounded("the throwing verify") { () -> Bool in
			do {
				_ = try await verifier.verify(password: Self.password, record: record)
				return false
			} catch BoundedVerifierTestError.executorRefused {
				return true
			}
		}
		#expect(threw)
		#expect(verifier.semaphore.waiterCount == 0)

		// one permit: if the throw leaked it, this parks until the deadline.
		let reacquired = try await bounded("the permit after a throw") {
			try await verifier.semaphore.withPermit { true }
		}
		#expect(reacquired, "a thrown verify must return its permit")
	}

	@Test("the real KDF runs behind the seam at a cheap cost")
	func realPathInline() async throws {
		let verifier = BoundedPasswordVerifier(permits: 1, executor: InlinePasswordWorkExecutor())
		let salt = [UInt8](repeating: 7, count: 16)

		let hash = try await bounded("the real hash") {
			try await verifier.hash(password: Self.password, salt: salt, parameters: Self.cheap)
		}
		let record = PasswordRecord(salt: salt, hash: hash, parameters: Self.cheap)

		let valid = try await bounded("the real verify") {
			try await verifier.verify(password: Self.password, record: record)
		}
		#expect(valid)

		let rejected = try await bounded("the wrong password") {
			try await verifier.verify(password: [UInt8]("wrong".utf8), record: record)
		}
		#expect(rejected == false)
	}
}

// MARK: - fakes

/// records dispatch count and the peak number of `run` bodies in flight. the
/// dwell is what makes overlap observable: without it every body would finish
/// before the next one starts and the cap assertion would be vacuous.
private actor RecordingPasswordExecutor: PasswordWorkExecutor {
	private(set) var callCount = 0
	private(set) var peakInFlight = 0
	private var inFlight = 0
	private let dwell: Duration
	private let throwsError: Bool

	init(dwell: Duration = .zero, throwsError: Bool = false) {
		self.dwell = dwell
		self.throwsError = throwsError
	}

	func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		callCount += 1
		inFlight += 1
		peakInFlight = max(peakInFlight, inFlight)
		if dwell > .zero { try? await Task.sleep(for: dwell) }
		inFlight -= 1
		if throwsError { throw BoundedVerifierTestError.executorRefused }
		return try work()
	}
}

private enum BoundedVerifierTestError: Error, Equatable {
	case executorRefused
	case timedOut(String)
}

private enum VerifyOutcome: Sendable, Equatable {
	case returned(Bool)
	case cancelled
	case threwOther
}

/// the outcome of an unstructured verify task, recorded where the test can poll
/// it — awaiting the task itself would let a wedged continuation hang the suite.
private actor CancelledVerifyProbe {
	private var recorded: VerifyOutcome?

	func record(_ outcome: VerifyOutcome) { recorded = outcome }

	func outcome(within seconds: Duration) async throws -> VerifyOutcome {
		let clock = ContinuousClock()
		let deadline = clock.now.advanced(by: seconds)
		while clock.now < deadline {
			if let recorded { return recorded }
			try? await Task.sleep(for: .milliseconds(2))
		}
		throw BoundedVerifierTestError.timedOut("the cancelled verify to settle")
	}
}

// MARK: - a bounded wait

/// run `body`, or fail `what` after `seconds` — a hung await is a recorded
/// failure, never a stuck test process. the timeout child cancels the group, and
/// every await inside `BoundedPasswordVerifier` is cancellation-aware.
private func bounded<T: Sendable>(
	_ what: String,
	seconds: Duration = .seconds(10),
	_ body: @escaping @Sendable () async throws -> T
) async throws -> T {
	try await withThrowingTaskGroup(of: T.self) { group in
		group.addTask { try await body() }
		group.addTask {
			try await Task.sleep(for: seconds)
			throw BoundedVerifierTestError.timedOut(what)
		}
		do {
			guard let value = try await group.next() else {
				throw BoundedVerifierTestError.timedOut(what)
			}
			group.cancelAll()
			return value
		} catch {
			group.cancelAll()
			throw error
		}
	}
}
