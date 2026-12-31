import WebUI

// MARK: - FilterFacet
/// one facet of a ``FacetFilterBar``: the key its select posts under, the
/// label a chip reads, the options the select offers, and the active
/// selection(s).
///
/// the facet derives its active chips itself, so a page never has to
/// re-spell `"Status: Open"` — the bar reads `activeChips` off the same
/// `FilterFacet` values it renders the selects from.
public struct FilterFacet: Sendable, Hashable {
	/// one selectable option of a facet.
	public struct Option: Sendable, Hashable {
		public let value: String
		public let label: String

		public init(_ value: String, label: String? = nil) {
			self.value = value
			self.label = label ?? value
		}
	}

	/// the facet's stable key: the select's `name` and its id suffix.
	public let key: String
	/// the human label, e.g. "Status".
	public let label: String
	public let options: [Option]
	/// the active option values; empty means the facet is not narrowing.
	public let selected: [String]
	/// the leading option's label; an empty string omits the any option.
	public let anyLabel: String

	public init(
		_ key: String,
		label: String,
		options: [Option] = [],
		selected: [String] = [],
		anyLabel: String = "Any"
	) {
		self.key = key
		self.label = label
		self.options = options
		self.selected = selected
		self.anyLabel = anyLabel
	}

	/// the single-select convenience door: one active value (or none).
	public init(
		_ key: String,
		label: String,
		options: [Option] = [],
		selected: String?,
		anyLabel: String = "Any"
	) {
		self.init(key, label: label, options: options, selected: selected.map { [$0] } ?? [], anyLabel: anyLabel)
	}

	/// whether this facet is narrowing the result set.
	public var isActive: Bool { !selected.isEmpty }

	/// the active chips this facet derives, one per selected value:
	/// `"Status: Open"`. the selected option's label is used when the option
	/// list names the value, and the raw value otherwise, so an unknown
	/// selection is still readable rather than dropped.
	public var activeChips: [String] {
		selected.map { value in
			let text = options.first(where: { $0.value == value })?.label ?? value
			return label + ": " + text
		}
	}
}

// MARK: - FacetFilterBar
/// a server-rendered facet filter bar: one labelled `select` per facet,
/// derived active chips for the facets that narrow, and a one-tap clear
/// button while any facet is active. every class is one the sheet already
/// declares (`stack`, `field`, `field__label`, `select`, `row`, `row--wrap`,
/// `chip`, `chip--sm`, `chip--filter`, `chip--filter-active`, `chip__label`,
/// `button`, `button--ghost`, `button--sm`).
///
/// the bar's identity roots every control it renders: a facet select spells
/// `{id}-{key}` and the clear button `{id}-clear`, so the element id, the
/// routing id and the handler registration come from one declaration.
public struct FacetFilterBar: View {
	/// a facet select changed: `(me, facetKey, newValue)`. the receiver
	/// decides the next filter state; `nil` renders the selects statically.
	public typealias ChangeHandler = @Sendable (ElementRef, String, String) async throws -> HandlerOutcome

	public let facets: [FilterFacet]
	public let id: String?
	/// the group's accessible name.
	public let label: String
	/// the active chip strip's accessible name.
	public let activeLabel: String
	/// the clear button's label and accessible name.
	public let clearLabel: String
	public let onChange: ChangeHandler?
	public let onClear: OutcomeHandler?
	/// the structural identity a typed door named; `nil` reads `id`.
	private let identity: ExtrasIdentity?

	public init(
		facets: [FilterFacet],
		id: String? = nil,
		label: String = "Filters",
		activeLabel: String = "Active filters",
		clearLabel: String = "Clear filters",
		onChange: ChangeHandler? = nil,
		onClear: OutcomeHandler? = nil
	) {
		self.init(
			facets: facets, id: id, identity: nil, label: label,
			activeLabel: activeLabel, clearLabel: clearLabel,
			onChange: onChange, onClear: onClear
		)
	}

	/// the typed door: the declared target's spelling roots every child id.
	public init(
		facets: [FilterFacet],
		id: some DOMTarget,
		label: String = "Filters",
		activeLabel: String = "Active filters",
		clearLabel: String = "Clear filters",
		onChange: ChangeHandler? = nil,
		onClear: OutcomeHandler? = nil
	) {
		self.init(
			facets: facets, id: id.idToken, identity: .token(id.token), label: label,
			activeLabel: activeLabel, clearLabel: clearLabel,
			onChange: onChange, onClear: onClear
		)
	}

