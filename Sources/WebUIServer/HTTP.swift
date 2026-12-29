import NIOCore
import NIOHTTP1
import WebUI
import WebUIWire

// MARK: - HTTPMethod
//
// the wire methods the typed request model carries. `rawValue` is the
// lowercase wire spelling; the server translates between this and nio's own
// `HTTPMethod` at the edge.

/// the http verbs the router can answer.
public enum HTTPMethod: String, Sendable, CaseIterable {
	case get, head, post, put, patch, delete, options
}

// MARK: - HTTPRequest

/// the typed request the router answers: method, path and decoded query, the
/// case-insensitive header collection, cookies, body, and the per-render
/// token that binds the response back to the page that asked. `params` is a
/// write-slot the router fills from a ``PathPattern`` before delivering the
/// request.
///
/// `HTTPStatus` and `HTTPResponse` (the response side, which the event layer
/// also carries) live on the shared leaf — see `WebUISharedCore/HTTPResponse.swift`.
public struct HTTPRequest: Sendable {
	public var method: HTTPMethod
	public var path: String
	/// the decoded `?a=1&b=2` pairs. a repeated key keeps its first value
	/// (same contract as `WebUIServerRequest.query`).
	public var query: [String: String]
	/// request headers. `NIOHTTP1.HTTPHeaders`: an order-preserving,
	/// case-insensitive collection, so lookups answer regardless of wire
	/// casing (rfc 7230).
	public var headers: HTTPHeaders
	public var cookies: [String: String]
	public var body: RequestBody
	/// the token minted for THIS render, echoed into `RuntimeConfig.renderToken`.
	public var renderToken: RenderToken
	/// whether the request arrived over a tls transport.
	///
	/// the server stamps it at the edge from the connection itself (a tls
	/// handler on the pipeline), never from a header a client controls: an
	/// unconfigured `X-Forwarded-Proto` is not evidence of tls. `false` is the
	/// default, so a request a host builds by hand is plain http.
	public var isSecure: Bool
	/// path parameters, filled by the router (w3.2).
	public var params: [String: String]
	/// the session this request belongs to, as the server's
	/// ``RequestAuthorizer`` resolved it.
	///
	/// the server stamps it before routing and never reads it again: identity
	/// policy is the host's, and this module only carries the answer to the
	/// responder that asked. `nil` means "no session presented" — either the
	/// config carries no authorizer, or the one it carries answered `nil`.
	public var principal: SessionKey?
	/// why this render is happening — the server's annotation, read only by the
	/// intent door (``Route/render(_:_:)``) when it builds its ``RenderRequest``.
	///
	/// internal, deliberately: a host on the plain `HTTPRequest` door sees the
	/// request it has always seen, so the additive door is additive. the server
	/// is the only writer (`.load` for an http page render, `.navigate` for the
	/// engine's navigate frame, `.refresh` for a `HandlerOutcome.refresh`
	/// re-render), which is what keeps a handler from naming its own intent.
	var renderIntent: RenderIntent = .load

	public init(
		method: HTTPMethod = .get,
		path: String = "/",
		query: [String: String] = [:],
		headers: HTTPHeaders = HTTPHeaders(),
		cookies: [String: String] = [:],
		body: RequestBody = .none,
		renderToken: RenderToken = RenderToken(""),
		isSecure: Bool = false,
		params: [String: String] = [:],
		principal: SessionKey? = nil
	) {
		self.method = method
		self.path = path
		self.query = query
		self.headers = headers
		self.cookies = cookies
		self.body = body
		self.renderToken = renderToken
		self.isSecure = isSecure
		self.params = params
		self.principal = principal
	}
}

/// the request body shapes a typed request can carry. the wire parser in
/// `FormBody.swift` produces the typed values: a urlencoded body becomes
/// `.form`, a multipart body `.multipart`, anything else `.bytes`.
public enum RequestBody: Sendable {
	case none
	case bytes([UInt8])
	case form(FormValues)
	case multipart(MultipartForm)
}

// MARK: - byte ranges

/// one satisfiable byte range of an entity: `start...end`, inclusive, with the
/// entity's full length carried so the `Content-Range` value needs no second
/// look-up.
public struct HTTPByteRange: Sendable, Equatable {
	public let start: Int
	/// inclusive, always `< total`.
	public let end: Int
	/// the entity's length in bytes.
	public let total: Int

	public var length: Int { end - start + 1 }

