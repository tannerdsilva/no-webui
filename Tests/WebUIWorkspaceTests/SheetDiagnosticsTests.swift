import Testing
import WebUIWire
import WebUIWorkspaces

// the read-only diagnostics snapshot: every field pinned against a small seeded sheet.

@Suite("sheet diagnostics")
struct SheetDiagnosticsTests {

	private func address(_ a1: String) -> CellAddress {
		CellAddress(a1: a1)!
	}

	/// a sheet with literals in two row chunks, formulas, a cycle pair, one
	/// `#DIV/0!` cell, a clean drain and one dirty formula left pending.
	private func seeded() -> SheetSession {
		var session = SheetSession(rows: 100, columns: 20)
		session.model.engine.setValue(.number(2), at: address("A1"))
		session.model.engine.setValue(.number(0), at: address("B1"))
		session.model.engine.setFormula("A1+1", at: address("F1"))
		session.model.engine.setFormula("B1+A1", at: address("C1"))
		session.model.engine.setFormula("1/B1", at: address("D1"))
		session.model.engine.setFormula("B2", at: address("A2"))
		session.model.engine.setFormula("A2", at: address("B2"))
		session.model.engine.setValue(.number(3), at: address("A70"))
		let evaluated = session.model.engine.evaluateDirty()
		#expect(evaluated == 5)
		session.model.engine.setFormula("A1*2", at: address("E1"))
		session.model.selection.select(address("C1"))
		session.render()
		return session
	}

	@Test("every field matches the seeded session")
	func fieldsMatchSeededSession() {
		let session = seeded()
		let diagnostics = session.diagnostics()

		#expect(diagnostics.formulas == 6)
		#expect(diagnostics.dirty == 1)
		#expect(diagnostics.populated == 9)
		#expect(diagnostics.chunks == 2)
		#expect(diagnostics.accountedBytes == session.model.engine.store.accountedBytes)
		#expect(diagnostics.accountedBytes > 0)
		#expect(diagnostics.evaluatedTotal == 5)
		#expect(diagnostics.lastEvaluated == 5)
		#expect(diagnostics.cycles == 2)
		#expect(diagnostics.frames == 1)
		#expect(diagnostics.lastFrameBytes == session.frameBytes.count)
		#expect(diagnostics.lastFrameBytes > 0)
		#expect(diagnostics.errorCells == ["A2 #CYCLE!", "B2 #CYCLE!", "D1 #DIV/0!"])
		#expect(diagnostics.cyclicCells == ["A2", "B2"])
		// graph order, not sorted: `B1+A1` reads B1 before A1
		#expect(diagnostics.dependencies == ["B1", "A1"])
		#expect(diagnostics.dependents == [])
		#expect(diagnostics.summary == "formulas 6 · dirty 1 · populated 9 · evaluated 5 · cycles 2")
	}

	@Test("an explicit address reports that cell's graph neighbors in graph order")
	func explicitAddress() {
		let session = seeded()
		let diagnostics = session.diagnostics(at: address("A1"))
		#expect(diagnostics.dependencies == [])
		// setFormula order on A1: F1, then C1, then E1 — not alphabetical
		#expect(diagnostics.dependents == ["F1", "C1", "E1"])
		#expect(diagnostics.formulas == 6)
		#expect(diagnostics.errorCells == ["A2 #CYCLE!", "B2 #CYCLE!", "D1 #DIV/0!"])
		#expect(diagnostics.summary == "formulas 6 · dirty 1 · populated 9 · evaluated 5 · cycles 2")
	}

	@Test("error and cyclic cell lists sort lexicographically, not by scan order")
	func errorListsAreSorted() {
		var session = SheetSession(rows: 12, columns: 5)
		session.model.engine.setValue(.number(0), at: address("A1"))
		session.model.engine.setFormula("1/A1", at: address("C1"))
		session.model.engine.setFormula("B2", at: address("A2"))
		session.model.engine.setFormula("A2", at: address("B2"))
		session.model.engine.setFormula("B10", at: address("A10"))
		session.model.engine.setFormula("A10", at: address("B10"))
		session.model.engine.evaluateDirty()

		let diagnostics = session.diagnostics()
		#expect(diagnostics.cyclicCells == ["A10", "A2", "B10", "B2"])
		#expect(diagnostics.errorCells == [
			"A10 #CYCLE!", "A2 #CYCLE!", "B10 #CYCLE!", "B2 #CYCLE!", "C1 #DIV/0!"
		])
	}

	@Test("diagnostics is read-only")
	func readOnly() {
		let session = seeded()
		let frameBefore = session.frameBytes
		let revisionBefore = session.model.engine.store.revision
		let framesBefore = session.stats.frames
		let lastFrameBytesBefore = session.stats.lastFrameBytes
		let statsEvaluatedBefore = session.stats.evaluated
		let dirtyBefore = session.model.engine.graph.dirtyCount
		let evaluatedCountBefore = session.model.engine.evaluationCount
		let populatedBefore = session.model.engine.store.populatedCellCount
		let selectionBefore = session.model.selection.anchor

		let first = session.diagnostics()
		let second = session.diagnostics()
		let explicit = session.diagnostics(at: address("A1"))

		#expect(first == second)
		#expect(first != explicit)
		#expect(session.frameBytes == frameBefore)
		#expect(session.model.engine.store.revision == revisionBefore)
		#expect(session.stats.frames == framesBefore)
		#expect(session.stats.lastFrameBytes == lastFrameBytesBefore)
		#expect(session.stats.evaluated == statsEvaluatedBefore)
		#expect(session.model.engine.graph.dirtyCount == dirtyBefore)
		#expect(session.model.engine.evaluationCount == evaluatedCountBefore)
		#expect(session.model.engine.store.populatedCellCount == populatedBefore)
		#expect(session.model.selection.anchor == selectionBefore)
	}

	@Test("diagnostics is the only construction door")
	func diagnosticsOnlyDoor() {
		var session = SheetSession(rows: 4, columns: 4)
		let snapshot = session.diagnostics()
		// the synthesized memberwise init is internal: a snapshot only comes
		// from `diagnostics(at:)`
		#expect(snapshot.formulas == 0)
		#expect(snapshot.dirty == 0)
		#expect(snapshot.populated == 0)
		#expect(snapshot.chunks == 0)
		#expect(snapshot.accountedBytes == 0)
		#expect(snapshot.evaluatedTotal == 0)
		#expect(snapshot.lastEvaluated == 0)
		#expect(snapshot.cycles == 0)
		#expect(snapshot.frames == 0)
		#expect(snapshot.lastFrameBytes == 0)
		#expect(snapshot.errorCells == [])
		#expect(snapshot.cyclicCells == [])
		#expect(snapshot.dependencies == [])
		#expect(snapshot.dependents == [])
		#expect(snapshot.summary == "formulas 0 · dirty 0 · populated 0 · evaluated 0 · cycles 0")
		let explicit = session.diagnostics(at: address("B2"))
		#expect(explicit == snapshot)
		session.render()
		#expect(session.diagnostics().frames == 1)
	}
}
