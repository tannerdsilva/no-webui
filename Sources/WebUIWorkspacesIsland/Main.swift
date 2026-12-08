import WebUICanvas
import WebUIClientRuntime
import WebUIWire
import WebUIWorkspaces

// the sheetslite wasm product (d14).
//
// the artifact is a workspace island: it renders the region once through
// `webui_render_region`, then every pointer/wheel/resize frame arrives on the
// client ABI's binary `webui_event` door. the display list leaves through
// `webui_gfx.canvas_flush`, exactly as canvalite's does.
//
// two product doors ride beside the canonical wire:
//
//   webui_sheet_call    json request → json response; the page's clipboard,
//                       scroll and stats calls, and the worker's cascade job.
//   webui_worker_result the engine's worker host delivers one completed job
//                       here; the session installs the values and repaints.
//
// the grants are `.graphics` (the canvas) and `.worker` (the single lazy
// worker). the plugin audits the artifact's imports against exactly those two.

@main
struct WebUIWorkspacesIsland {
	static func main() {
		#if os(WASI)
		SheetRuntime.install()
		#endif
	}
}

// MARK: - the capability grant

/// the host doors this product declares. the island plugin parses this
/// option-set literal from the product's own sources and fails the build when
/// the artifact imports anything the grant does not cover — and when the grant
/// covers a door the artifact does not import.
enum SheetCapabilities {
	static var capabilities: ClientCapabilities { [.graphics, .worker] }
}

// MARK: - SheetRuntime

/// the wasm-side singleton behind the exports.
///
/// wasm32-wasi is single-threaded, so a plain global is the whole concurrency
/// story; the host build never reaches the install path.
enum SheetRuntime {
	/// the one sheet.
	nonisolated(unsafe) static var session = SheetSession(rows: SheetsLite.rows, columns: SheetsLite.columns)
	/// whether the mount input has seeded the document.
	nonisolated(unsafe) static var seeded = false
	/// whether the demo cascade has been requested once.
	nonisolated(unsafe) static var cascadeRequested = false
	/// the response buffer the js door reads: `u32 length` then utf-8 bytes.
	nonisolated(unsafe) static let responseBuffer = UnsafeMutableRawPointer.allocate(byteCount: 1 << 19, alignment: 16)

	#if os(WASI)
	/// install the renderer, the binary event door and the two product doors.
	static func install() {
		ClientABI.install()
		IslandEntry.render = { argsJSON in
			renderRegion(argsJSON)
		}
		ClientABI.eventHook = { _, pointer, length in
			handleEvent(pointer, length)
		}
	}

	/// the region render: seed from the mount input and return the chrome.
	///
	/// no frame is painted here: the canvas is not measured until the client
	/// attaches, and a frame at a zero viewport would draw nothing. the attach
	/// frame is the first paint.
	private static func renderRegion(_ argsJSON: String) -> String {
		let mount = mountArguments(argsJSON)
		let config = SheetsLiteConfig.decode(mount.input)
		if !seeded {
			session = SheetSession(rows: config.rows, columns: config.columns)
			session.accessibilityLabel = "SheetsLite spreadsheet"
			SheetsLite.seed(&session.model)
			session.stats.seedRuns += 1
			seeded = true
		}
		return SheetsLite.body(mount.input, width: mount.width).markup.html
	}

	/// one binary input frame from the gfx shim.
	private static func handleEvent(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
		guard let pointer, length > 0 else { return 0 }
		let bytes = UnsafeRawBufferPointer(start: pointer, count: length)
		guard let frame = CanvaInputFrame.decode(bytes) else { return 0 }
		let wasAttached = frame.op == .attach || frame.op == .resize
		guard session.handle(frame: frame) else { return 0 }
		if wasAttached, !cascadeRequested {
			cascadeRequested = true
			_ = session.handleCall("{\"op\":\"cascade\",\"count\":10000,\"seed\":1000}")
		}
		return 1
	}

