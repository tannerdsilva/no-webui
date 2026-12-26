import Foundation
import NIOHTTP1
import WebUIWire

// MARK: - drop-zone upload intake
//
// `Route.dropZone` is the typed single-shot upload intake beside the chunked
// store: the engine's upload transport POSTs one raw file body to the zone's
// `data-upload-to` route with `X-Upload-Name`, `X-Upload-Path` (into + "/" +
// name) and, on a token-carrying page, `X-Render-Token`. this file answers
// that contract with a policy instead of a hand-written responder: origin,
// path shape, content type and size are validated before a byte lands, the
// body is streamed into the root while SHA-256 runs, and the answer is the
// engine's receipt JSON (`ok`/`path`/`name`/`bytes`/`sha256`) or its refusal
// shape (`ok:false` + `error`).
//
// the route's own `limit` is the policy's `maxBytes`: the transport refuses a
// declared length over it before the handler runs and cuts a body that crosses
// it at the boundary. the handler never writes a byte past the policy either,
// and removes its `.part` file on every refusal.

/// where a drop-zone upload is allowed to land, relative to its root.
public enum UploadPathRule: Sendable {
	/// a single filename component: the request's path must name a bare file in
	/// the root, with no directory part at all.
	case relativeFilename
	/// a relative path under `prefix/`: the normalised path must start with
	/// `prefix/` (a leading or trailing slash on the prefix is tolerated).
	case under(prefix: String)
}

/// the rules a drop-zone upload route enforces before and while it writes.
///
/// every field is bounded here rather than trusted to the client: the origin
/// check keeps a cross-site form from posting into the host's store, the path
/// rule keeps the composed path inside the root, the content-type set keeps
/// unexpected media out, and `maxBytes` bounds the route's byte budget.
public struct UploadPolicy: Sendable {
	/// the most bytes one upload may carry. this is the `Route.upload` limit,
	/// so a declared `Content-Length` over it is refused before the body is
	/// read and a body that crosses it is cut at the boundary.
	public var maxBytes: Int
	/// the media types a request may declare. empty means any content type.
	///
	/// the raw-value storage for the allowlist: set it directly through
	/// ``init(maxBytes:allowedContentTypes:requireSameOrigin:pathRule:)`` for a
	/// custom media type outside the closed ``MIMEType`` vocabulary, or through
	/// ``init(maxBytes:allowedMIMETypes:requireSameOrigin:pathRule:)`` when the
	/// set is built from typed ``MIMEType`` cases.
	public var allowedContentTypes: Set<String>
	/// whether `Origin` (or `Referer`) must name the same host as `Host`.
	public var requireSameOrigin: Bool
	/// the shape the `X-Upload-Path` header must take inside the root.
	public var pathRule: UploadPathRule

	public init(
		maxBytes: Int = 8 << 20,
		allowedContentTypes: Set<String> = [],
		requireSameOrigin: Bool = true,
		pathRule: UploadPathRule = .relativeFilename
	) {
		self.maxBytes = max(1, maxBytes)
		self.allowedContentTypes = allowedContentTypes
		self.requireSameOrigin = requireSameOrigin
		self.pathRule = pathRule
	}

	/// the typed twin of the string allowlist: `allowedMIMETypes` is the
	/// framework's closed ``MIMEType`` vocabulary, so a misspelt media type
	/// fails to compile instead of being refused with `415` on every upload at
	/// run time. the raw values are stored in ``allowedContentTypes``; use the
	/// string door for a media type outside that closed set.
	///
	/// the `allowedMIMETypes` label is required on purpose: an all-defaulted
	/// typed init would make a bare `UploadPolicy()` ambiguous with the string
	/// door, so the typed door is chosen by naming its label.
	public init(
		maxBytes: Int = 8 << 20,
		allowedMIMETypes: Set<MIMEType>,
		requireSameOrigin: Bool = true,
		pathRule: UploadPathRule = .relativeFilename
	) {
		self.init(
			maxBytes: maxBytes,
			allowedContentTypes: Set(allowedMIMETypes.map(\.rawValue)),
			requireSameOrigin: requireSameOrigin,
			pathRule: pathRule
		)
	}

