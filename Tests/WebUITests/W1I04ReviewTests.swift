import Testing
import WebUI
import WebUIWire

// w1-i04 hostile review: c5 §3.1.2/§3.7, b33.
//
// a string door takes a seed, never a spelling: `ComponentID(seed:)` folds
// every string, including one shaped like an `i-<8 base36>` minted id. the
// rendered-spelling decoder is `ComponentID?(domID:)`, a separate door.

@Suite("w1 i04 review")
struct W1I04ReviewTests {
	@Test("the wired string door seeds a minted-looking string instead of decoding it")
	func wiredControlAttributesSeeds() async {
		let router = EventRouter()
		let context = RenderContext(router: router)
		let spelling = "i-00000000"
		let seeded = ComponentID(seed: spelling)
		#expect(seeded.value != spelling, "the seed must fold, not decode")

		let attrs = RenderContext.$current.withValue(context) {
			wiredControlAttributes(id: spelling, outcome: { _ in .fragments([FragmentUpdate(id: "hit", html: "hit")]) })
		}
		#expect(
			attrs.contains("data-component-id=\"\(seeded.value)\""),
			"got: \(attrs) (expected the seeded spelling \(seeded.value))"
		)
		#expect(!attrs.contains("data-component-id=\"\(spelling)\""), "got: \(attrs)")

		let updates = await router.handle(EventData(component: seeded, event: .click))
		#expect(
			updates.contains(FragmentUpdate(id: "hit", html: "hit")),
			"the seeded frame did not fire: \(updates)"
		)
	}

	@Test("the attribute-list and outcome string doors seed the same identity")
	func otherStringDoorsSeed() {
		let spelling = "i-00000000"
		let seeded = ComponentID(seed: spelling)
		let context = RenderContext(router: EventRouter())

		let listHTML = RenderContext.$current.withValue(context) {
			Element(.button, wiredControlAttributeList(id: spelling, event: .click, outcome: { _ in .fragments([]) })).markup.html
		}
		#expect(
			listHTML.contains("data-component-id=\"\(seeded.value)\""),
			"got: \(listHTML)"
		)

		let outcomeAttrs = RenderContext.$current.withValue(context) {
			wiredControlAttributes(id: spelling, outcome: { _ in .refresh })
		}
		#expect(
			outcomeAttrs.contains("data-component-id=\"\(seeded.value)\""),
			"got: \(outcomeAttrs)"
		)
	}

	@Test("the modifier and primitive string doors seed a minted-looking id")
	func modifierAndPrimitiveSeed() {
		let spelling = "i-00000000"
		let seeded = ComponentID(seed: spelling)
		let context = RenderContext(router: EventRouter())

		let html = RenderContext.$current.withValue(context) {
			Div { Text("Go") }.onClick(id: spelling) {}.markup.html
		}
		#expect(html.contains("data-component-id=\"\(seeded.value)\""), "got: \(html)")

		let selectHTML = RenderContext.$current.withValue(context) {
			Select(id: spelling, options: [SelectOption(value: "v", label: "V")], onChange: { _ in })
				.markup.html
		}
		#expect(selectHTML.contains("data-component-id=\"\(seeded.value)\""), "got: \(selectHTML)")
	}
}
