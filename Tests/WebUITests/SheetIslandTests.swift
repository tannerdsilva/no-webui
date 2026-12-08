import Testing
import WebUICanvas
import WebUIWire
import WebUIWorkspaces
import WebUIWorkspacesIsland

// the sheetslite island's host-side proof (n3b).
//
// `HostTestRig<SheetsLite>` drives the *shipped* conformance — the one the
// island plugin parses for its grant — through the same `handle`/`render` pair
// the artifact calls, with a `RecordingHost` standing in for the wasm imports.
// a pointer press selects, a chord moves the selection, meta-c writes the
// clipboard door, and a channel-12 worker reply installs the cascade. the
// `WorkerCompute` round-trip is the same `SheetCompute` envelope the worker
// evaluates.

@Suite struct SheetIslandTests {

	/// a mounted rig over the demo sheet.
	private func rig() -> HostTestRig<SheetsLite> {
		HostTestRig<SheetsLite>(input: "{\"rows\":1000000,\"columns\":100}")
	}

	/// the host calls one recording sink saw, by requirement name.
	private func calls(_ rig: HostTestRig<SheetsLite>, _ name: String) -> [RecordingHost.RecordedCall] {
		rig.host.calls.filter { $0.name == name }
	}

	/// a pointer sample at a css-pixel point.
	private func pointer(_ phase: PointerSample.Phase, x: Float, y: Float) -> HostEvent {
		.pointer(PointerSample(x: x, y: y, pressure: 0.5, kind: .mouse, phase: phase, pointerID: 1, buttons: phase == .up ? 0 : 1))
	}

	/// the css-pixel centre of a data cell in the unmounted window.
	private func point(row: Int, column: Int) -> (x: Float, y: Float) {
		// the seed's geometry: gutter 64, header 30, row height 24; the frozen
		// row 0 sits above the scrolling rows and the frozen column 0 left of
		// the scrolling columns.
		var x: Float = 64 + 150
		for index in 1..<max(1, column) { x += index == 0 ? 150 : 96 }
		let y: Float = 30 + 24 * Float(row) + 12
		return (x + 40, y)
	}

	@Test("the conformance declares the three doors the plugin audits")
	func grant() {
		#expect(SheetsLite.name == "workspaces")
		#expect(SheetsLite.resizes)
		#expect(SheetsLite.schemaVersion == 1)
		#expect(SheetsLite.capabilities == [.graphics, .input, .worker])
		#expect(SheetsLite.syncRoom == nil)
	}

	@Test("the mount seeds the session and the region carries the sheet chrome")
	func mount() {
		let rig = rig()
		#expect(rig.state.withSession { $0 }.stats.seedRuns == 1)
		#expect(rig.state.withSession { $0 }.model.geometry.rows == 1_000_000)
		#expect(rig.state.withSession { $0 }.model.engine.graph.formulaCount == 400)
		let html = rig.markup()
		#expect(html.contains("data-webui-gfx"))
		#expect(html.contains("data-gfx-island=\"workspaces\""))
		#expect(html.contains("data-sheet-rows=\"1000000\""))
	}

