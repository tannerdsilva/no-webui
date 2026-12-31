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

// MARK: - request runner

/// the connection-bound logic. `Sendable`: all state is immutable after init
/// (the gate is the only mutable piece and is Mutex-backed).
final class Runner: Sendable {
	internal let router: EventRouter
	/// the typed route table that owns the page path and everything else the
	/// framework does not already answer.
	internal let pageRouter: Router
	package let config: WebUIServerConfig
	/// the build this process serves: the stamp every socket's hello frame is
	/// compared against (`nil` — no handshake at all).
	internal let buildStamp: String?
	let logger: Logger
	let gate: ConnectionGate
	/// the admission seam: the slot decision and what a refusal looks like.
	/// it holds `gate`, so the releaser below and the decision share one counter.
	let admission: Admission
	/// the push targets this connection joins for its lifetime.
	let sinks: ConnectionSinks
	/// how many http requests this runner read, head by head — the number an
	/// offline reload must not move.
	internal let requestCount = Mutex(Int(0))
	/// how many binary frames this runner accepted.
	internal let binaryAccepted = Mutex(Int(0))
	/// how many binary frames it refused as oversized or malformed.
	internal let binaryRefused = Mutex(Int(0))
	/// the (session, component) pairs the unchanged-after-mutate diagnostic has
	/// already named. bounded: the latch is a log dedupe, not bookkeeping, so
	/// reaching the cap clears it rather than letting a long-lived host grow it
	/// without limit.
	internal let unchangedMutationWarned = Mutex<Set<String>>([])
	/// how many `(session, component)` keys ``unchangedMutationWarned`` holds
	/// before it clears.
	internal static let unchangedMutationWarnCap = 512

	var servedRequestCount: Int {
		requestCount.withLock { $0 }
	}

	var receivedBinaryFrameCount: Int {
		binaryAccepted.withLock { $0 }
	}

	var refusedBinaryFrameCount: Int {
		binaryRefused.withLock { $0 }
	}

	/// the server's asset chain, built once: the framework's own assets, the
	/// host's theme catalog and the host's asset table, in the one order that is
	/// correct. a request resolves against this table and the table's material
	/// carries its own content type and cache policy, so the chain is data
	/// rather than a branch per asset.
	internal let assetRoutes: AssetTable

	// MARK: region diff state (design E)

	/// the page a session last rendered — everything `HandlerOutcome.refresh`
	/// needs to re-render the page the session is already on, as the identity
	/// it was rendered for.
	internal struct LastRender: Sendable {
		let path: String
		let query: [String: String]
		let principal: SessionKey?
		/// whether the request that produced this page arrived over tls, so a
		/// later refresh re-renders with the same transport answer.
		let isSecure: Bool
	}

	/// what the server-side shard guard needs to know about one session: the
	/// pruned shard its page linked, and whether the full-sheet fallback
	/// `<link>` has been sent to it (D-C5).
	///
	/// recorded from the document the session was served — never from a render
	/// flag — so a full-sheet page has no entry and is never guarded. the
	/// fallback is sent once per session: once the full sheet is on its way,
	/// every later miss is already covered.
	private struct ShardLink: Sendable {
		let sheet: DesignSystemAssets.Sheet
		var fallbackSent: Bool
	}

	/// one broadcast group: every bound socket whose session linked the same
	/// pruned shard with the same fallback flag. a group receives one shared
	/// byte blob, so the guard decision (and the JSON encode) runs once per
	/// group instead of once per session.
	private struct ShardGroup: Sendable {
		/// the shard the group's sessions linked, or nil when they linked the
		/// full sheet (or no sheet) and are never guarded.
		let sheet: DesignSystemAssets.Sheet?
		/// the group's shared fallback flag. true means the link already
		/// shipped, so the frame passes through unguarded.
		let fallbackSent: Bool
		/// session → the sockets that speak for it.
		let sessions: [RenderSessionID: [Int]]
	}

