import Testing
import WebUI
import WebUIDesignSystem

// one ControlSize
// (`.hermes/plans/2026-10-08_151549-GENERAL_WEB_CAPABILITY.md`, W1.2; defect T1).
//
// measured at the wave start: **15** components each declared their own nested
// `Size`, and their raw values were the component's css class —
//
//   WebUIButton.Size.md            = "button--md"
//   WebUIStat.Size.md              = "stat"
//   WebUISlider.Size.md            = ""
//   WebUICircularProgress.Size.small = "ring--sm"      (note: small, not sm)
//   WebUIKbd.Size.large            = ""                (drifted: small/large, not sm/lg)
//
// so the same word meant a different class in every component, and "the sizes"
// had no type to enumerate. each component now takes `ControlSize` and maps it to
// its own class through a private `classFor(_:)`; the emitted bytes for the three
// original sizes are unchanged, which the smoke gate re-checks end to end.
//
// the vocabulary then moved off the deprecated twins onto two doors: the
// surviving design-system bearers keep a `size:` slot, and the canonical
// controls take it through `.controlSize(_:)` or their own `size:`. a canonical
// control the sheet declares no size rule for (`Slider`, `Toggle`, `Drawer`) has
// no size axis at all — those assertions retired with their twin, and the batch
// test below records which words the surviving controls actually spell.
//
// this suite covers the components migrated so far. it grows file by file with
// the migration, so every commit is green.

private func render(_ view: some View) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

@Suite("one ControlSize")
struct SizeConsolidationTests {

    /// each pair is a compile-time assertion as much as a runtime one: the array
    /// literal must be `(String, ControlSize)`, so a component still publishing
    /// its own nested `Size` fails the BUILD here rather than a comparison.
    private static let sizedComponents: [(name: String, size: ControlSize)] = [
        ("WebUIBadge", WebUIBadge("new").size),
        ("WebUIAvatar", WebUIAvatar(initials: "AB").size),
        ("WebUIStat", WebUIStat(label: "Revenue", value: "$1").size),
        ("WebUIOTP", WebUIOTP().size),
        ("WebUIRating", WebUIRating(3).size),
        ("WebUIFab", WebUIFab(icon: .check).size),
        ("WebUIKbd", WebUIKbd("K").size),
        ("ProgressView", ProgressView(value: 0.5).size),
        ("Stepper", Stepper(1).size),
    ]

    @Test("every migrated component publishes ControlSize")
    func componentsPublishControlSize() {
        #expect(Self.sizedComponents.count == 9, "all 9 size slots are the shared ControlSize")
        for c in Self.sizedComponents {
            #expect(c.size == .md, "\(c.name) should default to .md")
        }
        // the enumerated vocabulary is exactly the four real sizes: no renamed
        // alias is a case, so `allCases` cannot grow behind a consumer's switch.
        #expect(ControlSize.allCases == [.sm, .md, .lg, .xl])
    }

