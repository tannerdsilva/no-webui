import Testing
import WebUICanvas
import WebUIWire
import WebUIWorkspaces

// the typed-identity door on the d21 accessibility mirrors.
//
// a mirror's ids used to be respelled from loop indices on every flush
// (`r4c1`, `b2r0`). an ``IDToken`` turns the identity into a value the page
// already declared: the mirror's root, rows, cells, blocks and inline runs all
// derive from it, so the same node keeps the same id across a re-flush, a
// replica, and the server-rendered fallback. the assertions below are exact
// bytes — the token's `domID`, the json `key` field, and the markup `id`
// attribute are held against each other, which is the whole claim.
//
// the second suite pins the palette seam the renderers now draw through: a
// dark frame resolves the `[data-theme="dark"]` tokens rather than the light
// literals the renderers used to carry.

@Suite("a11y mirror identity")
struct A11yMirrorIdentityTests {

	/// one token standing in for a page-declared identity.
	private let token = IDToken(rawHash: 0x1234_5678_9abc_def0)

	private func seededSheet() -> SheetModel {
		var model = SheetModel(rows: SheetsLite.rows, columns: SheetsLite.columns)
		SheetsLite.seed(&model)
		return model
	}

	// MARK: - grid

	@Test("the grid root serializes the token's dom id into both transports")
	func gridRootToken() throws {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, selection: model.selection, token: token)

		#expect(mirror.root.token == token)
		#expect(mirror.root.domID == token.domID)
		#expect(mirror.root.key == nil)

		// the json `key` is the token's spelling, parsed rather than grepped.
		let parsed = try JSONValue.parse(mirror.json)
		var rootKey: String?
		if case .object(let root) = parsed, case .string(let key)? = root["key"] { rootKey = key }
		#expect(rootKey == token.domID)

		// the ssr fallback carries the same spelling as the container id.
		#expect(mirror.markup.contains("id=\"webui-a11y-" + token.domID + "\""))
		#expect(mirror.markup.contains("role=\"grid\""))
	}

	@Test("grid rows and cells derive from the grid token")
	func gridChildTokens() throws {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, token: token)

		let firstRow = try #require(frame.rows.first)
		let firstColumn = try #require(frame.columns.first)
		let rowNode = try #require(mirror.root.children.first)
		let rowToken = token.child(firstRow.index)
		#expect(rowNode.token == rowToken)
		#expect(rowNode.domID == rowToken.domID)

		let cellNode = try #require(rowNode.children.first)
		let cellToken = rowToken.child(firstColumn.index)
		#expect(cellNode.token == cellToken)
		// the readable key stays beside the token as the token-less fallback.
		#expect(cellNode.key != nil)
		#expect(cellNode.domID == cellToken.domID)
	}

	@Test("a token-backed mirror is identical across builds")
	func gridTokenStable() {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let first = GridA11yMirror.mirror(frame, selection: model.selection, token: token)
		let second = GridA11yMirror.mirror(frame, selection: model.selection, token: token)
		#expect(first.json == second.json)
		#expect(first.markup == second.markup)
	}

	@Test("the active cell's key is its derived token")
	func gridActiveToken() throws {
		var model = seededSheet()
		model.selection.select(CellAddress(row: 3, column: 0))
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, selection: model.selection, token: token)

		let active = mirror.root.children
			.flatMap { $0.children }
			.filter { $0.active }
		#expect(active.count == 1)
		let cell = try #require(active.first)
		#expect(mirror.activeKey == cell.domID)
		#expect(cell.domID?.hasPrefix("i-") == true)
		#expect(mirror.markup.contains("aria-activedescendant=\"webui-a11y-" + (cell.domID ?? "") + "\""))
	}

	@Test("a mirror without a token keeps its readable keys")
	func gridUntokenized() {
		let model = seededSheet()
		let frame = model.resolve(width: 960, height: 520)
		let mirror = GridA11yMirror.mirror(frame, selection: model.selection)
		#expect(mirror.root.token == nil)
		#expect(mirror.root.domID == nil)
		#expect(mirror.markup.contains("id=\"webui-a11y-r1c1\""))
	}

	// MARK: - document

	@Test("the document root and its blocks carry derived tokens")
	func documentTokens() throws {
		let document = DocsLite.seedDocument()
		let snapshot = document.snapshot()
		let mirror = DocA11yMirror.mirror(snapshot, label: "DocsLite editor", token: token)

		#expect(mirror.root.token == token)
		#expect(mirror.root.domID == token.domID)
		#expect(mirror.markup.contains("id=\"webui-a11y-" + token.domID + "\""))
		#expect(mirror.json.contains("\"key\":\"" + token.domID + "\""))

		// block zero's token is the document token folded with its index.
		let firstBlock = try #require(mirror.root.children.first)
		#expect(firstBlock.token == token.child(0))
		#expect(firstBlock.domID == token.child(0).domID)
		// the block's readable key survives underneath the token.
		#expect(firstBlock.key == "b0")
	}

	@Test("an inline run derives from its block's token")
	func documentRunTokens() throws {
		let document = DocsLite.seedDocument()
		let snapshot = document.snapshot()
		let mirror = DocA11yMirror.mirror(snapshot, token: token)

		// the seeded document starts with a heading that carries inline runs,
		// and no list fold precedes it, so its child index is its snapshot index.
		let block = try #require(mirror.root.children.first)
		let run = try #require(block.children.first)
		#expect(run.key == "b0r0")
		#expect(run.token == token.child(0).child(0))
		#expect(run.domID == token.child(0).child(0).domID)
	}

	@Test("a token-less document mirror keeps its readable keys")
	func documentUntokenized() {
		let document = DocsLite.seedDocument()
		let mirror = DocA11yMirror.mirror(document.snapshot())
		#expect(mirror.root.token == nil)
		#expect(mirror.markup.contains("id=\"webui-a11y-b0\""))
	}
}

