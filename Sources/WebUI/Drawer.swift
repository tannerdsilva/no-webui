// the headless drawer controls.
//
// `DrawerToggleButton` is the control that opens and closes a drawer, and
// `DrawerScrim` is the backdrop that closes it. zero css opinion — the caller
// names each class (or none) and styles the shape the structure describes.
//
// the toggle has two doors:
//
//   - the native invoker (the default, `onOpen: nil`): the button names the
//     drawer's `<dialog data-dialog>` with `commandfor="<drawerID>"` and opens
//     it modally with `command="show-modal"`. the WA-10 bridge treats a dialog
//     a `[commandfor]` control names as command-managed — it stays closed until
//     the invoker is clicked (a server-set `open` still promotes) — and the
//     browser owns the top layer, Escape, the backdrop and the focus return to
//     the invoker. the page renders the `Drawer` beside the toggle for the
//     lifetime of the surface.
//   - the server open door (`onOpen:` an `OutcomeHandler`, symmetric with
//     `Drawer(onDismiss:)`): the toggle is a wired click control; the handler
//     moves the page's open state and the page renders the `Drawer` only while
//     open (`if state.drawerOpen { Drawer(…) }`) — presence is the open state
//     and the WA-10 bridge promotes it with `showModal()`. the bridge falls back
//     to `showModal()` where invoker commands are absent in the native door.
//
// the retired `data-drawer-toggle` token's client flip and MutationObserver
// are gone (WA-16); the attribute stays in the wire vocabulary for a caller
// that wires its own toggle. the scrim is kept for a caller that renders its
// own backdrop; a modal `Drawer`'s scrim is the browser's `::backdrop`, so the
// scrim no longer carries a toggle marker.
//
// `aria-expanded` and `aria-hidden` are always emitted. `expanded: false` is
// the byte `aria-expanded="false"`, never an absent attribute: absence reads
// as "unknown", which is a different statement from "collapsed".
//
// the emit order is fixed because a class-based drawer reads it: the button is
// `type`, `id`, `class`, the native invoker pair (`commandfor`, `command`) or
// the wired click pair (`data-component-id`, `data-event`), `aria-expanded`,
// `aria-label`; the scrim is `id`, `class`, `aria-hidden`.
//
// `type="button"` is deliberate: the toggle usually sits inside a form, and a
// `<button>` with no type submits the form it is in.
//
// the typed doors take the drawer root as one symbol — a `DOMTarget` or a
// declaration-site `ElementID` — and spell the invoker's `commandfor` target
// (or the wired identity of the server open door), the `aria-controls`
// relationship and the button's own `id` (derived from the same token unless
// the caller names one) from it. the string door keeps its bytes: it carries
// `commandfor`/`command` alone and ships no `aria-controls`.
//
// the scrim takes the same target symbols but ships no `aria-controls`: it is
// `aria-hidden`, so a control relationship on it would name a role the element
// does not have. its toggle marker is retired (WA-16): the modal drawer's
// backdrop is the browser's `::backdrop`.
//
// `Drawer` is the surface those two controls address: a native modal
// `<dialog data-dialog>`, so the browser owns the top layer, the inert
// background, Escape/cancel, the `::backdrop` scrim and focus restore through
// the WA-10 bridge. **presence is the open state**: render the `Drawer` only
// while the page's state says open (`if state.drawerOpen { Drawer(…) }`) — a
// dialog left in the DOM is promoted by the bridge at boot and after every
// patch, so a closed drawer must not be rendered (unless a `DrawerToggleButton`
// with `onOpen: nil` in the same page makes it command-managed, in which case
// the invoker owns opening and the dialog stays closed until invoked). the
// close control is a `form method="dialog"` submit, and
// when `onDismiss` is wired the dialog carries the declared close event so
// Escape, a backdrop click and the close control all map onto the one server
// event (`data-dialog-close` names the close target). it takes the same three
// doors the toggle does, so one symbol settles the root's id, the close
// control's id and the title's id together — a control cannot address a drawer
// the surface did not render.
//
// the header block follows the affordances rather than the markup: it exists
// when there is a title to show or a dismissal to offer, and the close control
// inside it exists whenever the drawer has an identity to route from. a drawer
// with neither renders the bare panel, which is the shape a sheet takes when it
// is opened by something other than a toggle.
//
// the footer slot is a plain `ViewNode`-returning closure, not a builder: a
// result-builder attribute cannot sit on an optional closure parameter, so the
// optionality and the builder are mutually exclusive and the optionality wins —
// it is what keeps `Drawer(target:title:content:)` compiling. a caller with a
// view hands it `.viewNode`.
//
// a styled drawer's classes are named by ``DrawerStyle``: one slot per rendered
// block, `.plain` by default so the primitive stays zero-css, and a design
// system's preset (`style: .drawer`) when a page wants the sheet's chrome.
// every slot rides `.sheetClass`, so a styled drawer marks the page
// `usesDesignSystem` — a sheet component name is not in the wire leaf's control
// census, and `.class` would drop the flag the missing-stylesheet diagnostic
// reads.

