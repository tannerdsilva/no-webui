import NIOCore
import WebUI
import WebUIDesignSystem
import WebUIWire

// MARK: - match

/// how one row of the asset table claims a request path.
enum AssetMatch: Sendable, Equatable {
	/// one exact path.
	case exact(String)
	/// a path prefix.
	case prefix(String)
	/// every path: a catch-all row. it yields nil for the paths it does not
	/// hold, so resolution falls through to the rows and the router below it.
	case any

	func claims(_ path: String) -> Bool {
		switch self {
		case .exact(let expected):
			return path == expected
		case .prefix(let head):
			return path.hasPrefix(head)
		case .any:
			return true
		}
	}
}

// MARK: - material

/// the bytes a row serves, with the identity a response needs to describe them.
///
/// the material owns the cache policy as well as the body. that is what turns a
/// route's policy into data a test can assert, instead of a header written
/// inline beside the bytes at the call site.
struct NegotiatedAsset: Sendable {
	let body: ByteBuffer
	let contentType: String
	let cacheControl: String
	/// the pre-compressed variant, when one was built for this asset.
	var gzip: ByteBuffer? = nil
	var brotli: ByteBuffer? = nil
	/// one strong validator per representation, never shared across encodings:
	/// a range over a compressed variant addresses compressed octets.
	var etag: String? = nil
	var etagGzip: String? = nil
	var etagBrotli: String? = nil
	/// whether this body is a cacheable entity. `false` for a body minted per
	/// response (the service worker's manifest, a dev-reload artifact): such a
	/// response must not advertise byte ranges it cannot serve.
	var ranges: Bool = true
}

// MARK: - context

/// what a dynamic row may read while resolving: the request path, and the
/// service-worker body — which cannot be baked into the table because it hashes
/// the bytes this server actually serves.
struct AssetRouteContext: Sendable {
	let path: String
	let shell: @Sendable () -> String
}

// MARK: - route

/// one row of the asset table: what it claims, and the material it yields.
struct AssetRoute: Sendable {
	let match: AssetMatch
	let payload: @Sendable (AssetRouteContext) -> NegotiatedAsset?

	/// a row whose material is fixed for the life of the process.
	static func embedded(_ match: AssetMatch, _ asset: NegotiatedAsset) -> AssetRoute {
		AssetRoute(match: match) { _ in asset }
	}

	/// a row whose body is fixed and whose identity is named piece by piece.
	static func embedded(
		_ match: AssetMatch,
		_ body: ByteBuffer,
		contentType: String,
		cacheControl: String,
		gzip: ByteBuffer? = nil,
		brotli: ByteBuffer? = nil,
		etag: String? = nil,
		etagGzip: String? = nil,
		etagBrotli: String? = nil
	) -> AssetRoute {
		embedded(
			match,
			NegotiatedAsset(
				body: body,
				contentType: contentType,
				cacheControl: cacheControl,
				gzip: gzip,
				brotli: brotli,
				etag: etag,
				etagGzip: etagGzip,
				etagBrotli: etagBrotli
			)
		)
	}
}

// MARK: - table

/// one resolved route and the bytes it answered with.
typealias AssetHit = (route: AssetRoute, asset: NegotiatedAsset)

/// the server's asset table: ordered, first claim wins.
struct AssetTable: Sendable {
	let routes: [AssetRoute]

	func resolve(_ context: AssetRouteContext) -> AssetHit? {
		for route in routes {
			guard route.match.claims(context.path) else { continue }
			if let asset = route.payload(context) { return (route, asset) }
		}
		return nil
	}
}

// MARK: - the framework's chain

extension AssetTable {
	static let javascriptType = "text/javascript; charset=utf-8"
	static let cssType = "text/css; charset=utf-8"
	static let wasmType = "application/wasm"

