// MARK: - IconSize

/// Semantic icon sizes. `.medium` maps to the base `1em` (scales with the
/// surrounding font); the others are multiples of that, so an icon always
/// sits in proportion to its text context (deference).
public enum IconSize: String, CaseIterable, Sendable {
	case small = "sm"
	case medium = "md"
	case large = "lg"
	case extraLarge = "xl"
	/// No explicit size — the icon takes the size of its container slot
	/// (the component's icon-slot CSS). Use for icons placed inside a
	/// fixed-size slot like an alert, tree, or empty state.
	case slot = "slot"

	/// The size class appended to `icon` (or just `icon` for `.slot`).
	public var suffixClass: String {
		switch self {
		case .slot: return "icon"
		default: return "icon--\(rawValue)"
		}
	}

	/// `1em` for the base size, a multiple otherwise.
	public var em: String {
		switch self {
		case .small: return "0.75em"
		case .medium, .slot: return "1em"
		case .large: return "1.25em"
		case .extraLarge: return "1.5em"
		}
	}
}

// MARK: - WebUIIcon

/// A typed icon rendered as a self-contained inline `<svg>`. The glyph is
/// stroke-based and inherits `currentColor`, so it picks up the surrounding
/// text color by default and can be recolored with `.foregroundColor(_:)`.
///
/// The geometry (path/circle/line/...) comes from the generated catalog, so a
/// single icon can be emitted inline without shipping a separate asset.
///
/// The svg carries its size twice: the `icon--<size>` class, and the same
/// `IconSize.em` pair as `width`/`height` *presentation attributes*. The
/// attributes sit at specificity 0, so every stylesheet rule still wins — they
/// only bound the glyph on a page that forgot the design-system sheet. `.slot`
/// emits neither dimension: its size is the container slot's contract.
public struct WebUIIcon: View, ArenaBackedView {
	public let name: IconName
	public let size: IconSize
	public let title: String?

	public init(_ name: IconName, size: IconSize = .medium, title: String? = nil) {
		self.name = name
		self.size = size
		self.title = title
	}

	/// this icon's node: the same bytes, plus the document fact they carry.
	///
	/// the closure writes the `<svg class="icon …">` itself, so the render walk
	/// never sees the class on an attribute bag — and `usesIcons` (what the
	/// "framework markup without stylesheet" diagnostic reads) was therefore
	/// false for every page whose only icon was this type. the site claims the
	/// mark instead of the walk scanning bytes: the typed door for a fact the
	/// icon already knows.
	public var viewNode: ViewNode {
		ViewNode.rawRender(marking: .icons) { buffer, _ in render(into: &buffer) }
	}

	/// stream the icon's bytes: the size spelling and the aria pair are
	/// compile-time data, the glyph is the generated `staticBody`, and nothing
	/// on this path builds a `String` — an 80-icon showcase allocates nothing
	/// per icon.
	public func render(into buffer: inout HTMLBuffer) {
		appendStatic(iconSVGPrefix(for: size), into: &buffer)
		appendIconAria(title: title, into: &buffer)
		appendStatic(">", into: &buffer)
		name.staticBody.withUTF8Buffer { buffer.appendBytes($0) }
		appendStatic("</svg>", into: &buffer)
	}
}

/// The root `class` attribute value for an icon of the given size.
func iconClass(for size: IconSize) -> String {
	size == .slot ? "icon" : "icon icon--\(size.rawValue)"
}

/// The fallback dimension attributes for an icon of the given size: the em pair
/// as presentation attributes, or nothing for `.slot` (whose contract is the
/// container slot).
///
/// presentation attributes sit at specificity 0 in the author origin, so every
/// stylesheet rule still wins — `.icon--*`, a consumer override, and
/// `.fill-slot > svg.icon { width:100% }` all keep their say. the attributes
/// exist so a page that forgot the design-system sheet renders bounded glyphs
/// instead of container-sized ones (measured: 240-718 px before the fallback).
func iconDimensionAttributes(for size: IconSize) -> String {
	size == .slot ? "" : " width=\"\(size.em)\" height=\"\(size.em)\""
}

