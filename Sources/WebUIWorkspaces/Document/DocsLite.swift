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

// MARK: - DocsStyle

/// the document chrome's closed style catalog, co-located with the markup it
/// dresses.
///
/// every rule the region can render is one `Style`, in the order the declarations
/// were written, so the document's harvest compiles them into `@layer host`
/// wherever the region paints — the server fallback and the mounted artifact carry
/// one catalog, not a second copy of the css.
///
/// this replaces the `[String]` payload the type used to hand the probe's
/// `rawStyles:` door. the declarations are the same, in the same order; the
/// selectors are the catalog's own style tokens, so the region no longer names a
/// class the shipped sheet might also declare.
///
/// the catalog is a compile-time `@StyleScope` fold. every member is a closed
/// `Style([...])` literal — ``meta`` and ``hint`` included, which is why they
/// are stored rather than computed — so the synthesized `writeStyles(into:)`
/// appends the sheet's bytes instead of walking declarations and re-folding
/// the class tokens at run time.
@StyleScope
public enum DocsStyle {

	/// the region frame: a column that fills its mount and clips its canvas.
	public static let doc = Style([
		.display(.flex),
		.flexDirection(.column),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.minWidth(.zero),
		.border(.hairline, color: .border),
		.cornerRadius(.md),
		.overflow(.hidden),
		.background(.backgroundRaised),
	])

	/// the toolbar strip above the canvas.
	public static let bar = Style([
		.display(.flex),
		.alignItems(.center),
		.gap(2),
		.padding(vertical: 1, horizontal: 3),
		.borderBottom(.hairline, color: .border),
		.background(.backgroundSubtle),
	])

	/// the document's title.
	public static let title = Style([
		.fontSize(.xs),
		.fontWeight(.semibold),
	])

	/// the document's identity readout beside the title.
	///
	/// `margin-inline-end: auto` is the one declaration the typed factory list
	/// does not name; it rides the audited ``StyleDecl/raw(_:_:)`` door, which
	/// drops a value that would end the declaration rather than shipping it.
	/// stored, not computed: the `@StyleScope` fold reads an initializer, so a
	/// computed member would send the whole catalog to the runtime compiler.
	public static let meta = Style([
		.color(.textMuted),
		.fontSize(.xs),
		.fontFamily(.mono),
		StyleDecl.raw(.custom("margin-inline-end"), "auto"),
	].compactMap { $0 })

	/// the editing state beside the identity.
	public static let state = Style([
		.color(.textMuted),
		.fontSize(.xs),
	])

	/// the canvas's positioning context.
	public static let surface = Style([
		.position(.relative),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.minWidth(.zero),
	])

	/// the display-list surface: it owns the pointer, so it owns the gestures.
	public static let canvas = Style([
		.display(.block),
		.width(.percent(100)),
		.height(.percent(100)),
		.touchAction(.none),
		.cursor(.text),
		.outline(.none),
	])

	/// the status line under the canvas.
	public static let status = Style([
		.display(.flex),
		.alignItems(.center),
		.gap(3),
		.padding(vertical: 1, horizontal: 3),
		.borderTop(.hairline, color: .border),
		.fontSize(.xs),
		.color(.textMuted),
		.background(.backgroundRaised),
	])

	/// one peer or room readout in the status line.
	public static let stat = Style([
		.fontFamily(.mono),
		.color(.text),
	])

	/// the keyboard hint at the status line's end: pushed to the far edge, so
	/// it rides the same audited `raw` door as ``meta`` — and is stored for the
	/// same reason, so the catalog folds at compile time.
	public static let hint = Style([
		StyleDecl.raw(.custom("margin-inline-start"), "auto"),
		.color(.textMuted),
	].compactMap { $0 })
}

// MARK: - DocsLite

/// the proof document's seed and chrome.
public enum DocsLite: Sendable {

	/// the island's capability name and asset alias stem.
	public static let islandName = "editor"

	/// the document surface's identity as a value: the grant, the artifact url
	/// the engine fetches, the four hostcall doors and the resize flag.
	///
	/// a page mounts from this handle (`RuntimeConfig(islands:)` and
	/// `IslandMount`) instead of naming the alias, and the product's
	/// `InteractiveIsland` conformance reads `name`/`capabilities`/`resizes`
	/// from it, so the grant the plugin audits and the page's grant are one
	/// declaration.
	public static let handle = IslandHandle(
		name: islandName,
		capabilities: [.graphics, .input, .sync, .storage],
		resizes: true
	)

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

	/// the region body: a toolbar, the canvas and the status line.
	///
	/// four elements plus the status spans. the document's characters exist only
	/// in the CRDT; the canvas's display list is a projection of it, and the
	/// hidden IME element is the surface shim's (it is positioned at the caret
	/// rectangle this region computes — never parked at (0,0)).
	public static func body(_ input: String) -> ViewNode {
		body(DocsLiteConfig.decode(input))
	}

	/// the region body for a decoded config.
	public static func body(_ config: DocsLiteConfig) -> ViewNode {
		Div {
			Div {
				Element(.span) { Text(config.title) }.styled(DocsStyle.title)
				Element(.span, [
					.custom(name: "data-doc-meta", value: ""),
				]) { Text("—") }.styled(DocsStyle.meta)
				Element(.span, [
					.custom(name: "data-doc-status", value: "ready"),
				]) { Text("ready") }.styled(DocsStyle.state)
			}.styled(DocsStyle.bar)
			Element(.div) {
				Element(.canvas, [
					.data(name: "webui-gfx", value: GfxSurfaceKind.doc.rawValue),
					.custom(name: "data-gfx-island", value: handle.name),
					.custom(name: "data-doc-canvas", value: ""),
					.role(.img),
					.aria([.label("DocsLite editor, one document")]),
				]).styled(DocsStyle.canvas)
			}.styled(DocsStyle.surface)
			Div {
				Element(.span, [
					.custom(name: "data-doc-peer", value: "\(config.peer)"),
				]) { Text("peer \(config.peer)") }.styled(DocsStyle.stat)
				Element(.span, [
					.custom(name: "data-doc-room", value: config.room),
				]) { Text("room \(config.room)") }.styled(DocsStyle.stat)
				Element(.span, [
					.custom(name: "data-doc-hint", value: ""),
				]) { Text("type · ⌘B / ⌘I / ⌘U · ⌘Z undo · ⇧⌘Z redo") }.styled(DocsStyle.hint)
			}.styled(DocsStyle.status)
		}.styled(DocsStyle.doc)
	}
}

// MARK: - DocsRoom

/// the document surface's room vocabulary: one room, named once.
///
/// the link shim hashes the id into every WUI2 frame header and the host's
/// `RoomIngress` hashes the same string, so a room id is a wire contract. the
/// surface has kept the bare `docs` id since d16 and every open tab's link still
/// speaks it, so ``roomID`` is the namespace itself rather than the derived
/// `<namespace>:<name>` spelling a multi-room product would use; ``roomName`` is
/// the name a second room would take.
public enum DocsRoom: RoomScope {
	/// the surface's one room.
	case main

	/// the namespace the surface owns.
	public static let namespace = "docs"

	/// the room's name inside the namespace.
	public var roomName: String { "main" }

	/// the room's identity on the wire: `docs`.
	public var roomID: RoomID { RoomID(DocsRoom.namespace) }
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

	public init(title: String = "DocsLite", room: String = DocsRoom.main.roomID.rawValue, peer: UInt32 = 1) {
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
