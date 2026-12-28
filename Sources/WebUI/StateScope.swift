// MARK: - State render scope
//
// the seam between a render and the state it renders for. `WebUIState` owns the
// store and depends on this target, so the door a control's modifier calls has
// to be declared here, without naming the store: a `StateBinding<State>` carries
// the one operation a handler is allowed — `mutate` — and nothing else.
//
// the binding is typed, not erased. `State` is the page's own state type, so a
// handler closure's parameter is that type and the compiler checks the write.
// the ambient value is a task-local rather than a `RenderContext` field because
// `StatefulPage.body(_:)` receives its state *by value*: a control inside the
// body can only reach the store through the environment the render pass
// installed, and a task-local nests correctly with fragment renders and needs no
// change to `RenderContext`'s stored shape.
//
// makes unrepresentable: "the handler writes markup" — a binding has no html
// door at all; and "the handler awaits" — `mutate` is synchronous by signature,
// which is the same constraint `StateStore` states (a render body cannot await).

import Synchronization

/// the type-erased shape of a binding: enough for a task-local to carry one
/// without naming the state it is bound to.
public protocol AnyStateBinding: Sendable {
	/// the store's revision when this binding was made.
	var revision: UInt64 { get }
}

/// a typed door to the store one render is bound to.
///
/// `commit` runs the mutation through the store's own door, so the revision bump
/// and the observer notification happen exactly where every other write happens:
/// a binding cannot produce a change no observer hears about.
///
/// `read` is the other half of a two-way binding. it is optional because the
/// write door is the one every caller needs: `Store.binding` is a write-only
/// door, and only the render loop — which holds the store — can also hand over a
/// reader. a projected `Binding` needs both halves, so `StatefulPage.stateBinding`
/// and `Binding.page(_:as:)` answer `nil` for a reader-less binding rather than
/// trapping at a getter nobody expected to run.
public struct StateBinding<State: Sendable>: AnyStateBinding {
	/// the store's revision when this binding was handed out — what a render
	/// that used it was looking at.
	public let revision: UInt64

	/// the store's committed state, when this binding was made with a reader.
	public let read: (@Sendable () -> State)?

	/// the store's live revision, when this binding can read one — what a
	/// handler compares to tell whether its mutation landed. unlike ``revision``,
	/// which is the snapshot a render saw, this reads the counter at call time.
	public let currentRevision: (@Sendable () -> UInt64)?

	private let commit: @Sendable (@Sendable (inout State) -> Void) -> Void

	public init(
		revision: UInt64,
		read: (@Sendable () -> State)? = nil,
		currentRevision: (@Sendable () -> UInt64)? = nil,
		commit: @escaping @Sendable (@Sendable (inout State) -> Void) -> Void
	) {
		self.revision = revision
		self.read = read
		self.currentRevision = currentRevision
		self.commit = commit
	}

	/// apply `body` to the live state and commit the result.
	///
	/// synchronous and non-throwing on purpose: a control's mutation is a short
	/// `inout` write, and a handler that could throw would need an error page the
	/// modifier has no way to render. use `Store.mutate` when the write must be
	/// rejectable.
	public func mutate(_ body: @Sendable (inout State) -> Void) {
		commit(body)
	}

	/// apply a value-returning `body` to the live state, commit the result and
	/// hand back what the body returned.
	///
	/// the same single `commit` door as the `Void` overload: the body's result
	/// is carried out through the store's own commit path, so a caller reads an
	/// acceptance flag without boxing a lock of its own.
	public func mutate<R: Sendable>(_ body: @Sendable (inout State) -> R) -> R {
		let result = Mutex<R?>(nil)
		commit { state in
			result.withLock { $0 = body(&state) }
		}
		return result.withLock { $0! }
	}
}

/// the state binding the current render pass is bound to.
public enum StateRenderScope {
	/// the binding installed by a host's render loop, or nil outside a
	/// state-bound render.
	@TaskLocal public static var current: (any AnyStateBinding)?

	/// the ambient binding as its concrete state type, or nil when this render
	/// is not bound to a store of that state type.
	public static func binding<State: Sendable>(of _: State.Type) -> StateBinding<State>? {
		current as? StateBinding<State>
	}
}

// MARK: - The page-state binding
//
// the bridge from the ambient render scope to a SwiftUI `Binding`. it lives
// here, not in `WebUIWire`: the wire leaf cannot name `StateBinding` (it is in
// this target, above the leaf), and a `Binding` is the only thing this file
// adds to it — the leaf keeps the value type, this target keeps the door to the
// store a render pass installed.

extension Binding {
	/// the live page-state binding this render pass installed, projected to `Subject`.
	///
	/// `nil` outside a state-bound render (a bare `.markup`, a fragment patch) and
	/// `nil` when the installed binding carries no reader — the two cases where a
	/// getter has nothing to answer. the setter is always live: it runs the
	/// key-path write through ``StateBinding/mutate(_:)``, so a control's write
	/// bumps the store's revision exactly like any other commit, and it writes the
	/// *current* state rather than a copy the render happened to hold.
	///
	/// the base type is the page's state: `Binding.page(\.name, as: State.self)` is a
	/// projection of `Binding<State>` onto one field, so the key path's root and the
	/// state type are the same type — which is also what lets the call infer the
	/// generic base of a static factory.
	public static func page<Subject: Sendable>(
		_ keyPath: WritableKeyPath<Value, Subject> & Sendable,
		as _: Value.Type
	) -> Binding<Subject>? {
		guard let scope = StateRenderScope.binding(of: Value.self), let read = scope.read else {
			return nil
		}
		return Binding<Subject>(
			get: { read()[keyPath: keyPath] },
			set: { next in scope.mutate { $0[keyPath: keyPath] = next } }
		)
	}
}
