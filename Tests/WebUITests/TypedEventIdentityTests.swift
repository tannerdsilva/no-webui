import Synchronization
import Testing
import WebUIWire
@testable import WebUI

// MARK: - U15: typed event identity
//
// six promises, pinned here, in the order the slice added them:
//
// 1. `ElementRef(token:)` spells the token's `i-…` id and carries the identity.
// 2. a targeted ref seeds the fragment walk at the target's token, so a
//    declaration-site id inside a re-rendered subtree keeps its folded spelling.
// 3. a ref's builder patch ships the same seeded bytes its `update(_:)` ships.
// 4. `wiredControlAttributeList(token:event:outcome:)` registers and emits the
//    pair the string door emits, from an identity that never spells itself.
// 5. the router's token registration doors land in the same tables.
// 6. every typed modifier door `.control`/`.onClick`/… routes under the
//    identity it was declared with, and `Dismissible` mints a structural root
//    when the conformer declares none.

// MARK: - fixtures

/// one typed scope: the macro witnesses `token`, and `DOMTarget`'s own
/// default witnesses `idToken`.
@IDScope
private enum EventRegion {
	case panel
	case toolbar
}

/// a typed action family the `onAction` doors can name. the decode is never
/// reached by a render, so an always-`nil` decoder is enough to conform.
private enum DemoAction: String, DecodableAction {
	case open

	static let family = "demo"

	init?(parts: [ActionPart]) { return nil }
}

/// the smallest dismissible that goes through `makeDismissal`: it declares no
/// root, so every render mints a structural identity.
private struct SeededDismissible: Dismissible {
	var dismissButtonClass: String { "probe__close" }
	var dismissMarker: String { "data-dismiss" }
	var dismissRootIdentifier: String? { nil }
	var onDismiss: DismissHandler?

	func render(into buffer: inout HTMLBuffer) {
		let dismissal = makeDismissal(ariaLabel: "Dismiss")
		var attributes = " class=\"probe\" data-dismiss"
		if let elementID = dismissal.elementID {
			attributes += " id=\"\(elementID)\""
		}
		buffer.beginElement("div", attributes)
		buffer.endOpenTag()
		buffer.append(dismissal.buttonHTML)
		buffer.endElement()
	}
}

/// the same shape with a caller-declared root: a readable id derives from no
/// token, so the dismissal reports none.
private struct RootedDismissible: Dismissible {
	var dismissButtonClass: String { "probe__close" }
	var dismissMarker: String { "data-dismiss" }
	var dismissRootIdentifier: String? { "root-1" }
	var onDismiss: DismissHandler?

	func render(into buffer: inout HTMLBuffer) {}
}

/// the token a page with `session` mints for its `ordinal`-th dismissible root —
/// the seed `makeDismissal` folds, restated here so the pin is a fact rather
/// than a copy of the implementation's spelling. the ordinal is the element
/// counter's rendered id: `nextElementID` mints `IDToken(rawHash: n)`.
private func dismissToken(_ session: RenderSessionID, _ ordinal: UInt64) -> IDToken {
	let elementID = ComponentID(IDToken(rawHash: ordinal)).value
	return MintedDOMTarget("dismiss:\(session.rawValue):\(elementID)").token
}

// MARK: - the suite

@Suite("typed event identity")
struct TypedEventIdentityTests {

	// MARK: - 1. the token door

	@Test("a token ref spells the token's dom id and carries it")
	func tokenRefSpellsAndCarries() {
		let token = EventRegion.panel.token
		let ref = ElementRef(token: token)

		#expect(ref.id == token.domID)
		#expect(ref.id.hasPrefix("i-"))
		#expect(ref.token == token)

		// equality is over the element addressed, not how the ref was minted
		#expect(ref == ElementRef.stable(token.domID))
		#expect(ref.remove() == FragmentUpdate(id: token.domID, html: ""))
	}

	@Test("a targeted ref carries the target's token without moving its id")
	func targetedRefCarriesTheToken() {
		let target = EventRegion.panel
		let ref = ElementRef.target(target)

		#expect(ref.id == target.idToken)
		#expect(ref.token == target.token)
		#expect(ref == ElementRef.stable(target.idToken))
	}

