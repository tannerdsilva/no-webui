// the hostcall ABI (D5).
//
// route B: a capability kernel calls *into* the host through typed namespaces,
// and the host calls *into* the module through the allocator/pump exports
// `IslandEntry` installs. this file is the first half — the imports.
//
// the namespaces are declared once, here, and the table below is their whole
// vocabulary: **28 hostcalls across 5 namespaces** (`webui_core` 8,
// `webui_gfx` 5, `webui_input` 7, `webui_link` 6, `webui_worker` 2). three
// readers share it:
//
//   1. the facades (`WebUICore`, `WebUIGraphics`, `WebUIHostInput`, `WebUILink`,
//      `WebUIWorker`) call the `@_extern(wasm, module:name:)` declarations, so
//      a call site imports exactly the symbol it names.
//   2. the island plugin parses `HostCallDescriptor(...)` out of this file, so
//      the audit that maps an artifact's imports to capabilities has no second
//      table to drift from.
//   3. `ClientABITests` cross-checks the table against every `@_extern` in this
//      file *and* against the engine's declared `islandHostImportNames` array,
//      so a call added on one side and not the other fails a test rather than
//      slipping past the gate.
//
// every declaration sits behind `#if os(WASI)`: a host build has no wasm import
// section, so the facades answer with documented stubs instead. that is what
// keeps `WebUIWire` — imported by `WebUI`, `WebUIBuild` and every island — clean
// on macOS while the same source compiles for wasm32-wasi.
//
// an unreferenced `@_extern` declaration emits no import: the linker drops the
// facade that would have called it, so a product that declares a capability but
// never uses its door imports nothing. the plugin's audit therefore reads the
// artifact, not this file.

/// one host import: the wasm module it lives in, its name there, and the
/// capability a product must declare to reach it.
public struct HostCallDescriptor: Sendable, Hashable {
	/// the wasm import module — one of ``HostCallCatalog/namespaces``.
	public let module: String
	/// the import's name inside that module.
	public let name: String
	/// the capability grant that covers this import. ``ClientCapabilities/any``
	/// is the empty set: the door is covered by any grant, including none.
	public let capability: ClientCapabilities

	public init(module: String, name: String, capability: ClientCapabilities) {
		self.module = module
		self.name = name
		self.capability = capability
	}

	/// `webui_gfx.surface_flush` — the spelling a wasm import section prints.
	public var qualifiedName: String {
		module + "." + name
	}
}

/// the hostcall vocabulary: five namespaces, every import the ABI declares.
public enum HostCallCatalog {
	/// the wasm import modules the ABI owns. an import from any other module is
	/// not a hostcall (wasi's `wasi_snapshot_preview1` is the stdlib's own).
	public static let namespaces: [String] = [
		"webui_core", "webui_gfx", "webui_input", "webui_link", "webui_worker",
	]

	/// every declared hostcall. this literal is the audit's source of truth —
	/// the island plugin parses one `HostCallDescriptor(...)` per line and
	/// requires `capability: .x` on that same line, so keep one entry per line
	/// and the capability spelled `.name`.
	public static let all: [HostCallDescriptor] = [
		HostCallDescriptor(module: "webui_core", name: "now_ms", capability: .any),
		HostCallDescriptor(module: "webui_core", name: "request_frame", capability: .any),
		HostCallDescriptor(module: "webui_core", name: "timer_set", capability: .sync),
		HostCallDescriptor(module: "webui_core", name: "timer_cancel", capability: .sync),
		HostCallDescriptor(module: "webui_core", name: "handle_release", capability: .any),
		HostCallDescriptor(module: "webui_core", name: "dom_apply", capability: .domOps),
		HostCallDescriptor(module: "webui_core", name: "dom_measure", capability: .domOps),
		HostCallDescriptor(module: "webui_core", name: "dom_focus", capability: .domOps),
		HostCallDescriptor(module: "webui_gfx", name: "surface_flush", capability: .graphics),
		HostCallDescriptor(module: "webui_gfx", name: "a11y_flush", capability: .graphics),
		HostCallDescriptor(module: "webui_gfx", name: "image_decode", capability: .graphics),
		HostCallDescriptor(module: "webui_gfx", name: "font_measure", capability: .graphics),
		HostCallDescriptor(module: "webui_gfx", name: "surface_export", capability: .graphics),
		HostCallDescriptor(module: "webui_input", name: "ime_set_rect", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "ime_focus", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "clipboard_write", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "clipboard_read", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "keymap_register", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "file_open", capability: .input),
		HostCallDescriptor(module: "webui_input", name: "file_save", capability: .input),
		HostCallDescriptor(module: "webui_link", name: "link_join", capability: .sync),
		HostCallDescriptor(module: "webui_link", name: "link_send", capability: .sync),
		HostCallDescriptor(module: "webui_link", name: "log_append", capability: .storage),
		HostCallDescriptor(module: "webui_link", name: "log_replay", capability: .storage),
		HostCallDescriptor(module: "webui_link", name: "blob_put", capability: .storage),
		HostCallDescriptor(module: "webui_link", name: "blob_get", capability: .storage),
		HostCallDescriptor(module: "webui_worker", name: "worker_call", capability: .worker),
		HostCallDescriptor(module: "webui_worker", name: "worker_cancel", capability: .worker),
	]

