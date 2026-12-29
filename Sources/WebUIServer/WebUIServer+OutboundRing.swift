import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import ServiceLifecycle
import Synchronization
import WebUI
import WebUIWire
import WebUIDesignSystem

// MARK: - outbound ring

/// one frame queued for a socket's outbound ring.
struct OutboundFrame: Sendable, Equatable {
	/// which websocket opcode the frame is written with.
	enum Kind: Sendable, Equatable {
		case text
		case binary
	}

	/// the `(roomID, peerID)` slot an ephemeral presence frame occupies.
	/// one slot per peer: a newer presence frame replaces the pending one.
	struct PresenceKey: Sendable, Hashable {
		let roomID: UInt32
		let peerID: UInt32
	}

	let kind: Kind
	let bytes: [UInt8]
	/// `nil` for every frame that must not be coalesced (text and every
	/// non-presence binary lane).
	let presence: PresenceKey?
}

/// the bounded, per-socket outbound queue behind every websocket.
///
/// one socket, one ring, one drainer. producers enqueue; a drain task owned by
/// the socket's task group pops and writes. the ring is bounded by `maxBytes`
/// and `maxFrames` — whichever binds first — so a slow consumer cannot grow
/// the server's memory without bound.
///
/// **presence coalescing.** a frame whose ``OutboundFrame/presence`` slot is
/// set is queued once per `(roomID, peerID)`: a newer frame replaces the
/// pending one in place, so a cursor flood costs one slot per peer instead of
/// one frame per pointer move. ephemeral by definition — the newest state is
/// the whole value of the frame.
///
/// **wedged sockets.** `enqueue(_:within:)` waits up to `budget` for the drain
/// to make room. a ring that cannot make room inside that window returns
/// ``EnqueueResult/overflow``; the owner closes the socket with 1011 instead of
/// buffering forever. a single frame larger than `maxBytes` is accepted when
/// the ring is empty: the cap bounds queued work, not one frame's bytes, so a
/// maximum-size fragment can always be sent.
///
/// `final class` because the socket writer, the room fan-out and the drain task
/// must alias one queue: a value copy would fork queue depth and defeat the
/// per-socket bound (journal §6 heap table).
final class OutboundRing: Sendable {
	enum EnqueueResult: Sendable, Equatable {
		case enqueued
		case coalesced
		case overflow
		case closed
	}

	enum DrainOutcome: Sendable, Equatable {
		case closed
		case failed
	}

	private struct State: Sendable {
		/// the queued frames, oldest first. `head` is the first live index.
		var frames: [OutboundFrame] = []
		var head = 0
		/// presence slot → absolute frame index.
		var presenceSlots: [OutboundFrame.PresenceKey: Int] = [:]
		var byteCount = 0
		var closed = false
		var progress: UInt64 = 0
		var nextWaiterID: UInt64 = 0
		var waiters: [UInt64: Waiter] = [:]
	}

	/// one parked enqueue: the continuation it is suspended on, and the timer
	/// that will expire it. the timer is cancelled by whichever path resumes the
	/// waiter first, so a waiter resumed by progress or close never leaves a
	/// sleeping task behind for the rest of its budget.
	private struct Waiter: Sendable {
		let continuation: CheckedContinuation<Bool, Never>
		/// the sleeping task this waiter owns, once it has been armed. nil in the
		/// window between the park and the timer's creation.
		var timer: Task<Void, Never>?
	}

	let maxBytes: Int
	let maxFrames: Int
	/// how long an enqueue may wait for the drain before the socket is wedged.
	let budget: Duration
	private let state = Mutex(State())
	/// how many parking timers are armed: incremented before a timer is spawned,
	/// decremented when it ends (cancelled or expired).
	private let timers = Mutex(Int(0))
	private let wake: AsyncStream<Void>
	private let wakeContinuation: AsyncStream<Void>.Continuation

	init(maxBytes: Int, maxFrames: Int, budget: Duration = .milliseconds(250)) {
		precondition(maxBytes > 0, "an outbound ring needs a byte budget")
		precondition(maxFrames > 0, "an outbound ring needs a frame budget")
		self.maxBytes = maxBytes
		self.maxFrames = maxFrames
		self.budget = budget
		var continuation: AsyncStream<Void>.Continuation!
		self.wake = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
		self.wakeContinuation = continuation
	}

