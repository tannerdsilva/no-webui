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
#if !hasFeature(Embedded)
	/// a dynamic viewport-height length: `.dvh(100)` -> `100dvh`.
	///
	/// host-only: the island style catalogs never spell a viewport unit, so the
	/// embedded build keeps the length's case set and every artifact byte.
	case dvh(Double)
	/// a small viewport-height length: `.svh(100)` -> `100svh`.
	case svh(Double)
	/// a large viewport-height length: `.lvh(100)` -> `100lvh`.
	case lvh(Double)
#endif
	/// a design-token reference: `.var(CSSVariable("--ws-depth"))` -> `var(--ws-depth)`.
	///
	/// indirect, so the length stays one machine word and a declaration that
	/// carries it stays inside the 24-byte `StyleDecl` budget (B06). a length is
	/// the most common declaration there is, so the common cases stay inline and
	/// only the two text-carrying cases box.
	indirect case `var`(CSSVariable)
	/// any other css length expression, emitted verbatim. indirect, for the
	/// same reason ``var(_:)`` is.
	indirect case custom(String)

	/// the css text for this length, built from one byte pass.
	///
	/// every case renders through ``writeCSS(into:)`` and nothing else, so a new
	/// case cannot drift the served bytes from the hashed ones.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(16)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

// MARK: - the byte sink

extension CSSLength: CSSWritable {
	/// append the length's css text.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .zero:
			buffer.append(UInt8(ascii: "0"))
		case .auto:
			writeStatic("auto", into: &buffer)
		case .px(let value):
			writeCSSInt(value, into: &buffer)
			writeStatic("px", into: &buffer)
		case .pxDouble(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("px", into: &buffer)
		case .percent(let value):
			writeCSSDouble(value, into: &buffer)
			buffer.append(UInt8(ascii: "%"))
		case .rem(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("rem", into: &buffer)
		case .em(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("em", into: &buffer)
#if !hasFeature(Embedded)
		case .dvh(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("dvh", into: &buffer)
		case .svh(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("svh", into: &buffer)
		case .lvh(let value):
			writeCSSDouble(value, into: &buffer)
			writeStatic("lvh", into: &buffer)
#endif
		case .var(let token):
			writeStatic("var(", into: &buffer)
			buffer.append(contentsOf: token.name.utf8)
			buffer.append(UInt8(ascii: ")"))
		case .custom(let text):
			buffer.append(contentsOf: text.utf8)
		}
	}
}

// MARK: - digits

/// append `value`'s decimal digits, sign included, with no `String` and no
/// formatter on the path.
///
/// the digits are packed eight bits apart into two 64-bit words — an `Int` is at
/// most nineteen digits, so two words hold the whole budget — and unpacked most
/// significant first. the magnitude is taken through `magnitude` so `Int.min`,
/// which has no positive counterpart, prints correctly.
func writeCSSInt(_ value: Int, into buffer: inout [UInt8]) {
	var remainder = value.magnitude
	var low: UInt64 = 0
	var high: UInt64 = 0
	var digits = 0
	repeat {
		let digit = UInt64(remainder % 10)
		if digits < 10 {
			low |= digit << (UInt64(digits) * 8)
		} else {
			high |= digit << (UInt64(digits - 10) * 8)
		}
		remainder /= 10
		digits += 1
	} while remainder != 0

	buffer.reserveCapacity(buffer.count + digits + 1)
	if value < 0 { buffer.append(UInt8(ascii: "-")) }
	while digits > 0 {
		digits -= 1
		let digit = digits < 10
			? UInt8((low >> (UInt64(digits) * 8)) & 0xff)
			: UInt8((high >> (UInt64(digits - 10) * 8)) & 0xff)
		buffer.append(UInt8(ascii: "0") + digit)
	}
}

/// append a double as the decimal `StyleDecl.number(_:)` spells: the standard
/// library's shortest round-trip form, minus a trailing `.0`.
///
/// the standard library ships the only shortest-round-trip printer there is, so
/// the bytes are read off its own `String` rather than re-derived: a hand-rolled
/// digit loop would round `0.1 + 0.2` differently and change every hashed token.
/// nothing is interpolated and no other formatting runs.
func writeCSSDouble(_ value: Double, into buffer: inout [UInt8]) {
	buffer.append(contentsOf: StyleDecl.number(value).utf8)
}

#if !hasFeature(Embedded)
extension View {
	/// one css declaration whose value is a typed length.
	public consuming func style(_ property: CSSProperty, _ length: CSSLength) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.style(property, length.cssText)])
	}

	/// one css declaration whose value is a typed length, named by property.
	public consuming func length(_ property: CSSProperty, _ length: CSSLength) -> ViewNode {
		style(property, length)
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
		switch edge {
			case .top: return style(.marginTop, length)
			case .right: return style(.marginRight, length)
			case .bottom: return style(.marginBottom, length)
			case .left: return style(.marginLeft, length)
		}
	}

	/// one side of the padding, typed: `padding-left: 1.5rem;`.
	public consuming func padding(_ edge: Edge, _ length: CSSLength) -> ViewNode {
		switch edge {
			case .top: return style(.paddingTop, length)
			case .right: return style(.paddingRight, length)
			case .bottom: return style(.paddingBottom, length)
			case .left: return style(.paddingLeft, length)
		}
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

extension ViewNode {
	/// one css declaration whose value is a typed length, on a bare node.
	public consuming func length(_ property: CSSProperty, _ length: CSSLength) -> ViewNode {
		let node = self
		_ = consume self
		return node.adding(attributes: [.style(property, length.cssText)])
	}
}
#endif