	/// what a `Range` header asked for, resolved against the entity's length.
	public enum Resolution: Sendable, Equatable {
		/// serve the whole entity: no header, an unknown unit, a malformed
		/// spec, or a multi-range request (this server does not build
		/// `multipart/byteranges` bodies, and rfc 9110 lets it answer 200
		/// instead).
		case ignored
		/// serve `206` with this slice.
		case satisfiable(HTTPByteRange)
		/// answer `416` with `Content-Range: bytes */total`.
		case unsatisfiable
	}

	/// resolve a `Range` header against an entity of `total` bytes.
	///
	/// one range at minimum: `bytes=100-199`, `bytes=100-`, and the suffix
	/// form `bytes=-500`. every malformed shape is *ignored* rather than
	/// rejected — a bad `Range` must never cost a client its representation —
	/// while a well-formed range that names no byte of the entity is
	/// unsatisfiable, which is the one case the client is told about.
	public static func resolve(_ header: String?, total: Int) -> Resolution {
		guard let header else { return .ignored }
		let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count >= 6, trimmed.lowercased().hasPrefix("bytes=") else { return .ignored }
		let specs = trimmed.dropFirst("bytes=".count).split(separator: ",", omittingEmptySubsequences: false)
		// a multi-range request would need a multipart body; answering the
		// whole entity is the documented alternative.
		guard specs.count == 1, let spec = specs.first else { return .ignored }
		let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
		guard parts.count == 2 else { return .ignored }
		let first = parts[0].trimmingCharacters(in: .whitespaces)
		let last = parts[1].trimmingCharacters(in: .whitespaces)

		guard !(first.isEmpty && last.isEmpty) else { return .ignored }

		if first.isEmpty {
			// `bytes=-500`: the final 500 bytes.
			guard let suffix = Self.number(last) else { return .ignored }
			guard suffix > 0 else { return .unsatisfiable }
			guard total > 0 else { return .unsatisfiable }
			let length = min(suffix, total)
			return .satisfiable(HTTPByteRange(start: total - length, end: total - 1, total: total))
		}

		guard let start = Self.number(first) else { return .ignored }
		let end: Int
		if last.isEmpty {
			end = total - 1
		} else {
			guard let candidate = Self.number(last) else { return .ignored }
			guard candidate >= start else { return .ignored }
			end = candidate
		}
		guard total > 0, start < total else { return .unsatisfiable }
		return .satisfiable(HTTPByteRange(start: start, end: min(end, total - 1), total: total))
	}

	/// a decimal byte offset. `nil` for anything else (a sign, a fraction, a
	/// value that does not fit an `Int`), which the caller reads as "ignore
	/// the header".
	private static func number(_ text: String) -> Int? {
		guard !text.isEmpty, text.count <= 18, text.allSatisfy({ "0123456789".contains($0) }) else {
			return nil
		}
		return Int(text)
	}
}

/// the validator/conditional inputs one asset response reads off its request.
///
/// passed as one value so a new conditional header reaches the responder by
/// being read once in the request loop, rather than by threading another
/// parameter through every asset branch.
public struct AssetConditions: Sendable {
	/// the raw `Range` header, resolved per response against the variant actually
	/// served (gzip and identity have different lengths).
	public var range: String?
	/// the raw `If-Range` header. a value that is not the chosen variant's
	/// `ETag` means "send the whole thing".
	public var ifRange: String?
	/// the raw `If-None-Match` header.
	public var ifNoneMatch: String?

	public init(range: String? = nil, ifRange: String? = nil, ifNoneMatch: String? = nil) {
		self.range = range
		self.ifRange = ifRange
		self.ifNoneMatch = ifNoneMatch
	}

	/// read the three conditionals off a request's headers.
	public init(headers: HTTPHeaders) {
		self.init(
			range: headers.first(name: "Range"),
			ifRange: headers.first(name: "If-Range"),
			ifNoneMatch: headers.first(name: "If-None-Match")
		)
	}

	/// whether this request's `If-None-Match` already holds `tag`.
	///
	/// `*` matches any current representation, per rfc 9110; a comma-separated
	/// list matches on any member. the comparison is exact because the tag is
	/// opaque — no weak/strong prefix parsing, since every tag this server
	/// mints is strong.
	public func matchesTag(_ tag: String?) -> Bool {
		guard let tag, let header = ifNoneMatch else { return false }
		for piece in header.split(separator: ",") {
			let candidate = piece.trimmingCharacters(in: .whitespacesAndNewlines)
			if candidate == "*" || candidate == tag { return true }
		}
		return false
	}

	/// whether the range may be honoured: no `If-Range`, or one that names the
	/// chosen variant's tag.
	public func rangeIsFresh(tag: String?) -> Bool {
		guard let ifRange else { return true }
		let candidate = ifRange.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let tag else { return false }
		return candidate == tag
	}
}

