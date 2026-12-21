import Synchronization
import Testing
import WebUI

// MARK: - Binding.mutate
//
// read, mutate in place, write back: one setter call per mutate, and a
// projected binding's read-modify-write still commits once.

@Suite("binding mutate")
struct BindingMutateTests {

	private struct Box: Sendable {
		var value = 0
		var name = ""
	}

	@Test("mutate reads, changes and writes once")
	func mutateCommitsOnce() {
		let state = Mutex(Box(value: 10, name: "a"))
		let writes = Mutex(0)
		let binding = Binding<Int>(
			get: { state.withLock { $0.value } },
			set: { next in
				state.withLock { $0.value = next }
				writes.withLock { $0 += 1 }
			}
		)

		binding.mutate { $0 += 5 }

		#expect(state.withLock { $0.value } == 15)
		#expect(writes.withLock { $0 } == 1, "one mutate is one commit")
	}

	@Test("mutate on a projected binding writes one field and commits once")
	func mutateOnProjection() {
		let state = Mutex(Box(value: 10, name: "a"))
		let writes = Mutex(0)
		let binding = Binding<Box>(
			get: { state.withLock { $0 } },
			set: { next in
				state.withLock { $0 = next }
				writes.withLock { $0 += 1 }
			}
		)

		binding.name.mutate { $0 += "b" }

		#expect(state.withLock { $0.name } == "ab")
		#expect(state.withLock { $0.value } == 10, "the untouched field is preserved")
		#expect(writes.withLock { $0 } == 1)
	}

	@Test("mutate on a constant binding is a no-op that still reads")
	func mutateOnConstant() {
		var seen = 0
		let binding = Binding<Int>.constant(3)
		binding.mutate { value in
			seen = value
			value = 99
		}
		#expect(seen == 3)
		#expect(binding.wrappedValue == 3)
	}
}
