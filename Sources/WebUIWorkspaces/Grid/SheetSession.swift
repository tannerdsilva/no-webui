// the sheet runtime: one session, its input, its display list and its door (d14).
//
// a ``SheetSession`` is the whole client-side sheet: the model, the measured
// viewport, the display-list encoder and the counters the status line shows.
// it is deliberately a value with no clock and no I/O of its own — the wasm
// product owns the one global instance and forwards its exports here, and the
// native tests drive the same value directly, so the frame a test asserts is
// the frame the browser receives.
//
// the door is ``handleCall(_:)``: a json request in, a json response out. the
// page (and the gate) use it for selection, scrolling, clipboard and stats;
// the worker uses the same door to evaluate a cascade. keeping the worker on
// the same request shape is what lets the cascade run the *same* engine code
// off the main thread rather than a second implementation of it.

import Synchronization
import WebUICanvas
import WebUIWire

// MARK: - SheetStats

/// the counters a sheet's status line and its gate read.
public struct SheetStats: Sendable {
	/// frames encoded since the session started.
	public var frames: Int = 0
	/// the byte count of the last display list.
	public var lastFrameBytes: Int = 0
	/// the largest display list encoded.
	public var maxFrameBytes: Int = 0
	/// cells the main thread evaluated inline.
	public var evaluated: Int = 0
	/// cells the last inline drain evaluated.
	public var lastEvaluated: Int = 0
	/// cycles the last inline drain found.
	public var cycles: Int = 0
	/// the requested cascade size.
	public var cascadeCount: Int = 0
	/// cells the worker reported evaluating for the cascade.
	public var cascadeEvaluated: Int = 0
	/// values the worker's run has installed into the sheet.
	public var cascadeApplied: Int = 0
	/// the cascade's checksum (the sum of its values).
	public var cascadeSum: Double = 0
	/// the worker's own wall time for the cascade, milliseconds.
	public var cascadeMs: Double = 0
	/// `idle`, `posted`, `applying`, `applied` or `unavailable`.
	public var cascadeState: String = "idle"
	/// how many worker posts this session made.
	public var workerPosts: Int = 0
	/// how many binary events the session handled.
	public var events: Int = 0
	/// how many times the mount path seeded the document.
	public var seedRuns: Int = 0
}

// MARK: - SheetSession

/// one live sheet: model, viewport, encoder and door.
public struct SheetSession: Sendable {

	/// the sheet model: geometry, engine, scroll and selection.
	public var model: SheetModel
	/// the measured css-pixel viewport.
	public var viewport: SizeF
	/// device pixels per css pixel.
	public var scale: Float
	/// the renderer's colours.
	public var palette: GridPalette
	/// the counters.
	public var stats: SheetStats
	/// the accessible name the mirror's `grid` carries.
	public var accessibilityLabel: String

	/// how many dirty cells the main thread will evaluate inline before it
	/// defers to the worker. a paste of a handful of formulas is instant; a
	/// cascade is not the main thread's work.
	public static let inlineEvaluationLimit = 512

	/// how many cascade values one frame installs. a ten-thousand-row result
	/// arrives in four frame-sized slices, so delivery never blocks a frame.
	public static let cascadeChunk = 2500

	/// the column the cascade lives in (F).
	public static let cascadeColumn = 5
	/// the row the cascade starts at.
	public static let cascadeStartRow = 0

	private var lastFrame: [UInt8]
	/// the window/content signature of the last a11y flush, so a repaint that
	/// changes no visible text (a cascade post, a stats refresh) skips the
	/// mirror rebuild.
	private var lastA11ySignature: String?
	/// the cascade values waiting to be applied, and how many are in.
	private var pendingRun: [Double]
	private var pendingOffset: Int
	/// the values a `handleCall` left for the caller to carry beside the json.
	///
	/// the worker door writes them as a raw little-endian f64 tail after the
	/// json, so a ten-thousand-row result never crosses as base64 or as ten
	/// thousand `JSONValue`s.
	public private(set) var outboundTail: [Double]

