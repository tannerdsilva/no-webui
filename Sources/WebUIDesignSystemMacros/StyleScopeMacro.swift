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

// MARK: - the compile-time sheet

/// one folded style member: its declaration list and its parsed branches.
struct FoldedStyle {
	/// the `property:value;` pairs, in emit order.
	let declarations: [(property: String, value: String)]
	/// the branch scopes the style rides, in emit order.
	let branches: [FoldedBranch]
}

/// one folded branch: the compile-time mirror of a supported
/// ``StyleRuleBranch`` case.
///
/// the mirror covers the branch shapes the fold reads — a pseudo-class
/// (`.state`), an at-rule query (`.media`, `.container`) and a scope carrying
/// its own declarations (`.scoped`). every case renders the canonical selector
/// text `StyleRuleBranch/writeSelector(into:)` writes (so the style token
/// matches) and the css `StyleCompiler/writeBranch` emits (so the sheet's
/// bytes match).
indirect enum FoldedBranch {
	/// `:<state raw value>` — `&:hover`.
	case state(String)
	/// `@media <query>`.
	case media(String)
	/// `@container <query>`.
	case container(String)
	/// `<scope>{<declarations>}` — a branch carrying its own declaration list.
	case scoped(FoldedBranch, declarations: [(property: String, value: String)])

	/// the branch's canonical text, marker included — the bytes the style token
	/// folds, mirrored from `StyleRuleBranch/canonicalText`.
	var canonicalText: String {
		switch self {
		case .state(let rawValue):
			return ":" + rawValue
		case .media(let query):
			return "@media " + query
		case .container(let query):
			return "@container " + query
		case .scoped(let scope, let declarations):
			var text = scope.canonicalText + "{"
			for declaration in declarations {
				text += declaration.property + ":" + declaration.value + ";"
			}
			return text + "}"
		}
	}

	/// the css `StyleCompiler/writeBranch` emits for this branch under `token`,
	/// or `nil` when the query is unsafe and the branch is dropped.
	func emittedCSS(token: String, declarations: [(property: String, value: String)]) -> String? {
		switch self {
		case .state(let rawValue):
			return "." + token + ":" + rawValue + SheetFold.block(declarations)
		case .media(let query):
			guard SheetFold.isSafeQuery(query) else { return nil }
			return "@media " + query + "{." + token + SheetFold.block(declarations) + "}"
		case .container(let query):
			guard SheetFold.isSafeQuery(query) else { return nil }
			return "@container " + query + "{." + token + SheetFold.block(declarations) + "}"
		case .scoped(let scope, let own):
			return scope.emittedCSS(token: token, declarations: own)
		}
	}
}

/// the sheet the member role folds over the scope members it could read.
enum SheetFold {
	/// the canonical document-wide layer order, mirrored from
	/// `CascadeLayer/orderStatement`: framework first, utilities second, host last.
	static let orderStatement = "@layer webui, webui.utilities, host;"
	/// the layer a host's own styles ride, mirrored from `CascadeLayer/host`.
	static let hostLayer = "host"

	/// the compiled sheet's bytes for `styles`, the scope's folded members.
	///
	/// the walk is `StyleCompiler/write(_:layer:into:)`'s: dedupe by class
	/// token in first-seen order, skip a style that declares nothing, emit the
	/// base rule only when the style has declarations, then one rule per
	/// branch, and ship no bytes at all when no rule survives.
	static func sheet(_ styles: [FoldedStyle]) -> String {
		var seen: Set<String> = []
		var rules = ""
		var ruleCount = 0
		for style in styles {
			let token = className(for: style.declarations, branches: style.branches)
			guard seen.insert(token).inserted else { continue }
			// an override-only style (a media-scoped delta) has no base
			// declarations, and an empty `.<token>{}` rule is bytes that say
			// nothing: the branch rules are the whole declaration.
			guard !style.declarations.isEmpty || !style.branches.isEmpty else { continue }
			ruleCount += 1
			if !style.declarations.isEmpty {
				rules += "." + token + block(style.declarations)
			}
			for branch in style.branches {
				if let emitted = branch.emittedCSS(token: token, declarations: style.declarations) {
					rules += emitted
				}
			}
		}
		guard ruleCount > 0 else { return "" }
		return orderStatement + "@layer " + hostLayer + "{" + rules + "}"
	}

	/// `{property:value;…}` — one declaration block, in emit order.
	static func block(_ declarations: [(String, String)]) -> String {
		var text = "{"
		for declaration in declarations {
			text += declaration.0 + ":" + declaration.1 + ";"
		}
		return text + "}"
	}

	/// whether an at-rule prelude can ship, mirrored from
	/// `StyleCompiler/isSafeQuery`: an empty query or one carrying `{`, `}`,
	/// `;`, `/*` or `</style` drops its branch.
	static func isSafeQuery(_ query: String) -> Bool {
		guard !query.isEmpty else { return false }
		for sequence in ["{", "}", ";", "/*", "</style"] where query.contains(sequence) {
			return false
		}
		return true
	}

	/// the `w-<8 base36>` class token `Style/init(_:branches:)` mints for a
	/// style: `property`, `:`, `value`, `;` per declaration — each text closed
	/// by the `0xff` terminator — then each branch's canonical text, then the
	/// low 41 bits as base36.
	static func className(
		for style: [(String, String)],
		branches: [FoldedBranch] = []
	) -> String {
		var stream = FNV1a.Stream()
		for declaration in style {
			stream.combine(declaration.0)
			stream.combine(":")
			stream.combine(declaration.1)
			stream.combine(";")
		}
		for branch in branches {
			stream.combine(branch.canonicalText)
		}
		return "w-" + base36(stream.state)
	}
}

// MARK: - the declaration fold

/// folds a closed `Style([...])` literal into its `property:value;` pairs.
///
/// this is a compile-time mirror of ``StyleDecl``'s typed factories and the
/// value vocabularies they take. the mirror is exact by construction: the macro
/// target cannot import `WebUIWire` (it is swift-syntax only), so every table
/// below is a copy, and `StyleScopeMacroTests` pins each folded declaration
/// against the real `StyleDecl` it names — a table that drifts fails the suite.
///
/// anything the mirror cannot read returns `nil`, which sends the whole scope to
/// the runtime compiler rather than folding a guess.
enum StyleDeclFold {

	/// one argument of a folded factory or case call, as the host spelled it.
	typealias Argument = (label: String?, value: ExprSyntax)

	/// the argument vocabularies a ``StyleDecl`` factory takes.
	enum Vocabulary {
		case space, color, radius, shadow, fontSize, fontWeight, fontFamily
		case display, flexDirection, flexWrap, alignItems, alignSelf, justifyContent
		case overflow, textAlign, position, fontStyle, userSelect, boxOrient
		case cursor, touchAction, whiteSpace
		case edge, borderWidth, length, flexShorthand, transform, clipPath, outline, cssProperty
		case textTransformValue, boxSizingValue, fontVariantNumericValue, wordBreakValue
		case overflowWrapValue, textOverflowValue, textDecorationValue, objectFitValue
		case pointerEventsValue, placeItemsValue, borderStyleValue
		case gridTemplate, cssImage
		case integer, number, clampedNumber
	}

	// MARK: the style literal

	/// the folded style of a closed `Style([...])` initializer expression.
	///
	/// closed means: the `Style` initializer itself (or a `.overriding(...)`
	/// chain over one), a declaration list the fold reads in full, and a branch
	/// list every element of which the branch mirror reads — the canonical text
	/// of each branch is part of the style's token, so a branch the mirror
	/// cannot spell sends the member to the runtime compiler.
	///
	/// `siblings` carries the already-folded members of the same `@StyleScope`,
	/// so `base.overriding(.color(.primary))` folds when `base` is one of them.
	static func styleLiteral(
		_ expr: ExprSyntax,
		siblings: [String: FoldedStyle] = [:]
	) -> FoldedStyle? {
		let expression = expr
		// `.overriding(_:)` is `Style`'s in-place declaration replace, so its
		// fold composes the receiver's list with the one replaced declaration
		// and keeps the receiver's branches.
		if let call = expression.as(FunctionCallExprSyntax.self),
		   let member = call.calledExpression.as(MemberAccessExprSyntax.self),
		   member.declName.baseName.text == "overriding",
		   let base = member.base {
			guard call.arguments.count == 1, let only = call.arguments.first, only.label == nil,
			      let parent = styleLiteral(base, siblings: siblings),
			      let replacement = declaration(of: only.expression)
			else { return nil }
			var updated = parent.declarations
			if let index = updated.firstIndex(where: { $0.property == replacement.property }) {
				updated[index] = replacement
			} else {
				updated.append(replacement)
			}
			return FoldedStyle(declarations: updated, branches: parent.branches)
		}
		// a bare sibling reference is a style, but not a closed literal: the
		// fold only reads one whose declarations it already has.
		if let reference = expr.as(DeclReferenceExprSyntax.self), let folded = siblings[reference.baseName.text] {
			return folded
		}
		guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
		guard let callee = call.calledExpression.as(DeclReferenceExprSyntax.self),
		      callee.baseName.text == "Style" else { return nil }
		var declarations: [(property: String, value: String)]? = nil
		var branches: [FoldedBranch] = []
		for argument in call.arguments {
			switch argument.label?.text {
			case .none:
				guard declarations == nil, let folded = declarationList(argument.expression) else { return nil }
				declarations = folded
			case .some("branches"):
				guard let array = argument.expression.as(ArrayExprSyntax.self) else { return nil }
				var parsed: [FoldedBranch] = []
				parsed.reserveCapacity(array.elements.count)
				for element in array.elements {
					guard let branch = branch(of: element.expression) else { return nil }
					parsed.append(branch)
				}
				branches = parsed
			default:
				return nil
			}
		}
		guard let declarations else { return nil }
		return FoldedStyle(declarations: declarations, branches: branches)
	}

