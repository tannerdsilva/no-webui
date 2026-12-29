
import Foundation

// MARK: - the islands manifest
//
// `.build/wasm-islands/IslandsManifest.json` is the build record `plugin wasm-island`
// leaves behind: one entry per prebuilt capability island — and, since schema 2, one per
// prebuilt app bundle — naming the artifact, its sha-256, its gzip twin and the export
// set it was gated on. the host build consumes that record instead of cross-building
// anything — this file reads it, verifies every byte against the digests it declares,
// and emits the table a host mounts.
//
// schema 1 (islands only) and schema 2 (`bundles` beside `islands`) are both read; a
// newer schema is refused by number rather than half-read. one name owns one route
// across `islands ∪ every bundle's members` — the reader refuses a collision even when
// a hand-written manifest carries both, while the plugin's manifest *writer* shadows a
// standalone entry whose name a bundle member owns (the bundle member wins the name and
// the route). the emitter keeps one `WebUIIslandAssets.islands` row per capability
// name: a bundle member row shares the bundle's asset, answers at the bundle's alias
// and maps to the bundle's hashed route in `urls`; `all` lists each artifact's
// hashed+alias pair once, however many member rows share it.
//
// a *missing* manifest is not an error here: a fresh clone has not cross-built an island
// yet and must still build (the plugin then embeds an empty table). the release gate is
// `WEBUI_REQUIRE_ISLANDS=1`, which the embed plugin enforces at plan time — it can fail a
// build; an emitter can only emit.

/// one `plugin wasm-island` build record, exactly as the manifest declares it.
public struct IslandsManifest: Sendable {

	/// one prebuilt island.
	public struct Island: Sendable {
		/// the capability name the page mounts (`chart`, `validate`, `width-probe`).
		public let name: String
		/// the swift product the artifact was built from.
		public let product: String
		/// the artifact path, package-relative.
		public let artifact: String
		/// the artifact's size in bytes.
		public let bytes: Int
		/// lowercase hex sha-256 of the artifact.
		public let sha256: String
		/// the gzip twin's path, package-relative.
		public let gzip: String
		/// the gzip twin's size in bytes.
		public let gzipBytes: Int
		/// lowercase hex sha-256 of the gzip twin.
		public let gzipSha256: String
		/// the export surface the plugin gated the artifact on.
		public let exports: [String]
		/// the swift sdk the artifact was built with.
		public let sdk: String
		/// whether custom sections were stripped.
		public let stripped: Bool
	}

	/// one prebuilt bundle: a single artifact carrying several capability members.
	public struct Bundle: Sendable {
		/// the bundle name the manifest records (`smoke`, derived from the product name).
		public let name: String
		/// the swift product the artifact was built from.
		public let product: String
		/// the artifact path, package-relative.
		public let artifact: String
		/// the artifact's size in bytes.
		public let bytes: Int
		/// lowercase hex sha-256 of the artifact.
		public let sha256: String
		/// the gzip twin's path, package-relative.
		public let gzip: String
		/// the gzip twin's size in bytes.
		public let gzipBytes: Int
		/// lowercase hex sha-256 of the gzip twin.
		public let gzipSha256: String
		/// the export surface the plugin gated the artifact on.
		public let exports: [String]
		/// the swift sdk the artifact was built with.
		public let sdk: String
		/// whether custom sections were stripped.
		public let stripped: Bool
		/// the capability names the artifact carries, as the plugin recorded them.
		public let members: [String]
	}

	/// the manifest's schema version.
	public let schema: Int
	/// the sdk every entry was built with.
	public let sdk: String
	/// the entries, in manifest order.
	public let islands: [Island]
	/// the prebuilt bundles, in manifest order (empty for a schema-1 manifest).
	public let bundles: [Bundle]

	/// the newest schema this reader understands. a newer one is refused *by number* rather
	/// than half-read — a field this build does not know could be the one that matters.
	public static let supportedSchema = 2

	/// the oldest schema this reader still accepts: schema 1 (islands only, no `bundles`
	/// key), kept so a checkout that has not re-run `plugin wasm-island --all` still builds.
	static let minimumSchema = 1

	/// the schema-1 root keys — a `bundles` key is refused on schema 1 rather than read.
	static let rootKeys: Set<String> = ["schema", "sdk", "islands"]
	/// the schema-2 root keys: the schema-1 set plus the bundle list.
	static let bundleRootKeys: Set<String> = ["schema", "sdk", "islands", "bundles"]
	static let islandKeys: Set<String> = [
		"name", "product", "artifact", "bytes", "sha256", "gzip", "gzipBytes",
		"gzipSha256", "exports", "sdk", "stripped",
	]
	static let bundleKeys: Set<String> = [
		"name", "product", "artifact", "bytes", "sha256", "gzip", "gzipBytes",
		"gzipSha256", "exports", "sdk", "stripped", "members",
	]

