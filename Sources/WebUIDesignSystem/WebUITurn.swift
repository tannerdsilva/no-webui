import WebUI

// MARK: - Turn transparency components
//
// The per-turn transparency region of an agent chat: a collapsible
// reasoning transcript, one block per tool the agent executed, and a muted
// one-line turn summary. The CSS lives in `design-system.css`
// (`.turn-reasoning`, `.turn-tool`, `.turn-summary` — token-only) and these
// components are the Swift surface for it. Any no-webui agent host that
// surfaces live turns composes these instead of hand-writing markup.

// MARK: - Turn regions

/// the live regions one streamed turn owns.
///
/// a host that streams a turn writes two regions in place: the assistant text
/// and the reasoning transcript. naming them with a scope case keeps the host
/// from spelling a literal like `live-turn-text` by hand, and gives the region
/// policy, the fragment writer and the accessibility mirror the same 8-byte
/// identity — so an exclusion and its writer cannot drift apart.
///
/// ```swift
/// Element(.span, []) { Text(chunk) }.region(WebUITurnRegion.text)
/// FragmentUpdate.text(WebUITurnRegion.text.token, value: chunk)
/// ```
@IDScope
public enum WebUITurnRegion {
	/// the assistant text of the current turn.
	case text
	/// the reasoning transcript of the current turn.
	case thinking
}

/// a collapsible transcript of the model's reasoning (CoT) for one turn.
/// wraps a `<details>`/`<summary>` disclosure, styled by the design system.
public struct WebUIReasoningBlock: View {
    public let reasoning: String

    public init(_ reasoning: String) {
        self.reasoning = reasoning
    }

    public var body: some View {
        Element(.details, [.sheetClass(SheetClass.turnReasoning)]) {
            Element(.summary, []) { Text(RenderContext.currentStrings.reasoning) }
            Element(.pre, []) { Text(reasoning) }
        }
    }
}

/// one tool the agent executed during a turn: name (+ optional duration
/// meta), the arguments it received, and the (optionally truncated) result.
/// `isError` switches the block to the error variant styling.
public struct WebUIToolStep: View {
    public let name: String
    public let arguments: String
    public let result: String
    public let isError: Bool
    /// rendered inline after the name, e.g. " · 120ms".
    public let meta: String?

    public init(
        name: String,
        arguments: String = "",
        result: String = "",
        isError: Bool = false,
        meta: String? = nil
    ) {
        self.name = name
        self.arguments = arguments
        self.result = result
        self.isError = isError
        self.meta = meta
    }

    public var body: some View {
        var root: [ElementAttribute] = [.sheetClass(SheetClass.turnTool)]
        if isError { root.append(.sheetClass(SheetClass.turnToolError)) }
        return Element(.div, root) {
            Element(.span, [.sheetClass(SheetClass.turnToolName)]) {
                Text(name)
                if let meta { Text(meta) }
            }
            Element(.pre, [.sheetClass(SheetClass.turnToolArgs)]) { Text(arguments) }
            Element(.pre, [.sheetClass(SheetClass.turnToolResult)]) { Text(result) }
        }
    }
}

/// a compact muted summary line for one turn
/// (e.g. "3 tools · 1.2k tokens · 4 iterations").
public struct WebUITurnSummary: View {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.turnSummary)]) { Text(text) }
    }
}
