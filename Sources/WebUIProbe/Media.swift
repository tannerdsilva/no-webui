import Foundation
import ServiceLifecycle
import WebUI
import WebUIDesignSystem
import WebUIServer

// the media-pipeline probe (d18).
//
// one server that exercises the three seams this slice adds, so a browser gate
// can drive them end to end rather than against a mock:
//
//   * a chunked upload zone — `data-upload-chunk="65536"` against
//     `ChunkedUploadRoutes` (`/__upload/init`, `PATCH /__upload/<id>`,
//     `POST /__upload/<id>/complete`);
//   * a byte-range asset (`/media/payload.bin`, 2 mib, deterministic bytes) for
//     `Range`/206/416 and the etag coherence checks;
//   * two pages that differ only in their declared csp capabilities: `/` frames
//     nothing, `/csp?origin=…` declares that origin as a sandboxed extension.
//
// the page carries no inline script: the gate drives it through the browser's
// own api, so what it measures is the served page and the shims, not a fixture
// that could pass on its own.
//
// the page names no dom id freehand: every element the gate addresses is a
// ``MediaRegion`` case with a ``MediaHook`` beside it, so the served id stays an
// opaque token and `media-pipeline-probe.mjs` selects `[data-testid="…"]`.

// MARK: - the page's identity vocabulary

/// every element on the probe page the gate addresses.
@IDScope
enum MediaRegion {
	/// the chunked-upload drop zone.
	case drop
	/// the file-picker button.
	case open
	/// the file-system-access save button.
	case save
	/// the framed document.
	case frame
}

/// the readable names `media-pipeline-probe.mjs` addresses: the exact names the
/// page shipped before its ids were minted.
enum MediaHook: String, TestHook {
	case drop = "drop"
	case open = "open"
	case save = "save"
	case frame = "frame"
}

/// the framed document's `<iframe>` start tag: `id`, `src`, `title`, closed —
/// the bytes the probe shipped by hand before, now through the typed bag.
/// `Tag` excludes `iframe` (scripting/embedding needs trusted markup), so the
/// primitive frames it through the buffer with the shared serializer.
struct ProbeIframe<Target: DOMTarget>: View {
	let id: Target
	let src: String
	let title: String

	func render(into buffer: inout HTMLBuffer) {
		let bag: [ElementAttribute] = [.id(id), .src(src), .title(title)]
		buffer.beginElement("iframe", bag.flatMap { $0.parsed() }.map(serializeAttr).joined())
		buffer.endOpenTag()
		buffer.endElement()
	}
}

enum MediaProbe {
	static let defaultPort = 9131

	/// 2 mib of bytes that are cheap to generate and impossible to confuse with
	/// a run of zeros — the range probe compares slices of them.
	static let payload: [UInt8] = {
		var bytes = [UInt8](repeating: 0, count: 2 * 1024 * 1024)
		for index in 0..<bytes.count {
			bytes[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7)
		}
		return bytes
	}()

	static let payloadPath = "/media/payload.bin"

	/// the probe-only media behaviors evicted from the engine shards (`W2-I11`):
	/// the module fragment defines `probe-media`; the install glue hands it the
	/// engine host on `document`'s `DOMContentLoaded` (target phase), which runs
	/// before the engine's own `document` listener (`bootIslands`) because this
	/// script registers first in the head — the engine's listener is added later,
	/// at engine script evaluation. so the module's behaviors are registered
	/// before `behaviors.apply(document)` binds the page. a `window` listener
	/// would run after the engine's `document` listener (bubble phase) and the
	/// save/open attributes would never bind.
	static let probeBehaviorScript: String = ProbeAssets.mediaModules + "\n"
		+ "(function () {"
		+ " function install() {"
		+ " var modules = window.WebUIEngineExtModules;"
		+ " var host = window.WebUIEngineHost;"
		+ " if (!modules || !host || typeof modules[\"probe-media\"] !== 'function') { return; }"
		+ " modules[\"probe-media\"](host);"
		+ " }"
		+ " if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', install); }"
		+ " else { install(); }"
		+ " })();"

	/// the served probe behavior asset: the evicted save/open module beside the
	/// page, never in the shipped sheet or the main assets.
	static let probeBehaviorAsset = WebUIAsset(
		path: "/__assets/probe-media.js",
		text: probeBehaviorScript,
		contentType: "text/javascript",
		cacheSeconds: 0
	)

	/// a closure as a responder: the probe's three page routes need nothing more.
	private struct ProbeResponder: Responder {
		let answer: @Sendable (HTTPRequest) async throws -> HTTPResponse
		func respond(to request: HTTPRequest) async throws -> HTTPResponse { try await answer(request) }
	}

	private struct MediaRootPath: StaticRoutePath { static let pattern: PathPattern = "/" }
	private struct MediaCSPPath: StaticRoutePath { static let pattern: PathPattern = "/csp" }
	private struct MediaStatsPath: StaticRoutePath { static let pattern: PathPattern = "/media/stats" }

	/// the probe's app: three page routes, the framework's chunked-upload family
	/// adopted as one route table, and the reaper that sweeps it.
	struct MediaProbeApp: WebApp {
		let port: Int
		let uploads: ChunkedUploadStore

