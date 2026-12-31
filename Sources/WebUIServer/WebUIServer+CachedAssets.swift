import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import ServiceLifecycle
import Synchronization
import WebUI
import WebUIWire
import WebUIDesignSystem

// MARK: - cached assets

/// pre-encoded response bytes for the framework's own assets. they are fixed
/// for the life of the process, and the stylesheet is 320 KB — re-encoding it
/// per request would copy it twice for nothing.
///
/// `internal` rather than file-private since the asset table moved into its own
/// file: the rows are the only reader, and the bytes are still fixed at boot.
enum CachedAssets {
	static let css = ByteBuffer(string: DesignSystemAssets.minifiedCss)
	/// the frozen kernel (WA-04/WA-05): one buffer served at both the canonical
	/// `/ui/webui-kernel.js` and the compatibility `/ui/webui-engine.js` alias.
	static let kernel = ByteBuffer(string: WebUIAssets.kernel)
	/// the capability-miss anchor fallback (WA-04): lazy-loaded only when the
	/// browser has no css anchor support.
	static let anchorFallback = ByteBuffer(string: WebUIAssets.anchorFallback)
	static let surface = ByteBuffer(string: WebUIAssets.surface)
	static let link = ByteBuffer(string: WebUIAssets.link)
	static let shell = ByteBuffer(string: WebUIAssets.shell)
	static let worker = ByteBuffer(string: WebUIAssets.worker)
	static let devHUD = ByteBuffer(string: WebUIAssets.devHUD)
	/// the build-time pre-compressed variants, served when the client accepts gzip.
	/// `nil` when the build host had no `gzip`, in which case the raw bytes serve.
	/// the runtime never compresses anything — see `WebUIAssetTool.gzipBase64`.
	static let cssGzip = WebUIAssets.cssGzip.map { ByteBuffer(bytes: $0) }
	static let kernelGzip = WebUIAssets.kernelGzip.map { ByteBuffer(bytes: $0) }
	static let anchorFallbackGzip = WebUIAssets.anchorFallbackGzip.map { ByteBuffer(bytes: $0) }
	static let surfaceGzip = WebUIAssets.surfaceGzip.map { ByteBuffer(bytes: $0) }
	static let linkGzip = WebUIAssets.linkGzip.map { ByteBuffer(bytes: $0) }
	static let shellGzip = WebUIAssets.shellGzip.map { ByteBuffer(bytes: $0) }
	static let workerGzip = WebUIAssets.workerGzip.map { ByteBuffer(bytes: $0) }
	static let devHUDGzip = WebUIAssets.devHUDGzip.map { ByteBuffer(bytes: $0) }
	/// the build-time brotli variants (D19), preferred over gzip when the client
	/// accepts `br`. `nil` when the build host had no `brotli`, in which case the
	/// gzip variant (or the raw bytes) serves.
	static let cssBrotli = WebUIAssets.cssBrotli.map { ByteBuffer(bytes: $0) }
	static let kernelBrotli = WebUIAssets.kernelBrotli.map { ByteBuffer(bytes: $0) }
	static let anchorFallbackBrotli = WebUIAssets.anchorFallbackBrotli.map { ByteBuffer(bytes: $0) }
	static let surfaceBrotli = WebUIAssets.surfaceBrotli.map { ByteBuffer(bytes: $0) }
	static let linkBrotli = WebUIAssets.linkBrotli.map { ByteBuffer(bytes: $0) }
	static let shellBrotli = WebUIAssets.shellBrotli.map { ByteBuffer(bytes: $0) }
	static let workerBrotli = WebUIAssets.workerBrotli.map { ByteBuffer(bytes: $0) }
	static let devHUDBrotli = WebUIAssets.devHUDBrotli.map { ByteBuffer(bytes: $0) }

