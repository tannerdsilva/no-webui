import WebUI

// the hydration gate's own class vocabulary.
//
// none of these selectors is declared by `design-system.css`: the gate's rules
// live in the smoke page's own stylesheet, which this view must not depend on
// (it stays inside the render core, no design-system target, no rawdog). so
// there is no `SheetClass` token to name and a file-local `CSSClass` enum is
// the sanctioned pattern — the strings are spelled once, here, and the view
// names tokens.

/// the gate's unstyled class vocabulary, exactly as its stylesheet spells it.
private enum HydrationClass: String, Sendable, CSSClass {
	case smoke
	case header = "smoke__header"
	case subtitle = "smoke__subtitle"
	case content = "smoke__content"
	case card = "smoke__card"
	case counter = "counter-value"
	case pill
}

/// the baseline view both hosts render for the hydration gate. built from
/// WebUICore primitives, layouts, and icons only (no design-system targets,
/// no rawdog) so the wasm client links nothing beyond the render core. the
/// p2 vertical enables live handlers on this page; the p1 shape proves
/// byte-identity across hosts for the same state.
package struct HydrationViewModel: Sendable, Equatable {
	package var count: Int
	package var query: String
	package init(count: Int = 3, query: String = "swift") {
		self.count = count
		self.query = query
	}
}

package struct HydrationView: View {
	package let model: HydrationViewModel
	package init(model: HydrationViewModel = HydrationViewModel()) {
		self.model = model
	}

	package var body: some View {
		Div(class: ClassName(HydrationClass.smoke)) {
			Header(class: ClassName(HydrationClass.header)) {
				Heading("Hydration Gate — client render core", level: .h1)
				Div(class: ClassName(HydrationClass.subtitle)) {
					Text("the same WebUICore render() output on both hosts.")
				}
			}
			Main(class: ClassName(HydrationClass.content)) {
				Div(class: ClassName(HydrationClass.card)) {
					Heading("Counter", level: .h3)
					Div(id: "counter-value", class: ClassName(HydrationClass.counter)) {
						Text("\(model.count)")
					}
					Span(class: ClassName(HydrationClass.pill)) {
						WebUIIcon(.star, size: .small)
						Text("same bytes")
					}
				}
				Div(class: ClassName(HydrationClass.card)) {
					Heading("Search (p2 vertical)", level: .h3)
					Input(id: "search", placeholder: "filter…", type: .text, value: model.query)
				}
				Div(class: ClassName(HydrationClass.card)) {
					Heading("Table (primitives)", level: .h3)
					Table(
						headers: ["name", "region", "p95"],
						rows: [
							[Text("web"), Text("us-east-1"), Text("42 ms")],
							[Text("api"), Text("eu-west-2"), Text("18 ms")]
						]
					)
				}
			}
		}
	}
}
