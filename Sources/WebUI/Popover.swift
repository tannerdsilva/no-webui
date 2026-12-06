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

/// the layer a popover opens into — no trigger, no scrim, no positioning; open state is the `data-open` serial.
public struct Popover: ArenaBackedView {
	private let id: String?
	private let `class`: ClassName?
	private let openSerial: Int?
	private let focusReturn: String?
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
		@ElementBuilder content: () -> ViewNode
	) {
		self.id = id
		self.class = `class`
		self.openSerial = openSerial
		self.focusReturn = focusReturn
		self.placement = placement
		self.anchorID = anchorID
		self.content = content()
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(.id(id)) }
		if let openSerial { attributes.append(.data(name: "open", value: String(openSerial))) }
		if let placement { attributes.append(.behavior(placement)) }
		if let anchorID { attributes.append(.data(name: "anchor-to", value: anchorID)) }
		if let focusReturn { attributes.append(.behavior(FocusReturn(id: focusReturn))) }
		// only an open layer is dismissible — see the emit-order note above.
		if openSerial != nil { attributes.append(.behavior(DismissStack())) }

		return .element(tag: .div, attributes: attributes, children: content)
	}
}
