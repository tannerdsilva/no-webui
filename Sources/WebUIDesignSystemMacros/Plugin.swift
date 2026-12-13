import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct WebUIDesignSystemMacroPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        WebUIThemeMacro.self,
        IDScopeMacro.self,
        AnchorScopeMacro.self,
        StyleScopeMacro.self,
        ComponentMacro.self,
        IslandPayloadMacro.self,
    ]
}
