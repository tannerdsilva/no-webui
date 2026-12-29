// MARK: - the shared wasi entry harness
//
// every island artifact exposes the same five entry points: a writable input
// buffer, a writable output frame, the frame's length, the region render call,
// and the local action dispatch. this file holds them once, in the zero-dep
// island core, so a product's entry is an assignment plus its own extra
// exports — not ~120 lines of copied wasi boilerplate.
//
// the exports only exist on wasm32-wasi; `IslandEntry.run` exists everywhere,
// and on a host build it is a no-op. that is what lets a product's `main` be
// one unconditional line: the conditional lives here, once, instead of at
// every call site.
//
// the five are exported by every artifact, unconditionally: `webui_dispatch_event`
// returns `0` when the installed island has no reducer, which the engine reads
// exactly as it reads a missing export — leave the region alone. one wire set,
// zero per-product branching (the plugin's export audit pins it).
//
// a *capability-bearing* artifact additionally exports the client ABI's seven
// doors (`webui_alloc`/`webui_free`/`webui_boot`/`webui_frame`/`webui_event`/
// `webui_pump`/`webui_alloc_table`), and only then. they are declared in
// `WebUIWire` (`ClientABI`, in `HostCalls.swift`) and compiled only when the
// island plugin defines `WEBUI_CLIENT_ABI` — which it does exactly for a product
// whose `Island.capabilities` is non-empty — so an ordinary island's export
// surface is unchanged. `run` installs them at runtime only when the island's
// grant is non-empty, so a product built with the flag but declaring nothing
// still exports inert doors.

import Synchronization
import WebUIWire

/// the shared wasi entry harness behind every capability island artifact.
///
/// a product installs its renderer (on wasm32-wasi) from its `main` with one
/// call to ``run(_:)``, and the standard exports route through it. the render
/// closure receives the mount envelope's `args` payload as json — the
/// `{name, args}` wrapper is already unwrapped.
public enum IslandEntry {
	#if os(WASI)
	/// the product's region renderer. `nil` until the product's `main` runs;
	/// the export then reports an empty frame and the engine keeps the
	/// server-rendered fallback.
	nonisolated(unsafe) public static var render: ((String) -> String)?

	/// the product's local action dispatch: `(region, action, value) -> html`.
	///
	/// installed only by an ``InteractiveIsland``'s `run`; `nil` is the static
	/// island case, and `webui_dispatch_event` then returns `0` so the engine
	/// leaves the region alone — the same degrade a missing artifact gets.
	nonisolated(unsafe) public static var dispatch: ((_ region: String, _ action: String, _ value: String?) -> String?)?

	#if WEBUI_BUNDLE
	/// the bundle's renderer: the whole `{name, args, region}` envelope in, the
	/// named member's html out, `nil` for an unknown member name.
	///
	/// installed only by the bundle `run` overload, and compiled only when the
	/// island plugin defines `WEBUI_BUNDLE` for a bundle product — so a
	/// single-island artifact's export surface and code path are unchanged.
	nonisolated(unsafe) public static var bundleRender: ((String) -> String?)?
	#endif

	/// the frame buffer's base pointer, for the exports.
	public static var framePointer: Int { Int(bitPattern: FrameBuffer.buffer) }

	/// the input buffer's base pointer, for the exports.
	public static var inputPointer: Int { Int(bitPattern: InputBuffer.buffer) }

	/// the current frame length, in bytes.
	public static var frameLength: Int { FrameBuffer.length }

	/// decode `len` utf-8 bytes at `ptr` into a `String`.
	///
	/// the lenient policy lives in `IslandUTF8` (the island core's single
	/// scanner): invalid sequences become U+FFFD, and normalization tables are
	/// never touched — `String(decoding:as:)` canonicalizes, which the
	/// embedded runtime omits, so the island link would fail on the
	/// `_swift_stdlib_nfd_*` symbols.
	public static func decode(_ ptr: UnsafeRawPointer, _ len: Int) -> String {
		IslandUTF8.decodeReplacingInvalid(UnsafeRawBufferPointer(start: ptr, count: len))
	}