	/// a session over `rows` × `columns` with a default viewport.
	public init(rows: Int, columns: Int, viewport: SizeF = SizeF(width: 960, height: 520), scale: Float = 1) {
		model = SheetModel(rows: rows, columns: columns)
		self.viewport = viewport
		self.scale = scale
		palette = GridPalette()
		stats = SheetStats()
		accessibilityLabel = "Spreadsheet"
		lastFrame = []
		pendingRun = []
		pendingOffset = 0
		outboundTail = []
	}

	// MARK: - mount and viewport

	/// record the measured viewport and paint the first frame.
	public mutating func attach(width: Float, height: Float, scale: Float) {
		viewport = SizeF(width: max(1, width), height: max(1, height))
		self.scale = max(0.5, scale)
		render()
	}

	/// the last encoded display list.
	public var frameBytes: [UInt8] { lastFrame }

	/// encode and flush one frame.
	public mutating func render() {
		var encoder = DisplayListEncoder()
		let frame = model.resolve(width: viewport.width, height: viewport.height)
		GridRenderer.render(frame, scale: scale, palette: palette, into: &encoder)
		encoder.finish()
		lastFrame = encoder.bytes
		stats.frames += 1
		stats.lastFrameBytes = lastFrame.count
		stats.maxFrameBytes = max(stats.maxFrameBytes, lastFrame.count)
		encoder.flush()
		// the mirror is built from the same resolved frame, so the assistive
		// tree's window is the display list's window — never a second scroll
		// calculation that could disagree with what the canvas drew. the
		// signature skips the rebuild when the frame only re-encodes: a
		// cascade post changes no visible cell, and rebuilding 286 mirror
		// nodes for it would be the main-thread stall the worker exists to
		// avoid.
		let signature = "\(frame.firstScrollRow):\(frame.firstScrollColumn):\(frame.rows.count):\(frame.columns.count):\(frame.cells.count):\(model.selection.anchor.row):\(model.selection.anchor.column):\(model.selection.focus.row):\(model.selection.focus.column):\(model.engine.store.revision)"
		if signature != lastA11ySignature {
			lastA11ySignature = signature
			GridA11yMirror.flush(frame, label: accessibilityLabel, selection: model.selection)
		}
	}

	// MARK: - input

	/// scroll by a wheel delta in css pixels (positive scrolls right/down).
	public mutating func scroll(dx: Float, dy: Float) {
		model.scrollBy(rowPixels: Double(dy), columnPixels: Double(dx))
		render()
	}

	/// handle one canvas pointer frame: press, drag (selection), release.
	///
	/// attach/resize/wheel frames are handled here too, so the product's event
	/// hook stays a one-line forwarder.
	@discardableResult
	public mutating func handle(frame: CanvaInputFrame) -> Bool {
		stats.events += 1
		switch frame.op {
			case .attach:
				attach(width: frame.x, height: frame.y, scale: frame.pressure)
				return true
			case .resize:
				viewport = SizeF(width: max(1, frame.x), height: max(1, frame.y))
				scale = max(0.5, frame.pressure)
				render()
				return true
			case .wheel:
				// the shim reports the *inverse* of the browser's delta so a
				// native pan and a browser scroll agree; a positive tiltY is
				// therefore a downward scroll.
				scroll(dx: -frame.tiltX, dy: -frame.tiltY)
				return true
			case .down:
				guard let address = address(atX: frame.x, y: frame.y) else { return false }
				model.selection.select(address)
				render()
				return true
			case .move:
				guard let address = address(atX: frame.x, y: frame.y) else { return false }
				model.selection.extend(to: address)
				render()
				return true
			case .up, .cancel:
				return true
			case .action:
				return handle(action: frame.actionBytes)
			case .trap:
				// the audit gate's fault-injection door: read outside linear
				// memory so the dev hud's trap panel formats a real
				// `RuntimeError` (and, on an unstripped artifact, its
				// symbolized frames) rather than a simulated one.
				#if os(WASI)
				let pointer = UnsafeRawPointer(bitPattern: Int(frame.pointerID)) ?? UnsafeRawPointer(bitPattern: 1)!
				_ = pointer.load(as: UInt32.self)
				#endif
				return false
			default:
				return false
		}
	}

