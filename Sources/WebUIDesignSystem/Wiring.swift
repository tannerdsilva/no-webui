import WebUI

// MARK: - @Wired / @WireGroup

/// marker annotation on a handler: `@WireGroup` reads the annotated func
/// members in its host and emits one `router.register` call per handler.
/// peer role, empty expansion — the marker itself contributes nothing to the
/// host; all generation happens in the enclosing group macro.
///
/// - deprecated: `@Wired`/`@WireGroup` are the 1.x registration macros. 5.0
///   replaces them with the render-time doors — `.onClick(id:perform:)`,
///   `.control(id:on:perform:)`, `.onAction(_:)` — which settle a
///   `ControlBinding` on the control itself instead of a registrar method.
///   the macros stay compiled (their expansion is pinned) and are removed in
///   6.0.0.
///
/// the handler's return type picks the registration:
/// `[FragmentUpdate]` keeps the fragment door, `HandlerOutcome` registers
/// through `register(outcome:for:)` — so a handler can answer `.refresh`,
/// `.redirect`, `.state`, `.reload` or `.fail` without a second annotation.
///
/// ```swift
/// @WireGroup("chat")
/// extension Controller {
///     @Wired("cb-file", events: [.click])
///     func handleAttachFile(_ event: EventData) async -> [FragmentUpdate] { … }
///
///     @Wired("cb-save", events: [.submit])
///     func handleSave(_ event: EventData) async -> HandlerOutcome { .refresh }
/// }
/// ```
/// - Parameter id: the component id this handler is registered for.
/// - Parameter events: the event types this handler accepts; anything else
///   returns no fragments from the generated registration block (`.fragments([])`
///   on the outcome path — the same nothing).
@available(*, unavailable, message: "replaced by the render-time handler doors — .onClick(id:perform:), .control(id:on:perform:), .onAction(_:); @Wired/@WireGroup are removed in 6.0.0")
@attached(peer)
public macro Wired(_ id: String, events: [HTMLEvent] = [.click]) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "WiredMacro")

/// container macro: generates one `wireGroup_<name>(_ router:)` registrar on
/// the host type from the `@Wired`-annotated func members it sees, in
/// declaration order. one registration per annotated handler; a duplicate id
/// inside a group is a compile error.
///
/// - deprecated: the 1.x registration door, replaced in 5.0 by the
///   render-time handlers (`.onClick(id:perform:)`, `.control(id:on:perform:)`,
///   `.onAction(_:)`); removed in 6.0.0.
///
/// ```swift
/// @WireGroup("chat")
/// extension Controller {
///     @Wired("cb-file", events: [.click])
///     func handleAttachFile(_ event: EventData) async -> [FragmentUpdate] { … }
/// }
/// // controller.wireGroup_chat(router)
/// ```
/// - Parameter name: the group name, which becomes the identifier fragment of
///   the generated `wireGroup_<name>` method. must match `[a-z][a-z0-9_]*`.
// the registrar's name is `wireGroup_<group>`, and `<group>` is a macro
// argument — `names: named(...)` cannot enumerate it, and this compiler rejects
// `prefixed(wireGroup_)` for a member macro whose name is built at expansion
// time ("declaration name 'wireGroup_chat' is not covered by macro"). `arbitrary`
// is therefore required, not a shortcut.
@available(*, unavailable, message: "replaced by the render-time handler doors — .onClick(id:perform:), .control(id:on:perform:), .onAction(_:); @Wired/@WireGroup are removed in 6.0.0")
@attached(member, names: arbitrary)
public macro WireGroup(_ name: String) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "WireGroupMacro")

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
///   `@ElementBuilder` parameter whose block becomes one node.
// the emitted members are `init`, the `ContentKind` discriminator, `kind` and
// one storage named after each content case — the last are built from the
// attribute's arguments, so `named(...)` cannot enumerate them. `arbitrary` is
// therefore required, not a shortcut.
@attached(member, names: arbitrary)
public macro HTMLComponent(_ cases: ContentCase...) =
    #externalMacro(module: "WebUIDesignSystemMacros", type: "ComponentMacro")
