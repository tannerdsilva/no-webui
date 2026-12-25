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
/// when every member is a closed `Style([...])` literal over the typed
/// ``StyleDecl`` vocabulary, the member role folds the canonical css bytes and
/// the fnv-1a class token at compile time and appends one pre-folded literal, so
/// a document that ships a scope pays no declaration walk and no `Style`
/// re-fold at run time. a member the fold cannot read (a helper call, a computed
/// `static var`, a `Style` carrying branches) degrades the whole scope to the
/// runtime compiler — ``StyleCompiler/compile(_:layer:)`` — and reports a
/// compile-time note, never an error: the fallback ships the same bytes, only
/// slower.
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
	/// the closed path appends the pre-folded sheet bytes once; the fallback
	/// path compiles the catalog at run time and appends the compiler's own css.
	/// both write the same bytes — the fold is a compile-time shortcut, not a
	/// second dialect. the folded literal's bytes are static, so the append costs
	/// the buffer's own growth and nothing else: no declaration walk, no `Style`
	/// re-fold, no sheet `String`. (`StaticString` carries no `.utf8` view, so the
	/// literal is read through the `String` literal's utf8 view — same bytes, no
	/// allocation.)
	private static func writeBody(of scope: StyleScopeShape, in context: some MacroExpansionContext) -> String {
		guard let css = SheetFold.sheet(scope) else {
			reportFallback(of: scope, in: context)
			return "    _ = StyleCompiler.write(allStyles, into: &buffer)\n"
		}
		guard !css.isEmpty else { return "" }
		return "    buffer.append(contentsOf: \"\(literalBody(css))\".utf8)\n"
	}

	/// the compile-time note a composed member earns: the scope still works, it
	/// just pays the runtime compile.
	private static func reportFallback(of scope: StyleScopeShape, in context: some MacroExpansionContext) {
		guard let member = scope.members.first(where: { $0.declarations == nil }) else { return }
		context.diagnose(
			Diagnostic(
				node: member.node,
				message: StyleScopeFallbackNote(scope: scope.name, member: member.name)
			)
		)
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

/// a compile-time note, never a warning or an error: a composed member degrades
/// the scope to the runtime compiler, which compiles the same sheet.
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

	init(scope: String, member: String) {
		self.message = "@StyleScope '\(scope)' takes the runtime style compiler: '\(member)' is not a closed Style literal"
	}
}

// MARK: - the scope enum, as both roles read it

/// one `static let <name> = Style(...)` / `static var <name>: Style` a scope declares.
struct StyleScopeMember {
	/// the member name, as written.
	let name: String
	/// the declaring binding, so a fallback note lands on the member itself.
	let node: Syntax
	/// the declaration list when the member is a closed `Style([...])` literal of
	/// typed declarations; `nil` when the member is composed at run time.
	let declarations: [(property: String, value: String)]?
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

