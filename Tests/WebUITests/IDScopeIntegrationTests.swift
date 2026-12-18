import Testing
import WebUI
import WebUIWire

// the integration arm of U08: `@IDScope` and `@AnchorScope` are declared in
// `WebUIWire` and implemented by `WebUIDesignSystemMacros`. the macro-expansion
// suite (`IDScopeMacroTests`) pins the emitted text; this suite compiles the
// declarations against the real compiler, so a generated enum has to satisfy
// `DOMTarget` / `AnchorScope` for real, not merely expand to text that looks
// right.
//
// the collision claim is the whole reason a scope is a type: two enums that
// both name `case panel` must mint different tokens, and the fold must be
// `StyleHash`'s, byte for byte, or a token would differ between the host and an
// embedded wasm island.

/// one scope, the way a page declares one.
@IDScope
private enum LeftPanelScope {
	case panel
	case rail
}

/// a second scope with an identically named case: distinct only if the seed
/// carries the lexical type chain.
@IDScope
private enum RightPanelScope {
	case panel
	case rail
}

/// a nested scope, so the seed's chain is more than one component.
private struct PanelFrame {
	@IDScope
	enum Region {
		case body
		case header
	}
}

/// a camelCase anchor scope: every case name maps to a kebab-case slug.
@AnchorScope
private enum DocsSection {
	case typography
	case dataNav
	case apiReference
}

/// an explicit raw value is rendered verbatim, never kebab-cased.
@AnchorScope
private enum DeepLink: String {
	case top = "page-top"
	case faq = "FrequentlyAsked"
}

/// read a target through the protocol, so the conformance is what compiles.
private func domTargetToken(_ target: some DOMTarget) -> IDToken { target.token }
private func domTargetID(_ target: some DOMTarget) -> String { target.idToken }
private func anchorSlug(_ scope: some AnchorScope) -> String { scope.fragmentSlug }

/// every quoted `data-component-id` value in `html`, in document order.
private func componentIDs(in html: String) -> [String] {
	let marker = "data-component-id=\""
	var values: [String] = []
	var rest = html[...]
	while let start = rest.range(of: marker) {
		let after = rest[start.upperBound...]
		guard let end = after.firstIndex(of: "\"") else { break }
		values.append(String(after[..<end]))
		rest = after[end...].dropFirst()
	}
	return values
}

/// `StyleHash` folded over one seed text: the macro's arithmetic, at runtime.
///
/// `combine(_ text:)` folds the utf8 bytes and then the `0xff` terminator, which
/// is exactly what the macro's own fold does, so this is the reference the
/// generated constant has to equal.
private func styleHash(_ seed: String) -> UInt64 {
	var hash = StyleHash()
	hash.combine(seed)
	return hash.state
}

@Suite("IDScope integration")
struct IDScopeIntegrationTests {

	// MARK: - zero collision

	@Test("two IDScope enums that both name `panel` mint distinct tokens")
	func identicallyNamedCasesStayDistinct() {
		#expect(LeftPanelScope.panel.token != RightPanelScope.panel.token)
		#expect(LeftPanelScope.panel.token.hash != RightPanelScope.panel.token.hash)
		#expect(LeftPanelScope.panel.idToken != RightPanelScope.panel.idToken)
		// the sibling case inside the same scope is distinct too, and one case
		// reads the same token on every pass: the mint is a pure constant.
		#expect(LeftPanelScope.panel.token != LeftPanelScope.rail.token)
		#expect(LeftPanelScope.panel.token == LeftPanelScope.panel.token)
	}

	@Test("a nested scope folds the whole lexical type chain, not just its own name")
	func nestedScopeFoldsTheChain() {
		#expect(PanelFrame.Region.body.token.hash == styleHash("PanelFrame.Region.body"))
		#expect(PanelFrame.Region.body.token != PanelFrame.Region.header.token)
	}

	// MARK: - the fold

	@Test("every generated constant equals the StyleHash fold over its lexical seed")
	func generatedConstantEqualsTheRuntimeFold() {
		#expect(LeftPanelScope.panel.token.hash == styleHash("LeftPanelScope.panel"))
		#expect(LeftPanelScope.rail.token.hash == styleHash("LeftPanelScope.rail"))
		#expect(RightPanelScope.panel.token.hash == styleHash("RightPanelScope.panel"))
		#expect(PanelFrame.Region.header.token.hash == styleHash("PanelFrame.Region.header"))
	}

