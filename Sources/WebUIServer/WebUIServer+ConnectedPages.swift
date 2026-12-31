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

// MARK: - connected pages

/// the live websocket outbound writers, keyed by connection id — the targets a
/// server-initiated push writes to. the accept side registers on upgrade and
/// removes on close; `Mutex`-backed and `Sendable`, matching the gate.
///
/// every socket owns one ``OutboundRing``. a push enqueues into each target's
/// ring rather than writing inline: a consumer that cannot drain is bounded by
/// its ring and disconnected with 1011, so one slow page cannot block a
/// broadcast or grow the server's memory.
///
/// a socket whose `render` token the server rejects is already closed, so a
/// push can never reach a stale page from a former session: the render-binding
/// invariant is enforced when the connection is admitted, not per message.
final class ConnectionSinks: Sendable {
	/// one live socket: the writer a push targets, its ring, and the way to
	/// close it. `close(nil)` is an immediate channel close (shutdown);
	/// `close(code)` makes a best-effort clean close with that websocket code.
	private struct Target: Sendable {
		let outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
		let ring: OutboundRing
		let close: @Sendable (UInt16?) -> Void
	}
	private let state = Mutex<[Int: Target]>([:])
	private let counter = Mutex<Int>(0)
	private let evictions = Mutex<Int>(0)
	private let logger: Logger

	init(logger: Logger) {
		self.logger = logger
	}

	/// register a connection and return its id.
	func register(
		_ outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>,
		ring: OutboundRing,
		close: @escaping @Sendable (UInt16?) -> Void
	) -> Int {
		let id = counter.withLock { value -> Int in
			value += 1
			return value
		}
		state.withLock { $0[id] = Target(outbound: outbound, ring: ring, close: close) }
		return id
	}

	func unregister(_ id: Int) {
		_ = state.withLock { $0.removeValue(forKey: id) }
	}

	/// how many pages are connected right now.
	var count: Int {
		state.withLock { $0.count }
	}

	/// every registered connection id. a caller that must address the sockets
	/// by id — the shard-guarded broadcast groups them by session — reads the
	/// set here.
	var connectionIDs: [Int] {
		state.withLock { Array($0.keys) }
	}

	/// how many sockets this table has evicted as slow consumers.
	var evictedCount: Int {
		evictions.withLock { $0 }
	}

	/// push `bytes` to every connected page.
	///
	/// the snapshot is taken under the lock and enqueued outside it: awaiting
	/// while holding a `Mutex` would deadlock. a page that accepts between the
	/// snapshot and the enqueue simply misses this push — it will be rendered
	/// from current state on its own first request.
	func broadcast(_ bytes: [UInt8]) async {
		await enqueue(OutboundFrame(kind: .text, bytes: bytes, presence: nil), to: snapshot())
	}

	/// push `bytes` to the named connections only — the session-scoped arm.
	///
	/// a refresh fans out to the sockets that speak for one render session, so
	/// a page in another session is never woken by it. an id that closed
	/// between the snapshot and the enqueue is simply absent; a failed write
	/// drops the entry, exactly as a global push does.
	func send(_ bytes: [UInt8], to ids: [Int]) async {
		let targets = state.withLock { table in
			ids.compactMap { id in table[id].map { (id, $0) } }
		}
		await enqueue(OutboundFrame(kind: .text, bytes: bytes, presence: nil), to: targets)
	}

	/// push one binary frame to every connected page, coalescing ephemeral
	/// presence by `(roomID, peerID)` in each target's ring.
	func broadcastBinary(_ frame: WSBinaryFrame) async {
		let presence: OutboundFrame.PresenceKey? = frame.header.laneKind == .ephemeralPresence
			? frame.presencePeerID.map { OutboundFrame.PresenceKey(roomID: frame.header.roomID, peerID: $0) }
			: nil
		let queued = OutboundFrame(kind: .binary, bytes: frame.encoded, presence: presence)
		await enqueue(queued, to: snapshot())
	}