	/// write `text` into the frame buffer (truncated at the frame capacity)
	/// and return the frame's base pointer — the value every render export
	/// returns to the engine.
	@discardableResult
	public static func writeFrame(_ text: String) -> Int {
		let n = min(text.utf8.count, frameCapacity)
		text.withCString { c in
			FrameBuffer.buffer.copyMemory(from: UnsafeRawPointer(c), byteCount: n)
		}
		FrameBuffer.length = n
		return Int(bitPattern: FrameBuffer.buffer)
	}
	/// write raw `bytes` into the frame buffer (truncated at the frame
	/// capacity) and return the frame's base pointer — the binary sibling of
	/// ``writeFrame(_:)`` for a client feature's byte reply.
	@discardableResult
	static func writeFrame(bytes: [UInt8]) -> Int {
		let n = min(bytes.count, frameCapacity)
		if n > 0 {
			bytes.withUnsafeBytes { raw in
				guard let base = raw.baseAddress else { return }
				FrameBuffer.buffer.copyMemory(from: base, byteCount: n)
			}
		}
		FrameBuffer.length = n
		return Int(bitPattern: FrameBuffer.buffer)
	}
	#endif

	// MARK: - the one-line entry

	/// install this island as the artifact's region renderer — a string island.
	///
	/// one line in a product's `main`, with no `#if os(WASI)` at the call site:
	/// the conditional lives in this function, and a host build (where the
	/// exports do not exist) compiles it to a no-op, exactly as the 4.x
	/// products' hand-written `main`s did.
	///
	/// the mount args are the engine's `{"input": …, "width": …}` object; the
	/// measured width is handed to `body` only when ``Island/resizes`` says the
	/// engine is watching the container, so a static island renders exactly
	/// what the server rendered.
	public static func run<I: Island>(_ type: I.Type) where I.Input == String {
		#if os(WASI)
		#if WEBUI_CLIENT_ABI
		if !I.capabilities.isEmpty { ClientABI.install() }
		#endif
		render = { argsJSON in
			let mount = islandStringMount(argsJSON)
			let width = I.resizes ? mount.width : nil
			return I.body(mount.input, width: width).markup.html
		}
		#else
		_ = type
		#endif
	}

	/// install this island as the artifact's region renderer — a string island
	/// whose mount args **are** its payload.
	///
	/// the sibling ``run(_:)`` decodes the engine's `{"input": …, "width": …}`
	/// envelope and hands `body` the `input` half. a region whose
	/// `data-webui-args` is the structured payload itself — the validate
	/// island's `{"value": …, "rules": […]}` — cannot ride that door: the
	/// engine rewrites `args.value` in place on `data-island-input` and
	/// re-renders the mount envelope, so extracting one field would drop every
	/// other one. this door hands the whole args object through verbatim, and
	/// reads the measured width out of the same object, so a resizable island
	/// keeps the width ``run(_:)`` gives it.
	///
	/// on a host build this is a no-op, exactly as ``run(_:)`` is.
	public static func runArgs<I: Island>(_ type: I.Type) where I.Input == String {
		#if os(WASI)
		#if WEBUI_CLIENT_ABI
		if !I.capabilities.isEmpty { ClientABI.install() }
		#endif
		render = { argsJSON in
			let width = I.resizes ? islandWidth(argsJSON) : nil
			return I.body(argsJSON, width: width).markup.html
		}
		#else
		_ = type
		#endif
	}

