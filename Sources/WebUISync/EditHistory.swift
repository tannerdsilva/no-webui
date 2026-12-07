import WebUIWire

// MARK: - collaborative edit history
//
// the undo manager (D10). it is bounded (200 steps, the Pi 5 history cap),
// grouped by transaction (a gesture is one undo step), and owned by one origin
// (a peer can undo its own edits, never a remote peer's).
//
// the interesting part is what an undo *is*: not a replay of the bytes the
// original edit wrote, but a fresh inverse re-derived against the current
// state and applied at a new stamp. a local insert is undone by deleting the
// element it created (a stable id, not an index); a local write is undone by
// writing the old value at a newer stamp, so it composes with a remote write
// that landed in between instead of losing to it. the document owns that
// derivation through ``UndoableDocument/transform(_:at:)``.

/// a document whose edits can be applied and inverted.
public protocol UndoableDocument: Sendable {

	associatedtype Edit: Sendable

	/// apply `edit` at `stamp`, returning the edit that reverses it as derived
	/// from the state *before* the apply — `nil` when the edit changed nothing.
	mutating func apply(_ edit: Edit, at stamp: HLC) -> Edit?

	/// re-derive `edit` against the current state.
	///
	/// an undo or redo calls this with a fresh stamp so a local inverse composes
	/// with remote concurrent edits instead of replaying a stale operation.
	/// `nil` means the edit is already satisfied and applying it would be a
	/// no-op.
	func transform(_ edit: Edit, at stamp: HLC) -> Edit?
}

/// one applied edit and the stamp it was applied at — the record a caller
/// broadcasts to the other replicas.
public struct EditRecord<Edit: Sendable>: Sendable {

	/// the edit that was applied.
	public let edit: Edit

	/// the stamp it was applied at.
	public let stamp: HLC

	public init(edit: Edit, stamp: HLC) {
		self.edit = edit
		self.stamp = stamp
	}
}

/// a bounded, transaction-grouped undo/redo history for one origin.
///
/// convergence argument: every edit the history applies — forward, inverse or
/// redo — is a normal CRDT op at a fresh ``HLC`` stamp, so the document it
/// leaves behind is the same one any replica reaches by applying that op. the
/// history itself is local state: two peers may hold different stacks, and that
/// difference never reaches the document's converged value.
public struct EditHistory<Document: UndoableDocument>: Sendable {

	/// the Pi 5 history cap: 200 undo steps.
	public static var stepLimit: Int { 200 }

	/// one undoable step: a single edit or a committed transaction.
	public struct Step: Sendable {

		/// the forward edits, in the order they were applied.
		public var edits: [Document.Edit]

		/// the inverse of each forward edit, in the same order.
		public var inverses: [Document.Edit]

		/// the origin that owns the step.
		public var origin: UInt32

		/// the stamp of the step's first edit.
		public var stamp: HLC

		public init(edits: [Document.Edit], inverses: [Document.Edit], origin: UInt32, stamp: HLC) {
			self.edits = edits
			self.inverses = inverses
			self.origin = origin
			self.stamp = stamp
		}
	}

	/// the peer this history undoes for.
	public let origin: UInt32

	private var undoStack: [Step]
	private var redoStack: [Step]
	private var openEdits: [Document.Edit]?
	private var openInverses: [Document.Edit]
	private var openStamp: HLC?

	public init(origin: UInt32) {
		self.origin = origin
		self.undoStack = []
		self.redoStack = []
		self.openEdits = nil
		self.openInverses = []
		self.openStamp = nil
	}

	/// whether there is a step to undo.
	public var canUndo: Bool { !undoStack.isEmpty }

	/// whether there is a step to redo.
	public var canRedo: Bool { !redoStack.isEmpty }

	/// the number of undoable steps.
	public var undoCount: Int { undoStack.count }

	/// the number of redoable steps.
	public var redoCount: Int { redoStack.count }

	/// whether a transaction is open.
	public var isTransactionOpen: Bool { openEdits != nil }

	// MARK: - recording

