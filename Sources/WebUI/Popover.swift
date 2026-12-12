// the headless popover root.
//
// `Popover` is the element a layer opens into and nothing else: zero css
// opinion, no trigger, no scrim, no positioning. the caller renders the
// trigger outside the root and names a class (or none) for its own sheet to
// position the panel with.
//
// `openSerial` is `nil` when closed. absence is the closed state, because the
// engine gates every dismissible layer on `data-open`'s presence; an open root
// spells the serial rather than a bare marker, because the engine's dismiss
// watcher observes the attribute — a changed value re-fires the open pass on a
// re-open, while an identical re-render stays quiet.
//
// `focusReturn` names the id focus goes back to when the layer closes. `nil`
// ships no marker at all and `""` is `FocusReturn`'s region-self marker: the
// two are different statements, so the parameter is optional rather than
// defaulted to the empty string.
//
// `placement` is the declared anchor placement (``AnchorPlacement``): when it
// is present the layer is a client-resolved overlay — the engine promotes it to
// the top layer, positions it against `anchorID` (or the trigger that opened
// it), and re-resolves it on scroll/resize. `nil` keeps the pre-anchor bytes: a
// layer that a page positions with its own css.
//
// `anchorID` names the element the placement resolves against. `nil` leaves the
// anchor to the engine — the trigger that toggled the layer — which is the
// shape a caller's own trigger takes.
//
// the emit order is fixed because a class-based panel reads it: `class`, `id`,
// `data-open`, `data-anchor`, `data-anchor-to`, `data-focus-return`, then the
// dismiss marker — which only an OPEN layer carries. a closed root that carried
// `data-dismiss` would register as a dismiss surface, close on any click inside
// it, and answer an ancestor layer's dismiss instead of its own.
//
// the typed doors take the layer's own identity as a `DOMTarget` or a
// declaration-site `ElementID`, and `focusReturn` as the typed `FocusReturn`
// the marker serializes — so the id the layer renders and the id focus returns
// to are both declarations rather than strings. the door keyed on `focusReturn`
// alone mints the layer's own root with an internal `ElementID()`: a caller that
// only has the trigger's identity still gets an addressable root and a matching
// return marker from one symbol.

/// the layer a popover opens into — no trigger, no scrim, no positioning; open state is the `data-open` serial.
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
		if let openSerial { attributes.append(.data(name: "open", value: String(openSerial))) }
		if let placement { attributes.append(.behavior(placement)) }
		if let anchorID { attributes.append(.data(name: "anchor-to", value: anchorID)) }
		if let focusReturn { attributes.append(.behavior(focusReturn)) }
		// only an open layer is dismissible — see the emit-order note above.
		if openSerial != nil { attributes.append(.behavior(DismissStack())) }

		return .element(tag: .div, attributes: attributes, children: content)
	}
}
