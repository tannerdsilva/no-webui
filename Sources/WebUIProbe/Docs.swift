import Foundation
import ServiceLifecycle
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIWire
import WebUIWorkspaces

// the phase-5 proof page (d16, n3c).
//
// the editing surface is one canvas and the surface shim's own hidden IME
// element: the browser composes into that textarea (proven by spike S3 — a
// contenteditable's `insertCompositionText` is not cancelable and wrote 18
// mid-composition mutations), and the shim positions it at the caret rectangle
// the island computes from the text layout — never at (0,0).
//
// the region is an `InteractiveIsland` (`DocsLite`), so the page ships one
// `data-webui-island` wrapper and the engine mounts the artifact; there is no
// editor JS API and no `webui-abi-editor.js` fetch.
//
// since n5a the room is `WebUIServer.RoomIngress` — the same transport the
// phase-3 canva room runs — and this file owns only the Docs step: decode the
// batch and apply each `DocStep` to the room's document.
//
// `designer/phase5-editor-gate.mjs` spawns `WebUIProbe --docs <port>` and drives
// two tabs against it. the meta tags are the gate's server identity: a stale
// process on the port answers without them.

/// the wasm artifact path, package-relative.
let docsArtifactPath = ".build/out/Products/Release-webassembly-wasm32/WebUIEditorIsland.wasm"

/// the docs page's artifact, loaded once per process.
enum DocsArtifacts {
	static let editor = loadProbeArtifact(at: docsArtifactPath, label: "--docs")
}

// MARK: - DocsPageStyle

/// the docs page's own style vocabulary, co-located with the markup it dresses.
///
/// the editor's chrome is `DocsStyle`'s catalog, declared with `DocsLite`: the
/// region renders one `Style` token per element, so the page carries no rule for
/// the region's own classes. the `.docs-page__doc > .doc` rule this page used to
/// list matched nothing once the region's frame became a token — `DocsStyle.doc`
/// already declares the `flex: 1 1 auto` it was reaching for — so it is deleted
/// rather than kept as bytes that name nothing. what is left is the page frame's
/// own vocabulary, in the order the deleted `rawStyles` table carried it.
///
/// the region's catalog rides the same document walk: the server-rendered
/// fallback is a typed child of this page's body, so its `.styled(…)` nodes
/// harvest into the page's `@layer host` block with no second declaration.
enum DocsPageStyle: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [page, bar, title, note, main, doc, hint] }

	/// the page frame: a column that fills the viewport.
	static let page = Style([
		.display(.flex),
		.flexDirection(.column),
		.height(.custom("100vh")),
		.minHeight(.zero),
	])

	/// the header strip above the editor.
	static let bar = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		.gap(.three),
		.padding(vertical: .two, horizontal: .three),
		.borderBottom(.hairline, color: .border),
		.background(.backgroundRaised),
	])

	/// the page title in the header.
	static let title = Style([
		.margin(.zero),
		.fontSize(.sm),
		.fontWeight(.semibold),
	])

	/// the readout beside the title.
	static let note = Style([
		.color(.textMuted),
		.fontSize(.xs),
	])

	/// the editor row: the region fills what the header and hint leave.
	static let main = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.padding(.two),
	])

	/// the island mount: the region is the mount's whole box.
	static let doc = Style([
		.display(.flex),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minWidth(.zero),
		.minHeight(.zero),
	])

	/// the keyboard-hint strip under the editor.
	static let hint = Style([
		.padding(vertical: .one, horizontal: .three),
		.borderTop(.hairline, color: .border),
		.color(.textMuted),
		.fontSize(.xs),
	])
}

// MARK: - DocsDocument

/// the page: a header, the editor region and the status hint.
struct DocsDocument: View {
	/// the per-render token the server minted.
	let renderToken: String
	/// the gate's identity nonce, echoed into a head meta.
	let nonce: String
	/// whether the wasm artifact was found at startup.
	let artifactAvailable: Bool
	/// this tab's peer identity.
	let peer: UInt32
	/// whether the development HUD is mounted (`?hud=1`).
	let hud: Bool

