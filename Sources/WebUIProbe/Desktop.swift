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
//
// the page names no dom id and no test id freehand: regions are ``DesktopRegion``
// cases, rail apps and tabs are ``DesktopApp``/``DesktopTab`` cases, the two
// persisted ratios are ``DesktopStorage`` keys, and the names the gate reads are
// ``DesktopTestHook`` values. the gate addresses `[data-testid="desk-*"]`, so
// the served ids stay opaque (`i-<8 base36>`).

/// the routed control's counter. one page, one process: a mutex is enough.
private let desktopSyncCount = Mutex<Int>(0)

// MARK: - the page's identity vocabulary

/// every dom region the page renders, one declaration per element a patch or a
/// gate addresses.
///
/// the macro mints each case's 8-byte token from its declaration, so the id a
/// fragment patch replaces and the id the element renders come from one symbol.
@IDScope
enum DesktopRegion {
	/// the dock rail's root.
	case dock
	/// the tab strip's root.
	case tabs
	/// the outer explorer | editor split.
	case split
	/// the inner editor / output split.
	case splitVertical
	/// the explorer tree.
	case tree
	/// the routed Sync button.
	case syncButton
	/// the status bar's sync value — the element the Sync patch replaces.
	case syncState
}

/// the dock rail's app vocabulary: a rail app is a declaration, not a string.
enum DesktopApp: String, Hashable, Sendable {
	case explorer
	case editor
	case terminal
	case settings
}

/// the tab strip's tab vocabulary.
enum DesktopTab: String, Hashable, Sendable {
	case main
	case notes
	case charts
}

/// the two pane ratios the page persists. the raw value seeds the
/// client-facing key, which the browser owns.
enum DesktopStorage: String, StorageKey {
	case explorer = "desk-explorer"
	case editor = "desk-editor"
}

/// the readable names `designer/phase1-desktop-gate.mjs` addresses.
enum DesktopTestHook: String, TestHook {
	/// the toolbar strip the constrained tier must flatten.
	case toolbar = "desk-toolbar"
	/// the output card whose elevation the constrained tier must drop.
	case card = "desk-card"
	/// the outer split view the resize checks drive.
	case split = "desk-split"
	/// the routed Sync button.
	case sync = "desk-sync"
	/// the status bar value the Sync patch rewrites.
	case syncState = "desk-sync-state"
}

// MARK: - the page's style catalog

/// the workspace page's closed style catalog, co-located with the markup it
/// dresses.
///
/// every rule the page can render is one ``Style``, in the order the
/// declarations were written, so the document's harvest compiles them into
/// `@layer host` — the declarations are the ones the table carried, only the
/// selector changes (each style is addressed by its own `w-<8 base36>` token).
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
	static var toolbar: Style {
		Style([
			.display(.flex),
			.alignItems(.center),
			.justifyContent(.spaceBetween),
			.gap(.three),
			.padding(vertical: .two, horizontal: .three),
			.borderBottom(.hairline, color: .border),
		] + translucency)
	}

	/// the three toolbar declarations the typed factory list does not name: a
	/// translucent surface and its two backdrop blurs.
	///
	/// an opaque surface would make the blur a no-op, and a colour mix has no
	/// factory, so the values ride the audited ``StyleDecl/raw(_:_:)`` door. a
	/// value that door rejects is dropped rather than trapped: it rejects only
	/// a value that would end the declaration or escape the style element.
	private static var translucency: [StyleDecl] {
		[
			StyleDecl.raw(.custom("background"), "color-mix(in srgb, var(--color-bg-raised) 88%, transparent)"),
			StyleDecl.raw(.custom("-webkit-backdrop-filter"), "saturate(1.4) blur(12px)"),
			StyleDecl.raw(.custom("backdrop-filter"), "saturate(1.4) blur(12px)"),
		].compactMap { $0 }
	}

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
		.flexDirection(.column),
		.gap(.two),
		.padding(.three),
		.minHeight(.zero),
	])

	/// the code block: the page's one inline monospace surface.
	static let code = Style([
		.margin(.zero),
		.padding(.three),
		.overflow(.auto),
		.background(.backgroundInset),
		.border(.hairline, color: .border),
		.cornerRadius(.lg),
		.fontFamily(.mono),
		.fontSize(.xs),
		.lineHeight(1.6),
		.color(.textMuted),
	])

	/// the output card's elevation — the second effect the constrained tier
	/// switches off.
	static let card = Style([
		.shadow(.lg),
	])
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
			WebUIDockLayout<DesktopApp>(
				apps: [
					.init(id: .explorer, label: "Explorer", icon: .folder, selected: true),
					.init(id: .editor, label: "Editor", icon: .fileText),
					.init(id: .terminal, label: "Terminal", icon: .terminal),
					.init(id: .settings, label: "Settings", icon: .settings),
				],
				id: DesktopRegion.dock.idToken
			) {
				Div {
					Heading("nexus workspace", level: .h2).styled(DesktopStyles.title)
					Button("Sync", id: DesktopRegion.syncButton.idToken, type: .button)
					.buttonStyle(.secondary)
					.controlSize(.sm)
					.testHook(DesktopTestHook.sync)
					.onFragments(.click, id: DesktopRegion.syncButton.idToken) { _ in
						let count = desktopSyncCount.withLock { value in
							value += 1
							return value
						}
						return [
							FragmentUpdate(.replace(DesktopRegion.syncState) {
								Span(id: DesktopRegion.syncState) {
									Text("synced ×\(count)")
								}
								.sheetClass(SheetClass.statusBarValue)
								.testHook(DesktopTestHook.syncState)
							})
						]
					}
				}
				.styled(DesktopStyles.toolbar)
				.testHook(DesktopTestHook.toolbar)
				TabView<DesktopTab>(
					tabs: [
						.init(id: .main, label: "main.swift", closable: true),
						.init(id: .notes, label: "notes.md"),
						.init(id: .charts, label: "charts.swift"),
					],
					activeTab: .main,
					id: DesktopRegion.tabs.idToken
				)
				.tabViewStyle(.windowStrip)
				Div {
					WebUISplitView(
						ratio: 0.28,
						minimum: 0.18,
						maximum: 0.5,
						storageKey: DesktopStorage.explorer,
						collapsible: .leading,
						id: DesktopRegion.split.idToken
					) {
						WebUIPanel(title: "Explorer", subtitle: "src") {
							WebUITree<String>(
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
								id: DesktopRegion.tree.idToken,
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
							storageKey: DesktopStorage.editor,
							id: DesktopRegion.splitVertical.idToken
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
									Div {
										Text("build finished in 1.8 s — 0 warnings")
									}
									.styled(DesktopStyles.card)
									.testHook(DesktopTestHook.card)
								}
							}
						}
					}
					.styled(DesktopStyles.paneSplit)
					.testHook(DesktopTestHook.split)
				}
				.styled(DesktopStyles.panes)
				WebUIStatusBar(items: [
					.init(label: "engine", value: "connected", icon: .activity),
					.init(label: "branch", value: "main", icon: .gitBranch),
					.init(
						label: "sync",
						value: "idle",
						icon: .zap,
						region: DesktopRegion.syncState,
						hook: DesktopTestHook.syncState
					),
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