// MARK: - static svg framing

/// append compile-time bytes: no `String` is built on the way.
///
/// `HTMLBuffer`'s own `StaticString` writer is the wire leaf's surface and
/// lands separately; until then the bytes ride the public `appendBytes` door,
/// which copies them straight into the buffer's storage.
@inline(__always)
private func appendStatic(_ text: StaticString, into buffer: inout HTMLBuffer) {
	text.withUTF8Buffer { buffer.appendBytes($0) }
}

/// the bytes before an icon's aria pair, per size: the root `class` list, the
/// `viewBox`, the fallback `width`/`height` pair (absent for `.slot`), and the
/// stroke presentation attributes.
///
/// compile-time data for the same reason the glyph bodies are, and the exact
/// bytes `iconClass(for:)` + `iconDimensionAttributes(for:)` compose, in the
/// same order — `IconSizeModifier`'s retarget scan anchors on the `viewBox`
/// and ` fill="none"` pair these carry.
@inline(__always)
private func iconSVGPrefix(for size: IconSize) -> StaticString {
	switch size {
	case .small: return "<svg class=\"icon icon--sm\" viewBox=\"0 0 24 24\" width=\"0.75em\" height=\"0.75em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\""
	case .medium: return "<svg class=\"icon icon--md\" viewBox=\"0 0 24 24\" width=\"1em\" height=\"1em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\""
	case .large: return "<svg class=\"icon icon--lg\" viewBox=\"0 0 24 24\" width=\"1.25em\" height=\"1.25em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\""
	case .extraLarge: return "<svg class=\"icon icon--xl\" viewBox=\"0 0 24 24\" width=\"1.5em\" height=\"1.5em\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\""
	case .slot: return "<svg class=\"icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\""
	}
}

/// the aria pair an icon carries: ` aria-hidden="true"` for a decorative
/// glyph, ` role="img" aria-label="…"` when a title is given. a titled icon's
/// label is html-escaped byte-wise straight into the buffer.
@inline(__always)
private func appendIconAria(title: String?, into buffer: inout HTMLBuffer) {
	guard let title, !title.isEmpty else {
		appendStatic(" aria-hidden=\"true\"", into: &buffer)
		return
	}
	appendStatic(" role=\"img\" aria-label=\"", into: &buffer)
	appendHTMLEscaped(title, into: &buffer)
	appendStatic("\"", into: &buffer)
}

/// append `text` html-escaped, with no intermediate `String` in either branch.
///
/// the five characters html escaping rewrites are all ascii and no utf-8
/// continuation byte can be one of them, so a byte scan sees exactly what a
/// scalar scan sees — the same argument `appendEscapedFast` makes. the common
/// case (nothing to escape) is one verbatim append of the whole view.
@inline(__always)
private func appendHTMLEscaped(_ text: String, into buffer: inout HTMLBuffer) {
	var escaping = false
	for byte in text.utf8 where isHTMLEscapedByte(byte) {
		escaping = true
		break
	}
	guard escaping else {
		buffer.appendBytes(text.utf8)
		return
	}
	for byte in text.utf8 {
		switch byte {
		case UInt8(ascii: "&"): appendStatic("&amp;", into: &buffer)
		case UInt8(ascii: "<"): appendStatic("&lt;", into: &buffer)
		case UInt8(ascii: ">"): appendStatic("&gt;", into: &buffer)
		case UInt8(ascii: "\""): appendStatic("&quot;", into: &buffer)
		case UInt8(ascii: "'"): appendStatic("&#39;", into: &buffer)
		default: buffer.appendBytes(CollectionOfOne(byte))
		}
	}
}

/// one of the five bytes html escaping rewrites.
@inline(__always)
private func isHTMLEscapedByte(_ byte: UInt8) -> Bool {
	byte == UInt8(ascii: "&") || byte == UInt8(ascii: "<") || byte == UInt8(ascii: ">")
		|| byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'")
}