	/// one strong validator per representation, computed once: hashing the 320 kb sheet on
	/// every request would cost more than serving it. the gzip variant gets its own tag
	/// because a range over it addresses gzip octets.
	static let cssTag = entityTag(css)
	static let cssGzipTag = cssGzip.map(entityTag)
	static let cssBrotliTag = cssBrotli.map(entityTag)
	static let kernelTag = entityTag(kernel)
	static let kernelGzipTag = kernelGzip.map(entityTag)
	static let kernelBrotliTag = kernelBrotli.map(entityTag)
	static let anchorFallbackTag = entityTag(anchorFallback)
	static let anchorFallbackGzipTag = anchorFallbackGzip.map(entityTag)
	static let anchorFallbackBrotliTag = anchorFallbackBrotli.map(entityTag)
	static let surfaceTag = entityTag(surface)
	static let surfaceGzipTag = surfaceGzip.map(entityTag)
	static let surfaceBrotliTag = surfaceBrotli.map(entityTag)
	static let linkTag = entityTag(link)
	static let linkGzipTag = linkGzip.map(entityTag)
	static let linkBrotliTag = linkBrotli.map(entityTag)
	static let workerTag = entityTag(worker)
	static let workerGzipTag = workerGzip.map(entityTag)
	static let workerBrotliTag = workerBrotli.map(entityTag)
	static let devHUDTag = entityTag(devHUD)
	static let devHUDGzipTag = devHUDGzip.map(entityTag)
	static let devHUDBrotliTag = devHUDBrotli.map(entityTag)

	/// one strong validator per representation of a *sheet variant* (the full
	/// sheet and each pruned shard). hashed once, on first request, because a
	/// shard's etag is derived from its bytes rather than pinned at build time —
	/// and a 130 kb rehash on every request would cost more than the response.
	struct SheetTags {
		let plain: String
		let gzip: String?
		let brotli: String?
	}

	private static let sheetTags = Mutex<[String: SheetTags]>([:])

	static func tags(for sheet: DesignSystemAssets.Sheet) -> SheetTags {
		if let cached = sheetTags.withLock({ $0[sheet.tag] }) { return cached }
		let plain = ByteBuffer(string: sheet.css)
		let computed = SheetTags(
			plain: entityTag(plain),
			gzip: sheet.gzip.map { entityTag(ByteBuffer(bytes: $0)) },
			brotli: sheet.brotli.map { entityTag(ByteBuffer(bytes: $0)) }
		)
		sheetTags.withLock { $0[sheet.tag] = computed }
		return computed
	}

	// MARK: - the vended framework islands (lazy)

	/// one vended framework island's two served representations: the content-addressed
	/// hashed route (immutable for a year) and the stable alias (`no-store`). both carry
	/// one body with its gzip/brotli twins and one strong validator per representation.
	struct FrameworkIslandRepresentations: Sendable {
		let hashed: NegotiatedAsset
		let alias: NegotiatedAsset
		let etag: String
	}

	/// lazily materialized per island, keyed by name. the first request decodes the
	/// base64 payloads (663 KB for the chart) and hashes them once; every later request
	/// reuses the encoded buffers. a host that never requests the island pays nothing.
	private static let frameworkIslandCache = Mutex<[String: FrameworkIslandRepresentations]>([:])

	/// the served representations for one vended island, materialized on first request.
	static func frameworkIsland(_ island: FrameworkIslandAsset) -> FrameworkIslandRepresentations {
		if let cached = frameworkIslandCache.withLock({ $0[island.name] }) { return cached }
		let body = ByteBuffer(bytes: island.bytes)
		let gzip = island.gzip.map { ByteBuffer(bytes: $0) }
		let brotli = island.brotli.map { ByteBuffer(bytes: $0) }
		let etag = entityTag(body)
		let etagGzip = gzip.map(entityTag)
		let etagBrotli = brotli.map(entityTag)
		let representations = FrameworkIslandRepresentations(
			hashed: NegotiatedAsset(
				body: body,
				contentType: AssetTable.wasmType,
				cacheControl: "public, max-age=31536000, immutable",
				gzip: gzip,
				brotli: brotli,
				etag: etag,
				etagGzip: etagGzip,
				etagBrotli: etagBrotli
			),
			alias: NegotiatedAsset(
				body: body,
				contentType: AssetTable.wasmType,
				cacheControl: "no-store",
				gzip: gzip,
				brotli: brotli,
				etag: etag,
				etagGzip: etagGzip,
				etagBrotli: etagBrotli
			),
			etag: etag
		)
		frameworkIslandCache.withLock { $0[island.name] = representations }
		return representations
	}
}

// MARK: - the precache manifest (shell source)

