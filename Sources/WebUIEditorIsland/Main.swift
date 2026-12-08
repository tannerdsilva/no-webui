import WebUICanvas
import WebUIClientRuntime
import WebUISync
import WebUIWire
import WebUIWorkspaces

// the docslite wasm product (d16).
//
// the artifact is a workspace island: the document model lives here, in Swift,
// and every keystroke arrives through the editor shim's json door. the display
// list leaves through `webui_gfx.canvas_flush`, exactly as canvalite's and
// sheetslite's do; the caret and the selection are painted by the shim on a
// second canvas from the geometry this module returns, which is why the caret
// is positioned from the model and never from a DOM read.
//
// one product door rides beside the canonical wire:
//
//   webui_editor_call   json request → `u32 length` + utf-8 json response.
//                       every edit, every motion, every query. each reply
//                       carries the minted `DocStep`s (hex) for the shim to
//                       batch, and the caret + selection rectangles to paint.
//
// the grant is `.graphics` only. presence and the durable document ride the
// shim's own websocket, not a host import — the editor never asks the host for
// anything but a canvas.

@main
struct WebUIEditorIsland {
	static func main() {
		#if os(WASI)
		EditorRuntime.install()
		#endif
	}
}

// MARK: - the capability grant

/// the host doors this product declares. the island plugin parses this
/// option-set literal from the product's own sources and fails the build when
/// the artifact imports anything the grant does not cover — and when the grant
/// covers a door the artifact does not import.
enum EditorCapabilities {
	static var capabilities: ClientCapabilities { [.graphics] }
}

// MARK: - EditorRuntime

/// the wasm-side singleton behind the exports.
///
/// wasm32-wasi is single-threaded, so a plain global is the whole concurrency
/// story; the host build never reaches the install path.
enum EditorRuntime {

	/// the editing session over the seeded document.
	nonisolated(unsafe) static var editor = DocsEditor(document: DocsLite.seedDocument(), peerID: 1)

	/// whether the mount input has seeded the document.
	nonisolated(unsafe) static var seeded = true

	/// the peer the current document was seeded for.
	nonisolated(unsafe) static var seededPeer: UInt32 = 1

	/// the measured css-pixel viewport.
	nonisolated(unsafe) static var viewport = SizeF(width: 900, height: 520)

	/// the current layout.
	nonisolated(unsafe) static var layout = DocLayout.compute(DocsLite.seedDocument(), width: 900)

	/// how the canvas draws: the page's palette.
	nonisolated(unsafe) static var palette = EditorPalette()

	/// the last document digest, for the status line.
	nonisolated(unsafe) static var digest = ""

	/// the number of edits applied locally.
	nonisolated(unsafe) static var applied = 0

	/// the number of steps minted.
	nonisolated(unsafe) static var minted = 0

	/// the number of frames painted.
	nonisolated(unsafe) static var frames = 0

	// MARK: - layout and the door buffer

	/// the response buffer the js door reads: `u32 length` then utf-8 bytes.
	nonisolated(unsafe) static let responseBuffer = UnsafeMutableRawPointer.allocate(byteCount: 1 << 19, alignment: 16)

	/// recompute the layout after an edit.
	static func relayout() {
		layout = DocLayout.compute(
			editor.document,
			width: viewport.width,
			height: viewport.height
		)
	}

	/// copy `text` into ``responseBuffer`` as `u32 jsonLength` + utf-8 and
	/// return the pointer. the buffer is static, so the js caller reads it
	/// before the next call without a free.
	static func write(_ text: String) -> Int {
		let utf8 = Array(text.utf8)
		let capacity = 1 << 19
		let headerCount = min(utf8.count, capacity - 4)
		var length = UInt32(headerCount).littleEndian
		withUnsafeBytes(of: &length) { raw in
			responseBuffer.copyMemory(from: raw.baseAddress!, byteCount: 4)
		}
		if headerCount > 0 {
			utf8.withUnsafeBytes { raw in
				responseBuffer.advanced(by: 4).copyMemory(from: raw.baseAddress!, byteCount: headerCount)
			}
		}
		return Int(bitPattern: responseBuffer)
	}

	#if os(WASI)
	/// install the renderer, the binary event door and the product door.
	static func install() {
		ClientABI.install()
		IslandEntry.render = { argsJSON in
			renderRegion(argsJSON)
		}
		ClientABI.eventHook = { _, pointer, length in
			handleEvent(pointer, length)
		}
	}

