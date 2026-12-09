import Foundation
import Logging
import WebUI
import WebUIServer
import WebUIBlocks

// MARK: - the smoke host
//
// one `WebApp` value is the route table: the two page aliases, the behaviour
// fixture, the residue proof, the blocks preview, the upload POST and the
// 64 KiB upload contract are all `WebSceneItem` rows. the pages render through
// their own `WebPage`/`SceneStatefulPage` doors (the framework's per-session
// stateful host owns the render loop); the two root aliases answer through a
// responder because every response carries the gate's `X-WebUI-Smoke-Nonce`
// header, and a scene has no response-header door of its own.
//
// `main()` is the only launch door: `WebApp.run()` builds the plan (render
// token, build stamp, capabilities), binds the server and stops it on a
// signal. nothing here builds a server or a group.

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
	/// the page table the two root aliases render through: a responder scene
	/// carries the gate's identity header, and the table behind it is the
	/// stateful scenes' own plan.
	private let pages: Router

	init() {
		self.pages = SmokePageScenes.router()
	}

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
		// page; the responder adds the gate's identity header to the answer.
		WebSceneItem.responder(.get, SmokeRootPath.self, IdentityHeaderResponder(inner: pages))
		WebSceneItem.responder(.get, SmokeIndexPath.self, IdentityHeaderResponder(inner: pages))
		// the fixture is a plain page: its query parameters pick the probe's
		// variant, which a scene body never sees.
		WebSceneItem.page(BehaviourPath.self, BehaviourFixturePage.self)
		WebSceneItem.stateful(
			ResiduePath.self,
			ResiduePage.self,
			store: ResiduePage.store,
			document: ResiduePage.document
		)
		// the blocks preview: the index and one block per name.
		WebSceneItem.responder(.get, BlocksPath.self, BlocksResponder(isIndex: true))
		WebSceneItem.responder(.get, BlockNamePath.self, BlocksResponder(isIndex: false))
		// the real multipart POST the page's form submits natively.
		WebSceneItem.post(UploadPath.self) { request in
			try await UploadResponder().respond(to: request)
		}
		// the engine's XHR transport posts here: a raw file body, a JSON
		// answer, and the two headers that name the destination and the file.
		// the route owns its 64 KiB budget (see `UploadContractResponder`).
		WebSceneItem.responder(.post, UploadContractPath.self, UploadContractResponder())
	}

	static func main() async throws {
		// hydration byte-identity mode: print the shared hydration view's SSR
		// bytes and stop (the wasm client's --verify-render must match them).
		if CommandLine.arguments.contains("--print-hydration-ssr") {
			print(HydrationView().markup.html)
			return
		}

		Logger(label: "webui.smoketest").info(
			"full-stack smoke server on http://127.0.0.1:\(intFlag(named: "--port", default: 9123))"
		)
		try await Self().run()
	}
}