extension Runner {
	internal func shellSource() -> String {
		if let cached = precacheManifest.withLock({ $0 }) {
			return WebUIAssets.shell.replacingOccurrences(
				of: "\"__WEBUI_PRECACHE__\"",
				with: cached
			)
		}
		var entries: [(String, String)] = [
			("/ui/webui-kernel.js", SHA256Digest.hex(Array(WebUIAssets.kernel.utf8))),
			// the compatibility alias serves the same kernel bytes under
			// `/ui/webui-engine.js` (the page's boot script URL), so the offline
			// shell precaches it too and a cold offline boot never misses.
			("/ui/webui-engine.js", SHA256Digest.hex(Array(WebUIAssets.kernel.utf8))),
			("/ui/webui-anchor-fallback.js", SHA256Digest.hex(Array(WebUIAssets.anchorFallback.utf8))),
			("/ui/webui-abi-surface.js", SHA256Digest.hex(Array(WebUIAssets.surface.utf8))),
			("/ui/webui-abi-link.js", SHA256Digest.hex(Array(WebUIAssets.link.utf8))),
			("/ui/webui-worker.js", SHA256Digest.hex(Array(WebUIAssets.worker.utf8))),
			("/__assets/css", SHA256Digest.hex(Array(DesignSystemAssets.minifiedCss.utf8))),
		]
		for asset in config.assets where asset.contentType == "application/wasm" && !asset.bytes.isEmpty {
			entries.append((asset.path, SHA256Digest.hex(asset.bytes)))
		}
		// the framework's vended islands: the content-addressed route is what a rendered
		// page folds into `islandURLs`, so the offline shell precaches it too. a host
		// that registered the same path in `config.assets` already appended its row
		// above, and the first-wins dedupe below keeps the host's entry.
		if config.includeFrameworkIslands {
			for island in FrameworkIslands.all {
				entries.append((island.hashedPath, SHA256Digest.hex(island.bytes)))
			}
		}
		var seen: [String: Bool] = [:]
		var manifest: [String] = []
		for (url, hash) in entries where seen[url] == nil {
			seen[url] = true
			manifest.append("{\"u\":\"\(url)\",\"h\":\"\(hash)\"}")
		}
		let json = "[" + manifest.joined(separator: ",") + "]"
		precacheManifest.withLock { $0 = json }
		return WebUIAssets.shell.replacingOccurrences(
			of: "\"__WEBUI_PRECACHE__\"",
			with: json
		)
	}
}

// MARK: - http response writers

extension Runner {
	/// encode a typed ``HTTPResponse`` onto the wire — status, headers,
	/// cookies, and one body shape — through the same byte responder the
	/// cached assets use, so the security-header block and the cache policy
	/// stay in one place.
	///
	/// a `Body.stream` response is not awaited here: it returns a lease the
	/// connection's request loop defers subsequent requests to while the
	/// stream runs (see `handleHTTP` and `respondStream`). every other body
	/// shape returns nil.
	internal func respond(
		channel: Channel,
		response: HTTPResponse
	) async throws -> Task<Void, Never>? {
		let contentType: String
		let status: HTTPResponseStatus
		var extraHeaders: [(name: String, value: String)] = []
		let body: ByteBuffer

		switch response.body {
		case .html(let markup):
			contentType = "text/html; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			var buf = channel.allocator.buffer(capacity: markup.html.utf8.count)
			buf.writeString(markup.html)
			body = buf
		case .text(let text):
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			var buf = channel.allocator.buffer(capacity: text.utf8.count)
			buf.writeString(text)
			body = buf
		case .bytes(let bytes, let bytesContentType):
			contentType = bytesContentType
			status = HTTPResponseStatus(statusCode: response.status.code)
			body = channel.allocator.buffer(bytes: bytes)
		case .stream(let chunks, let streamContentType):
			// a streaming body takes a different writer: chunked framing, a
			// flush per chunk, and the producer cancelled on disconnect. the
			// byte responder below would impose a content-length, which a
			// stream cannot honor.
			//
			// the stream runs as a background lease: the connection's request
			// loop must keep reading while it is in flight or a mid-stream
			// disconnect would never surface (nio pauses the socket's reads the
			// moment the loop stops demanding), so this hands the lease back
			// instead of awaiting the stream's end.
			let lease = Task<Void, Never> { _ = try? await respondStream(
				channel: channel,
				chunks: chunks,
				contentType: streamContentType,
				status: HTTPResponseStatus(statusCode: response.status.code),
				extraHeaders: streamHeaders(response.headers),
				cookies: response.cookies
			) }
			return lease
		case .empty:
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: response.status.code)
			body = ByteBuffer()
		case .redirect(let to, let redirectStatus):
			contentType = "text/plain; charset=utf-8"
			status = HTTPResponseStatus(statusCode: redirectStatus.code)
			extraHeaders.append(("Location", to))
			body = ByteBuffer()
		}

