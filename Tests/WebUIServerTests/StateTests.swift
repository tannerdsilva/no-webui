// MARK: - WebUIServerTests

// the store-facing half of the state binding: `Store.binding` reports the live
// revision through `currentRevision`, and `StateBinding.mutate` answers the
// body's result without a caller-side lock.

import Testing
@testable import WebUIServer
@testable import WebUI

@Suite("state")
struct StateTests {

	/// one small state with a value-returning mutation, so an acceptance flag
	/// is read off the return value rather than inferred from the count.
	private struct Counter: Sendable {
		var count = 0

		mutating func consume() -> Bool {
			guard count > 0 else { return false }
			count -= 1
			return true
		}
	}

	@Test("the store binding reports the live revision and bumps after mutate")
	func bindingCurrentRevisionTracksTheStore() throws {
		let store = Store(Counter(count: 2))
		let binding = store.binding
		let currentRevision = try #require(binding.currentRevision)

		#expect(currentRevision() == 0)
		#expect(binding.revision == 0)

		binding.mutate { $0.count += 1 }
		#expect(currentRevision() == 1)
		#expect(store.revision == 1)
		#expect(store.read().count == 3)
		#expect(binding.revision == 0, "the snapshot stays the revision the binding was handed out at")
	}

	@Test("a value-returning mutate returns the body's result without type hints")
	func valueReturningMutateThroughTheStore() throws {
		let store = Store(Counter(count: 1))
		let binding = store.binding

		let accepted: Bool = binding.mutate { $0.consume() }
		#expect(accepted)
		#expect(store.read().count == 0)
		#expect(store.revision == 1)
		#expect(binding.currentRevision?() == 1)

		let rejected: Bool = binding.mutate { $0.consume() }
		#expect(!rejected)
		#expect(store.read().count == 0)
		#expect(store.revision == 2)

		// the Void overload still resolves with no annotation
		binding.mutate { $0.count += 1 }
		#expect(store.read().count == 1)
		#expect(store.revision == 3)
	}

	@Test("a binding built without a store answers no live revision")
	func bindingWithoutStoreHasNoCurrentRevision() {
		let binding = StateBinding<Counter>(revision: 0) { body in
			var state = Counter()
			body(&state)
		}

		#expect(binding.currentRevision == nil)
		binding.mutate { $0.count += 1 }
	}
}