	/// push one binary frame to the named connections only — the room arm.
	///
	/// a room transport owns fan-out: the leader's socket is the one the room
	/// writes through, and the leader mirrors to its peers over their own
	/// channel. this is that write, and it keeps the same coalescing rule a
	/// broadcast has.
	func sendBinary(_ frame: WSBinaryFrame, to ids: [Int]) async {
		let presence: OutboundFrame.PresenceKey? = frame.header.laneKind == .ephemeralPresence
			? frame.presencePeerID.map { OutboundFrame.PresenceKey(roomID: frame.header.roomID, peerID: $0) }
			: nil
		let queued = OutboundFrame(kind: .binary, bytes: frame.encoded, presence: presence)
		let targets = state.withLock { table in
			ids.compactMap { id in table[id].map { (id, $0) } }
		}
		await enqueue(queued, to: targets)
	}

	private func snapshot() -> [(Int, Target)] {
		state.withLock { Array($0) }
	}

	private func enqueue(_ frame: OutboundFrame, to targets: [(Int, Target)]) async {
		for (id, target) in targets {
			let result = await target.ring.enqueue(frame, within: target.ring.budget)
			switch result {
			case .enqueued, .coalesced:
				break
			case .closed:
				_ = state.withLock { $0.removeValue(forKey: id) }
			case .overflow:
				evict(id: id, target: target)
			}
		}
	}

	/// a ring stayed over budget past its drain window: drop the target and
	/// close the socket with 1011 (`internal error`), not a silent buffer.
	private func evict(id: Int, target: Target) {
		_ = state.withLock { $0.removeValue(forKey: id) }
		target.ring.close()
		evictions.withLock { $0 += 1 }
		logger.warning(
			"WebUIServer: disconnected socket \(id) — its outbound ring stayed over budget (\(target.ring.maxBytes) bytes / \(target.ring.maxFrames) frames)"
		)
		target.close(1011)
	}

	/// close every live socket.
	///
	/// called on shutdown. a listener close alone does not end the process
	/// while a client is still connected: `shutdownGracefully` waits for every
	/// open channel, and an idle websocket never closes itself, so `stop()`
	/// returned but the event loop group never finished — the process stayed
	/// alive past SIGTERM until the browser went away. closing the channels is
	/// what lets the group drain.
	func closeAll() {
		let targets = state.withLock { Array($0.values) }
		for target in targets {
			target.outbound.finish()
			target.ring.close()
			target.close(nil)
		}
	}
}

extension Runner {
	// MARK: websocket

