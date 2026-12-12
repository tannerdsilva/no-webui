import WebUI
import WebUIDesignSystem
import WebUIChart

// MARK: - The block set
//
// A block is a page *scaffold*: a composed arrangement of the existing
// framework + design-system surface, rendered standalone (its own document,
// no dependency on the showcase). Blocks are deliberately static; where a
// block needs application wiring the consumer supplies the handlers, which is
// what keeps a block a library view rather than an app.
//
// Every block is a `View` with a `body` — the composition is the block, and the
// page's document is the only thing that materializes it. Nothing here is
// presentational-only by accident: a scaffold ships no `data-component-id`
// because it registers no handler, which is what `BlocksTests` pins.
//
// Everything here composes classes that already exist in the sheet, so the
// orphan-class ratchet is unaffected by this target.

// MARK: - The blocks' identity vocabulary

/// every element a block page names.
///
/// a block is static, so most of these ids are anchors rather than routing
/// targets — but they are still declarations: a page that used to spell
/// `id: "blk-carousel"` at the call site now names `BlocksRegion.carousel`, and
/// the spelling is that case's minted token. one identity per element, so a
/// label and the control its `for=` points at cannot be given two names.
@IDScope
enum BlocksRegion {
	/// the patterns block's carousel track.
	case carousel
	/// the patterns block's menu bar.
	case menubar
	/// the questionnaire's first prompt: the label's `for=` points here.
	case questionSetup
	/// the questionnaire's second prompt: the label's `for=` points here.
	case questionSurfaces
	/// the questionnaire's free-text answer: the `LabeledContent` and the
	/// `Input` it labels share this identity.
	case questionNote
	/// the sidebar scaffold's sidebar — a routing key, since a block wires no
	/// handler and the sidebar only spells its id when one is attached.
	case sidebar
}

/// The shipped blocks. The raw value is the name the blocks server takes
/// (`--block <name>`).
public enum Block: String, CaseIterable, Sendable {
	case dashboard
	case login
	case signup
	case sidebarDefault = "sidebar-default"
	case sidebarCollapsible = "sidebar-collapsible"
	case sidebarRail = "sidebar-rail"
	case sidebarInset = "sidebar-inset"
	case patterns

	/// Human title (document title + index page).
	public var title: String {
		switch self {
		case .dashboard: return "Dashboard"
		case .login: return "Login"
		case .signup: return "Sign up"
		case .sidebarDefault: return "Sidebar: default"
		case .sidebarCollapsible: return "Sidebar: collapsible"
		case .sidebarRail: return "Sidebar: rail"
		case .sidebarInset: return "Sidebar: inset"
		case .patterns: return "Patterns"
		}
	}

	/// One line describing what the block demonstrates.
	public var summary: String {
		switch self {
		case .dashboard: return "Stat row, a charted trend and a data table in a padded content column."
		case .login: return "A centered auth card: two fiddlesticks fields, a primary action and a secondary link."
		case .signup: return "Registration with validation states (error, success, requirements)."
		case .sidebarDefault: return "A fixed navigation sidebar beside the content column."
		case .sidebarCollapsible: return "The same shell with a header toggle for the collapsed state."
		case .sidebarRail: return "Icon-only rail (labels and section header hidden)."
		case .sidebarInset: return "Sidebar outside a padded, inset content surface."
		case .patterns: return "Carousel, menubar and a questionnaire: composition over the existing set."
		}
	}
}

// MARK: - Routes

/// the block library's typed route: the pattern the blocks server answers a block
/// under, and the href a block links to.
///
/// `RoutePath` is the wire leaf's own vocabulary (`WebUI` re-exports it), so the
/// index's link and the route the server registers derive from one value — the
/// shape the showcase and every host use, with no private duplicate here.
public struct BlockRoute: RoutePath {
	/// the pattern every block is served under (`/blocks/:name`).
	public static let pattern = PathPattern("/blocks/:name")

	public let block: Block

	public init(_ block: Block) {
		self.block = block
	}

	/// the path this block is served at.
	public var href: String { "/blocks/" + block.rawValue }
}

// MARK: - Page scope