	/// the framework's asset chain, in the one order that is correct.
	///
	/// the host-asset catch-all is last, so a host file can never shadow the
	/// stylesheet, the engine or the shell. a rebuilt sheet is a new url, so the
	/// content-addressed rows are immutable for a year; the legacy stable path
	/// and the engine assets keep the short cache a rebuild should not outlive.
	static func framework(
		assetCacheSeconds: Int,
		themePath: String?,
		themeAsset: NegotiatedAsset?,
		hostAssets: [String: HostAsset],
		devIslandDirectory: String?,
		includeFrameworkIslands: Bool
	) -> AssetTable {
		let short = "public, max-age=\(assetCacheSeconds)"
		let immutable = "public, max-age=31536000, immutable"
		var routes: [AssetRoute] = [
			// legacy stable path (old pages / old cache) — short cache.
			.embedded(
				.exact("/__assets/css"),
				CachedAssets.css,
				contentType: cssType,
				cacheControl: short,
				gzip: CachedAssets.cssGzip,
				brotli: CachedAssets.cssBrotli,
				etag: CachedAssets.cssTag,
				etagGzip: CachedAssets.cssGzipTag,
				etagBrotli: CachedAssets.cssBrotliTag
			),
			// content-addressed sheet. the tag names a *sheet*, not just the full
			// one: the build emits one pruned shard per declared page scope, and a
			// page that declared its classes registered its own. an unknown tag
			// serves the full sheet, so a url minted before the pruned sheets
			// existed keeps working.
			AssetRoute(match: .prefix("/__assets/css.")) { context in
				let tag = String(context.path.dropFirst("/__assets/css.".count))
				guard let sheet = DesignSystemAssets.sheet(tag: tag) else {
					return NegotiatedAsset(
						body: CachedAssets.css,
						contentType: cssType,
						cacheControl: immutable,
						gzip: CachedAssets.cssGzip,
						brotli: CachedAssets.cssBrotli,
						etag: CachedAssets.cssTag,
						etagGzip: CachedAssets.cssGzipTag,
						etagBrotli: CachedAssets.cssBrotliTag
					)
				}
				let tags = CachedAssets.tags(for: sheet)
				return NegotiatedAsset(
					body: ByteBuffer(string: sheet.css),
					contentType: cssType,
					cacheControl: immutable,
					gzip: sheet.gzip.map { ByteBuffer(bytes: $0) },
					brotli: sheet.brotli.map { ByteBuffer(bytes: $0) },
					etag: tags.plain,
					etagGzip: tags.gzip,
					etagBrotli: tags.brotli
				)
			},
		]

		// the host's theme catalog. content-addressed, so immutable: a rebuilt
		// sheet is a different url and no cache invalidation is ever needed.
		if let themePath, let themeAsset {
			routes.append(.embedded(.exact(themePath), themeAsset))
		}

		routes.append(contentsOf: [
			// the canonical frozen kernel (WA-05): one buffer, the single engine
			// asset a page loads. the old flat `webui-engine.js` was deleted —
			// the `/ui/webui-engine.js` row below is a zero-duplication alias.
			.embedded(
				.exact("/ui/webui-kernel.js"),
				CachedAssets.kernel,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.kernelGzip,
				brotli: CachedAssets.kernelBrotli,
				etag: CachedAssets.kernelTag,
				etagGzip: CachedAssets.kernelGzipTag,
				etagBrotli: CachedAssets.kernelBrotliTag
			),
			// the compatibility alias (`ClientBoot.defaultEngineScriptURL`): same
			// cached buffer, same validators — never a second copy, never a
			// second budget row.
			.embedded(
				.exact("/ui/webui-engine.js"),
				CachedAssets.kernel,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.kernelGzip,
				brotli: CachedAssets.kernelBrotli,
				etag: CachedAssets.kernelTag,
				etagGzip: CachedAssets.kernelGzipTag,
				etagBrotli: CachedAssets.kernelBrotliTag
			),
			// the capability-miss anchor fallback: lazy-loaded only when the
			// browser lacks css anchor support. same cache policy as the kernel,
			// because the two are versioned together.
			.embedded(
				.exact("/ui/webui-anchor-fallback.js"),
				CachedAssets.anchorFallback,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.anchorFallbackGzip,
				brotli: CachedAssets.anchorFallbackBrotli,
				etag: CachedAssets.anchorFallbackTag,
				etagGzip: CachedAssets.anchorFallbackGzipTag,
				etagBrotli: CachedAssets.anchorFallbackBrotliTag
			),
			// the domain-agnostic surface shim: the graphics executor and the
			// generic input bridge. the engine routes `webui_gfx`/`webui_input`
			// to `window.WebUIABISurface`, so the policy matches the engine.
			.embedded(
				.exact("/ui/webui-abi-surface.js"),
				CachedAssets.surface,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.surfaceGzip,
				brotli: CachedAssets.surfaceBrotli,
				etag: CachedAssets.surfaceTag,
				etagGzip: CachedAssets.surfaceGzipTag,
				etagBrotli: CachedAssets.surfaceBrotliTag
			),
			// the leader-elected opaque transport: the leader holds the room's
			// web lock and owns the one `/ws` socket; followers relay through
			// `BroadcastChannel`. lazy-loaded by a runtime naming `.sync`.
			.embedded(
				.exact("/ui/webui-abi-link.js"),
				CachedAssets.link,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.linkGzip,
				brotli: CachedAssets.linkBrotli,
				etag: CachedAssets.linkTag,
				etagGzip: CachedAssets.linkGzipTag,
				etagBrotli: CachedAssets.linkBrotliTag
			),
			// the compute worker: the one lazy worker a `.worker` island posts to.
			// a same-origin static script so the CSP's worker-src stays 'self' (a
			// blob worker would need blob:).
			.embedded(
				.exact("/ui/webui-worker.js"),
				CachedAssets.worker,
				contentType: javascriptType,
				cacheControl: short,
				gzip: CachedAssets.workerGzip,
				brotli: CachedAssets.workerBrotli,
				etag: CachedAssets.workerTag,
				etagGzip: CachedAssets.workerGzipTag,
				etagBrotli: CachedAssets.workerBrotliTag
			),
			// the development hud: fetched only by an engine whose runtime config
			// sets `devHUD`. no-cache, because a rebuild must be visible on the
			// next reload and the file is never part of a production page.
			.embedded(
				.exact("/ui/webui-dev-hud.js"),
				CachedAssets.devHUD,
				contentType: javascriptType,
				cacheControl: "no-cache",
				gzip: CachedAssets.devHUDGzip,
				brotli: CachedAssets.devHUDBrotli,
				etag: CachedAssets.devHUDTag,
				etagGzip: CachedAssets.devHUDGzipTag,
				etagBrotli: CachedAssets.devHUDBrotliTag
			),
			// the service worker: the precache manifest is minted from the bytes
			// this server actually serves, so an install verifies every entry by
			// sha-256 before it caches it. the body is dynamic and must not be
			// cached by the browser — a cached worker never updates.
			AssetRoute(match: .exact("/ui/webui-shell.js")) { context in
				NegotiatedAsset(
					body: ByteBuffer(string: context.shell()),
					contentType: javascriptType,
					cacheControl: "no-cache",
					ranges: false
				)
			},
			// content-addressed client shard: the feature module bytes plus the
			// installer that hands them the engine host at boot. the tag is the
			// first 8 hex of SHA-256 over the shard bytes, so a url is immutable
			// for a year. an unknown tag yields nil and falls through to the
			// router's 404 — there is no fallback shard.
			AssetRoute(match: .prefix("/__assets/client.")) { context in
				let suffix = String(context.path.dropFirst("/__assets/client.".count))
				guard suffix.hasSuffix(".js") else { return nil }
				let tag = String(suffix.dropLast(3))
				guard !tag.isEmpty, let shard = ClientAssets.shard(tag: tag) else { return nil }
				return NegotiatedAsset(
					body: ByteBuffer(bytes: Array(shard.js.utf8)),
					contentType: javascriptType,
					cacheControl: immutable
				)
			},
			// a rebuilt island artifact from `dev watch --islands`: served ahead
			// of the embedded table so a reload picks up the bytes the rebuild just
			// wrote, and `no-store` because the next rebuild replaces them under the
			// same URL. a production config sets no directory, so the row yields
			// nothing and a production island url resolves exactly as before.
			AssetRoute(match: .prefix("/__assets/")) { context in
				guard let devIslandDirectory,
					let artifact = DevIslandDirectory.artifact(directory: devIslandDirectory, path: context.path)
				else { return nil }
				return NegotiatedAsset(
					body: ByteBuffer(bytes: artifact),
					contentType: wasmType,
					cacheControl: "no-store",
					ranges: false
				)
			},
			// host asset: vendor css/js, fonts, app scripts. the framework rows
			// above win, so a host asset can never shadow the stylesheet, the
			// engine or the shell. a host that shipped a pre-compressed variant
			// gets the same negotiation the framework's own assets use.
			AssetRoute(match: .any) { context in
				guard let asset = hostAssets[context.path] else { return nil }
				return NegotiatedAsset(
					body: asset.body,
					contentType: asset.contentType,
					cacheControl: asset.cacheControl,
					gzip: asset.gzip,
					etag: asset.etag,
					etagGzip: asset.etagGzip
				)
			},
		])

		// the framework's vended islands (`FrameworkIslands`, the checked-in
		// `designer/assets/islands/` table, embedded at host build time with no wasm
		// sdk). first-match-wins and appended *after* the host-asset row, so a host
		// asset registered for the same path wins; the vended copy answers when the
		// host registered nothing. the hashed path is immutable for a year, the alias
		// is `no-store` — same bytes, both lazily materialized on first request.
		if includeFrameworkIslands {
			for island in FrameworkIslands.all {
				routes.append(AssetRoute(match: .exact(island.hashedPath)) { _ in
					CachedAssets.frameworkIsland(island).hashed
				})
				routes.append(AssetRoute(match: .exact(island.aliasPath)) { _ in
					CachedAssets.frameworkIsland(island).alias
				})
			}
		}

		return AssetTable(routes: routes)
	}
}

// MARK: - host assets

/// a host-supplied asset, encoded once when the server is built.
struct HostAsset: Sendable {
	let body: ByteBuffer
	/// the host's pre-compressed variant, when it shipped one.
	let gzip: ByteBuffer?
	let contentType: String
	let cacheControl: String
	/// one strong validator per representation, computed when the config is
	/// encoded rather than per request (see `entityTag`).
	let etag: String
	let etagGzip: String?
}
