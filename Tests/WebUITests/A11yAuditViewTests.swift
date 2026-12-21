import Synchronization
import Testing
import WebUI
import WebUIDesignSystem

// S-B13: `A11yAudit.audit(_ view:)` and `audit(_ node:)` audit a view's own
// bytes. the view materializes its `viewNode` and renders through the arena
// walk (the harvesting pass a page render takes) into a buffer — no
// `.markup.html` render, and no raw-render site for arena-backed content, so
// the lost-styled-class warning cannot fire.

/// a counter installed as the environment's lost-styled-class hook, so the
/// trigger is counted rather than logged (the host hook's warn-once latch is
/// process-wide).
private extension RenderEnvironment {
	static func countingLostClass(_ record: @escaping @Sendable () -> Void) -> RenderEnvironment {
		let base = RenderEnvironment.current ?? RenderEnvironment(
			controlAttributes: { _, _ in [] },
			formWithoutRenderPass: {}
		)
		return RenderEnvironment(
			controlAttributes: base.controlAttributes,
			scopedControlAttributes: base.scopedControlAttributes,
			formWithoutRenderPass: base.formWithoutRenderPass,
			duplicateControlID: base.duplicateControlID,
			lostStyledClassInRawRender: { _ in record() }
		)
	}
}

@Suite("A11y audit from a view", .serialized)
struct A11yAuditViewTests {

	@Test("an audited view reports the same findings as auditing its html")
	func viewFindingsMatchHtml() {
		let broken = Div {
			VoidElement(.input, [.type("text")])
			Element(.button, [.type("button")]) {
				Element(.span, [.aria([.hidden(.yes)])]) { Text("×") }
			}
		}
		let fromHtml = A11yAudit.audit(broken.markup.html)
		let fromView = A11yAudit.audit(broken)
		#expect(Set(fromHtml.map(\.rule)) == [A11yAudit.controlNoLabel, A11yAudit.buttonNoName])
		#expect(fromView == fromHtml)
	}

	@Test("a clean view yields no findings")
	func cleanViewIsEmpty() {
		let clean = Div {
			Element(.label, [.for("name")]) { Text("Name") }
			VoidElement(.input, [.id("name"), .type("text")])
		}
		#expect(A11yAudit.audit(clean).isEmpty)
	}

	@Test("auditing a ViewNode equals auditing the view that built it")
	func nodeEqualsView() {
		let view = Div { VoidElement(.input, [.type("text")]) }
		#expect(A11yAudit.audit(view.viewNode) == A11yAudit.audit(view))

		let node = Text("").role(.button)
		#expect(A11yAudit.audit(node).contains { $0.rule == A11yAudit.buttonNoName })
		#expect(A11yAudit.audit(node) == A11yAudit.audit(node.markup.html))
	}

	@Test("the view audit modifier shares the same route")
	func auditModifierAgrees() {
		let broken = Div { VoidElement(.input, [.type("text")]) }
		#expect(broken.a11yAudit() == A11yAudit.audit(broken))
		#expect(broken.a11yAudit() == A11yAudit.audit(broken.markup.html))
	}

	@Test("the audit pass emits no lost-styled-class report for styled content")
	func noLostStyledClassReport() {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("a11y-audit-view"))
		let base = RenderEnvironment.current
		let hits = Mutex(0)
		RenderEnvironment.install(RenderEnvironment.countingLostClass {
			hits.withLock { $0 += 1 }
		})
		defer {
			if let base { RenderEnvironment.install(base) }
		}
		let styled: ViewNode = Div { Text("styled") }.styled(Style([.padding(2)]))
		let view = Div {
			styled
			VoidElement(.input, [.type("text")])
		}
		let findings = RenderContext.$current.withValue(context) {
			A11yAudit.audit(view)
		}
		#expect(findings.contains { $0.rule == A11yAudit.controlNoLabel })
		// the styled element's w- class is harvested from its attribute bag, not
		// reported lost by a raw-render site.
		#expect(hits.withLock { $0 } == 0)
	}
}
