import WebUIWire

// DocsLite: the d16 proof document.
//
// a real document — a heading, prose with inline marks, a list, a quote and a
// code block — edited through the textarea-proxy shim on top of the d15 model.
// the text exists only in the CRDT and in the canvas's display list; the DOM
// holds one canvas, one caret overlay, one hidden textarea and four labels.
//
// the seed lives in the library, not in the island, for the same reason
// SheetsLite's does: the server-rendered fallback and the mounted artifact must
// be the same document, and a test can seed the same document without a browser.

// MARK: - DocsLite

/// the proof document's seed and chrome.
public enum DocsLite {

	/// the island's capability name and asset alias stem.
	public static let islandName = "docs"

	/// the seed's clock epoch: fixed, so every replica seeds byte-identically.
	public static let seedEpoch: UInt64 = 1_780_000_000

	/// the seed's peer identity.
	public static let seedPeer: UInt32 = 1

	/// one seeded block: a kind and its runs.
	public struct SeedBlock: Sendable {
		public let kind: BlockKind
		public let runs: [PasteRun]
		public init(kind: BlockKind, runs: [PasteRun]) {
			self.kind = kind
			self.runs = runs
		}
	}

	/// the seed, in document order.
	public static let seedBlocks: [SeedBlock] = [
		SeedBlock(kind: .heading1, runs: [PasteRun(text: "DocsLite")]),
		SeedBlock(kind: .paragraph, runs: [PasteRun(
			text: "A document editor over the D15 rich-text model: real paragraphs, inline marks, and a caret the canvas draws."
		)]),
		SeedBlock(kind: .paragraph, runs: [
			PasteRun(text: "Typing "),
			PasteRun(text: "never round-trips", marks: [.bold]),
			PasteRun(text: " to the server; "),
			PasteRun(text: "DocStep", marks: [.bold, .italic]),
			PasteRun(text: " commits batch."),
		]),
		SeedBlock(kind: .heading2, runs: [PasteRun(text: "What ships")]),
		SeedBlock(kind: .listItem, runs: [PasteRun(text: "Block split and merge, one undo step each")]),
		SeedBlock(kind: .listItem, runs: [PasteRun(text: "Bold, italic and underline over a range")]),
		SeedBlock(kind: .listItem, runs: [PasteRun(text: "Paste through the normalizer: zero attributes copied")]),
		SeedBlock(kind: .quote, runs: [PasteRun(text: "The IME surface is a hidden textarea — never contenteditable.")]),
		SeedBlock(kind: .code, runs: [PasteRun(text: "swift test --filter DocsEditorTests")]),
		SeedBlock(kind: .paragraph, runs: [PasteRun(
			text: "Type here. Shift and the arrows select; ⌘B, ⌘I and ⌘U mark; ⌘Z and ⇧⌘Z undo and redo."
		)]),
	]

	/// build a fresh seeded document.
	///
	/// every block is authored through the same public API an editor uses, so
	/// the seed is an ordinary step log — not a fixture only the tests can make.
	public static func seedDocument() -> RichTextDocument {
		var document = RichTextDocument()
		var clock = HLC(epochSeconds: seedEpoch, counter: 0, peerID: seedPeer)
		for block in seedBlocks {
			guard document.insertBlock(kind: block.kind, at: document.blockCount, clock: &clock) != nil else {
				continue
			}
			guard let id = document.blockIDs.last else { continue }
			var offset = 0
			for run in block.runs {
				_ = document.insertText(run.text, into: id, at: offset, marks: run.marks, clock: &clock)
				offset += run.text.count
			}
		}
		return document
	}

	// MARK: - the document

