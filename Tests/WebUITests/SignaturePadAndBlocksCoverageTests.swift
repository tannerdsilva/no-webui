import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem
import WebUICanvas
import WebUISignaturePad
import WebUIBlocks

// MARK: - WebUISignaturePad and WebUIBlocks coverage
//
// `CanvaIslandTests.SignatureIslandTests` drives the shipped island conformance
// through a `HostTestRig`; this file is the capability library's own dedicated
// suite — its identity handle, its state and action vocabulary, its reducer,
// capture and region, and its two host doors — plus the per-case coverage for
// every `WebUIBlocks.Block` case and its `BlockRoute`.

// MARK: - helpers

/// the eight `Block` cases, exhaustively: a ninth case fails this build.
private func blockCaseRank(_ block: Block) -> Int {
	switch block {
	case .dashboard: return 0
	case .login: return 1
	case .signup: return 2
	case .sidebarDefault: return 3
	case .sidebarCollapsible: return 4
	case .sidebarRail: return 5
	case .sidebarInset: return 6
	case .patterns: return 7
	}
}

/// the four signature verbs, exhaustively.
private func signatureActionRank(_ action: SignatureAction) -> Int {
	switch action {
	case .clear: return 0
	case .undo: return 1
	case .export: return 2
	}
}

/// one committed pen stroke: two samples, so the stroke is drawable.
private func pinPadStroke() -> CanvaStroke {
	var stroke = CanvaStroke(baseWidth: 2)
	stroke.append(CanvaStroke.Sample(x: 0, y: 0, pressure: 0.5))
	stroke.append(CanvaStroke.Sample(x: 10, y: 10, pressure: 0.5))
	return stroke
}

// MARK: - the pad

@Suite("signature pad coverage")
struct SignaturePadCoverageTests {

	@Test("the pad's identity pins its handle, size and style catalog")
	func identityPins() {
		#expect(SignaturePad.islandName == "signature")
		#expect(SignaturePad.handle.name == "signature")
		#expect(SignaturePad.handle.capabilities == [.graphics, .input])
		#expect(SignaturePad.handle.resizes)
		#expect(SignaturePad.handle.assetURL == "/__assets/webui-signature.wasm")
		#expect(SignaturePad.handle.isGrantable)
		#expect(SignaturePad.width == 520)
		#expect(SignaturePad.height == 128)
		#expect(SignaturePad.exportRequestID == 1)

		// the surface kind the shim dispatches on.
		#expect(GfxSurfaceKind.signature.rawValue == "signature")
		#expect(GfxSurfaceKind.allCases.count == 5)

		// the style catalog: the pad owns no rule of its own, so the scope ships
		// no bytes and still names itself as the pad's `StyleScope` witness.
		#expect(SignatureStyle.allStyles.isEmpty)
		var sheetBytes: [UInt8] = []
		SignatureStyle.writeStyles(into: &sheetBytes)
		#expect(sheetBytes.isEmpty)
	}

	@Test("the pad's state and action vocabulary pins its shapes")
	func stateAndActionPins() {
		var state = SignatureState()
		#expect(state.label == "Signature")
		#expect(state.strokes.isEmpty)
		#expect(state.active == nil)
		#expect(state.exportRequested == false)
		#expect(state.export == nil)
		#expect(state.strokeCount == 0)
		let labelled = SignatureState(label: "Draw")
		#expect(labelled.label == "Draw")
		#expect(SignaturePad.initialState(from: "").label == "Signature")
		#expect(SignaturePad.initialState(from: "Sign here").label == "Sign here")

		#expect(SignatureAction.family == "signature")
		#expect(SignatureAction.clear.verb == "clear")
		#expect(SignatureAction.undo.verb == "undo")
		#expect(SignatureAction.export.verb == "export")
		#expect(signatureActionRank(.clear) == 0)
		#expect(signatureActionRank(.undo) == 1)
		#expect(signatureActionRank(.export) == 2)
		#expect(SignatureAction.clear.parts == [ActionPart("clear")])
		#expect(SignatureAction(parts: [ActionPart("clear")]) == .clear)
		#expect(SignatureAction(parts: [ActionPart("undo")]) == .undo)
		#expect(SignatureAction(parts: [ActionPart("export")]) == .export)
		#expect(SignatureAction(parts: [ActionPart("nope")]) == nil)
		#expect(SignatureAction(parts: []) == nil)
		#expect(SignatureAction(parts: [ActionPart("clear"), ActionPart("undo")]) == nil)

		// the wire id the region's controls carry and the shim reads.
		#expect(SignatureAction.clear.key.family == "signature")
		#expect(SignatureAction.clear.key.wireID.hasPrefix("signature~"))
		#expect(SignatureAction.export.wireVerb == "signature-export")
		#expect(SignatureAction.clear.wireVerb == "signature-clear")
		#expect(SignatureAction.export.attributeName == "data-gfx-action")
		state.label = "Renamed"
		#expect(state.label == "Renamed")
	}