	/// the declaration-site twin of the typed door.
	public init(
		facets: [FilterFacet],
		id: ElementID,
		label: String = "Filters",
		activeLabel: String = "Active filters",
		clearLabel: String = "Clear filters",
		onChange: ChangeHandler? = nil,
		onClear: OutcomeHandler? = nil
	) {
		self.init(
			facets: facets, id: id.domID, identity: .token(id.token), label: label,
			activeLabel: activeLabel, clearLabel: clearLabel,
			onChange: onChange, onClear: onClear
		)
	}

	private init(
		facets: [FilterFacet],
		id: String?,
		identity: ExtrasIdentity?,
		label: String,
		activeLabel: String,
		clearLabel: String,
		onChange: ChangeHandler?,
		onClear: OutcomeHandler?
	) {
		self.facets = facets
		self.id = id
		self.identity = identity
		self.label = label
		self.activeLabel = activeLabel
		self.clearLabel = clearLabel
		self.onChange = onChange
		self.onClear = onClear
	}

	public var body: some View {
		// a handler without a caller id mints a structural root, so the
		// selects route under a declaration-site token rather than a literal.
		let root = identity ?? ExtrasIdentity.root(id, wired: onChange != nil || onClear != nil)
		let rootID = root?.spelling
		let me = ElementRef.stable(rootID ?? "webui-facet-filter-bar")

		var rootAttributes: [ElementAttribute] = [
			.sheetClass(SheetClass.stack),
			.sheetClass(SheetClass.stack2),
			.role(.group),
			.aria([.label(label)]),
		]
		if let rootID { rootAttributes.append(.id(rootID)) }

		var nodes: [ViewNode] = []

		// one labelled select per facet
		for facet in facets {
			let controlID = rootID.map { $0 + "-" + facet.key }
			var selectAttributes: [ElementAttribute] = [
				.sheetClass(SheetClass.select),
				.name(facet.key),
			]
			if let controlID {
				selectAttributes.append(.id(controlID))
				if let onChange {
					let key = facet.key
					selectAttributes.append(contentsOf: wiredControlAttributeList(id: controlID, event: .change, outcome: { event in
						try await onChange(me, key, event.value ?? "")
					}))
				}
			}

			var options: [ViewNode] = []
			if !facet.anyLabel.isEmpty {
				var attributes: [ElementAttribute] = [.value("")]
				if facet.selected.isEmpty { attributes.append(.flag(.selected)) }
				options.append(Element(.option, attributes) { Text(facet.anyLabel) }.viewNode)
			}
			for option in facet.options {
				var attributes: [ElementAttribute] = [.value(option.value)]
				if facet.selected.contains(option.value) { attributes.append(.flag(.selected)) }
				options.append(Element(.option, attributes) { Text(option.label) }.viewNode)
			}

			nodes.append(Element(.label, [.sheetClass(SheetClass.field)]) {
				Element(.span, [.sheetClass(SheetClass.fieldLabel)]) { Text(facet.label) }
				Element(.select, selectAttributes) { .group(options) }
			}.viewNode)
		}

		// the derived active chips and their one-tap clear
		let chips = facets.flatMap(\.activeChips)
		if !chips.isEmpty {
			var strip: [ViewNode] = chips.map { text in
				Element(.span, [
					.sheetClass(SheetClass.chip),
					.sheetClass(SheetClass.chipSm),
					.sheetClass(SheetClass.chipFilter),
					.sheetClass(SheetClass.chipFilterActive),
				]) {
					Element(.span, [.sheetClass(SheetClass.chipLabel)]) { Text(text) }
				}.viewNode
			}
			var clearAttributes: [ElementAttribute] = [
				.type("button"),
				.class(ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css + " " + SheetClass.buttonSm.css)),
			]
			let clearID = rootID.map { $0 + "-clear" }
			if let clearID {
				clearAttributes.append(.id(clearID))
				clearAttributes.append(contentsOf: wiredControlAttributeList(id: clearID, event: .click, outcome: onClear))
			}
			clearAttributes.append(.aria([.label(clearLabel)]))
			strip.append(Element(.button, clearAttributes) { Text(clearLabel) }.viewNode)

			nodes.append(Element(.div, [
				.sheetClass(SheetClass.row),
				.sheetClass(SheetClass.rowWrap),
				.role(.group),
				.aria([.label(activeLabel)]),
			]) {
				.group(strip)
			}.viewNode)
		}

		return Element(.div, rootAttributes) {
			.group(nodes)
		}
	}
}
