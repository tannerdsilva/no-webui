// MARK: - the room clock
//
// the directory and the WAL store both need two things from time: a monotonic
// millisecond reading (idle eviction, presence TTL) and an interruptible
// sleep (the sweep loop, the coalescing flush). neither needs wall-clock
// epoch seconds, so this seam is deliberately monotonic-only.
//
// the manual conformer exists so a 60 s idle eviction is provable in a test
// without waiting 60 s: the test advances the clock and asks the directory to
// sweep. that is the whole reason the seam is a protocol rather than a direct
// `ContinuousClock` reference.

import Synchronization

/// a monotonic millisecond clock with an interruptible sleep.
public protocol RoomClock: Sendable {
	/// milliseconds since an arbitrary monotonic origin. only differences are
	/// meaningful.
	func now() -> UInt64

	/// suspend for `duration`; throws `CancellationError` when the task is
	/// cancelled, which is how every service loop learns to stop.
	func sleep(for duration: Duration) async throws
}

/// the production clock: `ContinuousClock`, never wall time.
public struct ContinuousRoomClock: RoomClock {
	private let clock = ContinuousClock()
	private let start: ContinuousClock.Instant

	public init() {
		let clock = ContinuousClock()
		self.start = clock.now
	}

	public func now() -> UInt64 {
		Self.milliseconds(from: start.duration(to: clock.now))
	}

	public func sleep(for duration: Duration) async throws {
		try await Task.sleep(for: duration)
	}

	/// a `Duration`'s components as whole milliseconds (clamping negatives,
	/// which a monotonic difference never produces).
	static func milliseconds(from duration: Duration) -> UInt64 {
		let parts = duration.components
		let seconds = max(0, parts.seconds)
		let attoseconds = max(0, parts.attoseconds)
		return UInt64(seconds) * 1_000 + UInt64(attoseconds / 1_000_000_000_000_000)
	}
}

/// a clock a test drives by hand.
///
/// `sleep` still suspends briefly so a service loop that is not under test does
/// not spin; the interesting assertions call the sweep/broadcast door directly
/// after `advance(byMilliseconds:)`.
public final class ManualRoomClock: RoomClock, Sendable {
	private let milliseconds = Mutex<UInt64>(0)

	public init(startingAt: UInt64 = 0) {
		milliseconds.withLock { $0 = startingAt }
	}

	public func now() -> UInt64 {
		milliseconds.withLock { $0 }
	}

	public func advance(byMilliseconds amount: UInt64) {
		milliseconds.withLock { $0 += amount }
	}

	public func sleep(for duration: Duration) async throws {
		try await Task.sleep(for: .milliseconds(5))
	}
}
