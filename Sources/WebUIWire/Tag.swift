// the element vocabulary.
//
// `Tag` is open: every html content element has a token, and a custom element
// name (`my-widget`) has an audited door. the closed enum it replaces carried
// 32 cases, so any tag it did not name forced a consumer down to
// `beginElement` — which is how one codebase grows several local `El` types.
//
// document-level tags (`html`, `head`, `body`, `title`, `meta`, `link`,
// `base`, `script`, `style`, `noscript`) stay out: `HTMLDocument` owns that
// assembly. scripting/embedding tags (`iframe`, `object`, `embed`, `param`,
// `template`, `slot`) stay out: they need `TrustedMarkup`. `svg` stays out by
// decision (D1) — it is a different namespace with its own rules.

/// the html element vocabulary: every content element as a token, plus an audited door for a custom element name.
public struct Tag: RawRepresentable, Sendable, Hashable, ExpressibleByStringLiteral, CustomStringConvertible {
	public let rawValue: String

	/// the protocol's door. delegates to the validating init — a non-failable
	/// initializer satisfies `RawRepresentable`'s failable requirement.
	public init(rawValue: String) { self.init(rawValue) }

	/// the validating door.
	///
	/// an invalid name traps on purpose: the protocol initializer cannot fail,
	/// and a silent invalid tag is worse than a loud one. `isValidElementName`
	/// is the testable surface; the trap is documented, not exercised.
	public init(_ name: String) {
		precondition(Self.isValidElementName(name), "not an html element name: \(name)")
		self.rawValue = name
	}

	public init(stringLiteral value: String) { self.init(value) }

	/// the audited door for a custom element name (`my-widget`).
	public static func custom(_ name: String) -> Tag {
		precondition(Self.isCustomElementName(name), "not a custom element name: \(name)")
		return Tag(rawValue: name)
	}

	/// whether this element has no closing tag and no children.
	public var isVoid: Bool { wireTableContains(Self.voidTable, rawValue) }

	public var description: String { rawValue }

	/// every content element, sorted by name.
	public static let all: [Tag] = contentElements.sorted().map { Tag(rawValue: $0) }

	/// the nine void elements: no closing tag, no children.
	public static let voidNames: Set<String> = [
		"area", "br", "col", "hr", "img", "input", "source", "track", "wbr",
	]

	// the two lookup tables. the vocabulary is ascii, so membership is a byte
	// compare over the same spellings the sets above carry — no `String ==`,
	// no hash probe, and one spelling per name (`EnumTableTests` pins the
	// table's entries against the sets).
	//
	// `isVoid` reads `voidTable`; `isValidElementName` reads `contentTable`.
	// both go through `wireTableContains`.

	/// the nine void element spellings, `0x00`-delimited.
	package static let voidTable: StaticString = """
	area\0br\0col\0hr\0img\0input\0source\0track\0wbr
	"""

	/// the 97 content element spellings, `0x00`-delimited, in `contentElements`
	/// order.
	package static let contentTable: StaticString = """
	address\0article\0aside\0footer\0header\0hgroup\0main\0nav\0section\0\
	blockquote\0dd\0div\0dl\0dt\0figcaption\0figure\0hr\0li\0menu\0\
	ol\0p\0pre\0search\0ul\0\
	a\0abbr\0b\0bdi\0bdo\0br\0cite\0code\0data\0dfn\0em\0i\0\
	kbd\0mark\0q\0rp\0rt\0ruby\0s\0samp\0small\0span\0strong\0\
	sub\0sup\0time\0u\0var\0wbr\0\
	del\0ins\0\
	area\0audio\0canvas\0img\0map\0picture\0source\0track\0video\0\
	caption\0col\0colgroup\0table\0tbody\0td\0tfoot\0th\0thead\0tr\0\
	button\0datalist\0fieldset\0form\0input\0label\0legend\0meter\0\
	optgroup\0option\0output\0progress\0select\0textarea\0\
	details\0dialog\0summary\0\
	h1\0h2\0h3\0h4\0h5\0h6
	"""