	/// the region render: seed from the mount input and return the chrome.
	private static func renderRegion(_ argsJSON: String) -> String {
		let mount = mountArguments(argsJSON)
		let config = DocsLiteConfig.decode(mount.input)
		if !seeded || seededPeer != config.peer {
			editor = DocsEditor(document: DocsLite.seedDocument(), peerID: config.peer)
			seededPeer = config.peer
			seeded = true
		}
		layout = DocLayout.compute(editor.document, width: viewport.width, height: viewport.height)
		digest = editor.document.snapshot().digest()
		paint()
		return DocsLite.body(mount.input).markup.html
	}

	/// one binary input frame from the gfx shim: the viewport, measured.
	private static func handleEvent(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
		guard let pointer, length > 0 else { return 0 }
		let bytes = UnsafeRawBufferPointer(start: pointer, count: length)
		guard let frame = CanvaInputFrame.decode(bytes) else { return 0 }
		switch frame.op {
		case .attach, .resize:
			viewport = SizeF(width: max(1, frame.x), height: max(1, frame.y))
			relayout()
			paint()
			return 1
		default:
			return 0
		}
	}

	/// decode `{"input": …, "width": …, "region": …}`.
	private static func mountArguments(_ argsJSON: String) -> (input: String, width: Int?) {
		guard let root = try? JSONValue.parse(argsJSON), case .object(let object) = root else {
			return ("", nil)
		}
		var input = ""
		if case .string(let value)? = object["input"] { input = value }
		var width: Int?
		if case .number(let number)? = object["width"] { width = Int(number) }
		else if case .string(let text)? = object["width"] { width = Int(text) }
		return (input, width)
	}
	#endif

	// MARK: - the door

	/// run one json request and copy the reply into the door buffer.
	static func call(_ request: String) -> Int {
		write(EditorDoor.handle(request))
	}
}

// MARK: - the product door

