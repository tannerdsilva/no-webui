// MARK: - PasswordWorkExecutor

/// where a password KDF runs.
///
/// the protocol exists so `WebUIAuth` can gate and dispatch argon2 work without
/// linking a concurrency runtime: `InlinePasswordWorkExecutor` is the in-module
/// door and `WebUIHost` ships a NIO-thread-pool door beside it.
public protocol PasswordWorkExecutor: Sendable {
	func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T
}

/// runs the KDF inline on the caller's task — for unit tests and
/// single-threaded CLI tools only. a server wants a real thread pool, or the
/// CPU-bound pass occupies a cooperative thread.
public struct InlinePasswordWorkExecutor: PasswordWorkExecutor {
	public init() {}

	public func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try work()
	}
}

// MARK: - BoundedPasswordVerifier

/// the unbypassable argon2 seam: every hash and every verification holds one
/// `AsyncSemaphore` permit for the whole KDF and dispatches through a
/// `PasswordWorkExecutor`, so a burst of logins can neither start an unbounded
/// number of KDFs nor park the cooperative pool.
public struct BoundedPasswordVerifier: Sendable {
	/// the admission gate. public so a caller can read `waiterCount` as
	/// backpressure without building a second, divergent semaphore.
	public let semaphore: AsyncSemaphore
	/// the dispatch door: inline, a NIO thread pool, or a test fake.
	public let executor: any PasswordWorkExecutor

	public init(permits: Int = 2, executor: any PasswordWorkExecutor) {
		self.semaphore = AsyncSemaphore(permits: permits)
		self.executor = executor
	}

	/// verify `password` against `record`, one permit held across the KDF.
	public func verify(password: [UInt8], record: PasswordRecord) async throws -> Bool {
		try await semaphore.withPermit {
			try await executor.run {
				try PasswordVerifier.verify(password: password, record: record)
			}
		}
	}

	/// hash `password` at `parameters`, one permit held across the KDF.
	public func hash(
		password: [UInt8],
		salt: [UInt8],
		parameters: Argon2Parameters = .interactive
	) async throws -> [UInt8] {
		try await semaphore.withPermit {
			try await executor.run {
				try PasswordVerifier.hash(password: password, salt: salt, parameters: parameters)
			}
		}
	}
}