	/// the grouping key for ``ShardGroup``: the linked sheet's content tag and
	/// the shared fallback flag.
	private struct ShardGroupKey: Hashable {
		let tag: String?
		let fallbackSent: Bool
	}

	/// what a re-render is diffed against: the last render's region hashes per
	/// render session, the page each session last rendered, and the session
	/// each live socket has already spoken as.
	///
	/// hashes only — never html. 8 bytes per region per session is the whole
	/// reason a patch can be built without keeping the previous page.
	private struct DiffState: Sendable {
		/// the previous render's hashes per session, bounded oldest-first by
		/// `maxSessions`.
		var baselines: BoundedOrderTable<RenderSessionID, RenderBaseline>
		/// the remembered page per session. bounded by `maxSessions` and evicted
		/// oldest-first beside the baselines: a page that fell off the router's
		/// session table cannot speak, so it cannot refresh either — which is
		/// what keeps this map from ever growing past the sessions that could
		/// use it (plan risk 6).
		var lastRenders: BoundedOrderTable<RenderSessionID, LastRender>
		/// the shard each session's document linked, and whether its full-sheet
		/// fallback link has been sent. bounded and evicted like the baselines;
		/// a session with no entry links the full sheet (or no sheet) and is
		/// never guarded.
		var shardLinks: BoundedOrderTable<RenderSessionID, ShardLink>
		/// the head envelope the session's initial page render booted with —
		/// the capability/CSP/shard boundary a WS `navigate` target is checked
		/// against. bounded and evicted like the baselines; a session with no
		/// entry (a tokenless page) keeps the pre-guard navigate behaviour.
		var headEnvelopes: BoundedOrderTable<RenderSessionID, DocumentHeadEnvelope>
		/// connection id → the render session its page belongs to. the engine's
		/// `navigate` frame carries no token (it is a client-side history
		/// event), so the socket's last token-bearing frame is what a navigate
		/// can be attributed to.
		var sessions: [Int: RenderSessionID] = [:]
		/// the reverse index, session → the sockets that currently speak for it:
		/// the refresh fan-out's targets. a connection is in exactly one set
		/// (`bind` moves it), an empty set is dropped, and both maps are cleaned
		/// on close — so the index is bounded by `maxConnections`, never by the
		/// frames a page sends.
		var connections: [RenderSessionID: Set<Int>] = [:]

		init(cap: Int) {
			// a re-render writes the session's entry again: `moveToNewest` keeps
			// a busy session at the newest position so it is the last evicted
			// (the semantics the hand-rolled tick table had).
			self.baselines = BoundedOrderTable(capacity: cap, reinsert: .moveToNewest)
			self.lastRenders = BoundedOrderTable(capacity: cap, reinsert: .moveToNewest)
			self.shardLinks = BoundedOrderTable(capacity: cap, reinsert: .moveToNewest)
			self.headEnvelopes = BoundedOrderTable(capacity: cap, reinsert: .moveToNewest)
		}
	}

	private let diff: Mutex<DiffState>

	/// the size of the refresh state, for the server's diagnostics accessor.
	var refreshStateCounts: (renders: Int, baselines: Int, bindings: Int) {
		diff.withLock { ($0.lastRenders.count, $0.baselines.count, $0.sessions.count) }
	}

	/// remember what a finished render looked like, so the next render of the
	/// same page can be diffed against it.
	///
	/// bounded by `maxSessions`, oldest first: a baseline is only useful while
	/// its page can still speak, and a page that cannot is exactly the one whose
	/// session the router reaped.
	internal func recordBaseline(_ snapshot: RenderSnapshot, for session: RenderSessionID) {
		diff.withLock { state in
			_ = state.baselines.insert(snapshot.baseline, for: session)
		}
	}

	/// remember the page a render just served, so `HandlerOutcome.refresh` can
	/// re-render it. bounded exactly like the baselines, by the same cap.
	internal func recordLastRender(_ render: LastRender, for session: RenderSessionID) {
		diff.withLock { state in
			_ = state.lastRenders.insert(render, for: session)
		}
	}

