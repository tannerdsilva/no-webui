import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - the hosted document and its harvested manifest
//
// C4 §2.10/§2.11: a hosted render hands its document builder a `HostedDocument`
// carrying the rendered body, this pass's token, and the manifest the render
// walk harvested. the default builder re-declares the harvested catalog on the
// delivered page; `PageRender.manifest` is what carries it out of the loop.

@Suite("session document")
struct SessionDocumentTests {

	/// the body's one declared style: `padding: 4px`, addressed by its own
	/// content hash so the harvested rule is a fixed string.
	private static let style = Style([StyleDecl.padding(.px(4))])

	private static var rule: String {
		".\(style.token.cssClass){padding:4px;}"
	}

	/// one stateful page whose body declares a style and reads its state, so a
	/// render harvests a style rule and a mutation moves bytes.
	private struct StyledPage: StatefulPage {
		struct State: Sendable {
			var count = 0
		}

		func initialState() -> State { State() }

		func body(_ state: State) -> some View {
			Div { Text("styled body \(state.count)") }.styled(SessionDocumentTests.style)
		}
	}

	/// the manifest one harvest walk of the page's style produced.
	private static func harvestedManifest() throws -> DocumentManifest {
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		Div { Text("x") }.styled(style).render(into: &buffer, harvesting: &manifest)
		return try #require(manifest)
	}

	/// normalize the per-render CSP nonce so two renders compare byte for byte.
	private static func scrubbed(_ html: String) -> String {
		html
			.replacingOccurrences(of: #"nonce="[A-Za-z0-9_-]+""#, with: #"nonce="N""#, options: .regularExpression)
			.replacingOccurrences(of: #"'nonce-[A-Za-z0-9_-]+'"#, with: "'nonce-N'", options: .regularExpression)
	}

	// MARK: - HostedDocument

	@Test("HostedDocument init stores its fields and defaults to an empty manifest")
	func hostedDocumentStoresFieldsAndDefaultsManifest() throws {
		let token = RenderToken("doc-token")
		let bare = HostedDocument(body: "<div>body</div>", renderToken: token)

		#expect(bare.body == "<div>body</div>")
		#expect(bare.renderToken == token)
		#expect(bare.manifest.styles.isEmpty)
		#expect(bare.manifest.islands.isEmpty)
		#expect(bare.manifest.compiledStyles.css.isEmpty)

		let manifest = try Self.harvestedManifest()
		let explicit = HostedDocument(body: "other", renderToken: token, manifest: manifest)
		#expect(explicit.body == "other")
		#expect(explicit.renderToken == token)
		#expect(explicit.manifest.styles == manifest.styles)
		#expect(explicit.manifest.compiledStyles.css == manifest.compiledStyles.css)
		#expect(!explicit.manifest.styles.isEmpty)
	}

	// MARK: - plainDocument

	@Test("plainDocument wraps the body in the page region and carries the render token")
	func plainDocumentWrapsBodyAndCarriesToken() {
		let token = RenderToken("plain-token")
		let body = "<span data-body=\"marker\">payload</span>"
		let html = SessionPages.plainDocument(title: "Plain Title")(
			HostedDocument(body: body, renderToken: token)
		)

		#expect(html.contains("<title>Plain Title</title>"))
		#expect(html.contains(body))
		#expect(html.contains("id=\"\(WebUIServer.pageRegion.idToken)\""))
		#expect(html.contains("renderToken"))
		#expect(html.contains(token.value))

		// no harvested styles: the bytes match the rendered-body document the
		// contract's plain builder spells (no raw styles; the page region wraps
		// the body; the design sheet is linked by default).
		let expected = WebUIDocument(
			title: "Plain Title",
			runtimeConfig: RuntimeConfig(renderToken: token.value),
			rendered: RenderedBody(
				markup: .trusted("<div id=\"\(WebUIServer.pageRegion.idToken)\">\(body)</div>"),
				manifest: DocumentManifest()
			)
		).markup.html
		#expect(Self.scrubbed(html) == Self.scrubbed(expected))
		#expect(!html.contains(Self.rule))
	}

	@Test("plainDocument emits the harvested compiled styles when the manifest carries them")
	func plainDocumentEmitsHarvestedStyles() throws {
		let token = RenderToken("styled-token")
		let body = "<span>styled payload</span>"
		let manifest = try Self.harvestedManifest()
		let css = manifest.compiledStyles.css
		#expect(!css.isEmpty)
		#expect(css.contains(Self.rule))

		let html = SessionPages.plainDocument(title: "Styled Title")(
			HostedDocument(body: body, renderToken: token, manifest: manifest)
		)

		#expect(html.contains(Self.rule))
		#expect(html.contains(body))
		#expect(html.contains(token.value))

		let expected = WebUIDocument(
			title: "Styled Title",
			runtimeConfig: RuntimeConfig(renderToken: token.value),
			rendered: RenderedBody(
				markup: .trusted("<div id=\"\(WebUIServer.pageRegion.idToken)\">\(body)</div>"),
				manifest: manifest
			)
		).markup.html
		#expect(Self.scrubbed(html) == Self.scrubbed(expected))
	}

	@Test("plainDocument takes a defaulted styleSharding and .automatic links a pruned shard")
	func plainDocumentStyleSharding() throws {
		let token = RenderToken("shard-token")
		let doc = HostedDocument(body: "<div class=\"card table\">x</div>", renderToken: token)
		// the default is `.full`: the bytes equal the pre-existing builder's
		// (the per-render CSP nonce scrubbed, like the other plainDocument tests).
		let explicitFull = SessionPages.plainDocument(title: "Shard", styleSharding: .full)(doc)
		let defaulted = SessionPages.plainDocument(title: "Shard")(doc)
		#expect(Self.scrubbed(explicitFull) == Self.scrubbed(defaulted))
		#expect(explicitFull.contains(DesignSystemAssets.stylesheetURL))
		// `.automatic` prunes the sheet to the body's classes (plus the engine's
		// vocabulary and the runtime-state classes) and links that shard alone.
		let automatic = SessionPages.plainDocument(title: "Shard", styleSharding: .automatic)(doc)
		#expect(Self.scrubbed(automatic) != Self.scrubbed(defaulted))
		#expect(!automatic.contains(DesignSystemAssets.stylesheetURL))
		let marker = "<link rel=\"stylesheet\" href=\"/__assets/css."
		let start = try #require(automatic.range(of: marker))
		let rest = automatic[start.upperBound...]
		let end = try #require(rest.firstIndex(of: "\""))
		let url = "/__assets/css." + String(rest[..<end])
		let shard = try #require(DesignSystemAssets.sheet(tag: String(url.dropFirst("/__assets/css.".count))))
		#expect(shard.classes.contains("card"))
		#expect(shard.classes.contains("tr--selected"))
	}

	// MARK: - SessionPages.render

	@Test("render hands the document builder the patch bytes, the request token and the harvested manifest")
	func renderPassesHostedDocument() async throws {
		let table = RouterTable()
		let pages = SessionPages(stores: SessionStores(), events: EventRouter(), routers: table)
		let login = try await Fixture.logIn(store: InMemoryAuthSessionStore())
		let request = PageRequest(
			path: "/",
			principal: AuthContext(session: login.session, identity: Identity(id: "alice")),
			renderToken: RenderToken("render-token")
		)
		let captured = Mutex<HostedDocument?>(nil)

		let rendered = try await pages.render(StyledPage(), for: request, document: { doc in
			captured.withLock { $0 = doc }
			return "builder-bytes"
		})

		#expect(rendered.html.html == "builder-bytes")
		let doc = try #require(captured.withLock { $0 })
		#expect(doc.renderToken == request.renderToken)
		#expect(doc.manifest.compiledStyles.css.contains(Self.rule))
		#expect(doc.manifest.styles.count == 1)

		// the body is the loop's settled html for the same page and initial state.
		let loop = StatefulPageSession(StyledPage())
		let expected = try #require(
			loop.render(in: RenderContext(router: EventRouter(), session: RenderSessionID("expected")))
		)
		#expect(doc.body == expected.html)
		#expect(doc.body.contains("styled body 0"))
	}

	// MARK: - PageRender.manifest

	@Test("the render loop harvests the manifest on every settling pass")
	func renderLoopHarvestsManifestEveryPass() throws {
		let loop = StatefulPageSession(StyledPage())
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("settle"))

		let first = try #require(loop.render(in: context))
		let firstManifest = first.manifest
		#expect(firstManifest.styles.count == 1)
		#expect(firstManifest.compiledStyles.css.contains(Self.rule))

		let second = try #require(loop.render(in: context))
		#expect(second.manifest.styles.count == 1)
		#expect(second.manifest.compiledStyles.css == firstManifest.compiledStyles.css)

		// a patch pass after a mutation harvests the same catalog again.
		loop.store.commit { $0.count += 1 }
		let patch = try #require(loop.patch(in: context))
		#expect(patch.html.contains("styled body 1"))
		let last = try #require(loop.lastRender)
		#expect(last.manifest.compiledStyles.css.contains(Self.rule))
	}

