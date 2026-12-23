// the headless popover root.
//
// `Popover` is the element a layer opens into and nothing else: zero css
// opinion, no trigger, no scrim, no positioning. the caller renders the
// trigger outside the root and names a class (or none) for its own sheet to
// position the panel with.
//
// the panel is a native popover: the root carries the `popover` attribute
// (`auto`), so the browser owns the top layer, light dismiss and Escape, and a
// trigger elsewhere on the page opens it with `popovertarget="<root-id>"`.
//
// `openSerial` is `nil` when closed. the server-open state is the bare
// `data-popover` marker (`NativePrimitiveHook.popoverSync`) the boot bridge
// reads: present = open, and the bridge calls `showPopover()` on boot and after
// every patch; absent = closed, and the browser hides the panel. the serial is
// the caller's own re-open signal (the API door is unchanged); it is not
// emitted on the wire — the native popover state is presence.
//
// `focusReturn` names the id focus goes back to when the layer closes. `nil`
// ships no marker at all and `""` is `FocusReturn`'s region-self marker: the
// two are different statements, so the parameter is optional rather than
// defaulted to the empty string.
//
// `placement` is the declared anchor placement (``AnchorPlacement``): when it
// is present the layer is an anchored overlay — the placement is declared as
// `data-anchor` and resolved against `anchorID`. `nil` keeps the pre-anchor
// bytes: a layer that a page positions with its own css.
//
// `anchorID` names the element the placement resolves against. `nil` leaves the
// anchor to the engine — the trigger that toggled the layer — which is the
// shape a caller's own trigger takes.
//
// the emit order is fixed because a class-based panel reads it: `class`, `id`,
// `popover`, `data-popover` (only while open), `data-anchor`, `data-anchor-to`,
// `data-focus-return`.
//
// the typed doors take the layer's own identity as a `DOMTarget` or a
// declaration-site `ElementID`, and `focusReturn` as the typed `FocusReturn`
// the marker serializes — so the id the layer renders and the id focus returns
// to are both declarations rather than strings. the door keyed on `focusReturn`
// alone mints the layer's own root with an internal `ElementID()`: a caller that
// only has the trigger's identity still gets an addressable root and a matching
// return marker from one symbol.

/// the native popover panel a layer opens into — no trigger, no scrim, no positioning; the server-open state is the `data-popover` marker.
public struct Popover: ArenaBackedView {
	private let id: ElementAttribute?
	private let `class`: ClassName?
	private let openSerial: Int?
	private let focusReturn: FocusReturn?
	private let placement: AnchorPlacement?
	private let anchorID: String?
	private let content: ViewNode

	public init(
		id: String? = nil,
		class: ClassName? = nil,
		openSerial: Int?,
		focusReturn: String? = nil,
		placement: AnchorPlacement? = nil,
		anchorID: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id.map { ElementAttribute.id($0) }
		self.class = `class`
		self.openSerial = openSerial
		self.focusReturn = focusReturn.map { FocusReturn(id: $0) }
		self.placement = placement
		self.anchorID = anchorID
		self.content = content()
	}

	/// the typed door: a dom target names the layer's root.
	public init(
		root: some DOMTarget,
		class: ClassName? = nil,
		openSerial: Int?,
		focusReturn: FocusReturn? = nil,
		placement: AnchorPlacement? = nil,
		anchorID: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			class: `class`,
			openSerial: openSerial,
			focusReturn: focusReturn,
			placement: placement,
			anchorID: anchorID,
			content: content()
		)
	}

	/// the typed door for a root named by a declaration site: the id folds into
	/// the render scope, so two instances of one layer are two ids.
	public init(
		root: ElementID,
		class: ClassName? = nil,
		openSerial: Int?,
		focusReturn: FocusReturn? = nil,
		placement: AnchorPlacement? = nil,
		anchorID: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			class: `class`,
			openSerial: openSerial,
			focusReturn: focusReturn,
			placement: placement,
			anchorID: anchorID,
			content: content()
		)
	}

	/// the reverse door: the trigger is the symbol, and the layer's own root is
	/// minted here with an internal `ElementID()`.
	///
	/// the root is one declaration site, so a page that opens two such layers
	/// names each root (`root:`) instead.
	public init(
		focusReturn: some DOMTarget,
		class: ClassName? = nil,
		openSerial: Int?,
		placement: AnchorPlacement? = nil,
		anchorID: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(ElementID()),
			class: `class`,
			openSerial: openSerial,
			focusReturn: FocusReturn(id: focusReturn),
			placement: placement,
			anchorID: anchorID,
			content: content()
		)
	}

	private init(
		id: ElementAttribute?,
		class: ClassName?,
		openSerial: Int?,
		focusReturn: FocusReturn?,
		placement: AnchorPlacement?,
		anchorID: String?,
		content: ViewNode
	) {
		self.id = id
		self.class = `class`
		self.openSerial = openSerial
		self.focusReturn = focusReturn
		self.placement = placement
		self.anchorID = anchorID
		self.content = content
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(id) }
		// the panel is a native popover; `data-popover` is the server-open
		// marker the boot bridge maps onto showPopover().
		attributes.append(NativePrimitiveAttributes.popover().elementAttribute)
		if openSerial != nil { attributes.append(NativePrimitiveAttributes.popoverSync().elementAttribute) }
		if let placement { attributes.append(.behavior(placement)) }
		if let anchorID { attributes.append(.data(name: "anchor-to", value: anchorID)) }
		if let focusReturn { attributes.append(.behavior(focusReturn)) }

		return .element(tag: .div, attributes: attributes, children: content)
	}
}