/// `webui_editor_call(ptr, len)` — one json request in, `u32 length` +
/// utf-8 response out at the returned pointer.
///
/// the door is synchronous and single-threaded. a reply carries the steps the
/// edit minted; the shim holds them until its batch window closes, so the
/// durable lane never sees one frame per keystroke.
@_expose(wasm, "webui_editor_call")
func webuiEditorCall(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int {
	guard let pointer, length > 0 else { return 0 }
	let request = String(decoding: UnsafeRawBufferPointer(start: pointer, count: length), as: UTF8.self)
	#if os(WASI)
	return EditorRuntime.call(request)
	#else
	_ = request
	return 0
	#endif
}

// MARK: - EditorDoor

/// the json protocol: one request, one reply.
///
/// request ops: `state`, `insert`, `newline`, `backspace`, `delete`, `format`,
/// `paste`, `undo`, `redo`, `move`, `setCaret`, `hit`, `apply`, `caretAt`.
/// every edit reply carries `steps` (hex `DocStep`s) and the caret geometry.
enum EditorDoor {

	/// handle one request, returning the reply json.
	static func handle(_ request: String) -> String {
		guard let root = try? JSONValue.parse(request), case .object(let object) = root else {
			return "{\"ok\":false,\"error\":\"malformed request\"}"
		}
		let op = string(object["op"]) ?? ""
		switch op {
		case "state":
			return reply(op)
		case "insert":
			return edit(op) { editor in
				editor.insert(string(object["text"]) ?? "")
			}
		case "newline", "insertParagraph", "insertLineBreak":
			return edit(op) { $0.insertNewline() }
		case "backspace", "deleteContentBackward":
			return edit(op) { $0.backspace() }
		case "delete", "deleteContentForward":
			return edit(op) { $0.deleteForward() }
		case "format":
			return format(object, op: op)
		case "paste":
			return paste(object, op: op)
		case "undo":
			return edit(op) { $0.undo() }
		case "redo":
			return edit(op) { $0.redo() }
		case "move":
			return move(object, op: op)
		case "setCaret":
			return setCaret(object, op: op)
		case "hit":
			return hit(object, op: op)
		case "apply":
			return applyRemote(object, op: op)
		case "caretAt":
			return caretAt(object, op: op)
		default:
			return "{\"ok\":false,\"error\":\"unknown op\"}"
		}
	}

	// MARK: - editors

	/// run one mutating command and reply with the minted steps.
	private static func edit(_ op: String, _ body: (inout DocsEditor) -> [DocStep]) -> String {
		let steps = body(&EditorRuntime.editor)
		EditorRuntime.applied += 1
		EditorRuntime.minted += steps.count
		EditorRuntime.relayout()
		EditorRuntime.paint()
		return reply(op, steps: steps)
	}

	private static func format(_ object: [String: JSONValue], op: String) -> String {
		guard let name = string(object["mark"]), let mark = mark(named: name) else {
			return "{\"ok\":false,\"error\":\"unknown mark\"}"
		}
		let steps = EditorRuntime.editor.toggle(mark)
		EditorRuntime.relayout()
		EditorRuntime.paint()
		return reply(op, steps: steps)
	}

	/// paste: the shim sends the raw clipboard forms; the normalizer runs here,
	/// in the model's own process, so nothing from the browser reaches the
	/// document unnormalized.
	private static func paste(_ object: [String: JSONValue], op: String) -> String {
		let html = string(object["html"]) ?? ""
		let text = string(object["text"]) ?? ""
		let normalized = html.isEmpty
			? PasteNormalizer.normalize(text: text)
			: PasteNormalizer.normalize(html: html)
		let steps = EditorRuntime.editor.paste(normalized)
		EditorRuntime.relayout()
		EditorRuntime.paint()
		return self.reply(op, steps: steps, extra: "\"sanitized\":true,\"pasteBlocks\":\(normalized.blocks.count),\"pasteChars\":\(normalized.text.count)")
	}

	private static func move(_ object: [String: JSONValue], op: String) -> String {
		let unit = string(object["unit"]) ?? "char"
		let delta = int(object["delta"]) ?? 1
		let extend = bool(object["extend"]) ?? false
		var editor = EditorRuntime.editor
		switch unit {
		case "word":
			if extend { editor.extendWord(forward: delta > 0) } else { editor.moveWord(forward: delta > 0) }
		case "lineStart":
			if extend { editor.extendToBlockEdge(forward: false) } else { editor.moveToBlockEdge(forward: false) }
		case "lineEnd":
			if extend { editor.extendToBlockEdge(forward: true) } else { editor.moveToBlockEdge(forward: true) }
		case "docStart":
			if extend { editor.extendToDocumentEdge(forward: false) } else { editor.moveToDocumentEdge(forward: false) }
		case "docEnd":
			if extend { editor.extendToDocumentEdge(forward: true) } else { editor.moveToDocumentEdge(forward: true) }
		case "line":
			// vertical motion is a layout question, so it is resolved here.
			let caret = editor.caret
			let current = EditorRuntime.layout.caret(at: caret)
			let targetY = current.y + Float(delta) * EditorRuntime.layout.lineHeight
			let target = EditorRuntime.layout.position(atX: current.x, y: targetY)
			if extend { editor.extend(to: target) } else { editor.setCaret(target) }
		default:
			if extend { editor.extend(by: delta) } else { editor.move(by: delta) }
		}
		EditorRuntime.editor = editor
		EditorRuntime.relayout()
		EditorRuntime.paint()
		return reply(op)
	}

	private static func setCaret(_ object: [String: JSONValue], op: String) -> String {
		let index = int(object["block"]) ?? 0
		let offset = int(object["offset"]) ?? 0
		var editor = EditorRuntime.editor
		let ids = editor.blockIDs
		guard !ids.isEmpty else { return "{\"ok\":false,\"error\":\"no blocks\"}" }
		let block = ids[max(0, min(index, ids.count - 1))]
		editor.setCaret(DocPosition(block: block, offset: offset))
		EditorRuntime.editor = editor
		EditorRuntime.relayout()
		EditorRuntime.paint()
		return reply(op)
	}

	private static func hit(_ object: [String: JSONValue], op: String) -> String {
		let x = Float(double(object["x"]) ?? 0)
		let y = Float(double(object["y"]) ?? 0)
		let position = EditorRuntime.layout.position(atX: x, y: y)
		var editor = EditorRuntime.editor
		editor.setCaret(position)
		EditorRuntime.editor = editor
		EditorRuntime.paint()
		return reply(op)
	}

	private static func applyRemote(_ object: [String: JSONValue], op: String) -> String {
		guard case .array(let raw)? = object["steps"] else {
			return "{\"ok\":false,\"error\":\"no steps\"}"
		}
		var steps: [DocStep] = []
		for value in raw {
			guard case .string(let hex) = value, let bytes = decodeHex(hex), let step = DocStep(decoding: bytes) else {
				continue
			}
			steps.append(step)
		}
		let changed = EditorRuntime.editor.applyRemote(steps)
		if changed {
			EditorRuntime.relayout()
			EditorRuntime.paint()
		}
		return reply(op, extra: "\"applied\":\(steps.count),\"changed\":\(changed ? "true" : "false")")
	}

	/// the caret geometry of an arbitrary position — how a remote peer's
	/// cursor is placed without any DOM measurement.
	private static func caretAt(_ object: [String: JSONValue], op: String) -> String {
		let index = int(object["block"]) ?? 0
		let offset = int(object["offset"]) ?? 0
		let ids = EditorRuntime.editor.blockIDs
		guard !ids.isEmpty else { return "{\"ok\":false,\"error\":\"no blocks\"}" }
		let block = ids[max(0, min(index, ids.count - 1))]
		let caret = EditorRuntime.layout.caret(at: DocPosition(block: block, offset: offset))
		return "{\"ok\":true,\"op\":\"\(op)\",\"caret\":{\"x\":\(number(caret.x)),\"y\":\(number(caret.y)),\"height\":\(number(caret.height)),\"line\":\(caret.line)}}"
	}

	// MARK: - replies

	private static func reply(_ op: String, steps: [DocStep] = [], extra: String? = nil) -> String {
		var json = "{\"ok\":true,\"op\":\(quote(op)),\"steps\":["
		for (index, step) in steps.enumerated() {
			if index > 0 { json += "," }
			json += quote(hex(step.encoded))
		}
		json += "]"
		if let extra { json += "," + extra }
		json += "," + stateJSON()
		json += "}"
		return json
	}

	/// the editor's observable state: caret, selection, document, history.
	private static func stateJSON() -> String {
		let editor = EditorRuntime.editor
		let layout = EditorRuntime.layout
		let caret = editor.caret
		let caretBox = layout.caret(at: caret)
		let ids = editor.blockIDs
		let caretIndex = ids.firstIndex(of: caret.block) ?? 0
		let snapshot = editor.document.snapshot()
		EditorRuntime.digest = snapshot.digest()

		var json = "\"caret\":{\"block\":\(caretIndex),\"offset\":\(caret.offset),\"x\":\(number(caretBox.x)),\"y\":\(number(caretBox.y)),\"height\":\(number(caretBox.height)),\"line\":\(caretBox.line)}"
		let range = editor.range
		let anchorIndex = ids.firstIndex(of: range.start.block) ?? 0
		let focusIndex = ids.firstIndex(of: range.end.block) ?? 0
		json += ",\"selection\":{\"collapsed\":\(editor.selection.isCollapsed ? "true" : "false"),\"anchor\":{\"block\":\(anchorIndex),\"offset\":\(range.start.offset)},\"focus\":{\"block\":\(focusIndex),\"offset\":\(range.end.offset)},\"rects\":["
		let rects = editor.selection.isCollapsed ? [] : layout.rects(for: range)
		for (index, rect) in rects.enumerated() {
			if index > 0 { json += "," }
			json += "{\"x\":\(number(rect.x)),\"y\":\(number(rect.y)),\"width\":\(number(rect.width)),\"height\":\(number(rect.height))}"
		}
		json += "]}"

		json += ",\"doc\":{\"blocks\":["
		for (index, block) in snapshot.blocks.enumerated() {
			if index > 0 { json += "," }
			let meta = editor.document.meta(of: block.id)
			json += "{\"kind\":\(quote(kindName(meta.kind))),\"indent\":\(meta.indent),\"text\":\(quote(block.text)),\"runs\":["
			for (runIndex, run) in block.runs.enumerated() {
				if runIndex > 0 { json += "," }
				json += "{\"text\":\(quote(run.text)),\"marks\":\(run.marks)}"
			}
			json += "]}"
		}
		json += "],\"characters\":\(snapshot.blocks.reduce(0) { $0 + $1.runs.reduce(0) { $0 + $1.text.count } }),\"words\":\(editor.wordCount),\"digest\":\(quote(snapshot.digest()))}"

		json += ",\"history\":{\"undo\":\(editor.undoDepth),\"canUndo\":\(editor.canUndo ? "true" : "false"),\"canRedo\":\(editor.canRedo ? "true" : "false")}"
		json += ",\"stats\":{\"applied\":\(EditorRuntime.applied),\"minted\":\(EditorRuntime.minted),\"frames\":\(EditorRuntime.frames),\"lines\":\(layout.lines.count),\"advance\":\(number(layout.advance)),\"lineHeight\":\(number(layout.lineHeight)),\"originX\":\(number(layout.originX)),\"originY\":\(number(layout.originY)),\"width\":\(number(layout.width)),\"height\":\(number(layout.height))}"
		return json
	}

	// MARK: - json helpers

	private static func string(_ value: JSONValue?) -> String? {
		if case .string(let text)? = value { return text }
		return nil
	}

	private static func int(_ value: JSONValue?) -> Int? {
		if case .number(let number)? = value { return Int(number) }
		return nil
	}

	private static func double(_ value: JSONValue?) -> Double? {
		if case .number(let number)? = value { return number }
		return nil
	}

	private static func bool(_ value: JSONValue?) -> Bool? {
		if case .bool(let flag)? = value { return flag }
		return nil
	}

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

	private static func kindName(_ kind: BlockKind) -> String {
		switch kind {
		case .paragraph: return "paragraph"
		case .heading1: return "heading1"
		case .heading2: return "heading2"
		case .heading3: return "heading3"
		case .heading4: return "heading4"
		case .heading5: return "heading5"
		case .heading6: return "heading6"
		case .listItem: return "listItem"
		case .quote: return "quote"
		case .code: return "code"
		}
	}

	/// a json string literal. the document's text travels through here, so
	/// every control character and quote is escaped.
	static func quote(_ text: String) -> String {
		var out = "\""
		out.reserveCapacity(text.count + 2)
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\"": out += "\\\""
			case "\\": out += "\\\\"
			case "\n": out += "\\n"
			case "\r": out += "\\r"
			case "\t": out += "\\t"
			default:
				if scalar.value < 0x20 {
					out += "\\u"
					let hexDigits = String(scalar.value, radix: 16)
					out += String(repeating: "0", count: 4 - hexDigits.count) + hexDigits
				} else {
					out.unicodeScalars.append(scalar)
				}
			}
		}
		out += "\""
		return out
	}

	static func number(_ value: Float) -> String {
		// two decimals, deterministic — the gate compares these to its own
		// arithmetic, so a locale-sensitive formatter is not an option.
		let scaled = (value * 100).rounded()
		let whole = Int(scaled / 100)
		let fraction = abs(Int(scaled) % 100)
		let sign = scaled < 0 && whole == 0 ? "-" : ""
		return "\(sign)\(whole).\(fraction < 10 ? "0" : "")\(fraction)"
	}

	static func hex(_ bytes: [UInt8]) -> String {
		let digits = Array("0123456789abcdef")
		var out = ""
		out.reserveCapacity(bytes.count * 2)
		for byte in bytes {
			out.append(digits[Int(byte >> 4)])
			out.append(digits[Int(byte & 0x0F)])
		}
		return out
	}

	static func decodeHex(_ text: String) -> [UInt8]? {
		let scalars = Array(text.unicodeScalars)
		guard scalars.count % 2 == 0 else { return nil }
		var out: [UInt8] = []
		out.reserveCapacity(scalars.count / 2)
		var index = 0
		while index < scalars.count {
			guard let high = digit(scalars[index]), let low = digit(scalars[index + 1]) else { return nil }
			out.append(high << 4 | low)
			index += 2
		}
		return out
	}

	private static func digit(_ scalar: Unicode.Scalar) -> UInt8? {
		switch scalar {
		case "0"..."9": return UInt8(scalar.value - 48)
		case "a"..."f": return UInt8(scalar.value - 87)
		case "A"..."F": return UInt8(scalar.value - 55)
		default: return nil
		}
	}
}

