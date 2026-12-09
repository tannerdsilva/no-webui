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
			),
			rawStyles: Self.styles
		)
	}

	/// page-scoped styles. the toolbar's backdrop blur and the card's elevation
	/// shadow are what the constrained tier must switch off, so both are
	/// explicit here rather than inherited from a component.
	static let styles: [String] = [
		".desktop { height: 100vh; min-height: 0; }",
		".desktop .dock-layout { height: 100%; }",
		".desktop__toolbar { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-2) var(--space-3); background: color-mix(in srgb, var(--color-bg-raised) 88%, transparent); -webkit-backdrop-filter: saturate(1.4) blur(12px); backdrop-filter: saturate(1.4) blur(12px); border-bottom: var(--border-width) solid var(--color-border); }",
		".desktop__title { margin: 0; font-size: var(--font-size-base); font-weight: var(--font-weight-semibold); }",
		".desktop__panes { flex: 1 1 auto; min-height: 0; padding: var(--space-3); display: flex; }",
		".desktop__panes > .split-view { flex: 1 1 auto; }",
		".desktop__editor { display: flex; flex-direction: column; gap: var(--space-2); padding: var(--space-3); min-height: 0; }",
		".desktop__code { margin: 0; padding: var(--space-3); overflow: auto; background: var(--color-bg-inset); border: var(--border-width) solid var(--color-border); border-radius: var(--radius-lg); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: var(--font-size-xs); line-height: 1.6; color: var(--color-text-muted); }",
		".desktop__card { box-shadow: var(--shadow-lg); }",
	]

	/// the workspace body: dock → toolbar → tabs → nested split views → status.
	var workspace: ViewNode {
		Div(class: "desktop") {
			WebUIDockLayout(
				apps: [
					.init(id: "explorer", label: "Explorer", icon: .folder, selected: true),
					.init(id: "editor", label: "Editor", icon: .fileText),
					.init(id: "terminal", label: "Terminal", icon: .terminal),
					.init(id: "settings", label: "Settings", icon: .settings),
				],
				id: "desk-dock"
			) {
				Div(class: "desktop__toolbar") {
					Heading("nexus workspace", level: .h2).class("desktop__title")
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
									html: Span(
										id: "desk-sync-state",
										class: "status-bar__value"
									) {
										Text("synced ×\(count)")
									}.markup.html
								)
							]
						}
					)
				}
				WebUITabBar(
					tabs: [
						.init(id: "main", title: "main.swift", closable: true),
						.init(id: "notes", title: "notes.md"),
						.init(id: "charts", title: "charts.swift"),
					],
					active: "main",
					id: "desk-tabs"
				)
				Div(class: "desktop__panes") {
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
							Div(class: "desktop__editor") {
								Heading("main.swift", level: .h3)
								Element(.pre, [.class(ClassName("desktop__code"))]) {
									Text("WebUISplitView(ratio: 0.28) { Explorer() } trailing: { Editor() }")
								}
							}
						} trailing: {
							WebUIPanel(title: "Output", subtitle: "build") {
								WebUICard(elevation: .outlined) {
									Div(class: "desktop__card") {
										Text("build finished in 1.8 s — 0 warnings")
									}
								}
							}
						}
					}
				}
				WebUIStatusBar(items: [
					.init(label: "engine", value: "connected", icon: .activity),
					.init(label: "branch", value: "main", icon: .gitBranch),
					.init(label: "sync", value: "idle", icon: .zap, id: "desk-sync-state"),
					.init(label: "ln", value: "42, 18"),
				])
			}
		}.viewNode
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
