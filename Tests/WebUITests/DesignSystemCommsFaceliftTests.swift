import Testing
import WebUI
import WebUIDesignSystem

// the F4b facelift gate: every comms/state/turn component renders from
// `View.body` built out of arena nodes. one test per converted component (24),
// each pinning the root class the sheet keys on — and, where the component takes
// a handler, the routing pair that used to be spliced in as attribute text.
//
// the pins are deliberately shallow: the exhaustive byte parity for this slice
// is covered by the target's existing suites (`APISurfaceTests`,
// `DismissibleTests`, `StateFamilyTests`, the showcase golden), which fail if a
// single byte moves. these tests fail when a component stops being arena-backed
// or drops its wiring.

private func rendered(_ view: some View) -> String {
	view.markup.html
}

private func renderedWired(_ view: @autoclosure () -> some View) -> String {
	let router = EventRouter()
	let context = RenderContext(router: router)
	return RenderContext.$current.withValue(context) { view().markup.html }
}

@Suite struct DesignSystemCommsFaceliftTests {

	// MARK: comms

	@Test func mentionRendersChipAndDropdown() {
		#expect(rendered(WebUIMention(text: "dana")) == "<span class=\"mention\">@dana</span>")
		let dropdown = rendered(WebUIMention(options: [.init("Dana", handle: "@dana")]))
		#expect(dropdown.hasPrefix("<div class=\"mention-dropdown\">"))
		#expect(dropdown.contains("<span class=\"mention-option__handle\">@dana</span>"))
	}

	@Test func mentionRootCarriesTheWiredPair() {
		let html = renderedWired(WebUIMention(options: [.init("Dana", handle: "@dana")], id: "mn", onSelect: { _ in .fragments([]) }))
		#expect(html.hasPrefix("<div class=\"mention-dropdown\" data-component-id=\"\(ComponentID(seed: "mn").value)\" data-event=\"click\">"))
	}

	@Test func reactionsRootCarriesTheWiredPair() {
		let plain = rendered(WebUIReactions(reactions: [.init("👍", count: 2)]))
		#expect(plain.hasPrefix("<div class=\"reactions\">"))
		#expect(plain.contains("<span class=\"reactions__count\">2</span>"))
		#expect(plain.contains("<button class=\"reactions__more\" aria-label=\"Add reaction\">＋</button>"))
		let wired = renderedWired(WebUIReactions(reactions: [.init("👍", count: 2)], id: "rx", onChange: { _ in .fragments([]) }))
		#expect(wired.hasPrefix("<div class=\"reactions\" data-component-id=\"\(ComponentID(seed: "rx").value)\" data-event=\"click\">"))
	}

	@Test func typingIndicatorKeepsItsStatusRole() {
		let html = rendered(WebUITypingIndicator())
		#expect(html.hasPrefix("<div class=\"typing\" role=\"status\" aria-label=\"Someone is typing\">"))
		#expect(html.contains("<span class=\"typing__dot\"></span>"))
		#expect(rendered(WebUITypingIndicator(inline: true)).contains("class=\"typing typing--inline\""))
	}

	@Test func notificationRootCarriesTheWiredPair() {
		let html = rendered(WebUINotification(title: "T", text: "x", read: true, icon: .bell))
		#expect(html.hasPrefix("<div class=\"notification notification--read\">"))
		#expect(html.contains("<span class=\"notification__icon\"><svg"))
		let wired = renderedWired(WebUINotification(text: "x", id: "n1", onTap: { _ in .fragments([]) }))
		#expect(wired.hasPrefix("<div class=\"notification\" data-component-id=\"\(ComponentID(seed: "n1").value)\" data-event=\"click\">"))
	}

	@Test func toastStackIsALiveRegion() {
		let html = rendered(WebUIToastStack { Text("a"); Text("b") })
		#expect(html == "<div class=\"toast-stack toast-stack--top-trailing\" aria-live=\"polite\">ab</div>")
	}

	@Test func bellRootCarriesTheWiredPairAndLabel() {
		let plain = rendered(WebUIBell(count: 7))
		#expect(plain.hasPrefix("<button class=\"bell\" aria-label=\"Notifications, 7 unread\">"))
		#expect(plain.contains("<span class=\"bell__badge\">7</span>"))
		let wired = renderedWired(WebUIBell(count: 3, id: "bl", onTap: { _ in .fragments([]) }))
		#expect(wired.hasPrefix("<button class=\"bell\" data-component-id=\"\(ComponentID(seed: "bl").value)\" data-event=\"click\" aria-label=\"Notifications, 3 unread\">"))
	}

