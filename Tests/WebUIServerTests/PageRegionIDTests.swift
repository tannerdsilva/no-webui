import Testing
@testable import WebUIServer

@Suite("page region id")
struct PageRegionIDTests {
	// the page region's id is a wire contract: `navigate` patches the element
	// carrying it, and a consumer that needs to target the region must not
	// re-spell the literal. the legacy string constant is gone — the typed
	// target's token spelling is the only page-region id.
	@Test("the page region id is the typed target's token, never a readable literal")
	func pageRegionIsTypedToken() {
		let id = WebUIServer.pageRegion.idToken
		#expect(id.hasPrefix("i-"), "the page region id renders from its token; got \(id)")
		#expect(WebUIServer.pageRegionElement(in: "<div id=\"\(id)\">x</div>") == id)
		#expect(
			WebUIServer.pageRegionElement(in: "<div id=\"webui-page\">x</div>") == nil,
			"a readable id is not a page region"
		)
		#expect(
			WebUIServer.pageRegionElement(in: "<p>no id at all</p>") == nil
		)
	}
}