/// the drawer toggle: a native invoker (`commandfor`/`command="show-modal"`) that opens the drawer's `<dialog data-dialog>`, or — with `onOpen:` — the wired click control that hands the open to the server.
public struct DrawerToggleButton: ArenaBackedView {
	private let label: String
	private let id: ElementAttribute?
	private let drawerID: String
	private let controls: String?
	private let ariaLabel: String
	private let expanded: Bool
	private let `class`: ClassName?
	/// the server open door; when set the toggle is a wired click control.
	private let onOpen: OutcomeHandler?
	/// the identity a wired toggle routes under.
	private let routingID: String?

	public init(
		_ label: String,
		id: String? = nil,
		target: String,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil
	) {
		self.init(
			label,
			id: id,
			drawerID: target,
			controls: nil,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: nil,
			routingID: id ?? (target + "-drawer.toggle")
		)
	}

	/// the server open door for a string target: the toggle becomes a wired
	/// click control and the page renders the `Drawer` while its state is open.
	public init(
		_ label: String,
		id: String? = nil,
		target: String,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil,
		onOpen: OutcomeHandler?
	) {
		self.init(
			label,
			id: id,
			drawerID: target,
			controls: nil,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: onOpen,
			routingID: id ?? (target + "-drawer.toggle")
		)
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
		let derived = id ?? target.token.child("drawer.toggle").domID
		self.init(
			label,
			id: derived,
			drawerID: target.idToken,
			controls: target.idToken,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: nil,
			routingID: derived
		)
	}

