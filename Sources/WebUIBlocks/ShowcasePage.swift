import Foundation
import WebUI
import WebUIDesignSystem
import WebUIChart

// MARK: - the page's identity vocabulary

/// every in-page section the sidebar deep-links to.
///
/// the slug is the url fragment (`#data-nav`) and the section element's `id`,
/// so the link a reader clicks and the section it scrolls to come from one
/// declaration. `@AnchorScope` maps a camelCase case to its kebab-case slug
/// unless a raw value spells it explicitly — the latter here, because these
/// fragments are a published url contract.
@AnchorScope
enum ShowcaseSection: String {
	case typography
	case layout
	case forms
	case buttons
	case media
	case lists
	case dataNav = "data-nav"
	case semantic
	case modifiers
	case designSystem = "design-system"
	case events
	case charts
	case theme
	case icons
	case shell
}

/// every region the showcase patches or anchors by identity.
///
/// the token is minted from the declaration; `idToken` renders the readable
/// spelling the live demos have always shipped, so a patch and the element it
/// replaces cannot name different regions.
@IDScope
enum ShowcaseRegion: String {
	/// the counter's value span.
	case counterValue = "counter-value"
	/// the echo demo's answer.
	case echoResult = "echo-result"
	/// the live preview's answer.
	case previewOutput = "preview-output"
	/// the content tab's panel body.
	case tabContent = "tab-content"
	/// the routed table.
	case interactiveTable = "demo-interactive"
	/// the column-visibility menu.
	case columnMenu = "column-menu"
	/// the routed pagination.
	case pagination = "demo-pagination"
	/// the routed file tree.
	case tree = "demo-tree"
	/// the live chat scroller.
	case liveChat = "live-chat"
	/// the demo modal.
	case modal = "demo-modal"
	/// the live-preview input (a gate-pinned anchor).
	case previewInput = "preview-input"
	/// the echo form (a gate-pinned anchor).
	case echoForm = "echo-form"
	/// the chat form (a gate-pinned anchor).
	case chatForm = "chat-form"
	/// the counter reset button (a gate-pinned anchor).
	case btnReset = "btn-reset"
	/// the custom-attribute demo's element.
	case customElement = "custom-element"
	/// the interactive card demo.
	case cardInteractive = "card-interactive"

	case alertDemoInfo = "alert-demo-info"
	case alertDemoWarning = "alert-demo-warning"
	case attDemo = "att-demo"
	case bannerDemo = "banner-demo"
	case btnDecrement = "btn-decrement"
	case btnIncrement = "btn-increment"
	case btnNormal = "btn-normal"
	case chatSend = "chat-send"
	case demoAttrs = "demo-attrs"
	case demoInputDisabled = "demo-input-disabled"
	case demoInputEmail = "demo-input-email"
	case demoInputError = "demo-input-error"
	case demoInputHelp = "demo-input-help"
	case demoInputLabeled = "demo-input-labeled"
	case demoInputNormal = "demo-input-normal"
	case demoInputSuccess = "demo-input-success"
	case demoInputWarning = "demo-input-warning"
	case demoTabs = "demo-tabs"
	case echoSubmit = "echo-submit"
	case fieldDomain = "field-domain"
	case fieldKey = "field-key"
	case fieldName = "field-name"
	case filterChips = "filter-chips"
	case formSubmit = "form-submit"
	case modalClose = "modal-close"
	case navSearch = "nav-search"
	case showcaseComposer = "showcase-composer"
	case showcaseList = "showcase-list"
	case showcasePanelSearch = "showcase-panel-search"
	case showcaseRail = "showcase-rail"
	case showcaseSearch = "showcase-search"
	case showcaseSegmented = "showcase-segmented"
	case showcaseSidebar = "showcase-sidebar"
	case tabDetails = "tab-details"
	case tabOverview = "tab-overview"
	case tabSettings = "tab-settings"
	case toTop = "to-top"
	case toastDemo = "toast-demo"

