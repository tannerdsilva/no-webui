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
	return StyleDeclFold.styleLiteral(expression)?.declarations.map { "\($0.property):\($0.value)" }
}

/// the folded branches of one `Style([...])` source, as canonical texts.
private func foldedBranches(_ source: String) -> [String]? {
	guard let expression = parseExpression(source) else { return nil }
	return StyleDeclFold.styleLiteral(expression)?.branches.map(\.canonicalText)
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

	@Test("@StyleScope folds a branched member into the same one-append body")
	func branchedMemberFoldsToThePreFoldedAppend() {
		let style = Style([.color(.text)], branches: [.state(.hover)])
		assertExpansion(
			"""
			@StyleScope
			enum Hovered {
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])
			}
			""",
			expanded: """
			enum Hovered {
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])

			    static var allStyles: [Style] {
			        [hover]
			    }

			    static func writeStyles(into buffer: inout [UInt8]) {
			        buffer.append(contentsOf: "\(StyleCompiler.compile([style]).css)".utf8)
			    }
			}

			extension Hovered: StyleScope {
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

	@Test("@StyleScope folds a style that carries branches")
	func branchedStyleFolds() {
		let style = Style([.color(.text)], branches: [.state(.hover)])
		let source = """
			@StyleScope
			enum Branched {
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])
			}
			"""
		let text = expandedSource(source)
		#expect(foldedBytes(in: text) == StyleCompiler.compile([style]).css)
		#expect(!text.contains("StyleCompiler.write(allStyles"))
		#expect(diagnostics(source).isEmpty)
	}

	@Test("@StyleScope folds every branch case the mirror reads to StyleCompiler's bytes")
	func branchCasesFoldToTheRuntimeSheet() {
		let cases: [(source: String, style: Style)] = [
			(
				"Style([.color(.text)], branches: [.state(.hover)])",
				Style([.color(.text)], branches: [.state(.hover)])
			),
			(
				"Style([.outline(.solid(.hairline, .primary))], branches: [.state(.focusVisible)])",
				Style([.outline(.solid(.hairline, .primary))], branches: [.state(.focusVisible)])
			),
			(
				"Style([.opacity(0.8)], branches: [.state(.active)])",
				Style([.opacity(0.8)], branches: [.state(.active)])
			),
			(
				"Style([.padding(4)], branches: [.media(.maxWidth(.px(720)))])",
				Style([.padding(4)], branches: [.media(.maxWidth(.px(720)))])
			),
			(
				"Style([.padding(4)], branches: [.media(.minWidth(.rem(30)))])",
				Style([.padding(4)], branches: [.media(.minWidth(.rem(30)))])
			),
			(
				"Style([.color(.text)], branches: [.media(\"print\")])",
				Style([.color(.text)], branches: [.media("print")])
			),
			(
				"Style([.color(.text)], branches: [.media(.prefersColorSchemeDark)])",
				Style([.color(.text)], branches: [.media(.prefersColorSchemeDark)])
			),
			(
				"Style([.color(.text)], branches: [.media(.prefersReducedMotion)])",
				Style([.color(.text)], branches: [.media(.prefersReducedMotion)])
			),
			(
				"Style([.gap(2)], branches: [.media(.and(.minWidth(.rem(30)), .maxWidth(.rem(48))))])",
				Style([.gap(2)], branches: [.media(.and(.minWidth(.rem(30)), .maxWidth(.rem(48))))])
			),
			(
				"Style([.padding(4)], branches: [.scoped(.media(\"(max-width: 720px)\"), declarations: [.padding(2)])])",
				Style([.padding(4)], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])])
			),
			(
				"Style([.display(.flex)], branches: [.scoped(.state(.focusVisible), declarations: [.outline(.none)])])",
				Style([.display(.flex)], branches: [.scoped(.state(.focusVisible), declarations: [.outline(.none)])])
			),
			(
				"Style([.display(.flex), .gap(2)], branches: [.state(.hover), .media(.prefersColorSchemeDark), .scoped(.media(\"(max-width: 720px)\"), declarations: [.gap(4)])])",
				Style(
					[.display(.flex), .gap(2)],
					branches: [
						.state(.hover),
						.media(.prefersColorSchemeDark),
						.scoped(.media("(max-width: 720px)"), declarations: [.gap(4)]),
					]
				)
			),
			(
				"Style([], branches: [.scoped(.media(\"(max-width: 720px)\"), declarations: [.padding(2)])])",
				Style([], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])])
			),
		]
		for testCase in cases {
			let source = """
				@StyleScope
				enum Case {
				    static let style = \(testCase.source)
				}
				"""
			let text = expandedSource(source)
			#expect(
				foldedBytes(in: text) == StyleCompiler.compile([testCase.style]).css,
				"the folded sheet diverged for \(testCase.source)"
			)
			#expect(diagnostics(source).isEmpty, "a branch style reported a note: \(testCase.source)")
		}
	}

	@Test("@StyleScope folds the closed members and compiles only the dynamic one")
	func mixedScopePartitionsPerMember() {
		let source = """
			@StyleScope
			enum Mixed {
			    static let base = Style([.display(.flex)])
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])
			    static let dynamic = Style(decls(.gap(2)))
			}
			"""
		let text = expandedSource(source)
		let closed = StyleCompiler.compile([Style([.display(.flex)]), Style([.color(.text)], branches: [.state(.hover)])]).css
		#expect(foldedBytes(in: text) == closed)
		#expect(text.contains("_ = StyleCompiler.write([dynamic], into: &buffer)"))
		#expect(!text.contains("StyleCompiler.write(allStyles"))
		#expect(diagnostics(source) == [
			"@StyleScope 'Mixed' takes the runtime style compiler: member 'dynamic' could not fold 'decls(.gap(2))'"
		])
	}

	@Test("@StyleScope falls back to the runtime compiler for a factory outside the fold table")
	func c5FactoryOutsideFoldTableTakesTheFallback() {
		let source = """
			@StyleScope
			enum C5Scope {
			    static let accent = Style([.filter(.blur(.px(2)))])
			    static let fade = Style([.transition([Transition(property: .opacity, durationMs: 150)])])
			}
			"""
		#expect(folded("Style([.filter(.blur(.px(2)))])") == nil)
		#expect(folded("Style([.transition([Transition(property: .opacity, durationMs: 150)])])") == nil)
		let text = expandedSource(source)
		#expect(text.contains("_ = StyleCompiler.write(allStyles, into: &buffer)"))
		#expect(foldedBytes(in: text) == nil)
		#expect(diagnostics(source) == [
			"@StyleScope 'C5Scope' takes the runtime style compiler: member 'accent' could not fold '.filter(.blur(.px(2)))'",
			"@StyleScope 'C5Scope' takes the runtime style compiler: member 'fade' could not fold '.transition([Transition(property: .opacity, durationMs: 150)])'"
		])
		let accent = Style([.filter(.blur(.px(2)))])
		let fade = Style([.transition([Transition(property: .opacity, durationMs: 150)])])
		let compiled = StyleCompiler.compile([accent, fade]).css
		#expect(compiled.contains(".\(accent.token.cssClass){filter:blur(2px);}"))
		#expect(compiled.contains(".\(fade.token.cssClass){transition:opacity 150ms ease;}"))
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

	@Test("a composed member reports a note naming the exact sub-expression")
	func composedMemberReportsNote() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Composed {
			    static let card = Style(decls(.display(.flex)))
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Composed' takes the runtime style compiler: member 'card' could not fold 'decls(.display(.flex))'"
		])
	}

	@Test("an unsupported declaration is named exactly, not the whole literal")
	func unsupportedDeclarationIsNamed() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Mixed {
			    static let ok = Style([.display(.flex)])
			    static let broken = Style([.display(.flex), .filter(.blur(.px(2)))])
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Mixed' takes the runtime style compiler: member 'broken' could not fold '.filter(.blur(.px(2)))'"
		])
	}

	@Test("an unsupported value inside a supported factory names the declaration element")
	func unsupportedValueIsNamed() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Values {
			    static let broken = Style([.color(someRole)])
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Values' takes the runtime style compiler: member 'broken' could not fold '.color(someRole)'"
		])
	}

	@Test("an unsupported branch case is named as the element that stopped the fold")
	func unsupportedBranchIsNamed() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Branched {
			    static let child = Style([.color(.text)], branches: [.child(.any)])
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Branched' takes the runtime style compiler: member 'child' could not fold '.child(.any)'"
		])
	}

	@Test("a branched closed scope reports no fallback note at all")
	func branchedScopeIsSilent() {
		let source = """
			@StyleScope
			enum Hovered {
			    static let hover = Style([.color(.text)], branches: [.state(.hover)])
			    static let focus = Style([.outline(.solid(.hairline, .primary))], branches: [.state(.focusVisible)])
			    static let responsive = Style([.padding(4)], branches: [.media(.maxWidth(.px(720)))])
			    static let override = Style([.padding(4)], branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])])
			}
			"""
		#expect(diagnostics(source).isEmpty)
	}

	@Test("a computed member names the declaration that is not a literal")
	func computedMemberIsNamed() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Computed {
			    static var meta: Style {
			        Style([.color(.textMuted)])
			    }
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Computed' takes the runtime style compiler: member 'meta' could not fold '{ Style([.color(.textMuted)]) }'"
		])
	}

	@Test("an overriding declaration outside the fold table is named")
	func overridingArgumentIsNamed() {
		let messages = diagnostics(
			"""
			@StyleScope
			enum Derived {
			    static let base = Style([.display(.flex)])
			    static let accent = base.overriding(.filter(.blur(.px(2))))
			}
			"""
		)
		#expect(messages == [
			"@StyleScope 'Derived' takes the runtime style compiler: member 'accent' could not fold '.filter(.blur(.px(2)))'"
		])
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

	@Test("a round-2 catalog reports no fallback note at all")
	func roundTwoCatalogIsSilent() {
		let source = """
			@StyleScope
			enum RoundTwo {
			    static let colors = Style([
			        .color(.primarySoft), .color(.primaryStrong), .color(.successSoft),
			        .color(.successStrong), .color(.warningSoft), .color(.warningStrong),
			        .color(.dangerSoft), .color(.dangerStrong), .color(.infoSoft),
			        .color(.infoStrong), .color(.textSecondary), .color(.white), .color(.surface),
			        .backgroundColor(.hex("#a5b4fc")), .borderColor(.rgba(r: 16, g: 24, b: 40, a: 0.5)),
			    ])
			    static let type = Style([
			        .textTransform(.uppercase), .letterSpacing(.em(0.05)), .fontVariantNumeric(.tabularNums),
			        .fontInherit(), .wordBreak(.breakWord), .overflowWrap(.anywhere),
			        .textDecoration(.underline), .textOverflow(.ellipsis), .objectFit(.cover),
			        .pointerEvents(.none), .aspectRatio(width: 4, height: 3), .boxSizing(.borderBox),
			    ])
			    static let layout = Style([
			        .gridColumns(.adaptive(minimum: 220)), .overflowX(.auto), .overflowY(.hidden),
			        .placeItems(.center), .gap(Space(7)),
			    ])
			    static let surface = Style([
			        .backgroundImage(.radial(radiusX: .px(120), radiusY: .px(120), centerX: .percent(50), centerY: .percent(0), stops: [CSSColorStop(color: .token(.primary), position: .percent(100)), CSSColorStop(color: .transparent)])),
			    ])
			    static let base = Style([.display(.flex), .gap(2)])
			    static let accent = base.overriding(.color(.primaryStrong))
			}
			"""
		#expect(diagnostics(source).isEmpty)
		let text = expandedSource(source)
		#expect(foldedBytes(in: text) != nil, "the round-2 catalog fell back to the runtime compiler")
		#expect(!text.contains("StyleCompiler.write(allStyles"))

		let colors = Style([
			.color(.primarySoft), .color(.primaryStrong), .color(.successSoft),
			.color(.successStrong), .color(.warningSoft), .color(.warningStrong),
			.color(.dangerSoft), .color(.dangerStrong), .color(.infoSoft),
			.color(.infoStrong), .color(.textSecondary), .color(.white), .color(.surface),
			.backgroundColor(.hex("#a5b4fc")), .borderColor(.rgba(r: 16, g: 24, b: 40, a: 0.5)),
		])
		let type = Style([
			.textTransform(.uppercase), .letterSpacing(.em(0.05)), .fontVariantNumeric(.tabularNums),
			.fontInherit(), .wordBreak(.breakWord), .overflowWrap(.anywhere),
			.textDecoration(.underline), .textOverflow(.ellipsis), .objectFit(.cover),
			.pointerEvents(.none), .aspectRatio(width: 4, height: 3), .boxSizing(.borderBox),
		])
		let layout = Style([
			.gridColumns(.adaptive(minimum: 220)), .overflowX(.auto), .overflowY(.hidden),
			.placeItems(.center), .gap(Space(7)),
		])
		let surface = Style([
			.backgroundImage(.radial(radiusX: .px(120), radiusY: .px(120), centerX: .percent(50), centerY: .percent(0), stops: [CSSColorStop(color: .token(.primary), position: .percent(100)), CSSColorStop(color: .transparent)])),
		])
		let base = Style([.display(.flex), .gap(2)])
		let accent = base.overriding(.color(.primaryStrong))
		#expect(foldedBytes(in: text) == StyleCompiler.compile([colors, type, layout, surface, base, accent]).css)
	}

	@Test("the layout-factory catalog folds with 0 fallback notes")
	func layoutFactoriesFoldSilently() {
		let source = """
			@StyleScope
			enum LayoutCatalog {
			    static let item = Style([
			        .order(2), .appearance(.none),
			        .gridColumn(.lines(start: 1, end: -1)),
			        .gridRow(.span(2)), .columns(2), .colorScheme(.lightDark),
			    ])
			    static let row = Style([.gridColumn(.auto), .gridRow(.line(3)), .appearance(.menulistButton)])
			}
			"""
		#expect(diagnostics(source).isEmpty)
		let text = expandedSource(source)
		#expect(foldedBytes(in: text) != nil, "the layout-factory catalog fell back to the runtime compiler")
		#expect(!text.contains("StyleCompiler.write(allStyles"))
		let item = Style([
			.order(2), .appearance(.none),
			.gridColumn(.lines(start: 1, end: -1)),
			.gridRow(.span(2)), .columns(2), .colorScheme(.lightDark),
		])
		let row = Style([.gridColumn(.auto), .gridRow(.line(3)), .appearance(.menulistButton)])
		#expect(foldedBytes(in: text) == StyleCompiler.compile([item, row]).css)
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

	@Test("the folded branch token is Style's own token")
	func foldedBranchTokenMatchesStyle() {
		let hovered = Style([.color(.text)], branches: [.state(.hover)])
		#expect(
			SheetFold.className(for: [("color", "var(--color-text)")], branches: [.state("hover")])
				== hovered.token.cssClass
		)
		let responsive = Style(
			[.padding(4)],
			branches: [.scoped(.media("(max-width: 720px)"), declarations: [.padding(2)])]
		)
		#expect(
			SheetFold.className(
				for: [("padding", "var(--space-4)")],
				branches: [.scoped(.media("(max-width: 720px)"), declarations: [("padding", "var(--space-2)")])]
			) == responsive.token.cssClass
		)
		let printed = Style([.color(.text)], branches: [.media("print")])
		#expect(
			SheetFold.className(for: [("color", "var(--color-text)")], branches: [.media("print")])
				== printed.token.cssClass
		)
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
			// round 2: the thirteen host-only colour roles.
			("Style([.color(.primarySoft)])", [.color(.primarySoft)]),
			("Style([.color(.primaryStrong)])", [.color(.primaryStrong)]),
			("Style([.color(.successSoft)])", [.color(.successSoft)]),
			("Style([.color(.successStrong)])", [.color(.successStrong)]),
			("Style([.color(.warningSoft)])", [.color(.warningSoft)]),
			("Style([.color(.warningStrong)])", [.color(.warningStrong)]),
			("Style([.color(.dangerSoft)])", [.color(.dangerSoft)]),
			("Style([.color(.dangerStrong)])", [.color(.dangerStrong)]),
			("Style([.color(.infoSoft)])", [.color(.infoSoft)]),
			("Style([.color(.infoStrong)])", [.color(.infoStrong)]),
			("Style([.color(.textSecondary)])", [.color(.textSecondary)]),
			("Style([.color(.white)])", [.color(.white)]),
			("Style([.color(.surface)])", [.color(.surface)]),
			("Style([.backgroundColor(.white)])", [.backgroundColor(.white)]),
			("Style([.background(.surface)])", [.background(.surface)]),
			// round 2: the typed `CSSColor` door.
			("Style([.color(.token(.primarySoft))])", [.color(.token(.primarySoft))]),
			("Style([.backgroundColor(.hex(\"#a5b4fc\"))])", [.backgroundColor(.hex("#a5b4fc"))]),
			("Style([.backgroundColor(.hex(\"#A5B4FC\"))])", [.backgroundColor(.hex("#A5B4FC"))]),
			("Style([.backgroundColor(.hex(HexColor(\"#FFF\")))])", [.backgroundColor(.hex(HexColor("#FFF")))]),
			("Style([.borderColor(.rgba(r: 16, g: 24, b: 40, a: 0.5))])", [.borderColor(.rgba(r: 16, g: 24, b: 40, a: 0.5))]),
			("Style([.borderColor(.rgba(r: 300, g: -1, b: 12, a: 2))])", [.borderColor(.rgba(r: 300, g: -1, b: 12, a: 2))]),
			("Style([.borderColor(.transparent)])", [.borderColor(.transparent)]),
			("Style([.borderColor(.inherit)])", [.borderColor(.inherit)]),
			("Style([.borderColor(.current)])", [.borderColor(.current)]),
			(
				"Style([.color(.mix(space: .srgb, color: .token(.primary), percent: 35, with: .transparent))])",
				[.color(.mix(space: .srgb, color: .token(.primary), percent: 35, with: .transparent))]
			),
			// round 2: typography and text flow.
			("Style([.textTransform(.uppercase)])", [.textTransform(.uppercase)]),
			("Style([.textTransform(.capitalize)])", [.textTransform(.capitalize)]),
			("Style([.letterSpacing(.em(0.05))])", [.letterSpacing(.em(0.05))]),
			("Style([.letterSpacing(.px(1))])", [.letterSpacing(.px(1))]),
			("Style([.fontVariantNumeric(.tabularNums)])", [.fontVariantNumeric(.tabularNums)]),
			("Style([.fontVariantNumeric(.diagonalFractions)])", [.fontVariantNumeric(.diagonalFractions)]),
			("Style([.fontInherit()])", [.fontInherit()]),
			("Style([.fontFamilyInherit()])", [.fontFamilyInherit()]),
			("Style([.wordBreak(.breakAll)])", [.wordBreak(.breakAll)]),
			("Style([.wordBreak(.keepAll)])", [.wordBreak(.keepAll)]),
			("Style([.overflowWrap(.breakWord)])", [.overflowWrap(.breakWord)]),
			("Style([.overflowWrap(.anywhere)])", [.overflowWrap(.anywhere)]),
			("Style([.textOverflow(.clip)])", [.textOverflow(.clip)]),
			("Style([.textOverflow(.ellipsis)])", [.textOverflow(.ellipsis)]),
			("Style([.textDecoration(.underline)])", [.textDecoration(.underline)]),
			("Style([.textDecoration(.lineThrough)])", [.textDecoration(.lineThrough)]),
			("Style([.objectFit(.cover)])", [.objectFit(.cover)]),
			("Style([.objectFit(.scaleDown)])", [.objectFit(.scaleDown)]),
			("Style([.pointerEvents(.auto)])", [.pointerEvents(.auto)]),
			("Style([.pointerEvents(.none)])", [.pointerEvents(.none)]),
			("Style([.aspectRatio(1.5)])", [.aspectRatio(1.5)]),
			("Style([.aspectRatio(width: 4, height: 3)])", [.aspectRatio(width: 4, height: 3)]),
			("Style([.boxSizing(.borderBox)])", [.boxSizing(.borderBox)]),
			("Style([.boxSizing(.contentBox)])", [.boxSizing(.contentBox)]),
			("Style([.fontWeight(650)])", [.fontWeight(650)]),
			("Style([.fontWeight(2000)])", [.fontWeight(2000)]),
			// round 2: layout, grids and the explicit `Space` step.
			("Style([.placeItems(.center)])", [.placeItems(.center)]),
			("Style([.placeItems(.stretch)])", [.placeItems(.stretch)]),
			("Style([.overflowX(.auto)])", [.overflowX(.auto)]),
			("Style([.overflowY(.hidden)])", [.overflowY(.hidden)]),
			("Style([.overflow(x: .hidden, y: .auto)])", [.overflow(x: .hidden, y: .auto)]),
			("Style([.gridColumns(.adaptive(minimum: 220))])", [.gridColumns(.adaptive(minimum: 220))]),
			(
				"Style([.gridColumns(.adaptive(minimum: 180, maximum: 1.5, fill: true))])",
				[.gridColumns(.adaptive(minimum: 180, maximum: 1.5, fill: true))]
			),
			(
				"Style([.gridColumns(GridTemplate([.px(8), .fr(1)]))])",
				[.gridColumns(GridTemplate([.px(8), .fr(1)]))]
			),
			(
				"Style([.gridTemplateColumns(GridTemplate([.auto, .minContent, .maxContent, .px(8), .percent(50), .fr(2), .rem(1.5), .em(2), .length(.px(4)), .minmax(.px(40), .fr(2)), .repeatCount(3, .px(10)), .repeated(.autoFill, .px(12))]))])",
				[
					.gridTemplateColumns(
						GridTemplate([
							.auto, .minContent, .maxContent, .px(8), .percent(50), .fr(2), .rem(1.5), .em(2),
							.length(.px(4)), .minmax(.px(40), .fr(2)), .repeatCount(3, .px(10)),
							.repeated(.autoFill, .px(12)),
						])
					)
				]
			),
			("Style([.gap(Space(4))])", [.gap(Space(4))]),
			("Style([.gap(Space(7))])", [.gap(Space(7))]),
			("Style([.padding(Space(3))])", [.padding(Space(3))]),
			("Style([.padding(vertical: Space(1), horizontal: Space(3))])", [.padding(vertical: Space(1), horizontal: Space(3))]),
			// round 3: the layout factories.
			("Style([.order(2)])", [.order(2)]),
			("Style([.order(-1)])", [.order(-1)]),
			("Style([.appearance(.none)])", [.appearance(.none)]),
			("Style([.appearance(.menulistButton)])", [.appearance(.menulistButton)]),
			("Style([.gridColumn(.auto)])", [.gridColumn(.auto)]),
			("Style([.gridColumn(.line(2))])", [.gridColumn(.line(2))]),
			("Style([.gridColumn(.span(2))])", [.gridColumn(.span(2))]),
			("Style([.gridColumn(.lines(start: 1, end: -1))])", [.gridColumn(.lines(start: 1, end: -1))]),
			("Style([.gridRow(.lines(start: 2, end: 4))])", [.gridRow(.lines(start: 2, end: 4))]),
			("Style([.columns(2)])", [.columns(2)]),
			("Style([.colorScheme(.lightDark)])", [.colorScheme(.lightDark)]),
			("Style([.colorScheme(.dark)])", [.colorScheme(.dark)]),
			// round 2: borders, elevation and images.
			("Style([.border(.px(1), .dashed, .token(.danger))])", [.border(.px(1), .dashed, .token(.danger))]),
			(
				"Style([.border(.top, .hairline, .solid, .rgba(r: 0, g: 0, b: 0, a: 0.1))])",
				[.border(.top, .hairline, .solid, .rgba(r: 0, g: 0, b: 0, a: 0.1))]
			),
			("Style([.borderNone()])", [.borderNone()]),
			("Style([.borderColor(.dangerStrong)])", [.borderColor(.dangerStrong)]),
			("Style([.outline(.dashed(.hairline, .token(.primary)))])", [.outline(.dashed(.hairline, .token(.primary)))]),
			(
				"Style([.shadow(x: 0, y: 2, blur: 8, spread: 2, color: .rgba(r: 0, g: 0, b: 0, a: 0.2), inset: true)])",
				[.shadow(x: 0, y: 2, blur: 8, spread: 2, color: .rgba(r: 0, g: 0, b: 0, a: 0.2), inset: true)]
			),
			(
				"Style([.shadow(x: 0, y: 2, blur: 8, color: .primaryStrong)])",
				[.shadow(x: 0, y: 2, blur: 8, color: .primaryStrong)]
			),
			("Style([.backgroundImage(.none)])", [.backgroundImage(.none)]),
			(
				"Style([.backgroundImage(.linear(angle: 135, stops: [CSSColorStop(color: .token(.primary)), CSSColorStop(color: .hex(\"#ffffff\"), position: .percent(100))]))])",
				[
					.backgroundImage(
						.linear(
							angle: 135,
							stops: [
								CSSColorStop(color: .token(.primary)),
								CSSColorStop(color: .hex("#ffffff"), position: .percent(100)),
							]
						)
					)
				]
			),
			(
				"Style([.backgroundImage(.radial(radiusX: .px(120), radiusY: .px(120), centerX: .percent(50), centerY: .percent(0), stops: [CSSColorStop(color: .token(.primary), position: .percent(100)), CSSColorStop(color: .transparent)]))])",
				[
					.backgroundImage(
						.radial(
							radiusX: .px(120),
							radiusY: .px(120),
							centerX: .percent(50),
							centerY: .percent(0),
							stops: [
								CSSColorStop(color: .token(.primary), position: .percent(100)),
								CSSColorStop(color: .transparent),
							]
						)
					)
				]
			),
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

	@Test("a branch the mirror names folds; one it does not degrades the member")
	func branchCasesFold() {
		#expect(folded("Style([.color(.text)], branches: [.state(.hover)])") == ["color:var(--color-text)"])
		#expect(folded("Style([.color(.text)], branches: [])") != nil)
		#expect(folded("Style([.color(.text)], branches: [.child(.any)])") == nil)
		#expect(folded("Style([.color(.text)], branches: [.descendant(.any)])") == nil)
		#expect(foldedBranches("Style([.color(.text)], branches: [.state(.hover)])") == [":hover"])
		#expect(foldedBranches("Style([.color(.text)], branches: [.state(.focusVisible)])") == [":focus-visible"])
		#expect(
			foldedBranches("Style([.color(.text)], branches: [.media(.maxWidth(.px(720)))])")
				== ["@media (max-width: 720px)"]
		)
		#expect(foldedBranches("Style([.color(.text)], branches: [.media(\"print\")])") == ["@media print"])
		#expect(
			foldedBranches("Style([.color(.text)], branches: [.media(.prefersColorSchemeDark)])")
				== ["@media (prefers-color-scheme: dark)"]
		)
		#expect(
			foldedBranches("Style([.color(.text)], branches: [.media(.prefersReducedMotion)])")
				== ["@media (prefers-reduced-motion: reduce)"]
		)
		#expect(
			foldedBranches("Style([.color(.text)], branches: [.media(.and(.minWidth(.rem(30)), .maxWidth(.rem(48))))])")
				== ["@media (min-width: 30rem) and (max-width: 48rem)"]
		)
		#expect(
			foldedBranches("Style([.padding(4)], branches: [.scoped(.media(\"(max-width: 720px)\"), declarations: [.padding(2)])])")
				== ["@media (max-width: 720px){padding:var(--space-2);}"]
		)
	}

	@Test("every StyleState case is in the macro's state table")
	func styleStateTableMirrorsStyleState() {
		for state in StyleState.allCases {
			#expect(
				StyleDeclFold.Tables.styleState[String(describing: state)] == state.rawValue,
				"the state table diverged for .\(state)"
			)
		}
		#expect(StyleState.allCases.count == StyleDeclFold.Tables.styleState.count)
	}

	// MARK: - overriding

	@Test("`.overriding(_:)` replaces a property in place, as Style.overriding does")
	func overridingFoldsInPlace() {
		let base = Style([.display(.flex), .gap(2), .color(.text)])
		let replaced = base.overriding(.gap(4))
		let appended = base.overriding(.padding(4))
		let inline = Style([.display(.flex), .gap(2), .color(.text)]).overriding(.gap(4))
		#expect(folded("Style([.display(.flex), .gap(2), .color(.text)]).overriding(.gap(4))") == lines([.display(.flex), .gap(4), .color(.text)]))
		#expect(folded("Style([.display(.flex), .gap(2), .color(.text)]).overriding(.padding(4))") == lines([.display(.flex), .gap(2), .color(.text), .padding(4)]))
		#expect(folded("Style([.display(.flex), .gap(2), .color(.text)]).overriding(.gap(4)).overriding(.padding(4))")
			== lines([.display(.flex), .gap(4), .color(.text), .padding(4)]))
		#expect(replaced.token != base.token)
		#expect(appended.declarations.count == 4)
		#expect(inline.declarations.map { "\($0.property):\($0.value)" } == lines([.display(.flex), .gap(4), .color(.text)]))
	}

	@Test("a scope member may override a sibling literal in the same scope")
	func overridingSiblingFolds() {
		let text = expandedSource(
			"""
			@StyleScope
			enum Card {
			    static let base = Style([.display(.flex), .gap(2)])
			    static let accent = base.overriding(.color(.primaryStrong))
			    static let forward = later.overriding(.gap(4))
			    static let later = Style([.display(.grid), .gap(6)])
			}
			"""
		)
		let bytes = foldedBytes(in: text)
		let base = Style([.display(.flex), .gap(2)])
		let accent = base.overriding(.color(.primaryStrong))
		let later = Style([.display(.grid), .gap(6)])
		let forward = later.overriding(.gap(4))
		#expect(bytes == StyleCompiler.compile([base, accent, forward, later]).css)
		#expect(accent.declarations.map { "\($0.property):\($0.value)" } == ["display:flex", "gap:var(--space-2)", "color:var(--color-primary-strong)"])
		#expect(forward.declarations.map { "\($0.property):\($0.value)" } == ["display:grid", "gap:var(--space-4)"])
	}

	// MARK: - the property table

	@Test("the css property table names every CSSProperty the raw door can spell")
	func cssPropertyTableMirrorsCSSProperty() {
		let cases: [(name: String, property: CSSProperty)] = [
			("backgroundColor", .backgroundColor), ("color", .color), ("fontSize", .fontSize),
			("fontWeight", .fontWeight), ("fontFamily", .fontFamily), ("textAlign", .textAlign),
			("padding", .padding), ("margin", .margin), ("width", .width), ("height", .height),
			("minWidth", .minWidth), ("minHeight", .minHeight), ("maxWidth", .maxWidth),
			("display", .display), ("flex", .flex), ("flexDirection", .flexDirection),
			("flexWrap", .flexWrap), ("border", .border), ("borderRadius", .borderRadius),
			("borderColor", .borderColor), ("boxShadow", .boxShadow), ("gap", .gap),
			("alignItems", .alignItems), ("placeItems", .placeItems), ("overflow", .overflow),
			("overflowX", .overflowX), ("overflowY", .overflowY),
			("gridTemplateColumns", .gridTemplateColumns), ("lineHeight", .lineHeight),
			("whiteSpace", .whiteSpace), ("textTransform", .textTransform),
			("letterSpacing", .letterSpacing), ("boxSizing", .boxSizing),
			("marginTop", .marginTop), ("marginRight", .marginRight),
			("marginBottom", .marginBottom), ("marginLeft", .marginLeft),
			("paddingTop", .paddingTop), ("paddingRight", .paddingRight),
			("paddingBottom", .paddingBottom), ("paddingLeft", .paddingLeft), ("font", .font),
			("fontVariantNumeric", .fontVariantNumeric), ("wordBreak", .wordBreak),
			("overflowWrap", .overflowWrap), ("textOverflow", .textOverflow),
			("textDecoration", .textDecoration), ("objectFit", .objectFit),
			("pointerEvents", .pointerEvents), ("aspectRatio", .aspectRatio),
			("borderCollapse", .borderCollapse), ("resize", .resize), ("filter", .filter),
			("transition", .transition), ("backgroundImage", .backgroundImage),
			("outlineOffset", .outlineOffset), ("transform", .transform), ("opacity", .opacity),
			("background", .background),
		]
		for entry in cases {
			#expect(
				folded("Style([StyleDecl.raw(.\(entry.name), \"v\")!])") == ["\(entry.property.rawValue):v"],
				"the css property table diverged for .\(entry.name)"
			)
		}
	}
}