	// MARK: feedback & state

	@Test func statCardKeepsItsDeltaClass() {
		let html = rendered(WebUIStatCard("Users", value: "12", delta: "+4", trend: "up", accent: true))
		#expect(html.hasPrefix("<div class=\"stat-card stat-card--accent\">"))
		#expect(html.contains("<div class=\"stat-card__delta delta delta--up\">+4</div>"))
	}

	@Test func deltaKeepsItsGlyphAndClass() {
		#expect(rendered(WebUIDelta("12%")) == "<span class=\"delta delta--up\">▲ 12%</span>")
		#expect(rendered(WebUIDelta("3%", direction: .down)) == "<span class=\"delta delta--down\">▼ 3%</span>")
		#expect(rendered(WebUIDelta("0%", direction: .flat)) == "<span class=\"delta delta--flat\">▬ 0%</span>")
	}

	@Test func skeletonCardKeepsItsPlaceholderClasses() {
		let html = rendered(WebUISkeletonCard())
		#expect(html.hasPrefix("<div class=\"skeleton-card\">"))
		#expect(html.contains("class=\"skeleton-card__media skeleton skeleton--rect\""))
		#expect(!rendered(WebUISkeletonCard(withMedia: false)).contains("skeleton-card__media"))
	}

	@Test func avatarStackKeepsItsAvatarClasses() {
		let html = rendered(WebUIAvatarStack(initials: ["DS"], more: 4))
		#expect(html == "<div class=\"avatar-stack\"><span class=\"avatar avatar--md avatar--initials\">DS</span><span class=\"avatar avatar--md avatar--more\">+4</span></div>")
	}

	@Test func badgeStatusKeepsItsDoubleSpacedDotClass() {
		// the 1.x spelling carries a leading space in the per-presence suffix, so
		// the dot class has two spaces between its tokens — preserved, not tidied.
		#expect(rendered(WebUIBadgeStatus("Dana")) == "<span class=\"badge-status\"><span class=\"badge-status__dot  badge-status__dot--online\"></span>Dana</span>")
	}

	@Test func badgeCountKeepsItsIconAndNumber() {
		let html = rendered(WebUIBadgeCount(count: 9, icon: .bell))
		#expect(html.hasPrefix("<span class=\"badge-count\"><span class=\"badge-count__icon\"><svg"))
		#expect(html.hasSuffix("<span class=\"badge-count__num\">9</span></span>"))
	}

	@Test func radioGroupKeepsItsInputOrder() {
		let html = rendered(WebUIRadioGroup(options: [.init("B", value: "b")], selected: "b", inline: true))
		#expect(html.hasPrefix("<div class=\"radio-group radio-group--inline\" role=\"radiogroup\">"))
		#expect(html.contains("<input type=\"radio\" name=\"radio-group\" value=\"b\" checked class=\"radio__input\">"))
	}

	@Test func checkboxGroupKeepsItsInputOrder() {
		let html = rendered(WebUICheckboxGroup(options: [.init("B", checked: true)]))
		#expect(html.hasPrefix("<div class=\"checkbox-group\">"))
		#expect(html.contains("<input type=\"checkbox\" class=\"checkbox__input\" checked>"))
	}

	@Test func bannerKeepsItsRoleAndCloseButton() {
		let html = rendered(WebUIBanner(tone: .warning, title: "Heads up", message: "Watch out", dismissible: true, id: "bn"))
		#expect(html.hasPrefix("<div class=\"banner banner--warning\" role=\"status\" id=\"bn\">"))
		#expect(html.contains("<span class=\"banner__title\">Heads up</span>"))
		#expect(html.contains("<button class=\"banner__close\" aria-label=\"Dismiss\">&times;</button>"))
		#expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
	}

	@Test func bannerCloseButtonCarriesTheWiredPair() {
		let html = renderedWired(WebUIBanner(message: "Tag", id: "banner-1").onDismiss { me, _ in [me.remove()] })
		#expect(html.contains("<button class=\"banner__close\" data-component-id=\""))
		#expect(html.contains("data-event=\"click\""))
		#expect(html.contains("id=\"banner-1\""))
		#expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
	}

