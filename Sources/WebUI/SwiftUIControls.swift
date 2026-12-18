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

// MARK: - Stateless field slots

/// the slots a stateless text field names: its identity, the SSR value, the
/// input type, the disabled flag, the field's own class and the routing pair.
///
/// one struct serves both ``TextField`` and ``SecureField``, because the two
/// doors differ only in the type they default to.
private struct StatelessField {
	let id: ElementAttribute?
	let value: String
	let type: InputType
	let disabled: Bool
	let className: ClassName?
	let control: ControlBinding?
}

/// the node both stateless field doors render: the field's class, its identity,
/// the type, the placeholder, the value and the disabled flag, with the
/// caller's routing pair settled on the same element.
///
/// an empty placeholder or value contributes no attribute — ``Input`` omits
/// both the same way, so a field with no value renders the bytes a plain
/// `<input>` does.
private func statelessFieldNode(prompt: String, slots: StatelessField) -> ViewNode {
	var attributes: [ElementAttribute] = [
		.class(slots.className ?? ClassName(ControlPart.input)),
	]
	if let id = slots.id { attributes.append(id) }
	attributes.append(.type(slots.type.rawValue))
	if !prompt.isEmpty { attributes.append(.placeholder(prompt)) }
	if !slots.value.isEmpty { attributes.append(.value(slots.value)) }
	if slots.disabled { attributes.append(.flag(.disabled)) }
	return VoidElement(.input, attributes, control: slots.control).viewNode
}

// MARK: - TextField

/// a single-line text field bound two ways: the SSR value comes from `text`,
/// and an input event writes it back.
///
/// the stateless doors carry the form case: a value the page rendered from, an
/// optional routing pair, and no binding to write back to. the identity is a
/// string, a `DOMTarget` or a declaration-site `ElementID`, and `control` is
/// the handler door — a field's event is the caller's to route.
public struct TextField: ArenaBackedView {
	public let prompt: String
	public let text: Binding<String>

	/// every slot a stateless field names. the binding door leaves it nil.
	private let headless: StatelessField?
	/// the field's rendered `id`, when the binding door names one.
	private let fieldID: String?
	/// the field's posted `name`, when the binding door names one.
	private let fieldName: String?
	/// the event the binding door routes.
	private let fieldEvent: HTMLEvent

	/// the binding door: `id` and `name` render on the field and `event`
	/// names what the client dispatches back to `text`.
	public init(
		_ prompt: String,
		text: Binding<String>,
		id: String? = nil,
		name: String? = nil,
		event: HTMLEvent = .input
	) {
		self.prompt = prompt
		self.text = text
		self.headless = nil
		self.fieldID = id
		self.fieldName = name
		self.fieldEvent = event
	}

