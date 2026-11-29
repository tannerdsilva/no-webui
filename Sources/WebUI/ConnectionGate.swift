import Synchronization

// MARK: - ConnectionGate

/// an admission counter for concurrent connections, used by reference servers
/// to bound memory on small hosts. each accepted channel acquires a
/// ``GatePass`` when admission succeeds and holds it for the connection's
/// lifetime; dropping the last reference to the pass returns the slot. at
/// capacity new connections are closed immediately — with the reference
/// servers' large embedded pages (a ~300 kb inlined stylesheet per launched
/// page) and the awaited-response write, a slow or non-reading client can hold
/// a page-sized buffer, so the cap is a hard memory ceiling (e.g. 256
/// connections × ~300 kb ≈ 80 mb worst case).
public final class ConnectionGate: Sendable {
	/// the gate is full: no slot can be acquired until a held ``GatePass`` is
	/// released.
	public struct MaximumConnectionsReached:Swift.Error {}
	
	/// admittance pass for connections that pass the gate. sessions must hold this pass until they are completed.
	public final class GatePass:Sendable {
		private let gate:ConnectionGate
		fileprivate init(gate:ConnectionGate) {
			self.gate = gate
		}
		deinit {
			gate.passReferenceDealloc()
		}
	}
	
	private struct State {
		var active:Int = 0
	}
	private let state:Mutex<State>

	/// the maximum number of concurrently-held acquisitions.
	public let maximum:Int

	public init(maximum:Int) {
		precondition(maximum > 0, "ConnectionGate requires a positive maximum")
		self.maximum = maximum
		self.state = Mutex(State())
	}
	
	/// the number of slots currently held (observability + tests).
	public var activeCount:Int {
		state.withLock { $0.active }
	}
	
	/// take a slot, or throw ``MaximumConnectionsReached`` when the gate is
	/// full. the returned pass owns the slot: keep it alive for exactly as
	/// long as the connection is admitted.
	public func acquireConnectionSlot() throws(MaximumConnectionsReached) -> GatePass {
		let admitted = state.withLock { s -> Bool in
			guard s.active < maximum else { return false }
			s.active += 1
			return true
		}
		guard admitted else { throw MaximumConnectionsReached() }
		return GatePass(gate: self)
	}
	
	fileprivate func passReferenceDealloc() {
		state.withLock { s in
			switch s.active {
				case 0:
					return
				default:
					s.active -= 1
			}
		}
	}
}

extension ConnectionGate {
	/// take a slot if capacity remains, else return `false` (caller closes the
	/// connection).
	@available(*, unavailable, message:"use acquireConnectionSlot()")
	public func tryAcquire() -> Bool {
		state.withLock { s in
			guard s.active < maximum else { return false }
			s.active += 1
			return true
		}
	}

	/// release a slot taken by `tryAcquire`.
	@available(*, unavailable, message:"you are now expected to hold a `GatePass` instance reference and release your stored reference to it around the approximate location of this call site.")
	public func release() {
		state.withLock { s in
			s.active = max(0, s.active - 1)
		}
	}
}
