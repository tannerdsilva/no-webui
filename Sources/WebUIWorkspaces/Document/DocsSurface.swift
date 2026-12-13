import Synchronization
import WebUICanvas
import WebUISync
import WebUIWire

// DocsLite's interactive-island surface (n3c).
//
// the document, the editor and the layout live in this library, so the
// server-rendered fallback and the mounted artifact run the same code. this
// file is the client half: the per-region state (a reference over one editing
// session, exactly as `SheetState` is), the binary host-event mapping, the
// display list and the aria mirror, and the replicated-step outbox.
//
// the product's `InteractiveIsland` conformance lives in `WebUIEditorIsland`:
// the island plugin parses the grant from the product target's own sources,
// so the declaration has to sit beside `main` (the same shape `SheetsIsland`
// and `CanvaIsland` use).
//
// the doors this surface reaches are the four the grant names:
//
//   `.graphics` the display list (`surface_flush`) and the accessibility
//               mirror (`a11y_flush`) — the canvas is a projection of the
//               document, and the mirror is the same projection, readable.
//   `.input`    the caret-rect IME (`ime_set_rect`/`ime_focus`), the chord
//               table (`keymap_register`) and the clipboard
//               (`clipboard_write`/`clipboard_read`).
//   `.sync`     one opaque `DocStep` batch per edit on the room's durable
//               lane (`link_send`).
//   `.storage`  the same batch into the coalesced byte log (`log_append`) so
//               an offline tab drains on the next join (`log_replay`).
//
// the caret rule: every paint ends by handing the host the caret rectangle the
// text layout computed — the IME element is positioned there, never at (0,0).

// MARK: - the state

/// the per-region state: one reference to the live editing session.
///
/// the region table copies a state on every dispatch, and an embedded build
/// pays for that copy's instantiation, so the value semantics live behind the
/// reference — the same reason `SheetState` exists.
public final class DocsState: Sendable {
	/// the one live session behind the region.
	private let storage: Mutex<DocsSession>

	public init(_ session: DocsSession) {
		self.storage = Mutex(session)
	}

	/// run one step against the session, in place.
	public func withSession<R>(_ body: (inout DocsSession) throws -> R) rethrows -> R {
		try storage.withLock { value in
			try body(&value)
		}
	}
}

// MARK: - DocsSession

/// one live editing session: the editor, the layout it produced, the measured
/// viewport and the counters the probe page reads off the a11y mirror.
public struct DocsSession: Sendable {

	/// the mount input: title, room and this replica's peer id.
	public var config: DocsLiteConfig
	/// the editing model.
	public var editor: DocsEditor
	/// the measured css-pixel viewport.
	public var viewport: SizeF
	/// device pixels per css pixel.
	public var scale: Float
	/// the appearance the paint resolves its `SurfacePalette` for.
	public var appearance: ThemeAppearance
	/// the layout the last paint used.
	public var layout: DocLayout
	/// whether the IME element holds focus.
	public var focused: Bool
	/// whether the host has been told about the current focus state.
	public var imeFocused: Bool
	/// whether the grant includes `.storage`: every batch is also appended to
	/// the durable byte log, so an offline tab drains on the next join.
	public var persistsSteps: Bool
	/// whether the chord table is registered with the host.
	public var keymapRegistered: Bool
	/// the steps the last event minted, waiting for the outbox drain.
	///
	/// the editor's mutating doors return the steps they minted *and* clear
	/// its own outbox, so the surface buffers them here and `drain` is the one
	/// place that decides what leaves the module.
	public var pending: [DocStep]
	/// whether the document moved since the last paint.
	public var dirty: Bool
	/// the last accessibility mirror this session flushed, rebuilt on `dirty`.
	public var mirrorJSON: String?
	/// the document digest of ``mirrorJSON``.
	public var mirrorDigest: String
	/// the last composition text committed on `compositionend`, so the `input`
	/// event the browser fires right after it does not insert it twice.
	public var lastComposition: String?
	/// how many edits this replica applied locally.
	public var applied: Int
	/// how many steps this replica minted.
	public var minted: Int
	/// how many step batches it handed the link.
	public var sent: Int
	/// how many remote steps it applied.
	public var remoteApplied: Int
	/// how many frames it painted.
	public var frames: Int
	/// the paint's display list, kept across frames.
	///
	/// a document page re-encodes its runs, marks and wash on every keystroke
	/// and every scroll; this buffer is allocated once and reset in place, so a
	/// steady-state paint neither allocates nor grows it.
	private var frameBuffer = DisplayListBuffer(initialCapacity: 16_384)

