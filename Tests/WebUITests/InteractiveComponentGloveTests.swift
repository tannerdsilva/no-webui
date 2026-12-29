import Testing
import Synchronization
import WebUI
import WebUIDesignSystem
@testable import WebUIAuth

// the G1-COMPONENTS glove: the accessible-name defaults and interactive doors
// added to WebUISearchField, PasskeyAutofill, WebUIStatCard, WebUICalendar and
// WebUIKanban.Card. each component keeps its default bytes except where the
// finding deliberately names an unnamed input from the placeholder.

// MARK: - fixtures

private func authCeremony() -> AuthenticationCeremony {
	AuthenticationCeremony(
		options: AuthenticationOptions(challenge: [0xAA, 0xBB], rpID: "example.com")
	)
}

@IDScope
enum GloveTarget {
	case field
}

private func openingTag(_ name: String, in html: String) -> String? {
	guard let start = html.range(of: "<" + name + " ") else { return nil }
	let rest = html[start.lowerBound...]
	guard let end = rest.firstIndex(of: ">") else { return nil }
	return String(rest[...end])
}

private func attribute(_ name: String, in tag: String) -> String? {
	let needle = name + "=\""
	guard let start = tag.range(of: needle) else { return nil }
	let rest = tag[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

// MARK: - WebUISearchField

@Suite("WebUISearchField accessible name and input id")
struct SearchFieldGloveTests {

	@Test("an unnamed input falls back to the placeholder for its accessible name")
	func placeholderNamesTheInput() {
		let html = WebUISearchField(placeholder: "Filter conversations").markup.html
		#expect(html.contains("aria-label=\"Filter conversations\""), "got: \(html)")
		#expect(html.contains("placeholder=\"Filter conversations\""), "got: \(html)")
		// the name precedes the placeholder, the pinned order when ariaLabel was passed.
		let labelAt = html.range(of: "aria-label=\"")?.lowerBound
		let placeholderAt = html.range(of: "placeholder=\"")?.lowerBound
		#expect(labelAt != nil && placeholderAt != nil && labelAt! < placeholderAt!)
	}

	@Test("an explicit ariaLabel wins over the placeholder")
	func explicitAriaLabelWins() {
		let html = WebUISearchField(placeholder: "Filter", ariaLabel: "Find messages").markup.html
		#expect(html.contains("aria-label=\"Find messages\""), "got: \(html)")
		#expect(!html.contains("aria-label=\"Filter\""), "got: \(html)")
	}

	@Test("an empty placeholder ships no aria-label")
	func emptyPlaceholderHasNoName() {
		let html = WebUISearchField(placeholder: "").markup.html
		#expect(!html.contains("aria-label"), "got: \(html)")
	}

	@Test("inputID names the input without moving the root's routing pair")
	func inputIDNamesTheInput() {
		let html = WebUISearchField(
			placeholder: "Filter", inputID: "search-box", id: "search", onInput: { _ in .fragments([]) }
		).markup.html
		#expect(html.contains("<div class=\"search-field\" data-component-id=\"\(ComponentID(seed: "search").value)\" data-event=\"input\">"), "got: \(html)")
		#expect(html.contains("<input class=\"search-field__input\" type=\"search\" id=\"search-box\" aria-label=\"Filter\" placeholder=\"Filter\">"), "got: \(html)")
		#expect(!html.contains("data-component-id=\"search-box\""), "got: \(html)")
	}

	@Test("the typed door also carries inputID")
	func typedDoorInputID() {
		let html = WebUISearchField(
			placeholder: "Filter", target: GloveTarget.field, inputID: "box", onInput: { _ in .fragments([]) }
		).markup.html
		#expect(html.contains("id=\"box\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(GloveTarget.field.token.domID)\" data-event=\"input\""), "got: \(html)")
	}
}

// MARK: - PasskeyAutofill

@Suite("PasskeyAutofill accessible name and labelled string door")
struct PasskeyAutofillGloveTests {

	@Test("the bare door names its input from the placeholder")
	func bareDoorNamesTheInput() {
		let html = PasskeyAutofill(ceremony: authCeremony(), endpoint: "/login/passkey/finish").markup.html
		#expect(html.contains("placeholder=\"username\" aria-label=\"username\""), "got: \(html)")
	}

	@Test("an empty placeholder leaves the bare input unnamed")
	func bareDoorEmptyPlaceholder() {
		let html = PasskeyAutofill(ceremony: authCeremony(), endpoint: "/x", placeholder: "").markup.html
		#expect(!html.contains("aria-label"), "got: \(html)")
	}

	@Test("the labelled door keeps its visible label and adds no aria-label")
	func labelledDoorKeepsVisibleLabel() {
		let html = PasskeyAutofill(ceremony: authCeremony(), endpoint: "/x", label: "Username").markup.html
		#expect(html.contains("<label for="), "got: \(html)")
		#expect(html.contains(">Username</label>"), "got: \(html)")
		#expect(!html.contains("aria-label"), "got: \(html)")
	}

	@Test("the label + csrfToken door pairs label and input and carries the bare token")
	func labelledStringCSRFDoor() throws {
		let html = PasskeyAutofill(
			ceremony: authCeremony(), endpoint: "/x", label: "Username", csrfToken: "tok\"en&<1>"
		).markup.html
		let label = try #require(openingTag("label", in: html))
		let input = try #require(openingTag("input", in: html))
		#expect(attribute("for", in: label) == attribute("id", in: input))
		#expect(attribute("id", in: input)?.hasPrefix("i-") == true)
		#expect(attribute("name", in: input) == PasskeyField.username.wireName)
		#expect(attribute("data-csrf", in: input) == "tok&quot;en&amp;&lt;1&gt;")
		#expect(html.contains("data-csrf=\"tok&quot;en&amp;&lt;1&gt;\""))
		#expect(!html.contains("aria-label"))
	}
}

// MARK: - WebUIStatCard

@Suite("WebUIStatCard interactive door")
struct StatCardGloveTests {

	@Test("without onTap the card keeps its inert div bytes")
	func defaultIsInertDiv() {
		let html = WebUIStatCard("Users", value: "12", delta: "+4", trend: "up", accent: true).markup.html
		#expect(html.hasPrefix("<div class=\"stat-card stat-card--accent\">"), "got: \(html)")
		#expect(!html.contains("<button"), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
	}

	@Test("onTap renders a button with the stat-card class and click wiring")
	func onTapRendersButton() async {
		let router = EventRouter()
		let seen = Mutex<Int>(0)
		let card = WebUIStatCard("Users", value: "12", delta: "+4", trend: "up", accent: true, id: "users-card", onTap: { _ in
			seen.withLock { $0 += 1 }
			return .refresh
		})
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { card.markup.html }
		#expect(html.hasPrefix("<button type=\"button\" class=\"stat-card stat-card--accent\" data-component-id=\"\(ComponentID(seed: "users-card").value)\" data-event=\"click\">"), "got: \(html)")
		#expect(html.hasSuffix("</button>"), "got: \(html)")
		#expect(html.contains("<div class=\"stat-card__label\">Users</div>"), "got: \(html)")
		#expect(html.contains("<div class=\"stat-card__delta delta delta--up\">+4</div>"), "got: \(html)")
		#expect(router.handlerCount == 1)

		let outcome = await router.dispatch(EventData(
			component: ComponentID(seed: "users-card"), event: .click, data: [:]
		))
		#expect(seen.withLock { $0 } == 1)
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
	}

	@Test("an unnamed onTap mints a routing key for the render pass")
	func unnamedOnTapMintsKey() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			WebUIStatCard("Users", value: "12", onTap: { _ in .refresh }).markup.html
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\" data-event=\"click\""), "got: \(html)")
		#expect(router.handlerCount == 1)
	}
}