	@Test("a readable ref carries no token")
	func readableRefCarriesNoToken() {
		#expect(ElementRef.stable("toast-1").token == nil)
	}

	// MARK: - 2. the seeded walk

	@Test("a fragment re-rendered from a targeted ref is walked at the target's identity")
	func targetedUpdateSeedsTheWalk() {
		let local = ElementID()
		let content = Element(.span, [.scopedID(local)])
		let target = EventRegion.panel

		let unseeded = ElementRef.stable(target.idToken).update(content)
		let seeded = ElementRef.target(target).update(content)

		// no token: the walk starts at `.root`, where a declaration-site id
		// renders its own spelling — the pre-existing behaviour, unchanged
		#expect(unseeded.html.contains("id=\"\(local.domID)\""), "emitted: \(unseeded.html)")

		// a targeted ref folds the same declaration into the target's scope
		let folded = target.token.scoped(local).domID
		#expect(folded != local.domID)
		#expect(seeded.html.contains("id=\"\(folded)\""), "emitted: \(seeded.html)")
		#expect(!seeded.html.contains("id=\"\(local.domID)\""), "emitted: \(seeded.html)")

		// both frames address the element the ref holds
		#expect(seeded.id == target.idToken)
		#expect(unseeded.id == target.idToken)
	}

	@Test("a stable ref's update is the unseeded render, byte for byte")
	func stableUpdateIsUnseeded() {
		let content = Element(.span, [.scopedID(ElementID())])
		let ref = ElementRef.stable("panel")

		#expect(ref.update(content) == FragmentUpdate(id: "panel", html: content.markup.html))
	}

	// MARK: - 3. the builder patch

	@Test("a ref's builder patch ships the seeded bytes its update ships")
	func refReplaceSeedsTheSameWalk() {
		let local = ElementID()
		let content = Element(.span, [.scopedID(local)])
		let target = EventRegion.panel
		let ref = ElementRef.target(target)

		let updated = ref.update(content)
		let patched = ref.patch(ref.replace { content })

		#expect(patched.id == target.idToken)
		#expect(patched.op == nil)
		#expect(patched.html == updated.html)
		#expect(patched.html.contains("id=\"\(target.token.scoped(local).domID)\""), "emitted: \(patched.html)")

		// a patch declared for another element is retargeted AND reseeded
		let elsewhere = FragmentPatch.replace(AnchorTarget("elsewhere")) { content }
		#expect(elsewhere.targetToken == "elsewhere")
		#expect(ref.patch(elsewhere) == patched)
	}

	// MARK: - 4. the token control list

	@Test("the token control list registers and emits the string door's pair")
	func tokenControlListWires() async {
		let router = EventRouter()
		let session = RenderSessionID("typed-event-identity")
		let context = RenderContext(router: router, session: session)
		let token = EventRegion.toolbar.token

		let bag = RenderContext.$current.withValue(context) {
			wiredControlAttributeList(token: token, event: .click, outcome: { _ in .fragments([]) })
		}
		#expect(bag == [.wire(Wire(ComponentID(token), on: .click))])
		#expect(
			Element(.div, bag) {}.markup.html
				== "<div data-component-id=\"\(token.domID)\" data-event=\"click\"></div>"
		)
		#expect(router.handlerCount(in: session) == 1)

		// the id the page spells reaches the registration
		let updates = await router.handle(
			EventData(component: ComponentID(token), event: "click", data: [:]),
			in: session
		)
		#expect(updates.isEmpty)

