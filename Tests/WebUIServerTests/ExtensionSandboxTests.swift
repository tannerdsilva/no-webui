import Foundation
import Testing
import WebUI
@testable import WebUIServer

// MARK: - D20: the sandboxed extension host
//
// three layers, deliberately:
//
// * the manifest is a value: every field the frame and the policy depend on is a
//   `#expect` on bytes, and every unusable source is proved `nil` — a manifest
//   that cannot exist cannot widen a frame;
// * the view is bytes: the sandbox attribute is exact, the grant list is sorted,
//   and the csp capability names the one origin the source resolves to;
// * the shipped engine asset is checked for the invariants the runtime relies on
//   (`MessageChannel`, the opaque-origin assertion, no `eval`, no `innerHTML`),
//   because a host that regresses those still renders.
//
// the browser gate (`designer/extension-rpc-probe.mjs`) proves the runtime half.

// MARK: - fixtures

private func manifest(
	source: String = "https://apps.example.com/panel.html",
	capabilities: Set<ExtensionCapability> = [.readDocument, .notify]
) -> ExtensionManifest? {
	ExtensionManifest(extensionID: ExtensionID("com.acme.panel"), title: "acme panel", source: source, capabilities: capabilities)
}

// MARK: - manifest

@Suite("extension manifest")
struct ExtensionManifestTests {
	@Test("a well-formed manifest keeps its fields and canonical origin")
	func wellFormed() throws {
		let value = try #require(manifest())
		#expect(value.id == "com.acme.panel")
		#expect(value.title == "acme panel")
		#expect(value.source == "https://apps.example.com/panel.html")
		#expect(value.origin == "https://apps.example.com")
		#expect(value.capabilityNames == ["notify", "readDocument"])
		#expect(value.capabilityAttribute == "notify readDocument")
	}

	@Test("the origin is re-serialized by the csp parser, port included")
	func originPort() throws {
		let value = try #require(manifest(source: "http://127.0.0.1:9133/legit.html"))
		#expect(value.origin == "http://127.0.0.1:9133")
		let extras = ClientBoot.CSPCapability.extras(for: [value.cspCapability])
		#expect(extras == "frame-src http://127.0.0.1:9133")
	}

	@Test("an ipv6 literal keeps its brackets in the origin")
	func ipv6() throws {
		let value = try #require(manifest(source: "http://[::1]:9133/a.html"))
		#expect(value.origin == "http://[::1]:9133")
	}

	@Test("a query rides the source but never the origin")
	func query() throws {
		let value = try #require(manifest(source: "https://apps.example.com/p?x=1&y=2"))
		#expect(value.source == "https://apps.example.com/p?x=1&y=2")
		#expect(value.origin == "https://apps.example.com")
	}

	@Test(
		"a source that is not an absolute http(s) url is refused",
		arguments: [
			"javascript:alert(1)",
			"data:text/html,<script>alert(1)</script>",
			"vbscript:msgbox(1)",
			"ftp://apps.example.com/panel.html",
			"//apps.example.com/panel.html",
			"/panel.html",
			"panel.html",
			"http:///panel.html",
			"http://user:pass@apps.example.com/panel.html",
			"https://apps.example.com/panel.html#frag",
			" https://apps.example.com/panel.html",
			"https://apps.example.com/panel.html ",
			"https://apps.example.com/a b.html",
			"https://apps.example.com/\"quoted\"",
			"https://apps.example.com/back\\slash",
			"",
		]
	)
	func badSource(_ source: String) {
		#expect(manifest(source: source) == nil)
	}

	@Test(
		"an id that is not a lowercase slug is refused",
		arguments: ["", "Panel", "../panel", "panel/ext", "a b", "-panel", ".panel", "_panel", String(repeating: "a", count: 65)]
	)
	func badID(_ id: String) {
		let value = ExtensionManifest(extensionID: ExtensionID(id), title: "panel", source: "https://apps.example.com/x", capabilities: [])
		#expect(value == nil)
	}

	@Test("a title with a control character or an overlong run is refused")
	func badTitle() {
		let newline = ExtensionManifest(extensionID: ExtensionID("panel"), title: "line\nbreak", source: "https://apps.example.com/x", capabilities: [])
		#expect(newline == nil)
		let overlong = ExtensionManifest(
			extensionID: ExtensionID("panel"),
			title: String(repeating: "a", count: 81),
			source: "https://apps.example.com/x",
			capabilities: []
		)
		#expect(overlong == nil)
		let empty = ExtensionManifest(extensionID: ExtensionID("panel"), title: "   ", source: "https://apps.example.com/x", capabilities: [])
		#expect(empty == nil)
	}

	@Test("an empty grant set is a display-only frame")
	func emptyGrants() throws {
		let value = try #require(manifest(capabilities: []))
		#expect(value.capabilityAttribute == "")
		#expect(value.capabilityNames.isEmpty)
	}

	@Test("the capability vocabulary is exactly the three declared methods")
	func vocabulary() {
		#expect(ExtensionCapability.allCases == [.readDocument, .writeSelection, .notify])
		#expect(ExtensionCapability.method(named: "readDocument") == .readDocument)
		#expect(ExtensionCapability.method(named: "writeSelection") == .writeSelection)
		#expect(ExtensionCapability.method(named: "notify") == .notify)
		#expect(ExtensionCapability.method(named: "stealCookies") == nil)
		#expect(ExtensionCapability.method(named: "eval") == nil)
	}
}

