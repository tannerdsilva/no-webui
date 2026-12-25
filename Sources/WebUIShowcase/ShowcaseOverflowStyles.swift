import WebUI

// MARK: - demo-scope overflow guard (D-C7)
//
// the showcase's demo cards are design-system `.card`s, which clip
// (`overflow: hidden`) — so a demo wider than the card (the badge row, the kbd
// row, the navbar, the menu, the interactive table, the attachment chip) was cut
// off below 375 px with no way to reach it (measured: 81 clipped elements at
// 375 px, 117 at 320 px). the page's own demo-scope css makes the card BODY a
// horizontal scroll container instead: the card keeps its rounded clip and its
// title stays put, the demo body scrolls — the same contract `.table-wrap` and
// `.chart__plot` already ship. the body is a flex item of the card's vstack, so
// `min-width: 0` lets it shrink to the card; `max-width: 100%` covers the
// non-flex case. the card-variant demos inside a body (`card--hover` /
// `--compact` / `--disabled`) keep their natural width instead of being squeezed
// below their content — the body scrolls to them. the horizontal card demo is
// stretched to the body's width by its vstack, so its two-column grid clipped
// at 320 px: `min-width: min-content` keeps it at its intrinsic floor and the
// body scrolls instead.
//
// demo scope only: this rides the document's `rawStyles:` beside
// `ShowcaseStyles.narrowCSS`, and targets `.demo-card-body` inside
// `.showcase-content` — no product page renders either. the pinned shared sheet
// (`designer/assets/design-system.css`) is untouched.
enum ShowcaseOverflowStyles {
	/// the raw css payload, comment-free (it ships inside the page's `<style>`).
	static let rawCSS: String = """
	.showcase-content .demo-card-body {
	  overflow-x: auto;
	  min-width: 0;
	  max-width: 100%;
	}
	.showcase-content .demo-card-body .card {
	  flex-shrink: 0;
	}
	.showcase-content .demo-card-body .card--horizontal {
	  min-width: min-content;
	}
	"""
}