	/// install this island as the artifact's region renderer — a typed island.
	///
	/// the mount args' frame is the whole input: the envelope's versioned
	/// header, payload and the engine-measured width decode through
	/// ``IslandEnvelope/decodeMount(_:)``. a frame that does not decode returns
	/// an empty frame, which the engine reads as "keep the server-rendered
	/// fallback" — the same degrade a missing artifact gets, with no new
	/// mechanism on the js side.
	public static func run<I: Island, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) where I.Input == P {
		#if os(WASI)
		#if WEBUI_CLIENT_ABI
		if !I.capabilities.isEmpty { ClientABI.install() }
		#endif
		render = { argsJSON in
			guard let mount: (payload: P, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			let width = I.resizes ? mount.width : nil
			return I.body(mount.payload, width: width).markup.html
		}
		#else
		_ = type
		#endif
	}

	/// install this island as the artifact's region renderer **and** its local
	/// action dispatch — an interactive string island.
	///
	/// one call, exactly as a static product makes it. the renderer seeds a
	/// region's state from the input its own mount envelope carried and paints
	/// `body(state, width:)`; the dispatch decodes one `{region, action, value}`
	/// frame, reduces that region's state, and returns the region's new html.
	/// state survives every later render, so a resize re-paints the region at
	/// the new width without losing what the user did.
	///
	/// a grant-bearing island additionally gets the client ABI's binary doors:
	/// `webui_event` delivers one `HostEvent` to every live region and
	/// `webui_frame` repaints their host side. a grant-less one installs
	/// nothing, exactly as before — its artifact stays the five-export wire.
	public static func run<I: InteractiveIsland>(_ type: I.Type) where I.Input == String {
		#if os(WASI)
		let regions = InteractiveRegionTable<I>()
		installClientDoors(I.self, regions: regions)
		installLinkDoor(I.self)
		installStringDoors(regions: regions)
		#else
		_ = type
		#endif
	}

	/// install this island as the artifact's renderer and local dispatch — an
	/// interactive typed island. the frame is the whole input, as it is for a
	/// static typed island.
	public static func run<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) where I.Input == P {
		#if os(WASI)
		let regions = InteractiveRegionTable<I>()
		installClientDoors(I.self, regions: regions)
		installLinkDoor(I.self)
		installTypedDoors(I.self, regions: regions)
		#else
		_ = type
		#endif
	}

	/// install an interactive string island that also answers
	/// `webui_worker_exec` — the generic compute door.
	///
	/// everything the plain interactive overload installs, plus the worker
	/// hook: `I.compute` is the artifact's answer to one opaque request. the
	/// export itself is compiled only for a `.worker` grant, so a conformer
	/// without that grant carries a hook nothing can call.
	///
	/// overload resolution picks this one for a `WorkerCompute` conformer — no
	/// dynamic cast, no runtime branch.
	public static func run<I: InteractiveIsland & WorkerCompute>(_ type: I.Type) where I.Input == String {
		#if os(WASI)
		let regions = InteractiveRegionTable<I>()
		installClientDoors(I.self, regions: regions)
		installLinkDoor(I.self)
		installWorkerDoor(I.self, regions: regions)
		installStringDoors(regions: regions)
		#else
		_ = type
		#endif
	}

	/// install an interactive typed island that also answers
	/// `webui_worker_exec`.
	public static func run<I: InteractiveIsland & WorkerCompute, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) where I.Input == P {
		#if os(WASI)
		let regions = InteractiveRegionTable<I>()
		installClientDoors(I.self, regions: regions)
		installLinkDoor(I.self)
		installWorkerDoor(I.self, regions: regions)
		installTypedDoors(I.self, regions: regions)
		#else
		_ = type
		#endif
	}

	#if os(WASI)
	/// the shared half of every interactive `run`: install the client ABI for a
	/// grant-bearing island, and wire its binary event and frame doors to the
	/// region table.
	///
	/// a grant-less island installs nothing — both doors then answer `0`,
	/// exactly as an uninstalled export does.
	private static func installClientDoors<I: InteractiveIsland>(
		_: I.Type,
		regions: InteractiveRegionTable<I>
	) {
		#if WEBUI_CLIENT_ABI
		guard !I.capabilities.isEmpty else { return }
		ClientABI.install()
		ClientABI.eventHook = { channel, pointer, length in
			regions.handle(channel: channel, pointer: pointer, length: length)
		}
		ClientABI.frameHook = { nowMilliseconds in
			regions.renderHost(nowMilliseconds: nowMilliseconds)
		}
		#endif
	}

	/// the worker half: `webui_worker_exec` answers through `I.compute`.
	private static func installWorkerDoor<I: InteractiveIsland & WorkerCompute>(
		_: I.Type,
		regions: InteractiveRegionTable<I>
	) {
		#if WEBUI_CLIENT_ABI
		guard !I.capabilities.isEmpty else { return }
		ClientABI.workerHook = { pointer, length in
			regions.computeWorker(pointer: pointer, length: length)
		}
		#endif
	}

	/// the collaborative half: join the island's room once, and replay the
	/// durable byte log an offline tab left behind.
	///
	/// one `link_join` per artifact — the shim elects a leader, holds the one
	/// `/ws`, and fans the room's frames into `webui_event(channel: 9)`, which
	/// the region table hands to `handle(_:state:host:)` as a `.linkFrame`. the
	/// peer id is the product's ``InteractiveIsland/syncPeer``, so the room's
	/// ACL and the stamp's tie-breaker name the same replica.
	///
	/// a `.storage` grant additionally asks for one `log_replay`: every record
	/// the tab appended while offline arrives on `EventChannel.logReplay` and is
	/// applied (and re-sent) by the island itself.
	private static func installLinkDoor<I: InteractiveIsland>(_: I.Type) {
		#if WEBUI_CLIENT_ABI
		guard I.capabilities.contains(.sync), let room = I.syncRoom, !room.isEmpty else { return }
		var host = WasmHostSink()
		var roomBytes = Array(room.utf8)
		roomBytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.joinLink(room: base, roomLength: buffer.count, peer: Int32(bitPattern: I.syncPeer))
		}
		if I.capabilities.contains(.storage) {
			_ = host.replayLog(request: 1)
		}
		#endif
	}

	/// the render/dispatch pair a string interactive island installs.
	private static func installStringDoors<I: InteractiveIsland>(
		regions: InteractiveRegionTable<I>
	) where I.Input == String {
		render = { argsJSON in
			let mount = islandStringMount(argsJSON)
			let width = I.resizes ? mount.width : nil
			return regions.render(region: mount.region, input: mount.input, width: width)
		}
		dispatch = { region, action, value in
			regions.dispatch(region: region, wireAction: action, value: value)
		}
	}

	/// the render/dispatch pair a typed interactive island installs.
	private static func installTypedDoors<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(
		_: I.Type,
		regions: InteractiveRegionTable<I>
	) where I.Input == P {
		render = { argsJSON in
			guard let mount: (payload: P, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
				return ""
			}
			let width = I.resizes ? mount.width : nil
			return regions.render(region: islandRegion(argsJSON), input: mount.payload, width: width)
		}
		dispatch = { region, action, value in
			regions.dispatch(region: region, wireAction: action, value: value)
		}
	}
	#endif

	#if os(WASI)
	/// decode a string island's mount args: `{"input": …, "width": …, "region": …}`.
	///
	/// malformed json falls back to an empty input, no width and the default
	/// region — the same degrade the 4.x string products hand-rolled in their
	/// render hooks (`WidthProbeIsland.render(argsJSON:)` is the reference). the
	/// fields come from the ascii known-key scanner, not a `JSONValue` tree: the
	/// unicode-bearing general parser stays off the island mount path.
	/// a width that arrives as a quoted number is accepted too: the engine
	/// writes a number, but a hand-rolled args attribute need not.
	private static func islandStringMount(_ argsJSON: String) -> (input: String, width: Int?, region: String) {
		guard let mount = IslandEnvelopeScanner.stringMount(argsJSON) else {
			return ("", nil, "")
		}
		return (mount.input, mount.width, mount.region)
	}

	/// the measured width out of a mount args json, or `nil` when the payload
	/// is not an object.
	///
	/// a width that arrives as a quoted number is accepted too: the engine
	/// writes a number, but a hand-rolled args attribute need not.
	private static func islandWidth(_ argsJSON: String) -> Int? {
		IslandEnvelopeScanner.width(argsJSON)
	}
	#endif
}

