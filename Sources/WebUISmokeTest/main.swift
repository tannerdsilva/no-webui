import Foundation
import Logging
import ServiceLifecycle
import WebUI
import WebUIServer
import WebUIBlocks

// MARK: - the smoke host
//
// one `WebApp` value is the route table: the two page aliases, the behaviour
// fixture, the residue proof and the upload POST are `WebSceneItem` rows, and
// the pages render through their own `WebPage`/`SceneStatefulPage` doors (the
// framework's per-session stateful host owns the render loop). the two routes a
// scene cannot express yet — the blocks preview and the 64 KiB upload contract
// — stay ordinary `Route`s beside the scene table.
//
// why `main()` does not call `WebApp.run()`: the three gates that drive this
// host prove they are talking to their own spawned child by reading the
// `X-WebUI-Smoke-Nonce` **response header** on `GET /` — smoke, fullstack-smoke
// and browser-smoke all fail readiness without it. `WebSceneItem` has no
// response-header door: a `.page`/`.stateful` scene answers
// `HTTPResponse(try page.document(…).markup)`, and only `.post`/`.upload`
// handlers carry headers. this file therefore builds the app's own
// `WebAppPlan`, wraps the two root routes with the identity header, and runs
// one `ServiceGroup`; everything beside those wrappers is the app's scene
// table (plus the two routes named above).

/// parse a positive-integer flag (`--name N`) with a fallback.
func intFlag(named name: String, default fallback: Int) -> Int {
	if let i = CommandLine.arguments.firstIndex(of: name),
	   i + 1 < CommandLine.arguments.count,
	   let v = Int(CommandLine.arguments[i + 1]), v > 0 {
		return v
	}
	return fallback
}

@main
struct WebUISmokeHost: WebApp {
	init() {}

	/// the server's tuning. the `dev watch` loop turns on two development doors
	/// through the environment, so a spawned server needs no new flags and a
	/// server started any other way keeps a production config byte for byte:
	///
	/// - `WEBUI_DEV_RELOAD=1` registers `POST /__webui/dev-reload` (loopback
	///   + `X-WebUI-Dev: 1`) so the watcher can reload a connected page;
	/// - `WEBUI_DEV_ISLAND_DIR` points the island artifact door at the
	///   watcher's own `wasm/` scratch, ahead of the embedded artifacts.
	///
	/// `requireRenderToken` is ON: each page publishes the token its render
	/// minted, so the server can bind every frame to the render that minted it —
	/// a stale page from a former session cannot drive this router.
	var configuration: WebUIServerConfig {
		let environment = ProcessInfo.processInfo.environment
		return WebUIServerConfig(
			host: "127.0.0.1",
			port: intFlag(named: "--port", default: 9123),
			maxConnections: intFlag(named: "--max-connections", default: 256),
			assets: smokeAssets(),
			requireRenderToken: true,
			devReload: environment["WEBUI_DEV_RELOAD"] == "1",
			devIslandDirectory: environment["WEBUI_DEV_ISLAND_DIR"].flatMap { $0.isEmpty ? nil : $0 }
		)
	}

	@WebSceneBuilder var body: [WebSceneItem] {
		// both the historic `/` and `/index.html` aliases render the one stateful
		// scene; the shared store is the process-wide page state the gates drive.
		WebSceneItem.stateful(
			SmokeRootPath.self,
			SmokePage.self,
			store: SmokePage.store,
			document: SmokePage.document
		)
		WebSceneItem.stateful(
			SmokeIndexPath.self,
			SmokePage.self,
			store: SmokePage.store,
			document: SmokePage.document
		)
		// the fixture is a plain page: its query parameters pick the probe's
		// variant, which a scene body never sees.
		WebSceneItem.page(BehaviourPath.self, BehaviourFixturePage.self)
		WebSceneItem.stateful(
			ResiduePath.self,
			ResiduePage.self,
			store: ResiduePage.store,
			document: ResiduePage.document
		)
		// the real multipart POST the page's form submits natively.
		WebSceneItem.post(UploadPath.self) { request in
			try await UploadResponder().respond(to: request)
		}
	}

	static func main() async throws {
		// hydration byte-identity mode: print the shared hydration view's SSR
		// bytes and stop (the wasm client's --verify-render must match them).
		if CommandLine.arguments.contains("--print-hydration-ssr") {
			print(HydrationView().markup.html)
			return
		}

		let logger = Logger(label: "webui.smoketest")
		let plan = Self.plan(
			app: WebUISmokeHost(),
			buildStamp: BuildStamp.mint(),
			roomStorageRoot: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
				.appendingPathComponent(".webui-rooms", isDirectory: true)
		)
		let server = WebUIServer(
			router: smokeRouter(plan: plan),
			eventRouter: plan.events,
			config: plan.configuration,
			buildStamp: plan.buildStamp,
			logger: logger
		)
		logger.info("full-stack smoke server on http://\(plan.configuration.host):\(plan.configuration.port) (ws://\(plan.configuration.host):\(plan.configuration.port)/ws)")

		// a long-lived process is launched by the group, not awaited in main.
		let group = ServiceGroup(
			services: [WebUIServerService(server: server, logger: logger)],
			gracefulShutdownSignals: [.sigterm, .sigint],
			logger: logger
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this: the listener is already down.
		}
	}
}