	public init(config: DocsLiteConfig, editor: DocsEditor, viewport: SizeF, scale: Float = 1, appearance: ThemeAppearance = .light, persistsSteps: Bool = true) {
		self.config = config
		self.editor = editor
		self.viewport = viewport
		self.scale = scale
		self.appearance = appearance
		self.layout = DocLayout.compute(editor.document, width: viewport.width, height: viewport.height)
		self.focused = false
		self.imeFocused = false
		self.persistsSteps = persistsSteps
		self.keymapRegistered = false
		self.pending = []
		self.dirty = true
		self.mirrorJSON = nil
		self.mirrorDigest = ""
		self.lastComposition = nil
		self.applied = 0
		self.minted = 0
		self.sent = 0
		self.remoteApplied = 0
		self.frames = 0
	}

	/// recompute the layout after an edit.
	public mutating func relayout() {
		layout = DocLayout.compute(editor.document, width: viewport.width, height: viewport.height)
	}

	/// open this session's frame buffer for one paint, and answer its bytes.
	///
	/// the buffer is the session's, so a page that repaints on every keystroke
	/// and every scroll keeps one allocation instead of growing a fresh one.
	/// the frame is transparent: the document paints no background of its own,
	/// so the host's clear is what the page's surface shows through it.
	mutating func paintFrame(_ body: (inout DisplayListEncoder) -> Void) -> [UInt8] {
		frameBuffer.encode(opaqueBackground: false, body)
		return frameBuffer.bytes
	}

	/// the caret box the IME element is positioned at, from the text layout.
	public func caretRect() -> DocLayout.Caret {
		layout.caret(at: editor.caret)
	}

	/// the selected text, blocks joined by a newline — what a copy writes.
	public func selectedText() -> String {
		guard !editor.selection.isCollapsed else { return "" }
		let range = editor.range
		let ids = editor.blockIDs
		guard let first = ids.firstIndex(of: range.start.block) else { return "" }
		let last = ids.firstIndex(of: range.end.block) ?? first
		var pieces: [String] = []
		for block in ids[first...max(first, last)] {
			let text = editor.document.string(in: block)
			let lower = block == range.start.block ? min(range.start.offset, text.count) : 0
			let upper = block == range.end.block ? min(range.end.offset, text.count) : text.count
			if upper > lower {
				let start = text.index(text.startIndex, offsetBy: lower)
				let end = text.index(text.startIndex, offsetBy: upper)
				pieces.append(String(text[start..<end]))
			} else {
				pieces.append("")
			}
		}
		return pieces.joined(separator: "\n")
	}

	/// buffer the steps a door just minted for the outbox drain.
	public mutating func record(_ steps: [DocStep]) {
		guard !steps.isEmpty else { return }
		pending.append(contentsOf: steps)
	}

	/// mark the document moved; the next paint rebuilds the layout, the mirror
	/// and the digest.
	public mutating func touch(_ steps: [DocStep]) {
		guard !steps.isEmpty else { return }
		applied += 1
		minted += steps.count
		dirty = true
		relayout()
	}
}

// MARK: - DocsSurface

/// the docs surface's binary doors: the host-event mapping, the paint, the
/// replicated outbox and the caret rule. stateless — every function takes the
/// session it steps.
public enum DocsSurface {

	/// the caret's drawn width in css pixels.
	public static let caretWidth: Float = 1
	/// the selection wash and the caret's ink: the light appearance's slots.
	///
	/// a paint resolves the same two tokens for the session's own appearance;
	/// these statics are the source-compatible naming of the light pair.
	public static let selectionColor = SurfacePalette(appearance: .light).translucent(.info, alpha: 56)
	public static let caretColor = SurfacePalette(appearance: .light).color(.info)

