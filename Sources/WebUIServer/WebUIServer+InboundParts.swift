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

// MARK: - inbound parts

/// the connection's one inbound iterator, boxed.
///
/// nio's upgraded http stream allows exactly one iterator per connection, and
/// two readers share it: the request loop for heads, and an upload route's
/// body for the parts between them. whoever asks next gets the next wire part.
/// a part read while serving an upload that is not the body's — a pipelined
/// head — is put back for the loop rather than consumed here.
final class InboundParts: UploadChunkSource {
	private var iterator: NIOAsyncChannelInboundStream<HTTPServerRequestPart>.AsyncIterator
	private var deferred: HTTPServerRequestPart?

	init(_ inbound: NIOAsyncChannelInboundStream<HTTPServerRequestPart>) {
		self.iterator = inbound.makeAsyncIterator()
	}

	/// the next wire part, from the put-back slot first.
	func next() async throws -> HTTPServerRequestPart? {
		if let deferred {
			self.deferred = nil
			return deferred
		}
		return try await iterator.next()
	}

	/// hand a part back to the request loop.
	func putBack(_ part: HTTPServerRequestPart) {
		deferred = part
	}

	/// one body chunk: a single wire read's bytes, and nothing more. the body
	/// ends at nio's `.end`; a head can only mean the body ended early — or
	/// that a pipelined request is already waiting — so it goes back to the
	/// loop untouched.
	///
	/// every other way the inbound stream can end is the peer leaving
	/// mid-body: nio finishes the stream when the channel goes away, and on
	/// some paths reports that as an error ("stream ended at an unexpected
	/// time") rather than a finish. a `nil` from the iterator is
	/// indistinguishable from a completed body — the defect a host cannot
	/// recover from, because it would seal a truncated file as a finished one —
	/// so both paths become one error here. the handler can then tell "the
	/// body ended" from "the body was cut off" the same way on every platform,
	/// and delete what it wrote.
	func nextChunk() async throws -> [UInt8]? {
		do {
			while let part = try await next() {
				switch part {
				case .body(let buffer):
					return Array(buffer.readableBytesView)
				case .end:
					return nil
				case .head(let head):
					putBack(.head(head))
					return nil
				}
			}
		} catch {
			throw UploadStreamError.cancelled(reason: "\(error)")
		}
		throw UploadStreamError.cancelled(reason: "the stream ended before the body's end")
	}
}

extension Runner {
	// MARK: http

