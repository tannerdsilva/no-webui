import Foundation
import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing
import WebUI
@testable import WebUIDesignSystemMacros

// MARK: - strict expansion helper
//
// `assertMacroExpansion` defaults its failure handler to XCTFail, which is a
// no-op under Swift Testing — every mismatch would be silently swallowed and
// reported PASS. the handler below records a real Swift Testing `Issue` so a
// divergence in the emitted text fails the suite.

private func assertExpansion(
	_ source: String,
	expanded expected: String,
	macros: [String: Macro.Type] = ["StyleScope": StyleScopeMacro.self]
) {
	assertMacroExpansion(
		source,
		expandedSource: expected,
		macroSpecs: macros.mapValues { MacroSpec(type: $0) },
		failureHandler: { spec in Issue.record(Comment(stringLiteral: spec.message)) }
	)
}

/// the expanded source text, without a pass/fail comparison.
///
/// the fallback path reports a compile-time note, and `assertMacroExpansion`
/// counts diagnostics (`: []` by default), so a note-carrying expansion is read
/// through the raw expander instead.
private func expandedSource(
	_ source: String,
	macros: [String: Macro.Type] = ["StyleScope": StyleScopeMacro.self]
) -> String {
	let file = Parser.parse(source: source)
	let tree = file.expand(
		macros: macros,
		contextGenerator: { node in
			BasicMacroExpansionContext(lexicalContext: node.allMacroLexicalContexts())
		}
	)
	return tree.description
}

/// every diagnostic message an expansion reports, in order.
private func diagnostics(
	_ source: String,
	macros: [String: Macro.Type] = ["StyleScope": StyleScopeMacro.self]
) -> [String] {
	let file = Parser.parse(source: source)
	let context = BasicMacroExpansionContext()
	_ = file.expand(macros: macros, contextGenerator: { _ in context })
	return context.diagnostics.map(\.message)
}

/// `StyleHash` folded over one seed text, as the reference implementation.
private func styleHash(_ seed: String) -> UInt64 {
	var hash = StyleHash()
	hash.combine(seed)
	return hash.state
}

/// the pre-folded sheet literal in an expansion, or `nil` when the expansion
/// took the runtime-compiler path.
private func foldedBytes(in text: String) -> String? {
	let marker = "buffer.append(contentsOf: \""
	guard let start = text.range(of: marker) else { return nil }
	let remainder = text[start.upperBound...]
	guard let end = remainder.range(of: "\".utf8)") else { return nil }
	return String(remainder[..<end.lowerBound])
}

/// one expression, read out of a throwaway binding — this swift-syntax has no
/// static expression parser, and a binding keeps the source verbatim.
private func parseExpression(_ source: String) -> ExprSyntax? {
	let file = Parser.parse(source: "let __folded = \(source)")
	return file.statements.first?.item.as(VariableDeclSyntax.self)?
		.bindings.first?.initializer?.value
}

/// the folded declarations of one `Style([...])` source, as `property:value` lines.
private func folded(_ source: String) -> [String]? {
	guard let expression = parseExpression(source) else { return nil }
	return StyleDeclFold.styleLiteral(expression)?.map { "\($0.property):\($0.value)" }
}

/// the same lines, from the real declarations.
private func lines(_ declarations: [StyleDecl]) -> [String] {
	declarations.map { "\($0.property):\($0.value)" }
}

// MARK: - expansion fixtures

@Suite("@StyleScope macro expansion")
struct StyleScopeMacroExpansionTests {

	@Test("@StyleScope on an empty enum emits an empty catalog and a no-op sink")
	func emptyEnum() {
		assertExpansion(
			"""
			@StyleScope
			enum Empty {
			}
			""",
			expanded: """
			enum Empty {

			    static var allStyles: [Style] {
			        []
			    }

			    static func writeStyles(into buffer: inout [UInt8]) {
			    }
			}

			extension Empty: StyleScope {
			}
			"""
		)
	}

