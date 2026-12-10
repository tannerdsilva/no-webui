import Foundation
import Synchronization
import WebUI
import WebUIDesignSystem
import WebUIServer

// MARK: - Phase 1 desktop workspace
//
// the proof page for the resizable workspace shell: a dock rail, a tab strip,
// two nested split views (explorer | editor / output), a status bar, and one
// routed control. it is deliberately a server-rendered page with no capability
// island, so its csp ships no `'wasm-unsafe-eval'` — the scoped-policy half of
// D4's proof rides the same page the phase-1 budget gate drives.
//
// `designer/phase1-desktop-gate.mjs` spawns `WebUIProbe --desktop <port>` and
// drives this page in headless chromium. the meta tag below is the gate's
// server identity: a stale process on the port answers without it.

/// the routed control's counter. one page, one process: a mutex is enough.
private let desktopSyncCount = Mutex<Int>(0)

// MARK: - the page's class hooks

/// the two class names the phase-1 gate addresses by selector.
///
/// `designer/phase1-desktop-gate.mjs` reads the toolbar's computed
/// `backdrop-filter` and the card's computed `box-shadow` off
/// `.desktop__toolbar` and `.desktop__card`, so those two elements keep their
/// name as a stable DOM hook while the rule that dresses them rides a ``Style``
/// token. the hook declares no rule of its own — it is the selector the gate
/// holds — and it is the only page-level class name left in this file.
///
/// the declarations are applied to the element that carries the hook: the
/// toolbar `Div` and the card `Div` below each take `.styled(...)`, so the
/// served tag is `class="desktop__toolbar w-…"` and the rule behind the token
/// dresses the same element the gate measures. neither name is a class without
/// a rule behind it — the rule just answers to the style's token, not to the
/// hook.
enum DesktopHook: String, Sendable, CSSClass {
	/// the toolbar strip the constrained tier must flatten.
	case toolbar = "desktop__toolbar"
	/// the output card whose elevation the constrained tier must drop.
	case card = "desktop__card"
}

// MARK: - the page's style catalog

/// the workspace page's closed style catalog, co-located with the markup it
/// dresses.
///
/// this replaces the page-scoped css table the document used to hand its
/// raw-styles door. every rule the page can render is one ``Style``, in the
/// order the declarations were written, so the document's harvest compiles them
/// into `@layer host` — the declarations are the ones the table carried, only
/// the selector changes (each style is addressed by its own `w-<8 base36>`
/// token).
///
/// the table's two descendant selectors are element-scoped here instead:
/// `.desktop .dock-layout` and `.desktop__panes > .split-view` carry
/// declarations their parent does not, and a ``Style``'s branch re-emits the
/// style's own declarations under the scoped selector rather than a child's, so
/// each one rides the element it dresses.
enum DesktopStyles: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [desktop, dock, toolbar, title, panes, paneSplit, editor, code, card] }

	/// the page frame: a viewport-height column.
	static let desktop = Style([
		.height(.custom("100vh")),
		.minHeight(.zero),
	])

	/// the dock fills the workspace — the sheet's own `.dock-layout` height,
	/// restated because the page's table declared it.
	static let dock = Style([
		.height(.percent(100)),
	])

	/// the toolbar strip. its backdrop blur is one of the two effects the
	/// constrained tier switches off, so it is explicit here rather than
	/// inherited from a component.
	static let toolbar = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		decl(.gap, "var(--space-3)"),
		decl(.custom("padding"), "var(--space-2) var(--space-3)"),
		decl(.custom("background"), "color-mix(in srgb, var(--color-bg-raised) 88%, transparent)"),
		decl(.custom("-webkit-backdrop-filter"), "saturate(1.4) blur(12px)"),
		decl(.custom("backdrop-filter"), "saturate(1.4) blur(12px)"),
		decl(.custom("border-bottom"), "var(--border-width) solid var(--color-border)"),
	])

	/// the workspace title in the toolbar.
	static let title = Style([
		.margin(.zero),
		.fontSize(.base),
		.fontWeight(.semibold),
	])

	/// the panes row: the page's one flex row, filling what the tabs leave.
	static let panes = Style([
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.padding(.three),
		.display(.flex),
	])

	/// the split view inside the panes row: the page's own fill rule, which the
	/// sheet does not declare.
	static let paneSplit = Style([
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
	])

	/// the editor column.
	static let editor = Style([
		.display(.flex),
		decl(.flexDirection, "column"),
		decl(.gap, "var(--space-2)"),
		.padding(.three),
		.minHeight(.zero),
	])

	/// the code block: the page's one inline monospace surface.
	static let code = Style([
		.margin(.zero),
		.padding(.three),
		.overflow(.auto),
		decl(.custom("background"), "var(--color-bg-inset)"),
		.border(.hairline, color: .border),
		.cornerRadius(.lg),
		decl(.fontFamily, "ui-monospace, SFMono-Regular, Menlo, monospace"),
		.fontSize(.xs),
		decl(.custom("line-height"), "1.6"),
		.color(.textMuted),
	])

	/// the output card's elevation — the second effect the constrained tier
	/// switches off.
	static let card = Style([
		.shadow(.lg),
	])

	/// one declaration the typed factory list does not name, through the audited
	/// `raw` door.
	///
	/// the value is a literal, so a rejection is a programming error rather than
	/// a runtime input: it traps at the first render instead of shipping a rule
	/// that silently lost a declaration.
	private static func decl(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = StyleDecl.raw(property, value) else {
			preconditionFailure("DesktopStyles: a raw declaration is not legal css")
		}
		return declaration
	}
}

