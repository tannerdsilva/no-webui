import Foundation
import NIOHTTP1
import WebUI
import WebUIBlocks
import WebUIServer
import WebUIWire

// MARK: - the smoke host's routes and assets
//
// every route this process serves is a `WebSceneItem`: the two root aliases
// answer their nonce through a responder, the fixture pages render through
// their own scene doors, and the upload contract is a responder that owns its
// 64 KiB budget. `WebUIServer` still owns the render, the framework assets,
// `/ws`, dispatch, ping/pong, idle reaping and the cap.

/// the gate's identity, when a gate spawned this process: every response
/// carries it so a gate can never mistake a stale/foreign process for its own
/// child (the readiness probe checks it before running any check).
let smokeNonce = ProcessInfo.processInfo.environment["WEBUI_SMOKE_NONCE"]

func smokeHeaders() -> [String: String] {
	guard let smokeNonce else { return [:] }
	return ["X-WebUI-Smoke-Nonce": smokeNonce]
}

// MARK: - responders

/// the real multipart POST the page's form submits natively: echo the exact
/// uploaded bytes back, with the headers the fullstack gate compares.
struct UploadResponder: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		guard case .multipart(let form) = request.body, let file = form.file("file") else {
			return HTTPResponse(
				status: HTTPStatus(400),
				headers: smokeHeaders(),
				body: .text("no file part under 'file'")
			)
		}
		var headers = smokeHeaders()
		headers["X-Upload-Field"] = file.field
		headers["X-Upload-Name"] = file.filename
		headers["X-Upload-Type"] = file.contentType
		headers["X-Upload-Caption"] = form.values.string("caption") ?? ""
		headers["X-Upload-Bytes"] = "\(file.size)"
		headers["X-Upload-Sha256"] = SHA256.hex(file.bytes)
		return HTTPResponse(headers: headers, body: .bytes(file.bytes, contentType: file.contentType))
	}
}

/// the blocks surface, served by this same preview process: `/blocks` is the
/// index, `/blocks/<name>` one standalone scaffold.
func blocksPage(_ path: String) -> String {
	let name = String(path.dropFirst("/blocks".count))
		.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
	if name.isEmpty { return WebUIBlocks.indexPage(dir: smokeDir) }
	if let block = Block(rawValue: name) { return WebUIBlocks.page(for: block, dir: smokeDir) }
	return "<!DOCTYPE html><html><body><h1>unknown block</h1>"
		+ "<p><a href=\"/blocks\">all blocks</a></p></body></html>"
}

/// the blocks preview scenes: the index and one block per name.
struct BlocksResponder: Responder {
	/// whether this scene answers the index (the wildcard scene names one).
	let isIndex: Bool

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		// the wildcard capture, not `request.path`: the pattern has already
		// decoded the segment, so an encoded name reaches `Block` spelled the
		// way the index links it.
		let path = isIndex ? "/blocks" : "/blocks/" + (request.params["name"] ?? "")
		return HTTPResponse(
			headers: smokeHeaders(),
			body: .html(UnsafeMarkup.trusted(blocksPage(path)))
		)
	}
}

// MARK: - the upload contract route

/// the byte budget the contract route pins. small on purpose: the probe's
/// limit case is one file over it, and it is the route's own number — never
/// `WebUIServerConfig.maxBodyBytes`, which stays the server's 1 MiB default
/// for the native `/upload` POST beside it.
let uploadContractLimit = 65_536

/// one json answer for `/upload/contract`: the shape `Documentation/UPLOAD.md`
/// fixes is `{ok, path, name, bytes}` or `{ok, error}`, serialized through the
/// framework's own `JSONValue` so a header value can never break the document.
func uploadContractJSON(_ fields: [String: JSONValue], status: HTTPStatus = .ok) -> HTTPResponse {
	HTTPResponse(
		status: status,
		headers: smokeHeaders(),
		body: .bytes(
			Array(JSONValue.object(fields).serialize().utf8),
			contentType: "application/json"
		)
	)
}

