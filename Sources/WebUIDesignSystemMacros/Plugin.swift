import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct WebUIDesignSystemMacroPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        WebUIThemeMacro.self,
        IDScopeMacro.self,
        AnchorScopeMacro.self,
        ComponentMacro.self,
        StyledElementMacro.self,
        AxisMacro.self,
        PartMacro.self,
        IslandPayloadMacro.self,
    ]
}
