// the headless drawer controls.
//
// `DrawerToggleButton` is the control that opens and closes a drawer, and
// `DrawerScrim` is the backdrop that closes it. zero css opinion — the caller
// names each class (or none) and styles the shape the structure describes.
//
// both controls speak the same marker, `data-drawer-toggle="<drawerID>"`: the
// engine resolves it to the drawer root, watches that root's `data-open`, and
// on close returns focus to the button that opened it, falling back to the
// scrim's stored toggle. the scrim carries the marker for exactly that reason.
//
// `aria-expanded` and `aria-hidden` are always emitted. `expanded: false` is
// the byte `aria-expanded="false"`, never an absent attribute: absence reads
// as "unknown", which is a different statement from "collapsed".
//
// the emit order is fixed because a class-based drawer reads it: the button is
// `type`, `id`, `class`, `data-drawer-toggle`, `aria-expanded`, `aria-label`;
// the scrim is `id`, `class`, `data-drawer-toggle`, `aria-hidden`.
//
// `type="button"` is deliberate: the toggle usually sits inside a form, and a
// `<button>` with no type submits the form it is in.
//
// the typed doors take the drawer root as one symbol — a `DOMTarget` or a
// declaration-site `ElementID` — and spell all three attributes of the toggle
// from it: the marker the engine resolves, the `aria-controls` relationship the
// button now states, and the button's own `id` (derived from the same token
// unless the caller names one). the string door keeps its bytes: it carries the
// marker alone and ships no `aria-controls`, because a drawer written before the
// typed identity existed is pinned byte for byte.
//
// the scrim speaks the marker from the same symbol but ships no `aria-controls`:
// it is `aria-hidden`, so a control relationship on it would name a role the
// element does not have.

/// the control that opens and closes a named drawer, speaking the engine's `data-drawer-toggle` marker.
public struct DrawerToggleButton: ArenaBackedView {
	private let label: String
	private let id: ElementAttribute?
	private let marker: DrawerToggle
	private let controls: String?
	private let ariaLabel: String
	private let expanded: Bool
	private let `class`: ClassName?

	public init(
		_ label: String,
		id: String? = nil,
		target: String,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil
	) {
		self.label = label
		self.id = id.map { ElementAttribute.id($0) }
		self.marker = DrawerToggle(drawerID: target)
		self.controls = nil
		self.ariaLabel = ariaLabel
		self.expanded = expanded
		self.class = `class`
	}

	/// the typed door: one dom target names the drawer root, and the button's own
	/// id is derived from it unless the caller passes one.
	public init(
		_ label: String,
		id: String? = nil,
		target: some DOMTarget,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil
	) {
		self.init(
			label,
			id: id ?? target.token.child("drawer.toggle").domID,
			marker: DrawerToggle(drawerID: target),
			controls: target.idToken,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`
		)
	}

	/// the typed door for a drawer root named by a declaration site.
	public init(
		_ label: String,
		id: String? = nil,
		target: ElementID,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil
	) {
		self.init(
			label,
			id: id ?? target.token.child("drawer.toggle").domID,
			marker: DrawerToggle(drawerID: target),
			controls: target.domID,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`
		)
	}

	/// the one funnel: the identity is settled once and every attribute reads it.
	private init(
		_ label: String,
		id: String?,
		marker: DrawerToggle,
		controls: String?,
		ariaLabel: String,
		expanded: Bool,
		class: ClassName?
	) {
		self.label = label
		self.id = id.map { ElementAttribute.id($0) }
		self.marker = marker
		self.controls = controls
		self.ariaLabel = ariaLabel
		self.expanded = expanded
		self.class = `class`
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = [.type("button")]
		if let id { attributes.append(id) }
		if let `class` { attributes.append(.class(`class`)) }
		attributes.append(.behavior(marker))
		var aria: [Aria] = []
		if let controls { aria.append(.controls(controls)) }
		aria.append(.expanded(expanded ? .yes : .no))
		aria.append(.label(ariaLabel))
		attributes.append(.aria(aria))

		return Element(.button, attributes) {
			Text(label)
		}.viewNode
	}
}

/// a drawer's backdrop, carrying the same toggle marker so a click on it closes the drawer and returns focus to the button.
public struct DrawerScrim: ArenaBackedView {
	private let id: ElementAttribute?
	private let marker: DrawerToggle
	private let `class`: ClassName?
	private let ariaHidden: Bool

	public init(id: String? = nil, target: String, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.id = id.map { ElementAttribute.id($0) }
		self.marker = DrawerToggle(drawerID: target)
		self.class = `class`
		self.ariaHidden = ariaHidden
	}

	/// the typed door: the scrim names the drawer root with the same symbol the
	/// toggle does, so the two controls cannot address different drawers.
	public init(id: String? = nil, target: some DOMTarget, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, marker: DrawerToggle(drawerID: target), class: `class`, ariaHidden: ariaHidden)
	}

	/// the typed door for a drawer root named by a declaration site.
	public init(id: String? = nil, target: ElementID, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, marker: DrawerToggle(drawerID: target), class: `class`, ariaHidden: ariaHidden)
	}

	private init(id: String?, marker: DrawerToggle, class: ClassName?, ariaHidden: Bool) {
		self.id = id.map { ElementAttribute.id($0) }
		self.marker = marker
		self.class = `class`
		self.ariaHidden = ariaHidden
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(id) }
		if let `class` { attributes.append(.class(`class`)) }
		attributes.append(.behavior(marker))
		// `ariaHidden: false` ships no `aria-hidden` at all: the styled drawer's
		// scrim predates the marker, and its bytes are pinned.
		if ariaHidden { attributes.append(.aria([.hidden(.yes)])) }

		return .element(tag: .div, attributes: attributes, children: .empty)
	}
}
