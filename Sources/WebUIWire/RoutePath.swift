// MARK: - RoutePath
//
// the typed route vocabulary, shared by every target that links a page: the
// wire leaf owns it so a block, a design-system document and a server route
// table spell a destination the same way. `WebUIServer` re-exports the leaf,
// so `PathPattern` stays visible to a consumer that imports only the server.

// MARK: - PathPattern

/// "/users/:id" — a literal segment, a `:name` capture, or a trailing `*rest`.
///
/// matching splits the raw path on `/` BEFORE percent-decoding, so an
/// encoded `%2f` can never manufacture a segment boundary — that is the
/// pattern-injection guard (a `/..%2f` decodes inside one capture, never as
/// a traversal above the route). a trailing slash is insignificant.
public struct PathPattern: Sendable, ExpressibleByStringLiteral {
	/// the pattern as written, e.g. "/users/:id".
	public let pattern: String
	/// the specificity key the router orders matches by: literal segment
	/// count, then capture count. a wildcard contributes to neither, so
	/// literal beats capture beats wildcard. only ever compared for ORDER.
	public let specificity: Int

	internal enum Token: Sendable, Equatable {
		case literal(String)
		case capture(String)
		case wildcard(String)
	}

	internal let tokens: [Token]

	public init(stringLiteral value: String) {
		self.init(value)
	}

	/// parse a pattern string.
	public init(_ value: String) {
		var tokens: [Token] = []
		for piece in value.split(separator: "/", omittingEmptySubsequences: true) {
			if piece.hasPrefix(":") {
				tokens.append(.capture(String(piece.dropFirst())))
			} else if piece.hasPrefix("*") {
				tokens.append(.wildcard(String(piece.dropFirst())))
			} else {
				tokens.append(.literal(String(piece)))
			}
		}
		self.tokens = tokens
		var literalCount = 0
		var captureCount = 0
		for token in tokens {
			switch token {
			case .literal: literalCount += 1
			case .capture: captureCount += 1
			case .wildcard: break
			}
		}
		// the weights are wide enough that no realistic path overflows the
		// lower field before the higher one flips.
		self.specificity = literalCount * 1_000_000 + captureCount * 1_000
		self.pattern = value
	}

	/// match `path`, returning the captured parameters, or nil for no match.
	/// a literal-only pattern returns an empty dictionary.
	public func match(_ path: String) -> [String: String]? {
		var params: [String: String] = [:]
		guard matchSegments(Self.segments(of: path), into: &params) else { return nil }
		return params
	}

	/// split the raw path on '/' without decoding first — the injection
	/// guard — and drop empty pieces (a trailing slash, a doubled slash).
	internal static func segments(of path: String) -> [String] {
		path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
	}

	private func matchSegments(
		_ segments: [String],
		into params: inout [String: String]
	) -> Bool {
		var i = 0
		for token in tokens {
			switch token {
			case .literal(let literal):
				guard i < segments.count, Self.decode(segments[i]) == literal else { return false }
				i += 1
			case .capture(let name):
				guard i < segments.count else { return false }
				params[name] = Self.decode(segments[i])
				i += 1
			case .wildcard(let name):
				// the remainder — at least one segment — decoded per segment
				// and re-joined, so the capture is faithful to the path.
				guard i < segments.count else { return false }
				// a wildcard is only legal as the final token; a pattern that
				// puts one elsewhere never matches (it would swallow the
				// segments its trailing literals expect).
				guard case .wildcard? = tokens.last else { return false }
				params[name] = segments[i...].map(Self.decode).joined(separator: "/")
				return true
			}
		}
		return i == segments.count
	}

	/// percent-decode one raw segment; an invalid escape passes through.
	static func decode(_ text: String) -> String {
		guard text.contains("%") else { return text }
		let input = Array(text.utf8)
		var bytes: [UInt8] = []
		bytes.reserveCapacity(input.count)
		var i = 0
		while i < input.count {
			let byte = input[i]
			if byte == 0x25, i + 2 < input.count,
			   let hi = HexCodec.nibble(input[i + 1]), let lo = HexCodec.nibble(input[i + 2]) {
				bytes.append(hi << 4 | lo)
				i += 3
			} else {
				bytes.append(byte)
				i += 1
			}
		}
		return String(decoding: bytes, as: UTF8.self)
	}
}

// MARK: - RoutePath
//
// the typed route vocabulary a page is linked by: one pattern the router matches
// and one href a value of the type emits. a route spelled twice — once as the
// string a `Link` carries and once as the pattern a `Route` registers — drifts
// the first time one of them is edited, and the drift is silent: the link
// answers a 404 that no compiler saw. declaring the pattern once, as `static`,
// and deriving every href from the value that names the destination is what
// makes the two unrepresentable as two facts.
//
// `pattern` is `PathPattern`, the router's own type, not a `String`: a value
// that carries a pattern its router cannot compile is not a route.

/// a destination a page can be linked to: the pattern the router matches, and
/// the href a value of the type emits.
///
/// ```swift
/// struct PostPath: RoutePath {
///     static let pattern = PathPattern("/posts/:id")
///     let id: String
///     var href: String { "/posts/\(id)" }
/// }
/// ```
public protocol RoutePath: Sendable {
	/// the pattern the router registers (and the one `href` must parse as).
	static var pattern: PathPattern { get }
	/// the path this value links to.
	var href: String { get }
}

/// a route with no parameters: its href is its pattern, spelled once.
public protocol StaticRoutePath: RoutePath {}

extension StaticRoutePath {
	/// the pattern's own text — the href a parameterless route emits.
	public var href: String { Self.pattern.pattern }
}

// MARK: - RouteValue
//
// the inverse of `RoutePath`: a declaration read from a path instead of
// written as an href. the pattern, the href and the parser stay one
// declaration, so a path a page links to is a path a handler can read back.

/// a route that can be parsed back from a path — the reverse door of ``RoutePath``.
///
/// a conforming type keeps emitting its href through ``RoutePath/href`` and adds
/// ``match(path:)``: the path is matched against ``RoutePath/pattern`` and the
/// captures are handed to ``init(params:)``. a path that does not match, names a
/// traversal, or whose captures do not name a value answers `nil`.
public protocol RouteValue: RoutePath {
	/// build a value from the captures ``RoutePath/pattern`` matched, or nil
	/// when the captures do not name a valid value.
	init?(params: [String: String])
}

extension RouteValue {
	/// parse `path` back into a value, or nil when the path does not match the
	/// pattern, names a traversal, or the captures are not a value.
	///
	/// the traversal guard runs before the match: every raw segment is decoded
	/// and rejected when it is `.` or `..`, or when decoding it produced a path
	/// separator, a backslash or a nul byte. a percent-encoded `..` or `/` is
	/// therefore a miss, never a capture that could escape the route — the
	/// reverse of the injection guard ``PathPattern`` states for matching.
	public static func match(path: String) -> Self? {
		guard !path.isEmpty, isTraversalFree(path) else { return nil }
		guard let params = Self.pattern.match(path) else { return nil }
		return Self(params: params)
	}

	/// whether every raw segment of `path` decodes to a segment that stays
	/// inside its own slot: no `.`/`..`, no separator, no backslash, no nul.
	private static func isTraversalFree(_ path: String) -> Bool {
		for piece in path.split(separator: "/", omittingEmptySubsequences: true) {
			let decoded = PathPattern.decode(String(piece))
			if decoded == "." || decoded == ".." { return false }
			for byte in decoded.utf8 {
				if byte == 0x2f || byte == 0x5c || byte == 0x00 { return false }
			}
		}
		return true
	}
}