// MARK: - the dispatch frame

/// one local action frame, `{"region": …, "action": …, "value": …}`.
///
/// the wire `webui_dispatch_event` reads: the engine names the region the
/// action fired in and the action's wire identity, and adds the control's
/// value for an input or change (a click carries none). decoding is
/// all-or-nothing — a frame with no action, or with a value that is not a
/// string, is not a dispatch — which is what makes a malformed frame a
/// no-op instead of a guess.
public struct IslandDispatchRequest: Sendable, Equatable {
	/// the region the action fired in; `""` when the mount never named one
	/// (a single-region artifact), so both sides agree without a key.
	public let region: String
	/// the action's wire identity — `family~slot~slot`, the frame an
	/// ``ActionKey`` is built from.
	public let action: String
	/// the control's value for an `input`/`change`, absent for a `click`.
	public let value: String?

	public init(region: String, action: String, value: String?) {
		self.region = region
		self.action = action
		self.value = value
	}

	/// decode the engine's json; `nil` when it is not a dispatch frame.
	public init?(json: String) {
		guard let frame = IslandEnvelopeScanner.dispatch(json) else { return nil }
		self.init(region: frame.region, action: frame.action, value: frame.value)
	}

	/// the frame's json — the same object the engine writes, spelled
	/// deterministically.
	///
	/// the scanner's writer sorts the keys (`action`, `region`, `value`), so
	/// the output is stable across runs and a test can pin it; an absent value
	/// omits the key entirely, which is how a click and an empty-valued input
	/// stay distinguishable. the bytes are the same `JSONValue.serialize()`
	/// produced for this object.
	public var json: String {
		IslandEnvelopeScanner.dispatchJSON(region: region, action: action, value: value)
	}
}