// MARK: - WebUICalendar

@Suite("WebUICalendar navigation door")
struct CalendarGloveTests {

	@Test("the default header keeps its inert nav buttons")
	func defaultNavIsInert() {
		let html = WebUICalendar(month: "December", days: [.init(1)]).markup.html
		#expect(html.contains("<div class=\"calendar__nav\"><button aria-label=\"Previous\">‹</button><button aria-label=\"Next\">›</button><button class=\"calendar__today\">Today</button></div>"), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
	}

	@Test("showNavigation false omits the nav container cleanly")
	func showNavigationFalseOmitsNav() {
		let html = WebUICalendar(month: "December", days: [.init(1)], showNavigation: false).markup.html
		#expect(!html.contains("calendar__nav"), "got: \(html)")
		#expect(!html.contains("calendar__today"), "got: \(html)")
		#expect(html.contains("<div class=\"calendar__month\">December</div>"), "got: \(html)")
		#expect(html.contains("calendar__grid"), "got: \(html)")
	}

	@Test("onNavigate wires each header button and dispatches its own CalendarNav case")
	func onNavigateDispatchesEachCase() async {
		#expect(WebUICalendar.CalendarNav.allCases == [.previous, .next, .today])
		let router = EventRouter()
		let seen = Mutex<[WebUICalendar.CalendarNav]>([])
		let calendar = WebUICalendar(month: "December", days: [.init(1)], id: "cal", onNavigate: { nav in
			seen.withLock { $0.append(nav) }
			return .fragments([])
		})
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { calendar.markup.html }
		let base = MintedDOMTarget("cal").token
		let previous = base.child("calendar.nav").child("previous")
		let next = base.child("calendar.nav").child("next")
		let today = base.child("calendar.nav").child("today")
		#expect(previous != next && next != today && previous != today)
		for token in [previous, next, today] {
			#expect(html.contains("data-component-id=\"\(ComponentID(token).value)\" data-event=\"click\""), "missing pair: \(html)")
			_ = await router.dispatch(EventData(component: ComponentID(token), event: .click, data: [:]))
		}
		#expect(router.handlerCount == 3)
		#expect(seen.withLock { $0 } == [.previous, .next, .today])
	}