	@Test func activityFeedKeepsItsGroupAndItemClasses() {
		let html = rendered(WebUIActivityFeed([
			WebUIActivityFeed.Group("Today", items: [
				WebUIActivityFeed.Item(icon: .checkCircle, text: "Shipped", time: "2h"),
			]),
		]))
		#expect(html.hasPrefix("<div class=\"activity\">"))
		#expect(html.contains("<div class=\"activity__group\">Today</div>"))
		#expect(html.contains("<span class=\"activity__time\">2h</span>"))
	}

	@Test func messageScrollerKeepsItsAttributeOrder() {
		let html = rendered(WebUIMessageScroller(height: "18rem", id: "sc", ariaLabel: "Thread", scrollKey: "k1", content: [Text("first").viewNode, Text("second").viewNode]))
		#expect(html.hasPrefix("<div class=\"scroll-area scroll-area--reverse scroll-area--fade-y\" id=\"sc\" data-follow=\"bottom\" data-scroll-key=\"k1\" style=\"height: 18rem; max-height: 18rem\" role=\"log\" aria-live=\"polite\" aria-label=\"Thread\" tabindex=\"0\">"))
		// bottom-anchored layout: children emit in reverse dom order
		#expect(html.contains(">secondfirst</div>"))
	}

	@Test func markerKeepsItsRulesAndLabel() {
		let html = rendered(WebUIMarker("Today"))
		#expect(html == "<div class=\"marker\" role=\"separator\"><span class=\"marker__rule\"></span><span class=\"marker__label\">Today</span><span class=\"marker__rule\"></span></div>")
	}

	@Test func attachmentKeepsItsStateClassAndRemoveButton() {
		let html = rendered(WebUIAttachment(name: "x", meta: "12 KB", state: .loading, removable: true, id: "att"))
		#expect(html.hasPrefix("<div class=\"attachment attachment--uploading\" id=\"att\">"))
		#expect(html.contains("<button class=\"attachment__remove\" aria-label=\"Remove attachment\">&times;</button>"))
		#expect(!html.contains("data-dismiss"), "the retired dismiss marker shipped: \(html)")
	}

	@Test func chatBubbleKeepsItsSideClassAndReceipt() {
		let html = rendered(WebUIChatBubble("a\nb", side: .sent, time: "09:41", receipt: .read))
		#expect(html.hasPrefix("<div class=\"chat__bubble chat__bubble--sent\">a<br>b<span class=\"chat__time\">09:41"))
		#expect(html.contains("<span class=\"chat__receipt chat__receipt--read\" role=\"img\" aria-label=\"Read\">"))
	}

	@Test func messageKeepsItsThreadMetaAndReactions() {
		let html = rendered(WebUIMessage(name: "You", text: "a", time: "09:14", own: true, reactions: [.init(label: "👍", count: 2, active: true)]))
		#expect(html.hasPrefix("<div class=\"chat__thread chat__thread--own\"><div class=\"chat__meta\"><span>You</span><span>09:14</span></div><div class=\"chat__bubble chat__bubble--own\">a</div>"))
		#expect(html.contains("<span class=\"chat__reaction chat__reaction--active\"><span aria-hidden=\"true\">👍</span><span>2</span></span>"))
	}

	// MARK: turn transparency

	@Test func reasoningBlockKeepsItsDisclosure() {
		#expect(rendered(WebUIReasoningBlock("step 1")) == "<details class=\"turn-reasoning\"><summary>Reasoning</summary><pre>step 1</pre></details>")
	}

	@Test func toolStepKeepsItsNameMetaAndPreBlocks() {
		let html = rendered(WebUIToolStep(name: "Read", arguments: "{}", result: "ok", isError: true, meta: " · 120ms"))
		#expect(html.hasPrefix("<div class=\"turn-tool turn-tool--error\">"))
		#expect(html.contains("<span class=\"turn-tool__name\">Read · 120ms</span>"))
		#expect(html.contains("<pre class=\"turn-tool__result\">ok</pre>"))
	}

	@Test func turnSummaryKeepsItsClass() {
		#expect(rendered(WebUITurnSummary("3 tools")) == "<div class=\"turn-summary\">3 tools</div>")
	}
}
