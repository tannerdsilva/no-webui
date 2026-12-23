import Logging
import Synchronization
import Testing
@testable import WebUI

// MARK: - ControlAudit (C1 §3.4)
//
// `emittedControlIDs` reads the raw routing values out of a fragment's html;
// `auditEmittedControls` names each minted id that has no handler in the
// session or the host table; `hasHandler` is the read side both share.

/// keeps every warning `RenderDiagnostics` emits through the global logger, so
/// the "audit warns" assertion is a captured line rather than a claim.
private final class WarningRecorder: LogHandler, Sendable {
	private struct Store: Sendable {
		var metadata: Logger.Metadata = [:]
		var lines: [String] = []
	}
	private let store = Mutex(Store())
	private let level = Mutex(Logger.Level.trace)

	init() {}

	var metadata: Logger.Metadata {
		get { store.withLock { $0.metadata } }
		set { store.withLock { $0.metadata = newValue } }
	}

	var logLevel: Logger.Level {
		get { level.withLock { $0 } }
		set { level.withLock { $0 = newValue } }
	}

	subscript(metadataKey key: String) -> Logger.Metadata.Value? {
		get { store.withLock { $0.metadata[key] } }
		set { store.withLock { $0.metadata[key] = newValue } }
	}

	func log(event: LogEvent) {
		store.withLock { $0.lines.append(event.message.description) }
	}

	var lines: [String] { store.withLock { $0.lines } }

	func saw(_ needle: String) -> Bool {
		lines.contains { $0.contains(needle) }
	}
}

/// the process-wide render-diagnostics capture: swift-log bootstraps once per
/// process, and only the fail-closed warning labels (`webui.render`, and the
/// `webui.menu` / `webui.dialog` shell warnings) are captured — every other
/// label keeps the default stderr handler.
private enum RenderWarningCapture {
	static let recorder = WarningRecorder()
	static let bootstrapped: Void = {
		LoggingSystem.bootstrap { label -> any LogHandler in
			if label == "webui.render" || label == "webui.menu" || label == "webui.dialog" { return recorder }
			return StreamLogHandler.standardError(label: label)
		}
	}()

	static func activate() { _ = bootstrapped }
}

@Suite("ControlAudit")
struct ControlAuditTests {

	// MARK: emittedControlIDs

	@Test("emittedControlIDs keeps first-occurrence order and de-duplicates")
	func emittedControlIDsOrderAndDedupe() {
		let html = """
		<div data-component-id="i-first"></div>
		<span data-component-id="i-second" data-event="click"></span>
		<button data-component-id="i-first">again</button>
		"""
		#expect(emittedControlIDs(in: html) == ["i-first", "i-second"])
	}

	@Test("emittedControlIDs decodes entities with &amp; decoded last")
	func emittedControlIDsDecodeEntities() {
		let html = """
		<a data-component-id="a&amp;b"></a><a data-component-id="c&lt;d"></a><a data-component-id="e&gt;f"></a><a data-component-id="g&quot;h"></a><a data-component-id="i&#39;j"></a><a data-component-id="k&amp;lt;l"></a>
		"""
		#expect(emittedControlIDs(in: html) == ["a&b", "c<d", "e>f", "g\"h", "i'j", "k&lt;l"])
	}

	@Test("emittedControlIDs ignores html without a complete routing attribute")
	func emittedControlIDsIgnoresNonMatches() {
		#expect(emittedControlIDs(in: "<div class=\"x\"></div>").isEmpty)
		#expect(emittedControlIDs(in: "data-component-id=\"unterminated").isEmpty)
		#expect(emittedControlIDs(in: "").isEmpty)
	}

	// MARK: hasHandler

	@Test("hasHandler sees the session table and the host table")
	func hasHandlerSeesBothTables() {
		let router = EventRouter()
		let session = RenderSessionID("audit-session")
		let other = RenderSessionID("audit-other")
		let id = ComponentID(seed: "audit-control")
		#expect(!router.hasHandler(for: id, in: session))
		router.register(outcome: { _ in .refresh }, for: id, in: session)
		#expect(router.hasHandler(for: id, in: session))
		#expect(!router.hasHandler(for: id, in: other))

		let hostID = ComponentID(seed: "audit-host-control")
		#expect(!router.hasHandler(for: hostID, in: other))
		let hostRegistered = router.register(outcome: { _ in .refresh }, for: hostID)
		#expect(hostRegistered)
		#expect(router.hasHandler(for: hostID, in: other))
	}

	// MARK: auditEmittedControls

