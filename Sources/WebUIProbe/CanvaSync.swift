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
// since n5a the transport is `WebUIServer.RoomIngress`, not a probe-local room:
// the ingress owns the bind, the ACL, presence, catch-up, the canonical log and
// the fan-out, and this file owns only the Canva step — decode the record and
// apply it to the room's document.
//
// this page renders the phase-2 chrome through the same ``CanvaPageStyle``
// catalog, so the two pages cannot drift: one page-scoped vocabulary, two
// documents. the region's own chrome is not part of that catalog — the region
// declares its own tokens (`CanvaStyle`, the island's `Styles` witness) and
// dresses each element with `.styled(…)`, so neither page carries a selector for
// it.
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

	var body: some View {
		WebUIDocument(
			title: "CanvaLite · phase 3",
			body: { Self.pageBody },
			headContent: HeadContent {
				HeadContent.meta(name: "webui-sync-nonce", content: nonce)
				HeadContent.meta(name: "webui-canva-artifact", content: artifactAvailable ? "present" : "absent")
			},
			runtimeConfig: renderToken.isEmpty ? nil : RuntimeConfig(
				renderToken: renderToken,
				capabilities: ["canva-workspace", "sync", "storage", "offline"],
				islandURLs: ["canva-workspace": "/__assets/webui-canva-workspace.wasm"]
			)
		)
	}

	/// the page body: the artboard and the side panel that explains what the
	/// gate is measuring.
	static var pageBody: ViewNode {
		let input = "{\"count\":10000,\"seed\":7}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = CanvaWorkspace.region(CanvaWorkspace.seed(input), width: nil)
		return Div {
			Div {
				Heading("CanvaLite · multiplayer", level: .h1).styled(CanvaPageStyle.title)
				Element(.span, [
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas 2d · wdl1 · 3 peers")
				}.styled(CanvaPageStyle.note)
			}.styled(CanvaPageStyle.bar)
			Div {
				Div {
					Element(.div, [
						.custom(name: "data-webui-island", value: "canva-workspace"),
						.custom(name: "data-webui-island-resize", value: "true"),
						.custom(name: "data-webui-args", value: args),
					]) {
						fallback
					}.styled(CanvaPageStyle.island)
				}.styled(CanvaPageStyle.workspace)
				Div {
					Heading("Multiplayer", level: .h2).styled(CanvaPageStyle.title)
					Element(.p, []) {
						Text("leader-elected WUI2 link · one room socket · BroadcastChannel mirrors")
					}.styled(CanvaPageStyle.note)
					Element(.p, []) {
						Text("drag a shape: the pose is stamped in swift, sent on the durable lane and applied by every replica that sees a newer stamp.")
					}.styled(CanvaPageStyle.note)
					Element(.p, []) {
						Text("go offline, drag, reload — the IndexedDB byte log replays through the island's own log door.")
					}.styled(CanvaPageStyle.note)
				}.styled(CanvaPageStyle.side)
			}.styled(CanvaPageStyle.main)
		}.styled(CanvaPageStyle.page).styleScope(CanvaPageStyle.self)
	}
}

// MARK: - CanvaRoomState

/// the room's domain document: the per-shape pose register the digest is
/// computed from.
///
/// it is the app-owned half of the room — the ingress never sees it. the
/// `commit` closure is the only writer, so "the room's digest" is a fact the
/// server can report without trusting a socket.
actor CanvaRoomState {
	/// the numbers the stats route reports.
	struct Snapshot: Sendable {
		var entries = 0
		var digest = ""
	}

	private var document = CanvaPoseDocument()

	/// apply one durable record; a stale or duplicate stamp changes nothing.
	func apply(_ record: CanvaSyncRecord) {
		document.apply(record)
	}

	func snapshot() -> Snapshot {
		Snapshot(entries: document.liveCount, digest: document.digest())
	}
}

// MARK: - CanvaSyncProbe

/// `WebUIProbe --canva-sync [port]` — the phase-3 proof server.
///
/// the room is the probe's own: the app-owned `CanvaRoomState` commit step and
/// the `/sync/stats` diagnostics are what the gate reads. both routes are
/// ``WebSceneItem/responder`` rows — a responder owns its status, headers and
/// body, and it can await the ingress and the room's actor, which a scene's
/// page door (synchronous, headerless) cannot.
enum CanvaSyncProbe {
	/// :9128 is deliberate: phase2 owns :9127 and every other gate its own port.
	static let defaultPort = 9128

	static func run(port: Int) async throws {
		try await app(port: port).run()
	}