// MARK: - the palette seam

@Suite("workspace palette appearance")
struct WorkspacePaletteAppearanceTests {

	@Test("the grid palette resolves the sheet's dark tokens")
	func gridPaletteAppearance() {
		let dark = GridPalette(appearance: .dark)
		let light = GridPalette(appearance: .light)
		let darkSurface = SurfacePalette(appearance: .dark)
		let lightSurface = SurfacePalette(appearance: .light)

		#expect(dark.cellBackground == darkSurface.backgroundRaised)
		#expect(dark.headerBackground == darkSurface.background)
		#expect(dark.gridLine == darkSurface.border)
		#expect(dark.headerText == darkSurface.textMuted)
		#expect(dark.text == darkSurface.text)
		#expect(dark.errorText == darkSurface.color(.danger))
		#expect(dark.selectionBorder == darkSurface.accent)
		#expect(dark.cellBackground != light.cellBackground)

		// the memberwise defaults are the light sheet.
		let defaults = GridPalette()
		#expect(defaults.cellBackground == lightSurface.backgroundRaised)
		#expect(defaults.gridLine == lightSurface.border)
		#expect(defaults.text == lightSurface.text)
		#expect(defaults.selectionFill == lightSurface.translucent(.primary, alpha: 26))
	}

	@Test("the canvas renderer fills a dark frame with the dark surface")
	func canvaDarkFrame() {
		let dark = SurfacePalette(appearance: .dark)
		let scene = CanvaScene(shapes: [
			CanvaShape(id: 0, center: PointF(x: 50, y: 25), size: SizeF(width: 100, height: 50),
					   color: dark.accent),
		])
		let camera = CanvasCamera(viewport: SizeF(width: 400, height: 300), zoom: 1, dpr: 1, offset: .zero)
		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(showGrid: false),
			palette: dark,
			into: &recording
		)
		#expect(recording.primitives[1] == .fillRect(camera.frustum, dark.background))
		#expect(dark.background != SurfacePalette(appearance: .light).background)

		// the export path takes the same palette.
		let size = SizeF(width: 400, height: 300)
		var export = RecordingGraphicsContext()
		CanvaRenderer.renderExport(scene: scene, size: size, palette: dark, into: &export)
		#expect(export.primitives[1] == .fillRect(CanvaRenderer.exportCamera(for: scene, size: size).frustum,
												  dark.background))
	}

	@Test("the docs surface's light statics are the light tokens")
	func docsStaticColors() {
		#expect(DocsSurface.selectionColor == SurfacePalette(appearance: .light).translucent(.info, alpha: 56))
		#expect(DocsSurface.caretColor == SurfacePalette(appearance: .light).color(.info))
	}
}
