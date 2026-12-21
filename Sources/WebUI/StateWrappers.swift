import Synchronization

// MARK: - State wrappers
//
// swiftui's four state doors, hand-written: no macro, no synthesis, one small
// wrapper per door. what they wrap is this framework's render model, not
// swiftui's: a page's state lives in the store a render pass installed
// (`StateRenderScope`), and a `Binding` is a getter/setter pair
// (`WebUIWire.Binding`). so the wrappers are the seam between a view written
// with property-wrapper syntax and the store a `StatefulPageSession` handed the
// pass — and `StateRenderScope` answering nil is not an error, it is the
// documented shape of a render that is not bound to a store (a bare `.markup`,
// a fragment patch), which every wrapper here degrades through.
//
// the local cell is what makes a wrapper usable outside a state-bound render:
// a value-type view is rebuilt per render, so the wrapper owns a `Mutex`-backed
// box for the render's lifetime rather than a `var` that would vanish with the
// struct. `@State` writes that cell when no store is in scope and reads it back
// on the next read in the same render; `@Bindable` never owns storage — it
// borrows the binding it was handed, so a write with no store behind it is
// dropped exactly like `Binding.constant`'s.

// MARK: - State

/// the view's own state, seeded from the page store when the render is bound to one.
///
/// the wrapped value is the ambient store's state when the pass installed a
/// binding of this wrapper's own type (`StateRenderScope.binding(of:)`), and the
/// seed otherwise — so a page that renders through `StatefulPageSession` reads
/// the committed state, and a `.markup` render outside a store reads the value
/// the wrapper was written with. the same rule drives the setter: a write
/// commits to the store when one is in scope, and lands in this wrapper's own
/// cell when none is.
///
/// `$state` is the two-way projection a control takes: ``Binding/page(_:as:)``
/// when a reader is installed, else a binding over the local cell. it is never
/// nil — a view whose state has no store behind it still hands its controls a
/// working binding, which is what lets one body serve both render paths.
///
///     struct Counter: View {
///         @State var count = 0
///         var body: some View {
///             Button("bump") { count += 1 }
///             Text("count \(count)")
///         }
///     }
@propertyWrapper
public struct State<Value: Sendable>: Sendable {
	/// the render-local fallback: what this wrapper reads and writes when no
	/// store is in scope. `Mutex`-backed so the wrapper itself is `Sendable`
	/// without `@unchecked`.
	private let cell: StateCell<Value>

	public init(wrappedValue: Value) {
		self.cell = StateCell(wrappedValue)
	}

	public var wrappedValue: Value {
		get { StateRenderScope.binding(of: Value.self)?.read?() ?? cell.value }
		nonmutating set {
			if let scope = StateRenderScope.binding(of: Value.self) {
				scope.mutate { $0 = newValue }
			} else {
				cell.value = newValue
			}
		}
	}

	public var projectedValue: Binding<Value> {
		Binding.page(\.self, as: Value.self)
			?? Binding(get: { cell.value }, set: { cell.value = $0 })
	}
}

// MARK: - Bindable

/// a borrowed two-way value: the door a view hands a control when it did not
/// create the state itself.
///
/// where ``State`` owns a seed, a `Bindable` is handed its value — either a
/// ``Binding`` a caller already holds, or a plain value that projects the
/// ambient page store when the render is bound to one. it never owns storage,
/// so a write outside a state-bound render is dropped rather than kept: a
/// bindable is a projection, and a projection with nothing behind it has
/// nowhere to write.
///
/// `$value.field` is the `@dynamicMemberLookup` projection ``Binding`` already
/// carries, so the swiftui spelling works on the projection without a second
/// implementation here.
///
///     struct Form: View {
///         @Bindable var state: PageState
///         var body: some View { TextField("Name", text: $state.name) }
///     }
@propertyWrapper
public struct Bindable<Value: Sendable>: Sendable {
	private let binding: Binding<Value>

	/// a value projected from the ambient store, or a constant when no store is
	/// in scope — the memberwise door `@Bindable var state: PageState` takes.
	public init(wrappedValue: Value) {
		self.binding = Binding.page(\.self, as: Value.self) ?? .constant(wrappedValue)
	}

	/// a binding the caller already holds — the explicit door, which bypasses
	/// the ambient store entirely.
	public init(_ binding: Binding<Value>) {
		self.binding = binding
	}

	public var wrappedValue: Value {
		get { binding.wrappedValue }
		nonmutating set { binding.wrappedValue = newValue }
	}

	public var projectedValue: Binding<Value> { binding }
}

// MARK: - PagePrincipal

