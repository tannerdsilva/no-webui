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

/// the control that opens and closes a named drawer, speaking the engine's `data-drawer-toggle` marker.
public struct DrawerToggleButton: ArenaBackedView {
	private let label: String
	private let id: String?
	private let target: String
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
		self.id = id
		self.target = target
		self.ariaLabel = ariaLabel
		self.expanded = expanded
		self.class = `class`
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = [.type("button")]
		if let id { attributes.append(.id(id)) }
		if let `class` { attributes.append(.class(`class`)) }
		attributes.append(.behavior(DrawerToggle(drawerID: target)))
		attributes.append(.aria([.expanded(expanded ? .yes : .no), .label(ariaLabel)]))

		return Element(.button, attributes) {
			Text(label)
		}.viewNode
	}
}

/// a drawer's backdrop, carrying the same toggle marker so a click on it closes the drawer and returns focus to the button.
public struct DrawerScrim: ArenaBackedView {
	private let id: String?
	private let target: String
	private let `class`: ClassName?
	private let ariaHidden: Bool

	public init(id: String? = nil, target: String, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.id = id
		self.target = target
		self.class = `class`
		self.ariaHidden = ariaHidden
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(.id(id)) }
		if let `class` { attributes.append(.class(`class`)) }
		attributes.append(.behavior(DrawerToggle(drawerID: target)))
		// `ariaHidden: false` ships no `aria-hidden` at all: the styled drawer's
		// scrim predates the marker, and its bytes are pinned.
		if ariaHidden { attributes.append(.aria([.hidden(.yes)])) }

		return .element(tag: .div, attributes: attributes, children: .empty)
	}
}