		var members: [StyleScopeMember] = []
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
				guard spellsStyle(binding) else { continue }
				members.append(
					StyleScopeMember(
						name: name,
						node: Syntax(binding),
						declarations: binding.initializer.flatMap { StyleDeclFold.styleLiteral($0.value) }
					)
				)
			}
		}
		guard isValid else { return nil }

		return StyleScopeShape(
			name: enumDecl.name.text,
			access: accessPrefix(of: enumDecl),
			members: members,
			staticNames: staticNames
		)
	}

	/// whether a static binding spells a ``Style``: a `Style` type annotation or
	/// a `Style(...)` initializer. any other static constant (a length, a name)
	/// is not a style and stays out of the catalog.
	private static func spellsStyle(_ binding: PatternBindingSyntax) -> Bool {
		if let annotated = binding.typeAnnotation, isStyleType(annotated.type) {
			return true
		}
		guard let initializer = binding.initializer else { return false }
		guard let call = initializer.value.as(FunctionCallExprSyntax.self) else { return false }
		guard let callee = call.calledExpression.as(DeclReferenceExprSyntax.self) else { return false }
		return callee.baseName.text == "Style"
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

/// the sheet the member role folds when every style member is closed.
enum SheetFold {
	/// the canonical document-wide layer order, mirrored from
	/// `CascadeLayer/orderStatement`: framework first, utilities second, host last.
	static let orderStatement = "@layer webui, webui.utilities, host;"
	/// the layer a host's own styles ride, mirrored from `CascadeLayer/host`.
	static let hostLayer = "host"

	/// the compiled sheet's bytes for `scope`, or `nil` when a member is composed.
	///
	/// the walk is `StyleCompiler/compile(_:layer:)`'s: dedupe by class token in
	/// first-seen order, skip a style that declares nothing, and ship no bytes at
	/// all when no rule survives.
	static func sheet(_ scope: StyleScopeShape) -> String? {
		var styles: [[(String, String)]] = []
		styles.reserveCapacity(scope.members.count)
		for member in scope.members {
			guard let declarations = member.declarations else { return nil }
			styles.append(declarations)
		}

		var seen: Set<String> = []
		var rules = ""
		var ruleCount = 0
		for style in styles {
			let token = className(for: style)
			guard seen.insert(token).inserted else { continue }
			guard !style.isEmpty else { continue }
			ruleCount += 1
			rules += "." + token + "{"
			for declaration in style {
				rules += declaration.0 + ":" + declaration.1 + ";"
			}
			rules += "}"
		}
		guard ruleCount > 0 else { return "" }
		return orderStatement + "@layer " + hostLayer + "{" + rules + "}"
	}

	/// the `w-<8 base36>` class token `Style/init(_:branches:)` mints for `style`.
	///
	/// the fold is the one `Style` performs: `property`, `:`, `value`, `;` per
	/// declaration — each text closed by the `0xff` terminator — then the low 41
	/// bits as base36.
	static func className(for style: [(String, String)]) -> String {
		var stream = FNV1a.Stream()
		for declaration in style {
			stream.combine(declaration.0)
			stream.combine(":")
			stream.combine(declaration.1)
			stream.combine(";")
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
		case integer, number, clampedNumber
	}

	// MARK: the style literal

	/// the declaration list of a closed `Style([...])` initializer expression.
	///
	/// closed means: the `Style` initializer itself, a declaration list the fold
	/// reads in full, and no branches — a branch's canonical text is part of the
	/// style's token, so a branched style is never folded here.
	static func styleLiteral(_ expr: ExprSyntax) -> [(property: String, value: String)]? {
		guard let call = expr.as(FunctionCallExprSyntax.self) else { return nil }
		guard let callee = call.calledExpression.as(DeclReferenceExprSyntax.self),
		      callee.baseName.text == "Style" else { return nil }
		var declarations: [(property: String, value: String)]? = nil
		for argument in call.arguments {
			switch argument.label?.text {
			case .none:
				guard declarations == nil, let folded = declarationList(argument.expression) else { return nil }
				declarations = folded
			case .some("branches"):
				// an empty branch list is the closed case spelled out.
				guard let array = argument.expression.as(ArrayExprSyntax.self), array.elements.isEmpty else { return nil }
			default:
				return nil
			}
		}
		return declarations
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
			labelled("color", .color) ?? positional(1, .color)
		}

		switch name {
		case "background": return pair("background", positional(0, .color))
		case "backgroundColor": return pair("background-color", positional(0, .color))
		case "color": return pair("color", positional(0, .color))
		case "accentColor": return pair("accent-color", positional(0, .color))

		case "fontSize":
			if arguments.count == 1, let token = positional(0, .fontSize) { return ("font-size", token) }
			return pair("font-size", positional(0, .length))
		case "fontWeight": return pair("font-weight", positional(0, .fontWeight))
		case "fontFamily": return pair("font-family", positional(0, .fontFamily))
		case "fontStyle": return pair("font-style", positional(0, .fontStyle))
		case "textAlign": return pair("text-align", positional(0, .textAlign))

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
		case "overflow": return pair("overflow", positional(0, .overflow))
		case "position": return pair("position", positional(0, .position))
		case "zIndex": return pair("z-index", positional(0, .integer))

		case "border":
			guard let width = positional(0, .borderWidth), let color = colour() else { return nil }
			return ("border", width + " solid " + color)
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
			// the pixel form: every parameter has a default, so a missing label
			// takes the default rather than failing the fold.
			var x = "0"
			var y = "0"
			var blur = "4"
			var color = "var(--color-border-strong)"
			for argument in arguments {
				switch argument.label {
				case .some("x"): guard let value = intLiteral(argument.value) else { return nil }; x = value
				case .some("y"): guard let value = intLiteral(argument.value) else { return nil }; y = value
				case .some("blur"): guard let value = intLiteral(argument.value) else { return nil }; blur = value
				case .some("color"): guard let value = text(argument.value, as: .color) else { return nil }; color = value
				default: return nil
				}
			}
			return ("box-shadow", x + "px " + y + "px " + blur + "px " + color)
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

		case "lineClamp": return pair("-webkit-line-clamp", positional(0, .integer))
		case "boxOrient": return pair("-webkit-box-orient", positional(0, .boxOrient))
		case "userSelect": return pair("user-select", positional(0, .userSelect))
		case "cursor": return pair("cursor", positional(0, .cursor))
		case "touchAction": return pair("touch-action", positional(0, .touchAction))
		case "outline": return pair("outline", positional(0, .outline))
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
		case .color: return caseText(expr, Tables.color)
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

	/// one spacing argument's css text: a numeric step (`4` is
	/// `var(--space-4)`, `7` is `calc(var(--space-1) * 7)`) or a length the
	/// step scale cannot name (`.px(10)` is `10px`).
	private static func space(_ expr: ExprSyntax) -> String? {
		guard let steps = intLiteral(expr) else { return length(expr) }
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
		"maxWidth": "max-width",
		"display": "display",
		"flex": "flex",
		"flexDirection": "flex-direction",
		"border": "border",
		"borderRadius": "border-radius",
		"gap": "gap",
		"alignItems": "align-items",
		"placeItems": "place-items",
		"overflow": "overflow",
		"gridTemplateColumns": "grid-template-columns"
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
		"info": "var(--color-info)"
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
