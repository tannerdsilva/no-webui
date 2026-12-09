import Foundation
import NIOHTTP1
import WebUI
import WebUIBlocks
import WebUIServer
import WebUIWire

// MARK: - the smoke host's routes and assets
//
// everything the hand-rolled NIO host used to answer by hand is now a row in
// this table plus a `WebUIServerAsset`; `WebUIServer` owns the render, the
// framework assets, `/ws`, dispatch, ping/pong, idle reaping and the cap.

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

// MARK: - the upload contract route

/// the byte budget the contract route pins. small on purpose: the probe's
/// limit case is one file over it, and the framework's own counted refusal —
/// 413 plus the server's text — is what answers, so this route never
/// re-implements a limit of its own (plan §22.3: limits stay server-owned).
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
func uploadContract(
	head: UploadHead,
	body: consuming UploadBody
) async throws -> HTTPResponse {
	// the browser owns `Origin` on a same-origin POST; the engine never sets
	// it. when it is present it must name this host, so a cross-origin page
	// cannot drive the route.
	if let origin = head.headers.first(name: "Origin"), !origin.isEmpty {
		let host = head.headers.first(name: "Host") ?? ""
		let stripped = origin.hasPrefix("https://") ? String(origin.dropFirst("https://".count))
			: origin.hasPrefix("http://") ? String(origin.dropFirst("http://".count)) : origin
		guard stripped == host else {
			return uploadContractJSON(
				["ok": .bool(false), "error": .string("cross-origin upload refused")],
				status: HTTPStatus(403)
			)
		}
	}
	let name = head.headers.first(name: "X-Upload-Name") ?? ""
	guard !name.isEmpty else {
		return uploadContractJSON(
			["ok": .bool(false), "error": .string("missing X-Upload-Name header")],
			status: HTTPStatus(400)
		)
	}
	let path = head.headers.first(name: "X-Upload-Path") ?? ""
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
	var received = 0
	for try await chunk in body { received += chunk.count }
	return uploadContractJSON([
		"ok": .bool(true),
		"path": .string(path),
		"name": .string(name),
		"bytes": .number(Double(received)),
	])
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
func smokeAssets() -> [WebUIServerAsset] {
	var assets: [WebUIServerAsset] = [
		.bytes(
			"/ui/probe.css", ProbeAsset.body,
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

// MARK: - the request table

/// the app's scene table, plus the one seam `WebSceneItem` does not express
/// yet: the gate's per-response identity header.
///
/// every page and the upload POST are ``WebSceneItem`` rows — the pages render
/// through their own `WebPage`/`SceneStatefulPage` doors and the framework's
/// per-session stateful host.
/// the two root routes are wrapped so `GET /` and its historic alias answer
/// with `X-WebUI-Smoke-Nonce`: the gates' readiness probes read that header to
/// prove the responding server is their own child, and a scene responder has no
/// door for response headers (see `main.swift`).
func smokeRouter(plan: WebAppPlan) -> Router {
	let page = IdentityHeaderResponder(inner: plan.router)
	return Router {
		Route(method: .get, pattern: "/", responder: page)
		Route(method: .get, pattern: "/index.html", responder: page)
		// the blocks preview is still a string page (WebUIBlocks owns its own
		// document builders), so its two routes stay ordinary responders.
		Route.get("/blocks") { _ in
			HTTPResponse(headers: smokeHeaders(), body: .html(UnsafeMarkup.trusted(blocksPage("/blocks"))))
		}
		Route.get("/blocks/*name") { request in
			HTTPResponse(
				headers: smokeHeaders(),
				body: .html(UnsafeMarkup.trusted(blocksPage("/blocks/" + (request.params["name"] ?? ""))))
			)
		}
		// the engine's XHR transport posts here: a streamed body, a JSON
		// answer, and the two headers that name the destination and the file.
		// it stays an ordinary upload route because `WebSceneItem.upload` pins
		// the route's byte budget to `configuration.maxBodyBytes`; this route's
		// 64 KiB refusal is the contract the browser gate measures, and the
		// native `/upload` POST must keep the server's larger default.
		Route.upload("/upload/contract", limit: uploadContractLimit, handler: uploadContract)
		plan.router.routes
	}
}

/// answers the wrapped router's response with the gate's identity header added.
///
/// `package` routers answer a page render as a typed ``HTTPResponse``; this is
/// the one adapter that folds `X-WebUI-Smoke-Nonce` into it. the inner router
/// is the app's own scene table, so the page still renders through its
/// `SceneStatefulPage` host and the request's render session.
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