	@Test("a generated token is a fold, not a spelling: no dom id is hashed into it")
	func tokenIsNotTheDomIDHash() {
		// `MemoryLayout` pins the generated `switch` to returning a word: there is
		// no room for a string in what a case carries.
		#expect(MemoryLayout<IDToken>.size == 8)
		#expect(MemoryLayout<IDToken>.stride == 8)
		// and the value is the seed's fold, not the hash of the rendered id, so the
		// emitted arm is a constant rather than a string run through a hasher.
		let token = LeftPanelScope.panel.token
		#expect(token.hash != styleHash(token.domID))
		#expect(token.hash == styleHash("LeftPanelScope.panel"))
		#expect(token.domID == token.domID)
		#expect(token.domID.hasPrefix("i-"))
		#expect(token.domID.count == 10)
	}

	// MARK: - the conformance

	@Test("a generated IDScope enum reads through DOMTarget")
	func generatedConformanceReadsThroughDOMTarget() {
		// `token` is the macro's member witness; `idToken` is the protocol's own
		// default (`token.domID`), which the empty extension must therefore inherit.
		#expect(domTargetToken(LeftPanelScope.rail) == LeftPanelScope.rail.token)
		#expect(domTargetID(LeftPanelScope.rail) == LeftPanelScope.rail.token.domID)
		#expect(domTargetID(RightPanelScope.rail) != domTargetID(LeftPanelScope.rail))
	}

	// MARK: - anchors

	@Test("@AnchorScope kebab-cases every case name")
	func anchorScopeKebabsCaseNames() {
		#expect(anchorSlug(DocsSection.typography) == "typography")
		#expect(anchorSlug(DocsSection.dataNav) == "data-nav")
		#expect(anchorSlug(DocsSection.apiReference) == "api-reference")
	}

	@Test("@AnchorScope renders an explicit raw value verbatim")
	func anchorScopeHonorsExplicitRawValue() {
		#expect(anchorSlug(DeepLink.top) == "page-top")
		#expect(anchorSlug(DeepLink.faq) == "FrequentlyAsked")
		#expect(DeepLink.top.fragmentSlug != DocsSection.dataNav.fragmentSlug)
	}

	// MARK: - public identity doors

	@Test("a generated token composes with the public IDToken, ComponentID and RegionID doors")
	func generatedTokenComposesWithPublicIdentityDoors() {
		// this target imports WebUIWire without @testable, so every door below
		// compiles only when the macro's expansion names public IDToken API.
		let token = LeftPanelScope.panel.token
		#expect(IDToken(rawHash: token.hash) == token)
		#expect(token == IDToken(seed: "LeftPanelScope.panel"))

		let component = ComponentID(LeftPanelScope.panel)
		#expect(component.token == token)
		#expect(component.value == token.domID)
		#expect(component == ComponentID(token))
		#expect(ComponentID(domID: token.domID) == component)
		#expect(component != ComponentID(RightPanelScope.panel))

		let region = RegionID(LeftPanelScope.panel)
		#expect(region.token == token)
		#expect(region.rawValue == token.domID)
		#expect(region == RegionID(token))
		#expect(RegionID(domID: token.domID) == region)
		#expect(region != RegionID(RightPanelScope.panel))
	}

	@Test("loop salts inside an @IDScope region stay distinct")
	func loopSaltsInsideIDScopeRegionStayDistinct() {
		let option = SelectOption(value: "a", label: "A")
		let body = Div {
			ForEach(0..<3) { _ in
				Select(options: [option], onChange: { _ in })
			}
		}.region(LeftPanelScope.panel)
		let html = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			body.markup.html
		}
		#expect(LeftPanelScope.panel.idToken == LeftPanelScope.panel.token.domID)
		#expect(html.contains("id=\"\(LeftPanelScope.panel.idToken)\""), "the @IDScope region lost its token id: \(html)")
		let ids = componentIDs(in: html)
		#expect(ids.count == 3, "expected three loop controls, got \(ids) in \(html)")
		#expect(Set(ids).count == 3, "loop rows inside the region collided: \(ids)")
		for index in 0..<3 {
			let expected = IDToken.root.child(UInt64(index)).child(0).domID
			#expect(html.contains("data-component-id=\"\(expected)\""), "row \(index) lost its index salt: \(html)")
		}
		#expect(!ids.contains(LeftPanelScope.panel.token.domID), "a loop row reused the region id: \(ids)")
	}
}
