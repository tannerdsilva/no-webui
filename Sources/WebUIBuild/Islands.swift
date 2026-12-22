
import Foundation

// MARK: - the islands manifest
//
// `.build/wasm-islands/IslandsManifest.json` is the build record `plugin wasm-island`
// leaves behind: one entry per prebuilt capability island, naming the artifact, its
// sha-256, its gzip twin and the export set it was gated on. the host build consumes that
// record instead of cross-building anything — this file reads it, verifies every byte
// against the digests it declares, and emits the table a host mounts.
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
		for bundle in bundles {
			for member in bundle.members {
				if let previous = owner[member] {
					throw WebUIIslandsError.malformed(
						"bundle member '\(member)' in bundle \(bundle.name) repeats a name — every name owns one route (already declared by \(previous))"
					)
				}
				owner[member] = "bundle \(bundle.name)"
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
public enum WebUIIslandsError: Error, CustomStringConvertible {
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

	public var description: String {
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
			return "islands manifest: island \(island) names no artifact at \(path) — run `swift package --disable-sandbox plugin wasm-island --all`"
		case .mismatch(let island, let field, let expected, let measured):
			return "islands manifest: island \(island): \(field) is \(measured), the manifest declares \(expected) — the artifact changed under the record; rebuild it with `swift package --disable-sandbox plugin wasm-island --all`"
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
public enum WebUIIslandAssetsBuilder {

	/// one island's place in the emitted table.
	public struct Emitted: Sendable {
		/// the capability name.
		public let name: String
		/// the content-addressed route.
		public let path: String
		/// the first 8 hex of the artifact's sha-256 — the route's address.
		public let sha8: String
		/// the raw artifact size, as embedded.
		public let bytes: Int
		/// the gzip twin's size, as embedded.
		public let gzipBytes: Int
	}

	/// one island resolved to the bytes that ship.
	struct Loaded {
		let name: String
		let sha8: String
		let bytes: [UInt8]
		let gzip: [UInt8]?
	}

	/// the empty table. a host builds one when nothing has been cross-built yet — the type
	/// must exist for the host to compile, and it must mount nothing.
	public static func embedNone(to url: URL) throws {
		try write(source(islands: []), to: url)
	}

	/// resolve, verify and emit every island the manifest names.
	@discardableResult
	public static func embed(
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
		try write(source(islands: loaded), to: url)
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
		guard isHexDigest(island.sha256), isHexDigest(island.gzipSha256) else {
			throw WebUIIslandsError.malformed(
				"island \(island.name): sha-256 fields must be 64 lowercase hex characters"
			)
		}
		let bytes = try read(island.artifact, island: island.name, packageRoot: packageRoot)
		guard bytes.count == island.bytes else {
			throw WebUIIslandsError.mismatch(
				island: island.name, field: "artifact size",
				expected: "\(island.bytes) bytes", measured: "\(bytes.count) bytes"
			)
		}
		let measured = sha256Hex(bytes)
		guard measured == island.sha256 else {
			throw WebUIIslandsError.mismatch(
				island: island.name, field: "artifact sha-256",
				expected: island.sha256, measured: measured
			)
		}
		let gzip = try read(island.gzip, island: island.name, packageRoot: packageRoot)
		guard gzip.count == island.gzipBytes else {
			throw WebUIIslandsError.mismatch(
				island: island.name, field: "gzip size",
				expected: "\(island.gzipBytes) bytes", measured: "\(gzip.count) bytes"
			)
		}
		let measuredGzip = sha256Hex(gzip)
		guard measuredGzip == island.gzipSha256 else {
			throw WebUIIslandsError.mismatch(
				island: island.name, field: "gzip sha-256",
				expected: island.gzipSha256, measured: measuredGzip
			)
		}
		// the digest is the address, so its first 8 characters are the route's.
		return Loaded(
			name: island.name,
			sha8: String(island.sha256.prefix(8)),
			bytes: bytes,
			gzip: gzip.isEmpty ? nil : gzip
		)
	}

	static func read(_ path: String, island: String, packageRoot: URL) throws -> [UInt8] {
		let url = resolve(path, against: packageRoot)
		guard let data = FileManager.default.contents(atPath: url.path) else {
			throw WebUIIslandsError.missingArtifact(island: island, path: url.path)
		}
		return [UInt8](data)
	}

	/// manifest paths are package-relative (`plugin wasm-island` writes them that way). an
	/// absolute path is taken as given, so a consumer's tool can point anywhere.
	static func resolve(_ path: String, against packageRoot: URL) -> URL {
		path.hasPrefix("/") ? URL(fileURLWithPath: path) : packageRoot.appendingPathComponent(path)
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

	static func write(_ source: String, to url: URL) throws {
		try FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(), withIntermediateDirectories: true
		)
		try source.write(to: url, atomically: true, encoding: .utf8)
	}
}
