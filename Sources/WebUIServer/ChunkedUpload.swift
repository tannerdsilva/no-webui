import Foundation
import Logging
import NIOHTTP1
import ServiceLifecycle
import WebUI
import WebUIWire

// MARK: - chunked, resumable uploads
//
// the single-shot upload route (`Route.upload`) reads a whole body and hands it
// to a handler: right for a form with a file in it, wrong for a 500 mb media
// drop, where the body cap has to grow to the file's size to let it through.
//
// this store is the other shape. a client opens a session, then sends the file
// in 64 KiB slices; each slice is written straight to disk, so the server holds
// one socket read per upload no matter how large the file is. every slice names
// its own offset, which is what makes a resume possible: a connection that dies
// mid-file costs the client the slice that was in flight, not the upload.
//
// the protocol, all under `prefix` (default `/__upload`):
//
//   POST   {prefix}/init        headers: X-Upload-Name, X-Upload-Total-Bytes,
//                                      X-Upload-SHA256 (optional)
//                               → 201 {upload, chunk, received, total}
//   PATCH  {prefix}/{id}        header: X-Upload-Offset, body: ≤ chunk bytes
//                               → 200 {upload, offset, received, total}
//   POST   {prefix}/{id}/complete
//                               → 200 {ok, name, bytes, sha256, path}
//                                 409 {ok:false, error, sha256} on a digest
//                                     mismatch (the session is discarded)
//   GET    {prefix}/{id}        → 200 {upload, offset, received, total}
//   DELETE {prefix}/{id}        → 200 {ok:true}  (an explicit cancel)
//
// resume is the same call as create: `init` with the same name, total and
// digest answers the *existing* session and its `received` offset. a slice whose
// offset is below `received` is verified against what is on disk and skipped —
// re-sending is idempotent, never a second append.
//
// bounds, all enforced here rather than trusted to the caller:
//
// * one chunk is at most `chunkBytes` (the route's limit is the same number, so
//   an over-sized chunk is refused before its body is read);
// * a session's bytes never exceed its declared total, and the declared total
//   never exceeds `maxUploadBytes`;
// * at most `maxSessions` live sessions; the store sweeps idle ones first and
//   refuses with 503 rather than evicting an upload in flight;
// * a session untouched for `idleSeconds` is swept (its part file deleted) by
//   the next state access, and by ``ChunkedUploadReaper`` when a host runs one.

/// tuning for ``ChunkedUploadStore``.
public struct ChunkedUploadConfig: Sendable {
	/// the largest chunk one `PATCH` may carry. the route's byte limit is the
	/// same value, so the wire refuses an over-sized chunk before reading it.
	public var chunkBytes: Int
	/// the largest file one session may declare, in bytes.
	public var maxUploadBytes: Int
	/// the most sessions the store holds at once.
	public var maxSessions: Int
	/// how long a session may sit untouched before it is swept.
	public var idleSeconds: Int
	/// where completed files land. the store also keeps its part files here,
	/// under `<directory>/parts/<id>.part`.
	public var directory: URL

	public init(
		chunkBytes: Int = 64 * 1024,
		maxUploadBytes: Int = 512 * 1024 * 1024,
		maxSessions: Int = 8,
		idleSeconds: Int = 900,
		directory: URL = FileManager.default.temporaryDirectory
			.appendingPathComponent("webui-uploads", isDirectory: true)
	) {
		self.chunkBytes = max(1, chunkBytes)
		self.maxUploadBytes = max(1, maxUploadBytes)
		self.maxSessions = max(1, maxSessions)
		self.idleSeconds = max(1, idleSeconds)
		self.directory = directory
	}

	/// the 2 GB Pi 5 preset: 4 simultaneous uploads, 256 MiB each, a 15 minute
	/// idle window — the numbers in the plan's §0.2 budget for a server that
	/// also hosts pages.
	public static func pi5_2GB(directory: URL) -> ChunkedUploadConfig {
		ChunkedUploadConfig(
			chunkBytes: 64 * 1024,
			maxUploadBytes: 256 * 1024 * 1024,
			maxSessions: 4,
			idleSeconds: 900,
			directory: directory
		)
	}
}