	/// handle a toolbar action name (`copy`, `paste-cursor`, `scroll-top`, ...).
	private mutating func handle(action bytes: [UInt8]) -> Bool {
		var name = ""
		for byte in bytes where byte >= 0x20 && byte < 0x7F { name.append(Character(Unicode.Scalar(byte))) }
		switch name {
			case "scroll-top":
				model.scrollTo(row: model.geometry.frozenRows)
				render()
				return true
			case "scroll-bottom":
				model.scrollTo(row: max(0, model.geometry.rows - 1))
				render()
				return true
			default:
				return false
		}
	}

	/// the cell under a css-pixel point, or `nil` over the chrome.
	public func address(atX x: Float, y: Float) -> CellAddress? {
		guard x >= model.geometry.gutterWidth, y >= model.geometry.headerHeight else { return nil }
		let frame = model.resolve(width: viewport.width, height: viewport.height)
		var rowIndex: Int?
		for row in frame.rows where y >= row.y && y < row.y + row.height {
			rowIndex = row.index
			break
		}
		var columnIndex: Int?
		for column in frame.columns where x >= column.x && x < column.x + column.width {
			columnIndex = column.index
			break
		}
		guard let rowIndex, let columnIndex else { return nil }
		return CellAddress(row: rowIndex, column: columnIndex)
	}

	// MARK: - the door

	/// handle one json request, returning one json response.
	///
	/// every response is an object; a failure is `{"error": "..."}` rather than
	/// a thrown error, because the js caller has to render it either way. the
	/// door never traps on a malformed request.
	public mutating func handleCall(_ request: String) -> String {
		outboundTail = []
		guard let root = try? JSONValue.parse(request), case .object(let object) = root else {
			return Self.failure("malformed request")
		}
		let op = Self.string(object, "op") ?? ""
		switch op {
			case "stats":
				return statsResponse()
			case "frame":
				return frameResponse()
			case "scroll":
				return scrollResponse(object)
			case "select":
				return selectResponse(object)
			case "tsv", "csv":
				return clipboardResponse(object, format: op == "tsv" ? .tsv : .csv)
			case "paste":
				return pasteResponse(object)
			case "cascade":
				return cascadeResponse(object)
			case "cascadeResult":
				return cascadeResultResponse(object)
			case "cell":
				return cellResponse(object)
			case "set":
				return setResponse(object)
			case "evaluate":
				let evaluated = model.engine.evaluateDirty()
				stats.evaluated += evaluated
				stats.lastEvaluated = evaluated
				stats.cycles = model.engine.lastCycleCount
				render()
				return Self.success(["evaluated": .number(Double(evaluated)), "cycles": .number(Double(model.engine.lastCycleCount))])
			default:
				return Self.failure("unknown op '" + op + "'")
		}
	}

	// MARK: - door ops

	private mutating func statsResponse() -> String {
		Self.success([
			"frames": .number(Double(stats.frames)),
			"rows": .number(Double(model.geometry.rows)),
			"columns": .number(Double(model.geometry.columns)),
			"lastFrameBytes": .number(Double(stats.lastFrameBytes)),
			"maxFrameBytes": .number(Double(stats.maxFrameBytes)),
			"cells": .number(Double(model.engine.store.populatedCellCount)),
			"chunks": .number(Double(model.engine.store.chunkCount)),
			"accountedBytes": .number(Double(model.engine.store.accountedBytes)),
			"formulas": .number(Double(model.engine.graph.formulaCount)),
			"dirty": .number(Double(model.engine.graph.dirtyCount)),
			"evaluated": .number(Double(stats.evaluated)),
			"lastEvaluated": .number(Double(stats.lastEvaluated)),
			"cycles": .number(Double(stats.cycles)),
			"cascadeCount": .number(Double(stats.cascadeCount)),
			"cascadeEvaluated": .number(Double(stats.cascadeEvaluated)),
			"cascadeApplied": .number(Double(stats.cascadeApplied)),
			"cascadeSum": .number(stats.cascadeSum),
			"cascadeMs": .number(stats.cascadeMs),
			"cascadeState": .string(stats.cascadeState),
			"workerPosts": .number(Double(stats.workerPosts)),
			"events": .number(Double(stats.events)),
			"seedRuns": .number(Double(stats.seedRuns)),
			"scrollRow": .number(Double(model.scroll.rowPixels / Double(model.geometry.rowHeight))),
			"firstRow": .number(Double(firstVisibleRow())),
			"firstColumn": .number(Double(firstVisibleColumn())),
			"selectionRow": .number(Double(model.selection.range.start.row)),
			"selectionColumn": .number(Double(model.selection.range.start.column)),
			"selectionRows": .number(Double(model.selection.range.end.row - model.selection.range.start.row + 1)),
			"selectionColumns": .number(Double(model.selection.range.end.column - model.selection.range.start.column + 1))
		])
	}