	/// read and validate a manifest. every structural problem fails naming what is wrong:
	/// a silently skipped entry would ship a page whose island 404s.
	public static func load(from url: URL) throws -> IslandsManifest {
		guard let data = FileManager.default.contents(atPath: url.path) else {
			throw WebUIIslandsError.missingManifest(url.path)
		}
		guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
			throw WebUIIslandsError.malformed("\(url.path) is not a json object")
		}
		guard let schema = root["schema"] as? Int else {
			throw WebUIIslandsError.malformed("'schema' is required")
		}
		guard schema >= minimumSchema, schema <= supportedSchema else {
			throw WebUIIslandsError.unsupportedSchema(schema)
		}
		try rejectUnknown(root, allowed: schema >= 2 ? bundleRootKeys : rootKeys, context: "islands manifest")
		guard let rawIslands = root["islands"] as? [[String: Any]] else {
			throw WebUIIslandsError.malformed("'islands' must be an array of entries")
		}
		var islands: [Island] = []
		for raw in rawIslands {
			islands.append(try island(from: raw))
		}
		var bundles: [Bundle] = []
		if schema >= 2 {
			guard let rawBundles = root["bundles"] as? [[String: Any]] else {
				throw WebUIIslandsError.malformed("schema \(schema) requires 'bundles' to be an array of entries")
			}
			for raw in rawBundles {
				bundles.append(try bundle(from: raw))
			}
		}
		// one name owns one route — across the standalone islands *and* every bundle
		// member. a duplicate would silently mount one capability's bytes at another's
		// url — the exact class of mistake an embedded table must not make.
		var owner: [String: String] = [:]
		for island in islands {
			if let previous = owner[island.name] {
				throw WebUIIslandsError.malformed(
					"island name '\(island.name)' repeats — every name owns one route (already declared by \(previous))"
				)
			}
			owner[island.name] = "island \(island.name)"
		}
		var bundleNames: Set<String> = []
		for bundle in bundles {
			let bundleOwner = "bundle \(bundle.name)"
			// a bundle's own alias route is `/__assets/webui-<name>.wasm`, the same
			// namespace an island name answers in: register the bundle name in the owner
			// map so a bundle cannot shadow an island's alias (or another bundle's). a
			// member that repeats its own bundle's name is the bundle itself, allowed.
			guard bundleNames.insert(bundle.name).inserted else {
				throw WebUIIslandsError.malformed(
					"bundle name '\(bundle.name)' repeats — every name owns one route"
				)
			}
			if let previous = owner[bundle.name], previous != bundleOwner {
				throw WebUIIslandsError.malformed(
					"bundle name '\(bundle.name)' repeats an island name — every name owns one route (already declared by \(previous))"
				)
			}
			owner[bundle.name] = bundleOwner
			for member in bundle.members {
				if let previous = owner[member], previous != bundleOwner {
					throw WebUIIslandsError.malformed(
						"bundle member '\(member)' in bundle \(bundle.name) repeats a name — every name owns one route (already declared by \(previous))"
					)
				}
				owner[member] = bundleOwner
			}
		}
		return IslandsManifest(
			schema: schema,
			sdk: (root["sdk"] as? String) ?? "",
			islands: islands,
			bundles: bundles
		)
	}

	static func island(from raw: [String: Any]) throws -> Island {
		// the name first: every later failure can then name the island.
		guard let name = raw["name"] as? String, !name.isEmpty else {
			throw WebUIIslandsError.malformed("an entry has no 'name'")
		}
		try rejectUnknown(raw, allowed: islandKeys, context: "island \(name)")
		func required<T>(_ key: String, as _: T.Type = T.self) throws -> T {
			guard let value = raw[key] as? T else {
				throw WebUIIslandsError.malformed("island \(name): '\(key)' is required")
			}
			return value
		}
		return Island(
			name: name,
			product: try required("product"),
			artifact: try required("artifact"),
			bytes: try required("bytes"),
			sha256: try required("sha256"),
			gzip: try required("gzip"),
			gzipBytes: try required("gzipBytes"),
			gzipSha256: try required("gzipSha256"),
			exports: (raw["exports"] as? [String]) ?? [],
			sdk: try required("sdk"),
			stripped: (raw["stripped"] as? Bool) ?? true
		)
	}

	static func bundle(from raw: [String: Any]) throws -> Bundle {
		// the name first: every later failure can then name the bundle.
		guard let name = raw["name"] as? String, !name.isEmpty else {
			throw WebUIIslandsError.malformed("a bundle entry has no 'name'")
		}
		try rejectUnknown(raw, allowed: bundleKeys, context: "bundle \(name)")
		func required<T>(_ key: String, as _: T.Type = T.self) throws -> T {
			guard let value = raw[key] as? T else {
				throw WebUIIslandsError.malformed("bundle \(name): '\(key)' is required")
			}
			return value
		}
		// a bundle name becomes a route segment like an island name, and every member
		// name is one too — refuse a name the embedded table cannot address here rather
		// than at embed time.
		guard WebUIIslandAssetsBuilder.isRouteSegment(name) else {
			throw WebUIIslandsError.unsafeName(name)
		}
		let members: [String] = try required("members")
		var seen: Set<String> = []
		for member in members {
			guard !member.isEmpty else {
				throw WebUIIslandsError.malformed("bundle \(name): a member name is empty")
			}
			guard WebUIIslandAssetsBuilder.isRouteSegment(member) else {
				throw WebUIIslandsError.unsafeName(member)
			}
			guard seen.insert(member).inserted else {
				throw WebUIIslandsError.malformed("bundle \(name): member '\(member)' repeats — every name owns one route")
			}
		}
		return Bundle(
			name: name,
			product: try required("product"),
			artifact: try required("artifact"),
			bytes: try required("bytes"),
			sha256: try required("sha256"),
			gzip: try required("gzip"),
			gzipBytes: try required("gzipBytes"),
			gzipSha256: try required("gzipSha256"),
			exports: (raw["exports"] as? [String]) ?? [],
			sdk: try required("sdk"),
			stripped: (raw["stripped"] as? Bool) ?? true,
			members: members
		)
	}

	static func rejectUnknown(_ object: [String: Any], allowed: Set<String>, context: String) throws {
		for key in object.keys.sorted() where !allowed.contains(key) {
			throw WebUIIslandsError.malformed(
				"\(context): unknown key '\(key)' — allowed: \(allowed.sorted().joined(separator: ", "))"
			)
		}
	}
}

