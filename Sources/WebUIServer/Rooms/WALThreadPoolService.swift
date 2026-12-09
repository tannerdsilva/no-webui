// MARK: - the WAL's work executor
//
// the journal's first law, made structural: no `FileHandle` call and no
// `synchronize()` may ever run on a cooperative executor thread. a cooperative
// thread is a fixed-size pool shared by every `async` function in the process —
// one blocking fsync on it stalls unrelated work (a render, a socket read, a
// presence tick) for as long as the card takes, which on a microSD is
// milliseconds, not microseconds.
//
// so the store does not call the filesystem itself: it hands each blocking
// closure to a ``WALWorkExecutor``. the inline conformer is the unit-test and
// embedded double (the call runs on the caller's task, which is exactly what a
// test wants to observe); ``NIOWALWorkExecutor`` dispatches onto a real
// `NIOThreadPool`, and ``WALThreadPoolService`` owns that pool's lifetime as one
// `Service` in the group.
//
// second law: the pool's start and stop live inside `run()`. there is no
// `shutdown()` to forget, and no door that starts a pool nobody stops.

import Logging
import NIOPosix
import ServiceLifecycle

/// runs one blocking closure somewhere that is not a cooperative executor
/// thread.
///
/// the generic parameter is the work's value; it is `Sendable` because the
/// result crosses a thread boundary. the closure is `@Sendable` for the same
/// reason: it may run on another thread, so it may not capture task-local or
/// non-Sendable state.
public protocol WALWorkExecutor: Sendable {
	/// run `work` and return its value, rethrowing its error.
	func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T
}

// MARK: - InlineWALWorkExecutor

/// the no-dispatch conformer: `work` runs on the calling task.
///
/// this is the default `DiskWALStore` executor, which keeps the store's unit
/// tests synchronous, deterministic and free of a thread pool. a production
/// host that mounts ``WALThreadPoolService`` passes its
/// ``WALThreadPoolService/executor`` instead.
public struct InlineWALWorkExecutor: WALWorkExecutor {
	public init() {}

	public func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try work()
	}
}

// MARK: - NIOWALWorkExecutor

/// dispatches blocking work onto a `NIOThreadPool`.
///
/// `runIfActive` is the pool's own async door: it refuses (rather than traps)
/// once the pool has shut down, so a store that outlives its service reports a
/// failed write instead of crashing the process.
public struct NIOWALWorkExecutor: WALWorkExecutor {
	private let pool: NIOThreadPool

	public init(pool: NIOThreadPool) {
		self.pool = pool
	}

	public func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try await pool.runIfActive(work)
	}
}

// MARK: - WALThreadPoolService

/// owns a `NIOThreadPool` for the WAL store: `run()` starts it, waits for the
/// group's shutdown signal, then shuts it down.
///
/// one thread by default. the store serializes its own flushes through its
/// actor, so the pool exists to move the blocking syscalls off the cooperative
/// threads, not to run writes in parallel — a second thread would only contend
/// for the same file descriptor.
public struct WALThreadPoolService: Service, Sendable {
	/// the pool this service owns. public so a caller can wrap it in its own
	/// executor, though ``executor`` is the door `DiskWALStore` wants.
	public let pool: NIOThreadPool
	private let logger: Logger

	public init(numberOfThreads: Int = 1, logger: Logger = Logger(label: "webui.rooms.wal.pool")) {
		precondition(numberOfThreads > 0, "WALThreadPoolService requires at least one thread")
		self.pool = NIOThreadPool(numberOfThreads: numberOfThreads)
		self.logger = logger
	}

	/// a dispatch door over the pool this service owns.
	public var executor: NIOWALWorkExecutor { NIOWALWorkExecutor(pool: pool) }

	public func run() async throws {
		pool.start()
		logger.info("webui rooms: WAL thread pool started")
		do {
			try await gracefulShutdown()
		} catch is CancellationError {
			// a cancelled group: the pool still stops below.
		}
		try await pool.shutdownGracefully()
		logger.info("webui rooms: WAL thread pool stopped")
	}
}