	@Test("the reducer, the capture and the region pin their contracts")
	func reducerAndRegionPins() {
		var state = SignaturePad.initialState(from: "Sign here")
		let stroke = pinPadStroke()
		state.strokes = [stroke, stroke]
		#expect(state.strokeCount == 2)

		// undo removes the last committed stroke; on an empty sheet it only
		// drops the in-progress one.
		SignaturePad.reduce(&state, action: .undo)
		#expect(state.strokes.count == 1)
		SignaturePad.reduce(&state, action: .undo)
		#expect(state.strokes.isEmpty)
		SignaturePad.reduce(&state, action: .undo)
		#expect(state.active == nil)
		#expect(state.strokes.isEmpty)

		// clear discards both halves; export arms the host capture and leaves
		// the sheet's bytes alone.
		state.strokes = [stroke]
		state.active = stroke
		SignaturePad.reduce(&state, action: .clear)
		#expect(state.strokes.isEmpty)
		#expect(state.active == nil)
		state.strokes = [stroke]
		SignaturePad.reduce(&state, action: .export)
		#expect(state.exportRequested)
		#expect(state.strokes.count == 1)

		// the capture door: a foreign request is refused, an empty answer spends
		// the request without storing, a good answer stores the bytes.
		let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
		let foreignCapture = SignaturePad.capture(&state, request: 9, ok: true, bytes: png)
		#expect(!foreignCapture, "a foreign request id is refused")
		#expect(state.exportRequested, "the refusal did not spend the request")
		let emptyCapture = SignaturePad.capture(&state, request: SignaturePad.exportRequestID, ok: true, bytes: [])
		#expect(!emptyCapture)
		#expect(!state.exportRequested, "the armed request is spent on any answer")
		#expect(state.export == nil)
		SignaturePad.reduce(&state, action: .export)
		let goodCapture = SignaturePad.capture(&state, request: SignaturePad.exportRequestID, ok: true, bytes: png)
		#expect(goodCapture)
		#expect(state.export == png)
		#expect(!state.exportRequested)
		let replayedCapture = SignaturePad.capture(&state, request: SignaturePad.exportRequestID, ok: true, bytes: png)
		#expect(!replayedCapture, "a spent request does not re-fire")
		var failed = SignaturePad.initialState(from: "")
		SignaturePad.reduce(&failed, action: .export)
		let failedCapture = SignaturePad.capture(&failed, request: SignaturePad.exportRequestID, ok: false, bytes: png)
		#expect(!failedCapture)
		#expect(failed.export == nil)

		// the region's markup: the sheet, the three controls and the export.
		let html = SignaturePad.region(state, width: 520).markup.html
		#expect(html.contains("class=\"sigpad\""))
		#expect(html.contains("sigpad__canvas"))
		#expect(html.contains("sigpad__tools"))
		#expect(html.contains("data-webui-gfx=\"signature\""))
		#expect(html.contains("data-sig-strokes=\"1\""))
		#expect(html.contains("width=\"520\""))
		#expect(html.contains("height=\"128\""))
		#expect(html.contains("aria-label=\"Sign here\""))
		#expect(html.contains("role=\"img\""))
		#expect(html.contains("Clear"))
		#expect(html.contains("Undo"))
		#expect(html.contains("PNG"))
		#expect(html.contains("signature~clear"))
		#expect(html.contains("signature~undo"))
		#expect(html.contains("signature~export"))
		#expect(html.contains("data-gfx-action=\"signature-export\""))
		#expect(html.contains("data-signature-export=\"png\""))
		#expect(html.contains("data-bytes=\"" + Base64.encode(png) + "\""))
		#expect(html.contains("data-bytes-total=\"" + String(png.count) + "\""))
		#expect(SignaturePad.region(SignaturePad.initialState(from: "Sign here"), width: nil).markup.html.contains("data-sig-strokes=\"0\""))
	}