	/// the resolved visible window — the value the canvas painted and the
	/// mirror describes. the audit gate compares this to the mirror's DOM
	/// (same rows, same columns, same cell count, same text) without trusting
	/// either side's scroll arithmetic.
	private func frameResponse() -> String {
		let frame = model.resolve(width: viewport.width, height: viewport.height)
		let counts = GridA11yMirror.windowCounts(frame)
		var rows: [JSONValue] = []
		rows.reserveCapacity(frame.rows.count)
		for row in frame.rows { rows.append(.number(Double(row.index))) }
		var columns: [JSONValue] = []
		columns.reserveCapacity(frame.columns.count)
		for column in frame.columns { columns.append(.number(Double(column.index))) }
		var cells: [JSONValue] = []
		cells.reserveCapacity(frame.cells.count)
		for cell in frame.cells {
			cells.append(.object([
				"row": .number(Double(cell.row)),
				"column": .number(Double(cell.column)),
				"text": .string(cell.text),
			]))
		}
		return Self.success([
			"rows": .array(rows),
			"columns": .array(columns),
			"cells": .array(cells),
			"rowCount": .number(Double(counts.rows)),
			"columnCount": .number(Double(counts.columns)),
			"cellCount": .number(Double(counts.cells)),
			"populated": .number(Double(counts.populated)),
			"contentRows": .number(Double(frame.contentRows)),
			"contentColumns": .number(Double(frame.contentColumns)),
			"firstRow": .number(Double(frame.firstScrollRow)),
			"firstColumn": .number(Double(frame.firstScrollColumn)),
			"viewportWidth": .number(Double(frame.viewport.width)),
			"viewportHeight": .number(Double(frame.viewport.height)),
		])
	}

	private mutating func scrollResponse(_ object: [String: JSONValue]) -> String {
		if let row = Self.int(object, "row") {
			model.scrollTo(row: row, column: Self.int(object, "column"))
		} else {
			let rows = Self.int(object, "rows") ?? 0
			let columns = Self.int(object, "columns") ?? 0
			model.scrollBy(rowPixels: Double(rows) * Double(model.geometry.rowHeight),
				columnPixels: Double(columns) * Double(model.geometry.defaultColumnWidth))
		}
		render()
		return Self.success([
			"firstRow": .number(Double(firstVisibleRow())),
			"firstColumn": .number(Double(firstVisibleColumn()))
		])
	}

	private mutating func selectResponse(_ object: [String: JSONValue]) -> String {
		let row = Self.int(object, "row") ?? 0
		let column = Self.int(object, "column") ?? 0
		let rows = Self.int(object, "rows") ?? 1
		let columns = Self.int(object, "columns") ?? 1
		let start = CellAddress(row: max(0, row), column: max(0, column))
		let end = CellAddress(row: max(0, row + rows - 1), column: max(0, column + columns - 1))
		model.selection.anchor = start
		model.selection.focus = end
		render()
		return Self.success(["row": .number(Double(start.row)), "column": .number(Double(start.column))])
	}

	private mutating func clipboardResponse(_ object: [String: JSONValue], format: GridClipboard.Format) -> String {
		let range = Self.range(object, in: model)
		let rows = clipboardRows(range)
		return Self.success(["text": .string(GridClipboard.encode(rows, as: format)),
			"rows": .number(Double(rows.count)),
			"columns": .number(Double(rows.first?.count ?? 0))])
	}