	/// the descriptor for one import, or `nil` when the ABI does not declare it.
	public static func descriptor(module: String, name: String) -> HostCallDescriptor? {
		all.first { $0.module == module && $0.name == name }
	}

	/// the capability an import requires, or `nil` when it is not a hostcall.
	public static func capability(module: String, name: String) -> ClientCapabilities? {
		descriptor(module: module, name: name)?.capability
	}

	/// whether `module` is one of the ABI's namespaces.
	public static func isHostNamespace(_ module: String) -> Bool {
		namespaces.contains(module)
	}
}

// MARK: - webui_core

/// the core door: the host clock, its frame request, its timer slots, the
/// handle release, and the document.
public enum WebUICore {
	/// the host's monotonic clock in milliseconds.
	///
	/// the host stub answers `0`: a host build has no browser clock, and a
	/// kernel that needs time on the host owns its own.
	public static func nowMilliseconds() -> Double {
		#if os(WASI)
		return webuiCoreNowMs()
		#else
		return 0
		#endif
	}

	/// ask the host for one animation frame. the host coalesces every request
	/// made before the next frame into one `webui_frame(now_ms)` call.
	///
	/// the host stub is a no-op: nothing drives the frame loop off a wasm
	/// artifact there.
	public static func requestFrame() {
		#if os(WASI)
		webuiCoreRequestFrame()
		#endif
	}

	/// arm host timer `slot` to fire after `milliseconds`.
	public static func timerSet(slot: Int32, milliseconds: Int32) {
		#if os(WASI)
		webuiCoreTimerSet(slot, milliseconds)
		#else
		_ = slot
		_ = milliseconds
		#endif
	}

	/// cancel a timer slot armed by ``timerSet(slot:milliseconds:)``.
	public static func timerCancel(slot: Int32) {
		#if os(WASI)
		webuiCoreTimerCancel(slot)
		#else
		_ = slot
		#endif
	}

	/// release host slot `id` in the table `kind` names — the door
	/// ``BrowserHandle`` reaches from `release()` and its `deinit`.
	///
	/// an already-released slot is a no-op, never a trap: the host deletes the
	/// entry and closes what it held. a host build has no slots, so the call
	/// is a no-op there.
	public static func releaseHandle(_ kind: Int32, id: Int32) {
		#if os(WASI)
		webuiCoreHandleRelease(kind, id)
		#else
		_ = kind
		_ = id
		#endif
	}

	/// apply one binary DOM op payload; returns the host's applied count, or
	/// `-1` when the host build has no document.
	public static func applyDOMOperation(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		#if os(WASI)
		return webuiCoreDomApply(pointer, length)
		#else
		_ = pointer
		_ = length
		return -1
		#endif
	}

