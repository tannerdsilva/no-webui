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
				renderToken: renderToken.isEmpty ? nil : renderToken,
				// the island's name mounts it; `input` is the grant that makes
				// the engine load the domain-agnostic surface shim (the caret
				// IME, the clipboard, the chord table), and `sync`/`storage` the
				// opaque link with its durable byte log.
				capabilities: ["editor", "input", "sync", "storage"],
				islandURLs: ["editor": "/__assets/webui-editor.wasm"],
				devHUD: hud ? true : nil
			),
			rawStyles: DocsLite.styles + Self.styles
		)
	}

	/// page-scoped: the editor fills the viewport.
	static let styles: [String] = [
		".docs-page { display: flex; flex-direction: column; height: 100vh; min-height: 0; }",
		".docs-page__bar { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-2) var(--space-3); border-bottom: var(--border-width) solid var(--color-border); background: var(--color-bg-raised); }",
		".docs-page__title { margin: 0; font-size: var(--font-size-sm); font-weight: var(--font-weight-semibold); }",
		".docs-page__note { color: var(--color-text-muted); font-size: var(--font-size-xs); }",
		".docs-page__main { display: flex; flex: 1 1 auto; min-height: 0; padding: var(--space-2); }",
		".docs-page__doc { display: flex; flex: 1 1 auto; min-width: 0; min-height: 0; }",
		".docs-page__doc > .doc { flex: 1 1 auto; }",
		".docs-page__hint { padding: var(--space-1) var(--space-3); border-top: var(--border-width) solid var(--color-border); color: var(--color-text-muted); font-size: var(--font-size-xs); }",
	]

	/// the page body: the header, the island region and its fallback.
	var pageBody: ViewNode {
		let input = "{\"title\":\"DocsLite\",\"room\":\"docs\",\"peer\":\(peer)}"
		let args = "{\"input\":\(JSONString.quote(input))}"
		let fallback = DocsLite.body(input)
		return Div(class: "docs-page") {
			Div(class: "docs-page__bar") {
				Heading("DocsLite · phase 5", level: .h1, class: "docs-page__title")
				Element(.span, [
					.class(ClassName("docs-page__note")),
					.custom(name: "data-gfx-status", value: ""),
				]) {
					Text("canvas surface · caret IME · peer \(peer)")
				}
			}
			Div(class: "docs-page__main") {
				Element(.div, [
					.class(ClassName("docs-page__doc")),
					.custom(name: "data-webui-island", value: "editor"),
					.custom(name: "data-webui-island-resize", value: "true"),
					.custom(name: "data-webui-args", value: args),
					.custom(name: "data-doc-room", value: "docs"),
					.custom(name: "data-doc-peer", value: "\(peer)"),
				]) {
					fallback
				}
			}
			Element(.div, [.class(ClassName("docs-page__hint"))]) {
				Text("type · shift+arrows select · ⌘B / ⌘I / ⌘U · ⌘Z undo · ⇧⌘Z redo")
			}
		}.viewNode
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
/// the `/docs/stats` diagnostics are what the gate reads, and neither is
/// expressible through `WebSceneItem` (a scene's page render is synchronous and
/// headerless; the stats route awaits the ingress, the room's actor and the
/// presence beacon). the launch therefore stays on the router/ServiceGroup door.
enum DocsProbe {
	/// :9129 is deliberate: phase 2 owns :9127 and phases 3/4 own :9128.
	static let defaultPort = 9129

	static func run(port: Int) async throws {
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
			roomID: "docs",
			rooms: rooms,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			await state.apply(batch: frame.payload)
			return []
		}
		let router = Router {
			Route.page("/") { request in
				DocsDocument(
					renderToken: request.renderToken.value,
					nonce: nonce,
					artifactAvailable: artifact != nil,
					peer: UInt32(request.query["peer"] ?? "1") ?? 1,
					hud: request.query["hud"] == "1"
				)
			}
			Route.get("/docs/stats") { _ in
				let stats = await ingress.stats()
				let document = await state.snapshot()
				let presencePeers = await presence.slotCount(roomID: "docs")
				return HTTPResponse(
					headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
					body: .text(statsJSON(stats, document, presencePeers: presencePeers))
				)
			}
		}
		let server = WebUIServer(
			router: router,
			config: WebUIServerConfig(port: port, assets: assets, binaryIngress: ingress)
		)
		await ingress.attach { frame, connections in
			await server.send(binary: frame, to: connections)
		}
		let group = ServiceGroup(
			services: [
				WebUIServerService(server: server),
				rooms,
				presence,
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
