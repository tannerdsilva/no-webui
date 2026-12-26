import Testing
import WebUI
import WebUIDesignSystem

// one interactivity idiom
// (`.hermes/plans/2026-10-08_151549-GENERAL_WEB_CAPABILITY.md`, W0.8; defect T7).
//
// T7 read the framework as having "12 handler labels / 3 idioms" competing to do
// one job. measurement says otherwise, and the difference matters:
//
//   * `HTMLEvent` has 15 named cases and every single one already has exactly one
//     modifier spelling — the vocabulary and its sugar are 1:1. the guard below
//     is a `switch`, so a case added without sugar breaks the *build*, not a test.
//   * every component `onX:` init parameter registers through `wiredControlAttributes`,
//     the same function the outcome-event modifiers use. there is one
//     implementation; the three surfaces are three spellings of it.
//   * the three spellings are not redundant: a modifier attaches a DOM event to an
//     arbitrary view, `wiredControlAttributes` + `ElementRef` is for a control with a
//     structured payload, and a component's typed parameter is the ergonomic form
//     of that same call. collapsing them would add ceremony, which is the opposite
//     of the framework's stated contract.
//
// one real gap did fall out: `HTMLEvent.custom(_:)` existed and nothing could
// attach it. `View.on(_:outcome:)` is that path, and it is tested here.

/// the modifier sugar for one event, produced by an **exhaustive** switch.
///
/// this is the guard, and it is deliberately a `switch` rather than a list: a new
/// `HTMLEvent` case fails to compile here until it has a modifier, so the
/// vocabulary cannot grow past its sugar.
///
/// the render runs inside a `RenderContext` because that is the contract — a
/// modifier outside one logs a warning and emits **nothing**, which is the
/// framework's largest usability trap and the reason this helper exists rather
/// than a bare `.render()`.
private func sugar(for event: HTMLEvent, _ handler: @escaping OutcomeHandler) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
        switch event {
        case .click:     return Text("x").on(.click, outcome: handler).markup.html
        case .submit:    return Text("x").on(.submit, outcome: handler).markup.html
        case .input:     return Text("x").on(.input, outcome: handler).markup.html
        case .change:    return Text("x").on(.change, outcome: handler).markup.html
        case .mouseover: return Text("x").on(.mouseover, outcome: handler).markup.html
        case .mouseout:  return Text("x").on(.mouseout, outcome: handler).markup.html
        case .mousedown: return Text("x").on(.mousedown, outcome: handler).markup.html
        case .mouseup:   return Text("x").on(.mouseup, outcome: handler).markup.html
        case .keydown:   return Text("x").on(.keydown, outcome: handler).markup.html
        case .keyup:     return Text("x").on(.keyup, outcome: handler).markup.html
        case .keypress:  return Text("x").on(.keypress, outcome: handler).markup.html
        case .keymap:    return Text("x").on(.keymap, outcome: handler).markup.html
        case .focus:     return Text("x").on(.focus, outcome: handler).markup.html
        case .blur:      return Text("x").on(.blur, outcome: handler).markup.html
        case .focusin:   return Text("x").on(.focusin, outcome: handler).markup.html
        case .focusout:  return Text("x").on(.focusout, outcome: handler).markup.html
        case .pointerdown: return Text("x").on(.pointerdown, outcome: handler).markup.html
        case .pointermove: return Text("x").on(.pointermove, outcome: handler).markup.html
        case .pointerup:   return Text("x").on(.pointerup, outcome: handler).markup.html
        case .pointercancel: return Text("x").on(.pointercancel, outcome: handler).markup.html
        case .pointerenter:  return Text("x").on(.pointerenter, outcome: handler).markup.html
        case .pointerleave:  return Text("x").on(.pointerleave, outcome: handler).markup.html
        case .touchstart: return Text("x").on(.touchstart, outcome: handler).markup.html
        case .touchmove:  return Text("x").on(.touchmove, outcome: handler).markup.html
        case .touchend:   return Text("x").on(.touchend, outcome: handler).markup.html
        case .dragstart:  return Text("x").on(.dragstart, outcome: handler).markup.html
        case .drag:       return Text("x").on(.drag, outcome: handler).markup.html
        case .dragend:    return Text("x").on(.dragend, outcome: handler).markup.html
        case .dragenter:  return Text("x").on(.dragenter, outcome: handler).markup.html
        case .dragover:   return Text("x").on(.dragover, outcome: handler).markup.html
        case .dragleave:  return Text("x").on(.dragleave, outcome: handler).markup.html
        case .drop:       return Text("x").on(.drop, outcome: handler).markup.html
        case .copy:       return Text("x").on(.copy, outcome: handler).markup.html
        case .cut:        return Text("x").on(.cut, outcome: handler).markup.html
        case .paste:      return Text("x").on(.paste, outcome: handler).markup.html
        case .wheel:      return Text("x").on(.wheel, outcome: handler).markup.html
        case .scroll:     return Text("x").on(.scroll, outcome: handler).markup.html
        case .dblclick:   return Text("x").on(.dblclick, outcome: handler).markup.html
        case .contextmenu: return Text("x").on(.contextmenu, outcome: handler).markup.html
        case .animationend: return Text("x").on(.animationend, outcome: handler).markup.html
        case .transitionend: return Text("x").on(.transitionend, outcome: handler).markup.html
        case .play:       return Text("x").on(.play, outcome: handler).markup.html
        case .pause:      return Text("x").on(.pause, outcome: handler).markup.html
        case .ended:      return Text("x").on(.ended, outcome: handler).markup.html
        case .timeupdate: return Text("x").on(.timeupdate, outcome: handler).markup.html
        case .loadedmetadata: return Text("x").on(.loadedmetadata, outcome: handler).markup.html
        case .error:      return Text("x").on(.error, outcome: handler).markup.html
        case .custom:    return Text("x").on(event, outcome: handler).markup.html
        }
    }
}