	@Test("@StyleScope keeps declaration order in allStyles")
	func declarationOrder() {
		assertExpansion(
			"""
			@StyleScope
			enum Ordered {
			    static let first = Style([.display(.flex)])
			    static let second = Style([.gap(2)])
			    static let third = Style([.color(.text)])
			}
			""",
			expanded: """
			enum Ordered {
			    static let first = Style([.display(.flex)])
			    static let second = Style([.gap(2)])
			    static let third = Style([.color(.text)])

			    static var allStyles: [Style] {
			        [first, second, third]
			    }

			    static func writeStyles(into buffer: inout [UInt8]) {
			        buffer.append(contentsOf: "\(StyleCompiler.compile([Style([.display(.flex)]), Style([.gap(2)]), Style([.color(.text)])]).css)".utf8)
			    }
			}

			extension Ordered: StyleScope {
			}
			"""
		)
	}

	@Test("@StyleScope folds a closed literal into one pre-folded byte append")
	func closedLiteralFoldsAtCompileTime() {
		let styles = [Style([.display(.flex), .gap(2)]), Style([.fontSize(.xs)])]
		assertExpansion(
			"""
			@StyleScope
			public enum Card {
			    public static let card = Style([.display(.flex), .gap(2)])
			    public static let title = Style([.fontSize(.xs)])
			}
			""",
			expanded: """
			public enum Card {
			    public static let card = Style([.display(.flex), .gap(2)])
			    public static let title = Style([.fontSize(.xs)])

			    public static var allStyles: [Style] {
			        [card, title]
			    }

			    public static func writeStyles(into buffer: inout [UInt8]) {
			        buffer.append(contentsOf: "\(StyleCompiler.compile(styles).css)".utf8)
			    }
			}

			extension Card: StyleScope {
			}
			"""
		)
	}

	@Test("@StyleScope carries public / internal / package to the synthesized members")
	func accessLevelPropagation() {
		assertExpansion(
			"""
			@StyleScope
			public enum PublicScope {
			}
			""",
			expanded: """
			public enum PublicScope {

			    public static var allStyles: [Style] {
			        []
			    }

			    public static func writeStyles(into buffer: inout [UInt8]) {
			    }
			}

			extension PublicScope: StyleScope {
			}
			"""
		)
		assertExpansion(
			"""
			@StyleScope
			enum InternalScope {
			}
			""",
			expanded: """
			enum InternalScope {

			    static var allStyles: [Style] {
			        []
			    }

			    static func writeStyles(into buffer: inout [UInt8]) {
			    }
			}

			extension InternalScope: StyleScope {
			}
			"""
		)
		assertExpansion(
			"""
			@StyleScope
			package enum PackageScope {
			}
			""",
			expanded: """
			package enum PackageScope {

			    package static var allStyles: [Style] {
			        []
			    }

			    package static func writeStyles(into buffer: inout [UInt8]) {
			    }
			}

			extension PackageScope: StyleScope {
			}
			"""
		)
	}

	@Test("@StyleScope ships no bytes when no member declares anything")
	func hollowStylesShipNothing() {
		assertExpansion(
			"""
			@StyleScope
			enum Hollow {
			    static let nothing = Style([])
			}
			""",
			expanded: """
			enum Hollow {
			    static let nothing = Style([])

			    static var allStyles: [Style] {
			        [nothing]
			    }

			    static func writeStyles(into buffer: inout [UInt8]) {
			    }
			}

			extension Hollow: StyleScope {
			}
			"""
		)
	}

	@Test("@StyleScope falls back to StyleCompiler for a helper-composed member")
	func helperComposedMemberTakesTheFallback() {
		let text = expandedSource(
			"""
			@StyleScope
			enum Composed {
			    static let card = Style(decls(.display(.flex)))
			}
			"""
		)
		#expect(text.contains("[card]"))
		#expect(text.contains("_ = StyleCompiler.write(allStyles, into: &buffer)"))
		#expect(foldedBytes(in: text) == nil)
	}

	@Test("@StyleScope falls back when a style carries branches")
	func branchedStyleTakesTheFallback() {
		let text = expandedSource(
			"""
			@StyleScope
			enum Branched {
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])
			}
			"""
		)
		#expect(text.contains("StyleCompiler.write(allStyles"))
		#expect(foldedBytes(in: text) == nil)
	}

