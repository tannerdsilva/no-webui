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

	static func run(port: Int) async throws {
		let uploads = ChunkedUploadStore(
			config: ChunkedUploadConfig(
				chunkBytes: 64 * 1024,
				maxUploadBytes: 128 * 1024 * 1024,
				maxSessions: 4,
				idleSeconds: 600,
				directory: FileManager.default.temporaryDirectory
					.appendingPathComponent("webui-media-probe-\(UUID().uuidString)", isDirectory: true)
			)
		)

		let router = Router {
			Route.get("/") { _ in mediaPage(framedOrigin: nil) }
			Route.get("/csp") { request in
				mediaPage(framedOrigin: request.query["origin"])
			}
			Route.get("/media/stats") { _ in
				let stats = await uploads.stats()
				let json = "{\"sessions\":\(stats.sessions),\"bytes\":\(stats.bytesOnDisk),\"swept\":\(stats.swept),\"resumed\":\(stats.resumed)}"
				return HTTPResponse(
					headers: ["Content-Type": "application/json", "Cache-Control": "no-store"],
					body: .text(json)
				)
			}
			ChunkedUploadRoutes.routes(uploads)
		}

		let assets: [WebUIServerAsset] = [
			WebUIServerAsset.bytes(
				payloadPath,
				payload,
				contentType: "application/octet-stream",
				cacheSeconds: 3600,
				immutable: false
			),
		]

		let server = WebUIServer(
			router: router,
			config: WebUIServerConfig(port: port, assets: assets)
		)
		let group = ServiceGroup(
			services: [
				WebUIServerService(server: server),
				ChunkedUploadReaper(store: uploads, interval: .seconds(30)),
			],
			gracefulShutdownSignals: [.sigterm, .sigint]
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this.
		}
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
		let frameTarget = framedOrigin ?? "about:blank"
		// no `data-upload-name-template`: a timestamped name mints a new
		// destination on every attempt, and the store's resume identity is
		// (name, total, digest) — a template would make every reconnect a fresh
		// upload. the probe uploads the same name on purpose.
		let body = """
		<main class="stack">
		  <h1>media pipeline</h1>
		  <section id="drop" data-upload-into data-upload-to="/__upload" data-upload-chunk="65536"
		           aria-label="upload">
		    <p>drop a file here, or</p>
		    <button type="button" id="open" data-webui-open data-open-into="#drop">open a file</button>
		    <input type="file" aria-label="choose a file">
		  </section>
		  <button type="button" id="save" data-webui-save data-save-from="/media/payload.bin"
		          data-save-name="payload.bin">save</button>
		  <iframe id="frame" src="\(htmlEscaped(frameTarget))" title="framed"></iframe>
		</main>
		"""
		let document = HTMLDocument(
			title: "media pipeline",
			body: UnsafeMarkup.trusted(body),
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

	private static func htmlEscaped(_ text: String) -> String {
		var out = ""
		for character in text {
			switch character {
			case "&": out += "&amp;"
			case "<": out += "&lt;"
			case ">": out += "&gt;"
			case "\"": out += "&quot;"
			case "'": out += "&#39;"
			default: out.append(character)
			}
		}
		return out
	}
}
