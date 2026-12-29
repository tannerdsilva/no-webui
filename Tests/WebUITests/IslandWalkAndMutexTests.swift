import Foundation
import Synchronization
import Testing
import WebUI
import WebUIClientRuntime
import WebUIWire

// W1-3: three promises pinned together.
//
// - `IslandView` is walk-lazy: its fallback body is built when the render walk
//   reaches the region, not when the view value is constructed — and the bytes
//   the walk writes are exactly the ones the eager init used to write.
// - `InteractiveRegionTable` releases its `Mutex` before it calls into island
//   code (`handle`/`render`), so a callback that re-enters the table on another
//   thread cannot deadlock against the lock that called it.
// - the fallback nodes are real arena nodes, so the walk harvests the styles
//   they declare instead of losing them inside a trusted-markup blob.

// MARK: - markup pins

/// a static island whose fallback body is one plain element, so the region
/// bytes are stable and readable.
private struct MarkupPinIsland: Island {
	static let name = "markup-pin"
	static var resizes: Bool { true }

	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("pin \(input)"))
	}
}

/// an interactive island whose fallback body is a raw trusted element, the
/// same shape the 4.x interactive fixtures used.
private struct WalkPinCounterIsland: InteractiveIsland {
	static let name = "walk-pin"

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state.count)\">\(state.count)</b>")).viewNode
	}
}

// MARK: - laziness probes

/// a shared call counter: `Mutex`-backed so the probe is `Sendable` without
/// `@unchecked`.
private final class BodyCallCounter: Sendable {
	private let calls = Mutex<Int>(0)

	@discardableResult
	func bump() -> Int { calls.withLock { $0 += 1; return $0 } }

	var count: Int { calls.withLock { $0 } }
}

private enum LazyProbe {
	static let counter = BodyCallCounter()
}

private struct LazyPinIsland: Island {
	static let name = "lazy-pin"

	static func body(_ input: String, width: Int?) -> ViewNode {
		LazyProbe.counter.bump()
		return ViewNode.element(tag: .span, attributes: [], children: .text(input))
	}
}

private enum ContextProbe {
	static let sawContext = Mutex<Bool?>(nil)
}

private struct ContextPinIsland: Island {
	static let name = "context-pin"

	static func body(_ input: String, width: Int?) -> ViewNode {
		ContextProbe.sawContext.withLock { $0 = RenderContext.current != nil }
		return ViewNode.element(tag: .span, attributes: [], children: .text(input))
	}
}

/// an island whose fallback declares one styled element, so the walk can
/// harvest the style the body names.
private let fallbackStyle = Style([StyleDecl.padding(.px(6))])

private struct StyledPinIsland: Island {
	static let name = "styled-pin"

	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(
			tag: .span,
			attributes: [.styled(fallbackStyle)],
			children: .text(input)
		)
	}
}

// MARK: - mutex re-entry probes
//
// the re-entry probes are synchronous and deterministic: `isLockAvailable`
// uses `withLockIfAvailable` on the table's own lock, so inside the callback a
// probe can check the lock is free and then re-enter the table on this thread.
// under the old shape (callback inside `withLock`) the check is `false` and no
// thread ever blocks — no worker thread, no timeout, no load-dependent flake.

/// an island whose `handle` re-enters the region table from inside the callback.
private struct HandleProbeIsland: InteractiveIsland {
	static let name = "handle-probe"

	typealias State = Int

	final class Hooks: Sendable {
		let table: Mutex<InteractiveRegionTable<HandleProbeIsland>?> = Mutex(nil)
		let reentered: Mutex<Bool> = Mutex(false)
	}

	static let hooks = Hooks()

	static func initialState(from input: String) -> Int { 0 }

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state)\">\(state)</b>")).viewNode
	}

	static func handle(_ event: HostEvent, state: inout Int, host: inout some HostSink) {
		state += 1
		guard let table = hooks.table.withLock({ $0 }), table.isLockAvailable else { return }
		// the lock is free here: under the old shape (callback inside
		// `withLock`) `isLockAvailable` is false, so the probe reports nothing.
		_ = table.render(region: "probe-other", input: "0", width: nil)
		hooks.reentered.withLock { $0 = true }
	}
}

/// an island whose `render` re-enters the region table from another thread.
private struct RenderProbeIsland: InteractiveIsland {
	static let name = "render-probe"