	/// the probe's composition, built once and handed to its app.
	static func app(port: Int) async -> CanvaSyncProbeApp {
		let nonce = ProcessInfo.processInfo.environment["WEBUI_SYNC_NONCE"] ?? ""
		let artifact = CanvaArtifacts.workspace
		var assets: [WebUIServerAsset] = []
		if let artifact {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-canva-workspace.wasm",
				artifact,
				contentType: "application/wasm",
				cacheSeconds: 0
			))
		}

		let backplane = InMemoryPubSubBackplane()
		let presence = PresenceBeacon(backplane: backplane)
		let authorizer = PeerRoomAuthorizer()
		let rooms = RoomDirectory(
			authorizer: authorizer,
			persistence: InMemoryDocumentStore(),
			backplane: backplane
		)
		let state = CanvaRoomState()
		// the app's durable step: one WUI2 payload, one Canva record. the
		// ingress has already put the frame in the room's log, so a peer that
		// hears the fan-out can rely on it surviving a reconnect's catch-up.
		let ingress = RoomIngress(
			roomID: "canva",
			rooms: rooms,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			if let record = CanvaSyncRecord(payload: frame.payload) {
				await state.apply(record)
			}
			return []
		}
		// the gate reads this as proof the ACL door is not a claim; it is a
		// door, not a constructor side effect, so the host asks once here.
		await ingress.runACLSelfCheck()
		return CanvaSyncProbeApp(CanvaSyncProbeApp.Composition(
			port: port,
			nonce: nonce,
			artifactAvailable: artifact != nil,
			assets: assets,
			rooms: rooms,
			presence: presence,
			ingress: ingress,
			state: state
		))
	}

	/// the diagnostics document the gate parses.
	static func statsJSON(_ stats: RoomIngress.Stats, _ document: CanvaRoomState.Snapshot) -> String {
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
		json += "\"documentEntries\":\(document.entries),"
		json += "\"logCount\":\(stats.logCount),"
		json += "\"lastSequence\":\(stats.lastSequence),"
		json += "\"requests\":\(stats.requests),"
		json += "\"digest\":\"\(document.digest)\""
		json += "}"
		return json
	}
}

// MARK: - the app

/// one typed path per destination: the pattern is spelled once.
struct CanvaSyncRootPath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct CanvaSyncStatsPath: StaticRoutePath { static let pattern: PathPattern = "/sync/stats" }

/// the page: the workspace document, rendered with the token this request minted.
struct CanvaSyncPageResponder: Responder {
	let nonce: String
	let artifactAvailable: Bool

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let page = CanvaSyncPage(
			renderToken: request.renderToken.value,
			nonce: nonce,
			artifactAvailable: artifactAvailable
		)
		return HTTPResponse(page.markup)
	}
}

/// the diagnostics route: the ingress's counters and the room's pose digest.
struct CanvaSyncStatsResponder: Responder {
	let ingress: RoomIngress
	let state: CanvaRoomState

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let stats = await ingress.stats()
		let document = await state.snapshot()
		return HTTPResponse(
			headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
			body: .text(CanvaSyncProbe.statsJSON(stats, document))
		)
	}
}

/// the canva probe as one `WebApp`.
///
/// the room is the probe's own (`configuration.binaryIngress`), never the
/// zero-configuration room a `.durable` scene mounts: the phase-3 gate reads
/// this room's domain commits, log and digest. the room's services ride
/// `extraServices`, so the group's reverse stop takes the listener down before
/// the room it serves.
struct CanvaSyncProbeApp: WebApp {
	/// everything the probe built: the room, its transport, and the page's knobs.
	struct Composition: Sendable {
		let port: Int
		let nonce: String
		let artifactAvailable: Bool
		let assets: [WebUIServerAsset]
		let rooms: RoomDirectory
		let presence: PresenceBeacon
		let ingress: RoomIngress
		let state: CanvaRoomState
	}

	/// nil only for the protocol's door: an app with no composition serves no
	/// routes, and the probe always builds it through `CanvaSyncProbe.app(port:)`.
	let composition: Composition?

	init() { self.composition = nil }
	init(_ composition: Composition) { self.composition = composition }

	var configuration: WebUIServerConfig {
		guard let composition else { return WebUIServerConfig() }
		return WebUIServerConfig(
			port: composition.port,
			assets: composition.assets,
			binaryIngress: RoomEcho(inner: composition.ingress)
		)
	}

	var extraServices: [any Service] {
		guard let composition else { return [] }
		return [composition.rooms, composition.presence]
	}

	/// the room reports the server's own request count: the phase-3 gate asserts
	/// an offline reload costs exactly one request, so the counter has to be the
	/// server's, not the probe's.
	func configure(server: WebUIServer) async {
		guard let composition else { return }
		await composition.ingress.setRequestCounter { await server.servedRequestCount }
	}

	@WebSceneBuilder var body: [WebSceneItem] {
		if let composition {
			WebSceneItem.responder(.get, CanvaSyncRootPath.self, CanvaSyncPageResponder(
				nonce: composition.nonce,
				artifactAvailable: composition.artifactAvailable
			))
			WebSceneItem.responder(.get, CanvaSyncStatsPath.self, CanvaSyncStatsResponder(
				ingress: composition.ingress,
				state: composition.state
			))
		}
	}
}