	/// the page `session` last rendered, or nil when no render of this server
	/// served it (an evicted session, or a session nothing ever rendered).
	internal func lastRender(for session: RenderSessionID) -> LastRender? {
		diff.withLock { $0.lastRenders[session] }
	}

	/// the previous render's hashes for `session`, or nil when this session's
	/// page has not been rendered by this server.
	private func baseline(for session: RenderSessionID) -> RenderBaseline? {
		diff.withLock { $0.baselines[session] }
	}

	// MARK: the shard guard (D-C5)

	/// remember the stylesheet the document a render just served linked — the
	/// pruned shard every fragment for that session is checked against.
	///
	/// the input is the served document's own `<link rel="stylesheet">` href
	/// (``ShardGuard/linkedShard(in:)``), so a full-sheet page records nothing
	/// and is never guarded. a session whose document is rendered again (a
	/// reload, a fresh token) records a fresh link with the flag cleared, so a
	/// miss in the new document prepends the fallback link again.
	internal func recordShardLink(inDocument markup: String, for session: RenderSessionID) {
		let shard = ShardGuard.linkedShard(in: markup)
		diff.withLock { state in
			guard let shard else {
				state.shardLinks.remove(session)
				return
			}
			state.shardLinks.insert(
				ShardLink(sheet: shard, fallbackSent: false), for: session)
		}
	}

	/// remember the head envelope the document a render just served booted
	/// with, so a later WS `navigate` can check whether the target page's
	/// envelope is one this session already satisfies (W1-3).
	///
	/// bounded and evicted like the baselines. a session with no entry (a
	/// tokenless page) is not guarded — the pre-guard navigate path.
	internal func recordHeadEnvelope(inDocument markup: String, for session: RenderSessionID) {
		let envelope = DocumentHeadEnvelope.parse(fromHTML: markup)
		diff.withLock { state in
			_ = state.headEnvelopes.insert(envelope, for: session)
		}
	}

	/// the head envelope `session` booted with, or nil when no HTTP page
	/// render was recorded for it.
	internal func headEnvelope(for session: RenderSessionID) -> DocumentHeadEnvelope? {
		diff.withLock { $0.headEnvelopes[session] }
	}

	/// one update frame's fragments, checked against the session's linked
	/// shard: the first fragment whose classes the shard cannot style (but the
	/// full sheet can) carries the full-sheet fallback `<link>`, once per
	/// session; every later fragment passes through unchanged.
	///
	/// the scan (`ShardGuard.guardFragments`) runs OUTSIDE the `diff` lock:
	/// the lock only snapshots the session's ``ShardLink`` and, on the rare
	/// miss, atomically checks-and-sets `fallbackSent`. two frames racing the
	/// same session still cannot both ship the link — the loser sees the flag
	/// already set and passes its frame through unmodified. a session with no
	/// linked shard (a full-sheet page, or one never rendered here) is not
	/// guarded at all.
	func guardedFragments(
		_ fragments: [FragmentUpdate], for session: RenderSessionID
	) -> [FragmentUpdate] {
		guard !fragments.isEmpty else { return fragments }
		let link = diff.withLock { $0.shardLinks[session] }
		guard let link, !link.fallbackSent else { return fragments }
		let outcome = ShardGuard.guardFragments(
			fragments, shard: link.sheet, fallbackSent: false)
		guard outcome.sendsFallback else { return outcome.fragments }
		// the rare miss: re-acquire the lock to claim the session's flag. a
		// concurrent task that already flipped it shipped the link, so this
		// frame's duplicate link is discarded.
		let claimed = diff.withLock { state -> Bool in
			guard let current = state.shardLinks[session], !current.fallbackSent else {
				return false
			}
			state.shardLinks.insert(
				ShardLink(sheet: current.sheet, fallbackSent: true), for: session)
			return true
		}
		return claimed ? outcome.fragments : fragments
	}

