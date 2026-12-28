import Foundation
import Logging
import Testing
import struct NIOHTTP1.HTTPHeaders
@testable import WebUIServer
import WebUIWire

// the drop-zone intake: `Route.dropZone` validates origin, path shape, content
// type and size, streams the body into the root while hashing SHA-256, and
// answers the engine's receipt JSON (or its refusal shape).
//
// every case drives the real route: `Router.uploadRoute(method:path:)` picks the
// `Route.dropZone` arm, `UploadRoute.respond` applies its counted limit, and the
// body arrives through an `UploadBody` over a fake chunk source — the same path
// the server's connection walks, with no listening socket.

// MARK: - fixtures

/// a body source over fixed chunks: one `next()` hands out the next chunk and
/// then ends, exactly like the connection's cursor once the body is drained.
private final class ChunkSource: UploadChunkSource {
	private var chunks: [[UInt8]]

	init(_ chunks: [[UInt8]]) {
		self.chunks = chunks
	}

	func nextChunk() async throws -> [UInt8]? {
		guard !chunks.isEmpty else { return nil }
		return chunks.removeFirst()
	}
}

/// one request's headers, with the two the engine always sends and the host
/// header a browser always adds.
private func headers(
	host: String? = "example.com",
	origin: String? = "http://example.com",
	path: String? = nil,
	name: String? = nil,
	contentType: String? = "text/plain"
) -> HTTPHeaders {
	var values: [(String, String)] = []
	if let host { values.append(("Host", host)) }
	if let origin { values.append(("Origin", origin)) }
	if let path { values.append(("X-Upload-Path", path)) }
	if let name { values.append(("X-Upload-Name", name)) }
	if let contentType { values.append(("Content-Type", contentType)) }
	return HTTPHeaders(values)
}

/// a fresh root directory per test, removed when the case ends.
private func makeRoot() -> URL {
	let root = FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-upload-policy-\(UUID().uuidString)", isDirectory: true)
	try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
	return root
}

private func removeRoot(_ root: URL) {
	try? FileManager.default.removeItem(at: root)
}

/// drive one `Route.dropZone` through the router's upload arm.
private func drive(
	_ route: Route,
	head: UploadHead,
	chunks: [[UInt8]],
	method: HTTPMethod = .post,
	path: String = "/upload"
) async throws -> HTTPResponse {
	let router = Router { route }
	let upload = try #require(
		router.uploadRoute(method: method, path: path),
		"the route is not an upload route on \(method.rawValue) \(path)"
	)
	return try await upload.respond(head, body: UploadBody(source: ChunkSource(chunks)))
}

private func responseBody(_ response: HTTPResponse) -> String {
	guard case .bytes(let bytes, _) = response.body else { return "" }
	return String(decoding: bytes, as: UTF8.self)
}

private func responseBytes(_ response: HTTPResponse) -> [UInt8] {
	guard case .bytes(let bytes, _) = response.body else { return [] }
	return bytes
}

/// files left in `root`, as root-relative paths (`.part` leftovers included).
private func entries(in root: URL) -> [String] {
	guard let enumerator = FileManager.default.enumerator(atPath: root.path) else { return [] }
	var out: [String] = []
	for case let path as String in enumerator {
		out.append(path)
	}
	return out.sorted()
}

private func sha256Hex(_ text: String) -> String {
	SHA256Digest.hexEncoded(SHA256Digest.hash(Array(text.utf8)))
}

/// boot a live server whose drop zone refuses over `maxBytes`, run `body`,
/// and always stop it. the wire response is what the server's 413 branch
/// writes, which the route's own `respond` cannot observe.
private func withUploadLimitServer<T: Sendable>(
	maxBytes: Int,
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let root = makeRoot()
	defer { removeRoot(root) }
	let port = try await hostFreePort()
	let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(maxBytes: maxBytes))
	let router = Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
		route
	}
	let config = WebUIServerConfig(host: "127.0.0.1", port: port)
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "upload.policy.413") { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(port)
		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		return value
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
}

// MARK: - suites

@Suite("upload policy intake")
struct UploadPolicyTests {

