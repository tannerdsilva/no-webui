import Testing
import WebUI
import WebUIBlocks
import WebUIDesignSystem
import WebUIServer

// F5: the blocks and the showcase are `View`s, their state is a value committed
// through the render pass's binding, and both servers are `WebApp`s.
//
// the byte pins live where they already were — `ShowcaseWiringTests` owns the
// showcase's byte count and control ids, `RenderSnapshotTests` owns the whole
// normalized page, `BlocksTests` owns the scaffold rules and `PageScopeCensus`
// owns the class vocabulary. this suite covers what the facelift *added*: the
// typed route, the view/document doors agreeing, the selector contract the
// blocks sweep drives, and the state door a handler commits through.

@Suite("Blocks facelift")
struct BlocksFaceliftTests {

	/// the values a document mints per render — a nonce and the csrf token — so
	/// two renders of one document compare by contract, not by chance.
	static func normalized(_ html: String) -> String {
		html
			.replacing(/nonce="[^"]*"/, with: "nonce=\"#\"")
			.replacing(/'nonce-[^']*'/, with: "'nonce-#'")
			.replacing(/name="_csrf" value="[^"]*"/, with: "name=\"_csrf\" value=\"#\"")
	}

	// MARK: - typed routes

	@Test("a block's route derives its href from the one pattern the server registers")
	func blockRouteDerivesHref() {
		#expect(BlockRoute.pattern.pattern == "/blocks/:name")
		#expect(BlockRoute(.login).href == "/blocks/login")
		// the href must parse as the pattern the blocks server answers: one
		// spelling per destination, or the index links a 404 the compiler saw.
		#expect(BlockRoute.pattern.match(BlockRoute(.sidebarRail).href) == ["name": "sidebar-rail"])
		for block in Block.allCases {
			#expect(BlockRoute(block).href == "/blocks/" + block.rawValue)
			#expect(BlockRoute.pattern.match(BlockRoute(block).href) != nil)
		}
	}

	// MARK: - the doors agree

	@Test("every block's string door is its view door")
	func blockDoorsAgree() {
		for block in Block.allCases {
			#expect(WebUIBlocks.body(for: block) == WebUIBlocks.view(for: block).markup.html,
				"\(block.rawValue): body(for:) and view(for:).markup disagree")
			#expect(
				Self.normalized(WebUIBlocks.page(for: block))
					== Self.normalized(WebUIBlocks.document(for: block).markup.html),
				"\(block.rawValue): page(for:) and document(for:).markup disagree"
			)
		}
		#expect(
			Self.normalized(WebUIBlocks.indexPage())
				== Self.normalized(WebUIBlocks.indexDocument().markup.html)
		)
	}

	@Test("a block document folds the host's runtime config in")
	func blockDocumentCarriesRuntime() {
		let runtime = RuntimeConfig(renderToken: "render-token-1", buildStamp: "stamp-1")
		let html = WebUIBlocks.document(for: .dashboard, runtime: runtime).markup.html
		// the config rides the `webui-config` meta, escaped like every attribute
		#expect(html.contains("renderToken&quot;:&quot;render-token-1&quot;"),
			"the page dropped the render token")
		#expect(html.contains("buildStamp&quot;:&quot;stamp-1&quot;"),
			"the page dropped the build stamp")
		// the same page without a runtime: the config the document folds in
		// carries the mounted chart island's grant and hashed artifact url
		// (island-by-default charts, 16.0.0) and nothing else.
		let standalone = WebUIBlocks.page(for: .dashboard)
		#expect(standalone.contains("&quot;capabilities&quot;:[&quot;chart&quot;]"),
			"the dashboard's chart island grant is not folded in")
		#expect(standalone.contains("&quot;islandURLs&quot;:{&quot;chart&quot;:&quot;/__assets/webui-chart."),
			"the dashboard's hashed chart artifact url is not folded in")
		#expect(!standalone.contains("renderToken"), "a runtime-less block page carries no render token")
	}

	@Test("the index links every block through its typed route")
	func indexLinksThroughTypedRoutes() {
		let index = WebUIBlocks.indexPage()
		for block in Block.allCases {
			#expect(index.contains("href=\"\(BlockRoute(block).href)\""),
				"index does not link \(block.rawValue) through BlockRoute")
		}
		// every block card is a card in the sweep's sense, and the index is one grid.
		#expect(index.contains("class=\"card card--outlined\""))
		#expect(index.contains("class=\"grid grid--4\""))
	}

	// MARK: - the sweep's selector contract
	//
	// `designer/blocks-sweep.mjs` is the gate this slice cannot run in-process
	// (it spawns a server and a browser). its selector map is the contract, so
	// it is pinned here: a block that loses one of these fails the sweep.

	@Test("every selector the blocks sweep drives is still rendered")
	func sweepSelectorsHold() {
		func body(_ block: Block) -> String { WebUIBlocks.body(for: block) }
		#expect(WebUIBlocks.indexPage().contains("class=\"card card--outlined\""))
		#expect(body(.dashboard).contains("chart__svg"))
		#expect(body(.dashboard).contains("<table"))
		#expect(body(.login).contains("type=\"email\""))
		#expect(body(.login).contains("type=\"password\""))
		#expect(body(.signup).contains("field__hint--error"))
		#expect(body(.signup).contains("field__hint--success"))
		#expect(body(.sidebarDefault).contains("sidebar__item--active"))
		#expect(body(.sidebarCollapsible).contains("sidebar__item-label"))
		#expect(body(.sidebarRail).contains("sidebar--collapsed"))
		#expect(body(.sidebarInset).contains("class=\"sidebar"))
		#expect(body(.patterns).contains("carousel__track"))
		#expect(body(.patterns).contains("menubar__trigger"))
		#expect(body(.patterns).contains("radio-group"))
		#expect(body(.patterns).contains("checkbox-group"))
		// the auth card is the login/signup point, and the sweep measures its
		// centred cap: the width must stay on the card, not on its content.
		for block in [Block.login, .signup] {
			#expect(body(block).contains("max-width: 26rem"))
		}
	}

	// MARK: - the state door

	/// one bound render: the binding is the session's own shape — a reader and a
	/// committer over the store, which is what `StatefulPageSession` installs.
	private func renderBound(_ router: EventRouter, _ store: Store<ShowcaseState>) -> String {
		let binding = StateBinding<ShowcaseState>(
			revision: store.revision,
			read: { store.read() },
			commit: { mutation in _ = store.commit(mutation) }
		)
		return StateRenderScope.$current.withValue(binding) {
			RenderContext.$current.withValue(RenderContext(router: router)) {
				ShowcasePage(state: store.read()).markup.html
			}
		}
	}

	@Test("the counter's handler commits through the render pass's binding")
	func counterCommitsThroughTheBinding() async throws {
		let store = Store(ShowcaseState())
		let router = EventRouter()
		let html = renderBound(router, store)
		#expect(html.contains("counter-number\">0<"), "the counter did not render its initial value")

		let fragments = await router.handle(
			EventData(component: ComponentID(seed: "btn-increment"), event: .click)
		)
		#expect(store.read().count == 1, "the handler did not commit to the store")
		#expect(fragments.contains {
			$0.id == "counter-value" && $0.html.contains("counter-number\">1<")
		}, "the fragment is not post-state: \(fragments)")
	}

	@Test("the interactive table commits a sort through the binding and re-renders")
	func tableSortCommitsThroughTheBinding() async throws {
		let store = Store(ShowcaseState())
		let router = EventRouter()
		_ = renderBound(router, store)
		#expect(store.read().tableSortColumn == 2)
		#expect(store.read().tableSortAscending == false)

		let fragments = await router.handle(
			EventData(
				component: ComponentID(seed: "demo-interactive"),
				event: .click,
				data: ["targetId": "demo-interactive-sort-0"]
			)
		)
		#expect(store.read().tableSortColumn == 0)
		#expect(store.read().tableSortAscending == true)
		#expect(fragments.contains { $0.id == "demo-interactive" },
			"the table did not re-render itself: \(fragments)")
	}

	@Test("without a bound store a handler still answers post-state and commits nothing")
	func unboundRenderCommitsNothing() async throws {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			ShowcasePage(state: ShowcaseState()).markup.html
		}
		#expect(html.contains("counter-number\">0<"))

		let fragments = await router.handle(
			EventData(component: ComponentID(seed: "btn-decrement"), event: .click)
		)
		// the door mutates a local copy, so the fragment is post-state while no
		// store is written — the static artifact's documented degrade path.
		#expect(fragments.contains {
			$0.id == "counter-value" && $0.html.contains("counter-number\">-1<")
		}, "the unbound door did not answer post-state: \(fragments)")
	}

	// MARK: - the model
	//
	// `ShowcaseState` was a Mutex-backed class with thirteen accessor pairs; it
	// is a value now, so a copy must not alias and a mutation must be a write to
	// the copy. this is the property the store depends on.

	@Test("the showcase state is a value, not a shared reference")
	func stateIsAValue() {
		let original = ShowcaseState()
		var copy = original
		copy.count += 1
		copy.appendChat("hello")
		#expect(original.count == 0)
		#expect(original.chat.count == 3, "a chat append leaked into the original")
		#expect(copy.chat.count == 4)
		#expect(copy.chat.last?.text == "hello")
	}
}