	/// the 97 content elements — the audited vocabulary.
	public static let contentElements: Set<String> = [
		// section
		"address", "article", "aside", "footer", "header", "hgroup", "main", "nav", "section",
		// grouping and text
		"blockquote", "dd", "div", "dl", "dt", "figcaption", "figure", "hr", "li", "menu",
		"ol", "p", "pre", "search", "ul",
		// inline text
		"a", "abbr", "b", "bdi", "bdo", "br", "cite", "code", "data", "dfn", "em", "i",
		"kbd", "mark", "q", "rp", "rt", "ruby", "s", "samp", "small", "span", "strong",
		"sub", "sup", "time", "u", "var", "wbr",
		// edits
		"del", "ins",
		// media
		"area", "audio", "canvas", "img", "map", "picture", "source", "track", "video",
		// table
		"caption", "col", "colgroup", "table", "tbody", "td", "tfoot", "th", "thead", "tr",
		// form
		"button", "datalist", "fieldset", "form", "input", "label", "legend", "meter",
		"optgroup", "option", "output", "progress", "select", "textarea",
		// disclosure
		"details", "dialog", "summary",
		// headings
		"h1", "h2", "h3", "h4", "h5", "h6",
	]

	/// a content element name, or a well-formed custom element name.
	public static func isValidElementName(_ name: String) -> Bool {
		wireTableContains(contentTable, name) || isCustomElementName(name)
	}