	typealias State = Int

	final class Hooks: Sendable {
		let table: Mutex<InteractiveRegionTable<RenderProbeIsland>?> = Mutex(nil)
		let reentered: Mutex<Bool> = Mutex(false)
	}

	static let hooks = Hooks()

	static func initialState(from input: String) -> Int { 0 }

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state)\">\(state)</b>")).viewNode
	}

	static func render(_ state: Int, host: inout some HostSink) {
		guard let table = hooks.table.withLock({ $0 }), table.isLockAvailable else { return }
		_ = table.render(region: "probe-other", input: "0", width: nil)
		hooks.reentered.withLock { $0 = true }
	}
}

// MARK: - concurrent commit probe

/// the action a background dispatch fires while `handle` is out.
private struct ClobberStep: DecodableAction {
	static let family = "clobber"

	init() {}

	init?(parts: [ActionPart]) {
		self.init()
	}
}

/// an island whose `handle` steps the state by one while a background dispatch
/// steps the same region by a hundred: the revision guard must keep the
/// dispatch's state instead of overwriting it with the handle's stale step.
private struct ClobberProbeIsland: InteractiveIsland {
	static let name = "clobber-probe"

	typealias State = Int
	typealias Action = ClobberStep

	final class Hooks: Sendable {
		let table: Mutex<InteractiveRegionTable<ClobberProbeIsland>?> = Mutex(nil)
		let dispatched: Mutex<Bool> = Mutex(false)
	}

	static let hooks = Hooks()

	static func initialState(from input: String) -> Int { 0 }

	static func reduce(_ state: inout Int, action: ClobberStep) {
		state += 100
	}

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b data-count=\"\(state)\">\(state)</b>")).viewNode
	}

	static func handle(_ event: HostEvent, state: inout Int, host: inout some HostSink) {
		state += 1
		guard let table = hooks.table.withLock({ $0 }), table.isLockAvailable else { return }
		// the lock is free during the callback, so the background dispatch runs
		// synchronously here: it steps the region to 100 and advances the
		// revision while `handle` still holds its snapshot's state (1).
		let html = table.dispatch(region: "probe", wireAction: "clobber~step", value: nil)
		hooks.dispatched.withLock { $0 = html != nil }
	}
}

// MARK: - the suite

@Suite("island walk and region mutex")
struct IslandWalkAndMutexTests {
	// MARK: byte identity

	@Test("a static region's rendered bytes are the region div around its fallback")
	func staticRegionBytesArePinned() {
		let html = IslandView(MarkupPinIsland.self, input: "abc").markup.html
		let expected =
			"<div data-webui-island=\"markup-pin\" data-webui-island-resize=\"true\""
			+ " data-webui-args='{&quot;input&quot;:&quot;abc&quot;}'><span>pin abc</span></div>"
		#expect(html == expected)
	}

	@Test("an interactive region's rendered bytes are the region div around its first paint")
	func interactiveRegionBytesArePinned() {
		let html = IslandView(WalkPinCounterIsland.self, input: "3").markup.html
		let expected =
			"<div data-webui-island=\"walk-pin\""
			+ " data-webui-args='{&quot;input&quot;:&quot;3&quot;}'><b data-count=\"3\">3</b></div>"
		#expect(html == expected)
	}

	@Test("a hostile input is escaped exactly once in the args attribute and in the body")
	func hostileArgsStayEscaped() {
		let html = IslandView(MarkupPinIsland.self, input: "a'b\"<c>&").markup.html
		let expected =
			"<div data-webui-island=\"markup-pin\" data-webui-island-resize=\"true\""
			+ " data-webui-args='{&quot;input&quot;:&quot;a&#39;b\\&quot;&lt;c&gt;&amp;&quot;}'"
			+ "><span>pin a&#39;b&quot;&lt;c&gt;&amp;</span></div>"
		#expect(html == expected)
	}

	// MARK: laziness

	@Test("IslandView builds its fallback body only when the view is rendered")
	func islandViewBodyIsWalkLazy() {
		let before = LazyProbe.counter.count
		let view = IslandView(LazyPinIsland.self, input: "x")
		#expect(LazyProbe.counter.count == before, "constructing the view must not run I.body")
		let html = view.markup.html
		#expect(LazyProbe.counter.count == before + 1)
		#expect(html.contains("<span>x</span>"))
	}

