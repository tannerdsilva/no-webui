import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - ChildViewGeneric

/// the A6 migration refusal, shared by `@StyledElement` and `@HTMLComponent`.
///
/// both macros store their children as ``WebUICore/ViewNode`` now, so a host
/// that still declares a generic content parameter carries dead syntax: nothing
/// the macro emits names it, and a call site cannot infer it — `SetRow { … }`
/// would fail to infer `Content` rather than build an element. the parameter is
/// therefore refused at the clause, with the one edit that removes it.
///
/// the diagnostic is emitted **once**, from the member role. both roles return
/// `[]` afterwards, so a follow-on "does not conform to StyledElement" error
/// never crowds out the message that explains the real problem.
enum ChildViewGeneric {

    /// the fix-it's own message: it names both edits, because the change that
    /// removes a `where` clause is the same fix-it.
    static let fixItMessage = "remove the generic parameter clause and any `where` clause"

    /// diagnose the host's generic parameter clause, when it has one.
    ///
    /// - Parameters:
    ///   - structDecl: the host, whose clause is the diagnostic's anchor.
    ///   - macro: the attribute's spelling, e.g. `@StyledElement`.
    ///   - storage: what the macro now stores instead, as a sentence fragment,
    ///     e.g. ``` `content` is stored as `ViewNode` ```.
    /// - Returns: true when the host was refused; the caller returns `[]`.
    static func reject(
        _ structDecl: StructDeclSyntax,
        macro: String,
        storage: String,
        in context: some MacroExpansionContext
    ) -> Bool {
        guard let clause = structDecl.genericParameterClause else {
            return false
        }

        // two edits, one fix-it: the clause, then the `where` clause that would
        // otherwise dangle beside it. both ranges stop before the final token's
        // trailing trivia — that space belongs to the declaration's next token,
        // and taking it would weld the name to the brace (`struct Box{`).
        var changes: [FixIt.Change] = [
            .replaceText(
                range: clause.positionAfterSkippingLeadingTrivia..<clause.endPositionBeforeTrailingTrivia,
                with: "",
                in: Syntax(structDecl)
            )
        ]
        if let whereClause = structDecl.genericWhereClause {
            // the whitespace before `where` is the *previous* token's trailing
            // trivia, not the clause's leading trivia, so the edit starts where
            // that token's text ends: the `>` here, or the inheritance clause's
            // last token when the host declares one (`struct Box<T>: View where
            // T == View`).
            let start = whereClause.previousToken(viewMode: .sourceAccurate)?
                .endPositionBeforeTrailingTrivia ?? whereClause.position
            changes.append(
                .replaceText(
                    range: start..<whereClause.endPositionBeforeTrailingTrivia,
                    with: "",
                    in: Syntax(structDecl)
                )
            )
        }

        context.diagnose(
            Diagnostic(
                node: clause,
                message: MacroExpansionErrorMessage(
                    "\(macro) no longer takes a child-view generic: \(storage), so remove the generic parameter clause"
                ),
                fixIts: [FixIt(message: MacroExpansionFixItMessage(fixItMessage), changes: changes)]
            )
        )
        return true
    }
}
