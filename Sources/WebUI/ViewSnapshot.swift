// MARK: - ViewSnapshot
//
// the deterministic half of a UI assertion: the bytes a view renders, held as a
// value, compared by equality, and diffed by line so a failure names the line
// that moved instead of dumping two documents.
//
// it is foundation-free on purpose: `split` is stdlib, the diff is an array of
// strings, and nothing here touches the file system — a snapshot is something a
// `swift test` assertion reads, not a fixture a test writes.

/// one render of a view, as markup, compared and diffed by line.
public struct ViewSnapshot: Sendable, Equatable, CustomStringConvertible {
	/// the rendered bytes.
	public let markup: String

	/// render `view` now.
	///
	/// a snapshot is taken outside any render pass unless the caller installs
	/// one, so a control with no id of its own renders unrouted — which is what
	/// a structural assertion usually wants (the bytes without the mint).
	public init(_ view: some View) {
		self.markup = view.markup.html
	}

	/// the same door as ``init(_:)``, spelled for a call site that reads as a
	/// comparison: `ViewSnapshot.of(a) == ViewSnapshot.of(b)`.
	public static func of(_ view: some View) -> ViewSnapshot {
		ViewSnapshot(view)
	}

	/// the markup itself, so a failing `#expect` prints the bytes.
	public var description: String { markup }

	/// the lines that differ between two snapshots.
	///
	/// deliberately NOT an LCS: a minimal edit script tells a reader which lines
	/// moved in a document they do not have, and the question a UI assertion
	/// asks is narrower — "did this change, and where". so the answer is:
	///
	/// - `[]` when the two are equal;
	/// - one entry naming the line, its old text and its new text when exactly
	///   one line differs and both documents have the same line count — the
	///   common shape of a changed value or attribute;
	/// - otherwise the first differing line from each side, then a line count
	///   when the documents are different lengths.
	public func diff(_ other: ViewSnapshot) -> [String] {
		let mine = Self.lines(of: markup)
		let theirs = Self.lines(of: other.markup)
		if mine == theirs { return [] }

		if mine.count == theirs.count {
			var differing: [Int] = []
			for index in mine.indices where mine[index] != theirs[index] {
				differing.append(index)
			}
			if differing.count == 1, let index = differing.first {
				return ["line \(index + 1): \(mine[index]) -> \(theirs[index])"]
			}
		}

		let shared = Swift.min(mine.count, theirs.count)
		var index = 0
		while index < shared, mine[index] == theirs[index] { index += 1 }
		var entries: [String] = []
		entries.append(index < mine.count ? "line \(index + 1): - \(mine[index])" : "line \(index + 1): - <end>")
		entries.append(index < theirs.count ? "line \(index + 1): + \(theirs[index])" : "line \(index + 1): + <end>")
		if mine.count != theirs.count {
			entries.append("lines: \(mine.count) -> \(theirs.count)")
		}
		return entries
	}

	/// the markup split on newlines, keeping empty lines so a moved newline is a
	/// moved line and not a silently dropped one.
	private static func lines(of markup: String) -> [String] {
		markup.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
	}
}
