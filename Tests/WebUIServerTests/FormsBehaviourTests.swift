import Testing
import WebUI
import WebUIServer
import WebUIWire

// MARK: - the server forms behaviour (WA-16)
//
// the retired `designer/assets/engine/features/forms.js` shard owned
// clear-on-submit, the inline-edit entry toggle, the autogrow height write and
// the drawer toggle client-side. `Sources/WebUIServer/FormsBehaviour.swift` is
// the typed server replacement: `FormSubmission` (clear-on-submit + the
// per-submit identity), `InlineEditBehaviour` (the idle → editing → saved/idle
// phases), `AutogrowContract` (the server rows fallback for the css hook), the native
// drawer invoker (`DrawerToggleInvoker`/`DrawerBehaviour`) and `SubmitGate`
// (the submit-on-enter frame consumption).
//
// what these tests pin, in order: clear-on-submit's cleared map + identity
// rotation + focus marker, the inline-edit cycle and its focus survival, the
// autogrow rows fallback, the native drawer invoker and the server-set dialog
// open marker, and the submit-on-enter consumption — each with a real router
// round-trip whose patch keeps the stable ids the clean morph's control key
// reads.

// MARK: - fixtures

/// the form region's markup: the marked field renders under the submission's
/// per-submit identity with the focus marker, the plain field keeps its id.
private func formRegionHTML(_ submission: FormSubmission) -> String {
	var out = "<div id=\"form-region\">"
	let fieldID = submission.renderedID("note", field: "note")
	let focus = submission.refocuses("note") ? " \(FormSubmission.refocusMarker)" : ""
	let noteValue = submission.values["note"] ?? ""
	let tagValue = submission.values["tag"] ?? ""
	out += "<input id=\"\(fieldID)\" name=\"note\" type=\"text\" value=\"\(noteValue)\"\(focus)>"
	out += "<input id=\"\(submission.renderedID("tag", field: "tag"))\" name=\"tag\" type=\"text\" value=\"\(tagValue)\">"
	out += "</div>"
	return out
}

/// the inline-edit region's markup: the root carries the server phase marker
/// while editing, the editing input the stable identity and the focus marker.
private func inlineRegionHTML(_ edit: InlineEditBehaviour) -> String {
	let root = "inline"
	var out = "<div id=\"\(root)\""
	if let marker = edit.editingMarker { out += " \(marker)" }
	out += ">"
	out += "<span id=\"inline-value\">\(edit.value)</span>"
	if edit.phase == .editing {
		let focus = edit.focusesInput ? " \(InlineEditBehaviour.inputFocusMarker)" : ""
		out += "<form id=\"inline-form\" data-component-id=\"\(ComponentID(seed: "inline-save").value)\" data-event=\"submit\">"
		out += "<input id=\"\(InlineEditBehaviour.inputID(root: root))\" name=\"\(InlineEditBehaviour.inputID(root: root))\" value=\"\(edit.draft)\"\(focus)>"
		out += "<button id=\"inline-save\" type=\"submit\">save</button>"
		out += "</form>"
	}
	out += "</div>"
	return out
}

/// the drawer region's markup: the drawer dialog is rendered only while the
/// server state says open (the `open` marker promotes through the WA-10 bridge).
private func drawerRegionHTML(_ drawer: DrawerBehaviour, toggle: String) -> String {
	var out = "<div id=\"drawer-region\">"
	out += "<button id=\"drawer-toggle\" type=\"button\" commandfor=\"nav-drawer\" command=\"show-modal\">open</button>"
	if let marker = drawer.openMarker {
		out += "<dialog id=\"nav-drawer\" data-dialog \(marker)><div>drawer body</div></dialog>"
	} else {
		out += "<p id=\"drawer-state\">\(toggle)</p>"
	}
	out += "</div>"
	return out
}

// MARK: - clear on submit

@Suite("forms server behaviour")
struct FormsBehaviourTests {

	@Test("a submit clears the marked fields and answers the cleared values")
	func submitClearsMarkedFields() {
		var submission = FormSubmission(clearOnSubmit: ["note"], values: [:])
		#expect(submission.clears("note"))
		#expect(!submission.clears("tag"))

		let cleared = submission.submit(["note": "hello", "tag": "keep"])
		#expect(cleared == ["note": ""], "the marked field is the one cleared: \(cleared)")
		#expect(submission.values["note"] == "", "the marked field resets to the empty value")
		#expect(submission.values["tag"] == "keep", "an unmarked field keeps the submitted value")
		#expect(submission.generation == 1)

		// the native reset clears the same fields without recording a submit.
		let reset = submission.reset()
		#expect(reset == ["note": ""])
		#expect(submission.generation == 2, "a reset rotates the identity too")
	}

