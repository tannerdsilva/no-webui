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

// MARK: - Control sub-part classes

/// one sub-part class the sheet declares for a control, for the classes
/// ``ControlClass`` does not name.
///
/// `ControlClass` is the *role* vocabulary — button, toggle, checkbox, select —
/// and a control's sub-parts (the track under a switch's knob, the box a drawn
/// checkbox paints, the field wrapper around a picker) are not roles. the
/// generated `SheetClass` catalog names them, but it is emitted into
/// `WebUIDesignSystem`, which imports this target and so cannot be imported
/// back. declaring the tokens here is what keeps the call sites off string
/// literals: the spelling lives beside the control that renders it, and a
/// token the sheet does not declare is a compile error at the one place it is
/// used.
enum ControlPart: String, Sendable, Hashable, CSSClass {
	/// a text field's own box.
	case input
	/// the hidden checkbox inside a drawn checkbox.
	case checkboxInput = "checkbox__input"
	/// the drawn box a checked checkbox paints.
	case checkboxBox = "checkbox__box"
	/// the wrapper that stacks a label over its control.
	case field
	/// the label above a field's control.
	case fieldLabel = "field__label"
	/// a switch's caption.
	case toggleLabel = "toggle__label"
	/// a switch's track.
	case toggleTrack = "toggle__track"
	/// the knob that slides along a switch's track.
	case toggleThumb = "toggle__thumb"
	/// the hidden checkbox a switch is built on.
	case toggleInput = "toggle__input"
	/// a horizontal rule used as a separator.
	case divider
}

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
			.attributes([.class(ClassName(ControlPart.input))])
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
			.attributes([.class(ClassName(ControlPart.input))])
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
///
/// two shapes ride this one type: the sheet's drawn checkbox (`.checkbox`) and
/// the sliding switch (`.toggle`). `.toggleStyle(_:)` selects the shape
/// structurally — a class token alone could not turn a checkbox's box into a
/// switch's track — and the headless initializer carries every slot the
/// switch shape's caller names, so `Switch` forwards here with its own bytes.
public struct Toggle: ArenaBackedView {
	public let title: String
	public let isOn: Binding<Bool>

	/// every slot the switch shape carries. the checkbox door leaves it nil.
	struct Headless {
		let id: ElementAttribute?
		let componentID: ComponentID?
		let isOn: Bool
		let value: String?
		let ariaLabel: String?
		let disabled: Bool
		let labelClass: ClassName?
		let trackClass: ClassName?
		let knobClass: ClassName?
		let inputClass: ClassName?
		let noRestore: Bool
		let caption: ViewNode
		let captionLeading: Bool
		let control: ControlBinding?
		let onChange: (@Sendable (Bool) async throws -> Void)?
	}

	/// which of the two shapes the control renders.
	public enum Shape: Sendable {
		case checkbox
		case switchShape
	}

	private let headless: Headless?
	/// the shape `.toggleStyle(_:)` selected; `.checkbox` is the default.
	public var shape: Shape

	public init(_ title: String, isOn: Binding<Bool>) {
		self.title = title
		self.isOn = isOn
		self.headless = nil
		self.shape = .checkbox
	}