	/// the stateless string door.
	///
	/// `class` replaces the field's own `input` class, so a caller holding a
	/// validation state composes the whole list it wants
	/// (`ClassName(SheetClass.input.css + " " + state)`).
	public init(
		_ prompt: String,
		value: String = "",
		id: String? = nil,
		type: InputType = .text,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: id.map { ElementAttribute.id($0) },
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the stateless target door: the field's id is the target's rendered
	/// token, so a patch, a label and the element cannot name different nodes.
	public init(
		_ prompt: String,
		value: String = "",
		id: some DOMTarget,
		type: InputType = .text,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: ElementAttribute.id(id),
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the stateless declaration-site door: the id folds into the render scope
	/// instead of being minted once.
	public init(
		_ prompt: String,
		value: String = "",
		id: ElementID,
		type: InputType = .text,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: ElementAttribute.id(id),
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the one funnel every stateless door settles on.
	private init(_ prompt: String, headless: StatelessField) {
		self.prompt = prompt
		self.text = .constant(headless.value)
		self.headless = headless
		self.fieldID = nil
		self.fieldName = nil
		self.fieldEvent = .input
	}

	public var viewNode: ViewNode {
		if let headless { return statelessFieldNode(prompt: prompt, slots: headless) }
		return Input(placeholder: prompt, value: text.wrappedValue)
			.attributes(
				[.class(ClassName(ControlPart.input))]
					+ (fieldID.map { [.id($0)] } ?? [])
					+ (fieldName.map { [.name($0)] } ?? [])
			)
			.on(fieldEvent, outcome: { event in
				text.wrappedValue = event.value ?? ""
				return .refresh
			})
	}
}

// MARK: - SecureField

/// ``TextField`` with `type="password"`: the same wiring, the characters hidden.
///
/// the stateless doors default to `.password`, because a secure field that
/// defaulted to `.text` would ship the characters it exists to hide.
public struct SecureField: ArenaBackedView {
	public let prompt: String
	public let text: Binding<String>

	/// every slot a stateless field names. the binding door leaves it nil.
	private let headless: StatelessField?

	public init(_ prompt: String, text: Binding<String>) {
		self.prompt = prompt
		self.text = text
		self.headless = nil
	}

	/// the stateless string door.
	public init(
		_ prompt: String,
		value: String = "",
		id: String? = nil,
		type: InputType = .password,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: id.map { ElementAttribute.id($0) },
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the stateless target door.
	public init(
		_ prompt: String,
		value: String = "",
		id: some DOMTarget,
		type: InputType = .password,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: ElementAttribute.id(id),
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the stateless declaration-site door.
	public init(
		_ prompt: String,
		value: String = "",
		id: ElementID,
		type: InputType = .password,
		disabled: Bool = false,
		class className: ClassName? = nil,
		control: ControlBinding? = nil
	) {
		self.init(prompt, headless: StatelessField(
			id: ElementAttribute.id(id),
			value: value,
			type: type,
			disabled: disabled,
			className: className,
			control: control
		))
	}

	/// the one funnel every stateless door settles on.
	private init(_ prompt: String, headless: StatelessField) {
		self.prompt = prompt
		self.text = .constant(headless.value)
		self.headless = headless
	}

	public var viewNode: ViewNode {
		if let headless { return statelessFieldNode(prompt: prompt, slots: headless) }
		return Input(placeholder: prompt, type: .password, value: text.wrappedValue)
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
/// switch shape's caller names.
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

	/// which of the shapes the control renders.
	public enum Shape: Sendable {
		case checkbox
		case switchShape
		/// the pressed-button chip a ``ButtonToggleStyle`` draws.
		case buttonShape
	}

	/// the pressed-button shape a toggle takes: one chip in a group row,
	/// carrying `aria-pressed` while it is on.
	///
	/// the classes are the caller's, not this module's. `WebUI` sits below
	/// `WebUIDesignSystem`, so the sheet's chip vocabulary (`chip`,
	/// `chip--filter`, `chip--filter-active`) is unreachable from here; a style
	/// names whatever `ClassName`s its own vocabulary declares, and `nil` omits
	/// the attribute rather than guessing a word. the design system's
	/// ``Toggle/ButtonToggleStyle/button`` is the sheet's own spelling.
	///
	/// nested rather than top level because `WebUIWire` already declares a
	/// `ButtonToggleStyle` — the `ToggleStyle` marker `.toggleStyle(.button)`
	/// has always taken — and `WebUI` re-exports that module: a second top-level
	/// type of the same name would be unreachable by name from a consumer and
	/// would silently resolve to the marker instead.
	public struct ButtonToggleStyle: Sendable {
		/// the row's own class, when the vocabulary declares one.
		public let group: ClassName?
		/// the chip's resting class.
		public let chip: ClassName?
		/// the class the chip carries while the toggle is on.
		public let chipActive: ClassName?

		public init(group: ClassName? = nil, chip: ClassName? = nil, chipActive: ClassName? = nil) {
			self.group = group
			self.chip = chip
			self.chipActive = chipActive
		}
	}

	private let headless: Headless?
	/// the shape `.toggleStyle(_:)` selected; `.checkbox` is the default.
	public var shape: Shape
	/// the chip vocabulary a `.buttonShape` render draws from: nil on the other
	/// two shapes, and on a button toggle no style was applied to.
	public var buttonStyle: ButtonToggleStyle?

	public init(_ title: String, isOn: Binding<Bool>) {
		self.title = title
		self.isOn = isOn
		self.headless = nil
		self.shape = .checkbox
		self.buttonStyle = nil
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
			componentID: id.map { ComponentID(seed: $0) },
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
		self.buttonStyle = nil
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

	/// select the pressed-button shape: one chip in a group row, carrying the
	/// style's own classes and `aria-pressed` while it is on.
	public func toggleStyle(_ style: ButtonToggleStyle) -> Toggle {
		var copy = self
		copy.shape = .buttonShape
		copy.buttonStyle = style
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
			case .buttonShape: return buttonNode
		}
	}

	private var checkboxNode: ViewNode {
		// the sheet's checkbox is a drawn box: the real input is visually
		// hidden beside it, and `:checked ~ .checkbox__box` is what paints it,
		// so the box must follow the input in document order.
		var bag: [ElementAttribute] = [.type("checkbox")]
		if isOn.wrappedValue { bag.append(.flag(.checked)) }
		bag.append(.class(ClassName(ControlPart.checkboxInput)))
		let box = VoidElement(.input, bag, control: ControlBinding(event: .change, outcome: { event in
			if let checked = event.checked { isOn.wrappedValue = checked }
			return .refresh
		}))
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

	/// the pressed-button renderer: a group row holding one chip button.
	///
	/// the row's layout is the inline style `WebUIToggleGroup` ships
	/// (`display: flex; flex-wrap: wrap; gap: var(--space-2)`), spelled through
	/// the typed `.style` door so no raw style attribute is hand-written here.
	/// the sheet's own chip classes arrive through the style; a `nil` slot omits
	/// the attribute instead of shipping a class the sheet never declares.
	private var buttonNode: ViewNode {
		let slots = effectiveHeadless
		let style = buttonStyle ?? ButtonToggleStyle()
		let on = slots.isOn

		var group: [ElementAttribute] = []
		if let groupClass = style.group { group.append(.class(groupClass)) }
		group.append(.style(.display, "flex"))
		group.append(.style(.custom("flex-wrap"), "wrap"))
		group.append(.style(.gap, "var(--space-2)"))
		group.append(.role(.group))

		var chip: [ElementAttribute] = [.type("button")]
		let classes = ClassName(style.chip, on ? style.chipActive : nil)
		if !classes.value.isEmpty { chip.append(.class(classes)) }
		if let id = slots.id { chip.append(id) }
		if on { chip.append(.aria([.pressed(.yes)])) }
		if slots.disabled { chip.append(.flag(.disabled)) }

		// an explicit routing pair wins; a headless toggle's own action receives
		// the state the click would settle on; the binding door writes its
		// binding, which is the whole of what the checkbox shape does there too.
		let click: ControlBinding?
		if let control = slots.control {
			click = control
		} else if let action = slots.onChange {
			let next = !on
			click = ControlBinding(id: slots.componentID, event: .click, outcome: { _ in
				try await action(next)
				return .refresh
			})
		} else if headless == nil {
			click = ControlBinding(event: .click, outcome: { _ in
				isOn.wrappedValue.toggle()
				return .refresh
			})
		} else {
			click = nil
		}

		return Element(.div, group) {
			Element(.button, chip, control: click) { Text(title) }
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
///
/// the stateless doors carry the form case: the value the page rendered from,
/// an optional identity and the caller's own handler. that handler reads the
/// whole event — a browser posts the range's `value` as a string, so a caller
/// that needs the number parses it where its own state lives, and the clamp
/// stays the binding door's job.
public struct Slider: ArenaBackedView {
	public let value: Binding<Double>
	public let bounds: ClosedRange<Double>
	public let step: Double

	/// the binding door's rendered `id`, when it names one.
	private let bindingID: String?
	/// the binding door's posted `name`, when it names one.
	private let bindingName: String?
	/// the event the binding door routes.
	private let bindingEvent: HTMLEvent

	/// every slot a stateless slider names. the binding door leaves it nil.
	private struct Headless {
		let value: Double
		let id: ElementAttribute?
		let name: String?
		let componentID: ComponentID?
		let disabled: Bool
		let event: HTMLEvent
		let onChange: OutcomeHandler?
	}

	private let headless: Headless?

	/// the binding door: `id` and `name` render on the range and `event`
	/// names what the client dispatches back to `value`.
	public init(
		value: Binding<Double>,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: String? = nil,
		name: String? = nil,
		event: HTMLEvent = .input
	) {
		self.value = value
		self.bounds = bounds
		self.step = step
		self.bindingID = id
		self.bindingName = name
		self.bindingEvent = event
		self.headless = nil
	}

	/// the stateless string door.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: String? = nil,
		name: String? = nil,
		disabled: Bool = false,
		event: HTMLEvent = .input,
		onChange: OutcomeHandler? = nil
	) {
		self.init(value: value, in: bounds, step: step, headless: Headless(
			value: value,
			id: id.map { ElementAttribute.id($0) },
			name: name,
			componentID: id.map { ComponentID(seed: $0) },
			disabled: disabled,
			event: event,
			onChange: onChange
		))
	}

	/// the wave-2 shim for the string door's old `EventHandler` handler; it
	/// forwards to the outcome door and is deleted in W3-M06.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: String? = nil,
		disabled: Bool = false,
		onChange: EventHandler? = nil
	) {
		self.init(
			value: value,
			in: bounds,
			step: step,
			id: id,
			disabled: disabled,
			event: .input,
			onChange: onChange.map { handler in
				{ @Sendable (event: EventData) async -> HandlerOutcome in .fragments(await handler(event)) }
			}
		)
	}

	/// the stateless target door: the range's id is the target's rendered
	/// token, and the handler routes under the same symbol.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: some DOMTarget,
		name: String? = nil,
		disabled: Bool = false,
		event: HTMLEvent = .input,
		onChange: OutcomeHandler? = nil
	) {
		self.init(value: value, in: bounds, step: step, headless: Headless(
			value: value,
			id: ElementAttribute.id(id),
			name: name,
			componentID: ComponentID(id),
			disabled: disabled,
			event: event,
			onChange: onChange
		))
	}

	/// the wave-2 shim for the target door's old `EventHandler` handler.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: some DOMTarget,
		disabled: Bool = false,
		onChange: EventHandler? = nil
	) {
		self.init(
			value: value,
			in: bounds,
			step: step,
			id: id,
			disabled: disabled,
			event: .input,
			onChange: onChange.map { handler in
				{ @Sendable (event: EventData) async -> HandlerOutcome in .fragments(await handler(event)) }
			}
		)
	}

	/// the stateless declaration-site door.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: ElementID,
		name: String? = nil,
		disabled: Bool = false,
		event: HTMLEvent = .input,
		onChange: OutcomeHandler? = nil
	) {
		self.init(value: value, in: bounds, step: step, headless: Headless(
			value: value,
			id: ElementAttribute.id(id),
			name: name,
			componentID: ComponentID(id.token),
			disabled: disabled,
			event: event,
			onChange: onChange
		))
	}

	/// the wave-2 shim for the declaration-site door's old `EventHandler`
	/// handler.
	public init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double = 1,
		id: ElementID,
		disabled: Bool = false,
		onChange: EventHandler? = nil
	) {
		self.init(
			value: value,
			in: bounds,
			step: step,
			id: id,
			disabled: disabled,
			event: .input,
			onChange: onChange.map { handler in
				{ @Sendable (event: EventData) async -> HandlerOutcome in .fragments(await handler(event)) }
			}
		)
	}

	/// the one funnel every stateless door settles on: the value a caller
	/// rendered is a constant, because a stateless slider writes nothing back.
	private init(
		value: Double,
		in bounds: ClosedRange<Double>,
		step: Double,
		headless: Headless
	) {
		self.value = .constant(headless.value)
		self.bounds = bounds
		self.step = step
		self.bindingID = nil
		self.bindingName = nil
		self.bindingEvent = .input
		self.headless = headless
	}

	public var viewNode: ViewNode {
		if let headless { return statelessNode(headless) }
		let bag: [ElementAttribute] = [
			.type("range"),
			.min(Self.number(bounds.lowerBound)),
			.max(Self.number(bounds.upperBound)),
			.step(Self.number(step)),
			.value(Self.number(value.wrappedValue)),
		]
			+ (bindingID.map { [.id($0)] } ?? [])
			+ (bindingName.map { [.name($0)] } ?? [])
		let control = ControlBinding(
			id: bindingID.map { ComponentID(seed: $0) },
			event: bindingEvent,
			outcome: { event in
				if let parsed = Double(event.value ?? "") {
					value.wrappedValue = Swift.min(Swift.max(parsed, bounds.lowerBound), bounds.upperBound)
				}
				return .refresh
			}
		)
		return VoidElement(.input, bag, control: control).viewNode
	}

	/// the stateless node: the binding door's range bag plus the caller's
	/// identity, its disabled flag and its own handler.
	private func statelessNode(_ slots: Headless) -> ViewNode {
		var bag: [ElementAttribute] = [
			.type("range"),
			.min(Self.number(bounds.lowerBound)),
			.max(Self.number(bounds.upperBound)),
			.step(Self.number(step)),
			.value(Self.number(slots.value)),
		]
		if let id = slots.id { bag.append(id) }
		if let name = slots.name { bag.append(.name(name)) }
		if slots.disabled { bag.append(.flag(.disabled)) }
		let control = slots.onChange.map { handler in
			ControlBinding(id: slots.componentID, event: slots.event, outcome: handler)
		}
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