/// the page scope a blocks document declares to the build.
///
/// the build generates ``PageScope`` from `designer/assets/page-scopes.txt`
/// (one scope per shipped page), and `PageScopeCensusTests` pins that file to
/// the pages themselves: a block's scope is `blocks-<rawValue>`, the index's is
/// `blocks-index`. mapping a `Block` to its generated member keeps the
/// document's stylesheet url off an interpolated string, which the asset tool
/// answers with the full sheet once it drifts — the silent degrade this typing
/// removes.
extension Block {
	/// the build-generated page scope this block's document declares.
	var pageScope: PageScope {
		switch self {
			case .dashboard: return .blocksDashboard
			case .login: return .blocksLogin
			case .signup: return .blocksSignup
			case .sidebarDefault: return .blocksSidebarDefault
			case .sidebarCollapsible: return .blocksSidebarCollapsible
			case .sidebarRail: return .blocksSidebarRail
			case .sidebarInset: return .blocksSidebarInset
			case .patterns: return .blocksPatterns
		}
	}
}

// MARK: - Typed block identities

/// the sidebar's navigation vocabulary, shared by every sidebar scaffold.
///
/// the raw values are the readable row ids the blocks have always rendered,
/// and `description` makes the generic ``WebUISidebar``'s derived id spell them
/// verbatim.
enum NavItem: String, Hashable, Sendable, CustomStringConvertible {
	case overview = "nav-overview"
	case analytics = "nav-analytics"
	case deploys = "nav-deploys"
	case incidents = "nav-incidents"
	case databases = "nav-databases"
	case settings = "nav-settings"

	var description: String { rawValue }
}

// MARK: - Pages

public enum WebUIBlocks {

	/// Every shipped block, in presentation order.
	public static var all: [Block] { Block.allCases }

	/// A complete standalone document for one block (its own runtime boot, so
	/// the socket-backed status chip and the theme toggle behave like a page).
	public static func page(for block: Block, dir: String? = nil) -> String {
		document(for: block, dir: dir).markup.html
	}

	/// The block's document, as a value: the same page `page(for:)` renders,
	/// with a host's `RuntimeConfig` (render token, build stamp, capabilities)
	/// folded in — the door a `WebApp` page serves.
	public static func document(
		for block: Block,
		dir: String? = nil,
		runtime: RuntimeConfig? = nil
	) -> WebUIDocument {
		WebUIDocument(
			title: "WebUI block - " + block.title,
			body: { view(for: block) },
			dir: dir,
			includeRuntime: true,
			runtimeConfig: runtime,
			// the page's own pruned shard (D19): each block links the sheet the
			// build pruned to that block's declared class scope, so no block pays
			// for another's rules. a scope the build did not produce falls back to
			// the full sheet.
			stylesheetURL: DesignSystemAssets.stylesheetURL(for: block.pageScope),
			checkClasses: true
		)
	}

	/// The block's page body (no document chrome).
	public static func body(for block: Block) -> String {
		view(for: block).markup.html
	}

	/// The block itself: the view its page (and any host embedding it) renders.
	@ViewBuilder public static func view(for block: Block) -> some View {
		switch block {
		case .dashboard: DashboardBlock()
		case .login: LoginBlock()
		case .signup: SignupBlock()
		case .sidebarDefault: SidebarBlock(mode: .default)
		case .sidebarCollapsible: SidebarBlock(mode: .collapsible)
		case .sidebarRail: SidebarBlock(mode: .rail)
		case .sidebarInset: SidebarBlock(mode: .inset)
		case .patterns: PatternsBlock()
		}
	}

	/// The blocks index: one card per block, linking to its standalone page.
	public static func indexPage(dir: String? = nil) -> String {
		indexDocument(dir: dir).markup.html
	}

	/// The index page's document, as a value: `indexPage()` with a host's
	/// `RuntimeConfig` folded in.
	public static func indexDocument(dir: String? = nil, runtime: RuntimeConfig? = nil) -> WebUIDocument {
		WebUIDocument(
			title: "WebUI blocks",
			body: { BlocksIndexView() },
			dir: dir,
			includeRuntime: true,
			runtimeConfig: runtime,
			stylesheetURL: DesignSystemAssets.stylesheetURL(for: PageScope.blocksIndex),
			checkClasses: true
		)
	}

	// MARK: Shared chrome

	static let navItems: [WebUISidebarItem<NavItem>] = [
		WebUISidebarItem(id: .overview, label: "Overview", icon: .home),
		WebUISidebarItem(id: .analytics, label: "Analytics", icon: .chartBar, badge: "12"),
		WebUISidebarItem(id: .deploys, label: "Deploys", icon: .zap),
		WebUISidebarItem(id: .incidents, label: "Incidents", icon: .bell, badge: "3"),
		WebUISidebarItem(id: .databases, label: "Databases", icon: .database),
		WebUISidebarItem(id: .settings, label: "Settings", icon: .settings),
	]

