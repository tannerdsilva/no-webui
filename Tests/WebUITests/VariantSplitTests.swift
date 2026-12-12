import Testing
import WebUI
import WebUIDesignSystem

// the fused Variant vocabulary splits along its real axes
// (`.hermes/plans/2026-10-08_151549-GENERAL_WEB_CAPABILITY.md`, W1.3; defects T2/T3).
//
// measured at the wave start: **13** components each declared their own nested
// `Variant`, and the case sets do not describe one thing:
//
//   Tone                     = info | success | warning | danger  -> one axis (tone)
//   ButtonStyle              = primary | secondary | outline | ghost |
//                              danger | success | warning          -> TWO axes (emphasis x tone)
//   Elevation                = elevated | outlined | flat         -> elevation, plus five FLAGS
//   SkeletonShape            = text | title | avatar | card | custom -> shape (exact match)
//   WebUIBanner + .danger    = "banner--error"                    -> the name lies
//
// a `Variant` that can be `.disabled`, or `+ .compact`, was never a variant —
// those are orthogonal properties wearing one name. this suite pins the
// canonical spellings' bytes; the 1.x `variant:` initializers are retired, so
// there is no pair left to compare.
//
// a mapping table keyed by case *name* would pass review and fail here —
// `WebUIBanner.danger` emits `banner--error`, so every expectation below is
// written from the emitted class, never from the case name.
//
// two twins had no canonical carrier at all, and their byte assertions retired
// with them: `WebUIAlert` (the replacement is a `Div { }` with the alert classes,
// so there is no tone slot left to map) and `WebUIBottomSheet`'s three positions
// (the replacement is the sheet presentation modifier, which has no position
// axis). the sheet's presentation bytes and the surviving `SlidePosition`
// vocabulary are pinned below in their place.

private func render(_ view: some View) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

@Suite("the fused Variant vocabulary splits")
struct VariantSplitTests {

    @Test("Skeleton's five shapes still emit their original classes")
    func skeletonClassesUnchanged() {
        #expect(render(WebUISkeleton(shape: .text)).contains("skeleton skeleton--text"))
        #expect(render(WebUISkeleton(shape: .title)).contains("skeleton skeleton--title"))
        #expect(render(WebUISkeleton(shape: .avatar)).contains("skeleton skeleton--avatar"))
        #expect(render(WebUISkeleton(shape: .card)).contains("skeleton skeleton--card"))
        // `custom` is the empty string, so the emitted class keeps its trailing
        // space — "skeleton " and nothing else. byte-for-byte the original output.
        #expect(render(WebUISkeleton(shape: .custom)).contains("class=\"skeleton \""))
    }

    @Test("the sheet presentation renders the sheet's modal pair; the three positions survive as a vocabulary")
    func sheetPresentationBytes() {
        // the canonical replacement for the bottom sheet is the presentation
        // modifier over a `Div { }` surface: the wrapped view always renders and
        // an open sheet adds the sheet's own modal pair after it.
        let html = render(Div { Text("page") }.sheet(isPresented: .constant(true)) { Text("b") })
        #expect(html.contains("<div>page</div>"), "got: \(html)")
        #expect(html.contains("class=\"modal-overlay\""), "got: \(html)")
        #expect(html.contains("class=\"modal\""), "got: \(html)")
        // the position axis itself survives as the shared vocabulary, measured
        // against the sheet's three declarations.
        #expect(SlidePosition.allCases == [.peek, .half, .full])
    }

    // MARK: - the seven single-axis tone components

