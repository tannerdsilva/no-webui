import Testing
import WebUI
import WebUIDesignSystem

// the generated catalog's conformance to the wire protocol, proved at the type
// level rather than textually. `SheetClass` is emitted into `WebUIDesignSystem`
// by the build plugin, so this target is the one that can see it: a value is
// passed to a generic `some SheetClassToken` parameter and read back through the
// protocol member, which compiles only if the conformance is real.

@Suite("SheetClass token conformance")
struct SheetClassTokenConformanceTests {

	/// reads a value through the protocol member: the constraint is the proof.
	static func tokenClass<T: SheetClassToken>(_ token: T) -> String {
		token.cssClass
	}

	@Test("a generated SheetClass is a SheetClassToken")
	func generatedCatalogIsAToken() {
		#expect(Self.tokenClass(SheetClass.buttonPrimary) == "button--primary")
		#expect(Self.tokenClass(SheetClass.buttonPrimary) == SheetClass.buttonPrimary.css)
		#expect(Self.tokenClass(SheetClass.buttonSm) == "button--sm")
	}

	@Test("every catalog token round-trips through the protocol member")
	func everyTokenRoundTrips() {
		let tokens = SheetClass.allTokens()
		#expect(tokens.count == SheetClass.allCount)
		for token in tokens {
			#expect(Self.tokenClass(SheetClass(token)) == token)
		}
	}
}