// MARK: - WebUIIconCustom

/// An icon supplied by the caller (your own path data) rather than the
/// catalog. The body is allowlist-sanitized before emission (`IconSanitizer`):
/// only geometry elements and stroke/fill presentation attributes re-emit —
/// script, event handlers, url-bearing attributes, and embedded documents are
/// dropped by construction, so free-form geometry can never become a vector.
public struct WebUIIconCustom: View, ArenaBackedView {
	public let name: String
	public let body: String
	public let size: IconSize
	public let title: String?

	/// - Parameters:
	///   - name: a stable, identifier-safe key (used only for the `data-icon`
	///     attribute, never for routing).
	///   - body: the inner SVG geometry, e.g. `"<path d=\"M12 2l...\"/>"`.
	///   - size: semantic size.
	///   - title: accessible label; omit for decorative icons.
	public init(name: String, body: String, size: IconSize = .medium, title: String? = nil) {
		self.name = name
		self.body = IconSanitizer.sanitize(body)
		self.size = size
		self.title = title
	}

	/// this icon's node: the catalog icon's node with the caller's geometry —
	/// the same bytes, and the same `icon` claim, because the class the closure
	/// writes is the framework's own whatever the geometry is.
	public var viewNode: ViewNode {
		ViewNode.rawRender(marking: .icons) { buffer, _ in render(into: &buffer) }
	}

	public func render(into buffer: inout HTMLBuffer) {
		let classes = iconClass(for: size)
		var aria: String
		if let title, !title.isEmpty {
			aria = Aria.attributes([.label(title)], role: .img)
		} else {
			aria = Aria.hidden(.yes).render()
		}
		let dataIcon = " data-icon=\"\(htmlEscape(name))\""
		buffer.append("<svg class=\"\(classes)\" viewBox=\"0 0 24 24\"\(iconDimensionAttributes(for: size)) fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"\(dataIcon)\(aria)>\(body)</svg>")
	}
}

// MARK: - IconSanitizer

/// Parse-and-reemit sanitizer for caller-supplied SVG geometry. Catalog icons
/// are generated and trusted; only `WebUIIconCustom` funnels user input here.
///
/// the previous implementation was a string-regex denylist — the same class
/// the fragment sanitizer was rebuilt to eliminate (a regex pass runs before
/// the browser's tokenizer decodes entities and quoting, so whitespace- and
/// entity-obfuscated `javascript:`/`data:` schemes slip through). this pass
/// is a real by-construction allowlist:
///
/// - only geometry elements re-emit (`path`, `line`, `circle`, ...); every
///   other element — `script`, `a`, `use`, `image`, `foreignObject`, ... — is
///   dropped along with its text content;
/// - only geometry/stroke/fill presentation attributes survive, so `href`/
///   `src`/`xlink:href`/`formaction`/`style` and every `on*` handler are
///   absent from the allowlist rather than merely scrubbed;
/// - attribute values are html-escaped on emission (entities cannot smuggle
///   scheme obfuscation through), and any value containing `url(` (external
///   paint-server / filter references) is dropped;
/// - output is always well-formed self-closing tags.
public enum IconSanitizer {
	/// elements allowed through the tokenizer.
	private static let allowedElements: Set<String> = [
		"path", "line", "circle", "rect", "polyline", "polygon", "ellipse",
	]

	/// attributes allowed on allowed elements. geometry + stroke/fill
	/// presentation only — no url-bearing or handler attributes exist in the
	/// allowlist at all.
	private static let allowedAttributes: Set<String> = [
		"d", "cx", "cy", "r", "x", "y", "x1", "y1", "x2", "y2",
		"width", "height", "rx", "ry", "points",
		"stroke", "stroke-width", "stroke-linecap", "stroke-linejoin",
		"stroke-dasharray", "stroke-dashoffset", "stroke-miterlimit",
		"stroke-opacity", "fill", "fill-opacity", "fill-rule",
		"opacity", "transform", "vector-effect", "color",
	]