    @Test("every offered tone keeps its original class — including the one whose name lies")
    func toneClassesUnchanged() {
        #expect(render(WebUIBadge("n", tone: .danger)).contains("badge--danger"))
        #expect(render(ProgressView(value: 0.5, tone: .warning)).contains("progress--warning"))
        #expect(render(WebUIToast(tone: .info, message: "m")).contains("toast--info"))

        // the trap: Banner's `danger` case has always emitted `banner--error`. any
        // mapping written from the case NAMES would emit `banner--danger` here and
        // ship a class the sheet does not define.
        #expect(render(WebUIBanner(tone: .danger, message: "m")).contains("banner--error"))
        #expect(!render(WebUIBanner(tone: .danger, message: "m")).contains("banner--danger"))

        // Fab's `primary` is the bare base class — no modifier at all.
        #expect(render(WebUIFab(icon: .check, tone: .primary)).contains("class=\"fab\""))
        #expect(render(WebUIFab(icon: .check, tone: .secondary)).contains(" fab--secondary"))
    }

    @Test("a tone the component never offered forwards the pattern, not the default")
    func unofferedTonesForward() {
        // the Toast/Banner/ProgressView controls ship four tones; the others
        // forward the component's own pattern rather than silently rendering the
        // default.
        #expect(render(WebUIToast(tone: .neutral, message: "m")).contains("toast--neutral"))
        #expect(render(ProgressView(value: 0.5, tone: .primary)).contains("progress--primary"))
        #expect(render(ProgressView(value: 0.5, tone: .neutral)).contains("progress--neutral"))
    }

    @Test("Tone carries the brand slot the sheet already shipped")
    func toneCarriesSecondary() {
        // four components had a `secondary` case as a peer of `primary`; the sheet's
        // vocabulary is "which colour slot", so the six-value list was incomplete.
        // mapping it onto `neutral` would have changed the emitted class.
        #expect(Tone.secondary.rawValue == "secondary")
        #expect(Tone.allCases.count == 7)
        #expect(Tone.allCases.contains(.secondary))
    }

    // MARK: - W1.3 part 3 · the four fused enums, by measurement

    // measured (2026-10-08): only ONE of the four is genuinely fused. Card's
    // `Variant` held three *elevations* plus five orthogonal *flags* — a real
    // split into `elevation:` + typed flags. Button/Tag/Accordion each carry ONE
    // axis whose classes CONFLICT (the sheet defines no `.button--outline.button--danger`
    // pair; they set the same `--btn-bg`/`background` properties), so a
    // two-parameter API would type-check, pass a byte test, and lie by silently
    // dropping one axis. they are RENAMED (`Variant` -> `Appearance`/`ButtonStyle`),
    // never split.

    @Test("Card's elevations and flags render their original classes")
    func cardClassesUnchanged() {
        #expect(render(WebUICard(elevation: .elevated) { Text("c") }).contains("class=\"card card--elevated\""))
        #expect(render(WebUICard(elevation: .outlined) { Text("c") }).contains("class=\"card card--outlined\""))
        #expect(render(WebUICard(elevation: .flat) { Text("c") }).contains("class=\"card card--flat\""))
        #expect(render(WebUICard(interactive: true) { Text("c") }).contains("card--interactive"))
        #expect(render(WebUICard(horizontal: true) { Text("c") }).contains("card--horizontal"))
        #expect(render(WebUICard(hover: true) { Text("c") }).contains("card--hover"))
        #expect(render(WebUICard(compact: true) { Text("c") }).contains("card--compact"))
        #expect(render(WebUICard(disabled: true) { Text("c") }).contains("card--disabled"))
    }

    @Test("Card's flags compose with elevation — the fused enum could hold one class")
    func cardFlagsCompose() {
        #expect(render(WebUICard(elevation: .elevated, interactive: true) { Text("c") })
            .contains("class=\"card card--elevated card--interactive\""))
    }

    @Test("the three renamed axes render their classes")
    func renamedAxesRender() {
        // the button's axis is the wire's `ButtonStyle` now: the static spelling
        // resolves the same seven names the nested enum carried.
        #expect(render(Button("b") {}.buttonStyle(.outline)).contains("button--outline"))
        #expect(render(WebUITag("t", appearance: .ghost)).contains(" tag--ghost"))
        #expect(render(WebUIAccordion(items: [], appearance: .card)).contains("accordion--card"))
    }
}
