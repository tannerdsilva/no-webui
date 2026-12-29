import Logging

// the headless menu root.
//
// `Menu` is the container a menu's items live in: the `menu` role, the native
// popover contract when it is a floating panel, and — by default — the roving
// tab stop that keeps a forty-item list from becoming forty tab stops. zero css
// opinion: the caller renders its own trigger outside the root, names a class
// (or none), and puts the items inside.
//
// nested `MenuItem.submenuItems` rows are not rendered: the cascade that opened
// them lived in the deleted anchor shard, and the submenu door belongs to the
// wasm client (WA-17/WA-18). a row that declares nested items renders as a
// plain row, its nested panels stay out of the tree, and `Menu` logs one
// unconditional warning naming the root — fail closed rather than a panel that
// is permanently expanded inline.
//
// `openSerial` follows `Popover`: `nil` is the static container (the menu a
// page renders in place), a serial is an open floating menu. an open menu is a
// native popover panel (`popover`, bare `auto`) carrying the bare `data-popover`
// server-open marker the boot bridge maps onto `showPopover()`: the browser
// owns the top layer, light dismiss and Escape, and the caller's trigger opens
// it with `popovertarget="<root-id>"`. no `data-open`, no dismiss marker.
//
// `roving: false` drops the marker for a menu the caller drives itself. that is
// the items door's default, matching the retired menu twin: a data-driven menu
// the caller routes itself is not a roving group unless the caller says so.
//
// the root is also the `.onAction` container: items rendered inside it carry
// `data-action` and register nothing, so one handler on the menu serves every
// item it holds.
//
// the emit order is fixed because a class-based menu reads it: `class`, `id`,
// `popover` + `data-popover` (only when a serial is passed), the routing pair
// (when the root carries a control), the role, `data-roving`, then the anchor
// placement a door declaring a floating layer appends.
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
	/// the root's class bag, in emit order: the caller's own token, the style's
	/// root and panel tokens, then the one extra token.
	///
	/// every ``MenuStyle`` slot rides `.sheetClass`, the door that marks
	/// `DocumentManifest.usesDesignSystem` by construction; `.class` marks only a
	/// token the wire leaf's own census knows, and no sheet component name is
	/// one. an empty bag emits no class attribute at all.
	private let classBag: [ElementAttribute]
	private let openSerial: Int?
	private let roving: Bool
	private let control: ControlBinding?
	/// attributes a door settles after the root's own bag: the anchor placement
	/// a floating menu declares. empty on every `Menu { ... }` door, so their
	/// bytes do not move. the cursor marker retired — no reader and no sheet
	/// rule, so the `cursor:` door emits nothing.
	private let trailing: [ElementAttribute]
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
		self.classBag = `class`.map { [.class($0)] } ?? []
		self.openSerial = openSerial
		self.roving = roving
		self.control = control
		self.trailing = []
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
			classBag: `class`.map { [.class($0)] } ?? [],
			openSerial: openSerial,
			roving: roving,
			control: Self.retarget(control, to: ComponentID(root)),
			trailing: [],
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
			classBag: `class`.map { [.class($0)] } ?? [],
			openSerial: openSerial,
			roving: roving,
			control: Self.retarget(control, to: ComponentID(root.token)),
			trailing: [],
			content: content()
		)
	}

	private init(
		id: ElementAttribute?,
		classBag: [ElementAttribute],
		openSerial: Int?,
		roving: Bool,
		control: ControlBinding?,
		trailing: [ElementAttribute],
		content: ViewNode
	) {
		self.id = id
		self.classBag = classBag
		self.openSerial = openSerial
		self.roving = roving
		self.control = control
		self.trailing = trailing
		self.content = content
	}

	/// the control, aimed at `component` when it arrived without an id.
	private static func retarget(_ control: ControlBinding?, to component: ComponentID) -> ControlBinding? {
		guard let control, control.id == nil else { return control }
		return ControlBinding(id: component, event: control.event, outcome: control.handler)
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = classBag
		if let id { attributes.append(id) }
		// an open menu is a native popover panel: the browser owns the top
		// layer, light dismiss and Escape; `data-popover` is the server-open
		// marker the boot bridge maps onto showPopover().
		if openSerial != nil {
			attributes.append(NativePrimitiveAttributes.popover().elementAttribute)
			attributes.append(NativePrimitiveAttributes.popoverSync().elementAttribute)
		}
		// the menu root is the `.onAction` container, and its routing pair sits
		// before the role: a class-based menu pins `class`, `id`, the pair, then
		// `role`. resolved here (not handed to the element as a control) because
		// the arena appends control pairs after the whole bag.
		if let control { attributes.append(contentsOf: wireControls([control], on: "div")) }
		attributes.append(.role(.menu))
		if roving { attributes.append(.behavior(Roving())) }
		attributes.append(contentsOf: trailing)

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
// `menuitem` role per item, the root's own role/dismiss bytes unchanged, and one
// click handler that maps the clicked row back to its action. `roving` defaults
// to `false` here — the marker the retired menu twin shipped — so folding a
// call site onto this door does not add a `data-roving` the retired bytes never
// carried; a caller that wants the roving group passes `roving: true`. this door
// appends to the file and shares the private funnel; the three `Menu { ... }`
// initializers above are untouched and stay `roving: true`.
//
// chrome: the door carries every menu-level and per-row slot the retired
// generic menu twin carried — a header, a search row, the panel treatment, a
// declared anchor placement and one extra class token at the menu level; an
// avatar, a hint, the active treatment, a section label and a chevron flag per
// item. two slots retired because nothing drives them: the cursor marker emits
// nothing, and a nested `submenuItems` tree renders no panel (the wasm submenu
// door owns it; `Menu` warns and the row renders plain).
//
// the class vocabulary those slots carry is the caller's, named by ``MenuStyle``.
// core is structure and markers; `nil` in every slot (``MenuStyle/plain``, the
// default) emits no class attribute at all, so a door that names no style
// renders exactly the bytes it shipped before the chrome landed — and a sheet
// with no style to key on still styles `[role="menuitem"]`, `[data-destructive]`,
// `[disabled]` and the spans a row declares.
//
// row ids derive from the root's identity (the same derivation
// `DrawerToggleButton` uses for its own id), so two menus on one page cannot
// collide and no row id is interpolated.

/// the identity a menu's rows fold their ids out of.
///
/// two spellings, one derivation: a typed root folds `token.child("menu.item")`
/// down each level, and a caller-spelled root keeps the legacy
/// `<base>-item-<index>` spelling a call site folded off the retired menu routes by. a
/// root with no identity ships no row ids at all.
enum MenuRows: Sendable {
	/// a typed root: ids fold out of its token.
	case token(IDToken)
	/// a caller-spelled root: ids spell `<base>-item-<index>`.
	case legacy(String)

	/// one row's rendered id.
	func itemID(_ index: Int) -> String {
		switch self {
			case .token(let token): return token.child("menu.item").child(index).domID
			case .legacy(let base): return base + "-item-" + String(index)
		}
	}

	/// this identity's own rendered id.
	var domID: String {
		switch self {
			case .token(let token): return token.domID
			case .legacy(let base): return base
		}
	}
}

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
		roving: Bool = false,
		header: String? = nil,
		search: String? = nil,
		panel: Bool = false,
		placement: AnchorPlacement? = nil,
		cursor: Bool = false,
		extraClass: ClassName? = nil,
		style: MenuStyle = .plain,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		let root = target.token
		self.init(
			items: items,
			id: ElementAttribute.id(target),
			diagnosticID: target.token.domID,
			component: ComponentID(target.token),
			ref: ElementRef.target(target),
			rows: .token(root),
			class: `class`,
			openSerial: openSerial,
			roving: roving,
			header: header,
			search: search,
			panel: panel,
			placement: placement,
			cursor: cursor,
			extraClass: extraClass,
			style: style,
			onSelect: onSelect
		)
	}

	/// the item-driven door for a root named by a declaration site.
	public init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		target: ElementID,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		roving: Bool = false,
		header: String? = nil,
		search: String? = nil,
		panel: Bool = false,
		placement: AnchorPlacement? = nil,
		cursor: Bool = false,
		extraClass: ClassName? = nil,
		style: MenuStyle = .plain,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		let root = target.token
		self.init(
			items: items,
			id: ElementAttribute.id(target),
			diagnosticID: target.token.domID,
			component: ComponentID(target.token),
			ref: ElementRef(token: target.token),
			rows: .token(root),
			class: `class`,
			openSerial: openSerial,
			roving: roving,
			header: header,
			search: search,
			panel: panel,
			placement: placement,
			cursor: cursor,
			extraClass: extraClass,
			style: style,
			onSelect: onSelect
		)
	}

	/// the item-driven door for a root named by its rendered id.
	///
	/// rows keep the `{id}-item-{index}` spelling an existing folded-menu call
	/// site routes by (a nested row extends it through `{id}-sub-{index}`), so
	/// folding one onto this door does not move its ids. a `nil` id ships no row
	/// ids and routes nothing: there is no symbol to derive them from.
	public init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		id: String? = nil,
		class: ClassName? = nil,
		openSerial: Int? = nil,
		roving: Bool = false,
		header: String? = nil,
		search: String? = nil,
		panel: Bool = false,
		placement: AnchorPlacement? = nil,
		cursor: Bool = false,
		extraClass: ClassName? = nil,
		style: MenuStyle = .plain,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])? = nil
	) {
		self.init(
			items: items,
			id: id.map { ElementAttribute.id($0) },
			diagnosticID: id,
			component: id.map { ComponentID(seed: $0) },
			ref: id.map { ElementRef.stable($0) },
			rows: id.map(MenuRows.legacy),
			class: `class`,
			openSerial: openSerial,
			roving: roving,
			header: header,
			search: search,
			panel: panel,
			placement: placement,
			cursor: cursor,
			extraClass: extraClass,
			style: style,
			onSelect: onSelect
		)
	}

	/// the one funnel: every door settles its identity into the root's attribute,
	/// component and ref plus a row-id spelling, and this initializer builds the
	/// root's whole node — header, search row and rows — once.
	///
	/// a nested `submenuItems` tree is not rendered (the wasm submenu door owns
	/// it, WA-17/WA-18): the row stays a plain row, the nested panels never
	/// enter the tree, and one unconditional warning names the root.
	private init<ActionID: Hashable & Sendable>(
		items: [MenuItem<ActionID>],
		id: ElementAttribute?,
		diagnosticID: String?,
		component: ComponentID?,
		ref: ElementRef?,
		rows: MenuRows?,
		class: ClassName?,
		openSerial: Int?,
		roving: Bool,
		header: String?,
		search: String?,
		panel: Bool,
		placement: AnchorPlacement?,
		cursor: Bool,
		extraClass: ClassName?,
		style: MenuStyle,
		onSelect: (@Sendable (ElementRef, ActionID) async -> [FragmentUpdate])?
	) {
		if items.contains(where: { !$0.submenuItems.isEmpty }) {
			Logger(label: "webui.menu").warning(
				"Menu(id: \(diagnosticID ?? "none")) declares MenuItem.submenuItems: nested submenu rows are not rendered — the anchor cascade is retired and the submenu door is the wasm client's (WA-17/WA-18). the row renders as a plain row with no nested panel"
			)
		}
		// an unidentified root renders rows with no ids and routes nothing: a row
		// id is only worth shipping when the root has a symbol to derive it from
		// and a handler to read it back.
		var collected: [String: ActionID] = [:]
		let body = Self.rowNodes(items, rows: rows, style: style, table: &collected)
		let table = collected

		var control: ControlBinding?
		if let component, let ref, let onSelect {
			control = ControlBinding(id: component, event: .click, outcome: { event in
				guard let target = event.targetID, let action = table[target] else { return .fragments([]) }
				return .fragments(await onSelect(ref, action))
			})
		}

		var children: [ViewNode] = []
		if let header { children.append(Self.headerNode(header, style: style)) }
		if let search { children.append(Self.searchNode(search, style: style)) }
		children.append(contentsOf: body)

		// the declared placement rides after the root's own bag. the cursor
		// marker retired (no reader, no sheet rule): `cursor:` is kept for
		// source compatibility and emits nothing.
		var trailing: [ElementAttribute] = []
		if let placement {
			trailing.append(.behavior(placement))
		}
		_ = cursor

		// one bag for the root: the caller's own class first, then the style's
		// root token, the panel treatment and the one extra token — the order
		// the retired component concatenated. every ``MenuStyle`` slot rides
		// `.sheetClass` (the door that marks `DocumentManifest.usesDesignSystem`),
		// so a styled core menu on a page with no stylesheet is diagnosed like
		// any design-system component. a style that names nothing leaves the bag
		// empty and the attribute off entirely.
		var classBag: [ElementAttribute] = []
		if let `class`, !`class`.value.isEmpty { classBag.append(.class(`class`)) }
		Self.appendSheetClass(style.root, to: &classBag)
		Self.appendSheetClass(panel ? style.panel : nil, to: &classBag)
		if let extraClass, !extraClass.value.isEmpty { classBag.append(.class(extraClass)) }
		self.init(
			id: id,
			classBag: classBag,
			openSerial: openSerial,
			roving: roving,
			control: control,
			trailing: trailing,
			content: .group(children)
		)
	}

	/// one optional ``MenuStyle`` slot, appended through `.sheetClass` only when
	/// the style names one.
	///
	/// both doors spell `class=`, and the bytes are the same — but `.sheetClass`
	/// is the one that sets `DocumentManifest.usesDesignSystem` by construction,
	/// while `.class` marks only a token the wire leaf's own `ControlClass`
	/// census knows, which no sheet component name is. a style that names no
	/// token emits no attribute at all.
	private static func appendSheetClass(_ token: ClassName?, to attributes: inout [ElementAttribute]) {
		guard let token, !token.value.isEmpty else { return }
		attributes.append(.sheetClass(SheetClassText(token.value)))
	}

	/// the heading above the items.
	private static func headerNode(_ text: String, style: MenuStyle) -> ViewNode {
		var attributes: [ElementAttribute] = []
		appendSheetClass(style.header, to: &attributes)
		return Element(.div, attributes) { Text(text) }.viewNode
	}

	/// the search row: a `type="search"` input whose placeholder and accessible
	/// name are the same declaration.
	private static func searchNode(_ placeholder: String, style: MenuStyle) -> ViewNode {
		var attributes: [ElementAttribute] = []
		appendSheetClass(style.search, to: &attributes)
		return Element(.div, attributes) {
			VoidElement(.input, [.type("search"), .placeholder(placeholder), .aria([.label(placeholder)])])
		}.viewNode
	}

	/// a section label: the heading above a run of rows.
	private static func sectionNode(_ text: String, style: MenuStyle) -> ViewNode {
		var attributes: [ElementAttribute] = []
		appendSheetClass(style.section, to: &attributes)
		return Element(.span, attributes) { Text(text) }.viewNode
	}

	/// the rule above a row. the separator role is core's own marker; the class
	/// is the sheet's treatment when a style names one.
	private static func dividerNode(style: MenuStyle) -> ViewNode {
		var attributes: [ElementAttribute] = []
		appendSheetClass(style.divider, to: &attributes)
		attributes.append(.role(.separator))
		return Element(.div, attributes).viewNode
	}

	/// the rows, one per declaration, with a section label above a row that
	/// names one and the divider a row that opens a section carries.
	///
	/// a row that declares nested `submenuItems` renders as a plain row: the
	/// nested panels stay out of the tree (no inline expansion) until the wasm
	/// submenu door lands, and `Menu` warns once for the tree. neither the row
	/// nor its nested rows enter `table`.
	///
	/// `table` collects the row-id → declaration mapping in the same walk, so the
	/// id a row renders and the action its click fires are one declaration. a
	/// disabled row never enters it — the declaration says the row does not fire,
	/// so a click that reaches it by any route answers with nothing — and neither
	/// does a row that declares no action.
	private static func rowNodes<ActionID>(
		_ items: [MenuItem<ActionID>],
		rows: MenuRows?,
		style: MenuStyle,
		table: inout [String: ActionID]
	) -> [ViewNode] {
		var nodes: [ViewNode] = []
		nodes.reserveCapacity(items.count)
		for (index, item) in items.enumerated() {
			if let section = item.section { nodes.append(sectionNode(section, style: style)) }
			if item.separator { nodes.append(dividerNode(style: style)) }
			let rowID = rows?.itemID(index)
			if let rowID, !item.disabled, let action = item.action { table[rowID] = action }
			nodes.append(rowNode(item, id: rowID, style: style))
		}
		return nodes
	}

	/// one row: the class vocabulary, `type`, `id`, the menuitem role, the danger
	/// marker and the disabled flag, then the avatar, glyph, label, hint and key
	/// hint it carries, in that order.
	///
	/// `type="button"` is deliberate: a menu item inside a form must not submit
	/// it. `data-destructive` stays beside the danger class — the class is the
	/// sheet's treatment, the marker is what a page's own stylesheet keys on.
	/// a nested `submenuItems` tree declares nothing here: no chevron class and
	/// no popup pair, because the row opens nothing until the wasm submenu door
	/// lands. the chevron-only `submenu` flag keeps the bytes it always shipped.
	private static func rowNode<ActionID>(_ item: MenuItem<ActionID>, id: String?, style: MenuStyle) -> ViewNode {
		var attributes: [ElementAttribute] = []
		appendSheetClass(style.item, to: &attributes)
		if item.destructive { appendSheetClass(style.itemDanger, to: &attributes) }
		if item.active { appendSheetClass(style.itemActive, to: &attributes) }
		if item.submenu { appendSheetClass(style.itemHasSub, to: &attributes) }
		attributes.append(.type("button"))
		if let id { attributes.append(.id(id)) }
		attributes.append(.role(.menuitem))
		if item.destructive { attributes.append(.data(name: "destructive", value: "true")) }
		if item.disabled { attributes.append(.flag(.disabled)) }

		var parts: [ViewNode] = []
		if let avatar = item.avatar {
			var wrapper: [ElementAttribute] = []
			appendSheetClass(style.itemAvatar, to: &wrapper)
			var chip: [ElementAttribute] = []
			appendSheetClass(style.avatarChip, to: &chip)
			parts.append(
				Element(.span, wrapper) {
					Element(.span, chip) { Text(avatar) }
				}.viewNode
			)
		}
		if let icon = item.icon {
			var wrapper: [ElementAttribute] = []
			appendSheetClass(style.itemIcon, to: &wrapper)
			parts.append(Element(.span, wrapper) { WebUIIcon(icon, size: .small) }.viewNode)
		}
		var label: [ElementAttribute] = []
		appendSheetClass(style.itemLabel, to: &label)
		parts.append(Element(.span, label) { Text(item.label) }.viewNode)
		if let hint = item.hint {
			var attributes: [ElementAttribute] = []
			appendSheetClass(style.itemHint, to: &attributes)
			parts.append(Element(.span, attributes) { Text(hint) }.viewNode)
		}
		if let shortcut = item.shortcut {
			var attributes: [ElementAttribute] = []
			appendSheetClass(style.itemShortcut, to: &attributes)
			parts.append(Element(.span, attributes) { Text(shortcut) }.viewNode)
		}
		return .element(tag: .button, attributes: attributes, children: .group(parts))
	}
}