		// response headers and cookies are extras: applied after the
		// framework's own block, so a handler can set any header it pleases.
		extraHeaders.append(contentsOf: response.headers.map { (name: $0.key, value: $0.value) })
		for cookie in response.cookies {
			if let header = try? cookie.setCookieHeaderValue() {
				extraHeaders.append(("Set-Cookie", header))
			}
		}
		// a rendered document advertises its policy in a `<meta http-equiv>`;
		// echo the same policy as a response header unless the caller already
		// set one (a caller-set header wins). only an html body carries a
		// policy — text, redirects, assets and streams never gain one.
		if case .html(let markup) = response.body,
			!response.headers.keys.contains(where: {
				$0.caseInsensitiveCompare(ContentSecurityPolicyEcho.headerName) == .orderedSame
			}),
			let policy = ContentSecurityPolicyEcho.headerValue(inHTML: markup.html)
		{
			extraHeaders.append((ContentSecurityPolicyEcho.headerName, policy))
		}

		try await respond(
			channel: channel,
			bytes: body,
			contentType: contentType,
			status: status,
			cacheControl: "no-store",
			extraHeaders: extraHeaders
		)
		return nil
	}

		/// stream a `Body.stream` response: `Transfer-Encoding: chunked`, one flush
		/// per chunk, and the producing stream cancelled the moment the connection
		/// goes away.
		///
		/// the cancellation wiring mirrors `WebUIServerService.run()`. each stream
		/// gets one task that owns the iteration, and every signal that says "the
		/// client is gone" — the channel closing, or the outer request task being
		/// cancelled — cancels that task. the cancellation propagates into the chunk
		/// stream's storage (sse's async cancellation contract: a cancelled consumer
		/// ends the `for await` and fires the producer's termination hook), which
		/// lets a producer that never finishes be wound down on disconnect instead
		/// of leaking. the registration order is safe by construction: a channel
		/// that already closed has a complete close future, whose callback fires
		/// immediately and cancels the task before its first iteration can write.
		///
		/// the lease runs detached from the request loop (see `respond`); the loop
		/// defers pipelined requests to it, and `StreamingReadKeeper` keeps the
		/// socket's reads armed past nio's response-pending gate, so a mid-stream
		/// disconnect shows up as an eof that completes the close future and
		/// cancels the iterate task. no timer or polling is involved.
		///
		/// there is no `defer` here — `await` is forbidden in `defer` — so the
		/// terminal chunk is written on the success path and the error path simply
		/// lets the closed channel swallow whatever could not be written.
	private func respondStream(
		channel: Channel,
		chunks: AsyncStream<[UInt8]>,
		contentType: String,
		status: HTTPResponseStatus,
		extraHeaders: [String: String],
		cookies: [WebUIWire.HTTPCookie]
	) async throws {
		var head = HTTPResponseHead(version: .http1_1, status: status)
		// chunked framing instead of a content-length: nio's http encoder frames
		// each flushed body part once this header is present.
		head.headers.replaceOrAdd(name: "Transfer-Encoding", value: "chunked")
		head.headers.replaceOrAdd(name: "Content-Type", value: contentType)
		// security headers — parity with the plain-http responder.
		head.headers.replaceOrAdd(name: "X-Frame-Options", value: "SAMEORIGIN")
		head.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
		head.headers.replaceOrAdd(name: "Service-Worker-Allowed", value: "/")
		head.headers.replaceOrAdd(name: "Cache-Control", value: "no-store")
		for (name, value) in extraHeaders {
			head.headers.replaceOrAdd(name: name, value: value)
		}
		for cookie in cookies {
			if let header = try? cookie.setCookieHeaderValue() {
				head.headers.replaceOrAdd(name: "Set-Cookie", value: header)
			}
		}
		// the head goes out before the first chunk, so the client establishes
		// the stream on the headers instead of waiting for the first event.
		try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head)).get()

		// a mid-stream disconnect is only observable if the socket keeps
		// reading: nio's http pipeline swallows `read()` while a response is in
		// flight, so the client's fin would otherwise sit unseen until the
		// connection is reused or reaped. the keeper below re-arms the socket's
		// reads from the head of the pipeline — past that gate — on demand.
		try await channel.pipeline.addHandler(StreamingReadKeeper(), position: .first).get()
		channel.pipeline.fireUserInboundEventTriggered(KeepReading())

		// the iterate task owns the chunk consumption. it is cancelled from the
		// channel's close future and from outer cancellation; both paths end the
		// `for await`, which lets the producer's termination hook fire.
		let iteration = Task { () -> Void in
			do {
				for await chunk in chunks {
					try Task.checkCancellation()
					var buffer = channel.allocator.buffer(capacity: chunk.count)
					buffer.writeBytes(chunk)
					try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.body(buffer)).get()
					// keep the read armed across read cycles: the eof observed
					// here is what cancels the producing stream.
					channel.pipeline.fireUserInboundEventTriggered(KeepReading())
				}
			} catch {
				// the channel died or the task was cancelled mid-write: every
				// byte after the failure is lost, so there is no terminator to
				// write and nothing to unwind.
			}
		}
		channel.closeFuture.whenComplete { _ in iteration.cancel() }
		await withTaskCancellationHandler {
			await iteration.value
		} onCancel: {
			iteration.cancel()
		}
		// the stream ended on its own: close the chunked framing with the
		// zero-length terminal chunk.
		try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
	}

	internal func respond(
		channel: Channel,
		body: String,
		contentType: String,
		status: HTTPResponseStatus = .ok,
		cacheControl: String = "no-store",
		extraHeaders: [(name: String, value: String)] = []
	) async throws {
		// one copy: the utf-8 view goes straight into the channel's buffer.
		var buf = channel.allocator.buffer(capacity: body.utf8.count)
		buf.writeString(body)
		try await respond(
			channel: channel,
			bytes: buf,
			contentType: contentType,
			status: status,
			cacheControl: cacheControl,
			extraHeaders: extraHeaders
		)
	}

	/// the byte-level responder — cached assets skip the string path entirely.
	/// http/1.1 keep-alive is the default here (no `Connection: close`): the
	/// read-idle handler still reaps an abandoned connection after
	/// `readIdleSeconds`, and the admission gate still bounds the total.
	///
	/// `conditions` is the asset door: pass a value and the response carries
	/// `Accept-Ranges`, a variant-specific `ETag`, and honours `If-None-Match`
	/// (304), `If-Range` and `Range` (206/416). leave it nil and the response is
	/// byte-identical to the pre-D18 one — a page body is not a cacheable
	/// entity and must not advertise byte ranges it cannot serve.
	///
	/// `includeBody` is the `HEAD` door: the head (status, headers, validators)
	/// is always written, and the body only when this is true. a `HEAD` on an
	/// asset carries the GET's `Content-Length` and no body bytes.
	internal func respond(
		channel: Channel,
		bytes: ByteBuffer,
		gzip: ByteBuffer? = nil,
		brotli: ByteBuffer? = nil,
		acceptEncoding: String? = nil,
		contentType: String,
		status: HTTPResponseStatus = .ok,
		cacheControl: String = "no-store",
		etag: String? = nil,
		etagGzip: String? = nil,
		etagBrotli: String? = nil,
		conditions: AssetConditions? = nil,
		extraHeaders: [(name: String, value: String)] = [],
		includeBody: Bool = true
	) async throws {
		// negotiate once. the client's `Accept-Encoding` picks among the variants
		// this server actually holds (`br` before `gzip` on a tie), and `Vary` goes
		// out whenever ANY variant exists — not only when one was chosen — or a
		// shared cache would hand the compressed body to the next client that did
		// not ask.
		var available: [ContentEncoding] = [.identity]
		if gzip != nil { available.append(.gzip) }
		if brotli != nil { available.append(.brotli) }
		let chosen = AcceptEncoding.preferred(from: acceptEncoding, available: available)
		let body: ByteBuffer
		switch chosen {
		case .brotli: body = brotli ?? bytes
		case .gzip: body = gzip ?? bytes
		case .identity: body = bytes
		}
		// the validator identifies the representation, not the resource: a range over
		// the compressed variant addresses compressed octets, so the variants must
		// never share a tag. a caller that supplied only one tag gets no validator on
		// the other variants rather than a wrong one.
		let variantTag: String?
		switch chosen {
		case .brotli: variantTag = etagBrotli
		case .gzip: variantTag = etagGzip
		case .identity: variantTag = etag
		}
		var head = HTTPResponseHead(version: .http1_1, status: status)
		head.headers.replaceOrAdd(name: "Content-Type", value: contentType)
		if gzip != nil || brotli != nil {
			head.headers.replaceOrAdd(name: "Vary", value: "Accept-Encoding")
		}
		if chosen != .identity {
			head.headers.replaceOrAdd(name: "Content-Encoding", value: chosen.rawValue)
		}
		// security headers — parity with the reference servers.
		head.headers.replaceOrAdd(name: "X-Frame-Options", value: "SAMEORIGIN")
		head.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
		head.headers.replaceOrAdd(name: "Service-Worker-Allowed", value: "/")
		head.headers.replaceOrAdd(name: "Cache-Control", value: cacheControl)
		// opt-in cross-origin isolation: the trio is what the browser requires
		// for `crossOriginIsolated === true`. absent by default so a page that
		// never asked ships exactly the bytes it did before this seam existed.
		for header in isolationHeaders() {
			head.headers.replaceOrAdd(name: header.name, value: header.value)
		}

		var outbound = body
		if let conditions {
			head.headers.replaceOrAdd(name: "Accept-Ranges", value: "bytes")
			if let variantTag { head.headers.replaceOrAdd(name: "ETag", value: variantTag) }
			if conditions.matchesTag(variantTag) {
				// 304: no body, and the validators a cache needs to refresh its entry.
				head.status = .notModified
				head.headers.remove(name: "Content-Length")
				head.headers.remove(name: "Content-Encoding")
				for header in extraHeaders {
					head.headers.replaceOrAdd(name: header.name, value: header.value)
				}
				_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head))
				try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
				return
			}
			// an `If-Range` that does not name the chosen variant means the client's
			// copy is stale: send the whole representation, never a slice of a
			// different entity.
			let mayRange = conditions.rangeIsFresh(tag: variantTag)
			// resolve once: the same `total` decides satisfiable and unsatisfiable,
			// and resolving twice would be one parser run per response twice over.
			if mayRange {
				switch HTTPByteRange.resolve(conditions.range, total: body.readableBytes) {
				case .satisfiable(let range):
					head.status = .partialContent
					head.headers.replaceOrAdd(
						name: "Content-Range",
						value: "bytes \(range.start)-\(range.end)/\(range.total)"
					)
					// `getSlice(at:)` is an absolute storage index, so the reader's
					// own offset has to be added — every buffer here starts at 0,
					// but a slice of a slice would not.
					outbound = body.getSlice(at: body.readerIndex + range.start, length: range.length) ?? ByteBuffer()
				case .unsatisfiable:
					head.status = .rangeNotSatisfiable
					head.headers.replaceOrAdd(name: "Content-Range", value: "bytes */\(body.readableBytes)")
					outbound = ByteBuffer()
				case .ignored:
					break
				}
			}
		}
		head.headers.replaceOrAdd(name: "Content-Length", value: "\(outbound.readableBytes)")
		// per-response extras, applied last so a caller cannot have one silently
		// overwritten by the block above.
		for header in extraHeaders {
			head.headers.replaceOrAdd(name: header.name, value: header.value)
		}
		// await the terminal write promise: the async channel writer does not
		// await write promises, and a response larger than the socket send
		// buffer would otherwise lose its tail when the connection closes
		// right after writing (probe-verified truncation).
		_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.head(head))
		if includeBody {
			_ = channel.write(HTTPPart<HTTPResponseHead, ByteBuffer>.body(outbound))
		}
		try await channel.writeAndFlush(HTTPPart<HTTPResponseHead, ByteBuffer>.end(nil)).get()
	}

	/// the isolation trio when ``WebUIServerConfig/crossOriginIsolation`` is on,
	/// empty otherwise. one function so the byte responder and the stream
	/// responder cannot disagree about the values.
	private func isolationHeaders() -> [(name: String, value: String)] {
		guard config.crossOriginIsolation else { return [] }
		return [
			(name: "Cross-Origin-Opener-Policy", value: "same-origin"),
			(name: "Cross-Origin-Embedder-Policy", value: "require-corp"),
			(name: "Cross-Origin-Resource-Policy", value: "same-origin"),
		]
	}

	/// the stream responder takes a dictionary; merge the isolation trio over
	/// the response's own headers so a streamed page is isolated like a byte one.
	private func streamHeaders(_ headers: [String: String]) -> [String: String] {
		var merged = headers
		for header in isolationHeaders() { merged[header.name] = header.value }
		return merged
	}

	/// the fallback for wire verbs the typed model cannot name. the router
	/// answers every routed 405 with its own Allow list; this one exists only
	/// for verbs that never reach a route.
	internal func respond405(channel: Channel) async throws {
		try await respond(
			channel: channel,
			body: Router.methodNotAllowedBody,
			contentType: "text/plain; charset=utf-8",
			status: .methodNotAllowed,
			extraHeaders: [("Allow", "GET")]
		)
	}
}

