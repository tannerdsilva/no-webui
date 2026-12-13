// SheetsLite: the d14 proof document (d14).
//
// one sheet, a million rows by a hundred columns, a frozen header row and a
// frozen first column, a 200-row live table whose totals and statuses are
// formulas, and the F column reserved for the ten-thousand-cell cascade the
// worker computes. the body is markup — ten nodes — and every cell after
// mount is a display-list primitive, not a DOM node.
//
// the seed is here, in the library, rather than in the island, for the same
// reason CanvaLite's body is: the server-rendered fallback and the mounted
// artifact must be the same document, and a test can seed the same sheet
// without a browser.

import WebUICanvas
import WebUIWire

// MARK: - SheetsAction

/// the sheet's gfx verbs: the two the toolbar's scroll buttons carry and the
/// artifact's action door reduces.
///
/// the verb is the wire spelling the surface shim reads out of
/// `data-gfx-action`, so the button's attribute and the reducer's case are one
/// declaration; a verb the shim cannot resolve is one the enum does not carry.
public enum SheetsAction: String, GfxAction {
	/// jump to the first row.
	case scrollTop = "scroll-top"
	/// jump to the last row.
	case scrollBottom = "scroll-bottom"

	/// the verb string the shim matches.
	public var wireVerb: String { rawValue }
}

// MARK: - SheetsStyle

/// the sheet chrome's closed style catalog, co-located with the markup it dresses.
///
/// every rule the region can render is one `Style`, in the order the declarations
/// were written, so the document's harvest compiles the same declarations into
/// `@layer host` wherever the region paints — the server fallback and the mounted
/// artifact carry one catalog, not two copies.
///
/// the class names these rules replace were `sheet`, `sheet__bar`, … and two of
/// them collided with the shipped design system: `designer/assets/design-system.css`
/// already declares `.sheet` (its bottom-sheet component: `position: absolute`,
/// `bottom: 0`, `box-shadow`, …) and `.sheet__title` (`font-size: var(--font-size-base)`,
/// its own colour). the grid's chrome was therefore dressed by two rules at once,
/// and the bottom-sheet rule won the properties the page's copy did not redeclare.
/// addressing the rules by their own style token removes the collision by
/// construction: nothing in this region names a class the sheet already styles.
///
/// the catalog is a compile-time `@StyleScope` fold. every member is a closed
/// `Style([...])` literal — ``meta`` included, which is why it is stored rather
/// than computed — so the synthesized `writeStyles(into:)` appends the sheet's
/// bytes instead of walking declarations and re-folding the class tokens at run
/// time.
@StyleScope
public enum SheetsStyle {

	/// the region frame: a column that fills its mount and clips its canvas.
	public static let sheet = Style([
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
		.padding(vertical: 1, horizontal: 2),
		.borderBottom(.hairline, color: .border),
		.background(.backgroundSubtle),
		.flexWrap(.wrap),
	])

	/// the sheet's name in the toolbar.
	public static let title = Style([
		.fontSize(.xs),
		.fontWeight(.semibold),
	])

	/// the address-space readout beside the name.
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
		.cursor(.cell),
		.outline(.none),
	])

	/// the status line under the canvas.
	public static let status = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		.gap(2),
		.padding(vertical: 1, horizontal: 2),
		.borderTop(.hairline, color: .border),
		.fontSize(.xs),
		.color(.textMuted),
		.background(.backgroundRaised),
	])

	/// the live counter in the status line.
	public static let stat = Style([
		.fontFamily(.mono),
		.color(.text),
	])

	/// the keyboard hint in the status line.
	public static let hint = Style([
		.color(.textMuted),
	])
}

// MARK: - SheetsLite

/// the proof sheet's document, seed and chrome.
public enum SheetsLite {

	/// the island's capability name and asset alias stem.
	public static let islandName = "workspaces"

	/// the sheet's identity as a value: the grant, the artifact url the engine
	/// fetches, the three hostcall doors and the resize flag.
	///
	/// a page mounts from this handle (`RuntimeConfig(islands:)` and
	/// `IslandMount`) instead of naming the alias, and the product's
	/// `InteractiveIsland` conformance reads `name`/`capabilities`/`resizes`
	/// from it, so the grant the plugin audits and the page's grant are one
	/// declaration.
	public static let handle = IslandHandle(
		name: islandName,
		capabilities: [.graphics, .input, .worker],
		resizes: true
	)

	/// the sheet's address space.
	public static let rows = 1_000_000
	/// the sheet's address space.
	public static let columns = 100

	/// how many table rows the seed populates with formulas.
	public static let tableRows = 200

	// MARK: - seeding