	/// measure the element `pointer` names into `output` as four little-endian
	/// `f32`s (`x`, `y`, `width`, `height`); returns `1` when written, `0` when
	/// the element is absent or the host build has no document.
	public static func measureDOMElement(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		#if os(WASI)
		return webuiCoreDomMeasure(pointer, length, output)
		#else
		_ = pointer
		_ = length
		_ = output
		return 0
		#endif
	}

	/// focus the element `pointer` names; returns `1` when focused, `0` when
	/// the element is absent or the host build has no document.
	public static func focusDOMElement(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		#if os(WASI)
		return webuiCoreDomFocus(pointer, length)
		#else
		_ = pointer
		_ = length
		return 0
		#endif
	}
}

// MARK: - webui_gfx

/// the graphics door: one flush of a binary display list per frame, the
/// accessibility mirror, image decode, font metrics, and surface export.
///
/// `surface_flush` and `a11y_flush` are driven by the engine today; the other
/// three are the declared N2a deferral — the engine's `islandHostImports`
/// delegates them to `window.WebUIABISurface` when that shim is mounted and
/// answers `0` otherwise. the deferral is documented here rather than in the
/// JS because the served asset carries no comments (the first law).
public enum WebUIGraphics {
	/// flush one display list to the host's canvas.
	///
	/// the payload is the kernel's own encoding — this layer never inspects it,
	/// which is what lets the decoder evolve without touching the ABI.
	public static func flushCanvas(_ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		_ = webuiGraphicsSurfaceFlush(pointer, length)
		#else
		_ = pointer
		_ = length
		#endif
	}

	/// send the accessibility shadow tree that mirrors the frame just flushed.
	///
	/// the payload is the mirror's json (see `CanvasA11yMirror`): the same
	/// model value the renderer encoded, serialized for the client shim to
	/// reconcile into the non-visual DOM. a page whose shim never mounted the
	/// mirror simply ignores it — the display list is still the visual surface.
	public static func flushAccessibility(_ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		_ = webuiGraphicsA11yFlush(pointer, length)
		#else
		_ = pointer
		_ = length
		#endif
	}

	/// ask the host to decode one image payload into an `ImageBitmap` and
	/// answer it on the image-reply channel; returns `1` when queued.
	///
	/// the host stub answers `0`: a host build has no decoder and no channel.
	public static func decodeImage(
		request: Int32,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) -> Int32 {
		#if os(WASI)
		return webuiGraphicsImageDecode(request, pointer, length)
		#else
		_ = request
		_ = pointer
		_ = length
		return 0
		#endif
	}

	/// measure `pointer`'s text into `output` as three little-endian `f32`s
	/// (`width`, `ascent`, `descent`); returns `1` when written, `0` on the
	/// host build (no text metrics without a document).
	public static func measureFont(
		_ pointer: UnsafeRawPointer?,
		length: Int,
		into output: UnsafeMutableRawPointer?
	) -> Int32 {
		#if os(WASI)
		return webuiGraphicsFontMeasure(pointer, length, output)
		#else
		_ = pointer
		_ = length
		_ = output
		return 0
		#endif
	}

	/// ask the host to export the current surface as `kind` at `width` ×
	/// `height` (png/webp off an `OffscreenCanvas`, svg from the model); returns
	/// `0` on the host build, where no surface exists.
	public static func exportSurface(request: Int32, kind: Int32, width: Int32, height: Int32) -> Int32 {
		#if os(WASI)
		return webuiGraphicsSurfaceExport(request, kind, width, height)
		#else
		_ = request
		_ = kind
		_ = width
		_ = height
		return 0
		#endif
	}
}

// MARK: - webui_input

/// the input door: the hidden IME element, the clipboard, keymap chords and the
/// file pickers.
public enum WebUIHostInput {
	/// position the host's hidden IME textarea at the real caret rect.
	///
	/// a host build has no IME element, so the call is a no-op.
	public static func setIMERect(x: Float, y: Float, width: Float, height: Float) {
		#if os(WASI)
		webuiInputIMESetRect(x, y, width, height)
		#else
		_ = x
		_ = y
		_ = width
		_ = height
		#endif
	}

