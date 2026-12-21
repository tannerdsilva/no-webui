import Dispatch
import Foundation
import Synchronization
import Testing
import WebUI
import WebUIServer

// MARK: - StatefulPageSession.patchWhenIdle
//
// a caller that arrives mid-render parks on a continuation the loop resumes
// when the in-flight pass releases its claim — it never yields in a spin and no
// retry budget exists to exhaust. the busy state is made deterministic here: a
// page whose first render blocks on a semaphore, so the test holds the claim
// while it starts the waiter.

/// the latch a gated page blocks on during its first render.
private final class RenderGate: @unchecked Sendable {
	private let first = Mutex(true)
	private let enteredFlag = Mutex(false)
	let release = DispatchSemaphore(value: 0)

	func holdOnFirstRender() {
		let isFirst = first.withLock { flag -> Bool in
			let was = flag
			flag = false
			return was
		}
		guard isFirst else { return }
		enteredFlag.withLock { $0 = true }
		release.wait()
	}

	/// whether the first render has reached the gate.
	var entered: Bool { enteredFlag.withLock { $0 } }
}

/// a page with one patchable value whose first render parks on `gate`.
private struct GatedPage: StatefulPage {
	struct State: Sendable {
		var count = 0
	}

	let gate: RenderGate

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		gate.holdOnFirstRender()
		return Div(id: "counter-value", class: "counter") {
			Div {
				Span { Text("\(state.count)") }
			}
			.region(MintedDOMTarget("counter-value"))
		}
	}
}

/// a page with one patchable value and no gate.
private struct PlainPage: StatefulPage {
	struct State: Sendable {
		var count = 0
	}

	func initialState() -> State { State() }

	func body(_ state: State) -> some View {
		Div(id: "counter-value", class: "counter") {
			Div {
				Span { Text("\(state.count)") }
			}
			.region(MintedDOMTarget("counter-value"))
		}
	}
}

/// poll until `condition` holds or two seconds pass.
private func waitUntil(_ condition: @Sendable () -> Bool) async -> Bool {
	let deadline = ContinuousClock.now + .seconds(2)
	while ContinuousClock.now < deadline {
		if condition() { return true }
		try? await Task.sleep(for: .milliseconds(2))
	}
	return condition()
}

private func sourceText(_ path: String) throws -> String {
	var url = URL(fileURLWithPath: #filePath)
	while url.path != "/" {
		url = url.deletingLastPathComponent()
		let candidate = url.appendingPathComponent(path)
		if FileManager.default.fileExists(atPath: candidate.path) {
			return try String(contentsOf: candidate, encoding: .utf8)
		}
	}
	throw CocoaError(.fileNoSuchFile)
}

@Suite("patch when idle")
struct PatchWhenIdleTests {

	@Test("a patchWhenIdle call on an idle loop answers at once")
	func idleLoopAnswersImmediately() async throws {
		let loop = StatefulPageSession(PlainPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("idle-direct"))
		let first = try #require(await loop.patchWhenIdle(in: context))
		#expect(first.revision == 0)
		#expect(first.html.contains("<span>0</span>"))

		loop.store.commit { $0.count = 2 }
		let second = try #require(await loop.patchWhenIdle(in: context))
		#expect(second.revision == 1)
		#expect(second.html.contains("<span>2</span>"))
		#expect(!second.isFullPage)
	}

	@Test("a waiting patch lands after the in-flight render releases its claim")
	func waitingPatchLandsAfterRelease() async throws {
		let gate = RenderGate()
		let loop = StatefulPageSession(GatedPage(gate: gate))
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("idle-wait"))

		// the outer pass holds the claim and parks inside the page body.
		let outer = Task.detached { loop.patch(in: context) }
		_ = await waitUntil { gate.entered }

		loop.store.commit { $0.count = 1 }
		let landed = Mutex<PagePatch?>(nil)
		let waiter = Task {
			let patch = await loop.patchWhenIdle(in: context)
			landed.withLock { $0 = patch }
		}

		// it must park, not poll and not return nil.
		try await Task.sleep(for: .milliseconds(60))
		#expect(landed.withLock { $0 } == nil, "the waiter must not land while the render is in flight")

		gate.release.signal()
		_ = await outer.value
		await waiter.value

		let patch = try #require(landed.withLock { $0 })
		#expect(patch.html.contains("<span>1</span>"))
		#expect(patch.revision == 1)
	}

	@Test("two waiters both resume and land without a lost wake-up")
	func twoWaitersBothLand() async throws {
		let gate = RenderGate()
		let loop = StatefulPageSession(GatedPage(gate: gate))
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("idle-two"))

		let outer = Task.detached { loop.patch(in: context) }
		_ = await waitUntil { gate.entered }

		let landed = Mutex(0)
		let waiters = (0..<2).map { _ in
			Task {
				if await loop.patchWhenIdle(in: context) != nil {
					landed.withLock { $0 += 1 }
				}
			}
		}
		try await Task.sleep(for: .milliseconds(60))
		#expect(landed.withLock { $0 } == 0)

		gate.release.signal()
		_ = await outer.value
		for waiter in waiters { await waiter.value }
		#expect(landed.withLock { $0 } == 2)
	}

	@Test("the observation's busy path waits instead of a yield retry loop")
	func observationHasNoRetryQueue() throws {
		let source = try sourceText("Sources/WebUIServer/WebApp+Observation.swift")
		#expect(!source.contains("case retry"), "the retry queue case is deleted")
		#expect(!source.contains("Task.yield()"), "no yield spin remains")
		#expect(!source.contains("retry exhausted"), "no exhaustion warning remains")
		#expect(source.contains("patchWhenIdle"), "the busy path parks on patchWhenIdle")

		let page = try sourceText("Sources/WebUIServer/Page.swift")
		#expect(page.contains("public func patchWhenIdle(in context: RenderContext) async -> PagePatch?"))
		#expect(page.contains("waitForRenderRelease"))
	}
}