	static func statCards() -> [ViewNode] {
		[
			WebUIStat(label: "Requests", value: "12.4M", size: .lg, trend: "+8.1%", trendDirection: .up,
				compare: "vs last week", spark: [3, 5, 4, 8, 7, 10, 12]).viewNode,
			WebUIStat(label: "p95 latency", value: "42ms", size: .lg, trend: "-6.4%", trendDirection: .down,
				compare: "vs last week", spark: [12, 11, 9, 10, 8, 7, 7]).viewNode,
			WebUIStat(label: "Error rate", value: "0.21%", size: .lg, trend: "+0.03%", trendDirection: .up,
				compare: "vs last week", spark: [2, 2, 3, 2, 4, 3, 5]).viewNode,
			WebUIStat(label: "Uptime", value: "99.98%", size: .lg, trend: "+0.01%", trendDirection: .up,
				compare: "30 days", spark: [9, 9, 10, 9, 10, 10, 10]).viewNode,
		]
	}

	static func trendChart() -> some View {
		Chart(Array([12.0, 18.0, 15.0, 24.0, 31.0, 27.0, 38.0, 42.0].enumerated().map { (x: Double($0.offset + 1), y: $0.element) })) { p in
			[
				.area(x: .value("Week", p.x), y: .value("Requests", p.y), gradient: .fade(.c1))
					.foregroundStyle(by: "requests"),
				.line(x: .value("Week", p.x), y: .value("Requests", p.y), interpolation: .catmullRom)
					.foregroundStyle(by: "requests"),
			]
		}
		.chartTitle("Requests per week")
		.chartHeight(260)
		.chartLegend(LegendConfig(position: .hidden))
	}

	static func deployTable() -> some View {
		WebUITable<String>(headers: ["Service", "Region", "p95", "Status"],
			rows: [
				[Text("web"), Text("us-east-1"), Text("42 ms"), Text("healthy")],
				[Text("api"), Text("eu-west-2"), Text("18 ms"), Text("healthy")],
				[Text("search"), Text("us-west-2"), Text("61 ms"), Text("degraded")],
				[Text("worker"), Text("ap-south-1"), Text("27 ms"), Text("healthy")],
			],
			wrapped: true,
			alignments: [.leading, .leading, .trailing, .leading]
		)
	}
}

// MARK: - Dashboard

/// the dashboard scaffold, as a `View`: the composition is the page, and
/// `markup` is the only thing the document asks of it.
public struct DashboardBlock: View {
	public init() {}

	public var body: some View {
		VStack(alignment: .leading, spacing: 24) {
			Div(class: ClassName(SheetClass.grid.css)) {
				VStack(alignment: .leading, spacing: 4) {
					Heading("Overview", level: .h1)
					Paragraph("Production, last 7 days")
				}
				WebUIEngineStatus()
				WebUIThemeToggle()
			}
			.sheetClass(SheetClass.grid2)
			Div(class: ClassName(SheetClass.grid.css)) {
				WebUIBlocks.statCards()
			}
			.sheetClass(SheetClass.grid4)
			WebUICard(elevation: .outlined) {
				VStack(alignment: .leading, spacing: 12) {
					Heading("Traffic", level: .h2)
					WebUIBlocks.trendChart()
				}
				.padding(.four)
			}
			WebUICard(elevation: .outlined) {
				VStack(alignment: .leading, spacing: 12) {
					Heading("Deploys", level: .h2)
					WebUIBlocks.deployTable()
				}
				.padding(.four)
			}
		}
		.padding(.six)
	}
}

// MARK: - Auth

/// the login form's field identities: each `FormField` names its own posted
/// `name=` and mints its `id=`/`for=` pair from this declaration site.
private enum LoginField {
	static let email = FormField<String>("email")
	static let password = FormField<String>("password")
}

/// the signup form's field identities.
private enum SignupField {
	static let name = FormField<String>("name")
	static let email = FormField<String>("email")
	static let slug = FormField<String>("slug")
	static let password = FormField<String>("password")
}

/// the auth card both credential blocks share: a title, a stack of fields, the
/// primary action and the footer link.
struct AuthCard: View {
	let title: String
	let subtitle: String
	let fields: [ViewNode]
	let action: String
	let footer: String
	let footerHref: String

	var body: some View {
		WebUICard(elevation: .elevated) {
			VStack(alignment: .leading, spacing: 16) {
				VStack(alignment: .leading, spacing: 4) {
					Heading(title, level: .h2)
					Paragraph(subtitle)
				}
				VStack(alignment: .leading, spacing: 12) {
					fields
				}
				Button(action, class: ClassName(SheetClass.button.css), type: .submit)
					.sheetClass(SheetClass.buttonPrimary)
					.sheetClass(SheetClass.buttonMd)
				Link(footer, href: footerHref)
			}
			.padding(.six)
		}
		.frame(maxWidth: .rem(26))
	}
}