	/// focus (`1`) or blur (`0`) the IME element without scrolling the page.
	public static func focusIME(_ on: Int32) {
		#if os(WASI)
		webuiInputIMEFocus(on)
		#else
		_ = on
		#endif
	}

	/// write `mime`'s payload to the host clipboard.
	///
	/// a host build has no clipboard, so the call is a no-op.
	public static func writeClipboard(
		mime: UnsafeRawPointer?,
		mimeLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) {
		#if os(WASI)
		webuiInputClipboardWrite(mime, mimeLength, pointer, length)
		#else
		_ = mime
		_ = mimeLength
		_ = pointer
		_ = length
		#endif
	}

	/// read `mime` from the host clipboard; the answer arrives on the clipboard
	/// channel under `request`. a no-op on the host build.
	public static func readClipboard(request: Int32, mime: UnsafeRawPointer?, mimeLength: Int) {
		#if os(WASI)
		webuiInputClipboardRead(request, mime, mimeLength)
		#else
		_ = request
		_ = mime
		_ = mimeLength
		#endif
	}

	/// register the chords in `pointer` so they `preventDefault()` before the
	/// key channel delivers them; returns `1` when registered, `0` on the host.
	public static func registerKeymap(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		#if os(WASI)
		return webuiInputKeymapRegister(pointer, length)
		#else
		_ = pointer
		_ = length
		return 0
		#endif
	}

	/// open a host file picker; the pick arrives on the file-reply channel
	/// under `request`. a no-op on the host build.
	public static func openFile(request: Int32, _ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		webuiInputFileOpen(request, pointer, length)
		#else
		_ = request
		_ = pointer
		_ = length
		#endif
	}

	/// open the host's save picker for `name` and write `pointer`'s bytes.
	public static func saveFile(
		name: UnsafeRawPointer?,
		nameLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) {
		#if os(WASI)
		webuiInputFileSave(name, nameLength, pointer, length)
		#else
		_ = name
		_ = nameLength
		_ = pointer
		_ = length
		#endif
	}
}

// MARK: - webui_link

/// the link door: the leader-elected room relay, the opaque byte log and the
/// blob store.
///
/// every call here is the declared N2b deferral: the engine's
/// `islandHostImports` delegates them to `window.WebUIABILink` when that shim
/// is mounted and answers `0` otherwise. documented here, not in the JS — the
/// served asset carries no comments (the first law).
public enum WebUILink {
	/// join room `pointer` as `peer`; the room's frames arrive on the link
	/// channel. a no-op on the host build, where no room exists.
	public static func join(_ room: UnsafeRawPointer?, length: Int, peer: Int32) {
		#if os(WASI)
		webuiLinkJoin(room, length, peer)
		#else
		_ = room
		_ = length
		_ = peer
		#endif
	}

	/// send one opaque frame on `lane`/`kind` with `flags`.
	public static func send(lane: Int32, kind: Int32, flags: Int32, _ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		webuiLinkSend(lane, kind, flags, pointer, length)
		#else
		_ = lane
		_ = kind
		_ = flags
		_ = pointer
		_ = length
		#endif
	}

	/// coalesce one opaque record into the durable byte log, stamped `origin`,
	/// answering under `request`.
	public static func appendLog(request: Int32, origin: Int32, _ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		webuiLinkLogAppend(request, origin, pointer, length)
		#else
		_ = request
		_ = origin
		_ = pointer
		_ = length
		#endif
	}

	/// replay the durable log from `request`'s cursor; the records arrive on the
	/// log-replay channel.
	public static func replayLog(request: Int32) {
		#if os(WASI)
		webuiLinkLogReplay(request)
		#else
		_ = request
		#endif
	}

	/// store `pointer`'s bytes under the blob id `id`; the answer arrives on
	/// the blob-reply channel under `request`.
	public static func putBlob(
		request: Int32,
		id: UnsafeRawPointer?,
		idLength: Int,
		_ pointer: UnsafeRawPointer?,
		length: Int
	) {
		#if os(WASI)
		webuiLinkBlobPut(request, id, idLength, pointer, length)
		#else
		_ = request
		_ = id
		_ = idLength
		_ = pointer
		_ = length
		#endif
	}

