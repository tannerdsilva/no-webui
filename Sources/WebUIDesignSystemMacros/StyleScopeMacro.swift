import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - StyleScopeMacro

/// `@StyleScope` — a plain enum becomes a compile-time style catalog.
///
/// the host writes one `static let` per style; the macro writes the two things a
/// ``StyleScope`` needs and a host would otherwise hand-roll:
///
/// - `allStyles`, the style members in declaration order;
/// - `writeStyles(into:)`, the compiled `@layer` sheet as a byte sink.
///
/// when a member is a closed `Style([...])` literal over the typed
/// ``StyleDecl`` vocabulary — branches included, for the `:state`, `@media`,
/// `@container` and `.scoped` cases the fold mirrors — the member role folds
/// the canonical css bytes and the fnv-1a class token at compile time and
/// appends them in one pre-folded literal, so a document that ships a scope
/// pays no declaration walk and no `Style` re-fold at run time. a member the
/// fold cannot read (a helper call, a computed `static var`, a branch case the
/// mirror does not name, a factory or value the tables do not name) takes the
/// runtime compiler — ``StyleCompiler/write(_:layer:into:)`` — on its own: the
/// rest of the scope still folds, and a compile-time note names the exact
/// sub-expression that stopped that member's fold, never an error: the runtime
/// door ships the same rules, only slower.
///
/// ```swift
/// @StyleScope
/// public enum CardStyle {
///     public static let card = Style([.display(.flex), .gap(2)])
/// }
/// ```
///
/// misuse is diagnosed, not crashed: a non-enum host, a generic enum, and a
/// stored instance property each report an error and expand to nothing.
public struct StyleScopeMacro: MemberMacro, ExtensionMacro {

	// MARK: member

