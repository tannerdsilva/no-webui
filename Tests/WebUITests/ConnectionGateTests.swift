import Testing
import WebUI

// MARK: - ConnectionGate
//
// the gate hands out a ``ConnectionGate/GatePass`` per admitted connection: the
// pass owns the slot, and dropping the last reference to it returns the slot.
// `tryAcquire()`/`release()` are unavailable, so every test here exercises the
// ticket model the server actually uses.

@Suite("ConnectionGate")
struct ConnectionGateTests {

	@Test("admits up to the maximum and rejects beyond it")
	func admitsUpToMax() throws {
		let gate = ConnectionGate(maximum: 3)
		let first = try gate.acquireConnectionSlot()
		let second = try gate.acquireConnectionSlot()
		let third = try gate.acquireConnectionSlot()
		#expect(throws: ConnectionGate.MaximumConnectionsReached.self) {
			try gate.acquireConnectionSlot()
		}
		#expect(gate.activeCount == 3)
		withExtendedLifetime((first, second, third)) {}
	}

	@Test("dropping a pass returns its capacity")
	func droppingPassReturnsCapacity() throws {
		let gate = ConnectionGate(maximum: 2)
		var released: ConnectionGate.GatePass? = try gate.acquireConnectionSlot()
		#expect(released != nil)
		let held = try gate.acquireConnectionSlot()
		#expect(throws: ConnectionGate.MaximumConnectionsReached.self) {
			try gate.acquireConnectionSlot()
		}
		released = nil
		#expect(gate.activeCount == 1)
		let replacement = try gate.acquireConnectionSlot()
		#expect(gate.activeCount == 2)
		withExtendedLifetime((held, replacement)) {}
	}

	@Test("a pass releases its slot exactly once")
	func passReleasesExactlyOnce() throws {
		let gate = ConnectionGate(maximum: 1)
		var pass: ConnectionGate.GatePass? = try gate.acquireConnectionSlot()
		#expect(pass != nil)
		#expect(gate.activeCount == 1)
		pass = nil
		#expect(gate.activeCount == 0)
		// over-release is unrepresentable: the pass is gone, and a fresh one is
		// the only way back in.
		let again = try gate.acquireConnectionSlot()
		#expect(gate.activeCount == 1)
		withExtendedLifetime(again) {}
	}

	@Test("concurrent acquire/drop churn stays consistent")
	func concurrentChurn() async {
		let gate = ConnectionGate(maximum: 4)
		let total = 300
		await withTaskGroup(of: Int.self) { group in
			for _ in 0..<total {
				group.addTask {
					for _ in 0..<100_000 {
						if let pass = try? gate.acquireConnectionSlot() {
							// hold the slot for this task's turn, then drop it
							withExtendedLifetime(pass) {}
							return 0
						}
						await Task.yield()
					}
					return -1
				}
			}
			var failed = 0
			for await result in group {
				if result != 0 { failed += 1 }
			}
			#expect(failed == 0)
		}
		#expect(gate.activeCount == 0)
	}
}