	@Test("an interactive IslandView seeds its state lazily too")
	func interactiveIslandViewBodyIsWalkLazy() {
		let html = IslandView(WalkPinCounterIsland.self, input: "7").markup.html
		#expect(html.contains("<b data-count=\"7\">7</b>"))
	}

	@Test("the fallback body runs inside the render context")
	func islandViewBodyRunsInsideRenderContext() {
		ContextProbe.sawContext.withLock { $0 = nil }
		let context = RenderContext(router: EventRouter())
		_ = RenderContext.$current.withValue(context) {
			IslandView(ContextPinIsland.self, input: "x").markup.html
		}
		#expect(ContextProbe.sawContext.withLock { $0 } == true,
			"the lazy body must see the pass's RenderContext")
	}

	@Test("the walk harvests the styles the fallback body declares")
	func fallbackStylesAreHarvested() {
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		IslandView(StyledPinIsland.self, input: "x").viewNode.render(into: &buffer, harvesting: &manifest)
		let styles = manifest?.styles.map { $0.token } ?? []
		#expect(styles.contains(fallbackStyle.token),
			"the fallback's style node must reach the manifest, not vanish into markup bytes")
	}

	// MARK: mutex release

	@Test("InteractiveRegionTable.handle releases its lock before the island callback")
	func handleReleasesLockBeforeCallback() {
		let table = InteractiveRegionTable<HandleProbeIsland>()
		_ = table.render(region: "probe", input: "0", width: nil)
		HandleProbeIsland.hooks.table.withLock { $0 = table }
		HandleProbeIsland.hooks.reentered.withLock { $0 = false }
		defer { HandleProbeIsland.hooks.table.withLock { $0 = nil } }

		let bytes = HostEvent.timer(slot: 1).encode()
		let result = bytes.withUnsafeBufferPointer { buffer in
			table.handle(
				channel: EventChannel.timer.rawValue,
				pointer: buffer.baseAddress,
				length: buffer.count
			)
		}
		#expect(result == 1)
		#expect(HandleProbeIsland.hooks.reentered.withLock { $0 },
			"a background re-entry must acquire the table while handle is in the callback")
		#expect(table.render(region: "probe", input: "0", width: nil).contains("data-count=\"1\""))
	}

	@Test("InteractiveRegionTable.renderHost releases its lock before the island callback")
	func renderHostReleasesLockBeforeCallback() {
		let table = InteractiveRegionTable<RenderProbeIsland>()
		_ = table.render(region: "probe", input: "0", width: nil)
		RenderProbeIsland.hooks.table.withLock { $0 = table }
		RenderProbeIsland.hooks.reentered.withLock { $0 = false }
		defer { RenderProbeIsland.hooks.table.withLock { $0 = nil } }

		let rendered = table.renderHost(nowMilliseconds: 0)
		#expect(rendered == 1)
		#expect(RenderProbeIsland.hooks.reentered.withLock { $0 },
			"a background re-entry must acquire the table while renderHost is in the callback")
	}

	@Test("a concurrent dispatch is not clobbered by a handle's stale write-back")
	func concurrentDispatchWinsOverStaleWriteBack() {
		let table = InteractiveRegionTable<ClobberProbeIsland>()
		_ = table.render(region: "probe", input: "0", width: nil)
		ClobberProbeIsland.hooks.table.withLock { $0 = table }
		ClobberProbeIsland.hooks.dispatched.withLock { $0 = false }
		defer { ClobberProbeIsland.hooks.table.withLock { $0 = nil } }

		let bytes = HostEvent.timer(slot: 1).encode()
		let result = bytes.withUnsafeBufferPointer { buffer in
			table.handle(
				channel: EventChannel.timer.rawValue,
				pointer: buffer.baseAddress,
				length: buffer.count
			)
		}
		#expect(result == 1)
		#expect(ClobberProbeIsland.hooks.dispatched.withLock { $0 },
			"the background dispatch must have run while handle was in its callback")
		// the dispatch stepped the state to 100 while `handle` was out; the
		// handle's stale step (1) is dropped because the revision moved.
		let html = table.render(region: "probe", input: "0", width: nil)
		#expect(html.contains("data-count=\"100\""), "html was \(html)")
	}
}
