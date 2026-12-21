import Logging
import Synchronization
import WebUI

// MARK: - scene observation
//
// the wire between a stateful scene's render loops and the sockets that serve
// them. `StatefulSceneHost` registers one subscription per render token, and
// this table turns the committed patches those subscriptions produce into
// frames: fragment updates on the wire, a page-region fragment for a full-page
// patch, or a reload when the document has no page region to patch.
//
// `stateDidChange` is synchronous and the sink is async, so each token owns a
// `Mutex`-guarded FIFO and one drain `Task` walks it. the drain is the only
// unstructured task here, is bounded to one in flight, and never outlives the
// drain itself.

/// a host whose stateful scene can hand its patches to a sink.
package protocol ObservableSceneHost: Sendable {
	func attachObservation(_ sink: any SessionPatchSink)
}

/// how a stateful scene's document turns the loop's rendered body into the
/// answer a client receives: the legacy string door or the rendered-body door.
package enum SceneDocumentDoor: Sendable {
	/// the legacy `(String, RuntimeConfig) -> String` door.
	case string(SceneDocument)
	/// the rendered-body door: the body bytes plus the walk's manifest.
	case rendered(RenderedSceneDocument)

	/// the document's answer for `body` under `runtime`, with `manifest` the
	/// render walk harvested. the string door ignores the manifest (it has no
	/// parameter for it); the rendered door receives it in the
	/// ``RenderedBody``.
	package func answer(body: String, manifest: DocumentManifest, runtime: RuntimeConfig) -> String {
		let html: String
		switch self {
		case .string(let document):
			html = document(body, runtime)
		case .rendered(let document):
			html = document(
				RenderedBody(markup: .trusted(body), manifest: manifest),
				runtime
			).markup.html
		}
		// a document that still wraps the loop's already-wrapped body in its own
		// `<div id="<pageRegion>">` ships one page-region element, not two.
		return WebUIServer.strippingDuplicatePageRegion(in: html, body: body)
	}
}

