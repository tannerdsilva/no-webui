import Foundation
import ServiceLifecycle
import WebUI
import WebUIDesignSystem
import WebUICanvaWorkspace
import WebUICanvas
import WebUIServer

// the phase-3 proof page (d12, n3a).
//
// the artboard is the same ten-thousand-shape canvalite island the phase-2 gate
// drives. since n3a the collaboration layer is not a shim: the island itself
// joins the `canva` room over `webui-abi-link.js`, stamps every pose write with
// a hybrid logical clock, and applies a remote record by the stamp resident on
// the shape. `designer/phase3-multiplayer-offline-gate.mjs` spawns
// `WebUIProbe --canva-sync <port>` and drives three tabs against it.
//
// the meta tags are the gate's server identity: a stale process on the port
// answers without them.

/// the page: the workspace region and the status line the gate reads.
struct CanvaSyncPage: View {
	/// the per-render token the server minted.
	let renderToken: String
	/// the gate's identity nonce.
	let nonce: String
	/// whether the wasm artifact was found at startup.
	let artifactAvailable: Bool

	func render(into buffer: inout HTMLBuffer) {
		var head = "<meta name=\"webui-sync-nonce\" content=\"\(htmlEscape(nonce))\">"
		head += "<meta name=\"webui-canva-artifact\" content=\"\(artifactAvailable ? "present" : "absent")\">"
		let document = WebUIDocument(
			title: "CanvaLite · phase 3",
			body: .trusted(Self.body()),
			head: head,
			runtimeConfig: renderToken.isEmpty ? nil : RuntimeConfig(
				renderToken: renderToken,
				capabilities: ["canva-workspace", "sync", "storage", "offline"],
				islandURLs: ["canva-workspace": "/__assets/webui-canva-workspace.wasm"]
			),
			rawStyles: CanvaDocument.styles
		)
		buffer.append(document.markup.html)
	}

	/// the page body: the artboard and the side panel that explains what the
	/// gate is measuring.
	static func body() -> String {
		let input = "{\"count\":10000,\"seed\":7}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = CanvaWorkspace.region(CanvaWorkspace.seed(input), width: nil).markup.html
		var html = "<div class=\"canva-page\">"
		html += "<div class=\"canva-page__bar\"><h1 class=\"canva-page__title\">CanvaLite · multiplayer</h1>"
		html += "<span class=\"canva-page__note\" data-gfx-status>canvas 2d · wdl1 · 3 peers</span></div>"
		html += "<div class=\"canva-page__main\">"
		html += "<div class=\"canva-page__workspace\">"
		html += "<div data-webui-island=\"canva-workspace\" data-webui-island-resize=\"true\" data-webui-args=\"\(htmlEscape(args))\">"
		html += fallback
		html += "</div>"
		html += "</div>"
		html += "<div class=\"canva-page__side\">"
		html += "<h2 class=\"canva-page__title\">Multiplayer</h2>"
		html += "<p class=\"canva-page__note\">leader-elected WUI2 link · one room socket · BroadcastChannel mirrors</p>"
		html += "<p class=\"canva-page__note\">drag a shape: the pose is stamped in swift, sent on the durable lane and applied by every replica that sees a newer stamp.</p>"
		html += "<p class=\"canva-page__note\">go offline, drag, reload — the IndexedDB byte log replays through the island's own log door.</p>"
		html += "</div>"
		html += "</div>"
		html += "</div>"
		return html
	}
}

// MARK: - CanvaSyncProbe

/// `WebUIProbe --canva-sync [port]` — the phase-3 proof server.
enum CanvaSyncProbe {
	/// :9128 is deliberate: phase2 owns :9127 and every other gate its own port.
	static let defaultPort = 9128

	static func run(port: Int) async throws {
		let nonce = ProcessInfo.processInfo.environment["WEBUI_SYNC_NONCE"] ?? ""
		let artifact = loadArtifact()
		var assets: [WebUIServerAsset] = []
		if let artifact {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-canva-workspace.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		} else {
			print("WebUIProbe --canva-sync: no artifact at \(canvaArtifactPath) — the region will stay server-rendered; run `swift package --disable-sandbox plugin wasm-island`")
		}

		let hub = RoomHub()
		let router = Router {
			Route.page("/") { request in
				CanvaSyncPage(
					renderToken: request.renderToken.value,
					nonce: nonce,
					artifactAvailable: artifact != nil
				)
			}
			Route.get("/sync/stats") { _ in
				let stats = await hub.stats()
				return HTTPResponse(
					headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
					body: .text(statsJSON(stats))
				)
			}
		}
		let server = WebUIServer(
			router: router,
			config: WebUIServerConfig(port: port, assets: assets, binaryIngress: hub)
		)
		await hub.attach { frame, connections in
			await server.send(binary: frame, to: connections)
		}
		await hub.setRequestCounter { await server.servedRequestCount }
		let group = ServiceGroup(
			services: [
				WebUIServerService(server: server),
				hub.directory,
				hub.presence,
			],
			gracefulShutdownSignals: [.sigterm, .sigint]
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this: the listener is already down.
		}
	}

	/// the diagnostics document the gate parses.
	static func statsJSON(_ stats: RoomHub.Stats) -> String {
		var json = "{"
		json += "\"commits\":\(stats.commits),"
		json += "\"refusals\":\(stats.refusals),"
		json += "\"aclRefusals\":\(stats.aclRefusals),"
		json += "\"aclSelfCheck\":\(stats.aclSelfCheck),"
		json += "\"presenceUpdates\":\(stats.presenceUpdates),"
		json += "\"presenceFrames\":\(stats.presenceFrames),"
		json += "\"boundPeers\":\(stats.boundPeers),"
		json += "\"leaderBound\":\(stats.leaderBound),"
		json += "\"leaderConnection\":\(stats.leaderConnection),"
		json += "\"documentEntries\":\(stats.documentEntries),"
		json += "\"logCount\":\(stats.logCount),"
		json += "\"lastSequence\":\(stats.lastSequence),"
		json += "\"requests\":\(stats.requests),"
		json += "\"digest\":\"\(stats.documentDigest)\""
		json += "}"
		return json
	}

	/// read the cross-built artifact, or `nil` when it has not been built.
	private static func loadArtifact() -> [UInt8]? {
		let path = FileManager.default.currentDirectoryPath + "/" + canvaArtifactPath
		guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
		return [UInt8](data)
	}
}