// MARK: - painting

/// the page's palette: the css tokens are design-system values, and the canvas
/// has no custom-property resolver, so the few colours it needs live here.
struct EditorPalette: Sendable {
	var text = RGBA8(r: 31, g: 41, b: 55, a: 255)
	var muted = RGBA8(r: 107, g: 114, b: 128, a: 255)
	var rule = RGBA8(r: 209, g: 213, b: 219, a: 255)
	var codeBackground = RGBA8(r: 243, g: 244, b: 246, a: 255)
	var selection = RGBA8(r: 37, g: 99, b: 235, a: 56)
	var bullet = RGBA8(r: 156, g: 163, b: 175, a: 255)
	var heading = RGBA8(r: 17, g: 24, b: 39, a: 255)
}

extension EditorRuntime {

	/// paint the document into the gfx shim's retained frame.
	///
	/// the selection goes down first (a translucent wash behind the glyphs),
	/// then the block decoration, then the runs. the caret is not here — the
	/// shim owns it, on its own canvas, from the geometry the reply carries.
	static func paint() {
		var encoder = DisplayListEncoder()
		for line in layout.lines {
			// the selection wash for this line, when the range covers it.
			let rects = selectionRects(for: line)
			for rect in rects {
				encoder.fillRect(
					RectF(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
					color: palette.selection
				)
			}
			let baseline = line.y + layout.lineHeight / 2
			let size = fontSize(for: line.kind)
			let x = layout.originX + Float(line.indent) * 16
			switch line.kind {
			case .quote:
				encoder.fillRect(
					RectF(x: x - 12, y: line.y + 2, width: 3, height: layout.lineHeight - 4),
					color: palette.rule
				)
			case .code:
				encoder.fillRect(
					RectF(x: x - 8, y: line.y, width: max(40, layout.width - x - 8), height: layout.lineHeight),
					color: palette.codeBackground
				)
			case .listItem:
				encoder.fillRect(
					RectF(x: x - 12, y: baseline - 2, width: 4, height: 4),
					color: palette.bullet
				)
			default:
				break
			}
			var cursor = x
			for run in line.runs {
				let width = Float(run.text.count) * layout.advance
				let color = line.kind == .quote || line.kind == .code ? palette.muted : palette.text
				let sizeForRun = run.marks.contains(.code) ? size - 1.5 : size
				let italic = run.marks.contains(.italic)
				if italic {
					encoder.save()
					let skew: Float = 0.21
					encoder.setTransform(AffineTransform2D(
						a: 1, b: 0, c: skew, d: 1, tx: -skew * baseline, ty: 0
					))
				}
				encoder.fillText(run.text, x: cursor, y: baseline, size: sizeForRun, alignment: .left, color: color)
				if run.marks.contains(.bold) {
					// a canvas text run has no weight door: a second pass at
					// half a pixel is the bold the display list can express.
					encoder.fillText(run.text, x: cursor + 0.55, y: baseline, size: sizeForRun, alignment: .left, color: color)
				}
				if italic { encoder.restore() }
				if run.marks.contains(.underline) {
					encoder.fillRect(
						RectF(x: cursor, y: baseline + sizeForRun * 0.32, width: width, height: 1),
						color: color
					)
				}
				if run.marks.contains(.strike) {
					encoder.fillRect(
						RectF(x: cursor, y: baseline - 1, width: width, height: 1),
						color: color
					)
				}
				cursor += width
			}
		}
		encoder.finish()
		encoder.flush()
		frames += 1
		// the same snapshot the layout wrapped, projected into the assistive
		// tree: headings, paragraphs, list items and their inline runs.
		DocA11yMirror.flush(editor.document.snapshot(), label: "DocsLite editor")
	}

	/// the selection rectangles that fall on one line.
	private static func selectionRects(for line: DocLayout.Line) -> [DocLayout.Rect] {
		let editor = EditorRuntime.editor
		guard !editor.selection.isCollapsed else { return [] }
		let range = editor.range
		let layout = EditorRuntime.layout
		guard line.block == range.start.block || line.block == range.end.block else {
			// a line wholly inside the range: select all of it.
			return insideRange(line, range) ? [DocLayout.Rect(
				x: layout.originX + Float(line.indent) * 16,
				y: line.y + layout.lineHeight * 0.14,
				width: Float(max(0, line.end - line.start)) * layout.advance,
				height: layout.lineHeight * 0.72
			)] : []
		}
		let lower = line.block == range.start.block ? max(line.start, range.start.offset) : line.start
		let upper = line.block == range.end.block ? min(line.end, range.end.offset) : line.end
		guard upper > lower else { return [] }
		return [DocLayout.Rect(
			x: layout.originX + Float(line.indent) * 16 + Float(lower - line.start) * layout.advance,
			y: line.y + layout.lineHeight * 0.14,
			width: Float(upper - lower) * layout.advance,
			height: layout.lineHeight * 0.72
		)]
	}

	/// whether a line sits strictly between the range's two blocks.
	private static func insideRange(_ line: DocLayout.Line, _ range: DocRange) -> Bool {
		let ids = EditorRuntime.editor.blockIDs
		guard let start = ids.firstIndex(of: range.start.block),
			let end = ids.firstIndex(of: range.end.block),
			let index = ids.firstIndex(of: line.block)
		else { return false }
		return start < index && index < end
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
}