/// the observation table of one stateful scene: render token → subscription and queue.
package final class SceneObservation<Page: StatefulPage>: Sendable {
	/// one piece of work queued for a token's FIFO.
	private enum Work: Sendable {
		/// a patch the subscription rendered synchronously.
		case patch(PagePatch)
		/// a coalesced retry marker: the loop was busy when the patch was due.
		case retry
	}

	/// one registered render token.
	private struct Entry: Sendable {
		/// the page loop this token patches.
		let loop: StatefulPageSession<Page>
		/// the store the loop renders from.
		let store: Store<Page.State>
		/// the render context the patches are rendered under.
		var context: RenderContext
		/// the client config the scene's document was last rendered with.
		var runtime: RuntimeConfig
		/// how a rendered body becomes the document a client receives.
		var document: SceneDocumentDoor
		/// the store observer this token registered.
		let subscription: PageSubscription<Page>
		/// the revision of the newest patch enqueued for this token, so a
		/// superseded one is dropped at enqueue time.
		var lastEnqueuedRevision: UInt64 = 0
		/// the revision of the newest patch delivered for this token.
		var lastDeliveredRevision: UInt64 = 0
		/// the pending work for this token, oldest first.
		var queue: [Work] = []
	}

	private struct State: Sendable {
		/// the sink patches are pushed into; nil until ``attach(_:)``.
		var sink: (any SessionPatchSink)?
		/// token → its registered observation.
		var entries: [String: Entry] = [:]
		/// registration order, oldest first, for capacity eviction and drain order.
		var order: [String] = []
		/// true while one drain task is draining; at most one in flight.
		var draining = false
	}

	private let state = Mutex(State())
	private let capacity: Int
	private let logger: Logger

	/// `capacity` bounds the retained token table (oldest token evicted and
	/// disconnected when exceeded); pass the scene host's `cap`.
	package init(capacity: Int = 1_024, logger: Logger = Logger(label: "webui.scene")) {
		self.capacity = max(1, capacity)
		self.logger = logger
	}

	/// attach the server (or any test sink) that receives the patches.
	/// idempotent; a replacement logs one warning. before attach, a push
	/// logs one warning naming the token (never dropped silently).
	package func attach(_ sink: any SessionPatchSink) {
		let replaced = state.withLock { state -> Bool in
			let existed = state.sink != nil
			state.sink = sink
			return existed
		}
		if replaced {
			logger.warning("WebUIScene: attach replaced the existing session patch sink")
		}
	}

	/// register (or refresh) one render session's subscription.
	///
	/// idempotent per `token`: a second render updates the stored
	/// runtime/document and does not create a second subscription.
	package func register(
		token: String,
		loop: StatefulPageSession<Page>,
		store: Store<Page.State>,
		context: RenderContext,
		runtime: RuntimeConfig,
		document: @escaping SceneDocument
	) {
		register(
			token: token,
			loop: loop,
			store: store,
			context: context,
			runtime: runtime,
			door: .string(document)
		)
	}

	/// register (or refresh) one render session whose document takes the
	/// rendered body and the walk's manifest.
	package func register(
		token: String,
		loop: StatefulPageSession<Page>,
		store: Store<Page.State>,
		context: RenderContext,
		runtime: RuntimeConfig,
		document: @escaping RenderedSceneDocument
	) {
		register(
			token: token,
			loop: loop,
			store: store,
			context: context,
			runtime: runtime,
			door: .rendered(document)
		)
	}

	/// register (or refresh) one render session's subscription under either
	/// document door.
	package func register(
		token: String,
		loop: StatefulPageSession<Page>,
		store: Store<Page.State>,
		context: RenderContext,
		runtime: RuntimeConfig,
		door: SceneDocumentDoor
	) {
		let result = state.withLock { state -> (
			connected: Bool?,
			evicted: (token: String, subscription: PageSubscription<Page>)?
		) in
			if var existing = state.entries[token] {
				// a second render refreshes the row; the subscription it
				// created on first sight stays the only one.
				existing.context = context
				existing.runtime = runtime
				existing.document = door
				state.entries[token] = existing
				return (nil, nil)
			}
			// the table is bounded: evict the oldest token to make room.
			var evicted: (token: String, subscription: PageSubscription<Page>)?
			if state.entries.count >= capacity {
				let oldest = state.order.removeFirst()
				if let entry = state.entries.removeValue(forKey: oldest) {
					evicted = (oldest, entry.subscription)
				}
			}
			let subscription = PageSubscription(
				to: loop,
				in: context,
				push: { [weak self] patch in
					self?.enqueue(patch, token: token)
				},
				onBusy: { [weak self] in
					self?.enqueueRetry(token: token)
				}
			)
			// required capacity = registered tokens bound to the same store + 1.
			let storeIdentity = ObjectIdentifier(store)
			let siblings = state.entries.values.filter {
				ObjectIdentifier($0.store) == storeIdentity
			}.count
			let required = siblings + 1
			_ = store.ensureObserverCapacity(atLeast: required)
			let connected = subscription.connect(for: SessionKey(hash: Array(token.utf8)))
			let entry = Entry(
				loop: loop,
				store: store,
				context: context,
				runtime: runtime,
				document: door,
				subscription: subscription
			)
			state.entries[token] = entry
			state.order.append(token)
			return (connected, evicted)
		}

		if let evicted = result.evicted {
			evicted.subscription.disconnect(from: SessionKey(hash: Array(evicted.token.utf8)))
		}
		if let connected = result.connected, !connected {
			logger.warning(
				"WebUIScene: observer cap (\(store.maxObservers)) refused token \(token)"
			)
		}
	}

	/// disconnect and forget one token (also called on capacity eviction).
	package func remove(token: String) {
		let removed = state.withLock { state -> Entry? in
			state.order.removeAll { $0 == token }
			return state.entries.removeValue(forKey: token)
		}
		guard let removed else { return }
		removed.subscription.disconnect(from: SessionKey(hash: Array(token.utf8)))
	}

	// MARK: enqueueing

	/// what one synchronous push did, so a drop is named rather than silent.
	private enum EnqueueOutcome {
		case queued
		case beforeAttach
		case stale
		case unknownToken
	}

	/// queue one patch for its token, in revision order.
	private func enqueue(_ patch: PagePatch, token: String) {
		let outcome = state.withLock { state -> EnqueueOutcome in
			guard let entry = state.entries[token] else { return .unknownToken }
			guard state.sink != nil else { return .beforeAttach }
			guard patch.revision > entry.lastEnqueuedRevision else { return .stale }
			var updated = entry
			updated.lastEnqueuedRevision = patch.revision
			updated.queue.append(.patch(patch))
			state.entries[token] = updated
			return .queued
		}
		switch outcome {
		case .queued:
			scheduleDrain()
		case .beforeAttach:
			logger.warning(
				"WebUIScene: push before a sink is attached for token \(token); patch revision \(patch.revision) dropped"
			)
		case .stale, .unknownToken:
			break
		}
	}

	/// queue one retry marker for its token; a trailing retry marker coalesces.
	private func enqueueRetry(token: String) {
		let outcome = state.withLock { state -> EnqueueOutcome in
			guard let entry = state.entries[token] else { return .unknownToken }
			guard state.sink != nil else { return .beforeAttach }
			if case .retry = entry.queue.last { return .stale }
			var updated = entry
			updated.queue.append(.retry)
			state.entries[token] = updated
			return .queued
		}
		switch outcome {
		case .queued:
			scheduleDrain()
		case .beforeAttach:
			logger.warning(
				"WebUIScene: busy retry before a sink is attached for token \(token)"
			)
		case .stale, .unknownToken:
			break
		}
	}

	// MARK: draining

	/// start the one drain task unless one is already in flight.
	private func scheduleDrain() {
		let shouldStart = state.withLock { state -> Bool in
			guard !state.draining else { return false }
			state.draining = true
			return true
		}
		if shouldStart {
			Task { await self.drain() }
		}
	}

	/// walk the per-token FIFOs until every queue is empty, then release the
	/// in-flight claim. one drain at a time; a racing enqueue either sees the
	/// claim held or starts a fresh drain after this one exits.
	private func drain() async {
		while true {
			let next = state.withLock { state -> (String, Work)? in
				for token in state.order {
					guard var entry = state.entries[token], !entry.queue.isEmpty else { continue }
					let item = entry.queue.removeFirst()
					state.entries[token] = entry
					return (token, item)
				}
				return nil
			}
			guard let (token, item) = next else {
				let finished = state.withLock { state -> Bool in
					let empty = state.entries.values.allSatisfy { $0.queue.isEmpty }
					if empty {
						state.draining = false
						return true
					}
					return false
				}
				if finished { return }
				continue
			}
			await deliver(item, token: token)
		}
	}

	/// deliver one queued item for its token.
	private func deliver(_ item: Work, token: String) async {
		switch item {
		case .patch(let patch):
			guard let sink = state.withLock({ $0.sink }) else { return }
			await deliverPatch(patch, token: token, sink: sink)

		case .retry:
			// the loop was busy when the patch was due: ask it again, yielding
			// between attempts, bounded so a wedged loop is named not silent.
			var attempts = 0
			while attempts < 8 {
				let snapshot = state.withLock { state -> (Entry, (any SessionPatchSink)?)? in
					guard let entry = state.entries[token] else { return nil }
					return (entry, state.sink)
				}
				guard let (entry, sink) = snapshot, let sink else { return }
				attempts += 1
				if let patch = entry.loop.patch(in: entry.context) {
					await deliverPatch(patch, token: token, sink: sink)
					return
				}
				await Task.yield()
			}
			logger.warning(
				"WebUIScene: retry exhausted after 8 attempts for token \(token)"
			)
		}
	}

	/// the three-way push decision for one patch: fragments push, an empty diff
	/// is a no-op, a full page becomes a page-region fragment or a reload.
	private func deliverPatch(
		_ patch: PagePatch,
		token: String,
		sink: any SessionPatchSink
	) async {
		// drop a patch a newer delivered revision already superseded, and
		// snapshot the document/runtime the row currently carries. the
		// manifest is the loop's latest render's — the one the patch (or a
		// newer render that superseded it) harvested.
		let delivery = state.withLock { state -> (document: SceneDocumentDoor, runtime: RuntimeConfig, manifest: DocumentManifest)? in
			guard var entry = state.entries[token] else { return nil }
			guard patch.revision > entry.lastDeliveredRevision else { return nil }
			entry.lastDeliveredRevision = patch.revision
			state.entries[token] = entry
			return (entry.document, entry.runtime, entry.loop.lastRender?.manifest ?? DocumentManifest())
		}
		guard let delivery else { return }

		let session = RenderSessionID(token)
		if patch.isFullPage {
			let document = delivery.document.answer(
				body: patch.html,
				manifest: delivery.manifest,
				runtime: delivery.runtime
			)
			let regionID = WebUIServer.pageRegion.idToken
			if document.contains("id=\"\(regionID)\"") {
				let update = FragmentUpdate(
					id: regionID,
					html: WebUIServer.pageRegionFragment(document)
				)
				await sink.push([update], to: session)
			} else {
				logger.warning(
					"WebUIScene: full-page patch for token \(token) carries no page region; sending reload"
				)
				await sink.send(.reload, to: session)
			}
		} else if !patch.fragments.isEmpty {
			await sink.push(patch.fragments, to: session)
		}
		// isFullPage == false with no fragments: the revision moved and the
		// bytes did not, so nothing goes on the wire.
	}
}
