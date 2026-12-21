import Testing
import WebUI

// MARK: - HLC.next(peer:now:)
//
// the wall-clock mint rule: epoch = max(now, self.epoch), counter increments on
// the same epoch and resets on an advance, peer is the caller's.

@Suite("hybrid logical clock next")
struct HLCNextTests {

	@Test("successive calls at one wall time are monotonic")
	func monotonicAcrossCalls() {
		let first = HLC.zero.next(peer: 1, now: 100)
		#expect(first == HLC(epochSeconds: 100, counter: 0, peerID: 1))
		let second = first.next(peer: 1, now: 100)
		#expect(second == HLC(epochSeconds: 100, counter: 1, peerID: 1))
		let third = second.next(peer: 1, now: 100)
		#expect(third == HLC(epochSeconds: 100, counter: 2, peerID: 1))
		#expect(first < second && second < third)
	}

	@Test("a clock that reads behind the last stamp keeps the epoch and bumps the counter")
	func clockRegressionKeepsCounter() {
		let stamp = HLC(epochSeconds: 500, counter: 7, peerID: 3)
		let next = stamp.next(peer: 3, now: 400)
		#expect(next.epochSeconds == 500, "the epoch never moves backwards")
		#expect(next.counter == 8)
		#expect(stamp < next)
	}

	@Test("an epoch advance resets the counter")
	func clockAdvanceResetsCounter() {
		let stamp = HLC(epochSeconds: 500, counter: 7, peerID: 3)
		let next = stamp.next(peer: 3, now: 600)
		#expect(next == HLC(epochSeconds: 600, counter: 0, peerID: 3))
	}

	@Test("the peer is the caller's")
	func peerIsCarried() {
		let stamp = HLC(epochSeconds: 500, counter: 7, peerID: 3)
		let next = stamp.next(peer: 42, now: 500)
		#expect(next.peerID == 42)
		#expect(next.counter == 8)
		// the stamp's own peer is not consulted or preserved
		#expect(stamp.next(peer: 0, now: 500).peerID == 0)
	}

	@Test("the counter wraps rather than trapping at UInt32.max")
	func counterWraps() {
		let stamp = HLC(epochSeconds: 10, counter: .max, peerID: 1)
		let next = stamp.next(peer: 1, now: 10)
		#expect(next.counter == 0)
	}
}