	/// how many frames are queued right now.
	var pendingCount: Int {
		state.withLock { $0.frames.count - $0.head }
	}

	/// how many bytes the queued frames hold.
	var pendingBytes: Int {
		state.withLock { $0.byteCount }
	}

	var isClosed: Bool {
		state.withLock { $0.closed }
	}

	/// how many enqueues are parked waiting for progress right now (test
	/// diagnostics: a resumed waiter must leave this table).
	var parkedWaiters: Int {
		state.withLock { $0.waiters.count }
	}

	/// how many parking timers are still armed (test diagnostics: a waiter
	/// resumed by progress or close cancels its timer, so this returns to zero
	/// without the budget being slept out).
	var armedParkTimers: Int {
		timers.withLock { $0 }
	}

	/// enqueue without waiting: the synchronous door tests use to pin the
	/// cap arithmetic. a producer on the serving path calls the budgeted form.
	func enqueue(_ frame: OutboundFrame) -> EnqueueResult {
		tryEnqueue(frame)
	}

	/// enqueue, waiting up to `budget` for the drain to make room.
	func enqueue(_ frame: OutboundFrame, within budget: Duration) async -> EnqueueResult {
		var observed = state.withLock { $0.progress }
		let deadline = ContinuousClock.now.advanced(by: budget)
		while true {
			let result = tryEnqueue(frame)
			if result != .overflow { return result }
			guard ContinuousClock.now < deadline else { return .overflow }
			guard await waitForProgress(since: observed, until: deadline) else {
				return isClosed ? .closed : .overflow
			}
			observed = state.withLock { $0.progress }
		}
	}

	/// stop the ring: finish the wake stream (a waiting drainer returns), and
	/// release every enqueue waiter with `false` so none parks forever.
	func close() {
		let waiters = state.withLock { state -> [Waiter] in
			guard !state.closed else { return [] }
			state.closed = true
			let all = Array(state.waiters.values)
			state.waiters.removeAll()
			return all
		}
		for waiter in waiters {
			// the waiter is being resumed by the close, so its timer has nothing
			// left to expire: cancel it rather than let it sleep out its budget.
			waiter.timer?.cancel()
			waiter.continuation.resume(returning: false)
		}
		wakeContinuation.finish()
	}

	/// pop and write every queued frame, waiting for the next one when the
	/// queue is empty. returns when the ring closes or a write fails.
	///
	/// exactly one drainer per ring: the socket's task group owns it, so a
	/// frame is written once and in queue order.
	func drain(_ write: @Sendable (OutboundFrame) async throws -> Void) async -> DrainOutcome {
		var iterator = wake.makeAsyncIterator()
		while true {
			if let frame = pop() {
				do {
					try await write(frame)
				} catch {
					close()
					return .failed
				}
				continue
			}
			if isClosed { return .closed }
			guard await iterator.next() != nil else { return .closed }
		}
	}

	// MARK: queue internals

	private func tryEnqueue(_ frame: OutboundFrame) -> EnqueueResult {
		var wakeDrainer = false
		let result: EnqueueResult = state.withLock { state in
			if state.closed { return .closed }
			if let key = frame.presence {
				if let index = state.presenceSlots[key],
				   index >= state.head,
				   index < state.frames.count {
					let old = state.frames[index]
					let delta = frame.bytes.count - old.bytes.count
					// one slot per peer, newest wins — but the slot must still
					// fit. a presence frame that cannot replace within the cap
					// is dropped; the pending one stays the newest that fits.
					guard state.byteCount + delta <= maxBytes else { return .coalesced }
					state.byteCount += delta
					state.frames[index] = frame
					return .coalesced
				}
			}
			let pending = state.frames.count - state.head
			// an empty ring accepts one frame of any size: a maximum-size
			// fragment must always have somewhere to go.
			let fitsBytes = pending == 0 || state.byteCount + frame.bytes.count <= maxBytes
			guard pending + 1 <= maxFrames, fitsBytes else { return .overflow }
			state.frames.append(frame)
			state.byteCount += frame.bytes.count
			if let key = frame.presence {
				state.presenceSlots[key] = state.frames.count - 1
			}
			wakeDrainer = pending == 0
			return .enqueued
		}
		if wakeDrainer { wakeContinuation.yield() }
		return result
	}

