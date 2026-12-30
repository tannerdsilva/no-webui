import Logging
import WebUI

// MARK: - InlineSVG

/// A decorative inline svg fragment: a compile-time head, the typed
/// `aria-hidden` pair, and a runtime tail.
///
/// the three pieces are written straight into the render buffer, so the pair is
/// a typed emission (``Aria/writeAttribute(into:)``) rather than
/// `Aria.hidden(.yes).render()` concatenated into a `String`: the fragment
/// allocates nothing for the attribute and nothing for the head.
struct InlineSVG: View {
	/// everything before the aria pair — compile-time text.
	let head: StaticString
	/// everything after it: the fragment's geometry and its close.
	let tail: String

	func render(into buffer: inout HTMLBuffer) {
		buffer.append(head)
		buffer.appendAttribute(Aria.hidden(.yes))
		buffer.append(tail)
	}
}

// MARK: - Foundation-free formatting helpers
//
// printf-equivalent number formatting that never touches Foundation, so this
// module renders identically in plain-stdlib contexts (shared with the
// server build). `String(format:)` previously backed these call sites; these
// mirror its output: fixed-point `%.Nf` (round half-to-even at the last
// printed digit, matching the FPU's default mode) and zero-padded `%0Nd`
// integers (the sign occupies one width slot, like printf).

/// `%.Nf`-style fixed-point rendering of `Double`: exactly `places` digits
/// after the decimal separator. rounds half-to-even at that position, like
/// `printf`'s `%.Nf` under the default FPU rounding mode.
func webuiFixedPoint(_ value: Double, places: Int) -> String {
	precondition(places >= 0 && places <= 6, "webuiFixedPoint: unsupported places")
	guard value.isFinite else { return String(value) }
	if value == 0 {
		let f = String(repeating: "0", count: places)
		let dot = f.isEmpty ? "" : "."
		return (value.sign == .minus ? "-" : "") + "0" + dot + f
	}
	// exact integer = round-half-even(value * 10^places).
	// value = m * 2^(e-52) exactly (m = 53-bit significand, e = exponent), so
	// value * 10^p = m * 5^p * 2^(e-52+p) = A / 2^s with A = m*5^p integer.
	// rounding A/2^s to the nearest integer (ties to even) is pure integer
	// arithmetic -- no intermediate double rounding, matching printf %.Nf.
	let fraction = value.significandBitPattern & ((1 << 52) - 1)
	let m = (1 << 52) | fraction
	var pow5: Int64 = 1
	for _ in 0..<places { pow5 *= 5 }
	let A = Int64(bitPattern: m) * pow5
	let s = 52 - value.exponent - places
	let scaled: Int64
	if s <= 0 {
		let shift = -s
		if shift >= 63 { scaled = 0 } else if shift == 0 {
			scaled = Int64(clamping: A)
		} else {
			scaled = Int64(clamping: A) &<< shift
		}
	} else if s >= 63 {
		scaled = 0
	} else {
		let half = Int64(1) << (s - 1)
		let q = Int64(A >> s)
		let r = Int64(clamping: A) & ((Int64(1) << s) - 1)
		scaled = r > half ? q + 1 : (r < half ? q : (q % 2 == 0 ? q : q + 1))
	}
	let absScaled: Int64 = scaled < 0 ? -scaled : scaled
	var f = 1
	for _ in 0..<places { f *= 10 }
	let whole = absScaled / Int64(f)
	let frac = absScaled % Int64(f)
	var fracStr = String(frac)
	if fracStr.count < places {
		fracStr = String(repeating: "0", count: places - fracStr.count) + fracStr
	}
	let neg = value.sign == .minus
	let dot = places > 0 ? "." : ""
	return (neg ? "-" : "") + String(whole) + dot + fracStr
}

/// `%0Nd`-style rendering of `Int`: zero-padded to at least `width`
/// characters.
func webuiZeroPad(_ value: Int, width: Int) -> String {
	if value < 0 {
		return "-" + webuiZeroPad(-value, width: max(width - 1, 0))
	}
	let digits = "\(value)"
	if digits.count >= width { return digits }
	return String(repeating: "0", count: width - digits.count) + digits
}