/// the sign-in scaffold: a centered auth card.
public struct LoginBlock: View {
	public init() {}

	public var body: some View {
		VStack(alignment: .center, spacing: 24) {
			AuthCard(
				title: "Sign in",
				subtitle: "Use your workspace account to continue.",
				fields: [
					LabeledField("Email", field: LoginField.email, labelClass: ClassName(SheetClass.fieldLabel.css)) {
						Input(LoginField.email, placeholder: "you@example.com", type: .email)
					}.viewNode,
					LabeledField("Password", field: LoginField.password, labelClass: ClassName(SheetClass.fieldLabel.css)) {
						Input(LoginField.password, type: .password)
					}.viewNode,
				],
				action: "Sign in",
				footer: "Forgot your password?",
				footerHref: "/blocks/login"
			)
		}
		.padding(.six)
	}
}

/// the registration scaffold: validation states on the same card.
public struct SignupBlock: View {
	public init() {}

	public var body: some View {
		VStack(alignment: .center, spacing: 24) {
			AuthCard(
				title: "Create your account",
				subtitle: "Two minutes, no credit card.",
				fields: [
					LabeledContent(label: "Full name", controlID: SignupField.name.idToken, required: true) {
						Input(SignupField.name, placeholder: "Ada Lovelace", type: .text)
					}.viewNode,
					LabeledContent(label: "Work email", controlID: SignupField.email.idToken, required: true,
						note: "Already registered", noteKind: .error,
						helper: "That address already has an account; sign in instead.",
						helperIsError: true) {
						Input(SignupField.email, value: "ada@example.com", type: .email)
					}.viewNode,
					LabeledContent(label: "Workspace slug", controlID: SignupField.slug.idToken, required: true,
						note: "Available", noteKind: .success, count: "2 / 32") {
						Input(SignupField.slug, value: "acme", type: .text)
					}.viewNode,
					LabeledContent(label: "Password", controlID: SignupField.password.idToken, required: true,
						helper: "At least 12 characters, with a number and a symbol.") {
						Input(SignupField.password, type: .password)
					}.viewNode,
				],
				action: "Create account",
				footer: "Already have an account?",
				footerHref: "/blocks/login"
			)
		}
		.padding(.six)
	}
}

// MARK: - Patterns (p7 long tail)

/// three long-tail compositions that are not a control family: a carousel, a
/// menubar and a questionnaire, built from the surface that already exists.
public struct PatternsBlock: View {
	public init() {}

	public var body: some View {
		let slides: [ViewNode] = [
			WebUICard(elevation: .elevated) {
				VStack(alignment: .leading, spacing: 8) {
					Heading("Ship faster", level: .h3)
					Paragraph("Server-owned state means every interaction is a round trip you can log and test.")
				}
				.padding(.four)
			}.viewNode,
			WebUICard(elevation: .elevated) {
				VStack(alignment: .leading, spacing: 8) {
					Heading("No client script", level: .h3)
					Paragraph("Scroll-snap, focus-visible and anchor dots: this carousel needs no javascript.")
				}
				.padding(.four)
			}.viewNode,
			WebUICard(elevation: .elevated) {
				VStack(alignment: .leading, spacing: 8) {
					Heading("Divergences are documented", level: .h3)
					Paragraph("Where fidelity would need script, the trade is written down instead of hidden.")
				}
				.padding(.four)
			}.viewNode,
		]

		let menu: [WebUIMenubar.Item] = [
			WebUIMenubar.Item("File", entries: [.init("New"), .init("Open"), .init("Export")]),
			WebUIMenubar.Item("View", entries: [.init("Zoom in"), .init("Zoom out"), .init("Reset")]),
			WebUIMenubar.Item("Help", entries: [.init("Blocks index", href: "/blocks"), .init("Shortcuts")]),
		]

		return VStack(alignment: .leading, spacing: 24) {
			Heading("Patterns", level: .h1)
			Paragraph("Three long-tail patterns, composed from the surface that already exists.")

			VStack(alignment: .leading, spacing: 8) {
				Heading("Carousel", level: .h2)
				Paragraph("Focus the track and use the arrow keys; the dots are anchors, so they jump but cannot track state.")
				WebUICarousel(id: BlocksRegion.carousel.idToken, label: "Release highlights", slides: slides)
			}

			VStack(alignment: .leading, spacing: 8) {
				Heading("Menubar", level: .h2)
				Paragraph("Hover or tab onto a trigger to open its panel; escape-to-close is the documented divergence.")
				WebUIMenubar(items: menu, id: BlocksRegion.menubar.idToken)
			}

			VStack(alignment: .leading, spacing: 8) {
				Heading("Questionnaire", level: .h2)
				WebUICard(elevation: .outlined) {
					VStack(alignment: .leading, spacing: 16) {
						LabeledContent(label: "How was the setup?", controlID: BlocksRegion.questionSetup.idToken, required: true,
							helper: "Pick the closest answer.") {
							WebUIRadioGroup(options: [
								.init("Effortless"), .init("Fine"), .init("Painful"),
							], selected: "Fine")
						}
						LabeledContent(label: "Which surfaces do you use?", controlID: BlocksRegion.questionSurfaces.idToken) {
							WebUICheckboxGroup(options: [
								.init("Dashboard", checked: true), .init("Blocks"), .init("Charts", checked: true),
							])
						}
						LabeledContent(label: "Anything else?", controlID: BlocksRegion.questionNote.idToken, count: "0 / 200") {
							Input(id: BlocksRegion.questionNote.idToken, name: "notes", placeholder: "Optional", type: .text)
						}
						Button("Submit answers", class: ClassName(SheetClass.button.css), type: .submit)
							.sheetClass(SheetClass.buttonPrimary)
							.sheetClass(SheetClass.buttonMd)
					}
					.padding(.four)
				}
			}
		}
		.padding(.six)
	}
}

