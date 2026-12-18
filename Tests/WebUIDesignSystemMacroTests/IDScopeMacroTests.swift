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
	macros: [String: Macro.Type] = [
		"IDScope": IDScopeMacro.self,
		"AnchorScope": AnchorScopeMacro.self,
	]
) {
	assertMacroExpansion(
		source,
		expandedSource: expected,
		macroSpecs: macros.mapValues { MacroSpec(type: $0) },
		failureHandler: { spec in Issue.record(Comment(stringLiteral: spec.message)) }
	)
}

/// asserts a misuse produces the expected diagnostic. uses the raw expander and
/// compares diagnostic messages (position-immune) — `assertMacroExpansion`'s
/// `DiagnosticSpec` binds line/column, which shift across swift-syntax
/// generations for identical source.
private func assertExpansionThrows(_ source: String, message: String) {
	let file = Parser.parse(source: source)
	let context = BasicMacroExpansionContext()
	let tree = file.expand(
		macros: ["IDScope": IDScopeMacro.self, "AnchorScope": AnchorScopeMacro.self],
		contextGenerator: { _ in context }
	)
	let messages = context.diagnostics.map(\.message)
	#expect(messages.contains(message), "expected diagnostic \(String(reflecting: message)); got \(messages)")
	// a diagnosed host emits no witness and no conformance.
	#expect(!tree.description.contains("public var token"))
	#expect(!tree.description.contains("public var fragmentSlug"))
	#expect(!tree.description.contains(": DOMTarget"))
	#expect(!tree.description.contains(": AnchorScope"))
}

/// a source file read from this package, relative to `#filePath`'s package root.
private func packageSource(_ relativePath: String) throws -> String {
	let root = URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
	return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
}

/// collects every function call in an expansion tree, in source order.
private final class FunctionCallCollector: SyntaxVisitor {
	var calls: [FunctionCallExprSyntax] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
		calls.append(node)
		return .visitChildren
	}
}

