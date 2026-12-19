import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// C5 invariant pins (C5-ratified §7, owner I05).
//
// every bullet is one claim the contract freezes: the deleted composite
// `.styled` fold leaves both classes and both rules, the 8-byte identity
// substrate round-trips, wired control doors seed one identity, loop scopes
// keep row ids stable, `Select.noRestore()` marks its element, and the typed
// declaration vocabulary never lies about the property it emits.

@Suite("contract C5 invariants")
struct ContractC5InvariantsTests {

	// MARK: - helpers

	/// every value of the quoted attribute `name` in `html`, in document order.
	private static func attributeValues(of name: String, in html: String) -> [String] {
		let marker = name + "=\""
		var values: [String] = []
		var rest = html[...]
		while let start = rest.range(of: marker) {
			let afterMarker = rest[start.upperBound...]
			guard let end = afterMarker.firstIndex(of: "\"") else { break }
			values.append(String(afterMarker[..<end]))
			rest = afterMarker[end...].dropFirst()
		}
		return values
	}

	/// every `class="…"` token in `html`, split on one space, in document order.
	private static func classTokens(in html: String) -> [String] {
		attributeValues(of: "class", in: html).flatMap { value in
			value.split(separator: " ").map(String.init)
		}
	}

	// MARK: - (a) three chained styled modifiers

	@Test("three chained styled modifiers leave every w- class backed by a rule")
	func chainedStyledClassesAllHaveRules() throws {
		let first = Style([.padding(4)])
		let second = Style([.backgroundColor(.primary)])
		let third = Style([.color(.text)])
		let body = Div { Text("x") }.styled(first).styled(second).styled(third)
		let document = WebUIDocument(
			body: body,
			title: "three styled",
			includeRuntime: false,
			stylesheetURL: nil
		)
		let html = document.markup.html
		let sheet = document.harvestedManifest.compiledStyles.css

		let tokens = Self.classTokens(in: html).filter { $0.hasPrefix("w-") }
		#expect(Set(tokens).count == 3, "expected three w- classes, got \(tokens) in \(html)")
		for token in Set(tokens) {
			#expect(sheet.contains(".\(token){"), "no rule for \(token) in: \(sheet)")
			#expect(html.contains(".\(token){"), "the document carries no rule for \(token): \(html)")
		}
		#expect(document.harvestedManifest.compiledStyles.ruleCount == 3, "got: \(sheet)")

		// the fold is gone, so the three declarations stand as three attributes:
		// the class list spells them in walk order, the manifest records them in
		// walk order, and the rendered sheet emits their rules in that same order
		// so the chain cascades by attribute order.
		let expectedTokens = [first.token.cssClass, second.token.cssClass, third.token.cssClass]
		let classValues = Self.attributeValues(of: "class", in: html)
		#expect(classValues == [expectedTokens.joined(separator: " ")], "class order drifted: \(classValues)")
		#expect(document.harvestedManifest.styles.map(\.token.cssClass) == expectedTokens, "harvest order drifted: \(document.harvestedManifest.styles.map(\.token.cssClass))")

		var previous: String.Index?
		for token in expectedTokens {
			let rule = try #require(html.range(of: ".\(token){"), "no rule for \(token) in: \(html)")
			if let previous {
				#expect(previous < rule.lowerBound, "rule .\(token){ came out of walk order in: \(html)")
			}
			previous = rule.lowerBound
		}
	}

	// MARK: - (b) seeded id decodes to itself

	@Test("a seeded component id decodes back to itself")
	func seededComponentIDDecodes() throws {
		let seeded = ComponentID(seed: "x")
		let decoded = try #require(ComponentID(domID: seeded.value))
		#expect(decoded == seeded)
	}

	// MARK: - (c) seed and minted target agree

	@Test("a seeded component id equals the minted target for the same seed")
	func seededComponentIDMatchesMintedTarget() {
		#expect(ComponentID(seed: "x") == ComponentID(MintedDOMTarget("x")))
	}

	// MARK: - (d) readable ids are not minted identities

	@Test("a readable id is not a component id or a region id; a minted spelling is")
	func readableIDsAreRejected() {
		#expect(ComponentID(domID: "c0") == nil)
		#expect(ComponentID(domID: "i-00000000") != nil)
		#expect(RegionID(domID: "body") == nil)
	}

	// MARK: - (e) IDToken round trips

	@Test("an id token round-trips through its hash and its dom id")
	func idTokenRoundTrips() throws {
		let token = IDToken(seed: "c5")
		#expect(IDToken(rawHash: token.hash) == token)
		let decoded = try #require(IDToken(domID: token.domID))
		#expect(decoded.domID == token.domID)
		// i-zzzzzzzz spells 36^8 - 1, above the 2^41 ceiling minted spellings carry
		#expect(IDToken(domID: "i-zzzzzzzz") == nil)
	}

	// MARK: - (f) wired control doors seed one identity

	@Test("wiredControlAttributes emits the seeded id and routes under it")
	func wiredControlAttributesRoute() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let attrs = RenderContext.$current.withValue(context) {
			wiredControlAttributes(id: "ctrl-1", outcome: { _ in .fragments([FragmentUpdate(id: "hit", html: "hit")]) })
		}
		#expect(attrs.contains("data-component-id=\"\(ComponentID(seed: "ctrl-1").value)\""), "got: \(attrs)")