	var body: some View {
		WebUIDocument(
			title: "DocsLite · phase 5",
			body: { pageBody },
			headContent: HeadContent {
				HeadContent.meta(name: "webui-docs-nonce", content: nonce)
				HeadContent.meta(name: "webui-docs-artifact", content: artifactAvailable ? "present" : "absent")
				HeadContent.meta(name: "webui-docs-peer", content: "\(peer)")
			},
			runtimeConfig: renderToken.isEmpty && !hud ? nil : RuntimeConfig(
				islands: [DocsLite.handle],
				base: RuntimeConfig(
					renderToken: renderToken.isEmpty ? nil : renderToken,
					// the island's name mounts it; `input` is the grant that
					// makes the engine load the domain-agnostic surface shim
					// (the caret IME, the clipboard, the chord table), and
					// `sync`/`storage` the opaque link with its durable byte log.
					capabilities: [DocsLite.handle.name, "input", "sync", "storage"],
					devHUD: hud ? true : nil
				)
			)
		)
	}

	/// the page body: the header, the island region and its fallback.
	var pageBody: ViewNode {
		let room = DocsRoom.main.roomID.rawValue
		let input = "{\"title\":\"DocsLite\",\"room\":\"\(room)\",\"peer\":\(peer)}"
		let fallback = DocsLite.body(input)
		return Div {
			Div {
				Heading("DocsLite · phase 5", level: .h1).styled(DocsPageStyle.title)
				Element(.span, [
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas surface · caret IME · peer \(peer)")
				}.styled(DocsPageStyle.note)
			}.styled(DocsPageStyle.bar)
			Div {
				Element(.div, islandRegionAttributes(DocsLite.handle, input: input, extra: [
					.custom(name: "data-doc-room", value: room),
					.custom(name: "data-doc-peer", value: "\(peer)"),
				])) {
					fallback
				}.styled(DocsPageStyle.doc)
			}.styled(DocsPageStyle.main)
			Element(.div, []) {
				Text("type · shift+arrows select · ⌘B / ⌘I / ⌘U · ⌘Z undo · ⇧⌘Z redo")
			}.styled(DocsPageStyle.hint)
		}.styled(DocsPageStyle.page).styleScope(DocsPageStyle.self)
	}
}

// MARK: - DocsRoomState

/// the room's domain document: the seeded `RichTextDocument` the island runs,
/// with the same deterministic seed the pages seed from.
///
/// that is what makes "the tabs converged" a server fact as well as a
/// two-browser one: the digest is computed from the steps the room accepted, by
/// the same document type the islands run.
actor DocsRoomState {
	/// the numbers the stats route reports.
	struct Snapshot: Sendable {
		var batches = 0
		var steps = 0
		var blocks = 0
		var characters = 0
		var digest = ""
	}

	private var document = DocsLite.seedDocument()
	private var batches = 0
	private var steps = 0

	/// apply one durable batch of `DocStep`s.
	///
	/// a duplicate step is still counted and still applied (the document's
	/// replay is idempotent); a batch that does not decode is a refusal the
	/// ingress already journaled, and changes nothing here.
	func apply(batch payload: [UInt8]) {
		guard let entries = Self.decodeBatch(payload), !entries.isEmpty else { return }
		batches += 1
		for bytes in entries {
			guard let step = DocStep(decoding: bytes) else { continue }
			_ = document.apply(step)
			steps += 1
		}
	}

	func snapshot() -> Snapshot {
		Snapshot(
			batches: batches,
			steps: steps,
			blocks: document.blockCount,
			characters: document.characterCount,
			digest: document.snapshot().digest()
		)
	}

	/// decode `u32 count` + `count × (u32 length + bytes)`.
	static func decodeBatch(_ payload: [UInt8]) -> [[UInt8]]? {
		guard payload.count >= 4 else { return nil }
		let count = ByteCodec.readUInt32(payload, at: 0)
		var offset = 4
		var out: [[UInt8]] = []
		out.reserveCapacity(Int(count))
		for _ in 0..<count {
			guard offset + 4 <= payload.count else { return nil }
			let length = Int(ByteCodec.readUInt32(payload, at: offset))
			offset += 4
			let end = offset + length
			guard end <= payload.count else { return nil }
			out.append(Array(payload[offset..<end]))
			offset = end
		}
		return out
	}
}

// MARK: - DocsProbe

/// `WebUIProbe --docs [port]` — the phase-5 proof server.
///
/// the room is the probe's own: the app-owned `DocsRoomState` commit step and
/// the `/docs/stats` diagnostics are what the gate reads. both routes are
/// ``WebSceneItem/responder`` rows — a responder owns its status, headers and
/// body, and it can await the ingress, the room's actor and the presence
/// beacon, which a scene's page door (synchronous, headerless) cannot.
enum DocsProbe {
	/// :9129 is deliberate: phase 2 owns :9127 and phases 3/4 own :9128.
	static let defaultPort = 9129