	/// the typed server open door: `onOpen` routes the click to the server and
	/// the page renders the `Drawer` only while its state says open.
	public init(
		_ label: String,
		id: String? = nil,
		target: some DOMTarget,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil,
		onOpen: OutcomeHandler?
	) {
		let derived = id ?? target.token.child("drawer.toggle").domID
		self.init(
			label,
			id: derived,
			drawerID: target.idToken,
			controls: target.idToken,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: onOpen,
			routingID: derived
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
		let derived = id ?? target.token.child("drawer.toggle").domID
		self.init(
			label,
			id: derived,
			drawerID: target.domID,
			controls: target.domID,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: nil,
			routingID: derived
		)
	}

	/// the declaration-site server open door: `onOpen` routes the click to the
	/// server and the page renders the `Drawer` only while its state says open.
	public init(
		_ label: String,
		id: String? = nil,
		target: ElementID,
		ariaLabel: String,
		expanded: Bool = false,
		class: ClassName? = nil,
		onOpen: OutcomeHandler?
	) {
		let derived = id ?? target.token.child("drawer.toggle").domID
		self.init(
			label,
			id: derived,
			drawerID: target.domID,
			controls: target.domID,
			ariaLabel: ariaLabel,
			expanded: expanded,
			class: `class`,
			onOpen: onOpen,
			routingID: derived
		)
	}

	/// the one funnel: the identity is settled once and every attribute reads it.
	private init(
		_ label: String,
		id: String?,
		drawerID: String,
		controls: String?,
		ariaLabel: String,
		expanded: Bool,
		class: ClassName?,
		onOpen: OutcomeHandler? = nil,
		routingID: String? = nil
	) {
		self.label = label
		self.id = id.map { ElementAttribute.id($0) }
		self.drawerID = drawerID
		self.controls = controls
		self.ariaLabel = ariaLabel
		self.expanded = expanded
		self.class = `class`
		self.onOpen = onOpen
		self.routingID = routingID ?? id
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = [.type("button")]
		if let id { attributes.append(id) }
		if let `class` { attributes.append(.class(`class`)) }
		if let onOpen, let routingID {
			// the server open door: a wired click control, symmetric with the
			// drawer's `onDismiss`; no invoker pair, so the presence-rendered
			// dialog is not command-managed and the WA-10 bridge promotes it.
			attributes.append(contentsOf: wiredControlAttributeList(id: routingID, event: .click, outcome: onOpen))
		} else {
			// the native invoker pair: the dialog the toggle addresses and the
			// modal-open command (the WA-10 bridge falls back to showModal()).
			attributes.append(.custom(name: "commandfor", value: drawerID))
			attributes.append(.custom(name: "command", value: "show-modal"))
		}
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

/// a drawer's own backdrop, for a caller that renders one beside a non-modal layer; a modal `Drawer`'s scrim is the browser's `::backdrop`.
///
/// the `target` doors stay for source compatibility — the scrim no longer
/// carries a toggle marker (WA-16 retired `data-drawer-toggle`): a native modal
/// `<dialog>` closes on its `::backdrop` click and its `form method="dialog"`
/// close control, so a separate scrim element has nothing to flip.
public struct DrawerScrim: ArenaBackedView {
	private let id: ElementAttribute?
	/// the class attribute bag: the caller's ``ClassName`` through the string
	/// door, or the sheet token ``Drawer`` hands down from a ``DrawerStyle``
	/// slot. kept as the attribute rather than the word so the door that named
	/// it is not lost — `.sheetClass` marks `usesDesignSystem`, `.class` does not.
	private let classAttributes: [ElementAttribute]
	private let ariaHidden: Bool

	public init(id: String? = nil, target: String, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(
			id: id,
			classAttributes: `class`.map { [.class($0)] } ?? [],
			ariaHidden: ariaHidden
		)
	}

	/// the sheet-class door: a scrim naming a class the sheet declares.
	///
	/// internal because its one caller is ``Drawer``, passing a ``DrawerStyle``
	/// slot down: a sheet component name is not in the wire leaf's control
	/// census, so `.class` would drop the design-system flag this door sets.
	init(id: String? = nil, target: String, sheetClass: some SheetClassToken, ariaHidden: Bool = true) {
		self.init(
			id: id,
			classAttributes: [.sheetClass(sheetClass)],
			ariaHidden: ariaHidden
		)
	}

	/// the typed door: the scrim names the drawer root with the same symbol the
	/// toggle does, so the two controls cannot address different drawers.
	public init(id: String? = nil, target: some DOMTarget, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, classAttributes: `class`.map { [.class($0)] } ?? [], ariaHidden: ariaHidden)
	}

	/// the typed door for a drawer root named by a declaration site.
	public init(id: String? = nil, target: ElementID, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, classAttributes: `class`.map { [.class($0)] } ?? [], ariaHidden: ariaHidden)
	}

	private init(id: String?, classAttributes: [ElementAttribute], ariaHidden: Bool) {
		self.id = id.map { ElementAttribute.id($0) }
		self.classAttributes = classAttributes
		self.ariaHidden = ariaHidden
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(id) }
		attributes.append(contentsOf: classAttributes)
		// `ariaHidden: false` ships no `aria-hidden` at all: the styled drawer's
		// scrim predates the marker, and its bytes are pinned.
		if ariaHidden { attributes.append(.aria([.hidden(.yes)])) }

		return .element(tag: .div, attributes: attributes, children: .empty)
	}
}

// MARK: - DrawerStyle

