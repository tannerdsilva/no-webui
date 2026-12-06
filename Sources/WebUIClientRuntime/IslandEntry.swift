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
	public static func run<I: InteractiveIsland>(_ type: I.Type) where I.Input == String {
		#if os(WASI)
		#if WEBUI_CLIENT_ABI
		if !I.capabilities.isEmpty { ClientABI.install() }
		#endif
		let regions = InteractiveRegionTable<I>()
		render = { argsJSON in
			let mount = islandStringMount(argsJSON)
			let width = I.resizes ? mount.width : nil
			return regions.render(region: mount.region, input: mount.input, width: width)
		}
		dispatch = { region, action, value in
			regions.dispatch(region: region, wireAction: action, value: value)
		}
		#else
		_ = type
		#endif
	}

	/// install this island as the artifact's renderer and local dispatch — an
	/// interactive typed island. the frame is the whole input, as it is for a
	/// static typed island.
	public static func run<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) where I.Input == P {
		#if os(WASI)
		#if WEBUI_CLIENT_ABI
		if !I.capabilities.isEmpty { ClientABI.install() }
		#endif
		let regions = InteractiveRegionTable<I>()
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
		#else
		_ = type
		#endif
	}

	#if os(WASI)
	/// decode a string island's mount args: `{"input": …, "width": …, "region": …}`.
	///
	/// malformed json falls back to an empty input, no width and the default
	/// region — the same degrade the 4.x string products hand-rolled in their
	/// render hooks (`WidthProbeIsland.render(argsJSON:)` is the reference). a
	/// width that arrives as a quoted number is accepted too: the engine writes
	/// a number, but a hand-rolled args attribute need not.
	private static func islandStringMount(_ argsJSON: String) -> (input: String, width: Int?, region: String) {
		guard let root = try? JSONValue.parse(argsJSON),
		      case .object(let dict) = root else {
			return ("", nil, "")
		}
		var input = ""
		if case .string(let value)? = dict["input"] { input = value }
		var width: Int?
		if case .number(let number)? = dict["width"] {
			width = Int(number)
		} else if case .string(let text)? = dict["width"] {
			width = Int(text)
		}
		return (input, width, islandRegion(in: dict))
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
		guard let root = try? JSONValue.parse(json),
		      case .object(let object) = root,
		      case .string(let action)? = object["action"],
		      !action.isEmpty else {
			return nil
		}
		var region = ""
		if case .string(let id)? = object["region"] { region = id }
		var value: String?
		if let raw = object["value"] {
			guard case .string(let text) = raw else { return nil }
			value = text
		}
		self.init(region: region, action: action, value: value)
	}

	/// the frame's json — the same object the engine writes, spelled
	/// deterministically.
	///
	/// `JSONValue` sorts its object keys, so the output is stable across runs
	/// and a test can pin it; an absent value omits the key entirely, which is
	/// how a click and an empty-valued input stay distinguishable.
	public var json: String {
		var object: [String: JSONValue] = ["action": .string(action)]
		if !region.isEmpty { object["region"] = .string(region) }
		if let value { object["value"] = .string(value) }
		return JSONValue.object(object).serialize()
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
	private struct Region: Sendable {
		var input: I.Input
		var width: Int?
		var state: I.State?
	}

	private let regions = Mutex<[String: Region]>([:])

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
			let state = entry.state ?? I.initialState(from: input)
			entry.state = state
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
		// the event is derived, not carried: an input/change is the one case
		// with a value, and a conformer that wants it implements
		// `init?(key:event:)` instead of the slots-only door.
		let event = EventData(
			component: ComponentID("island"),
			event: value == nil ? .click : .input,
			data: value.map { ["value": JSONValue.string($0)] } ?? [:]
		)
		guard let action = I.Action(key: key, event: event) else { return nil }
		let outcome = regions.withLock { table -> (state: I.State, width: Int?)? in
			guard var entry = table[region] else { return nil }
			var state = entry.state ?? I.initialState(from: entry.input)
			I.reduce(&state, action: action)
			entry.state = state
			table[region] = entry
			return (state, entry.width)
		}
		guard let outcome else { return nil }
		return I.body(outcome.state, width: outcome.width).markup.html
	}
}

#if os(WASI)
/// the mount envelope's region id, or `""` when it names none.
private func islandRegion(_ argsJSON: String) -> String {
	guard let root = try? JSONValue.parse(argsJSON),
	      case .object(let dict) = root else {
		return ""
	}
	return islandRegion(in: dict)
}

/// the region id out of an already-parsed mount object.
private func islandRegion(in object: [String: JSONValue]) -> String {
	if case .string(let id)? = object["region"] { return id }
	return ""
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
	// typed frame's bytes do not move.
	let argsJSON: String
	if let root = try? JSONValue.parse(json),
	   case .object(let dict) = root,
	   let argsValue = dict["args"] {
		if IslandEntry.dispatch != nil,
		   case .object(var args) = argsValue,
		   case .string(let region)? = dict["region"] {
			args["region"] = .string(region)
			argsJSON = JSONValue.object(args).serialize()
		} else {
			argsJSON = argsValue.serialize()
		}
	} else {
		argsJSON = json
	}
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

private enum FrameBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: frameCapacity, alignment: 16)
	nonisolated(unsafe) static var length = 0
}

private enum InputBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: inputCapacity, alignment: 16)
}
#endif