// MARK: - the per-region state table

/// one interactive island's state, keyed by region.
///
/// the artifact holds one of these and both exports read it: the renderer
/// seeds a region from its mount input on first sight and re-paints the state
/// it already had afterwards, and the dispatcher reduces that state and
/// returns the region's new html. `Mutex` is the whole concurrency story —
/// the state is `Sendable`, the table is `Sendable`, and the render call runs
/// outside the lock (a body may be expensive, and it must not re-enter).
public final class InteractiveRegionTable<I: InteractiveIsland>: Sendable {
	/// one region: the input its mount carried, the last measured width, and
	/// the state the reducer has reached.
	///
	/// `revision` counts every write the table makes to the entry: the two
	/// callbacks (`handle`/`renderHost`) snapshot a region, run island code
	/// outside the lock, and commit only while the revision they read is still
	/// the one in the table. a concurrent `dispatch`/`render` that stepped the
	/// same region while the callback was out therefore wins instead of being
	/// clobbered by a stale write-back.
	private struct Region: Sendable {
		var input: I.Input
		var width: Int?
		var state: I.State?
		var revision: UInt64 = 0
	}

	private let regions = Mutex<[String: Region]>([:])

	/// whether the table's own lock is free right now.
	///
	/// the probe the region-mutex tests use to prove an island callback runs
	/// outside the lock: `withLockIfAvailable` returns `nil` when the lock is
	/// held (by this thread or another), so a probe island can check it
	/// synchronously inside its callback without spawning a thread or racing a
	/// timeout. package-only, never consumer API.
	package var isLockAvailable: Bool {
		regions.withLockIfAvailable { _ in true } ?? false
	}

	public init() {}

	/// the region's html for its current state, seeding the state from `input`
	/// the first time the region is seen.
	///
	/// a later render (a resize, a re-mount) keeps the state it already had and
	/// only refreshes the width — that is what makes a resize non-destructive.
	public func render(region: String, input: I.Input, width: Int?) -> String {
		let state = regions.withLock { table -> I.State in
			var entry = table[region] ?? Region(input: input, width: width, state: nil)
			entry.input = input
			entry.width = width
			let seeded = entry.state == nil
			let state = entry.state ?? I.initialState(from: input)
			entry.state = state
			// only a first seed changes the state: a resize/re-mount refreshes
			// the input and width, and must not invalidate a callback that is
			// stepping this region outside the lock.
			if seeded { entry.revision &+= 1 }
			table[region] = entry
			return state
		}
		return I.body(state, width: width).markup.html
	}

	/// apply one action frame to `region` and return its new html.
	///
	/// `nil` — the export's `0` — for an unparseable action id, an action this
	/// island does not model, or a region that never mounted. all three leave
	/// the region's bytes alone, which is the degrade a static island gets.
	public func dispatch(region: String, wireAction: String, value: String?) -> String? {
		guard let key = ActionKey(wireID: wireAction) else { return nil }
		guard let outcome = apply(key: key, value: value, to: region) else { return nil }
		paint(outcome.state)
		return I.body(outcome.state, width: outcome.width).markup.html
	}

	// MARK: - the binary host doors

