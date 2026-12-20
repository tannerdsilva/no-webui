// the css property vocabulary `ElementAttribute.style` carries.
//
// it is here because the attribute bag is here: `.style(_:_:)` names a property,
// and a leaf that could not name one could not build the `style` attribute the
// modifiers settle.

// MARK: - CSS Property Enum

#if !hasFeature(Embedded)
/// the css property names the framework emits, with `.custom` as the audited door for one it does not name.
public enum CSSProperty: Sendable, Hashable {
	case backgroundColor
	case color
	case fontSize
	case fontWeight
	case fontFamily
	case textAlign
	case padding
	case margin
	case width
	case height
	case maxWidth
	case display
	case flex
	case flexDirection
	case border
	case borderRadius
	case gap
	case alignItems
	case placeItems
	case overflow
	case gridTemplateColumns
	case borderColor
	case boxShadow
	case lineHeight
	case minWidth
	case minHeight
	case whiteSpace
	case textTransform
	case letterSpacing
	case boxSizing
	case flexWrap
	case marginTop
	case marginRight
	case marginBottom
	case marginLeft
	case paddingTop
	case paddingRight
	case paddingBottom
	case paddingLeft
	case font
	case fontVariantNumeric
	case wordBreak
	case overflowWrap
	case textOverflow
	case textDecoration
	case overflowX
	case overflowY
	case objectFit
	case pointerEvents
	case aspectRatio
	case borderCollapse
	case resize
	case filter
	case transition
	case backgroundImage
	case outlineOffset
	case transform
	case opacity
	case background
	/// a name the vocabulary does not carry. indirect, so the property is one
	/// machine word and the declaration that pairs it with a value stays inside
	/// the 24-byte `StyleDecl` budget (B06).
	indirect case custom(String)

	public var rawValue: String {
		switch self {
			case .backgroundColor: return "background-color"
			case .color: return "color"
			case .fontSize: return "font-size"
			case .fontWeight: return "font-weight"
			case .fontFamily: return "font-family"
			case .textAlign: return "text-align"
			case .padding: return "padding"
			case .margin: return "margin"
			case .width: return "width"
			case .height: return "height"
			case .maxWidth: return "max-width"
			case .display: return "display"
			case .flex: return "flex"
			case .flexDirection: return "flex-direction"
			case .border: return "border"
			case .borderRadius: return "border-radius"
			case .gap: return "gap"
			case .alignItems: return "align-items"
			case .placeItems: return "place-items"
			case .overflow: return "overflow"
			case .gridTemplateColumns: return "grid-template-columns"
			case .borderColor: return "border-color"
			case .boxShadow: return "box-shadow"
			case .lineHeight: return "line-height"
			case .minWidth: return "min-width"
			case .minHeight: return "min-height"
			case .whiteSpace: return "white-space"
			case .textTransform: return "text-transform"
			case .letterSpacing: return "letter-spacing"
			case .boxSizing: return "box-sizing"
			case .flexWrap: return "flex-wrap"
			case .marginTop: return "margin-top"
			case .marginRight: return "margin-right"
			case .marginBottom: return "margin-bottom"
			case .marginLeft: return "margin-left"
			case .paddingTop: return "padding-top"
			case .paddingRight: return "padding-right"
			case .paddingBottom: return "padding-bottom"
			case .paddingLeft: return "padding-left"
			case .font: return "font"
			case .fontVariantNumeric: return "font-variant-numeric"
			case .wordBreak: return "word-break"
			case .overflowWrap: return "overflow-wrap"
			case .textOverflow: return "text-overflow"
			case .textDecoration: return "text-decoration"
			case .overflowX: return "overflow-x"
			case .overflowY: return "overflow-y"
			case .objectFit: return "object-fit"
			case .pointerEvents: return "pointer-events"
			case .aspectRatio: return "aspect-ratio"
			case .borderCollapse: return "border-collapse"
			case .resize: return "resize"
			case .filter: return "filter"
			case .transition: return "transition"
			case .backgroundImage: return "background-image"
			case .outlineOffset: return "outline-offset"
			case .transform: return "transform"
			case .opacity: return "opacity"
			case .background: return "background"
			case .custom(let v): return v
		}
	}
}
#else
/// the embedded-side css property name: the one door an island's typed style
/// catalogs name (`.custom(_:)`) as a value the host vocabulary's enum would
/// be the nominal for.
///
/// the host enum (`CSSProperty`) is host surface and its name is reserved by
/// the lean-symbol gate — an island artifact must not carry it. the embedded
/// build stores the one spelling a declaration emits, under a nominal the gate
/// does not claim, and `CSSProperty` stays the source spelling through the
/// typealias below.
public struct EmbeddedCSSProperty: Sendable, Hashable {
	/// the css property name, as emitted.
	public let rawValue: String

	/// a name the host vocabulary does not carry.
	public static func custom(_ name: String) -> EmbeddedCSSProperty {
		EmbeddedCSSProperty(rawValue: name)
	}
}

/// the source spelling the wire leaf and the island style catalogs use.
public typealias CSSProperty = EmbeddedCSSProperty
#endif

// MARK: - the byte sink

extension CSSProperty: CSSWritable {
	/// append the property name's bytes.
	public func writeCSS(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: rawValue.utf8)
	}
}