	@Test("@StyleScope falls back to the runtime compiler for a C5 factory outside the fold table")
	func c5FactoryOutsideFoldTableTakesTheFallback() {
		let source = """
			@StyleScope
			enum C5Scope {
			    static let accent = Style([.borderColor(.danger)])
			    static let columns = Style([.gridTemplateColumns(GridTemplate([.px(8), .fr(1)]))])
			}
			"""
		#expect(folded("Style([.borderColor(.danger)])") == nil)
		#expect(folded("Style([.gridTemplateColumns(GridTemplate([.px(8), .fr(1)]))])") == nil)
		let text = expandedSource(source)
		#expect(text.contains("_ = StyleCompiler.write(allStyles, into: &buffer)"))
		#expect(foldedBytes(in: text) == nil)
		#expect(diagnostics(source) == [
			"@StyleScope 'C5Scope' takes the runtime style compiler: 'accent' is not a closed Style literal"
		])
		let accent = Style([.borderColor(.danger)])
		let columns = Style([.gridTemplateColumns(GridTemplate([.px(8), .fr(1)]))])
		let compiled = StyleCompiler.compile([accent, columns]).css
		#expect(compiled.contains(".\(accent.token.cssClass){border-color:var(--color-danger);}"))
		#expect(compiled.contains(".\(columns.token.cssClass){grid-template-columns:8px 1fr;}"))
	}

	@Test("@StyleScope falls back for a computed static var")
	func computedMemberTakesTheFallback() {
		let text = expandedSource(
			"""
			@StyleScope
			enum Computed {
			    static var meta: Style {
			        Style([.color(.textMuted)])
			    }
			}
			"""
		)
		#expect(text.contains("[meta]"))
		#expect(text.contains("StyleCompiler.write(allStyles"))
	}

	@Test("@StyleScope leaves a host-declared allStyles alone")
	func hostCatalogIsNotDuplicated() {
		let text = expandedSource(
			"""
			@StyleScope
			enum Handwritten {
			    static let card = Style([.display(.flex)])
			    static var allStyles: [Style] { [card, card] }
			}
			"""
		)
		#expect(text.contains("static var allStyles: [Style] { [card, card] }"))
		#expect(!text.contains("static var allStyles: [Style] {\n        [card]"))
	}
}

// MARK: - the fallback note

@Suite("@StyleScope fallback diagnostics")
struct StyleScopeMacroNoteTests {

	@Test("a composed member reports a note, never an error")
	func composedMemberReportsNote() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Composed {
			    static let card = Style(decls(.display(.flex)))
			}
			"""
		)
		#expect(messages == ["@StyleScope 'Composed' takes the runtime style compiler: 'card' is not a closed Style literal"])
	}

	@Test("a closed scope reports nothing")
	func closedScopeIsSilent() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				enum Card {
				    static let card = Style([.display(.flex)])
				}
				"""
			).isEmpty
		)
	}
}

// MARK: - negative cases

@Suite("@StyleScope macro misuse")
struct StyleScopeMacroNegativeTests {

