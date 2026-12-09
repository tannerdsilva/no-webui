// MARK: - SwiftUI controls
//
// the five two-way controls, spelled the way SwiftUI spells them: a `Binding`
// in, a control out, and the server-rendered state (`value`, `checked`,
// `selected`) read from the binding so a page's first paint already shows the
// state the page was rendered from.
//
// every control settles ONE `ControlBinding` on its own element (`data-event`
// plus a component id), so the client's event reaches exactly the closure the
// binding was built with — no manual `FragmentUpdate`, no html authored by a
// handler.
//
// the classes are the sheet's own (`input`, `select`, `checkbox`, `divider`);
// a control that names a class the sheet does not define would ship a hook
// nothing styles.

// MARK: - TextField

/// a single-line text field bound two ways: the SSR value comes from `text`,
/// and an input event writes it back.
public struct TextField: ArenaBackedView {
	public let prompt: String
	public let text: Binding<String>

	public init(_ prompt: String, text: Binding<String>) {
		self.prompt = prompt
		self.text = text
	}

	public var viewNode: ViewNode {
		Input(placeholder: prompt, value: text.wrappedValue)
			.class("input")
			.onInput { next in
				text.wrappedValue = next
			}
	}
}

// MARK: - SecureField

/// ``TextField`` with `type="password"`: the same wiring, the characters hidden.
public struct SecureField: ArenaBackedView {
	public let prompt: String
	public let text: Binding<String>

	public init(_ prompt: String, text: Binding<String>) {
		self.prompt = prompt
		self.text = text
	}

	public var viewNode: ViewNode {
		Input(placeholder: prompt, type: .password, value: text.wrappedValue)
			.class("input")
			.onInput { next in
				text.wrappedValue = next
			}
	}
}

// MARK: - Toggle

/// a checkbox with its label: `checked` renders the SSR state, and a change
/// event writes the browser's checkbox value back to `isOn`.
///
/// the value is parsed rather than trusted: a checkbox's `change` payload is
/// `"true"` in the engine's encoder, but a form-derived event may carry the
/// html `"on"` or a `"1"`, and all three mean checked. anything else is
/// unchecked, which is the browser's own reading of an absent flag.
public struct Toggle: ArenaBackedView {
	public let title: String
	public let isOn: Binding<Bool>

	public init(_ title: String, isOn: Binding<Bool>) {
		self.title = title
		self.isOn = isOn
	}

	public var viewNode: ViewNode {
		// the sheet's checkbox is a drawn box: the real input is visually
		// hidden beside it, and `:checked ~ .checkbox__box` is what paints it,
		// so the box must follow the input in document order.
		let box = Input(type: .checkbox, checked: isOn.wrappedValue)
			.class("checkbox__input")
			.onChange { next in
				isOn.wrappedValue = (next == "true" || next == "on" || next == "1")
			}
		return Element(.label, [.class(ClassName("checkbox"))]) {
			Group {
				box
				Element(.span, [.class(ClassName("checkbox__box"))]) {}
				Element(.span) { Text(title) }
			}
		}.viewNode
	}
}

// MARK: - Picker

/// one option of a ``Picker``: the label a reader sees and the string value the selection takes.
///
/// it renders nothing of its own — the pair rides a payload node to the
/// enclosing ``Picker``, which is the one element that can emit
/// `<option value=… selected>`.
public struct PickerOption: ArenaBackedView {
	public let label: String
	public let value: String

	public init(_ label: String, value: String) {
		self.label = label
		self.value = value
	}

	public var viewNode: ViewNode { .payload(self) }
}

