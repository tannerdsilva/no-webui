import Synchronization
import Testing
import WebUI
@testable import WebUIWire

// MARK: - arena-native `.control`
//
// the `View.control` door settles one `ControlBinding` onto the view's own
// node instead of wrapping the content in a non-harvesting `rawRender` node.
// the difference is visible in the document manifest: a `.styled(...)` chain
// followed by `.control(...)` harvests its rule and emits no lost-styled-class
// report, and the node tree carries no `.rawRender` wrapper at all.

/// a counter the test installs as the environment's lost-styled-class hook.
private extension RenderEnvironment {
	static func arenaCountingLostClass(_ record: @escaping @Sendable () -> Void) -> RenderEnvironment {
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

@Suite("arena control fold", .serialized)
struct ArenaControlFoldTests {

	private static let style = Style([.padding(4)])
	private static let secondStyle = Style([.margin(CSSLength.px(8))])

	/// how many `.rawRender` nodes the node's own arena holds.
	private static func rawRenderNodeCount(_ node: ViewNode) -> Int {
		guard let payload = node.chunk?.snapshot() else { return 0 }
		return payload.nodes.reduce(0) { count, arenaNode in
			if case .rawRender = arenaNode { return count + 1 }
			return count
		}
	}

	/// one harvested render under a counting lost-styled-class environment.
	private static func render(
		_ node: ViewNode,
		context: RenderContext
	) -> (html: String, manifest: DocumentManifest?, lostReports: Int) {
		let hits = Mutex(0)
		let counting = RenderEnvironment.arenaCountingLostClass {
			hits.withLock { $0 += 1 }
		}
		return RenderEnvironment.$taskLocal.withValue(counting) {
			var manifest: DocumentManifest? = DocumentManifest()
			var buffer = HTMLBuffer()
			RenderContext.$current.withValue(context) {
				node.render(into: &buffer, harvesting: &manifest)
			}
			return (String(decoding: buffer.bytes, as: UTF8.self), manifest, hits.withLock { $0 })
		}
	}

	// MARK: - style harvest + routing pair

	@Test("a styled control harvests its rule, emits no raw-render node and routes")
	func styledControlHarvestsAndRoutes() async throws {
		let router = EventRouter()
		let session = RenderSessionID("arena-control-fold")
		let context = RenderContext(router: router, session: session)
		let style = Self.style
		let component = ComponentID(seed: "save-btn")

		let bare = Div { Text("Save") }.styled(style)
		let node = bare.control(id: "save-btn") { _ in .refresh }

		#expect(
			Self.rawRenderNodeCount(node) == Self.rawRenderNodeCount(bare),
			"the control wrapped its content in an extra raw-render node"
		)

		let rendered = Self.render(node, context: context)
		#expect(
			rendered.html == "<div class=\"\(style.token.cssClass)\" data-component-id=\"\(component.value)\" data-event=\"click\">Save</div>",
			"got: \(rendered.html)"
		)

		let manifest = try #require(rendered.manifest)
		#expect(!manifest.styles.isEmpty, "the style was not harvested into the manifest")
		#expect(manifest.styles.contains { $0.token == style.token })
		#expect(manifest.compiledStyles.css.contains(".\(style.token.cssClass){padding:var(--space-4);}"))
		#expect(rendered.lostReports == 0, "the raw-render path reported a lost styled class")

		#expect(router.handlerCount(in: session) == 1, "the control did not register its handler")
		let outcome = await router.dispatch(
			EventData(component: component, event: .click),
			in: session
		)
		if case .refresh = outcome {
			// the handler ran
		} else {
			Issue.record("expected the registered handler's .refresh, got \(outcome)")
		}
	}

	// MARK: - copy-on-write isolation + multi-modifier chain

	@Test("a control derived from a styled node leaves the base untouched")
	func controlSettleStaysCopyOnWrite() {
		let base = Div { Text("x") }.styled(Self.style)
		let wired = base.control(id: "x") { _ in .refresh }

		#expect(base.markup.html == "<div class=\"\(Self.style.token.cssClass)\">x</div>", "got: \(base.markup.html)")
		#expect(
			wired.markup.html == "<div class=\"\(Self.style.token.cssClass)\" data-component-id=\"\(ComponentID(seed: "x").value)\" data-event=\"click\">x</div>",
			"got: \(wired.markup.html)"
		)
	}

	@Test("a styled chain followed by control keeps both styles and registers the handler")
	func styledChainThenControlPreservesBothStyles() async throws {
		let router = EventRouter()
		let session = RenderSessionID("arena-control-chain")
		let context = RenderContext(router: router, session: session)
		let first = Self.style
		let second = Self.secondStyle
		let component = ComponentID(seed: "x")

		let bare = Div { Text("Save") }
			.styled(first)
			.styled(second)
		let node = bare.control(id: "x") { _ in .refresh }

		#expect(
			Self.rawRenderNodeCount(node) == Self.rawRenderNodeCount(bare),
			"the chained control wrapped its content in an extra raw-render node"
		)

		let rendered = Self.render(node, context: context)
		#expect(
			rendered.html == "<div class=\"\(first.token.cssClass) \(second.token.cssClass)\" data-component-id=\"\(component.value)\" data-event=\"click\">Save</div>",
			"got: \(rendered.html)"
		)

		let manifest = try #require(rendered.manifest)
		#expect(manifest.styles.contains { $0.token == first.token })
		#expect(manifest.styles.contains { $0.token == second.token })
		#expect(rendered.lostReports == 0)

		#expect(router.handlerCount(in: session) == 1)
		let outcome = await router.dispatch(
			EventData(component: component, event: .click),
			in: session
		)
		if case .refresh = outcome {
			// the handler ran
		} else {
			Issue.record("expected the registered handler's .refresh, got \(outcome)")
		}
	}
}
