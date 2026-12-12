// the canvas grid renderer (d14).
//
// the renderer turns one ``ResolvedGridFrame`` into graphics primitives. it
// never reads the store, never allocates a cell, and never looks at a row
// outside the frame — which is exactly why a million-row document costs the
// same frame as a hundred-row one.
//
// text is a first-class display-list primitive (opcode `0x07` in the WDL1
// stream, `fillText` in ``GraphicsContext``): a spreadsheet without text is a
// grid of rectangles, and the alternative — a DOM node per cell — is the
// 1,500-node ceiling this design exists to stay under.
//
// the chrome is drawn in one pass before the cells (headers, grid lines,
// selection), so a partially scrolled first row is clipped by the display
// list's clip stack rather than drawn over the header.

import WebUICanvas
import WebUIWire

// MARK: - GridPalette

/// the sheet's colours.
public struct GridPalette: Sendable {
	/// the data area's fill.
	public var cellBackground: RGBA8
	/// the header band's fill.
	public var headerBackground: RGBA8
	/// the frozen-corner fill.
	public var cornerBackground: RGBA8
	/// the grid line.
	public var gridLine: RGBA8
	/// the header text.
	public var headerText: RGBA8
	/// the cell text.
	public var text: RGBA8
	/// text that carries a formula error.
	public var errorText: RGBA8
	/// the selection's translucent fill.
	public var selectionFill: RGBA8
	/// the selection's border.
	public var selectionBorder: RGBA8
	/// the line separating frozen panes from the scrolling region.
	public var frozenDivider: RGBA8

	/// the sheet's colours, each overridable.
	///
	/// every default is the light appearance's resolved token, so `GridPalette()`
	/// is the light sheet and ``init(appearance:)`` is the same sheet for a dark
	/// page. the renderer names no colour literal of its own.
	public init(
		cellBackground: RGBA8 = SurfacePalette(appearance: .light).backgroundRaised,
		headerBackground: RGBA8 = SurfacePalette(appearance: .light).background,
		cornerBackground: RGBA8 = SurfacePalette(appearance: .light).color(.backgroundSubtle),
		gridLine: RGBA8 = SurfacePalette(appearance: .light).border,
		headerText: RGBA8 = SurfacePalette(appearance: .light).textMuted,
		text: RGBA8 = SurfacePalette(appearance: .light).text,
		errorText: RGBA8 = SurfacePalette(appearance: .light).color(.danger),
		selectionFill: RGBA8 = SurfacePalette(appearance: .light).translucent(.primary, alpha: 26),
		selectionBorder: RGBA8 = SurfacePalette(appearance: .light).accent,
		frozenDivider: RGBA8 = SurfacePalette(appearance: .light).borderStrong
	) {
		self.cellBackground = cellBackground
		self.headerBackground = headerBackground
		self.cornerBackground = cornerBackground
		self.gridLine = gridLine
		self.headerText = headerText
		self.text = text
		self.errorText = errorText
		self.selectionFill = selectionFill
		self.selectionBorder = selectionBorder
		self.frozenDivider = frozenDivider
	}

	/// the sheet's colours resolved from the design sheet for `appearance`.
	///
	/// one slot per surface role: the data area is the raised surface, the
	/// header bands the page and subtle surfaces, the rules the border tokens,
	/// text the text tokens, and the selection the brand accent at two alphas.
	public init(appearance: ThemeAppearance) {
		let surface = SurfacePalette(appearance: appearance)
		self.init(
			cellBackground: surface.backgroundRaised,
			headerBackground: surface.background,
			cornerBackground: surface.color(.backgroundSubtle),
			gridLine: surface.border,
			headerText: surface.textMuted,
			text: surface.text,
			errorText: surface.color(.danger),
			selectionFill: surface.translucent(.primary, alpha: 26),
			selectionBorder: surface.accent,
			frozenDivider: surface.borderStrong
		)
	}
}

// MARK: - GridRenderer

/// the display-list producer for a resolved sheet frame.
public enum GridRenderer {

	/// draw one frame through `context`, scaled by `scale` device pixels per
	/// css pixel.
	///
	/// the transform is set once (identity × scale), so every primitive below
	/// is in css pixels and the client's canvas is crisp at any dpr. the clip
	/// stack confines the scrolling region so a partial row cannot paint over
	/// the frozen header.
	public static func render<C: GraphicsContext>(
		_ frame: ResolvedGridFrame,
		scale: Float,
		palette: GridPalette = GridPalette(),
		into context: inout C
	) {
		context.setTransform(AffineTransform2D(a: scale, b: 0, c: 0, d: scale, tx: 0, ty: 0))
		context.fillRect(RectF(x: 0, y: 0, width: frame.viewport.width, height: frame.viewport.height),
			color: palette.cellBackground)

		drawHeaders(frame, palette: palette, into: &context)
		drawGridLines(frame, palette: palette, into: &context)

		context.save()
		context.clipRect(RectF(
			x: frame.gutterWidth,
			y: frame.headerHeight,
			width: max(0, frame.viewport.width - frame.gutterWidth),
			height: max(0, frame.viewport.height - frame.headerHeight)
		))
		if let selection = frame.selectionRect {
			context.fillRect(selection, color: palette.selectionFill)
			drawSelectionBorder(selection, color: palette.selectionBorder, into: &context)
		}
		for cell in frame.cells {
			drawCell(cell, palette: palette, fontSize: frame.fontSize, into: &context)
		}
		context.restore()

		drawFrozenDividers(frame, palette: palette, into: &context)
	}