// MARK: - the emitter's refusal

/// a build-side refusal from the island embed. each case names the thing that is wrong
/// and, where a command fixes it, the command.
package enum WebUIIslandsError: Error, CustomStringConvertible {
	/// no manifest at `path`.
	case missingManifest(String)
	/// the manifest is not the declared shape.
	case malformed(String)
	/// the manifest's schema is not the one this reader knows.
	case unsupportedSchema(Int)
	/// an island name is not a legal route segment.
	case unsafeName(String)
	/// the manifest names an artifact that does not exist.
	case missingArtifact(island: String, path: String)
	/// a file's bytes disagree with the digest or the size the manifest declares.
	case mismatch(island: String, field: String, expected: String, measured: String)

	package var description: String {
		switch self {
		case .missingManifest(let path):
			return "islands manifest: no file at \(path) — run `swift package --disable-sandbox plugin wasm-island --all`"
		case .malformed(let message):
			return "islands manifest: \(message)"
		case .unsupportedSchema(let schema):
			return "islands manifest: schema \(schema) is not supported (this build reads schema \(IslandsManifest.supportedSchema)) — rebuild the islands with `swift package --disable-sandbox plugin wasm-island --all`"
		case .unsafeName(let name):
			return "islands manifest: island name '\(name)' is not a route segment (expected lowercase letters, digits and hyphens)"
		case .missingArtifact(let island, let path):
			// `island` carries the owner label the resolver built (`island chart` or
			// `bundle smoke`) so a bundle refusal names the bundle, not an island.
			return "islands manifest: \(island) names no artifact at \(path) — run `swift package --disable-sandbox plugin wasm-island --all`"
		case .mismatch(let island, let field, let expected, let measured):
			return "islands manifest: \(island): \(field) is \(measured), the manifest declares \(expected) — the artifact changed under the record; rebuild it with `swift package --disable-sandbox plugin wasm-island --all`"
		}
	}
}

// MARK: - the emitter