		// no handler, no attributes — the string door's rule
		#expect(wiredControlAttributeList(token: token, event: .click, outcome: nil).isEmpty)
	}

	// MARK: - 5. the router's token doors

	@Test("the router's token doors land in the same tables")
	func tokenRegistrationDoors() async {
		let router = EventRouter()
		let session = RenderSessionID("typed-registration")
		router.begin(session)

		let sessionToken = EventRegion.panel.token
		router.register(outcome: { _ in .fragments([FragmentUpdate(id: "x", html: "x")]) }, for: sessionToken, in: session)
		#expect(router.handlerCount(in: session) == 1)
		let sessionAnswer = await router.handle(
			EventData(component: ComponentID(sessionToken), event: "click", data: [:]),
			in: session
		)
		#expect(sessionAnswer == [FragmentUpdate(id: "x", html: "x")])

		let hostToken = EventRegion.toolbar.token
		let hostLanded = router.register(outcome: { _ in .fragments([]) }, for: hostToken)
		#expect(hostLanded)
		#expect(router.hostHandlerCount == 1)
		let hostAnswer = await router.handle(
			EventData(component: ComponentID(hostToken), event: "click", data: [:])
		)
		#expect(hostAnswer.isEmpty)

		// an outcome door overwrites the same entry rather than growing it
		router.register(outcome: { _ in .fragments([]) }, for: sessionToken, in: session)
		#expect(router.handlerCount(in: session) == 1)
	}

	// MARK: - 6. the modifier doors

	@Test("a typed control door folds onto the element and keeps its styled rule")
	func typedControlDoorFoldsOntoTheElement() throws {
		let router = EventRouter()
		let session = RenderSessionID("typed-control-fold")
		let context = RenderContext(router: router, session: session)
		let target = EventRegion.panel
		let style = Style([.padding(4)])

		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		RenderContext.$current.withValue(context) {
			Div { Text("x") }
				.styled(style)
				.control(target: target) { _ in .fragments([]) }
				.render(into: &buffer, harvesting: &manifest)
		}

		let html = String(decoding: buffer.bytes, as: UTF8.self)
		#expect(
			html == "<div class=\"\(style.token.cssClass)\" data-component-id=\"\(target.idToken)\" data-event=\"click\">x</div>",
			"emitted: \(html)"
		)
		let harvested = try #require(manifest)
		#expect(harvested.styles.contains { $0.token == style.token }, "the typed door's element stopped harvesting its rule")
		#expect(router.handlerCount(in: session) == 1)
	}

	@Test("a token door's fallback answers a throwing handler")
	func tokenFallbackAnswers() async throws {
		let router = EventRouter()
		let session = RenderSessionID("typed-fallback")
		router.begin(session)
		let token = EventRegion.panel.token
		struct Boom: Error {}

		router.register(outcome: { _ in throw Boom() }, for: token, in: session)
		router.register(fallback: { _ in [FragmentUpdate(id: "f", html: "f")] }, for: token, in: session)
		let answer = await router.dispatch(
			EventData(component: ComponentID(token), event: "click", data: [:]),
			in: session
		)
		let fallbackFragments = try #require(Self.fallback(of: answer))
		#expect(fallbackFragments == [FragmentUpdate(id: "f", html: "f")])

		// the HOST table's two token doors, the same way
		let hostToken = EventRegion.toolbar.token
		router.register(outcome: { _ in throw Boom() }, for: hostToken)
		let hostFallbackLanded = router.register(fallback: { _ in [FragmentUpdate(id: "h", html: "h")] }, for: hostToken)
		#expect(hostFallbackLanded)
		let hostAnswer = await router.dispatch(
			EventData(component: ComponentID(hostToken), event: "click", data: [:])
		)
		let hostFallback = try #require(Self.fallback(of: hostAnswer))
		#expect(hostFallback == [FragmentUpdate(id: "h", html: "h")])
	}

	/// the fragments a failed dispatch carries for the page.
	private static func fallback(of outcome: HandlerOutcome) -> [FragmentUpdate]? {
		guard case .fail(_, _, let fallback) = outcome else { return nil }
		return fallback
	}

	@Test("a targeted click routes under the target's id")
	func targetedClickRoutes() async {
		let router = EventRouter()
		let session = RenderSessionID("typed-click")
		let context = RenderContext(router: router, session: session)
		let target = EventRegion.panel
		let runs = Mutex(0)

		let html = RenderContext.$current.withValue(context) {
			Element(.button, []) { Text("go") }
				.onClick(target: target) { runs.withLock { $0 += 1 } }
				.markup.html
		}
		#expect(html.contains("data-component-id=\"\(target.idToken)\""), "emitted: \(html)")
		#expect(html.contains("data-event=\"click\""), "emitted: \(html)")

		_ = await router.handle(
			EventData(component: ComponentID(target), event: "click", data: [:]),
			in: session
		)
		#expect(runs.withLock { $0 } == 1)
	}

	@Test("every typed door emits the routed pair for the identity it names")
	func everyTypedDoorEmitsItsPair() {
		let router = EventRouter()
		let session = RenderSessionID("typed-doors")
		let context = RenderContext(router: router, session: session)
		let target = EventRegion.panel
		let token = EventRegion.toolbar.token
		let local = ElementID()

		let html = RenderContext.$current.withValue(context) {
			VStack {
				Element(.button, []).onClick(elementID: local) {}.viewNode
				VoidElement(.input).onChange(target: target) { _ in }.viewNode
				VoidElement(.input).onInput(token: token) { _ in }.viewNode
				Element(.form, []).onSubmit(elementID: local) { _ in }.viewNode
				Element(.button, []).on(.click, target: target) { _ in .fragments([]) }.viewNode
				Element(.div, []).onAction(DemoAction.self, token: token) { _ in }.viewNode
				Element(.button, []).control(target: target) { _ in .fragments([]) }.viewNode
				Element(.button, []).control(elementID: local, perform: { _ in .fragments([]) }).viewNode
				Element(.button, []).onOptimisticClick(token: token, predict: { [] }) { _ in .fragments([]) }.viewNode
			}
			.markup.html
		}

		#expect(html.contains("data-component-id=\"\(target.idToken)\""), "emitted: \(html)")
		#expect(html.contains("data-component-id=\"\(token.domID)\""), "emitted: \(html)")
		#expect(html.contains("data-component-id=\"\(local.domID)\""), "emitted: \(html)")
		#expect(html.contains("data-event=\"change\""), "emitted: \(html)")
		#expect(html.contains("data-event=\"input\""), "emitted: \(html)")
		#expect(html.contains("data-event=\"submit\""), "emitted: \(html)")
		#expect(html.contains("data-optimistic="), "emitted: \(html)")

		// the router keys by identity, so the nine declarations land on three
		// entries: one per identity (local, target, token), each door
		// overwriting the entry its identity already owns
		#expect(router.handlerCount(in: session) == 3, "registered \(router.handlerCount(in: session))")
	}

	/// every remaining overload of the typed doors — the ones the door sweep
	/// above does not name — rendered in one pass, so each label/identity pair
	/// is compile-checked by the compiler and emission-checked here.
	@Test("every remaining typed door overload compiles and emits its pair")
	func everyRemainingTypedDoorEmitsItsPair() {
		let router = EventRouter()
		let session = RenderSessionID("typed-door-overloads")
		let context = RenderContext(router: router, session: session)
		let target = EventRegion.panel
		let token = EventRegion.toolbar.token
		let local = ElementID()

		let html = RenderContext.$current.withValue(context) {
			VStack {
				Element(.button, []).onClick(target: target) {}.viewNode
				Element(.button, []).onClick(token: token) {}.viewNode
				Element(.button, []).onClick(target: target) { _ in .fragments([]) }.viewNode
				Element(.button, []).onClick(token: token) { _ in .fragments([]) }.viewNode
				Element(.button, []).onClick(elementID: local) { _ in .fragments([]) }.viewNode
				VoidElement(.input).onChange(token: token) { _ in }.viewNode
				VoidElement(.input).onChange(elementID: local) { _ in }.viewNode
				VoidElement(.input).onInput(target: target) { _ in }.viewNode
				VoidElement(.input).onInput(elementID: local) { _ in }.viewNode
				Element(.form, []).onSubmit(target: target) { _ in }.viewNode
				Element(.form, []).onSubmit(token: token) { _ in }.viewNode
				Element(.div, []).on(.click, token: token) { _ in .fragments([]) }.viewNode
				Element(.div, []).on(.click, elementID: local) { _ in .fragments([]) }.viewNode
				Element(.div, []).onAction(DemoAction.self, target: target) { _, _ in .fragments([]) }.viewNode
				Element(.div, []).onAction(DemoAction.self, elementID: local) { _, _ in .fragments([]) }.viewNode
				Element(.div, []).onAction(DemoAction.self, target: target) { _ in }.viewNode
				Element(.div, []).onAction(DemoAction.self, token: token) { _ in }.viewNode
				Element(.div, []).onAction(DemoAction.self, elementID: local) { _ in }.viewNode
				Element(.button, []).control(target: target, perform: { _ in .fragments([]) }).viewNode
				Element(.button, []).control(token: token) { _ in .fragments([]) }.viewNode
				Element(.button, []).control(token: token, perform: { _ in .fragments([]) }).viewNode
				Element(.button, []).control(elementID: local) { _ in .fragments([]) }.viewNode
				Element(.button, []).onOptimisticClick(target: target, predict: { [] }) { _ in .fragments([]) }.viewNode
				Element(.button, []).onOptimisticClick(elementID: local, predict: { [] }) { _ in .fragments([]) }.viewNode
			}
			.markup.html
		}

		#expect(html.contains("data-component-id=\"\(target.idToken)\""), "emitted: \(html)")
		#expect(html.contains("data-component-id=\"\(token.domID)\""), "emitted: \(html)")
		#expect(html.contains("data-component-id=\"\(local.domID)\""), "emitted: \(html)")
		#expect(html.contains("data-optimistic="), "emitted: \(html)")
		// 24 declarations, three identities: the router keeps one entry each
		#expect(router.handlerCount(in: session) == 3, "registered \(router.handlerCount(in: session))")
	}

	// MARK: - 7. the dismissible root
	@Test("a dismissible that declares no root mints a structural identity per instance")
	func dismissibleMintsStructuralRoots() {
		let router = EventRouter()
		let session = RenderSessionID("dismiss-roots")

		func render() -> String {
			router.begin(session)
			let context = RenderContext(router: router, session: session)
			return RenderContext.$current.withValue(context) {
				VStack {
					SeededDismissible().onDismiss { me, _ in [me.remove()] }.viewNode
					SeededDismissible().onDismiss { me, _ in [me.remove()] }.viewNode
				}
				.markup.html
			}
		}

		let first = render()
		let second = render()
		let one = dismissToken(session, 0).domID
		let two = dismissToken(session, 1).domID

		#expect(one != two)
		#expect(first.contains("id=\"\(one)\""), "emitted: \(first)")
		#expect(first.contains("id=\"\(two)\""), "emitted: \(first)")
		// the element counter still advances, so the component ids do not move
		#expect(first.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "emitted: \(first)")
		#expect(first.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 1)).value)\""), "emitted: \(first)")
		// a re-render of the same page re-mints the same identities
		#expect(first == second)
	}

	@Test("a declared dismissible root is readable and derives no token")
	func declaredRootDerivesNoToken() {
		let router = EventRouter()
		let context = RenderContext(router: router, session: RenderSessionID("dismiss-declared"))
		let dismissal = RenderContext.$current.withValue(context) {
			RootedDismissible().onDismiss { _, _ in [] }.makeDismissal(ariaLabel: "Dismiss")
		}

		#expect(dismissal.elementID == "root-1")
		#expect(dismissal.token == nil)
		#expect(dismissal.buttonHTML.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "emitted: \(dismissal.buttonHTML)")
	}

	@Test("the minted root hands the handler a ref that seeds its fragment renders")
	func dismissiblePatchSeedsFromTheMintedRoot() async throws {
		let router = EventRouter()
		let session = RenderSessionID("dismiss-seed")
		router.begin(session)
		let context = RenderContext(router: router, session: session)
		let local = ElementID()
		let captured = Mutex<FragmentUpdate?>(nil)

		_ = RenderContext.$current.withValue(context) {
			SeededDismissible()
				.onDismiss { me, _ in
					let update = me.update(Element(.span, [.scopedID(local)]))
					captured.withLock { $0 = update }
					return [update]
				}
				.markup.html
		}

		let updates = await router.handle(
			EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]),
			in: session
		)
		let frame = try #require(captured.withLock { $0 })
		let token = dismissToken(session, 0)

		#expect(updates == [frame])
		#expect(frame.id == token.domID)
		#expect(
			frame.html.contains("id=\"\(token.scoped(local).domID)\""),
			"emitted: \(frame.html)"
		)
		#expect(!frame.html.contains("id=\"\(local.domID)\""), "emitted: \(frame.html)")
	}
}