/// a `<select>` over the ``PickerOption``s its block names, with the option
/// whose raw value matches `selection` rendered `selected`.
///
/// the block's product is data, not markup: `PickerOption` carries its pair to
/// this type through the arena's payload nodes, so the option elements are
/// built here — with `value`, and with `selected` on the one the binding
/// currently holds — instead of being assembled by hand at the call site.
///
/// `Selection` is the typed selection swiftui spells: an enum whose raw values
/// are the option values. the option's `value` is compared against
/// `selection.wrappedValue.rawValue`, and the change event is parsed back
/// through `Selection(rawValue:)` — a value the type does not decode (a
/// hand-written raw string in the options list) leaves the selection unchanged
/// instead of trapping, because the browser can post anything.
///
/// a caller holding a `Binding<String>` keeps the string door:
/// ``init(_:selection:content:)`` in `Selection == StringSelection` projects the
/// string onto ``StringSelection`` — `String` is not `RawRepresentable`, so the
/// generic parameter cannot be `String` itself.
public struct Picker<Selection: RawRepresentable & Hashable & Sendable>: ArenaBackedView
where Selection.RawValue == String {
	public let title: String
	public let selection: Binding<Selection>
	public let content: ViewNode

	public init(
		_ title: String,
		selection: Binding<Selection>,
		@ViewBuilder content: () -> ViewNode
	) {
		self.title = title
		self.selection = selection
		self.content = content()
	}

	public var viewNode: ViewNode {
		let options = content.payloads(PickerOption.self).map {
			SelectOption(value: $0.value, label: $0.label)
		}
		let select = Select(
			options: options,
			selected: selection.wrappedValue.rawValue,
			class: ClassName("select"),
			onChange: { next in
				guard let parsed = Selection(rawValue: next) else { return }
				selection.wrappedValue = parsed
			}
		)
		return Element(.label, [.class(ClassName("field"))]) {
			Group {
				Element(.span, [.class(ClassName("field__label"))]) { Text(title) }
				select
			}
		}.viewNode
	}
}

/// the selection a `Binding<String>` picker projects onto.
///
/// `String` is not `RawRepresentable`, so a picker over raw strings cannot be
/// `Picker<String>`; this one-case type is the projection the string
/// initializer builds, and `rawValue` is the string itself.
public struct StringSelection: RawRepresentable, Hashable, Sendable {
	public var rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// the non-failable spelling the projection uses — every string is a
	/// selection, so there is no `nil` to carry.
	public init(_ rawValue: String) {
		self.rawValue = rawValue
	}
}

extension Picker where Selection == StringSelection {
	/// the pre-generic door: a `Binding<String>` selection, unchanged for every
	/// caller written before the picker took a typed selection.
	public init(
		_ title: String,
		selection: Binding<String>,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			title,
			selection: Binding(
				get: { StringSelection(selection.wrappedValue) },
				set: { selection.wrappedValue = $0.rawValue }
			),
			content: content
		)
	}
}

// MARK: - Slider

/// a range input bound two ways: `min`/`max`/`step` from the bounds, the SSR
/// `value` from the binding, and an input event parses the string back to a
/// `Double` clamped to the bounds.
public struct Slider: ArenaBackedView {
	public let value: Binding<Double>
	public let bounds: ClosedRange<Double>
	public let step: Double

	public init(value: Binding<Double>, in bounds: ClosedRange<Double>, step: Double = 1) {
		self.value = value
		self.bounds = bounds
		self.step = step
	}

	public var viewNode: ViewNode {
		let bag: [ElementAttribute] = [
			.type("range"),
			.min(Self.number(bounds.lowerBound)),
			.max(Self.number(bounds.upperBound)),
			.step(Self.number(step)),
			.value(Self.number(value.wrappedValue)),
		]
		let control = ControlBinding(event: .input, outcome: { event in
			if let parsed = Double(event.value ?? "") {
				value.wrappedValue = Swift.min(Swift.max(parsed, bounds.lowerBound), bounds.upperBound)
			}
			return .refresh
		})
		return VoidElement(.input, bag, control: control).viewNode
	}

	/// a double without a trailing `.0`, the same spelling `CSSLength` uses:
	/// `min="0"`, not `min="0.0"`.
	private static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}
}

// MARK: - Divider

/// a horizontal rule as html's separator: `<hr class="divider" role="separator">`.
public struct Divider: ArenaBackedView {
	public init() {}

	public var viewNode: ViewNode {
		VoidElement(.hr, [.class(ClassName("divider")), .role(.separator)]).viewNode
	}
}