	/// Foundation-free stand-in for `localizedCaseInsensitiveContains("url(")`:
	/// case-insensitive scan of an attribute value for an external
	/// paint-server / filter reference. for the ASCII `url(` probe,
	/// `lowercased().contains` is behavior-identical to Foundation's localized
	/// compare (both match every casing — `URL(`, `Url(`, `uRl(`, …).
	private static func hasURLReference(_ value: String) -> Bool {
		value.lowercased().contains("url(")
	}

	public static func sanitize(_ body: String) -> String {
		var out = ""
		var pos = body.startIndex

		func atEnd() -> Bool { pos >= body.endIndex }
		func peek() -> Character? { pos < body.endIndex ? body[pos] : nil }
		func consume() { if pos < body.endIndex { pos = body.index(after: pos) } }
		func starts(with prefix: String) -> Bool { body[pos...].hasPrefix(prefix) }

		while !atEnd() {
			guard peek() == "<" else {
				// text between tags — icons carry no text; dropping it also
				// buries any script body whose start tag was stripped.
				consume()
				continue
			}

			// comments, CDATA, processing instructions, doctype: drop.
			if starts(with: "<!--") {
				while !atEnd(), !starts(with: "-->") { consume() }
				for _ in 0..<3 where !atEnd() { consume() }
				continue
			}
			if starts(with: "<![CDATA[") {
				while !atEnd(), !starts(with: "]]>") { consume() }
				for _ in 0..<3 where !atEnd() { consume() }
				continue
			}
			if starts(with: "<?") {
				while !atEnd(), !starts(with: "?>") { consume() }
				for _ in 0..<2 where !atEnd() { consume() }
				continue
			}
			if starts(with: "<!") {
				while !atEnd(), peek() != ">" { consume() }
				if !atEnd() { consume() }
				continue
			}

			consume() // the `<`; pos now at the tag content
			var isClosing = false
			if peek() == "/" { isClosing = true; consume() }

			// tag name
			var name = ""
			while let c = peek(), c.isLetter || c.isNumber || c == "-" || c == ":" || c == "_" || c == "." {
				name.append(c)
				consume()
			}
			let lowerName = name.lowercased()

			// attributes
			var attrs: [(name: String, value: String)] = []
			var malformed = false
			while !atEnd() {
				while let c = peek(), c == " " || c == "\t" || c == "\n" || c == "\r" { consume() }
				guard let c = peek() else { break }
				if c == ">" { consume(); break }
				if c == "/" {
					consume()
					if peek() == ">" {
						consume()
					} else {
						malformed = true
					}
					break
				}
				// attribute name
				var attrName = ""
				while let ac = peek(),
				      ac != "=" && ac != " " && ac != "\t" && ac != "\n" && ac != "\r" && ac != ">" && ac != "/" {
					attrName.append(ac)
					consume()
				}
				while let c = peek(), c == " " || c == "\t" || c == "\n" || c == "\r" { consume() }
				var value = ""
				if peek() == "=" {
					consume()
					while let c = peek(), c == " " || c == "\t" || c == "\n" || c == "\r" { consume() }
					if let quote = peek(), quote == "\"" || quote == "'" {
						consume()
						while let vc = peek(), vc != quote {
							value.append(vc)
							consume()
						}
						if peek() == quote { consume() }
					} else {
						while let vc = peek(),
						      vc != " " && vc != "\t" && vc != "\n" && vc != "\r" && vc != ">" && vc != "/" {
							value.append(vc)
							consume()
						}
					}
					attrs.append((attrName.lowercased(), value))
				}
				// a bare attribute (no `=`): dropped by continuing the loop.
			}

			guard !isClosing, !malformed, allowedElements.contains(lowerName) else {
				continue
			}
			out += "<\(lowerName)"
			for (name, value) in attrs {
				guard allowedAttributes.contains(name), !hasURLReference(value) else {
					continue
				}
				out += " \(name)=\"\(htmlEscape(value))\""
			}
			out += "/>"
		}
		return out
	}
}

// MARK: - Icon convenience modifiers

/// Replaces the `icon--<suffix>` class on the root icon svg with the new size.
public struct IconSizeModifier: ViewModifier {
	public let size: IconSize
	public init(size: IconSize) {
		self.size = size
	}

