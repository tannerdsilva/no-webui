import Testing
import ServiceLifecycle
import WebUIHost
import WebUIAuth

// MARK: - PasswordThreadPoolService
//
// the contract: the pool's lifetime is the service's `run()`. a job dispatched
// through the executor returns while the group is running, and once the group
// has shut down the same executor refuses — which is the observable proof that
// `run()` (and nothing else) owns the start/stop pair.
//
// no `import NIOPosix` here on purpose: the seam is `PasswordThreadPoolService.executor`,
// so a consumer never has to name NIO to use it.

@Suite("password thread pool service")
struct PasswordThreadPoolServiceTests {

	@Test("the pool serves a job in the group and refuses after shutdown")
	func servesThenStops() async throws {
		let service = PasswordThreadPoolService(numberOfThreads: 1)
		let group = ServiceGroup(services: [service], logger: hostedTestLogger)
		let running = Task { try await group.run() }

		// the group starts the service asynchronously, so the first dispatches may
		// race the pool's `start()`: retry inside one bounded wait rather than
		// sleeping a guessed interval.
		let answer = try await hostRun(bounded: .seconds(10), "the pool to accept a job") {
			for _ in 0..<400 {
				if let answer = try? await service.executor.run({ 6 * 7 }) { return answer }
				try await Task.sleep(for: .milliseconds(10))
			}
			throw PasswordPoolTestError.neverStarted
		}
		#expect(answer == 42)

		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the group to finish shutting down") {
			try await running.value
		}

		// the pool died with `run()`: an ad-hoc shutdown outside the service would
		// leave this succeeding (or would be needed to make it fail) — either way
		// the lifetime would not be the service's.
		await #expect(throws: (any Error).self) {
			try await service.executor.run { 1 }
		}
	}
}

private enum PasswordPoolTestError: Error {
	case neverStarted
}
