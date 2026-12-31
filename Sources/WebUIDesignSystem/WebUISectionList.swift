import WebUI

// MARK: - WebUISectionList
/// a titled section of rows with an empty sentence: the pairing a page's
/// "Upcoming" / "Recent" blocks need without hand-rolling the `if items.isEmpty`
/// branch at every call site.
///
/// the empty sentence renders **iff** `items` is empty; with rows the section
/// renders the sheet's `list` / `list__item` family and never the sentence.
/// every class is one the sheet already declares (`stack`, `card__title`,
/// `list`, `list__item`, `empty-state__message`).
public struct WebUISectionList<Item: Sendable>: View {
	/// the section's heading; `nil` renders no heading.
	public let title: String?
	/// the heading rank; `nil` uses `.h2`.
	public let headingLevel: HeadingLevel?
	public let items: [Item]
	/// the sentence shown in place of the rows when `items` is empty.
	public let empty: String
	public let id: String?
	/// one row's content, built inside the sheet's `list__item`.
	public let row: @Sendable (Item) -> ViewNode

	public init(
		_ title: String? = nil,
		headingLevel: HeadingLevel? = nil,
		items: [Item],
		empty: String = "Nothing here yet.",
		id: String? = nil,
		@ViewBuilder row: @escaping @Sendable (Item) -> ViewNode
	) {
		self.title = title
		self.headingLevel = headingLevel
		self.items = items
		self.empty = empty
		self.id = id
		self.row = row
	}

	public var body: some View {
		var attributes: [ElementAttribute] = [.sheetClass(SheetClass.stack)]
		if let id { attributes.append(.id(id)) }
		return Element(.section, attributes) {
			if let title {
				Heading(title, level: headingLevel ?? .h2, class: ClassName(SheetClass.cardTitle.css))
			}
			if items.isEmpty {
				Element(.p, [.sheetClass(SheetClass.emptyStateMessage)]) { Text(empty) }
			} else {
				Element(.ul, [.sheetClass(SheetClass.list)]) {
					for item in items {
						Element(.li, [.sheetClass(SheetClass.listItem)]) { row(item) }
					}
				}
			}
		}
	}
}