/// the class slots a styled drawer names, one per block the surface renders.
///
/// `Drawer` is zero-css on its own: ``plain`` names no slot and the surface
/// ships no class attribute anywhere. a design system that declares drawer
/// chrome hands the words down as this value — `style: .drawer` — and the
/// primitive lands each one on the block it describes. the words ride
/// `.sheetClass`, so a styled drawer marks `DocumentManifest.usesDesignSystem`
/// exactly as a page spelling the sheet's classes itself does.
public struct DrawerStyle: Sendable, Hashable {
	/// the panel block's class: the column the drawer slides in.
	public let panel: String?
	/// the header block's class, around the title and the close control.
	public let header: String?
	/// the title block's class.
	public let title: String?
	/// the close control's class.
	public let close: String?
	/// the content block's class.
	public let content: String?
	/// the footer block's class; rendered only when the footer yielded content.
	public let footer: String?
	/// the scrim's class; kept for a caller that renders its own `DrawerScrim` —
	/// the modal dialog's scrim is the browser's own `::backdrop`.
	public let scrim: String?

	/// the vocabulary-free style: no slot named, no class attribute emitted.
	public static let plain = DrawerStyle()

	public init(
		panel: String? = nil,
		header: String? = nil,
		title: String? = nil,
		close: String? = nil,
		content: String? = nil,
		footer: String? = nil,
		scrim: String? = nil
	) {
		self.panel = panel
		self.header = header
		self.title = title
		self.close = close
		self.content = content
		self.footer = footer
		self.scrim = scrim
	}
}

/// the headless drawer surface: a native modal `<dialog>` carrying `data-dialog`, the aria contract, and the header, content and footer blocks a sheet styles.
public struct Drawer: ArenaBackedView {
	/// one drawer's identity, settled once at init.
	///
	/// the root's rendered id is the value every marker carries, so a
	/// `DrawerToggleButton` or `DrawerScrim` built from the same target
	/// resolves to this surface. the two child slots fold out of the same
	/// symbol, so the `aria-labelledby` reference and the id the header renders
	/// cannot drift.
	private struct Identity: Sendable {
		/// the root's `id=` and the value of every toggle marker aimed here.
		let root: String
		/// the close control's own id, which is also its routing id.
		let close: String
		/// the title block's id, which the root's `aria-labelledby` names.
		let title: String
	}

	private let identity: Identity?
	private let `class`: ClassName?
	private let style: DrawerStyle
	private let title: String?
	private let onDismiss: OutcomeHandler?
	private let content: ViewNode
	private let footer: ViewNode
	private let hasFooter: Bool