	/// the region body: a toolbar, the canvas, the caret overlay, the hidden
	/// input proxy and the status line.
	///
	/// six elements plus the two labels. the document's characters exist only
	/// in the CRDT; the canvas's display list is a projection of it.
	public static func body(_ input: String) -> ViewNode {
		let config = DocsLiteConfig.decode(input)
		return Div(class: "doc") {
			Div(class: "doc__bar") {
				Element(.span, [.class(ClassName("doc__title"))]) { Text(config.title) }
				Element(.span, [
					.class(ClassName("doc__meta")),
					.custom(name: "data-doc-meta", value: ""),
				]) { Text("—") }
				Element(.span, [
					.class(ClassName("doc__state")),
					.custom(name: "data-doc-status", value: "ready"),
				]) { Text("ready") }
			}
			Element(.div, [
				.class(ClassName("doc__surface")),
				.custom(name: "data-webui-editor", value: islandName),
			]) {
				Element(.canvas, [
					.class(ClassName("doc__canvas")),
					.data(name: "webui-gfx", value: "doc"),
					.custom(name: "data-gfx-island", value: islandName),
					.custom(name: "data-doc-canvas", value: ""),
					.role(.img),
					.aria([.label("DocsLite editor, one document")]),
				])
				Element(.canvas, [
					.class(ClassName("doc__overlay")),
					.custom(name: "data-doc-overlay", value: ""),
				])
				Element(.textarea, [
					.class(ClassName("doc__proxy")),
					.custom(name: "data-doc-proxy", value: ""),
					.custom(name: "autocapitalize", value: "off"),
					.custom(name: "autocorrect", value: "off"),
					.custom(name: "autocomplete", value: "off"),
					.custom(name: "spellcheck", value: "false"),
					.aria([.label("DocsLite hidden input proxy")]),
				]) { Text("") }
			}
			Div(class: "doc__status") {
				Element(.span, [
					.class(ClassName("doc__stat")),
					.custom(name: "data-doc-caret", value: "0:0"),
				]) { Text("0:0") }
				Element(.span, [
					.class(ClassName("doc__stat")),
					.custom(name: "data-doc-words", value: "0"),
				]) { Text("0 words") }
				Element(.span, [
					.class(ClassName("doc__stat")),
					.custom(name: "data-doc-digest", value: ""),
				]) { Text("—") }
				Element(.span, [
					.class(ClassName("doc__hint")),
					.custom(name: "data-doc-remote", value: "0"),
				]) { Text("no peers") }
			}
		}.viewNode
	}

	/// the page-scoped rules: the surface owns the pointer, the overlay and the
	/// proxy are transparent to it, and the proxy is invisible but focusable.
	public static let styles: [String] = [
		".doc { display: flex; flex-direction: column; flex: 1 1 auto; min-height: 0; min-width: 0; border: var(--border-width) solid var(--color-border); border-radius: var(--radius-md); overflow: hidden; background: var(--color-bg-raised); }",
		".doc__bar { display: flex; align-items: center; gap: var(--space-2); padding: var(--space-1) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-subtle); }",
		".doc__title { font-size: var(--font-size-xs); font-weight: var(--font-weight-semibold); }",
		".doc__meta { color: var(--color-text-muted); font-size: var(--font-size-xs); font-family: var(--font-mono); margin-inline-end: auto; }",
		".doc__state { color: var(--color-text-muted); font-size: var(--font-size-xs); }",
		".doc__surface { position: relative; flex: 1 1 auto; min-height: 0; min-width: 0; }",
		".doc__canvas { display: block; width: 100%; height: 100%; touch-action: none; cursor: text; outline: none; }",
		".doc__overlay { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }",
		".doc__proxy { position: absolute; left: 0; top: 0; width: 1px; height: 1px; padding: 0; border: 0; margin: 0; opacity: 0; resize: none; overflow: hidden; pointer-events: none; caret-color: transparent; }",
		".doc__status { display: flex; align-items: center; gap: var(--space-3); padding: var(--space-1) var(--space-3); border-top: var(--border-width) solid var(--color-border); font-size: var(--font-size-xs); color: var(--color-text-muted); background: var(--color-bg-raised); }",
		".doc__stat { font-family: var(--font-mono); color: var(--color-text); }",
		".doc__hint { margin-inline-start: auto; color: var(--color-text-muted); }",
	]
}

// MARK: - DocsLiteConfig

/// the mount input: a title, the room the editor joins and the local peer id.
public struct DocsLiteConfig: Sendable {

	/// the document's title.
	public var title: String
	/// the collaboration room.
	public var room: String
	/// the local peer identity the editor mints its stamps from.
	public var peer: UInt32

	public init(title: String = "DocsLite", room: String = "docs", peer: UInt32 = 1) {
		self.title = title
		self.room = room
		self.peer = peer
	}

	/// decode `{"title":…,"room":…,"peer":…}`; a malformed input keeps the defaults.
	public static func decode(_ input: String) -> DocsLiteConfig {
		guard let root = try? JSONValue.parse(input), case .object(let object) = root else {
			return DocsLiteConfig()
		}
		var config = DocsLiteConfig()
		if case .string(let title)? = object["title"], !title.isEmpty { config.title = String(title.prefix(48)) }
		if case .string(let room)? = object["room"], !room.isEmpty { config.room = String(room.prefix(32)) }
		if case .number(let peer)? = object["peer"], peer >= 1 {
			config.peer = UInt32(min(peer, 4_294_967_295))
		}
		return config
	}
}
