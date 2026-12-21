// MARK: - Binding
//
// swiftui's two-way door, without a macro and without foundation: a `Binding`
// is a getter and a setter, both `@Sendable`, and `$state.field` is the
// key-path projection of those two closures.
//
// the projection is derived, never stored: a projected binding reads through
// the parent's getter (`get()[keyPath:]`) and writes a copy of the parent's
// current value with one field replaced. that is the same "copy, set, commit"
// shape a value-typed store needs, and it is why a projected write cannot
// invent a second source of truth.
//
// `nonmutating set` is what lets a `let` binding — a view's stored property, a
// captured parameter — be written: the write goes through the setter closure,
// not through the binding's own storage, so a `Binding` needs no mutation
// authority over itself to mutate the state it points at.
//
// `@dynamicMemberLookup` is host-only: embedded swift has no dynamic member
// lookup, so `$state.field` does not exist in an island build. the plain
// `wrappedValue` door does, which is the one an island body uses.

/// a two-way reference to a value: read through `wrappedValue`, write through
/// `wrappedValue` or a projected `$binding.field`.
@propertyWrapper
#if !hasFeature(Embedded)
@dynamicMemberLookup
#endif
public struct Binding<Value: Sendable>: Sendable {
	private let getValue: @Sendable () -> Value
	private let setValue: @Sendable (Value) -> Void

	/// the two closures a binding is: how to read the value, how to write it.
	public init(get: @escaping @Sendable () -> Value, set: @escaping @Sendable (Value) -> Void) {
		self.getValue = get
		self.setValue = set
	}

	/// a binding that always reads `value` and ignores writes — the constant
	/// form a preview or a read-only render uses.
	public static func constant(_ value: Value) -> Binding<Value> {
		Binding(get: { value }, set: { _ in })
	}

	public var wrappedValue: Value {
		get { getValue() }
		nonmutating set { setValue(newValue) }
	}

	/// `$binding` is the binding itself: the projection a view hands a control.
	public var projectedValue: Binding<Value> { self }

	/// read, mutate in place, write back — one commit per call.
	///
	/// the `var next = state.wrappedValue; …; state.wrappedValue = next` pair a
	/// handler spells by hand becomes one call, and the write goes through the
	/// same setter a direct `wrappedValue` assignment uses, so a projected
	/// binding's read-modify-write still commits once.
	public func mutate(_ body: (inout Value) -> Void) {
		var copy = getValue()
		body(&copy)
		setValue(copy)
	}

	#if !hasFeature(Embedded)
	/// `$state.field` — the same two closures, narrowed to one key path.
	///
	/// the write is read-modify-write on the parent's current value, so a
	/// projection never writes a stale copy of the fields it does not name.
	public subscript<Subject: Sendable>(
		dynamicMember keyPath: WritableKeyPath<Value, Subject> & Sendable
	) -> Binding<Subject> {
		Binding<Subject>(
			get: { getValue()[keyPath: keyPath] },
			set: { next in
				var copy = getValue()
				copy[keyPath: keyPath] = next
				setValue(copy)
			}
		)
	}
	#endif
}
