// the 8-byte source-location identity a view uses for its own siblings.
//
// an element id is not a page-wide target: it names a pair of elements inside
// one view (a label and its input, an overlay and its title) that must stay
// linked while the view renders repeatedly. the salt is the call site's
// `#fileID`, `#line` and `#column`, so two instances of a reused component are
// two ids, and no call site spells a string.

// MARK: - ElementID

/// an 8-byte identity minted from the call site that declared it.
public struct ElementID: Sendable, Hashable {
	/// the token the call site minted.
	public let token: IDToken

	/// mint an element id from a declaration site.
	///
	/// the defaults read the *call site's* source location, so two calls in one
	/// file are distinct unless they share a line and column.
	public init(file: StaticString = #fileID, line: UInt = #line, column: UInt = #column) {
		var digest = StyleHash()
		file.withUTF8Buffer { bytes in
			for byte in bytes { digest.combine(byte) }
		}
		digest.combine(0xff as UInt8)
		digest.combine(UInt64(line))
		digest.combine(UInt64(column))
		self.token = IDToken(rawHash: digest.state)
	}

	/// the `i-<8 base36>` dom id spelling.
	public var domID: String { token.domID }
}