	/// whether `contentType` (a raw `Content-Type` header value) is admitted.
	///
	/// the comparison is on the media type alone: any parameter after the first
	/// `;` is dropped, the base is trimmed and lowercased, and the allowlist is
	/// compared the same way. an empty allowlist admits every media type; a
	/// non-empty one refuses an empty or media-type-less header.
	public func allows(contentType: String) -> Bool {
		guard !allowedContentTypes.isEmpty else { return true }
		let base = contentType.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
			.first.map(String.init) ?? contentType
		let mediaType = base.trimmingCharacters(in: .whitespaces).lowercased()
		guard !mediaType.isEmpty else { return false }
		return allowedContentTypes.contains {
			$0.trimmingCharacters(in: .whitespaces).lowercased() == mediaType
		}
	}

	/// the typed twin of ``allows(contentType:)``: a ``MIMEType`` raw value goes
	/// through the same media-type comparison.
	public func allows(_ mime: MIMEType) -> Bool {
		allows(contentType: mime.rawValue)
	}
}

/// the JSON receipt a completed drop-zone upload answers with.
///
/// the fields are the engine's upload contract: `ok`, the landed relative
/// `path`, the file's `name` (its basename), the `bytes` the route counted and
/// the `sha256` hex digest of exactly those bytes.
public struct UploadReceipt: Sendable, Codable, Equatable {
	public let ok: Bool
	public let path: String
	public let name: String
	public let bytes: Int
	public let sha256: String

	public init(ok: Bool = true, path: String, name: String, bytes: Int, sha256: String) {
		self.ok = ok
		self.path = path
		self.name = name
		self.bytes = bytes
		self.sha256 = sha256
	}
}

extension Route {
	/// a single-shot upload intake: `POST pattern` that validates the request
	/// against `policy`, streams the body into `root` while hashing it, and
	/// answers an ``UploadReceipt`` JSON (`200`) or a refusal JSON.
	///
	/// the route is a ``Route/upload(method:pattern:limit:handler:)`` whose
	/// `limit` is `policy.maxBytes`, so the body arrives as a stream and a
	/// declared length over the budget is refused before the handler runs.
	///
	/// ```swift
	/// let policy = UploadPolicy(maxBytes: 8 << 20,
	///                           allowedMIMETypes: [.pdf, .png],
	///                           pathRule: .under(prefix: "compliance/"))
	/// Route.dropZone(UploadPath.pattern, into: uploadsRoot, policy: policy)
	/// ```
	public static func dropZone(
		_ pattern: PathPattern,
		into root: URL,
		policy: UploadPolicy = UploadPolicy()
	) -> Route {
		Route.upload(method: .post, pattern, limit: policy.maxBytes) { head, body in
			try await DropZoneUpload.respond(head: head, body: body, root: root, policy: policy)
		}
	}
}

// MARK: - the responder

/// the handler `Route.dropZone` installs: validate, stream, hash, publish.
enum DropZoneUpload {

	/// one answer shape for every refusal: `{"ok":false,"error":"…"}`.
	static func refusal(_ status: HTTPStatus, _ message: String) -> HTTPResponse {
		json([("ok", "false"), ("error", JSONString.quote(message))], status: status)
	}