	// MARK: - the binary host events

	/// step the session by one binary host event.
	///
	/// the mapping is the whole contract between the client ABI's channels and
	/// the editor:
	///
	///   * `.pointer`  down places the caret from the layout's hit test,
    ///                 move extends the selection while the button is down.
	///   * `.key`      the chord table: arrows/Home/End move, shift extends,
	///                 backspace/delete edit, cmd+B/I/U/Z/Y/A/C/V are the
	///                 document's verbs. plain text never travels here — the
	///                 IME element is the text door.
	///   * `.ime`      the composition lifecycle. nothing mutates until the
	///                 composition commits (kind 3, or kind 2's data when the
	///                 browser sends no `input`). the caret rect the shim
	///                 carries is ignored: this side owns the layout.
	///   * `.clipboard` one payload, dispatched on mime.
	///   * `.linkFrame` one opaque room relay: a `DocStep` batch.
	///   * `.logReplay` one durable record replayed from IndexedDB: applied the
	///                 same way, then re-sent on the link.
	///   * `.resize`   a new container measurement.
	///   * `.action`   the region's local verbs (unused by this page).
	public static func handle(_ event: HostEvent, session: inout DocsSession, host: inout some HostSink) {
		switch event {
			case .pointer(let sample):
				pointer(sample, session: &session)
			case .key(let key, _, let phase, let modifiers, let isRepeat):
				guard phase == 0, !isRepeat else { return }
				press(key: key, modifiers: modifiers, session: &session, host: &host)
			case .ime(let kind, let text, _, _, _, _):
				composition(kind: kind, text: text, session: &session)
			case .clipboard(let mime, let bytes):
				paste(mime: mime, bytes: bytes, session: &session)
			case .linkFrame(let bytes):
				_ = applyBatch(bytes, session: &session)
			case .logReplay(_, _, let bytes):
				replay(bytes, session: &session, host: &host)
			case .resize(let width, let height, let dpr):
				session.viewport = SizeF(width: max(1, Float(width)), height: max(1, Float(height)))
				session.scale = dpr
				session.relayout()
				session.dirty = true
			case .action(_, let action, let value):
				perform(action: action, value: value, session: &session)
			default:
				return
		}
		drain(session: &session, host: &host)
	}

	// MARK: - the render door