	internal func handleHTTP(
		_ channel: NIOAsyncChannel<HTTPServerRequestPart, HTTPPart<HTTPResponseHead, ByteBuffer>>
	) async throws {
		try await channel.executeThenClose { inbound, outbound in
			// nio's upgraded http stream allows exactly ONE iterator per
			// connection, so the whole request loop — the head, the bounded body
			// read, the next request's head — shares this one. an upload route
			// reads its body through the same cursor (`InboundParts`), which is
			// why the cursor is a value the loop holds rather than a local
			// iterator.
			let parts = InboundParts(inbound)
			// a streaming response runs as a lease alongside this loop: the
			// response is written by its own task, so a pipelined request is
			// simply deferred until the stream's response completes (http/1.1
			// answers in order). `StreamingReadKeeper` keeps the socket's reads
			// armed so a mid-stream disconnect cancels the lease.
			var streaming: Task<Void, Never>? = nil

			while let part = try await parts.next() {
				guard case .head(let head) = part else { continue }
				requestCount.withLock { $0 += 1 }
				// a request that arrived while a stream is still answering the
				// previous one cannot be answered out of order (http/1.1), so
				// defer it until the stream's response is complete.
				if let lease = streaming {
					await lease.value
					streaming = nil
				}
				// a wire verb the typed model cannot name (trace, connect,
				// custom): answer the old blanket 405 rather than routing a
				// verb the model has no case for.
				guard let method = HTTPMethod(rawValue: head.method.rawValue.lowercased()) else {
					try await respond405(channel: channel.channel)
					return
				}
				let uri = head.uri
				// read once; every asset response below negotiates against it
				let acceptEncoding = head.headers.first(name: "Accept-Encoding")
				// the conditional request inputs (`Range`, `If-Range`, `If-None-Match`),
				// read once per request and handed to every asset branch below. a page
				// response never sees it: the byte responder only advertises ranges when
				// it is given one of these.
				let conditions = AssetConditions(headers: head.headers)
				// the transport-security answer for this connection, asked once
				// per request and threaded onto the request the page router
				// builds: tls handler presence, never an unconfigured header.
				let isSecure = await TransportSecurity.isSecure(channel.channel)
				// strip the query once: routing and the host-asset table both
				// key on the bare path, so a cache-busting `?v=41` still
				// resolves, and the bare page path accepts `?s=<id>`.
				let path = String(uri.prefix(while: { $0 != "?" }))
				let queryText = uri.dropFirst(path.count).dropFirst()
				if method == .get, path == "/ws", config.requireSessionAtUpgrade {
					// the upgrade was declined in shouldUpgrade: no session resolved (or no authorizer).
					try await respond(
						channel: channel.channel,
						body: "403 — websocket upgrade requires an authenticated session",
						contentType: "text/plain; charset=utf-8",
						status: .forbidden,
						extraHeaders: [("Connection", "close")]
					)
					return
				}
				// the framework asset chain is get-only (that is how browsers
				// fetch it); every other request — a non-get included — is the
				// typed router's (plan w3.2). a non-get body is read under the
				// byte cap: a declared `Content-Length` over the cap is refused
				// BEFORE any buffering, and a body that outgrows the cap
				// mid-stream is refused the moment it does — the bounded-parse
				// discipline, applied to request bodies (plan w3.3).
				if method != .get && method != .head {
					// an upload route consumes the body as it arrives, so it is
					// matched BEFORE the buffering read below: the server hands
					// the connection's cursor to the handler and never holds a
					// body byte of its own. every other non-get keeps the
					// bounded buffer, byte for byte.
					if let upload = pageRouter.uploadRoute(method: method, path: path) {
						let uploadHead = UploadHead(
							path: path,
							headers: head.headers,
							contentLength: BodyReader.contentLength(head.headers)
						)
						do {
							let response = try await upload.respond(
								uploadHead,
								body: UploadBody(source: parts)
							)
							streaming = try await respond(channel: channel.channel, response: response)
						} catch let failure as UploadStreamError {
							// the route's own refusal, not a handler bug: an
							// overrun is the one 413 the client can act on, and
							// a client that left mid-body has nobody left to
							// answer. neither belongs in the 500 below.
							switch failure {
							case .overLimit(let limit, let received):
								// the upload transport asks with `Accept: application/json`
								// or carries `X-Upload-Name` (every xhr from upload.js);
								// it gets the refusal shape it parses, and a raw http
								// caller keeps the plain-text line it always got.
								let accept = uploadHead.headers.first(name: "Accept")?.lowercased() ?? ""
								let wantsJSON = accept.contains("application/json")
									|| uploadHead.headers.first(name: "X-Upload-Name") != nil
								if wantsJSON {
									try await respond(
										channel: channel.channel,
										body: "{\"ok\":false,\"error\":\"File exceeds the \(limit) byte limit.\"}",
										contentType: "application/json; charset=utf-8",
										status: .payloadTooLarge
									)
								} else {
									try await respond(
										channel: channel.channel,
										body: "413 — request body too large: Route.upload(limit:) is \(limit) bytes; received \(received)",
										contentType: "text/plain; charset=utf-8",
										status: .payloadTooLarge
									)
								}
							case .cancelled(let reason):
								// the handler has already seen the body fail, and
								// the peer is gone: there is no one to answer.
								logger.debug(
									"WebUIServer: client left mid-upload for \(path): \(reason)"
								)
							}
						} catch {
							// the handler may have read part of the body: the
							// connection still owes the client an answer, so the
							// failure becomes a 500 rather than a dropped socket.
							logger.error("WebUIServer: upload handler failed for \(path): \(error)")
							try await respond(
								channel: channel.channel,
								body: "500 — the upload handler failed: \(error)",
								contentType: "text/plain; charset=utf-8",
								status: .internalServerError
							)
						}
						continue
					}
					let declaredLength = BodyReader.contentLength(head.headers)
					var bodyBytes: [UInt8] = []
					var received: Int = 0
					if let declaredLength, declaredLength > config.maxBodyBytes {
						received = declaredLength
					} else {
						var bodyDone = false
						while !bodyDone, let bodyPart = try await parts.next() {
							switch bodyPart {
							case .body(let buffer):
								if received != 0 { continue }
								bodyBytes.append(contentsOf: buffer.readableBytesView)
								if bodyBytes.count > config.maxBodyBytes {
									received = bodyBytes.count
								}
							case .head:
								// a pipelined head arrived mid-body: this body
								// ended early and the next request is already on
								// the wire, so it goes back to the loop instead
								// of being dropped here.
								parts.putBack(bodyPart)
								bodyDone = true
							case .end:
								bodyDone = true
							}
						}
					}
					if received != 0 {
						try await respond(
							channel: channel.channel,
							body: "413 — request body too large: WebUIServerConfig.maxBodyBytes is \(config.maxBodyBytes) bytes; received \(received)",
							contentType: "text/plain; charset=utf-8",
							status: .payloadTooLarge
						)
						continue
					}
					if let declaredLength, declaredLength != bodyBytes.count {
						// a declared length that contradicts the received byte
						// count is a smuggling red flag, never something to route.
						try await respond(
							channel: channel.channel,
							body: "400 — Content-Length declares \(declaredLength) bytes, but \(bodyBytes.count) arrived; the body is refused",
							contentType: "text/plain; charset=utf-8",
							status: .badRequest
						)
						continue
					}
					// the dev reload door (N4b): a loopback `POST` from `dev watch`
					// answers 204 and broadcasts the reload frame to every connected
					// page. the whole decision is `DevReloadDoor`'s, so a production
					// config (`devReload == false`) is `.absent` here and the request
					// takes the ordinary route path — the route does not exist.
					switch DevReloadDoor.verdict(
						devReload: config.devReload,
						method: method,
						path: path,
						header: head.headers.first(name: DevReloadDoor.header),
						isLoopback: isLoopbackPeer(channel.channel.remoteAddress)
					) {
					case .absent:
						break
					case .refused:
						logger.warning(
							"WebUIServer: refused a dev-reload request from \(channel.channel.remoteAddress.map { "\($0)" } ?? "an unknown peer") — the door is loopback-only and requires \(DevReloadDoor.header): 1"
						)
						try await respond(
							channel: channel.channel,
							body: "403 — the dev reload door is loopback-only and requires \(DevReloadDoor.header): 1",
							contentType: "text/plain; charset=utf-8",
							status: .forbidden
						)
						continue
					case .accepted:
						await sinks.broadcast(Array(DevReloadDoor.frame.utf8))
						try await respond(
							channel: channel.channel,
							body: "",
							contentType: "text/plain; charset=utf-8",
							status: .noContent
						)
						continue
					}
					streaming = try await routePage(
						channel: channel.channel,
						method: method,
						path: path,
						queryText: queryText,
						headers: head.headers,
						body: bodyBytes,
						isSecure: isSecure
					)
					continue
				}
				// the asset chain is a table, not a branch per asset: one resolve
				// answers with the bytes and the cache identity to describe them, and
				// a path no row claims falls through to the page router below.
				let assetContext = AssetRouteContext(
					path: path,
					shell: { [self] in shellSource() }
				)
				if let hit = assetRoutes.resolve(assetContext) {
					try await respond(
						channel: channel.channel,
						bytes: hit.asset.body,
						gzip: hit.asset.gzip,
						brotli: hit.asset.brotli,
						acceptEncoding: acceptEncoding,
						contentType: hit.asset.contentType,
						cacheControl: hit.asset.cacheControl,
						etag: hit.asset.etag,
						etagGzip: hit.asset.etagGzip,
						etagBrotli: hit.asset.etagBrotli,
						conditions: hit.asset.ranges ? conditions : nil,
						includeBody: method == .get
					)
				} else {
					// everything the asset chain does not answer is the router's:
					// the page route became a responder in plan w3.2, so this is
					// the ONLY path into the page. a path no route matches is the
					// router's 404; a matched pattern with an unmatched method is
					// its 405 with an Allow header.
					streaming = try await routePage(
						channel: channel.channel,
						method: method,
						path: path,
						queryText: queryText,
						headers: head.headers,
						isSecure: isSecure
					)
				}
			}
			if let lease = streaming { await lease.value }
		}
	}