	/// a custom element name: a dash, a lowercase first scalar, and only
	/// `a-z`, `0-9`, `-`, `.`, `_` — never ending on a dash, dot or underscore.
	///
	/// read as utf8 bytes rather than scalars: every allowed byte is ascii, so a
	/// non-ascii byte fails the same way a scalar outside `a`…`z` does, and the
	/// loop never builds an array of scalars.
	public static func isCustomElementName(_ name: String) -> Bool {
		var sawDash = false
		var sawAny = false
		var last: UInt8 = 0
		for byte in name.utf8 {
			if !sawAny {
				guard byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") else { return false }
				sawAny = true
				last = byte
				continue
			}
			if byte == UInt8(ascii: "-") {
				sawDash = true
			} else if !((byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
				|| (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
				|| byte == UInt8(ascii: ".")
				|| byte == UInt8(ascii: "_")) {
				return false
			}
			last = byte
		}
		guard sawAny, sawDash else { return false }
		return last != UInt8(ascii: "-") && last != UInt8(ascii: ".") && last != UInt8(ascii: "_")
	}

	// MARK: - content element tokens

	// section
	public static let address = Tag(rawValue: "address")
	public static let article = Tag(rawValue: "article")
	public static let aside = Tag(rawValue: "aside")
	public static let footer = Tag(rawValue: "footer")
	public static let header = Tag(rawValue: "header")
	public static let hgroup = Tag(rawValue: "hgroup")
	public static let main = Tag(rawValue: "main")
	public static let nav = Tag(rawValue: "nav")
	public static let section = Tag(rawValue: "section")

	// grouping and text
	public static let blockquote = Tag(rawValue: "blockquote")
	public static let dd = Tag(rawValue: "dd")
	public static let div = Tag(rawValue: "div")
	public static let dl = Tag(rawValue: "dl")
	public static let dt = Tag(rawValue: "dt")
	public static let figcaption = Tag(rawValue: "figcaption")
	public static let figure = Tag(rawValue: "figure")
	public static let hr = Tag(rawValue: "hr")
	public static let li = Tag(rawValue: "li")
	public static let menu = Tag(rawValue: "menu")
	public static let ol = Tag(rawValue: "ol")
	public static let p = Tag(rawValue: "p")
	public static let pre = Tag(rawValue: "pre")
	public static let search = Tag(rawValue: "search")
	public static let ul = Tag(rawValue: "ul")

	// inline text
	public static let a = Tag(rawValue: "a")
	public static let abbr = Tag(rawValue: "abbr")
	public static let b = Tag(rawValue: "b")
	public static let bdi = Tag(rawValue: "bdi")
	public static let bdo = Tag(rawValue: "bdo")
	public static let br = Tag(rawValue: "br")
	public static let cite = Tag(rawValue: "cite")
	public static let code = Tag(rawValue: "code")
	public static let data = Tag(rawValue: "data")
	public static let dfn = Tag(rawValue: "dfn")
	public static let em = Tag(rawValue: "em")
	public static let i = Tag(rawValue: "i")
	public static let kbd = Tag(rawValue: "kbd")
	public static let mark = Tag(rawValue: "mark")
	public static let q = Tag(rawValue: "q")
	public static let rp = Tag(rawValue: "rp")
	public static let rt = Tag(rawValue: "rt")
	public static let ruby = Tag(rawValue: "ruby")
	public static let s = Tag(rawValue: "s")
	public static let samp = Tag(rawValue: "samp")
	public static let small = Tag(rawValue: "small")
	public static let span = Tag(rawValue: "span")
	public static let strong = Tag(rawValue: "strong")
	public static let sub = Tag(rawValue: "sub")
	public static let sup = Tag(rawValue: "sup")
	public static let time = Tag(rawValue: "time")
	public static let u = Tag(rawValue: "u")
	public static let `var` = Tag(rawValue: "var")
	public static let wbr = Tag(rawValue: "wbr")

	// edits
	public static let del = Tag(rawValue: "del")
	public static let ins = Tag(rawValue: "ins")

	// media
	public static let area = Tag(rawValue: "area")
	public static let audio = Tag(rawValue: "audio")
	public static let canvas = Tag(rawValue: "canvas")
	public static let img = Tag(rawValue: "img")
	public static let map = Tag(rawValue: "map")
	public static let picture = Tag(rawValue: "picture")
	public static let source = Tag(rawValue: "source")
	public static let track = Tag(rawValue: "track")
	public static let video = Tag(rawValue: "video")

	// table
	public static let caption = Tag(rawValue: "caption")
	public static let col = Tag(rawValue: "col")
	public static let colgroup = Tag(rawValue: "colgroup")
	public static let table = Tag(rawValue: "table")
	public static let tbody = Tag(rawValue: "tbody")
	public static let td = Tag(rawValue: "td")
	public static let tfoot = Tag(rawValue: "tfoot")
	public static let th = Tag(rawValue: "th")
	public static let thead = Tag(rawValue: "thead")
	public static let tr = Tag(rawValue: "tr")

	// form
	public static let button = Tag(rawValue: "button")
	public static let datalist = Tag(rawValue: "datalist")
	public static let fieldset = Tag(rawValue: "fieldset")
	public static let form = Tag(rawValue: "form")
	public static let input = Tag(rawValue: "input")
	public static let label = Tag(rawValue: "label")
	public static let legend = Tag(rawValue: "legend")
	public static let meter = Tag(rawValue: "meter")
	public static let optgroup = Tag(rawValue: "optgroup")
	public static let option = Tag(rawValue: "option")
	public static let output = Tag(rawValue: "output")
	public static let progress = Tag(rawValue: "progress")
	public static let select = Tag(rawValue: "select")
	public static let textarea = Tag(rawValue: "textarea")

	// disclosure
	public static let details = Tag(rawValue: "details")
	public static let dialog = Tag(rawValue: "dialog")
	public static let summary = Tag(rawValue: "summary")

	// headings
	public static let h1 = Tag(rawValue: "h1")
	public static let h2 = Tag(rawValue: "h2")
	public static let h3 = Tag(rawValue: "h3")
	public static let h4 = Tag(rawValue: "h4")
	public static let h5 = Tag(rawValue: "h5")
	public static let h6 = Tag(rawValue: "h6")
}
