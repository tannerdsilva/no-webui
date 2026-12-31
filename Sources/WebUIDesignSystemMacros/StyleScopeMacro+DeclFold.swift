import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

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
		case appearanceValue, colorSchemeValue, gridLine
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
		case "order":
			guard arguments.count == 1, arguments[0].label == nil,
			      let value = signedInt(arguments[0].value) else { return nil }
			return ("order", String(value))
		case "appearance": return pair("appearance", positional(0, .appearanceValue))
		case "gridColumn": return pair("grid-column", positional(0, .gridLine))
		case "gridRow": return pair("grid-row", positional(0, .gridLine))
		case "columns": return pair("columns", positional(0, .integer))
		case "colorScheme": return pair("color-scheme", positional(0, .colorSchemeValue))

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
		case .appearanceValue: return caseText(expr, Tables.appearanceValue)
		case .colorSchemeValue: return caseText(expr, Tables.colorSchemeValue)
		case .gridLine: return gridLine(expr)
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

	/// one ``GridLineValue``'s css text: `auto`, `<line>`, `span <n>` or
	/// `<start> / <end>`.
	private static func gridLine(_ expr: ExprSyntax) -> String? {
		guard let call = memberCall(expr) else { return nil }
		switch call.name {
		case "auto":
			guard call.arguments.isEmpty else { return nil }
			return "auto"
		case "line":
			guard call.arguments.count == 1, call.arguments[0].label == nil,
			      let value = signedInt(call.arguments[0].value) else { return nil }
			return String(value)
		case "span":
			guard call.arguments.count == 1, call.arguments[0].label == nil,
			      let value = signedInt(call.arguments[0].value) else { return nil }
			return "span " + String(value)
		case "lines":
			guard call.arguments.count == 2,
			      let startArgument = call.arguments.first(where: { $0.label == "start" }),
			      let endArgument = call.arguments.first(where: { $0.label == "end" }),
			      let start = signedInt(startArgument.value),
			      let end = signedInt(endArgument.value) else { return nil }
			return String(start) + " / " + String(end)
		default:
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
