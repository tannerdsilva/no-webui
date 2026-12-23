import Logging

// the headless modal shell.
//
// `Dialog` composes the two elements every modal needs and nothing else: an
// overlay that owns the placement id, and a card that owns the dialog role,
// the aria contract and the focus marker. zero css opinion — the
// caller names the overlay and card classes (or none), and renders its own
// title and body inside `content`.
//
// it is a markup-only shell: the native modal driver (escape, backdrop, focus
// containment, focus return, the inert background) belongs to a native
// `<dialog data-dialog>`, and the hand-rolled `.modal-overlay` trap it once
// leaned on retired with the a11y core block. the shell renders the same
// bytes it always did; a dialog whose overlay class names `modal-overlay` logs
// one unconditional warning pointing at the native doors (``WebUILightbox``
// with `modal: true`, or a `<dialog data-dialog>` of the caller's own).
//
// the emit order is fixed because a class-based modal reads it: the overlay is
// `class` then `id`; the card is `class`, `role`, the aria bag, then
// `data-focus-into`. `data-focus-into` sits on the card, not the overlay,
// because the card is the region being focused into: the engine looks up the
// named id inside it and falls back to the element carrying the marker.
//
// two families of door share the bytes above. the string door takes the title
// id verbatim, which is what a styled modal has always passed. the typed doors
// take a `DOMTarget` or a declaration-site `ElementID` for the overlay and
// derive the title identity from it (``Dialog/Title``), handing that identity to
// the content closure: the card's `aria-labelledby` and the heading the caller
// renders name one symbol, so the two cannot drift. the overlay-less door mints
// its title pair with an internal `ElementID()` for a styled modal that ships no
// placement id at all.

/// the headless modal shell: an overlay that owns the placement id and a card that owns the dialog role, the aria contract and the focus marker. markup-only — a `modal-overlay` dialog logs a warning; use ``WebUILightbox`` with `modal: true` or a native `<dialog data-dialog>` for escape, focus containment and focus return.
public struct Dialog: ArenaBackedView {
	/// the title identity a typed dialog derives from its overlay's symbol.
	///
	/// the token is the overlay's token folded under a `dialog.title` label, so
	/// two dialogs on one page are two title ids even though they share one
	/// declaration, and the id a heading renders is the id the card's
	/// `aria-labelledby` names — in every render scope, because the derived
	/// target is absolute while the overlay's own id may fold.
	public struct Title: DOMTarget, Sendable, Hashable {
		/// the token this title was derived from.
		public let root: IDToken

		/// the title heading's 8-byte identity.
		public var token: IDToken { root.child("dialog.title") }

		/// derive a title from a token.
		public init(root: IDToken) { self.root = root }

		/// derive a title from the dialog's target.
		public init(root: some DOMTarget) { self.init(root: root.token) }

		/// derive a title from the dialog's declaration site.
		public init(root: ElementID) { self.init(root: root.token) }
	}

	private let id: ElementAttribute?
	private let titleLink: Aria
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
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id.map { ElementAttribute.id($0) }
		self.titleLink = .labelledby(titleID)
		self.overlayClass = overlayClass
		self.cardClass = cardClass
		self.initialFocusID = initialFocusID
		self.content = content()
		Self.warnIfModalOverlay(overlayClass, id: id)
	}

	/// the typed door: a dom target names the overlay, and the title identity is
	/// derived from it for the content closure and the card's `aria-labelledby`.
	public init(
		id: some DOMTarget,
		overlayClass: ClassName? = nil,
		cardClass: ClassName? = nil,
		initialFocusID: String? = nil,
		@ViewBuilder content: (Title) -> ViewNode
	) {
		self.init(
			title: Title(root: id),
			id: ElementAttribute.id(id),
			diagnosticID: id.idToken,
			overlayClass: overlayClass,
			cardClass: cardClass,
			initialFocusID: initialFocusID,
			content: content
		)
	}

	/// the typed door for an overlay named by a declaration site: the overlay id
	/// folds into the render scope, and the derived title keeps the pair together
	/// in every scope.
	public init(
		id: ElementID,
		overlayClass: ClassName? = nil,
		cardClass: ClassName? = nil,
		initialFocusID: String? = nil,
		@ViewBuilder content: (Title) -> ViewNode
	) {
		self.init(
			title: Title(root: id),
			id: ElementAttribute.id(id),
			diagnosticID: id.domID,
			overlayClass: overlayClass,
			cardClass: cardClass,
			initialFocusID: initialFocusID,
			content: content
		)
	}

	/// the auto-minted door: no caller symbol at all.
	///
	/// the overlay ships no `id` — the shape a styled modal takes when it named
	/// no id and wired no dismissal — and the title pair is minted here, so the
	/// heading and the card's `aria-labelledby` still name one identity.
	public init(
		overlayClass: ClassName? = nil,
		cardClass: ClassName? = nil,
		initialFocusID: String? = nil,
		@ViewBuilder content: (Title) -> ViewNode
	) {
		self.init(
			title: Title(root: ElementID()),
			id: nil,
			diagnosticID: nil,
			overlayClass: overlayClass,
			cardClass: cardClass,
			initialFocusID: initialFocusID,
			content: content
		)
	}

	/// the one funnel: the title identity is settled once, and `content` receives
	/// the same value the card's `aria-labelledby` names.
	private init(
		title: Title,
		id: ElementAttribute?,
		diagnosticID: String?,
		overlayClass: ClassName?,
		cardClass: ClassName?,
		initialFocusID: String?,
		@ViewBuilder content: (Title) -> ViewNode
	) {
		self.id = id
		self.titleLink = .labelledby(title)
		self.overlayClass = overlayClass
		self.cardClass = cardClass
		self.initialFocusID = initialFocusID
		self.content = content(title)
		Self.warnIfModalOverlay(overlayClass, id: diagnosticID)
	}

	/// the unconditional warning a `modal-overlay` shell emits: the hand-rolled
	/// modal trap retired with the a11y core block, so the shell is markup-only
	/// and nothing supplies escape, focus containment or focus return for it.
	private static func warnIfModalOverlay(_ overlayClass: ClassName?, id: String?) {
		guard let overlayClass,
			overlayClass.value.split(separator: " ").contains("modal-overlay") else { return }
		Logger(label: "webui.dialog").warning(
			"Dialog(id: \(id ?? "none")) renders the markup-only `.modal-overlay` shell: escape, focus containment and focus return retired with the a11y core block. use WebUILightbox(modal: true) or a native <dialog data-dialog>, which the dialog bridge promotes with showModal()"
		)
	}

	public var viewNode: ViewNode {
		var overlay: [ElementAttribute] = []
		if let overlayClass { overlay.append(.class(overlayClass)) }
		// `nil` is "no placement id at all": a styled modal whose caller named
		// no id and wired no dismissal ships no id, rather than the default one.
		if let id { overlay.append(id) }

		var card: [ElementAttribute] = []
		if let cardClass { card.append(.class(cardClass)) }
		card.append(.role(.dialog))
		card.append(.aria([.modal(.yes), titleLink]))
		if let initialFocusID { card.append(.behavior(FocusInto(id: initialFocusID))) }

		return .element(
			tag: .div,
			attributes: overlay,
			children: .element(tag: .div, attributes: card, children: content)
		)
	}
}
