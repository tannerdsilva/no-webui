import Synchronization
import Testing
import WebUI
import WebUIBlocks

// MARK: - raw-render lost-styled-class diagnostic
//
// a non-harvesting raw-render site (a `Text` bridged through `View.viewNode`,
// a render-time modifier wrapper) writes bytes the walk does not inspect. the
// warning fires only for a `w-…` token the pass harvested no rule for: a style
// the site's own attribute bag records, or a catalog beside the subtree records,
// is answered by the served sheet and is not lost.

/// a counter the test installs as the environment's lost-styled-class hook.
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

@Suite("lost styled class", .serialized)
struct LostStyledClassTests {

	/// run `body` under a counting environment and return the report count.
	private func reports(harvesting: Bool, _ body: (inout HTMLBuffer, inout DocumentManifest?) -> Void) -> Int {
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("lost-\(harvesting)"))
		let base = RenderEnvironment.current
		let hits = Mutex(0)
		RenderEnvironment.install(RenderEnvironment.countingLostClass {
			hits.withLock { $0 += 1 }
		})
		defer {
			if let base { RenderEnvironment.install(base) }
		}
		let buffer = HTMLBuffer()
		let manifest: DocumentManifest? = harvesting ? DocumentManifest() : nil
		_ = RenderContext.$current.withValue(context) {
			var buffer = buffer
			var manifest = manifest
			body(&buffer, &manifest)
			return buffer
		}
		return hits.withLock { $0 }
	}

	@Test("rendering the showcase emits zero lost-styled-class reports")
	func showcaseHasNoLostStyledClass() {
		// the plain `.markup` door (the snapshot test's path): no manifest, the
		// site bags answer the classes their bytes carry
		let plain = reports(harvesting: false) { buffer, _ in
			ShowcasePage(state: ShowcaseState()).render(into: &buffer)
		}
		#expect(plain == 0)
		// the document-assembly door: the harvesting walk records every style
		let harvested = reports(harvesting: true) { buffer, manifest in
			ShowcasePage(state: ShowcaseState()).viewNode.render(into: &buffer, harvesting: &manifest)
		}
		#expect(harvested == 0)
	}

	@Test("a raw render naming a class no rule declares still reports once")
	func madeUpStyledClassWarns() {
		let plain = reports(harvesting: false) { buffer, _ in
			ViewNode.rawRender { buffer in
				buffer.append(#"<div class="w-zzzzzzzz">no rule</div>"#)
			}.render(into: &buffer)
		}
		#expect(plain == 1)
		let harvested = reports(harvesting: true) { buffer, manifest in
			ViewNode.rawRender { buffer in
				buffer.append(#"<div class="w-zzzzzzzz">no rule</div>"#)
			}.render(into: &buffer, harvesting: &manifest)
		}
		#expect(harvested == 1)
	}

	@Test("a class the site's own bag harvests produces zero reports")
	func harvestedAttributeBagIsSilent() {
		let style = Style([.fontSize(.lg)])
		let plain = reports(harvesting: false) { buffer, _ in
			Text("styled").styled(style).render(into: &buffer)
		}
		#expect(plain == 0)
		let harvested = reports(harvesting: true) { buffer, manifest in
			Text("styled").styled(style).render(into: &buffer, harvesting: &manifest)
		}
		#expect(harvested == 0)
	}

	@Test("a class a catalog declares later in the same pass produces zero reports")
	func catalogLaterInPassIsSilent() {
		let style = Style([.fontSize(.lg)])
		let token = style.token.cssClass
		let node = ViewNode.group([
			ViewNode.rawRender { buffer in
				buffer.append(#"<div class="\#(token)">catalogued</div>"#)
			},
			ViewNode.styleScope([style], children: .empty),
		])
		let harvested = reports(harvesting: true) { buffer, manifest in
			node.render(into: &buffer, harvesting: &manifest)
		}
		#expect(harvested == 0)
	}

	@Test("a class no catalog declares in a harvesting pass still reports once")
	func undeclaredInHarvestingPassWarns() {
		let node = ViewNode.group([
			ViewNode.rawRender { buffer in
				buffer.append(#"<div class="w-zzzzzzzz">no rule</div>"#)
			},
			ViewNode.styleScope([Style([.fontSize(.lg)])], children: .empty),
		])
		let harvested = reports(harvesting: true) { buffer, manifest in
			node.render(into: &buffer, harvesting: &manifest)
		}
		#expect(harvested == 1)
	}
}
