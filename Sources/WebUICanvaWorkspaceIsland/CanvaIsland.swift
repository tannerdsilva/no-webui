import WebUICanvaWorkspace
import WebUICanvas
import WebUIWire

// the canvalite product's island declaration (d8, n3a).
//
// the state machine, the pose codec and the region markup live in the
// `WebUICanvaWorkspace` library, so the server-rendered fallback and the
// mounted artifact run the same code. this extension is the product's half: the
// one conformance the island plugin parses (name, grant, resizes flag, schema)
// and the four doors the unified `InteractiveIsland` contract asks for —
// `initialState`, `reduce`, `handle`, `render`.
//
// the grant is `.graphics` (the display list and its accessibility mirror),
// `.input` (the keymap door the shortcut table answers), `.sync` (the WUI2 link
// the pose writes ride) and `.storage` (the durable byte log an offline tab
// replays). the plugin compiles the client ABI for this product and audits the
// artifact's imports against exactly these four, so a stray hostcall fails the
// cross-build that produced it.

extension CanvaWorkspace: InteractiveIsland {
	/// the per-region state is the interaction itself: one value owns the
	/// scene, the camera, the gesture and the replicated-pose bookkeeping.
	public typealias State = CanvaInteraction
	/// the toolbar's local action vocabulary.
	public typealias Action = CanvaAction
	/// the region's own class vocabulary. the scope declares no `Style` of its
	/// own — the `.canva…` rules are page-scoped — so an island host ships no
	/// `@layer host` rule for it.
	public typealias Styles = CanvaStyle

	/// the capability name the engine mounts (`data-webui-island`).
	public static var name: String { CanvaWorkspace.handle.name }

	/// the engine re-renders the region at the measured container width; the
	/// camera reprojects on every resize.
	public static var resizes: Bool { CanvaWorkspace.handle.resizes }

	/// the four doors this artifact reaches.
	///
	/// the literal is the declaration the island plugin parses out of this
	/// target's own sources and audits the artifact's imports against, so it is
	/// spelled here rather than read off the handle; a grant that drifted from
	/// ``CanvaWorkspace/handle`` fails the cross-build that produced the
	/// artifact instead of shipping.
	public static var capabilities: ClientCapabilities { [.graphics, .input, .sync, .storage] }

	/// the mount frame's payload schema.
	public static var schemaVersion: UInt16 { 1 }

	/// the WUI2 room the pose writes ride.
	public static var syncRoom: String? { CanvaRoom.main.roomID.rawValue }

	/// the region starts from its mount input, authored by this replica's peer.
	public static func initialState(from input: String) -> State {
		CanvaWorkspace.seed(input, peer: syncPeer)
	}

	/// the toolbar's reducer; a verb that only arms a host capture reports
	/// `false` because the document itself did not move.
	public static func reduce(_ state: inout State, action: CanvaAction) {
		state.reduce(action)
	}

	/// the region's markup for a state — the same `region` the server fallback
	/// renders.
	public static func body(_ state: State, width: Int?) -> ViewNode {
		CanvaWorkspace.region(state, width: width)
	}

	// MARK: - the binary host events

	/// step the state by one binary host event.
	///
	/// the mapping is the whole contract between the client ABI's channels and
	/// the state machine:
	///
	///   * `.pointer`  a `PointerSample` becomes the `CanvaInputFrame` the
	///                 gesture machine already speaks (down/move/up/cancel,
	///                 pressure, pointer id), so the pointer pipeline has one
	///                 implementation and the host's channel layout none.
	///   * `.wheel`    raw deltas: `ctrl` zooms about the last pointer, a bare
	///                 wheel pans. the curve lives in swift, not the shim.
	///   * `.key`      the shortcut table (`p`/`v`, delete, escape, meta-z/y).
	///   * `.resize`   a new container measurement: dpr and viewport.
	///   * `.timer`    a host timer slot fired; this island arms none, so the
	///                 coalesced flush it would carry is the next frame's.
	///   * `.linkFrame` one opaque room relay: a `CanvaSyncRecord` applied by
	///                 per-shape stamp.
	///   * `.logReplay` one durable record replayed from IndexedDB: applied the
	///                 same way, then re-sent on the link so an offline tab's
	///                 outbox drains on the next join.
	public static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {
		let now = host.nowMilliseconds()
		switch event {
		case .pointer(let sample):
			state.pointer(sample, now: now)
		case .wheel(let dx, let dy, _, let modifiers):
			state.wheel(dx: dx, dy: dy, modifiers: modifiers)
		case .key(let key, _, let phase, let modifiers, _):
			state.key(key, phase: phase, modifiers: modifiers, now: now)
		case .resize(let width, let height, let dpr):
			state.resize(width: width, height: height, dpr: dpr)
		case .timer:
			break
		case .fileReply(let request, let ok, _, let bytes):
			// the export the render armed, answered: the bytes land in the state
			// and the region carries them on the next patch.
			state.captureExport(request: request, ok: ok, bytes: bytes)
		case .linkFrame(let bytes):
			if let record = CanvaSyncRecord(payload: bytes) {
				state.applyRemote(record)
			}
		case .logReplay(_, _, let bytes):
			guard let record = CanvaSyncRecord(payload: bytes) else { break }
			state.applyRemote(record)
			send(record, host: &host, log: false)
		default:
			break
		}
		publish(&state, host: &host)
	}

