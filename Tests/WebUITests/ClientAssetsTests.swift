import Testing
import WebUI

// MARK: - content-addressed client shards
//
// `ClientAssets` mints the per-page shard from the generated feature fragments
// and `ClientBoot.headMarkup(features:)` links it ahead of the engine. these
// tests pin the shard bytes, the tag, the feature resolution rule and the
// head-markup order through the public API.

/// a fragment key for a canonical feature name: `a11yExt` maps to the kebab
/// file basename `a11y-ext`, every other name is its own key.
private func fragmentKey(_ canonical: String) -> String {
	canonical == "a11yExt" ? "a11y-ext" : canonical
}

@Suite("ClientAssets")
struct ClientAssetsTests {

	@Test("empty feature sets address the empty shard, never registered")
	func emptyShard() {
		let empty = ClientAssets.shard(for: [])
		#expect(empty.js == "")
		#expect(empty.features == .core)
		#expect(empty.tag == String(SHA256.hex(Array("".utf8)).prefix(8)))
		#expect(ClientAssets.scriptTag(for: []) == "")

		let coreOnly = ClientAssets.shard(for: .core)
		#expect(coreOnly.js == "")
		#expect(coreOnly.tag == empty.tag)
		#expect(ClientAssets.scriptTag(for: .core) == "")

		#expect(ClientAssets.shard(tag: "deadbeef") == nil)
	}

	@Test("a single feature shard carries only its own fragment and the installer")
	func singleFeature() throws {
		let shard = ClientAssets.shard(for: .upload)
		let upload = try #require(WebUIClientModules.fragments["upload"])
		#expect(!upload.isEmpty)
		#expect(shard.js.contains(upload))
		#expect(shard.js.contains("window.WebUIEngineExtModules[\"upload\"](host)"))
		#expect(!shard.js.contains("window.WebUIEngineExtModules[\"anchor\"]"))
		#expect(!shard.js.contains("window.WebUIEngineExtModules[\"a11y-ext\"]"))
		// the installer is the tail: one if-line for the single selected module.
		let installer = "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
			+ "if(window.WebUIEngineExtModules[\"upload\"]){stops.push(window.WebUIEngineExtModules[\"upload\"](host));}"
			+ "\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		#expect(shard.js == upload + "\n" + installer)
		#expect(shard.tag == String(SHA256.hex(Array(shard.js.utf8)).prefix(8)))
		#expect(shard.tag.count == 8)
		#expect(shard.url == "/__assets/client.\(shard.tag).js")
		#expect(shard.features == [.core, .upload])

		// the cache answers the same value on a second mint and by tag. the tag
		// is a content address over the shard bytes: a feature set that adds a
		// retired zero-byte bit (.anchor since WA-12) mints the same bytes under
		// its own key, so the tag lookup answers byte-identical js.
		#expect(ClientAssets.shard(for: .upload) == shard)
		let cached = try #require(ClientAssets.shard(tag: shard.tag))
		#expect(cached.tag == shard.tag)
		#expect(cached.js == shard.js)
	}

	@Test("a union shard follows orderedNames bit order and maps a11yExt to a11y-ext")
	func unionShard() throws {
		// the anchor shard is deleted (WA-12): the retired row is zero bytes and
		// contributes no fragment and no installer line, so the shard's present
		// modules are upload then a11y-ext (bit order).
		let features: ClientFeatures = [.upload, .anchor, .a11yExt]
		let shard = ClientAssets.shard(for: features)
		let upload = try #require(WebUIClientModules.fragments["upload"])
		#expect(WebUIClientModules.fragments["anchor"] == "", "the retired anchor row must be zero bytes")
		let a11y = try #require(WebUIClientModules.fragments["a11y-ext"])
		#expect(!upload.isEmpty && !a11y.isEmpty)

		#expect(shard.js.contains(upload))
		#expect(shard.js.contains(a11y))
		#expect(!shard.js.contains("window.WebUIEngineExtModules[\"anchor\"]"))
		#expect(!shard.js.contains(WebUIClientModules.fragments["dnd"] ?? "window.WebUIEngineExtModules[\"dnd\"]"))
		#expect(!shard.js.contains("window.WebUIEngineExtModules[\"table\"]"))
		#expect(!shard.js.contains("window.WebUIEngineExtModules[\"a11yExt\"]"))
		#expect(shard.features == [.core, .upload, .anchor, .a11yExt])

		// fragment order follows bit order: upload, a11y-ext.
		let uploadRange = try #require(shard.js.range(of: upload))
		let a11yRange = try #require(shard.js.range(of: a11y))
		#expect(uploadRange.lowerBound < a11yRange.lowerBound)

		// installer order matches the same bit order.
		let uploadLine = try #require(shard.js.range(of: "WebUIEngineExtModules[\"upload\"](host)"))
		let a11yLine = try #require(shard.js.range(of: "WebUIEngineExtModules[\"a11y-ext\"](host)"))
		#expect(uploadLine.lowerBound < a11yLine.lowerBound)
		#expect(shard.tag == String(SHA256.hex(Array(shard.js.utf8)).prefix(8)))

		// exact bytes: fragments in bit order, then the installer in the same order.
		let installer = "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
			+ "if(window.WebUIEngineExtModules[\"upload\"]){stops.push(window.WebUIEngineExtModules[\"upload\"](host));}\n"
			+ "if(window.WebUIEngineExtModules[\"a11y-ext\"]){stops.push(window.WebUIEngineExtModules[\"a11y-ext\"](host));}\n"
			+ "return function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		#expect(shard.js == upload + "\n" + a11y + "\n" + installer)
	}