	/// decode `{"input": …, "width": …, "region": …}`.
	private static func mountArguments(_ argsJSON: String) -> (input: String, width: Int?) {
		guard let root = try? JSONValue.parse(argsJSON), case .object(let object) = root else {
			return ("", nil)
		}
		var input = ""
		if case .string(let value)? = object["input"] { input = value }
		var width: Int?
		if case .number(let number)? = object["width"] { width = Int(number) }
		else if case .string(let text)? = object["width"] { width = Int(text) }
		return (input, width)
	}

	/// run one json request through the session and copy the response — json,
	/// then the raw little-endian f64 tail when the request produced one —
	/// into the door buffer.
	static func call(_ request: String) -> Int {
		let response = session.handleCall(request)
		return write(response, tail: session.outboundTail)
	}

	/// copy `text` into ``responseBuffer`` as `u32 jsonLength` + utf-8 + the
	/// f64 tail and return the pointer. the buffer is static, so the js caller
	/// reads it before the next call without a free.
	static func write(_ text: String, tail: [Double] = []) -> Int {
		let utf8 = Array(text.utf8)
		let capacity = 1 << 19
		let headerCount = min(utf8.count, capacity - 4)
		var length = UInt32(headerCount).littleEndian
		withUnsafeBytes(of: &length) { raw in
			responseBuffer.copyMemory(from: raw.baseAddress!, byteCount: 4)
		}
		if headerCount > 0 {
			utf8.withUnsafeBytes { raw in
				responseBuffer.advanced(by: 4).copyMemory(from: raw.baseAddress!, byteCount: headerCount)
			}
		}
		var offset = 4 + headerCount
		for value in tail where offset + 8 <= capacity {
			var bits = value.bitPattern.littleEndian
			withUnsafeBytes(of: &bits) { raw in
				responseBuffer.advanced(by: offset).copyMemory(from: raw.baseAddress!, byteCount: 8)
			}
			offset += 8
		}
		return Int(bitPattern: responseBuffer)
	}
	#endif
}

// MARK: - the product doors

/// `webui_sheet_call(ptr, len)` — one json request in, `u32 length` + utf-8
/// response out at the returned pointer.
///
/// the door is synchronous and single-threaded: the session is the module's
/// own value, and a request that posts a worker job returns immediately rather
/// than waiting for the worker. that is what keeps the main thread's scroll
/// budget intact while a cascade runs.
@_expose(wasm, "webui_sheet_call")
func webuiSheetCall(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int {
	guard let pointer, length > 0 else { return 0 }
	let request = String(decoding: UnsafeRawBufferPointer(start: pointer, count: length), as: UTF8.self)
	#if os(WASI)
	return SheetRuntime.call(request)
	#else
	_ = request
	return 0
	#endif
}

/// `webui_worker_result(ptr, len)` — one completed worker job.
///
/// the engine's worker host allocates the result envelope in this module's
/// memory and calls this door. `1` means the session applied the result and
/// repainted; `0` means the envelope was not for this sheet.
@_expose(wasm, "webui_worker_pump")
func webuiWorkerPump() -> Int32 {
	#if os(WASI)
	return SheetRuntime.session.pumpWorkerResult() ? 1 : 0
	#else
	return 0
	#endif
}

@_expose(wasm, "webui_worker_result")
func webuiWorkerResult(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
	guard let pointer, length >= 4 else { return 0 }
	let headerLength = Int(pointer.loadUnaligned(as: UInt32.self))
	guard headerLength > 0, 4 + headerLength <= length else { return 0 }
	let header = String(decoding: UnsafeRawBufferPointer(start: pointer.advanced(by: 4), count: headerLength), as: UTF8.self)
	var values: [Double] = []
	let tailBytes = length - 4 - headerLength
	if tailBytes >= 8 {
		values.reserveCapacity(tailBytes / 8)
		var offset = 4 + headerLength
		while offset + 8 <= length {
			let bits = UInt64(littleEndian: pointer.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
			values.append(Double(bitPattern: bits))
			offset += 8
		}
	}
	#if os(WASI)
	return SheetRuntime.session.handleWorkerResult(header, values: values) ? 1 : 0
	#else
	_ = header
	_ = values
	return 0
	#endif
}