	/// paint the host's side of the region: the display list the surface shim
	/// replays, the accessibility mirror beside it, and the caret rectangle the
	/// IME element is positioned at.
	public static func render(_ session: inout DocsSession, host: inout some HostSink) {
		let bytes = paint(&session)
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.flushSurface(base, length: buffer.count)
		}
		if let mirror = session.mirrorJSON {
			let mirrorBytes = Array(mirror.utf8)
			mirrorBytes.withUnsafeBufferPointer { buffer in
				guard let base = buffer.baseAddress, buffer.count > 0 else { return }
				_ = host.flushAccessibility(base, length: buffer.count)
			}
		}
		// the caret rule: after every layout/paint the host is handed the real
		// caret rectangle the text layout computed. width is the caret's drawn
		// stroke, height is the line box the layout owns.
		let caret = session.caretRect()
		host.setIMERect(x: caret.x, y: caret.y, width: caretWidth, height: caret.height)
		if session.imeFocused != session.focused {
			host.focusIME(session.focused)
			session.imeFocused = session.focused
		}
		// the chord table is registered after the first flush: the surface shim
		// reads the island's memory through the module that flushed, so a
		// registration before any frame would answer 0. the next paint retries.
		if !session.keymapRegistered {
			session.keymapRegistered = registerChords(host: &host)
		}
		session.frames += 1
	}

	// MARK: - the paint

	/// the display list for the session's current document, with the caret and
	/// the selection painted from the same geometry.
	///
	/// the colours are the design sheet's tokens resolved through
	/// ``SurfacePalette`` for the session's appearance: this file names no
	/// colour literal, and a canvas has no custom-property resolver.
	private static func paint(_ session: inout DocsSession) -> [UInt8] {
		if session.dirty {
			session.relayout()
			let snapshot = session.editor.document.snapshot()
			let digest = snapshot.digest()
			if session.mirrorDigest != digest || session.mirrorJSON == nil {
				session.mirrorJSON = DocA11yMirror.mirror(snapshot, label: "DocsLite editor").json
				session.mirrorDigest = digest
			}
			session.dirty = false
		}
		let layout = session.layout
		let editor = session.editor
		// the appearance and the layout are read before the buffer is
		// borrowed: the closure's only access to `session` is the buffer it
		// writes into.
		let appearance = session.appearance
		return session.paintFrame { encoder in
			let range = editor.range
			let selected = !editor.selection.isCollapsed
			// the sheet's tokens, resolved once per paint for the session's
			// appearance: a dark document paints dark ink on a dark wash.
			let surface = SurfacePalette(appearance: appearance)
			let selectionWash = surface.translucent(.info, alpha: 56)
			let caretInk = surface.color(.info)
			// the selection wash goes down first, behind every glyph.
			if selected {
				for rect in layout.rects(for: range) {
					encoder.fillRect(
						RectF(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
						color: selectionWash
					)
				}
			}
			for line in layout.lines {
				let baseline = line.y + layout.lineHeight / 2
				let size = fontSize(for: line.kind)
				let x = layout.originX + Float(line.indent) * 16
				switch line.kind {
					case .quote:
						encoder.fillRect(
							RectF(x: x - 12, y: line.y + 2, width: 3, height: layout.lineHeight - 4),
							color: surface.borderStrong
						)
					case .code:
						encoder.fillRect(
							RectF(x: x - 8, y: line.y, width: max(40, layout.width - x - 8), height: layout.lineHeight),
							color: surface.backgroundInset
						)
					case .listItem:
						encoder.fillRect(
							RectF(x: x - 12, y: baseline - 2, width: 4, height: 4),
							color: surface.color(.textFaint)
						)
					default:
						break
				}
				var cursor = x
				for run in line.runs {
					let width = Float(run.text.count) * layout.advance
					let color = line.kind == .quote || line.kind == .code ? surface.textMuted : surface.text
					let runSize = run.marks.contains(.code) ? size - 1.5 : size
					let italic = run.marks.contains(.italic)
					if italic {
						encoder.save()
						let skew: Float = 0.21
						encoder.setTransform(AffineTransform2D(a: 1, b: 0, c: skew, d: 1, tx: -skew * baseline, ty: 0))
					}
					encoder.fillText(run.text, x: cursor, y: baseline, size: runSize, alignment: .left, color: color)
					if run.marks.contains(.bold) {
						// a canvas text run has no weight door: a second pass half a
						// pixel over is the bold the display list can express.
						encoder.fillText(run.text, x: cursor + 0.55, y: baseline, size: runSize, alignment: .left, color: color)
					}
					if italic { encoder.restore() }
					if run.marks.contains(.underline) {
						encoder.fillRect(
							RectF(x: cursor, y: baseline + runSize * 0.32, width: width, height: 1),
							color: color
						)
					}
					if run.marks.contains(.strike) {
						encoder.fillRect(RectF(x: cursor, y: baseline - 1, width: width, height: 1), color: color)
					}
					cursor += width
				}
			}
			// the caret last, so it stays visible over the selection wash.
			let caret = layout.caret(at: editor.caret)
			encoder.fillRect(
				RectF(x: caret.x, y: caret.y, width: caretWidth, height: caret.height),
				color: caretInk
			)
		}
	}

	/// the block-kind font size.
	private static func fontSize(for kind: BlockKind) -> Float {
		switch kind {
			case .heading1: return 24
			case .heading2: return 19
			case .heading3: return 17
			case .code: return 13.5
			default: return DocLayout.fontSize
		}
	}

	// MARK: - pointer, keys and composition

	/// a pointer sample: down places the caret, move extends while the button
	/// is down (a drag), up/cancel ends the drag.
	private static func pointer(_ sample: PointerSample, session: inout DocsSession) {
		switch sample.phase {
			case .down:
				session.focused = true
				session.editor.setCaret(session.layout.position(atX: sample.x, y: sample.y))
			case .move:
				guard sample.buttons & 1 != 0 else { return }
				session.editor.extend(to: session.layout.position(atX: sample.x, y: sample.y))
			case .up, .cancel:
				return
		}
		session.dirty = true
	}

	/// one key transition, resolved to the document's verb.
	private static func press(key: String, modifiers: UInt8, session: inout DocsSession, host: inout some HostSink) {
		let shift = modifiers & 0x01 != 0
		let command = modifiers & 0x02 != 0 || modifiers & 0x08 != 0
		switch key {
			case "ArrowLeft":
				if shift { session.editor.extend(by: -1) } else { session.editor.move(by: -1) }
			case "ArrowRight":
				if shift { session.editor.extend(by: 1) } else { session.editor.move(by: 1) }
			case "ArrowUp", "ArrowDown":
				let caret = session.layout.caret(at: session.editor.caret)
				let targetY = caret.y + (key == "ArrowUp" ? -1 : 1) * session.layout.lineHeight
				let target = session.layout.position(atX: caret.x, y: targetY)
				if shift { session.editor.extend(to: target) } else { session.editor.setCaret(target) }
			case "Home":
				if shift { session.editor.extendToBlockEdge(forward: false) } else { session.editor.moveToBlockEdge(forward: false) }
			case "End":
				if shift { session.editor.extendToBlockEdge(forward: true) } else { session.editor.moveToBlockEdge(forward: true) }
			case "Backspace":
				session.record(session.editor.backspace())
			case "Delete":
				session.record(session.editor.deleteForward())
			case "b", "B":
				guard command else { return }
				session.record(session.editor.toggle(.bold))
			case "i", "I":
				guard command else { return }
				session.record(session.editor.toggle(.italic))
			case "u", "U":
				guard command else { return }
				session.record(session.editor.toggle(.underline))
			case "z", "Z":
				guard command else { return }
				session.record(shift ? session.editor.redo() : session.editor.undo())
			case "y", "Y":
				guard command else { return }
				session.record(session.editor.redo())
			case "a", "A":
				guard command else { return }
				selectAll(session: &session)
			case "c", "C":
				guard command else { return }
				copySelection(session: session, host: &host)
			case "v", "V":
				guard command else { return }
				requestPaste(host: &host)
			default:
				return
		}
		session.dirty = true
	}

	/// select the whole document.
	private static func selectAll(session: inout DocsSession) {
		let ids = session.editor.blockIDs
		guard let first = ids.first, let last = ids.last else { return }
		let count = session.editor.document.atomIDs(in: last).count
		session.editor.select(
			DocPosition(block: first, offset: 0),
			DocPosition(block: last, offset: count)
		)
		session.dirty = true
	}

	/// one composition step.
	private static func composition(kind: UInt8, text: String, session: inout DocsSession) {
		switch kind {
			case 0, 1:
				// mid-composition: nothing mutates. the model only moves when the
				// composition commits, which is the d16 rule this door inherits.
				return
			case 2:
				// compositionend carries the committed text; the browser follows
				// it with an `input` event carrying the same text, which the
				// `lastComposition` memo suppresses.
				guard !text.isEmpty else { return }
				session.lastComposition = text
				commit(text, session: &session)
			case 3:
				if let last = session.lastComposition, last == text {
					session.lastComposition = nil
					return
				}
				session.lastComposition = nil
				commit(text, session: &session)
			default:
				return
		}
	}

	/// insert committed text at the caret; a bare newline is the block split.
	private static func commit(_ text: String, session: inout DocsSession) {
		guard !text.isEmpty else { return }
		if text == "\n" {
			session.record(session.editor.insertNewline())
		} else {
			session.record(session.editor.insert(text))
		}
		session.dirty = true
	}

	/// one clipboard payload, dispatched on its mime.
	private static func paste(mime: String, bytes: [UInt8], session: inout DocsSession) {
		guard !bytes.isEmpty else { return }
		let text = bytes.withUnsafeBytes { raw in
			IslandUTF8.decodeReplacingInvalid(raw)
		}
		guard !text.isEmpty else { return }
		// the normalizer runs here, in the model's own process, so nothing from
		// the browser reaches the document unnormalized.
		if mime.hasPrefix("text/html") {
			session.record(session.editor.paste(PasteNormalizer.normalize(html: text)))
		} else if mime.hasPrefix("text/plain") {
			session.record(session.editor.paste(PasteNormalizer.normalize(text: text)))
		} else {
			return
		}
		session.dirty = true
	}

	/// write the selection through the clipboard door.
	private static func copySelection(session: DocsSession, host: inout some HostSink) {
		let text = session.selectedText()
		guard !text.isEmpty else { return }
		let mime = Array("text/plain".utf8)
		let payload = Array(text.utf8)
		mime.withUnsafeBufferPointer { mimeBuffer in
			payload.withUnsafeBufferPointer { payloadBuffer in
				_ = host.writeClipboard(
					mime: mimeBuffer.baseAddress,
					mimeLength: mimeBuffer.count,
					payloadBuffer.baseAddress,
					length: payloadBuffer.count
				)
			}
		}
	}

	/// ask the host for a plain-text clipboard payload; the answer arrives as a
	/// `.clipboard` event and is pasted at the caret.
	private static func requestPaste(host: inout some HostSink) {
		let mime = Array("text/plain".utf8)
		mime.withUnsafeBufferPointer { buffer in
			_ = host.readClipboard(request: 1, mime: buffer.baseAddress, mimeLength: buffer.count)
		}
	}

	/// the toolbar's verbs; the page has none today, so a frame lands inert.
	private static func perform(action: String, value: String?, session: inout DocsSession) {
		switch action {
			case "select-all":
				selectAll(session: &session)
			case "undo":
				session.record(session.editor.undo())
				session.dirty = true
			case "redo":
				session.record(session.editor.redo())
				session.dirty = true
			case "mark":
				if let value, let mark = mark(named: value) {
					session.record(session.editor.toggle(mark))
					session.dirty = true
				}
			case "a11y-active", "a11y-activate":
				// the mirror's keyboard navigation: a block's key is `b<index>`.
				guard let value, value.hasPrefix("b"), let index = Int(value.dropFirst()) else { break }
				let ids = session.editor.blockIDs
				guard index >= 0, index < ids.count else { break }
				session.editor.setCaret(DocPosition(block: ids[index], offset: 0))
				session.dirty = true
			default:
				break
		}
	}

	/// the mark an action value names.
	private static func mark(named name: String) -> Mark? {
		switch name {
			case "bold": return .bold
			case "italic": return .italic
			case "underline": return .underline
			case "strike": return .strike
			case "code": return .code
			case "highlight": return .highlight
			default: return nil
		}
	}

	/// the chords the shim should report: motion, the editing keys and the
	/// document's command chords. plain characters are not claimed — the IME
	/// element is the text door, and a claimed character would preventDefault
	/// the very input that inserts it.
	@discardableResult
	private static func registerChords(host: inout some HostSink) -> Bool {
		let spec = "{\"chords\":["
			+ "{\"key\":\"b\",\"meta\":true},{\"key\":\"b\",\"ctrl\":true},"
			+ "{\"key\":\"i\",\"meta\":true},{\"key\":\"i\",\"ctrl\":true},"
			+ "{\"key\":\"u\",\"meta\":true},{\"key\":\"u\",\"ctrl\":true},"
			+ "{\"key\":\"z\",\"meta\":true},{\"key\":\"z\",\"ctrl\":true},"
			+ "{\"key\":\"z\",\"meta\":true,\"shift\":true},{\"key\":\"z\",\"ctrl\":true,\"shift\":true},"
			+ "{\"key\":\"y\",\"meta\":true},{\"key\":\"y\",\"ctrl\":true},"
			+ "{\"key\":\"a\",\"meta\":true},{\"key\":\"a\",\"ctrl\":true},"
			+ "{\"key\":\"c\",\"meta\":true},{\"key\":\"c\",\"ctrl\":true},"
			+ "{\"key\":\"v\",\"meta\":true},{\"key\":\"v\",\"ctrl\":true}"
			+ "]}"
		let bytes = Array(spec.utf8)
		return bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return false }
			return host.registerKeymap(base, length: buffer.count) > 0
		}
	}

	// MARK: - the replicated outbox

	/// drain the steps the last event minted onto the room's durable lane, and
	/// — when `.storage` is granted — into the coalesced byte log.
	private static func drain(session: inout DocsSession, host: inout some HostSink) {
		let steps = session.pending
		session.pending = []
		guard !steps.isEmpty else { return }
		session.applied += 1
		session.minted += steps.count
		session.dirty = true
		session.relayout()
		send(steps, session: &session, host: &host, log: session.persistsSteps)
	}

	/// send one batch; `log` also appends it to the durable byte log.
	private static func send(_ steps: [DocStep], session: inout DocsSession, host: inout some HostSink, log: Bool) {
		let payload = encodeBatch(steps)
		guard !payload.isEmpty else { return }
		let origin = Int32(bitPattern: session.config.peer)
		payload.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.sendLink(lane: 0, kind: 1, flags: 0, base, length: buffer.count)
			if log {
				_ = host.appendLog(request: 0, origin: origin, base, length: buffer.count)
			}
		}
		session.sent += steps.count
	}

	/// `u32 BE count | count × (u32 BE length | step bytes)` — the room's batch
	/// layout (`DocsRoom.decodeBatch`), which is also the durable log's record.
	public static func encodeBatch(_ steps: [DocStep]) -> [UInt8] {
		var out: [UInt8] = []
		ByteCodec.appendUInt32(UInt32(steps.count), into: &out)
		for step in steps {
			let bytes = step.encoded
			ByteCodec.appendUInt32(UInt32(clamping: bytes.count), into: &out)
			out.append(contentsOf: bytes)
		}
		return out
	}

	// MARK: - the inbound link

	/// apply one `.logReplay` body: one batch this tab appended while offline.
	///
	/// the host event decoder has already unwrapped the shim's
	/// `request | origin | length | body` envelope — `bytes` is the record this
	/// island handed `log_append`, i.e. a step batch.
	private static func replay(_ bytes: [UInt8], session: inout DocsSession, host: inout some HostSink) {
		guard applyBatch(bytes, session: &session) > 0 else { return }
		// the record is already in the log; re-send it on the link so a tab that
		// reconnects drains its outbox to the room.
		sendRaw(bytes, session: &session, host: &host)
	}

	/// re-send one opaque batch without appending it to the log again.
	private static func sendRaw(_ body: [UInt8], session: inout DocsSession, host: inout some HostSink) {
		body.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.sendLink(lane: 0, kind: 1, flags: 0, base, length: buffer.count)
		}
	}

	/// decode `u32 BE count | count × (u32 BE length | bytes)` and apply every
	/// step the document's state vector has not observed.
	@discardableResult
	public static func applyBatch(_ payload: [UInt8], session: inout DocsSession) -> Int {
		guard payload.count >= 4 else { return 0 }
		let count = ByteCodec.readUInt32(payload, at: 0)
		var offset = 4
		var steps: [DocStep] = []
		for _ in 0..<count {
			guard offset + 4 <= payload.count else { break }
			let length = ByteCodec.readUInt32(payload, at: offset)
			offset += 4
			let end = offset + Int(length)
			guard end <= payload.count else { break }
			if let step = DocStep(decoding: Array(payload[offset..<end])) {
				// the state-vector rule: a stamp at or below what this replica
				// has already observed is a duplicate, and never re-applies.
				let vector = session.editor.document.stateVector
				if vector[step.stamp.peerID] < UInt64(step.stamp.counter) {
					steps.append(step)
				}
			}
			offset = end
		}
		guard !steps.isEmpty else { return 0 }
		guard session.editor.applyRemote(steps) else { return 0 }
		session.remoteApplied += steps.count
		session.dirty = true
		session.relayout()
		return steps.count
	}
}