	var idToken: String { rawValue }
}

/// the shell demo's sidebar vocabulary.
package enum SidebarDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case chat
	case bots
	case settings

	package var description: String { rawValue }
}

/// the shell demo's segmented-control vocabulary.
package enum SegmentedDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case sessions
	case cli

	package var description: String { rawValue }
}

/// the shell demo's list vocabulary.
package enum ListDemoItem: String, Hashable, Sendable, CustomStringConvertible {
	case one
	case two

	package var description: String { rawValue }
}


/// the component-catalog tree's node vocabulary.
enum DemoTreeNode: String, Hashable, Sendable, CustomStringConvertible {
	case a
	case s
	case f
	case src
	case views
	case homeView = "HomeView"
	case settingsView = "SettingsView"

	var description: String { rawValue }
}

/// the static preview form's csrf scope.
enum ShowcaseForm: String, CSRFScope {
	case demo = "demo-form"
}

/// the static preview's csrf token: deterministic by construction (a stable
/// digest of the scope and secret — no clock, no entropy), so the generated
/// `designer/previews/showcase.html` is byte-stable across renders. the demo
/// form posts nowhere a verifier reads; a live host mints its own token with
/// ``CSRFProtection/token(for:secret:maxAge:now:)``.
private func staticPreviewToken(for scope: some CSRFScope) -> String {
	let digest = SHA256Digest.hex(SHA256Digest.hash(Array("\(scope.scopeName):showcase-secret".utf8)))
	return Base64.encode(Array("\(scope.scopeName):0:preview:\(digest)".utf8))
}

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

    // MARK: - Top Bar
    func topBar() -> some View {
        Header(class: ClassName(SheetClass.showcaseHeader.css)) {
            HStack(alignment: .center, spacing: 4) {
                Heading("WebUI Showcase", level: .h1).sheetClass(SheetClass.showcaseTitle)
                Span(class: ClassName(SheetClass.showcaseBadge.css)) { Text("v1.0") }
                WebUIThemeToggle()
                Spacer()
                Span(class: ClassName(SheetClass.showcaseStatus.css)) { WebUIEngineStatus() }
            }.padding(.horizontal, 6).padding(.vertical, 3)
        }
    }

    // MARK: - Sidebar
    func sidebar() -> some View {
        Navigation(class: ClassName(SheetClass.showcaseSidebar.css)) {
            VStack(spacing: 1) {
                sidebarLink("Typography", .typography)
                sidebarLink("Layout", .layout)
                sidebarLink("Forms & Input", .forms)
                sidebarLink("Buttons", .buttons)
                sidebarLink("Media", .media)
                sidebarLink("Lists & Tables", .lists)
                sidebarLink("Data & Navigation", .dataNav)
                sidebarLink("Semantic HTML", .semantic)
                sidebarLink("Modifiers", .modifiers)
                sidebarLink("Design System", .designSystem)
                sidebarLink("Event Handling", .events)
                sidebarLink("Charts", .charts)
                sidebarLink("CSS Theme", .theme)
                sidebarLink("Icons", .icons)
            }.padding(4)
        }
    }

    func sidebarLink(_ label: String, _ section: ShowcaseSection) -> some View {
        Link(label, href: "#" + section.fragmentSlug).sheetClass(SheetClass.showcaseSidebarLink).dynamicStyle(.display, "block").padding(.horizontal, 3).padding(.vertical, 2)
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

    // MARK: - Helpers

    /// one validation-state field: `LabeledContent`'s label row and helper text
    /// around the stateless `TextField`, whose class list carries the state the
    /// sheet tints. the two core doors together are the bytes the deprecated
    /// field component emitted.
    func field(
        _ label: String,
        _ state: ValidationState,
        _ region: ShowcaseRegion,
        placeholder: String? = nil,
        type: InputType = .text,
        disabled: Bool = false,
        help: String? = nil
    ) -> some View {
        let stateClass: String
        switch state {
        case .none: stateClass = ""
        case .success: stateClass = " " + SheetClass.inputSuccess.css
        case .warning: stateClass = " " + SheetClass.inputWarning.css
        case .error: stateClass = " " + SheetClass.inputError.css
        }
        return LabeledContent(
            label: label,
            controlID: region.idToken,
            helper: help,
            helperIsError: state == .error
        ) {
            TextField(
                placeholder ?? label,
                id: region,
                type: type,
                disabled: disabled,
                class: ClassName(SheetClass.input.css + stateClass)
            )
        }
    }

    /// one alert block: the sheet's `alert` panel, its tone class, the tone's
    /// semantic glyph and the body columns.
    ///
    /// a `region` makes the block dismissible: the close button patches that
    /// region away, which is the routed shape the deprecated component's
    /// `onDismiss` produced — the handler still receives a `me` ref, and the
    /// element it names is the region the page declared rather than a minted
    /// one, so a re-render cannot renumber it.
    func alertCard(
        tone: Tone,
        title: String? = nil,
        message: String,
        region: ShowcaseRegion? = nil
    ) -> some View {
        let toneClass: String
        switch tone {
        case .info: toneClass = SheetClass.alertInfo.css
        case .success: toneClass = SheetClass.alertSuccess.css
        case .warning: toneClass = SheetClass.alertWarning.css
        case .danger: toneClass = SheetClass.alertDanger.css
        case .neutral: toneClass = SheetClass.alertNeutral.css
        case .primary, .secondary: toneClass = "alert--\(tone.rawValue)"
        }
        let glyph: IconName
        switch tone {
        case .info, .neutral, .primary, .secondary: glyph = .info
        case .success: glyph = .checkCircle
        case .warning: glyph = .alertTriangle
        case .danger: glyph = .xCircle
        }

        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.alert.css + " " + toneClass)),
            .role(.alert),
        ]
        if let region { attributes.append(.id(region)) }
        if region != nil { attributes.append(.behavior(name: "data-dismissible", value: "")) }

        return Element(.div, attributes) {
            Element(.div, [.class(ClassName(SheetClass.alertIcon.css + " fill-slot"))]) { WebUIIcon(glyph, size: .slot) }
            Element(.div, [.sheetClass(SheetClass.alertBody)]) {
                if let title {
                    Element(.div, [.sheetClass(SheetClass.alertTitle)]) { Text(title) }
                }
                Element(.div, [.sheetClass(SheetClass.alertMessage)]) { Text(message) }
            }
            if let region {
                Button("×", type: .button)
                    .sheetClass(SheetClassText("alert__close"))
                    // the close button sits inside the `if let` branch's id scope, so an unnamed binding would mint the same scoped id in every alert card; name it from the region's own token instead.
                    .on(.click, token: region.token) { _ in
                        .fragments([FragmentUpdate(FragmentPatch.replace(region) { EmptyView() })])
                    }
            }
        }
    }

    func heatmapCells() -> [ChartMark] {
        let intensities: [[Double]] = [
            [0.1, 0.5, 0.9, 0.3, 0.7],
            [0.2, 0.8, 0.4, 0.6, 0.1],
            [0.9, 0.3, 0.7, 0.2, 0.5],
            [0.4, 0.6, 0.1, 0.8, 0.3],
            [0.7, 0.2, 0.5, 0.9, 0.6],
        ]
        var marks: [ChartMark] = []
        for (h, row) in intensities.enumerated() {
            for (d, v) in row.enumerated() {
                marks.append(.rect(
                    xStart: .value("Hour", Double(h)),
                    xEnd: .value("Hour", Double(h + 1)),
                    yStart: .value("Day", Double(d)),
                    yEnd: .value("Day", Double(d + 1)),
                    intensity: v
                ))
            }
        }
        return marks
    }

    /// a page section: the section's node, keyed by its anchor id.
    ///
    /// the builder already hands every block a `ViewNode`, so this helper takes
    /// one and adds nothing — no erasure boundary, no per-section frame. the
    /// markup is identical: a node renders its children in order.
    func section(_ section: ShowcaseSection, @ViewBuilder content: () -> ViewNode) -> ViewNode {
        Section(class: ClassName(SheetClass.showcaseSection.css)) {
            content()
        }.id(section.fragmentSlug).viewNode
    }

    func demoCard<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        WebUICard(elevation: .outlined) {
            VStack(spacing: 3) {
                Heading(title, level: .h3).sheetClass(SheetClass.demoCardTitle)
                Div(class: ClassName(SheetClass.demoCardBody.css)) {
                    content()
                }
            }.padding(4)
        }
    }

    @Sendable func div(_ text: String, _ className: ClassName) -> some View {
        Div(class: className) { Text(text) }
    }

    func colorSwatch(_ name: String, _ token: String, _ value: String) -> some View {
        // single class string: a chained .class() on a tag that already
        // carries a class attribute is skipped by attribute injection.
        HStack(alignment: .center, spacing: 3) {
            Div(class: ClassName("swatch swatch-\(name.lowercased())")) { Text("") }.width(.px(40)).height(.px(40))
            VStack(spacing: .px(2)) {
                Text(name).font(.subheadline).fontWeight(.semibold)
                Text(token).font(.caption)
                Text(value).font(.caption)
            }
        }
    }

    func tokenRow(_ name: String, _ token: String, _ value: String? = nil) -> some View {
        HStack(spacing: 3) {
            Text(name).font(.subheadline).fontWeight(.semibold).width(.px(120))
            Text(token).font(.caption).width(.px(200))
            if let value {
                Text(value).font(.caption)
            }
        }
    }

    func spacingSample(_ token: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Div(class: ClassName(SheetClass.spacingSample.css)) { Text("") }.width(.custom(value)).height(.px(24)).background(.primary)
            Text(token).styled(ShowcasePageStyles.tokenCaption)
            Text(value).styled(ShowcasePageStyles.tokenCaption)
        }
    }

    func radiusSample(_ token: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Div(class: ClassName(SheetClass.radiusSample.css)) { Text("") }
                .width(.px(40)).height(.px(40))
                .styled(ShowcasePageStyles.radiusSampleSurface)
                // the sample must actually wear the token it names — otherwise
                // five identical squares document nothing
                .dynamicStyle(.custom("border-radius"), "var(\(token))")
            Text(token).styled(ShowcasePageStyles.tokenCaption)
            Text(value).styled(ShowcasePageStyles.tokenCaption)
        }
    }

    func shadowSample(_ token: String, _ label: String) -> some View {
        Div(class: ClassName(SheetClass.shadowSample.css)) {
            VStack(spacing: 1) {
                Text(label).font(.subheadline).fontWeight(.semibold)
                Text(token).font(.caption)
            }.padding(4)
        }.styled(ShowcasePageStyles.shadowSampleSurface)
            .attribute("style", "box-shadow: var(\(token));")
    }

    func placeholderSVG() -> String {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="240" height="150" viewBox="0 0 240 150" role="img" aria-label="Sample image">
          <defs>
            <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0" stop-color="#eef2ff"/>
              <stop offset="1" stop-color="#e0e7ff"/>
            </linearGradient>
          </defs>
          <rect width="240" height="150" rx="10" fill="url(#bg)"/>
          <circle cx="58" cy="52" r="16" fill="#6366f1"/>
          <path d="M24 118 L78 74 L112 104 L150 66 L216 118 Z" fill="#6366f1" opacity="0.85"/>
          <text x="120" y="138" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="12" fill="#3730a3">240  150 — inline svg</text>
        </svg>
        """
        return svg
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