	/// deliver one `webui_event` frame — a channel and its payload — to this
	/// table.
	///
	/// an `.action` frame is the local-action door in its binary spelling: its
	/// payload names the region, the action's wire identity and the control's
	/// value, and it reduces that one region through exactly the door the json
	/// `dispatch` uses, then writes the region's new html into the frame
	/// buffer.
	///
	/// every other channel is a host event: it is handed to
	/// ``InteractiveIsland/handle(_:state:host:)`` and then
	/// ``InteractiveIsland/render(_:state:host:)`` for every live region, with a
	/// fresh `WasmHostSink` — the event steps each region's own state, and the
	/// render is where the island reaches the host for the state it reached.
	///
	/// returns `1` when the event was consumed — a frame written for an
	/// `.action`, or at least one live region for any other channel — and `0`
	/// for a malformed payload, an action the island does not model, a region
	/// that never mounted, or an empty table. a malformed frame mutates
	/// nothing: the decode happens before the lock is taken.
	public func handle(channel: Int32, pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		guard let eventChannel = EventChannel(rawValue: channel),
		      let event = HostEvent.decode(channel: eventChannel, pointer: pointer, length: length) else {
			return 0
		}
		if case .action(let region, let wireAction, let value) = event {
			guard let key = ActionKey(wireID: wireAction) else { return 0 }
			guard let outcome = apply(key: key, value: value, to: region) else { return 0 }
			paint(outcome.state)
			return writeRegionFrame(I.body(outcome.state, width: outcome.width).markup.html)
		}
		// snapshot every live region under the lock, then run the island's own
		// callbacks outside it: a callback that re-enters the table on another
		// thread must not deadlock against the lock that called it, and an
		// expensive `render` must not hold every other region out.
		let snapshot = regions.withLock { table -> [(name: String, entry: Region)] in
			table.map { (name: $0.key, entry: $0.value) }
		}
		guard !snapshot.isEmpty else { return 0 }
		var host = WasmHostSink()
		var updates: [(name: String, revision: UInt64, state: I.State)] = []
		updates.reserveCapacity(snapshot.count)
		for (name, entry) in snapshot {
			var state = entry.state ?? I.initialState(from: entry.input)
			I.handle(event, state: &state, host: &host)
			I.render(state, host: &host)
			updates.append((name, entry.revision, state))
		}
		// write the stepped states back, but only where the entry is still the
		// revision the snapshot read. a concurrent `dispatch`/`render` that
		// stepped the same region while the callback was out has advanced the
		// revision, so its state stands instead of being clobbered by this
		// stale write-back. the `Mutex` serializes the commit itself, so the
		// compare-and-write is one atomic step.
		regions.withLock { table in
			for update in updates {
				guard var entry = table[update.name], entry.revision == update.revision else { continue }
				entry.state = update.state
				entry.revision &+= 1
				table[update.name] = entry
			}
		}
		return 1
	}

	/// repaint every live region's host side for the frame the engine is
	/// painting: `webui_frame(now_ms)`.
	///
	/// the render pass is the island's own — `render(state, host:)` for each
	/// live region through a fresh `WasmHostSink` — so a canvas island flushes
	/// its display list here and a static one answers nothing. the timestamp is
	/// advisory: the production sink reads the host clock itself
	/// (`now_ms`), so a renderer that wants a frame time asks the sink.
	///
	/// returns `1` when at least one region rendered, `0` for an empty table.
	public func renderHost(nowMilliseconds: Double) -> Int32 {
		_ = nowMilliseconds
		let snapshot = regions.withLock { table -> [(name: String, entry: Region)] in
			table.map { (name: $0.key, entry: $0.value) }
		}
		guard !snapshot.isEmpty else { return 0 }
		var host = WasmHostSink()
		var seeds: [(name: String, revision: UInt64, state: I.State)] = []
		seeds.reserveCapacity(snapshot.count)
		for (name, entry) in snapshot {
			let state = entry.state ?? I.initialState(from: entry.input)
			I.render(state, host: &host)
			seeds.append((name, entry.revision, state))
		}
		// a region that had no state is seeded by this pass. the write-back is
		// revision-guarded: a concurrent `dispatch` that stepped the region
		// while `render` was out advanced the revision, so the stale pre-state
		// never overwrites the stepped one.
		regions.withLock { table in
			for seed in seeds {
				guard var entry = table[seed.name], entry.state == nil,
				      entry.revision == seed.revision else { continue }
				entry.state = seed.state
				entry.revision &+= 1
				table[seed.name] = entry
			}
		}
		return 1
	}