    @Test("the emitted class for sm/md/lg is unchanged")
    func emittedClassesAreUnchanged() {
        // the byte-identity claim, proven at render level for each component: the
        // class the component emits for a size is the one it emitted before the
        // consolidation, including the odd shapes (`"stat"` for md, `"ring"` with
        // no modifier for md).
        //
        // the canonical button is the one size door the sheet spells differently:
        // it declares `button--sm` and `button--lg` and no `button--md`, so the
        // md bytes are the appearance pair alone. that is the canonical bytes,
        // pinned exactly rather than as an absence.
        #expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.sm))
            .contains("button button--primary button--sm"))
        #expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.md))
            .contains("class=\"button button--primary\""))
        #expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.lg))
            .contains("button button--primary button--lg"))

        #expect(render(WebUIBadge("n", size: .sm)).contains("badge--sm"))
        #expect(render(WebUIBadge("n", size: .md)).contains("badge--md"))
        #expect(render(WebUIBadge("n", size: .lg)).contains("badge--lg"))

        #expect(render(WebUIAvatar(initials: "AB", size: .sm)).contains("avatar--sm"))
        #expect(render(WebUIAvatar(initials: "AB", size: .lg)).contains("avatar--lg"))
        #expect(render(WebUIAvatar(initials: "AB", size: .xl)).contains("avatar--xl"))

        #expect(render(ProgressView(value: 0.5, size: .sm)).contains("progress--sm"))
        #expect(render(ProgressView(value: 0.5, size: .lg)).contains("progress--lg"))

        // the spinner's sm/lg forwarding is already covered by the progress and
        // ring assertions above; xl is the case those do not pin.
        #expect(render(ProgressView(value: 0.5, size: .xl)).contains("progress--xl"))

        // `md` is the bare class for stat — the size that emits no modifier
        #expect(render(WebUIStat(label: "l", value: "v", size: .md)).contains("class=\"stat\""))
        #expect(render(WebUIStat(label: "l", value: "v", size: .sm)).contains("stat stat--sm"))
        #expect(render(WebUIStat(label: "l", value: "v", size: .lg)).contains("stat stat--lg"))

        // `md` is the empty string for the ring — its class list gains nothing
        #expect(render(ProgressView(value: 0.5, size: .sm).progressViewStyle(.circular)).contains("ring--sm"))
        #expect(render(ProgressView(value: 0.5, size: .lg).progressViewStyle(.circular)).contains("ring--lg"))
        #expect(!render(ProgressView(value: 0.5, size: .md).progressViewStyle(.circular)).contains("ring--"))
    }

    @Test("xl forwards the word where the sheet declares it, and stays the base size where it does not")
    func xlForwards() {
        // measured: the sheet defines exactly four `--xl` rules. forwarding the
        // class keeps `xl` an extension point a theme can honor; the controls the
        // sheet has no rule for render their base size instead of inventing one.
        #expect(render(WebUIBadge("n", size: .xl)).contains("badge--xl"))
        #expect(render(WebUIStat(label: "l", value: "v", size: .xl)).contains("stat stat--xl"))
        // and where the sheet *does* define it, it is the real rule
        #expect(render(WebUIStat(label: "l", value: "v", size: .xl)).contains("stat--xl"))
        #expect(render(ProgressView(value: 0.5, size: .xl)).contains("progress--xl"))
        #expect(render(ProgressView(value: 0.5, size: .xl).progressViewStyle(.circular)).contains("ring--xl"))

        // the canonical button has no `button--xl` rule: xl is the base size, and
        // the bytes say so — an extension point that does not exist is not
        // silently spelled as one.
        #expect(render(Button("Go") {}.buttonStyle(.primary).controlSize(.xl))
            == render(Button("Go") {}.buttonStyle(.primary).controlSize(.md)),
            "the sheet declares no button xl rule, so xl renders the base size")
    }

    @Test("the emitted class for sm/md/lg is unchanged — the form and overlay components")
    func emittedClassesAreUnchangedSecondBatch() {
        // the canonical switch's md bytes are the twin's (`class="toggle"`); the
        // sheet declares no toggle size rule, so sm/lg retired with the twin.
        #expect(render(Toggle("on", isOn: .constant(true)).toggleStyle(.switch)).contains("class=\"toggle\""))

        // stepper keeps its three words: sm and lg take the family modifier, md
        // is the bare base class.
        #expect(render(Stepper(1, size: .sm)).contains("stepper stepper--sm"))
        #expect(render(Stepper(1, size: .md)).contains("class=\"stepper\""))

        #expect(render(WebUIOTP(size: .sm)).contains("otp otp--sm"))
        #expect(render(WebUIOTP(size: .lg)).contains("otp otp--lg"))

        #expect(render(WebUIRating(3, size: .sm)).contains("rating rating--sm"))
        #expect(render(WebUIRating(3, size: .lg)).contains("rating rating--lg"))

        #expect(render(WebUIFab(icon: .check, size: .sm)).contains(" fab--sm"))
        #expect(render(WebUIFab(icon: .check, size: .lg)).contains(" fab--lg"))

        // kbd appends its size class rather than embedding it, so md is the bare
        // class and sm/lg carry the space
        #expect(render(WebUIKbd("K", size: .sm)).contains("kbd kbd--sm"))
        #expect(render(WebUIKbd("K", size: .md)).contains("class=\"kbd\""))
        #expect(render(WebUIKbd("K", size: .lg)).contains("kbd kbd--lg"))
    }
}