	/// the transform is a token retarget inside the root `<svg>` tag — a class
	/// suffix and the fallback `width`/`height` pair — so it is not an attribute
	/// contribution: the merge model replaces whole keys, and `class` here must
	/// rewrite one token, not append another. the content therefore renders
	/// through a scratch buffer and the rewritten bytes go to the real one; the
	/// string door derives from this method, so both doors run one transform.
	public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
		var rendered = HTMLBuffer()
		content.render(into: &rendered)
		buffer.append(retargeting(rendered.finish()))
	}

	/// the class suffix and the fallback dimensions, in the order the 1.x
	/// string path applied them.
	private func retargeting(_ html: String) -> String {
		let retargeted = replaceIconSuffix(in: html, with: size == .slot ? "icon" : "icon--\(size.rawValue)")
		return replaceIconDimensions(in: retargeted, with: size)
	}
}

/// Rewrite the root svg's fallback dimensions to the given size (or remove
/// them for `.slot`). The window is anchored between the root's
/// `viewBox="0 0 24 24"` and the ` fill="none"` that follows it, so geometry
/// inside the body — a `rect` may carry its own `width`/`height` — is never
/// touched, and a stale pair cannot survive an `iconSize` retarget.
func replaceIconDimensions(in html: String, with size: IconSize) -> String {
	guard let anchor = html.range(of: "viewBox=\"0 0 24 24\""),
	      let fill = html.range(of: " fill=\"none\"", range: anchor.upperBound..<html.endIndex) else {
		return html
	}
	return String(html[html.startIndex..<anchor.upperBound])
		+ iconDimensionAttributes(for: size)
		+ String(html[fill.lowerBound..<html.endIndex])
}

/// Replace the size class on an icon svg with the given suffix. Works whether
/// the icon already carries an `icon--<size>` (replaces it) or is the bare
/// `.slot` class `icon` (adds the size). A `slot` suffix leaves it bare.
func replaceIconSuffix(in html: String, with suffix: String) -> String {
	guard suffix != "icon" else {
		// strip any explicit size, keep just `icon`
		return replacingIconSizeToken(in: html, requireLeadingSpace: true, replacement: "")
	}
	return replacingIconSizeToken(in: html, requireLeadingSpace: false, replacement: suffix)
}

/// Foundation-free scan replicating the two `NSRegularExpression` passes the
/// old impl ran (` icon--(?:sm|md|lg|xl)` when stripping, `icon--(?:sm|md|lg|xl)`
/// when retargeting): a non-overlapping left-to-right match of the token is
/// replaced with `replacement`. `requireLeadingSpace` folds the literal space
/// into the consumed token, matching the strip regex. byte-identical to
/// `stringByReplacingMatches` for both patterns (the old `replacingOccurrences`
/// fallback was dead code — those regexes never fail to construct).
private func replacingIconSizeToken(in html: String, requireLeadingSpace: Bool, replacement: String) -> String {
	// the four catalog suffixes the `(?:sm|md|lg|xl)` alternation matches.
	let suffixes: Set<String> = ["sm", "md", "lg", "xl"]
	var result = ""
	var index = html.startIndex
	while index < html.endIndex {
		let tokenLength = requireLeadingSpace ? 7 : 6 // " icon--" vs "icon--"
		if let suffixStart = html.index(index, offsetBy: tokenLength, limitedBy: html.endIndex),
		   let suffixEnd = html.index(suffixStart, offsetBy: 2, limitedBy: html.endIndex),
		   html[index...].hasPrefix(requireLeadingSpace ? " icon--" : "icon--"),
		   suffixes.contains(String(html[suffixStart..<suffixEnd])) {
			result += replacement
			index = suffixEnd
		} else {
			result.append(html[index])
			index = html.index(after: index)
		}
	}
	return result
}