	@Test("the pad's host doors pin the flush, the export and the reply")
	func hostDoorPins() {
		var state = SignaturePad.initialState(from: "Draw")
		var host = RecordingHost()

		// pointer samples become a stroke through the handle door.
		SignaturePad.handle(
			.pointer(PointerSample(x: 10, y: 20, pressure: 0.2, kind: .pen, phase: .down, pointerID: 3, buttons: 1)),
			state: &state,
			host: &host
		)
		#expect(state.active != nil)
		#expect(state.strokeCount == 1)
		SignaturePad.handle(
			.pointer(PointerSample(x: 40, y: 50, pressure: 0.4, kind: .pen, phase: .move, pointerID: 3, buttons: 1)),
			state: &state,
			host: &host
		)
		#expect(state.active != nil)
		SignaturePad.handle(
			.pointer(PointerSample(x: 80, y: 60, pressure: 0.6, kind: .pen, phase: .up, pointerID: 3, buttons: 0)),
			state: &state,
			host: &host
		)
		#expect(state.active == nil)
		#expect(state.strokes.count == 1)
		#expect(state.strokeCount == 1)
		#expect(state.export == nil)

		// render flushes one frame and arms nothing until the export verb says so.
		var painter = RecordingHost()
		SignaturePad.render(state, host: &painter)
		let flushes = painter.calls.filter { $0.name == "flushSurface" }
		#expect(flushes.count == 1)
		if case .bytes(let bytes)? = flushes.first?.detail {
			#expect(bytes.count > 8)
			#expect(Array(bytes.prefix(8)) == DisplayListEncoder.header)
		} else {
			#expect(Bool(false), "the flush carries a display list")
		}
		#expect(painter.calls.filter { $0.name == "exportSurface" }.isEmpty, "no export is armed yet")

		// an armed export flushes its frame, arms the host capture, then replays
		// the same bytes.
		SignaturePad.reduce(&state, action: .export)
		var armed = RecordingHost()
		SignaturePad.render(state, host: &armed)
		let exports = armed.calls.filter { $0.name == "exportSurface" }
		#expect(exports.count == 1)
		if case .scalars(let fields)? = exports.first?.detail {
			#expect(fields == [
				Double(SignaturePad.exportRequestID),
				0,
				Double(SignaturePad.width),
				Double(SignaturePad.height),
			])
		} else {
			#expect(Bool(false), "the export names the request and the surface size")
		}
		#expect(armed.calls.filter { $0.name == "flushSurface" }.count == 2, "the frame, then the capture's replay")

		// the host's answer lands in the state through the same handle door.
		let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
		var replyHost = RecordingHost()
		SignaturePad.handle(
			.fileReply(request: SignaturePad.exportRequestID, ok: true, name: "surface.png", bytes: png),
			state: &state,
			host: &replyHost
		)
		#expect(state.export == png)
		#expect(!state.exportRequested)
		SignaturePad.handle(.timer(slot: 0), state: &state, host: &replyHost)
		#expect(state.export == png, "an unrelated event leaves the pad alone")
	}
}

// MARK: - the blocks

@Suite("blocks coverage")
struct BlocksCoverageTests {

	@Test("every Block case pins its raw value, title, summary and route")
	func blockCasePins() {
		#expect(Block.allCases.count == 8)
		#expect(Set(Block.allCases.map(\.rawValue)).count == 8, "every block has one distinct raw value")
		let expected: [(block: Block, rawValue: String, title: String)] = [
			(.dashboard, "dashboard", "Dashboard"),
			(.login, "login", "Login"),
			(.signup, "signup", "Sign up"),
			(.sidebarDefault, "sidebar-default", "Sidebar: default"),
			(.sidebarCollapsible, "sidebar-collapsible", "Sidebar: collapsible"),
			(.sidebarRail, "sidebar-rail", "Sidebar: rail"),
			(.sidebarInset, "sidebar-inset", "Sidebar: inset"),
			(.patterns, "patterns", "Patterns"),
		]
		for entry in expected {
			#expect(entry.block.rawValue == entry.rawValue)
			#expect(entry.block.title == entry.title)
			#expect(!entry.block.summary.isEmpty, "\(entry.rawValue) must describe itself")
			#expect(blockCaseRank(entry.block) >= 0)
			#expect(Block(rawValue: entry.rawValue) == entry.block)

			// the typed route derives its href from the block it names, and the
			// pattern matches exactly that path.
			let route = BlockRoute(entry.block)
			#expect(route.block == entry.block)
			#expect(route.href == "/blocks/" + entry.rawValue)
			#expect(BlockRoute.pattern.match(route.href) == ["name": entry.rawValue])
		}
		#expect(Set(expected.map(\.block)) == Set(Block.allCases))
		#expect(Block.allCases.map(\.title).allSatisfy { !$0.isEmpty })
		#expect(Block(rawValue: "nope") == nil)
		#expect(BlockRoute.pattern.pattern == "/blocks/:name")
		#expect(BlockRoute.pattern.match("/blocks") == nil)
		#expect(BlockRoute.pattern.match("/blocks/a/b") == nil)
		#expect(WebUIBlocks.all == Block.allCases)
	}

	@Test("every Block renders its body and its document door")
	func blockRenderPins() {
		for block in Block.allCases {
			let body = WebUIBlocks.body(for: block)
			#expect(!body.isEmpty, "\(block.rawValue) must render a body")
			#expect(!body.contains("data-component-id"), "\(block.rawValue) is a scaffold: no wired controls")
			#expect(WebUIBlocks.view(for: block).markup.html == body, "\(block.rawValue) view and body doors agree")
			let document = WebUIBlocks.document(for: block)
			#expect(document.title == "WebUI block - " + block.title)
			#expect(document.includeRuntime, "\(block.rawValue) boots the client runtime")
		}
		#expect(WebUIBlocks.indexDocument().title == "WebUI blocks")
		#expect(WebUIBlocks.indexPage().contains("<!DOCTYPE html>"))
		#expect(WebUIBlocks.page(for: .login).contains("<!DOCTYPE html>"))
	}
}
