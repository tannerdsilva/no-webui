// the headless modal shell.
//
// `Dialog` composes the two elements every modal needs and nothing else: an
// overlay that owns the placement id, and a card that owns the dialog role,
// the aria contract and the engine's focus marker. zero css opinion — the
// caller names the overlay and card classes (or none), and renders its own
// title and body inside `content`.
//
// the emit order is fixed because a class-based modal reads it: the overlay is
// `class` then `id`; the card is `class`, `role`, the aria bag, then
// `data-focus-into`. `data-focus-into` sits on the card, not the overlay,
// because the card is the region being focused into: the engine looks up the
// named id inside it and falls back to the element carrying the marker.

/// the headless modal shell: an overlay that owns the placement id and a card that owns the dialog role, the aria contract and the focus marker.
public struct Dialog: ArenaBackedView {
	private let id: String?
	private let titleID: String
	private let overlayClass: ClassName?
	private let cardClass: ClassName?
	private let initialFocusID: String?
	private let content: ViewNode

	public init(
		id: String? = "modal-overlay",
		titleID: String,
		overlayClass: ClassName? = nil,
		cardClass: ClassName? = nil,
		initialFocusID: String? = nil,
		@ElementBuilder content: () -> ViewNode
	) {
		self.id = id
		self.titleID = titleID
		self.overlayClass = overlayClass
		self.cardClass = cardClass
		self.initialFocusID = initialFocusID
		self.content = content()
	}

	public var viewNode: ViewNode {
		var overlay: [ElementAttribute] = []
		if let overlayClass { overlay.append(.class(overlayClass)) }
		// `nil` is "no placement id at all": a styled modal whose caller named
		// no id and wired no dismissal ships no id, rather than the default one.
		if let id { overlay.append(.id(id)) }

		var card: [ElementAttribute] = []
		if let cardClass { card.append(.class(cardClass)) }
		card.append(.role(.dialog))
		card.append(.aria([.modal(.yes), .labelledby(titleID)]))
		if let initialFocusID { card.append(.behavior(FocusInto(id: initialFocusID))) }

		return .element(
			tag: .div,
			attributes: overlay,
			children: .element(tag: .div, attributes: card, children: content)
		)
	}
}
