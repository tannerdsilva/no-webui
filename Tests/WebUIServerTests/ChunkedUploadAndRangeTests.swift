import Foundation
import Logging
import NIOCore
import Testing
import WebUI
import WebUIWire
@testable import WebUIServer

// MARK: - D18: chunked upload, byte ranges, validators
//
// two layers, deliberately:
//
// * the store and the range parser are tested as values — every boundary the
//   protocol names (offset arithmetic, digest verification, session bounds,
//   suffix and unsatisfiable ranges) is a `#expect` on a number, not on a
//   served page;
// * one wire test drives a real listener with curl, because the claims that
//   matter — a 206 whose bytes are the right slice of the representation, a 416
//   with `bytes */total`, an idempotent re-send that does not append twice — are
//   about bytes on a socket. `URLSession` is the wrong instrument for the
//   gzip-variant comparison (it decompresses transparently and hides the
//   header), so the wire test reads what curl read.

// MARK: - fixtures

/// a deterministic payload whose bytes are distinguishable from a run of
/// zeros at any offset — a range test against zeros could pass on a broken
/// slice.
private func payload(_ count: Int) -> [UInt8] {
	(0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
}

private let mebibyte = 1024 * 1024
private let chunk = 64 * 1024

private func temporaryDirectory(_ label: String) -> URL {
	FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-d18-\(label)-\(UUID().uuidString)", isDirectory: true)
}

private func digest(_ bytes: [UInt8]) -> String {
	SHA256Digest.hex(bytes)
}

// MARK: - byte ranges

@Suite("byte ranges")
struct ByteRangeTests {
	@Test("a bounded range resolves to the exact slice")
	func boundedRange() {
		let resolution = HTTPByteRange.resolve("bytes=100-199", total: 1000)
		guard case .satisfiable(let range) = resolution else {
			Issue.record("expected a satisfiable range, got \(resolution)")
			return
		}
		#expect(range.start == 100)
		#expect(range.end == 199)
		#expect(range.length == 100)
		#expect(range.total == 1000)
	}

	@Test("an open-ended range ends at the last byte")
	func openEnded() {
		guard case .satisfiable(let range) = HTTPByteRange.resolve("bytes=900-", total: 1000) else {
			Issue.record("expected a satisfiable range")
			return
		}
		#expect(range.start == 900)
		#expect(range.end == 999)
	}

	@Test("a suffix range is the final N bytes, clamped to the entity")
	func suffix() {
		guard case .satisfiable(let range) = HTTPByteRange.resolve("bytes=-100", total: 1000) else {
			Issue.record("expected a satisfiable range")
			return
		}
		#expect(range.start == 900)
		#expect(range.end == 999)

		guard case .satisfiable(let whole) = HTTPByteRange.resolve("bytes=-5000", total: 1000) else {
			Issue.record("expected the whole entity")
			return
		}
		#expect(whole.start == 0)
		#expect(whole.end == 999)
	}

	@Test("an end past the entity is clamped, never over-read")
	func clampedEnd() {
		guard case .satisfiable(let range) = HTTPByteRange.resolve("bytes=0-999999", total: 1000) else {
			Issue.record("expected a satisfiable range")
			return
		}
		#expect(range.end == 999)
		#expect(range.length == 1000)
	}

	@Test("a range that names no byte of the entity is unsatisfiable")
	func unsatisfiable() {
		#expect(HTTPByteRange.resolve("bytes=1000-", total: 1000) == .unsatisfiable)
		#expect(HTTPByteRange.resolve("bytes=5000-6000", total: 1000) == .unsatisfiable)
		#expect(HTTPByteRange.resolve("bytes=-0", total: 1000) == .unsatisfiable)
		#expect(HTTPByteRange.resolve("bytes=0-0", total: 0) == .unsatisfiable)
	}

	@Test("every malformed or unserviceable header is ignored, not rejected")
	func ignored() {
		#expect(HTTPByteRange.resolve(nil, total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("items=0-10", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=-", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=5-2", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=abc-def", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=0-1,4-5", total: 1000) == .ignored)
		#expect(HTTPByteRange.resolve("bytes=+1-2", total: 1000) == .ignored)
	}

	@Test("whitespace and casing are tolerated")
	func lenientOnShape() {
		guard case .satisfiable(let range) = HTTPByteRange.resolve("BYTES= 10 - 19 ", total: 100) else {
			Issue.record("expected a satisfiable range")
			return
		}
		#expect(range.start == 10)
		#expect(range.end == 19)
	}
}

// MARK: - validators

@Suite("asset validators")
struct AssetValidatorTests {
	private func buffer(_ bytes: [UInt8]) -> ByteBuffer { ByteBuffer(bytes: bytes) }

	@Test("an entity tag is a quoted, truncated digest plus the length")
	func tagShape() {
		let tag = entityTag(buffer(payload(64)))
		#expect(tag.hasPrefix("\""))
		#expect(tag.hasSuffix("\""))
		let inner = String(tag.dropFirst().dropLast())
		let parts = inner.split(separator: "-")
		#expect(parts.count == 2)
		#expect(parts.first?.count == 16)
		#expect(parts.first?.allSatisfy { $0.isHexDigit } == true)
		#expect(parts.last == "64")
	}

	@Test("equal bytes share a tag, different bytes do not")
	func tagIdentity() {
		#expect(entityTag(buffer(payload(64))) == entityTag(buffer(payload(64))))
		#expect(entityTag(buffer(payload(64))) != entityTag(buffer(payload(65))))
	}

	@Test("If-None-Match matches the tag, a list member, and `*`")
	func ifNoneMatch() {
		let tag = entityTag(buffer(payload(8)))
		#expect(AssetConditions(ifNoneMatch: tag).matchesTag(tag))
		#expect(AssetConditions(ifNoneMatch: "\"other\", \(tag)").matchesTag(tag))
		#expect(AssetConditions(ifNoneMatch: "*").matchesTag(tag))
		#expect(!AssetConditions(ifNoneMatch: "\"other\"").matchesTag(tag))
		#expect(!AssetConditions(ifNoneMatch: tag).matchesTag(nil))
	}

	@Test("If-Range must name the chosen variant")
	func ifRange() {
		#expect(AssetConditions(ifRange: nil).rangeIsFresh(tag: "\"a\""))
		#expect(AssetConditions(ifRange: "\"a\"").rangeIsFresh(tag: "\"a\""))
		#expect(!AssetConditions(ifRange: "\"b\"").rangeIsFresh(tag: "\"a\""))
		// a date-shaped If-Range cannot match a tag: answer the whole entity.
		#expect(!AssetConditions(ifRange: "Wed, 21 Oct 2015 07:28:00 GMT").rangeIsFresh(tag: "\"a\""))
	}
}

// MARK: - the store

@Suite("chunked upload store")
struct ChunkedUploadStoreTests {
	private func makeStore(
		directory: URL,
		chunkBytes: Int = chunk,
		maxUploadBytes: Int = 4 * mebibyte,
		maxSessions: Int = 4,
		idleSeconds: Int = 900
	) -> ChunkedUploadStore {
		ChunkedUploadStore(
			config: ChunkedUploadConfig(
				chunkBytes: chunkBytes,
				maxUploadBytes: maxUploadBytes,
				maxSessions: maxSessions,
				idleSeconds: idleSeconds,
				directory: directory
			),
			logger: Logger(label: "d18.test") { _ in SwiftLogNoOpLogHandler() }
		)
	}

	@Test("a session opens at zero and reports the chunk size")
	func open() async throws {
		let directory = temporaryDirectory("open")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory)
		let opening = try await store.open(name: "report.bin", total: 1024, digest: nil)
		#expect(!opening.resumed)
		#expect(opening.session.received == 0)
		#expect(opening.session.total == 1024)
		#expect(opening.session.name == "report.bin")
		#expect(await store.chunkBytes == chunk)
		#expect(await store.stats().sessions == 1)
	}

	@Test("chunks append in order and the running state follows")
	func append() async throws {
		let directory = temporaryDirectory("append")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let bytes = Array("abcdefgh".utf8)
		let opening = try await store.open(name: "a", total: bytes.count, digest: nil)
		let id = opening.session.id

		let first = try await store.append(id: id, offset: 0, chunk: Array(bytes[0..<4]))
		#expect(first.received == 4)
		let second = try await store.append(id: id, offset: 4, chunk: Array(bytes[4..<8]))
		#expect(second.received == 8)
		#expect(second.complete)
	}

	@Test("a re-sent chunk is verified and skipped, never appended twice")
	func idempotentResend() async throws {
		let directory = temporaryDirectory("resend")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let bytes = Array("abcdefgh".utf8)
		let id = try await store.open(name: "a", total: 8, digest: nil).session.id
		_ = try await store.append(id: id, offset: 0, chunk: Array(bytes[0..<4]))
		// the same bytes again: idempotent, offset unchanged
		let again = try await store.append(id: id, offset: 0, chunk: Array(bytes[0..<4]))
		#expect(again.received == 4)
		// different bytes at the same offset: not a re-send, a stale view
		await #expect(throws: ChunkedUploadError.badOffset(expected: 4, received: 0)) {
			_ = try await store.append(id: id, offset: 0, chunk: Array("XXXX".utf8))
		}
		// and the file still holds the original bytes
		let part = directory.appendingPathComponent("parts/\(id).part")
		#expect(try Data(contentsOf: part) == Data(bytes[0..<4]))
	}

	@Test("a gap is refused with the offset the client should use")
	func gap() async throws {
		let directory = temporaryDirectory("gap")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let id = try await store.open(name: "a", total: 100, digest: nil).session.id
		await #expect(throws: ChunkedUploadError.badOffset(expected: 0, received: 8)) {
			_ = try await store.append(id: id, offset: 8, chunk: Array("abcd".utf8))
		}
	}

	@Test("the store's own bounds refuse what the route cannot serve")
	func bounds() async throws {
		let directory = temporaryDirectory("bounds")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4, maxUploadBytes: 16, maxSessions: 1)

		await #expect(throws: ChunkedUploadError.tooLarge(limit: 16, declared: 17)) {
			_ = try await store.open(name: "a", total: 17, digest: nil)
		}
		await #expect(throws: ChunkedUploadError.badTotal("0")) {
			_ = try await store.open(name: "a", total: 0, digest: nil)
		}
		await #expect(throws: ChunkedUploadError.badDigest("nope")) {
			_ = try await store.open(name: "a", total: 8, digest: "nope")
		}

		let id = try await store.open(name: "a", total: 6, digest: nil).session.id
		await #expect(throws: ChunkedUploadError.chunkTooLarge(limit: 4, received: 5)) {
			_ = try await store.append(id: id, offset: 0, chunk: Array("abcde".utf8))
		}
		_ = try await store.append(id: id, offset: 0, chunk: Array("abcd".utf8))
		// a full chunk at the last offset would run past the declared total
		await #expect(throws: ChunkedUploadError.exceedsTotal(total: 6, received: 8)) {
			_ = try await store.append(id: id, offset: 4, chunk: Array("efgh".utf8))
		}
		// the one slot is taken, so a second identity is refused rather than
		// evicting the upload in flight
		await #expect(throws: ChunkedUploadError.tooManySessions(limit: 1)) {
			_ = try await store.open(name: "b", total: 8, digest: nil)
		}
	}

	@Test("completion verifies the file on disk and publishes it")
	func complete() async throws {
		let directory = temporaryDirectory("complete")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory)
		let bytes = payload(chunk + 17)
		let id = try await store.open(name: "photo.bin", total: bytes.count, digest: digest(bytes)).session.id
		_ = try await store.append(id: id, offset: 0, chunk: Array(bytes[0..<chunk]))
		_ = try await store.append(id: id, offset: chunk, chunk: Array(bytes[chunk...]))

		let outcome = try await store.complete(id: id)
		#expect(outcome.bytes == bytes.count)
		#expect(outcome.digest == digest(bytes))
		#expect(outcome.name == "photo.bin")
		#expect(try Data(contentsOf: URL(fileURLWithPath: outcome.path)) == Data(bytes))
		#expect(await store.status(id: id) == nil)
		#expect(await store.stats().sessions == 0)
	}

	@Test("a digest mismatch discards the session and publishes nothing")
	func digestMismatch() async throws {
		let directory = temporaryDirectory("mismatch")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let id = try await store.open(name: "a.bin", total: 4, digest: digest(Array("nope".utf8))).session.id
		_ = try await store.append(id: id, offset: 0, chunk: Array("real".utf8))
		await #expect(throws: ChunkedUploadError.digestMismatch(expected: digest(Array("nope".utf8)), actual: digest(Array("real".utf8)))) {
			_ = try await store.complete(id: id)
		}
		#expect(await store.status(id: id) == nil)
		#expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("a.bin").path))
		#expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("parts/\(id).part").path))
	}

	@Test("completing an incomplete session is refused")
	func incomplete() async throws {
		let directory = temporaryDirectory("incomplete")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let id = try await store.open(name: "a", total: 8, digest: nil).session.id
		_ = try await store.append(id: id, offset: 0, chunk: Array("abcd".utf8))
		await #expect(throws: ChunkedUploadError.incomplete(received: 4, total: 8)) {
			_ = try await store.complete(id: id)
		}
	}

	@Test("a re-sent init resumes the same session")
	func resume() async throws {
		let directory = temporaryDirectory("resume")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, chunkBytes: 4)
		let bytes = Array("abcdefgh".utf8)
		let first = try await store.open(name: "a.bin", total: 8, digest: nil)
		_ = try await store.append(id: first.session.id, offset: 0, chunk: Array(bytes[0..<4]))

		let again = try await store.open(name: "a.bin", total: 8, digest: nil)
		#expect(again.resumed)
		#expect(again.session.id == first.session.id)
		#expect(again.session.received == 4)
		#expect(await store.stats().resumed == 1)
		#expect(await store.stats().sessions == 1)

		// a different digest is a different file: new session, not a resume
		let other = try await store.open(name: "a.bin", total: 8, digest: digest(bytes))
		#expect(!other.resumed)
		#expect(other.session.id != first.session.id)
	}

	@Test("discard deletes the part file and is safe twice")
	func discard() async throws {
		let directory = temporaryDirectory("discard")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory)
		let id = try await store.open(name: "a", total: 8, digest: nil).session.id
		let part = directory.appendingPathComponent("parts/\(id).part")
		#expect(FileManager.default.fileExists(atPath: part.path))
		await store.discard(id: id)
		#expect(!FileManager.default.fileExists(atPath: part.path))
		await store.discard(id: id)
		#expect(await store.stats().sessions == 0)
	}

	@Test("a sweep reclaims an idle session")
	func sweep() async throws {
		let directory = temporaryDirectory("sweep")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, idleSeconds: 1)
		let id = try await store.open(name: "a", total: 8, digest: nil).session.id
		try await Task.sleep(for: .milliseconds(1200))
		#expect(await store.sweep() == 1)
		#expect(await store.stats().swept == 1)
		#expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("parts/\(id).part").path))
	}

	@Test("the reaper reclaims without a further request")
	func reaper() async throws {
		let directory = temporaryDirectory("reaper")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = makeStore(directory: directory, idleSeconds: 1)
		_ = try await store.open(name: "a", total: 8, digest: nil)
		let reaper = ChunkedUploadReaper(store: store, interval: .milliseconds(50))
		let task = Task { try await reaper.run() }
		defer { task.cancel() }
		try await Task.sleep(for: .milliseconds(1400))
		#expect(await store.stats().swept >= 1)
		#expect(await store.stats().sessions == 0)
	}

	@Test("file names cannot escape the upload directory")
	func sanitizedNames() {
		#expect(ChunkedUploadStore.sanitizedName("../../etc/passwd") == "passwd")
		#expect(ChunkedUploadStore.sanitizedName("..\\..\\windows\\system32\\config") == "config")
		#expect(ChunkedUploadStore.sanitizedName("../report.bin") == "report.bin")
		#expect(ChunkedUploadStore.sanitizedName("..") == "upload")
		#expect(ChunkedUploadStore.sanitizedName("") == "upload")
		#expect(ChunkedUploadStore.sanitizedName("photo 2026 (1).png") == "photo_2026__1_.png")
		#expect(!ChunkedUploadStore.sanitizedName("../../etc/passwd").contains("/"))
	}
}