	// MARK: - PageActions outcome shape

	@Test("PageActions handlers commit and answer .fragments")
	func pageActionsHandlersAnswerFragments() async throws {
		let value = Mutex(0)
		let patchHTML = Mutex("first")
		let actions = PageActions<Int>(
			revision: 0,
			commit: { mutation in value.withLock { mutation(&$0) } },
			patch: { patchHTML.withLock { [FragmentUpdate(id: "out", html: $0)] } }
		)

		let mutation: OutcomeHandler = actions.handler { $0 += 1 }
		let outcome = try await mutation(EventData(component: ComponentID(seed: "c"), event: .click))
		#expect(value.withLock { $0 } == 1)
		guard case .fragments(let updates) = outcome else {
			Issue.record("expected fragments, got \(outcome)")
			return
		}
		#expect(updates.map(\.id) == ["out"])
		#expect(updates.first?.html == "first")

		let eventHandler: OutcomeHandler = actions.handler { event, state in
			state += event.int("delta") ?? 0
		}
		patchHTML.withLock { $0 = "second" }
		let event = EventData(
			component: ComponentID(seed: "c"),
			event: .click,
			data: ["delta": .number(41)]
		)
		let next = try await eventHandler(event)
		#expect(value.withLock { $0 } == 42)
		guard case .fragments(let second) = next else {
			Issue.record("expected fragments, got \(next)")
			return
		}
		#expect(second.map(\.id) == ["out"])
		#expect(second.first?.html == "second")
	}
}