	private mutating func pasteResponse(_ object: [String: JSONValue]) -> String {
		guard let text = Self.string(object, "text") else { return Self.failure("paste needs text") }
		let format: GridClipboard.Format = (Self.string(object, "format") ?? "tsv") == "csv" ? .csv : .tsv
		let anchor = CellAddress(row: max(0, Self.int(object, "row") ?? model.selection.range.start.row),
			column: max(0, Self.int(object, "column") ?? model.selection.range.start.column))
		let parsed = GridClipboard.parse(text, delimiter: format.delimiter)
		var cells = 0
		for (rowOffset, line) in parsed.enumerated() {
			for (columnOffset, field) in line.enumerated() {
				let address = CellAddress(row: anchor.row + rowOffset, column: anchor.column + columnOffset)
				guard address.row < model.geometry.rows, address.column < model.geometry.columns else { continue }
				let typed = GridClipboard.value(for: field)
				if let formula = typed.formula {
					model.engine.setFormula(formula, at: address)
				} else {
					model.engine.setValue(typed.value, at: address)
				}
				cells += 1
			}
		}
		var evaluated = 0
		if model.engine.graph.dirtyCount > 0, model.engine.graph.dirtyCount <= Self.inlineEvaluationLimit {
			evaluated = model.engine.evaluateDirty()
			stats.evaluated += evaluated
			stats.lastEvaluated = evaluated
		}
		render()
		return Self.success(["cells": .number(Double(cells)), "evaluated": .number(Double(evaluated))])
	}

	private mutating func cascadeResponse(_ object: [String: JSONValue]) -> String {
		let count = max(1, Self.int(object, "count") ?? 10_000)
		let seed = Self.double(object, "seed") ?? 1000
		if Self.bool(object, "evaluate") == true {
			// the worker's door: evaluate a detached cascade with the same
			// engine the sheet uses, and return the values the sheet installs.
			let result = Self.evaluateCascade(count: count, seed: seed)
			outboundTail = result.values
			return Self.success([
				"op": .string("cascadeResult"),
				"count": .number(Double(count)),
				"evaluated": .number(Double(result.evaluated)),
				"sum": .number(result.sum),
				"tailValues": .number(Double(result.values.count))
			])
		}
		// the main thread's door: hand the job to the one worker. the chain is
		// built *and* evaluated in the worker — parsing ten thousand formulas
		// here would be the very main-thread stall the worker exists to avoid.
		// the values come back through `webui_worker_result` and are installed
		// as column F's computed run.
		stats.cascadeCount = count
		stats.cascadeEvaluated = 0
		stats.cascadeApplied = 0
		stats.cascadeSum = 0
		let job = JSONValue.object([
			"op": .string("cascade"),
			"count": .number(Double(count)),
			"seed": .number(seed),
			"evaluate": .bool(true)
		]).serialize()
		let posted = post(job)
		stats.cascadeState = posted ? "posted" : "unavailable"
		stats.workerPosts += 1
		render()
		return Self.success(["posted": .bool(posted), "count": .number(Double(count)), "state": .string(stats.cascadeState)])
	}

	private mutating func cascadeResultResponse(_ object: [String: JSONValue]) -> String {
		var sum = 0.0
		guard case .array(let values)? = object["values"] else { return Self.failure("cascadeResult needs values") }
		var numbers: [Double] = []
		numbers.reserveCapacity(values.count)
		for value in values {
			if case .number(let number) = value { numbers.append(number) }
		}
		let written = model.engine.store.setNumberRun(numbers, column: Self.cascadeColumn, startRow: Self.cascadeStartRow)
		for value in numbers { sum += value }
		stats.cascadeState = "applied"
		stats.cascadeCount = max(stats.cascadeCount, written)
		stats.cascadeApplied = written
		stats.cascadeEvaluated = Self.int(object, "evaluated") ?? written
		stats.cascadeSum = Self.double(object, "sum") ?? sum
		stats.cascadeMs = Self.double(object, "ms") ?? 0
		render()
		return Self.success(["applied": .number(Double(written)), "ms": .number(stats.cascadeMs)])
	}

	private mutating func cellResponse(_ object: [String: JSONValue]) -> String {
		let address = CellAddress(row: Self.int(object, "row") ?? 0, column: Self.int(object, "column") ?? 0)
		let value = model.engine.value(at: address)
		var fields: [String: JSONValue] = [
			"row": .number(Double(address.row)),
			"column": .number(Double(address.column)),
			"display": .string(value.displayText),
			"isNumeric": .bool(value.isNumeric)
		]
		if let formula = model.engine.formulaSource(at: address) { fields["formula"] = .string(formula) }
		if let error = value.errorValue { fields["error"] = .string(error.displayText) }
		return Self.success(fields)
	}