	// MARK: the branch fold

	/// one `StyleRuleBranch` element of a `branches: [...]` list, folded, or
	/// `nil` when the mirror cannot read it.
	///
	/// the supported shapes are the ones the mirror names: `.state(.<case>)`,
	/// `.media(<query>)`, `.container(<query>)` and `.scoped(<scope>,
	/// declarations: [...])`. a `.child`/`.descendant` target or a query the
	/// factories cannot spell sends the whole member to the runtime compiler.
	private static func branch(of element: ExprSyntax) -> FoldedBranch? {
		guard let call = element.as(FunctionCallExprSyntax.self),
		      let callee = call.calledExpression.as(MemberAccessExprSyntax.self)
		else { return nil }
		if let base = callee.base {
			guard let reference = base.as(DeclReferenceExprSyntax.self),
			      reference.baseName.text == "StyleRuleBranch"
			else { return nil }
		}
		let arguments = call.arguments.map { (label: $0.label?.text, value: $0.expression) }
		switch callee.declName.baseName.text {
		case "state":
			guard arguments.count == 1, arguments[0].label == nil,
			      let name = memberCase(arguments[0].value),
			      let rawValue = Tables.styleState[name]
			else { return nil }
			return .state(rawValue)
		case "media":
			guard arguments.count == 1, arguments[0].label == nil,
			      let query = mediaQuery(arguments[0].value)
			else { return nil }
			return .media(query)
		case "container":
			guard arguments.count == 1, arguments[0].label == nil,
			      let query = stringLiteral(arguments[0].value)
			else { return nil }
			return .container(query)
		case "scoped":
			guard arguments.count == 2,
			      arguments[0].label == nil,
			      arguments[1].label == "declarations",
			      let scope = branch(of: arguments[0].value),
			      let declarations = declarationList(arguments[1].value)
			else { return nil }
			return .scoped(scope, declarations: declarations)
		default:
			return nil
		}
	}