	/// serve one upgraded socket.
	///
	/// the lifecycle observer is told exactly once at each end: `socketOpened`
	/// before a frame is read, `socketClosed` after the last one — in that
	/// order, on every exit path, and never at all for a connection that did
	/// not upgrade (this function is only reached from a `.websocket` result).
	internal func handleWebsocket(
		_ channel: NIOAsyncChannel<WebSocketFrame, WebSocketFrame>,
		request: HTTPRequest
	) async throws {
		// the socket's session: `shouldUpgrade` asked the authorizer once about
		// the upgrade request and stamped the answer on it, so a host resolves
		// a user once and its pages and sockets agree by construction.
		let principal: SessionKey? = request.principal
		let observer = config.socketObserver
		try await channel.executeThenClose { inbound, outbound in
			// a connected page is a push target for the life of the socket,
			// and every push lands in this socket's bounded ring first.
			let ring = OutboundRing(
				maxBytes: config.maxOutboundBytesPerSocket,
				maxFrames: config.maxOutboundFramesPerSocket
			)
			let close: @Sendable (UInt16?) -> Void = { code in
				guard let code else {
					channel.channel.close(promise: nil)
					return
				}
				var buffer = ByteBuffer()
				buffer.writeInteger(code)
				let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: buffer)
				// best-effort clean close: give the close frame one write
				// window, then end the channel either way. a peer that never
				// drains must not hold the socket open past its ring budget.
				//
				// one task owns the race: the write and the 100 ms timeout are
				// its children, so a completed write cancels the timeout instead
				// of leaving it sleeping beside the finished socket.
				Task {
					let claim = OnceClaim()
					await withTaskGroup(of: Void.self) { race in
						race.addTask { try? await outbound.write(frame) }
						race.addTask {
							try? await Task.sleep(for: .milliseconds(100))
						}
						_ = await race.next()
						race.cancelAll()
					}
					if claim.claim() { channel.channel.close(promise: nil) }
				}
			}
			let connectionID = sinks.register(outbound, ring: ring, close: close)
			defer {
				ring.close()
				sinks.unregister(connectionID)
				releaseConnection(connectionID)
			}
			// once, before a frame is read: the socket is up and the socket
			// has an owner. nothing is announced for a socket that never
			// reached this point, which is exactly the connection that failed
			// before upgrading.
			if let principal, let observer {
				await observer.socketOpened(
					session: principal,
					connection: UInt64(connectionID),
					close: { channel.channel.close(promise: nil) }
				)
			}
			do {
				try await withThrowingTaskGroup(of: Void.self) { tg in
					tg.addTask {
						for try await frame in inbound {
							switch frame.opcode {
							case .text:
								let payload = String(buffer: frame.unmaskedData)
								// a frame the server refuses (an unknown render token)
								// ends the connection: that page can no longer be
								// trusted to drive this router.
								let keepGoing = await self.dispatch(
									eventText: payload,
									outbound: outbound,
									connection: connectionID,
									principal: principal,
									isSecure: request.isSecure
								)
								if !keepGoing { return }
							case .binary:
								let payload = Array(frame.unmaskedData.readableBytesView)
								let keepGoing = await self.receiveBinary(payload, connection: connectionID, outbound: outbound)
								if !keepGoing { return }
							case .ping:
								let buf = ByteBuffer()
								let pong = WebSocketFrame(fin: true, opcode: .pong, data: buf)
								try await outbound.write(pong)
							case .connectionClose:
								var data = frame.unmaskedData
								let code = data.readSlice(length: 2) ?? ByteBuffer()
								let close = WebSocketFrame(fin: true, opcode: .connectionClose, data: code)
								try await outbound.write(close)
								return
							default:
								break
							}
						}
					}
					tg.addTask {
						_ = await ring.drain { frame in
							var buffer = ByteBufferAllocator().buffer(capacity: frame.bytes.count)
							buffer.writeBytes(frame.bytes)
							let opcode: WebSocketOpcode = frame.kind == .text ? .text : .binary
							try await outbound.write(WebSocketFrame(fin: true, opcode: opcode, data: buffer))
						}
					}
					try await tg.next()
					tg.cancelAll()
				}
			} catch {
				// the socket ended badly, and it still ended: the owner is told
				// exactly once on this path too, before the error leaves.
				if let principal, let observer {
					await observer.socketClosed(session: principal, connection: UInt64(connectionID))
				}
				await ingressDisconnected(connectionID)
				throw error
			}
			// once, after the last frame: the session has no socket again.
			if let principal, let observer {
				await observer.socketClosed(session: principal, connection: UInt64(connectionID))
			}
			await ingressDisconnected(connectionID)
		}
	}

	/// tell the binary ingress seam the connection is gone. awaited inline at
	/// both exits of the socket loop rather than fired from a `defer`: `await`
	/// is forbidden in `defer`, and a detached task would report the disconnect
	/// after the handler had already returned.
	private func ingressDisconnected(_ connectionID: Int) async {
		if let ingress = config.binaryIngress {
			await ingress.disconnected(connection: connectionID)
		}
	}

	/// the one warning for a handler that commits state and still answers
	/// `.unchanged`: the mutation is real and stored, but `.unchanged` ships no
	/// frame — nothing renders until the next refresh, so the page silently
	/// disagrees with its store. `.unchanged`'s wire semantics are kept exactly
	/// (no frame, the wrapper's post-actions stay suppressed); the line names the
	/// mistake once per `(session, component)` so a repeating handler cannot
	/// flood the log.
	private func warnUnchangedAfterMutation(
		component: ComponentID,
		session: RenderSessionID,
		from: UInt64,
		to: UInt64
	) {
		let key = "\(session.rawValue)\u{1}\(component.value)"
		let isFirst = unchangedMutationWarned.withLock { seen -> Bool in
			if seen.count >= Self.unchangedMutationWarnCap { seen.removeAll() }
			return seen.insert(key).inserted
		}
		guard isFirst else { return }
		logger.warning(
			"WebUIServer: handler for \(component.value) mutated session state (rev \(from) → \(to)) but returned .unchanged — mutations will not render until the next refresh; return .refresh to ship the diff"
		)
	}

	private func dispatch(
		eventText payload: String,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>,
		connection: Int,
		principal: SessionKey?,
		isSecure: Bool
	) async -> Bool {
		// the rolling-deploy handshake's inbound half: the page's first frame
		// names the build its bytes came from. a socket that names this build is
		// answered with nothing at all (it is current); a socket that names
		// another one is answered with exactly one upgrade frame, so the page can
		// drain its outbox and reload onto the bytes this process now serves. a
		// server without a stamp (`nil`) never answers — the frame is a no-op,
		// byte for byte, on every pre-WebApp host.
		if let hello = BuildStampHandshake.helloStamp(in: payload) {
			guard let buildStamp, hello != buildStamp else { return true }
			try? await writeText(
				BuildStampHandshake.upgradeFrame(buildStamp: buildStamp),
				outbound: outbound
			)
			return true
		}
		do {
			let msg = try WSIncoming(jsonText: payload)
			switch msg {
			case .event(let component, let event, let data, let token):
				guard let session = await authorizedSession(token, principal: principal) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				// this socket speaks for that render from here on: the navigate
				// frame carries no token, so this is the binding it answers on.
				bind(connection, to: session)
				guard let componentID = ComponentID(domID: component) else {
					logger.error("WebUIServer: dropped event for non-minted component id '\(component)'")
					return false
				}
				let eventData = EventData(component: componentID, event: event, data: data)
				let context = RenderContext.resuming(router, session: session)
				// the dispatch's mutation tally: a handler that mutates through
				// its binding records the revision span here, so `.unchanged`
				// can be told apart from a handler that truly changed nothing.
				let tally = StateMutationTally()
				let outcome = await RenderContext.$current.withValue(context) {
					await StateMutationScope.$tally.withValue(tally) {
						await router.dispatch(eventData, in: session)
					}
				}
				auditEmittedControls(in: outcome, router: router, session: session)
				if case .unchanged = outcome, let moved = tally.revisions {
					// the wire stays untouched: `.unchanged` ships no frame and
					// keeps the wrapper post-actions suppressed. the diagnostic
					// is the whole change.
					warnUnchangedAfterMutation(
						component: componentID,
						session: session,
						from: moved.from,
						to: moved.to
					)
				}
				if case .refresh = outcome {
					// the outcome carries no session: it is applied to the one
					// this event was dispatched in, and that is also the one
					// whose sockets receive the fan-out.
					await refresh(session: session, principal: principal)
					return true
				}
				for frame in frames(of: outcome) {
					try await writeJSON(guarded(frame, for: session), outbound: outbound)
				}
			case .ping(let token):
				guard let session = await authorizedSession(token, principal: principal) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				bind(connection, to: session)
				try await writeJSON(WSOutgoing.pong, outbound: outbound)
			case .navigate(let url, let token):
				// a client-side navigation (the engine reports popstate):
				// answer it instead of discarding it. an explicit token wins
				// (an unknown one is refused under `requireRenderToken` —
				// never silently re-bound), else the session the socket's
				// last token-bearing frame bound, else the shared default
				// only when tokens are not required.
				guard let session = await navigableSession(token: token, connection: connection, principal: principal) else {
					try? await writeJSON(
						WSOutgoing.error(code: "token", message: "unknown or missing render token"),
						outbound: outbound
					)
					return false
				}
				bind(connection, to: session)
				await answerNavigate(
					url: url,
					session: session,
					principal: principal,
					outbound: outbound,
					isSecure: isSecure
				)
			}
		} catch {
			let err = WSOutgoing.error(code: "decode", message: "bad event: \(error)")
			try? await writeJSON(err, outbound: outbound)
		}
		return true
	}

	/// handle one binary websocket frame.
	///
	/// the WUI2 header is decoded once; an oversized frame is refused with
	/// 1009 before its payload is copied further, and a malformed header is a
	/// protocol error (1002). the control lane's ping is answered with a
	/// binary pong carrying the same room and sequence; the durable, presence
	/// and sync lanes are accepted and counted here — D10/D11 own what a
	/// kernel or a room does with them.
	private func receiveBinary(
		_ bytes: [UInt8],
		connection: Int,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async -> Bool {
		guard bytes.count <= config.maxBinaryFrameSize else {
			binaryRefused.withLock { $0 += 1 }
			logger.warning(
				"WebUIServer: refused a \(bytes.count)-byte binary frame over the \(config.maxBinaryFrameSize)-byte WUI2 budget — closed with 1009 (message too large)"
			)
			return await closeSocket(code: 1009, outbound: outbound)
		}
		guard let frame = WSBinaryFrame.decode(bytes),
			frame.header.version == WSBinaryHeader.currentVersion
		else {
			binaryRefused.withLock { $0 += 1 }
			logger.warning(
				"WebUIServer: refused a malformed binary frame (\(bytes.count) bytes) — closed with 1002 (protocol error)"
			)
			return await closeSocket(code: 1002, outbound: outbound)
		}
		binaryAccepted.withLock { $0 += 1 }
		if frame.header.laneKind == .control,
			frame.header.msgKind == WSBinaryControlKind.ping.rawValue {
			let pong = WSBinaryFrame(
				header: WSBinaryHeader(
					lane: .control,
					msgKind: WSBinaryControlKind.pong.rawValue,
					flags: frame.header.flags,
					roomID: frame.header.roomID,
					seq: frame.header.seq
				)
			)
			var buffer = ByteBufferAllocator().buffer(capacity: pong.byteCount)
			buffer.writeBytes(pong.encoded)
			try? await outbound.write(WebSocketFrame(fin: true, opcode: .binary, data: buffer))
			return true
		}
		// a host that mounts a room transport gets the decoded frame here. the
		// replies go back to this socket only; fan-out is the room's decision.
		if let ingress = config.binaryIngress {
			let replies = await ingress.receive(frame, connection: connection)
			for reply in replies {
				var buffer = ByteBufferAllocator().buffer(capacity: reply.byteCount)
				buffer.writeBytes(reply.encoded)
				try? await outbound.write(WebSocketFrame(fin: true, opcode: .binary, data: buffer))
			}
		}
		return true
	}

	/// write one close frame and report "do not keep reading". the caller
	/// returns from the read loop, which ends the socket cleanly.
	private func closeSocket(
		code: UInt16,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async -> Bool {
		var buffer = ByteBuffer()
		buffer.writeInteger(code)
		let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: buffer)
		try? await outbound.write(frame)
		return false
	}

	/// the frames to send for `outcome`, after applying the failure policy.
	///
	/// the router reports every failure through the observer funnel regardless;
	/// this decides whether the page learns about it and whether it reaches the
	/// server's log.
	private func frames(of outcome: HandlerOutcome) -> [WSOutgoing] {
		guard case .fail(let code, let message, _) = outcome else {
			return outcome.wireMessages
		}
		if config.handlerFailurePolicy != .silent {
			logger.warning("WebUIServer: handler failed (\(code)): \(message)")
		}
		return config.handlerFailurePolicy == .notifyClient ? outcome.wireMessages : []
	}

	/// resolve the render session a frame's token names.
	///
	/// `nil` means "refuse and close". a frame with no token — or with a token
	/// this server never minted — is refused only while
	/// ``WebUIServerConfig/requireRenderToken`` is on; otherwise it routes to the
	/// shared default session, which is exactly the pre-session behaviour.
	package func boundSession(_ token: String?) -> RenderSessionID? {
		guard let token, !token.isEmpty else {
			return config.requireRenderToken ? nil : .default
		}
		let session = RenderSessionID(token)
		guard router.contains(session) else {
			return config.requireRenderToken ? nil : .default
		}
		return session
	}

	/// resolve `token` and enforce session-scoped ownership when both a socket
	/// upgrade `principal` and a ``RenderTokenAuthorizer`` are present.
	package func authorizedSession(_ token: String?, principal: SessionKey?) async -> RenderSessionID? {
		guard let session = boundSession(token) else { return nil }
		if let principal, let tokenAuthorizer = config.renderTokenAuthorizer,
			let token, !token.isEmpty
		{
			guard await tokenAuthorizer.owns(renderToken: token, session: principal) else {
				return nil
			}
		}
		return session
	}

	// MARK: navigate

	/// answer the engine's `navigate` frame: re-render the matched route in
	/// the socket's session and patch the page region, or fall back to a
	/// full-page redirect when the router cannot answer the path.
	private func answerNavigate(
		url: String,
		session: RenderSessionID,
		principal: SessionKey?,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>,
		isSecure: Bool
	) async {
		// the engine reports `location.pathname + location.search`; derive
		// the routed path and query the same way an http request is derived.
		let pathPart = navigatePath(url)
		// the principal the socket was authorized with at upgrade, carried
		// onto the re-render: a navigate frame has no headers of its own, and
		// a host that renders per-identity content needs the identity the
		// socket already proved rather than a second, weaker resolution.
		var request = HTTPRequest(
			method: .get,
			path: pathPart,
			query: parseQuery(navigateQuery(url)),
			renderToken: RenderToken(""),
			isSecure: isSecure,
			principal: principal
		)
		// the re-render is a navigate, not a load: a host that arms a
		// load-only side effect (scroll-to-bottom, a history push) must not
		// replay it here.
		request.renderIntent = .navigate
		// this is the page the session is on now, and what a later
		// `HandlerOutcome.refresh` re-renders.
		recordLastRender(
			LastRender(path: pathPart, query: request.query, principal: principal, isSecure: isSecure),
			for: session
		)
		// the re-render takes the same path a fresh page request takes: a
		// session pass, the render context established for its duration — but
		// PRESERVING, because this is an IN-PLACE re-render of a page that was
		// never left. the navigate frame carries no token, so `session` may be
		// the shared `.default` a tokenless page routes in; a plain reset here
		// would drop every control that session holds server-wide, and `dispatch`
		// answers a dropped handler with an empty fragment list — nothing on the
		// wire, so the page would just stop reacting with no error to show. the
		// mint counters still restart, so a render-time host keeps its
		// idempotence. (handlers a host wired by hand live in the router's HOST
		// table, which no session reset can touch.)
		router.begin(session, preservingRegistrations: true)
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext.resuming(router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			// a render throw has nowhere to carry a 500 on a websocket — the page
			// is told by frame instead, and the socket stays open.
			logger.error("WebUIServer: navigate re-render failed for \(url): \(error)")
			try? await writeJSON(
				WSOutgoing.error(code: "render", message: "re-render failed: \(error)"),
				outbound: outbound
			)
			return
		}
		let frames: [WSOutgoing]
		switch response.body {
		case .html(let markup):
			// the capability boundary: an in-place region morph is only valid
			// while the target page's head envelope is one the booted document
			// already satisfies. when it is not (a chartless page navigating to
			// an island page: new capability grant, wasm policy, feature shard),
			// answer a full-page redirect — fresh head, fresh policy, fresh
			// shard, history preserved, zero JS changes. a session with no
			// recorded booted envelope keeps the pre-guard morph behaviour.
			let target = DocumentHeadEnvelope.parse(fromHTML: markup.html)
			if let booted = headEnvelope(for: session), !booted.satisfies(target) {
				let missing = target.capabilities.subtracting(booted.capabilities).sorted()
				let needsWasm = target.allowsWasm && !booted.allowsWasm
				logger.info(
					"WebUIServer: navigate to '\(url)' in session '\(session.rawValue)' crosses the page head boundary — missing capabilities [\(missing.joined(separator: ","))], wasm grant \(booted.allowsWasm ? "yes" : "no") -> \(needsWasm ? "needed" : "already satisfied"), shard \(booted.clientShardURL ?? "none") -> \(target.clientShardURL ?? "none"): answering a full-page redirect"
				)
				frames = [.redirect(url: url, replace: false)]
			} else {
				// design E: ship only the regions whose bytes moved. a re-render
				// that reproduces the page sends nothing at all, and a change the
				// region set cannot express is answered with the whole page.
				frames = diffFrame(after: markup.html, session: session, url: url)
			}
		case .redirect(let to, _):
			frames = [.redirect(url: to, replace: true)]
		default:
			// no page markup matched and no redirect was declared: the path
			// is outside the router's scope, so answer with a full-page
			// redirect to the url the engine navigated to.
			frames = [
				fullPageFallback(
					session: session,
					url: url,
					reason: "the matched route answered no page"
				)
			]
		}
		for frame in frames {
			try? await writeJSON(frame, outbound: outbound)
		}
	}

	// MARK: refresh

	/// answer `HandlerOutcome.refresh`: re-render the dispatch session's page
	/// and fan the diff out to every socket that session holds.
	///
	/// authority is the dispatch context, never a value a handler returns
	/// (§22.2): `session` is the session the event was routed in, so no handler
	/// can name another page. the re-render is the navigate path's shape —
	/// `begin(preservingRegistrations:)`, the render context for the pass, the
	/// page router — and the bytes are diffed against this session's baseline,
	/// so a refresh ships the regions an interaction would and never a document.
	///
	/// every failure answers the session's sockets: a refresh that throws must
	/// not leave a page waiting for a frame that will not come.
	internal func refresh(session: RenderSessionID, principal: SessionKey?) async {
		guard let remembered = lastRender(for: session) else {
			logger.error(
				"WebUIServer: refresh asked in session '\(session.rawValue)' with no remembered page"
			)
			await fanOut(
				.error(code: "refresh", message: "this session has no page to refresh"),
				session: session
			)
			return
		}
		let url = Self.urlString(path: remembered.path, query: remembered.query)
		// the token the page already publishes: `RenderSessionID` IS the token
		// value a page was rendered under, so re-rendering with it keeps a page
		// that echoes the token into its body byte-identical across a refresh.
		// a tokenless page routes in `.default`, whose name is not a token.
		var request = HTTPRequest(
			method: .get,
			path: remembered.path,
			query: remembered.query,
			renderToken: session == .default ? RenderToken("") : RenderToken(session.rawValue),
			isSecure: remembered.isSecure,
			principal: remembered.principal ?? principal
		)
		request.renderIntent = .refresh
		router.begin(session, preservingRegistrations: true)
		let response: HTTPResponse
		do {
			response = try await RenderContext.$current.withValue(
				RenderContext.resuming(router, session: session)
			) {
				try await pageRouter.respond(to: request)
			}
		} catch {
			logger.error("WebUIServer: refresh re-render failed for \(url): \(error)")
			await fanOut(
				.error(code: "render", message: "refresh failed: \(error)"),
				session: session
			)
			return
		}
		let frames: [WSOutgoing]
		switch response.body {
		case .html(let markup):
			frames = diffFrame(after: markup.html, session: session, url: url)
		case .redirect(let to, _):
			frames = [.redirect(url: to, replace: true)]
		default:
			// the remembered path no longer renders a page (a route removed, a
			// handler that answered text): answer the document load it would
			// take to get one.
			frames = [
				fullPageFallback(
					session: session,
					url: url,
					reason: "the remembered page answered no page"
				)
			]
		}
		for frame in frames {
			await fanOut(frame, session: session)
		}
	}
}