	/// seed the demo table: a header, `tableRows` rows of literals, and two
	/// formulas per row (a total and a status).
	///
	/// the formulas are real graph edges, so editing a Units cell recomputes
	/// its row's Total and Status through the same dirty dag the worker uses.
	/// they are evaluated inline at seed time because four hundred cells is
	/// well under the session's inline threshold — the worker is for cascades,
	/// not for every keystroke.
	public static func seed(_ model: inout SheetModel, tableRows: Int = tableRows) {
		var geometry = model.geometry
		geometry.columnWidths = [0: 150, 1: 96, 2: 104, 3: 128, 4: 116, 5: 120]
		geometry.frozenRows = 1
		geometry.frozenColumns = 1
		model.geometry = geometry

		let headers = ["Region", "Units", "Price", "Total", "Status", "Chain"]
		for (column, title) in headers.enumerated() {
			model.engine.setValue(.text(title), at: CellAddress(row: 0, column: column))
		}

		for row in 1...max(1, tableRows) {
			let units = Double(5 + (row * 37) % 97)
			let price = 9.5 + Double(row % 23) * 2.5
			model.engine.setValue(.text("R-" + padded(row)), at: CellAddress(row: row, column: 0))
			model.engine.setValue(.number(units), at: CellAddress(row: row, column: 1))
			model.engine.setValue(.number(price), at: CellAddress(row: row, column: 2))
			model.engine.setFormula("=B\(row + 1)*C\(row + 1)", at: CellAddress(row: row, column: 3))
			model.engine.setFormula("=IF(D\(row + 1)>1500,\"OK\",\"REVIEW\")", at: CellAddress(row: row, column: 4))
		}
		model.engine.evaluateDirty()
		model.selection.select(CellAddress(row: 1, column: 0))
		model.setScroll(rowPixels: 0, columnPixels: 0)
	}

	/// `7` → `007`; a stable three-digit row label.
	private static func padded(_ value: Int) -> String {
		var text = String(value)
		while text.count < 3 { text = "0" + text }
		return text
	}

	// MARK: - the document

	/// the region body for a mounted session: the same chrome the server
	/// fallback renders, at the session's own address space. two integers, not
	/// the session — the artifact's copy of a session value is measurable in an
	/// embedded build.
	public static func region(rows: Int, columns: Int, width: Int?) -> ViewNode {
		chrome(rows: rows, columns: columns)
	}

	/// the region body: a toolbar, the canvas surface and a status line.
	///
	/// ten elements, one of them the canvas. the sheet's 1M rows exist only in
	/// the display list.
	public static func body(_ input: String, width: Int?) -> ViewNode {
		let config = SheetsLiteConfig.decode(input)
		return chrome(rows: config.rows, columns: config.columns)
	}

	/// the chrome the server-rendered fallback and the mounted artifact share.
	private static func chrome(rows: Int, columns: Int) -> ViewNode {
		return Div {
			Div {
				Element(.span) { Text("SheetsLite") }.styled(SheetsStyle.title)
				Element(.span, [
					.custom(name: "data-sheet-rows", value: String(rows)),
					.custom(name: "data-sheet-columns", value: String(columns)),
				]) { Text(rowsLabel(rows) + " × " + String(columns) + " columns") }.styled(SheetsStyle.meta)
				Element(.button, [
					.sheetClass(ControlClass.button),
					.sheetClass(ControlClass.buttonGhost),
					.sheetClass(ControlClass.buttonSmall),
					.custom(name: SheetsAction.scrollTop.attributeName, value: SheetsAction.scrollTop.wireVerb),
					.type("button"),
				]) { Text("Top") }
				Element(.button, [
					.sheetClass(ControlClass.button),
					.sheetClass(ControlClass.buttonGhost),
					.sheetClass(ControlClass.buttonSmall),
					.custom(name: SheetsAction.scrollBottom.attributeName, value: SheetsAction.scrollBottom.wireVerb),
					.type("button"),
				]) { Text("Bottom") }
			}.styled(SheetsStyle.bar)
			Div {
				Element(.canvas, [
					.data(name: "webui-gfx", value: GfxSurfaceKind.sheet.rawValue),
					.custom(name: "data-gfx-island", value: handle.name),
					.tabindex(0),
					.role(.img),
					.aria([.label("SheetsLite spreadsheet, one million rows")]),
				]).styled(SheetsStyle.canvas)
			}.styled(SheetsStyle.surface)
			Div {
				Element(.span, [
					.custom(name: "data-sheet-status", value: "ready"),
				]) { Text("scroll · select · copy") }.styled(SheetsStyle.stat)
				Element(.span) {
					Text("frozen header · 1,000,000 rows · lazy formula worker")
				}.styled(SheetsStyle.hint)
			}.styled(SheetsStyle.status)
		}.styled(SheetsStyle.sheet)
	}

	/// `1000000` → `1,000,000` without a locale formatter.
	static func rowsLabel(_ rows: Int) -> String {
		var digits = Array(String(max(0, rows)))
		var grouped: [Character] = []
		while digits.count > 3 {
			let tail = digits.suffix(3)
			digits.removeLast(3)
			grouped.insert(contentsOf: [","] + Array(tail), at: 0)
		}
		return String(digits) + String(grouped)
	}
}

// MARK: - SheetCompute

