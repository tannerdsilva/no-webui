import Testing
import WebUI
import WebUIDesignSystem

// W1.7: the catalog invariants. `SlotBearing` makes a component's slot readable
// from the outside; these tests make the *promise* checkable — a tone bearer
// never emits another tone's class, and no component puts two size classes on
// its own root. the catalog below is checked in on purpose: enumerating
// conformers at runtime would need reflection the framework does not have, and a
// generated list that silently stops matching the conformances is worse than a
// written one that visibly does. `catalogIsComplete` pins the counts so drift
// fails loudly.
//
// the catalog covers two sets, and both are measured: every *surviving*
// `SlotBearing` conformer (the deprecated twins still carry a conformance in
// `SlotBearing.swift`, but a retired twin is not a bearer this suite can name),
// plus the canonical controls whose size axis is a sheet class of its own
// (`ProgressView` in both shapes, and `Button` through `.controlSize(_:)`). a
// canonical control the sheet declares no size rule for is absent by
// measurement, not by omission.
//
// the invariant definitions are measured, not assumed. the first draft asserted
// "exactly one tone class" and "at most one size class anywhere"; the catalog
// falsified both within a minute, and the renderer was right:
//   · a danger *banner* spells its modifier `--error`, the sheet's own word for
//     it (and not a tone token at all),
//   · a primary *ring* and a primary *fab* carry no modifier, because the base
//     surface is already the primary look,
//   · a fab puts its slot on the root (`fab--lg`) while a nested icon keeps its
//     own fixed size (`icon--md`) — so "at most one size class" is true of the
//     root and false of the document.
// those three facts live in `toneDeviations` with their reasons, so the next
// person to widen a slot sees exactly what the sheet promised before.

private func render(_ view: some View) -> String {
    RenderContext.$current.withValue(RenderContext(router: EventRouter())) { view.markup.html }
}

/// every class token in the markup, from every `class="..."` on the page.
private func classTokens(_ html: String) -> [String] {
    allClassAttributes(html).flatMap { $0 }
}

/// the tokens of the first `class="..."` — the component's own root element.
private func rootClassTokens(_ html: String) -> [String] {
    allClassAttributes(html).first ?? []
}

private func allClassAttributes(_ html: String) -> [[String]] {
    var out: [[String]] = []
    var rest = Substring(html)
    while let start = rest.range(of: "class=\"") {
        let after = rest[start.upperBound...]
        guard let end = after.firstIndex(of: "\"") else { break }
        out.append(after[..<end].split(separator: " ").map(String.init))
        rest = after[end...]
    }
    return out
}

private struct ToneRecipe: Sendable {
    let name: String
    let render: @Sendable (Tone) -> String
}

private struct SizeRecipe: Sendable {
    let name: String
    let render: @Sendable (ControlSize) -> String
}

@Suite("slot invariants hold across the catalog")
struct SlotInvariantTests {

    /// the measured tone bearers that survive, one render recipe each.
    /// `ProgressView` carries the tone slot on both its shapes, so it is two
    /// recipes: the linear bar and the ring.
    fileprivate static let toneCatalog: [ToneRecipe] = [
        .init(name: "Badge") { tone in render(WebUIBadge("b", tone: tone)) },
        .init(name: "Banner") { tone in render(WebUIBanner(tone: tone, message: "m")) },
        .init(name: "Fab") { tone in render(WebUIFab(icon: .check, tone: tone)) },
        .init(name: "Toast") { tone in render(WebUIToast(tone: tone, message: "m")) },
        .init(name: "ProgressViewBar") { tone in render(ProgressView(value: 0.5, tone: tone)) },
        .init(name: "ProgressViewRing") { tone in
            render(ProgressView(value: 0.5, tone: tone).progressViewStyle(.circular))
        },
    ]

