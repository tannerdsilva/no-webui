import Foundation
import Testing
import WebUI
import WebUIServer

// MARK: - T13: the typed server surface
//
// five claims, each driven through the door a host actually uses:
//
// - a `.stateful` scene declared with a `ViewSceneDocument` renders the same
//   document as the same page declared with the `String` `SceneDocument` — the
//   node-preserving handoff changes no byte.
// - `FormValues[FormField<V>]` decodes a posted value as the field's type and
//   answers nil for a field the form did not carry.
// - `HTTPResponse.redirect(to:)` answers the redirect status at a location
//   sanitized by the framework's url door.
// - `Router([...])` routes exactly as the result-builder door does.
// - a handler answering a `FragmentPatch` puts the frame a hand-built
//   `FragmentUpdate` puts on the wire.

// MARK: - fixtures

/// a parameterless destination: the redirect fixture.
private struct SurfaceLoginPath: StaticRoutePath {
	static let pattern: PathPattern = "/login"
}

/// a destination the url door must refuse: a script url is not navigable.
private struct SurfaceHostilePath: RoutePath {
	static let pattern: PathPattern = "/hostile"
	var href: String { "javascript:alert(1)" }
}

/// the page both scene doors render: one control with an explicit id and one
/// whose id the render pass mints, so the two documents are compared with both
/// id paths exercised.
private struct SurfacePanelPage: SceneStatefulPage {
	typealias State = Int

	func initialState() -> Int { 0 }

	func body(_ state: Binding<Int>) -> some View {
		Div {
			Button("+", id: "inc", class: ClassName("button button--primary"), action: {
				state.wrappedValue += 1
			})
			Button("reset", action: { state.wrappedValue = 0 })
			Span { Text("count: \(state.wrappedValue)") }
				.id("count")
		}
	}
}

private struct SurfacePanelPath: StaticRoutePath {
	static let pattern: PathPattern = "/panel"
}

/// the `String` door: the body's bytes, wrapped in a document.
///
/// `HTMLDocument`'s pre-rendered-body initializer is deprecated — the document
/// door the framework ships is the `@ViewBuilder` one — so the bytes ride `Raw`,
/// the leaf's one trust door, inside that closure. `Raw` emits its payload
/// verbatim, so the document is byte-identical and the handoff under test is
/// unchanged.
private func surfaceStringDocument(_ body: String, _ runtime: RuntimeConfig) -> String {
	HTMLDocument(title: "panel", body: { Raw(.trusted(body)) }, runtimeConfig: runtime).markup.html
}

/// the node door: the same document, built from the body's node.
///
/// `HTMLDocument` is this target's document with a `@ViewBuilder` body door
/// (`WebUIDocument`'s is the design system's, which this test target does not
/// link); both carry the node as `bodyNode` and materialize it inside
/// `render(into:)`, so the handoff under test is the same one.
private func surfaceNodeDocument(_ node: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
	HTMLDocument(title: "panel", body: { node }, runtimeConfig: runtime)
}

private struct SurfaceStringSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			SurfacePanelPath.self,
			SurfacePanelPage.self,
			store: nil,
			document: surfaceStringDocument
		)
	}
}

private struct SurfaceNodeSceneApp: WebApp {
	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			SurfacePanelPath.self,
			SurfacePanelPage.self,
			store: nil,
			document: surfaceNodeDocument
		)
	}
}

/// the stamp every plan-level render folds in — 12 hex characters, like a mint.
private let surfaceStamp = "0123456789ab"

// MARK: - helpers

/// one page render through an app's plan, under the render pass a server
/// establishes around a page request.
private func surfaceRender<App: WebApp>(
	_ app: App.Type,
	path: String,
	token: RenderToken
) async throws -> String {
	let plan = App.plan(
		app: App(),
		buildStamp: surfaceStamp,
		roomStorageRoot: FileManager.default.temporaryDirectory
	)
	let response = try await RenderContext.$current.withValue(
		RenderContext(router: plan.events, session: token.session)
	) {
		try await plan.router.respond(to: HTTPRequest(method: .get, path: path, renderToken: token))
	}
	guard case .html(let markup) = response.body else {
		throw SurfaceTestError.notHTML
	}
	return markup.html
}

private enum SurfaceTestError: Error {
	case notHTML
}

/// every minted render nonce masked to one token.
///
/// `HTMLDocument` mints one nonce per instance from os entropy, so two documents
/// built from the same body can never carry the same nonce: masking it is the
/// only honest way to compare two documents byte for byte, and every other byte
/// in them is the seam's.
private func surfaceMaskingNonces(_ html: String) -> String {
	html
		.replacing(/nonce="[^"]*"/) { _ in "nonce=\"<nonce>\"" }
		.replacing(/nonce-[A-Za-z0-9_-]+/) { _ in "nonce-<nonce>" }
}

/// the bytes between `<body …>` and `</body>`, where no nonce is ever emitted.
private func surfaceBodyRegion(_ html: String) -> String {
	guard let open = html.range(of: "<body"),
		let contentStart = html.range(of: ">", range: open.upperBound..<html.endIndex),
		let close = html.range(of: "</body>", range: contentStart.upperBound..<html.endIndex)
	else { return "" }
	return String(html[contentStart.upperBound..<close.lowerBound])
}

/// one response's text body.
private func surfaceText(_ response: HTTPResponse) -> String {
	guard case .text(let text) = response.body else { return "" }
	return text
}

// MARK: - the suite

@Suite("typed server surface")
struct TypedServerSurfaceTests {