// MARK: - pipeline helpers

/// a marker fired through the pipeline to ask `StreamingReadKeeper` to
/// re-arm the socket's read interest.
private struct KeepReading: Hashable {}

/// sits at the head of the pipeline and starts a socket read on demand.
///
/// nio's http pipeline deliberately swallows `read()` while a response is in
/// flight (`HTTPServerPipelineHandler` parks it until the response ends), so
/// a client that vanishes mid-stream would otherwise never be noticed. a
/// read begun from this handler's position reaches the socket without
/// crossing that gate, so the peer's fin is seen as an eof, the close future
/// completes, and the producing stream is cancelled (see `respondStream`).
final class StreamingReadKeeper: ChannelInboundHandler, Sendable {
	typealias InboundIn = Never
	func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
		if event is KeepReading {
			context.read()
		} else {
			context.fireUserInboundEventTriggered(event)
		}
	}
}

/// close the channel when the read-idle window elapses (guards plain http
/// keep-alive, slow readers, and websockets alike).
final class ServerIdleCloseHandler: ChannelInboundHandler {
	typealias InboundIn = IOData
	func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
		if event is IdleStateHandler.IdleStateEvent {
			context.close(promise: nil)
		} else {
			context.fireUserInboundEventTriggered(event)
		}
	}
}