	/// `frame` with every update fragment checked against `session`'s linked
	/// shard. every other frame shape passes through unchanged.
	func guarded(_ frame: WSOutgoing, for session: RenderSessionID) -> WSOutgoing {
		guard case .update(let fragments, let seq) = frame else { return frame }
		return .update(fragments: guardedFragments(fragments, for: session), seq: seq)
	}

	/// push one frame to every connected page, guarding each socket's update
	/// fragments against the shard its own session linked.
	///
	/// the fragments are class-scanned ONCE for the whole fan-out, outside
	/// every lock, and the connected sessions are grouped by
	/// `(shard tag, fallbackSent)` under one brief lock. a group whose
	/// sessions have no miss (or already shipped the fallback, or linked no
	/// pruned shard) shares ONE pre-encoded `plainBytes` — one HTML scan and
	/// one JSON encode across every socket in steady state. only a group with
	/// an armed miss runs the guard (outside the lock) and ships the guarded
	/// bytes, flipping each session's flag under a brief lock first; a session
	/// another task already flipped gets the plain frame.
	func broadcast(_ frame: WSOutgoing) async {
		guard case .update(let fragments, let seq) = frame else {
			await sinks.broadcast(frame.jsonBytes)
			return
		}
		let fragmentClasses = fragments.map(ShardGuard.classes(in:))
		let groups = diff.withLock { state -> [ShardGroup] in
			var byKey: [ShardGroupKey: (sheet: DesignSystemAssets.Sheet?, sessions: [RenderSessionID: [Int]])] = [:]
			for (connection, session) in state.sessions {
				let link = state.shardLinks[session]
				let key = ShardGroupKey(
					tag: link?.sheet.tag, fallbackSent: link?.fallbackSent ?? false)
				byKey[key, default: (link?.sheet, [:])].sessions[session, default: []]
					.append(connection)
			}
			return byKey.map { key, value in
				ShardGroup(
					sheet: value.sheet, fallbackSent: key.fallbackSent, sessions: value.sessions)
			}
		}
		let plainBytes = frame.jsonBytes
		var bound = Set<Int>()
		for group in groups {
			let connections = group.sessions.values.flatMap { $0 }
			bound.formUnion(connections)
			guard let sheet = group.sheet, !group.fallbackSent else {
				await sinks.send(plainBytes, to: connections)
				continue
			}
			let outcome = ShardGuard.guardFragments(
				fragments,
				precomputedClasses: fragmentClasses,
				shard: sheet,
				fallbackSent: false
			)
			guard outcome.sendsFallback else {
				await sinks.send(plainBytes, to: connections)
				continue
			}
			// the rare miss: claim every session in the group that has not
			// shipped a fallback yet; a session another task already flipped
			// (or whose link a re-render cleared) receives the plain frame.
			let (armed, alreadySent) = diff.withLock { state -> ([Int], [Int]) in
				var armed: [Int] = []
				var plain: [Int] = []
				for (session, ids) in group.sessions {
					guard let link = state.shardLinks[session],
						!link.fallbackSent, link.sheet.tag == sheet.tag
					else {
						plain.append(contentsOf: ids)
						continue
					}
					state.shardLinks.insert(
						ShardLink(sheet: link.sheet, fallbackSent: true),
						for: session
					)
					armed.append(contentsOf: ids)
				}
				return (armed, plain)
			}
			if !alreadySent.isEmpty {
				await sinks.send(plainBytes, to: alreadySent)
			}
			if !armed.isEmpty {
				await sinks.send(
					WSOutgoing.update(fragments: outcome.fragments, seq: seq).jsonBytes, to: armed)
			}
		}
		// a socket that has not spoken for a session has no linked shard to
		// guard against: it receives the frame unchanged, as before.
		let unbound = sinks.connectionIDs.filter { !bound.contains($0) }
		if !unbound.isEmpty {
			await sinks.send(plainBytes, to: unbound)
		}
	}