// MARK: - MenuItem

/// one row of an item-driven ``Menu``: a label, the typed action it fires, and the chrome around it.
///
/// the action is the row's identity when it declares one. `Menu(items:target:onSelect:)`
/// hands the handler the `ActionID` the row declared, never a rendered string,
/// so a page never parses a `targetId` suffix to learn what was clicked. a
/// decorative row — the gallery's swatch and column menus carry several —
/// declares no action at all and simply renders.
///
/// the fields are the ones a call site folded off the retired menu carries: a label, an
/// optional leading glyph or initials chip, an optional key hint and second
/// line, the treatments a row can wear, and the nested rows beneath it (see
/// ``submenuItems``: not rendered until the wasm submenu door lands).
/// `separator` is the rule above a row; `destructive` is the danger treatment,
/// marked `data-destructive="true"` because core ships no class vocabulary for a
/// sheet to key on — the vocabulary is ``MenuStyle``'s.
public struct MenuItem<ActionID: Hashable & Sendable>: Sendable {
	/// the row's visible label.
	public let label: String
	/// the typed action this row fires, when it declares one.
	public let action: ActionID?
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
	/// a leading initials chip instead of a glyph.
	public let avatar: String?
	/// a muted second line under the label.
	public let hint: String?
	/// marks the row as the current one.
	public let active: Bool
	/// opens a submenu; the sheet draws the trailing chevron.
	public let submenu: Bool
	/// a section label above this row.
	public let section: String?
	/// nested rows. `Menu` renders no nested panel for them until the wasm
	/// submenu door lands (WA-17/WA-18): the row renders plain, the nested rows
	/// stay out of the tree, and `Menu` logs one unconditional warning.
	public let submenuItems: [MenuItem<ActionID>]