	/// reduce one action into `region` and return the state it reached and the
	/// width it last measured.
	///
	/// the one place a decoded action steps a region, shared by the json
	/// `dispatch` door and the binary `.action` channel so the two spellings of
	/// one action cannot diverge.
	///
	/// the event's component is the region's seeded root identity — the island's
	/// ``InteractiveIsland/handle`` folded with the region key the engine minted
	/// — so a decoder that reads `event.component` sees an id it could also
	/// derive on the page, instead of one constant for every island in the
	/// world.
	private func apply(key: ActionKey, value: String?, to region: String) -> (state: I.State, width: Int?)? {
		// the event is derived, not carried: an input/change is the one case
		// with a value, and a conformer that wants it implements
		// `init?(key:event:)` instead of the slots-only door.
		let event = EventData(
			component: I.handle.componentID(region: region),
			event: value == nil ? .click : .input,
			data: value.map { ["value": JSONValue.string($0)] } ?? [:]
		)
		guard let action = I.Action(key: key, event: event) else { return nil }
		return regions.withLock { table -> (state: I.State, width: Int?)? in
			guard var entry = table[region] else { return nil }
			var state = entry.state ?? I.initialState(from: entry.input)
			I.reduce(&state, action: action)
			entry.state = state
			entry.revision &+= 1
			table[region] = entry
			return (state, entry.width)
		}
	}

	/// paint a region's host side after its reducer stepped.
	///
	/// an action is a state change like any other event, so the artifact's
	/// `render` door runs for it too: a canvas island repaints the frame the
	/// action produced (a fit, a delete, an armed export) without waiting for the
	/// next pointer sample. outside the table's lock, exactly as the binary doors
	/// render.
	private func paint(_ state: I.State) {
		var host = WasmHostSink()
		I.render(state, host: &host)
	}
}

// MARK: - the compute door

extension InteractiveRegionTable where I: WorkerCompute {
	/// run one generic compute request through `I.compute` and answer it in the
	/// module's worker buffer.
	///
	/// the request is the raw bytes the engine handed `webui_worker_exec`; the
	/// answer is the ABI's layout — `u32 little-endian length` followed by the
	/// raw result — and the return value is the buffer's base pointer. the
	/// buffer holds `WorkerOutput.capacity` bytes, so a result longer than
	/// `capacity - 4` is truncated at the buffer's edge and the declared length
	/// is the truncated count: a consumer reads exactly what is there and never
	/// past it.
	public func computeWorker(pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		var request: [UInt8] = []
		if let pointer, length > 0 {
			request = Array(UnsafeRawBufferPointer(start: pointer, count: length))
		}
		return WorkerOutput.store(I.compute(request))
	}
}

/// the module-owned buffer `webui_worker_exec` answers from.
///
/// one buffer per artifact, allocated once: the export returns a pointer into
/// linear memory, the engine reads it before the next call, and a second
/// request overwrites the first by contract. `u32` length first, little-endian
/// because that is how a wasm linear-memory reader loads it.
///
/// `package`, not `private`: the export's answer is this buffer's *address*
/// truncated to the ABI's `Int32`, which is the whole address on wasm32 and a
/// lossy one on a 64-bit host — so a host test can only check the bytes by
/// naming the buffer itself. nothing outside the package can.
package enum WorkerOutput {
	static let capacity = 1 << 18

	package nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(
		byteCount: capacity,
		alignment: 16
	)

	/// `u32 little-endian length` + the payload (truncated at the buffer's
	/// edge); returns the buffer's base pointer.
	static func store(_ bytes: [UInt8]) -> Int32 {
		let count = min(bytes.count, capacity - 4)
		buffer.storeBytes(of: UInt8(truncatingIfNeeded: count), toByteOffset: 0, as: UInt8.self)
		buffer.storeBytes(of: UInt8(truncatingIfNeeded: count >> 8), toByteOffset: 1, as: UInt8.self)
		buffer.storeBytes(of: UInt8(truncatingIfNeeded: count >> 16), toByteOffset: 2, as: UInt8.self)
		buffer.storeBytes(of: UInt8(truncatingIfNeeded: count >> 24), toByteOffset: 3, as: UInt8.self)
		if count > 0 {
			bytes.withUnsafeBytes { raw in
				guard let base = raw.baseAddress else { return }
				buffer.advanced(by: 4).copyMemory(from: base, byteCount: count)
			}
		}
		return Int32(truncatingIfNeeded: Int(bitPattern: buffer))
	}
}

