// the hostcall ABI (D5).
//
// route B: a capability kernel calls *into* the host through three typed
// namespaces, and the host calls *into* the module through the allocator/pump
// exports `IslandEntry` installs. this file is the first half — the imports.
//
// the namespaces are declared once, here, and the table below is their whole
// vocabulary. three readers share it:
//
//   1. the facades (`WebUICore`, `WebUIGraphics`, `WebUIIO`) call the
//      `@_extern(wasm, module:name:)` declarations, so a call site imports
//      exactly the symbol it names.
//   2. the island plugin parses `HostCallDescriptor(...)` out of this file, so
//      the audit that maps an artifact's imports to capabilities has no second
//      table to drift from.
//   3. `ClientABITests` cross-checks the table against every `@_extern` in this
//      file, so a declaration added without its descriptor fails a test rather
//      than slipping past the gate.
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
	/// the capability grant that covers this import.
	public let capability: ClientCapabilities

	public init(module: String, name: String, capability: ClientCapabilities) {
		self.module = module
		self.name = name
		self.capability = capability
	}

	/// `webui_gfx.canvas_flush` — the spelling a wasm import section prints.
	public var qualifiedName: String {
		module + "." + name
	}
}

/// the hostcall vocabulary: three namespaces, every import the ABI declares.
public enum HostCallCatalog {
	/// the wasm import modules the ABI owns. an import from any other module is
	/// not a hostcall (wasi's `wasi_snapshot_preview1` is the stdlib's own).
	public static let namespaces: [String] = ["webui_core", "webui_gfx", "webui_io"]

