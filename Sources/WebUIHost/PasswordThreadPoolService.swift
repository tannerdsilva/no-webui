import Logging
import NIOPosix
import ServiceLifecycle
import WebUIAuth

// MARK: - NIOPasswordWorkExecutor

/// dispatches KDF work onto a NIO thread pool, so argon2's CPU-bound pass never
/// occupies a cooperative thread.
public struct NIOPasswordWorkExecutor: PasswordWorkExecutor {
	private let pool: NIOThreadPool

	public init(pool: NIOThreadPool) {
		self.pool = pool
	}

	public func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try await pool.runIfActive(work)
	}
}

// MARK: - PasswordThreadPoolService

/// owns a `NIOThreadPool`'s lifetime: `run()` starts it, waits for the group's
/// shutdown signal, then stops it. there is no other start or stop door — a
/// caller that wants the pool stopped stops the group.
public struct PasswordThreadPoolService: Service, Sendable {
	/// the pool this service owns. public so a caller can hand it to
	/// `NIOPasswordWorkExecutor(pool:)` itself, though `executor` is the door a
	/// `BoundedPasswordVerifier` wants.
	public let pool: NIOThreadPool
	private let logger: Logger

	public init(numberOfThreads: Int = 2, logger: Logger = Logger(label: "webui.auth.pool")) {
		precondition(numberOfThreads > 0, "PasswordThreadPoolService requires at least one thread")
		self.pool = NIOThreadPool(numberOfThreads: numberOfThreads)
		self.logger = logger
	}

	/// a dispatch door over the pool this service owns.
	public var executor: NIOPasswordWorkExecutor { NIOPasswordWorkExecutor(pool: pool) }

	public func run() async throws {
		pool.start()
		logger.info("webui auth pool: started")
		do {
			try await gracefulShutdown()
		} catch is CancellationError {
			// a cancelled group: the pool still stops below.
		}
		try await pool.shutdownGracefully()
		logger.info("webui auth pool: stopped")
	}
}