	/// the typed door: a dom target names the drawer surface.
	///
	/// `Drawer(target:title:content:)` is the whole spelling a caller needs —
	/// the identity is the one symbol, and every control of this drawer folds
	/// out of it.
	public init(
		target: some DOMTarget,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			identity: Identity(
				root: target.idToken,
				close: target.token.child("drawer.close").domID,
				title: target.token.child("drawer.title").domID
			),
			class: `class`,
			style: style,
			title: title,
			onDismiss: onDismiss,
			content: content,
			footer: footer
		)
	}

	/// the typed door for a drawer named by a declaration site: the id is the
	/// token's spelling, so two drawers declared on two lines are two ids.
	public init(
		target: ElementID,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			identity: Identity(
				root: target.domID,
				close: target.token.child("drawer.close").domID,
				title: target.token.child("drawer.title").domID
			),
			class: `class`,
			style: style,
			title: title,
			onDismiss: onDismiss,
			content: content,
			footer: footer
		)
	}

	/// the caller-spelled door: the id is the drawer's rendered id verbatim, and
	/// its child ids keep the `<id>-<slot>` spelling a styled sheet has always
	/// emitted. `nil` is a drawer with no placement id at all — the shape a sheet
	/// takes when nothing outside it names the surface.
	public init(
		id: String? = nil,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			identity: id.map { Identity(root: $0, close: $0 + "-close", title: $0 + "-title") },
			class: `class`,
			style: style,
			title: title,
			onDismiss: onDismiss,
			content: content,
			footer: footer
		)
	}

	/// the one funnel: the identity is settled once, and the footer block is
	/// built and measured once here rather than on every render.
	private init(
		identity: Identity?,
		class: ClassName?,
		style: DrawerStyle,
		title: String?,
		onDismiss: OutcomeHandler?,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)?
	) {
		let builtFooter = footer?()
		self.identity = identity
		self.class = `class`
		self.style = style
		self.title = title
		self.onDismiss = onDismiss
		self.content = content()
		self.footer = builtFooter ?? .empty
		self.hasFooter = builtFooter.map { !$0.isEmpty } ?? false
	}

	/// whether the header block exists: a title to show, or a dismissal the close
	/// control can route. a drawer with no identity has neither — the handler
	/// would have nothing to route from — so it renders the bare panel.
	private var hasHeader: Bool {
		title != nil || (onDismiss != nil && identity != nil)
	}

	/// the close control's attributes, or `nil` when the drawer has no identity to
	/// address: a close control that names nothing closes nothing.
	///
	/// the control is a `form method="dialog"` submit: the submit closes the
	/// nearest dialog with no request, and the dialog's `close` event is what
	/// carries the declared server event when one is wired.
	private var closeAttributes: [ElementAttribute]? {
		guard let identity else { return nil }
		var attributes: [ElementAttribute] = [.type("submit")]
		attributes.append(contentsOf: Self.classSlot(style.close))
		attributes.append(.id(identity.close))
		attributes.append(.aria([.label(RenderContext.currentStrings.close)]))
		return attributes
	}

	/// the class attribute one ``DrawerStyle`` slot contributes, or nothing at all.
	///
	/// `.sheetClass` rather than `.class`: a sheet component name is not in the
	/// wire leaf's `ControlClass` census, so only the sheet door marks
	/// `DocumentManifest.usesDesignSystem` — the flag behind the
	/// missing-stylesheet diagnostic. a `nil` slot omits the attribute, which is
	/// what keeps ``DrawerStyle/plain`` byte-identical to the class-free shape.
	private static func classSlot(_ word: String?) -> [ElementAttribute] {
		guard let word else { return [] }
		return [.sheetClass(SheetClassText(word))]
	}

	public var viewNode: ViewNode {
		var root: [ElementAttribute] = []
		if let `class` { root.append(.class(`class`)) }
		if let identity { root.append(.id(identity.root)) }
		// the drawer is a native modal <dialog>: the WA-10 bridge promotes it
		// with showModal(), so the browser owns the top layer, the inert
		// background, Escape/cancel, the ::backdrop scrim and focus restore.
		root.append(NativePrimitiveAttributes.dialog().elementAttribute)
		if let identity {
			root.append(.behavior(name: "data-dialog-close", value: identity.close))
			// the declared close event rides the dialog: Escape, a backdrop
			// click and the close control all fire `close`, which the bridge
			// maps onto the one server event.
			if let onDismiss {
				root.append(contentsOf: wiredControlAttributeList(id: identity.close, event: .click, outcome: onDismiss))
			}
		}
		// the label pair only exists when both halves do: a title with no identity
		// has no id to reference, and a reference that names nothing is worse than
		// no reference at all.
		if let identity, title != nil {
			root.append(.aria([.labelledby(identity.title)]))
		}

		var panel: [ElementAttribute] = Self.classSlot(style.panel)
		// the panel is the region the browser focuses on open, so an addressable
		// drawer makes it programmatically focusable.
		if identity != nil { panel.append(.tabindex(-1)) }

		var titleBlock: [ElementAttribute] = Self.classSlot(style.title)
		if let identity { titleBlock.append(.id(identity.title)) }

		return Element(.dialog, root) {
			Element(.div, panel) {
				if hasHeader {
					Element(.div, Self.classSlot(style.header)) {
						if let title {
							Element(.div, titleBlock) { Text(title) }
						}
						if let close = closeAttributes {
							// a method="dialog" submit closes the nearest dialog with
							// no request: the browser's own close path.
							Element(.form, [.custom(name: "method", value: "dialog")]) {
								Element(.button, close) { Text("×") }
							}
						}
					}
				}
				Element(.div, Self.classSlot(style.content)) { content }
				if hasFooter {
					Element(.div, Self.classSlot(style.footer)) { footer }
				}
			}
		}.viewNode
	}
}