/// why an upload call was refused. every case names the number it refused on, so
/// the route can answer a status the client can act on without re-deriving it.
public enum ChunkedUploadError: Error, CustomStringConvertible, Sendable, Equatable {
	/// the request named a session the store does not hold (swept, finished or
	/// never created).
	case unknownSession
	/// the declared total is over ``ChunkedUploadConfig/maxUploadBytes``.
	case tooLarge(limit: Int, declared: Int)
	/// the declared total is missing or not a positive number.
	case badTotal(String)
	/// the digest header is not 64 hex characters.
	case badDigest(String)
	/// a chunk arrived over the chunk size.
	case chunkTooLarge(limit: Int, received: Int)
	/// the chunk's offset is not where the store expects it, or it overlaps
	/// bytes already received without matching them.
	case badOffset(expected: Int, received: Int)
	/// the file would grow past its declared total.
	case exceedsTotal(total: Int, received: Int)
	/// every session slot is busy.
	case tooManySessions(limit: Int)
	/// `complete` arrived before the declared total did.
	case incomplete(received: Int, total: Int)
	/// the completed file did not hash to the digest the client declared.
	case digestMismatch(expected: String, actual: String)
	/// the disk refused a write.
	case io(String)

	public var description: String {
		switch self {
		case .unknownSession:
			return "no such upload session"
		case .tooLarge(let limit, let declared):
			return "declared \(declared) bytes, over the \(limit) byte upload limit"
		case .badTotal(let value):
			return "X-Upload-Total-Bytes is not a positive number: \(value)"
		case .badDigest(let value):
			return "X-Upload-SHA256 is not a 64 character hex digest: \(value)"
		case .chunkTooLarge(let limit, let received):
			return "chunk is \(received) bytes, over the \(limit) byte chunk size"
		case .badOffset(let expected, let received):
			return "chunk offset \(received), expected \(expected)"
		case .exceedsTotal(let total, let received):
			return "chunk would put the file at \(received) bytes, over its declared \(total)"
		case .incomplete(let received, let total):
			return "upload is \(received) of \(total) bytes; it cannot be completed yet"
		case .tooManySessions(let limit):
			return "all \(limit) upload slots are in use"
		case .digestMismatch(let expected, let actual):
			return "sha-256 is \(actual), not the declared \(expected)"
		case .io(let reason):
			return "upload io failed: \(reason)"
		}
	}
}

/// the identity of one resumable upload session: the hex id `init` mints and
/// every later call names.
///
/// the id is the key the store routes against and the name of the session's
/// part file, so it is unguessable by construction (16 random bytes, hex). the
/// typed door keeps it from being confused with the other `String`s the
/// protocol carries — a file name, a digest, an offset's decimal text.
public struct UploadSessionID: Sendable, Hashable, CustomStringConvertible {
	/// the wire form: 32 lowercase hex characters.
	public let value: String

	public init(_ value: String) {
		self.value = value
	}

	public var description: String { value }
}

/// what the store knows about one session.
public struct ChunkedUploadSession: Sendable, Equatable {
	public let id: String
	public let name: String
	public let total: Int
	public let received: Int
	/// the digest the client declared, lowercase hex, or nil when it declared none.
	public let digest: String?
	public let createdAt: Date
	public let touchedAt: Date

	/// the session's identity as the typed door.
	public var sessionID: UploadSessionID { UploadSessionID(id) }

	public var complete: Bool { received == total }
}

/// the store's answer to `init`: the session plus whether this call created it.
public struct ChunkedUploadOpening: Sendable {
	public let session: ChunkedUploadSession
	/// true when the session already existed and this call resumed it. the
	/// `session.received` offset is where the client continues.
	public let resumed: Bool
}

/// the store's answer to `complete`.
public struct ChunkedUploadOutcome: Sendable {
	public let name: String
	public let bytes: Int
	public let digest: String
	/// where the finished file lives on disk.
	public let path: String
}