	/// the headless switch door: every slot a styled switch names, including
	/// the routing pair a caller that already holds one passes as `control`.
	public init(
		id: String? = nil,
		isOn: Bool,
		value: String? = nil,
		ariaLabel: String? = nil,
		disabled: Bool = false,
		labelClass: ClassName? = nil,
		trackClass: ClassName? = nil,
		knobClass: ClassName? = nil,
		inputClass: ClassName? = nil,
		noRestore: Bool = true,
		caption: ViewNode = .empty,
		captionLeading: Bool = false,
		control: ControlBinding? = nil,
		onChange: (@Sendable (Bool) async throws -> Void)? = nil
	) {
		self.init(
			id: id.map { ElementAttribute.id($0) },
			componentID: id.map { ComponentID($0) },
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	/// the typed door: one dom target names the input, and the change binding
	/// routes under the same symbol.
	public init(
		id: some DOMTarget,
		isOn: Bool,
		value: String? = nil,
		ariaLabel: String? = nil,
		disabled: Bool = false,
		labelClass: ClassName? = nil,
		trackClass: ClassName? = nil,
		knobClass: ClassName? = nil,
		inputClass: ClassName? = nil,
		noRestore: Bool = true,
		caption: ViewNode = .empty,
		captionLeading: Bool = false,
		control: ControlBinding? = nil,
		onChange: (@Sendable (Bool) async throws -> Void)? = nil
	) {
		self.init(
			id: ElementAttribute.id(id),
			componentID: ComponentID(id),
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	/// the typed door for an input named by a declaration site: the id folds
	/// into the render scope, and the binding keeps the declaration the router
	/// registered.
	public init(
		id: ElementID,
		isOn: Bool,
		value: String? = nil,
		ariaLabel: String? = nil,
		disabled: Bool = false,
		labelClass: ClassName? = nil,
		trackClass: ClassName? = nil,
		knobClass: ClassName? = nil,
		inputClass: ClassName? = nil,
		noRestore: Bool = true,
		caption: ViewNode = .empty,
		captionLeading: Bool = false,
		control: ControlBinding? = nil,
		onChange: (@Sendable (Bool) async throws -> Void)? = nil
	) {
		self.init(
			id: ElementAttribute.id(id),
			componentID: ComponentID(id.token),
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	/// the one funnel every headless door settles on.
	private init(
		id: ElementAttribute?,
		componentID: ComponentID?,
		isOn: Bool,
		value: String?,
		ariaLabel: String?,
		disabled: Bool,
		labelClass: ClassName?,
		trackClass: ClassName?,
		knobClass: ClassName?,
		inputClass: ClassName?,
		noRestore: Bool,
		caption: ViewNode,
		captionLeading: Bool,
		control: ControlBinding?,
		onChange: (@Sendable (Bool) async throws -> Void)?
	) {
		self.title = ""
		self.isOn = .constant(isOn)
		self.headless = Headless(
			id: id,
			componentID: componentID,
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
		self.shape = .switchShape
	}

	/// select the sliding-switch shape.
	public func toggleStyle(_ style: SwitchToggleStyle) -> Toggle {
		var copy = self
		copy.shape = .switchShape
		return copy
	}

	/// select the drawn-checkbox shape.
	public func toggleStyle(_ style: CheckboxToggleStyle) -> Toggle {
		var copy = self
		copy.shape = .checkbox
		return copy
	}

	/// the headless slots for a `.switch` over the checkbox door: the sheet's
	/// toggle classes, the caption from the title, and a change binding that
	/// writes `isOn`.
	private var effectiveHeadless: Headless {
		if let headless { return headless }
		let binding = ControlBinding(event: .change, outcome: { event in
			isOn.wrappedValue = (event.checked ?? false)
			return .refresh
		})
		let caption: ViewNode = title.isEmpty
			? .empty
			: Element(.span, [.class(ClassName(ControlPart.toggleLabel))]) { Text(title) }.viewNode
		return Headless(
			id: nil,
			componentID: nil,
			isOn: isOn.wrappedValue,
			value: nil,
			ariaLabel: nil,
			disabled: false,
			labelClass: ClassName(ControlClass.toggle.cssClass),
			trackClass: ClassName(ControlPart.toggleTrack),
			knobClass: ClassName(ControlPart.toggleThumb),
			inputClass: ClassName(ControlPart.toggleInput),
			noRestore: false,
			caption: caption,
			captionLeading: false,
			control: binding,
			onChange: nil
		)
	}

	public var viewNode: ViewNode {
		switch shape {
			case .checkbox: return checkboxNode
			case .switchShape: return switchNode
		}
	}

	private var checkboxNode: ViewNode {
		// the sheet's checkbox is a drawn box: the real input is visually
		// hidden beside it, and `:checked ~ .checkbox__box` is what paints it,
		// so the box must follow the input in document order.
		let box = Input(type: .checkbox, checked: isOn.wrappedValue)
			.attributes([.class(ClassName(ControlPart.checkboxInput))])
			.onChange { next in
				isOn.wrappedValue = (next == "true" || next == "on" || next == "1")
			}
		return Element(.label, [.class(ClassName(ControlClass.checkbox.cssClass))]) {
			Group {
				box
				Element(.span, [.class(ClassName(ControlPart.checkboxBox))]) {}
				Element(.span) { Text(title) }
			}
		}.viewNode
	}

	private var switchNode: ViewNode {
		let slots = effectiveHeadless
		var input: [ElementAttribute] = [.type("checkbox")]
		// the input's own class slot sits right after `type`: a class-based
		// switch pins `type`, `class`, `id`, then the state flags.
		if let inputClass = slots.inputClass { input.append(.class(inputClass)) }
		if let id = slots.id { input.append(id) }
		if slots.isOn { input.append(.flag(.checked)) }
		if slots.disabled { input.append(.flag(.disabled)) }
		if let value = slots.value { input.append(.value(value)) }
		if let ariaLabel = slots.ariaLabel { input.append(.aria([.label(ariaLabel)])) }
		if slots.noRestore { input.append(.behavior(NoRestore())) }

		var label: [ElementAttribute] = []
		if let labelClass = slots.labelClass { label.append(.class(labelClass)) }
		var track: [ElementAttribute] = []
		if let trackClass = slots.trackClass { track.append(.class(trackClass)) }
		var knob: [ElementAttribute] = []
		if let knobClass = slots.knobClass { knob.append(.class(knobClass)) }

		// an explicit `control` wins: it is the door for a caller that already
		// holds the routing pair (a styled switch whose input id is derived,
		// and whose handler reads the whole event).
		let changeBinding: ControlBinding?
		if let control = slots.control {
			changeBinding = control
		} else if let action = slots.onChange {
			changeBinding = ControlBinding(id: slots.componentID, event: .change, outcome: { event in
				try await action(event.checked ?? false)
				return .refresh
			})
		} else {
			changeBinding = nil
		}

		return Element(.label, label) {
			if slots.captionLeading { slots.caption }
			VoidElement(.input, input, control: changeBinding)
			Element(.span, track) {
				Element(.span, knob) {}
			}
			if !slots.captionLeading { slots.caption }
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
			class: ClassName(ControlClass.select.cssClass),
			onChange: { next in
				guard let parsed = Selection(rawValue: next) else { return }
				selection.wrappedValue = parsed
			}
		)
		return Element(.label, [.class(ClassName(ControlPart.field))]) {
			Group {
				Element(.span, [.class(ClassName(ControlPart.fieldLabel))]) { Text(title) }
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
		VoidElement(.hr, [.class(ClassName(ControlPart.divider)), .role(.separator)]).viewNode
	}
}