	/// one `StyleRuleBranch/media` argument's query text, or `nil` when the
	/// mirror cannot spell it.
	///
	/// a string literal is the string door verbatim; the typed ``MediaQuery``
	/// factories fold to the canonical text `MediaQuery/cssText` spells, and
	/// `.and(_:_:)` joins two with ` and `.
	private static func mediaQuery(_ expr: ExprSyntax) -> String? {
		if let text = stringLiteral(expr) { return text }
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "maxWidth":
			guard call.arguments.count == 1, call.arguments[0].label == nil,
			      let text = length(call.arguments[0].value) else { return nil }
			return "(max-width: " + text + ")"
		case "minWidth":
			guard call.arguments.count == 1, call.arguments[0].label == nil,
			      let text = length(call.arguments[0].value) else { return nil }
			return "(min-width: " + text + ")"
		case "prefersColorSchemeDark":
			guard call.arguments.isEmpty else { return nil }
			return "(prefers-color-scheme: dark)"
		case "prefersReducedMotion":
			guard call.arguments.isEmpty else { return nil }
			return "(prefers-reduced-motion: reduce)"
		case "and":
			guard call.arguments.count == 2, call.arguments[0].label == nil, call.arguments[1].label == nil,
			      let lhs = mediaQuery(call.arguments[0].value),
			      let rhs = mediaQuery(call.arguments[1].value) else { return nil }
			return lhs + " and " + rhs
		default:
			return nil
		}
	}

	/// the declarations of `[...]`, or of `[...].compactMap { $0 }` — the
	/// spelling a list of optional `raw` calls needs to reach `[StyleDecl]`.
	private static func declarationList(_ expr: ExprSyntax) -> [(property: String, value: String)]? {
		if let array = expr.as(ArrayExprSyntax.self) {
			return declarations(of: array.elements.map(\.expression))
		}
		guard let call = expr.as(FunctionCallExprSyntax.self),
		      let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
		      callee.declName.baseName.text == "compactMap",
		      let base = callee.base?.as(ArrayExprSyntax.self),
		      let closure = call.trailingClosure,
		      closure.statements.description.filter({ !$0.isWhitespace }) == "$0"
		else { return nil }
		return declarations(of: base.elements.map(\.expression))
	}

	/// every element folded, or nothing.
	private static func declarations(of elements: [ExprSyntax]) -> [(property: String, value: String)]? {
		var declarations: [(property: String, value: String)] = []
		declarations.reserveCapacity(elements.count)
		for element in elements {
			guard let declaration = declaration(of: element) else { return nil }
			declarations.append(declaration)
		}
		return declarations
	}

	/// one declaration element folded, or `nil` when the fold cannot read it.
	private static func declaration(of element: ExprSyntax) -> (property: String, value: String)? {
		var expression = element
		if let force = expression.as(ForceUnwrapExprSyntax.self) { expression = force.expression }
		if let tuple = expression.as(TupleExprSyntax.self) {
			guard tuple.elements.count == 1, let only = tuple.elements.first, only.label == nil else { return nil }
			expression = only.expression
		}
		guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
		guard let callee = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
		guard callee.base == nil || callee.base?.as(DeclReferenceExprSyntax.self) != nil else { return nil }
		let arguments = call.arguments.map { (label: $0.label?.text, value: $0.expression) }
		return factory(callee.declName.baseName.text, arguments: arguments)
	}

	// MARK: the actionable failure

	/// the exact sub-expression that stopped `expr` from folding, as one line of
	/// source text — what the fallback note names.
	///
	/// the walk mirrors ``styleLiteral(_:siblings:)``: the offender is the
	/// offending argument of a `Style(...)` call, the offending declaration
	/// element or branch element of a list, the offending `.overriding(_:)`
	/// argument (or its receiver), and the expression itself for anything else.
	static func failureText(
		in expr: ExprSyntax,
		siblings: [String: FoldedStyle] = [:]
	) -> String {
		guard let call = expr.as(FunctionCallExprSyntax.self) else { return singleLine(expr) }
		if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
		   member.declName.baseName.text == "overriding",
		   let base = member.base {
			guard call.arguments.count == 1, let only = call.arguments.first, only.label == nil else { return singleLine(expr) }
			if declaration(of: only.expression) == nil {
				return singleLine(only.expression)
			}
			if base.as(DeclReferenceExprSyntax.self) != nil {
				// the receiver is a sibling the fold has no closed literal for.
				return singleLine(base)
			}
			return failureText(in: base, siblings: siblings)
		}
		guard let callee = call.calledExpression.as(DeclReferenceExprSyntax.self),
		      callee.baseName.text == "Style"
		else { return singleLine(expr) }
		for argument in call.arguments {
			switch argument.label?.text {
			case .none:
				if declarationList(argument.expression) == nil { return offendingElement(of: argument.expression) }
			case .some("branches"):
				if let offender = offendingBranch(of: argument.expression) { return offender }
				return "branches: " + singleLine(argument.expression)
			case .some(let label):
				return label + ": " + singleLine(argument.expression)
			}
		}
		return singleLine(expr)
	}

	/// the first element of a branch list the branch mirror cannot read, or
	/// `nil` when the argument's shape is not an array literal the fold reads.
	private static func offendingBranch(of expr: ExprSyntax) -> String? {
		guard let array = expr.as(ArrayExprSyntax.self) else { return nil }
		for element in array.elements where branch(of: element.expression) == nil {
			return singleLine(element.expression)
		}
		return nil
	}

	/// the first element of a declaration list that does not fold, or the list
	/// itself when the shape is not one the fold reads.
	private static func offendingElement(of expr: ExprSyntax) -> String {
		var elements: [ExprSyntax]?
		if let array = expr.as(ArrayExprSyntax.self) {
			elements = array.elements.map(\.expression)
		} else if let call = expr.as(FunctionCallExprSyntax.self),
		          let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
		          callee.declName.baseName.text == "compactMap",
		          let base = callee.base?.as(ArrayExprSyntax.self) {
			elements = base.elements.map(\.expression)
		}
		for element in elements ?? [] where declaration(of: element) == nil {
			return singleLine(element)
		}
		return singleLine(expr)
	}

	/// `syntax`'s source text with every whitespace run collapsed to one space.
	static func singleLine(_ syntax: some SyntaxProtocol) -> String {
		singleLine(syntax.trimmed.description)
	}

	/// `text` with every whitespace run collapsed to one space and the ends
	/// trimmed.
	static func singleLine(_ text: String) -> String {
		var out = ""
		var pendingSpace = false
		for character in text {
			if character.isWhitespace {
				if !out.isEmpty { pendingSpace = true }
				continue
			}
			if pendingSpace {
				out.append(" ")
				pendingSpace = false
			}
			out.append(character)
		}
		return out
	}

	// MARK: the factory table

	/// the `property`, `value` pair one `StyleDecl` factory emits.
	///
	/// the switch is `StyleDecl`'s factory list, one case per overload set. a
	/// factory this file does not name (``StyleDecl/set(_:_:)``, whose custom
	/// property name is minted at run time) returns `nil`.
	private static func factory(_ name: String, arguments: [Argument]) -> (property: String, value: String)? {
		func pair(_ property: String, _ value: String?) -> (property: String, value: String)? {
			guard let value else { return nil }
			return (property, value)
		}
		func positional(_ index: Int, _ vocabulary: Vocabulary) -> String? {
			guard index < arguments.count, arguments[index].label == nil else { return nil }
			return text(arguments[index].value, as: vocabulary)
		}
		func labelled(_ label: String, _ vocabulary: Vocabulary) -> String? {
			guard let argument = arguments.first(where: { $0.label == label }) else { return nil }
			return text(argument.value, as: vocabulary)
		}
		func colour() -> String? {
			// the labelled `color:` door first, then the positional one: a
			// single-argument colour factory (`borderColor(_:)`) reads index 0,
			// a two-argument one (`border(_:color:)`) reads index 1.
			if let named = labelled("color", .color) { return named }
			if let first = positional(0, .color) { return first }
			return positional(1, .color)
		}

		switch name {
		case "background": return pair("background", positional(0, .color))
		case "backgroundColor": return pair("background-color", positional(0, .color))
		case "color": return pair("color", positional(0, .color))
		case "accentColor": return pair("accent-color", positional(0, .color))

		case "fontSize":
			if arguments.count == 1, let token = positional(0, .fontSize) { return ("font-size", token) }
			return pair("font-size", positional(0, .length))
		case "fontWeight":
			if let token = positional(0, .fontWeight) { return ("font-weight", token) }
			// the numeric door clamps to `1...1000`, so a value outside the range
			// folds to its bound exactly as the factory emits it.
			guard let weight = positional(0, .integer), let number = Int(weight) else { return nil }
			return ("font-weight", String(Swift.min(Swift.max(number, 1), 1000)))
		case "fontFamily": return pair("font-family", positional(0, .fontFamily))
		case "fontStyle": return pair("font-style", positional(0, .fontStyle))
		case "textAlign": return pair("text-align", positional(0, .textAlign))

		// round-2 typography and text flow.
		case "textTransform": return pair("text-transform", positional(0, .textTransformValue))
		case "letterSpacing": return pair("letter-spacing", positional(0, .length))
		case "fontVariantNumeric": return pair("font-variant-numeric", positional(0, .fontVariantNumericValue))
		case "fontFamilyInherit":
			guard arguments.isEmpty else { return nil }
			return ("font-family", "inherit")
		case "fontInherit":
			guard arguments.isEmpty else { return nil }
			return ("font", "inherit")
		case "wordBreak": return pair("word-break", positional(0, .wordBreakValue))
		case "overflowWrap": return pair("overflow-wrap", positional(0, .overflowWrapValue))
		case "textOverflow": return pair("text-overflow", positional(0, .textOverflowValue))
		case "textDecoration": return pair("text-decoration", positional(0, .textDecorationValue))
		case "objectFit": return pair("object-fit", positional(0, .objectFitValue))
		case "pointerEvents": return pair("pointer-events", positional(0, .pointerEventsValue))
		case "aspectRatio":
			// `aspectRatio(_ ratio:)` needs a positive finite ratio and
			// `aspectRatio(width:height:)` positive dimensions; a call that
			// would trap at run time is not folded.
			if arguments.count == 1, arguments[0].label == nil {
				guard let ratio = doubleLiteral(arguments[0].value), ratio.isFinite, ratio > 0 else { return nil }
				return ("aspect-ratio", numberText(ratio))
			}
			guard arguments.count == 2,
			      let width = labelled("width", .integer), let height = labelled("height", .integer),
			      let widthValue = Int(width), let heightValue = Int(height),
			      widthValue > 0, heightValue > 0
			else { return nil }
			return ("aspect-ratio", width + "/" + height)

		case "gap": return pair("gap", positional(0, .space))
		case "padding":
			if arguments.count == 1 {
				if let space = positional(0, .space) { return ("padding", space) }
				return pair("padding", positional(0, .length))
			}
			if arguments.count == 2, arguments[0].label == nil, arguments[1].label == nil {
				guard let edge = positional(0, .edge) else { return nil }
				return pair("padding-" + edge, positional(1, .space))
			}
			guard let vertical = labelled("vertical", .space), let horizontal = labelled("horizontal", .space) else {
				return nil
			}
			return ("padding", vertical + " " + horizontal)
		case "margin":
			if arguments.count == 1 {
				if let space = positional(0, .space) { return ("margin", space) }
				return pair("margin", positional(0, .length))
			}
			// the labelled pair (`margin(vertical:horizontal:)`) folds to the two
			// values `StyleDecl.margin(vertical:horizontal:)` emits, exactly as
			// the `padding` pair above; the positional edge form stays reachable
			// because a two-argument call without labels has no `vertical` label.
			if arguments.count == 2, let vertical = labelled("vertical", .space),
				let horizontal = labelled("horizontal", .space) {
				return ("margin", vertical + " " + horizontal)
			}
			guard arguments.count == 2, arguments[0].label == nil, arguments[1].label == nil else { return nil }
			guard let edge = positional(0, .edge) else { return nil }
			return pair("margin-" + edge, positional(1, .space))
		case "marginInlineStart": return pair("margin-inline-start", positional(0, .space))
		case "marginInlineEnd": return pair("margin-inline-end", positional(0, .space))

		case "width": return pair("width", positional(0, .length))
		case "height": return pair("height", positional(0, .length))
		case "minWidth": return pair("min-width", positional(0, .length))
		case "minHeight": return pair("min-height", positional(0, .length))
		case "maxWidth": return pair("max-width", positional(0, .length))
		case "maxHeight": return pair("max-height", positional(0, .length))
		case "top": return pair("top", positional(0, .length))
		case "right": return pair("right", positional(0, .length))
		case "bottom": return pair("bottom", positional(0, .length))
		case "left": return pair("left", positional(0, .length))

		case "display": return pair("display", positional(0, .display))
		case "flex": return pair("flex", positional(0, .flexShorthand))
		case "flexShrink": return pair("flex-shrink", positional(0, .integer))
		case "flexDirection": return pair("flex-direction", positional(0, .flexDirection))
		case "flexWrap": return pair("flex-wrap", positional(0, .flexWrap))
		case "alignItems": return pair("align-items", positional(0, .alignItems))
		case "alignSelf": return pair("align-self", positional(0, .alignSelf))
		case "justifyContent": return pair("justify-content", positional(0, .justifyContent))
		case "overflow":
			if arguments.count == 1 { return pair("overflow", positional(0, .overflow)) }
			guard let x = labelled("x", .overflow), let y = labelled("y", .overflow) else { return nil }
			return ("overflow", x + " " + y)
		case "overflowX": return pair("overflow-x", positional(0, .overflow))
		case "overflowY": return pair("overflow-y", positional(0, .overflow))
		case "placeItems": return pair("place-items", positional(0, .placeItemsValue))
		case "boxSizing": return pair("box-sizing", positional(0, .boxSizingValue))
		case "gridColumns", "gridTemplateColumns":
			return pair("grid-template-columns", positional(0, .gridTemplate))
		case "position": return pair("position", positional(0, .position))
		case "zIndex": return pair("z-index", positional(0, .integer))

		case "border":
			switch arguments.count {
			case 2:
				guard let width = positional(0, .borderWidth), let color = colour() else { return nil }
				return ("border", width + " solid " + color)
			case 3:
				// `border(_ width:_ style:_ color:)` — the full shorthand.
				guard let width = positional(0, .borderWidth), let style = positional(1, .borderStyleValue),
				      let color = positional(2, .color) else { return nil }
				return ("border", width + " " + style + " " + color)
			case 4:
				// `border(_ edge:_ width:_ style:_ color:)` — one physical side.
				guard let edge = positional(0, .edge), let width = positional(1, .borderWidth),
				      let style = positional(2, .borderStyleValue), let color = positional(3, .color)
				else { return nil }
				return ("border-" + edge, width + " " + style + " " + color)
			default:
				return nil
			}
		case "borderNone":
			guard arguments.isEmpty else { return nil }
			return ("border", "none")
		case "borderColor": return pair("border-color", colour())
		case "borderTop":
			guard let width = positional(0, .borderWidth), let color = colour() else { return nil }
			return ("border-top", width + " solid " + color)
		case "borderBottom":
			guard let width = positional(0, .borderWidth), let color = colour() else { return nil }
			return ("border-bottom", width + " solid " + color)
		case "borderInlineStart":
			guard let width = positional(0, .borderWidth), let color = colour() else { return nil }
			return ("border-inline-start", width + " solid " + color)
		case "cornerRadius":
			if arguments.count == 1, let token = positional(0, .radius) { return ("border-radius", token) }
			return pair("border-radius", positional(0, .length))
		case "shadow":
			if arguments.count == 1, let token = positional(0, .shadow) { return ("box-shadow", token) }
			// the pixel forms: every parameter but the colour has a default, so
			// a missing label takes the default rather than failing the fold.
			// the `ColorToken` door emits three lengths; the `CSSColor` door
			// (`spread:`/`inset:`/a typed colour) emits four plus the colour, so
			// the fold picks the door the argument spelling selects.
			var x = "0"
			var y = "0"
			var blur = "4"
			var spread = "0"
			var inset = false
			var spreadDoor = false
			var color: String?
			for argument in arguments {
				switch argument.label {
				case .some("x"): guard let value = intLiteral(argument.value) else { return nil }; x = value
				case .some("y"): guard let value = intLiteral(argument.value) else { return nil }; y = value
				case .some("blur"): guard let value = intLiteral(argument.value) else { return nil }; blur = value
				case .some("spread"):
					guard let value = intLiteral(argument.value) else { return nil }
					spread = value
					spreadDoor = true
				case .some("inset"):
					guard let value = boolLiteral(argument.value) else { return nil }
					inset = value
					spreadDoor = true
				case .some("color"):
					guard let value = colorText(argument.value) else { return nil }
					color = value
					// `.token(…)`/`.hex(…)`/`.rgba(…)`/a keyword is the typed
					// `CSSColor` door, never a `ColorToken` case.
					if !isColorToken(argument.value) { spreadDoor = true }
				default: return nil
				}
			}
			if spreadDoor {
				guard let color else { return nil }
				let prefix = inset ? "inset " : ""
				return ("box-shadow", prefix + x + "px " + y + "px " + blur + "px " + spread + "px " + color)
			}
			return ("box-shadow", x + "px " + y + "px " + blur + "px " + (color ?? "var(--color-border-strong)"))
		case "clipPath": return pair("clip-path", positional(0, .clipPath))

		case "transform": return pair("transform", positional(0, .transform))
		case "translate":
			guard let x = labelled("x", .length), let y = labelled("y", .length) else { return nil }
			return ("translate", x + " " + y)
		case "scale": return pair("scale", positional(0, .number))
		case "rotate":
			guard let degrees = positional(0, .number) else { return nil }
			return ("rotate", degrees + "deg")
		case "opacity": return pair("opacity", positional(0, .clampedNumber))
		case "blur":
			guard let radius = positional(0, .length) else { return nil }
			return ("filter", "blur(" + radius + ")")
		case "backgroundImage": return pair("background-image", positional(0, .cssImage))

		case "lineClamp": return pair("-webkit-line-clamp", positional(0, .integer))
		case "boxOrient": return pair("-webkit-box-orient", positional(0, .boxOrient))
		case "userSelect": return pair("user-select", positional(0, .userSelect))
		case "cursor": return pair("cursor", positional(0, .cursor))
		case "touchAction": return pair("touch-action", positional(0, .touchAction))
		case "outline": return pair("outline", positional(0, .outline))
		case "outlineOffset": return pair("outline-offset", positional(0, .length))
		case "lineHeight": return pair("line-height", positional(0, .number))
		case "whiteSpace": return pair("white-space", positional(0, .whiteSpace))

		case "raw":
			// the audited door: a property the vocabulary names and a value that
			// cannot end the declaration or the style element. a value the real
			// `raw` would drop is never folded — the scope falls back instead,
			// because a dropped declaration would change the sheet's bytes.
			guard arguments.count == 2,
			      let property = text(arguments[0].value, as: .cssProperty),
			      let value = stringLiteral(arguments[1].value) else { return nil }
			guard isValidPropertyName(property), !value.isEmpty else { return nil }
			let lowered = value.lowercased()
			for sequence in ["{", "}", ";", "/*", "</style"] {
				if value.contains(sequence) || lowered.contains(sequence) { return nil }
			}
			return (property, value)

		default:
			// `set(_:_:)` mints its custom property at run time, so its bytes are
			// not a compile-time fact.
			return nil
		}
	}

	// MARK: reading one value

	/// the argument expression's canonical css text, or `nil` when the fold
	/// cannot read it.
	static func text(_ expr: ExprSyntax, as vocabulary: Vocabulary) -> String? {
		switch vocabulary {
		case .integer:
			return intLiteral(expr)
		case .number:
			guard let value = doubleLiteral(expr) else { return nil }
			return numberText(value)
		case .clampedNumber:
			guard let value = doubleLiteral(expr) else { return nil }
			return numberText(Swift.min(Swift.max(value, 0), 1))
		case .length:
			return length(expr)
		case .borderWidth:
			return borderWidth(expr)
		case .flexShorthand:
			return flexShorthand(expr)
		case .transform:
			return transform(expr)
		case .clipPath:
			return clipPath(expr)
		case .outline:
			return outline(expr)
		case .cssProperty:
			return cssProperty(expr)
		case .space: return space(expr)
		case .color: return colorText(expr)
		case .radius: return caseText(expr, Tables.radius)
		case .shadow: return caseText(expr, Tables.shadow)
		case .fontSize: return caseText(expr, Tables.fontSize)
		case .fontWeight: return caseText(expr, Tables.fontWeight)
		case .fontFamily: return caseText(expr, Tables.fontFamily)
		case .display: return caseText(expr, Tables.displayValue)
		case .flexDirection: return caseText(expr, Tables.flexDirectionValue)
		case .flexWrap: return caseText(expr, Tables.flexWrapValue)
		case .alignItems: return caseText(expr, Tables.alignItemsValue)
		case .alignSelf: return caseText(expr, Tables.alignSelfValue)
		case .justifyContent: return caseText(expr, Tables.justifyContentValue)
		case .overflow: return caseText(expr, Tables.overflowValue)
		case .textAlign: return caseText(expr, Tables.textAlignValue)
		case .position: return caseText(expr, Tables.positionValue)
		case .fontStyle: return caseText(expr, Tables.fontStyleValue)
		case .userSelect: return caseText(expr, Tables.userSelectValue)
		case .boxOrient: return caseText(expr, Tables.boxOrientValue)
		case .cursor: return caseText(expr, Tables.cursorValue)
		case .touchAction: return caseText(expr, Tables.touchActionValue)
		case .whiteSpace: return caseText(expr, Tables.whiteSpaceValue)
		case .edge: return caseText(expr, Tables.edge)
		case .textTransformValue: return caseText(expr, Tables.textTransformValue)
		case .boxSizingValue: return caseText(expr, Tables.boxSizingValue)
		case .fontVariantNumericValue: return caseText(expr, Tables.fontVariantNumericValue)
		case .wordBreakValue: return caseText(expr, Tables.wordBreakValue)
		case .overflowWrapValue: return caseText(expr, Tables.overflowWrapValue)
		case .textOverflowValue: return caseText(expr, Tables.textOverflowValue)
		case .textDecorationValue: return caseText(expr, Tables.textDecorationValue)
		case .objectFitValue: return caseText(expr, Tables.objectFitValue)
		case .pointerEventsValue: return caseText(expr, Tables.pointerEventsValue)
		case .placeItemsValue: return caseText(expr, Tables.placeItemsValue)
		case .borderStyleValue: return caseText(expr, Tables.borderStyleValue)
		case .gridTemplate: return gridTemplate(expr)
		case .cssImage: return cssImage(expr)
		}
	}

	/// a payload-less case's text: `.flex`, `DisplayValue.flex`.
	private static func caseText(_ expr: ExprSyntax, _ table: [String: String]) -> String? {
		guard let member = memberCase(expr) else { return nil }
		return table[member]
	}

	/// the case name of a payload-less member expression.
	private static func memberCase(_ expr: ExprSyntax) -> String? {
		guard let member = expr.as(MemberAccessExprSyntax.self) else { return nil }
		if let base = member.base {
			guard let reference = base.as(DeclReferenceExprSyntax.self) else { return nil }
			guard reference.baseName.text.first?.isUppercase == true else { return nil }
		}
		return member.declName.baseName.text
	}

	/// the case name and arguments of a member call: `.px(12)`, `CSSLength.px(12)`, or `.zero`.
	private static func memberCall(_ expr: ExprSyntax) -> (name: String, arguments: [Argument])? {
		if let call = expr.as(FunctionCallExprSyntax.self) {
			guard let callee = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
			if let base = callee.base {
				guard let reference = base.as(DeclReferenceExprSyntax.self),
				      reference.baseName.text.first?.isUppercase == true else { return nil }
			}
			return (callee.declName.baseName.text, call.arguments.map { (label: $0.label?.text, value: $0.expression) })
		}
		guard let name = memberCase(expr) else { return nil }
		return (name, [])
	}

	/// a type-initializer call: `Space(4)`, `GridTemplate([…])`, `CSSColorStop(…)`,
	/// `HexColor("#fff")` — the callee is a bare type name, not a member.
	private static func typeCall(_ expr: ExprSyntax) -> (name: String, arguments: [Argument])? {
		guard let call = expr.as(FunctionCallExprSyntax.self),
		      let callee = call.calledExpression.as(DeclReferenceExprSyntax.self) else { return nil }
		return (callee.baseName.text, call.arguments.map { (label: $0.label?.text, value: $0.expression) })
	}

	/// a `true` / `false` literal's value.
	private static func boolLiteral(_ expr: ExprSyntax) -> Bool? {
		guard let literal = expr.as(BooleanLiteralExprSyntax.self) else { return nil }
		switch literal.literal.text {
		case "true": return true
		case "false": return false
		default: return nil
		}
	}

	/// the css text of `label`'s argument, read as `vocabulary`.
	private static func labelledText(
		_ arguments: [Argument],
		_ label: String,
		as vocabulary: Vocabulary
	) -> String? {
		guard let argument = arguments.first(where: { $0.label == label }) else { return nil }
		return text(argument.value, as: vocabulary)
	}

	// MARK: colours, tokens and images

	/// whether `expr` is a ``ColorToken`` case: a payload-less member the role
	/// table names. the typed `CSSColor` spellings (`.token(…)`, `.hex(…)`,
	/// `.rgba(…)`, the three keywords) are not.
	private static func isColorToken(_ expr: ExprSyntax) -> Bool {
		guard let name = memberCase(expr) else { return false }
		return Tables.color[name] != nil
	}

	/// one colour argument's css text: a ``ColorToken`` role, or a typed
	/// ``CSSColor`` value (`.token(…)`, `.hex(…)`, `.rgba(…)`, `.mix(…)`, or a
	/// keyword). both doors emit the same `var(--color-…)` bytes for a token.
	private static func colorText(_ expr: ExprSyntax) -> String? {
		if let call = memberCall(expr) {
			switch call.name {
			case "rgba": return rgbaText(call.arguments)
			case "hex": return hexText(call.arguments)
			case "mix": return mixText(call.arguments)
			case "token":
				guard call.arguments.count == 1 else { return nil }
				return caseText(call.arguments[0].value, Tables.color)
			default: break
			}
		}
		if let name = memberCase(expr) {
			switch name {
			case "transparent": return "transparent"
			case "inherit": return "inherit"
			case "current": return "currentColor"
			default: break
			}
		}
		return caseText(expr, Tables.color)
	}

	/// `rgba(<r>, <g>, <b>, <a>)` — the channels clamp to `0...255` and the
	/// alpha to `0...1`, exactly as `CSSColor.writeCSS` emits them.
	private static func rgbaText(_ arguments: [Argument]) -> String? {
		func argument(_ label: String, _ index: Int) -> ExprSyntax? {
			if let named = arguments.first(where: { $0.label == label }) { return named.value }
			guard index < arguments.count, arguments[index].label == nil else { return nil }
			return arguments[index].value
		}
		func channel(_ value: Int?) -> String? {
			guard let value else { return nil }
			return String(Swift.min(Swift.max(value, 0), 255))
		}
		guard let r = channel(argument("r", 0).flatMap(signedInt)),
		      let g = channel(argument("g", 1).flatMap(signedInt)),
		      let b = channel(argument("b", 2).flatMap(signedInt)),
		      let alpha = argument("a", 3).flatMap(doubleLiteral)
		else { return nil }
		let clamped = Swift.min(Swift.max(alpha, 0), 1)
		return "rgba(" + r + ", " + g + ", " + b + ", " + numberText(clamped) + ")"
	}

	/// `.hex("#rrggbb")` / `.hex(HexColor("#rrggbb"))` — canonicalised the way
	/// ``HexColor`` canonicalises a literal at init.
	private static func hexText(_ arguments: [Argument]) -> String? {
		guard arguments.count == 1, arguments[0].label == nil else { return nil }
		let argument = arguments[0].value
		var text = stringLiteral(argument)
		if text == nil, let call = typeCall(argument), call.name == "HexColor",
		   call.arguments.count == 1,
		   call.arguments[0].label == nil || call.arguments[0].label == "validating" {
			text = stringLiteral(call.arguments[0].value)
		}
		guard let text else { return nil }
		return canonicalHex(text)
	}

	/// `text` in ``HexColor``'s canonical form, or `nil` when it is not a hex
	/// colour (`#` plus exactly 3, 6 or 8 hex digits).
	private static func canonicalHex(_ text: String) -> String? {
		let bytes = Array(text.utf8)
		guard bytes.first == UInt8(ascii: "#") else { return nil }
		let digits = bytes.dropFirst()
		guard digits.count == 3 || digits.count == 6 || digits.count == 8 else { return nil }
		var out: [UInt8] = [UInt8(ascii: "#")]
		out.reserveCapacity(bytes.count)
		for byte in digits {
			if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
				out.append(byte)
			} else if byte >= UInt8(ascii: "a"), byte <= UInt8(ascii: "f") {
				out.append(byte)
			} else if byte >= UInt8(ascii: "A"), byte <= UInt8(ascii: "F") {
				out.append(byte + 32)
			} else {
				return nil
			}
		}
		return String(decoding: out, as: UTF8.self)
	}

	/// `color-mix(in <space>, <color> <percent>%, <with>)` — the mix weight
	/// clamps to `0...100`, exactly as `CSSColor.writeCSS` emits it.
	private static func mixText(_ arguments: [Argument]) -> String? {
		guard let spaceArgument = arguments.first(where: { $0.label == "space" }),
		      let space = caseText(spaceArgument.value, Tables.colorSpace),
		      let colorArgument = arguments.first(where: { $0.label == "color" }),
		      let color = colorText(colorArgument.value),
		      let percentArgument = arguments.first(where: { $0.label == "percent" }),
		      let percent = doubleLiteral(percentArgument.value),
		      let withArgument = arguments.first(where: { $0.label == "with" }),
		      let with = colorText(withArgument.value)
		else { return nil }
		let weight = Swift.min(Swift.max(percent, 0), 100)
		return "color-mix(in " + space + ", " + color + " " + numberText(weight) + "%, " + with + ")"
	}

	/// one ``GridTemplate``'s css text: the space-separated tracks, or the
	/// `adaptive` tile `repeat(auto-fit|auto-fill,minmax(min(<minimum>px, 100%),<maximum>fr))`.
	private static func gridTemplate(_ expr: ExprSyntax) -> String? {
		if let call = typeCall(expr), call.name == "GridTemplate" {
			return gridTemplateTracks(call.arguments)
		}
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "adaptive":
			guard let minimum = labelledText(call.arguments, "minimum", as: .integer),
			      let minimumValue = Int(minimum), minimumValue > 0
			else { return nil }
			var maximum = "1"
			if let argument = call.arguments.first(where: { $0.label == "maximum" }) {
				guard let value = doubleLiteral(argument.value), value.isFinite, value > 0 else { return nil }
				maximum = numberText(value)
			}
			var fill = false
			if let argument = call.arguments.first(where: { $0.label == "fill" }) {
				guard let value = boolLiteral(argument.value) else { return nil }
				fill = value
			}
			return "repeat(" + (fill ? "auto-fill" : "auto-fit") + ",minmax(min(" + minimum + "px, 100%)," + maximum + "fr))"
		case "GridTemplate", "init":
			return gridTemplateTracks(call.arguments)
		default:
			return nil
		}
	}

	/// `GridTemplate([<track>, …])`'s tracks, joined by one space.
	private static func gridTemplateTracks(_ arguments: [Argument]) -> String? {
		guard arguments.count == 1, arguments[0].label == nil,
		      let array = arguments[0].value.as(ArrayExprSyntax.self) else { return nil }
		var tracks: [String] = []
		tracks.reserveCapacity(array.elements.count)
		for element in array.elements {
			guard let track = gridTrack(element.expression) else { return nil }
			tracks.append(track)
		}
		return tracks.joined(separator: " ")
	}

	/// one ``GridTrack``'s css text.
	private static func gridTrack(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "auto": return "auto"
		case "minContent": return "min-content"
		case "maxContent": return "max-content"
		case "px":
			guard let value = call.arguments.first.flatMap({ intLiteral($0.value) }) else { return nil }
			return value + "px"
		case "percent":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "%"
		case "fr":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "fr"
		case "rem":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "rem"
		case "em":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "em"
		case "length":
			guard call.arguments.count == 1 else { return nil }
			return length(call.arguments[0].value)
		case "minmax":
			guard call.arguments.count == 2,
			      let start = gridTrack(call.arguments[0].value),
			      let end = gridTrack(call.arguments[1].value) else { return nil }
			return "minmax(" + start + "," + end + ")"
		case "repeatCount":
			guard call.arguments.count == 2,
			      let count = intLiteral(call.arguments[0].value),
			      let track = gridTrack(call.arguments[1].value) else { return nil }
			return "repeat(" + count + "," + track + ")"
		case "repeated":
			guard call.arguments.count == 2,
			      let mode = caseText(call.arguments[0].value, Tables.gridRepeat),
			      let track = gridTrack(call.arguments[1].value) else { return nil }
			return "repeat(" + mode + "," + track + ")"
		default: return nil
		}
	}

	/// one ``CSSImage``'s css text. a gradient needs at least two stops; a
	/// shorter list traps in `CSSImage.writeCSS`, so it is not folded.
	private static func cssImage(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "none": return "none"
		case "linear":
			guard let angle = call.arguments.first(where: { $0.label == "angle" }).flatMap({ doubleLiteral($0.value) }),
			      let stopsArgument = call.arguments.first(where: { $0.label == "stops" }),
			      let stops = colorStops(stopsArgument.value), stops.count >= 2
			else { return nil }
			return "linear-gradient(" + numberText(angle) + "deg" + stopText(stops) + ")"
		case "radial":
			guard let radiusX = labelledText(call.arguments, "radiusX", as: .length),
			      let radiusY = labelledText(call.arguments, "radiusY", as: .length),
			      let centerX = labelledText(call.arguments, "centerX", as: .length),
			      let centerY = labelledText(call.arguments, "centerY", as: .length),
			      let stopsArgument = call.arguments.first(where: { $0.label == "stops" }),
			      let stops = colorStops(stopsArgument.value), stops.count >= 2
			else { return nil }
			return "radial-gradient(" + radiusX + " " + radiusY + " at " + centerX + " " + centerY + stopText(stops) + ")"
		default: return nil
		}
	}

	/// `, <stop>` for every stop, in order.
	private static func stopText(_ stops: [String]) -> String {
		var out = ""
		for stop in stops { out += ", " + stop }
		return out
	}

	/// the colour stops of a gradient: `[CSSColorStop(color:position:), …]`.
	private static func colorStops(_ expr: ExprSyntax) -> [String]? {
		guard let array = expr.as(ArrayExprSyntax.self) else { return nil }
		var stops: [String] = []
		stops.reserveCapacity(array.elements.count)
		for element in array.elements {
			guard let stop = colorStop(element.expression) else { return nil }
			stops.append(stop)
		}
		return stops
	}

	/// one ``CSSColorStop``'s css text: `<colour>` or `<colour> <position>`.
	private static func colorStop(_ expr: ExprSyntax) -> String? {
		let call = typeCall(expr) ?? memberCall(expr)
		guard let call, call.name == "CSSColorStop" || call.name == "init" else { return nil }
		guard let colorArgument = call.arguments.first(where: { $0.label == "color" }),
		      let color = colorText(colorArgument.value) else { return nil }
		if let positionArgument = call.arguments.first(where: { $0.label == "position" }) {
			guard let position = length(positionArgument.value) else { return nil }
			return color + " " + position
		}
		return color
	}

	/// one spacing argument's css text: a numeric step (`4` is
	/// `var(--space-4)`, `7` is `calc(var(--space-1) * 7)`), the explicit
	/// `Space(N)` constructor, or a length the step scale cannot name
	/// (`.px(10)` is `10px`).
	private static func space(_ expr: ExprSyntax) -> String? {
		if let steps = intLiteral(expr) { return spaceStep(steps) }
		if let call = typeCall(expr), call.name == "Space" {
			guard call.arguments.count == 1, call.arguments[0].label == nil,
			      let steps = intLiteral(call.arguments[0].value), UInt16(steps) != nil
			else { return nil }
			return spaceStep(steps)
		}
		return length(expr)
	}

	/// one ``Space`` step's css text: the sheet's own property on scale,
	/// `calc(var(--space-1) * N)` off it — `Space.writeCSS`'s spelling.
	private static func spaceStep(_ steps: String) -> String {
		if let sheetStep = Tables.spaceSteps[steps] { return sheetStep }
		return "calc(var(--space-1) * " + steps + ")"
	}

	/// one ``CSSLength``'s css text.
	private static func length(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "zero": return "0"
		case "auto": return "auto"
		case "px":
			guard let value = call.arguments.first.flatMap({ intLiteral($0.value) }) else { return nil }
			return value + "px"
		case "pxDouble":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "px"
		case "percent":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "%"
		case "rem":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "rem"
		case "em":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "em"
		case "dvh":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "dvh"
		case "svh":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "svh"
		case "lvh":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return numberText(value) + "lvh"
		case "custom":
			return call.arguments.first.flatMap { stringLiteral($0.value) }
		default:
			// `.var(CSSVariable(...))` names a property the fold cannot read.
			return nil
		}
	}

	/// one ``BorderWidth``'s css text.
	private static func borderWidth(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "hairline": return "var(--border-width)"
		case "thick": return "var(--border-width-2)"
		case "px":
			guard let value = call.arguments.first.flatMap({ intLiteral($0.value) }) else { return nil }
			return value + "px"
		default: return nil
		}
	}

	/// one ``FlexShorthand``'s css text.
	private static func flexShorthand(_ expr: ExprSyntax) -> String? {
		// `FlexShorthand(grow:shrink:basis:)` is a type-initializer call, not a
		// member call, so it is read before the member-call door.
		if let call = expr.as(FunctionCallExprSyntax.self),
		   let callee = call.calledExpression.as(DeclReferenceExprSyntax.self),
		   callee.baseName.text == "FlexShorthand" {
			return flexShorthand(
				arguments: call.arguments.map { (label: $0.label?.text, value: $0.expression) }
			)
		}
		guard let call = memberCall(expr) else { return nil }
		if call.name == "fill", call.arguments.isEmpty { return "1 1 0%" }
		guard call.name == "FlexShorthand" || call.name == "init" else { return nil }
		return flexShorthand(arguments: call.arguments)
	}

	/// the `<grow> <shrink> <basis>` css text of a ``FlexShorthand`` initializer,
	/// defaults included.
	private static func flexShorthand(arguments: [Argument]) -> String? {
		let grow = arguments.first(where: { $0.label == "grow" }).flatMap { intLiteral($0.value) } ?? "0"
		let shrink = arguments.first(where: { $0.label == "shrink" }).flatMap { intLiteral($0.value) } ?? "1"
		let basis: String
		if let argument = arguments.first(where: { $0.label == "basis" }) {
			guard let text = length(argument.value) else { return nil }
			basis = text
		} else {
			basis = "auto"
		}
		return grow + " " + shrink + " " + basis
	}

	/// one ``TransformValue``'s css text.
	private static func transform(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "none": return "none"
		case "translate":
			guard call.arguments.count == 2,
			      let x = length(call.arguments[0].value),
			      let y = length(call.arguments[1].value) else { return nil }
			return "translate(" + x + ", " + y + ")"
		case "translateX":
			guard let x = call.arguments.first.flatMap({ length($0.value) }) else { return nil }
			return "translateX(" + x + ")"
		case "translateY":
			guard let y = call.arguments.first.flatMap({ length($0.value) }) else { return nil }
			return "translateY(" + y + ")"
		case "scale":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return "scale(" + numberText(value) + ")"
		case "rotate":
			guard let value = call.arguments.first.flatMap({ doubleLiteral($0.value) }) else { return nil }
			return "rotate(" + numberText(value) + "deg)"
		default: return nil
		}
	}

	/// one ``ClipPathValue``'s css text.
	private static func clipPath(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "circle":
			guard let radius = call.arguments.first.flatMap({ length($0.value) }) else { return nil }
			return "circle(" + radius + ")"
		case "ellipse":
			guard call.arguments.count == 2,
			      let x = length(call.arguments[0].value),
			      let y = length(call.arguments[1].value) else { return nil }
			return "ellipse(" + x + " " + y + ")"
		case "inset":
			guard let token = call.arguments.first(where: { $0.label == "round" })
				.flatMap({ caseText($0.value, Tables.radius) }) else { return nil }
			return "inset(0 round " + token + ")"
		default: return nil
		}
	}

	/// one ``OutlineValue``'s css text.
	private static func outline(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "none": return "none"
		case "solid":
			guard call.arguments.count == 2,
			      let width = borderWidth(call.arguments[0].value),
			      let color = caseText(call.arguments[1].value, Tables.color) else { return nil }
			return width + " solid " + color
		case "dashed":
			// the host-only dashed ring carries a typed `CSSColor`.
			guard call.arguments.count == 2,
			      let width = borderWidth(call.arguments[0].value),
			      let color = colorText(call.arguments[1].value) else { return nil }
			return width + " dashed " + color
		default: return nil
		}
	}

	/// one ``CSSProperty``'s name.
	private static func cssProperty(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		if call.name == "custom" {
			guard let name = call.arguments.first.flatMap({ stringLiteral($0.value) }),
			      isValidPropertyName(name) else { return nil }
			return name
		}
		return Tables.cssProperty[call.name]
	}

	// MARK: literals

	/// an integer literal's decimal spelling.
	private static func intLiteral(_ expr: ExprSyntax) -> String? {
		guard let literal = expr.as(IntegerLiteralExprSyntax.self) else { return nil }
		return Int(digitsOf(literal.literal.text)).map(String.init)
	}

	/// an integer literal's value, with the sign the source wrote.
	private static func signedInt(_ expr: ExprSyntax) -> Int? {
		if let text = intLiteral(expr) { return Int(text) }
		if let prefix = expr.as(PrefixOperatorExprSyntax.self), prefix.`operator`.text == "-",
		   let text = intLiteral(prefix.expression) {
			return Int("-" + text)
		}
		return nil
	}

	/// an integer or floating point literal's value.
	private static func doubleLiteral(_ expr: ExprSyntax) -> Double? {
		if let literal = expr.as(IntegerLiteralExprSyntax.self) { return Double(digitsOf(literal.literal.text)) }
		if let literal = expr.as(FloatLiteralExprSyntax.self) { return Double(digitsOf(literal.literal.text)) }
		return nil
	}

	/// a plain single-segment string literal's value; an escape or an
	/// interpolation is not a closed value and is refused.
	private static func stringLiteral(_ expr: ExprSyntax) -> String? {
		guard let literal = expr.as(StringLiteralExprSyntax.self),
		      literal.segments.count == 1,
		      case .stringSegment(let segment) = literal.segments.first else { return nil }
		let text = segment.content.text
		guard !text.contains("\\") else { return nil }
		return text
	}

	/// the literal text without its digit separators.
	private static func digitsOf(_ text: String) -> String {
		text.filter { $0 != "_" }
	}

	// MARK: the value tables

	/// the value vocabularies, mirrored from `WebUIWire`: `StyleDecl.swift`'s
	/// closed enums, `Tokens.swift`'s design tokens, and `Style.swift`'s scales.
	enum Tables {
	/// `StyleState`'s case spellings, mirrored from the enum's raw values.
	static let styleState: [String: String] = [
		"hover": "hover",
		"focus": "focus",
		"focusWithin": "focus-within",
		"focusVisible": "focus-visible",
		"active": "active",
		"disabled": "disabled",
		"checked": "checked",
		"invalid": "invalid",
		"placeholderShown": "placeholder-shown",
		"firstChild": "first-child",
		"lastChild": "last-child"
	]

	static let displayValue: [String: String] = [
		"block": "block",
		"flex": "flex",
		"grid": "grid",
		"inline": "inline",
		"inlineBlock": "inline-block",
		"inlineFlex": "inline-flex",
		"none": "none",
		"webkitBox": "-webkit-box"
	]

	static let flexDirectionValue: [String: String] = [
		"row": "row",
		"rowReverse": "row-reverse",
		"column": "column",
		"columnReverse": "column-reverse"
	]

	static let flexWrapValue: [String: String] = [
		"nowrap": "nowrap",
		"wrap": "wrap",
		"wrapReverse": "wrap-reverse"
	]

	static let alignItemsValue: [String: String] = [
		"stretch": "stretch",
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"baseline": "baseline",
		"start": "start",
		"end": "end"
	]

	static let alignSelfValue: [String: String] = [
		"auto": "auto",
		"stretch": "stretch",
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"baseline": "baseline"
	]

	static let justifyContentValue: [String: String] = [
		"flexStart": "flex-start",
		"flexEnd": "flex-end",
		"center": "center",
		"spaceBetween": "space-between",
		"spaceAround": "space-around",
		"spaceEvenly": "space-evenly"
	]

	static let overflowValue: [String: String] = [
		"visible": "visible",
		"hidden": "hidden",
		"auto": "auto",
		"scroll": "scroll",
		"clip": "clip"
	]

	static let textAlignValue: [String: String] = [
		"left": "left",
		"center": "center",
		"right": "right",
		"justify": "justify",
		"start": "start",
		"end": "end"
	]

	static let positionValue: [String: String] = [
		"relative": "relative",
		"absolute": "absolute",
		"fixed": "fixed",
		"sticky": "sticky"
	]

	static let fontStyleValue: [String: String] = [
		"normal": "normal",
		"italic": "italic",
		"oblique": "oblique"
	]

	static let userSelectValue: [String: String] = [
		"auto": "auto",
		"none": "none",
		"text": "text",
		"all": "all",
		"contain": "contain"
	]

	static let boxOrientValue: [String: String] = [
		"vertical": "vertical",
		"horizontal": "horizontal"
	]

	static let cursorValue: [String: String] = [
		"auto": "auto",
		"default": "default",
		"pointer": "pointer",
		"text": "text",
		"cell": "cell",
		"crosshair": "crosshair",
		"move": "move",
		"grab": "grab",
		"grabbing": "grabbing",
		"notAllowed": "not-allowed"
	]

	static let touchActionValue: [String: String] = [
		"auto": "auto",
		"none": "none",
		"manipulation": "manipulation",
		"panX": "pan-x",
		"panY": "pan-y",
		"panLeft": "pan-left",
		"panRight": "pan-right",
		"panUp": "pan-up",
		"panDown": "pan-down",
		"pinchZoom": "pinch-zoom"
	]

	static let whiteSpaceValue: [String: String] = [
		"normal": "normal",
		"nowrap": "nowrap",
		"pre": "pre",
		"preWrap": "pre-wrap",
		"preLine": "pre-line",
		"breakSpaces": "break-spaces"
	]

	static let edge: [String: String] = [
		"top": "top",
		"right": "right",
		"bottom": "bottom",
		"left": "left"
	]

	// MARK: round-2 vocabularies

	static let textTransformValue: [String: String] = [
		"none": "none",
		"capitalize": "capitalize",
		"uppercase": "uppercase",
		"lowercase": "lowercase"
	]

	static let boxSizingValue: [String: String] = [
		"contentBox": "content-box",
		"borderBox": "border-box"
	]

	static let fontVariantNumericValue: [String: String] = [
		"normal": "normal",
		"tabularNums": "tabular-nums",
		"liningNums": "lining-nums",
		"oldstyleNums": "oldstyle-nums",
		"slashedZero": "slashed-zero",
		"diagonalFractions": "diagonal-fractions"
	]

	static let wordBreakValue: [String: String] = [
		"normal": "normal",
		"breakAll": "break-all",
		"keepAll": "keep-all",
		"breakWord": "break-word"
	]

	static let overflowWrapValue: [String: String] = [
		"normal": "normal",
		"breakWord": "break-word",
		"anywhere": "anywhere"
	]

	static let textOverflowValue: [String: String] = [
		"clip": "clip",
		"ellipsis": "ellipsis"
	]

	static let textDecorationValue: [String: String] = [
		"none": "none",
		"underline": "underline",
		"lineThrough": "line-through",
		"overline": "overline"
	]

	static let objectFitValue: [String: String] = [
		"contain": "contain",
		"cover": "cover",
		"fill": "fill",
		"none": "none",
		"scaleDown": "scale-down"
	]

	static let pointerEventsValue: [String: String] = [
		"auto": "auto",
		"none": "none"
	]

	static let borderStyleValue: [String: String] = [
		"none": "none",
		"solid": "solid",
		"dashed": "dashed",
		"dotted": "dotted"
	]

	static let placeItemsValue: [String: String] = [
		"normal": "normal",
		"stretch": "stretch",
		"center": "center",
		"start": "start",
		"end": "end"
	]

	static let gridRepeat: [String: String] = [
		"autoFit": "auto-fit",
		"autoFill": "auto-fill"
	]

	static let colorSpace: [String: String] = [
		"srgb": "srgb"
	]

	/// `CSSProperty`'s name table. `.custom(_:)` carries its own name, and
	/// ``cssProperty(_:)`` reads it from the call rather than from here.
	static let cssProperty: [String: String] = [
		"backgroundColor": "background-color",
		"color": "color",
		"fontSize": "font-size",
		"fontWeight": "font-weight",
		"fontFamily": "font-family",
		"textAlign": "text-align",
		"padding": "padding",
		"margin": "margin",
		"width": "width",
		"height": "height",
		"minWidth": "min-width",
		"minHeight": "min-height",
		"maxWidth": "max-width",
		"display": "display",
		"flex": "flex",
		"flexDirection": "flex-direction",
		"flexWrap": "flex-wrap",
		"border": "border",
		"borderRadius": "border-radius",
		"borderColor": "border-color",
		"boxShadow": "box-shadow",
		"gap": "gap",
		"alignItems": "align-items",
		"placeItems": "place-items",
		"overflow": "overflow",
		"overflowX": "overflow-x",
		"overflowY": "overflow-y",
		"gridTemplateColumns": "grid-template-columns",
		"lineHeight": "line-height",
		"whiteSpace": "white-space",
		"textTransform": "text-transform",
		"letterSpacing": "letter-spacing",
		"boxSizing": "box-sizing",
		"marginTop": "margin-top",
		"marginRight": "margin-right",
		"marginBottom": "margin-bottom",
		"marginLeft": "margin-left",
		"paddingTop": "padding-top",
		"paddingRight": "padding-right",
		"paddingBottom": "padding-bottom",
		"paddingLeft": "padding-left",
		"font": "font",
		"fontVariantNumeric": "font-variant-numeric",
		"wordBreak": "word-break",
		"overflowWrap": "overflow-wrap",
		"textOverflow": "text-overflow",
		"textDecoration": "text-decoration",
		"objectFit": "object-fit",
		"pointerEvents": "pointer-events",
		"aspectRatio": "aspect-ratio",
		"borderCollapse": "border-collapse",
		"resize": "resize",
		"filter": "filter",
		"transition": "transition",
		"backgroundImage": "background-image",
		"outlineOffset": "outline-offset",
		"transform": "transform",
		"opacity": "opacity",
		"background": "background"
	]

	/// the steps `design-system.css` declares as their own `--space-N` custom
	/// property. `Space.writeCSS` emits exactly these as `var(--space-N)` and
	/// every other step as `calc(var(--space-1) * N)`, so the fold mirrors the
	/// one numeric vocabulary instead of the retired named tokens.
	static let spaceSteps: [String: String] = [
		"0": "var(--space-0)",
		"1": "var(--space-1)",
		"2": "var(--space-2)",
		"3": "var(--space-3)",
		"4": "var(--space-4)",
		"5": "var(--space-5)",
		"6": "var(--space-6)",
		"8": "var(--space-8)",
		"10": "var(--space-10)",
		"12": "var(--space-12)",
		"16": "var(--space-16)",
		"20": "var(--space-20)",
		"24": "var(--space-24)"
	]

	static let color: [String: String] = [
		"primary": "var(--color-primary-500)",
		"primarySolid": "var(--color-primary-solid)",
		"onPrimarySolid": "var(--color-on-primary-solid)",
		"text": "var(--color-text)",
		"textMuted": "var(--color-text-muted)",
		"textFaint": "var(--color-text-faint)",
		"onColor": "var(--color-on-color)",
		"border": "var(--color-border)",
		"borderStrong": "var(--color-border-strong)",
		"background": "var(--color-bg)",
		"backgroundRaised": "var(--color-bg-raised)",
		"backgroundInset": "var(--color-bg-inset)",
		"backgroundSubtle": "var(--color-bg-subtle)",
		"success": "var(--color-success)",
		"warning": "var(--color-warning)",
		"danger": "var(--color-danger)",
		"info": "var(--color-info)",
		// the thirteen host-only roles (`ColorToken`'s `#if !hasFeature(Embedded)`
		// cases): every role the host sheet declares, so a host catalog folds.
		"primarySoft": "var(--color-primary-soft)",
		"primaryStrong": "var(--color-primary-strong)",
		"successSoft": "var(--color-success-soft)",
		"successStrong": "var(--color-success-strong)",
		"warningSoft": "var(--color-warning-soft)",
		"warningStrong": "var(--color-warning-strong)",
		"dangerSoft": "var(--color-danger-soft)",
		"dangerStrong": "var(--color-danger-strong)",
		"infoSoft": "var(--color-info-soft)",
		"infoStrong": "var(--color-info-strong)",
		"textSecondary": "var(--color-text-secondary)",
		"white": "var(--color-white)",
		"surface": "var(--color-surface)"
	]

	static let radius: [String: String] = [
		"none": "var(--radius-none)",
		"sm": "var(--radius-sm)",
		"md": "var(--radius-md)",
		"lg": "var(--radius-lg)",
		"xl": "var(--radius-xl)",
		"xxl": "var(--radius-2xl)",
		"full": "var(--radius-full)",
		"button": "var(--radius-button)",
		"input": "var(--radius-input)",
		"card": "var(--radius-card)",
		"elevated": "var(--radius-elevated)"
	]

	static let shadow: [String: String] = [
		"sm": "var(--shadow-sm)",
		"md": "var(--shadow-md)",
		"lg": "var(--shadow-lg)",
		"xl": "var(--shadow-xl)"
	]

	static let fontSize: [String: String] = [
		"xxs": "var(--font-size-2xs)",
		"xs": "var(--font-size-xs)",
		"sm": "var(--font-size-sm)",
		"md": "var(--font-size-md)",
		"base": "var(--font-size-base)",
		"lg": "var(--font-size-lg)",
		"xl": "var(--font-size-xl)",
		"xxl": "var(--font-size-2xl)",
		"xxxl": "var(--font-size-3xl)",
		"huge": "var(--font-size-4xl)",
		"display": "var(--font-size-5xl)"
	]

	static let fontWeight: [String: String] = [
		"normal": "var(--font-weight-normal)",
		"medium": "var(--font-weight-medium)",
		"semibold": "var(--font-weight-semibold)",
		"bold": "var(--font-weight-bold)"
	]

	static let fontFamily: [String: String] = [
		"sans": "var(--font-sans)",
		"mono": "var(--font-mono)",
		"display": "var(--font-display)"
	]
	}
}

