import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// the S-B08 composer/toast contract.
//
// composer: `submitOnEnter:` is a parameter of all three public inits and
// ships the `SubmitOnEnter` behavior on the textarea (a form descendant, never
// the form root) — bare for the legacy rule, `plain`/`meta` by value. `nil`
// ships nothing.
//
// toast: `expiresAfter:` turns into `data-toast-expire="<ms>"`; the default
// stack placement is the fixed top-trailing corner, and the sheet carries the
// pointer-events + placement rules the stack's class names promise.

private func html(_ view: some View) -> String { view.markup.html }
private func submitOutcome(_ event: EventData) async -> HandlerOutcome { .fragments([]) }

@IDScope
enum ComposerTarget {
	case box
}

private let packageRoot = FrozenSurface.packageRoot()

private func stylesheet() throws -> String {
	try String(
		contentsOf: packageRoot.appendingPathComponent("designer/assets/design-system.css"),
		encoding: .utf8
	)
}

@Suite("composer enter-to-send and toast expiry")
struct ComposerToastTests {

	// MARK: - WebUIComposer

	@Test("the id init ships the submit gesture on the textarea")
	func composerIDInit() {
		let nilMode = html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: submitOutcome))
		#expect(!nilMode.contains("data-submit-on-enter"), "nil ships no behavior: \(nilMode)")
		let legacy = html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: submitOutcome, submitOnEnter: .legacy))
		#expect(legacy.contains(" rows=\"1\" data-submit-on-enter placeholder=\"Say\">"),
			"legacy is the bare attribute on the textarea: \(legacy)")
		let plain = html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: submitOutcome, submitOnEnter: .plain))
		#expect(plain.contains(" rows=\"1\" data-submit-on-enter=\"plain\" placeholder=\"Say\">"),
			"plain carries its mode on the textarea: \(plain)")
		let meta = html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: submitOutcome, submitOnEnter: .meta))
		#expect(meta.contains(" rows=\"1\" data-submit-on-enter=\"meta\" placeholder=\"Say\">"),
			"meta carries its mode on the textarea: \(meta)")
		let formTag = plain.split(separator: ">", maxSplits: 1).first.map(String.init) ?? ""
		#expect(!formTag.contains("data-submit-on-enter"), "the behavior never rides the form root: \(formTag)")
	}

	@Test("the target and element-id inits accept the same parameter")
	func composerTypedInits() {
		let target = html(WebUIComposer(placeholder: "Say", target: ComposerTarget.box, inputID: "box",
		                                onSubmit: submitOutcome, submitOnEnter: .plain))
		#expect(target.contains("data-submit-on-enter=\"plain\""), "the target init ships the behavior: \(target)")
		#expect(target.contains("data-component-id=\"\(ComposerTarget.box.token.domID)\""), "the target still anchors the form: \(target)")
		let element = html(WebUIComposer(placeholder: "Say", target: ElementID(), inputID: "box",
		                                 onSubmit: submitOutcome, submitOnEnter: .meta))
		#expect(element.contains("data-submit-on-enter=\"meta\""), "the element-id init ships the behavior: \(element)")
		let elementNil = html(WebUIComposer(placeholder: "Say", target: ElementID(), inputID: "box", onSubmit: submitOutcome))
		#expect(!elementNil.contains("data-submit-on-enter"), "the element-id init defaults to no behavior: \(elementNil)")
	}

	@Test("submitOnEnter sits beside clearOnSubmit without disturbing the textarea bytes")
	func composerKeepsClearOnSubmit() {
		let both = html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp",
		                              onSubmit: submitOutcome, clearOnSubmit: true, submitOnEnter: .plain))
		// WA-16: clear-on-submit is server-side (the submit wrapper answers a
		// patch that re-renders the form under a fresh box identity with the
		// focus-on-appear marker); no data-clear-on-submit marker ships, and the
		// submit gesture keeps its bytes on the textarea.
		#expect(!both.contains("data-clear-on-submit"), "the retired clear-on-submit marker shipped: \(both)")
		#expect(both.contains(" rows=\"1\" data-submit-on-enter=\"plain\" placeholder=\"Say\">"),
			"the submit gesture stays on the textarea: \(both)")
		#expect(both.contains("data-event=\"submit\""), "the form keeps its submit routing: \(both)")
	}

	@Test("the clear-on-submit handler answers a patch with a fresh box identity and the focus marker")
	func composerClearOnSubmitAnswersAFreshIdentityPatch() async throws {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: { _ in .fragments([]) }, clearOnSubmit: true).markup.html
		}
		#expect(html.contains("id=\"i1\""), "the rendered box keeps the caller's id: \(html)")
		let outcome = await router.handle(EventData(component: ComponentID(seed: "comp"), event: .submit, data: [:]))
		let clear = try #require(outcome.first(where: { $0.id == "comp" }), "the wrapper's clear patch targets the composer root")
		#expect(clear.html.contains(" data-focus-on-appear"), "the cleared box carries the core focus marker: \(clear.html)")
		#expect(!clear.html.contains("id=\"i1\""), "the cleared box renders under a fresh control key: \(clear.html)")
		#expect(clear.html.contains("name=\"message\""), "the box keeps its form field name: \(clear.html)")
	}

	@Test("an unchanged submit leaves the draft in place — no clear patch ships")
	func composerUnchangedSubmitKeepsDraft() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let composer = RenderContext.$current.withValue(context) {
			html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: { _ in .unchanged }, clearOnSubmit: true))
		}
		#expect(composer.contains("data-event=\"submit\""), "the form keeps its submit routing: \(composer)")

		let outcome = await router.handle(EventData(component: ComponentID(seed: "comp"), event: .submit, data: [:]))
		#expect(outcome.isEmpty, "a refused submit ships no clear patch, got: \(outcome.map(\.id))")

		// `.unchanged` is handled, not a failure, and silent on the wire.
		let dispatched = await router.dispatch(EventData(component: ComponentID(seed: "comp"), event: .submit, data: [:]))
		guard case .unchanged = dispatched else {
			Issue.record("the wrapper must forward the refusal, got: \(dispatched)")
			return
		}
		#expect(dispatched.wireMessages.isEmpty)
		#expect(!dispatched.isFailure)
	}

	@Test("a fragments answer still clears — the pre-existing clearing is unchanged")
	func composerFragmentsSubmitStillClears() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		_ = RenderContext.$current.withValue(context) {
			html(WebUIComposer(placeholder: "Say", inputID: "i1", id: "comp", onSubmit: { _ in .fragments([]) }, clearOnSubmit: true))
		}
		let outcome = await router.handle(EventData(component: ComponentID(seed: "comp"), event: .submit, data: [:]))
		let clear = outcome.first(where: { $0.id == "comp" })
		#expect(clear != nil, "the clear patch still ships behind .fragments, got: \(outcome.map(\.id))")
		#expect(clear?.html.contains(" data-focus-on-appear") == true, "and it is still the cleared box: \(clear?.html ?? "")")
	}

	// MARK: - WebUIToast expiry

	@Test("expiresAfter emits the millisecond ttl on the toast root")
	func toastExpiryAttribute() {
		let plain = html(WebUIToast(tone: .info, message: "saved"))
		#expect(plain.contains("<div class=\"toast toast--info\" role=\"alert\">"), "nil keeps today's bytes: \(plain)")
		#expect(!plain.contains("data-toast-expire"), "no duration, no expiry attribute: \(plain)")
		let four = html(WebUIToast(message: "saved", expiresAfter: .seconds(4)))
		#expect(four.contains("data-toast-expire=\"4000\""), "seconds convert to whole milliseconds: \(four)")
		let quarter = html(WebUIToast(message: "saved", expiresAfter: .milliseconds(250)))
		#expect(quarter.contains("data-toast-expire=\"250\""), "milliseconds pass through: \(quarter)")
		let zero = html(WebUIToast(message: "saved", expiresAfter: .seconds(0)))
		#expect(zero.contains("data-toast-expire=\"0\""), "a zero ttl is spelled, the engine arms no timer: \(zero)")
		let negative = html(WebUIToast(message: "saved", expiresAfter: .seconds(-2)))
		#expect(negative.contains("data-toast-expire=\"0\""), "a negative duration clamps to zero: \(negative)")
	}

	@Test("the ttl conversion truncates sub-millisecond fractions")
	func toastMillisecondConversion() {
		#expect(WebUIToast.milliseconds(.seconds(4)) == 4000)
		#expect(WebUIToast.milliseconds(.milliseconds(250)) == 250)
		#expect(WebUIToast.milliseconds(.microseconds(1_500)) == 1)
		#expect(WebUIToast.milliseconds(.microseconds(999)) == 0)
		#expect(WebUIToast.milliseconds(.seconds(-1)) == 0)
	}

	@Test("the expiry attribute sits after the root's identity, not on the close control")
	func toastExpiryPlacement() {
		let out = html(WebUIToast(message: "saved", id: "t1", expiresAfter: .seconds(2)))
		#expect(out.hasPrefix("<div class=\"toast toast--info\" role=\"alert\" id=\"t1\" data-toast-expire=\"2000\">"),
			"the root carries the ttl: \(out)")
		#expect(!out.contains("toast__close\" data-toast-expire"), "the close control never carries the ttl: \(out)")
	}

	// MARK: - WebUIToastStack placement

	@Test("the stack defaults to the fixed top-trailing corner")
	func toastStackDefaultPlacement() {
		let out = html(WebUIToastStack { WebUIToast(message: "a") })
		#expect(out.hasPrefix("<div class=\"toast-stack toast-stack--top-trailing\" aria-live=\"polite\">"),
			"the default stack carries both classes: \(out)")
	}

	@Test("every placement names its class and all five cases exist in order")
	func toastPlacementCases() {
		#expect(ToastPlacement.allCases == [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing, .inline])
		#expect(ToastPlacement.allCases.map(\.rawValue) == [
			"top-leading", "top-trailing", "bottom-leading", "bottom-trailing", "inline",
		])
		for placement in ToastPlacement.allCases {
			#expect(placement.sheetClass.css == "toast-stack--" + placement.rawValue,
				"\(placement) maps to its own class")
			let out = html(WebUIToastStack(placement: placement) { WebUIToast(message: "a") })
			#expect(out.contains("class=\"toast-stack toast-stack--\(placement.rawValue)\""),
				"\(placement) stack must name its placement class: \(out)")
		}
	}

	// MARK: - the sheet

	@Test("the sheet makes the stack click-through and pins each placement")
	func toastStackCSSRules() throws {
		let css = try stylesheet()
		#expect(css.contains(".toast-stack {\n  display: flex;\n  flex-direction: column;\n  gap: var(--space-2);\n  width: min(22rem, 100%);\n  pointer-events: none;\n}"),
			"the base stack must be click-through")
		#expect(css.contains(".toast-stack > * { pointer-events: auto; }"),
			"each toast inside the stack takes the pointer back")
		for (placement, insets) in [
			("top-trailing", "top: var(--space-4); inset-inline-end: var(--space-4);"),
			("top-leading", "top: var(--space-4); inset-inline-start: var(--space-4);"),
			("bottom-trailing", "bottom: var(--space-4); inset-inline-end: var(--space-4);"),
			("bottom-leading", "bottom: var(--space-4); inset-inline-start: var(--space-4);"),
		] {
			let rule = ".toast-stack--\(placement) { position: fixed; \(insets) z-index: var(--z-toast); }"
			#expect(css.contains(rule), "missing placement rule: \(rule)")
		}
		#expect(css.contains(".toast-stack--inline { position: static; }"), "inline leaves the stack in flow")
		#expect(css.contains("--z-toast:"), "the placement rules need the z-toast token")
	}
}