	/// whether this row declares a submenu — the chevron flag or nested rows.
	/// the flag alone keeps the chevron class; nested rows render nothing today.
	public var hasSubmenu: Bool { submenu || !submenuItems.isEmpty }

	/// a row: its label, the action it fires (if any), and the chrome around them.
	///
	/// the labels keep the order the retired menu's item declared them in,
	/// with `destructive`/`separator` standing in the `danger`/`dividerBefore`
	/// slots, so folding a call site is a rename of the type and those two labels
	/// — never a reshuffle of its arguments.
	public init(
		_ label: String,
		shortcut: String? = nil,
		icon: IconName? = nil,
		disabled: Bool = false,
		avatar: String? = nil,
		hint: String? = nil,
		active: Bool = false,
		destructive: Bool = false,
		submenu: Bool = false,
		separator: Bool = false,
		section: String? = nil,
		submenuItems: [MenuItem<ActionID>] = [],
		action: ActionID? = nil
	) {
		self.label = label
		self.action = action
		self.icon = icon
		self.shortcut = shortcut
		self.disabled = disabled
		self.destructive = destructive
		self.separator = separator
		self.avatar = avatar
		self.hint = hint
		self.active = active
		self.submenu = submenu
		self.section = section
		self.submenuItems = submenuItems
	}
}