	/// read the blob `id`; the bytes arrive on the blob-reply channel under
	/// `request`.
	public static func getBlob(request: Int32, id: UnsafeRawPointer?, idLength: Int) {
		#if os(WASI)
		webuiLinkBlobGet(request, id, idLength)
		#else
		_ = request
		_ = id
		_ = idLength
		#endif
	}
}

// MARK: - webui_worker

/// the worker door: one opaque request posted to the host's single worker, and
/// its cancellation.
public enum WebUIWorker {
	/// post one opaque request to the host worker; returns `1` when queued, `0`
	/// on the host build (no worker).
	///
	/// the answer rides the legacy `webui_worker_result` export until the
	/// worker-reply channel lands; the request id is what a cancel names.
	public static func call(request: Int32, _ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		#if os(WASI)
		return webuiWorkerCall(request, pointer, length)
		#else
		_ = request
		_ = pointer
		_ = length
		return 0
		#endif
	}

	/// cancel `request` if it has not been answered yet. a no-op on the host.
	public static func cancel(request: Int32) {
		#if os(WASI)
		webuiWorkerCancel(request)
		#else
		_ = request
		#endif
	}
}

#if os(WASI)
// MARK: - the declarations
//
// one `@_extern(wasm, module:name:)` per descriptor above. `-enable-experimental-feature
// Extern` (a target setting on `WebUIWire`) is what makes the syntax legal;
// without it the compiler reads `@_extern` as a malformed function body.

@_extern(wasm, module: "webui_core", name: "now_ms")
private func webuiCoreNowMs() -> Double

@_extern(wasm, module: "webui_core", name: "request_frame")
private func webuiCoreRequestFrame()

@_extern(wasm, module: "webui_core", name: "timer_set")
private func webuiCoreTimerSet(_ slot: Int32, _ milliseconds: Int32)

@_extern(wasm, module: "webui_core", name: "timer_cancel")
private func webuiCoreTimerCancel(_ slot: Int32)

@_extern(wasm, module: "webui_core", name: "handle_release")
private func webuiCoreHandleRelease(_ kind: Int32, _ id: Int32)