// MARK: - the fnv-1a fold, incrementally

extension FNV1a {
	/// the incremental fold `StyleHash/combine(_:)-(String)` performs: every utf8
	/// byte, then the `0xff` terminator.
	struct Stream {
		/// the running state, `offsetBasis` before the first combine.
		private(set) var state: UInt64 = FNV1a.offsetBasis

		/// fold one text, then its terminator.
		mutating func combine(_ text: String) {
			for byte in text.utf8 {
				state ^= UInt64(byte)
				state &*= FNV1a.prime
			}
			state ^= 0xff
			state &*= FNV1a.prime
		}
	}
}

// MARK: - spelling helpers

/// the low 41 bits of `value` as eight base36 digits, most significant first —
/// `StyleHash/writeBase36(_:into:)`'s spelling, with the `w-` prefix left off.
func base36(_ value: UInt64) -> String {
	var remainder = value & 0x0000_01ff_ffff_ffff
	var packed: UInt64 = 0
	for index in UInt64(0)..<8 {
		let digit = remainder % 36
		remainder /= 36
		packed |= digit << (index * 8)
	}
	var characters: [Character] = []
	characters.reserveCapacity(8)
	for index in (UInt64(0)..<8).reversed() {
		let digit = UInt8((packed >> (index * 8)) & 0xff)
		characters.append(Character(UnicodeScalar(digit < 10 ? 48 + digit : 87 + digit)))
	}
	return String(characters)
}