// MARK: - the wire

/// what one curl exchange read: the status, the headers (lowercased names) and
/// the body bytes exactly as they arrived.
private struct WireReply {
	var status: Int
	var headers: [String: String]
	var body: Data

	func header(_ name: String) -> String? { headers[name.lowercased()] }
}

private enum WireError: Error {
	case curlFailed(String)
	case badStatus(String)
}

/// one request through `/usr/bin/curl`, which does not decompress a
/// `Content-Encoding: gzip` body and does not hide the header — the two things
/// the gzip-variant range comparison needs to be about bytes.
private func wire(
	port: Int,
	path: String,
	method: String = "GET",
	headers: [String: String] = [:],
	body: Data? = nil
) throws -> WireReply {
	let directory = FileManager.default.temporaryDirectory
	let headerFile = directory.appendingPathComponent("d18-headers-\(UUID().uuidString)")
	let bodyFile = directory.appendingPathComponent("d18-body-\(UUID().uuidString)")
	let requestFile = directory.appendingPathComponent("d18-request-\(UUID().uuidString)")
	defer {
		for file in [headerFile, bodyFile, requestFile] { try? FileManager.default.removeItem(at: file) }
	}

	var arguments = [
		"-s", "--max-time", "20",
		"-D", headerFile.path,
		"-o", bodyFile.path,
		"-w", "%{http_code}",
		"-X", method,
		"-H", "Expect:",
	]
	if let body {
		try body.write(to: requestFile)
		arguments.append(contentsOf: ["--data-binary", "@\(requestFile.path)"])
	}
	for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
		arguments.append(contentsOf: ["-H", "\(name): \(value)"])
	}
	arguments.append("http://127.0.0.1:\(port)\(path)")

	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
	process.arguments = arguments
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = Pipe()
	try process.run()
	let statusData = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	guard process.terminationStatus == 0 else {
		throw WireError.curlFailed("curl exited \(process.terminationStatus) for \(method) \(path)")
	}
	guard let status = Int(String(decoding: statusData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else {
		throw WireError.badStatus("no status for \(method) \(path)")
	}

	var headersOut: [String: String] = [:]
	let rawHeaders = (try? String(contentsOf: headerFile, encoding: .utf8)) ?? ""
	for line in rawHeaders.split(separator: "\r\n") {
		guard let colon = line.firstIndex(of: ":") else { continue }
		let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
		let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
		if name.hasPrefix("http/") { continue }
		headersOut[name] = value
	}
	let responseBody = (try? Data(contentsOf: bodyFile)) ?? Data()
	return WireReply(status: status, headers: headersOut, body: responseBody)
}

/// boot a real listener with the upload table and one range-testable asset,
/// run `body`, and always stop it.
private func withMediaServer<T: Sendable>(
	store: ChunkedUploadStore,
	payload bytes: [UInt8],
	_ body: @Sendable (Int) async throws -> T
) async throws -> T {
	let port = try await hostFreePort(base: 55_600)
	var config = WebUIServerConfig(
		host: "127.0.0.1",
		port: port,
		assets: [
			WebUIAsset(
				path: "/media/payload.bin",
				bytes: bytes,
				contentType: "application/octet-stream",
				cacheSeconds: 3600
			)
		]
	)
	config.host = "127.0.0.1"
	config.port = port
	let router = Router {
		Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
		ChunkedUploadRoutes.routes(store)
	}
	let server = WebUIServer(
		router: router,
		config: config,
		logger: Logger(label: "d18.wire") { _ in SwiftLogNoOpLogHandler() }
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

@Suite("chunked upload + range over the wire", .serialized)
struct ChunkedUploadAndRangeWireTests {
	@Test("206 is the exact slice of the representation, and 416 names the length")
	func rangesOverTheWire() async throws {
		let bytes = payload(2 * mebibyte)
		let directory = temporaryDirectory("wire-ranges")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ChunkedUploadStore(
			config: ChunkedUploadConfig(directory: directory),
			logger: Logger(label: "d18.wire.store") { _ in SwiftLogNoOpLogHandler() }
		)

		try await withMediaServer(store: store, payload: bytes) { port in
			// 1. the full body, and the validators it advertises
			let full = try wire(port: port, path: "/media/payload.bin")
			#expect(full.status == 200)
			#expect(full.body == Data(bytes))
			#expect(full.header("Accept-Ranges") == "bytes")
			let tag = try #require(full.header("ETag"))
			#expect(full.header("Content-Length") == "\(bytes.count)")

			// 2. a bounded range is the same bytes as the corresponding slice
			let bounded = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=1000-1999"]
			)
			#expect(bounded.status == 206)
			#expect(bounded.header("Content-Range") == "bytes 1000-1999/\(bytes.count)")
			#expect(bounded.header("Content-Length") == "1000")
			#expect(bounded.body == Data(bytes[1000..<2000]))

			// 3. a suffix range is the tail
			let tail = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=-1024"]
			)
			#expect(tail.status == 206)
			#expect(tail.header("Content-Range") == "bytes \(bytes.count - 1024)-\(bytes.count - 1)/\(bytes.count)")
			#expect(tail.body == Data(bytes[(bytes.count - 1024)...]))

			// 4. an open-ended range runs to the end
			let open = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=\(bytes.count - 100)-"]
			)
			#expect(open.status == 206)
			#expect(open.body == Data(bytes[(bytes.count - 100)...]))

			// 5. a range that names no byte answers 416 with the length
			let unsatisfiable = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=\(bytes.count * 2)-"]
			)
			#expect(unsatisfiable.status == 416)
			#expect(unsatisfiable.header("Content-Range") == "bytes */\(bytes.count)")
			#expect(unsatisfiable.body.isEmpty)

			// 6. multi-range is ignored (no multipart body is built)
			let multi = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=0-1,4-5"]
			)
			#expect(multi.status == 200)
			#expect(multi.body.count == bytes.count)

			// 7. If-None-Match revalidates
			let notModified = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["If-None-Match": tag]
			)
			#expect(notModified.status == 304)
			#expect(notModified.body.isEmpty)

			// 8. If-Range with the current tag serves the slice; a stale one serves all
			let fresh = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=0-9", "If-Range": tag]
			)
			#expect(fresh.status == 206)
			#expect(fresh.body == Data(bytes[0..<10]))
			let stale = try wire(
				port: port, path: "/media/payload.bin",
				headers: ["Range": "bytes=0-9", "If-Range": "\"stale\""]
			)
			#expect(stale.status == 200)
			#expect(stale.body.count == bytes.count)
		}
	}

	@Test("a range over the gzip variant addresses gzip octets, not source octets")
	func gzipVariantRanges() async throws {
		let bytes = payload(4096)
		let directory = temporaryDirectory("wire-gzip")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ChunkedUploadStore(
			config: ChunkedUploadConfig(directory: directory),
			logger: Logger(label: "d18.wire.store") { _ in SwiftLogNoOpLogHandler() }
		)

		try await withMediaServer(store: store, payload: bytes) { port in
			// the engine script is served with a pre-compressed variant; curl is
			// asked for gzip explicitly so the negotiated representation is the
			// one whose octets a range addresses.
			let identity = try wire(port: port, path: "/ui/webui-engine.js", headers: ["Accept-Encoding": "identity"])
			let compressed = try wire(port: port, path: "/ui/webui-engine.js", headers: ["Accept-Encoding": "gzip"])
			#expect(identity.status == 200)
			#expect(compressed.status == 200)
			#expect(compressed.header("Content-Encoding") == "gzip")
			#expect(compressed.body.count < identity.body.count)
			let identityTag = try #require(identity.header("ETag"))
			let gzipTag = try #require(compressed.header("ETag"))
			#expect(identityTag != gzipTag)

			let slice = try wire(
				port: port, path: "/ui/webui-engine.js",
				headers: ["Accept-Encoding": "gzip", "Range": "bytes=0-99"]
			)
			#expect(slice.status == 206)
			#expect(slice.header("Content-Range") == "bytes 0-99/\(compressed.body.count)")
			#expect(slice.header("Content-Encoding") == "gzip")
			#expect(slice.header("ETag") == gzipTag)
			#expect(slice.body == compressed.body.prefix(100))

			// the same header against the identity variant ranges the source bytes
			let plain = try wire(
				port: port, path: "/ui/webui-engine.js",
				headers: ["Accept-Encoding": "identity", "Range": "bytes=0-99"]
			)
			#expect(plain.status == 206)
			#expect(plain.header("Content-Range") == "bytes 0-99/\(identity.body.count)")
			#expect(plain.body == identity.body.prefix(100))
		}
	}

	@Test("the chunk protocol runs init, patch, resume, complete over the wire")
	func uploadProtocolOverTheWire() async throws {
		let bytes = payload(chunk + 4096)
		let directory = temporaryDirectory("wire-upload")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ChunkedUploadStore(
			config: ChunkedUploadConfig(
				chunkBytes: chunk,
				maxUploadBytes: 2 * mebibyte,
				maxSessions: 4,
				idleSeconds: 600,
				directory: directory
			),
			logger: Logger(label: "d18.wire.store") { _ in SwiftLogNoOpLogHandler() }
		)

		try await withMediaServer(store: store, payload: []) { port in
			// 1. init names the session and the chunk size
			let opened = try wire(
				port: port, path: "/__upload/init", method: "POST",
				headers: [
					"X-Upload-Name": "report.bin",
					"X-Upload-Total-Bytes": "\(bytes.count)",
					"X-Upload-SHA256": digest(bytes),
				]
			)
			#expect(opened.status == 201)
			let opening = try #require(JSONSerialization.jsonObject(with: opened.body) as? [String: Any])
			let id = try #require(opening["upload"] as? String)
			#expect(opening["chunk"] as? Int == chunk)
			#expect(opening["received"] as? Int == 0)
			#expect(opening["resumed"] as? Bool == false)
			#expect(opening["name"] as? String == "report.bin")

			// 2. the first chunk appends
			let first = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "0"],
				body: Data(bytes[0..<chunk])
			)
			#expect(first.status == 200)
			let firstAnswer = try #require(JSONSerialization.jsonObject(with: first.body) as? [String: Any])
			#expect(firstAnswer["received"] as? Int == chunk)

			// 3. re-sending the same chunk is idempotent: same offset, no growth
			let reSent = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "0"],
				body: Data(bytes[0..<chunk])
			)
			#expect(reSent.status == 200)
			let reSentAnswer = try #require(JSONSerialization.jsonObject(with: reSent.body) as? [String: Any])
			#expect(reSentAnswer["received"] as? Int == chunk)

			// 4. a chunk that does not match what is on disk is refused
			let stale = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "0"],
				body: Data(repeating: 0xAA, count: chunk)
			)
			#expect(stale.status == 409)

			// 5. a chunk past the declared chunk size is refused before it counts
			let oversized = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "\(chunk)"],
				body: Data(repeating: 0x01, count: chunk * 2)
			)
			#expect(oversized.status == 413)

			// 6. status reports where the server got to
			let status = try wire(port: port, path: "/__upload/\(id)")
			#expect(status.status == 200)
			let state = try #require(JSONSerialization.jsonObject(with: status.body) as? [String: Any])
			#expect(state["received"] as? Int == chunk)
			#expect(state["total"] as? Int == bytes.count)

			// 7. the tail completes the file
			let tail = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "\(chunk)"],
				body: Data(bytes[chunk...])
			)
			#expect(tail.status == 200)

			// 8. complete verifies the digest and publishes
			let completed = try wire(
				port: port, path: "/__upload/\(id)/complete", method: "POST"
			)
			#expect(completed.status == 200)
			let outcome = try #require(JSONSerialization.jsonObject(with: completed.body) as? [String: Any])
			#expect(outcome["ok"] as? Bool == true)
			#expect(outcome["sha256"] as? String == digest(bytes))
			#expect(outcome["bytes"] as? Int == bytes.count)
			let path = try #require(outcome["path"] as? String)
			#expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data(bytes))

			// 9. the session is gone
			let after = try wire(port: port, path: "/__upload/\(id)")
			#expect(after.status == 404)

			// 10. an unknown session and a bad total are answered, not crashed on
			let unknown = try wire(
				port: port, path: "/__upload/nope", method: "PATCH",
				headers: ["X-Upload-Offset": "0"], body: Data("x".utf8)
			)
			#expect(unknown.status == 404)
			let badTotal = try wire(
				port: port, path: "/__upload/init", method: "POST",
				headers: ["X-Upload-Name": "a", "X-Upload-Total-Bytes": "0"]
			)
			#expect(badTotal.status == 413)
		}
	}

	@Test("a digest mismatch at completion answers 409 with what landed")
	func digestMismatchOverTheWire() async throws {
		let bytes = payload(1024)
		let directory = temporaryDirectory("wire-mismatch")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ChunkedUploadStore(
			config: ChunkedUploadConfig(chunkBytes: 1024, directory: directory),
			logger: Logger(label: "d18.wire.store") { _ in SwiftLogNoOpLogHandler() }
		)

		try await withMediaServer(store: store, payload: []) { port in
			let opened = try wire(
				port: port, path: "/__upload/init", method: "POST",
				headers: [
					"X-Upload-Name": "wrong.bin",
					"X-Upload-Total-Bytes": "\(bytes.count)",
					"X-Upload-SHA256": digest(Array("not this".utf8)),
				]
			)
			#expect(opened.status == 201)
			let id = try #require(
				(JSONSerialization.jsonObject(with: opened.body) as? [String: Any])?["upload"] as? String
			)
			_ = try wire(
				port: port, path: "/__upload/\(id)", method: "PATCH",
				headers: ["X-Upload-Offset": "0"], body: Data(bytes)
			)
			let completed = try wire(port: port, path: "/__upload/\(id)/complete", method: "POST")
			#expect(completed.status == 409)
			let answer = try #require(JSONSerialization.jsonObject(with: completed.body) as? [String: Any])
			#expect(answer["ok"] as? Bool == false)
			#expect(answer["sha256"] as? String == digest(bytes))
			#expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("wrong.bin").path))
		}
	}
}