// MARK: - Typed identifier spelling
//
// the generic composites (`WebUITable<RowID>`, `TabView<ID>`, `WebUITree<ID>`,
// `MenuItem<ActionID>`, `WebUISidebar<ItemID>`, `List<ItemID>`) carry the
// caller's own identifier type, but the derived element ids they render
// (`{base}-select-{row}`, `{base}-node-{node}`, …) are still dom strings. one
// door spells a typed identifier, so a component never asks its caller for a
// string alongside the value:
//
//   * `String` renders itself — the 1.x call sites keep their exact bytes;
//   * an enum renders its `description`, which a `CustomStringConvertible`
//     conformance pins to the readable spelling it already shipped (the case
//     name alone would rename every id an enum-backed call site renders).
//
// the spelling is never a structural reflection of the value: a type that is
// not `String` or `CustomStringConvertible` is still legal as an identity, its
// derived ids simply take the case spelling `String(describing:)` produces.

/// the readable spelling of a typed identifier, for the derived ids a generic
/// composite renders around it.
@inlinable func renderedID<ID>(_ id: ID) -> String {
	if let text = id as? String { return text }
	return String(describing: id)
}

// MARK: - WebUI Breadcrumb
/// Hierarchical navigation trail. Leading items render as links; the
/// current item is emphasized and aria-current. When `collapse` is set and
/// the trail exceeds `maxItems`, the middle collapses to an ellipsis
/// button. Renders `.breadcrumb`.
public struct WebUIBreadcrumb: View {
	/// one trail entry: its label and, unless it is the current page, its link.
	public struct Item: Sendable {
		public let label: String
		public let href: String?

		public init(_ label: String, href: String? = nil) {
			self.label = label
			self.href = href
		}
	}

	public let items: [Item]
	public let current: Item
	public let slash: Bool
	public let id: String?
	/// Collapse the middle when the total exceeds `maxItems`.
	public let collapse: Bool
	public let maxItems: Int

	public init(
		items: [Item],
		current: Item,
		slash: Bool = false,
		id: String? = nil,
		collapse: Bool = true,
		maxItems: Int = 5
	) {
		self.items = items
		self.current = current
		self.slash = slash
		self.id = id
		self.collapse = collapse
		self.maxItems = maxItems
	}

	public var body: some View {
		let all = items + [current]
		let sep: String = slash ? "/" : "›"
		// the trail's segments and its ellipsis are children of one identity:
		// `{id}-item-{n}` and `{id}-ellipsis`, derived rather than assembled.
		let controls = id.map { ExtrasIdentity.readable($0) }

		// which segments render as links (head), which are collapsed into
		// the ellipsis, which render as the tail
		let collapsed = collapse && all.count > maxItems
		let headCount = collapsed ? 1 : all.count - 1
		// the tail always carries the current segment: the last two entries
		// when collapsed (last link + current), and just the current otherwise —
		// a zero-length tail dropped the current entirely on every short trail.
		let tailCount = collapsed ? 2 : 1

		func itemView(_ item: Item, index: Int, isCurrent: Bool) -> ViewNode {
			if isCurrent {
				return Element(.span, [
					.class("breadcrumb__item breadcrumb__item--current"),
					.aria([.current(.page)]),
				]) { Text(item.label) }.viewNode
			}
			var attributes: [ElementAttribute] = [.sheetClass(SheetClass.breadcrumbItem)]
			if let controls { attributes.append(controls.child("item", index).idAttribute) }
			if let href = item.href {
				// canonical URL policy: a blocked scheme degrades to plain
				// text (never an href) — mirrors the Link/Image primitives.
				guard let safe = sanitizeURL(href) else {
					return Element(.span, attributes) { Text(item.label) }.viewNode
				}
				attributes.append(.href(safe))
				return Element(.a, attributes) { Text(item.label) }.viewNode
			}
			return Element(.span, attributes) { Text(item.label) }.viewNode
		}
		func separatorView() -> ViewNode {
			Element(.span, [.sheetClass(SheetClass.breadcrumbSeparator), .aria([.hidden(.yes)])]) { Text(sep) }.viewNode
		}

		var ellipsisAttributes: [ElementAttribute] = [.type("button"), .sheetClass(SheetClass.breadcrumbEllipsis)]
		if let controls { ellipsisAttributes.append(controls.child("ellipsis").idAttribute) }
		ellipsisAttributes.append(.aria([.label(RenderContext.currentStrings.showOmittedItems)]))

		return Element(.nav, [
			.class(ClassName(SheetClass.breadcrumb.css + (slash ? " " + SheetClass.breadcrumbSlash.css : ""))),
			.aria([.label(RenderContext.currentStrings.breadcrumb)]),
		]) {
			// head (links)
			for i in 0..<headCount {
				itemView(all[i], index: i, isCurrent: false)
				separatorView()
			}
			// collapsed middle
			if collapsed {
				Element(.button, ellipsisAttributes) { Text("…") }
				separatorView()
			}
			// tail (last N−1 as links, final as current)
			let tailStart = all.count - tailCount
			for i in 0..<tailCount {
				let idx = tailStart + i
				let isCurrent = idx == all.count - 1
				itemView(all[idx], index: idx, isCurrent: isCurrent)
				if !isCurrent { separatorView() }
			}
		}
	}
}