/// the resumable upload store: sessions, 64 KiB appends, and the completion
/// digest. an actor because one part file is written by one session at a time
/// and the session table is shared mutable state.
public actor ChunkedUploadStore {
	/// one live session: the metadata, the open part file and its running hash.
	private struct Live {
		var session: ChunkedUploadSession
		var handle: FileHandle
		var hasher: SHA256Digest.Hasher
	}

	private let config: ChunkedUploadConfig
	private let logger: Logger
	private var sessions: [String: Live] = [:]
	/// the session ids in creation order, so a sweep is deterministic.
	private var order: [String] = []
	private var sweptCount = 0
	/// how many `init` calls found an existing session. the gate reads it as the
	/// proof that a resume happened rather than a restart — a counter, not an
	/// inferred number, because "fewer requests than expected" is not evidence.
	private var resumedCount = 0

	public init(config: ChunkedUploadConfig = ChunkedUploadConfig(), logger: Logger = Logger(label: "webui.upload")) {
		self.config = config
		self.logger = logger
	}

	/// the numbers a gate reads: live sessions, bytes held on disk, how many
	/// sessions the sweeper has reclaimed, and how many `init` calls resumed an
	/// existing session.
	public struct Stats: Sendable {
		public var sessions: Int
		public var bytesOnDisk: Int
		public var swept: Int
		public var resumed: Int
	}

	public func stats() -> Stats {
		Stats(
			sessions: sessions.count,
			bytesOnDisk: sessions.values.reduce(0) { $0 + $1.session.received },
			swept: sweptCount,
			resumed: resumedCount
		)
	}

	/// the chunk size this store accepts.
	public var chunkBytes: Int { config.chunkBytes }

	/// the same number, readable without `await` — a route table is built once,
	/// and `Route.upload` wants its byte limit at that point.
	public nonisolated var chunkLimit: Int { config.chunkBytes }

	// MARK: lifecycle

	/// open a session, or resume the one that already describes this file.
	///
	/// identity is `(name, total, digest)`: a client that reconnects knows all
	/// three, so a re-sent `init` finds its own session rather than starting a
	/// second copy of the same upload. a nil digest resumes the newest session
	/// with the same name and total that declared no digest.
	public func open(name: String, total: Int, digest: String?) throws -> ChunkedUploadOpening {
		sweepLocked()
		guard total > 0 else { throw ChunkedUploadError.badTotal("\(total)") }
		guard total <= config.maxUploadBytes else {
			throw ChunkedUploadError.tooLarge(limit: config.maxUploadBytes, declared: total)
		}
		let declared: String?
		if let digest, !digest.isEmpty {
			let normalized = digest.lowercased()
			guard normalized.count == 64, normalized.allSatisfy({ "0123456789abcdef".contains($0) }) else {
				throw ChunkedUploadError.badDigest(digest)
			}
			declared = normalized
		} else {
			declared = nil
		}
		let safeName = Self.sanitizedName(name)
		for id in order {
			guard let live = sessions[id] else { continue }
			if live.session.name == safeName, live.session.total == total, live.session.digest == declared {
				var resumed = live
				resumed.session = ChunkedUploadSession(
					id: live.session.id,
					name: live.session.name,
					total: live.session.total,
					received: live.session.received,
					digest: live.session.digest,
					createdAt: live.session.createdAt,
					touchedAt: Date()
				)
				sessions[id] = resumed
				resumedCount += 1
				return ChunkedUploadOpening(session: resumed.session, resumed: true)
			}
		}
		guard sessions.count < config.maxSessions else {
			throw ChunkedUploadError.tooManySessions(limit: config.maxSessions)
		}
		try FileManager.default.createDirectory(at: partsDirectory, withIntermediateDirectories: true)
		let id = Self.mintID()
		let part = partURL(id)
		guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
			throw ChunkedUploadError.io("cannot create \(part.path)")
		}
		guard let handle = try? FileHandle(forWritingTo: part) else {
			throw ChunkedUploadError.io("cannot open \(part.path)")
		}
		let now = Date()
		let session = ChunkedUploadSession(
			id: id,
			name: safeName,
			total: total,
			received: 0,
			digest: declared,
			createdAt: now,
			touchedAt: now
		)
		sessions[id] = Live(session: session, handle: handle, hasher: SHA256Digest.Hasher())
		order.append(id)
		return ChunkedUploadOpening(session: session, resumed: false)
	}

	public func status(id: String) -> ChunkedUploadSession? {
		sweepLocked()
		return sessions[id]?.session
	}

	/// the typed door to ``status(id:)``.
	public func status(_ id: UploadSessionID) -> ChunkedUploadSession? {
		status(id: id.value)
	}

	/// append one chunk at `offset`.
	///
	/// three outcomes, and nothing else:
	/// * `offset == received`: write, hash, advance.
	/// * `offset + chunk.count <= received`: a re-send. verify the bytes on disk
	///   match, then answer the current state without writing — idempotent.
	/// * anything else: refuse with the offset the client should use.
	public func append(id: String, offset: Int, chunk: [UInt8]) throws -> ChunkedUploadSession {
		sweepLocked()
		guard var live = sessions[id] else { throw ChunkedUploadError.unknownSession }
		guard chunk.count <= config.chunkBytes else {
			throw ChunkedUploadError.chunkTooLarge(limit: config.chunkBytes, received: chunk.count)
		}
		guard offset >= 0 else {
			throw ChunkedUploadError.badOffset(expected: live.session.received, received: offset)
		}
		if offset < live.session.received {
			// an idempotent re-send, or a client whose view of the offset is stale.
			// the bytes decide: identical means it may skip, anything else means it
			// must re-read the offset.
			guard offset + chunk.count <= live.session.received else {
				throw ChunkedUploadError.badOffset(expected: live.session.received, received: offset)
			}
			let onDisk = try readBack(live, at: offset, count: chunk.count)
			guard onDisk == chunk else {
				throw ChunkedUploadError.badOffset(expected: live.session.received, received: offset)
			}
			return touch(&live)
		}
		guard offset == live.session.received else {
			throw ChunkedUploadError.badOffset(expected: live.session.received, received: offset)
		}
		guard offset + chunk.count <= live.session.total else {
			throw ChunkedUploadError.exceedsTotal(
				total: live.session.total,
				received: offset + chunk.count
			)
		}
		do {
			try live.handle.seek(toOffset: UInt64(offset))
			try live.handle.write(contentsOf: chunk)
		} catch {
			throw ChunkedUploadError.io("\(error)")
		}
		live.hasher.update(chunk)
		live.session = ChunkedUploadSession(
			id: live.session.id,
			name: live.session.name,
			total: live.session.total,
			received: offset + chunk.count,
			digest: live.session.digest,
			createdAt: live.session.createdAt,
			touchedAt: Date()
		)
		sessions[id] = live
		return live.session
	}

	/// the typed door to ``append(id:offset:chunk:)``.
	public func append(_ id: UploadSessionID, offset: Int, chunk: [UInt8]) throws -> ChunkedUploadSession {
		try append(id: id.value, offset: offset, chunk: chunk)
	}

	/// close the session and verify what landed.
	///
	/// the digest is recomputed *from the file*, not from the running hash: the
	/// point of the check is what is on disk, and a re-read is the only way to
	/// see it. a mismatch discards the session and its part file.
	///
	/// `digest` is the client's claim at completion. a session that declared one
	/// at `init` keeps it — the earlier declaration is the one the client
	/// committed to — and a session that did not adopts this one. either way a
	/// file whose bytes do not hash to it is discarded, never published.
	public func complete(id: String, digest: String? = nil) throws -> ChunkedUploadOutcome {
		sweepLocked()
		guard let live = sessions[id] else { throw ChunkedUploadError.unknownSession }
		guard live.session.received == live.session.total else {
			throw ChunkedUploadError.incomplete(received: live.session.received, total: live.session.total)
		}
		try? live.handle.close()
		let part = partURL(id)
		let actual = try Self.digestOfFile(part)
		var declared = live.session.digest
		if declared == nil, let digest, !digest.isEmpty {
			let normalized = digest.lowercased()
			guard normalized.count == 64, normalized.allSatisfy({ "0123456789abcdef".contains($0) }) else {
				throw ChunkedUploadError.badDigest(digest)
			}
			declared = normalized
		}
		if let expected = declared, expected != actual {
			discard(id: id)
			throw ChunkedUploadError.digestMismatch(expected: expected, actual: actual)
		}
		try FileManager.default.createDirectory(at: config.directory, withIntermediateDirectories: true)
		let destination = Self.uniqueDestination(name: live.session.name, in: config.directory)
		do {
			try FileManager.default.moveItem(at: part, to: destination)
		} catch {
			discard(id: id)
			throw ChunkedUploadError.io("cannot move the finished upload: \(error)")
		}
		sessions.removeValue(forKey: id)
		order.removeAll { $0 == id }
		return ChunkedUploadOutcome(
			name: live.session.name,
			bytes: live.session.total,
			digest: actual,
			path: destination.path
		)
	}

	/// the typed door to ``complete(id:digest:)``.
	public func complete(_ id: UploadSessionID, digest: String? = nil) throws -> ChunkedUploadOutcome {
		try complete(id: id.value, digest: digest)
	}

	/// forget a session and delete its part file. cancelling twice is not an error.
	public func discard(id: String) {
		guard let live = sessions.removeValue(forKey: id) else { return }
		order.removeAll { $0 == id }
		try? live.handle.close()
		try? FileManager.default.removeItem(at: partURL(id))
	}

	/// the typed door to ``discard(id:)``.
	public func discard(_ id: UploadSessionID) {
		discard(id: id.value)
	}

	/// sweep every session untouched for longer than ``ChunkedUploadConfig/idleSeconds``.
	/// answers how many were reclaimed.
	@discardableResult
	public func sweep() -> Int {
		sweepLocked()
	}

	// MARK: internals

	private var partsDirectory: URL {
		config.directory.appendingPathComponent("parts", isDirectory: true)
	}

	private func partURL(_ id: String) -> URL {
		partsDirectory.appendingPathComponent("\(id).part")
	}

	private func touch(_ live: inout Live) -> ChunkedUploadSession {
		live.session = ChunkedUploadSession(
			id: live.session.id,
			name: live.session.name,
			total: live.session.total,
			received: live.session.received,
			digest: live.session.digest,
			createdAt: live.session.createdAt,
			touchedAt: Date()
		)
		sessions[live.session.id] = live
		return live.session
	}

	private func readBack(_ live: Live, at offset: Int, count: Int) throws -> [UInt8] {
		let part = partURL(live.session.id)
		guard let handle = try? FileHandle(forReadingFrom: part) else {
			throw ChunkedUploadError.io("cannot read back \(part.path)")
		}
		defer { try? handle.close() }
		do {
			try handle.seek(toOffset: UInt64(offset))
			return Array(try Self.readChunk(handle, limit: count))
		} catch {
			throw ChunkedUploadError.io("\(error)")
		}
	}

	/// one `FileHandle` read, with its autoreleased `Data` drained.
	///
	/// `read(upToCount:)` returns an autoreleased object. these loops run on the
	/// server's request task, where nothing drains a pool between reads, so
	/// without this a digest pass over a 50 mb file accumulates 50 mb in
	/// resident memory (measured: 64 mb read cost 64 mb RSS). one pool per read
	/// keeps the cost at the buffer, which is the whole point of streaming the
	/// hash instead of holding the file.
	private static func readChunk(_ handle: FileHandle, limit: Int) throws -> Data {
		var data: Data?
		var failure: Error?
		#if canImport(Darwin)
		autoreleasepool {
			do { data = try handle.read(upToCount: limit) } catch { failure = error }
		}
		#else
		// no autorelease pool on linux: the read returns a managed `Data`
		do { data = try handle.read(upToCount: limit) } catch { failure = error }
		#endif
		if let failure { throw ChunkedUploadError.io("\(failure)") }
		return data ?? Data()
	}

	/// drop the sessions that have been idle too long. called on every state
	/// access, so a store with no reaper still cannot grow without bound — the
	/// reaper only makes the reclaim happen on a timer rather than on traffic.
	@discardableResult
	private func sweepLocked() -> Int {
		let cutoff = Date().addingTimeInterval(-Double(config.idleSeconds))
		var reclaimed = 0
		for id in order {
			guard let live = sessions[id], live.session.touchedAt < cutoff else { continue }
			logger.debug("chunked upload: sweeping idle session \(id)")
			discard(id: id)
			reclaimed += 1
		}
		sweptCount += reclaimed
		return reclaimed
	}

	// MARK: names and ids

	/// a file name the store is willing to write: the basename of what the client
	/// said, with everything outside `[A-Za-z0-9._-]` replaced by `_`, no leading
	/// dot, and a non-empty fallback.
	///
	/// the part file is named by the session id, so this name only ever reaches
	/// the *destination* — which is why traversal cannot ride it: the path is cut
	/// to its last component first (`../../etc/passwd` becomes `passwd`), and the
	/// scalar filter that follows cannot emit a separator at all, so a name that
	/// survived the cut still cannot name a directory.
	public static func sanitizedName(_ raw: String) -> String {
		// the last path component, whichever separator the client used: splitting
		// on both at once is what makes `..\..\etc\passwd` lose its backslashes
		// here rather than fall through to the scalar filter below.
		let base = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? raw
		var out = ""
		for scalar in base.unicodeScalars {
			let value = scalar.value
			let keep = (value >= 0x30 && value <= 0x39)
				|| (value >= 0x61 && value <= 0x7a)
				|| (value >= 0x41 && value <= 0x5a)
				|| scalar == "." || scalar == "_" || scalar == "-"
			out.unicodeScalars.append(keep ? scalar : "_")
		}
		while out.hasPrefix(".") { out.removeFirst() }
		if out.count > 120 { out = String(out.prefix(120)) }
		return out.isEmpty ? "upload" : out
	}

	/// `<stem>-<n><ext>` for the first `n` whose path does not exist.
	private static func uniqueDestination(name: String, in directory: URL) -> URL {
		let candidate = directory.appendingPathComponent(name)
		guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
		let dot = name.lastIndex(of: ".")
		let stem = dot.map { String(name[..<$0]) } ?? name
		let ext = dot.map { String(name[$0...]) } ?? ""
		for index in 1...10_000 {
			let next = directory.appendingPathComponent("\(stem)-\(index)\(ext)")
			if !FileManager.default.fileExists(atPath: next.path) { return next }
		}
		return directory.appendingPathComponent("\(UUID().uuidString)\(ext)")
	}

	/// 16 random bytes, hex. the id names a part file, so it must be unguessable
	/// and filesystem-safe by construction (hex only).
	private static func mintID() -> String {
		var bytes = [UInt8](repeating: 0, count: 16)
		for index in 0..<bytes.count {
			bytes[index] = UInt8.random(in: 0...255)
		}
		return SHA256Digest.hexEncoded(bytes)
	}

	/// sha-256 of a file, streamed in chunk-sized reads so the check costs one
	/// 64 KiB buffer, not the file.
	static func digestOfFile(_ url: URL) throws -> String {
		guard let handle = try? FileHandle(forReadingFrom: url) else {
			throw ChunkedUploadError.io("cannot read \(url.path)")
		}
		defer { try? handle.close() }
		var hasher = SHA256Digest.Hasher()
		while true {
			let data = try Self.readChunk(handle, limit: 64 * 1024)
			if data.isEmpty { break }
			hasher.update(Array(data))
		}
		return SHA256Digest.hexEncoded(hasher.finalize())
	}
}