/// write a region's html into the module's frame buffer and return its base
/// pointer.
///
/// the host build has no frame buffer (the exports only exist on wasm32-wasi),
/// so the bytes are dropped and the door reports `0` — the same degrade an
/// uninstalled export gets.
private func writeRegionFrame(_ html: String) -> Int32 {
	#if os(WASI)
	return Int32(truncatingIfNeeded: IslandEntry.writeFrame(html))
	#else
	_ = html
	return 0
	#endif
}

#if os(WASI)
/// the mount envelope's region id, or `""` when it names none.
///
/// internal rather than file-private: the typed entry doors
/// (`TypedIslandEntry`) seed their region identity from the same key, so the
/// two spellings of "which region is this" cannot diverge.
func islandRegion(_ argsJSON: String) -> String {
	IslandEnvelopeScanner.region(argsJSON)
}

private let frameCapacity = 1 << 18
private let inputCapacity = 1 << 16

// MARK: - the five standard exports

@_expose(wasm, "webui_input_ptr")
func webuiInputPtr() -> Int {
	IslandEntry.inputPointer
}

@_expose(wasm, "webui_frame_ptr")
func webuiFramePtr() -> Int {
	IslandEntry.framePointer
}

@_expose(wasm, "webui_frame_len")
func webuiFrameLen() -> Int {
	IslandEntry.frameLength
}

@_expose(wasm, "webui_render_region")
func webuiRenderRegion(_ ptr: UnsafeRawPointer?, _ len: Int) -> Int {
	guard let ptr, len > 0 else { return 0 }
	#if WEBUI_BUNDLE
	// a bundle routes on the whole envelope: the member name (and the region)
	// rides beside `args`, so the raw envelope reaches the bundle renderer
	// before the single-island unwrap below would drop it. an unknown name
	// answers `0`, which the engine reads as an unmapped region.
	if let bundleRender = IslandEntry.bundleRender {
		guard let html = bundleRender(IslandEntry.decode(ptr, len)) else { return 0 }
		return IslandEntry.writeFrame(html)
	}
	#endif
	guard let render = IslandEntry.render else { return 0 }
	let json = IslandEntry.decode(ptr, len)
	// the mount envelope is `{name, args, region}` — unwrap the args payload the
	// same way the validate product always has.
	//
	// an *interactive* island needs the envelope's `region` too: the engine keys
	// a region's state by the id it minted, and that id rides beside `args`,
	// not inside it. folding it into the payload the renderer sees is what makes
	// the first render seed the same key `webui_dispatch_event` later reduces. a
	// static island never reads it, and gets the args object untouched — the
	// typed frame's bytes do not move. the known-key scanner does the unwrap and
	// the region splice without building a `JSONValue` tree.
	let argsJSON = IslandEnvelopeScanner.renderArgs(json, interactive: IslandEntry.dispatch != nil)
	return IslandEntry.writeFrame(render(argsJSON))
}

/// the local action dispatch: `{region, action, value}` in, the region's new
/// html frame out.
///
/// unconditional in the wire set — a static island installs no `dispatch`, and
/// this returns `0` so the engine leaves the region alone.
@_expose(wasm, "webui_dispatch_event")
func webuiDispatchEvent(_ ptr: UnsafeRawPointer?, _ len: Int) -> Int {
	guard let ptr, len > 0 else { return 0 }
	guard let dispatch = IslandEntry.dispatch else { return 0 }
	let json = IslandEntry.decode(ptr, len)
	guard let request = IslandDispatchRequest(json: json) else { return 0 }
	guard let html = dispatch(request.region, request.action, request.value) else { return 0 }
	return IslandEntry.writeFrame(html)
}

#if WEBUI_BUNDLE
/// the bundle's introspection payload: member names, resize flags and grants
/// as `{"schema":1,"islands":[…]}` written into the frame buffer; returns the
/// frame's base pointer, and `webui_frame_len` gives the length.
///
/// compiled only when the island plugin defines `WEBUI_BUNDLE` for a bundle
/// product — a single-island artifact never exports it.
@_expose(wasm, "webui_bundle_info")
func webuiBundleInfo() -> Int {
	IslandEntry.writeFrame(BundleRegistry.infoJSON)
}
#endif

private enum FrameBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: frameCapacity, alignment: 16)
	nonisolated(unsafe) static var length = 0
}

private enum InputBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: inputCapacity, alignment: 16)
}
#endif