	/// bind a socket to the render session its frames speak for.
	///
	/// one connection belongs to one session: a frame naming a different token
	/// MOVES the socket, so a refresh reaches the sockets that currently speak
	/// for the session and never one that has moved on.
	internal func bind(_ connection: Int, to session: RenderSessionID) {
		diff.withLock { state in
			if let previous = state.sessions[connection], previous != session {
				state.connections[previous]?.remove(connection)
				if state.connections[previous]?.isEmpty == true {
					state.connections.removeValue(forKey: previous)
				}
			}
			state.sessions[connection] = session
			state.connections[session, default: []].insert(connection)
		}
	}

	package func session(ofConnection connection: Int) -> RenderSessionID? {
		diff.withLock { $0.sessions[connection] }
	}

	/// drop a closed connection from both directions of the index.
	internal func releaseConnection(_ connection: Int) {
		diff.withLock { state in
			guard let session = state.sessions.removeValue(forKey: connection) else { return }
			state.connections[session]?.remove(connection)
			if state.connections[session]?.isEmpty == true {
				state.connections.removeValue(forKey: session)
			}
		}
	}

	/// every socket currently bound to `session` — the refresh fan-out's targets.
	private func connections(for session: RenderSessionID) -> [Int] {
		diff.withLock { Array($0.connections[session] ?? []) }
	}

	/// what an in-place re-render puts on the wire.
	///
	/// the regions whose bytes moved, in byte order — or the whole page when the
	/// diff cannot express the change (a first render, a change outside every
	/// region, a region that appeared or vanished). an empty array means
	/// nothing moved: a re-render that reproduces the page byte for byte sends
	/// no frame at all.
	internal func diffFrame(
		after html: String,
		session: RenderSessionID,
		url: String
	) -> [WSOutgoing] {
		// one policy for the baseline and the diff: `config.refreshPolicy`
		// decides which regions are tracked, and the snapshot recorded here is
		// compared under the same rule, so a session is never diffed under two
		// regimes (an exclusion that only one side knew about would read as a
		// residue change and escalate every refresh to a full page).
		let policy = config.refreshPolicy
		let snapshot = RenderSnapshot.derived(fromMarkup: html, policy: policy)
		let prior = baseline(for: session)
		let patch = RenderDiffer(previous: prior, policy: policy).patch(snapshot)
		recordBaseline(snapshot, for: session)
		let priorAttributes = prior?.documentAttributes ?? DocumentAttributes()
		if !patch.isFullPage {
			guard !patch.changed.isEmpty else { return [] }
			return updateFrames(
				guarded(.update(fragments: patch.changed), for: session),
				snapshot: snapshot,
				priorAttributes: priorAttributes,
				session: session,
				url: url
			)
		}
		// the whole page. patching the page region is a soft update for a page
		// that carries one; a page without it has no element to receive the
		// bytes (the engine drops an update to a missing id), so the honest
		// answer is a document load at the url the client navigated to.
		guard let region = WebUIServer.pageRegionElement(in: html) else {
			return [
				fullPageFallback(
					session: session,
					url: url,
					reason: "the diff cannot be expressed in place and the page carries no page region"
				)
			]
		}
		return updateFrames(
			guarded(
				.update(fragments: [
					FragmentUpdate(id: region, html: WebUIServer.pageRegionFragment(html))
				]),
				for: session),
			snapshot: snapshot,
			priorAttributes: priorAttributes,
			session: session,
			url: url
		)
	}

