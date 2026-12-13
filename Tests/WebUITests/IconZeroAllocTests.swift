import Foundation
import Testing
import WebUI

// MARK: - Icon zero-alloc emission
//
// the icon renderer streams compile-time bytes: the size's svg prefix, the aria
// pair and the glyph body all go straight into the render buffer, and no
// `String` is built per icon. the oracle for "same bytes" is the renderer this
// replaced — one composed `String` from the catalog's `body` plus `Aria` — so
// every assertion compares against that composition rather than against a
// fixture that could drift with it.

/// the pre-slice renderer, recomposed: the exact bytes `WebUIIcon` emitted when
/// it interpolated one `String` per icon.
private func composedIconMarkup(_ name: IconName, size: IconSize, title: String?) -> String {
	let classes = size == .slot ? "icon" : "icon icon--\(size.rawValue)"
	let dimensions = size == .slot ? "" : " width=\"\(size.em)\" height=\"\(size.em)\""
	let aria: String
	if let title, !title.isEmpty {
		aria = Aria.attributes([.label(title)], role: .img)
	} else {
		aria = Aria.hidden(.yes).render()
	}
	return "<svg class=\"\(classes)\" viewBox=\"0 0 24 24\"\(dimensions) fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"\(aria)>\(name.body)</svg>"
}

@Suite("Icon zero-alloc emission")
struct IconZeroAllocTests {
	/// six glyphs the size x title matrix covers: single-path, multi-element,
	/// a reserved-word case name, and a glyph whose body carries decimals.
	static let samples: [IconName] = [.search, .trash, .inbox, .heart, .`repeat`, .alertTriangle]

	@Test("every size x title state is byte-identical to the composed renderer")
	func sizeAndTitleMatrix() {
		for name in Self.samples {
			for size in IconSize.allCases {
				for title in [nil, "Delete"] as [String?] {
					let streamed = WebUIIcon(name, size: size, title: title).markup.html
					let composed = composedIconMarkup(name, size: size, title: title)
					#expect(streamed == composed, "\(name.rawValue) at \(size.rawValue) title=\(title ?? "none")")
				}
			}
		}
	}

	@Test("every catalog glyph renders identically at every size")
	func fullCatalogParity() {
		for name in IconName.allCases {
			for size in IconSize.allCases {
				let streamed = WebUIIcon(name, size: size).markup.html
				#expect(streamed == composedIconMarkup(name, size: size, title: nil), "\(name.rawValue) at \(size.rawValue)")
			}
		}
	}

	@Test("the static jump table carries every catalog body byte-for-byte")
	func staticBodyMatchesCatalog() {
		for name in IconName.allCases {
			let body = name.body
			#expect(String(describing: name.staticBody) == body, "staticBody drifted for \(name.rawValue)")
			#expect(WebUIIcons.meta(for: name)?.body == body, "catalog body drifted for \(name.rawValue)")
		}
	}

	@Test("the generated case count matches the manifest")
	func catalogIntegrity() throws {
		let manifest = try loadIconManifest()
		#expect(IconName.allCases.count == manifest.icons.count)
		#expect(WebUIIcons.count == manifest.icons.count)
		#expect(IconName.allCases.count == WebUIIcons.all.count)
	}

	@Test("a title carrying markup metacharacters is escaped exactly as before")
	func titleEscaping() {
		let title = "a \"quoted\" <b> & 'single' — ünïcode"
		let html = WebUIIcon(.search, title: title).markup.html
		#expect(html == composedIconMarkup(.search, size: .medium, title: title))
		#expect(html.contains("aria-label=\"a &quot;quoted&quot; &lt;b&gt; &amp; &#39;single&#39; — ünïcode\""))
		#expect(!html.contains("<b>"))
	}

	@Test("an empty title is decorative, not an empty label")
	func emptyTitleStaysDecorative() {
		let html = WebUIIcon(.search, title: "").markup.html
		#expect(html == composedIconMarkup(.search, size: .medium, title: ""))
		#expect(html.contains("aria-hidden=\"true\""))
		#expect(!html.contains("aria-label"))
	}
}