	private mutating func setResponse(_ object: [String: JSONValue]) -> String {
		let address = CellAddress(row: Self.int(object, "row") ?? 0, column: Self.int(object, "column") ?? 0)
		if let formula = Self.string(object, "formula") {
			let parseError = model.engine.setFormula(formula, at: address)
			if let parseError { return Self.failure(parseError.description) }
		} else if let text = Self.string(object, "text") {
			let typed = GridClipboard.value(for: text)
			if let formula = typed.formula { model.engine.setFormula(formula, at: address) }
			else { model.engine.setValue(typed.value, at: address) }
		} else {
			return Self.failure("set needs formula or text")
		}
		if model.engine.graph.dirtyCount > 0, model.engine.graph.dirtyCount <= Self.inlineEvaluationLimit {
			stats.evaluated += model.engine.evaluateDirty()
		}
		render()
		return cellResponse(object)
	}

	// MARK: - clipboard

	/// the stored cells in `range`, row-major, clipped to the sheet.
	private func clipboardRows(_ range: CellRange) -> [[SparseCellStore.Cell]] {
		var rows: [[SparseCellStore.Cell]] = []
		for row in range.start.row...max(range.start.row, range.end.row) {
			var line: [SparseCellStore.Cell] = []
			for column in range.start.column...max(range.start.column, range.end.column) {
				line.append(model.engine.store.cell(row: row, column: column) ?? SparseCellStore.Cell())
			}
			rows.append(line)
		}
		return rows
	}

	// MARK: - the cascade

	/// evaluate a detached `count`-cell chain: `A1 = seed`, `A2 = A1 + 1`, …
	///
	/// this is the worker's whole job. it returns the values so the sheet that
	/// asked can install them, and the count so a caller can prove the engine
	/// actually evaluated the chain rather than echoing its length.
	public static func evaluateCascade(count: Int, seed: Double) -> (values: [Double], evaluated: Int, sum: Double) {
		let size = max(1, count)
		var engine = FormulaEngine(rows: size, columns: 1)
		engine.setValue(.number(seed), at: CellAddress(row: 0, column: 0))
		for index in 1..<size {
			engine.setFormula("=A\(index)+1", at: CellAddress(row: index, column: 0), markDirty: true)
		}
		let evaluated = engine.evaluateDirty()
		var values: [Double] = []
		values.reserveCapacity(size)
		var sum = 0.0
		for index in 0..<size {
			let value = engine.value(at: CellAddress(row: index, column: 0)).numberValue ?? 0
			values.append(value)
			sum += value
		}
		return (values, evaluated, sum)
	}

	/// the next request id the worker door carries.
	///
	/// the host keys its pending map by this id, so two in-flight jobs must
	/// never share one — a fixed `0` would make the second post overwrite the
	/// first's entry, re-dispatch the second job instead of the first, and drop
	/// one reply. the counter is a `Mutex` because a kernel may post from a
	/// timer callback and an input dispatch in the same turn; an
	/// `nonisolated(unsafe)` static would hand both the same id.
	private static let workerRequestCounter = Mutex<Int32>(0)

	/// hand a job to the host's single worker; `false` when no host worker is
	/// reachable (the native build, or a page that granted no `.worker`).
	private func post(_ text: String) -> Bool {
		let request = Self.workerRequestCounter.withLock { counter -> Int32 in
			counter += 1
			return counter
		}
		return text.utf8.withContiguousStorageIfAvailable { buffer in
			WebUIWorker.call(request: request, buffer.baseAddress, length: buffer.count) > 0
		} ?? false
	}

