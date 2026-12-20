import Synchronization

/// one content-addressed client shard: the module bytes for a feature set.
///
/// a page that declares features above `.core` links one shard script ahead of
/// the engine. the shard carries only the module fragments its bit set selects
/// plus the installer that hands them the engine host at boot time.
public struct ClientShard: Sendable, Hashable {
	/// the feature set the shard was assembled for (always contains `.core`).
	public let features: ClientFeatures
	/// the module bytes: each selected fragment in bit order, then the installer.
	public let js: String
	/// the first 8 lowercase hex of SHA-256 over `js` — the content address.
	public let tag: String

	init(features: ClientFeatures, js: String, tag: String) {
		self.features = features
		self.js = js
		self.tag = tag
	}

	/// `/__assets/client.<tag>.js`.
	public var url: String { "/__assets/client.\(tag).js" }
}

/// the host registry of content-addressed client shards.
///
/// a page render resolves its feature set, mints the shard once per distinct
/// set, and links the shard url; the server answers that url from the same
/// in-process cache. an unknown tag is a 404 — there is no fallback shard.
public enum ClientAssets {
	// host-only Mutex cache, one lock, keyed by feature set.
	private static let cache = Mutex<[ClientFeatures: ClientShard]>([:])

	/// the shard a feature set addresses. `[]` and `.core` address the empty
	/// shard (`js == ""`), which is never registered and never emitted.
	public static func shard(for features: ClientFeatures) -> ClientShard {
		let key = features.union(.core)
		if let hit = cache.withLock({ $0[key] }) { return hit }
		let shard = assemble(key)
		if !shard.js.isEmpty { cache.withLock { $0[key] = shard } }
		return shard
	}

	/// the shard registered under `tag`, or nil when this process never minted it.
	public static func shard(tag: String) -> ClientShard? {
		cache.withLock { $0.values.first { $0.tag == tag } }
	}

	/// `<script src="/__assets/client.<tag>.js" data-webui-client></script>`,
	/// or `""` when the set selects no module.
	public static func scriptTag(for features: ClientFeatures) -> String {
		let shard = shard(for: features)
		guard !shard.js.isEmpty else { return "" }
		return "<script src=\"\(shard.url)\" data-webui-client></script>"
	}

	/// the features a pre-rendered body declares, read off its `data-*` tokens.
	public static func features(declaring markup: String) -> ClientFeatures {
		var found: ClientFeatures = []
		for token in Self.dataAttributeTokens(in: markup) {
			if let feature = ClientFeatureTable.byAttribute[token] { found.formUnion(feature) }
		}
		return found
	}

	/// the one resolution rule `HTMLDocument` calls.
	public static func resolved(
		manifest: DocumentManifest?,
		declared: ClientFeatures?,
		bodyMarkup: String
	) -> ClientFeatures {
		var set = (manifest?.features ?? []).union(declared ?? [])
		if let manifest, !manifest.islands.isEmpty { set.insert(.islands) }
		// always scan; over-inclusion is one fragment, under-inclusion is a dead control.
		set.formUnion(features(declaring: bodyMarkup))
		set.insert(.core)
		return set
	}

	/// warm the empty shard at startup so the first page render pays nothing.
	public static func prewarm() {
		_ = shard(for: .core)
	}

	// MARK: - assembly

	/// the fragment key a feature's module ships under: `a11yExt` maps to the
	/// hyphenated module name `a11y-ext`, every other feature is its own key.
	private static func fragmentKey(forFeature name: String) -> String {
		name == "a11yExt" ? "a11y-ext" : name
	}

	/// assemble the shard for one feature set: selected fragments in bit order,
	/// skipping `core`, then the installer that calls each present module with
	/// the host.
	private static func assemble(_ key: ClientFeatures) -> ClientShard {
		let js = shardJS(features: key, fragments: WebUIClientModules.fragments)
		let tag = String(SHA256.hex(Array(js.utf8)).prefix(8))
		return ClientShard(features: key, js: js, tag: tag)
	}

	/// the shard js for one feature set over a fragment table: selected
	/// fragments in bit order, skipping `core`, then the installer that calls
	/// each module with the host.
	///
	/// only present fragments are consumed: a retired module's row is absent or
	/// the empty literal (zero bytes), so it contributes no fragment bytes and
	/// no installer line. the shard is exactly the present fragments joined by
	/// newlines plus the installer, and the empty string when no selected
	/// module ships bytes.
	static func shardJS(features key: ClientFeatures, fragments table: [String: String]) -> String {
		var fragments: [String] = []
		var installLines: [String] = []
		for name in ClientFeatures.orderedNames where name != "core" {
			guard let feature = ClientFeatures.named(name), key.contains(feature) else { continue }
			let fragmentKey = fragmentKey(forFeature: name)
			guard let fragment = table[fragmentKey], !fragment.isEmpty else { continue }
			fragments.append(fragment)
			installLines.append("if(window.WebUIEngineExtModules[\"\(fragmentKey)\"]){stops.push(window.WebUIEngineExtModules[\"\(fragmentKey)\"](host));}")
		}
		guard !fragments.isEmpty else { return "" }
		let installer = "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
			+ installLines.joined(separator: "\n")
			+ "\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		return (fragments + [installer]).joined(separator: "\n")
	}

	/// every `data-…` attribute token in `markup`, in first-seen order. a token
	/// is `data-` followed by one or more `[a-z0-9-]` bytes.
	private static func dataAttributeTokens(in markup: String) -> [String] {
		let bytes = Array(markup.utf8)
		let prefix: [UInt8] = [0x64, 0x61, 0x74, 0x61, 0x2D] // "data-"
		var tokens: [String] = []
		var index = 0
		while index + prefix.count <= bytes.count {
			var matches = true
			for offset in 0..<prefix.count where bytes[index + offset] != prefix[offset] {
				matches = false
				break
			}
			guard matches else {
				index += 1
				continue
			}
			var end = index + prefix.count
			let start = end
			while end < bytes.count, isTokenByte(bytes[end]) { end += 1 }
			if end > start {
				tokens.append(String(decoding: bytes[index..<end], as: UTF8.self))
			}
			index = end > start ? end : index + prefix.count
		}
		return tokens
	}

	/// whether a byte continues an attribute token: `[a-z0-9-]`.
	private static func isTokenByte(_ byte: UInt8) -> Bool {
		(byte >= 0x61 && byte <= 0x7A)
			|| (byte >= 0x30 && byte <= 0x39)
			|| byte == 0x2D
	}
}