// MARK: - Sidebar family

/// the four sidebar scaffolds: one shell, four modes.
public struct SidebarBlock: View {
	/// the sidebar's shape: full, collapsible, icon-only, or inset in a padded
	/// content surface.
	public enum Mode: Sendable {
		case `default`
		case collapsible
		case rail
		case inset
	}

	public let mode: Mode

	public init(mode: Mode) {
		self.mode = mode
	}

	@ViewBuilder public var body: some View {
		let rail = mode == .rail
		let sidebar = WebUISidebar<NavItem>(items: WebUIBlocks.navItems,
			activeID: .overview,
			id: BlocksRegion.sidebar.idToken,
			style: rail ? .rail : .full,
			header: "Acme"
		)
		let content = VStack(alignment: .leading, spacing: 16) {
			Div(class: ClassName(SheetClass.grid.css)) {
				Heading("Overview", level: .h1)
				WebUIEngineStatus()
				WebUIThemeToggle()
			}
			.sheetClass(SheetClass.grid2)
			Div(class: ClassName(SheetClass.grid.css)) {
				WebUIBlocks.statCards()
			}
			.sheetClass(SheetClass.grid4)
			WebUICard(elevation: .outlined) {
				VStack(alignment: .leading, spacing: 12) {
					Heading("Deploys", level: .h2)
					WebUIBlocks.deployTable()
				}
				.padding(.four)
			}
		}
		.padding(.six)

		// inset: the page margin goes on the shell itself, so the content column
		// reads as a surface inset from the window edge. an extra wrapper is not
		// safe here: a bare .grid track sizes to max-content, which pushed the
		// shell past a 320px viewport (the measured track was 543px). the shell
		// stays a direct child, like the variants that already pass the sweep.
		if mode == .inset {
			HStack(alignment: .top, spacing: 0) {
				sidebar
				Main {
					content
				}
			}
			.padding(.four)
		} else {
			HStack(alignment: .top, spacing: 0) {
				sidebar
				Main {
					content
				}
			}
		}
	}
}

// MARK: - The index

/// the blocks index: one card per block, linking to its standalone page.
public struct BlocksIndexView: View {
	public init() {}

	@ViewBuilder public var body: some View {
		let cards = WebUIBlocks.all.map { block in
			WebUICard(elevation: .outlined) {
				VStack(alignment: .leading, spacing: 8) {
					Heading(block.title, level: .h2)
					Paragraph(block.summary)
					Link("Open block", to: BlockRoute(block), class: ClassName(SheetClass.button.css))
						.sheetClass(SheetClass.buttonSecondary)
						.sheetClass(SheetClass.buttonSm)
				}
				.padding(.four)
			}
		}
		VStack(spacing: 24) {
			Heading("Blocks", level: .h1)
			Paragraph("\(WebUIBlocks.all.count) standalone page scaffolds, composed from the existing component set.")
			Div(class: ClassName(SheetClass.grid.css)) {
				cards
			}
			.sheetClass(SheetClass.grid4)
		}
		.padding(.six)
	}
}