struct DesktopDocument: View {
	/// the per-render token the server minted (AGENTS.md security invariant 11).
	let renderToken: String
	/// the gate's identity nonce, echoed into a head meta.
	let nonce: String
	/// the build stamp the app minted, folded into the page's config.
	let buildStamp: String?

	init(renderToken: String = "", nonce: String = "", buildStamp: String? = nil) {
		self.renderToken = renderToken
		self.nonce = nonce
		self.buildStamp = buildStamp
	}

	var body: some View {
		WebUIDocument(
			title: "Workspace · phase 1",
			body: { workspace },
			headContent: nonce.isEmpty ? nil : HeadContent.meta(name: "webui-desktop-nonce", content: nonce),
			runtimeConfig: renderToken.isEmpty ? nil : RuntimeConfig(
				renderToken: renderToken,
				buildStamp: buildStamp
			)
		)
	}

	/// the workspace body: dock → toolbar → tabs → nested split views → status.
	var workspace: ViewNode {
		Div {
			WebUIDockLayout(
				apps: [
					.init(id: "explorer", label: "Explorer", icon: .folder, selected: true),
					.init(id: "editor", label: "Editor", icon: .fileText),
					.init(id: "terminal", label: "Terminal", icon: .terminal),
					.init(id: "settings", label: "Settings", icon: .settings),
				],
				id: "desk-dock"
			) {
				Div(class: ClassName(DesktopHook.toolbar)) {
					Heading("nexus workspace", level: .h2).styled(DesktopStyles.title)
					WebUIButton(
						"Sync",
						appearance: .secondary,
						size: .sm,
						id: "desk-sync",
						onTap: { _ in
							let count = desktopSyncCount.withLock { value in
								value += 1
								return value
							}
							return [
								FragmentUpdate(
									id: "desk-sync-state",
									html: Span(id: "desk-sync-state") {
										Text("synced ×\(count)")
									}
									.sheetClass(SheetClass.statusBarValue)
									.markup.html
								)
							]
						}
					)
				}
				.styled(DesktopStyles.toolbar)
				WebUITabBar(
					tabs: [
						.init(id: "main", title: "main.swift", closable: true),
						.init(id: "notes", title: "notes.md"),
						.init(id: "charts", title: "charts.swift"),
					],
					active: "main",
					id: "desk-tabs"
				)
				Div {
					WebUISplitView(
						ratio: 0.28,
						minimum: 0.18,
						maximum: 0.5,
						storageKey: "desk-explorer",
						collapsible: .leading,
						id: "desk-split"
					) {
						WebUIPanel(title: "Explorer", subtitle: "src") {
							WebUITree(
								nodes: [
									.init(id: "src", label: "src", icon: .folder, children: [
										.init(id: "main", label: "main.swift", icon: .fileText),
										.init(id: "shell", label: "Shell.swift", icon: .fileText),
										.init(id: "views", label: "views", icon: .folder, children: [
											.init(id: "split", label: "SplitView.swift", icon: .fileText),
										]),
									]),
									.init(id: "readme", label: "README.md", icon: .fileText),
								],
								id: "desk-tree",
								expanded: ["src", "views"],
								selected: "main"
							)
						}
					} trailing: {
						WebUISplitView(
							orientation: .vertical,
							ratio: 0.66,
							minimum: 0.3,
							maximum: 0.85,
							storageKey: "desk-editor",
							id: "desk-split-v"
						) {
							Div {
								Heading("main.swift", level: .h3)
								Element(.pre, []) {
									Text("WebUISplitView(ratio: 0.28) { Explorer() } trailing: { Editor() }")
								}
								.styled(DesktopStyles.code)
							}
							.styled(DesktopStyles.editor)
						} trailing: {
							WebUIPanel(title: "Output", subtitle: "build") {
								WebUICard(elevation: .outlined) {
									Div(class: ClassName(DesktopHook.card)) {
										Text("build finished in 1.8 s — 0 warnings")
									}
									.styled(DesktopStyles.card)
								}
							}
						}
					}
					.styled(DesktopStyles.paneSplit)
				}
				.styled(DesktopStyles.panes)
				WebUIStatusBar(items: [
					.init(label: "engine", value: "connected", icon: .activity),
					.init(label: "branch", value: "main", icon: .gitBranch),
					.init(label: "sync", value: "idle", icon: .zap, id: "desk-sync-state"),
					.init(label: "ln", value: "42, 18"),
				])
			}
			.styled(DesktopStyles.dock)
		}
		.styled(DesktopStyles.desktop)
		.styleScope(DesktopStyles.self)
	}
}

// MARK: - page and app

/// `/` — the workspace document.
struct DesktopPage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		DesktopDocument(
			renderToken: runtime.renderToken ?? request.renderToken.value,
			nonce: desktopProbeNonce,
			buildStamp: runtime.buildStamp
		)
	}
}

/// the gate's identity nonce, read once per process.
let desktopProbeNonce = ProcessInfo.processInfo.environment["WEBUI_DESKTOP_NONCE"] ?? ""

struct DesktopPath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// `WebUIProbe --desktop [port]` — the phase-1 proof server. the port rides the
/// selector positionally; `--port N` still works.
struct DesktopProbeApp: WebApp {
	let port: Int

	init() {
		self.port = selectorPort("--desktop", default: 39001)
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	var body: [WebSceneItem] {
		WebSceneItem.page(DesktopPath.self, DesktopPage.self)
	}
}