	@Test("an allowed upload lands, hashes, and answers the receipt JSON")
	func allowedUpload() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let policy = UploadPolicy(
			maxBytes: 1_024,
			allowedContentTypes: ["text/plain"],
			requireSameOrigin: true,
			pathRule: .relativeFilename
		)
		let route = Route.dropZone("/upload", into: root, policy: policy)
		let body = "hello upload"
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "note.txt"),
				contentLength: body.utf8.count
			),
			chunks: [Array(body.utf8.prefix(4)), Array(body.utf8.dropFirst(4))]
		)

		#expect(response.status == .ok)
		#expect(response.headers["Content-Type"] == "application/json")
		#expect(response.headers["Cache-Control"] == "no-store")

		let bytes = responseBytes(response)
		let receipt = try JSONDecoder().decode(UploadReceipt.self, from: Data(bytes))
		#expect(receipt.ok)
		#expect(receipt.path == "note.txt")
		#expect(receipt.name == "note.txt")
		#expect(receipt.bytes == body.utf8.count)
		#expect(receipt.sha256 == sha256Hex(body))
		#expect(receipt.sha256.count == 64)

		// the file is on disk at the relative path and hashes to the receipt.
		let landed = root.appendingPathComponent("note.txt")
		#expect(FileManager.default.fileExists(atPath: landed.path))
		#expect(try String(contentsOf: landed, encoding: .utf8) == body)
		#expect(try ChunkedUploadStore.digestOfFile(landed) == receipt.sha256)

		// the part file is gone: the root holds only the finished upload.
		#expect(entries(in: root) == ["note.txt"])
	}

	@Test("the receipt JSON carries exactly the five engine fields")
	func receiptFieldSet() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: "a.txt"), contentLength: 1),
			chunks: [Array("x".utf8)]
		)
		#expect(response.status == .ok)
		let object = try #require(
			try JSONSerialization.jsonObject(with: Data(responseBytes(response))) as? [String: Any]
		)
		#expect(Set(object.keys) == ["ok", "path", "name", "bytes", "sha256"])
		#expect(object["ok"] as? Bool == true)
		#expect(object["bytes"] as? Int == 1)
	}

	@Test("an empty upload is a valid file with the empty-string digest")
	func emptyUpload() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: "empty.txt"), contentLength: 0),
			chunks: []
		)
		#expect(response.status == .ok)
		let receipt = try JSONDecoder().decode(UploadReceipt.self, from: Data(responseBytes(response)))
		#expect(receipt.bytes == 0)
		#expect(receipt.sha256 == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
		#expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("empty.txt").path))
	}

	@Test("an existing file of the same name is replaced, never left half-written")
	func overwriteExisting() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let target = root.appendingPathComponent("note.txt")
		try Data("old contents".utf8).write(to: target)
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: "note.txt"), contentLength: 3),
			chunks: [Array("new".utf8)]
		)
		#expect(response.status == .ok)
		#expect(try String(contentsOf: target, encoding: .utf8) == "new")
		#expect(entries(in: root) == ["note.txt"])
	}

	// MARK: origin

	@Test("a cross-origin Origin is refused with 403 and writes nothing")
	func crossOriginRefused() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(origin: "http://evil.example", path: "note.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(403))
		let refusal = try #require(
			try JSONSerialization.jsonObject(with: Data(responseBytes(response))) as? [String: Any]
		)
		#expect(refusal["ok"] as? Bool == false)
		#expect((refusal["error"] as? String)?.contains("cross-origin") == true)
		#expect(entries(in: root).isEmpty)
	}

	@Test("a missing Origin and Referer is refused with 403")
	func missingOriginRefused() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(origin: nil, path: "note.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(403))
		#expect(entries(in: root).isEmpty)
	}

	@Test("a same-host Referer stands in for Origin")
	func refererAccepted() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(origin: "http://example.com/upload-page", path: "note.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	@Test("origin matches across a default port: https origin against Host:port")
	func originDefaultPort() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(host: "example.com:443", origin: "https://example.com", path: "note.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	@Test("requireSameOrigin: false accepts a request with no Origin")
	func sameOriginOptional() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone(
			"/upload",
			into: root,
			policy: UploadPolicy(requireSameOrigin: false)
		)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(origin: nil, path: "note.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	// MARK: path

	@Test("a missing X-Upload-Path and X-Upload-Name is refused with 400")
	func missingPathRefused() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(), contentLength: 3),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(400))
		#expect(entries(in: root).isEmpty)
	}

	@Test("X-Upload-Name is the fallback when X-Upload-Path is absent")
	func pathFallsBackToName() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(name: "from-name.txt"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
		let receipt = try JSONDecoder().decode(UploadReceipt.self, from: Data(responseBytes(response)))
		#expect(receipt.path == "from-name.txt")
		#expect(receipt.name == "from-name.txt")
	}

	@Test(
		"a traversal, absolute, backslash or NUL path is refused with 400 and lands nothing",
		arguments: ["../etc/passwd", "a/../../b.txt", "/etc/passwd", "a\\b.txt", "a\u{0}b.txt", "./x.txt", "a//b.txt"]
	)
	func unsafePathsRefused(path: String) async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: path), contentLength: 3),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(400), "path \(path) got \(response.status.code)")
		#expect(entries(in: root).isEmpty, "path \(path) left \(entries(in: root))")
	}

	@Test("relativeFilename refuses a path with a directory part")
	func relativeFilenameRejectsDirectory() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(pathRule: .relativeFilename))
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: "docs/note.txt"), contentLength: 3),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(400))
		#expect(entries(in: root).isEmpty)
	}

	@Test("under(prefix:) accepts a nested path, creates its directories, and reports the relative path")
	func underPrefixAccepts() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let policy = UploadPolicy(
			allowedContentTypes: ["application/pdf"],
			pathRule: .under(prefix: "compliance/")
		)
		let route = Route.dropZone("/upload", into: root, policy: policy)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "compliance/2026/pack.pdf", contentType: "application/pdf"),
				contentLength: 4
			),
			chunks: [Array("%PDF".utf8)]
		)
		#expect(response.status == .ok)
		let receipt = try JSONDecoder().decode(UploadReceipt.self, from: Data(responseBytes(response)))
		#expect(receipt.path == "compliance/2026/pack.pdf")
		#expect(receipt.name == "pack.pdf")
		#expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("compliance/2026/pack.pdf").path))
	}

	@Test("under(prefix:) refuses a path outside the prefix, including a sibling-name prefix")
	func underPrefixMismatch() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone(
			"/upload",
			into: root,
			policy: UploadPolicy(pathRule: .under(prefix: "compliance/"))
		)
		for path in ["other/pack.pdf", "compliance-evil/pack.pdf", "pack.pdf"] {
			let response = try await drive(
				route,
				head: UploadHead(path: "/upload", headers: headers(path: path), contentLength: 3),
				chunks: [Array("abc".utf8)]
			)
			#expect(response.status == HTTPStatus(400), "path \(path) got \(response.status.code)")
		}
		#expect(entries(in: root).isEmpty)
	}

	// MARK: content type

	@Test("a disallowed content type is refused with 415 and writes nothing")
	func disallowedContentType() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone(
			"/upload",
			into: root,
			policy: UploadPolicy(allowedContentTypes: ["application/pdf", "image/png"])
		)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "note.txt", contentType: "text/plain"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == HTTPStatus(415))
		let refusal = try #require(
			try JSONSerialization.jsonObject(with: Data(responseBytes(response))) as? [String: Any]
		)
		#expect(refusal["ok"] as? Bool == false)
		#expect(entries(in: root).isEmpty)
	}

	@Test("a content type with a parameter matches its media type")
	func contentTypeParameters() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone(
			"/upload",
			into: root,
			policy: UploadPolicy(allowedContentTypes: ["application/pdf"])
		)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "pack.pdf", contentType: "application/pdf; charset=binary"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	@Test("an empty allowedContentTypes set accepts any media type")
	func anyContentType() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy())
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "blob", contentType: "application/octet-stream"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	// MARK: size

	@Test("a declared Content-Length over maxBytes is refused by the route's own limit")
	func declaredOverMaxBytes() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(maxBytes: 8))
		await #expect(throws: UploadStreamError.self) {
			_ = try await drive(
				route,
				head: UploadHead(
					path: "/upload",
					headers: headers(path: "big.txt"),
					contentLength: 9
				),
				chunks: [Array("123456789".utf8)]
			)
		}
		#expect(entries(in: root).isEmpty)
	}

	@Test("a streamed body that crosses maxBytes is refused with 413 JSON and leaves no part file")
	func streamedOverMaxBytes() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let policy = UploadPolicy(maxBytes: 8)
		// the handler itself is the boundary here: hand it a body over the
		// policy (the route's counted limiter cuts at `limit`, and the handler's
		// own count refuses before writing past it).
		let response = try await DropZoneUpload.respond(
			head: UploadHead(path: "/upload", headers: headers(path: "big.txt"), contentLength: nil),
			body: UploadBody(source: ChunkSource([Array("1234".utf8), Array("56789".utf8)])),
			root: root,
			policy: policy
		)
		#expect(response.status == HTTPStatus(413))
		let refusal = try #require(
			try JSONSerialization.jsonObject(with: Data(responseBytes(response))) as? [String: Any]
		)
		#expect(refusal["ok"] as? Bool == false)
		#expect(response.headers["Content-Type"] == "application/json")
		#expect(entries(in: root).isEmpty, "leftover: \(entries(in: root))")
	}

	// MARK: - the server's over-limit 413 shape

	@Test("an over-limit upload asking for json gets the JSON 413 refusal")
	func overLimitJSONAccept() async throws {
		try await withUploadLimitServer(maxBytes: 8) { port in
			let reply = try await RawWireClient.send(
				port: port,
				method: "POST",
				path: "/upload",
				headers: [
					("Origin", "http://127.0.0.1:\(port)"),
					("Accept", "application/json"),
					("X-Upload-Path", "big.txt"),
				],
				body: Array("123456789".utf8)
			)
			#expect(reply.status == 413)
			#expect(reply.header("Content-Type") == "application/json; charset=utf-8")
			#expect(reply.bodyText == "{\"ok\":false,\"error\":\"File exceeds the 8 byte limit.\"}", "body: \(reply.bodyText)")
		}
	}

	@Test("an over-limit xhr upload identified by X-Upload-Name gets the JSON 413 refusal")
	func overLimitUploadName() async throws {
		try await withUploadLimitServer(maxBytes: 8) { port in
			let reply = try await RawWireClient.send(
				port: port,
				method: "POST",
				path: "/upload",
				headers: [
					("Origin", "http://127.0.0.1:\(port)"),
					("X-Upload-Name", "big.txt"),
				],
				body: Array("123456789".utf8)
			)
			#expect(reply.status == 413)
			#expect(reply.header("Content-Type") == "application/json; charset=utf-8")
			#expect(reply.bodyText == "{\"ok\":false,\"error\":\"File exceeds the 8 byte limit.\"}", "body: \(reply.bodyText)")
		}
	}

	@Test("a raw over-limit upload with no json hint keeps the plain-text 413")
	func overLimitPlainText() async throws {
		try await withUploadLimitServer(maxBytes: 8) { port in
			let reply = try await RawWireClient.send(
				port: port,
				method: "POST",
				path: "/upload",
				headers: [
					("Origin", "http://127.0.0.1:\(port)"),
					("Accept", "text/plain"),
					("X-Upload-Path", "big.txt"),
				],
				body: Array("123456789".utf8)
			)
			#expect(reply.status == 413)
			#expect(reply.header("Content-Type") == "text/plain; charset=utf-8")
			#expect(reply.bodyText.contains("413 — request body too large"), "body: \(reply.bodyText)")
			#expect(reply.bodyText.contains("8 bytes"), "body: \(reply.bodyText)")
		}
	}

	@Test("a streamed body exactly at maxBytes lands")
	func atMaxBytes() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(maxBytes: 8))
		let response = try await drive(
			route,
			head: UploadHead(path: "/upload", headers: headers(path: "exact.txt"), contentLength: nil),
			chunks: [Array("12345678".utf8)]
		)
		#expect(response.status == .ok)
		let receipt = try JSONDecoder().decode(UploadReceipt.self, from: Data(responseBytes(response)))
		#expect(receipt.bytes == 8)
	}

	@Test("a route whose body overruns the counted limit is cut and lands nothing")
	func routeOverrunLeavesNoFile() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(maxBytes: 8))
		await #expect(throws: UploadStreamError.self) {
			_ = try await drive(
				route,
				head: UploadHead(path: "/upload", headers: headers(path: "big.txt"), contentLength: nil),
				chunks: [Array("123456789".utf8)]
			)
		}
		#expect(entries(in: root).isEmpty, "leftover: \(entries(in: root))")
	}

	// MARK: route shape

	@Test("Route.dropZone is a POST upload route with the policy's limit")
	func routeShape() {
		let root = makeRoot()
		defer { removeRoot(root) }
		let route = Route.dropZone("/upload", into: root, policy: UploadPolicy(maxBytes: 123))
		let router = Router { route }
		#expect(router.uploadRoute(method: .post, path: "/upload") != nil)
		#expect(router.uploadRoute(method: .get, path: "/upload") == nil)
		#expect(router.uploadRoute(method: .post, path: "/upload")?.limit == 123)
	}

	// MARK: the typed media-type door

	@Test("the typed door stores MIMEType raw values and accepts its media types")
	func typedMIMETypesAccepted() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let policy = UploadPolicy(allowedMIMETypes: [.pdf, .png])
		#expect(policy.allowedContentTypes == ["application/pdf", "image/png"])
		let route = Route.dropZone("/upload", into: root, policy: policy)
		for (name, contentType) in [("pack.pdf", "application/pdf"), ("shot.png", "image/png")] {
			let response = try await drive(
				route,
				head: UploadHead(
					path: "/upload",
					headers: headers(path: name, contentType: contentType),
					contentLength: 3
				),
				chunks: [Array("abc".utf8)]
			)
			#expect(response.status == .ok, "\(name) got \(response.status.code)")
		}
		let refused = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "note.txt", contentType: "text/plain"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(refused.status == HTTPStatus(415))
	}

	@Test("the typed door defaults match the string door and match media types case-insensitively")
	func typedMIMETypeDefaultsAndMatching() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		#expect(UploadPolicy(allowedMIMETypes: []).allowedContentTypes.isEmpty)
		let policy = UploadPolicy(allowedMIMETypes: [.pdf])
		#expect(policy.maxBytes == 8 << 20)
		#expect(policy.allowedContentTypes == ["application/pdf"])
		#expect(policy.requireSameOrigin)
		let route = Route.dropZone("/upload", into: root, policy: policy)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "PACK.PDF", contentType: "Application/PDF; charset=binary"),
				contentLength: 4
			),
			chunks: [Array("%PDF".utf8)]
		)
		#expect(response.status == .ok)
	}

	@Test("the string door still accepts a custom media type outside MIMEType")
	func stringDoorCustomType() async throws {
		let root = makeRoot()
		defer { removeRoot(root) }
		let policy = UploadPolicy(allowedContentTypes: ["application/x-webui-test"])
		let route = Route.dropZone("/upload", into: root, policy: policy)
		let response = try await drive(
			route,
			head: UploadHead(
				path: "/upload",
				headers: headers(path: "custom.bin", contentType: "application/x-webui-test"),
				contentLength: 3
			),
			chunks: [Array("abc".utf8)]
		)
		#expect(response.status == .ok)
	}

	// MARK: the admission predicate

	@Test("allows(contentType:) strips parameters, ignores case and whitespace, and matches the allowlist")
	func allowsContentType() {
		let policy = UploadPolicy(allowedContentTypes: ["application/pdf", "Image/PNG"])
		#expect(policy.allows(contentType: "application/pdf"))
		#expect(policy.allows(contentType: "Application/PDF; charset=binary"))
		#expect(policy.allows(contentType: "image/png"))
		#expect(policy.allows(contentType: "  image/png ; q=1 "))
		#expect(!policy.allows(contentType: "text/plain"))
		#expect(!policy.allows(contentType: ""))
		#expect(!policy.allows(contentType: "   "))
		#expect(!policy.allows(contentType: "; charset=x"))
	}

	@Test("an empty allowlist allows every content type")
	func allowsEmptyAllowlist() {
		let policy = UploadPolicy()
		#expect(policy.allows(contentType: "text/plain"))
		#expect(policy.allows(contentType: ""))
		#expect(policy.allows(contentType: "application/x-anything"))
		#expect(policy.allows(.octetStream))
	}

	@Test("allows(_:) is the typed MIMEType twin of allows(contentType:)")
	func allowsMIMEType() {
		let typed = UploadPolicy(allowedMIMETypes: [.pdf, .png])
		#expect(typed.allows(.pdf))
		#expect(typed.allows(.png))
		#expect(!typed.allows(.json))
		let string = UploadPolicy(allowedContentTypes: ["application/pdf"])
		#expect(string.allows(.pdf))
		#expect(!string.allows(.png))
		let custom = UploadPolicy(allowedContentTypes: ["application/x-webui-test"])
		#expect(custom.allows(contentType: "application/x-webui-test; charset=binary"))
		#expect(!custom.allows(.pdf))
	}

	// MARK: the policy defaults

	@Test("the default policy is 8 MiB, any media type, same-origin, bare filename")
	func defaultPolicy() {
		let policy = UploadPolicy()
		#expect(policy.maxBytes == 8 << 20)
		#expect(policy.allowedContentTypes.isEmpty)
		#expect(policy.requireSameOrigin)
		if case .relativeFilename = policy.pathRule {
		} else {
			Issue.record("expected .relativeFilename, got \(policy.pathRule)")
		}
	}
}
