// the css property vocabulary `ElementAttribute.style` carries.
//
// it is here because the attribute bag is here: `.style(_:_:)` names a property,
// and a leaf that could not name one could not build the `style` attribute the
// modifiers settle.

// MARK: - CSS Property Enum
import WebUISharedCore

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
    case custom(String)

    public var rawValue: String {
        switch self {
        case .backgroundColor:    return "background-color"
        case .color:              return "color"
        case .fontSize:           return "font-size"
        case .fontWeight:         return "font-weight"
        case .fontFamily:         return "font-family"
        case .textAlign:          return "text-align"
        case .padding:            return "padding"
        case .margin:             return "margin"
        case .width:              return "width"
        case .height:             return "height"
        case .maxWidth:           return "max-width"
        case .display:            return "display"
        case .flex:               return "flex"
        case .flexDirection:      return "flex-direction"
        case .border:             return "border"
        case .borderRadius:       return "border-radius"
        case .gap:                return "gap"
        case .alignItems:         return "align-items"
        case .placeItems:         return "place-items"
        case .overflow:           return "overflow"
        case .gridTemplateColumns: return "grid-template-columns"
        case .custom(let v):      return v
        }
    }
}