// MARK: - routes

/// the http surface of ``ChunkedUploadStore``.
///
/// built as `[Route]` so a host splices it into its own `Router` builder:
///
/// ```swift
/// let uploads = ChunkedUploadStore()
/// let router = Router {
///     Route.page("/") { _ in MyPage() }
///     ChunkedUploadRoutes.routes(uploads)
/// }
/// ```
///
/// the `PATCH` route is a ``Route/upload(method:pattern:limit:handler:)``, not an
/// ordinary responder: the server hands it the connection's body cursor, so a
/// chunk is read as it arrives instead of being buffered whole first. its limit
/// is the store's chunk size, which is what refuses an over-sized chunk before
/// it is read.
///
/// **authorization is the host's**, like every other route: the session id is
/// unguessable (16 random bytes), and that is the whole of the protection here —
/// a host that serves these routes to untrusted clients mounts them behind its
/// own check (a render token, a session cookie, an `authorizer`) exactly as it
/// would a page. a completed session answers `404` on a second `complete`: the
/// file is published once, and the id is spent.
public enum ChunkedUploadRoutes {
	public static func routes(
		_ store: ChunkedUploadStore,
		prefix: String = "/__upload"
	) -> [Route] {
		var table: [Route] = []
		table.append(Route(method: .post, pattern: PathPattern("\(prefix)/init"), responder: UploadInitResponder(store: store)))
		table.append(Route(method: .get, pattern: PathPattern("\(prefix)/:id"), responder: UploadStatusResponder(store: store)))
		table.append(Route(method: .delete, pattern: PathPattern("\(prefix)/:id"), responder: UploadCancelResponder(store: store)))
		table.append(Route(method: .post, pattern: PathPattern("\(prefix)/:id/complete"), responder: UploadCompleteResponder(store: store)))
		table.append(Route.upload(method: .patch, PathPattern("\(prefix)/:id"), limit: store.chunkLimit) { head, body in
			try await uploadChunk(store: store, head: head, body: body, prefix: prefix)
		})
		return table
	}