	static func run(port: Int) async throws {
		try await app(port: port).run()
	}

	/// the probe's composition, built once and handed to its app.
	static func app(port: Int) async -> DocsProbeApp {
		let nonce = ProcessInfo.processInfo.environment["WEBUI_DOCS_NONCE"] ?? ""
		let artifact = DocsArtifacts.editor
		var assets: [WebUIServerAsset] = []
		if let artifact {
			assets.append(WebUIServerAsset.bytes(
				"/__assets/webui-editor.wasm",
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
		let state = DocsRoomState()
		// the app's durable step: one batch, applied in order. the ingress has
		// already committed the frame, so the batch a mirror receives is the
		// batch the room's log replays to the next joiner.
		let ingress = RoomIngress(
			room: DocsRoom.main,
			rooms: rooms,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			await state.apply(batch: frame.payload)
			return []
		}
		return DocsProbeApp(DocsProbeApp.Composition(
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
	static func statsJSON(
		_ stats: RoomIngress.Stats,
		_ document: DocsRoomState.Snapshot,
		presencePeers: Int
	) -> String {
		var json = "{"
		json += "\"peers\":\(stats.boundPeers),"
		json += "\"boundPeers\":\(stats.boundPeers),"
		json += "\"batches\":\(document.batches),"
		json += "\"steps\":\(document.steps),"
		json += "\"refused\":\(stats.refusals),"
		json += "\"presenceFrames\":\(stats.presenceFrames),"
		json += "\"presencePeers\":\(presencePeers),"
		json += "\"logCount\":\(stats.logCount),"
		json += "\"blocks\":\(document.blocks),"
		json += "\"characters\":\(document.characters),"
		json += "\"digest\":\"\(document.digest)\""
		json += "}"
		return json
	}
}

// MARK: - the app

/// one typed path per destination: the pattern is spelled once.
struct DocsRootPath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct DocsStatsPath: StaticRoutePath { static let pattern: PathPattern = "/docs/stats" }

/// the page: the editor document, rendered with the token this request minted.
struct DocsPageResponder: Responder {
	let nonce: String
	let artifactAvailable: Bool

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let document = DocsDocument(
			renderToken: request.renderToken.value,
			nonce: nonce,
			artifactAvailable: artifactAvailable,
			peer: UInt32(request.query["peer"] ?? "1") ?? 1,
			hud: request.query["hud"] == "1"
		)
		return HTTPResponse(document.markup)
	}
}

/// the diagnostics route: the ingress's counters, the room's document digest
/// and the presence slots, read live.
struct DocsStatsResponder: Responder {
	let ingress: RoomIngress
	let state: DocsRoomState
	let presence: PresenceBeacon

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let stats = await ingress.stats()
		let document = await state.snapshot()
		let presencePeers = await presence.slotCount(roomID: "docs")
		return HTTPResponse(
			headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
			body: .text(DocsProbe.statsJSON(stats, document, presencePeers: presencePeers))
		)
	}
}

/// the docs probe as one `WebApp`.
///
/// the room is the probe's own (`configuration.binaryIngress`), never the
/// zero-configuration room a `.durable` scene mounts: the phase-5 gate reads
/// this room's commits, log and digest. the room's services ride
/// `extraServices`, so the group's reverse stop takes the listener down before
/// the room it serves.
struct DocsProbeApp: WebApp {
	/// everything the probe built: the room, its transport, and the page's knobs.
	struct Composition: Sendable {
		let port: Int
		let nonce: String
		let artifactAvailable: Bool
		let assets: [WebUIServerAsset]
		let rooms: RoomDirectory
		let presence: PresenceBeacon
		let ingress: RoomIngress
		let state: DocsRoomState
	}

	/// nil only for the protocol's door: an app with no composition serves no
	/// routes, and the probe always builds it through `DocsProbe.app(port:)`.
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

	@WebSceneBuilder var body: [WebSceneItem] {
		if let composition {
			WebSceneItem.responder(.get, DocsRootPath.self, DocsPageResponder(
				nonce: composition.nonce,
				artifactAvailable: composition.artifactAvailable
			))
			WebSceneItem.responder(.get, DocsStatsPath.self, DocsStatsResponder(
				ingress: composition.ingress,
				state: composition.state,
				presence: composition.presence
			))
		}
	}
}