	/// the member role: `allStyles` plus `writeStyles(into:)`.
	///
	/// a host that already declares either name keeps its own: the role emits
	/// only what the enum does not spell, so a hand-written `allStyles` (a
	/// filtered catalog, say) is never duplicated.
	public static func expansion(
		of node: AttributeSyntax,
		providingMembersOf declaration: some DeclGroupSyntax,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [DeclSyntax] {
		guard let scope = StyleScopeShape.shape(of: declaration, macro: "@StyleScope", in: context) else {
			return []
		}
		var emitted: [DeclSyntax] = []
		if !scope.staticNames.contains("allStyles") {
			let names = scope.members.map(\.name).joined(separator: ", ")
			emitted.append(
				DeclSyntax(stringLiteral: "\(scope.access)static var allStyles: [Style] {\n    [\(names)]\n}")
			)
		}
		if !scope.staticNames.contains("writeStyles") {
			emitted.append(
				DeclSyntax(stringLiteral: "\(scope.access)static func writeStyles(into buffer: inout [UInt8]) {\n\(writeBody(of: scope, in: context))}")
			)
		}
		return emitted
	}

	/// the body of `writeStyles(into:)`, one indentation level deep.
	///
	/// the members partition by what folded: every closed member lands in one
	/// static byte append, and only the members the fold could not read ride a
	/// runtime `StyleCompiler.write` call. both doors write the same css — the
	/// fold is a compile-time shortcut, not a second dialect. the folded
	/// literal's bytes are static, so the append costs the buffer's own growth
	/// and nothing else: no declaration walk, no `Style` re-fold, no sheet
	/// `String`. (`StaticString` carries no `.utf8` view, so the literal is
	/// read through the `String` literal's utf8 view — same bytes, no
	/// allocation.)
	///
	/// a scope with no dynamic member emits no runtime call; one with no
	/// folded member compiles `allStyles` wholesale, so a host-declared
	/// catalog keeps its filtered view of the scope.
	private static func writeBody(of scope: StyleScopeShape, in context: some MacroExpansionContext) -> String {
		var folded: [FoldedStyle] = []
		var dynamic: [StyleScopeMember] = []
		for member in scope.members {
			if let style = member.style {
				folded.append(style)
			} else {
				dynamic.append(member)
			}
		}
		var body = ""
		let css = SheetFold.sheet(folded)
		if !css.isEmpty {
			body += "    buffer.append(contentsOf: \"\(literalBody(css))\".utf8)\n"
		}
		guard !dynamic.isEmpty else { return body }
		reportFallback(of: scope, members: dynamic, in: context)
		if folded.isEmpty {
			body += "    _ = StyleCompiler.write(allStyles, into: &buffer)\n"
		} else {
			let names = dynamic.map(\.name).joined(separator: ", ")
			body += "    _ = StyleCompiler.write([\(names)], into: &buffer)\n"
		}
		return body
	}

	/// the compile-time note a composed member earns: the scope still works, that
	/// member just pays the runtime compile.
	private static func reportFallback(
		of scope: StyleScopeShape,
		members: [StyleScopeMember],
		in context: some MacroExpansionContext
	) {
		for member in members {
			context.diagnose(
				Diagnostic(
					node: member.node,
					message: StyleScopeFallbackNote(
						scope: scope.name,
						member: member.name,
						reason: member.failure ?? "the member's declarations"
					)
				)
			)
		}
	}

	// MARK: extension

	/// the conformance role: `extension <Enum>: StyleScope {}`.
	///
	/// the witnesses live in the primary declaration (the member role), so the
	/// extension is empty. an invalid host gets no conformance — the member role
	/// has already reported why.
	///
	/// the extension carries no access modifier: swift forbids one on an
	/// extension that declares a protocol conformance, and a conformance is as
	/// visible as the type and the protocol it joins.
	public static func expansion(
		of node: AttributeSyntax,
		attachedTo declaration: some DeclGroupSyntax,
		providingExtensionsOf type: some TypeSyntaxProtocol,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [ExtensionDeclSyntax] {
		guard StyleScopeShape.shape(of: declaration, macro: "@StyleScope", in: nil) != nil else {
			return []
		}
		return [try ExtensionDeclSyntax("extension \(type.trimmed): StyleScope {}")]
	}
}

// MARK: - the note the fallback reports

/// a compile-time note, never a warning or an error: a composed member takes
/// the runtime compiler for itself — the rest of the scope still folds.
///
/// `DiagnosticMessage` requires a `MessageID` carrying a domain and an id, so a
/// standalone note cannot ride the library's `MacroExpansionNoteMessage` (a
/// `NoteMessage`, not a `DiagnosticMessage`). the id is the type's own name —
/// the spelling swift-syntax uses for its macro messages — instead of a
/// hand-typed literal the id census would have to exempt.
struct StyleScopeFallbackNote: DiagnosticMessage {
	let message: String

	var severity: DiagnosticSeverity { .note }

	var diagnosticID: MessageID {
		MessageID(domain: "WebUIDesignSystemMacros", id: String(describing: Self.self))
	}

	/// - Parameters:
	///   - scope: the enum's name.
	///   - member: the style member whose fold failed.
	///   - reason: the exact sub-expression (or declaration) the fold could not read.
	init(scope: String, member: String, reason: String) {
		self.message = "@StyleScope '\(scope)' takes the runtime style compiler: member '\(member)' could not fold '\(reason)'"
	}
}

// MARK: - the scope enum, as both roles read it

/// one `static let <name> = Style(...)` / `static var <name>: Style` a scope declares.
struct StyleScopeMember {
	/// the member name, as written.
	let name: String
	/// the declaring binding, so a fallback note lands on the member itself.
	let node: Syntax
	/// the folded style — its declarations and its branches — when the member is
	/// a closed `Style([...])` literal; `nil` when the member is composed at run
	/// time.
	let style: FoldedStyle?
	/// the sub-expression that stopped the fold, as source text; `nil` when the
	/// member folded. this is what the fallback note names.
	let failure: String?
}

/// a validated style scope: its access level, its style members, every static name.
struct StyleScopeShape {
	/// the enum's name.
	let name: String
	/// the access modifier as an emitted prefix (`"public "`), empty for internal.
	let access: String
	/// the `Style` members, in declaration order.
	let members: [StyleScopeMember]
	/// every static member name, so a role never duplicates a host declaration.
	let staticNames: Set<String>

	/// read and validate `declaration` as a style scope.
	///
	/// `context` is optional so the extension role can re-run the same checks
	/// without reporting a second copy of what the member role already said.
	static func shape(
		of declaration: some DeclGroupSyntax,
		macro: String,
		in context: (any MacroExpansionContext)?
	) -> StyleScopeShape? {
		guard let enumDecl = declaration.as(EnumDeclSyntax.self) else {
			context?.diagnose(
				Diagnostic(
					node: declaration,
					message: MacroExpansionErrorMessage("\(macro) can only be applied to an enum")
				)
			)
			return nil
		}

		// a plain enum: a generic scope would have to name its type arguments,
		// and a style catalog is one static fact about one concrete type.
		var isValid = true
		if let generics = enumDecl.genericParameterClause {
			context?.diagnose(
				Diagnostic(
					node: generics,
					message: MacroExpansionErrorMessage(
						"\(macro) requires a plain enum: '\(enumDecl.name.text)' declares generic parameters"
					)
				)
			)
			isValid = false
		}

		var bindingEntries: [(name: String, binding: PatternBindingSyntax)] = []
		var staticNames: Set<String> = []
		for member in enumDecl.memberBlock.members {
			guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
			let isStatic = variable.modifiers.contains { $0.name.text == "static" }
			for binding in variable.bindings {
				guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
				let name = pattern.identifier.text
				guard isStatic else {
					// a computed instance property is harmless; a stored one is
					// the shape a scope must not have, because nothing could
					// enumerate its styles.
					guard binding.accessorBlock == nil else { continue }
					context?.diagnose(
						Diagnostic(
							node: binding,
							message: MacroExpansionErrorMessage(
								"\(macro) enum '\(enumDecl.name.text)' declares stored property '\(name)'; a style scope holds only static members"
							)
						)
					)
					isValid = false
					continue
				}
				staticNames.insert(name)
				bindingEntries.append((name: name, binding: binding))
			}
		}

		// the names that spell a ``Style``, to a fixed point: a `: Style`
		// annotation, a `Style(...)` call, or a `.overriding(...)` chain rooted
		// at one of them — a sibling literal in this same scope, declared before
		// or after. resolving the set first lets a member override a sibling
		// without depending on declaration order.
		var styleNames: Set<String> = []
		var grew = true
		while grew {
			grew = false
			for entry in bindingEntries where !styleNames.contains(entry.name) {
				if spellsStyle(entry.binding, siblings: styleNames) {
					styleNames.insert(entry.name)
					grew = true
				}
			}
		}

		// fold in declaration order, so a `.overriding(...)` receiver can name an
		// earlier sibling's already-folded declarations; a forward reference is
		// picked up by repeating the pass until no new member folds.
		var foldedSiblings: [String: FoldedStyle] = [:]
		let styledEntries = bindingEntries.filter { styleNames.contains($0.name) }
		var progressed = true
		while progressed {
			progressed = false
			for entry in styledEntries where foldedSiblings[entry.name] == nil {
				guard let initializer = entry.binding.initializer,
				      let style = StyleDeclFold.styleLiteral(initializer.value, siblings: foldedSiblings)
				else { continue }
				foldedSiblings[entry.name] = style
				progressed = true
			}
		}

		var members: [StyleScopeMember] = []
		for entry in styledEntries {
			let style = foldedSiblings[entry.name]
			let failure = style == nil
				? StyleScopeShape.failureReason(of: entry.binding, siblings: foldedSiblings)
				: nil
			members.append(
				StyleScopeMember(
					name: entry.name,
					node: Syntax(entry.binding),
					style: style,
					failure: failure
				)
			)
		}
		guard isValid else { return nil }

		return StyleScopeShape(
			name: enumDecl.name.text,
			access: accessPrefix(of: enumDecl),
			members: members,
			staticNames: staticNames
		)
	}

	/// the exact sub-expression that stopped `binding` from folding, as one line
	/// of source text: the initializer's offending element, or — for a computed
	/// member, which carries no initializer — the accessor block as written.
	private static func failureReason(
		of binding: PatternBindingSyntax,
		siblings: [String: FoldedStyle]
	) -> String {
		if let initializer = binding.initializer {
			return StyleDeclFold.failureText(in: initializer.value, siblings: siblings)
		}
		if let accessors = binding.accessorBlock {
			return StyleDeclFold.singleLine(accessors.trimmed.description)
		}
		return "the member's declarations"
	}

	/// whether a static binding spells a ``Style``: a `Style` type annotation or
	/// a `Style(...)` initializer. any other static constant (a length, a name)
	/// is not a style and stays out of the catalog.
	///
	/// `siblings` is the set of static names that already spell a `Style`, so
	/// `base.overriding(.color(.primary))` counts when `base` is one of them.
	private static func spellsStyle(_ binding: PatternBindingSyntax, siblings: Set<String>) -> Bool {
		if let annotated = binding.typeAnnotation, isStyleType(annotated.type) {
			return true
		}
		guard let initializer = binding.initializer else { return false }
		return spellsStyle(initializer.value, siblings: siblings)
	}

	/// whether `expr` is a `Style` value: a `Style(...)` call or an
	/// `.overriding(...)` chain over one (or over a sibling style).
	private static func spellsStyle(_ expr: ExprSyntax, siblings: Set<String>) -> Bool {
		guard let call = expr.as(FunctionCallExprSyntax.self) else { return false }
		if let callee = call.calledExpression.as(DeclReferenceExprSyntax.self) {
			return callee.baseName.text == "Style"
		}
		guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
		      member.declName.baseName.text == "overriding",
		      let base = member.base
		else { return false }
		if let reference = base.as(DeclReferenceExprSyntax.self) {
			return siblings.contains(reference.baseName.text)
		}
		return spellsStyle(base, siblings: siblings)
	}

	/// whether a type annotation names `Style`, bare or qualified.
	private static func isStyleType(_ type: TypeSyntax) -> Bool {
		if let identifier = type.as(IdentifierTypeSyntax.self) { return identifier.name.text == "Style" }
		if let member = type.as(MemberTypeSyntax.self) { return member.name.text == "Style" }
		return false
	}

	/// the enum's own access level as an emitted prefix.
	private static func accessPrefix(of declaration: some DeclGroupSyntax) -> String {
		for modifier in declaration.modifiers {
			switch modifier.name.text {
			case "public", "package", "fileprivate", "private", "internal":
				return modifier.name.text + " "
			default:
				continue
			}
		}
		return ""
	}
}