	private func pop() -> OutboundFrame? {
		var waiters: [Waiter] = []
		let frame: OutboundFrame? = state.withLock { state -> OutboundFrame? in
			guard state.head < state.frames.count else { return nil }
			let frame = state.frames[state.head]
			if let key = frame.presence, state.presenceSlots[key] == state.head {
				state.presenceSlots.removeValue(forKey: key)
			}
			state.head += 1
			state.byteCount -= frame.bytes.count
			state.progress &+= 1
			waiters = Array(state.waiters.values)
			state.waiters.removeAll()
			compact(&state)
			return frame
		}
		for waiter in waiters {
			// progress moved: the waiter's timer is cancelled before it wakes, so
			// a resumed enqueue never leaves a sleeping task behind.
			waiter.timer?.cancel()
			waiter.continuation.resume(returning: true)
		}
		return frame
	}

	/// drop the consumed prefix once it is worth the copy, and rebase the
	/// presence slot indices onto the compacted array.
	private func compact(_ state: inout State) {
		guard state.head >= 64, state.head * 2 >= state.frames.count else { return }
		state.frames.removeFirst(state.head)
		var slots: [OutboundFrame.PresenceKey: Int] = [:]
		slots.reserveCapacity(state.presenceSlots.count)
		for (key, index) in state.presenceSlots where index >= state.head {
			slots[key] = index - state.head
		}
		state.presenceSlots = slots
		state.head = 0
	}

	/// park until the drain pops a frame (progress moves past `observed`) or
	/// the deadline passes. returns `true` when progress moved (or the ring
	/// closed), `false` on timeout.
	///
	/// the timer that expires the waiter is stored beside its continuation, and
	/// whichever path resumes the waiter first cancels it: a park that progress
	/// or close releases never leaves a sleeping task behind for the rest of its
	/// budget. every path takes the waiter out of the table under one lock, so
	/// the continuation is resumed exactly once.
	private func waitForProgress(since observed: UInt64, until deadline: ContinuousClock.Instant) async -> Bool {
		let id = state.withLock { state -> UInt64 in
			state.nextWaiterID &+= 1
			return state.nextWaiterID
		}
		return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			let immediate = state.withLock { state -> Bool in
				if state.closed || state.progress != observed { return true }
				state.waiters[id] = Waiter(continuation: continuation, timer: nil)
				return false
			}
			if immediate {
				continuation.resume(returning: true)
				return
			}
			timers.withLock { $0 += 1 }
			let timer = Task { [weak self] in
				defer { self?.timerFinished() }
				try? await Task.sleep(until: deadline, clock: .continuous)
				guard !Task.isCancelled else { return }
				self?.expireWaiter(id)
			}
			// the waiter may have been resumed (progress or close) between the
			// park and the timer's creation: its slot is gone, so the timer is
			// cancelled at once rather than left sleeping.
			let armed = state.withLock { state -> Bool in
				guard var waiter = state.waiters[id] else { return false }
				waiter.timer = timer
				state.waiters[id] = waiter
				return true
			}
			if !armed { timer.cancel() }
		}
	}

	/// the timer's expiry: take the waiter (only one taker ever wins) and
	/// release it with `false`.
	private func expireWaiter(_ id: UInt64) {
		let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
		waiter?.continuation.resume(returning: false)
	}

	/// one parking timer ended — expired or cancelled.
	private func timerFinished() {
		timers.withLock { $0 -= 1 }
	}
}

/// a one-shot claim shared by two racing tasks: exactly one runs the close.
final class OnceClaim: Sendable {
	private let claimed = Mutex(false)

	func claim() -> Bool {
		claimed.withLock { value -> Bool in
			guard !value else { return false }
			value = true
			return true
		}
	}
}