	@Test("scriptTag is the shard script line and empty for core-only sets")
	func scriptTag() {
		let shard = ClientAssets.shard(for: .upload)
		#expect(ClientAssets.scriptTag(for: .upload) == "<script src=\"/__assets/client.\(shard.tag).js\" data-webui-client></script>")
		#expect(ClientAssets.scriptTag(for: .core) == "")
		#expect(ClientAssets.scriptTag(for: []) == "")
	}

	@Test("features(declaring:) reads data-* tokens and ignores plain text")
	func featuresDeclaring() {
		let markup = "<button data-anchor=\"x\">anchor</button><div data-upload-into=\"zone\"></div>"
		let declared = ClientAssets.features(declaring: markup)
		#expect(declared.contains(.anchor))
		#expect(declared.contains(.upload))
		#expect(!declared.contains(.dnd))
		#expect(!declared.contains(.table))

		// plain text naming a feature is not an attribute token.
		#expect(ClientAssets.features(declaring: "<p>anchor upload</p>").isEmpty)

		// an unknown token selects no feature bit.
		#expect(ClientAssets.features(declaring: "<div data-nonsense=\"1\"></div>").isEmpty)

		// a11yExt tokens map through the table.
		#expect(ClientAssets.features(declaring: "<div data-virtual-list></div>").contains(.a11yExt))
	}

	@Test("resolved unions manifest, declared, island and body-declared features with core")
	func resolved() {
		let nilManifest = ClientAssets.resolved(manifest: nil, declared: nil, bodyMarkup: "<a data-anchor></a>")
		#expect(nilManifest.contains(.anchor))
		#expect(nilManifest.contains(.core))
		#expect(!nilManifest.contains(.upload))

		var uploadManifest = DocumentManifest()
		uploadManifest.record(feature: .upload)
		let combined = ClientAssets.resolved(manifest: uploadManifest, declared: nil, bodyMarkup: "<a data-anchor></a>")
		#expect(combined.contains(.upload))
		#expect(combined.contains(.anchor))
		#expect(combined.contains(.core))

		var islandManifest = DocumentManifest()
		islandManifest.record(island: IslandDescriptor(name: "counter"), resizes: false)
		let withIslands = ClientAssets.resolved(manifest: islandManifest, declared: nil, bodyMarkup: "")
		#expect(withIslands.contains(.islands))
		#expect(withIslands.contains(.core))

		let declared = ClientAssets.resolved(manifest: nil, declared: .table, bodyMarkup: "")
		#expect(declared.contains(.table))
		#expect(declared.contains(.core))
		#expect(ClientAssets.resolved(manifest: nil, declared: nil, bodyMarkup: "").contains(.core))
	}

	@Test("headMarkup keeps the base bytes for the default and puts the shard line first")
	func headMarkup() {
		let base = "<meta name=\"webui-config\" content=\"{}\">\n<script src=\"/ui/webui-engine.js\"></script>"
		#expect(ClientBoot(config: nil).headMarkup() == base)
		#expect(ClientBoot(config: nil).headMarkup(features: .core) == base)
		#expect(!ClientBoot(config: nil).headMarkup(features: .core).contains("data-webui-client"))

		let sharded = ClientBoot(config: nil).headMarkup(features: .upload)
		let tag = ClientAssets.shard(for: .upload).tag
		#expect(sharded == "<script src=\"/__assets/client.\(tag).js\" data-webui-client></script>\n" + base)
		#expect(sharded.hasPrefix("<script src=\"/__assets/client."))
		#expect(sharded.split(separator: "\n").count == 3)
		let lines = sharded.split(separator: "\n").map(String.init)
		#expect(lines[0] == "<script src=\"/__assets/client.\(tag).js\" data-webui-client></script>")
		#expect(lines[1] == "<meta name=\"webui-config\" content=\"{}\">")
		#expect(lines[2] == "<script src=\"/ui/webui-engine.js\"></script>")
	}

	@Test("prewarm does not trap")
	func prewarm() {
		ClientAssets.prewarm()
		#expect(ClientAssets.shard(for: .core).js == "")
	}
}