	/// the frames for an update answer: an optional `.document` prefix when the
	/// document's `<html lang dir>` moved, then the update itself.
	///
	/// a prior non-nil attribute that became nil cannot be expressed on the
	/// wire (nil means "leave unchanged"), so the answer degrades to a logged
	/// full-page fallback instead of a partial update that would keep the old
	/// attribute.
	private func updateFrames(
		_ update: WSOutgoing,
		snapshot: RenderSnapshot,
		priorAttributes: DocumentAttributes,
		session: RenderSessionID,
		url: String
	) -> [WSOutgoing] {
		let current = snapshot.documentAttributes
		guard current != priorAttributes else { return [update] }
		if (priorAttributes.lang != nil && current.lang == nil)
			|| (priorAttributes.dir != nil && current.dir == nil)
		{
			return [
				fullPageFallback(
					session: session,
					url: url,
					reason: "a document attribute was cleared, which the wire cannot express"
				)
			]
		}
		guard current.lang != nil || current.dir != nil else { return [update] }
		return [.document(lang: current.lang, dir: current.dir), update]
	}

	init(
		router: EventRouter,
		pageRouter: Router,
		config: WebUIServerConfig,
		buildStamp: String?,
		logger: Logger,
		sinks: ConnectionSinks
	) {
		self.router = router
		self.pageRouter = pageRouter
		self.config = config
		self.buildStamp = buildStamp
		self.logger = logger
		let gate = ConnectionGate(maximum: config.maxConnections)
		self.gate = gate
		self.admission = Admission(
			gate: gate,
			logger: logger,
			readIdleSeconds: config.readIdleSeconds
		)
		self.sinks = sinks
		self.diff = Mutex(DiffState(cap: max(1, config.maxSessions)))
		var encoded: [String: HostAsset] = [:]
		encoded.reserveCapacity(config.assets.count)
		for asset in config.assets {
			// `immutable` extends a policy; without a max-age there is none to extend.
			let cacheControl = asset.cacheSeconds.map {
				"public, max-age=\($0)" + (asset.immutable ? ", immutable" : "")
			} ?? "no-store"
			let body = ByteBuffer(bytes: asset.bytes)
			let gzip = asset.gzip.map { ByteBuffer(bytes: $0) }
			encoded[asset.path] = HostAsset(
				body: body, gzip: gzip, contentType: asset.contentType,
				cacheControl: cacheControl, etag: entityTag(body), etagGzip: gzip.map(entityTag)
			)
		}
		// the host's theme catalog, pre-encoded once like the framework assets.
		// `nil` when the host has no catalog, in which case the row does not
		// exist and its path falls through to the router.
		let themePath: String?
		let themeAsset: NegotiatedAsset?
		if let sheet = config.themeSheet, !sheet.isEmpty {
			let body = ByteBuffer(bytes: Array(sheet.css.utf8))
			let gzip = sheet.gzip.map { ByteBuffer(bytes: $0) }
			themePath = sheet.url
			themeAsset = NegotiatedAsset(
				body: body,
				contentType: AssetTable.cssType,
				cacheControl: "public, max-age=31536000, immutable",
				gzip: gzip,
				etag: entityTag(body),
				etagGzip: gzip.map(entityTag)
			)
		} else {
			themePath = nil
			themeAsset = nil
		}
		self.assetRoutes = AssetTable.framework(
			assetCacheSeconds: config.assetCacheSeconds,
			themePath: themePath,
			themeAsset: themeAsset,
			hostAssets: encoded,
			devIslandDirectory: config.devIslandDirectory,
			includeFrameworkIslands: config.includeFrameworkIslands
		)
	}

	func handle(_ negotiationFuture: EventLoopFuture<ServerUpgradeResult>) async {
		do {
			switch try await negotiationFuture.get() {
			case .websocket(let ws, let request):
				try await handleWebsocket(ws, request: request)
			case .http(let http):
				try await handleHTTP(http)
			}
		} catch {
			// connection error or a refused admission (gate failure); ignore.
		}
	}

	/// send one frame to every socket bound to `session` — and to none other.
	func fanOut(_ frame: WSOutgoing, session: RenderSessionID) async {
		let targets = connections(for: session)
		guard !targets.isEmpty else { return }
		await sinks.send(frame.jsonBytes, to: targets)
	}

