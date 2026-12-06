// the async pump (D5).
//
// embedded swift's concurrency runtime has no thread of its own on wasm: a
// `Task` that awaits a host timer resumes only when the host calls back into
// the module, and the queue it lands in is drained by an explicit pump. the
// 6.4 runtime exposes exactly that entry — `swift_task_donateThreadToGlobalExecutorUntil`
// — and S1 measured it draining a `Task` + `TaskGroup` + four host-timer
// continuations to quiescence in one call.
//
// the entry lives in the embedded `libswift_Concurrency.a`; its cooperative
// executor and the `RunLoopExecutor` conformance live beside it in
// `libswift_ConcurrencyDefaultExecutor.a`, which `Package.swift` puts on the
// wasi link line for this target. the archive is referenced only when the ABI
// is compiled (a capability-bearing product), so an ordinary island's link does
// not pull the executor in.
//
// the 6.4 GOT-indirect `swift_task_enqueueGlobal_hook` is dead — do not reach
// for it. the donate entry is the supported pump.
//
// the pump is a *capability* door: it is compiled into an artifact only when the
// product declares capabilities and the plugin defines `WEBUI_CLIENT_ABI`.
// without that flag `pump()` is the documented host no-op below.

import Synchronization

/// the module's cooperative-executor pump.
public enum AsyncPump {
	private static let count = Mutex(Int32(0))

	/// how many times ``pump()`` has been called.
	public static var pumpCount: Int32 {
		count.withLock { $0 }
	}

	/// drain the module's cooperative-executor queue to quiescence and return
	/// the pump's running call count.
	///
	/// on wasm32-wasi (with the client ABI compiled in) this calls
	/// `swift_task_donateThreadToGlobalExecutorUntil` with a condition that
	/// never asks to stop, so every runnable task — including a continuation a
	/// host timer just resumed — runs before the call returns.
	///
	/// on a host build this is a documented no-op: the host runtime owns task
	/// scheduling, there is no module-owned executor queue to drain, and a
	/// library that spun a run loop would be doing the host's job. the counter
	/// still advances, so a test can prove the door is wired.
	@discardableResult
	public static func pump() -> Int32 {
		#if os(WASI) && WEBUI_CLIENT_ABI
		donateThreadToGlobalExecutorUntil(pumpCondition, nil)
		#endif
		return count.withLock { value in
			value += 1
			return value
		}
	}
}

#if os(WASI) && WEBUI_CLIENT_ABI
/// the 6.4 embedded concurrency entry: run the global executor until
/// `condition(context)` is true (never, here) or the queue is empty.
@_silgen_name("swift_task_donateThreadToGlobalExecutorUntil")
private func donateThreadToGlobalExecutorUntil(
	_ condition: @convention(c) (UnsafeMutableRawPointer?) -> Bool,
	_ context: UnsafeMutableRawPointer?
)

/// drain to quiescence: never ask the executor to stop early.
nonisolated(unsafe) private let pumpCondition: @convention(c) (UnsafeMutableRawPointer?) -> Bool = { _ in false }

/// the embedded C++ ABI shim the concurrency archive needs.
///
/// `libswift_Concurrency.a`'s `TaskGroup.cpp.o` references `__cxa_pure_virtual`,
/// which the embedded libc++ does not provide (S1 measured the undefined symbol
/// at link). the call only fires on an actual pure-virtual dispatch — a bug —
/// so a trap is the honest answer. it lives here rather than in the island
/// runtime so a leaf-only workspace kernel, which links the wire but not the
/// runtime, can still link the pump.
@_cdecl("__cxa_pure_virtual")
public func webuiCxaPureVirtual() {
	preconditionFailure("pure virtual call")
}
#endif
