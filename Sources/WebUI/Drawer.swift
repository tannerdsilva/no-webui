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
//
// `Drawer` is the surface those two controls address: the `dialog` role, the
// aria contract, the engine's dismiss marker and the `data-drawer-toggle`
// target id, plus the header / content / footer blocks a sheet styles. it takes
// the same three doors the toggle does, so one symbol settles the root's id,
// the scrim's marker, the close control's id and the title's id together — a
// control cannot address a drawer the surface did not render.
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
	/// the class attribute bag: the caller's ``ClassName`` through the string
	/// door, or the sheet token ``Drawer`` hands down from a ``DrawerStyle``
	/// slot. kept as the attribute rather than the word so the door that named
	/// it is not lost — `.sheetClass` marks `usesDesignSystem`, `.class` does not.
	private let classAttributes: [ElementAttribute]
	private let ariaHidden: Bool

	public init(id: String? = nil, target: String, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(
			id: id,
			marker: DrawerToggle(drawerID: target),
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
			marker: DrawerToggle(drawerID: target),
			classAttributes: [.sheetClass(sheetClass)],
			ariaHidden: ariaHidden
		)
	}

	/// the typed door: the scrim names the drawer root with the same symbol the
	/// toggle does, so the two controls cannot address different drawers.
	public init(id: String? = nil, target: some DOMTarget, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, marker: DrawerToggle(drawerID: target), classAttributes: `class`.map { [.class($0)] } ?? [], ariaHidden: ariaHidden)
	}

	/// the typed door for a drawer root named by a declaration site.
	public init(id: String? = nil, target: ElementID, class: ClassName? = nil, ariaHidden: Bool = true) {
		self.init(id: id, marker: DrawerToggle(drawerID: target), classAttributes: `class`.map { [.class($0)] } ?? [], ariaHidden: ariaHidden)
	}

	private init(id: String?, marker: DrawerToggle, classAttributes: [ElementAttribute], ariaHidden: Bool) {
		self.id = id.map { ElementAttribute.id($0) }
		self.marker = marker
		self.classAttributes = classAttributes
		self.ariaHidden = ariaHidden
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(id) }
		attributes.append(contentsOf: classAttributes)
		attributes.append(.behavior(marker))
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
	/// the scrim's class.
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

/// the headless drawer surface: the `dialog` role, the aria contract, the engine's dismiss and toggle markers, and the header, content and footer blocks a sheet styles.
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

	/// the wave-2 fragment-handler shim: forwards to the outcome door.
	public init(
		target: some DOMTarget,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: @escaping EventHandler,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			target: target,
			title: title,
			class: `class`,
			style: style,
			onDismiss: { event in .fragments(await onDismiss(event)) },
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

	/// the wave-2 fragment-handler shim: forwards to the outcome door.
	public init(
		target: ElementID,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: @escaping EventHandler,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			target: target,
			title: title,
			class: `class`,
			style: style,
			onDismiss: { event in .fragments(await onDismiss(event)) },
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

	/// the wave-2 fragment-handler shim: forwards to the outcome door.
	public init(
		id: String? = nil,
		title: String? = nil,
		class: ClassName? = nil,
		style: DrawerStyle = .plain,
		onDismiss: @escaping EventHandler,
		@ViewBuilder content: () -> ViewNode,
		footer: (() -> ViewNode)? = nil
	) {
		self.init(
			id: id,
			title: title,
			class: `class`,
			style: style,
			onDismiss: { event in .fragments(await onDismiss(event)) },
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
	private var closeAttributes: [ElementAttribute]? {
		guard let identity else { return nil }
		var attributes: [ElementAttribute] = [.type("button")]
		attributes.append(contentsOf: Self.classSlot(style.close))
		attributes.append(.id(identity.close))
		// `data-dismiss` closes the surface in the client, and the toggle marker
		// is what returns focus to the control that opened it. a caller handler
		// rides the routing pair, so the same click also reaches the server.
		attributes.append(.behavior(DismissStack()))
		attributes.append(.behavior(DrawerToggle(drawerID: identity.root)))
		if let onDismiss {
			attributes.append(contentsOf: wiredControlAttributeList(id: identity.close, event: .click, outcome: onDismiss))
		}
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
		root.append(.role(.dialog))
		var aria: [Aria] = [.modal(.yes)]
		// the label pair only exists when both halves do: a title with no identity
		// has no id to reference, and a reference that names nothing is worse than
		// no reference at all.
		if let identity, title != nil { aria.append(.labelledby(identity.title)) }
		root.append(.aria(aria))

		var panel: [ElementAttribute] = Self.classSlot(style.panel)
		panel.append(.behavior(DismissStack()))
		// the panel is the region the engine moves the caret into on open, so an
		// addressable drawer makes it programmatically focusable.
		if identity != nil { panel.append(.tabindex(-1)) }

		var titleBlock: [ElementAttribute] = Self.classSlot(style.title)
		if let identity { titleBlock.append(.id(identity.title)) }

		return Element(.div, root) {
			// the scrim is this primitive's, so it carries the toggle marker and
			// the focus-return fallback without a host wiring either.
			if let identity {
				if let scrim = style.scrim {
					// a styled scrim names a sheet class, and only the sheet door
					// marks the design-system flag: `.class` would drop it.
					DrawerScrim(target: identity.root, sheetClass: SheetClassText(scrim), ariaHidden: false)
				} else {
					DrawerScrim(target: identity.root)
				}
			}
			Element(.div, panel) {
				if hasHeader {
					Element(.div, Self.classSlot(style.header)) {
						if let title {
							Element(.div, titleBlock) { Text(title) }
						}
						if let close = closeAttributes {
							Element(.button, close) { Text("×") }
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