	/// a rendered path + query as one url: the fallback a refresh answers with
	/// when the remembered path is no longer a page.
	internal static func urlString(path: String, query: [String: String]) -> String {
		guard !query.isEmpty else { return path }
		let pairs = query
			.sorted { $0.key < $1.key }
			.map { "\(percentEncode($0.key))=\(percentEncode($0.value))" }
			.joined(separator: "&")
		return "\(path)?\(pairs)"
	}

	/// percent-encode one query component: unreserved characters stay literal,
	/// everything else becomes `%XX` over its utf-8 bytes.
	private static func percentEncode(_ text: String) -> String {
		var out = ""
		out.reserveCapacity(text.utf8.count)
		for byte in text.utf8 {
			switch byte {
			case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, // A-Z a-z 0-9
				 0x2D, 0x2E, 0x5F, 0x7E:               // - . _ ~
				out.append(Character(UnicodeScalar(byte)))
			default:
				out += String(format: "%%%02X", byte)
			}
		}
		return out
	}

	/// the routed path of a navigate url: everything before '?' and '#', with
	/// a scheme+host stripped so an absolute url routes as its path.
	internal func navigatePath(_ url: String) -> String {
		var rest = url
		if let qi = rest.firstIndex(of: "?"), qi > rest.startIndex { rest = String(rest[..<qi]) }
		if let hi = rest.firstIndex(of: "#"), hi > rest.startIndex { rest = String(rest[..<hi]) }
		if let scheme = rest.range(of: "://") {
			if let slash = rest[scheme.upperBound...].firstIndex(of: "/") {
				rest = String(rest[slash...])
			} else {
				rest = "/"
			}
		}
		return rest.isEmpty ? "/" : rest
	}

	/// the query text of a navigate url ("" when absent).
	internal func navigateQuery(_ url: String) -> String {
		guard let qi = url.firstIndex(of: "?") else { return "" }
		return String(url[url.index(after: qi)...].prefix(while: { $0 != "#" }))
	}

	/// write one frame through the typed wire's byte door.
	///
	/// `WSOutgoing.writeJSON(into:)` is the single encoder: it appends the
	/// frame's utf-8 bytes straight into a buffer, and `jsonBytes` is that one
	/// pass. the socket therefore takes the bytes rather than the `String` the
	/// frame would have spelled and then re-encoded — same bytes on the wire,
	/// one fewer copy on the hot update path.
	internal func writeJSON(_ msg: WSOutgoing, outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>) async throws {
		try await writeBytes(msg.jsonBytes, outbound: outbound)
	}

	/// write one already-encoded text frame.
	///
	/// the seam a frame the typed wire does not carry (the build-stamp upgrade)
	/// is written through: one text frame, no envelope, exactly the bytes the
	/// client reads.
	internal func writeText(
		_ text: String,
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async throws {
		try await writeBytes(Array(text.utf8), outbound: outbound)
	}

	/// write one utf-8 frame's bytes as a single fin text frame.
	///
	/// the one place a socket write happens: every text frame this server sends
	/// is already bytes by the time it reaches here.
	private func writeBytes(
		_ bytes: [UInt8],
		outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
	) async throws {
		var buf = ByteBuffer()
		buf.reserveCapacity(bytes.count)
		buf.writeBytes(bytes)
		let frame = WebSocketFrame(fin: true, opcode: .text, data: buf)
		try await outbound.write(frame)
	}

	// MARK: - the precache manifest

	/// the shell's body with a content-hashed precache manifest substituted for
	/// the template's marker.
	///
	/// the manifest names every framework surface the offline shell must answer
	/// from cache and every `.wasm` module this host serves — a granted
	/// capability island, never a guess. each entry carries the sha-256 of the
	/// bytes this server actually sends, so the worker's install verifies the
	/// cache rather than trusting it.
	internal let precacheManifest = Mutex<String?>(nil)
}