@_extern(wasm, module: "webui_core", name: "dom_apply")
private func webuiCoreDomApply(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_core", name: "dom_measure")
private func webuiCoreDomMeasure(
	_ pointer: UnsafeRawPointer?,
	_ length: Int,
	_ output: UnsafeMutableRawPointer?
) -> Int32

@_extern(wasm, module: "webui_core", name: "dom_focus")
private func webuiCoreDomFocus(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_gfx", name: "surface_flush")
private func webuiGraphicsSurfaceFlush(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_gfx", name: "a11y_flush")
private func webuiGraphicsA11yFlush(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_gfx", name: "image_decode")
private func webuiGraphicsImageDecode(
	_ request: Int32,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
) -> Int32

@_extern(wasm, module: "webui_gfx", name: "font_measure")
private func webuiGraphicsFontMeasure(
	_ pointer: UnsafeRawPointer?,
	_ length: Int,
	_ output: UnsafeMutableRawPointer?
) -> Int32

@_extern(wasm, module: "webui_gfx", name: "surface_export")
private func webuiGraphicsSurfaceExport(
	_ request: Int32,
	_ kind: Int32,
	_ width: Int32,
	_ height: Int32
) -> Int32

@_extern(wasm, module: "webui_input", name: "ime_set_rect")
private func webuiInputIMESetRect(_ x: Float, _ y: Float, _ width: Float, _ height: Float)

@_extern(wasm, module: "webui_input", name: "ime_focus")
private func webuiInputIMEFocus(_ on: Int32)

@_extern(wasm, module: "webui_input", name: "clipboard_write")
private func webuiInputClipboardWrite(
	_ mime: UnsafeRawPointer?,
	_ mimeLength: Int,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
)

@_extern(wasm, module: "webui_input", name: "clipboard_read")
private func webuiInputClipboardRead(
	_ request: Int32,
	_ mime: UnsafeRawPointer?,
	_ mimeLength: Int
)

@_extern(wasm, module: "webui_input", name: "keymap_register")
private func webuiInputKeymapRegister(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_input", name: "file_open")
private func webuiInputFileOpen(_ request: Int32, _ pointer: UnsafeRawPointer?, _ length: Int)

@_extern(wasm, module: "webui_input", name: "file_save")
private func webuiInputFileSave(
	_ name: UnsafeRawPointer?,
	_ nameLength: Int,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
)

@_extern(wasm, module: "webui_link", name: "link_join")
private func webuiLinkJoin(_ room: UnsafeRawPointer?, _ roomLength: Int, _ peer: Int32)

@_extern(wasm, module: "webui_link", name: "link_send")
private func webuiLinkSend(
	_ lane: Int32,
	_ kind: Int32,
	_ flags: Int32,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
)

@_extern(wasm, module: "webui_link", name: "log_append")
private func webuiLinkLogAppend(
	_ request: Int32,
	_ origin: Int32,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
)

@_extern(wasm, module: "webui_link", name: "log_replay")
private func webuiLinkLogReplay(_ request: Int32)

@_extern(wasm, module: "webui_link", name: "blob_put")
private func webuiLinkBlobPut(
	_ request: Int32,
	_ id: UnsafeRawPointer?,
	_ idLength: Int,
	_ pointer: UnsafeRawPointer?,
	_ length: Int
)

@_extern(wasm, module: "webui_link", name: "blob_get")
private func webuiLinkBlobGet(_ request: Int32, _ id: UnsafeRawPointer?, _ idLength: Int)

@_extern(wasm, module: "webui_worker", name: "worker_call")
private func webuiWorkerCall(_ request: Int32, _ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_worker", name: "worker_cancel")
private func webuiWorkerCancel(_ request: Int32)
#endif

// MARK: - the client ABI exports (D5)
//
// the host→module half of route B: the allocator pair, the boot seam, the
// kernel frame/event/worker hooks and the async pump. they live here, in the
// shared leaf, rather than in the island runtime, for one measured reason: a
// workspace kernel must be able to link the ABI *without* the island wire. the
// runtime's five exports are roots that keep the json envelope parser, the
// utf-8 scanner and the action vocabulary alive — 190,130 B stripped when a
// kernel links it, against 180,000 B for the kernel ceiling. a leaf-only
// kernel pays for the ABI and nothing else (`--gc-sections` drops the rest).
//
// the exports are compiled only when the island plugin defines
// `WEBUI_CLIENT_ABI`, which it does exactly for a product whose
// `Island.capabilities` is non-empty — so an ordinary island's export surface
// stays the five-export wire, byte for byte. `webui_worker_exec` is gated a
// second time on `WEBUI_CLIENT_WORKER`: only a product that declares `.worker`
// carries the generic compute entry.
//
// `ClientABI.install()` is the one install door: `IslandEntry.run` calls it for
// a capability-bearing island, and a workspace product's `main` calls it
// directly (its kernel has no `Island` body). an uninstalled door answers `0` /
// null — the same degrade a missing export gets.

/// the module-side client ABI: the doors a capability kernel's host calls.
///
/// every door is inert until ``install()``: `webui_alloc` returns null,
/// `webui_boot` returns `0`, and the frame/event/worker/pump doors return `0`,
/// which the engine reads exactly as it reads a missing export.
public enum ClientABI {
	/// the ABI version `webui_boot` reports. v2 is the 28-call HostABI: the
	/// event door carries a channel, the frame door carries a `f64` timestamp,
	/// and the worker door is a generic compute entry.
	public static let version: Int32 = 2

	nonisolated(unsafe) private static var installed = false

	/// a workspace kernel's per-frame tick: `(now_ms) -> bytes produced`.
	///
	/// `nil` for an island — its frames arrive through `webui_render_region`,
	/// not the kernel tick — and ``frame(_:)`` then returns `0`.
	nonisolated(unsafe) public static var frameHook: ((Double) -> Int32)?

	/// a workspace kernel's binary event door: `(channel, ptr, len) -> bytes
	/// produced`.
	///
	/// `nil` for an island, whose events arrive as json through
	/// `webui_dispatch_event`.
	nonisolated(unsafe) public static var eventHook: ((Int32, UnsafeRawPointer?, Int) -> Int32)?

	/// a workspace kernel's generic compute door: `(ptr, len) -> bytes
	/// produced`, the `webui_worker_exec` export compiled for a `.worker` grant.
	///
	/// `nil` until a kernel installs one, and ``worker(_:_:)`` then returns `0`.
	nonisolated(unsafe) public static var workerHook: ((UnsafeRawPointer?, Int) -> Int32)?

	/// turn the client ABI doors on for this artifact. idempotent.
	public static func install() {
		installed = true
	}

	/// whether the doors are live.
	public static var isInstalled: Bool {
		installed
	}

	/// allocate `length` bytes over the module's linear memory.
	public static func allocate(_ length: Int32) -> UnsafeMutableRawPointer? {
		guard installed, length > 0 else { return nil }
		return MemoryAllocator.allocate(Int(length))
	}

	/// free a pointer ``allocate(_:)`` minted; a foreign or already-freed
	/// pointer is a no-op, never a trap.
	public static func deallocate(_ pointer: UnsafeMutableRawPointer?) {
		guard installed else { return }
		MemoryAllocator.deallocate(pointer)
	}

	/// the boot seam: the ABI version when installed, `0` otherwise.
	public static func boot() -> Int32 {
		installed ? version : 0
	}

	/// run one kernel frame tick through the installed hook.
	public static func frame(_ nowMilliseconds: Double) -> Int32 {
		guard installed, let hook = frameHook else { return 0 }
		return hook(nowMilliseconds)
	}

	/// deliver one binary kernel event through the installed hook.
	public static func event(_ channel: Int32, _ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
		guard installed, let hook = eventHook else { return 0 }
		return hook(channel, pointer, length)
	}

	/// run one generic worker compute request through the installed hook.
	public static func worker(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
		guard installed, let hook = workerHook else { return 0 }
		return hook(pointer, length)
	}

	/// drain the module's cooperative-executor queue; `0` when not installed.
	public static func pump() -> Int32 {
		guard installed else { return 0 }
		return AsyncPump.pump()
	}

	/// the allocation table's address (`u32 count`, then `u32 offset`/`u32
	/// length` entries); `0` when not installed.
	public static func allocationTable() -> Int32 {
		guard installed else { return 0 }
		return Int32(truncatingIfNeeded: Int(bitPattern: MemoryAllocator.tablePointer))
	}
}

#if os(WASI) && WEBUI_CLIENT_ABI
@_expose(wasm, "webui_alloc")
func webuiAlloc(_ len: Int32) -> UnsafeMutableRawPointer? {
	ClientABI.allocate(len)
}

@_expose(wasm, "webui_free")
func webuiFree(_ ptr: UnsafeMutableRawPointer?) {
	ClientABI.deallocate(ptr)
}

@_expose(wasm, "webui_boot")
func webuiBoot() -> Int32 {
	ClientABI.boot()
}

@_expose(wasm, "webui_frame")
func webuiFrame(_ nowMilliseconds: Double) -> Int32 {
	ClientABI.frame(nowMilliseconds)
}

@_expose(wasm, "webui_event")
func webuiEvent(_ channel: Int32, _ ptr: UnsafeRawPointer?, _ len: Int) -> Int32 {
	ClientABI.event(channel, ptr, len)
}

@_expose(wasm, "webui_pump")
func webuiPump() -> Int32 {
	ClientABI.pump()
}

@_expose(wasm, "webui_alloc_table")
func webuiAllocTable() -> Int32 {
	ClientABI.allocationTable()
}
#endif

#if os(WASI) && WEBUI_CLIENT_ABI && WEBUI_CLIENT_WORKER
@_expose(wasm, "webui_worker_exec")
func webuiWorkerExec(_ ptr: UnsafeRawPointer?, _ len: Int) -> Int32 {
	ClientABI.worker(ptr, len)
}
#endif
