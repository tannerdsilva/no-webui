// the dom event vocabulary.
//
// one case per event the framework has a typed modifier for, plus `.custom`
// for a name this build has never heard of. the raw value IS the wire word the
// engine dispatches on, which is why `init(rawValue:)` is total: an inbound
// frame naming a newer event is data to route, not a decode failure.
//
// the type lives here, beside the modifiers that emit it, rather than in the
// concrete-modifier file it shipped in — that file's headline type is gone.

// MARK: - HTML Event Type

/// the dom events the framework has typed modifiers for, plus `.custom` for a name this build has never heard of.
public enum HTMLEvent: Sendable, Hashable {
    case click, submit, input, change
    case mouseover, mouseout, mousedown, mouseup
    case keydown, keyup, keypress
    /// the engine's keymap frame: `keydown` matched against the session's
    /// keymap and dispatched under the binding's component. not a DOM event —
    /// the name is what the engine writes on the frame.
    case keymap
    case focus, blur, focusin, focusout
    // the wave-4 event deck (W4.1): the events a real app needs, grouped by
    // family — pointer, touch, drag & drop, clipboard, wheel/scroll, misc,
    // and media. every named case has a typed modifier in `Modifiers.swift`
    // and a typed payload in `EventHandling.swift`, so handlers read the
    // payload through a struct instead of `event.string("x")`.
    case pointerdown, pointermove, pointerup, pointercancel, pointerenter, pointerleave
    case touchstart, touchmove, touchend
    case dragstart, drag, dragend, dragenter, dragover, dragleave, drop
    case copy, cut, paste
    case wheel, scroll
    case dblclick, contextmenu
    case animationend, transitionend
    case play, pause, ended, timeupdate, loadedmetadata, error
    case custom(String)

    public var rawValue: String {
        switch self {
        case .click:    return "click"
        case .submit:   return "submit"
        case .input:    return "input"
        case .change:   return "change"
        case .mouseover: return "mouseover"
        case .mouseout:  return "mouseout"
        case .mousedown: return "mousedown"
        case .mouseup:   return "mouseup"
        case .keydown:   return "keydown"
        case .keyup:     return "keyup"
        case .keypress:  return "keypress"
        case .keymap:    return "keymap"
        case .focus:     return "focus"
        case .blur:      return "blur"
        case .focusin:   return "focusin"
        case .focusout:  return "focusout"
        case .pointerdown: return "pointerdown"
        case .pointermove: return "pointermove"
        case .pointerup:   return "pointerup"
        case .pointercancel: return "pointercancel"
        case .pointerenter:  return "pointerenter"
        case .pointerleave:  return "pointerleave"
        case .touchstart: return "touchstart"
        case .touchmove:  return "touchmove"
        case .touchend:   return "touchend"
        case .dragstart:  return "dragstart"
        case .drag:       return "drag"
        case .dragend:    return "dragend"
        case .dragenter:  return "dragenter"
        case .dragover:   return "dragover"
        case .dragleave:  return "dragleave"
        case .drop:       return "drop"
        case .copy:       return "copy"
        case .cut:        return "cut"
        case .paste:      return "paste"
        case .wheel:      return "wheel"
        case .scroll:     return "scroll"
        case .dblclick:   return "dblclick"
        case .contextmenu: return "contextmenu"
        case .animationend: return "animationend"
        case .transitionend: return "transitionend"
        case .play:       return "play"
        case .pause:      return "pause"
        case .ended:      return "ended"
        case .timeupdate: return "timeupdate"
        case .loadedmetadata: return "loadedmetadata"
        case .error:      return "error"
        case .custom(let v): return v
        }
    }

    /// every named case, in declaration order.
    ///
    /// the one list `init(rawValue:)` needs — a named case missing here would
    /// decode as `.custom`, so `named` and `rawValue` move together by hand and
    /// ``HTMLEventVocabularyTests`` pins the round-trip.
    public static let named: [HTMLEvent] = [
        .click, .submit, .input, .change, .mouseover, .mouseout, .mousedown, .mouseup,
        .keydown, .keyup, .keypress, .keymap, .focus, .blur, .focusin, .focusout,
        .pointerdown, .pointermove, .pointerup, .pointercancel, .pointerenter, .pointerleave,
        .touchstart, .touchmove, .touchend,
        .dragstart, .drag, .dragend, .dragenter, .dragover, .dragleave, .drop,
        .copy, .cut, .paste, .wheel, .scroll, .dblclick, .contextmenu,
        .animationend, .transitionend, .play, .pause, .ended, .timeupdate,
        .loadedmetadata, .error,
    ]

    /// the inverse of `rawValue`, and deliberately total.
    ///
    /// an inbound frame carries a bare string, and a newer engine may name an
    /// event this build has never heard of — that is data to route, not a decode
    /// failure, so an unknown name becomes `.custom` rather than `nil`.
    ///
    /// the match is `wireUTF8Equals`, not `String ==`: every named event is an
    /// ascii token, so the byte compare is the same answer without the
    /// normalization walk.
    public init(rawValue: String) {
        if let known = HTMLEvent.named.first(where: { wireUTF8Equals($0.rawValue, rawValue) }) {
            self = known
        } else {
            self = .custom(rawValue)
        }
    }
}

extension HTMLEvent: ExpressibleByStringLiteral {
    /// `event: "click"` — the wire word, parsed through ``init(rawValue:)`` so a
    /// literal and a decoded frame agree on what `.click` means.
    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }
}

#if !hasFeature(Embedded)
extension HTMLEvent: Codable {
    /// the wire carries `"click"`, never `{"custom":"…"}` — the synthesized
    /// enum encoding would have produced an object and broken every client.
    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
#endif