// MARK: - WebUI Description List
/// A term/detail description list — the canonical payload for an
/// expanded table row or a detail panel. Renders `.list--desc` (a
/// two-column grid: medium-weight term, muted detail).
public struct WebUIDescriptionList: View {
	public let items: [(term: String, detail: String)]

	public init(_ items: [(String, String)]) {
		self.items = items.map { (term: $0.0, detail: $0.1) }
	}

	public var body: some View {
		return Element(.dl, [.sheetClass(SheetClass.listDesc)]) {
			for item in items {
				Element(.dt) { Text(item.term) }
				Element(.dd) { Text(item.detail) }
			}
		}
	}
}

// MARK: - WebUI Aspect Ratio
/// a box locked to a fixed width:height ratio, for media, embeds and
/// placeholders. it fills the width its container gives it, so compose it with
/// a sized parent (grid track, fixed `.width(_:)`, or a full-width block).
/// the sheet ships the dashed-form variants (`aspect--16-9`); the
/// older `x` spellings (`16x9-style`) stay in the sheet for legacy call sites
/// and are not addressable from here.
public struct WebUIAspectRatio: View {
	/// the fixed width:height ratio the box locks to.
	public enum Ratio: String, Sendable {
		case wide = "aspect--21-9"
		case standard = "aspect--16-9"
		case photo = "aspect--4-3"
		case square = "aspect--1-1"
		case portrait = "aspect--3x4"
		case tall = "aspect--9x16"
	}

	public let ratio: Ratio
	/// caption drawn inside the box, e.g. "16 / 9".
	public let label: String?

	/// the sheet token for this ratio. the enum's raw values are the 1.x class
	/// fragments (`aspect--16-9` and the older `aspect--3x4` spellings), so the
	/// token is the typed spelling of the same rule.
	private var sheetToken: SheetClass {
		switch ratio {
			case .wide: return SheetClass.aspect219
			case .standard: return SheetClass.aspect169
			case .photo: return SheetClass.aspect43
			case .square: return SheetClass.aspect11
			case .portrait: return SheetClass.aspect3x4
			case .tall: return SheetClass.aspect9x16
		}
	}

	public init(_ ratio: Ratio = .standard, label: String? = nil) {
		self.ratio = ratio
		self.label = label
	}

	public var body: some View {
		return Element(.div, [.class(ClassName(SheetClass.aspect.css + " " + sheetToken.css))]) {
			if let label {
				Element(.span, [.sheetClass(SheetClass.aspectLabel)]) { Text(label) }
			}
		}
	}
}