/// the contract route's handler: take `X-Upload-Path` as the composed relative
/// file path the engine sent (`<directory>/<name>`), refuse anything that is
/// not that shape, and echo what arrived. the route never re-composes the path
/// from the destination and the name — a route that did would hide a broken
/// engine behind its own arithmetic, which is how this probe passed before the
/// 2.11.0 wire change.
///
/// the route was a streaming `Route.upload`; it is a `WebSceneItem.responder`
/// now, because a scene is the only route door a `WebApp` has and `.upload`
/// pins a route's budget to `configuration.maxBodyBytes`. the budget here is
/// the route's own 64 KiB, counted from the bytes it was handed — the server's
/// larger default bounds what this route can ever see, and the gate's
/// over-sized file is refused below it.
struct UploadContractResponder: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		// the browser owns `Origin` on a same-origin POST; the engine never sets
		// it. when it is present it must name this host, so a cross-origin page
		// cannot drive the route.
		if let origin = request.headers.first(name: "Origin"), !origin.isEmpty {
			let host = request.headers.first(name: "Host") ?? ""
			let stripped = origin.hasPrefix("https://") ? String(origin.dropFirst("https://".count))
				: origin.hasPrefix("http://") ? String(origin.dropFirst("http://".count)) : origin
			guard stripped == host else {
				return uploadContractJSON(
					["ok": .bool(false), "error": .string("cross-origin upload refused")],
					status: HTTPStatus(403)
				)
			}
		}
		let name = request.headers.first(name: "X-Upload-Name") ?? ""
		guard !name.isEmpty else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("missing X-Upload-Name header")],
				status: HTTPStatus(400)
			)
		}
		let path = request.headers.first(name: "X-Upload-Path") ?? ""
		guard !path.isEmpty else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("missing X-Upload-Path header")],
				status: HTTPStatus(400)
			)
		}
		guard !path.hasPrefix("folder:") else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("X-Upload-Path must be a relative file path, not a destination")],
				status: HTTPStatus(400)
			)
		}
		guard path == name || path.hasSuffix("/" + name) else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("X-Upload-Path must name the file it carries")],
				status: HTTPStatus(400)
			)
		}
		guard case .bytes(let received) = request.body else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("the contract route takes a raw file body")],
				status: HTTPStatus(400)
			)
		}
		guard received.count <= uploadContractLimit else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("413 — request body too large: /upload/contract is \(uploadContractLimit) bytes; received \(received.count)")],
				status: HTTPStatus(413)
			)
		}
		return uploadContractJSON([
			"ok": .bool(true),
			"path": .string(path),
			"name": .string(name),
			"bytes": .number(Double(received.count)),
		])
	}
}

// MARK: - assets

/// the host assets: the embed plugin's dogfood plus the prebuilt capability islands.
///
/// the islands come from `WebUIIslandAssets` — the table the embed plugin generates from
/// `.build/wasm-islands/IslandsManifest.json` — not from a hand-registered route, so the
/// smoke page serves through the same table a consumer's host mounts. each island answers
/// twice: `/__assets/webui-<name>.<sha8>.wasm` (immutable, the url the engine fetches) and
/// `/__assets/webui-<name>.wasm` (`no-store`, the alias an older page asks for). a build
/// with no cross-built island embeds an empty table, registers nothing, and the request is
/// the router's 404 — the documented degrade path.
func smokeAssets() -> [WebUIAsset] {
	var assets: [WebUIAsset] = [
		WebUIAsset(
			path: "/ui/probe.css", bytes: ProbeAsset.body,
			contentType: ProbeAsset.contentType, cacheSeconds: 31536000, immutable: true
		),
	]
	for island in WebUIIslandAssets.islands {
		assets.append(island.hashed)
		assets.append(island.alias)
	}
	return assets
}

// MARK: - routes

/// one typed path per destination: the pattern is spelled once, and the same
/// value is what a link's href derives from.
struct SmokeRootPath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct SmokeIndexPath: StaticRoutePath { static let pattern: PathPattern = "/index.html" }
struct BehaviourPath: StaticRoutePath { static let pattern: PathPattern = "/behaviour" }
struct ResiduePath: StaticRoutePath { static let pattern: PathPattern = "/residue" }
struct UploadPath: StaticRoutePath { static let pattern: PathPattern = "/upload" }
struct BlocksPath: StaticRoutePath { static let pattern: PathPattern = "/blocks" }
struct BlockNamePath: StaticRoutePath { static let pattern: PathPattern = "/blocks/*name" }
struct UploadContractPath: StaticRoutePath { static let pattern: PathPattern = "/upload/contract" }

// MARK: - the page table

/// the two root aliases, as a scene table of their own.
///
/// a `.stateful` scene is the only door to the framework's per-session render
/// loop, and a scene *is* the route — so `GET /` and `/index.html` cannot be
/// both a stateful scene and a responder carrying the gate's identity header.
/// the header wins (all three gates fail readiness without it), and the pages
/// render through this table: the plan `WebApp` builds for it is the same
/// construction the stateful scene would have made, so the render loop, the
/// shared store and the render token are unchanged.
struct SmokePageScenes: WebApp {
	init() {}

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
	}

	/// the route table a responder scene delegates to.
	static func router() -> Router {
		Self.plan(
			app: Self(),
			buildStamp: BuildStamp.mint(),
			roomStorageRoot: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
				.appendingPathComponent(".webui-rooms", isDirectory: true)
		).router
	}
}

/// answers the wrapped router's response with the gate's identity header added.
///
/// the inner router is the page table above: the page still renders through its
/// `SceneStatefulPage` host and the request's render session, and this adapter
/// is the one thing a scene cannot express on its own — a response header on a
/// rendered document.
struct IdentityHeaderResponder: Responder {
	let inner: Router

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		var response = try await inner.respond(to: request)
		for (name, value) in smokeHeaders() {
			response.headers[name] = value
		}
		return response
	}
}
