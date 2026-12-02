// css length values.
//
// a length is the one style value every layout reaches for, and it arrived as a
// free string at 63 call sites in one consumer: `width("100%")` cannot be
// checked, and `width("10%")` beside `width("10px")` is a typo the compiler
// reads as a design decision. this enum is the closed vocabulary the common
// cases need, and `custom` is the door for what it does not cover (`calc`,
// `clamp`, a shorthand the vocabulary has not learned yet).

/// one css length, as a typed value.
///
/// every case renders through ``cssText`` and nothing else, so the modifier
/// family has one emitter and a new case cannot drift the served bytes.
import WebUISharedCore

/// a css length as a typed value, so a width is a number and a unit rather than a string a call site can mistype.
public enum CSSLength: Sendable, Hashable {
	/// `0` — the one length that needs no unit.
	case zero
	/// `auto`.
	case auto
	/// an integer px length: `.px(14)` -> `14px`.
	case px(Int)
	/// a fractional px length: `.pxDouble(1.5)` -> `1.5px`.
	///
	/// the integer and fractional cases are separate on purpose: an integer px
	/// length is the overwhelming majority, and `Int` keeps it exact and free of
	/// a `Double` round trip at every call site that already holds a count.
	case pxDouble(Double)
	/// a percentage of the containing block: `.percent(42)` -> `42%`.
	case percent(Double)
	/// a root-relative length: `.rem(1.5)` -> `1.5rem`.
	case rem(Double)
	/// a font-relative length: `.em(2)` -> `2em`.
	case em(Double)
	/// a design-token reference: `.var(CSSVariable("--ws-depth"))` -> `var(--ws-depth)`.
	case `var`(CSSVariable)
	/// any other css length expression, emitted verbatim.
	case custom(String)

	/// the css text for this length.
	public var cssText: String {
		switch self {
		case .zero:
			return "0"
		case .auto:
			return "auto"
		case .px(let value):
			return "\(value)px"
		case .pxDouble(let value):
			return "\(Self.number(value))px"
		case .percent(let value):
			return "\(Self.number(value))%"
		case .rem(let value):
			return "\(Self.number(value))rem"
		case .em(let value):
			return "\(Self.number(value))em"
		case .var(let token):
			return "var(\(token.name))"
		case .custom(let text):
			return text
		}
	}

	/// a double without a trailing `.0`: `42.0` is `42px`, not `42.0px`.
	///
	/// `String(Double)` always prints a decimal point, so the trim is the whole
	/// difference between a value a designer wrote and one the compiler wrote.
	private static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}
}

extension View {
	/// one css declaration whose value is a typed length.
	public consuming func style(_ property: CSSProperty, _ length: CSSLength) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.style(property, length.cssText)])
	}

	/// `width`, typed — the fractional, percentage and token forms the string
	/// door could not tell apart.
	public consuming func width(_ length: CSSLength) -> ViewNode {
		style(.width, length)
	}

	/// `height`, typed.
	public consuming func height(_ length: CSSLength) -> ViewNode {
		style(.height, length)
	}

	/// one side of the margin, typed: `margin-top: 8px;`.
	public consuming func margin(_ edge: Edge, _ length: CSSLength) -> ViewNode {
		style(.custom("margin-\(edge.cssName)"), length)
	}

	/// one side of the padding, typed: `padding-left: 1.5rem;`.
	public consuming func padding(_ edge: Edge, _ length: CSSLength) -> ViewNode {
		style(.custom("padding-\(edge.cssName)"), length)
	}

	/// the two-value padding shorthand: `padding: <vertical> <horizontal>;`
	///
	/// css reads the first value as vertical, so the label order here is the
	/// order it is written in — the same deliberate choice `margin(_:_:)` makes.
	public consuming func padding(vertical: CSSLength, horizontal: CSSLength) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.style(.padding, "\(vertical.cssText) \(horizontal.cssText)")])
	}
}
