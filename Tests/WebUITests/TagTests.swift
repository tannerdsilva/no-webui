import Testing
import WebUICore

// `Testing` vends its own `Tag` (the `.tags(...)` trait), so the element
// vocabulary is named once here instead of qualified at every call site.
private typealias Tag = WebUICore.Tag

// the element vocabulary's contract.
//
// `Tag` replaced a 32-case enum: the tokens are now an open, validated value
// type, so the tests pin the vocabulary by enumerating every token — a missing
// or typo'd declaration fails against `Tag.all`, which derives from
// `contentElements`.

@Suite("tag vocabulary")
struct TagTests {

	// MARK: - validation

	@Test func tagValidationMatrix() {
		#expect(Tag.isValidElementName("div"))
		#expect(Tag.isValidElementName("details"))
		#expect(Tag.isValidElementName("strong"))
		#expect(Tag.isValidElementName("my-widget"))

		#expect(!Tag.isValidElementName("DIV"))
		#expect(!Tag.isValidElementName(""))
		#expect(!Tag.isValidElementName("1div"))
		#expect(!Tag.isValidElementName("my widget"))
	}

	@Test func tagValidationExcludesDocumentAndEmbedding() {
		// document-level tags belong to `HTMLDocument`'s assembly, not to a component.
		for name in ["html", "head", "body", "title", "meta", "link", "base", "script", "style", "noscript"] {
			#expect(!Tag.isValidElementName(name), "\(name) is document-level")
		}
		// scripting/embedding tags need `TrustedMarkup`; `svg` is a different
		// namespace and stays out by decision (D1).
		for name in ["iframe", "object", "embed", "param", "template", "slot", "svg"] {
			#expect(!Tag.isValidElementName(name), "\(name) is not a content element")
		}
	}

	@Test func tagCustomNameShape() {
		#expect(Tag.isCustomElementName("my-widget"))
		#expect(Tag.isCustomElementName("x-foo"))
		#expect(!Tag.isCustomElementName("mywidget"))
		#expect(!Tag.isCustomElementName("My-Widget"))
		#expect(!Tag.isCustomElementName("-widget"))
		#expect(!Tag.isCustomElementName("widget-"))
		#expect(!Tag.isCustomElementName("widget-."))
		#expect(!Tag.isCustomElementName("widget-_"))
		#expect(!Tag.isCustomElementName("div"))
	}

	// MARK: - the value

	@Test func tagRawValuePath() {
		#expect(Tag("details").rawValue == "details")
		let literal: Tag = "details"
		#expect(literal == Tag.details)
		#expect(Tag("details").description == "details")
		#expect("\(Tag.span)" == "span")
		#expect(Tag(rawValue: "div").rawValue == "div")
		#expect(Tag(rawValue: "div") == Tag.div)
		#expect(Set([Tag.div, Tag(rawValue: "div")]).count == 1)
	}

	@Test func tagCustomDoor() {
		let widget = Tag.custom("my-widget")
		#expect(widget.rawValue == "my-widget")
		#expect(widget.description == "my-widget")
		#expect(!widget.isVoid)
		#expect(Tag.isValidElementName(widget.rawValue))
		#expect(Tag.custom("my-widget") == Tag(rawValue: "my-widget"))
	}

	// MARK: - the catalog

	@Test func tagCatalog() {
		#expect(Tag.all.count == 97)
		#expect(Set(Tag.all).count == 97)
		#expect(Tag.voidNames.count == 9)
		#expect(Tag.img.isVoid)
		#expect(!Tag.div.isVoid)
	}

	@Test func tagCatalogTokens() {
		let tokens: [Tag] = [
			Tag.a, Tag.abbr, Tag.address, Tag.area, Tag.article, Tag.aside, Tag.audio, Tag.b,
			Tag.bdi, Tag.bdo, Tag.blockquote, Tag.br, Tag.button, Tag.canvas, Tag.caption, Tag.cite,
			Tag.code, Tag.col, Tag.colgroup, Tag.data, Tag.datalist, Tag.dd, Tag.del, Tag.details,
			Tag.dfn, Tag.dialog, Tag.div, Tag.dl, Tag.dt, Tag.em, Tag.fieldset, Tag.figcaption,
			Tag.figure, Tag.footer, Tag.form, Tag.h1, Tag.h2, Tag.h3, Tag.h4, Tag.h5,
			Tag.h6, Tag.header, Tag.hgroup, Tag.hr, Tag.i, Tag.img, Tag.input, Tag.ins,
			Tag.kbd, Tag.label, Tag.legend, Tag.li, Tag.main, Tag.map, Tag.mark, Tag.menu,
			Tag.meter, Tag.nav, Tag.ol, Tag.optgroup, Tag.option, Tag.output, Tag.p, Tag.picture,
			Tag.pre, Tag.progress, Tag.q, Tag.rp, Tag.rt, Tag.ruby, Tag.s, Tag.samp,
			Tag.search, Tag.section, Tag.select, Tag.small, Tag.source, Tag.span, Tag.strong, Tag.sub,
			Tag.summary, Tag.sup, Tag.table, Tag.tbody, Tag.td, Tag.textarea, Tag.tfoot, Tag.th,
			Tag.thead, Tag.time, Tag.tr, Tag.track, Tag.u, Tag.ul, Tag.`var`, Tag.video,
			Tag.wbr,
		]
		#expect(tokens.count == 97)
		#expect(tokens == Tag.all)
	}

	@Test func tagContentElementsMatchAll() {
		#expect(Tag.contentElements.count == 97)
		#expect(Set(Tag.all.map(\.rawValue)) == Tag.contentElements)
		#expect(Tag.all.map(\.rawValue) == Tag.contentElements.sorted())
	}

	@Test func tagVoidNames() {
		#expect(Tag.voidNames == ["area", "br", "col", "hr", "img", "input", "source", "track", "wbr"])
		#expect(Tag.voidNames.allSatisfy { Tag.contentElements.contains($0) })
		for name in Tag.voidNames {
			#expect(Tag(rawValue: name).isVoid, "\(name) is void")
		}
		#expect(Tag.all.filter(\.isVoid).map(\.rawValue).sorted() == Tag.voidNames.sorted())
		#expect(!Tag.details.isVoid)
		#expect(!Tag.strong.isVoid)
		#expect(!Tag.label.isVoid)
	}

	@Test func tagTokensAreValidAndLowercase() {
		for tag in Tag.all {
			#expect(Tag.isValidElementName(tag.rawValue), "\(tag.rawValue) is a valid element name")
			#expect(!Tag.isCustomElementName(tag.rawValue), "\(tag.rawValue) is a content element")
			#expect(tag.rawValue == tag.rawValue.lowercased(), "\(tag.rawValue) is lowercase")
		}
	}
}
