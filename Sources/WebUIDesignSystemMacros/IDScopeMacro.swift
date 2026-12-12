import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// MARK: - IDScopeMacro

/// `@IDScope` — a plain enum becomes a compile-time dom-id scope.
///
/// every case folds to a 64-bit fnv-1a constant over
/// `"<lexicalTypeChain>.<caseName>"`, so the emitted `token` witness carries no
/// string, allocates nothing at runtime, and cannot collide with a same-named
/// case in another enum. the fold is ``StyleHash``'s byte for byte: the same
/// offset basis, the same prime, and the same `0xff` terminator after the seed
/// text.
///
/// two roles: **member** emits `token`, one `switch` arm per case; **extension**
/// attaches the `DOMTarget` conformance. the host writes neither.
///
/// ```swift
/// @IDScope
/// enum PageRegion {
///     case hero
///     case footer
/// }
/// ```
public struct IDScopeMacro: MemberMacro, ExtensionMacro {

	// MARK: member

	/// one `token` switch: `public var token: IDToken` with an inline
	/// `IDToken(rawHash: 0x…)` arm per case.
	///
	/// the seed is the lexical type chain plus the case name, so two enums that
	/// both declare `case panel` mint different tokens. no `default` arm is
	/// emitted: the switch is exhaustive over the host's cases, and a case added
	/// later is a compile error here instead of a silently shared identity.
	public static func expansion(
		of node: AttributeSyntax,
		providingMembersOf declaration: some DeclGroupSyntax,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [DeclSyntax] {
		guard let scope = ScopeEnum.shape(of: declaration, macro: "@IDScope", in: context) else {
			return []
		}
		let arms = scope.cases.map { element in
			"    case .\(element.pattern):\n        IDToken(rawHash: \(hex(FNV1a.hash(scope.seed(for: element)))))"
		}.joined(separator: "\n")
		return [DeclSyntax("""
		public var token: IDToken {
		    switch self {
		\(raw: arms)
		    }
		}
		""")]
	}

	// MARK: extension

	/// the conformance role: `extension <Enum>: DOMTarget {}`.
	///
	/// the witness itself lives in the primary declaration (the member role), so
	/// the extension is empty. an invalid host gets no conformance — the member
	/// role has already reported why, and a second "does not conform" error
	/// beside it would only bury the real diagnostic.
	public static func expansion(
		of node: AttributeSyntax,
		attachedTo declaration: some DeclGroupSyntax,
		providingExtensionsOf type: some TypeSyntaxProtocol,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [ExtensionDeclSyntax] {
		guard ScopeEnum.shape(of: declaration, macro: "@IDScope", in: nil) != nil else {
			return []
		}
		return [try ExtensionDeclSyntax("extension \(type.trimmed): DOMTarget {}")]
	}
}

// MARK: - AnchorScopeMacro

/// `@AnchorScope` — a plain enum becomes a readable url-fragment scope.
///
/// the slug is the case name mapped from camelCase to kebab-case
/// (`case dataNav` -> `"data-nav"`), unless the case declares an explicit
/// `String` raw value, which is rendered verbatim. this is the one opt-in for a
/// human-readable `#fragment`: a dom target's id is an opaque minted token, and
/// only an anchor is meant to be read out of a url.
///
/// two roles: **member** emits `fragmentSlug`, one `switch` arm per case;
/// **extension** attaches the `AnchorScope` conformance.
///
/// ```swift
/// @AnchorScope
/// enum Section {
///     case typography
///     case dataNav
/// }
/// ```
public struct AnchorScopeMacro: MemberMacro, ExtensionMacro {

	// MARK: member

	public static func expansion(
		of node: AttributeSyntax,
		providingMembersOf declaration: some DeclGroupSyntax,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [DeclSyntax] {
		guard let scope = ScopeEnum.shape(of: declaration, macro: "@AnchorScope", in: context) else {
			return []
		}
		var slugs: [(pattern: String, literal: String)] = []
		for element in scope.cases {
			guard let literal = slugLiteral(for: element, macro: "@AnchorScope", in: context) else {
				return []
			}
			slugs.append((pattern: element.pattern, literal: literal))
		}
		let arms = slugs.map { "    case .\($0.pattern):\n        \($0.literal)" }.joined(separator: "\n")
		return [DeclSyntax("""
		public var fragmentSlug: String {
		    switch self {
		\(raw: arms)
		    }
		}
		""")]
	}

	// MARK: extension

	/// the conformance role: `extension <Enum>: AnchorScope {}`.
	///
	/// an unreadable slug (an interpolated raw value, a non-string one) blocks
	/// the conformance too: the member role has reported the bad case, and the
	/// extension must not promise a witness that was never emitted.
	public static func expansion(
		of node: AttributeSyntax,
		attachedTo declaration: some DeclGroupSyntax,
		providingExtensionsOf type: some TypeSyntaxProtocol,
		conformingTo protocols: [TypeSyntax],
		in context: some MacroExpansionContext
	) throws -> [ExtensionDeclSyntax] {
		guard let scope = ScopeEnum.shape(of: declaration, macro: "@AnchorScope", in: nil) else {
			return []
		}
		for element in scope.cases where slugLiteral(for: element, macro: "@AnchorScope", in: nil) == nil {
			return []
		}
		return [try ExtensionDeclSyntax("extension \(type.trimmed): AnchorScope {}")]
	}
}

// MARK: - the scope enum, as both macros read it

/// one case of a scope enum.
struct ScopeCase {
	/// the case identifier without backticks — the hash seed's last component.
	let name: String
	/// the case name as written, backticks intact — the `switch` pattern.
	let pattern: String
	/// the explicit raw value expression, when the case declares one.
	let rawValue: ExprSyntax?
}

/// a validated scope enum: its lexical type chain and its cases.
struct ScopeEnum {
	/// the fully qualified type path, outermost first, `.`-joined.
	let path: String
	let cases: [ScopeCase]

	/// the fnv-1a seed for one case: `"<lexicalTypeChain>.<caseName>"`.
	func seed(for element: ScopeCase) -> String {
		"\(path).\(element.name)"
	}

	/// read and validate `declaration` as a scope enum.
	///
	/// `context` is optional so the extension role can re-run the same checks
	/// without reporting a second copy of what the member role already said: a
	/// `nil` context validates silently and only the answer is used.
	static func shape(
		of declaration: some DeclGroupSyntax,
		macro: String,
		in context: (any MacroExpansionContext)?
	) -> ScopeEnum? {
		guard let enumDecl = declaration.as(EnumDeclSyntax.self) else {
			context?.diagnose(
				Diagnostic(
					node: declaration,
					message: MacroExpansionErrorMessage("\(macro) can only be applied to an enum")
				)
			)
			return nil
		}

		// a plain enum: no generic parameters, because a generic enum's identity
		// would have to name its type arguments, and none are visible here.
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

		// one case per element, in declaration order: the emitted switch follows
		// the host. an associated value has no identity of its own, so it is
		// refused where it is written.
		var cases: [ScopeCase] = []
		for member in enumDecl.memberBlock.members {
			guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
			for element in caseDecl.elements {
				let name = bareName(element.name.text)
				if let parameters = element.parameterClause {
					context?.diagnose(
						Diagnostic(
							node: parameters,
							message: MacroExpansionErrorMessage(
								"\(macro) case '\(name)' has an associated value; a scope enum has no payload"
							)
						)
					)
					isValid = false
				}
				cases.append(
					ScopeCase(
						name: name,
						pattern: element.name.trimmedDescription,
						rawValue: element.rawValue?.value
					)
				)
			}
		}
		guard isValid else { return nil }

		guard !cases.isEmpty else {
			context?.diagnose(
				Diagnostic(
					node: enumDecl.name,
					message: MacroExpansionErrorMessage("\(macro) requires at least one case")
				)
			)
			return nil
		}

		let chain = typeChain(of: declaration, named: enumDecl.name.text, in: context)
		return ScopeEnum(path: chain.joined(separator: "."), cases: cases)
	}

	/// the lexical type chain, outermost first, ending in the enum's own name.
	///
	/// `context.lexicalContext` is ordered innermost first. some compilers hand
	/// the attached declaration itself as the first entry, so a leading entry
	/// that names the enum is dropped rather than counted twice.
	private static func typeChain(
		of declaration: some DeclGroupSyntax,
		named name: String,
		in context: (any MacroExpansionContext)?
	) -> [String] {
		var enclosing: [String] = []
		for node in context?.lexicalContext ?? [] {
			if let enclosingName = typeName(of: node) {
				enclosing.append(enclosingName)
			}
		}
		if enclosing.first == name {
			enclosing.removeFirst()
		}
		return Array(enclosing.reversed()) + [name]
	}

	/// the name an enclosing declaration contributes to the chain, if it is a type.
	private static func typeName(of node: Syntax) -> String? {
		if let decl = node.as(StructDeclSyntax.self) { return decl.name.text }
		if let decl = node.as(ClassDeclSyntax.self) { return decl.name.text }
		if let decl = node.as(EnumDeclSyntax.self) { return decl.name.text }
		if let decl = node.as(ActorDeclSyntax.self) { return decl.name.text }
		if let decl = node.as(ExtensionDeclSyntax.self) { return decl.extendedType.trimmedDescription }
		return nil
	}
}

// MARK: - the fnv-1a fold

/// the fnv-1a 64-bit fold — ``StyleHash``'s arithmetic, mirrored.
///
/// the macro target cannot call `StyleHash` (a `WebUIWire` type, and this
/// target is swift-syntax only), so the constants and the `0xff` terminator are
/// repeated here. `IDScopeMacroTests` pins the fold against `StyleHash` itself,
/// so the two cannot drift apart silently.
enum FNV1a {
	/// the fnv-1a 64-bit offset basis.
	static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
	/// the fnv-1a 64-bit prime.
	static let prime: UInt64 = 0x0000_0100_0000_01b3

	/// fold `text`'s utf8 bytes, then the `0xff` terminator.
	static func hash(_ text: String) -> UInt64 {
		var state = offsetBasis
		for byte in text.utf8 {
			state ^= UInt64(byte)
			state &*= prime
		}
		state ^= 0xff
		state &*= prime
		return state
	}
}

// MARK: - spelling helpers

/// a `UInt64` as a zero-padded sixteen-digit lowercase hex literal.
private func hex(_ value: UInt64) -> String {
	let digits = String(value, radix: 16)
	return "0x" + String(repeating: "0", count: 16 - digits.count) + digits
}

/// the case identifier without backticks.
private func bareName(_ text: String) -> String {
	guard text.count > 2, text.hasPrefix("`"), text.hasSuffix("`") else { return text }
	return String(text.dropFirst().dropLast())
}

/// the slug literal for one case, or `nil` after diagnosing an unreadable one.
///
/// an explicit raw value is re-emitted verbatim (quotes and escapes intact), so
/// `case top = "page-top"` keeps its spelling and a raw value with escapes stays
/// a valid literal. without one, the case name is kebab-cased and quoted.
private func slugLiteral(
	for element: ScopeCase,
	macro: String,
	in context: (any MacroExpansionContext)?
) -> String? {
	guard let raw = element.rawValue else {
		return "\"\(kebab(element.name))\""
	}
	guard let literal = raw.as(StringLiteralExprSyntax.self) else {
		context?.diagnose(
			Diagnostic(
				node: raw,
				message: MacroExpansionErrorMessage(
					"\(macro) case '\(element.name)' raw value must be a plain string literal"
				)
			)
		)
		return nil
	}
	for segment in literal.segments {
		guard case .stringSegment = segment else {
			context?.diagnose(
				Diagnostic(
					node: raw,
					message: MacroExpansionErrorMessage(
						"\(macro) case '\(element.name)' raw value must be a plain string literal"
					)
				)
			)
			return nil
		}
	}
	return literal.trimmedDescription
}

/// `dataNav` -> `data-nav`, `CardH3` -> `card-h3`.
///
/// the same camelCase-to-kebab spelling `@StyledElement` uses for a class name:
/// one name -> one slug, and the mapping is mechanical.
private func kebab(_ name: String) -> String {
	var out = ""
	for character in name {
		if character.isUppercase {
			if !out.isEmpty { out.append("-") }
			out.append(Character(character.lowercased()))
		} else {
			out.append(character)
		}
	}
	return out
}