		init() { self.init(port: MediaProbe.defaultPort) }

		init(port: Int) {
			self.port = port
			self.uploads = ChunkedUploadStore(
				config: ChunkedUploadConfig(
					chunkBytes: 64 * 1024,
					maxUploadBytes: 128 * 1024 * 1024,
					maxSessions: 4,
					idleSeconds: 600,
					directory: FileManager.default.temporaryDirectory
						.appendingPathComponent("webui-media-probe-\(UUID().uuidString)", isDirectory: true)
				)
			)
		}

		var configuration: WebUIServerConfig {
			WebUIServerConfig(port: port, assets: [
				WebUIAsset(
					path: MediaProbe.payloadPath,
					bytes: MediaProbe.payload,
					contentType: "application/octet-stream",
					cacheSeconds: 3600,
					immutable: false
				),
				MediaProbe.probeBehaviorAsset,
			])
		}

		var extraServices: [any Service] {
			[ChunkedUploadReaper(store: uploads, interval: .seconds(30))]
		}

		@WebSceneBuilder var body: [WebSceneItem] {
			WebSceneItem.responder(.get, MediaRootPath.self, ProbeResponder { _ in
				MediaProbe.mediaPage(framedOrigin: nil)
			})
			WebSceneItem.responder(.get, MediaCSPPath.self, ProbeResponder { request in
				MediaProbe.mediaPage(framedOrigin: request.query["origin"])
			})
			WebSceneItem.responder(.get, MediaStatsPath.self, ProbeResponder { _ in
				let stats = await uploads.stats()
				let json = "{\"sessions\":\(stats.sessions),\"bytes\":\(stats.bytesOnDisk),\"swept\":\(stats.swept),\"resumed\":\(stats.resumed)}"
				return HTTPResponse(
					headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
					body: .text(json)
				)
			})
			WebSceneItem.routes(ChunkedUploadRoutes.routes(uploads))
		}
	}

	static func run(port: Int) async throws {
		try await MediaProbeApp(port: port).run()
	}

	/// the probe page.
	///
	/// `framedOrigin` is the one thing that changes between the two csp fixtures:
	/// a page that declares it may frame that origin, and a page that does not
	/// keeps `default-src 'self'` for frames.
	static func mediaPage(framedOrigin: String?) -> HTTPResponse {
		var capabilities: Set<ClientBoot.CSPCapability> = []
		if let framedOrigin, !framedOrigin.isEmpty {
			capabilities.insert(.sandboxedExtensions(origins: [framedOrigin]))
		}
		let document = HTMLDocument(
			title: "media pipeline",
			body: { MediaPageBody(framedOrigin: framedOrigin) },
			headContent: HeadContent { HeadContent.script(src: MediaProbe.probeBehaviorAsset.url) },
			includeRuntime: true,
			contentSecurityPolicyCapabilities: capabilities
		)
		var headers: [String: String] = ["Cache-Control": "no-store"]
		// the same policy the meta carries, as a header: a host that wants the
		// directives a meta cannot express sends this, and the two cannot drift
		// because both come from one assembly.
		if let policy = document.resolvedContentSecurityPolicy() {
			headers["Content-Security-Policy"] = policy
		}
		return HTTPResponse(document.markup, headers: headers)
	}
}

/// the probe page body: the drop zone, the save button and the framed region.
struct MediaPageBody: View {
	let framedOrigin: String?

	/// no `data-upload-name-template`: a timestamped name mints a new
	/// destination on every attempt, and the store's resume identity is
	/// (name, total, digest) — a template would make every reconnect a fresh
	/// upload. the probe uploads the same name on purpose.
	var body: some View {
		let frameTarget = framedOrigin ?? "about:blank"
		return Element(.main, [.sheetClass(SheetClass.stack)]) {
			Heading("media pipeline", level: .h1)
			Element(.section, [
				.id(MediaRegion.drop),
				.testHook(MediaHook.drop),
				.behavior(name: "data-upload-into", value: ""),
				.custom(name: "data-upload-to", value: "/__upload"),
				.custom(name: "data-upload-chunk", value: "65536"),
				.aria([.label("upload")]),
			]) {
				Element(.p, []) { Text("drop a file here, or") }
				Element(.button, [
					.type("button"),
					.id(MediaRegion.open),
					.testHook(MediaHook.open),
					.behavior(name: "data-webui-open", value: ""),
					// the behavior reads this as a css selector, so it names the
					// drop zone's minted id rather than a readable one.
					.custom(name: "data-open-into", value: "#" + MediaRegion.drop.idToken),
				]) { Text("open a file") }
				VoidElement(.input, [
					.type("file"),
					.aria([.label("choose a file")]),
				])
			}
			Element(.button, [
				.type("button"),
				.id(MediaRegion.save),
				.testHook(MediaHook.save),
				.behavior(name: "data-webui-save", value: ""),
				.custom(name: "data-save-from", value: "/media/payload.bin"),
				.custom(name: "data-save-name", value: "payload.bin"),
			]) { Text("save") }
			ProbeIframe(id: MediaRegion.frame, src: frameTarget, title: "framed")
				.testHook(MediaHook.frame)
		}
	}
}
