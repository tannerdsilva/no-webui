// the headless menu root.
//
// `Menu` is the container a menu's items live in: the `menu` role, the engine's
// dismiss contract, and — by default — the roving tab stop that keeps a
// forty-item list from becoming forty tab stops. zero css opinion: the caller
// renders its own trigger outside the root, names a class (or none), and puts
// the items inside.
//
// `openSerial` follows `Popover`: `nil` is closed and ships no `data-open` at
// all, a serial is open, and a changed serial re-fires the engine's open pass.
//
// `roving: false` drops the marker for a menu the caller drives itself.
//
// the root is also the `.onAction` container: items rendered inside it carry
// `data-action` and register nothing, so one handler on the menu serves every
// item it holds.
//
// the emit order is fixed because a class-based menu reads it: `class`, `id`,
// `data-open`, the routing pair (when the root carries a control), the role,
// `data-roving`, then the dismiss marker — which only an OPEN layer carries, for
// the same reason `Popover` conditions it: a closed root is not a dismiss surface.
//
// the typed doors take the root's identity as a `DOMTarget` or a
// declaration-site `ElementID`. the routing pair is the same identity: a control
// that arrived without an id is retargeted here to the root's token, so the
// `id=` the root renders and the `data-component-id=` its events report are one
// declaration. a control that already carries an id keeps it — that is the door
// for a caller routing somewhere other than the root.

/// the headless menu root: the `menu` role, the dismiss contract, and by default the roving tab stop that keeps items from becoming tab stops.
public struct Menu: ArenaBackedView {
	private let id: ElementAttribute?
	private let `class`: ClassName?
	private let openSerial: Int?
	private let roving: Bool
	private let control: ControlBinding?
	private let content: ViewNode

	public init(
		id: String? = nil,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		roving: Bool = true,
		control: ControlBinding? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id.map { ElementAttribute.id($0) }
		self.class = `class`
		self.openSerial = openSerial
		self.roving = roving
		self.control = control
		self.content = content()
	}

	/// the typed door: a dom target names the root, and an id-less control routes
	/// under the same symbol.
	public init(
		root: some DOMTarget,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		roving: Bool = true,
		control: ControlBinding? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			class: `class`,
			openSerial: openSerial,
			roving: roving,
			control: Self.retarget(control, to: ComponentID(root)),
			content: content()
		)
	}

	/// the typed door for a root named by a declaration site.
	public init(
		root: ElementID,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		roving: Bool = true,
		control: ControlBinding? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			class: `class`,
			openSerial: openSerial,
			roving: roving,
			control: Self.retarget(control, to: ComponentID(root.token)),
			content: content()
		)
	}

	private init(
		id: ElementAttribute?,
		class: ClassName?,
		openSerial: Int?,
		roving: Bool,
		control: ControlBinding?,
		content: ViewNode
	) {
		self.id = id
		self.class = `class`
		self.openSerial = openSerial
		self.roving = roving
		self.control = control
		self.content = content
	}

	/// the control, aimed at `component` when it arrived without an id.
	private static func retarget(_ control: ControlBinding?, to component: ComponentID) -> ControlBinding? {
		guard let control, control.id == nil else { return control }
		return ControlBinding(id: component, event: control.event, outcome: control.handler)
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(id) }
		if let openSerial { attributes.append(.data(name: "open", value: String(openSerial))) }
		// the menu root is the `.onAction` container, and its routing pair sits
		// before the role: a class-based menu pins `class`, `id`, the pair, then
		// `role`. resolved here (not handed to the element as a control) because
		// the arena appends control pairs after the whole bag.
		if let control { attributes.append(contentsOf: wireControls([control], on: "div")) }
		attributes.append(.role(.menu))
		if roving { attributes.append(.behavior(Roving())) }
		// only an open layer is dismissible — see the emit-order note above.
		if openSerial != nil { attributes.append(.behavior(DismissStack())) }

		return .element(tag: .div, attributes: attributes, children: content)
	}
}