	/// whether a peer address is loopback: `127.0.0.0/8`, `::1`, or the
	/// IPv4-mapped form of a v4 loopback. the dev reload door's only network
	/// bound — an interface-bound server still refuses a remote caller.
	private func isLoopbackPeer(_ address: SocketAddress?) -> Bool {
		guard let address, let ip = address.ipAddress else { return false }
		if ip == "::1" || ip.hasPrefix("127.") { return true }
		let lower = ip.lowercased()
		guard lower.hasPrefix("::ffff:") else { return false }
		return lower.dropFirst("::ffff:".count).hasPrefix("127.")
	}

	/// route one request through the typed ``Router``.
	///
	/// the server owns the render context: handlers a page wires through
	/// `.onX`/`controlAttributes` register into THIS server's router, so hosts
	/// never juggle a second router (the classic page-local vs server-router
	/// mismatch). a page that wraps its own context still wins (the inner
	/// `withValue` takes precedence), so existing hosts are unaffected.
	///
	/// every render also mints a token and opens a render session for it. the
	/// session is what bounds the router: a page's auto-minted ids are minted
	/// *within* it, so re-rendering overwrites the same keys instead of
	/// appending new ones, and two page instances can reuse one id space
	/// without ever sharing a handler.
	private func routePage(
		channel: Channel,
		method: HTTPMethod,
		path: String,
		queryText: Substring,
		headers: HTTPHeaders,
		body: [UInt8] = [],
		isSecure: Bool
	) async throws -> Task<Void, Never>? {
		let token = RenderToken.mint() ?? RenderToken("")
		if token.value.isEmpty {
			logger.error("WebUIServer: entropy unavailable — this render's events cannot be token-bound")
		}
		let session = token.session
		do {
			try router.beginStrict(session)
		} catch let failure as WebUIFailure {
			logger.error("WebUIServer: refused page session: \(failure)")
			return try await respond(channel: channel, response: capacityResponse(failure))
		}

		// parse the bounded body into a typed shape. a refusal here — the
		// byte cap, the part cap, a lying content length, a malformed
		// boundary — is answered with a status that names the limit, never
		// routed (plan w3.3).
		var requestBody: RequestBody = body.isEmpty ? .none : .bytes(body)
		if !body.isEmpty {
			let contentType = headers.first(name: "Content-Type") ?? ""
			let reader = BodyReader(
				maxBodyBytes: config.maxBodyBytes,
				maxMultipartParts: config.maxMultipartParts
			)
			do {
				if contentType.hasPrefix("application/x-www-form-urlencoded") {
					requestBody = .form(reader.urlencoded(body))
				} else if contentType.hasPrefix("multipart/form-data") {
					requestBody = .multipart(try reader.multipart(body, contentType: contentType))
				}
			} catch let error as BodyParseError {
				switch error {
				case .tooLarge(let limit, let actual):
					try await respond(
						channel: channel,
						body: "413 — request body too large: WebUIServerConfig.maxBodyBytes is \(limit) bytes; received \(actual)",
						contentType: "text/plain; charset=utf-8",
						status: .payloadTooLarge
					)
				case .tooManyParts(let limit, let actual):
					try await respond(
						channel: channel,
						body: "422 — multipart body has too many parts: WebUIServerConfig.maxMultipartParts is \(limit); received \(actual) parts",
						contentType: "text/plain; charset=utf-8",
						status: .unprocessableEntity
					)
				case .lengthMismatch(let declared, let actual):
					try await respond(
						channel: channel,
						body: "400 — Content-Length declares \(declared) bytes, but \(actual) arrived; the body is refused",
						contentType: "text/plain; charset=utf-8",
						status: .badRequest
					)
				case .malformedMultipart:
					try await respond(
						channel: channel,
						body: "400 — malformed multipart body",
						contentType: "text/plain; charset=utf-8",
						status: .badRequest
					)
				}
				return nil
			}
		}

		var request = HTTPRequest(
			method: method,
			path: path,
			query: parseQuery(String(queryText)),
			headers: headers,
			cookies: CookieParser.requestCookies(headers.first(name: "cookie") ?? ""),
			body: requestBody,
			renderToken: token,
			isSecure: isSecure
		)
		// an http page request is a load; the two re-render paths annotate
		// their own requests (`.navigate`, `.refresh`) and nothing else writes
		// this field.
		request.renderIntent = .load
		// the authorizer is asked here — once, before the router sees the
		// request — and its answer is stamped on the request rather than kept
		// by the server. that is the whole seam: a responder reads identity
		// off `principal`, and this module never learns what a session is
		// made of. no authorizer leaves `principal` nil, which is the same
		// request every host handed the server before the seam existed.
		if let authorizer = config.authorizer {
			request.principal = await authorizer.authorize(request)
		}
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext.resuming(router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			// a render throw used to drop the connection — the error surfaced as a
			// dead page with no explanation. now it is a 500 carrying the host's
			// error page (or a plain naming of the failure), and the connection
			// survives. a swift trap is not an error and never lands here.
			logger.error("WebUIServer: page render failed for \(path): \(error)")
			let body: HTTPResponse.Body
			if let page = config.onRenderFailure {
				// the error-page boundary: `onRenderFailure` is a host closure
				// that answers a String by contract (a frozen public config
				// property — `WebUIServerConfig.onRenderFailure`), so this is
				// where that string becomes a page. the framework — not the
				// host — takes responsibility for it here; a host on the typed
				// surface never passes through this line.
				body = .html(UnsafeMarkup.trusted(page(error)))
			} else {
				body = .text("500 — the page failed to render: \(error)")
			}
			response = HTTPResponse(status: 500, body: body)
		}
		// design E's baseline: what this render looked like, so the next render
		// of the same page can be diffed against it and an interaction ships
		// only the regions that moved. hashes only — the page's bytes are not
		// retained. one byte scan per page render, and nothing after it.
		//
		// remembered under `refreshPolicy` too, because that is the policy the
		// next diff will compare with — one baseline, one regime.
		if case .html(let markup) = response.body, !token.value.isEmpty {
			recordBaseline(
				RenderSnapshot.derived(fromMarkup: markup.html, policy: config.refreshPolicy),
				for: session
			)
		}
		// the shard guard's record: the stylesheet this document linked, so
		// every later fragment for the session is checked against it (D-C5).
		// a tokenless page's events route in the shared default session, so
		// two tokenless clients would share one guard entry — the record is
		// skipped for a tokenless document (the guard does not run for it;
		// D-C9-L6) rather than let one client's shard or fallback flag stand
		// for another's.
		if case .html(let markup) = response.body, !token.value.isEmpty {
			recordShardLink(inDocument: markup.html, for: session)
			// the head envelope the page booted with, for the WS navigate
			// capability-boundary guard (W1-3).
			recordHeadEnvelope(inDocument: markup.html, for: session)
		}
		// and the page this session is on, so `HandlerOutcome.refresh` knows
		// what to re-render. a GET is a page; a POST's response is not a page a
		// later refresh can ask for again.
		if method == .get {
			recordLastRender(
				LastRender(path: path, query: request.query, principal: request.principal, isSecure: isSecure),
				for: session
			)
		}
		return try await respond(channel: channel, response: response)
	}
}
