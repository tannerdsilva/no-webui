// MARK: - Input Type
/// the `type` of an input control, as the closed set of values the framework emits.
public enum InputType: String, Sendable {
	case button
	case checkbox
	case color
	case date
	case datetimeLocal = "datetime-local"
	case email
	case file
	case hidden
	case image
	case month
	case number
	case password
	case radio
	case range
	case reset
	case search
	case submit
	case tel
	case text
	case time
	case url
	case week
}

// MARK: - Input
/// a single-line form control: type, name, value, placeholder and the validation attributes.
public struct Input: ArenaBackedView {
	public let id: String?
	public let name: String?
	public let placeholder: String
	public let type: InputType?
	public let value: String
	/// whether a checkbox/radio renders checked — the SSR state a two-way
	/// binding's `Toggle` reads back from.
	public let checked: Bool
	public let disabled: Bool
	public let required: Bool
	public let accept: String
	public let multiple: Bool
	public let attributes: [(String, String)]
	/// the change handler, when the caller passed one.
	///
	/// one closure, deliberately: a tag carries one
	/// `data-component-id`/`data-event` pair, so two typed handlers on one
	/// element would register a binding nothing can route to.
	public let onChange: (@Sendable (String) -> Void)?
	public init(
		id: String? = nil,
		name: String? = nil,
		placeholder: String = "",
		type: InputType? = .text,
		value: String = "",
		checked: Bool = false,
		disabled: Bool = false,
		required: Bool = false,
		accept: String = "",
		multiple: Bool = false,
		attributes: [(String, String)] = [],
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.id = id
		self.name = name
		self.placeholder = placeholder
		self.type = type
		self.value = value
		self.checked = checked
		self.disabled = disabled
		self.required = required
		self.accept = accept
		self.multiple = multiple
		self.attributes = attributes
		self.onChange = onChange
	}

	/// an input named by a dom target — the id a patch replaces and an aria
	/// reference points at, beside the posted `name`.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		placeholder: String = "",
		type: InputType? = .text,
		value: String = "",
		checked: Bool = false,
		disabled: Bool = false,
		required: Bool = false,
		accept: String = "",
		multiple: Bool = false,
		attributes: [(String, String)] = [],
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			placeholder: placeholder,
			type: type,
			value: value,
			checked: checked,
			disabled: disabled,
			required: required,
			accept: accept,
			multiple: multiple,
			attributes: attributes,
			onChange: onChange
		)
	}

	/// an input named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		placeholder: String = "",
		type: InputType? = .text,
		value: String = "",
		checked: Bool = false,
		disabled: Bool = false,
		required: Bool = false,
		accept: String = "",
		multiple: Bool = false,
		attributes: [(String, String)] = [],
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			placeholder: placeholder,
			type: type,
			value: value,
			checked: checked,
			disabled: disabled,
			required: required,
			accept: accept,
			multiple: multiple,
			attributes: attributes,
			onChange: onChange
		)
	}

	/// a control for a typed form field.
	///
	/// the `id` is the field's minted `idToken` and the `name` is the field's own
	/// `wireName`, so a `Label(for: field)` and this control pair on the one
	/// identity the declaration minted while the browser still posts the readable
	/// name. the `type` is the kind its value type declares, so the control a page
	/// renders and the decode its handler reads name the same field. `accept` is
	/// the mime vocabulary a file field advertises, joined into the one `accept`
	/// attribute.
	///
	/// `type` overrides the kind the field declares — the element's own
	/// ``InputType`` (a superset of ``InputKind``: it can say `radio`, `range`,
	/// `submit`, which a value type cannot). `nil` is "derive from the field",
	/// so this door has no spelling for "emit no `type` attribute": a control
	/// with no type posts as text, and a typed field always knows its kind.
	///
	/// a `.textarea` kind is the one field kind with no `<input type>` spelling —
	/// it is an element, not an input — so a multi-line field renders here as its
	/// text entry and belongs to ``TextArea`` instead.
	public init<V: FormFieldValue>(
		_ field: FormField<V>,
		placeholder: String? = nil,
		value: String? = nil,
		required: Bool = false,
		accept: [MIMEType] = [],
		type: InputType? = nil
	) {
		self.init(
			id: field.idToken,
			name: field.wireName,
			placeholder: placeholder ?? "",
			type: type ?? Self.elementType(for: field.inputKind),
			value: value ?? "",
			required: required,
			accept: accept.map { $0.rawValue }.joined(separator: ",")
		)
	}

	/// the `<input type>` a form-field kind renders as.
	private static func elementType(for kind: InputKind) -> InputType {
		InputType(rawValue: kind.rawValue) ?? .text
	}

	/// the caller's closure as the one binding this element carries: it routes
	/// under the input's own `id` (the pass mints when there is none) and
	/// answers `.refresh`, so the page re-renders after the body ran.
	private var changeBinding: ControlBinding? {
		onChange.map { action in
			ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .change, outcome: { event in
				action(event.value ?? "")
				return .refresh
			})
		}
	}

	/// the emitted order is `id`, `name`, `type`, `placeholder`, `value`,
	/// `disabled`, `required`, `accept`, `multiple`, then the arbitrary pairs.
	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let name { bag.append(.name(name)) }
		if let type { bag.append(.type(type.rawValue)) }
		if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
		if !value.isEmpty { bag.append(.value(value)) }
		if checked { bag.append(.flag(.checked)) }
		if disabled { bag.append(.flag(.disabled)) }
		if required { bag.append(.flag(.required)) }
		// a file input's picker filters by `accept` and `multiple` lets the
		// browser send several files under one field.
		if !accept.isEmpty { bag.append(.accept(accept)) }
		if multiple { bag.append(.flag(.multiple)) }
		// the arbitrary pairs go through `.custom`, the audited door: a bad
		// key traps instead of shipping, and a duplicate folds first-wins.
		for (key, value) in attributes { bag.append(.custom(name: key, value: value)) }
		return VoidElement(.input, bag, control: changeBinding).viewNode
	}
}