extension View where Self == WebUIIcon {
	/// Set an explicit icon size (overrides the size chosen in `init`).
	///
	/// a render-time modifier: the size retargets tokens inside the root `<svg>`
	/// the icon already wrote, which no attribute bag can express.
	public func iconSize(_ size: IconSize) -> ViewNode {
		decorating(with: IconSizeModifier(size: size))
	}
}

extension View where Self == WebUIIconCustom {
	/// Set an explicit icon size (overrides the size chosen in `init`).
	public func iconSize(_ size: IconSize) -> ViewNode {
		decorating(with: IconSizeModifier(size: size))
	}
}

// MARK: - IconName lookup helpers

extension IconName {
	/// Case-insensitive lookup by raw name (for icon-name-from-data cases).
	public static func named(_ raw: String) -> IconName? {
		allCases.first { $0.rawValue == raw || $0.rawValue == raw.lowercased() }
	}
	/// True if this icon exists in the generated catalog.
	public var isKnown: Bool { WebUIIcons.meta(for: self) != nil }

	/// Map a legacy emoji glyph to its semantic icon (smooth migration path for
	/// existing call sites). Returns `nil` for unknown glyphs so a bad value is
	/// a compile-time / runtime signal rather than a silent fallback.
	public init?(emoji: String) {
		switch emoji {
		case "📭", "📪", "📥": self = .inbox
		case "📦", "🧰", "📦️": self = .package
		case "🔎", "🔍": self = .search
		case "📁", "🗂": self = .folder
		case "📄", "📃", "📑": self = .fileText
		case "📝", "✏️": self = .edit
		case "ℹ️", "i": self = .info
		case "⚠️", "❕": self = .alertTriangle
		case "❗", "❌", "✖️", "⛔": self = .xCircle
		case "✅", "✔️", "☑️": self = .checkCircle
		case "🔒", "🔐": self = .lock
		case "🔓": self = .unlock
		case "🔑": self = .key
		case "⭐", "☆": self = .star
		case "❤️", "💜": self = .heart
		case "📅", "🗓": self = .calendar
		case "🕒", "⏰": self = .clock
		case "📞", "☎️": self = .phone
		case "✉️", "📧": self = .mail
		case "💬": self = .messageCircle
		case "👤", "🙍": self = .user
		case "👥", "👪": self = .users
		case "⚙️", "🛠": self = .settings
		case "🏠", "🏡": self = .home
		case "🖥": self = .monitor
		case "📱": self = .smartphone
		default:
			// fall back to a raw-name lookup (allows "search", "check-circle", ...)
			if let m = WebUIIcons.meta(named: emoji), let name = IconName.allCases.first(where: { $0.rawValue == m.name }) {
				self = name
			} else {
				return nil
			}
		}
	}
}

// MARK: - Label(systemImage:) & LabelStyle

extension Label {
    /// a label with a catalog glyph: `Label("Saved", systemImage: .check)`.
    public init(_ title: String, systemImage: IconName) {
        self.init(title, leading: WebUIIcon(systemImage).viewNode)
    }

    /// apply a label style structurally: the style decides which halves render,
    /// because no sheet token hides a child. this overload is what a `Label`
    /// call site resolves; the class-based style modifiers stay for the other
    /// four vocabularies.
    public func labelStyle(_ style: some LabelStyle) -> ViewNode {
        let glyph = style.showsIcon ? leading : nil
        guard style.showsTitle else { return glyph ?? .empty }
        guard let glyph else { return Text(text).viewNode }
        return Element(.span, `class`.map { [.class($0)] } ?? []) {
            Group {
                glyph
                Text(text)
            }
        }.viewNode
    }
}