/// the table a host mounts: `WebUIIslandAssets`, generated from the manifest.
///
/// the two routes per island are the whole point of the type. the content-addressed path
/// (`/__assets/webui-<name>.<sha8>.wasm`) is immutable for a year; the alias
/// (`/__assets/webui-<name>.wasm`) carries the same bytes with `no-store`, so a page
/// rendered by an older build still resolves its wasm instead of 404ing.
///
/// a bundle member is a row like any other in `islands`: its `asset` is the bundle's
/// shared `WebUIAsset`, `hashedPath` the bundle's hashed route, and its `aliasPath` the
/// bundle's alias (an internal `aliasRouteName` names the bundle); `urls` maps the
/// member to the bundle's hashed route and `all` lists each artifact's hashed+alias pair
/// once. a manifest with `bundles: []` takes the legacy emission byte-for-byte.
package enum WebUIIslandAssetsBuilder {

	/// one island's place in the emitted table.
	package struct Emitted: Sendable {
		/// the capability name.
		package let name: String
		/// the content-addressed route.
		package let path: String
		/// the first 8 hex of the artifact's sha-256 — the route's address.
		package let sha8: String
		/// the raw artifact size, as embedded.
		package let bytes: Int
		/// the gzip twin's size, as embedded.
		package let gzipBytes: Int
	}

	/// one island resolved to the bytes that ship.
	struct Loaded {
		let name: String
		let sha8: String
		let bytes: [UInt8]
		let gzip: [UInt8]?
	}

	/// one bundle resolved to the bytes that ship plus the capability names it carries.
	struct ResolvedBundle {
		let asset: Loaded
		let members: [String]
	}

	/// the empty table. a host builds one when nothing has been cross-built yet — the type
	/// must exist for the host to compile, and it must mount nothing.
	package static func embedNone(to url: URL) throws {
		try write(source(islands: []), to: url)
	}

	/// resolve, verify and emit every island (and bundle member) the manifest names.
	@discardableResult
	package static func embed(
		manifest: IslandsManifest,
		packageRoot: URL,
		to url: URL
	) throws -> [Emitted] {
		var loaded: [Loaded] = []
		var receipts: [Emitted] = []
		for island in manifest.islands.sorted(by: { $0.name < $1.name }) {
			let entry = try resolve(island, packageRoot: packageRoot)
			loaded.append(entry)
			receipts.append(
				Emitted(
					name: entry.name,
					path: route(for: entry),
					sha8: entry.sha8,
					bytes: entry.bytes.count,
					gzipBytes: entry.gzip?.count ?? 0
				)
			)
		}
		var bundles: [ResolvedBundle] = []
		for bundle in manifest.bundles.sorted(by: { $0.name < $1.name }) {
			let entry = try resolve(bundle, packageRoot: packageRoot)
			bundles.append(entry)
			// one row per member: the member name owns the url, the row shares the
			// bundle's asset and the bundle's alias route.
			for member in entry.members {
				receipts.append(
					Emitted(
						name: member,
						path: route(for: entry.asset),
						sha8: entry.asset.sha8,
						bytes: entry.asset.bytes.count,
						gzipBytes: entry.asset.gzip?.count ?? 0
					)
				)
			}
		}
		try write(source(islands: loaded, bundles: bundles), to: url)
		return receipts
	}

	/// the route a content-addressed island answers at.
	static func route(for island: Loaded) -> String {
		"/__assets/webui-\(island.name).\(island.sha8).wasm"
	}

	// MARK: resolution

	/// read one island's bytes and hold them to the record: size *and* digest, both forms.
	/// an embed that ships bytes the digest does not describe would hand the browser a
	/// module at a url that lies about it.
	static func resolve(_ island: IslandsManifest.Island, packageRoot: URL) throws -> Loaded {
		guard isRouteSegment(island.name) else { throw WebUIIslandsError.unsafeName(island.name) }
		return try resolve(
			owner: "island \(island.name)",
			name: island.name,
			artifact: island.artifact,
			bytes: island.bytes,
			sha256: island.sha256,
			gzip: island.gzip,
			gzipBytes: island.gzipBytes,
			gzipSha256: island.gzipSha256,
			packageRoot: packageRoot
		)
	}

	/// read one bundle's bytes and hold them to the record with the same validation an
	/// island gets: route-segment name and members, hex digests, artifact+gzip size/sha.
	/// a refusal names the bundle, not an island.
	static func resolve(_ bundle: IslandsManifest.Bundle, packageRoot: URL) throws -> ResolvedBundle {
		guard isRouteSegment(bundle.name) else { throw WebUIIslandsError.unsafeName(bundle.name) }
		for member in bundle.members where !isRouteSegment(member) {
			throw WebUIIslandsError.unsafeName(member)
		}
		let loaded = try resolve(
			owner: "bundle \(bundle.name)",
			name: bundle.name,
			artifact: bundle.artifact,
			bytes: bundle.bytes,
			sha256: bundle.sha256,
			gzip: bundle.gzip,
			gzipBytes: bundle.gzipBytes,
			gzipSha256: bundle.gzipSha256,
			packageRoot: packageRoot
		)
		return ResolvedBundle(asset: loaded, members: bundle.members.sorted())
	}

	/// the shared artifact check: one record shape, one set of refusals.
	static func resolve(
		owner: String,
		name: String,
		artifact: String,
		bytes declaredBytes: Int,
		sha256: String,
		gzip gzipPath: String,
		gzipBytes declaredGzipBytes: Int,
		gzipSha256: String,
		packageRoot: URL
	) throws -> Loaded {
		guard isHexDigest(sha256), isHexDigest(gzipSha256) else {
			throw WebUIIslandsError.malformed(
				"\(owner): sha-256 fields must be 64 lowercase hex characters"
			)
		}
		let bytes = try read(artifact, owner: owner, packageRoot: packageRoot)
		guard bytes.count == declaredBytes else {
			throw WebUIIslandsError.mismatch(
				island: owner, field: "artifact size",
				expected: "\(declaredBytes) bytes", measured: "\(bytes.count) bytes"
			)
		}
		let measured = sha256Hex(bytes)
		guard measured == sha256 else {
			throw WebUIIslandsError.mismatch(
				island: owner, field: "artifact sha-256",
				expected: sha256, measured: measured
			)
		}
		let gzip = try read(gzipPath, owner: owner, packageRoot: packageRoot)
		guard gzip.count == declaredGzipBytes else {
			throw WebUIIslandsError.mismatch(
				island: owner, field: "gzip size",
				expected: "\(declaredGzipBytes) bytes", measured: "\(gzip.count) bytes"
			)
		}
		let measuredGzip = sha256Hex(gzip)
		guard measuredGzip == gzipSha256 else {
			throw WebUIIslandsError.mismatch(
				island: owner, field: "gzip sha-256",
				expected: gzipSha256, measured: measuredGzip
			)
		}
		// the digest is the address, so its first 8 characters are the route's.
		return Loaded(
			name: name,
			sha8: String(sha256.prefix(8)),
			bytes: bytes,
			gzip: gzip.isEmpty ? nil : gzip
		)
	}

	static func read(_ path: String, owner: String, packageRoot: URL) throws -> [UInt8] {
		let url = try resolve(path, against: packageRoot)
		guard let data = FileManager.default.contents(atPath: url.path) else {
			throw WebUIIslandsError.missingArtifact(island: owner, path: url.path)
		}
		return [UInt8](data)
	}

	/// the one directory an embedded artifact may come from: the cross-build's out dir
	/// (`plugin wasm-island` copies every artifact there). the budget plugin scans the
	/// same directory, so bytes embedded from anywhere else would be served unbudgeted.
	static let artifactDirectory = ".build/out/Products/Release-webassembly-wasm32"

	/// manifest paths are package-relative under ``artifactDirectory``. an absolute path,
	/// an empty/`.`/`..`/backslash component, or a path that resolves outside the out dir
	/// is refused: a hand-edited manifest must not embed (and serve) bytes the budget
	/// does not scan (WA-HR3 M3).
	static func resolve(_ path: String, against packageRoot: URL) throws -> URL {
		guard !path.isEmpty else {
			throw WebUIIslandsError.malformed("an artifact path is empty")
		}
		guard !path.hasPrefix("/") else {
			throw WebUIIslandsError.malformed("artifact path '\(path)' is absolute — manifest paths are package-relative")
		}
		for component in path.split(separator: "/", omittingEmptySubsequences: false) {
			guard !component.isEmpty, component != ".", component != "..", !component.contains("\\") else {
				throw WebUIIslandsError.malformed(
					"artifact path '\(path)' has an unsafe component '\(component)'"
				)
			}
		}
		let resolved = packageRoot.appendingPathComponent(path).standardizedFileURL
		let base = packageRoot.appendingPathComponent(artifactDirectory).standardizedFileURL
		guard resolved.path == base.path || resolved.path.hasPrefix(base.path + "/") else {
			throw WebUIIslandsError.malformed(
				"artifact path '\(path)' is not under \(artifactDirectory)/ — the embed reads only the cross-build out dir"
			)
		}
		return resolved
	}

	static func isRouteSegment(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		return name.allSatisfy { character in
			character.isLowercase || character.isNumber || character == "-"
		}
	}

	static func isHexDigest(_ digest: String) -> Bool {
		guard digest.count == 64 else { return false }
		return digest.allSatisfy { character in
			("0"..."9").contains(character) || ("a"..."f").contains(character)
		}
	}

	// MARK: emission

	/// the swift identifier one island's payload constants are named with:
	/// `width-probe` → `widthProbe`.
	static func identifier(_ name: String) -> String {
		let parts = name.split(separator: "-", omittingEmptySubsequences: true)
		guard let first = parts.first else { return "island" }
		var result = String(first)
		for part in parts.dropFirst() {
			result += part.prefix(1).uppercased() + part.dropFirst()
		}
		// a name may begin with a digit (a route segment allows it); an identifier may not.
		if let first = result.first, first.isNumber { result = "island" + result }
		return result
	}

	/// an escaped swift string literal. names are route segments and paths are fixed, so
	/// this only ever has to survive a quote — but generated code must not depend on that.
	static func literal(_ text: String) -> String {
		let escaped = text
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "\"", with: "\\\"")
		return "\"\(escaped)\""
	}

	static func source(islands: [Loaded]) -> String {
		var lines: [String] = []
		lines.append("// generated by WebUIBuild — do not edit.")
		lines.append("//")
		lines.append("// every prebuilt capability island, embedded from `.build/wasm-islands/IslandsManifest.json`.")
		lines.append("// `islands` carries both routes per island: the content-addressed path is immutable for a")
		lines.append("// year, the alias is `no-store` so a page rendered by an older build still resolves.")
		lines.append("// `all` and `urls` are the two views a host and a page need.")
		lines.append("")
		lines.append("import Foundation")
		lines.append("import WebUIServer")
		lines.append("")
		lines.append("public enum WebUIIslandAssets {")
		lines.append("\t/// one prebuilt island: its manifest name, its bytes, and both routes it answers.")
		lines.append("\tpublic struct Island: Sendable {")
		lines.append("\t\tpublic let name: String")
		lines.append("\t\tpublic let asset: WebUIAsset")
		lines.append("\t\t/// `/__assets/webui-<name>.<sha8>.wasm` — the content-addressed route.")
		lines.append("\t\tpublic var hashedPath: String { asset.path }")
		lines.append("\t\t/// `/__assets/webui-<name>.wasm` — the stable alias an older page asks for.")
		lines.append("\t\tpublic var aliasPath: String { \"/__assets/webui-\" + name + \".wasm\" }")
		lines.append("\t\t/// the immutable registration the hashed path answers with.")
		lines.append("\t\tpublic var hashed: WebUIAsset { asset.registration }")
		lines.append("\t\t/// the no-store registration the alias answers with — same bytes, never cached.")
		lines.append("\t\tpublic var alias: WebUIAsset {")
		lines.append("\t\t\tWebUIAsset(")
		lines.append("\t\t\t\tpath: aliasPath, bytes: asset.bytes,")
		lines.append("\t\t\t\tgzip: asset.gzip, contentType: asset.contentType")
		lines.append("\t\t\t)")
		lines.append("\t\t}")
		lines.append("\t}")
		lines.append("")
		lines.append("\tprivate static func decode(_ text: String) -> [UInt8] {")
		lines.append("\t\tguard !text.isEmpty, let data = Data(base64Encoded: text) else { return [] }")
		lines.append("\t\treturn [UInt8](data)")
		lines.append("\t}")
		lines.append("")
		lines.append("\tprivate static func decodeVariant(_ text: String) -> [UInt8]? {")
		lines.append("\t\tguard !text.isEmpty, let data = Data(base64Encoded: text) else { return nil }")
		lines.append("\t\treturn [UInt8](data)")
		lines.append("\t}")

		for island in islands {
			let name = identifier(island.name)
			lines.append("")
			lines.append("\t/// \(island.name): \(island.bytes.count) bytes, \(island.gzip?.count ?? 0) gz.")
			lines.append("\tprivate static let \(name)BytesBase64 = \(literal(Data(island.bytes).base64EncodedString()))")
			let gzipBase64 = island.gzip.map { Data($0).base64EncodedString() } ?? ""
			lines.append("\tprivate static let \(name)GzipBase64 = \(literal(gzipBase64))")
		}

		lines.append("")
		if islands.isEmpty {
			lines.append("\t/// no island has been cross-built for this checkout yet — `plugin wasm-island --all`")
			lines.append("\t/// fills this table. an empty table mounts nothing, which is the documented degrade path.")
			lines.append("\tpublic static let islands: [Island] = []")
			lines.append("")
			lines.append("\tpublic static let all: [WebUIAsset] = []")
			lines.append("")
			lines.append("\tpublic static let urls: [String: String] = [:]")
		} else {
			lines.append("\tpublic static let islands: [Island] = [")
			for island in islands {
				let name = identifier(island.name)
				lines.append("\t\tIsland(")
				lines.append("\t\t\tname: \(literal(island.name)),")
				lines.append("\t\t\tasset: WebUIAsset(")
				lines.append("\t\t\t\tpath: \(literal(route(for: island))),")
				lines.append("\t\t\t\tbytes: decode(\(name)BytesBase64),")
				lines.append("\t\t\t\tgzip: decodeVariant(\(name)GzipBase64),")
				lines.append("\t\t\t\tcontentType: \"application/wasm\"")
				lines.append("\t\t\t)")
				lines.append("\t\t),")
			}
			lines.append("\t]")
			lines.append("")
			lines.append("\tpublic static let all: [WebUIAsset] = islands.flatMap { [$0.hashed, $0.alias] }")
			lines.append("")
			lines.append("\t/// the map a page publishes as `RuntimeConfig.islandURLs`: name → hashed route.")
			lines.append("\tpublic static let urls: [String: String] = [")
			for island in islands {
				lines.append("\t\t\(literal(island.name)): \(literal(route(for: island))),")
			}
			lines.append("\t]")
		}
		lines.append("}")
		return lines.joined(separator: "\n") + "\n"
	}

	/// the identifier a bundle's payload constants are named with: `bundle` + the
	/// capitalized island identifier, so a bundle constant can never collide with a
	/// standalone island's payload constant (`smoke` → `bundleSmoke`).
	static func bundleIdentifier(_ name: String) -> String {
		let base = identifier(name)
		guard let first = base.first else { return "bundle" }
		return "bundle" + first.uppercased() + base.dropFirst()
	}

	/// the table when the manifest carries bundles. a bundle member row shares the
	/// bundle's `WebUIAsset` and aliases at the bundle's route; `all` lists each asset's
	/// hashed+alias pair once; `urls` maps every member to the bundle's hashed route.
	/// a manifest with no bundles takes the legacy emission above byte-for-byte.
	static func source(islands: [Loaded], bundles: [ResolvedBundle]) -> String {
		if bundles.isEmpty { return source(islands: islands) }
		var lines: [String] = []
		lines.append("// generated by WebUIBuild — do not edit.")
		lines.append("//")
		lines.append("// every prebuilt capability island and bundle, embedded from `.build/wasm-islands/IslandsManifest.json`.")
		lines.append("// `islands` carries one row per capability name: a bundle member row shares the bundle's")
		lines.append("// asset and answers at the bundle's alias. `all` lists every route once; `urls` is the")
		lines.append("// name → hashed route map a page publishes.")
		lines.append("")
		lines.append("import Foundation")
		lines.append("import WebUIServer")
		lines.append("")
		lines.append("public enum WebUIIslandAssets {")
		lines.append("\t/// one prebuilt island: its manifest name, its bytes, and both routes it answers.")
		lines.append("\t/// a bundle member shares the bundle's asset; `aliasRouteName` is the bundle name.")
		lines.append("\tpublic struct Island: Sendable {")
		lines.append("\t\tpublic let name: String")
		lines.append("\t\tpublic let asset: WebUIAsset")
		lines.append("\t\t/// the name the alias route is spelled with — the island's own name, or the")
		lines.append("\t\t/// bundle's name for a member row.")
		lines.append("\t\tlet aliasRouteName: String")
		lines.append("\t\t/// `/__assets/webui-<name>.<sha8>.wasm` — the content-addressed route.")
		lines.append("\t\tpublic var hashedPath: String { asset.path }")
		lines.append("\t\t/// `/__assets/webui-<route>.wasm` — the stable alias an older page asks for.")
		lines.append("\t\tpublic var aliasPath: String { \"/__assets/webui-\" + aliasRouteName + \".wasm\" }")
		lines.append("\t\t/// the immutable registration the hashed path answers with.")
		lines.append("\t\tpublic var hashed: WebUIAsset { asset.registration }")
		lines.append("\t\t/// the no-store registration the alias answers with — same bytes, never cached.")
		lines.append("\t\tpublic var alias: WebUIAsset {")
		lines.append("\t\t\tWebUIAsset(")
		lines.append("\t\t\t\tpath: aliasPath, bytes: asset.bytes,")
		lines.append("\t\t\t\tgzip: asset.gzip, contentType: asset.contentType")
		lines.append("\t\t\t)")
		lines.append("\t\t}")
		lines.append("\t}")
		lines.append("")
		lines.append("\tprivate static func decode(_ text: String) -> [UInt8] {")
		lines.append("\t\tguard !text.isEmpty, let data = Data(base64Encoded: text) else { return [] }")
		lines.append("\t\treturn [UInt8](data)")
		lines.append("\t}")
		lines.append("")
		lines.append("\tprivate static func decodeVariant(_ text: String) -> [UInt8]? {")
		lines.append("\t\tguard !text.isEmpty, let data = Data(base64Encoded: text) else { return nil }")
		lines.append("\t\treturn [UInt8](data)")
		lines.append("\t}")
		lines.append("")
		lines.append("\t/// the no-store alias registration for an asset at `routeName`.")
		lines.append("\tprivate static func aliasAsset(_ asset: WebUIAsset, routeName: String) -> WebUIAsset {")
		lines.append("\t\tWebUIAsset(")
		lines.append("\t\t\tpath: \"/__assets/webui-\" + routeName + \".wasm\",")
		lines.append("\t\t\tbytes: asset.bytes, gzip: asset.gzip, contentType: asset.contentType")
		lines.append("\t\t)")
		lines.append("\t}")

		func appendPayload(_ ident: String, label: String, loaded: Loaded) {
			lines.append("")
			lines.append("\t/// \(label): \(loaded.bytes.count) bytes, \(loaded.gzip?.count ?? 0) gz.")
			lines.append("\tprivate static let \(ident)BytesBase64 = \(literal(Data(loaded.bytes).base64EncodedString()))")
			let gzipBase64 = loaded.gzip.map { Data($0).base64EncodedString() } ?? ""
			lines.append("\tprivate static let \(ident)GzipBase64 = \(literal(gzipBase64))")
		}
		func appendAsset(_ ident: String, loaded: Loaded) {
			lines.append("\tprivate static let \(ident)Asset = WebUIAsset(")
			lines.append("\t\tpath: \(literal(route(for: loaded))),")
			lines.append("\t\tbytes: decode(\(ident)BytesBase64),")
			lines.append("\t\tgzip: decodeVariant(\(ident)GzipBase64),")
			lines.append("\t\tcontentType: \"application/wasm\"")
			lines.append("\t)")
		}

		for island in islands {
			let ident = identifier(island.name)
			appendPayload(ident, label: island.name, loaded: island)
			appendAsset(ident, loaded: island)
		}
		for bundle in bundles {
			let ident = bundleIdentifier(bundle.asset.name)
			appendPayload(ident, label: "bundle \(bundle.asset.name)", loaded: bundle.asset)
			appendAsset(ident, loaded: bundle.asset)
		}

		lines.append("")
		lines.append("\tpublic static let islands: [Island] = [")
		for island in islands {
			lines.append("\t\tIsland(")
			lines.append("\t\t\tname: \(literal(island.name)),")
			lines.append("\t\t\tasset: \(identifier(island.name))Asset,")
			lines.append("\t\t\taliasRouteName: \(literal(island.name))")
			lines.append("\t\t),")
		}
		for bundle in bundles {
			let ident = bundleIdentifier(bundle.asset.name)
			for member in bundle.members {
				lines.append("\t\tIsland(")
				lines.append("\t\t\tname: \(literal(member)),")
				lines.append("\t\t\tasset: \(ident)Asset,")
				lines.append("\t\t\taliasRouteName: \(literal(bundle.asset.name))")
				lines.append("\t\t),")
			}
		}
		lines.append("\t]")
		lines.append("")
		lines.append("\t/// the deduplicated asset list: each bundle's hashed+alias pair appears once,")
		lines.append("\t/// no matter how many member rows share the bundle asset.")
		lines.append("\tpublic static let all: [WebUIAsset] = [")
		for island in islands {
			let ident = identifier(island.name) + "Asset"
			lines.append("\t\t\(ident).registration,")
			lines.append("\t\taliasAsset(\(ident), routeName: \(literal(island.name))),")
		}
		for bundle in bundles {
			let ident = bundleIdentifier(bundle.asset.name) + "Asset"
			lines.append("\t\t\(ident).registration,")
			lines.append("\t\taliasAsset(\(ident), routeName: \(literal(bundle.asset.name))),")
		}
		lines.append("\t]")
		lines.append("")
		lines.append("\t/// the map a page publishes as `RuntimeConfig.islandURLs`: name → hashed route.")
		lines.append("\tpublic static let urls: [String: String] = [")
		for island in islands {
			lines.append("\t\t\(literal(island.name)): \(literal(route(for: island))),")
		}
		for bundle in bundles {
			let hashedRoute = route(for: bundle.asset)
			for member in bundle.members {
				lines.append("\t\t\(literal(member)): \(literal(hashedRoute)),")
			}
		}
		lines.append("\t]")
		lines.append("}")
		return lines.joined(separator: "\n") + "\n"
	}

	static func write(_ source: String, to url: URL) throws {
		try FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(), withIntermediateDirectories: true
		)
		try source.write(to: url, atomically: true, encoding: .utf8)
	}
}