/// release a `ConnectionGate` slot when the channel closes.
///
/// the pass owns the slot: dropping the reference in `channelInactive` is the
/// release. the handler's mutable state is confined to its channel's event
/// loop — the same guarantee every nio handler relies on.
final class ServerGateReleaser: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = IOData
	private var pass: ConnectionGate.GatePass?
	init(pass: ConnectionGate.GatePass) { self.pass = pass }
	func channelInactive(context: ChannelHandlerContext) {
		pass = nil
		context.fireChannelInactive()
	}
}

final class ServerHTTPResponsePartHandler: ChannelOutboundHandler {
	typealias OutboundIn = HTTPPart<HTTPResponseHead, ByteBuffer>
	typealias OutboundOut = HTTPServerResponsePart
	func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
		let part = Self.unwrapOutboundIn(data)
		switch part {
		case .head(let head):
			context.write(Self.wrapOutboundOut(.head(head)), promise: promise)
		case .body(let buffer):
			context.write(Self.wrapOutboundOut(.body(.byteBuffer(buffer))), promise: promise)
		case .end(let trailers):
			context.write(Self.wrapOutboundOut(.end(trailers)), promise: promise)
		}
	}
}

/// answers a websocket upgrade the upgrader declined under
/// `requireSessionAtUpgrade`: the socket is refused with the 403 the
/// accept-time gate in `handleHTTP` writes, and the connection is closed.
///
/// nio's typed upgrade handler does not buffer the request head while it
/// awaits an upgrader, so a declined upgrade never reaches `handleHTTP`; the
/// refusal surfaces only as an `unsupportedWebSocketTarget` error fired toward
/// the tail. this handler sits at the tail and turns that error into the
/// refusal response. an error that is not a declined upgrade is forwarded.
final class ServerDeclinedUpgradeResponder: ChannelInboundHandler, @unchecked Sendable {
	typealias InboundIn = Never