	/// every declared hostcall. this literal is the audit's source of truth —
	/// the island plugin parses one `HostCallDescriptor(...)` per line, so keep
	/// one entry per line and the capability spelled `.name`.
	public static let all: [HostCallDescriptor] = [
		HostCallDescriptor(module: "webui_core", name: "now_ms", capability: .sync),
		HostCallDescriptor(module: "webui_core", name: "timer_after_ms", capability: .sync),
		HostCallDescriptor(module: "webui_core", name: "cancel_timer", capability: .sync),
		HostCallDescriptor(module: "webui_core", name: "dom_apply", capability: .domOps),
		HostCallDescriptor(module: "webui_gfx", name: "canvas_flush", capability: .graphics),
		HostCallDescriptor(module: "webui_gfx", name: "a11y_flush", capability: .graphics),
		HostCallDescriptor(module: "webui_io", name: "storage_get", capability: .storage),
		HostCallDescriptor(module: "webui_io", name: "storage_set", capability: .storage),
		HostCallDescriptor(module: "webui_io", name: "keymap_bind", capability: .keymaps),
		HostCallDescriptor(module: "webui_io", name: "worker_post", capability: .worker),
		HostCallDescriptor(module: "webui_io", name: "editor_command", capability: .editor),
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

/// the core door: the host clock, its timer slots, and the document.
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

	/// arm a host timer that resumes `slot` after `milliseconds`.
	public static func scheduleTimer(afterMilliseconds milliseconds: Int32, slot: Int32) {
		#if os(WASI)
		webuiCoreTimerAfterMs(milliseconds, slot)
		#else
		_ = milliseconds
		_ = slot
		#endif
	}

	/// cancel a timer slot armed by ``scheduleTimer(afterMilliseconds:slot:)``.
	public static func cancelTimer(slot: Int32) {
		#if os(WASI)
		webuiCoreCancelTimer(slot)
		#else
		_ = slot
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
}

// MARK: - webui_gfx

/// the graphics door: one flush of a binary display list per frame.
public enum WebUIGraphics {
	/// flush one display list to the host's canvas.
	///
	/// the payload is the kernel's own encoding — this layer never inspects it,
	/// which is what lets the decoder evolve without touching the ABI.
	public static func flushCanvas(_ pointer: UnsafeRawPointer?, length: Int) {
		#if os(WASI)
		webuiGraphicsCanvasFlush(pointer, length)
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
		webuiGraphicsA11yFlush(pointer, length)
		#else
		_ = pointer
		_ = length
		#endif
	}
}

// MARK: - webui_io

/// the I/O door: host storage, keymap bindings, the worker, and editor commands.
public enum WebUIIO {
	/// read `key` into `output`; returns bytes written, or `-1` when the key is
	/// absent or the host build has no storage.
	public static func readStorage(
		_ key: UnsafeRawPointer?,
		keyLength: Int,
		into output: UnsafeMutableRawPointer?,
		capacity: Int
	) -> Int32 {
		#if os(WASI)
		return webuiIOStorageGet(key, keyLength, output, capacity)
		#else
		_ = key
		_ = keyLength
		_ = output
		_ = capacity
		return -1
		#endif
	}

	/// write `value` under `key`; returns bytes written, or `-1` on the host.
	public static func writeStorage(
		_ key: UnsafeRawPointer?,
		keyLength: Int,
		value: UnsafeRawPointer?,
		valueLength: Int
	) -> Int32 {
		#if os(WASI)
		return webuiIOStorageSet(key, keyLength, value, valueLength)
		#else
		_ = key
		_ = keyLength
		_ = value
		_ = valueLength
		return -1
		#endif
	}

	/// bind keymap entry `id` to `chord`; returns `1` when bound, `0` otherwise.
	public static func bindKeymap(_ id: Int32, chord: UnsafeRawPointer?, chordLength: Int) -> Int32 {
		#if os(WASI)
		return webuiIOKeymapBind(id, chord, chordLength)
		#else
		_ = id
		_ = chord
		_ = chordLength
		return 0
		#endif
	}

	/// post one binary message to the host worker; returns `1` when queued.
	public static func postToWorker(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		#if os(WASI)
		return webuiIOWorkerPost(pointer, length)
		#else
		_ = pointer
		_ = length
		return 0
		#endif
	}

	/// run editor command `command` over a binary argument; returns `1` when
	/// the host handled it.
	public static func runEditorCommand(
		_ command: Int32,
		argument: UnsafeRawPointer?,
		argumentLength: Int
	) -> Int32 {
		#if os(WASI)
		return webuiIOEditorCommand(command, argument, argumentLength)
		#else
		_ = command
		_ = argument
		_ = argumentLength
		return 0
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

@_extern(wasm, module: "webui_core", name: "timer_after_ms")
private func webuiCoreTimerAfterMs(_ milliseconds: Int32, _ slot: Int32)

@_extern(wasm, module: "webui_core", name: "cancel_timer")
private func webuiCoreCancelTimer(_ slot: Int32)

@_extern(wasm, module: "webui_core", name: "dom_apply")
private func webuiCoreDomApply(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_gfx", name: "canvas_flush")
private func webuiGraphicsCanvasFlush(_ pointer: UnsafeRawPointer?, _ length: Int)

@_extern(wasm, module: "webui_gfx", name: "a11y_flush")
private func webuiGraphicsA11yFlush(_ pointer: UnsafeRawPointer?, _ length: Int)

@_extern(wasm, module: "webui_io", name: "storage_get")
private func webuiIOStorageGet(
	_ key: UnsafeRawPointer?,
	_ keyLength: Int,
	_ output: UnsafeMutableRawPointer?,
	_ capacity: Int
) -> Int32

@_extern(wasm, module: "webui_io", name: "storage_set")
private func webuiIOStorageSet(
	_ key: UnsafeRawPointer?,
	_ keyLength: Int,
	_ value: UnsafeRawPointer?,
	_ valueLength: Int
) -> Int32

@_extern(wasm, module: "webui_io", name: "keymap_bind")
private func webuiIOKeymapBind(_ id: Int32, _ chord: UnsafeRawPointer?, _ chordLength: Int) -> Int32

@_extern(wasm, module: "webui_io", name: "worker_post")
private func webuiIOWorkerPost(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32

@_extern(wasm, module: "webui_io", name: "editor_command")
private func webuiIOEditorCommand(_ command: Int32, _ argument: UnsafeRawPointer?, _ argumentLength: Int) -> Int32
#endif

// MARK: - the client ABI exports (D5)
//
// the host→module half of route B: the allocator pair, the boot seam, the
// kernel frame/event hooks and the async pump. they live here, in the shared
// leaf, rather than in the island runtime, for one measured reason: a
// workspace kernel must be able to link the ABI *without* the island wire. the
// runtime's five exports are roots that keep the json envelope parser, the
// utf-8 scanner and the action vocabulary alive — 190,130 B stripped when a
// kernel links it, against 180,000 B for the kernel ceiling. a leaf-only
// kernel pays for the ABI and nothing else (`--gc-sections` drops the rest).
//
// the exports are compiled only when the island plugin defines
// `WEBUI_CLIENT_ABI`, which it does exactly for a product whose
// `Island.capabilities` is non-empty — so an ordinary island's export surface
// stays the five-export wire, byte for byte.
//
// `ClientABI.install()` is the one install door: `IslandEntry.run` calls it for
// a capability-bearing island, and a workspace product's `main` calls it
// directly (its kernel has no `Island` body). an uninstalled door answers `0` /
// null — the same degrade a missing export gets.

/// the module-side client ABI: the doors a capability kernel's host calls.
///
/// every door is inert until ``install()``: `webui_alloc` returns null,
/// `webui_boot` returns `0`, and the frame/event/pump doors return `0`, which
/// the engine reads exactly as it reads a missing export.
public enum ClientABI {
	/// the ABI version `webui_boot` reports.
	public static let version: Int32 = 1

	nonisolated(unsafe) private static var installed = false

	/// a workspace kernel's per-frame tick: `(tick) -> bytes produced`.
	///
	/// `nil` for an island — its frames arrive through `webui_render_region`,
	/// not the kernel tick — and ``frame(_:)`` then returns `0`.
	nonisolated(unsafe) public static var frameHook: ((Int32) -> Int32)?

	/// a workspace kernel's binary event door: `(ptr, len) -> bytes produced`.
	///
	/// `nil` for an island, whose events arrive as json through
	/// `webui_dispatch_event`.
	nonisolated(unsafe) public static var eventHook: ((UnsafeRawPointer?, Int) -> Int32)?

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

	/// the boot seam: `1` when installed, `0` otherwise.
	public static func boot() -> Int32 {
		installed ? version : 0
	}

	/// run one kernel frame tick through the installed hook.
	public static func frame(_ tick: Int32) -> Int32 {
		guard installed, let hook = frameHook else { return 0 }
		return hook(tick)
	}

	/// deliver one binary kernel event through the installed hook.
	public static func event(_ pointer: UnsafeRawPointer?, _ length: Int) -> Int32 {
		guard installed, let hook = eventHook else { return 0 }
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
func webuiFrame(_ tick: Int32) -> Int32 {
	ClientABI.frame(tick)
}

@_expose(wasm, "webui_event")
func webuiEvent(_ ptr: UnsafeRawPointer?, _ len: Int) -> Int32 {
	ClientABI.event(ptr, len)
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
