import WebUIAuth

/// one permit serializes the tests that install `HTMLClassValidator.onUndefined`.
///
/// the hook is process-global, and Swift Testing runs suites in parallel inside
/// one target: two hook-installing tests would otherwise read each other's
/// undefined classes (and one test's `defer { = nil }` would silence another mid
/// render). a test holds the permit across set → render → clear.
enum ClassValidatorHookGate {
	static let serial = AsyncSemaphore(permits: 1)
}
