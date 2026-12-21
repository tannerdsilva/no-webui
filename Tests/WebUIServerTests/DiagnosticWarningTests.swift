import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIDesignSystem

// MARK: - diagnostics: sheet-aware lost-styled-class warning
//
// the raw-render warning fires only for a whole class-attribute token of the
// styled shape (`w-` + 8 base36) that the shipped sheet does not already
// declare: a longer class name or a run of text that happens to contain `w-`
// is not a missing rule, and a class the sheet declares (`card`) never warns.

/// a counter the test installs as the environment's lost-styled-class hook, so
/// the trigger is counted rather than logged (the host hook's warn-once latch
/// is process-wide).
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

@Suite("diagnostic warnings", .serialized)
struct DiagnosticWarningTests {

	// MARK: the byte scan

	@Test("the styled-class scan reads whole class-attribute tokens only")
	func styledClassScanIsExact() {
		var buffer = HTMLBuffer()
		buffer.append(#"<div class="view-workspace card">plain text w-aaaaaaaa here</div>"#)
		buffer.append(#"<span class="w-abc12345 button">styled</span>"#)
		buffer.append(#"<p class='w-zzzzzzzz'>single-quoted</p>"#)
		let tokens = buffer.styledClassTokens(after: 0)
		#expect(tokens == ["w-abc12345", "w-zzzzzzzz"])
	}

	@Test("the styled-class scan starts at the mark")
	func styledClassScanHonoursMark() {
		var buffer = HTMLBuffer()
		buffer.append(#"<i class="w-aaaaaaaa"></i>"#)
		let mark = buffer.mark
		buffer.append(#"<i class="w-bbbbbbbb"></i>"#)
		#expect(buffer.styledClassTokens(after: mark) == ["w-bbbbbbbb"])
	}

	// MARK: the warning trigger

	/// render `html` through a non-harvesting raw-render site under a counting
	/// environment and return how many lost-styled-class reports it produced.
	private func lostClassReports(forRaw html: String) -> Int {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("diag-\(html.count)"))
		let base = RenderEnvironment.current
		let hits = Mutex(0)
		RenderEnvironment.install(RenderEnvironment.countingLostClass {
			hits.withLock { $0 += 1 }
		})
		defer {
			if let base { RenderEnvironment.install(base) }
		}
		let node = ViewNode.rawRender { buffer in
			buffer.append(html)
		}
		_ = RenderContext.$current.withValue(context) { node.markup }
		return hits.withLock { $0 }
	}

	@Test("a real sheet class on a raw render produces zero warnings")
	func sheetClassNeverWarns() {
		#expect(lostClassReports(forRaw: #"<div class="card button">ok</div>"#) == 0)
		#expect(lostClassReports(forRaw: #"<div class="view-workspace">longer class</div>"#) == 0)
		#expect(lostClassReports(forRaw: "plain text w-aaaaaaaa without a class attribute") == 0)
		// a longer class name that merely starts with a styled-shaped token is not
		// a missing rule: only the exact `w-` + 8 token counts
		#expect(lostClassReports(forRaw: #"<div class="w-abc12345-extra">longer</div>"#) == 0)
	}

	@Test("a made-up styled class still warns")
	func madeUpStyledClassWarns() {
		#expect(lostClassReports(forRaw: #"<div class="w-zzzzzzzz">no rule</div>"#) == 1)
	}
}