	/// `{"key":value,…}` with each key literal and each value pre-encoded, the
	/// same hand-built shape `ChunkedUploadRoutes.json` answers — the key order
	/// is fixed so a receipt is byte-stable.
	static func json(_ fields: [(String, String)], status: HTTPStatus = .ok) -> HTTPResponse {
		let text = "{" + fields.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}"
		return HTTPResponse(
			status: status,
			headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
			body: .bytes(Array(text.utf8), contentType: "application/json")
		)
	}

	/// a completed upload's receipt, in the engine's field order.
	static func receipt(_ receipt: UploadReceipt) -> HTTPResponse {
		json([
			("ok", receipt.ok ? "true" : "false"),
			("path", JSONString.quote(receipt.path)),
			("name", JSONString.quote(receipt.name)),
			("bytes", "\(receipt.bytes)"),
			("sha256", JSONString.quote(receipt.sha256)),
		])
	}

	static func respond(
		head: UploadHead,
		body: consuming UploadBody,
		root: URL,
		policy: UploadPolicy
	) async throws -> HTTPResponse {
		// (a) same-origin: `Origin` (or `Referer`) must name the same
		// authority as `Host`. a missing Host, a "null" origin or a scheme that
		// is not http(s) is cross-origin.
		if policy.requireSameOrigin {
			guard let host = head.headers.first(name: "Host"), !host.isEmpty else {
				return refusal(403, "cross-origin upload refused: no Host header")
			}
			let source = head.headers.first(name: "Origin") ?? head.headers.first(name: "Referer")
			guard let source, !source.isEmpty else {
				return refusal(403, "cross-origin upload refused: no Origin or Referer")
			}
			guard sameOrigin(host: host, source: source) else {
				return refusal(403, "cross-origin upload refused")
			}
		}

		// (b) the path: `X-Upload-Path`, falling back to `X-Upload-Name`. it
		// must be a non-empty relative path with no `..` segment, no leading
		// `/`, no backslash and no NUL.
		let requestPath = head.headers.first(name: "X-Upload-Path")
			?? head.headers.first(name: "X-Upload-Name")
			?? ""
		guard let relative = normalizedRelativePath(requestPath) else {
			return refusal(400, "X-Upload-Path is missing or not a safe relative path")
		}
		switch policy.pathRule {
			case .relativeFilename:
				guard !relative.contains("/") else {
					return refusal(400, "upload path must be a single file name")
				}
			case .under(let prefix):
				guard let rulePrefix = normalizedPrefix(prefix), relative.hasPrefix(rulePrefix + "/") else {
					return refusal(400, "upload path must be under the configured upload prefix")
				}
		}

		// (c) the declared media type, when the policy pins a set.
		if !policy.allowedContentTypes.isEmpty {
			let declared = head.headers.first(name: "Content-Type").map(mediaType) ?? ""
			guard policy.allows(contentType: declared) else {
				return refusal(415, "content type \(declared.isEmpty ? "(none)" : declared) is not allowed")
			}
		}

		// (d) the declared length: the route refuses a head over `limit` before
		// the handler runs, and this door answers the same refusal when the
		// responder is reached with a head the route did not pre-check.
		if let declared = head.contentLength, declared > policy.maxBytes {
			return refusal(413, "upload is \(declared) bytes, over the \(policy.maxBytes) byte limit")
		}

		// resolve the destination inside the root and refuse anything that
		// would land outside it (defence in depth behind the path validator).
		let rootURL = root.standardizedFileURL
		let finalURL = rootURL.appendingPathComponent(relative).standardizedFileURL
		let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
		guard finalURL.path.hasPrefix(rootPrefix) else {
			return refusal(400, "upload path escapes the upload root")
		}

		// create the destination directory: nested directories only for the
		// `.under(prefix:)` rule; a bare filename lands in the root itself.
		do {
			if case .under = policy.pathRule {
				try FileManager.default.createDirectory(
					at: finalURL.deletingLastPathComponent(),
					withIntermediateDirectories: true
				)
			} else {
				try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
			}
		} catch {
			return refusal(500, "cannot create the upload directory")
		}

		// stream into a `.part` file in the root (same volume, so the publish
		// is one atomic move) while hashing and counting every byte.
		let name = finalURL.lastPathComponent
		let partURL = rootURL.appendingPathComponent(".upload-\(UUID().uuidString).part")
		guard FileManager.default.createFile(atPath: partURL.path, contents: nil) else {
			return refusal(500, "cannot create the upload part file")
		}
		var hasher = SHA256Digest.Hasher()
		var received = 0

		func discardPart(_ handle: FileHandle?) {
			try? handle?.close()
			try? FileManager.default.removeItem(at: partURL)
		}

		let handle: FileHandle
		do {
			handle = try FileHandle(forWritingTo: partURL)
		} catch {
			try? FileManager.default.removeItem(at: partURL)
			return refusal(500, "cannot open the upload part file")
		}

		do {
			for try await chunk in body {
				guard !chunk.isEmpty else { continue }
				// refuse at the boundary, never write past the policy's budget.
				guard received + chunk.count <= policy.maxBytes else {
					discardPart(handle)
					return refusal(413, "upload exceeds the \(policy.maxBytes) byte limit")
				}
				received += chunk.count
				try handle.write(contentsOf: chunk)
				hasher.update(chunk)
			}
		} catch let error as UploadStreamError {
			// the route's counted cut crossed its limit (the same number as
			// `maxBytes`). drop the part file; an overrun answers 413.
			discardPart(handle)
			if case .overLimit = error {
				return refusal(413, "upload exceeds the \(policy.maxBytes) byte limit")
			}
			throw error
		} catch {
			discardPart(handle)
			return refusal(500, "upload write failed")
		}

		let sha256 = SHA256Digest.hexEncoded(hasher.finalize())
		do {
			try handle.synchronize()
			try handle.close()
		} catch {
			discardPart(nil)
			return refusal(500, "cannot flush the upload")
		}

		// publish: one atomic move into place; an existing file of the same
		// name is replaced, never left half-written.
		do {
			if FileManager.default.fileExists(atPath: finalURL.path) {
				_ = try FileManager.default.replaceItemAt(finalURL, withItemAt: partURL)
			} else {
				try FileManager.default.moveItem(at: partURL, to: finalURL)
			}
		} catch {
			try? FileManager.default.removeItem(at: partURL)
			return refusal(500, "cannot publish the upload")
		}

		return receipt(UploadReceipt(
			ok: true,
			path: relative,
			name: name,
			bytes: received,
			sha256: sha256
		))
	}

	// MARK: - path validation

	/// the normalised relative path `raw` names, or nil when it is empty,
	/// absolute, carries a backslash or NUL, or has a `.`/`..`/empty segment.
	///
	/// `.` is refused rather than resolved: a header that spells the current
	/// directory is not a file name a client meant, and refusing it keeps the
	/// normalised path a simple join of literal segments.
	static func normalizedRelativePath(_ raw: String) -> String? {
		guard !raw.isEmpty, !raw.hasPrefix("/") else { return nil }
		guard !raw.contains("\\"), !raw.contains("\0") else { return nil }
		var parts: [String] = []
		for segment in raw.split(separator: "/", omittingEmptySubsequences: false) {
			if segment.isEmpty || segment == "." || segment == ".." { return nil }
			parts.append(String(segment))
		}
		guard !parts.isEmpty else { return nil }
		return parts.joined(separator: "/")
	}

	/// the rule prefix without a leading or trailing slash, or nil when the
	/// prefix itself is empty or unsafe.
	static func normalizedPrefix(_ raw: String) -> String? {
		var prefix = raw
		while prefix.hasPrefix("/") { prefix.removeFirst() }
		while prefix.hasSuffix("/") { prefix.removeLast() }
		return normalizedRelativePath(prefix)
	}

	// MARK: - content type and origin

	/// the media type of a `Content-Type` header: the part before any `;`
	/// parameter, trimmed and lowercased.
	static func mediaType(_ raw: String) -> String {
		let base = raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
			.first.map(String.init) ?? raw
		return base.trimmingCharacters(in: .whitespaces).lowercased()
	}

	/// whether `source` (an `Origin` or `Referer` URL) names the same
	/// authority as the request's `Host` header.
	///
	/// the comparison is on lowercased host + port, with the scheme's default
	/// port substituted where one side omits it (`https://example.com` matches
	/// `Host: example.com:443`). a scheme that is not http(s) — including the
	/// literal `null` origin — never matches.
	static func sameOrigin(host: String, source: String) -> Bool {
		guard let origin = originAuthority(source) else { return false }
		let originParts = splitAuthority(origin.authority, defaultPort: origin.scheme == "https" ? "443" : "80")
		let hostParts = splitAuthority(host.lowercased(), defaultPort: origin.scheme == "https" ? "443" : "80")
		return originParts.host == hostParts.host && originParts.port == hostParts.port
	}

	/// the http(s) scheme and lowercased authority of an origin/referer URL.
	static func originAuthority(_ urlText: String) -> (scheme: String, authority: String)? {
		guard let separator = urlText.range(of: "://") else { return nil }
		let scheme = urlText[..<separator.lowerBound].lowercased()
		guard scheme == "http" || scheme == "https" else { return nil }
		let rest = urlText[separator.upperBound...]
		let cut = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
		var authority = String(rest[..<cut])
		if let at = authority.lastIndex(of: "@") {
			authority = String(authority[authority.index(after: at)...])
		}
		guard !authority.isEmpty else { return nil }
		return (scheme, authority.lowercased())
	}

	/// host and port out of an authority, with `defaultPort` when none is
	/// spelled; bracketed IPv6 literals keep their brackets.
	static func splitAuthority(_ authority: String, defaultPort: String) -> (host: String, port: String) {
		if authority.hasPrefix("[") {
			guard let end = authority.firstIndex(of: "]") else { return (authority, defaultPort) }
			let host = String(authority[...end])
			let rest = authority[authority.index(after: end)...]
			return (host, rest.hasPrefix(":") ? String(rest.dropFirst()) : defaultPort)
		}
		if let colon = authority.lastIndex(of: ":") {
			let port = String(authority[authority.index(after: colon)...])
			if !port.isEmpty, port.allSatisfy(\.isNumber) {
				return (String(authority[..<colon]), port)
			}
		}
		return (authority, defaultPort)
	}
}
