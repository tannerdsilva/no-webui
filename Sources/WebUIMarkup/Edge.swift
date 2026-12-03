// the box-model side vocabulary: a pure value the length modifiers name.
//
// `Edge.cssName` is the one place a side becomes the css suffix
// (`margin-top`), so `CSSLength.margin(_:_:)` in this leaf can build its
// declaration without reaching a modifier in `WebUICore`.

/// one side of the box model.
///
/// top-level, not nested in `View`: these are value arguments, so a call site
/// spells `margin(.top, .three)` and never `View.Edge.top`.
import WebUISharedCore

/// one side of the box model, as the value the spacing modifiers take.
public enum Edge: Sendable, Hashable, CaseIterable { case top, right, bottom, left }


extension Edge {
    /// the css property suffix for this side: `margin-top`, `padding-left`.
    package var cssName: String {
        switch self {
        case .top:    return "top"
        case .right:  return "right"
        case .bottom: return "bottom"
        case .left:   return "left"
        }
    }
}