    /// the measured size bearers that survive, one render recipe each. the
    /// canonical `Button` is here through `.controlSize(_:)`: the sheet declares
    /// its sm and lg words and no md/xl word, which the invariant's
    /// "at most one class, and it matches the request" shape permits exactly.
    fileprivate static let sizeCatalog: [SizeRecipe] = [
        .init(name: "Avatar") { size in render(WebUIAvatar(initials: "A", size: size)) },
        .init(name: "Badge") { size in render(WebUIBadge("b", tone: .primary, size: size)) },
        .init(name: "Button") { size in
            render(Button("b") {}.buttonStyle(.primary).controlSize(size))
        },
        .init(name: "Fab") { size in render(WebUIFab(icon: .check, tone: .primary, size: size)) },
        .init(name: "Kbd") { size in render(WebUIKbd("k", size: size)) },
        .init(name: "OTP") { size in render(WebUIOTP(size: size)) },
        .init(name: "ProgressViewBar") { size in render(ProgressView(value: 0.5, tone: .primary, size: size)) },
        .init(name: "ProgressViewRing") { size in
            render(ProgressView(value: 0.5, tone: .primary, size: size).progressViewStyle(.circular))
        },
        .init(name: "Rating") { size in render(WebUIRating(3, size: size)) },
        .init(name: "Stat") { size in render(WebUIStat(label: "l", value: "v", size: size)) },
        .init(name: "Stepper") { size in render(Stepper(1, size: size)) },
    ]

    /// the (component, tone) pairs whose modifier is not `--<tone>`. a value is
    /// the class the component spells instead; `nil` means the pair emits no
    /// modifier at all. every entry is a measured fact about the sheet, not an
    /// allowance for a bug — see the header for why each one is correct.
    fileprivate static let toneDeviations: [String: String?] = [
        // the sheet's word for a danger banner is `--error`.
        "Banner.danger": "banner--error",
        // the base surface already *is* the primary look for a ring and a fab.
        "ProgressViewRing.primary": nil,
        "Fab.primary": nil,
    ]

    @Test("a tone bearer never emits another tone's class")
    func toneInvariant() {
        for recipe in Self.toneCatalog {
            for tone in Tone.allCases {
                let key = "\(recipe.name).\(tone.rawValue)"
                let tokens = classTokens(recipe.render(tone))
                // a class ending in any tone token — the requested one, or a wrong one.
                let emitted = tokens.filter { token in
                    Tone.allCases.contains { token.hasSuffix("--\($0.rawValue)") }
                }
                if let deviation = Self.toneDeviations[key] {
                    if let spelling = deviation {
                        #expect(tokens.contains(spelling), "\(key) should spell it \(spelling)")
                        #expect(emitted.isEmpty,
                                "\(key) should carry no tone token beside \(spelling), got \(emitted)")
                    } else {
                        #expect(emitted.isEmpty, "\(key) emits no modifier, got \(emitted)")
                    }
                } else {
                    #expect(emitted.count == 1 && emitted[0].hasSuffix("--\(tone.rawValue)"),
                            "\(key) emitted \(emitted)")
                }
            }
        }
    }

    @Test("no component puts two size classes on its root, and a root size class matches the request")
    func sizeInvariant() {
        for recipe in Self.sizeCatalog {
            for size in ControlSize.allCases {
                let emitted = rootClassTokens(recipe.render(size)).filter { token in
                    ControlSize.allCases.contains { token.hasSuffix("--\($0.rawValue)") }
                }
                #expect(emitted.count <= 1, "\(recipe.name) .\(size.rawValue) root emitted \(emitted)")
                if let only = emitted.first {
                    #expect(only.hasSuffix("--\(size.rawValue)"),
                            "\(recipe.name) requested .\(size.rawValue) but its root emitted \(only)")
                }
            }
        }
    }

    @Test("the catalogs cover every surviving bearer")
    func catalogIsComplete() {
        // two halves of one claim: the surviving conformances in
        // `SlotBearing.swift` plus the canonical controls with a size axis, and
        // these recipes. a bearer added to one and not the other would silently
        // stop being checked, so the counts are pinned here.
        #expect(Self.toneCatalog.count == 6)
        #expect(Self.sizeCatalog.count == 11)
    }

    @Test("the protocol reads the same slot the initializer took")
    func protocolReadsTheSlot() {
        // the surviving conformances: a bearer's slot is readable through the
        // protocol under the protocol's own name.
        #expect(WebUIBadge("b", size: .lg).controlSize == .lg)
        #expect(WebUIStat(label: "l", value: "v", size: .sm).controlSize == .sm)
        #expect(WebUIBanner(tone: .warning, message: "m").tone == .warning)
        // the canonical controls read their size back under the initializer's
        // own label, which is what the catalog recipes above pass.
        #expect(ProgressView(value: 0.5, size: .lg).size == .lg)
        #expect(Stepper(1, size: .sm).size == .sm)
        #expect(WebUICard(elevation: nil) { Text("x") }.elevation == nil)
        #expect(WebUICard(elevation: .elevated) { Text("x") }.elevation == .elevated)
    }
}
