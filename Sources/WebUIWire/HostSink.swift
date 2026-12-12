// MARK: - the host sink
//
// the module's side of the 28-call HostABI, as one value it is handed instead
// of reaching for a facade directly. an island's `handle(_:state:host:)` and
// `render(_:state:host:)` take `some HostSink`; the production sink forwards to
// the `WebUICore`/`WebUIGraphics`/`WebUIHostInput`/`WebUILink`/`WebUIWorker`
// facades, and a test sink records what the island asked the host to do. the
// island never names a wasm import, so its logic compiles and runs on the host.
//
// the protocol mirrors the facades 1:1 — one requirement per hostcall, in the
// catalog's order — and every requirement has a no-op default in the extension
// below, so a conformer overrides only the doors it uses. that is what makes a
// `RecordingHost` a dozen lines instead of twenty-eight, and what lets a kernel
// keep an untouched door inert without a second protocol.
//
// every requirement is `mutating`: the recording sink appends to its call log,
// and the island's own signature already passes the sink `inout`. a stateless
// conformer satisfies a mutating requirement with a plain method, so
// `WasmHostSink` costs nothing for the shape.
//
// the three `-1`/`0` answers a facade gives on a host build (no document, no
// canvas, no worker) are passed through unchanged: the sink is a door, not a
// policy.

// MARK: - the protocol

