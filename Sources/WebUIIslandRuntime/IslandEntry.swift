// MARK: - the shared wasi entry harness
//
// every island artifact exposes the same four entry points: a writable input
// buffer, a writable output frame, the frame's length, and the region render
// call. this file holds them once, in the zero-dep island core, so a product's
// entry is an assignment plus its own extra exports — not ~120 lines of
// copied wasi boilerplate.
//
// the exports only exist on wasm32-wasi; `IslandEntry.run` exists everywhere,
// and on a host build it is a no-op. that is what lets a product's `main` be
// one unconditional line: the conditional lives here, once, instead of at
// every call site.

@_exported import WebUIIslandWire
import WebUISharedCore

/// the shared wasi entry harness behind every capability island artifact.
///
/// a product installs its renderer (on wasm32-wasi) from its `main` with one
/// call to ``run(_:)``, and the four standard exports route through it. the
/// render closure receives the mount envelope's `args` payload as json — the
/// `{name, args}` wrapper is already unwrapped.
public enum IslandEntry {
	#if os(WASI)
	/// the product's region renderer. `nil` until the product's `main` runs;
	/// the export then reports an empty frame and the engine keeps the
	/// server-rendered fallback.
	nonisolated(unsafe) public static var render: ((String) -> String)?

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

	#if os(WASI)
	/// decode a string island's mount args: `{"input": …, "width": …}`.
	///
	/// malformed json falls back to an empty input and no width — the same
	/// degrade the 4.x string products hand-rolled in their render hooks
	/// (`WidthProbeIsland.render(argsJSON:)` is the reference). a width that
	/// arrives as a quoted number is accepted too: the engine writes a number,
	/// but a hand-rolled args attribute need not.
	private static func islandStringMount(_ argsJSON: String) -> (input: String, width: Int?) {
		guard let root = try? JSONValue.parse(argsJSON),
		      case .object(let dict) = root else {
			return ("", nil)
		}
		var input = ""
		if case .string(let value)? = dict["input"] { input = value }
		var width: Int?
		if case .number(let number)? = dict["width"] {
			width = Int(number)
		} else if case .string(let text)? = dict["width"] {
			width = Int(text)
		}
		return (input, width)
	}
	#endif
}

#if os(WASI)
private let frameCapacity = 1 << 18
private let inputCapacity = 1 << 16

// MARK: - the four standard exports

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
	// the mount envelope is `{name, args}` — unwrap the args payload the same
	// way the validate product always has.
	let argsJSON: String
	if let root = try? JSONValue.parse(json),
	   case .object(let dict) = root,
	   let argsValue = dict["args"] {
		argsJSON = argsValue.serialize()
	} else {
		argsJSON = json
	}
	return IslandEntry.writeFrame(render(argsJSON))
}

private enum FrameBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: frameCapacity, alignment: 16)
	nonisolated(unsafe) static var length = 0
}

private enum InputBuffer {
	nonisolated(unsafe) static let buffer = UnsafeMutableRawPointer.allocate(byteCount: inputCapacity, alignment: 16)
}
#endif
