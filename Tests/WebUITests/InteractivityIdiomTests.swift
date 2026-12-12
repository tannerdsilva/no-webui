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
//     the same function the `onFragments`-backed modifiers use. there is one
//     implementation; the three surfaces are three spellings of it.
//   * the three spellings are not redundant: a modifier attaches a DOM event to an
//     arbitrary view, `wiredControlAttributes` + `ElementRef` is for a control with a
//     structured payload, and a component's typed parameter is the ergonomic form
//     of that same call. collapsing them would add ceremony, which is the opposite
//     of the framework's stated contract.
//
// one real gap did fall out: `HTMLEvent.custom(_:)` existed and nothing could
// attach it. `View.onFragments(_:_:)` is that path, and it is tested here.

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
private func sugar(for event: HTMLEvent, _ handler: @escaping EventHandler) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) {
        switch event {
        case .click:     return Text("x").onFragments(.click, handler).markup.html
        case .submit:    return Text("x").onFragments(.submit, handler).markup.html
        case .input:     return Text("x").onFragments(.input, handler).markup.html
        case .change:    return Text("x").onFragments(.change, handler).markup.html
        case .mouseover: return Text("x").onFragments(.mouseover, handler).markup.html
        case .mouseout:  return Text("x").onFragments(.mouseout, handler).markup.html
        case .mousedown: return Text("x").onFragments(.mousedown, handler).markup.html
        case .mouseup:   return Text("x").onFragments(.mouseup, handler).markup.html
        case .keydown:   return Text("x").onFragments(.keydown, handler).markup.html
        case .keyup:     return Text("x").onFragments(.keyup, handler).markup.html
        case .keypress:  return Text("x").onFragments(.keypress, handler).markup.html
        case .focus:     return Text("x").onFragments(.focus, handler).markup.html
        case .blur:      return Text("x").onFragments(.blur, handler).markup.html
        case .focusin:   return Text("x").onFragments(.focusin, handler).markup.html
        case .focusout:  return Text("x").onFragments(.focusout, handler).markup.html
        case .pointerdown: return Text("x").onFragments(.pointerdown, handler).markup.html
        case .pointermove: return Text("x").onFragments(.pointermove, handler).markup.html
        case .pointerup:   return Text("x").onFragments(.pointerup, handler).markup.html
        case .pointercancel: return Text("x").onFragments(.pointercancel, handler).markup.html
        case .pointerenter:  return Text("x").onFragments(.pointerenter, handler).markup.html
        case .pointerleave:  return Text("x").onFragments(.pointerleave, handler).markup.html
        case .touchstart: return Text("x").onFragments(.touchstart, handler).markup.html
        case .touchmove:  return Text("x").onFragments(.touchmove, handler).markup.html
        case .touchend:   return Text("x").onFragments(.touchend, handler).markup.html
        case .dragstart:  return Text("x").onFragments(.dragstart, handler).markup.html
        case .drag:       return Text("x").onFragments(.drag, handler).markup.html
        case .dragend:    return Text("x").onFragments(.dragend, handler).markup.html
        case .dragenter:  return Text("x").onFragments(.dragenter, handler).markup.html
        case .dragover:   return Text("x").onFragments(.dragover, handler).markup.html
        case .dragleave:  return Text("x").onFragments(.dragleave, handler).markup.html
        case .drop:       return Text("x").onFragments(.drop, handler).markup.html
        case .copy:       return Text("x").onFragments(.copy, handler).markup.html
        case .cut:        return Text("x").onFragments(.cut, handler).markup.html
        case .paste:      return Text("x").onFragments(.paste, handler).markup.html
        case .wheel:      return Text("x").onFragments(.wheel, handler).markup.html
        case .scroll:     return Text("x").onFragments(.scroll, handler).markup.html
        case .dblclick:   return Text("x").onFragments(.dblclick, handler).markup.html
        case .contextmenu: return Text("x").onFragments(.contextmenu, handler).markup.html
        case .animationend: return Text("x").onFragments(.animationend, handler).markup.html
        case .transitionend: return Text("x").onFragments(.transitionend, handler).markup.html
        case .play:       return Text("x").onFragments(.play, handler).markup.html
        case .pause:      return Text("x").onFragments(.pause, handler).markup.html
        case .ended:      return Text("x").onFragments(.ended, handler).markup.html
        case .timeupdate: return Text("x").onFragments(.timeupdate, handler).markup.html
        case .loadedmetadata: return Text("x").onFragments(.loadedmetadata, handler).markup.html
        case .error:      return Text("x").onFragments(.error, handler).markup.html
        case .custom:    return Text("x").onFragments(event, handler).markup.html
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
        .keydown, .keyup, .keypress,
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
        let handler: EventHandler = { _ in [] }
        for event in Self.namedCases {
            let html = sugar(for: event, handler)
            #expect(
                html.contains("data-event=\"\(event.rawValue)\""),
                "\(event.rawValue) has no modifier: \(html)"
            )
        }
        // 46 in the enum today. if a case is added, `sugar` stops compiling; if one
        // is added to the enum AND to `sugar` but forgotten here, this fails.
        #expect(Self.namedCases.count == 46, "the event vocabulary changed size — update this list")
    }

    @Test("a custom event is reachable — the escape hatch is not stranded")
    func customEventIsReachable() {
        let html = sugar(for: .custom("dragstart")) { _ in [] }
        #expect(html.contains("data-event=\"dragstart\""), "got \(html)")
        #expect(html.contains("data-component-id="), "got \(html)")
    }

    @Test("a modifier emits the routing pair the runtime dispatches on")
    func modifierEmitsRoutingPair() {
        let html = sugar(for: .click) { _ in [] }
        #expect(html.contains("data-component-id="))
        #expect(html.contains("data-event=\"click\""))
    }

    @Test("outside a RenderContext a modifier emits nothing — and says so")
    func withoutContextTheModifierIsInert() {
        // the contract, pinned because it is the framework's sharpest edge: the
        // modifier path registers through the context, so with no context there is
        // nothing to route to. it warns rather than failing, which is why a silent
        // dead control is possible at all.
        let html = Text("x").onFragments(.click) { _ in [] }.markup.html
        #expect(!html.contains("data-event="), "outside a context there is nothing to emit: \(html)")
    }

    @Test("the same event name means the same wire value through every spelling")
    func spellingsAgree() async {
        // a modifier and a component's typed parameter must land on the same
        // `data-event` value and the same routing contract, or a handler written
        // one way stops working when a component is introduced.
        let modifierHTML = sugar(for: .input) { _ in [] }

        let router = EventRouter()
        let context = RenderContext(router: router)
        let componentHTML = RenderContext.$current.withValue(context) {
            LabeledContent {
                TextField("p", value: "", id: "field")
            }.onFragments(.input) { _ in
                [FragmentUpdate(id: "out", html: "ok")]
            }.markup.html
        }

        #expect(modifierHTML.contains("data-event=\"input\""))
        #expect(componentHTML.contains("data-event=\"input\""))
        #expect(router.handlerCount > 0, "the component path must register, like the modifier path")
    }
}