	@Test("a `ViewSceneDocument` page renders the same bytes as the `String` page")
	func viewSceneDocumentMatchesStringDocument() async throws {
		let token = RenderToken("tok-typed-surface")
		let stringHTML = try await surfaceRender(SurfaceStringSceneApp.self, path: "/panel", token: token)
		let nodeHTML = try await surfaceRender(SurfaceNodeSceneApp.self, path: "/panel", token: token)

		// the body is the handoff's own bytes: identical, nonce and all.
		#expect(surfaceBodyRegion(nodeHTML) == surfaceBodyRegion(stringHTML))
		#expect(surfaceBodyRegion(nodeHTML).contains("count: 0"), "the fixture must render the page's state")
		#expect(
			surfaceBodyRegion(nodeHTML).contains("data-component-id="),
			"the fixture must mint a routing id, or the two documents agree vacuously"
		)

		// the documents differ only by the nonce each instance minted.
		#expect(nodeHTML.contains("nonce="), "the fixture's document carries a render nonce")
		#expect(surfaceMaskingNonces(nodeHTML) == surfaceMaskingNonces(stringHTML))
	}

	@Test("a typed form field decodes a posted value and answers nil when absent")
	func typedFormField() {
		let values = BodyReader().urlencoded(Array("count=42&label=panel&flag=on".utf8))

		#expect(values[FormField<Int>("count")] == 42)
		#expect(values[FormField<String>("label")] == "panel")
		#expect(values[FormField<Bool>("flag")] == true)
		#expect(values[FormField<Int>("missing")] == nil)
		#expect(values[FormField<Int>("label")] == nil, "a value that is not the field's type is not that field")

		// the untyped doors are untouched: a string key still answers the text.
		// hoisted out of `#expect`: inside its expansion the literal re-resolves to
		// `FieldID.init(stringLiteral:)`, so the subscript is read on its own line.
		let count: String? = values["count"]
		#expect(count == "42")
		#expect(values.int("count") == 42)
	}

	@Test("`redirect(to:)` answers the status at a sanitized location")
	func typedRedirect() {
		let answer = HTTPResponse.redirect(to: SurfaceLoginPath())
		#expect(answer.status == .seeOther, "see-other is the door's default")
		guard case .redirect(let location, let status) = answer.body else {
			Issue.record("the redirect door did not answer a redirect body")
			return
		}
		#expect(location == "/login")
		#expect(status == .seeOther)

		// the caller may pick another redirect status; the body carries it too.
		let temporary = HTTPResponse.redirect(to: SurfaceLoginPath(), status: HTTPStatus(307))
		guard case .redirect(let temporaryLocation, let temporaryStatus) = temporary.body else {
			Issue.record("the redirect door dropped the redirect body")
			return
		}
		#expect(temporary.status == HTTPStatus(307))
		#expect(temporaryLocation == "/login")
		#expect(temporaryStatus == HTTPStatus(307))

		// a destination the url door refuses never becomes a `Location` header.
		let refused = HTTPResponse.redirect(to: SurfaceHostilePath())
		guard case .redirect(let refusedLocation, _) = refused.body else {
			Issue.record("the redirect door dropped a refused destination's body")
			return
		}
		#expect(refusedLocation == "/", "a script url must never reach a Location header")
	}

	@Test("`Router([...])` routes the same way the builder does")
	func arrayRouterMatchesBuilder() async throws {
		let table: [Route] = [
			Route.get("/static") { _ in HTTPResponse(body: .text("static")) },
			Route.get("/item/:id") { request in
				HTTPResponse(body: .text(request.params["id"] ?? "-"))
			},
		]
		let array = Router(table)
		let builder = Router {
			Route.get("/static") { _ in HTTPResponse(body: .text("static")) }
			Route.get("/item/:id") { request in
				HTTPResponse(body: .text(request.params["id"] ?? "-"))
			}
		}
		#expect(array.routes.count == builder.routes.count)

		for path in ["/static", "/item/42", "/missing"] {
			let fromArray = try await array.respond(to: HTTPRequest(method: .get, path: path))
			let fromBuilder = try await builder.respond(to: HTTPRequest(method: .get, path: path))
			#expect(fromArray.status == fromBuilder.status, "statuses differ at \(path)")
			#expect(surfaceText(fromArray) == surfaceText(fromBuilder), "bodies differ at \(path)")
		}

		// a method the table does not answer is the same 405 either way.
		let postArray = try await array.respond(to: HTTPRequest(method: .post, path: "/static"))
		let postBuilder = try await builder.respond(to: HTTPRequest(method: .post, path: "/static"))
		#expect(postArray.status == postBuilder.status)
		#expect(surfaceText(postArray) == surfaceText(postBuilder))
	}

	@Test("a handler answering a `FragmentPatch` sends the hand-built frame")
	func patchAnswerMatchesHandBuiltFrame() async throws {
		let patch = FragmentPatch.replace(targetToken: "panel", content: Span { Text("patched") }.viewNode)
		let handBuilt = FragmentUpdate(id: "panel", html: "<span>patched</span>")

		// the door a handler writes: an outcome that carries the patch.
		let outcome = HandlerOutcome.patch(patch)
		#expect(outcome.wireMessages.count == 1, "one patch is one frame")
		#expect(
			outcome.wireMessages.map(\.jsonBytes) == [WSOutgoing.update(fragments: [handBuilt]).jsonBytes]
		)

		// and through a real dispatch, which is the path the socket takes.
		let router = EventRouter()
		let component = ComponentID("patch-door")
		_ = router.register(outcome: { _ in HandlerOutcome.patch(patch) }, for: component)
		let answer = await router.dispatch(
			EventData(component: component, event: .click),
			in: .default
		)
		#expect(
			answer.wireMessages.map(\.jsonBytes) == [WSOutgoing.update(fragments: [handBuilt]).jsonBytes],
			"the patch answer must serialize to the frame a hand-built update sends"
		)
	}
}
