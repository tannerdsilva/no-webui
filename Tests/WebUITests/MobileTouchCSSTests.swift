import Testing
import WebUI
import WebUIDesignSystem

// the mobile/iOS touch contract of the served design sheet: the calendar nav
// strip (not a crushed 2rem box), the content-first shell placement, the
// coarse-pointer 44 px / 16 px floor, `touch-action: manipulation` on every
// interactive control, and hover paint guarded behind a hover-capable pointer.
//
// every assertion reads the SERVED bytes (`DesignSystemAssets.minifiedCss`),
// not the working file: the minified spelling is what a browser receives.

@Suite("Mobile touch CSS")
struct MobileTouchCSSTests {

	private var served: String { DesignSystemAssets.minifiedCss }

	@Test("the calendar nav row is a flex strip, not a crushed 2rem box")
	func calendarNavIsAStrip() {
		#expect(
			served.contains(".calendar__nav{display:inline-flex;align-items:center;gap:var(--space-1)}"),
			"the nav wrapper must lay its three buttons out in a row"
		)
		// the 14.1 bug: the wrapper itself carried the button box
		#expect(!served.contains(".calendar__nav{width:2rem"), "the 2rem grid box must be gone")
		#expect(
			served.contains(".calendar__nav>button{min-width:2.25rem;min-height:2.25rem"),
			"each nav button carries its own box"
		)
		#expect(served.contains(".calendar__today{margin-inline-start:auto;align-self:center;width:auto"))
	}

	@Test("the calendar grid grows to the cardless width below 640px")
	func calendarGrowsOnMobile() {
		let media = try? #require(served.range(of: "@media (max-width:640px){").map { String(served[$0.lowerBound...]) })
		let tail = media ?? ""
		#expect(tail.contains(".calendar{width:100%;padding:var(--space-2)}"), "got: \(tail.prefix(200))")
		#expect(tail.contains(".calendar__grid{gap:2px}"))
		#expect(tail.contains(".calendar__day{min-height:2.75rem;align-items:center;justify-content:center}"))
	}

	@Test("content-first shell paints the rail left while main leads the DOM")
	func contentFirstShell() {
		#expect(served.contains(".app-shell--content-first .app-shell__sidebar{grid-column:1;grid-row:1}"))
		#expect(served.contains(".app-shell--content-first .app-shell__main{grid-column:2;grid-row:1}"))
		// stacked below 768px: rail first row, main second
		#expect(served.contains(".app-shell--content-first .app-shell__main{grid-column:1;grid-row:2}"))
	}

	@Test("every interactive control declares touch-action: manipulation")
	func touchActionIsUniversal() {
		#expect(served.contains("touch-action:manipulation"))
		#expect(served.contains("-webkit-tap-highlight-color:transparent"))
		// the selector names every interactive family, not only buttons
		#expect(served.contains("a,button,summary,input,select,textarea,label,[role=\"button\"],[tabindex]{touch-action:manipulation"))
	}

	@Test("bare selects keep a usable height on WebKit")
	func bareSelectMinimumHeight() {
		#expect(served.contains("select:not(.select){min-height:2.5rem;line-height:1.4}"))
	}

	@Test("coarse pointers get 16px fields and 44px targets")
	func coarsePointerFloor() {
		let start = served.range(of: "@media (pointer:coarse){")
		#expect(start != nil, "the coarse-pointer block must ship")
		guard let start else { return }
		let block = String(served[start.lowerBound...])
		#expect(block.contains("input,select,textarea,.search-field__input{font-size:1rem;min-height:2.75rem}"))
		#expect(block.contains(".calendar__day"))
		#expect(block.contains(".bell"))
		#expect(block.contains(".dropdown__trigger"))
		#expect(block.contains(".tabs__tab"))
		#expect(block.contains(".stepper__btn"))
		#expect(block.contains("min-width:2.75rem"))
		#expect(block.contains("input[type=checkbox],input[type=radio]{width:1.375rem;height:1.375rem}"))
	}

	@Test("hover paint is guarded behind a hover-capable fine pointer")
	func hoverIsGuarded() {
		let guardRange = served.range(of: "@media (hover:hover) and (pointer:fine){")
		#expect(guardRange != nil, "touch-sticky hover rules must be inside a hover-capability query")
		guard let guardRange else { return }
		let tail = String(served[guardRange.lowerBound...])
		#expect(tail.contains(".calendar__day:hover{background:var(--color-bg-subtle)}"))
		#expect(tail.contains(".calendar__nav>button:hover"))
		#expect(tail.contains(".pagination__btn:hover:not(:disabled)"))
		#expect(tail.contains(".theme-toggle__btn:hover{color:var(--color-text)}"))
		#expect(tail.contains(".kanban__card:hover{box-shadow:var(--shadow-md)}"))

		// each of those selectors appears exactly once: no unguarded twin stays
		// behind to stick after a tap.
		for selector in [
			".calendar__day:hover",
			".pagination__btn:hover:not(:disabled)",
			".theme-toggle__btn:hover",
			".kanban__card:hover",
		] {
			#expect(occurrences(of: selector, in: served) == 1, "\(selector) must appear once, inside the guard")
		}
	}

	@Test("tactile press feedback exists for touch, which has no hover")
	func activeFeedback() {
		#expect(served.contains(".calendar__day:active"))
		#expect(served.contains(".calendar__nav>button:active"))
		#expect(served.contains(".pagination__btn:active:not(:disabled)"))
		#expect(served.contains(".theme-toggle__btn:active"))
		#expect(served.contains(".kanban__card[data-component-id]:active"))
		#expect(served.contains("button.stat:active"))
	}

	@Test("the sheet still ships as one layer with no comments")
	func servedShape() {
		#expect(served.hasPrefix("@layer webui, webui.utilities;@layer webui.utilities{"))
		#expect(!served.contains("/*"), "served bytes carry no comments")
		#expect(served.hasSuffix("}"), "the layer block closes")
	}
}

/// how many times `needle` occurs in `haystack`.
private func occurrences(of needle: String, in haystack: String) -> Int {
	haystack.components(separatedBy: needle).count - 1
}
