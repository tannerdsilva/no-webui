import WebUICanvas
import WebUIWire

// the document editor's accessibility shadow tree (d21).
//
// DocsLite draws its characters on a canvas: the DOM holds the canvas, a caret
// overlay, a hidden textarea and four labels, and a screen reader has no
// heading to jump to and no paragraph to read. this builder projects the
// CRDT's snapshot into the parallel tree that exposes exactly that structure —
// headings with their level, paragraphs, a list of list items, the quote and
// the code block — plus one `text` run per inline mark run, so a bold phrase
// is a text run inside its paragraph rather than an unbroken string.
//
// the projection is a pure function of the same snapshot the layout was
// computed from, so a keystroke that changes the document changes both the
// display list and the mirror in the same paint.

// MARK: - DocA11yMirror

/// the document consumer that mirrors a rich-text snapshot.
public enum DocA11yMirror {

	/// the mirror of one document.
	///
	/// - Parameters:
	///   - snapshot: the document's observable state, the same value the
	///     editor's layout was computed from.
	///   - label: the document's accessible name.
	///   - token: the document's typed identity. when given, the root's id is
	///     its `domID` and every block and inline run derives a token from it,
	///     so a re-flush after a remote step names the same nodes.
	public static func mirror(_ snapshot: DocumentSnapshot, label: String = "Document", token: IDToken? = nil) -> CanvasA11yMirror {
		var blocks: [CanvasA11yMirror.Node] = []
		blocks.reserveCapacity(snapshot.blocks.count)
		var pendingList: [CanvasA11yMirror.Node] = []

		func flushList() {
			guard !pendingList.isEmpty else { return }
			blocks.append(CanvasA11yMirror.Node(role: .list, children: pendingList))
			pendingList = []
		}

		for (index, block) in snapshot.blocks.enumerated() {
			let blockToken = token?.child(index)
			var runs: [CanvasA11yMirror.Node] = []
			runs.reserveCapacity(block.runs.count)
			for run in block.runs where !run.text.isEmpty {
				runs.append(CanvasA11yMirror.Node(
					role: .text,
					text: run.text,
					key: "b\(index)r\(runs.count)",
					token: blockToken?.child(runs.count)
				))
			}
			switch block.kind {
				case .listItem:
					pendingList.append(CanvasA11yMirror.Node(
						role: .listItem,
						key: "b\(index)",
						token: blockToken,
						children: runs
					))
					continue
				case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
					flushList()
					blocks.append(CanvasA11yMirror.Node(
						role: .heading,
						level: headingLevel(block.kind),
						key: "b\(index)",
						token: blockToken,
						children: runs
					))
				case .paragraph:
					flushList()
					blocks.append(CanvasA11yMirror.Node(
						role: .paragraph,
						key: "b\(index)",
						token: blockToken,
						children: runs
					))
				case .quote:
					flushList()
					blocks.append(CanvasA11yMirror.Node(
						role: .blockquote,
						key: "b\(index)",
						token: blockToken,
						children: runs
					))
				case .code:
					flushList()
					blocks.append(CanvasA11yMirror.Node(
						role: .code,
						key: "b\(index)",
						token: blockToken,
						children: runs
					))
			}
		}
		flushList()

		let root = CanvasA11yMirror.Node(role: .document, label: label, children: blocks)
		return CanvasA11yMirror(root: root, token: token)
	}

	/// build the mirror and flush it beside the display list the painter sent.
	public static func flush(_ snapshot: DocumentSnapshot, label: String = "Document", token: IDToken? = nil) {
		mirror(snapshot, label: label, token: token).flush()
	}

	/// the heading level a block kind denotes.
	public static func headingLevel(_ kind: BlockKind) -> Int {
		switch kind {
			case .heading1: return 1
			case .heading2: return 2
			case .heading3: return 3
			case .heading4: return 4
			case .heading5: return 5
			case .heading6: return 6
			default: return 1
		}
	}
}