/// who a render pass is for, as the page may read it: an identity id and the
/// roles it carries.
///
/// auth-free by construction — the host maps its own principal onto this value
/// at the render boundary, so neither `WebUI` nor `WebUIServer` links
/// `WebUIAuth`. a view inside a page body reads it through the environment,
/// like swiftui's:
///
///     @Environment(\.principal) var principal
///     Text(principal.identityID ?? "guest")
public struct PagePrincipal: Sendable, Equatable, Hashable {
	/// the identity the pass renders for, or nil for an anonymous pass.
	public let identityID: String?
	/// the roles the identity carries; empty when anonymous or role-less.
	public let roles: Set<String>

	public init(identityID: String? = nil, roles: Set<String> = []) {
		self.identityID = identityID
		self.roles = roles
	}

	/// the anonymous pass: no identity, no roles.
	public static let anonymous = PagePrincipal()
}

// MARK: - Environment

/// the render-pass facts a view reads without being handed them.
///
/// swiftui reads an environment of system-provided values; the values this
/// framework has are the ones a render pass actually carries: the locale and
/// writing direction it speaks, the session it mints ids in, whether a pass is
/// in force at all, who the pass renders for, and the store revision the render
/// is looking at. outside a pass the defaults are the ones a bare `.markup`
/// render has always produced (english, `ltr`, no session, anonymous), so a
/// view written with `@Environment` renders the same bytes as one that
/// hard-coded the defaults.
public struct EnvironmentValues: Sendable {
	/// the page's language, as a BCP-47 tag (`en` outside a pass).
	public var locale: String
	/// the page's base writing direction (`ltr` outside a pass).
	public var direction: Directionality
	/// the render session's name (empty outside a pass).
	public var session: String
	/// whether a `RenderContext` is in force for this render.
	public var hasRenderPass: Bool
	/// the store revision this render is bound to, or nil when the render is
	/// not bound to a store — the same nil ``Binding/page(_:as:)`` answers.
	public var stateRevision: UInt64?
	/// who the render pass is for (`PagePrincipal/anonymous` outside a pass).
	public var principal: PagePrincipal

	public init(
		locale: String = "en",
		direction: Directionality = .ltr,
		session: String = "",
		hasRenderPass: Bool = false,
		stateRevision: UInt64? = nil,
		principal: PagePrincipal = .anonymous
	) {
		self.locale = locale
		self.direction = direction
		self.session = session
		self.hasRenderPass = hasRenderPass
		self.stateRevision = stateRevision
		self.principal = principal
	}

	/// the environment the render in force answers from.
	public static var current: EnvironmentValues {
		let pass = RenderContext.current
		return EnvironmentValues(
			locale: pass?.locale ?? "en",
			direction: pass?.direction ?? .ltr,
			session: pass?.session.rawValue ?? "",
			hasRenderPass: pass != nil,
			stateRevision: StateRenderScope.current?.revision,
			principal: pass?.principal ?? .anonymous
		)
	}
}

/// one environment value, read through a key path into ``EnvironmentValues``.
///
///     @Environment(\.locale) var locale
///     @Environment(\.stateRevision) var revision
@propertyWrapper
public struct Environment<Value: Sendable>: Sendable {
	private let keyPath: KeyPath<EnvironmentValues, Value> & Sendable

	public init(_ keyPath: KeyPath<EnvironmentValues, Value> & Sendable) {
		self.keyPath = keyPath
	}

	/// read at access time, not at init: a view built before the pass installs
	/// its context still reads the pass it renders inside.
	public var wrappedValue: Value {
		EnvironmentValues.current[keyPath: keyPath]
	}
}

// MARK: - FocusState

/// the view's focus flag, with the binding the engine's focus markers take.
///
/// focus is a client concern in this framework — the engine resolves
/// `data-focus-into`/`data-focus-return`, and a control that asks for the
/// first paint's focus ships the html `autofocus` attribute. what the server
/// needs from `@FocusState` is the flag itself and a binding over it, which is
/// what this wrapper is: a render-local cell (`Mutex`-backed, like ``State``'s
/// fallback) plus `$isFocused`.
///
///     @FocusState var nameFocused
///     TextField("Name", text: name).flag(.autofocus, when: nameFocused)
@propertyWrapper
public struct FocusState: Sendable {
	private let cell: StateCell<Bool>

	public init(wrappedValue: Bool = false) {
		self.cell = StateCell(wrappedValue)
	}

	public var wrappedValue: Bool {
		get { cell.value }
		nonmutating set { cell.value = newValue }
	}

	public var projectedValue: Binding<Bool> {
		Binding(get: { cell.value }, set: { cell.value = $0 })
	}
}

// MARK: - the cell

/// the render-local box a wrapper falls back to: one value behind a `Mutex`, so
/// a value-type wrapper holding it is `Sendable`.
private final class StateCell<Value: Sendable>: Sendable {
	private let storage: Mutex<Value>

	init(_ value: Value) {
		self.storage = Mutex(value)
	}

	var value: Value {
		get { storage.withLock { $0 } }
		set { storage.withLock { $0 = newValue } }
	}
}