	@Test("a cleared control renders under a per-submit identity and the refocus marker")
	func clearedControlRotatesIdentity() {
		var submission = FormSubmission(clearOnSubmit: ["note"])
		#expect(submission.renderedID("note", field: "note") == "note-0", "before any submit the generation is zero")
		#expect(submission.renderedID("tag", field: "tag") == "tag", "an unmarked control keeps its id")
		#expect(!submission.refocuses("note"), "a first render never stamps the focus marker")

		_ = submission.submit(["note": "first"])
		#expect(submission.renderedID("note", field: "note") == "note-1")
		#expect(submission.renderedID("tag", field: "tag") == "tag")
		#expect(submission.refocuses("note"))
		#expect(!submission.refocuses("tag"))
		#expect(FormSubmission.refocusMarker == FocusOnAppearAttribute.name)

		_ = submission.submit(["note": "second"])
		#expect(submission.renderedID("note", field: "note") == "note-2", "every submit mints a fresh control key")
		#expect(submission.renderedID("note", field: "note") != "note-1")
	}

	@Test("a submit through the router answers the cleared field under a fresh id with the focus marker")
	func routerClearOnSubmitRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(FormSubmission(clearOnSubmit: ["note"]))
		let session = RenderSessionID("forms-page")
		router.begin(session)
		router.register(outcome: { event in
			store.commit { state in
				let values = ["note": event.string("value") ?? "", "tag": event.string("tag") ?? "keep"]
				_ = state.submit(values)
			}
			return BehaviourPatch.replace("form-region") {
				Raw(.trusted(formRegionHTML(store.read())))
			}
		}, for: ComponentID(seed: "form"), in: session)

