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

// MARK: - the item door

// `Menu(items:target:onSelect:)` is the data-driven door: the caller declares
// rows and the action each one fires, and the handler receives that declaration
// rather than a rendered string.
//
// a non-generic `Menu` cannot store an `ActionID`, so the rows are built into
// the root's `ViewNode` before the initializer returns: one `button` with the
// `menuitem` role per item, the root's own role/dismiss/roving bytes unchanged,
// and one click handler that maps the clicked row back to its action. this door
// appends to the file and shares the private funnel; the three `Menu { ... }`
// initializers above are untouched.
//
// the rows ship no class vocabulary — core is structure and markers, so a sheet
// styles `[role="menuitem"]`, `[data-destructive]`, `[disabled]` and the spans a
// row declares. row ids derive from the root's token (the same derivation
// `DrawerToggleButton` uses for its own id), so two menus on one page cannot
// collide and no row id is interpolated.

extension Menu {
	/// the item-driven door: `target` names the root, and `onSelect` receives the
	/// declaration the clicked row carried beside the root's own ref.
	///
	/// an empty item list needs its element type spelled (`[] as
	/// [MenuItem<Action>]`): nothing in the call constrains `ActionID` when no
	/// row carries one.
	public init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		target: some DOMTarget,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		let root = target.token
		self.init(
			items: items,
			id: ElementAttribute.id(target),
			component: ComponentID(target.token),
			ref: ElementRef.target(target),
			itemID: { root.child("menu.item").child($0).domID },
			class: `class`,
			openSerial: openSerial,
			onSelect: onSelect
		)
	}

	/// the item-driven door for a root named by a declaration site.
	public init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		target: ElementID,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		let root = target.token
		self.init(
			items: items,
			id: ElementAttribute.id(target),
			component: ComponentID(target.token),
			ref: ElementRef(token: target.token),
			itemID: { root.child("menu.item").child($0).domID },
			class: `class`,
			openSerial: openSerial,
			onSelect: onSelect
		)
	}

	/// the item-driven door for a root named by its rendered id.
	///
	/// rows keep the `{id}-item-{index}` spelling an existing `WebUIMenu` call
	/// site routes by, so folding one onto this door does not move its ids. a
	/// `nil` id ships no row ids and routes nothing: there is no symbol to
	/// derive them from.
	public init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		id: String? = nil,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		let base = id
		self.init(
			items: items,
			id: id.map { ElementAttribute.id($0) },
			component: id.map { ComponentID($0) },
			ref: id.map { ElementRef.stable($0) },
			itemID: { index in
				// only reached when the root has an id (the funnel asks for a row
				// id exactly when a component exists), so `base` is the id here.
				guard let base else { return "" }
				return base + "-item-" + String(index)
			},
			class: `class`,
			openSerial: openSerial,
			onSelect: onSelect
		)
	}

	/// the one funnel: every door settles its identity into the root's attribute,
	/// component and ref plus a row-id spelling, and this initializer builds the
	/// root's whole node — rows included — once.
	private init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		id: ElementAttribute?,
		component: ComponentID?,
		ref: ElementRef?,
		itemID: (Int) -> String,
		class: ClassName?,
		openSerial: Int?,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])?
	) {
		// an unidentified root renders rows with no ids and routes nothing: a row
		// id is only worth shipping when the root has a symbol to derive it from
		// and a handler to read it back.
		let rowIDs: [String?] = items.indices.map { component == nil ? nil : itemID($0) }
		let table = onSelect == nil ? [:] : Self.rowTable(items, ids: rowIDs)

		var rows: [ViewNode] = []
		rows.reserveCapacity(items.count)
		for (index, item) in items.enumerated() {
			if item.separator {
				rows.append(.element(tag: .div, attributes: [.role(.separator)], children: .empty))
			}
			rows.append(Self.rowNode(item, id: rowIDs[index]))
		}

		var control: ControlBinding?
		if let component, let ref, let onSelect {
			control = ControlBinding(id: component, event: .click, outcome: { event in
				guard let target = event.targetID, let action = table[target] else { return .fragments([]) }
				return .fragments(await onSelect(ref, action))
			})
		}

		self.init(
			id: id,
			class: `class`,
			openSerial: openSerial,
			roving: true,
			control: control,
			content: .group(rows)
		)
	}

	/// the row-id → declaration table a click handler reads.
	///
	/// a disabled row never enters it: the declaration says the row does not
	/// fire, so a click that reaches it by any route answers with nothing.
	private static func rowTable<ActionID>(_ items: [MenuItem<ActionID>], ids: [String?]) -> [String: ActionID] {
		var table: [String: ActionID] = [:]
		table.reserveCapacity(items.count)
		for (index, item) in items.enumerated() {
			guard !item.disabled, let id = ids[index] else { continue }
			table[id] = item.id
		}
		return table
	}

	/// one row: `type`, `id`, the menuitem role, the danger and disabled
	/// markers, then the glyph, label and key hint it carries.
	///
	/// `type="button"` is deliberate: a menu item inside a form must not submit
	/// it.
	private static func rowNode<ActionID>(_ item: MenuItem<ActionID>, id: String?) -> ViewNode {
		var attributes: [ElementAttribute] = []
		attributes.append(.type("button"))
		if let id { attributes.append(.id(id)) }
		attributes.append(.role(.menuitem))
		if item.destructive { attributes.append(.data(name: "destructive", value: "true")) }
		if item.disabled { attributes.append(.flag(.disabled)) }

		var parts: [ViewNode] = []
		if let icon = item.icon { parts.append(WebUIIcon(icon, size: .small).viewNode) }
		parts.append(Element(.span) { Text(item.label) }.viewNode)
		if let shortcut = item.shortcut { parts.append(Element(.span) { Text(shortcut) }.viewNode) }
		return .element(tag: .button, attributes: attributes, children: .group(parts))
	}
}

// MARK: - MenuItem

/// one row of an item-driven ``Menu``: a label, the typed action it fires, and the chrome around it.
///
/// the action is the row's identity. `Menu(items:target:onSelect:)` hands the
/// handler the `ActionID` the row declared, never a rendered string, so a page
/// never parses a `targetId` suffix to learn what was clicked.
///
/// the fields are the ones a folding `WebUIMenu` call site carries: a label, an
/// optional leading glyph, an optional key hint, and the treatments a row can
/// wear. `separator` is the rule above a row; `destructive` is the danger
/// treatment, marked `data-destructive="true"` because core ships no class
/// vocabulary for a sheet to key on.
public struct MenuItem<ActionID: Hashable & Sendable>: Sendable {
	/// the row's visible label.
	public let label: String
	/// the typed action this row fires.
	public let id: ActionID
	/// an optional leading catalog glyph.
	public let icon: IconName?
	/// an optional trailing key hint (`⌘K`).
	public let shortcut: String?
	/// a row that renders but does not fire.
	public let disabled: Bool
	/// the danger treatment, marked `data-destructive="true"` for the sheet.
	public let destructive: Bool
	/// renders a `separator` rule above this row.
	public let separator: Bool

	/// a row: its label, the action it fires, and the chrome around them.
	public init(
		_ label: String,
		id: ActionID,
		icon: IconName? = nil,
		shortcut: String? = nil,
		disabled: Bool = false,
		destructive: Bool = false,
		separator: Bool = false
	) {
		self.label = label
		self.id = id
		self.icon = icon
		self.shortcut = shortcut
		self.disabled = disabled
		self.destructive = destructive
		self.separator = separator
	}
}
