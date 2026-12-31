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

// MARK: - StateBinding.fieldBinding
//
// the instance-shaped twin of `Binding.page(_:as:)`: a render that already
// holds its `StateBinding` projects one field of the bound state into a
// two-way `Binding` without re-reading the ambient scope.

@Suite("state binding field binding")
struct StateBindingFieldBindingTests {

	private struct Box: Sendable {
		var value = 0
		var name = ""
	}

	private final class Store: Sendable {
		let state: Mutex<Box>
		let commits: Mutex<Int>
		let revision: Mutex<UInt64>

		init(_ box: Box = Box()) {
			self.state = Mutex(box)
			self.commits = Mutex(0)
			self.revision = Mutex(1)
		}

		func binding() -> StateBinding<Box> {
			StateBinding<Box>(
				revision: revision.withLock { $0 },
				read: { self.state.withLock { $0 } },
				currentRevision: { self.revision.withLock { $0 } },
				commit: { body in
					self.state.withLock { body(&$0) }
					self.commits.withLock { $0 += 1 }
					self.revision.withLock { $0 += 1 }
				}
			)
		}
	}

	@Test("fieldBinding reads the live field and writes through one commit")
	func fieldBindingProjects() {
		let store = Store(Box(value: 10, name: "a"))
		let state = store.binding()
		guard let name = state.fieldBinding(\.name) else {
			Issue.record("a binding with a reader must project")
			return
		}

		#expect(name.wrappedValue == "a")

		name.wrappedValue = "b"
		#expect(store.state.withLock { $0.name } == "b")
		#expect(store.state.withLock { $0.value } == 10, "the untouched field is preserved")
		#expect(store.commits.withLock { $0 } == 1, "one write is one commit")
		#expect(store.revision.withLock { $0 } == 2)

		name.mutate { $0 += "c" }
		#expect(store.state.withLock { $0.name } == "bc")
		#expect(store.commits.withLock { $0 } == 2)
	}

	@Test("a fieldBinding reads the live state, not the snapshot the render saw")
	func fieldBindingReadsLive() {
		let store = Store(Box(value: 10, name: "a"))
		let state = store.binding()
		guard let value = state.fieldBinding(\.value) else {
			Issue.record("a binding with a reader must project")
			return
		}
		store.state.withLock { $0.value = 99 }
		#expect(value.wrappedValue == 99)
	}

	@Test("fieldBinding is nil when the binding carries no reader")
	func fieldBindingWithoutReaderIsNil() {
		let state = StateBinding<Box>(revision: 0) { _ in }
		#expect(state.fieldBinding(\.name) == nil)
	}
}