	/// apply `edit` and, when it belongs to this history's origin, push it as an
	/// undoable step.
	///
	/// a foreign-origin edit is still applied (a caller can funnel every edit
	/// through the history), but it never enters this peer's undo stack.
	/// returns whether the edit was recorded.
	@discardableResult
	public mutating func record(
		_ edit: Document.Edit,
		origin: UInt32,
		in document: inout Document,
		at stamp: HLC
	) -> Bool {
		let inverse = document.apply(edit, at: stamp)
		guard origin == self.origin, let inverse else { return false }
		redoStack.removeAll()
		if openEdits != nil {
			openEdits?.append(edit)
			openInverses.append(inverse)
			if openStamp == nil { openStamp = stamp }
			return true
		}
		push(Step(edits: [edit], inverses: [inverse], origin: origin, stamp: stamp))
		return true
	}

	/// open a transaction: every edit recorded until ``commitTransaction()``
	/// becomes one undo step (a gesture, not one step per pixel of drag).
	public mutating func beginTransaction() {
		guard openEdits == nil else { return }
		openEdits = []
		openInverses = []
		openStamp = nil
	}

	/// close the open transaction and push it as one step.
	///
	/// returns false when no transaction was open or it recorded nothing.
	@discardableResult
	public mutating func commitTransaction() -> Bool {
		guard let edits = openEdits else { return false }
		let inverses = openInverses
		let stamp = openStamp
		openEdits = nil
		openInverses = []
		openStamp = nil
		guard !edits.isEmpty, let stamp else { return false }
		push(Step(edits: edits, inverses: inverses, origin: origin, stamp: stamp))
		return true
	}

	// MARK: - undo / redo

	/// undo the most recent local step against the document's current state.
	///
	/// every inverse is re-derived through ``UndoableDocument/transform(_:at:)``
	/// and applied at a fresh stamp (the passed stamp, ticked per edit), so a
	/// remote op that landed since the original edit is composed with rather
	/// than clobbered by a stale replay. returns the edits it applied, which the
	/// caller broadcasts; an empty result means the step was already satisfied
	/// and was dropped. the caller's clock must advance past every returned
	/// stamp before minting another op.
	@discardableResult
	public mutating func undo(in document: inout Document, at stamp: HLC) -> [EditRecord<Document.Edit>] {
		guard let step = undoStack.popLast() else { return [] }
		var applied: [EditRecord<Document.Edit>] = []
		var cursor = stamp
		for inverse in step.inverses.reversed() {
			if let transformed = document.transform(inverse, at: cursor),
				document.apply(transformed, at: cursor) != nil {
				applied.append(EditRecord(edit: transformed, stamp: cursor))
			}
			cursor = cursor.tick()
		}
		guard !applied.isEmpty else { return [] }
		redoStack.append(step)
		return applied
	}

	/// re-apply the most recently undone step, transformed against the current
	/// state. returns the edits it applied for broadcast. the caller's clock
	/// must advance past every returned stamp.
	@discardableResult
	public mutating func redo(in document: inout Document, at stamp: HLC) -> [EditRecord<Document.Edit>] {
		guard let step = redoStack.popLast() else { return [] }
		var applied: [EditRecord<Document.Edit>] = []
		var edits: [Document.Edit] = []
		var inverses: [Document.Edit] = []
		var cursor = stamp
		for edit in step.edits {
			if let transformed = document.transform(edit, at: cursor),
				let inverse = document.apply(transformed, at: cursor) {
				applied.append(EditRecord(edit: transformed, stamp: cursor))
				edits.append(transformed)
				inverses.append(inverse)
			}
			cursor = cursor.tick()
		}
		guard !applied.isEmpty else { return [] }
		push(Step(edits: edits, inverses: inverses, origin: origin, stamp: stamp))
		return applied
	}

	// MARK: - bounds

	private mutating func push(_ step: Step) {
		undoStack.append(step)
		let overflow = undoStack.count - EditHistory.stepLimit
		if overflow > 0 { undoStack.removeFirst(overflow) }
	}
}