	@Test("showNavigation false suppresses the nav wiring too")
	func showNavigationFalseDoesNotWire() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			WebUICalendar(month: "December", days: [.init(1)], id: "cal", showNavigation: false, onNavigate: { _ in .refresh }).markup.html
		}
		#expect(!html.contains("calendar__nav"), "got: \(html)")
		#expect(router.handlerCount == 0)
	}
}

@Suite("WebUICalendar day selection door")
struct CalendarDayGloveTests {

	@Test("day cells stay inert buttons without onSelectDay")
	func daysWithoutOnSelectAreInert() {
		let html = WebUICalendar(month: "December", days: [.init(1), .init(2, muted: true)]).markup.html
		#expect(!html.contains("aria-pressed"), "got: \(html)")
		#expect(!html.contains("aria-current"), "got: \(html)")
		#expect(!html.contains("type=\"button\""), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
	}

	@Test("onSelectDay wires every day cell, muted ones included, and dispatches its index and day")
	func onSelectDayDispatchesIndexAndDay() async {
		let router = EventRouter()
		let seen = Mutex<[(Int, Int, Bool)]>([])
		let calendar = WebUICalendar(
			month: "December",
			days: [
				.init(1),
				.init(2, muted: true),
				.init(3, selected: true, today: true),
			],
			id: "cal",
			onSelectDay: { index, day in
				seen.withLock { $0.append((index, day.num, day.muted)) }
				return .refresh
			}
		)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { calendar.markup.html }
		// every day announces its state and its type
		#expect(html.contains("type=\"button\" aria-pressed=\"false\""), "got: \(html)")
		#expect(html.contains("aria-pressed=\"true\" aria-current=\"date\""), "got: \(html)")
		#expect(router.handlerCount == 3)

		let base = MintedDOMTarget("cal").token
		for index in 0..<3 {
			let token = base.child("calendar.day").child(index)
			#expect(html.contains("data-component-id=\"\(ComponentID(token).value)\" data-event=\"click\""), "day \(index) unwired: \(html)")
			_ = await router.dispatch(EventData(component: ComponentID(token), event: .click, data: [:]))
		}
		#expect(seen.withLock { $0.map { "\($0.0):\($0.1):\($0.2)" } } == ["0:1:false", "1:2:true", "2:3:false"])
	}