// MARK: - MenuStyle

/// the class vocabulary a ``Menu`` draws its chrome from.
///
/// core is vocabulary-free: it knows a menu's structure and its markers, not the
/// sheet's words. so the words arrive as a bag of `ClassName?` the caller fills
/// in — the design system's ``MenuStyle/menu`` is the sheet's own spelling, and
/// a page with its own stylesheet passes its own. every slot is `nil` in
/// ``plain``, which is the door's default and emits no class attribute at all: a
/// style that names nothing changes no bytes.
///
/// the shape follows ``Toggle/ButtonToggleStyle`` — core names the slots, the
/// module above supplies the tokens — because `WebUI` sits below
/// `WebUIDesignSystem` and cannot reach the generated `SheetClass` catalog.
public struct MenuStyle: Sendable {
	/// the root's own class (`menu`).
	public let root: ClassName?
	/// the panelled treatment a floating menu carries (`menu__panel`).
	public let panel: ClassName?
	/// the heading above the items (`menu__header`).
	public let header: ClassName?
	/// the search row's wrapper (`menu__search`).
	public let search: ClassName?
	/// one row (`menu__item`).
	public let item: ClassName?
	/// the danger treatment (`menu__item--danger`).
	public let itemDanger: ClassName?
	/// the current row's treatment (`menu__item--active`).
	public let itemActive: ClassName?
	/// the chevron a row with a submenu draws (`menu__item--has-sub`).
	public let itemHasSub: ClassName?
	/// the label span (`menu__label`).
	public let itemLabel: ClassName?
	/// the muted second line (`menu__hint`).
	public let itemHint: ClassName?
	/// the key hint (`menu__shortcut`).
	public let itemShortcut: ClassName?
	/// the avatar wrapper (`menu__avatar`).
	public let itemAvatar: ClassName?
	/// the initials chip inside the avatar wrapper (`avatar avatar--initials avatar--sm`).
	public let avatarChip: ClassName?
	/// the glyph wrapper (`menu__icon`).
	public let itemIcon: ClassName?
	/// a section label (`menu__section`).
	public let section: ClassName?
	/// the rule above a row (`menu__divider`).
	public let divider: ClassName?
	/// the nested panel's own treatment (`menu--submenu`) — reserved for the
	/// wasm submenu door (WA-17/WA-18); `Menu` renders no nested panel today.
	public let submenu: ClassName?