	/// the same body and headers the `handleHTTP` gate writes.
	static let body = "403 — websocket upgrade requires an authenticated session"

	func errorCaught(context: ChannelHandlerContext, error: Error) {
		guard let upgradeError = error as? NIOWebSocketUpgradeError,
			upgradeError == .unsupportedWebSocketTarget
		else {
			context.fireErrorCaught(error)
			return
		}
		let bodyBytes = Array(Self.body.utf8)
		var head = HTTPResponseHead(version: .http1_1, status: .forbidden)
		head.headers.replaceOrAdd(name: "Content-Type", value: "text/plain; charset=utf-8")
		head.headers.replaceOrAdd(name: "Content-Length", value: "\(bodyBytes.count)")
		head.headers.replaceOrAdd(name: "Cache-Control", value: "no-store")
		head.headers.replaceOrAdd(name: "X-Frame-Options", value: "SAMEORIGIN")
		head.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
		head.headers.replaceOrAdd(name: "Service-Worker-Allowed", value: "/")
		head.headers.replaceOrAdd(name: "Connection", value: "close")
		var buffer = context.channel.allocator.buffer(capacity: bodyBytes.count)
		buffer.writeBytes(bodyBytes)
		// the channel, not the context: `ChannelHandlerContext` is not Sendable,
		// and the write completion runs on the loop's queue after this handler's
		// context may have moved on. the channel is the Sendable handle the close
		// needs.
		let channel = context.channel
		context.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
		context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
		context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil))).whenComplete { _ in
			channel.close(promise: nil)
		}
	}
}