/// the host doors an island reaches through, one requirement per hostcall.
public protocol HostSink {
	/// `webui_core.now_ms` — the host's monotonic clock in milliseconds.
	mutating func nowMilliseconds() -> Double
	/// `webui_core.request_frame` — ask for one coalesced animation frame.
	mutating func requestFrame()
	/// `webui_core.timer_set` — arm `slot` to fire after `milliseconds`.
	mutating func setTimer(slot: Int32, milliseconds: Int32)
	/// `webui_core.timer_cancel` — cancel an armed slot.
	mutating func cancelTimer(slot: Int32)
	/// `webui_core.handle_release` — drop one host slot.
	mutating func releaseHandle(kind: BrowserHandle.Kind, id: UInt32)
	/// `webui_core.dom_apply` — apply one binary DOM op payload.
	mutating func applyDOMOps(_ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_core.dom_measure` — measure an element into four little-endian
	/// `f32`s (`x`, `y`, `width`, `height`).
	mutating func measureDOMRect(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32
	/// `webui_core.dom_focus` — focus the element the payload names.
	mutating func focusDOM(_ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_gfx.surface_flush` — hand the host one display list.
	mutating func flushSurface(_ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_gfx.a11y_flush` — hand the host the accessibility mirror.
	mutating func flushAccessibility(_ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_gfx.image_decode` — decode an image, answered on `imageReply`.
	mutating func decodeImage(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_gfx.font_measure` — measure text into three little-endian
	/// `f32`s (`width`, `ascent`, `descent`).
	mutating func measureFont(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32
	/// `webui_gfx.surface_export` — export the surface as `kind` at `width` ×
	/// `height`, answered on `fileReply`.
	mutating func exportSurface(request: UInt32, kind: Int32, width: Int32, height: Int32) -> Int32
	/// `webui_input.ime_set_rect` — place the hidden IME element at the caret.
	mutating func setIMERect(x: Float, y: Float, width: Float, height: Float)
	/// `webui_input.ime_focus` — focus or blur the IME element.
	mutating func focusIME(_ focused: Bool)
	/// `webui_input.clipboard_write` — write one mime's payload.
	mutating func writeClipboard(
		mime: UnsafeRawPointer?,
		mimeLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32
	/// `webui_input.clipboard_read` — read one mime, answered on `clipboard`.
	mutating func readClipboard(request: UInt32, mime: UnsafeRawPointer?, mimeLength: Int) -> Int32
	/// `webui_input.keymap_register` — register chords that `preventDefault()`.
	mutating func registerKeymap(_ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_input.file_open` — open the picker, answered on `fileReply`.
	mutating func openFile(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_input.file_save` — save `name` with a payload.
	mutating func saveFile(
		name: UnsafeRawPointer?,
		nameLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32
	/// `webui_link.link_join` — join a room as `peer`.
	mutating func joinLink(room: UnsafeRawPointer?, roomLength: Int, peer: Int32) -> Int32
	/// `webui_link.link_send` — send one opaque frame on a lane.
	mutating func sendLink(lane: Int32, kind: Int32, flags: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_link.log_append` — coalesce one record into the durable log.
	mutating func appendLog(request: UInt32, origin: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_link.log_replay` — replay the log, answered on `logReplay`.
	mutating func replayLog(request: UInt32) -> Int32
	/// `webui_link.blob_put` — store bytes under an id, answered on `blobReply`.
	mutating func putBlob(
		request: UInt32,
		id: UnsafeRawPointer?,
		idLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32
	/// `webui_link.blob_get` — read a blob, answered on `blobReply`.
	mutating func getBlob(request: UInt32, id: UnsafeRawPointer?, idLength: Int) -> Int32
	/// `webui_worker.worker_call` — post one opaque request, answered on
	/// `workerReply`.
	mutating func callWorker(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32
	/// `webui_worker.worker_cancel` — cancel an unanswered request.
	mutating func cancelWorker(request: UInt32) -> Int32
}

// MARK: - the defaults

/// every door is inert unless a conformer overrides it.
///
/// the answers are the facades' own host-build answers (`0` / no-op), so an
/// island written against the defaults behaves on the host exactly as it does
/// inside an artifact whose host has not installed the door yet.
public extension HostSink {
	mutating func nowMilliseconds() -> Double { 0 }
	mutating func requestFrame() {}
	mutating func setTimer(slot: Int32, milliseconds: Int32) {}
	mutating func cancelTimer(slot: Int32) {}
	mutating func releaseHandle(kind: BrowserHandle.Kind, id: UInt32) {}
	mutating func applyDOMOps(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func measureDOMRect(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 { 0 }
	mutating func focusDOM(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func flushSurface(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func flushAccessibility(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func decodeImage(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func measureFont(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 { 0 }
	mutating func exportSurface(request: UInt32, kind: Int32, width: Int32, height: Int32) -> Int32 { 0 }
	mutating func setIMERect(x: Float, y: Float, width: Float, height: Float) {}
	mutating func focusIME(_ focused: Bool) {}
	mutating func writeClipboard(
		mime: UnsafeRawPointer?,
		mimeLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 { 0 }
	mutating func readClipboard(request: UInt32, mime: UnsafeRawPointer?, mimeLength: Int) -> Int32 { 0 }
	mutating func registerKeymap(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func openFile(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func saveFile(
		name: UnsafeRawPointer?,
		nameLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 { 0 }
	mutating func joinLink(room: UnsafeRawPointer?, roomLength: Int, peer: Int32) -> Int32 { 0 }
	mutating func sendLink(lane: Int32, kind: Int32, flags: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func appendLog(request: UInt32, origin: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func replayLog(request: UInt32) -> Int32 { 0 }
	mutating func putBlob(
		request: UInt32,
		id: UnsafeRawPointer?,
		idLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 { 0 }
	mutating func getBlob(request: UInt32, id: UnsafeRawPointer?, idLength: Int) -> Int32 { 0 }
	mutating func callWorker(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 { 0 }
	mutating func cancelWorker(request: UInt32) -> Int32 { 0 }
}

// MARK: - the production sink

/// the sink an island gets inside its artifact: a pass-through to the five
/// facade enums, and nothing else.
///
/// a facade already carries the `#if os(WASI)` split, so this type compiles
/// unchanged on the host, where every door answers its documented stub. the
/// flush and clipboard/file/link doors whose facades return `Void` report `0`:
/// the host's reply, when there is one, arrives on its event channel, not
/// through the call's return value.
public struct WasmHostSink: HostSink {
	public init() {}

	public func nowMilliseconds() -> Double {
		WebUICore.nowMilliseconds()
	}

	public func requestFrame() {
		WebUICore.requestFrame()
	}

	public func setTimer(slot: Int32, milliseconds: Int32) {
		WebUICore.timerSet(slot: slot, milliseconds: milliseconds)
	}

	public func cancelTimer(slot: Int32) {
		WebUICore.timerCancel(slot: slot)
	}

	public func releaseHandle(kind: BrowserHandle.Kind, id: UInt32) {
		WebUICore.releaseHandle(Int32(kind.rawValue), id: Int32(bitPattern: id))
	}

	public func applyDOMOps(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUICore.applyDOMOperation(pointer, length: length)
	}

	public func measureDOMRect(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		WebUICore.measureDOMElement(pointer, length: length, into: output)
	}

	public func focusDOM(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUICore.focusDOMElement(pointer, length: length)
	}

	public func flushSurface(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIGraphics.flushCanvas(pointer, length: length)
		return 0
	}

	public func flushAccessibility(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIGraphics.flushAccessibility(pointer, length: length)
		return 0
	}

	public func decodeImage(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIGraphics.decodeImage(request: Int32(bitPattern: request), pointer, length: length)
	}

	public func measureFont(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		WebUIGraphics.measureFont(pointer, length: length, into: output)
	}

	public func exportSurface(request: UInt32, kind: Int32, width: Int32, height: Int32) -> Int32 {
		WebUIGraphics.exportSurface(
			request: Int32(bitPattern: request),
			kind: kind,
			width: width,
			height: height
		)
	}

	public func setIMERect(x: Float, y: Float, width: Float, height: Float) {
		WebUIHostInput.setIMERect(x: x, y: y, width: width, height: height)
	}

	public func focusIME(_ focused: Bool) {
		WebUIHostInput.focusIME(focused ? 1 : 0)
	}

	public func writeClipboard(
		mime: UnsafeRawPointer?,
		mimeLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		WebUIHostInput.writeClipboard(mime: mime, mimeLength: mimeLength, pointer, length: length)
		return 0
	}

	public func readClipboard(request: UInt32, mime: UnsafeRawPointer?, mimeLength: Int) -> Int32 {
		WebUIHostInput.readClipboard(
			request: Int32(bitPattern: request),
			mime: mime,
			mimeLength: mimeLength
		)
		return 0
	}

	public func registerKeymap(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIHostInput.registerKeymap(pointer, length: length)
	}

	public func openFile(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIHostInput.openFile(request: Int32(bitPattern: request), pointer, length: length)
		return 0
	}

	public func saveFile(
		name: UnsafeRawPointer?,
		nameLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		WebUIHostInput.saveFile(name: name, nameLength: nameLength, pointer, length: length)
		return 0
	}

	public func joinLink(room: UnsafeRawPointer?, roomLength: Int, peer: Int32) -> Int32 {
		WebUILink.join(room, length: roomLength, peer: peer)
		return 0
	}

	public func sendLink(
		lane: Int32,
		kind: Int32,
		flags: Int32,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		WebUILink.send(lane: lane, kind: kind, flags: flags, pointer, length: length)
		return 0
	}

	public func appendLog(request: UInt32, origin: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUILink.appendLog(
			request: Int32(bitPattern: request),
			origin: origin,
			pointer,
			length: length
		)
		return 0
	}

	public func replayLog(request: UInt32) -> Int32 {
		WebUILink.replayLog(request: Int32(bitPattern: request))
		return 0
	}

	public func putBlob(
		request: UInt32,
		id: UnsafeRawPointer?,
		idLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		WebUILink.putBlob(
			request: Int32(bitPattern: request),
			id: id,
			idLength: idLength,
			pointer,
			length: length
		)
		return 0
	}

	public func getBlob(request: UInt32, id: UnsafeRawPointer?, idLength: Int) -> Int32 {
		WebUILink.getBlob(request: Int32(bitPattern: request), id: id, idLength: idLength)
		return 0
	}

	public func callWorker(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		WebUIWorker.call(request: Int32(bitPattern: request), pointer, length: length)
	}

	public func cancelWorker(request: UInt32) -> Int32 {
		WebUIWorker.cancel(request: Int32(bitPattern: request))
		return 0
	}
}

// MARK: - the recording sink

/// a sink that writes every call down instead of making it.
///
/// the test half of ``HostSink``: an island's `render` is otherwise invisible on
/// the host (it draws through a facade that is a no-op there), so a rig asserts
/// on the calls it *would* have made. every byte payload is copied out of the
/// pointer at call time — the record has to outlive the wasm memory it was read
/// from, because a record that borrowed it would dangle the moment the host
/// wrote the next frame.
public struct RecordingHost: HostSink, Sendable {
	/// one recorded call: the requirement's name and what it carried.
	public struct RecordedCall: Sendable, Equatable {
		/// the payload a call carried, in the one shape that fits it.
		///
		/// a call with bytes records them; a call with numbers records them; a
		/// rect-taking call records the rect; a call with neither records
		/// nothing. a call that takes both bytes and numbers records the bytes
		/// (the payload is what a caller asserts on; the numbers ride the
		/// call's name and are covered by the island's own tests).
		public enum Detail: Sendable, Equatable {
			case none
			case bytes([UInt8])
			case scalars([Double])
			case rect(Float, Float, Float, Float)
		}

		/// the ``HostSink`` requirement that was called, spelled as declared.
		public let name: String
		/// what the call carried.
		public let detail: Detail

		public init(name: String, detail: Detail) {
			self.name = name
			self.detail = detail
		}
	}

	/// every call, in order.
	public private(set) var calls: [RecordedCall]

	public init() {
		self.calls = []
	}

	public mutating func nowMilliseconds() -> Double {
		record("nowMilliseconds")
		return 0
	}

	public mutating func requestFrame() {
		record("requestFrame")
	}

	public mutating func setTimer(slot: Int32, milliseconds: Int32) {
		record("setTimer", .scalars([Double(slot), Double(milliseconds)]))
	}

	public mutating func cancelTimer(slot: Int32) {
		record("cancelTimer", .scalars([Double(slot)]))
	}

	public mutating func releaseHandle(kind: BrowserHandle.Kind, id: UInt32) {
		record("releaseHandle", .scalars([Double(kind.rawValue), Double(id)]))
	}

	public mutating func applyDOMOps(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("applyDOMOps", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func measureDOMRect(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		record("measureDOMRect", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func focusDOM(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("focusDOM", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func flushSurface(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("flushSurface", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func flushAccessibility(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("flushAccessibility", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func decodeImage(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("decodeImage", Self.payload(pointer, length, [Double(request)]))
		return 0
	}

	public mutating func measureFont(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		record("measureFont", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func exportSurface(request: UInt32, kind: Int32, width: Int32, height: Int32) -> Int32 {
		record("exportSurface", .scalars([Double(request), Double(kind), Double(width), Double(height)]))
		return 0
	}

	public mutating func setIMERect(x: Float, y: Float, width: Float, height: Float) {
		record("setIMERect", .rect(x, y, width, height))
	}

	public mutating func focusIME(_ focused: Bool) {
		record("focusIME", .scalars([focused ? 1 : 0]))
	}

	public mutating func writeClipboard(
		mime: UnsafeRawPointer?,
		mimeLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		var detail = Self.byteDetail(pointer, length)
		if case .none = detail { detail = Self.byteDetail(mime, mimeLength) }
		record("writeClipboard", detail)
		return 0
	}

	public mutating func readClipboard(request: UInt32, mime: UnsafeRawPointer?, mimeLength: Int) -> Int32 {
		var detail = Self.byteDetail(mime, mimeLength)
		if case .none = detail { detail = .scalars([Double(request)]) }
		record("readClipboard", detail)
		return 0
	}

	public mutating func registerKeymap(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("registerKeymap", Self.byteDetail(pointer, length))
		return 0
	}

	public mutating func openFile(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("openFile", Self.payload(pointer, length, [Double(request)]))
		return 0
	}

	public mutating func saveFile(
		name: UnsafeRawPointer?,
		nameLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		var detail = Self.byteDetail(pointer, length)
		if case .none = detail { detail = Self.byteDetail(name, nameLength) }
		record("saveFile", detail)
		return 0
	}

	public mutating func joinLink(room: UnsafeRawPointer?, roomLength: Int, peer: Int32) -> Int32 {
		record("joinLink", Self.payload(room, roomLength, [Double(peer)]))
		return 0
	}

	public mutating func sendLink(
		lane: Int32,
		kind: Int32,
		flags: Int32,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		record("sendLink", Self.payload(pointer, length, [Double(lane), Double(kind), Double(flags)]))
		return 0
	}

	public mutating func appendLog(request: UInt32, origin: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("appendLog", Self.payload(pointer, length, [Double(request), Double(origin)]))
		return 0
	}

	public mutating func replayLog(request: UInt32) -> Int32 {
		record("replayLog", .scalars([Double(request)]))
		return 0
	}

	public mutating func putBlob(
		request: UInt32,
		id: UnsafeRawPointer?,
		idLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		var detail = Self.byteDetail(pointer, length)
		if case .none = detail { detail = Self.byteDetail(id, idLength) }
		if case .none = detail { detail = .scalars([Double(request)]) }
		record("putBlob", detail)
		return 0
	}

	public mutating func getBlob(request: UInt32, id: UnsafeRawPointer?, idLength: Int) -> Int32 {
		var detail = Self.byteDetail(id, idLength)
		if case .none = detail { detail = .scalars([Double(request)]) }
		record("getBlob", detail)
		return 0
	}

	public mutating func callWorker(request: UInt32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		record("callWorker", Self.payload(pointer, length, [Double(request)]))
		return 0
	}

	public mutating func cancelWorker(request: UInt32) -> Int32 {
		record("cancelWorker", .scalars([Double(request)]))
		return 0
	}

	// MARK: recording

	private mutating func record(_ name: String, _ detail: RecordedCall.Detail = .none) {
		calls.append(RecordedCall(name: name, detail: detail))
	}

	/// the bytes at `pointer`, copied; `.none` when there is no payload.
	private static func byteDetail(_ pointer: UnsafeRawPointer?, _ length: Int) -> RecordedCall.Detail {
		guard let pointer, length > 0 else { return .none }
		return .bytes(Array(UnsafeRawBufferPointer(start: pointer, count: length)))
	}

	/// the bytes when the call carries them, else the scalars.
	private static func payload(_ pointer: UnsafeRawPointer?, _ length: Int, _ scalars: [Double]) -> RecordedCall.Detail {
		let bytes = byteDetail(pointer, length)
		if case .bytes = bytes { return bytes }
		return scalars.isEmpty ? .none : .scalars(scalars)
	}
}

// MARK: - the test rig

/// one island, one region, one recording host: the whole client loop without a
/// browser.
///
/// a `HostTestRig` seeds the state the island's mount input would seed,
/// dispatches host events through the same `handle`/`render` pair the artifact
/// calls, and renders the region's markup from whatever state it reached. that
/// is the loop an event drives inside the artifact, with `WasmHostSink` swapped
/// for ``RecordingHost`` — so an island's client behaviour is assertable in a
/// plain `swift test` run.
public struct HostTestRig<I: InteractiveIsland>: Sendable {
	/// the state the region has reached; seeded from `initialState` at init.
	public private(set) var state: I.State
	/// every host door the island reached, in call order.
	public var host: RecordingHost

	/// seed the region from the input its mount envelope would carry.
	public init(input: I.Input) {
		self.state = I.initialState(from: input)
		self.host = RecordingHost()
	}

	/// deliver one host event: `handle` steps the state, then `render` paints
	/// the host's side of the region for the state it reached.
	public mutating func dispatch(_ event: HostEvent) {
		I.handle(event, state: &state, host: &host)
		I.render(state, host: &host)
	}

	/// the region's markup for the state it has reached.
	public func markup(width: Int? = nil) -> String {
		I.body(state, width: width).markup.html
	}
}