	@Test("audit warns once for an unknown minted fragment control")
	func auditWarnsOnceForUnknownMintedControl() {
		RenderWarningCapture.activate()
		let router = EventRouter()
		let session = RenderSessionID("audit-frag")
		let missing = ComponentID(seed: "audit-missing-fragment")
		let registered = ComponentID(seed: "audit-registered-fragment")
		router.register(outcome: { _ in .refresh }, for: registered, in: session)
		let html = "<button data-component-id=\"\(missing.value)\"></button>"
			+ "<button data-component-id=\"\(registered.value)\"></button>"
			+ "<button data-component-id=\"readable-only\"></button>"
		let fragments = [FragmentUpdate(id: "wrap", html: html)]
		auditEmittedControls(in: fragments, router: router, session: session)
		auditEmittedControls(in: fragments, router: router, session: session)

		let recorder = RenderWarningCapture.recorder
		#expect(recorder.saw("fragment emits data-component-id=\"\(missing.value)\" with no registered handler"))
		#expect(!recorder.saw("\(registered.value)\" with no registered handler"))
		#expect(!recorder.saw("readable-only\" with no registered handler"))
		let lines = recorder.lines.filter { $0.contains(missing.value) }
		#expect(lines.count == 1, "warnOnce latches once per id, got \(lines.count) line(s)")
	}

	@Test("the outcome overload audits fragments and fail fallbacks")
	func auditOutcomeOverload() {
		RenderWarningCapture.activate()
		let router = EventRouter()
		let session = RenderSessionID("audit-outcome")
		let fragmentID = ComponentID(seed: "audit-outcome-fragment")
		let fallbackID = ComponentID(seed: "audit-outcome-fallback")
		let hostID = ComponentID(seed: "audit-outcome-host")
		let hostRegistered = router.register(outcome: { _ in .refresh }, for: hostID)
		#expect(hostRegistered)

		auditEmittedControls(
			in: .fragments([FragmentUpdate(id: "a", html: "<b data-component-id=\"\(fragmentID.value)\"></b>")]),
			router: router,
			session: session
		)
		auditEmittedControls(
			in: .fail(
				code: "handler",
				message: "boom",
				fallback: [FragmentUpdate(id: "b", html: "<b data-component-id=\"\(fallbackID.value)\"></b>")]
			),
			router: router,
			session: session
		)
		auditEmittedControls(
			in: .fragments([FragmentUpdate(id: "c", html: "<b data-component-id=\"\(hostID.value)\"></b>")]),
			router: router,
			session: session
		)
		auditEmittedControls(in: .refresh, router: router, session: session)

		let recorder = RenderWarningCapture.recorder
		#expect(recorder.saw("\(fragmentID.value)\" with no registered handler"))
		#expect(recorder.saw("\(fallbackID.value)\" with no registered handler"))
		#expect(!recorder.saw("\(hostID.value)\" with no registered handler"))
	}

	// MARK: - the fail-closed overlay warnings

	@Test("Menu warns unconditionally when an item tree declares nested submenu rows")
	func menuWarnsOnNestedSubmenuRows() {
		RenderWarningCapture.activate()
		let recorder = RenderWarningCapture.recorder
		let id = "wa-g1fix-nested-menu"
		let before = recorder.lines.count
		let html = Menu(
			items: [MenuItem<String>("File", submenuItems: [MenuItem<String>("New")])],
			id: id
		).markup.html
		#expect(!html.contains("submenu"), "the nested panel shipped: \(html)")
		let lines = recorder.lines.dropFirst(before).filter { $0.contains(id) }
		#expect(
			lines.contains { $0.contains("submenuItems") },
			"no submenu warning named the root: \(recorder.lines.dropFirst(before))"
		)
	}

	@Test("Dialog warns unconditionally when its overlay class names modal-overlay")
	func dialogWarnsOnModalOverlay() {
		RenderWarningCapture.activate()
		let recorder = RenderWarningCapture.recorder
		let id = "wa-g1fix-modal-overlay"
		let before = recorder.lines.count
		let html = Dialog(id: id, titleID: "t1", overlayClass: ClassName("modal-overlay")) { Text("body") }.markup.html
		#expect(html.contains("class=\"modal-overlay\" id=\"\(id)\""), "the shell bytes moved: \(html)")
		let lines = recorder.lines.dropFirst(before).filter { $0.contains(id) }
		#expect(
			lines.contains { $0.contains("WebUILightbox(modal: true)") },
			"no migration warning named the dialog: \(recorder.lines.dropFirst(before))"
		)
		// a class-free dialog is not the retired trap shape: no warning.
		let quiet = Dialog(id: "wa-g1fix-plain-dialog", titleID: "t2") { Text("body") }.markup.html
		#expect(quiet.contains("id=\"wa-g1fix-plain-dialog\""), "the plain door's bytes moved: \(quiet)")
		let quietLines = recorder.lines.dropFirst(before).filter { $0.contains("wa-g1fix-plain-dialog") }
		#expect(quietLines.isEmpty, "a class-free dialog warned: \(quietLines)")
	}
}