// MARK: - view

@Suite("extension host view")
struct ExtensionHostViewTests {
	@Test("the sandbox is exactly allow-scripts and never same-origin")
	func sandbox() throws {
		#expect(ExtensionHostView.sandbox == "allow-scripts")
		let markup = ExtensionHostView(manifest: try #require(manifest())).markup.html
		#expect(markup.contains("sandbox=\"allow-scripts\""))
		#expect(!markup.contains("allow-same-origin"))
		#expect(!markup.contains("allow-top-navigation"))
		#expect(markup.components(separatedBy: "sandbox=").count == 2)
	}

	@Test("the declaration the runtime reads is rendered verbatim")
	func declaration() throws {
		let markup = ExtensionHostView(manifest: try #require(manifest())).markup.html
		#expect(markup.contains("data-webui-extension"))
		#expect(markup.contains("data-ext-id=\"com.acme.panel\""))
		#expect(markup.contains("data-ext-capabilities=\"notify readDocument\""))
		#expect(markup.contains("src=\"https://apps.example.com/panel.html\""))
		#expect(markup.contains("referrerpolicy=\"no-referrer\""))
		#expect(markup.contains("title=\"acme panel\""))
	}

	@Test("a hostile title is escaped, never markup")
	func escapedTitle() throws {
		let value = try #require(
			ExtensionManifest(
				extensionID: ExtensionID("panel"),
				title: "a & b \"quoted\" <script>alert(1)</script>",
				source: "https://apps.example.com/x",
				capabilities: [.notify]
			)
		)
		let markup = ExtensionHostView(manifest: value).markup.html
		#expect(!markup.contains("<script>"))
		#expect(markup.contains("&lt;script&gt;"))
		#expect(markup.contains("&quot;quoted&quot;"))
		#expect(markup.contains("a &amp; b"))
	}

	@Test("the height is clamped to the frame's usable range")
	func height() throws {
		let value = try #require(manifest())
		#expect(ExtensionHostView(manifest: value, height: 10).height == 80)
		#expect(ExtensionHostView(manifest: value, height: 9_999).height == 2_000)
		#expect(ExtensionHostView(manifest: value).height == 320)
		#expect(ExtensionHostView(manifest: value, height: 480).markup.html.contains("height:480px"))
	}

	@Test("the page's policy names the frame origin and keeps every default")
	func policy() throws {
		let value = try #require(manifest(source: "http://127.0.0.1:9133/legit.html"))
		let document = HTMLDocument(
			title: "host",
			body: { Raw(.trusted(ExtensionHostView(manifest: value).markup.html)) },
			contentSecurityPolicyCapabilities: [value.cspCapability]
		)
		let policy = try #require(document.resolvedContentSecurityPolicy())
		#expect(policy.contains("frame-src http://127.0.0.1:9133"))
		#expect(policy.contains("default-src 'self'"))
		#expect(policy.contains("script-src 'self' 'nonce-"))
		#expect(policy.contains("connect-src 'self' ws: wss:"))
		#expect(!policy.contains("frame-src *"))
	}

	@Test("without the capability the default policy names no frame origin")
	func noCapability() throws {
		let value = try #require(manifest())
		let document = HTMLDocument(
			title: "host",
			body: { Raw(.trusted(ExtensionHostView(manifest: value).markup.html)) }
		)
		let policy = try #require(document.resolvedContentSecurityPolicy())
		#expect(!policy.contains("frame-src"))
	}
}

// MARK: - shipped bytes

@Suite("extension host asset")
struct ExtensionHostAssetTests {
	/// the shipped extension host runtime is the generated `extensions` client
	/// module — WA-04 minified it, and WA-05 deleted the flat
	/// `webui-engine-ext.js` it used to live in. the assertions read the
	/// minified bytes a client receives, so token text holds while inter-token
	/// spacing does not.
	private var asset: String { WebUIClientModules.fragments["extensions"] ?? "" }

	@Test("the host runtime ships in the extensions client module")
	func runtime() {
		#expect(!asset.isEmpty, "the extensions client module is not generated")
		#expect(asset.contains("MessageChannel"))
		#expect(asset.contains("data-webui-extension"))
		#expect(asset.contains("createExtensionHost"))
		#expect(asset.contains("undeclared-method"))
		#expect(asset.contains("data-ext-denied"))
		#expect(asset.contains("engine.sanitize"))
	}

	@Test("the runtime refuses a same-origin frame instead of wiring it")
	func refusesSameOrigin() {
		#expect(asset.contains("allow-same-origin"))
		#expect(asset.contains("'same-origin'"))
	}

	@Test("the runtime asserts the frame's opaque origin before minting a port")
	func opaqueOrigin() {
		#expect(asset.contains("event.origin!=='null'"))
	}

	@Test("the host never evaluates extension input and never assigns markup")
	func noEvalNoInnerHTML() {
		#expect(!asset.contains("eval("))
		#expect(!asset.contains("new Function("))
		#expect(!asset.contains("innerHTML"))
		#expect(!asset.contains("document.write"))
	}
}