/// the sheet's opaque worker protocol (N3b).
///
/// `webui_worker_exec` is one byte array in and one byte array out. the
/// request names the cascade the worker should evaluate; the answer carries
/// the count it evaluated, the checksum, and the run's values. both layouts
/// are big-endian (the house wire convention `HostEvent` and the typed island
/// payload already use):
///
///   request   count u32 | seed f64
///   answer    evaluated u32 | count u32 | sum f64 | count × f64 values
///
/// the answer's `evaluated` is what the engine actually ran (the chain's
/// length minus the seed cell), so a caller can prove the worker did the work
/// rather than echoing the request.
public enum SheetCompute {

	/// one compute request: the cascade's size and its seed.
	public struct Request: Sendable {
		/// how many cells the run should hold.
		public var count: Int
		/// the first cell's value.
		public var seed: Double

		public init(count: Int = 10_000, seed: Double = 1000) {
			self.count = count
			self.seed = seed
		}
	}

	/// one compute answer: the evaluated count, the checksum and the run.
	public struct Output: Sendable {
		/// cells the engine evaluated.
		public var evaluated: Int
		/// the sum of the run's values.
		public var sum: Double
		/// the run, row-major.
		public var values: [Double]

		public init(evaluated: Int, sum: Double, values: [Double]) {
			self.evaluated = evaluated
			self.sum = sum
			self.values = values
		}
	}

	/// the largest run one answer can carry inside the ABI's 256 KiB worker
	/// buffer: `16 + 8 × count` must fit `WorkerOutput.capacity - 4`.
	public static let maximumCount = 30_000

	/// the request's bytes: `count u32` then `seed f64`.
	public static func encode(_ request: Request) -> [UInt8] {
		var writer = ByteWriter()
		writer.writeUInt32(UInt32(clamping: request.count))
		writer.writeDouble(request.seed)
		return writer.bytes
	}

	/// decode a request; `nil` on any malformation.
	public static func decodeRequest(_ bytes: [UInt8]) -> Request? {
		var reader = ByteReader(bytes)
		guard let count = try? reader.readUInt32(), let seed = try? reader.readDouble(), reader.finish() else {
			return nil
		}
		return Request(count: Int(count), seed: seed)
	}

	/// the answer's bytes: `evaluated u32 | count u32 | sum f64 | values`.
	public static func encode(_ output: Output) -> [UInt8] {
		var writer = ByteWriter()
		writer.writeUInt32(UInt32(clamping: output.evaluated))
		writer.writeUInt32(UInt32(clamping: output.values.count))
		writer.writeDouble(output.sum)
		for value in output.values { writer.writeDouble(value) }
		return writer.bytes
	}

	/// decode an answer; `nil` when the declared count does not fit the bytes.
	public static func decodeOutput(_ bytes: [UInt8]) -> Output? {
		var reader = ByteReader(bytes)
		guard let evaluated = try? reader.readUInt32(),
		      let declared = try? reader.readUInt32(),
		      let sum = try? reader.readDouble() else {
			return nil
		}
		let count = Int(declared)
		guard count >= 0, count <= reader.remaining / 8 else { return nil }
		var values: [Double] = []
		values.reserveCapacity(count)
		for _ in 0..<count {
			guard let value = try? reader.readDouble() else { return nil }
			values.append(value)
		}
		guard reader.finish() else { return nil }
		return Output(evaluated: Int(evaluated), sum: sum, values: values)
	}

	/// run one request: the cascade the sheet's worker exists for.
	public static func compute(_ bytes: [UInt8]) -> [UInt8] {
		guard let request = decodeRequest(bytes) else {
			return encode(Output(evaluated: 0, sum: 0, values: []))
		}
		let count = max(1, min(request.count, maximumCount))
		let run = SheetSession.evaluateCascade(count: count, seed: request.seed)
		return encode(Output(evaluated: run.evaluated, sum: run.sum, values: run.values))
	}
}

// MARK: - SheetsLiteConfig

/// the mount input's address space.
public struct SheetsLiteConfig: Sendable {
	/// the requested rows (clamped to the proof sheet's ceiling).
	public var rows: Int
	/// the requested columns.
	public var columns: Int

	public init(rows: Int = SheetsLite.rows, columns: Int = SheetsLite.columns) {
		self.rows = max(1, min(rows, SheetsLite.rows))
		self.columns = max(1, min(columns, SheetsLite.columns))
	}

	/// decode `{"rows":…,"columns":…}`; a malformed input keeps the defaults.
	public static func decode(_ input: String) -> SheetsLiteConfig {
		guard let root = try? JSONValue.parse(input), case .object(let object) = root else {
			return SheetsLiteConfig()
		}
		var config = SheetsLiteConfig()
		if case .number(let rows)? = object["rows"] { config.rows = max(1, min(Int(rows), SheetsLite.rows)) }
		if case .number(let columns)? = object["columns"] { config.columns = max(1, min(Int(columns), SheetsLite.columns)) }
		return config
	}
}