/// a strong `ETag` for one representation.
///
/// truncated sha-256 of the bytes, quoted, plus the length — enough collision
/// resistance for a cache validator without shipping 64 hex chars, and cheap
/// because every caller computes it once per process (the framework's assets at
/// first use, a host's assets in the config's own build), never per request.
public func entityTag(_ bytes: ByteBuffer) -> String {
	var hasher = SHA256Digest.Hasher()
	bytes.withUnsafeReadableBytes { raw in
		hasher.update(Array(raw.bindMemory(to: UInt8.self)))
	}
	let hex = SHA256Digest.hexEncoded(Array(hasher.finalize().prefix(8)))
	return "\"\(hex)-\(bytes.readableBytes)\""
}

// MARK: - content-coding negotiation

/// the content codings this server can serve (`Content-Encoding` values).
///
/// `br` is preferred over `gzip` on ties: it is 20-25% smaller on this
/// framework's css and js at the same build quality, and every browser that
/// sends `br` understands it.
package enum ContentEncoding: String, Sendable, Hashable {
	case brotli = "br"
	case gzip = "gzip"
	case identity = "identity"

	/// the server's preference order, most preferred first.
	package static let preference: [ContentEncoding] = [.brotli, .gzip, .identity]
}

/// `Accept-Encoding` negotiation.
///
/// a real parse, not a substring test: `gzip;q=0` is a refusal, `*` covers the
/// codings not named, and an absent header means the client asked for nothing
/// (identity), which is also what every pre-`br` client got.
package enum AcceptEncoding {

	/// the coding to serve, given the request header and what the server holds.
	///
	/// `available` must include ``ContentEncoding/identity`` when the raw bytes
	/// can be served (they always can in this server).
	package static func preferred(
		from header: String?, available: [ContentEncoding]
	) -> ContentEncoding {
		guard let header else { return .identity }
		let qualities = parse(header)
		guard !qualities.isEmpty else { return .identity }
		var best: ContentEncoding = .identity
		var bestQuality = -1.0
		for coding in ContentEncoding.preference where available.contains(coding) {
			let quality = quality(of: coding, in: qualities)
			guard quality > 0 else { continue }
			// strict `>` keeps the earlier entry on a tie, i.e. the server's own
			// preference order decides between equally acceptable codings.
			if quality > bestQuality {
				bestQuality = quality
				best = coding
			}
		}
		return best
	}

	/// split `Accept-Encoding` into coding → quality. a malformed `q` falls back
	/// to 1 rather than dropping the coding (rfc 9110: an unparseable parameter
	/// is not a refusal).
	static func parse(_ header: String) -> [String: Double] {
		var qualities: [String: Double] = [:]
		for member in header.split(separator: ",") {
			let pieces = member.split(separator: ";", omittingEmptySubsequences: false)
			let name = pieces[0].trimmingCharacters(in: .whitespaces).lowercased()
			guard !name.isEmpty else { continue }
			var value = 1.0
			for parameter in pieces.dropFirst() {
				let text = parameter.trimmingCharacters(in: .whitespaces)
				guard text.lowercased().hasPrefix("q=") else { continue }
				value = Double(text.dropFirst(2).trimmingCharacters(in: .whitespaces)) ?? 1.0
			}
			qualities[name] = min(max(value, 0), 1)
		}
		return qualities
	}

	/// one coding's quality: its own entry, else the `*` wildcard, else identity's
	/// implicit 1 and every other coding's implicit 0.
	static func quality(of coding: ContentEncoding, in qualities: [String: Double]) -> Double {
		if let exact = qualities[coding.rawValue] { return exact }
		if coding == .identity { return qualities["*"].map { _ in 1.0 } ?? 1.0 }
		if let wildcard = qualities["*"] { return wildcard }
		return 0
	}
}

// MARK: - request header and cookie doors

extension HTTPRequest {
	/// the first value for `name` in the request headers, case-insensitive
	/// (`HTTPHeaders.first(name:)`). nil when the header is absent.
	public func header(_ name: String) -> String? {
		headers.first(name: name)
	}

	/// the `Cookie` value for `name`. reads `cookies` first (the map the server
	/// populates), then parses `header("cookie")` with `CookieParser.requestCookies`,
	/// so a hand-built request works too. nil when absent or empty.
	public func cookieValue(named name: String) -> String? {
		let value = cookies[name] ?? header("cookie").flatMap { CookieParser.requestCookies($0)[name] }
		guard let value, !value.isEmpty else { return nil }
		return value
	}
}

