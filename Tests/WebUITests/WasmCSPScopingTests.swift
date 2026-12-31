import Testing
import WebUI
import WebUIDesignSystem
import WebUIIslandFixtures

// MARK: - scoped wasm csp
//
// finding F13: `'wasm-unsafe-eval'` used to ride every engine page, including
// pages that mount no capability island — a wasm compile permission on a page
// that never compiles wasm. the policy is now scoped per page: a body that
// declares a `data-webui-island` region (or a config that grants a capability)
// carries the source; a pure-SSR-with-engine page does not.
//
// these tests assert through `render()`: the policy only matters as the bytes
// the browser parses.

@Suite("scoped wasm csp")
struct WasmCSPScopingTests {

	private func policy(_ html: String) -> String {
		guard let range = html.range(
			of: #"<meta http-equiv="Content-Security-Policy" content="[^"]*""#,
			options: .regularExpression
		) else { return "" }
		return String(html[range])
	}

	@Test("an island region carries 'wasm-unsafe-eval'")
	func islandRegionCarriesWasm() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<div data-webui-island=\"chart\" data-webui-args='{}'></div>")) },
			clientMode: ClientBoot()
		).markup.html
		#expect(policy(html).contains("script-src 'self' 'wasm-unsafe-eval' 'nonce-"))
	}

	@Test("a declared capability grant carries it even with no island markup")
	func declaredCapabilityCarriesWasm() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			runtimeConfig: RuntimeConfig(capabilities: ["chart"])
		).markup.html
		#expect(policy(html).contains("'wasm-unsafe-eval'"))
	}

	@Test("a pure engine page ships the policy WITHOUT 'wasm-unsafe-eval'")
	func plainEnginePageHasNoWasm() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			clientMode: ClientBoot()
		).markup.html
		let line = policy(html)
		#expect(!line.contains("wasm-unsafe-eval"))
		// the nonce source is still there: the pre-paint prelude is inline
		#expect(line.contains("script-src 'self' 'nonce-"))
	}

	@Test("an SSR page (no runtime) ships no wasm either")
	func ssrPageHasNoWasm() {
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			includeRuntime: false
		).markup.html
		#expect(!policy(html).contains("wasm-unsafe-eval"))
	}

	@Test("the two default policies differ only by the wasm source")
	func policiesDifferOnlyByWasm() {
		let wasm = ClientBoot.defaultCSP
		let plain = ClientBoot.defaultCSPNoWasm
		#expect(
			wasm == plain.replacingOccurrences(
				of: "script-src 'self';",
				with: "script-src 'self' 'wasm-unsafe-eval';"
			)
		)
		#expect(plain.contains("default-src 'self'"))
		#expect(plain.contains("connect-src 'self' ws: wss:"))
	}

	@Test("csp(nonce:wasm:false) names the nonce and nothing else in script-src")
	func noWasmNoncePolicy() {
		let line = ClientBoot.csp(nonce: "abc", wasm: false)
		#expect(line.contains("script-src 'self' 'nonce-abc'"))
		#expect(!line.contains("wasm-unsafe-eval"))
	}

	@Test("the scoping is a render fact, not a constant: same boot, two bodies")
	func scopingIsPerPage() {
		let island = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<div data-webui-island=\"chart\"></div>")) },
			clientMode: ClientBoot()
		).markup.html
		let plain = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			clientMode: ClientBoot()
		).markup.html
		#expect(policy(island).contains("'wasm-unsafe-eval'"))
		#expect(!policy(plain).contains("'wasm-unsafe-eval'"))
	}

	@Test("WebUIDocument folds a declared island into the grant, so the csp follows")
	func webUIDocumentFoldsTheGrant() {
		let island = WebUIDocument(
			title: "t",
			body: { Raw(.trusted("<div data-webui-island=\"chart\" data-webui-args='{}'></div>")) }
		).markup.html
		let plain = WebUIDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }).markup.html
		#expect(policy(island).contains("'wasm-unsafe-eval'"))
		#expect(!policy(plain).contains("'wasm-unsafe-eval'"))
	}

	// MARK: - the typed policy folds the wasm grant

	@Test("a typed policy gains 'wasm-unsafe-eval' when the body mounts an IslandView, and the header agrees")
	func typedPolicyFoldsMountedIsland() throws {
		let typed = ContentSecurityPolicy([.defaultSrc: [.selfSource], .scriptSrc: [.selfSource]])
		let island = HTMLDocument(
			title: "t",
			body: { IslandView(WebUIIslandFixtures.ValidateIsland.self, input: "a") },
			typedContentSecurityPolicy: typed
		)
		let nonce = try #require(island.nonce)
		let expected = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)'"
		#expect(policy(island.markup.html).contains("content=\"\(expected)\""), "the meta carries the grant")
		#expect(island.resolvedContentSecurityPolicy() == expected, "the header agrees with the meta")
	}

	@Test("a typed policy gains 'wasm-unsafe-eval' from a wasm capability grant and omits it without one")
	func typedPolicyFoldsCapabilityGrant() throws {
		let typed = ContentSecurityPolicy([.defaultSrc: [.selfSource], .scriptSrc: [.selfSource]])
		let granted = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			typedContentSecurityPolicy: typed,
			contentSecurityPolicyCapabilities: [.wasm]
		)
		let nonce = try #require(granted.nonce)
		let expected = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'nonce-\(nonce)'"
		#expect(policy(granted.markup.html).contains("content=\"\(expected)\""))
		#expect(granted.resolvedContentSecurityPolicy() == expected)

		let plain = HTMLDocument(
			title: "t",
			body: { Raw(.trusted("<p>x</p>")) },
			typedContentSecurityPolicy: typed
		)
		#expect(!policy(plain.markup.html).contains("wasm-unsafe-eval"))
		#expect(plain.resolvedContentSecurityPolicy()?.contains("wasm-unsafe-eval") == false)
	}
}
