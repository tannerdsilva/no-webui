import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// MARK: - W3.6 capability islands: the typed declaration surface
//
// declaring an island is the whole wiring: a mount records an
// `IslandDescriptor` in the render arena, and `WebUIDocument` folds every
// recorded descriptor into the emitted `RuntimeConfig` — no manual
// `capabilities` entry and no scan of the finished markup (T14).

/// a conformer whose capability has no artifact: the collector grants it and
/// the engine degrades an absent fetch to the server-rendered fallback.
struct GreetingIsland: Island {
	static let name = "greeting"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<span>hi \(htmlEscape(input))</span>")).viewNode
	}
}

/// a second, distinct capability for merge tests.
struct GreetingPingIsland: Island {
	static let name = "ping"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<span>\(input)</span>")).viewNode
	}
}

/// a degenerate conformer used to prove the fold never grants an empty name.
struct NamelessIsland: Island {
	static let name = ""
	static func body(_ input: String, width: Int?) -> ViewNode { .empty }
}

// MARK: - the mount point

@Suite("capability islands")
struct IslandTests {

	@Test("IslandView renders the engine's mount point with the declared capability")
	func mountPointAttributes() {
		let html = IslandView(GreetingIsland.self, input: "world").markup.html
		#expect(html.hasPrefix("<div "))
		#expect(html.contains("data-webui-island=\"greeting\""))
		#expect(html.hasSuffix("</div>"))
	}

	@Test("the mount args are the engine's json envelope with the input under 'input'")
	func mountArgsEnvelope() throws {
		let html = IslandView(GreetingIsland.self, input: "hello world").markup.html
		let decoded = try #require(Self.decodedArgs(from: html))
		let object = try #require(
			try JSONSerialization.jsonObject(with: Data(decoded.utf8)) as? [String: String]
		)
		#expect(object == ["input": "hello world"])
	}

	@Test("a hostile input cannot break the single-quoted args attribute")
	func mountInputEscaping() throws {
		let input = "say \"hi\" \\ <>&' \u{2028}"
		let html = IslandView(GreetingIsland.self, input: input).markup.html
		let rawArgs = try #require(Self.rawArgs(from: html))
		// the attribute is single-quoted: no raw single quote may ride inside
		#expect(!rawArgs.contains("'"))
		let decoded = try #require(Self.decodedArgs(from: html))
		let object = try #require(
			try JSONSerialization.jsonObject(with: Data(decoded.utf8)) as? [String: String]
		)
		#expect(object == ["input": input])
	}

	@Test("the region renders its server-side fallback inside the mount point")
	func ssrFallbackRenders() {
		let html = IslandView(GreetingIsland.self, input: "dolly").markup.html
		#expect(html.contains("<span>hi dolly</span>"))
	}

	// MARK: - the fold

	@Test("declaring an island wires the capability into the emitted config")
	func bareDeclarationGrants() throws {
		let page = WebUIDocument(body: Self.mount(GreetingIsland.name), title: "Islands").markup.html
		let config = try #require(Self.decodedConfig(from: page))
		#expect(config.contains(#""capabilities":["greeting"]"#))
		// the descriptor's artifact url rides the config too, so the engine
		// fetches the region's artifact with no hand-written table.
		#expect(config.contains(#""islandURLs":{"greeting":"/__assets/webui-greeting.wasm"}"#))
		#expect(page.contains(#"webui-config"#))
	}

	@Test("a body with no islands leaves the emitted config untouched")
	func noIslandsNoCapabilities() {
		let html = WebUIDocument(title: "t", body: { Raw(.trusted("just text")) }).markup.html
		#expect(html.contains("webui-config"))
		#expect(!html.contains("capabilities"))
	}

	@Test("declared islands merge into an explicit runtimeConfig without duplicating")
	func explicitConfigMergesDeclared() throws {
		let body = ViewNode.group([
			Self.mount(GreetingIsland.name),
			Self.mount(GreetingPingIsland.name),
		])
		let config = RuntimeConfig(capabilities: ["greeting"])
		let html = WebUIDocument(body: body, title: "t", runtimeConfig: config).markup.html
		// caller order first, then the new declaration; greeting not duplicated
		let decoded = try #require(Self.decodedConfig(from: html))
		#expect(decoded.contains(#""capabilities":["greeting","ping"]"#))
	}

	@Test("declared islands merge into a clientMode config too (the smoke-page shape)")
	func clientModeMergesDeclared() throws {
		let boot = ClientBoot(config: RuntimeConfig(capabilities: ["offline", "never-built"]))
		let html = WebUIDocument(body: Self.mount(GreetingIsland.name), title: "t", clientMode: boot).markup.html
		let decoded = try #require(Self.decodedConfig(from: html))
		#expect(decoded.contains(#""capabilities":["offline","never-built","greeting"]"#))
	}

	@Test("an empty island name is never granted")
	func emptyNameNotGranted() {
		let html = WebUIDocument(body: Self.mount(NamelessIsland.name), title: "t").markup.html
		#expect(!html.contains("capabilities"))
		#expect(!html.contains("islandURLs"))
	}

	@Test("addingCapabilities folds names after the caller's list, deduped, immutably")
	func addingCapabilitiesFolds() {
		let config = RuntimeConfig(capabilities: ["a"])
		let merged = config.addingCapabilities(["b", "a", "c"])
		#expect(merged.capabilities == ["a", "b", "c"])
		#expect(config.capabilities == ["a"])
	}

	// MARK: - helpers

	/// one island mount as a typed arena node: the descriptor the document
	/// harvests, with the region's server-rendered fallback as its children.
	///
	/// `ViewNode.islandMount` is the package-internal door a framework island
	/// view mounts through, so a test in this package reaches it and a host does
	/// not — the descriptor is the walk's input, never a caller's.
	static func mount(_ name: String, resizes: Bool = false) -> ViewNode {
		ViewNode.islandMount(
			IslandDescriptor(name: name, resizes: resizes),
			argsJSON: "{}",
			resize: resizes,
			children: .text("fallback")
		)
	}

	/// the raw (still entity-escaped) text inside the single-quoted
	/// `data-webui-args` attribute.
	static func rawArgs(from html: String) -> String? {
		guard let start = html.range(of: "data-webui-args='")?.upperBound,
		      let end = html[start...].range(of: "'>") else { return nil }
		return String(html[start..<end.lowerBound])
	}

	/// the same text with html entities decoded — what `getAttribute` returns
	/// to the engine before it `JSON.parse`s it. `&amp;` decodes last so
	/// `&amp;quot;` cannot double-decode.
	static func decodedArgs(from html: String) -> String? {
		guard let raw = rawArgs(from: html) else { return nil }
		return raw
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "&lt;", with: "<")
			.replacingOccurrences(of: "&gt;", with: ">")
			.replacingOccurrences(of: "&amp;", with: "&")
	}

	/// the decoded `webui-config` meta content — what the engine reads from
	/// the served document.
	static func decodedConfig(from html: String) -> String? {
		guard let start = html.range(of: #"name="webui-config" content=""#)?.upperBound,
		      let end = html[start...].range(of: #"">"#) else { return nil }
		let raw = String(html[start..<end.lowerBound])
		return raw
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "&lt;", with: "<")
			.replacingOccurrences(of: "&gt;", with: ">")
			.replacingOccurrences(of: "&amp;", with: "&")
	}
}