	@Test("@StyleScope on a struct is diagnosed")
	func structHostThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				struct NotAnEnum {
				}
				"""
			) == ["@StyleScope can only be applied to an enum"]
		)
	}

	@Test("@StyleScope on a class is diagnosed")
	func classHostThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				final class NotAnEnum {
				}
				"""
			) == ["@StyleScope can only be applied to an enum"]
		)
	}

	@Test("@StyleScope on an actor is diagnosed")
	func actorHostThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				actor NotAnEnum {
				}
				"""
			) == ["@StyleScope can only be applied to an enum"]
		)
	}

	@Test("@StyleScope on a protocol is diagnosed")
	func protocolHostThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				protocol NotAnEnum {
				}
				"""
			) == ["@StyleScope can only be applied to an enum"]
		)
	}

	@Test("@StyleScope on a generic enum is diagnosed")
	func genericEnumThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				enum Generic<T> {
				    static let card = Style([.display(.flex)])
				}
				"""
			) == ["@StyleScope requires a plain enum: 'Generic' declares generic parameters"]
		)
	}

	@Test("@StyleScope on an enum with a stored instance property is diagnosed")
	func storedPropertyThrows() {
		#expect(
			diagnostics(
				"""
				@StyleScope
				enum Stored {
				    let width = 4
				}
				"""
			) == ["@StyleScope enum 'Stored' declares stored property 'width'; a style scope holds only static members"]
		)
	}

	@Test("a diagnosed host expands to nothing")
	func invalidHostEmitsNothing() {
		let text = expandedSource(
			"""
			@StyleScope
			struct NotAnEnum {
			}
			"""
		)
		#expect(!text.contains("allStyles"))
		#expect(!text.contains("StyleScope"))
	}
}

// MARK: - the compile-time constants

@Suite("@StyleScope compile-time constants")
struct StyleScopeFoldTests {

	@Test("the macro's fnv-1a fold is StyleHash's, byte for byte")
	func foldMatchesStyleHash() {
		for seed in ["PageRegion.hero", "Region.sidebar", "é.ü", "", "a.b.c"] {
			#expect(FNV1a.hash(seed) == styleHash(seed), "fold diverged for \(String(reflecting: seed))")
		}
	}

	@Test("the fold still lands on @IDScope's pinned constants")
	func foldMatchesPinnedIDScopeConstants() {
		#expect(FNV1a.hash("PageRegion.hero") == 0x2349826e16ec1241)
		#expect(FNV1a.hash("PageRegion.footer") == 0xfb19cb2a5bc829d0)
		#expect(FNV1a.hash("Region.sidebar") == 0xa805ef4cfddb4464)
		#expect(FNV1a.hash("Region.content") == 0x80c0c78e43b711a3)
	}

	@Test("the incremental stream folds what StyleHash's combine folds")
	func streamMatchesStyleHash() {
		var stream = FNV1a.Stream()
		for text in ["display", ":", "flex", ";"] { stream.combine(text) }
		var hash = StyleHash()
		for text in ["display", ":", "flex", ";"] { hash.combine(text) }
		#expect(stream.state == hash.state)
	}

	@Test("the folded class token is Style's own token")
	func foldedTokenMatchesStyle() {
		let style = Style([.display(.flex), .gap(2)])
		let text = expandedSource(
			"""
			@StyleScope
			enum Card {
			    static let card = Style([.display(.flex), .gap(2)])
			}
			"""
		)
		let bytes = foldedBytes(in: text)
		#expect(bytes == StyleCompiler.compile([style]).css)
		#expect(bytes?.contains("." + style.token.cssClass) == true)
		#expect(SheetFold.className(for: [("display", "flex"), ("gap", "var(--space-2)")]) == style.token.cssClass)
	}

	@Test("a duplicated style ships one rule")
	func duplicateStylesShipOneRule() {
		let styles = [Style([.display(.flex)]), Style([.display(.flex)])]
		let text = expandedSource(
			"""
			@StyleScope
			enum Dup {
			    static let a = Style([.display(.flex)])
			    static let b = Style([.display(.flex)])
			}
			"""
		)
		#expect(foldedBytes(in: text) == StyleCompiler.compile(styles).css)
		#expect(foldedBytes(in: text)?.components(separatedBy: "{display:flex;}").count == 2)
	}
}

// MARK: - the declaration mirror

@Suite("@StyleScope declaration fold")
struct StyleScopeDeclarationFoldTests {

	@Test("every typed StyleDecl factory folds to the bytes the real factory emits")
	func factoriesMirrorStyleDecl() {
		let cases: [(source: String, declarations: [StyleDecl])] = [
			("Style([.background(.primary)])", [.background(.primary)]),
			("Style([.backgroundColor(.backgroundRaised)])", [.backgroundColor(.backgroundRaised)]),
			("Style([.color(.textMuted)])", [.color(.textMuted)]),
			("Style([.accentColor(.primary)])", [.accentColor(.primary)]),
			("Style([.fontSize(.xxl)])", [.fontSize(.xxl)]),
			("Style([.fontSize(.px(12))])", [.fontSize(.px(12))]),
			("Style([.fontWeight(.semibold)])", [.fontWeight(.semibold)]),
			("Style([.fontFamily(.mono)])", [.fontFamily(.mono)]),
			("Style([.fontStyle(.italic)])", [.fontStyle(.italic)]),
			("Style([.textAlign(.center)])", [.textAlign(.center)]),
			("Style([.gap(2)])", [.gap(2)]),
			("Style([.padding(1)])", [.padding(1)]),
			("Style([.padding(.px(12))])", [.padding(.px(12))]),
			("Style([.padding(vertical: 1, horizontal: 3)])", [.padding(vertical: 1, horizontal: 3)]),
			("Style([.padding(.left, 1)])", [.padding(.left, 1)]),
			("Style([.margin(2)])", [.margin(2)]),
			("Style([.margin(.px(4))])", [.margin(.px(4))]),
			("Style([.margin(vertical: .px(4), horizontal: .px(8))])", [.margin(vertical: .px(4), horizontal: .px(8))]),
			("Style([.margin(vertical: .zero, horizontal: .auto)])", [.margin(vertical: .zero, horizontal: .auto)]),
			("Style([.margin(.top, 1)])", [.margin(.top, 1)]),
			("Style([.marginInlineStart(2)])", [.marginInlineStart(2)]),
			("Style([.marginInlineEnd(1)])", [.marginInlineEnd(1)]),
			("Style([.width(.percent(100))])", [.width(.percent(100))]),
			("Style([.height(.em(2))])", [.height(.em(2))]),
			("Style([.minWidth(.zero)])", [.minWidth(.zero)]),
			("Style([.minHeight(.auto)])", [.minHeight(.auto)]),
			("Style([.maxWidth(.rem(56))])", [.maxWidth(.rem(56))]),
			("Style([.maxHeight(.px(320))])", [.maxHeight(.px(320))]),
			("Style([.top(.px(0))])", [.top(.px(0))]),
			("Style([.right(.px(1))])", [.right(.px(1))]),
			("Style([.bottom(.px(2))])", [.bottom(.px(2))]),
			("Style([.left(.px(3))])", [.left(.px(3))]),
			("Style([.display(.inlineFlex)])", [.display(.inlineFlex)]),
			("Style([.flex(.fill)])", [.flex(.fill)]),
			(
				"Style([.flex(FlexShorthand(grow: 1, shrink: 0, basis: .percent(50)))])",
				[.flex(FlexShorthand(grow: 1, shrink: 0, basis: .percent(50)))]
			),
			("Style([.flexShrink(2)])", [.flexShrink(2)]),
			("Style([.flexDirection(.column)])", [.flexDirection(.column)]),
			("Style([.flexWrap(.wrap)])", [.flexWrap(.wrap)]),
			("Style([.alignItems(.center)])", [.alignItems(.center)]),
			("Style([.alignSelf(.stretch)])", [.alignSelf(.stretch)]),
			("Style([.justifyContent(.spaceBetween)])", [.justifyContent(.spaceBetween)]),
			("Style([.overflow(.hidden)])", [.overflow(.hidden)]),
			("Style([.position(.relative)])", [.position(.relative)]),
			("Style([.zIndex(3)])", [.zIndex(3)]),
			("Style([.border(.hairline, color: .border)])", [.border(.hairline, color: .border)]),
			("Style([.border(.px(2), color: .danger)])", [.border(.px(2), color: .danger)]),
			("Style([.borderTop(.thick, color: .border)])", [.borderTop(.thick, color: .border)]),
			("Style([.borderBottom(.hairline, color: .border)])", [.borderBottom(.hairline, color: .border)]),
			("Style([.borderInlineStart(.hairline, color: .primary)])", [.borderInlineStart(.hairline, color: .primary)]),
			("Style([.cornerRadius(.md)])", [.cornerRadius(.md)]),
			("Style([.cornerRadius(.px(6))])", [.cornerRadius(.px(6))]),
			("Style([.shadow(.sm)])", [.shadow(.sm)]),
			("Style([.shadow(x: 0, y: 2, blur: 8, color: .danger)])", [.shadow(x: 0, y: 2, blur: 8, color: .danger)]),
			("Style([.shadow()])", [.shadow()]),
			("Style([.clipPath(.circle(.rem(2)))])", [.clipPath(.circle(.rem(2)))]),
			("Style([.clipPath(.ellipse(.rem(1), .rem(2)))])", [.clipPath(.ellipse(.rem(1), .rem(2)))]),
			("Style([.clipPath(.inset(round: .md))])", [.clipPath(.inset(round: .md))]),
			("Style([.transform(.none)])", [.transform(.none)]),
			("Style([.transform(.translate(.rem(1), .px(2)))])", [.transform(.translate(.rem(1), .px(2)))]),
			("Style([.transform(.translateX(.rem(1)))])", [.transform(.translateX(.rem(1)))]),
			("Style([.transform(.translateY(.rem(1)))])", [.transform(.translateY(.rem(1)))]),
			("Style([.transform(.scale(1.5))])", [.transform(.scale(1.5))]),
			("Style([.transform(.rotate(45))])", [.transform(.rotate(45))]),
			("Style([.translate(x: .px(1), y: .px(2))])", [.translate(x: .px(1), y: .px(2))]),
			("Style([.scale(1.5)])", [.scale(1.5)]),
			("Style([.rotate(90)])", [.rotate(90)]),
			("Style([.opacity(0.5)])", [.opacity(0.5)]),
			("Style([.opacity(2)])", [.opacity(2)]),
			("Style([.blur(.rem(1))])", [.blur(.rem(1))]),
			("Style([.lineClamp(2)])", [.lineClamp(2)]),
			("Style([.boxOrient(.vertical)])", [.boxOrient(.vertical)]),
			("Style([.userSelect(.none)])", [.userSelect(.none)]),
			("Style([.cursor(.pointer)])", [.cursor(.pointer)]),
			("Style([.touchAction(.manipulation)])", [.touchAction(.manipulation)]),
			("Style([.outline(.none)])", [.outline(.none)]),
			("Style([.outline(.solid(.hairline, .primary))])", [.outline(.solid(.hairline, .primary))]),
			("Style([.lineHeight(1.5)])", [.lineHeight(1.5)]),
			("Style([.whiteSpace(.nowrap)])", [.whiteSpace(.nowrap)]),
		]
		for testCase in cases {
			#expect(
				folded(testCase.source) == lines(testCase.declarations),
				"diverged for \(testCase.source)"
			)
		}
	}

	@Test("the audited raw door folds a literal property and value")
	func rawDoorFolds() throws {
		let declaration = StyleDecl.raw(.custom("margin-inline-end"), "auto")
		#expect(
			folded("Style([StyleDecl.raw(.custom(\"margin-inline-end\"), \"auto\")!])")
				== ["\(declaration.property):\(declaration.value)"]
		)
		#expect(
			folded("Style([.color(.text), StyleDecl.raw(.custom(\"x\"), \"1px\")!].compactMap { $0 })")
				== ["color:var(--color-text)", "x:1px"]
		)
	}

	@Test("a raw value that would end the declaration is not folded")
	func rawDoorRefusesUnsafeValues() {
		#expect(folded("Style([StyleDecl.raw(.margin, \"0; color: red\")!])") == nil)
		#expect(folded("Style([StyleDecl.raw(.margin, \"0 } .x{color:red\")!])") == nil)
	}

	@Test("an unfolderable element degrades the whole literal")
	func unknownElementDegrades() {
		#expect(folded("Style([.display(.flex), StyleDecl.set(.spacing, 2)])") == nil)
		#expect(folded("Style([.display(someValue)])") == nil)
	}

	@Test("a branches list is never folded")
	func branchesAreNeverFolded() {
		#expect(folded("Style([.color(.text)], branches: [.state(.hover)])") == nil)
		#expect(folded("Style([.color(.text)], branches: [])") != nil)
	}
}
