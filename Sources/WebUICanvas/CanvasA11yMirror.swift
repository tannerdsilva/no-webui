import WebUIWire

// the canvas accessibility shadow tree (d21).
//
// a canvas has no DOM structure: a screen reader sees one `role="img"` element
// and nothing else, however many rows, cells or paragraphs the display list
// draws. this file is the mirror that fixes that — a parallel, non-visual tree
// built from the *same* model value the renderer encoded, never from a DOM
// read, so the visual surface and the assistive one cannot drift.
//
// the tree is deliberately transport-neutral. ``Node`` is the whole vocabulary;
// ``markup`` serializes it for a server-rendered fallback, ``json`` for the
// runtime flush beside a display frame, and ``flush(_:)`` sends that json
// through the graphics door's `a11y_flush` hostcall. the client shim owns the
// DOM: it creates the mirror container, reconciles the rows/cells, and keeps
// `aria-activedescendant` on the active cell as the canvas scrolls.
//
// two builders consume this type: `GridA11yMirror` (rows × cells) and
// `DocA11yMirror` (blocks × inline runs). both are pure functions of the frame
// or layout they mirror, which is what makes an arithmetic gate possible — the
// gate counts the canvas's visible window and the mirror's nodes, and the two
// numbers are the same number by construction.

// MARK: - CanvasA11yMirror

/// a non-visual mirror of one canvas surface.
public struct CanvasA11yMirror: Sendable, Equatable {

	/// the ARIA role of one mirror node.
	///
	/// the raw values are the strings the client shim writes into `role`, so
	/// they are pinned here rather than derived from declaration order.
	public enum Role: String, Sendable, CaseIterable {
		/// the spreadsheet container (`aria-rowcount` / `aria-colcount`).
		case grid
		/// one data row (`aria-rowindex`).
		case row
		/// one data cell (`aria-colindex`).
		case gridcell
		/// the document container.
		case document
		/// a heading block (`aria-level`).
		case heading
		/// a paragraph block.
		case paragraph
		/// a list container.
		case list
		/// one list item.
		case listItem = "listitem"
		/// a block quote.
		case blockquote
		/// a code block.
		case code
		/// one inline run inside a block: ARIA 1.3's text role, which flattens
		/// the element into one text run and hides nothing interactive, because
		/// an inline run has no children.
		case text
	}

	/// one node of the mirror tree.
	public struct Node: Sendable, Equatable {
		/// the node's role.
		public var role: Role
		/// the node's text content, when it has one.
		public var text: String?
		/// the node's accessible name, when it is not its text.
		public var label: String?
		/// a heading's level (1...6).
		public var level: Int?
		/// a grid row's one-based index.
		public var row: Int?
		/// the grid's addressable row count.
		public var rowCount: Int?
		/// a grid cell's one-based column index.
		public var column: Int?
		/// the grid's addressable column count.
		public var columnCount: Int?
		/// whether this node is the active descendant of its grid.
		public var active: Bool
		/// a stable id suffix, so a re-flush keeps `aria-activedescendant`
		/// pointing at the same cell. `nil` for a node that needs no id.
		public var key: String?
		/// the node's children.
		public var children: [Node]

		public init(
			role: Role,
			text: String? = nil,
			label: String? = nil,
			level: Int? = nil,
			row: Int? = nil,
			rowCount: Int? = nil,
			column: Int? = nil,
			columnCount: Int? = nil,
			active: Bool = false,
			key: String? = nil,
			children: [Node] = []
		) {
			self.role = role
			self.text = text
			self.label = label
			self.level = level
			self.row = row
			self.rowCount = rowCount
			self.column = column
			self.columnCount = columnCount
			self.active = active
			self.key = key
			self.children = children
		}
	}

	/// the tree's root: a `grid` or a `document`.
	public let root: Node

	public init(root: Node) {
		self.root = root
	}

	/// the root's accessible name.
	public var label: String? { root.label }

	/// the key of the active descendant, or `nil` when none is marked.
	public var activeKey: String? {
		var found: String?
		func walk(_ node: Node) {
			if found != nil { return }
			if node.active, let key = node.key { found = key }
			for child in node.children { walk(child) }
		}
		walk(root)
		return found
	}

	// MARK: - markup