	@Test("a wired nav button is typed so it cannot submit a form")
	func wiredNavButtonCarriesType() {
		let html = WebUICalendar(month: "December", days: [.init(1)], id: "cal", onNavigate: { _ in .refresh }).markup.html
		#expect(html.contains("<button type=\"button\" aria-label=\"Previous\""), "got: \(html)")
	}
}

// MARK: - WebUIKanban.Card

@Suite("WebUIKanban.Card link and select doors")
struct KanbanCardGloveTests {

	@Test("a selectable card with no link is a button for keyboard and AT")
	func selectableCardIsAButton() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("A", id: "c1", onSelect: { _ in .refresh })])], id: "board").markup.html
		#expect(html.contains("role=\"button\""), "got: \(html)")
		#expect(html.contains("tabindex=\"0\""), "got: \(html)")
	}

	@Test("a linked card carries neither a button role nor a tab stop")
	func linkedCardIsNotAButton() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("Read docs", id: "c1", href: "/docs", onSelect: { _ in .refresh })])], id: "board").markup.html
		#expect(!html.contains("role=\"button\""), "got: \(html)")
		#expect(!html.contains("tabindex="), "got: \(html)")
	}

	@Test("without href or onSelect the card keeps its inert div and plain title")
	func defaultCardIsInert() {
		let html = WebUIKanban(columns: [.init("Todo", id: "todo", cards: [.init("A", id: "c1")])], id: "board").markup.html
		#expect(html.contains("<div class=\"kanban__card\" id=\"c1\" draggable=\"true\">A</div>"), "got: \(html)")
		#expect(!html.contains("<a href"), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
	}

	@Test("href renders the card title as a link")
	func hrefRendersLinkTitle() {
		let html = WebUIKanban(columns: [.init("Todo", cards: [.init("Read docs", id: "c1", meta: "m", href: "/docs?a=1&b=2")])], id: "board").markup.html
		#expect(html.contains("<div class=\"kanban__card\" id=\"c1\" draggable=\"true\"><a href=\"/docs?a=1&amp;b=2\">Read docs</a>"), "got: \(html)")
		#expect(html.contains("kanban__card-foot"), "got: \(html)")
	}

	@Test("onSelect wires the card root by its caller id and keeps drag attributes")
	func onSelectCallerID() async {
		let router = EventRouter()
		let seen = Mutex<Int>(0)
		let board = WebUIKanban(columns: [
			.init("Todo", id: "todo", cards: [.init("A", id: "c1", onSelect: { _ in
				seen.withLock { $0 += 1 }
				return .refresh
			})]),
		], id: "board")
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { board.markup.html }
		#expect(html.contains("<div class=\"kanban__card\" id=\"c1\" draggable=\"true\" data-component-id=\"\(ComponentID(seed: "c1").value)\" data-event=\"click\" role=\"button\" tabindex=\"0\">"), "got: \(html)")
		#expect(html.contains("data-drag-source="), "drag stays armed: \(html)")
		#expect(router.handlerCount == 1)

		let outcome = await router.dispatch(EventData(
			component: ComponentID(seed: "c1"), event: .click, data: [:]
		))
		#expect(seen.withLock { $0 } == 1)
		if case .refresh = outcome {} else {
			Issue.record("expected .refresh, got \(outcome)")
		}
	}

	@Test("an unnamed card's onSelect routes under its minted card token")
	func onSelectMintedToken() async {
		let router = EventRouter()
		let seen = Mutex<Int>(0)
		let board = WebUIKanban(columns: [
			.init("Todo", cards: [.init("A", onSelect: { _ in
				seen.withLock { $0 += 1 }
				return .fragments([])
			})]),
		], id: "board")
		let html = RenderContext.$current.withValue(RenderContext(router: router)) { board.markup.html }
		let token = MintedDOMTarget("board").token.child("kanban.card").child(0).child(0)
		#expect(html.contains("data-component-id=\"\(ComponentID(token).value)\" data-event=\"click\""), "got: \(html)")
		#expect(html.contains("draggable=\"true\""), "got: \(html)")
		#expect(router.handlerCount == 1)

		_ = await router.dispatch(EventData(component: ComponentID(token), event: .click, data: [:]))
		#expect(seen.withLock { $0 } == 1)
	}
}
