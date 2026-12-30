import Foundation
import WebUI
import WebUIDesignSystem
import WebUIChart

// the design-system and event section groups `mainContent` renders,
// extracted so the page's section list reads as a list. each returns one
// flat `ViewNode` group — the builder's own product — spliced back into the
// page's `VStack` where the section was written, so the bytes are the same.

extension ShowcasePage {
	// MARK: - Design-System & Shell Sections

	/// the design-system and app-shell demos: `mainContent`'s design-system
	/// section and the shell-components section beside it.
	@ViewBuilder
	func designSystemSections() -> ViewNode {
		// 9. Design System
		section(.designSystem) {
			VStack(spacing: 4) {
				Heading("Component catalog", level: .h2)

				demoCard("WebUIButton — all variants") {
					VStack(spacing: 3) {
						HStack(spacing: 2) {
							Button("Primary", type: .button).buttonStyle(.primary).controlSize(.md)
							Button("Secondary", type: .button).buttonStyle(.secondary).controlSize(.md)
							Button("Outline", type: .button).buttonStyle(.outline).controlSize(.md)
							Button("Ghost", type: .button).buttonStyle(.ghost).controlSize(.md)
						}
						HStack(spacing: 2) {
							Button("Danger", type: .button).buttonStyle(.danger).controlSize(.md)
							Button("Success", type: .button).buttonStyle(.success).controlSize(.md)
							Button("Warning", type: .button).buttonStyle(.warning).controlSize(.md)
						}
					}
				}
				demoCard("WebUIButton — all sizes") {
					HStack(alignment: .center, spacing: 2) {
						Button("Small", type: .button).buttonStyle(.primary).controlSize(.sm)
						Button("Medium", type: .button).buttonStyle(.primary).controlSize(.md)
						Button("Large", type: .button).buttonStyle(.primary).controlSize(.lg)
					}
				}
				demoCard("WebUIButton — states") {
					HStack(spacing: 2) {
						Button("Disabled", type: .button, disabled: true).buttonStyle(.primary)
						Button("Full Width", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css + " button--full"), type: .button).width(.px(300))
						Button(class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css + " button--loading"), type: .button) {
							Element(.span, [.sheetClass(SheetClass.buttonSpinner)]) { EmptyView() }
							Element(.span, [.sheetClass(SheetClass.buttonLabel)]) { Text("Loading") }
						}.aria(.busy(.yes))
					}
				}
				demoCard("WebUIInput — all states") {
					VStack(spacing: 3) {
						field("Normal input", .none, ShowcaseRegion.demoInputNormal)
						field("Error state", .error, ShowcaseRegion.demoInputError)
						field("Success state", .success, ShowcaseRegion.demoInputSuccess)
						field("Warning state", .warning, ShowcaseRegion.demoInputWarning)
						field("Disabled input", .none, ShowcaseRegion.demoInputDisabled, disabled: true)
						field("With help text", .none, ShowcaseRegion.demoInputHelp, help: "Must be at least 3 characters")
						field("Username", .none, ShowcaseRegion.demoInputLabeled, placeholder: "With label")
						field("Email", .none, ShowcaseRegion.demoInputEmail, placeholder: "Email type", type: .email)
					}
				}
				demoCard("WebUICard — all variants") {
					VStack(spacing: 3) {
						WebUICard(elevation: .elevated) {
							VStack(spacing: 2) {
								Heading("Elevated Card", level: .h3)
								Paragraph("This card has a shadow/elevation effect.")
							}.padding(4)
						}
						WebUICard(elevation: .outlined) {
							VStack(spacing: 2) {
								Heading("Outlined Card", level: .h3)
								Paragraph("This card has a border outline.")
							}.padding(4)
						}
						WebUICard(elevation: .flat) {
							VStack(spacing: 2) {
								Heading("Flat Card", level: .h3)
								Paragraph("This card has no shadow or border.")
							}.padding(4)
						}
						WebUICard(elevation: nil, interactive: true) {
							VStack(spacing: 2) {
								Heading("Interactive Card", level: .h3)
								Paragraph("Hover over this card.")
							}.padding(4)
						}.id(ShowcaseRegion.cardInteractive.idToken)
					}
				}
				demoCard("WebUIBadge — all variants and sizes") {
					VStack(spacing: 3) {
						HStack(spacing: 2) {
							WebUIBadge("Primary", tone: .primary)
							WebUIBadge("Secondary", tone: .secondary)
							WebUIBadge("Success", tone: .success)
							WebUIBadge("Warning", tone: .warning)
							WebUIBadge("Danger", tone: .danger)
							WebUIBadge("Info", tone: .info)
							WebUIBadge("Neutral", tone: .neutral)
						}
						HStack(alignment: .center, spacing: 2) {
							WebUIBadge("SM", tone: .primary, size: .sm)
							WebUIBadge("MD", tone: .primary, size: .md)
							WebUIBadge("LG", tone: .primary, size: .lg)
						}
						HStack(spacing: 2) {
							WebUIBadge("With dot", tone: .success, dot: true)
							WebUIBadge("Alert", tone: .danger, dot: true)
						}
					}
				}
				demoCard("WebUIAlert — all variants") {
					VStack(spacing: 3) {
						alertCard(tone: .info, message: "This is an informational alert.")
						alertCard(tone: .success, message: "Operation completed successfully!")
						alertCard(tone: .warning, message: "Please review your input before continuing.")
						alertCard(tone: .danger, message: "An error occurred while processing your request.")
					}
				}
				demoCard("WebUIAlert — with title and dismissible") {
					VStack(spacing: 3) {
						alertCard(tone: .info, title: "Heads up!", message: "This alert has a title and can be dismissed.", region: .alertDemoInfo)
						alertCard(tone: .warning, title: "Warning", message: "Dismissible warning alert.", region: .alertDemoWarning)
					}
				}
				demoCard("WebUITabs") {
					TabView(
						tabs: [
							TabView.Tab(id: ShowcaseRegion.tabOverview.idToken, label: "Overview"),
							TabView.Tab(id: ShowcaseRegion.tabDetails.idToken, label: "Details"),
							TabView.Tab(id: ShowcaseRegion.tabSettings.idToken, label: "Settings"),
						],
						activeTab: "tab-overview",
						id: ShowcaseRegion.demoTabs.idToken
					)
				}
				demoCard("WebUIAvatar — all sizes") {
					HStack(alignment: .center, spacing: 4) {
						WebUIAvatar(initials: "TS", size: .sm)
						WebUIAvatar(initials: "TS", size: .md)
						WebUIAvatar(initials: "TS", size: .lg)
						WebUIAvatar(initials: "TS", size: .xl)
					}
				}
				demoCard("WebUIAvatar — with status indicator") {
					HStack(spacing: 4) {
						WebUIAvatar(initials: "JD", size: .lg, status: .online)
						WebUIAvatar(initials: "AS", size: .lg, status: .away)
						WebUIAvatar(initials: "MK", size: .lg, status: .busy)
					}
				}
				demoCard("WebUIProgress — all variants") {
					VStack(spacing: 3) {
						ProgressView(value: 0.25, tone: .primary, showLabel: true)
						ProgressView(value: 0.5, tone: .success, showLabel: true)
						ProgressView(value: 0.75, tone: .warning, showLabel: true)
						ProgressView(value: 1.0, tone: .danger, showLabel: true)
					}
				}
				demoCard("WebUIProgress — all sizes") {
					VStack(spacing: 3) {
						ProgressView(value: 0.6, tone: .primary, size: .sm)
						ProgressView(value: 0.6, tone: .primary, size: .md)
						ProgressView(value: 0.6, tone: .primary, size: .lg)
					}
				}
				demoCard("WebUISkeleton — all variants") {
					VStack(spacing: 3) {
						WebUISkeleton(shape: .text)
						WebUISkeleton(shape: .title)
						WebUISkeleton(shape: .avatar)
						WebUISkeleton(shape: .card)
						WebUISkeleton(shape: .text, count: 3)
					}
				}
				demoCard("WebUIToast — all variants") {
					VStack(spacing: 3) {
						WebUIToast(tone: .info, message: "Information toast message")
						WebUIToast(tone: .success, message: "Success! Your changes were saved.")
						WebUIToast(tone: .warning, message: "Warning: Your session is about to expire.")
						WebUIToast(tone: .danger, message: "Error: Could not save changes.")
					}
				}
				demoCard("WebUIToast — dismissible") {
					WebUIToast(tone: .info, message: "This toast can be dismissed.", id: ShowcaseRegion.toastDemo.idToken, dismissible: true)
						.onDismiss { me, _ in [me.remove()] }
				}
				demoCard("WebUIModal") {
					Dialog(id: ShowcaseRegion.modal) { title in
						Element(.div, [.sheetClass(SheetClass.modalHeader)]) {
							Element(.h2, [.sheetClass(SheetClass.modalTitle), .id(title)]) { Text("Example Modal") }
							// the close affordance the shell does not carry: a
							// routed button that patches the dialog's region away,
							// so the demo shows the one handler shape it always has.
							Button("×", type: .button)
								.sheetClass(SheetClassText("modal__close"))
								.on(.click) { _ in
									.fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.modal) { EmptyView() })])
								}
						}
						Element(.div, [.sheetClass(SheetClass.modalBody)]) {
							VStack(spacing: 3) {
								Paragraph("This is the modal body content.")
								Paragraph("You can put any views here.")
							}
						}
						Element(.div, [.sheetClass(SheetClass.modalFooter)]) {
							Button("Close", type: .button).buttonStyle(.ghost).controlSize(.sm)
								.on(.click, id: ShowcaseRegion.modalClose.idToken) { _ in
									.fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.modal) { EmptyView() })])
								}
							Button("Save", type: .button).buttonStyle(.primary).controlSize(.sm)
						}
					}
				}
				demoCard("WebUISeparator - rule, labelled, glyph, vertical") {
					VStack(spacing: 2) {
						HStack(alignment: .center, spacing: 4) {
							Text("left")
							Div(class: ClassName(SheetClass.divider.css + " " + SheetClass.dividerVertical.css)) { EmptyView() }
								.role(.separator)
								.aria(.orientation(.vertical))
							Text("right")
						}
						Divider()
						Div(class: ClassName(SheetClass.dividerDivider.css)) {
							Element(.span, [.sheetClass(SheetClass.dividerDividerLabel)]) { Text("or") }
						}.role(.separator)
						Div(class: ClassName(SheetClass.divider.css + " " + SheetClass.dividerIcon.css)) {
							Element(.span, [.sheetClass(SheetClass.dividerLabel)]) { WebUIIcon(.chevronDown, size: .slot) }
						}.role(.separator)
						Div(class: ClassName(SheetClass.divider.css + " " + SheetClass.dividerStrong.css)) { EmptyView() }
							.role(.separator)
					}
				}
				demoCard("WebUIKbd - key, combo, sizes") {
					HStack(alignment: .center, spacing: 4) {
						WebUIKbd("K")
						WebUIKbd(["Ctrl", "K"])
						WebUIKbd(["Ctrl", "Shift", "P"], separator: "+")
						WebUIKbd("Esc", size: .sm)
						WebUIKbd("Enter", size: .lg)
					}
				}
				demoCard("WebUIAspectRatio - wide, standard, photo, square, portrait, tall") {
					VStack(spacing: 3) {
						HStack(alignment: .top, spacing: 3) {
							WebUIAspectRatio(.wide, label: "21 / 9").width(.px(220))
							WebUIAspectRatio(.standard, label: "16 / 9").width(.px(180))
							WebUIAspectRatio(.photo, label: "4 / 3").width(.px(130))
							WebUIAspectRatio(.square, label: "1 / 1").width(.px(90))
						}
						HStack(alignment: .top, spacing: 3) {
							WebUIAspectRatio(.portrait, label: "3 / 4").width(.px(90))
							WebUIAspectRatio(.tall, label: "9 / 16").width(.px(90))
						}
					}
				}
				demoCard("WebUICircularProgress - tones, sizes, indeterminate") {
					HStack(alignment: .center, spacing: 6) {
						ProgressView(value: 0.72, label: "72", sublabel: "%", ariaLabel: "Storage used")
						ProgressView(value: 1, label: "100", sublabel: "%", tone: .success, ariaLabel: "Checks passed")
						ProgressView(value: 0.35, tone: .warning, size: .sm, ariaLabel: "Warning level")
						ProgressView(value: 0.6, tone: .danger, size: .lg, ariaLabel: "Error rate")
						ProgressView(value: 0, indeterminate: true, ariaLabel: "Loading")
					}
				}
				demoCard("WebUIInputGroup - glyph, prefix, suffix, error") {
					VStack(spacing: 3) {
						WebUIInputGroup(placeholder: "Search", icon: .search, suffix: "Ctrl+K", ariaLabel: "Search")
						WebUIInputGroup(placeholder: "0.00", prefix: "$", suffix: "USD", type: .number, ariaLabel: "Amount")
						WebUIInputGroup(placeholder: "you", prefix: "https://", suffix: ".example.com", ariaLabel: "Your domain")
						WebUIInputGroup(placeholder: "amount", prefix: "$", suffix: "over limit", state: .error, ariaLabel: "Amount")
					}
				}
				demoCard("WebUIBanner - info, success, warning, danger, dismissible") {
					VStack(spacing: 3) {
						WebUIBanner(tone: .info, message: "A new version is available.")
						WebUIBanner(tone: .success, title: "Deploy finished", message: "All 24 checks passed.")
						WebUIBanner(tone: .warning, message: "Your session expires in 5 minutes.")
						WebUIBanner(tone: .danger, title: "Payment failed", message: "The card was declined.")
						WebUIBanner(tone: .info, message: "This banner can be dismissed.", dismissible: true, id: ShowcaseRegion.bannerDemo.idToken)
							.onDismiss { me, _ in [me.remove()] }
					}
				}
				demoCard("WebUIActivityFeed - grouped, with times") {
					WebUIActivityFeed([
						WebUIActivityFeed.Group("Today", items: [
							WebUIActivityFeed.Item(icon: .checkCircle, text: "Deploy finished on production", time: "2h"),
							WebUIActivityFeed.Item(icon: .user, text: "Dana joined the workspace", time: "5h"),
						]),
						WebUIActivityFeed.Group("Yesterday", items: [
							WebUIActivityFeed.Item(icon: .bell, text: "Alert rule triggered twice", time: "1d"),
							WebUIActivityFeed.Item(icon: .search, text: "Index rebuild completed", time: "1d"),
						]),
					])
				}
				demoCard("WebUICard - anatomy slots and variants") {
					VStack(spacing: 4) {
						WebUICard(
							elevation: .outlined,
							eyebrow: "Uptime",
							title: "99.98%",
							description: "Rolling 30 days",
							headerIcon: .activity,
							text: "Two incidents, both under five minutes.",
							footerMeta: "updated 2m ago",
							actions: {
								Button("Inspect", type: .button).buttonStyle(.ghost).controlSize(.sm)
								Button("Share", type: .button).buttonStyle(.primary).controlSize(.sm)
							}
						) {
							Text("The body keeps its own padding; every anatomy slot is optional.")
						}
						HStack(alignment: .top, spacing: 4) {
							WebUICard(elevation: nil, hover: true) { Text("hover") }
							WebUICard(elevation: nil, compact: true) { Text("compact") }
							WebUICard(elevation: nil, disabled: true) { Text("disabled") }
						}
						WebUICard(elevation: nil, horizontal: true, title: "Horizontal", description: "media beside the body", media: .image, mediaBadge: "PREVIEW") {
							Text("card--horizontal moves the media block into the leading column.")
						}
					}
				}
				demoCard("WebUIField - label, note, counter, helper") {
					VStack(spacing: 4) {
						LabeledContent(label: "Workspace name", controlID: "field-name", required: true, count: "4 / 32", helper: "Shown to everyone in the org.") {
							TextField("acme", id: ShowcaseRegion.fieldName)
						}
						LabeledContent(label: "API key", controlID: "field-key", note: "invalid", noteKind: .error, helper: "Regenerate it from the console.", helperIsError: true) {
							TextField("key_...", id: ShowcaseRegion.fieldKey)
						}
						LabeledContent(label: "Domain", controlID: "field-domain", note: "available", noteKind: .success) {
							TextField("acme.dev", id: ShowcaseRegion.fieldDomain)
						}
					}
				}
				demoCard("WebUIItem - rows with hover-revealed actions") {
					Div {
						WebUIItem(title: "web-01", subtitle: "us-east-1", meta: "42 ms", icon: .server, selected: true, actions: [
							Button("Open", type: .button).buttonStyle(.ghost).controlSize(.sm),
							Button("Restart", type: .button).buttonStyle(.danger).controlSize(.sm)
						])
						WebUIItem(title: "api-01", subtitle: "eu-west-2", meta: "18 ms", icon: .server, actions: [
							Button("Open", type: .button).buttonStyle(.ghost).controlSize(.sm)
						])
						WebUIItem(title: "search-01", subtitle: "us-west-2", meta: "61 ms", icon: .server)
					}
				}
				demoCard("WebUIToggleGroup - filter chips") {
					ControlGroup {
						Toggle("All", isOn: .constant(true)).toggleStyle(.button)
						Toggle("Web", isOn: .constant(false)).toggleStyle(.button)
						Toggle("API", isOn: .constant(false)).toggleStyle(.button)
						Toggle("Search", isOn: .constant(true)).toggleStyle(.button)
					}.id(ShowcaseRegion.filterChips.idToken)
				}
				demoCard("WebUIScrollTop - with progress ring") {
					Div(class: ClassName(SheetClass.scrollTopStage.css)) {
						Paragraph("The affordance floats over its stage and its ring fills with scroll progress.")
						WebUIScrollTop(progress: 0.35, id: ShowcaseRegion.toTop.idToken)
					}
				}
				demoCard("WebUINavbar - search slot and hamburger") {
					VStack(spacing: 3) {
						NavigationStack(
							brand: "Acme",
							links: [NavigationStack.Link("Overview", href: "#", active: true), NavigationStack.Link("Runs", href: "#")],
							search: NavigationStack.Search(placeholder: "Search runs", shortcut: "Ctrl K", id: ShowcaseRegion.navSearch.idToken),
							mobileMenu: true
						) {
							Button("New run", type: .button).buttonStyle(.primary).controlSize(.sm)
						}
					}
				}
				demoCard("WebUIMenu - header, search, sections, item chrome") {
					HStack(alignment: .top, spacing: 4) {
						Menu(items: [
							MenuItem<String>("Profile", icon: .user),
							MenuItem<String>("Settings", icon: .settings, hint: "Ctrl ,"),
							MenuItem<String>("Invite teammates", icon: .plus, separator: true),
						], header: "Account", panel: true, style: .menu)
						Menu(items: [
							MenuItem<String>("Overview", active: true),
							MenuItem<String>("Members", avatar: "DA", section: "Team"),
							MenuItem<String>("Billing", submenu: true),
							MenuItem<String>("Delete workspace", destructive: true, separator: true),
						], search: "Find a page", panel: true, style: .menu)
					}
				}
			}
		}

		// 9b. Shell Components
		section(.shell) {
			VStack(spacing: 4) {
				Heading("App-frame shell building blocks", level: .h2)

				demoCard("WebUISidebar — full + rail") {
					VStack(alignment: .leading, spacing: 3) {
						WebUISidebar<SidebarDemoItem>(
							items: [
								WebUISidebarItem(id: .chat, label: "Chat", icon: .bot, badge: "4"),
								WebUISidebarItem(id: .bots, label: "Bots", icon: .users),
								WebUISidebarItem(id: .settings, label: "Settings", icon: .settings),
							],
							activeID: .chat,
							id: ShowcaseRegion.showcaseSidebar.idToken,
							header: "Navigation"
						)
						WebUISidebar<SidebarDemoItem>(
							items: [
								WebUISidebarItem(id: .chat, label: "Chat", icon: .bot),
								WebUISidebarItem(id: .bots, label: "Bots", icon: .users),
								WebUISidebarItem(id: .settings, label: "Settings", icon: .settings),
							],
							activeID: .bots,
							id: ShowcaseRegion.showcaseRail.idToken,
							style: .rail
						)
					}
				}

				demoCard("WebUISegmentedControl") {
					WebUISegmentedControl<SegmentedDemoItem>(
						items: [
							WebUISegmentedItem(id: .sessions, label: "Sessions", count: 3),
							WebUISegmentedItem(id: .cli, label: "CLI", count: 0),
						],
						selectedID: .sessions,
						id: ShowcaseRegion.showcaseSegmented.idToken
					)
				}

				demoCard("WebUISearchField") {
					WebUISearchField(placeholder: "Filter conversations", id: ShowcaseRegion.showcaseSearch.idToken, ariaLabel: "Filter conversations")
				}

				demoCard("WebUIListView") {
					List(
						items: [
							List.Item(id: ListDemoItem.one, title: "ARC Agent", subtitle: "local", icon: .bot),
							List.Item(id: ListDemoItem.two, title: "Qwen 3.8", subtitle: "@qwen", meta: "7m", icon: .users),
						],
						selectedID: .one,
						id: ShowcaseRegion.showcaseList.idToken
					)
				}

				demoCard("WebUIComposer") {
					WebUIComposer(placeholder: "Message", inputID: "showcase-input", id: ShowcaseRegion.showcaseComposer.idToken, ariaLabel: "Message")
				}

				demoCard("WebUIPanel") {
					WebUIPanel(title: "Workspace", subtitle: "2", edge: .leading) {
						WebUISearchField(placeholder: "Filter", id: ShowcaseRegion.showcasePanelSearch.idToken, ariaLabel: "Filter")
						WebUITree<DemoTreeNode>(
							nodes: [WebUITree<DemoTreeNode>.Node(id: .a, label: "arc-agent", icon: .folder, children: [
								WebUITree<DemoTreeNode>.Node(id: .s, label: "Sources", icon: .folder, children: [
									WebUITree<DemoTreeNode>.Node(id: .f, label: "main.swift", icon: .fileText),
								]),
							])],
							expanded: [.a, .s]
						)
					}
				}
			}
		}
	}

	// MARK: - Event & Chart Sections

	/// the event-handling and chart demos, which read the page's state door.
	@ViewBuilder
	func eventsAndChartSections(_ door: ShowcaseStateDoor) -> ViewNode {
		// 10. Event Handling
		section(.events) {
			VStack(spacing: 4) {
				Heading("Interactive demos with backend event handlers", level: .h2)
				demoCard("Click Counter") {
					VStack(spacing: 4) {
						Paragraph("Click the buttons below. The counter updates via WebSocket.")
						Div(class: ClassName(SheetClass.counterDisplay.css)) {
							counterValue(state.count)
						}
						HStack(spacing: 3) {
							Button("−", type: .button).buttonStyle(.primary).controlSize(.lg)
								.on(.click, id: ShowcaseRegion.btnDecrement.idToken) { _ in
									let next = door.commit { $0.count -= 1 }
									return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })])
								}
								.ariaLabel("Decrement")
							Button("+", type: .button).buttonStyle(.primary).controlSize(.lg)
								.on(.click, id: ShowcaseRegion.btnIncrement.idToken) { _ in
									let next = door.commit { $0.count += 1 }
									return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })])
								}
						}
						Button("Reset", id: ShowcaseRegion.btnReset, type: .button).buttonStyle(.ghost).controlSize(.sm)
							.onOptimisticClick(
								predict: { [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(0) })] },
								perform: { _ in
									let next = door.commit { $0.count = 0 }
									return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })])
								}
							)
					}
				}
				demoCard("Form Echo") {
					VStack(spacing: 3) {
						Paragraph("Type something and submit — the server echoes it back.")
						Form(action: "#", method: .post, id: ShowcaseRegion.echoForm) {
							VStack(spacing: 3) {
								LabeledField("Your message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, name: "message", placeholder: "Type something...", type: .text)
								}
								Button("Send", id: ShowcaseRegion.echoSubmit, type: .button).buttonStyle(.primary)
							}
						}
						.on(.submit) { event in
							let next = door.commit { $0.echo = event.string("message") ?? "" }
							return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.echoResult) { echoResult(next.state.echo) })])
						}
						echoResult(state.echo)
					}
				}
				demoCard("Live Preview") {
					VStack(spacing: 3) {
						Paragraph("Type in the input — the preview updates in real time.")
						Label("Type here:", for: ShowcaseRegion.previewInput).sheetClass(SheetClass.demoLabel)
						Input(id: ShowcaseRegion.previewInput, placeholder: "Type to preview...", type: .text)
							.on(.input) { event in
								let next = door.commit { $0.preview = event.value ?? "" }
								return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.previewOutput) { previewOutput(next.state.preview) })])
							}
						Div(class: ClassName(SheetClass.previewBox.css)) {
							previewOutput(state.preview)
						}
					}
				}
				demoCard("Tab Content Switching") {
					VStack(spacing: 3) {
						Paragraph("Click tabs to switch content via event handlers.")
						contentTabs(door)
						tabContent(state.activeTab)
					}
				}
				demoCard("Chat - live websocket round-trip") {
					VStack(spacing: 3) {
						Paragraph("Send a message: it round-trips over the websocket and the server appends it.")
						liveChat(state)
						Form(action: "#", method: .post, id: ShowcaseRegion.chatForm) {
							VStack(spacing: 3) {
								LabeledField("Message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, name: "message", placeholder: "Say something...", type: .text)
								}
								Button("Send", id: ShowcaseRegion.chatSend, type: .button).buttonStyle(.primary)
							}
						}
						.on(.submit) { event in
							let text = event.string("message") ?? ""
							guard !text.isEmpty else { return .fragments([]) }
							let next = door.commit { $0.appendChat(text) }
							return .fragments([FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.liveChat) { liveChat(next.state) })])
						}
					}
				}
				demoCard("WebUIMessage, WebUIMarker, WebUIAttachment") {
					VStack(spacing: 4) {
						WebUIMessage(name: "Dana", text: "Deploy is green.", time: "09:12")
						WebUIMessage(
							name: "You",
							text: "Shipping the docs now.",
							time: "09:14",
							own: true,
							reactions: [WebUIChatBubble.Reaction(label: "\u{1F44D}", count: 2, active: true)]
						)
						WebUIMarker("Yesterday")
						WebUIMarker("Pinned", icon: .clock, spread: false)
						HStack(alignment: .center, spacing: 3) {
							WebUIAttachment(name: "release-notes.md", meta: "12 KB - markdown")
							WebUIAttachment(name: "screenshot.png", meta: "uploading...", state: .loading)
						}
						WebUIAttachment(
							name: "dataset.csv",
							meta: "rejected: over quota",
							state: .failed,
							removable: true,
							id: ShowcaseRegion.attDemo.idToken
						)
						.onDismiss { me, _ in [me.remove()] }
					}
				}
			}
		}

		// 11. Charts
		section(.charts) {
			VStack(spacing: 4) {
				Heading("WebUIChart suite", level: .h2)
				Paragraph("Server-rendered inline-SVG charts mirroring the SwiftUI Charts API. No JS dependencies — styling comes from the design-system tokens, and it reflows in dark mode automatically. Each chart declares the width it was designed for (320 units here), so its 12px labels stay 12px and the plot is fully visible at any container width; a container below 92% of that width pans the plot rather than shrinking the text.")
			}
			Grid(columns: .custom("repeat(auto-fit, minmax(min(100%, 344px), 1fr))"), spacing: 16) {
				demoCard("Grouped bars") {
					VStack(spacing: 0) {
						Chart([("Q1", "A", 42.0), ("Q1", "B", 28.0), ("Q2", "A", 61.0), ("Q2", "B", 39.0), ("Q3", "A", 53.0), ("Q3", "B", 71.0)]) { d in
							.bar(x: .value("Quarter", d.0), y: .value("Value", d.2), stacking: .unstacked)
								.foregroundStyle(by: d.1)
						}
						.chartTitle("Revenue by quarter")
						.chartHeight(150)
					}
				}
				demoCard("Stacked bars") {
					VStack(spacing: 0) {
						Chart([("Mon", "Core", 120.0), ("Mon", "Web", 80.0), ("Tue", "Core", 95.0), ("Tue", "Web", 120.0), ("Wed", "Core", 140.0), ("Wed", "Web", 60.0)]) { d in
							.bar(x: .value("Day", d.0), y: .value("Requests", d.2))
								.foregroundStyle(by: d.1)
						}
						.chartTitle("Requests by service")
						.chartHeight(150)
					}
				}
				demoCard("Line + points + area") {
					VStack(spacing: 0) {
						Chart(Array([12.0, 18.0, 15.0, 24.0, 31.0, 27.0, 38.0].enumerated().map { (x: Double($0.offset + 1), y: $0.element) })) { p in
							[
								.area(x: .value("Week", p.x), y: .value("Value", p.y))
									.foregroundStyle(by: "series"),
								.line(x: .value("Week", p.x), y: .value("Value", p.y), interpolation: .catmullRom)
									.foregroundStyle(by: "series"),
								.point(x: .value("Week", p.x), y: .value("Value", p.y), symbol: .circle)
									.foregroundStyle(by: "series"),
							]
						}
						.chartTitle("Weekly growth")
						.chartHeight(150)
						.chartYScale(.linear(domain: 0...42))
					}
				}
				demoCard("Pie") {
					VStack(spacing: 0) {
						Chart([
							.sector(angle: .value("Share", 44.0), category: "iOS"),
							.sector(angle: .value("Share", 31.0), category: "Android"),
							.sector(angle: .value("Share", 18.0), category: "web"),
							.sector(angle: .value("Share", 7.0), category: "other"),
						])
						.chartTitle("Platform share")
						.chartHeight(300)
						.chartAspectRatio(1)
					}
				}
				demoCard("Donut + selection") {
					VStack(spacing: 0) {
						Chart([
							.sector(angle: .value("Share", 44.0), category: "iOS"),
							.sector(angle: .value("Share", 31.0), category: "Android"),
							.sector(angle: .value("Share", 18.0), category: "web"),
							.sector(angle: .value("Share", 7.0), category: "other"),
						])
						.chartTitle("Platform share")
						.chartHeight(300)
						.chartAspectRatio(1)
						.chartInnerRadius(0.55)
						.chartAngularInset(1.5)
						.chartXSelection(.category("iOS"))
					}
				}
				demoCard("Rules (grid + reference lines)") {
					VStack(spacing: 0) {
						Chart(layers: [8.0, 14.0, 11.0, 21.0, 26.0].enumerated().map { p in
							.line(x: .value("X", Double(p.offset + 1)), y: .value("Y", p.element), interpolation: .monotone)
								.foregroundStyle(by: "series")
						}, [
							.rule(y: .value("Target", 15.0), lineStyle: ChartLineStyle(width: 2, dash: [6, 4]))
								.foregroundStyle(.c2),
						])
						.chartTitle("Against target")
						.chartHeight(150)
						.chartYScale(.linear(domain: 0...30))
					}
				}
				demoCard("Heatmap") {
					VStack(spacing: 0) {
						Chart(heatmapCells())
							.chartTitle("Activity by hour  day")
						.chartHeight(150)
					}
				}
				demoCard("Empty state") {
					VStack(spacing: 0) {
						Chart([])
							.chartTitle("No data yet")
					}
				}
				demoCard("Radar") {
					VStack(spacing: 0) {
						Chart([
							.radar([("speed", 8), ("reliability", 6), ("cost", 4), ("support", 7), ("reach", 5)], series: "eu")
								.foregroundStyle(by: "eu"),
							.radar([("speed", 5), ("reliability", 9), ("cost", 7), ("support", 3), ("reach", 8)], series: "us")
								.foregroundStyle(by: "us"),
						])
						.chartTitle("Service profile")
						.chartHeight(300)
						.chartAspectRatio(1)
					}
				}
				demoCard("Radial gauge") {
					VStack(spacing: 0) {
						Chart([
							.radial(value: 72, of: 100, series: "cpu")
								.foregroundStyle(by: "cpu"),
						])
						.chartTitle("CPU headroom")
						.chartHeight(260)
						.chartAspectRatio(1)
						.chartLegend(LegendConfig(position: .hidden))
					}
				}
				demoCard("Area + gradient") {
					VStack(spacing: 0) {
						Chart(Array([12.0, 18.0, 15.0, 24.0, 31.0, 27.0, 38.0].enumerated().map { (x: Double($0.offset + 1), y: $0.element) })) { p in
							[
								.area(x: .value("Week", p.x), y: .value("Value", p.y), gradient: .fade(.c3))
									.foregroundStyle(by: "signups"),
								.line(x: .value("Week", p.x), y: .value("Value", p.y), interpolation: .catmullRom)
									.foregroundStyle(by: "signups"),
							]
						}
						.chartTitle("Weekly signups")
						.chartHeight(150)
						.chartLegend(LegendConfig(position: .hidden))
					}
				}
				demoCard("Negative values") {
					VStack(spacing: 0) {
						Chart([("Jan", -18.0), ("Feb", 12.0), ("Mar", -7.0), ("Apr", 23.0), ("May", -11.0)]) { d in
							.bar(x: .value("Month", d.0), y: .value("Change", d.1))
								.foregroundStyle(by: "net")
						}
						.chartTitle("Net change")
						.chartHeight(150)
						.chartLegend(LegendConfig(position: .hidden))
					}
				}
			}
		}
	}
}