// MARK: - Image
/// an `<img>` with its source, alt text and a loading and decoding strategy.
public struct Image: View {
	public let src: String
	public let alt: String
	public let `class`: ClassName?
	public let loading: ImageLoading?
	public let decoding: ImageDecoding?
	public enum ImageLoading: String, Sendable {
		case eager = "eager"
		case lazy = "lazy"
	}
	public enum ImageDecoding: String, Sendable {
		case sync = "sync"
		case async = "async"
		case auto = "auto"
	}
	public init(
		src: String,
		alt: String,
		class: ClassName? = nil,
		loading: ImageLoading? = nil,
		decoding: ImageDecoding? = nil
	) {
		self.src = src
		self.alt = alt
		self.class = `class`
		self.loading = loading
		self.decoding = decoding
	}

	public func render(into buffer: inout HTMLBuffer) {
		guard let safeSrc = sanitizeURL(src) else {
			buffer.voidElement("img", " alt=\"\(htmlEscape(alt))\"")
			return
		}
		var attributeText = " src=\"\(htmlEscape(safeSrc))\" alt=\"\(htmlEscape(alt))\""
		if let `class` { attributeText += " class=\"\(htmlEscape(`class`.value))\"" }
		if let loading { attributeText += " loading=\"\(loading.rawValue)\"" }
		if let decoding { attributeText += " decoding=\"\(decoding.rawValue)\"" }
		buffer.voidElement("img", attributeText)
	}
}

// MARK: - Select Option
/// one option of a `Select`: the value it posts and the label it shows.
public struct SelectOption: Sendable {
	public let value: String
	public let label: String
	public init(value: String, label: String) {
		self.value = value
		self.label = label
	}
}

// MARK: - LabeledField