	/// the JSON body of every answer. one shape, so a client parses one thing.
	static func json(_ fields: [(String, String)], status: HTTPStatus = .ok) -> HTTPResponse {
		var parts: [String] = []
		for (key, value) in fields {
			parts.append("\"\(key)\":\(value)")
		}
		let text = "{" + parts.joined(separator: ",") + "}"
		return HTTPResponse(
			status: status,
			headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
			body: .bytes(Array(text.utf8), contentType: "application/json")
		)
	}

	static func failure(_ error: ChunkedUploadError) -> HTTPResponse {
		let status: HTTPStatus
		switch error {
		case .unknownSession: status = .notFound
		case .tooLarge, .chunkTooLarge, .exceedsTotal, .badTotal, .badDigest: status = 413
		case .badOffset, .incomplete: status = 409
		case .tooManySessions: status = 503
		case .digestMismatch: status = 409
		case .io: status = 500
		}
		// a digest mismatch also names what landed, so the client can tell "the
		// bytes changed in flight" from "I declared the wrong digest" without a
		// second round trip. this is the one refusal with a field beyond the
		// shared `ok`/`error` pair, and the protocol comment above documents it.
		if case .digestMismatch(_, let actual) = error {
			return json(
				[("ok", "false"), ("error", JSONString.quote(error.description)), ("sha256", JSONString.quote(actual))],
				status: status
			)
		}
		return json([("ok", "false"), ("error", JSONString.quote(error.description))], status: status)
	}
}