	/// apply one worker result envelope.
	///
	/// the engine's worker host delivers `{"ms":…,"result":{…}}`; the result is
	/// the same json the worker's door returned. the session installs the
	/// cascade values and repaints, which is what makes the off-thread compute
	/// visible without a reload.
	public mutating func handleWorkerResult(_ text: String, values: [Double] = []) -> Bool {
		guard let root = try? JSONValue.parse(text), case .object(let envelope) = root else { return false }
		let milliseconds = Self.double(envelope, "ms")
		guard case .object(let result)? = envelope["result"] else { return false }
		var fields = result
		if let milliseconds { fields["ms"] = .number(milliseconds) }
		guard Self.string(fields, "op") == "cascadeResult" else { return false }
		if !values.isEmpty {
			pendingRun = values
			pendingOffset = 0
			var sum = 0.0
			for value in values { sum += value }
			stats.cascadeEvaluated = Self.int(fields, "evaluated") ?? values.count
			stats.cascadeSum = Self.double(fields, "sum") ?? sum
			stats.cascadeMs = Self.double(fields, "ms") ?? 0
			stats.cascadeState = "applying"
			stats.cascadeApplied = 0
			applyPendingRun()
			return true
		}
		_ = cascadeResultResponse(fields)
		return true
	}

	/// install the next frame-sized slice of a worker run.
	///
	/// the engine calls the island's `webui_worker_pump` export once per
	/// animation frame after delivering a result; this returns `true` while
	/// more values remain, which is the engine's signal to keep pumping.
	@discardableResult
	public mutating func pumpWorkerResult() -> Bool {
		guard !pendingRun.isEmpty else { return false }
		applyPendingRun()
		return !pendingRun.isEmpty
	}

	private mutating func applyPendingRun() {
		guard !pendingRun.isEmpty else { return }
		let end = min(pendingRun.count, pendingOffset + Self.cascadeChunk)
		var slice: [Double] = []
		slice.reserveCapacity(end - pendingOffset)
		for index in pendingOffset..<end { slice.append(pendingRun[index]) }
		let written = model.engine.store.setNumberRun(slice, column: Self.cascadeColumn, startRow: Self.cascadeStartRow + pendingOffset)
		pendingOffset = end
		stats.cascadeApplied += written
		if pendingOffset >= pendingRun.count {
			pendingRun = []
			pendingOffset = 0
			stats.cascadeState = "applied"
		}
		render()
	}

	// MARK: - visible indices

	private func firstVisibleRow() -> Int {
		let first = model.geometry.frozenRows + Int(model.scroll.rowPixels / Double(model.geometry.rowHeight))
		return min(max(0, first), max(0, model.geometry.rows - 1))
	}

	private func firstVisibleColumn() -> Int {
		var column = model.geometry.frozenColumns
		let offset = model.scroll.columnPixels
		var x: Double = 0
		while column < model.geometry.columns {
			let width = Double(model.geometry.width(ofColumn: column))
			if x + width > offset { break }
			x += width
			column += 1
		}
		return min(max(0, column), max(0, model.geometry.columns - 1))
	}

	// MARK: - json helpers

	private static func success(_ fields: [String: JSONValue]) -> String {
		JSONValue.object(fields).serialize()
	}

	private static func failure(_ message: String) -> String {
		JSONValue.object(["error": .string(message)]).serialize()
	}

	private static func string(_ object: [String: JSONValue], _ key: String) -> String? {
		if case .string(let value)? = object[key] { return value }
		return nil
	}

	private static func int(_ object: [String: JSONValue], _ key: String) -> Int? {
		if case .number(let value)? = object[key] { return Int(value) }
		if case .string(let text)? = object[key] { return Int(text) }
		return nil
	}

	private static func double(_ object: [String: JSONValue], _ key: String) -> Double? {
		if case .number(let value)? = object[key] { return value }
		if case .string(let text)? = object[key] { return Double(text) }
		return nil
	}

	private static func bool(_ object: [String: JSONValue], _ key: String) -> Bool? {
		if case .bool(let value)? = object[key] { return value }
		return nil
	}

	private static func range(_ object: [String: JSONValue], in model: SheetModel) -> CellRange {
		let row = int(object, "row") ?? model.selection.range.start.row
		let column = int(object, "column") ?? model.selection.range.start.column
		let rows = max(1, int(object, "rows") ?? (model.selection.range.end.row - model.selection.range.start.row + 1))
		let columns = max(1, int(object, "columns") ?? (model.selection.range.end.column - model.selection.range.start.column + 1))
		let start = CellAddress(row: max(0, row), column: max(0, column))
		let end = CellAddress(row: min(model.geometry.rows - 1, start.row + rows - 1),
			column: min(model.geometry.columns - 1, start.column + columns - 1))
		return CellRange(start: start, end: end)
	}
}