	/// the tree as the server-rendered fallback: a visually hidden container
	/// whose ARIA attributes a client that never ran the shim can still read.
	public var markup: String {
		var out = "<div class=\"webui-a11y-mirror\""
		out += " role=\"" + root.role.rawValue + "\""
		out += " aria-hidden=\"false\""
		out += " tabindex=\"0\""
		if let label = root.label { out += " aria-label=\"" + htmlEscape(label) + "\"" }
		if let rows = root.rowCount { out += " aria-rowcount=\"" + String(rows) + "\"" }
		if let columns = root.columnCount { out += " aria-colcount=\"" + String(columns) + "\"" }
		if let key = activeKey { out += " aria-activedescendant=\"webui-a11y-" + htmlEscape(key) + "\"" }
		out += ">"
		for child in root.children { Self.appendMarkup(child, into: &out) }
		out += "</div>"
		return out
	}

	private static func appendMarkup(_ node: Node, into out: inout String) {
		out += "<div class=\"webui-a11y-mirror__node\""
		out += " role=\"" + node.role.rawValue + "\""
		if let key = node.key { out += " id=\"webui-a11y-" + htmlEscape(key) + "\"" }
		if let label = node.label { out += " aria-label=\"" + htmlEscape(label) + "\"" }
		if let level = node.level { out += " aria-level=\"" + String(level) + "\"" }
		if let row = node.row { out += " aria-rowindex=\"" + String(row) + "\"" }
		if let columns = node.columnCount { out += " aria-colcount=\"" + String(columns) + "\"" }
		if let column = node.column { out += " aria-colindex=\"" + String(column) + "\"" }
		if node.role == .gridcell || node.role == .text { out += " tabindex=\"-1\"" }
		out += ">"
		if let text = node.text { out += htmlEscape(text) }
		for child in node.children { appendMarkup(child, into: &out) }
		out += "</div>"
	}

	// MARK: - json

	/// the tree as the runtime flush payload. keys are emitted in a fixed
	/// order and absent values are omitted, so the same tree always produces
	/// the same bytes (the gate compares this payload to a model digest).
	public var json: String {
		Self.appendJSON(root)
	}

	private static func appendJSON(_ node: Node) -> String {
		var fields: [String] = []
		fields.append("\"role\":\"" + node.role.rawValue + "\"")
		if let key = node.key { fields.append("\"key\":" + jsonString(key)) }
		if let text = node.text { fields.append("\"text\":" + jsonString(text)) }
		if let label = node.label { fields.append("\"label\":" + jsonString(label)) }
		if let level = node.level { fields.append("\"level\":" + String(level)) }
		if let row = node.row { fields.append("\"row\":" + String(row)) }
		if let rows = node.rowCount { fields.append("\"rowcount\":" + String(rows)) }
		if let column = node.column { fields.append("\"column\":" + String(column)) }
		if let columns = node.columnCount { fields.append("\"colcount\":" + String(columns)) }
		if node.active { fields.append("\"active\":true") }
		if !node.children.isEmpty {
			var children: [String] = []
			children.reserveCapacity(node.children.count)
			for child in node.children { children.append(appendJSON(child)) }
			fields.append("\"children\":[" + children.joined(separator: ",") + "]")
		}
		return "{" + fields.joined(separator: ",") + "}"
	}

	/// a json string literal. cell text is user data, so every control
	/// character and quote is escaped.
	private static func jsonString(_ string: String) -> String {
		var result = "\""
		for scalar in string.unicodeScalars {
			switch scalar {
			case "\\": result += "\\\\"
			case "\"": result += "\\\""
			case "\n": result += "\\n"
			case "\r": result += "\\r"
			case "\t": result += "\\t"
			default:
				if scalar.value < 0x20 {
					let digits = String(scalar.value, radix: 16)
					result += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
				} else {
					result.unicodeScalars.append(scalar)
				}
			}
		}
		result += "\""
		return result
	}

	// MARK: - the flush

	/// send this tree beside the frame it mirrors.
	///
	/// on wasm this is `webui_gfx.a11y_flush`, one call per painted frame; on a
	/// host build it is the documented no-op, exactly like `DisplayListEncoder.flush`.
	public func flush() {
		let bytes = Array(json.utf8)
		bytes.withUnsafeBytes { raw in
			WebUIGraphics.flushAccessibility(raw.baseAddress, length: raw.count)
		}
	}
}