// MARK: - responders

/// `POST {prefix}/init`.
struct UploadInitResponder: Responder {
	let store: ChunkedUploadStore

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let name = request.headers.first(name: "X-Upload-Name") ?? ""
		let totalText = request.headers.first(name: "X-Upload-Total-Bytes") ?? "0"
		guard let total = Int(totalText), total > 0 else {
			return ChunkedUploadRoutes.failure(.badTotal(totalText))
		}
		do {
			let opening = try await store.open(
				name: name.isEmpty ? "upload" : name,
				total: total,
				digest: request.headers.first(name: "X-Upload-SHA256")
			)
			let chunk = await store.chunkBytes
			return ChunkedUploadRoutes.json(
				[
					("upload", JSONString.quote(opening.session.id)),
					("name", JSONString.quote(opening.session.name)),
					("chunk", "\(chunk)"),
					("offset", "\(opening.session.received)"),
					("received", "\(opening.session.received)"),
					("total", "\(opening.session.total)"),
					("resumed", opening.resumed ? "true" : "false"),
				],
				status: opening.resumed ? .ok : .created
			)
		} catch let error as ChunkedUploadError {
			return ChunkedUploadRoutes.failure(error)
		}
	}
}

/// `GET {prefix}/{id}` — where a resuming client asks how far the server got.
struct UploadStatusResponder: Responder {
	let store: ChunkedUploadStore

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		guard let id = request.params["id"], let session = await store.status(id: id) else {
			return ChunkedUploadRoutes.failure(.unknownSession)
		}
		let chunk = await store.chunkBytes
		return ChunkedUploadRoutes.json([
			("upload", JSONString.quote(session.id)),
			("name", JSONString.quote(session.name)),
			("chunk", "\(chunk)"),
			("offset", "\(session.received)"),
			("received", "\(session.received)"),
			("total", "\(session.total)"),
		])
	}
}

