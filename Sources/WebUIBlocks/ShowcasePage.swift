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
		}
	}

    // MARK: - Top Bar
    func topBar() -> some View {
        Header(class: ClassName(SheetClass.showcaseHeader.css)) {
            HStack(alignment: .center, spacing: 16) {
                Heading("WebUI Showcase", level: .h1).sheetClass(SheetClass.showcaseTitle)
                Span(class: ClassName(SheetClass.showcaseBadge.css)) { Text("v1.0") }
                WebUIThemeToggle()
                Spacer()
                Span(class: ClassName(SheetClass.showcaseStatus.css)) { WebUIEngineStatus() }
            }.padding(horizontal: 24, vertical: 12)
        }
    }

    // MARK: - Sidebar
    func sidebar() -> some View {
        Navigation(class: ClassName(SheetClass.showcaseSidebar.css)) {
            VStack(spacing: 4) {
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
            }.padding(16)
        }
    }

    func sidebarLink(_ label: String, _ section: ShowcaseSection) -> some View {
        Link(label, href: "#" + section.fragmentSlug).sheetClass(SheetClass.showcaseSidebarLink).display("block").padding(horizontal: 12, vertical: 6)
    }

    // MARK: - Main Content
    func mainContent(_ door: ShowcaseStateDoor) -> some View {
        return Main(class: ClassName(SheetClass.showcaseContent.css)) {
            VStack(spacing: 32) {
                // 1. Typography
                section(.typography) {
                    VStack(spacing: 16) {
                        Heading("Text renders escaped content", level: .h2)
                        demoCard("Text View") {
                            VStack(spacing: 8) {
                                Text("Plain text content")
                                Text("<script>alert('xss')</script>").sheetClass(SheetClass.textEscaped)
                            }
                        }
                        demoCard("Heading Levels") {
                            VStack(spacing: 8) {
                                Heading("Heading 1", level: .h1)
                                Heading("Heading 2", level: .h2)
                                Heading("Heading 3", level: .h3)
                                Heading("Heading 4", level: .h4)
                                Heading("Heading 5", level: .h5)
                                Heading("Heading 6", level: .h6)
                            }
                        }
                        demoCard("Paragraph & Link") {
                            VStack(spacing: 8) {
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
                    VStack(spacing: 16) {
                        Heading("VStack, HStack, ZStack, Grid, ScrollView", level: .h2)
                        demoCard("VStack (vertical stack)") {
                            VStack(alignment: .center, spacing: 8) {
                                div("Item 1", ClassName(SheetClass.demoBox.css))
                                div("Item 2", ClassName(SheetClass.demoBox.css))
                                div("Item 3", ClassName(SheetClass.demoBox.css))
                            }
                        }
                        demoCard("HStack (horizontal stack)") {
                            HStack(alignment: .center, spacing: 12) {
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
                                VStack(spacing: 8) {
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
                    VStack(spacing: 16) {
                        Heading("All input types, textarea, select, form with CSRF", level: .h2)
                        demoCard("Input Types") {
                            VStack(spacing: 12) {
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
                            VStack(spacing: 8) {
                                LabeledField("Bio:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
                                    TextArea(id: field, placeholder: "Tell us about yourself...", rows: 4)
                                }
                            }
                        }
                        demoCard("Select") {
                            VStack(spacing: 8) {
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
                                VStack(spacing: 12) {
                                    LabeledField("Name:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
                                        Input(id: field, placeholder: "Your name", type: .text)
                                    }
                                    LabeledField("Message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
                                        TextArea(id: field, placeholder: "Your message", rows: 3)
                                    }
                                    Button("Submit", id: ShowcaseRegion.formSubmit.idToken, type: .submit)
                                }
                            }
                        }
                        demoCard("Custom Attributes") {
                            Input(
                                id: ShowcaseRegion.demoAttrs.idToken,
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
                    VStack(spacing: 16) {
                        Heading("Button with all types", level: .h2)
                        demoCard("Button Types") {
                            HStack(spacing: 12) {
                                Button("Submit", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .submit)
                                Button("Button", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonSecondary.css), type: .button)
                                Button("Reset", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css), type: .reset)
                            }
                        }
                        demoCard("Button States") {
                            VStack(spacing: 12) {
                                HStack(spacing: 12) {
                                    Button("Normal", id: ShowcaseRegion.btnNormal.idToken, class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .button)
                                    Button("Disabled", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonPrimary.css), type: .button, disabled: true)
                                }
                                HStack(spacing: 12) {
                                    Button("Named", class: ClassName(SheetClass.button.css + " " + SheetClass.buttonDanger.css), type: .button, name: "action")
                                }
                            }
                        }
                    }
                }

                // 5. Media
                section(.media) {
                    VStack(spacing: 16) {
                        Heading("Media — self-contained, CSP-friendly", level: .h2)
                        demoCard("Inline SVG placeholder") {
                            VStack(spacing: 8) {
                                Raw(.trusted(placeholderSVG()))
                                Paragraph("Self-contained inline SVG — no network requests, safe under the document's content-security-policy.")
                            }
                        }
                        demoCard("Image with sanitized URL") {
                            VStack(spacing: 8) {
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
                    VStack(spacing: 16) {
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
                        	VStack(spacing: 12) {
                        		columnMenu(door)
                        		interactiveTable(door)
                        	}
                        }
                    }
                }

                // 6b. Data & Navigation
                section(.dataNav) {
                    VStack(spacing: 16) {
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
                            VStack(spacing: 16) {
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
                            VStack(spacing: 12) {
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
                    VStack(spacing: 16) {
                        Heading("Semantic HTML5 elements", level: .h2)
                        demoCard("Navigation") {
                            Navigation(class: ClassName(SheetClass.demoNav.css)) {
                                Link("Home", href: "/")
                                Link("About", href: "/about")
                                Link("Contact", href: "/contact")
                            }
                        }
                        demoCard("Header / Footer / Main / Aside") {
                            VStack(spacing: 8) {
                                Header(class: ClassName(SheetClass.demoSemantic.css)) { Text("Header content") }
                                Main(class: ClassName(SheetClass.demoSemantic.css)) { Text("Main content area") }
                                Aside(class: ClassName(SheetClass.demoSemantic.css)) { Text("Sidebar content") }
                                Footer(class: ClassName(SheetClass.demoSemantic.css)) { Text("Footer content") }
                            }
                        }
                        demoCard("Div / Span") {
                            VStack(spacing: 8) {
                                Div(class: ClassName(SheetClass.demoBox.css)) {
                                    Span(class: ClassName(SheetClass.demoHighlight.css)) { Text("Span inside a Div") }
                                }
                            }
                        }
                    }
                }

                // 8. Modifiers
                section(.modifiers) {
                    VStack(spacing: 16) {
                        Heading("All modifier methods demonstrated", level: .h2)
                        demoCard("Background & Foreground") {
                            Text("Colored text")
                                .backgroundColor("var(--color-info-soft)")
                                .foregroundColor("var(--color-info-strong)")
                                .padding(12)
                        }
                        demoCard("Typography Modifiers") {
                            VStack(spacing: 8) {
                                Text("Font size 24, weight bold")
                                    .font(size: 24, weight: "bold")
                                Text("Custom font family")
                                    .fontFamily("Georgia, serif")
                                Text("Right-aligned text")
                                    .textAlign("right")
                                    .width(.percent(100))
                                    .display("block")
                            }
                        }
                        demoCard("Spacing Modifiers") {
                            VStack(spacing: 8) {
                                Text("Padding 20px all sides")
                                    .padding(20)
                                    .backgroundColor("var(--color-success-soft)")
                                Text("Padding horizontal 32, vertical 16")
                                    .padding(horizontal: 32, vertical: 16)
                                    .backgroundColor("var(--color-warning-soft)")
                                Text("Margin 24px")
                                    .margin(24)
                                    .backgroundColor("var(--color-danger-soft)")
                            }
                        }
                        demoCard("Dimension Modifiers") {
                            VStack(spacing: 8) {
                                Text("Width 300px, height 60px")
                                    .width(.px(300))
                                    .height(.px(60))
                                    .backgroundColor("var(--color-primary-soft)")
                                Text("Max width 400px")
                                    .maxWidth("400px")
                                    .backgroundColor("var(--color-success-soft)")
                            }
                        }
                        demoCard("Border Modifiers") {
                            VStack(spacing: 8) {
                                Text("Solid border")
                                    .border("2px solid #3b82f6")
                                    .padding(12)
                                Text("Rounded corners")
                                    .border("1px solid #d1d5db")
                                    .cornerRadius("8px")
                                    .padding(12)
                            }
                        }
                        demoCard("Layout Modifiers") {
                            VStack(spacing: 8) {
                                Text("Flex item")
                                    .display("flex")
                                    .flex("1")
                                    .backgroundColor("var(--color-info-soft)")
                                    .padding(12)
                            }
                        }
                        demoCard("Conditional Display (showIf)") {
                            HStack(spacing: 12) {
                                Text("Always visible").padding(12).backgroundColor("var(--color-success-soft)")
                                Text("Hidden").showIf(false).padding(12).backgroundColor("var(--color-danger-soft)")
                                Text("Visible").showIf(true).padding(12).backgroundColor("var(--color-success-soft)")
                            }
                        }
                        demoCard("HTML Attributes (id, class)") {
                            Text("Custom ID and class")
                                .id(ShowcaseRegion.customElement.idToken)
                                .sheetClass(SheetClass.highlightBox)
                                .padding(12)
                                .backgroundColor("var(--color-warning-soft)")
                        }
                        demoCard("Chained Modifiers") {
                            Text("Chained: font  padding  background  border  corner radius")
                                .font(size: 18, weight: "600")
                                .padding(16)
                                .backgroundColor("var(--color-info-soft)")
                                .border("1px solid var(--color-info-ring)")
                                .cornerRadius("12px")
                                .width(.percent(100))
                                .display("block")
                        }
                    }
                }

                // 9. Design System
                section(.designSystem) {
                    VStack(spacing: 16) {
                        Heading("Component catalog", level: .h2)

                        demoCard("WebUIButton — all variants") {
                            VStack(spacing: 12) {
                                HStack(spacing: 8) {
                                    WebUIButton("Primary", appearance: .primary, size: .md)
                                    WebUIButton("Secondary", appearance: .secondary, size: .md)
                                    WebUIButton("Outline", appearance: .outline, size: .md)
                                    WebUIButton("Ghost", appearance: .ghost, size: .md)
                                }
                                HStack(spacing: 8) {
                                    WebUIButton("Danger", appearance: .danger, size: .md)
                                    WebUIButton("Success", appearance: .success, size: .md)
                                    WebUIButton("Warning", appearance: .warning, size: .md)
                                }
                            }
                        }
                        demoCard("WebUIButton — all sizes") {
                            HStack(alignment: .center, spacing: 8) {
                                WebUIButton("Small", appearance: .primary, size: .sm)
                                WebUIButton("Medium", appearance: .primary, size: .md)
                                WebUIButton("Large", appearance: .primary, size: .lg)
                            }
                        }
                        demoCard("WebUIButton — states") {
                            HStack(spacing: 8) {
                                WebUIButton("Disabled", appearance: .primary, disabled: true)
                                WebUIButton("Full Width", appearance: .primary, fullWidth: true).width(.px(300))
                                WebUIButton("Loading", appearance: .primary, loading: true)
                            }
                        }
                        demoCard("WebUIInput — all states") {
                            VStack(spacing: 12) {
                                WebUIInput(placeholder: "Normal input", state: .none, id: ShowcaseRegion.demoInputNormal.idToken, label: "Normal input")
                                WebUIInput(placeholder: "Error state", state: .error, id: ShowcaseRegion.demoInputError.idToken, label: "Error state")
                                WebUIInput(placeholder: "Success state", state: .success, id: ShowcaseRegion.demoInputSuccess.idToken, label: "Success state")
                                WebUIInput(placeholder: "Warning state", state: .warning, id: ShowcaseRegion.demoInputWarning.idToken, label: "Warning state")
                                WebUIInput(placeholder: "Disabled input", disabled: true, id: ShowcaseRegion.demoInputDisabled.idToken, label: "Disabled input")
                                WebUIInput(placeholder: "With help text", id: ShowcaseRegion.demoInputHelp.idToken, label: "With help text", helpText: "Must be at least 3 characters")
                                WebUIInput(placeholder: "With label", id: ShowcaseRegion.demoInputLabeled.idToken, label: "Username")
                                WebUIInput(placeholder: "Email type", id: ShowcaseRegion.demoInputEmail.idToken, type: .email, label: "Email")
                            }
                        }
                        demoCard("WebUICard — all variants") {
                            VStack(spacing: 12) {
                                WebUICard(elevation: .elevated) {
                                    VStack(spacing: 8) {
                                        Heading("Elevated Card", level: .h3)
                                        Paragraph("This card has a shadow/elevation effect.")
                                    }.padding(16)
                                }
                                WebUICard(elevation: .outlined) {
                                    VStack(spacing: 8) {
                                        Heading("Outlined Card", level: .h3)
                                        Paragraph("This card has a border outline.")
                                    }.padding(16)
                                }
                                WebUICard(elevation: .flat) {
                                    VStack(spacing: 8) {
                                        Heading("Flat Card", level: .h3)
                                        Paragraph("This card has no shadow or border.")
                                    }.padding(16)
                                }
                                WebUICard(elevation: nil, interactive: true) {
                                    VStack(spacing: 8) {
                                        Heading("Interactive Card", level: .h3)
                                        Paragraph("Hover over this card.")
                                    }.padding(16)
                                }.id(ShowcaseRegion.cardInteractive.idToken)
                            }
                        }
                        demoCard("WebUIBadge — all variants and sizes") {
                            VStack(spacing: 12) {
                                HStack(spacing: 8) {
                                    WebUIBadge("Primary", tone: .primary)
                                    WebUIBadge("Secondary", tone: .secondary)
                                    WebUIBadge("Success", tone: .success)
                                    WebUIBadge("Warning", tone: .warning)
                                    WebUIBadge("Danger", tone: .danger)
                                    WebUIBadge("Info", tone: .info)
                                    WebUIBadge("Neutral", tone: .neutral)
                                }
                                HStack(alignment: .center, spacing: 8) {
                                    WebUIBadge("SM", tone: .primary, size: .sm)
                                    WebUIBadge("MD", tone: .primary, size: .md)
                                    WebUIBadge("LG", tone: .primary, size: .lg)
                                }
                                HStack(spacing: 8) {
                                    WebUIBadge("With dot", tone: .success, dot: true)
                                    WebUIBadge("Alert", tone: .danger, dot: true)
                                }
                            }
                        }
                        demoCard("WebUIAlert — all variants") {
                            VStack(spacing: 12) {
                                WebUIAlert(tone: .info, message: "This is an informational alert.")
                                WebUIAlert(tone: .success, message: "Operation completed successfully!")
                                WebUIAlert(tone: .warning, message: "Please review your input before continuing.")
                                WebUIAlert(tone: .danger, message: "An error occurred while processing your request.")
                            }
                        }
                        demoCard("WebUIAlert — with title and dismissible") {
                            VStack(spacing: 12) {
                                WebUIAlert(tone: .info, title: "Heads up!", message: "This alert has a title and can be dismissed.", dismissible: true, id: ShowcaseRegion.alertDemoInfo.idToken)
                                    .onDismiss { me, _ in [me.remove()] }
                                WebUIAlert(tone: .warning, title: "Warning", message: "Dismissible warning alert.", dismissible: true, id: ShowcaseRegion.alertDemoWarning.idToken)
                                    .onDismiss { me, _ in [me.remove()] }
                            }
                        }
                        demoCard("WebUITabs") {
                            WebUITabs(
                                tabs: [
                                    TabItem(id: ShowcaseRegion.tabOverview.idToken, label: "Overview"),
                                    TabItem(id: ShowcaseRegion.tabDetails.idToken, label: "Details"),
                                    TabItem(id: ShowcaseRegion.tabSettings.idToken, label: "Settings"),
                                ],
                                activeTab: "tab-overview",
                                id: ShowcaseRegion.demoTabs.idToken
                            )
                        }
                        demoCard("WebUIAvatar — all sizes") {
                            HStack(alignment: .center, spacing: 16) {
                                WebUIAvatar(initials: "TS", size: .sm)
                                WebUIAvatar(initials: "TS", size: .md)
                                WebUIAvatar(initials: "TS", size: .lg)
                                WebUIAvatar(initials: "TS", size: .xl)
                            }
                        }
                        demoCard("WebUIAvatar — with status indicator") {
                            HStack(spacing: 16) {
                                WebUIAvatar(initials: "JD", size: .lg, status: .online)
                                WebUIAvatar(initials: "AS", size: .lg, status: .away)
                                WebUIAvatar(initials: "MK", size: .lg, status: .busy)
                            }
                        }
                        demoCard("WebUIProgress — all variants") {
                            VStack(spacing: 12) {
                                WebUIProgress(value: 0.25, tone: .primary, showLabel: true)
                                WebUIProgress(value: 0.5, tone: .success, showLabel: true)
                                WebUIProgress(value: 0.75, tone: .warning, showLabel: true)
                                WebUIProgress(value: 1.0, tone: .danger, showLabel: true)
                            }
                        }
                        demoCard("WebUIProgress — all sizes") {
                            VStack(spacing: 12) {
                                WebUIProgress(value: 0.6, tone: .primary, size: .sm)
                                WebUIProgress(value: 0.6, tone: .primary, size: .md)
                                WebUIProgress(value: 0.6, tone: .primary, size: .lg)
                            }
                        }
                        demoCard("WebUISkeleton — all variants") {
                            VStack(spacing: 12) {
                                WebUISkeleton(shape: .text)
                                WebUISkeleton(shape: .title)
                                WebUISkeleton(shape: .avatar)
                                WebUISkeleton(shape: .card)
                                WebUISkeleton(shape: .text, count: 3)
                            }
                        }
                        demoCard("WebUIToast — all variants") {
                            VStack(spacing: 12) {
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
                            WebUIModal(title: "Example Modal", id: ShowcaseRegion.modal.idToken) {
                                VStack(spacing: 12) {
                                    Paragraph("This is the modal body content.")
                                    Paragraph("You can put any views here.")
                                }
                            } footer: {
                                WebUIButton("Close", appearance: .ghost, size: .sm, id: ShowcaseRegion.modalClose.idToken, onTap: { _ in
                                    [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.modal) { EmptyView() })]
                                })
                                WebUIButton("Save", appearance: .primary, size: .sm)
                            }
                            .onDismiss { me, _ in [me.remove()] }
                        }
                        demoCard("WebUISeparator - rule, labelled, glyph, vertical") {
                            VStack(spacing: 8) {
                                HStack(alignment: .center, spacing: 16) {
                                    Text("left")
                                    WebUISeparator(orientation: .vertical)
                                    Text("right")
                                }
                                WebUISeparator()
                                WebUISeparator("or")
                                WebUISeparator(icon: .chevronDown)
                                WebUISeparator(strong: true)
                            }
                        }
                        demoCard("WebUIKbd - key, combo, sizes") {
                            HStack(alignment: .center, spacing: 16) {
                                WebUIKbd("K")
                                WebUIKbd(["Ctrl", "K"])
                                WebUIKbd(["Ctrl", "Shift", "P"], separator: "+")
                                WebUIKbd("Esc", size: .sm)
                                WebUIKbd("Enter", size: .lg)
                            }
                        }
                        demoCard("WebUIAspectRatio - wide, standard, photo, square, portrait, tall") {
                            VStack(spacing: 12) {
                                HStack(alignment: .top, spacing: 12) {
                                    WebUIAspectRatio(.wide, label: "21 / 9").width(.px(220))
                                    WebUIAspectRatio(.standard, label: "16 / 9").width(.px(180))
                                    WebUIAspectRatio(.photo, label: "4 / 3").width(.px(130))
                                    WebUIAspectRatio(.square, label: "1 / 1").width(.px(90))
                                }
                                HStack(alignment: .top, spacing: 12) {
                                    WebUIAspectRatio(.portrait, label: "3 / 4").width(.px(90))
                                    WebUIAspectRatio(.tall, label: "9 / 16").width(.px(90))
                                }
                            }
                        }
                        demoCard("WebUICircularProgress - tones, sizes, indeterminate") {
                            HStack(alignment: .center, spacing: 24) {
                                WebUICircularProgress(value: 0.72, label: "72", sublabel: "%", ariaLabel: "Storage used")
                                WebUICircularProgress(value: 1, label: "100", sublabel: "%", tone: .success, ariaLabel: "Checks passed")
                                WebUICircularProgress(value: 0.35, tone: .warning, size: .sm, ariaLabel: "Warning level")
                                WebUICircularProgress(value: 0.6, tone: .danger, size: .lg, ariaLabel: "Error rate")
                                WebUICircularProgress(value: 0, indeterminate: true, ariaLabel: "Loading")
                            }
                        }
                        demoCard("WebUIInputGroup - glyph, prefix, suffix, error") {
                            VStack(spacing: 12) {
                                WebUIInputGroup(placeholder: "Search", icon: .search, suffix: "Ctrl+K", ariaLabel: "Search")
                                WebUIInputGroup(placeholder: "0.00", prefix: "$", suffix: "USD", type: .number, ariaLabel: "Amount")
                                WebUIInputGroup(placeholder: "you", prefix: "https://", suffix: ".example.com", ariaLabel: "Your domain")
                                WebUIInputGroup(placeholder: "amount", prefix: "$", suffix: "over limit", state: .error, ariaLabel: "Amount")
                            }
                        }
                        demoCard("WebUIBanner - info, success, warning, danger, dismissible") {
                            VStack(spacing: 12) {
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
                            VStack(spacing: 16) {
                                WebUICard(
                                    elevation: .outlined,
                                    eyebrow: "Uptime",
                                    title: "99.98%",
                                    description: "Rolling 30 days",
                                    headerIcon: .activity,
                                    text: "Two incidents, both under five minutes.",
                                    footerMeta: "updated 2m ago",
                                    actions: {
                                        WebUIButton("Inspect", appearance: .ghost, size: .sm)
                                        WebUIButton("Share", appearance: .primary, size: .sm)
                                    }
                                ) {
                                    Text("The body keeps its own padding; every anatomy slot is optional.")
                                }
                                HStack(alignment: .top, spacing: 16) {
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
                            VStack(spacing: 16) {
                                LabeledContent(label: "Workspace name", controlID: "field-name", required: true, count: "4 / 32", helper: "Shown to everyone in the org.") {
                                    WebUIInput(placeholder: "acme", id: ShowcaseRegion.fieldName.idToken)
                                }
                                LabeledContent(label: "API key", controlID: "field-key", note: "invalid", noteKind: .error, helper: "Regenerate it from the console.", helperIsError: true) {
                                    WebUIInput(placeholder: "key_...", id: ShowcaseRegion.fieldKey.idToken)
                                }
                                LabeledContent(label: "Domain", controlID: "field-domain", note: "available", noteKind: .success) {
                                    WebUIInput(placeholder: "acme.dev", id: ShowcaseRegion.fieldDomain.idToken)
                                }
                            }
                        }
                        demoCard("WebUIItem - rows with hover-revealed actions") {
                            Div {
                                WebUIItem(title: "web-01", subtitle: "us-east-1", meta: "42 ms", icon: .server, selected: true, actions: [
                                    WebUIButton("Open", appearance: .ghost, size: .sm).viewNode,
                                    WebUIButton("Restart", appearance: .danger, size: .sm).viewNode
                                ])
                                WebUIItem(title: "api-01", subtitle: "eu-west-2", meta: "18 ms", icon: .server, actions: [
                                    WebUIButton("Open", appearance: .ghost, size: .sm).viewNode
                                ])
                                WebUIItem(title: "search-01", subtitle: "us-west-2", meta: "61 ms", icon: .server)
                            }
                        }
                        demoCard("WebUIToggleGroup - filter chips") {
                            WebUIToggleGroup(options: [
                                WebUIToggleGroup.Option("all", "All", selected: true),
                                WebUIToggleGroup.Option("web", "Web"),
                                WebUIToggleGroup.Option("api", "API"),
                                WebUIToggleGroup.Option("search", "Search", selected: true),
                            ], id: ShowcaseRegion.filterChips.idToken)
                        }
                        demoCard("WebUIScrollTop - with progress ring") {
                            Div(class: ClassName(SheetClass.scrollTopStage.css)) {
                                Paragraph("The affordance floats over its stage and its ring fills with scroll progress.")
                                WebUIScrollTop(progress: 0.35, id: ShowcaseRegion.toTop.idToken)
                            }
                        }
                        demoCard("WebUINavbar - search slot and hamburger") {
                            VStack(spacing: 12) {
                                WebUINavbar(
                                    brand: "Acme",
                                    links: [WebUINavbar.Link("Overview", href: "#", active: true), WebUINavbar.Link("Runs", href: "#")],
                                    search: WebUINavbar.Search(placeholder: "Search runs", shortcut: "Ctrl K", id: ShowcaseRegion.navSearch.idToken),
                                    mobileMenu: true
                                ) {
                                    WebUIButton("New run", appearance: .primary, size: .sm)
                                }
                            }
                        }
                        demoCard("WebUIMenu - header, search, sections, item chrome") {
                            HStack(alignment: .top, spacing: 16) {
                                WebUIMenu<String>(items: [
                                    WebUIMenu<String>.Item("Profile", icon: .user),
                                    WebUIMenu<String>.Item("Settings", icon: .settings, hint: "Ctrl ,"),
                                    WebUIMenu<String>.Item("Invite teammates", icon: .plus, dividerBefore: true),
                                ], header: "Account", panel: true)
                                WebUIMenu<String>(items: [
                                    WebUIMenu<String>.Item("Overview", active: true),
                                    WebUIMenu<String>.Item("Members", avatar: "DA", section: "Team"),
                                    WebUIMenu<String>.Item("Billing", submenu: true),
                                    WebUIMenu<String>.Item("Delete workspace", danger: true, dividerBefore: true),
                                ], search: "Find a page", panel: true)
                            }
                        }
                    }
                }

                // 9b. Shell Components
                section(.shell) {
                    VStack(spacing: 16) {
                        Heading("App-frame shell building blocks", level: .h2)

                        demoCard("WebUISidebar — full + rail") {
                            VStack(alignment: .leading, spacing: 12) {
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
                            WebUIListView<ListDemoItem>(
                                items: [
                                    WebUIListItem(id: .one, title: "ARC Agent", subtitle: "local", icon: .bot),
                                    WebUIListItem(id: .two, title: "Qwen 3.8", subtitle: "@qwen", meta: "7m", icon: .users),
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
                    VStack(spacing: 16) {
                        Heading("Interactive demos with backend event handlers", level: .h2)
                        demoCard("Click Counter") {
                            VStack(spacing: 16) {
                                Paragraph("Click the buttons below. The counter updates via WebSocket.")
                                Div(class: ClassName(SheetClass.counterDisplay.css)) {
                                    counterValue(state.count)
                                }
                                HStack(spacing: 12) {
                                    WebUIButton("−", appearance: .primary, size: .lg, id: ShowcaseRegion.btnDecrement.idToken, onTap: { _ in
                                        let next = door.commit { $0.count -= 1 }
                                        return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })]
                                    }).ariaLabel("Decrement")
                                    WebUIButton("+", appearance: .primary, size: .lg, id: ShowcaseRegion.btnIncrement.idToken, onTap: { _ in
                                        let next = door.commit { $0.count += 1 }
                                        return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })]
                                    })
                                }
                                WebUIButton("Reset", appearance: .ghost, size: .sm, id: ShowcaseRegion.btnReset.idToken)
                                    .onOptimisticClick(
                                        predict: { [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(0) })] },
                                        perform: { _ in
                                            let next = door.commit { $0.count = 0 }
                                            return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.counterValue) { counterValue(next.state.count) })]
                                        }
                                    )
                            }
                        }
                        demoCard("Form Echo") {
                            VStack(spacing: 12) {
                                Paragraph("Type something and submit — the server echoes it back.")
                                Form(action: "#", method: "post", id: ShowcaseRegion.echoForm.idToken) {
                                    VStack(spacing: 12) {
                                        LabeledField("Your message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
                                            Input(id: field, name: "message", placeholder: "Type something...", type: .text)
                                        }
                                        WebUIButton("Send", appearance: .primary, id: ShowcaseRegion.echoSubmit.idToken)
                                    }
                                }
                                .onFragments(.submit) { event in
                                    let next = door.commit { $0.echo = event.string("message") ?? "" }
                                    return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.echoResult) { echoResult(next.state.echo) })]
                                }
                                echoResult(state.echo)
                            }
                        }
                        demoCard("Live Preview") {
                            VStack(spacing: 12) {
                                Paragraph("Type in the input — the preview updates in real time.")
                                Label("Type here:", for: ShowcaseRegion.previewInput).sheetClass(SheetClass.demoLabel)
                                Input(id: ShowcaseRegion.previewInput, placeholder: "Type to preview...", type: .text)
                                    .onFragments(.input) { event in
                                        let next = door.commit { $0.preview = event.value ?? "" }
                                        return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.previewOutput) { previewOutput(next.state.preview) })]
                                    }
                                Div(class: ClassName(SheetClass.previewBox.css)) {
                                    previewOutput(state.preview)
                                }
                            }
                        }
                        demoCard("Tab Content Switching") {
                            VStack(spacing: 12) {
                                Paragraph("Click tabs to switch content via event handlers.")
                                contentTabs(door)
                                tabContent(state.activeTab)
                            }
                        }
                        demoCard("Chat - live websocket round-trip") {
                            VStack(spacing: 12) {
                                Paragraph("Send a message: it round-trips over the websocket and the server appends it.")
                                liveChat(state)
                                Form(action: "#", method: "post", id: ShowcaseRegion.chatForm.idToken) {
                                    VStack(spacing: 12) {
                                        LabeledField("Message:", labelClass: ClassName(SheetClass.demoLabel.css)) { field in
                                            Input(id: field, name: "message", placeholder: "Say something...", type: .text)
                                        }
                                        WebUIButton("Send", appearance: .primary, id: ShowcaseRegion.chatSend.idToken)
                                    }
                                }
                                .onFragments(.submit) { event in
                                    let text = event.string("message") ?? ""
                                    guard !text.isEmpty else { return [] }
                                    let next = door.commit { $0.appendChat(text) }
                                    return [FragmentUpdate(FragmentPatch.replace(ShowcaseRegion.liveChat) { liveChat(next.state) })]
                                }
                            }
                        }
                        demoCard("WebUIMessage, WebUIMarker, WebUIAttachment") {
                            VStack(spacing: 16) {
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
                                HStack(alignment: .center, spacing: 12) {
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
                    VStack(spacing: 16) {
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
                    VStack(spacing: 16) {
                        Heading("Design tokens and CSS custom properties", level: .h2)
                        demoCard("Color Palette") {
                            VStack(spacing: 8) {
                                colorSwatch("Primary", "--color-primary-500", "#6366f1")
                                colorSwatch("Success", "--color-success", "#10b981")
                                colorSwatch("Warning", "--color-warning", "#d97706")
                                colorSwatch("Danger", "--color-danger", "#dc2626")
                                colorSwatch("Info", "--color-info", "#2563eb")
                                colorSwatch("Neutral", "--color-neutral-500", "#64748b")
                            }
                        }
                        demoCard("Typography Tokens") {
                            VStack(spacing: 8) {
                                tokenRow("Font Sans", "--font-sans")
                                tokenRow("Font Mono", "--font-mono")
                                tokenRow("Base Size", "--font-size-base", "1rem")
                                tokenRow("Hero Size", "--fs-hero")
                            }
                        }
                        demoCard("Spacing Scale") {
                            HStack(spacing: 8) {
                                spacingSample("--space-2", "0.5rem")
                                spacingSample("--space-4", "1rem")
                                spacingSample("--space-8", "2rem")
                                spacingSample("--space-12", "3rem")
                                spacingSample("--space-16", "4rem")
                            }
                        }
                        demoCard("Border Radius Tokens") {
                            HStack(spacing: 8) {
                                radiusSample("--radius-sm", "4px")
                                radiusSample("--radius-md", "6px")
                                radiusSample("--radius-lg", "8px")
                                radiusSample("--radius-xl", "12px")
                                radiusSample("--radius-full", "50%")
                            }
                        }
                        demoCard("Shadow Tokens") {
                            VStack(spacing: 16) {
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
                    VStack(spacing: 16) {
                        Heading("WebUIIcon suite", level: .h2)
                        Paragraph("Stroke-based inline-SVG icons generated from the `designer/icons/icon-manifest.json` catalog (618 glyphs, Feather/MIT + Lucide/ISC geometry). Each icon inherits `currentColor`, so it takes the surrounding text color by default and recolors with `.foregroundColor(_:)`.")
                        demoCard("Sizes") {
                            HStack(spacing: 24) {
                                VStack(spacing: 4) {
                                    WebUIIcon(.star, size: .small)
                                    Text(".small").font(size: 12).foregroundColor(.textMuted)
                                }
                                VStack(spacing: 4) {
                                    WebUIIcon(.star, size: .medium)
                                    Text(".medium").font(size: 12).foregroundColor(.textMuted)
                                }
                                VStack(spacing: 4) {
                                    WebUIIcon(.star, size: .large)
                                    Text(".large").font(size: 12).foregroundColor(.textMuted)
                                }
                                VStack(spacing: 4) {
                                    WebUIIcon(.star, size: .extraLarge)
                                    Text(".extraLarge").font(size: 12).foregroundColor(.textMuted)
                                }
                                VStack(spacing: 4) {
                                    WebUIIcon(.star).iconSize(.extraLarge)
                                    Text("iconSize(.extraLarge)").font(size: 12).foregroundColor(.textMuted)
                                }
                            }
                        }
                        demoCard("Color tokens (currentColor)") {
                            HStack(spacing: 24) {
                                WebUIIcon(.heart, size: .large).foregroundColor(.danger)
                                WebUIIcon(.checkCircle, size: .large).foregroundColor(.success)
                                WebUIIcon(.alertTriangle, size: .large).foregroundColor(.warning)
                                WebUIIcon(.info, size: .large).foregroundColor(.info)
                                WebUIIcon(.bell, size: .large).foregroundColor(.primary)
                                WebUIIcon(.activity, size: .large).foregroundColor(.textMuted)
                            }
                        }
                        demoCard("Accessible label (role=img)") {
                            HStack(spacing: 16) {
                                WebUIIcon(.search, size: .large, title: "Search")
                                WebUIIcon(.download, size: .large, title: "Download file")
                                WebUIIcon(.cloud, size: .large, title: "Cloud storage")
                                WebUIIcon(.settings, size: .large)
                                Text("last one: decorative (aria-hidden)").font(size: 12).foregroundColor(.textMuted)
                            }
                        }
                        demoCard("In composition (tree + empty state + alert)") {
                            VStack(spacing: 12) {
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
                                WebUIAlert(tone: .success, title: "Deployed", message: "Release 2.3.1 is now live in production.")
                            }
                        }
                        demoCard("Custom geometry (WebUIIconCustom, sanitized)") {
                            HStack(spacing: 24) {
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
                                Text("right icon: script tag + on* handler stripped").font(size: 12).foregroundColor(.textMuted)
                            }
                        }
                    }
                }
            }
        }

    // MARK: - Helpers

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
            VStack(spacing: 12) {
                Heading(title, level: .h3).sheetClass(SheetClass.demoCardTitle)
                Div(class: ClassName(SheetClass.demoCardBody.css)) {
                    content()
                }
            }.padding(16)
        }
    }

    @Sendable func div(_ text: String, _ className: ClassName) -> some View {
        Div(class: className) { Text(text) }
    }

    func colorSwatch(_ name: String, _ token: String, _ value: String) -> some View {
        // single class string: a chained .class() on a tag that already
        // carries a class attribute is skipped by attribute injection.
        HStack(alignment: .center, spacing: 12) {
            Div(class: ClassName("swatch swatch-\(name.lowercased())")) { Text("") }.width(.px(40)).height(.px(40))
            VStack(spacing: 2) {
                Text(name).font(size: 14, weight: "600")
                Text(token).font(size: 12)
                Text(value).font(size: 12)
            }
        }
    }

    func tokenRow(_ name: String, _ token: String, _ value: String? = nil) -> some View {
        HStack(spacing: 12) {
            Text(name).font(size: 14, weight: "600").width(.px(120))
            Text(token).font(size: 12).width(.px(200))
            if let value {
                Text(value).font(size: 12)
            }
        }
    }

    func spacingSample(_ token: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Div(class: ClassName(SheetClass.spacingSample.css)) { Text("") }.width(.custom(value)).height(.px(24)).backgroundColor("var(--color-primary-500)")
            Text(token).font(size: 10)
            Text(value).font(size: 10)
        }
    }

    func radiusSample(_ token: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Div(class: ClassName(SheetClass.radiusSample.css)) { Text("") }
                .width(.px(40)).height(.px(40))
                .backgroundColor("var(--color-bg-inset)")
                .border("1px solid var(--color-border-strong)")
                // the sample must actually wear the token it names — otherwise
                // five identical squares document nothing
                .cornerRadius("var(\(token))")
            Text(token).font(size: 10)
            Text(value).font(size: 10)
        }
    }

    func shadowSample(_ token: String, _ label: String) -> some View {
        Div(class: ClassName(SheetClass.shadowSample.css)) {
            VStack(spacing: 4) {
                Text(label).font(size: 14, weight: "600")
                Text(token).font(size: 12)
            }.padding(16)
        }.padding(16).backgroundColor("var(--color-bg-raised)").cornerRadius("8px")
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