		let outcome = await router.dispatch(
			EventData(component: ComponentID(seed: "form"), event: .submit, data: ["value": .string("hello"), "tag": .string("keep")]),
			in: session
		)
		let html = try #require(outcome.fragments.first).html
		#expect(html.contains("<input id=\"note-1\" name=\"note\" type=\"text\" value=\"\" data-focus-on-appear>"),
			"the cleared control renders empty under a fresh identity with the focus marker: \(html)")
		#expect(!html.contains("id=\"note\""), "the submitted text's control key must not survive the clear: \(html)")
		#expect(html.contains("<input id=\"tag\" name=\"tag\" type=\"text\" value=\"keep\">"),
			"an unmarked control keeps its stable identity and value: \(html)")
		#expect(store.read().values["note"] == "")
	}

	// MARK: inline edit

	@Test("the inline-edit cycle runs idle → editing → saved, and cancel returns to idle")
	func inlineEditCycle() {
		var edit = InlineEditBehaviour(value: "title")
		#expect(edit.phase == .idle)
		#expect(edit.editingMarker == nil)

		let began = edit.beginEdit()
		#expect(began == .editing)
		#expect(edit.editingMarker == "data-editing", "the editing phase renders the server marker")
		#expect(edit.focusesInput, "the editing input carries the focus marker")
		#expect(edit.focusedMarkerName == InlineEditBehaviour.inputFocusMarker)
		#expect(InlineEditBehaviour.inputID(root: "ie") == "ie-input")

		// a whitespace-only commit is rejected and stays editing.
		let rejected = edit.commit("   ")
		#expect(rejected == .editing)
		#expect(edit.error, "an empty commit is an error")
		#expect(edit.value == "title", "the committed value is unchanged by a rejected commit")

		// a real commit trims the draft and lands on saved.
		let committed = edit.commit("  renamed  ")
		#expect(committed == .saved)
		#expect(edit.value == "renamed")
		#expect(!edit.error)
		#expect(edit.editingMarker == nil, "a saved edit renders no editing marker")
		#expect(!edit.focusesInput)

		let again = edit.beginEdit()
		#expect(again == .editing)
		let cancelled = edit.cancel()
		#expect(cancelled == .idle)
		#expect(edit.editingMarker == nil)
		#expect(edit.value == "renamed", "a cancel drops the draft and keeps the committed value")
	}

	@Test("an edit click and a save submit through the router keep the input's stable identity and focus")
	func routerInlineEditRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(InlineEditBehaviour(value: "title"))
		let session = RenderSessionID("inline-page")
		router.begin(session)
		router.register(outcome: { _ in
			store.commit { _ = $0.beginEdit() }
			return BehaviourPatch.replace("inline") {
				Raw(.trusted(inlineRegionHTML(store.read())))
			}
		}, for: ComponentID(seed: "inline-edit"), in: session)
		router.register(outcome: { event in
			store.commit { _ = $0.commit(event.string("inline-input") ?? event.value ?? "") }
			return BehaviourPatch.replace("inline") {
				Raw(.trusted(inlineRegionHTML(store.read())))
			}
		}, for: ComponentID(seed: "inline-save"), in: session)

		let editing = await router.dispatch(EventData(component: ComponentID(seed: "inline-edit"), event: .click), in: session)
		let editingHTML = try #require(editing.fragments.first).html
		#expect(editingHTML.contains("<div id=\"inline\" data-editing>"), "the editing patch carries the server marker: \(editingHTML)")
		#expect(editingHTML.contains("<form id=\"inline-form\" data-component-id=\"\(ComponentID(seed: "inline-save").value)\" data-event=\"submit\">"),
			"the editing block is a wired submit form: \(editingHTML)")
		#expect(editingHTML.contains("<input id=\"inline-input\" name=\"inline-input\" value=\"title\" data-focus-on-appear>"),
			"the editing input renders its stable identity and the core focus marker: \(editingHTML)")

		let saved = await router.dispatch(
			EventData(component: ComponentID(seed: "inline-save"), event: .submit, data: ["inline-input": .string("  renamed  ")]),
			in: session
		)
		let savedHTML = try #require(saved.fragments.first).html
		#expect(!savedHTML.contains("data-editing"), "the commit patch clears the editing marker: \(savedHTML)")
		#expect(savedHTML.contains("<span id=\"inline-value\">renamed</span>"), "the commit trims and renders the new value: \(savedHTML)")
		#expect(store.read().phase == .saved)
	}

	// MARK: autogrow

	@Test("autogrow answers the css hook and a rows fallback from the value's line count")
	func autogrowRowsFallback() {
		#expect(AutogrowContract.cssHook == "data-autogrow")
		#expect(AutogrowContract.cssProperty == "field-sizing")
		#expect(AutogrowContract.cssValue == "content")

		#expect(AutogrowContract.lineCount("") == 1, "an empty value is one line")
		#expect(AutogrowContract.lineCount("one") == 1)
		#expect(AutogrowContract.lineCount("one\ntwo\nthree") == 3)
		#expect(AutogrowContract.lineCount("one\n") == 2, "a trailing newline opens a second line")

		#expect(AutogrowContract.rows(for: "one\ntwo\nthree") == 3)
		#expect(AutogrowContract.rows(for: "one\ntwo\nthree", minimum: 2) == 3)
		#expect(AutogrowContract.rows(for: "one", minimum: 2) == 2)
		#expect(AutogrowContract.rows(for: "a\nb\nc\nd\ne\nf", maximum: 4) == 4, "the maximum clamps the fallback")
		#expect(AutogrowContract.rows(for: "", minimum: 2, maximum: 4) == 2)
		#expect(AutogrowContract.rows(for: "a\nb", minimum: 1, maximum: 1) == 1)
	}

	// MARK: drawer toggle

	@Test("the drawer toggle emits the native invoker pair and the server holds the open marker")
	func drawerToggleNativeInvoker() {
		let pairs = DrawerToggleInvoker.attributes(drawerID: "nav-drawer")
		#expect(pairs.count == 2)
		#expect(pairs[0].name == "commandfor" && pairs[0].value == "nav-drawer")
		#expect(pairs[1].name == "command" && pairs[1].value == "show-modal")
		#expect(DrawerToggleInvoker.openCommand == "show-modal")
		#expect(DrawerToggleInvoker.closeCommand == "close")

		var drawer = DrawerBehaviour()
		#expect(drawer.openMarker == nil, "a closed drawer renders no open marker")
		let opened = drawer.open()
		#expect(opened)
		#expect(drawer.openMarker == "open", "a server-open drawer renders the bridge's open marker")
		let toggled = drawer.toggle()
		#expect(toggled == false)
		#expect(drawer.openMarker == nil)
		_ = drawer.open()
		let closed = drawer.close()
		#expect(closed == false)
		#expect(!drawer.isOpen)
	}

	@Test("a drawer open control through the router answers a native dialog with the bridge's open marker")
	func routerDrawerRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(DrawerBehaviour())
		let session = RenderSessionID("drawer-page")
		router.begin(session)
		router.register(outcome: { _ in
			store.commit { _ = $0.open() }
			return BehaviourPatch.replace("drawer-region") {
				Raw(.trusted(drawerRegionHTML(store.read(), toggle: "open")))
			}
		}, for: ComponentID(seed: "drawer-open"), in: session)
		router.register(outcome: { _ in
			store.commit { _ = $0.close() }
			return BehaviourPatch.replace("drawer-region") {
				Raw(.trusted(drawerRegionHTML(store.read(), toggle: "closed")))
			}
		}, for: ComponentID(seed: "drawer-close"), in: session)

		#expect(drawerRegionHTML(store.read(), toggle: "open").contains("commandfor=\"nav-drawer\" command=\"show-modal\""),
			"the toggle is a native invoker")
		#expect(!drawerRegionHTML(store.read(), toggle: "open").contains("<dialog"), "a closed drawer renders no dialog")

		let opened = await router.dispatch(EventData(component: ComponentID(seed: "drawer-open"), event: .click), in: session)
		let openedHTML = try #require(opened.fragments.first).html
		#expect(openedHTML.contains("<dialog id=\"nav-drawer\" data-dialog open>"),
			"the server-open drawer renders the open marker the WA-10 bridge promotes with showModal(): \(openedHTML)")
		#expect(!openedHTML.contains("data-drawer-toggle"), "the retired toggle marker is not emitted: \(openedHTML)")
		#expect(!openedHTML.contains("data-open"), "the retired data-open flip is not emitted: \(openedHTML)")

		let closed = await router.dispatch(EventData(component: ComponentID(seed: "drawer-close"), event: .click), in: session)
		let closedHTML = try #require(closed.fragments.first).html
		#expect(!closedHTML.contains("<dialog"), "the close patch removes the drawer: \(closedHTML)")
		#expect(store.read().isOpen == false)
	}

	@Test("a DrawerToggleButton with onOpen routes its click through the router to the drawer's open state")
	func routerDrawerToggleOpenDoor() async throws {
		let router = EventRouter()
		let store = Store(DrawerBehaviour())
		let context = RenderContext(router: router)
		let html = RenderContext.$current.withValue(context) {
			Div(id: "drawer-host") {
				DrawerToggleButton("Open", id: "nav-toggle", target: ElementID(), ariaLabel: "Open the drawer", onOpen: { _ in
					store.commit { _ = $0.open() }
					return .refresh
				})
			}.markup.html
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "nav-toggle").value)\" data-event=\"click\""),
			"the onOpen door is a wired click control: \(html)")
		#expect(!html.contains("data-drawer-toggle"), "the retired marker shipped: \(html)")

		let updates = await router.handle(EventData(component: ComponentID(seed: "nav-toggle"), event: .click))
		#expect(updates.isEmpty, "the handler answers .refresh")
		#expect(store.read().isOpen, "the server open state moved")
		#expect(store.read().openMarker == "open", "the presence render carries the open marker the bridge promotes")
	}

	// MARK: submit-on-enter consumption

	@Test("a consumed submit-on-enter frame is swallowed once and the next submit counts")
	func submitGateConsumesOnce() {
		var gate = SubmitGate()
		let plain = gate.submit()
		#expect(!plain, "a plain submit counts when nothing consumed the gesture")

		gate.consume()
		let swallowed = gate.submit()
		#expect(swallowed, "the submit the hook fires for the consumed Enter is swallowed")
		let next = gate.submit()
		#expect(!next, "only one submit is swallowed")

		gate.consume()
		gate.input()
		let afterInput = gate.submit()
		#expect(!afterInput, "a fresh input event clears the pending swallow")

		gate.consume()
		gate.consume()
		let once = gate.submit()
		#expect(once, "the gate is a flag, not a counter")
		let afterOnce = gate.submit()
		#expect(!afterOnce)
	}

	@Test("a keydown Enter that selects through the router consumes the submit that same Enter fires")
	func routerSubmitGateRoundTrip() async throws {
		let router = EventRouter()
		let store = Store(SubmitGate())
		let submits = Store(0)
		let session = RenderSessionID("gate-page")
		router.begin(session)
		router.register(outcome: { event in
			if event.event == .keydown, event.key == "Enter" {
				store.commit { $0.consume() }
			} else if event.event == .input {
				store.commit { $0.input() }
			}
			return .fragments([])
		}, for: ComponentID(seed: "composer"), in: session)
		router.register(outcome: { _ in
			store.commit { state in
				if !state.swallowNextSubmit {
					submits.commit { $0 += 1 }
				}
				_ = state.submit()
			}
			return .fragments([])
		}, for: ComponentID(seed: "composer-form"), in: session)

		_ = await router.dispatch(
			EventData(component: ComponentID(seed: "composer"), event: .keydown, data: ["key": .string("Enter")]),
			in: session
		)
		_ = await router.dispatch(EventData(component: ComponentID(seed: "composer-form"), event: .submit), in: session)
		#expect(submits.read() == 0, "the submit the hook fired for the consumed Enter is swallowed")

		_ = await router.dispatch(EventData(component: ComponentID(seed: "composer-form"), event: .submit), in: session)
		#expect(submits.read() == 1, "the next submit counts")
	}
}

// MARK: - helper

private extension InlineEditBehaviour {
	/// the focus marker the editing input carries (the core behavior's name).
	var focusedMarkerName: String {
		focusesInput ? Self.inputFocusMarker : ""
	}
}