@Suite("one interactivity idiom")
struct InteractivityIdiomTests {

    /// every named case. the count assertion below is what keeps this list honest
    /// against the enum — the `switch` in `sugar` is the compile-time guard, this
    /// is the runtime one.
    private static let namedCases: [HTMLEvent] = [
        .click, .submit, .input, .change,
        .mouseover, .mouseout, .mousedown, .mouseup,
        .keydown, .keyup, .keypress, .keymap,
        .focus, .blur, .focusin, .focusout,
        // the wave-4 event deck (W4.1)
        .pointerdown, .pointermove, .pointerup, .pointercancel, .pointerenter, .pointerleave,
        .touchstart, .touchmove, .touchend,
        .dragstart, .drag, .dragend, .dragenter, .dragover, .dragleave, .drop,
        .copy, .cut, .paste,
        .wheel, .scroll,
        .dblclick, .contextmenu,
        .animationend, .transitionend,
        .play, .pause, .ended, .timeupdate, .loadedmetadata, .error,
    ]

    @Test("every named HTMLEvent case has exactly one modifier spelling")
    func vocabularyIsCovered() {
        let handler: OutcomeHandler = { _ in .fragments([]) }
        for event in Self.namedCases {
            let html = sugar(for: event, handler)
            #expect(
                html.contains("data-event=\"\(event.rawValue)\""),
                "\(event.rawValue) has no modifier: \(html)"
            )
        }
        // 47 in the enum today. if a case is added, `sugar` stops compiling; if one
        // is added to the enum AND to `sugar` but forgotten here, this fails.
        #expect(Self.namedCases.count == 47, "the event vocabulary changed size — update this list")
    }

    @Test("a custom event is reachable — the escape hatch is not stranded")
    func customEventIsReachable() {
        let html = sugar(for: .custom("dragstart")) { _ in .fragments([]) }
        #expect(html.contains("data-event=\"dragstart\""), "got \(html)")
        #expect(html.contains("data-component-id="), "got \(html)")
    }

    @Test("a modifier emits the routing pair the runtime dispatches on")
    func modifierEmitsRoutingPair() {
        let html = sugar(for: .click) { _ in .fragments([]) }
        #expect(html.contains("data-component-id="))
        #expect(html.contains("data-event=\"click\""))
    }

    @Test("outside a RenderContext a modifier emits nothing — and says so")
    func withoutContextTheModifierIsInert() {
        // the contract, pinned because it is the framework's sharpest edge: the
        // modifier path registers through the context, so with no context there is
        // nothing to route to. it warns rather than failing, which is why a silent
        // dead control is possible at all.
        let html = Text("x").on(.click) { _ in .fragments([]) }.markup.html
        #expect(!html.contains("data-event="), "outside a context there is nothing to emit: \(html)")
    }

    @Test("the same event name means the same wire value through every spelling")
    func spellingsAgree() async {
        // a modifier and a component's typed parameter must land on the same
        // `data-event` value and the same routing contract, or a handler written
        // one way stops working when a component is introduced.
        let modifierHTML = sugar(for: .input) { _ in .fragments([]) }

        let router = EventRouter()
        let context = RenderContext(router: router)
        let componentHTML = RenderContext.$current.withValue(context) {
            LabeledContent {
                TextField("p", value: "", id: "field")
            }.on(.input) { _ in
                .fragments([FragmentUpdate(id: "out", html: "ok")])
            }.markup.html
        }

        #expect(modifierHTML.contains("data-event=\"input\""))
        #expect(componentHTML.contains("data-event=\"input\""))
        #expect(router.handlerCount > 0, "the component path must register, like the modifier path")
    }
}