// MARK: - the dev island directory

/// the dev-only island artifact door (N4b): a rebuilt `.wasm` in the watcher's
/// scratch directory is served at the same `/__assets/<file>` URL the embedded
/// artifact answers, so a page's island fetch picks up the rebuild on reload.
///
/// the watcher names each artifact after its capability (`webui-<name>.wasm`),
/// and the door resolves both the stable alias (`webui-<name>.wasm`) and the
/// content-addressed form (`webui-<name>.<sha8>.wasm`) to that one file — a
/// rebuild changes the hash the page publishes, so a hashed-only door would
/// miss exactly the reload it exists for. only a `webui-<name>[.<sha8>].wasm`
/// basename is eligible (no separator, no `..`, no other extension), so the
/// door cannot be walked out of, and an absent file is `nil` so the embedded
/// table answers unchanged.
package enum DevIslandDirectory {
	/// the file a request asks for, or nil when the door does not serve it.
	package static func artifact(directory: String, path: String) -> [UInt8]? {
		guard let name = assetName(path: path) else { return nil }
		let file = (directory.hasSuffix("/") ? directory : directory + "/") + name + ".wasm"
		guard let bytes = FileManager.default.contents(atPath: file), !bytes.isEmpty else { return nil }
		return Array(bytes)
	}

	/// `webui-<name>` out of `/__assets/webui-<name>[.<sha8>].wasm`, or nil when
	/// the path is not an island artifact URL.
	package static func assetName(path: String) -> String? {
		let prefix = "/__assets/"
		guard path.hasPrefix(prefix) else { return nil }
		var name = String(path.dropFirst(prefix.count))
		guard name.hasSuffix(".wasm") else { return nil }
		name = String(name.dropLast(".wasm".count))
		if let dot = name.lastIndex(of: ".") {
			let tag = name[name.index(after: dot)...]
			if tag.count == 8, tag.allSatisfy({ $0.isHexDigit }) {
				name = String(name[..<dot])
			}
		}
		guard name.hasPrefix("webui-"), name.count > "webui-".count else { return nil }
		guard name.allSatisfy({ $0.isLowercase || $0.isNumber || $0 == "-" }) else { return nil }
		return name
	}
}