	@Test("a resize attaches the viewport, registers the chords and posts the cascade")
	func resizeAttachesAndPosts() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 2))
		#expect(rig.state.withSession { $0 }.viewport.width == 800)
		#expect(rig.state.withSession { $0 }.scale == 2)
		#expect(rig.state.withSession { $0 }.cascadeRequested)
		// the chord table is offered after the first flush; the recording host
		// answers 0 (no shim), so the island keeps retrying on later renders.
		#expect(calls(rig, "registerKeymap").count == 1)
		#expect(calls(rig, "callWorker").count == 1)
		// the render flushed one WDL1 display list and one JSON mirror.
		let frames = calls(rig, "flushSurface").compactMap { call -> [UInt8]? in
			if case .bytes(let bytes) = call.detail { return bytes }
			return nil
		}
		#expect(frames.contains { $0.count > DisplayListEncoder.header.count })
		#expect(frames.allSatisfy { Array($0.prefix(4)) == [0x57, 0x44, 0x4C, 0x31] })
		let mirrors = calls(rig, "flushAccessibility").compactMap { call -> String? in
			if case .bytes(let bytes) = call.detail { return String(decoding: bytes, as: UTF8.self) }
			return nil
		}
		#expect(mirrors.contains { $0.contains("\"role\":\"grid\"") })
		#expect(mirrors.contains { $0.contains("\"rowcount\":1000000") })
	}

	@Test("a pointer press selects the cell under it and a chord walks the grid")
	func pointerAndChord() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let target = point(row: 2, column: 1)
		rig.dispatch(pointer(.down, x: target.x, y: target.y))
		#expect(rig.state.withSession { $0 }.model.selection.anchor == CellAddress(row: 2, column: 1))
		rig.dispatch(.key(key: "ArrowDown", code: "ArrowDown", phase: 0, modifiers: 0, isRepeat: false))
		#expect(rig.state.withSession { $0 }.model.selection.anchor == CellAddress(row: 3, column: 1))
		// shift+arrow grows the block from the anchor; the anchor does not move.
		rig.dispatch(.key(key: "ArrowRight", code: "ArrowRight", phase: 0, modifiers: 0x01, isRepeat: false))
		#expect(rig.state.withSession { $0 }.model.selection.anchor == CellAddress(row: 3, column: 1))
		#expect(rig.state.withSession { $0 }.model.selection.focus == CellAddress(row: 3, column: 2))
		// the last row is reachable with the jump chord.
		rig.dispatch(.key(key: "ArrowDown", code: "ArrowDown", phase: 0, modifiers: 0x08, isRepeat: false))
		#expect(rig.state.withSession { $0 }.model.selection.anchor.row == 999_999)
	}

	@Test("meta-c writes the selection's TSV through the clipboard door")
	func copyChord() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let target = point(row: 2, column: 1)
		rig.dispatch(pointer(.down, x: target.x, y: target.y))
		rig.dispatch(.key(key: "ArrowRight", code: "ArrowRight", phase: 0, modifiers: 0x01, isRepeat: false))
		rig.dispatch(.key(key: "c", code: "KeyC", phase: 0, modifiers: 0x08, isRepeat: false))
		let writes = calls(rig, "writeClipboard").compactMap { call -> [UInt8]? in
			if case .bytes(let bytes) = call.detail { return bytes }
			return nil
		}
		#expect(!writes.isEmpty)
		let text = writes.map { String(decoding: $0, as: UTF8.self) }.joined()
		// row 2's units and price: 79 and 14.5, one tab-separated block.
		#expect(text == "79\t14.5")
	}

	@Test("a clipboard reply pastes a TSV block at the selection")
	func pasteClipboard() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let target = point(row: 2, column: 1)
		rig.dispatch(pointer(.down, x: target.x, y: target.y))
		rig.dispatch(.clipboard(mime: "text/plain", bytes: Array("7\t9\n".utf8)))
		#expect(rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 2, column: 1)).numberValue == 7)
		#expect(rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 2, column: 2)).numberValue == 9)
		// a non-text payload is not a paste.
		let before = rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 2, column: 1))
		rig.dispatch(.clipboard(mime: "image/png", bytes: [1, 2, 3]))
		#expect(rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 2, column: 1)) == before)
	}

	@Test("a channel-12 worker reply installs the cascade and repaints")
	func workerReplyInstalls() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		let output = SheetCompute.Output(evaluated: 3, sum: 9, values: [2, 3, 4])
		let event = HostEvent.workerReply(request: 1, ok: true, bytes: SheetCompute.encode(output))
		rig.dispatch(event)
		#expect(rig.state.withSession { $0 }.stats.cascadeState == "applied")
		#expect(rig.state.withSession { $0 }.stats.cascadeEvaluated == 3)
		#expect(rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 0, column: 5)).numberValue == 2)
		#expect(rig.state.withSession { $0 }.model.engine.value(at: CellAddress(row: 2, column: 5)).numberValue == 4)
		// a refused reply marks the cascade unavailable without touching values.
		rig.dispatch(.workerReply(request: 2, ok: false, bytes: []))
		#expect(rig.state.withSession { $0 }.stats.cascadeState == "unavailable")
	}

	@Test("the channel-12 payload is u32 BE request | u8 ok | u32 BE length | bytes")
	func workerReplyWire() {
		let event = HostEvent.workerReply(request: 0x0102_0304, ok: true, bytes: [0xAA, 0xBB])
		#expect(event.channel == .workerReply)
		#expect(event.encode() == [0x01, 0x02, 0x03, 0x04, 0x01, 0x00, 0x00, 0x00, 0x02, 0xAA, 0xBB])
		#expect(HostEvent.decode(channel: .workerReply, bytes: event.encode()) == event)
		let failure = HostEvent.workerReply(request: 9, ok: false, bytes: [])
		#expect(failure.encode() == [0, 0, 0, 9, 0, 0, 0, 0, 0])
		#expect(HostEvent.decode(channel: .workerReply, bytes: failure.encode()) == failure)
		// a trailing byte is not the event the engine wrote.
		#expect(HostEvent.decode(channel: .workerReply, bytes: event.encode() + [0]) == nil)
	}

	@Test("the WorkerCompute round-trip returns a decodable result")
	func workerComputeRoundTrip() throws {
		let request = SheetCompute.encode(SheetCompute.Request(count: 25, seed: 3))
		let answer = SheetsLite.compute(request)
		let output = try #require(SheetCompute.decodeOutput(answer))
		#expect(output.evaluated == 24)
		#expect(output.values.count == 25)
		#expect(output.values.first == 3)
		#expect(output.values.last == 27)
		#expect(output.sum == 375)
		// a malformed request answers an empty run rather than trapping.
		let empty = try #require(SheetCompute.decodeOutput(SheetsLite.compute([9, 9])))
		#expect(empty.values.isEmpty)
		#expect(empty.evaluated == 0)
	}

	@Test("a toolbar action scrolls the sheet through the action door")
	func toolbarAction() {
		var rig = rig()
		rig.dispatch(.resize(width: 800, height: 600, dpr: 1))
		rig.dispatch(.action(region: "", action: "scroll-bottom", value: nil))
		#expect(rig.state.withSession { $0 }.model.scroll.rowPixels > 0)
		rig.dispatch(.action(region: "", action: "scroll-top", value: nil))
		#expect(rig.state.withSession { $0 }.model.scroll.rowPixels == 0)
	}
}