	// MARK: - the render doors

	/// paint the host's side of the region: the frame the surface shim replays,
	/// the accessibility mirror beside it, and — when the state has one armed —
	/// the full-document export the host captures and answers on `fileReply`.
	///
	/// no direct `WebUIGraphics` call remains: the bytes go through
	/// `host.flushSurface` / `host.flushAccessibility` / `host.exportSurface`,
	/// which is what makes the same render assertable on the host through
	/// `RecordingHost`.
	///
	/// the order is load-bearing. the export door arms the surface shim's
	/// **active** module's target, and a flush is what names the active module —
	/// so the region's own frame is flushed first, then the export is armed, then
	/// the export frame is flushed and captured. a page hosting a second island
	/// (the phase-2 sign-off pad) would otherwise arm that pad's canvas.
	public static func render(_ state: State, host: inout some HostSink) {
		// one buffer for both frames, opened at a capacity the frame it carries
		// already fits: a full paint is the ten-thousand-shape document (256 kb
		// and change), a culled frame a fraction of that, and neither grows by
		// doubling on the way. the state arrives here by value, so the buffer
		// cannot live on it — a copy of the state would copy the buffer, and the
		// first write would fork it.
		var frame = DisplayListBuffer(initialCapacity: state.pendingFullPaint ? 262_144 : 16_384)
		// the renderer fills the whole frustum with the sheet's background as
		// its first primitive, and the frustum is the camera's viewport — the
		// surface being flushed. the frame is opaque, so the shim's clear is a
		// second full-surface fill of the same pixels.
		frame.encode(opaqueBackground: true) { encoder in
			state.encode(fullDocument: state.pendingFullPaint, into: &encoder)
		}
		flush(frame.bytes, host: &host)
		if let request = state.exportRequest {
			_ = host.exportSurface(
				request: CanvaWorkspace.exportRequestID(kind: request.kind),
				kind: Int32(request.kind),
				width: Int32(request.width),
				height: Int32(request.height)
			)
			// the export is a second frame at its own size, so it opens the
			// buffer again rather than appending to the viewport's — the first
			// frame's bytes have already been handed to the surface door.
			frame.encode(opaqueBackground: true) { encoder in
				CanvaRenderer.renderExport(
					scene: state.scene,
					size: SizeF(width: request.width, height: request.height),
					into: &encoder
				)
			}
			flush(frame.bytes, host: &host)
		}
		flushAccessibility(state, host: &host)
	}

	/// hand one display list to the surface door.
	private static func flush(_ bytes: [UInt8], host: inout some HostSink) {
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.flushSurface(base, length: buffer.count)
		}
	}

	/// mirror the region's accessibility name — the pose digest every replica
	/// compares — through the a11y door.
	///
	/// the payload is the shim's own small vocabulary (`role`, `label`,
	/// `children`), written by hand rather than through the mirror builder: the
	/// canvas draws rectangles, and the one thing a reader (and the phase-3
	/// gate) needs from it is which document state this replica is showing.
	///
	/// the digest is the state's cached one: `CanvaInteraction.poseDigest()`
	/// answers from the value it took when the last pose changed, so a frame
	/// that moved no pose reads a string it already had. the payload's own
	/// concatenation and this door stay per frame — the mirror is what a reader
	/// follows, so it must be rewritten on every flush — but the 360 kb scan
	/// and its bytes are gone.
	private static func flushAccessibility(_ state: State, host: inout some HostSink) {
		// one keyed paragraph carries the digest: the shim reconciles a keyed
		// child's text in place on every later flush, which is what makes the
		// label a live reading of this replica's document rather than the value
		// its first paint happened to carry.
		var payload = "{\"role\":\"document\",\"label\":\"poses\",\"children\":[{\"role\":\"paragraph\",\"key\":\"poses\",\"text\":\""
			+ state.poseDigest() + "\"}]}"
		payload.withUTF8 { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.flushAccessibility(base, length: buffer.count)
		}
	}

	// MARK: - the replicated pose outbox

	/// drain the pose writes the last event produced onto the link and the log.
	///
	/// a durable op is one `link_send` on the durable lane plus — when
	/// `.storage` is granted — one `log_append`, so the same record survives a
	/// reload and drains to the room on the next join.
	private static func publish(_ state: inout State, host: inout some HostSink) {
		let records = state.drainPoseRecords()
		guard !records.isEmpty else { return }
		for record in records {
			send(record, host: &host, log: capabilities.contains(.storage))
		}
	}

	/// send one record; `log` also appends it to the durable byte log.
	private static func send(_ record: CanvaSyncRecord, host: inout some HostSink, log: Bool) {
		let origin = Int32(bitPattern: record.stamp.peerID)
		let bytes = record.encoded
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.sendLink(lane: 0, kind: Int32(record.op.kind.rawValue), flags: 0, base, length: buffer.count)
			if log {
				_ = host.appendLog(request: 0, origin: origin, base, length: buffer.count)
			}
		}
	}
}