/// a double without a trailing `.0` — `StyleDecl/number(_:)`'s spelling.
func numberText(_ value: Double) -> String {
	var text = String(value)
	if text.hasSuffix(".0") { text.removeLast(2) }
	return text
}

/// `text` as the body of a Swift string literal: the two characters that would
/// end the literal are escaped, and nothing else is.
func literalBody(_ text: String) -> String {
	var out = ""
	out.reserveCapacity(text.count)
	for character in text {
		switch character {
		case "\\": out += "\\\\"
		case "\"": out += "\\\""
		default: out.append(character)
		}
	}
	return out
}

/// whether `name` is a css property name: letters, digits, `-` and `_`, with no
/// leading digit and at least one thing that is not a dash — `StyleDecl`'s check.
func isValidPropertyName(_ name: String) -> Bool {
	guard !name.isEmpty else { return false }
	var isFirst = true
	var hasIdentCharacter = false
	for scalar in name.unicodeScalars {
		let code = scalar.value
		let isLetter = (code >= 97 && code <= 122) || (code >= 65 && code <= 90)
		let isDigit = code >= 48 && code <= 57
		let isDash = code == 45
		let isUnderscore = code == 95
		guard isLetter || isDigit || isDash || isUnderscore else { return false }
		if isFirst, isDigit { return false }
		if isLetter || isDigit || isUnderscore { hasIdentCharacter = true }
		isFirst = false
	}
	return hasIdentCharacter
}