/// a label and the control it names, minted as one pair.
///
/// the pair's point is that the caller spells no id: the label's `for=` and the
/// control's `id=` are the same value, and this type is the one place it is
/// decided. the `content` door hands the minted ``ElementID`` to the control the
/// caller writes; the field door pairs a typed field's own declaration-site
/// identity with the control that posts it.
///
/// by default the pair is wrapped in a `div class="field"` — the sheet's
/// stacked label-over-control column (`display: flex; flex-direction: column;
/// gap`) — so a labeled field lays out without the caller adding a wrapper.
/// `stacked: false` renders the flat shape the type shipped before the
/// wrapper: the label and the control as siblings, nothing between them.
///
/// `class:` names the wrapper's own class list, so a field that needs a layout
/// or state class takes it here instead of a manual `Div { LabeledField(…) }`
/// wrapper; it lands after the `.field` literal (`class="field row"`). a flat
/// pair has no `.field` wrapper, so a `class:` there wraps the siblings in a
/// bare `div` carrying only that class.
public struct LabeledField: ArenaBackedView {
	/// the visible label text.
	public let label: String
	/// the label's own class, when the caller set one.
	public let labelClass: ClassName?
	/// the wrapper's own class, when the caller set one.
	public let `class`: ClassName?
	/// the `for=` reference the label carries — the identity the pair shares.
	public let labelTarget: ElementAttribute
	/// the control the label names.
	public let content: ViewNode
	/// whether the label sits above the control inside the `.field` wrapper.
	public let stacked: Bool

	/// pair a label with a control, minting one element id for both halves.
	///
	/// `file`, `line` and `column` default to the caller's own position, so two
	/// declarations in one file mint two ids rather than sharing one.
	public init(
		_ label: String,
		labelClass: ClassName? = nil,
		class: ClassName? = nil,
		stacked: Bool = true,
		file: StaticString = #fileID,
		line: UInt = #line,
		column: UInt = #column,
		@ViewBuilder content: (ElementID) -> ViewNode
	) {
		let id = ElementID(file: file, line: line, column: column)
		self.label = label
		self.labelClass = labelClass
		self.class = `class`
		self.stacked = stacked
		self.labelTarget = .for(id)
		self.content = content(id)
	}

	/// pair a label with a typed form field's control.
	///
	/// the field already carries its declaration-site identity, so the label takes
	/// its `for=` from it and `content` writes the control that emits the same id.
	public init<V: FormFieldValue>(
		_ label: String,
		field: FormField<V>,
		labelClass: ClassName? = nil,
		class: ClassName? = nil,
		stacked: Bool = true,
		@ViewBuilder content: () -> ViewNode
	) {
		self.label = label
		self.labelClass = labelClass
		self.class = `class`
		self.stacked = stacked
		self.labelTarget = .for(field)
		self.content = content()
	}

	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = [labelTarget]
		if let labelClass { bag.append(.class(labelClass)) }
		let labelNode = ViewNode.element(tag: .label, attributes: bag, children: .text(label))
		let pair = ViewNode.group([labelNode, content])
		guard stacked else {
			// a flat pair has no `.field` wrapper to carry the class, so a
			// caller's class still gets an element to land on rather than
			// being dropped.
			guard let `class` else { return pair }
			return ViewNode.element(tag: .div, attributes: [.class(`class`)], children: pair)
		}
		var wrapper: [ElementAttribute] = [.staticClass("field")]
		if let `class` { wrapper.append(.class(`class`)) }
		return ViewNode.element(tag: .div, attributes: wrapper, children: pair)
	}
}

/// a multi-line text field with rows, a placeholder and an optional input handler.
public struct TextArea: ArenaBackedView {
	public let id: String?
	public let name: String?
	public let placeholder: String
	public let value: String
	public let rows: Int
	public let `class`: ClassName?
	/// the input handler, when the caller passed one. one closure, deliberately
	/// — a tag carries one `data-component-id`/`data-event` pair.
	public let onInput: (@Sendable (String) -> Void)?
	/// the client event the binding listens for; `.input` by default.
	public let event: HTMLEvent

	public init(
		id: String? = nil,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.id = id
		self.name = name
		self.placeholder = placeholder
		self.value = value
		self.rows = rows
		self.class = `class`
		self.event = event
		self.onInput = onInput
	}