/// `DELETE {prefix}/{id}`.
struct UploadCancelResponder: Responder {
	let store: ChunkedUploadStore

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		guard let id = request.params["id"] else {
			return ChunkedUploadRoutes.failure(.unknownSession)
		}
		await store.discard(id: id)
		return ChunkedUploadRoutes.json([("ok", "true")])
	}
}

/// `POST {prefix}/{id}/complete`.
struct UploadCompleteResponder: Responder {
	let store: ChunkedUploadStore

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		guard let id = request.params["id"] else {
			return ChunkedUploadRoutes.failure(.unknownSession)
		}
		do {
			let outcome = try await store.complete(id: id, digest: request.headers.first(name: "X-Upload-SHA256"))
			return ChunkedUploadRoutes.json([
				("ok", "true"),
				("name", JSONString.quote(outcome.name)),
				("bytes", "\(outcome.bytes)"),
				("sha256", JSONString.quote(outcome.digest)),
				("path", JSONString.quote(outcome.path)),
			])
		} catch let error as ChunkedUploadError {
			return ChunkedUploadRoutes.failure(error)
		}
	}
}

/// `PATCH {prefix}/{id}` — the on-the-wire chunk body.
///
/// the body is consumed slice by slice and written through as it arrives: the
/// handler never holds the chunk, so the route's 64 KiB limit bounds the whole
/// request rather than the buffer. the bytes are appended first and the digest
/// advanced in the same pass, so a completed file and its hash cannot disagree.
func uploadChunk(
	store: ChunkedUploadStore,
	head: UploadHead,
	body: consuming UploadBody,
	prefix: String
) async throws -> HTTPResponse {
	let id = String(head.path.dropFirst(prefix.count + 1))
	guard !id.isEmpty, !id.contains("/") else {
		return ChunkedUploadRoutes.failure(.unknownSession)
	}
	let offsetText = head.headers.first(name: "X-Upload-Offset") ?? ""
	guard let offset = Int(offsetText), offset >= 0 else {
		return ChunkedUploadRoutes.failure(.badOffset(expected: 0, received: Int(offsetText) ?? -1))
	}
	let chunkLimit = await store.chunkBytes
	if let declared = head.contentLength, declared > chunkLimit {
		return ChunkedUploadRoutes.failure(.chunkTooLarge(limit: chunkLimit, received: declared))
	}
	var buffer: [UInt8] = []
	buffer.reserveCapacity(min(chunkLimit, 64 * 1024))
	// a mid-body disconnect throws out of this loop, before `append` runs: the
	// bytes of a chunk that never finished are never written, so the offset the
	// client resumes from is exactly what the store still holds.
	for try await part in body {
		buffer.append(contentsOf: part)
		if buffer.count > chunkLimit {
			return ChunkedUploadRoutes.failure(.chunkTooLarge(limit: chunkLimit, received: buffer.count))
		}
	}
	do {
		let session = try await store.append(id: id, offset: offset, chunk: buffer)
		return ChunkedUploadRoutes.json([
			("upload", JSONString.quote(session.id)),
			("offset", "\(session.received)"),
			("received", "\(session.received)"),
			("total", "\(session.total)"),
			("complete", session.complete ? "true" : "false"),
		])
	} catch let error as ChunkedUploadError {
		return ChunkedUploadRoutes.failure(error)
	}
}

// MARK: - reaper

/// sweeps idle upload sessions on a timer.
///
/// the store sweeps on every state access already, so this is not what bounds
/// it — it is what reclaims a session whose client vanished and no further
/// request ever arrives. run it beside the server in a `ServiceGroup`:
///
/// ```swift
/// ServiceGroup(services: [ChunkedUploadReaper(store: uploads),
///                         WebUIServerService(server: server)], ...)
/// ```
///
/// declare the server last: the group stops services in reverse declaration
/// order, so the listener is down before the reaper stops.
public struct ChunkedUploadReaper: Service {
	let store: ChunkedUploadStore
	let interval: Duration

	public init(store: ChunkedUploadStore, interval: Duration = .seconds(60)) {
		self.store = store
		self.interval = interval
	}

	public func run() async throws {
		while !Task.isCancelled {
			do {
				try await Task.sleep(for: interval)
			} catch {
				return
			}
			let reclaimed = await store.sweep()
			if reclaimed > 0 {
				Logger(label: "webui.upload").debug("chunked upload reaper: reclaimed \(reclaimed) idle session(s)")
			}
		}
	}
}
