import WebUISync
import WebUIWire

// MARK: - anchored comments
//
// a comment is a range plus a body, and the range is two ``AnchorPos`` values,
// not two offsets. that is the whole design: a comment written over the word
// "fiscal" stays over the characters that word was made of when a peer types
// in the paragraph above it, when the block is reordered, and when the word
// itself is deleted (the range degrades to the gap, and a reply that says
// "restore this" still points at the right place).
//
// replies and resolve/unresolve are last-writer-wins registers keyed by the
// comment id, so two reviewers resolving the same thread concurrently converge
// on the greater stamp rather than on arrival order.

// MARK: - Comment

/// one comment on an anchored range.
public struct Comment: Sendable, Equatable {

	/// the comment's identity.
	public let id: HLC

	/// the thread it belongs to (the root comment's id).
	public let thread: HLC

	/// the anchored range the comment is about.
	public let range: AnchoredRange

	/// the peer that wrote it.
	public let author: UInt32

	/// the comment body.
	public let body: String

	/// whether the thread is resolved, as this comment records it.
	public let isResolved: Bool

	/// the write's stamp.
	public let stamp: HLC

	public init(
		id: HLC,
		thread: HLC,
		range: AnchoredRange,
		author: UInt32,
		body: String,
		isResolved: Bool = false,
		stamp: HLC
	) {
		self.id = id
		self.thread = thread
		self.range = range
		self.author = author
		self.body = body
		self.isResolved = isResolved
		self.stamp = stamp
	}

	/// a reply carrying the same anchored range as the root.
	public func reply(id: HLC, author: UInt32, body: String, stamp: HLC) -> Comment {
		Comment(
			id: id,
			thread: thread,
			range: range,
			author: author,
			body: body,
			isResolved: isResolved,
			stamp: stamp
		)
	}

	/// the same comment resolved or reopened at a newer stamp.
	public func resolved(_ value: Bool, at stamp: HLC) -> Comment {
		Comment(
			id: id,
			thread: thread,
			range: range,
			author: author,
			body: body,
			isResolved: value,
			stamp: stamp
		)
	}
}

// MARK: - CommentStatus

/// how much of a comment's range survived.
public enum CommentStatus: UInt8, Sendable, Equatable {

	/// both ends name live characters.
	case attached = 0

	/// at least one end names a tombstone, but both ends still have a position.
	case degraded = 1

	/// at least one end's block is gone, so the range has no position.
	case detached = 2
}

// MARK: - ResolvedComment

/// a comment resolved against one document state.
public struct ResolvedComment: Sendable, Equatable {

	/// the comment.
	public let comment: Comment

	/// where the comment's start anchor resolved.
	public let start: SelectionAnchor

	/// where the comment's end anchor resolved.
	public let end: SelectionAnchor

	public init(comment: Comment, start: SelectionAnchor, end: SelectionAnchor) {
		self.comment = comment
		self.start = start
		self.end = end
	}

	/// how much of the range survived.
	public var status: CommentStatus {
		if start.position == nil || end.position == nil { return .detached }
		if start.isDegraded || end.isDegraded { return .degraded }
		return .attached
	}

	/// the range's current positions, when both ends still resolve.
	public func range(in document: RichTextDocument) -> DocRange? {
		guard let first = start.position, let second = end.position else { return nil }
		let ids = document.blockIDs
		let firstIndex = ids.firstIndex(of: first.block) ?? Int.max
		let secondIndex = ids.firstIndex(of: second.block) ?? Int.max
		if firstIndex < secondIndex { return DocRange(start: first, end: second) }
		if firstIndex > secondIndex { return DocRange(start: second, end: first) }
		if first.offset <= second.offset { return DocRange(start: first, end: second) }
		return DocRange(start: second, end: first)
	}
}

// MARK: - CommentThread

/// a thread: a root comment and its replies, in stamp order.
public struct CommentThread: Sendable, Equatable {

	/// the thread's identity (its root comment's id).
	public let id: HLC

	/// the comments, root first, then replies by stamp.
	public let comments: [Comment]

	public init(id: HLC, comments: [Comment]) {
		self.id = id
		self.comments = comments
	}

	/// the root comment, when the thread has one.
	public var root: Comment? { comments.first }

	/// whether the thread is resolved.
	///
	/// resolution is last-writer-wins across the thread's comments, so a
	/// concurrent resolve and reply converge on the greater stamp.
	public var isResolved: Bool {
		var winner: Comment?
		for comment in comments {
			if let current = winner {
				if comment.stamp > current.stamp { winner = comment }
			} else {
				winner = comment
			}
		}
		return winner?.isResolved ?? false
	}

	/// the thread's anchored range: the root's, or the earliest comment's.
	public var range: AnchoredRange? {
		comments.first?.range
	}

	/// resolve every comment against the document.
	public func resolve(in document: RichTextDocument) -> [ResolvedComment] {
		comments.map { comment in
			let resolved = document.resolve(comment.range)
			return ResolvedComment(comment: comment, start: resolved.start, end: resolved.end)
		}
	}
}

// MARK: - CommentStore

/// the replicated set of comments: last-writer-wins per comment id.
///
/// the store is deliberately small — it is a register per comment, not a
/// document — because a comment's position is already replicated by the
/// document's own character ids.
public struct CommentStore: Sendable {

	private var records: LWWMap<HLC, Comment>

	public init() {
		records = LWWMap()
	}

	/// write a comment; an equal-or-older stamp is ignored.
	@discardableResult
	public mutating func write(_ comment: Comment) -> Bool {
		records.set(comment, for: comment.id, at: comment.stamp)
	}

	/// merge another store by per-comment maximum.
	@discardableResult
	public mutating func merge(_ other: CommentStore) -> Int {
		records.merge(other.records)
	}

	/// the live comments, in stamp order.
	public var comments: [Comment] {
		var live: [Comment] = []
		for id in records.keys {
			if let comment = records.value(for: id) { live.append(comment) }
		}
		live.sort { $0.stamp < $1.stamp }
		return live
	}

	/// the live threads, root first then replies.
	public func threads() -> [CommentThread] {
		var roots: [HLC: Comment] = [:]
		for comment in comments where comment.thread == comment.id { roots[comment.id] = comment }
		var threads: [CommentThread] = []
		for (id, _) in roots {
			var members: [Comment] = []
			for comment in comments where comment.thread == id { members.append(comment) }
			members.sort { $0.stamp < $1.stamp }
			threads.append(CommentThread(id: id, comments: members))
		}
		threads.sort { lhs, rhs in
			guard let l = lhs.root, let r = rhs.root else { return lhs.id < rhs.id }
			return l.stamp < r.stamp
		}
		return threads
	}
}