/// the expanded source text, without a pass/fail comparison. mirrors
/// `assertMacroExpansion`'s lexical-context wiring so a nested enum hashes the
/// same chain it would under the real compiler.
private func expandedSource(
	_ source: String,
	macros: [String: Macro.Type] = [
		"IDScope": IDScopeMacro.self,
		"AnchorScope": AnchorScopeMacro.self,
	]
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

/// `StyleHash` folded over one seed text, as the reference implementation.
private func styleHash(_ seed: String) -> UInt64 {
	var hash = StyleHash()
	hash.combine(seed)
	return hash.state
}

/// every `IDToken(rawHash: 0x…)` constant in an expanded source, in order.
private func rawHashes(in text: String) -> [UInt64] {
	let marker = "IDToken(rawHash: 0x"
	var hashes: [UInt64] = []
	var remainder = Substring(text)
	while let found = remainder.range(of: marker) {
		let digits = remainder[found.upperBound...].prefix(16)
		if let value = UInt64(digits, radix: 16) {
			hashes.append(value)
		}
		remainder = remainder[found.upperBound...]
	}
	return hashes
}

// MARK: - expansion fixtures

@Suite("@IDScope / @AnchorScope macro expansion")
struct IDScopeMacroExpansionTests {

	@Test("@IDScope emits one inline fnv-1a constant per case")
	func idScopeEmitsTokenSwitch() {
		assertExpansion(
			"""
			@IDScope
			enum PageRegion {
			    case hero
			    case footer
			}
			""",
			expanded: """
			enum PageRegion {
			    case hero
			    case footer

			    public var token: IDToken {
			        switch self {
			        case .hero:
			            IDToken(rawHash: 0x2349826e16ec1241)
			        case .footer:
			            IDToken(rawHash: 0xfb19cb2a5bc829d0)
			        }
			    }
			}

			extension PageRegion: DOMTarget {
			}
			"""
		)
	}

	@Test("@IDScope keeps declaration order, not alphabetical order")
	func idScopeKeepsDeclarationOrder() {
		assertExpansion(
			"""
			@IDScope
			enum Region {
			    case sidebar
			    case content
			}
			""",
			expanded: """
			enum Region {
			    case sidebar
			    case content

			    public var token: IDToken {
			        switch self {
			        case .sidebar:
			            IDToken(rawHash: 0xa805ef4cfddb4464)
			        case .content:
			            IDToken(rawHash: 0x80c0c78e43b711a3)
			        }
			    }
			}

			extension Region: DOMTarget {
			}
			"""
		)
	}

	@Test("@AnchorScope kebab-cases every case name")
	func anchorScopeKebabsCaseNames() {
		assertExpansion(
			"""
			@AnchorScope
			enum Section {
			    case typography
			    case dataNav
			    case apiReference
			}
			""",
			expanded: """
			enum Section {
			    case typography
			    case dataNav
			    case apiReference

			    public var fragmentSlug: String {
			        switch self {
			        case .typography:
			            "typography"
			        case .dataNav:
			            "data-nav"
			        case .apiReference:
			            "api-reference"
			        }
			    }
			}

			extension Section: AnchorScope {
			}
			"""
		)
	}

	@Test("@AnchorScope renders an explicit string raw value verbatim")
	func anchorScopeHonorsExplicitRawValue() {
		assertExpansion(
			"""
			@AnchorScope
			enum Docs: String {
			    case typography
			    case dataNav = "data-navigation"
			}
			""",
			expanded: """
			enum Docs: String {
			    case typography
			    case dataNav = "data-navigation"

			    public var fragmentSlug: String {
			        switch self {
			        case .typography:
			            "typography"
			        case .dataNav:
			            "data-navigation"
			        }
			    }
			}

			extension Docs: AnchorScope {
			}
			"""
		)
	}
}

// MARK: - negative cases

@Suite("@IDScope / @AnchorScope macro misuse")
struct IDScopeMacroNegativeTests {

	@Test("@IDScope on a struct is diagnosed")
	func idScopeOnStructThrows() {
		assertExpansionThrows(
			"""
			@IDScope
			struct NotAnEnum {
			}
			""",
			message: "@IDScope can only be applied to an enum"
		)
	}

	@Test("@IDScope on an enum with an associated value is diagnosed")
	func idScopeAssociatedValueThrows() {
		assertExpansionThrows(
			"""
			@IDScope
			enum Payload {
			    case row(Int)
			}
			""",
			message: "@IDScope case 'row' has an associated value; a scope enum has no payload"
		)
	}

	@Test("@IDScope on an empty enum is diagnosed")
	func idScopeEmptyEnumThrows() {
		assertExpansionThrows(
			"""
			@IDScope
			enum Empty {
			}
			""",
			message: "@IDScope requires at least one case"
		)
	}

	@Test("@IDScope on a generic enum is diagnosed")
	func idScopeGenericEnumThrows() {
		assertExpansionThrows(
			"""
			@IDScope
			enum Generic<T> {
			    case one
			}
			""",
			message: "@IDScope requires a plain enum: 'Generic' declares generic parameters"
		)
	}

	@Test("@AnchorScope on a generic enum is diagnosed")
	func anchorScopeGenericEnumThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			enum Generic<T> {
			    case one
			}
			""",
			message: "@AnchorScope requires a plain enum: 'Generic' declares generic parameters"
		)
	}

	@Test("@AnchorScope on a struct is diagnosed")
	func anchorScopeOnStructThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			struct NotAnEnum {
			}
			""",
			message: "@AnchorScope can only be applied to an enum"
		)
	}

	@Test("@AnchorScope on an enum with an associated value is diagnosed")
	func anchorScopeAssociatedValueThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			enum Payload {
			    case row(Int)
			}
			""",
			message: "@AnchorScope case 'row' has an associated value; a scope enum has no payload"
		)
	}

	@Test("@AnchorScope on an empty enum is diagnosed")
	func anchorScopeEmptyEnumThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			enum Empty {
			}
			""",
			message: "@AnchorScope requires at least one case"
		)
	}

	@Test("@AnchorScope rejects a non-string raw value")
	func anchorScopeNonStringRawValueThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			enum Count: Int {
			    case one = 1
			}
			""",
			message: "@AnchorScope case 'one' raw value must be a plain string literal"
		)
	}

	@Test("@AnchorScope rejects an interpolated raw value")
	func anchorScopeInterpolatedRawValueThrows() {
		assertExpansionThrows(
			"""
			@AnchorScope
			enum Interpolated {
			    case row = "row-\\(suffix)"
			}
			""",
			message: "@AnchorScope case 'row' raw value must be a plain string literal"
		)
	}
}

// MARK: - the compile-time constants

@Suite("@IDScope compile-time constants")
struct IDScopeHashTests {

	@Test("the macro's fnv-1a fold is StyleHash's, byte for byte")
	func foldMatchesStyleHash() {
		for seed in ["PageRegion.hero", "Region.sidebar", "é.ü", "", "a.b.c"] {
			#expect(FNV1a.hash(seed) == styleHash(seed), "fold diverged for \(String(reflecting: seed))")
		}
	}

	@Test("every emitted constant is StyleHash folded over the case's lexical seed")
	func emittedConstantsMatchStyleHash() {
		let text = expandedSource(
			"""
			@IDScope
			enum PageRegion {
			    case hero
			    case footer
			}
			"""
		)
		#expect(rawHashes(in: text) == [styleHash("PageRegion.hero"), styleHash("PageRegion.footer")])
	}

	@Test("a nested enum folds its enclosing type names into the seed")
	func nestedEnumFoldsItsTypeChain() {
		let text = expandedSource(
			"""
			struct Shell {
			    @IDScope
			    enum Region {
			        case panel
			    }
			}
			"""
		)
		#expect(rawHashes(in: text) == [styleHash("Shell.Region.panel")])
		#expect(rawHashes(in: text) != [styleHash("Region.panel")])
	}

	@Test("a deeply nested enum folds every enclosing type name in order")
	func deeplyNestedEnumFoldsTypeChain() {
		let text = expandedSource(
			"""
			struct Outer {
			    enum Inner {
			        @IDScope
			        enum Region {
			            case panel
			        }
			    }
			}
			"""
		)
		#expect(rawHashes(in: text) == [styleHash("Outer.Inner.Region.panel")])
	}

	@Test("the emitted token witness carries no string literal")
	func tokenWitnessCarriesNoStrings() {
		let text = expandedSource(
			"""
			@IDScope
			enum PageRegion {
			    case hero
			}
			"""
		)
		let start = text.range(of: "public var token")
		let end = text.range(of: "extension PageRegion")
		let witness = start.flatMap { startRange in
			end.map { endRange in String(text[startRange.lowerBound..<endRange.lowerBound]) }
		}
		#expect(witness?.contains("\"") == false)
	}
}

// MARK: - the consumer-safe door

@Suite("@IDScope consumer-safe door")
struct IDScopeConsumerDoorTests {

	@Test("the emitted expression names only the public IDToken(rawHash:) door")
	func emittedExpressionNamesPublicDoor() throws {
		let text = expandedSource(
			"""
			@IDScope
			enum PageRegion {
			    case hero
			}
			"""
		)
		#expect(text.contains("public var token: IDToken"))
		#expect(text.contains("extension PageRegion: DOMTarget"))
		let file = Parser.parse(source: text)
		let collector = FunctionCallCollector(viewMode: .sourceAccurate)
		collector.walk(file)
		#expect(collector.calls.count == 1)
		let call = try #require(collector.calls.first)
		let callee = try #require(call.calledExpression.as(DeclReferenceExprSyntax.self))
		#expect(callee.baseName.text == "IDToken")
		let argument = try #require(call.arguments.first)
		#expect(call.arguments.count == 1)
		#expect(argument.label?.text == "rawHash")
		let literal = try #require(argument.expression.as(IntegerLiteralExprSyntax.self))
		let digits = literal.literal.text
		#expect(digits.hasPrefix("0x"))
		let hash = try #require(UInt64(digits.dropFirst(2), radix: 16))
		// this target imports WebUI without @testable, so constructing IDToken(rawHash:)
		// below compiles only when the door is visible to another module.
		let token = IDToken(rawHash: hash)
		#expect(token.hash == hash)
		#expect(token.hash == styleHash("PageRegion.hero"))
		// package access is visible inside this package, so pin the door as public in source.
		let tokenSource = try packageSource("Sources/WebUIWire/IDToken.swift")
		#expect(tokenSource.contains("public init(rawHash: UInt64)"))
		#expect(!tokenSource.contains("package init(rawHash:"))
		#expect(!tokenSource.contains("internal init(rawHash:"))
		let targetSource = try packageSource("Sources/WebUIWire/DOMTarget.swift")
		#expect(targetSource.contains("public protocol DOMTarget"))
		#expect(!text.contains("package "))
		#expect(!text.contains("internal "))
	}
}
