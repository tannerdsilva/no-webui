import WebUI

// MARK: - @HTMLComponent

/// the content-case vocabulary for ``HTMLComponent``: one case per content
/// source. the case name is both the init parameter label and the generated
/// `Content` enum case.
public struct ContentCase: Sendable {
    public enum Style: Sendable { case text, builder }
    public let name: String
    public let style: Style
    public let unlabeled: Bool

    public static func text(_ name: String, unlabeled: Bool = false) -> ContentCase {
        ContentCase(name: name, style: .text, unlabeled: unlabeled)
    }

    public static func builder(_ name: String) -> ContentCase {
        ContentCase(name: name, style: .builder, unlabeled: false)
    }
}

/// one init is generated per content case; every stored property of the host
/// struct becomes a shared parameter (declaration order and default
/// expressions preserved verbatim); computed properties are skipped.
///
/// the host declares no child-view generic: every `.builder` case is stored as
/// ``WebUICore/ViewNode``, the product a builder block already has.
///
/// ```swift
/// @HTMLComponent(.text("label", unlabeled: true), .builder("views"))
/// struct ArcButton: WebUI.View {
///     var id: String? = nil
///     var body: some View { … }
/// }
/// ```
/// - Parameter cases: the content cases; each `.builder` case is a
///   `@ViewBuilder` parameter whose block becomes one node.
// the emitted members are `init`, the `ContentKind` discriminator, `kind` and
// one storage named after each content case — the last are built from the
// attribute's arguments, so `named(...)` cannot enumerate them. `arbitrary` is
// therefore required, not a shortcut.
@attached(member, names: arbitrary)
public macro HTMLComponent(_ cases: ContentCase...) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "ComponentMacro")
