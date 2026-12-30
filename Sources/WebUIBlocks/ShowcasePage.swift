import Foundation
import WebUI
import WebUIDesignSystem
import WebUIChart

// MARK: - Showcase Page
/// the whole showcase page, as a `View`: every section is a composed view, and
/// the page's only state is the `ShowcaseState` it renders plus the door a
/// handler commits through (`ShowcaseStateDoor`).
///
/// the page renders FROM the state it was handed and every wired handler commits
/// a mutation through the render pass's store binding — serve it through a
/// `WebApp` `.stateful` scene (which installs that binding) for a live page, or
/// wrap a `RenderContext` yourself for the static artifact. rendering without a
/// bound store emits no live writes (a static snapshot) but the same markup.
package struct ShowcasePage: View {
	/// the live demo state this render is built from.
	package let state: ShowcaseState

	package init(state: ShowcaseState) {
		self.state = state
	}

	package var body: some View {
		let door = ShowcaseStateDoor(state)
		return VStack(spacing: 0) {
			topBar()
			Div(class: ClassName(SheetClass.showcaseShell.css)) {
				HStack(alignment: .top, spacing: 0) {
					sidebar()
					mainContent(door)
				}
			}
		}.styleScope(ShowcasePageStyles.self)
	}

	// MARK: - Main Content
	func mainContent(_ door: ShowcaseStateDoor) -> some View {
		return Main(class: ClassName(SheetClass.showcaseContent.css)) {
			VStack(spacing: 8) {
				// 1. Typography
				section(.typography) {
					VStack(spacing: 4) {
						Heading("Text renders escaped content", level: .h2)
						demoCard("Text View") {
							VStack(spacing: 2) {
								Text("Plain text content")
								Text("<script>alert('xss')</script>").sheetClass(SheetClass.textEscaped)
							}
						}
						demoCard("Heading Levels") {
							VStack(spacing: 2) {
								Heading("Heading 1", level: .h1)
								Heading("Heading 2", level: .h2)
								Heading("Heading 3", level: .h3)
								Heading("Heading 4", level: .h4)
								Heading("Heading 5", level: .h5)
								Heading("Heading 6", level: .h6)
							}
						}
						demoCard("Paragraph & Link") {
							VStack(spacing: 2) {
								Paragraph("This is a paragraph of text demonstrating the Paragraph view.")
								Link("Visit Example.com", href: "https://example.com", target: .blank, rel: [.noopener, .noreferrer])
								Paragraph("A link with custom target and rel attributes.")
							}
						}
						demoCard("Raw HTML") {
							Raw(.trusted("<div style=\"padding:12px;background:var(--color-bg-inset);border:1px solid var(--color-border);border-radius:8px;\">Raw HTML content — <strong>not escaped</strong></div>"))
						}
					}
				}

				// 2. Layout
				section(.layout) {
					VStack(spacing: 4) {
						Heading("VStack, HStack, ZStack, Grid, ScrollView", level: .h2)
						demoCard("VStack (vertical stack)") {
							VStack(alignment: .center, spacing: 2) {
								div("Item 1", ClassName(SheetClass.demoBox.css))
								div("Item 2", ClassName(SheetClass.demoBox.css))
								div("Item 3", ClassName(SheetClass.demoBox.css))
							}
						}
						demoCard("HStack (horizontal stack)") {
							HStack(alignment: .center, spacing: 3) {
								div("A", ClassName(SheetClass.demoBox.css))
								div("B", ClassName(SheetClass.demoBox.css))
								div("C", ClassName(SheetClass.demoBox.css))
							}
						}
						demoCard("ZStack (overlay)") {
							ZStack(alignment: .center, verticalAlignment: .center) {
								div("Back", ClassName(SheetClass.demoBox.css + " " + SheetClass.demoBoxLarge.css))
								Span(class: ClassName(SheetClass.demoOverlay.css)) { Text("overlay") }
							}
						}
						demoCard("Grid") {
							Grid(columns: .fraction(3), spacing: 12) {
								div("1", ClassName(SheetClass.demoBox.css))
								div("2", ClassName(SheetClass.demoBox.css))
								div("3", ClassName(SheetClass.demoBox.css))
								div("4", ClassName(SheetClass.demoBox.css))
								div("5", ClassName(SheetClass.demoBox.css))
								div("6", ClassName(SheetClass.demoBox.css))
							}
						}
						demoCard("ScrollView") {
							ScrollView {
								VStack(spacing: 2) {
									ForEach(0..<20) { i in
										div("Item \(i + 1)", ClassName(SheetClass.demoBox.css))
									}
								}
							}.height(.px(200))
						}
						demoCard("Spacer") {
							HStack(spacing: 0) {
								div("Left", ClassName(SheetClass.demoBox.css))
								Spacer(minSize: 8)
								div("Right", ClassName(SheetClass.demoBox.css))
							}.width(.percent(100))
						}
						demoCard("Section with semantic elements") {
							Section(class: "demo-section") {
								Heading("Section Title", level: .h3)
								Paragraph("Content inside a semantic section element.")
							}
						}
					}
				}

				// 3. Forms & Input
				section(.forms) {
					VStack(spacing: 4) {
						Heading("All input types, textarea, select, form with CSRF", level: .h2)
						demoCard("Input Types") {
							VStack(spacing: 3) {
								LabeledField("Text:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "Enter text", type: .text)
								}
								LabeledField("Email:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "user@example.com", type: .email)
								}
								LabeledField("Password:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "", type: .password)
								}
								LabeledField("Number:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "0", type: .number)
								}
								LabeledField("Search:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "Search...", type: .search)
								}
								LabeledField("Telephone:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "+1 (555) 000-0000", type: .tel)
								}
								LabeledField("URL:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "https://", type: .url)
								}
								LabeledField("Date:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .date)
								}
								LabeledField("Color:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .color)
								}
								LabeledField("Range:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .range)
								}
								LabeledField("File:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .file)
								}
								LabeledField("Checkbox:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .checkbox)
								}
								LabeledField("Radio:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, type: .radio)
								}
								LabeledField("Disabled & Required:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Input(id: field, placeholder: "Can't touch this", disabled: true, required: true)
								}
							}
						}
						demoCard("TextArea") {
							VStack(spacing: 2) {
								LabeledField("Bio:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									TextArea(id: field, placeholder: "Tell us about yourself...", rows: 4)
								}
							}
						}
						demoCard("Select") {
							VStack(spacing: 2) {
								LabeledField("Country:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
									Select(
										id: field,
										options: [
											SelectOption(value: "us", label: "United States"),
											SelectOption(value: "ca", label: "Canada"),
											SelectOption(value: "uk", label: "United Kingdom"),
											SelectOption(value: "de", label: "Germany"),
											SelectOption(value: "jp", label: "Japan"),
										],
										selected: "us"
									)
								}
							}
						}
						demoCard("Form with CSRF") {
							Form(
								action: "/submit",
								method: "post",
								id: ShowcaseForm.demo.scopeName,
								csrfToken: staticPreviewToken(for: ShowcaseForm.demo)
							) {
								VStack(spacing: 3) {
									LabeledField("Name:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
										Input(id: field, placeholder: "Your name", type: .text)
									}
									LabeledField("Message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
										TextArea(id: field, placeholder: "Your message", rows: 3)
									}
									Button("Submit", id: ShowcaseRegion.formSubmit, type: .submit)
								}
							}
						}
						demoCard("Custom Attributes") {
							Input(
								id: ShowcaseRegion.demoAttrs,
								placeholder: "Custom attributes",
								type: .text,
								attributes: [
									("data-custom", "value"),
									("aria-label", "Custom input"),
								]
							)
						}
					}
				}

				// 4. Buttons
				section(.buttons) {
					VStack(spacing: 4) {
						Heading("Button with all types", level: .h2)
						demoCard("Button Types") {
							HStack(spacing: 3) {
								Button("Submit", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .submit)
								Button("Button", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonSecondary.css), type: .button)
								Button("Reset", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css), type: .reset)
							}
						}
						demoCard("Button States") {
							VStack(spacing: 3) {
								HStack(spacing: 3) {
									Button("Normal", id: ShowcaseRegion.btnNormal, class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .button)
									Button("Disabled", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .button, disabled: true)
								}
								HStack(spacing: 3) {
									Button("Named", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonDanger.css), type: .button, name: "action")
								}
							}
						}
					}
				}

				// 5. Media
				section(.media) {
					VStack(spacing: 4) {
						Heading("Media — self-contained, CSP-friendly", level: .h2)
						demoCard("Inline SVG placeholder") {
							VStack(spacing: 2) {
								Raw(.trusted(placeholderSVG()))
								Paragraph("Self-contained inline SVG — no network requests, safe under the document's content-security-policy.")
							}
						}
						demoCard("Image with sanitized URL") {
							VStack(spacing: 2) {
								Image(
									src: "javascript:alert('xss')",
									alt: "javascript: URLs are stripped — only the alt text renders"
								).sheetClass(SheetClass.demoImage).sheetClass(SheetClass.demoImageSanitized)
								Paragraph("The source URL above is rejected by sanitizeURL(), so the framework renders a safe img without a src. Only http(s) and other vetted schemes ever reach the DOM.")
							}
						}
					}
				}

				// 6. Lists & Tables
				section(.lists) {
					VStack(spacing: 4) {
						Heading("Unordered, ordered lists, and tables", level: .h2)
						demoCard("Unordered List") {
							UnorderedList(class: ClassName(SheetClass.demoList.css)) {
								Text("First item")
								Text("Second item")
								Text("Third item")
							}
						}
						demoCard("Ordered List") {
							OrderedList(class: ClassName(SheetClass.demoList.css)) {
								Text("Step one")
								Text("Step two")
								Text("Step three")
							}
						}
						demoCard("Table — wrapped, numeric columns, footer") {
							WebUITable<String>(
								headers: ["Name", "Role", "Status", "Requests"],
								rows: [
									[Text("Alice Chen"), Text("Admin"), Text("Active"), Text("1,204")],
									[Text("Bob Marsh"), Text("Editor"), Text("Active"), Text("842")],
									[Text("Charlie Ito"), Text("Viewer"), Text("Idle"), Text("118")],
									[Text("Dana Fox"), Text("Editor"), Text("Suspended"), Text("67")],
								],
								wrapped: true,
								alignments: [.leading, .leading, .center, .trailing],
								footer: [Text("Total"), Text(""), Text(""), Text("2,231")]
							)
						}
						demoCard("Table — compact density") {
							WebUITable<String>(
								headers: ["Service", "Region", "Latency (p95)"],
								rows: [
									[Text("api-gateway"), Text("us-east-1"), Text("42 ms")],
									[Text("billing"), Text("eu-west-1"), Text("188 ms")],
									[Text("search"), Text("us-west-2"), Text("61 ms")],
									[Text("auth"), Text("us-east-1"), Text("23 ms")],
									[Text("notifications"), Text("ap-south-1"), Text("104 ms")],
								],
								compact: true,
								alignments: [.leading, .leading, .trailing]
							)
						}
						demoCard("Table — empty state") {
							WebUITable<String>(
								headers: ["Name", "Age", "City"],
								rows: [],
								emptyState: .init(
									icon: .search,
									title: "No people match this filter",
									message: "Clear the search box or try a different region."
								)
							)
						}
						demoCard("Table — responsive (stacks on narrow screens)") {
							WebUITable<String>(
								headers: ["Order", "Item", "Price"],
								rows: [
									[Text("#4821"), Text("Mechanical keyboard"), Text("$149.00")],
									[Text("#4822"), Text("USB-C dock"), Text("$89.00")],
								],
								responsive: true,
								wrapped: true,
								alignments: [.leading, .leading, .trailing]
							)
						}
						demoCard("Table — interactive (sortable · selectable · expandable)") {
							// live round-trips (sort toggle, select-all, row
							// select, expand) — typed handlers commit through
							// the page's state door; the table region is
							// re-patched with post-state markup via the typed
							// `me` ref.
							VStack(spacing: 3) {
								columnMenu(door)
								interactiveTable(door)
							}
						}
					}
				}

				// 6b. Data & Navigation
				section(.dataNav) {
					VStack(spacing: 4) {
						Heading("Data & navigation primitives", level: .h2)

						demoCard("Stat — KPI with trend + sparkline") {
							HStack {
								WebUIStat(label: "Requests", value: "12.4M", size: .lg,
										  trend: "+8.1%", trendDirection: .up,
										  compare: "vs last week",
										  spark: [3, 5, 4, 8, 7, 10, 12])
								WebUIStat(label: "p95 latency", value: "42ms",
										  trend: "-3.2%", trendDirection: .up,
										  compare: "faster")
								WebUIStat(label: "Errors", value: "0.2%", size: .sm,
										  trend: "+0.1%", trendDirection: .down)
							}
						}

						demoCard("Pagination — windowed, page 5 of 12") {
							paginationDemo(door)
						}

						demoCard("Timeline — vertical + horizontal") {
							VStack(spacing: 4) {
								WebUITimeline(events: [
									WebUITimeline.Event(time: "14:02", title: "Build passed", desc: "main · 389 tests", status: .completed),
									WebUITimeline.Event(time: "14:05", title: "Deploying", desc: "canary 10%", status: .current),
									WebUITimeline.Event(time: "14:06", title: "Rollout scheduled", status: .pending),
								])
								WebUITimeline(events: [
									WebUITimeline.Event(time: "Q1", title: "Planned", status: .completed),
									WebUITimeline.Event(time: "Q2", title: "In progress", status: .current),
									WebUITimeline.Event(time: "Q3", title: "Review", status: .pending),
									WebUITimeline.Event(time: "Q4", title: "Launch", status: .pending),
								], orientation: .horizontal)
							}
						}

						demoCard("Tree — file explorer (server-driven open/selection)") {
							treeDemo(door)
						}

						demoCard("Breadcrumb — collapsed + short trail") {
							VStack(spacing: 3) {
								WebUIBreadcrumb(items: [
									WebUIBreadcrumb.Item("Home", href: "/"),
									WebUIBreadcrumb.Item("Projects", href: "/projects"),
									WebUIBreadcrumb.Item("Design", href: "/design"),
									WebUIBreadcrumb.Item("Components", href: "/components"),
									WebUIBreadcrumb.Item("Tables", href: "/tables"),
								], current: WebUIBreadcrumb.Item("Interactive"))
								WebUIBreadcrumb(items: [
									WebUIBreadcrumb.Item("Docs", href: "/docs"),
								], current: WebUIBreadcrumb.Item("API Reference"), slash: true)
							}
						}

						demoCard("Description list — canonical expanded-row payload") {
							WebUIDescriptionList([
								("Status", "Active"),
								("Region", "us-east-1"),
								("Instances", "8"),
								("SLA", "99.98%"),
							])
						}
					}
				}

				// 7. Semantic HTML
				section(.semantic) {
					VStack(spacing: 4) {
						Heading("Semantic HTML5 elements", level: .h2)
						demoCard("Navigation") {
							Navigation(class: ClassName(SheetClass.demoNav.css)) {
								Link("Home", href: "/")
								Link("About", href: "/about")
								Link("Contact", href: "/contact")
							}
						}
						demoCard("Header / Footer / Main / Aside") {
							VStack(spacing: 2) {
								Header(class: ClassName(SheetClass.demoSemantic.css)) { Text("Header content") }
								Main(class: ClassName(SheetClass.demoSemantic.css)) { Text("Main content area") }
								Aside(class: ClassName(SheetClass.demoSemantic.css)) { Text("Sidebar content") }
								Footer(class: ClassName(SheetClass.demoSemantic.css)) { Text("Footer content") }
							}
						}
						demoCard("Div / Span") {
							VStack(spacing: 2) {
								Div(class: ClassName(SheetClass.demoBox.css)) {
									Span(class: ClassName(SheetClass.demoHighlight.css)) { Text("Span inside a Div") }
								}
							}
						}
					}
				}

				// 8. Modifiers
				section(.modifiers) {
					VStack(spacing: 4) {
						Heading("All modifier methods demonstrated", level: .h2)
						demoCard("Background & Foreground") {
							Text("Colored text")
								.dynamicStyle(.backgroundColor, "var(--color-info-soft)")
								.dynamicStyle(.color, "var(--color-info-strong)")
								.padding(3)
						}
						demoCard("Typography Modifiers") {
							VStack(spacing: 2) {
								Text("Font size 24, weight bold")
									.font(.title3).bold()
								Text("Custom font family")
									.fontFamily("Georgia, serif")
								Text("Right-aligned text")
									.textAlign("right")
									.width(.percent(100))
									.dynamicStyle(.display, "block")
							}
						}
						demoCard("Spacing Modifiers") {
							VStack(spacing: 2) {
								Text("Padding 20px all sides")
									.padding(5)
									.dynamicStyle(.backgroundColor, "var(--color-success-soft)")
								Text("Padding horizontal 32, vertical 16")
									.padding(.horizontal, 8).padding(.vertical, 4)
									.dynamicStyle(.backgroundColor, "var(--color-warning-soft)")
								Text("Margin 24px")
									.dynamicStyle(.margin, "var(--space-6)")
									.dynamicStyle(.backgroundColor, "var(--color-danger-soft)")
							}
						}
						demoCard("Dimension Modifiers") {
							VStack(spacing: 2) {
								Text("Width 300px, height 60px")
									.width(.px(300))
									.height(.px(60))
									.dynamicStyle(.backgroundColor, "var(--color-primary-soft)")
								Text("Max width 400px")
									.frame(maxWidth: .px(400))
									.dynamicStyle(.backgroundColor, "var(--color-success-soft)")
							}
						}
						demoCard("Border Modifiers") {
							VStack(spacing: 2) {
								Text("Solid border")
									.border(.primary, width: 2)
									.padding(3)
								Text("Rounded corners")
									.border(.border)
									.cornerRadius(.lg)
									.padding(3)
							}
						}
						demoCard("Layout Modifiers") {
							VStack(spacing: 2) {
								Text("Flex item")
									.dynamicStyle(.display, "flex")
									.dynamicStyle(.custom("flex"), "1")
									.dynamicStyle(.backgroundColor, "var(--color-info-soft)")
									.padding(3)
							}
						}
						demoCard("Conditional Display (showIf)") {
							HStack(spacing: 3) {
								Text("Always visible").padding(3).dynamicStyle(.backgroundColor, "var(--color-success-soft)")
								Text("Hidden").showIf(false).padding(3).dynamicStyle(.backgroundColor, "var(--color-danger-soft)")
								Text("Visible").showIf(true).padding(3).dynamicStyle(.backgroundColor, "var(--color-success-soft)")
							}
						}
						demoCard("HTML Attributes (id, class)") {
							Text("Custom ID and class")
								.id(ShowcaseRegion.customElement.idToken)
								.sheetClass(SheetClass.highlightBox)
								.padding(3)
								.dynamicStyle(.backgroundColor, "var(--color-warning-soft)")
						}
						demoCard("Chained Modifiers") {
							Text("Chained: font  padding  background  border  corner radius")
								.styled(ShowcasePageStyles.chained).fontWeight(.semibold)
								.padding(4)
								.dynamicStyle(.backgroundColor, "var(--color-info-soft)")
								.dynamicStyle(.custom("border"), "1px solid var(--color-info-ring)")
								.cornerRadius(.xl)
								.width(.percent(100))
								.dynamicStyle(.display, "block")
						}
					}
				}

				designSystemSections()
				eventsAndChartSections(door)

				section(.theme) {
					VStack(spacing: 4) {
						Heading("Design tokens and CSS custom properties", level: .h2)
						demoCard("Color Palette") {
							VStack(spacing: 2) {
								colorSwatch("Primary", "--color-primary-500", "#6366f1")
								colorSwatch("Success", "--color-success", "#10b981")
								colorSwatch("Warning", "--color-warning", "#d97706")
								colorSwatch("Danger", "--color-danger", "#dc2626")
								colorSwatch("Info", "--color-info", "#2563eb")
								colorSwatch("Neutral", "--color-neutral-500", "#64748b")
							}
						}
						demoCard("Typography Tokens") {
							VStack(spacing: 2) {
								tokenRow("Font Sans", "--font-sans")
								tokenRow("Font Mono", "--font-mono")
								tokenRow("Base Size", "--font-size-base", "1rem")
								tokenRow("Hero Size", "--fs-hero")
							}
						}
						demoCard("Spacing Scale") {
							HStack(spacing: 2) {
								spacingSample("--space-2", "0.5rem")
								spacingSample("--space-4", "1rem")
								spacingSample("--space-8", "2rem")
								spacingSample("--space-12", "3rem")
								spacingSample("--space-16", "4rem")
							}
						}
						demoCard("Border Radius Tokens") {
							HStack(spacing: 2) {
								radiusSample("--radius-sm", "4px")
								radiusSample("--radius-md", "6px")
								radiusSample("--radius-lg", "8px")
								radiusSample("--radius-xl", "12px")
								radiusSample("--radius-full", "50%")
							}
						}
						demoCard("Shadow Tokens") {
							VStack(spacing: 4) {
								shadowSample("--shadow-sm", "Small shadow")
								shadowSample("--shadow-md", "Medium shadow")
								shadowSample("--shadow-lg", "Large shadow")
								shadowSample("--shadow-xl", "Extra large shadow")
							}
						}
					}
				}

				// 13. Icons
				section(.icons) {
					VStack(spacing: 4) {
						Heading("WebUIIcon suite", level: .h2)
						Paragraph("Stroke-based inline-SVG icons generated from the `designer/icons/icon-manifest.json` catalog (618 glyphs, Feather/MIT + Lucide/ISC geometry). Each icon inherits `currentColor`, so it takes the surrounding text color by default and recolors with `.foregroundColor(_:)`.")
						demoCard("Sizes") {
							HStack(spacing: 6) {
								VStack(spacing: 1) {
									WebUIIcon(.star, size: .small)
									Text(".small").font(.caption).foregroundStyle(.textMuted)
								}
								VStack(spacing: 1) {
									WebUIIcon(.star, size: .medium)
									Text(".medium").font(.caption).foregroundStyle(.textMuted)
								}
								VStack(spacing: 1) {
									WebUIIcon(.star, size: .large)
									Text(".large").font(.caption).foregroundStyle(.textMuted)
								}
								VStack(spacing: 1) {
									WebUIIcon(.star, size: .extraLarge)
									Text(".extraLarge").font(.caption).foregroundStyle(.textMuted)
								}
								VStack(spacing: 1) {
									WebUIIcon(.star).iconSize(.extraLarge)
									Text("iconSize(.extraLarge)").font(.caption).foregroundStyle(.textMuted)
								}
							}
						}
						demoCard("Color tokens (currentColor)") {
							HStack(spacing: 6) {
								WebUIIcon(.heart, size: .large).foregroundStyle(.danger)
								WebUIIcon(.checkCircle, size: .large).foregroundStyle(.success)
								WebUIIcon(.alertTriangle, size: .large).foregroundStyle(.warning)
								WebUIIcon(.info, size: .large).foregroundStyle(.info)
								WebUIIcon(.bell, size: .large).foregroundStyle(.primary)
								WebUIIcon(.activity, size: .large).foregroundStyle(.textMuted)
							}
						}
						demoCard("Accessible label (role=img)") {
							HStack(spacing: 4) {
								WebUIIcon(.search, size: .large, title: "Search")
								WebUIIcon(.download, size: .large, title: "Download file")
								WebUIIcon(.cloud, size: .large, title: "Cloud storage")
								WebUIIcon(.settings, size: .large)
								Text("last one: decorative (aria-hidden)").font(.caption).foregroundStyle(.textMuted)
							}
						}
						demoCard("In composition (tree + empty state + alert)") {
							VStack(spacing: 3) {
								WebUITree<DemoTreeNode>(
									nodes: [
										WebUITree<DemoTreeNode>.Node(id: .src, label: "src", icon: .folder, children: [
											WebUITree<DemoTreeNode>.Node(id: .views, label: "views", icon: .folder, children: [
												WebUITree<DemoTreeNode>.Node(id: .homeView, label: "HomeView.swift", icon: .fileText),
												WebUITree<DemoTreeNode>.Node(id: .settingsView, label: "SettingsView.swift", icon: .fileText)
											])
										])
									],
									expanded: [.src, .views]
								)
								WebUIEmptyState(icon: .inbox, title: "No messages yet", message: "Check back later or connect a new account.")
								alertCard(tone: .success, title: "Deployed", message: "Release 2.3.1 is now live in production.")
							}
						}
						demoCard("Custom geometry (WebUIIconCustom, sanitized)") {
							HStack(spacing: 6) {
								WebUIIconCustom(
									name: "custom-diamond",
									body: "<path d=\"M12 2l9 10-9 10-9-10z\"/><line x1=\"3\" y1=\"12\" x2=\"21\" y2=\"12\"/>",
									size: .large,
									title: "Custom diamond"
								)
								WebUIIconCustom(
									name: "custom-sanitized",
									body: "<script>window.xss=1</script><circle cx=\"12\" cy=\"12\" r=\"9\"/><path d=\"M8 12h8\" onmouseover=\"alert(1)\"/>",
									size: .large
								)
								Text("right icon: script tag + on* handler stripped").font(.caption).foregroundStyle(.textMuted)
							}
						}
					}
				}
			}
		}
	}
}

