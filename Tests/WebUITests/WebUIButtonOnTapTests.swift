import Testing
import WebUI
import WebUIDesignSystem

// MARK: - core Button tap wiring
//
// the deprecated design-system button shipped its own `onTap` self-wiring; the
// canonical door is core `Button` plus either the STABLE-id fragments modifier
// or the inline `action:` binding. the two doors differ in one way worth
// pinning: the modifier registers only inside a render pass and drops the
// routing pair outside one, while a binding with an id ships the pair always.

@Suite("Button tap wiring", .serialized)
struct WebUIButtonOnTapTests {
	@Test(".on under a stable id self-wires and registers the handler")
	func selfWires() {
		let router = EventRouter()
		let handler: OutcomeHandler = { _ in .fragments([]) }
		let html = renderIn(router) {
			Button("Go", id: "btn-go").on(.click, id: "btn-go", outcome: handler)
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "btn-go").value)\""))
		#expect(html.contains("data-event=\"click\""))
		#expect(router.handlerCount == 1)
	}

	@Test("a button with no handler stays static")
	func staticByDefault() {
		let router = EventRouter()
		let html = renderIn(router) {
			Button("Go", id: "btn-go")
		}
		#expect(!html.contains("data-component-id"))
		#expect(router.handlerCount == 0)
	}

	@Test("a context-free re-render re-emits the anchor without re-registering")
	func reRenderSurvives() {
		let router = EventRouter()
		let handler: RefreshAction = {}
		let first = renderIn(router) {
			Button("Go", id: "btn-go", action: handler)
		}
		// the handler-producing re-render has no RenderContext (the page-build
		// registration persists), so the anchor must re-emit identically. a
		// binding with an id ships its pair outside a pass; the fragments
		// modifier documents the opposite and warns, so the binding is the door
		// this case pins.
		let second = renderSansContext {
			Button("Go", id: "btn-go", action: handler)
		}
		#expect(first.contains("data-component-id=\"\(ComponentID(seed: "btn-go").value)\""))
		#expect(second.contains("data-component-id=\"\(ComponentID(seed: "btn-go").value)\""))
		#expect(router.handlerCount == 1)
	}

	@Test("an action without an id mints a component id from the render context")
	func mintsWhenIdNil() {
		let router = EventRouter()
		let handler: RefreshAction = {}
		let html = renderIn(router) {
			Button("Go", action: handler)
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""))
		#expect(router.handlerCount == 1)
	}

	// helpers
	private func renderIn<R: View>(_ router: EventRouter, _ build: () -> R) -> String {
		let ctx = RenderContext(router: router)
		return RenderContext.$current.withValue(ctx) { build().markup.html }
	}

	private func renderSansContext<R: View>(_ build: () -> R) -> String {
		build().markup.html
	}
}