	// MARK: - chrome

	private static func drawHeaders<C: GraphicsContext>(
		_ frame: ResolvedGridFrame,
		palette: GridPalette,
		into context: inout C
	) {
		// the column-letter band and the row-number gutter
		context.fillRect(RectF(x: 0, y: 0, width: frame.viewport.width, height: frame.headerHeight),
			color: palette.headerBackground)
		context.fillRect(RectF(x: 0, y: 0, width: frame.gutterWidth, height: frame.viewport.height),
			color: palette.headerBackground)
		context.fillRect(RectF(x: 0, y: 0, width: frame.gutterWidth, height: frame.headerHeight),
			color: palette.cornerBackground)

		let size = max(10, frame.fontSize - 1)
		for column in frame.columns {
			let letter = CellAddress.columnLabel(column.index)
			context.fillText(letter, x: column.x + column.width / 2, y: frame.headerHeight / 2,
				size: size, alignment: .center, color: palette.headerText)
		}
		for row in frame.rows {
			let number = String(row.index + 1)
			context.fillText(number, x: frame.gutterWidth - 8, y: row.y + row.height / 2,
				size: size, alignment: .right, color: palette.headerText)
		}
	}

	private static func drawGridLines<C: GraphicsContext>(
		_ frame: ResolvedGridFrame,
		palette: GridPalette,
		into context: inout C
	) {
		let thickness: Float = 1
		context.save()
		context.clipRect(RectF(
			x: frame.gutterWidth,
			y: frame.headerHeight,
			width: max(0, frame.viewport.width - frame.gutterWidth),
			height: max(0, frame.viewport.height - frame.headerHeight)
		))
		for row in frame.rows {
			let y = row.y + row.height - thickness
			context.fillRect(RectF(x: frame.gutterWidth, y: y,
				width: max(0, frame.viewport.width - frame.gutterWidth), height: thickness),
				color: palette.gridLine)
		}
		for column in frame.columns {
			let x = column.x + column.width - thickness
			context.fillRect(RectF(x: x, y: frame.headerHeight,
				width: thickness, height: max(0, frame.viewport.height - frame.headerHeight)),
				color: palette.gridLine)
		}
		// the header rules
		context.fillRect(RectF(x: 0, y: frame.headerHeight - thickness, width: frame.viewport.width, height: thickness),
			color: palette.gridLine)
		context.fillRect(RectF(x: frame.gutterWidth - thickness, y: 0, width: thickness, height: frame.viewport.height),
			color: palette.gridLine)
		context.restore()
	}

	private static func drawFrozenDividers<C: GraphicsContext>(
		_ frame: ResolvedGridFrame,
		palette: GridPalette,
		into context: inout C
	) {
		let thickness: Float = 2
		if frame.frozenRowCount > 0, let lastFrozen = frame.rows.last(where: { $0.frozen }) {
			context.fillRect(RectF(x: 0, y: lastFrozen.y + lastFrozen.height - thickness / 2,
				width: frame.viewport.width, height: thickness), color: palette.frozenDivider)
		}
		if frame.frozenColumnCount > 0, let lastFrozen = frame.columns.last(where: { $0.frozen }) {
			context.fillRect(RectF(x: lastFrozen.x + lastFrozen.width - thickness / 2, y: 0,
				width: thickness, height: frame.viewport.height), color: palette.frozenDivider)
		}
	}

	// MARK: - cells

	private static func drawCell<C: GraphicsContext>(
		_ cell: ResolvedGridFrame.Cell,
		palette: GridPalette,
		fontSize: Float,
		into context: inout C
	) {
		let padding: Float = 6
		let colour = cell.isError ? palette.errorText : palette.text
		switch cell.alignment {
			case .right:
				context.fillText(cell.text, x: cell.rect.maxX - padding, y: cell.rect.y + cell.rect.height / 2,
					size: fontSize, alignment: .right, color: colour)
			case .center:
				context.fillText(cell.text, x: cell.rect.x + cell.rect.width / 2, y: cell.rect.y + cell.rect.height / 2,
					size: fontSize, alignment: .center, color: colour)
			case .left:
				context.fillText(cell.text, x: cell.rect.x + padding, y: cell.rect.y + cell.rect.height / 2,
					size: fontSize, alignment: .left, color: colour)
		}
	}

	private static func drawSelectionBorder<C: GraphicsContext>(
		_ rect: RectF,
		color: RGBA8,
		into context: inout C
	) {
		let thickness: Float = 2
		context.fillRect(RectF(x: rect.x, y: rect.y, width: rect.width, height: thickness), color: color)
		context.fillRect(RectF(x: rect.x, y: rect.maxY - thickness, width: rect.width, height: thickness), color: color)
		context.fillRect(RectF(x: rect.x, y: rect.y, width: thickness, height: rect.height), color: color)
		context.fillRect(RectF(x: rect.maxX - thickness, y: rect.y, width: thickness, height: rect.height), color: color)
	}
}