/// the page's own styles, co-located with the page that renders them.
///
/// every member is a closed `Style([...])` literal over the typed ``StyleDecl``
/// vocabulary, so `@StyleScope` folds the whole sheet at compile time and the
/// page pays no declaration walk on the way to the bytes. the catalog rides the
/// page body once (``View/styleScope(_:)``), which is the statement that these
/// are the rules the page *can* address — a branch that does not render today
/// still ships its rule, and an element names one by ``View/styled(_:)``.
///
/// the declarations are the ones the page folded in place before the hoist, in
/// the order the chain folded them, so every class token and every sheet byte
/// is the same: only the declaration moved to one place.
///
/// a fold the design system's own vocabulary already spells — `.padding(4)`,
/// `.font(.caption)`, `VStack(spacing: 3)` — stays at its call site. those are
/// typed space/type/color doors, not ad-hoc styles, and a named `Style` member
/// around one would replace the vocabulary rather than hoist a declaration.
///
/// internal rather than private on purpose: `@StyleScope`'s extension role emits
/// an unmodified `extension ShowcasePageStyles: StyleScope {}`, and a witness the
/// member role spells with the type's own access cannot satisfy a requirement of
/// a more accessible conformance the way swift requires — the fold is worth more
/// than the narrower access, and nothing outside this file names the type.
///
/// the bottom of the file, not the top, for the same byte-neutrality: a
/// `LabeledField` mints its `for=`/`id` pair from `#fileID`/`#line`/`#column`
/// (`ElementID`), so a declaration inserted above a field pair renumbers every
/// field id below it and moves the served page. below the last declaration site
/// the catalog costs no line number, so the hoist is byte-for-byte invisible.
@StyleScope
enum ShowcasePageStyles {
	/// the "chained modifiers" demo's body: the sheet's large type step.
	static let chained = Style([.fontSize(.lg)])

	/// a token sample's caption: the smallest type step on the scale.
	static let tokenCaption = Style([.fontSize(.xxs)])

	/// the radius sample's square: the inset surface, strongly bordered.
	/// the five squares differ only in the `border-radius` an inline
	/// `dynamicStyle` writes, so the surface they share is one rule.
	static let radiusSampleSurface = Style([.backgroundColor(.backgroundInset), .border(.hairline, color: .borderStrong)])

	/// the shadow sample's outer box: padded, raised, rounded — three
	/// declarations folded in chain order into the one rule the token names.
	static let shadowSampleSurface = Style([.padding(4), .backgroundColor(.backgroundRaised), .cornerRadius(.lg)])
}
