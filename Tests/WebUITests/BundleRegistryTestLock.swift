import Synchronization

/// `BundleRegistry` is process-global static state, and Swift Testing runs
/// suites in parallel — every suite that installs into the registry holds this
/// lock so one suite's `install` cannot clear another's tables mid-test.
enum BundleRegistryTestLock {
	private static let lock = Mutex<Void>(())

	static func withLock<T>(_ body: () throws -> T) rethrows -> T {
		try lock.withLock { _ in try body() }
	}
}