		let updates = await router.handle(EventData(component: ComponentID(seed: "ctrl-1"), event: .click))
		#expect(updates.contains(FragmentUpdate(id: "hit", html: "hit")), "the seeded frame did not fire: \(updates)")
	}

	// MARK: - (g) loop scopes

	@Test("an unkeyed ForEach in a scope mints distinct ids; a keyed ForEach keeps ids across a reorder")
	func forEachIdentitiesInScope() {
		let rows = ["a", "b", "c", "d", "e", "f"]
		let option = SelectOption(value: "opt", label: "Opt")

		let unkeyed = ForEach(rows) { _ in
			Select(options: [option], onChange: { _ in })
		}
		let unkeyedHTML = RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
			unkeyed.viewNode.idScope(41).markup.html
		}
		let unkeyedIDs = Self.attributeValues(of: "data-component-id", in: unkeyedHTML)
		#expect(unkeyedIDs.count == 6, "expected six controls, got \(unkeyedIDs) in \(unkeyedHTML)")
		#expect(Set(unkeyedIDs).count == 6, "ids collided in the scope: \(unkeyedIDs)")

		func keyedHTML(_ data: [String]) -> String {
			let keyed = ForEach(data, id: { $0 }) { row in
				Select(options: [SelectOption(value: row, label: row)], onChange: { _ in })
			}
			return RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
				keyed.viewNode.idScope(43).markup.html
			}
		}

		let forward = Self.attributeValues(of: "data-component-id", in: keyedHTML(rows))
		let reordered = Self.attributeValues(of: "data-component-id", in: keyedHTML(Array(rows.reversed())))
		#expect(forward.count == 6, "got: \(forward)")
		#expect(Set(forward).count == 6, "keyed ids collided: \(forward)")
		#expect(reordered == Array(forward.reversed()), "keyed ids did not survive the reorder: \(forward) vs \(reordered)")
	}

	// MARK: - (h) Select.noRestore()

	@Test("Select.noRestore() emits data-no-restore")
	func selectNoRestoreEmits() {
		let html = Select(options: [SelectOption(value: "a", label: "A")]).noRestore().markup.html
		#expect(html.contains(" data-no-restore"), "got: \(html)")
	}

	// MARK: - (i) the typed vocabulary is truthful

	@Test("every StyleDecl factory names its own cssProperty")
	func styleDeclFactoriesNameTheirProperty() {
		let declarations: [StyleDecl] = [
			.background(.backgroundRaised),
			.backgroundColor(.primary),
			.color(.primary),
			.accentColor(.primary),
			.fontSize(.xxl),
			.fontSize(.px(14)),
			.fontWeight(.semibold),
			.fontFamily(.sans),
			.fontStyle(.italic),
			.textAlign(.center),
			.gap(2),
			.gap(.px(8)),
			.padding(4),
			.padding(vertical: 2, horizontal: 4),
			.padding(.px(4)),
			.padding(.top, 2),
			.margin(2),
			.margin(.px(4)),
			.margin(.top, 2),
			.marginInlineStart(2),
			.marginInlineEnd(2),
			.width(.px(10)),
			.height(.px(10)),
			.minWidth(.px(10)),
			.minHeight(.px(10)),
			.maxWidth(.px(10)),
			.maxHeight(.px(10)),
			.top(.px(1)),
			.right(.px(1)),
			.bottom(.px(1)),
			.left(.px(1)),
			.display(.flex),
			.flex(.fill),
			.flexShrink(2),
			.flexDirection(.column),
			.flexWrap(.wrap),
			.alignItems(.center),
			.alignSelf(.center),
			.justifyContent(.center),
			.overflow(.hidden),
			.position(.relative),
			.zIndex(2),
			.border(.hairline, color: .border),
			.borderTop(.thick, color: .borderStrong),
			.borderBottom(.hairline, color: .border),
			.borderInlineStart(.px(2), color: .primary),
			.cornerRadius(.md),
			.cornerRadius(.px(4)),
			.shadow(.md),
			.shadow(x: 0, y: 1, blur: 2, color: .borderStrong),
			.clipPath(.inset(round: .full)),
			.transform(.translate(.percent(-50), .percent(-50))),
			.translate(x: .px(1), y: .px(2)),
			.scale(1.5),
			.rotate(90),
			.opacity(4),
			.blur(.rem(1)),
			.lineClamp(3),
			.boxOrient(.vertical),
			.userSelect(.none),
			.cursor(.pointer),
			.touchAction(.none),
			.outline(.solid(.hairline, .primary)),
			.lineHeight(1.5),
			.whiteSpace(.preWrap),
			.set(StyleVar<Space>("gutter", file: "c5", line: 1), 4),
			// the typed cases W1-I06 added after this suite was written.
			.borderColor(.primary),
			.textTransform(.uppercase),
			.letterSpacing(.px(1)),
			.boxSizing(.borderBox),
			.gridTemplateColumns(GridTemplate([.fr(1), .px(10), .minmax(.px(4), .auto), .repeatCount(3, .fr(1))])),
			.margin(.top, .px(2)),
			.padding(.bottom, .px(2)),
		]
		for declaration in declarations {
			#expect(
				declaration.names(declaration.cssProperty),
				"\(declaration.property) does not name \(declaration.cssProperty.rawValue)"
			)
		}
	}

	// MARK: - (j) the layout budget

	@Test("a declaration stays within the one-word layout budget")
	func styleDeclFitsTheLayoutBudget() {
		#expect(MemoryLayout<StyleDecl>.size <= 17, "size was \(MemoryLayout<StyleDecl>.size)")
		#expect(MemoryLayout<StyleDecl>.stride <= 24, "stride was \(MemoryLayout<StyleDecl>.stride)")
	}
}