	/// the vocabulary-free style: no slot named, no class attribute emitted.
	public static let plain = MenuStyle()

	public init(
		root: ClassName? = nil,
		panel: ClassName? = nil,
		header: ClassName? = nil,
		search: ClassName? = nil,
		item: ClassName? = nil,
		itemDanger: ClassName? = nil,
		itemActive: ClassName? = nil,
		itemHasSub: ClassName? = nil,
		itemLabel: ClassName? = nil,
		itemHint: ClassName? = nil,
		itemShortcut: ClassName? = nil,
		itemAvatar: ClassName? = nil,
		avatarChip: ClassName? = nil,
		itemIcon: ClassName? = nil,
		section: ClassName? = nil,
		divider: ClassName? = nil,
		submenu: ClassName? = nil
	) {
		self.root = root
		self.panel = panel
		self.header = header
		self.search = search
		self.item = item
		self.itemDanger = itemDanger
		self.itemActive = itemActive
		self.itemHasSub = itemHasSub
		self.itemLabel = itemLabel
		self.itemHint = itemHint
		self.itemShortcut = itemShortcut
		self.itemAvatar = itemAvatar
		self.avatarChip = avatarChip
		self.itemIcon = itemIcon
		self.section = section
		self.divider = divider
		self.submenu = submenu
	}
}