	/// a textarea named by a dom target.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			placeholder: placeholder,
			value: value,
			rows: rows,
			class: `class`,
			event: event,
			onInput: onInput
		)
	}

	/// a textarea named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		placeholder: String = "",
		value: String = "",
		rows: Int = 3,
		class: ClassName? = nil,
		event: HTMLEvent = .input,
		onInput: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			placeholder: placeholder,
			value: value,
			rows: rows,
			class: `class`,
			event: event,
			onInput: onInput
		)
	}

	/// the caller's closure as the one binding this element carries.
	private var inputBinding: ControlBinding? {
		onInput.map { action in
			ControlBinding(id: id.map { ComponentID(seed: $0) }, event: event, outcome: { event in
				action(event.value ?? "")
				return .refresh
			})
		}
	}

	/// `id`, `name`, `rows`, `placeholder` (when non-empty), `class` — then the
	/// value as the element's text, never as a `.value` attribute.
	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let name { bag.append(.name(name)) }
		bag.append(.rows(rows))
		if !placeholder.isEmpty { bag.append(.placeholder(placeholder)) }
		if let `class` { bag.append(.class(`class`)) }
		return Element(.textarea, bag, control: inputBinding) { Text(value) }.viewNode
	}
}
/// a `<select>` over a fixed option list, with one selected value and an optional change handler.
public struct Select: ArenaBackedView {
	public let id: String?
	public let name: String?
	public let options: [SelectOption]
	public let selected: String?
	public let `class`: ClassName?
	/// the accessible name, when the caller passed one: `aria-label="…"`.
	public let ariaLabel: String?
	public let noRestore: Bool
	/// the change handler, when the caller passed one. one closure, deliberately
	/// — a tag carries one `data-component-id`/`data-event` pair.
	public let onChange: (@Sendable (String) -> Void)?

	public init(
		id: String? = nil,
		name: String? = nil,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.id = id
		self.name = name
		self.options = options
		self.selected = selected
		self.class = `class`
		self.ariaLabel = ariaLabel
		self.noRestore = noRestore
		self.onChange = onChange
	}

	/// a select for a typed form field.
	///
	/// the mirror of `Input(field:)`: the `id` is the field's minted `idToken`
	/// and the `name` is the field's own `wireName`, so a `LabeledField(_:field:)`
	/// or `Label(for: field)` and this control pair on the one identity the
	/// declaration minted while the browser still posts the readable name.
	public init<V: FormFieldValue>(
		field: FormField<V>,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: field.idToken,
			name: field.wireName,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// a select named by a dom target.
	public init(
		id: some DOMTarget,
		name: String? = nil,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.idToken,
			name: name,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// a select named by a declaration-site element id.
	public init(
		id: ElementID,
		name: String? = nil,
		options: [SelectOption],
		selected: String? = nil,
		class: ClassName? = nil,
		ariaLabel: String? = nil,
		noRestore: Bool = false,
		onChange: (@Sendable (String) -> Void)? = nil
	) {
		self.init(
			id: id.domID,
			name: name,
			options: options,
			selected: selected,
			class: `class`,
			ariaLabel: ariaLabel,
			noRestore: noRestore,
			onChange: onChange
		)
	}

	/// `data-no-restore`, the same behaviour `noRestore()` emits (BehaviorModifiers.swift:188-193).
	public consuming func noRestore(_ active: Bool = true) -> Select {
		let select = self
		_ = consume self
		guard active else { return select }
		return Select(
			id: select.id,
			name: select.name,
			options: select.options,
			selected: select.selected,
			class: select.class,
			ariaLabel: select.ariaLabel,
			noRestore: true,
			onChange: select.onChange
		)
	}

	/// the caller's closure as the one binding this element carries.
	private var changeBinding: ControlBinding? {
		onChange.map { action in
			ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .change, outcome: { event in
				action(event.value ?? "")
				return .refresh
			})
		}
	}

	public var viewNode: ViewNode {
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let name { bag.append(.name(name)) }
		if let ariaLabel { bag.append(.aria([.label(ariaLabel)])) }
		if noRestore { bag.append(.behavior(NoRestore())) }
		if let `class` { bag.append(.class(`class`)) }
		return Element(.select, bag, control: changeBinding) {
			for option in options {
				let optionBag: [ElementAttribute] = option.value == selected
					? [.value(option.value), .flag(.selected)]
					: [.value(option.value)]
				Element(.option, optionBag) { Text(option.label) }
			}
		}.viewNode
	}
}
