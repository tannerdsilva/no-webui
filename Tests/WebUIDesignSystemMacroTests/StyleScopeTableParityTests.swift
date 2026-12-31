import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import WebUIDesignSystemMacros

// MARK: - StyleScope vocabulary table parity
//
// `@StyleScope` folds declarations at compile time from a hand-mirrored set of
// `[String: String]` tables in `StyleScopeMacro.swift`.  `WebUIDesignSystemMacros`
// does not depend on `WebUIWire`, so these tests read the two source files from
// the package root and parse them with SwiftSyntax: every one of the 38 tables
// is pinned 1:1 against the vocabulary enum or scale it mirrors, and the host
// `StyleDecl` factory surface is pinned against `EmbeddedStyleDecl` (with an
// explicit, commented allowlist for the host-only doors).

// MARK: - source loading

/// the package root, from this file's location — the test runner's working
/// directory is not the package root.
private func packageRoot() -> URL {
	URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent() // StyleScopeTableParityTests.swift
		.deletingLastPathComponent() // WebUIDesignSystemMacroTests
		.deletingLastPathComponent() // Tests
}

private func packageSource(_ relativePath: String) throws -> String {
	try String(contentsOf: packageRoot().appendingPathComponent(relativePath), encoding: .utf8)
}

/// the split `StyleScopeMacro` source group, in sorted order.
private let styleScopeMacroSources: [String] = [
	"Sources/WebUIDesignSystemMacros/StyleScopeMacro+DeclFold.swift",
	"Sources/WebUIDesignSystemMacros/StyleScopeMacro+Sheet.swift",
	"Sources/WebUIDesignSystemMacros/StyleScopeMacro+Tables.swift",
	"Sources/WebUIDesignSystemMacros/StyleScopeMacro.swift",
]

/// the split `StyleDecl` source group, in sorted order.
private let styleDeclSources: [String] = [
	"Sources/WebUIWire/StyleDecl+Composites.swift",
	"Sources/WebUIWire/StyleDecl+Embedded.swift",
	"Sources/WebUIWire/StyleDecl+Factories.swift",
	"Sources/WebUIWire/StyleDecl+Vocabularies.swift",
	"Sources/WebUIWire/StyleDecl.swift",
]

/// concatenate one source group with `\n`, preserving each file's text.
private func packageSources(_ relativePaths: [String]) throws -> String {
	var parts: [String] = []
	for relativePath in relativePaths {
		parts.append(try packageSource(relativePath))
	}
	return parts.joined(separator: "\n")
}

// MARK: - syntax helpers

private func bare(_ text: String) -> String {
	text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
}

private func stringLiteral(_ expr: ExprSyntax) -> String? {
	guard let literal = expr.as(StringLiteralExprSyntax.self),
		literal.segments.count == 1,
		case .stringSegment(let segment) = literal.segments.first
	else { return nil }
	return segment.content.text
}

private final class EnumCollector: SyntaxVisitor {
	var nodes: [EnumDeclSyntax] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
		nodes.append(node)
		return .visitChildren
	}
}

private final class StructCollector: SyntaxVisitor {
	var nodes: [StructDeclSyntax] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
		nodes.append(node)
		return .visitChildren
	}
}

private final class ExtensionCollector: SyntaxVisitor {
	var nodes: [ExtensionDeclSyntax] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
		nodes.append(node)
		return .visitChildren
	}
}

private class IntegerLiteralCollector: SyntaxVisitor {
	var values: [Int] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: IntegerLiteralExprSyntax) -> SyntaxVisitorContinueKind {
		if let value = Int(node.literal.text) { values.append(value) }
		return .visitChildren
	}
}

private final class SwitchCaseCollector: SyntaxVisitor {
	var cases: [SwitchCaseSyntax] = []

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
		cases.append(node)
		return .visitChildren
	}
}

private final class ReturnCollector: SyntaxVisitor {
	var value: String?

	override init(viewMode: SyntaxTreeViewMode) {
		super.init(viewMode: viewMode)
	}

	override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
		if value == nil, let expression = node.expression, let literal = stringLiteral(expression) {
			value = literal
		}
		return .visitChildren
	}
}

private func enums(in node: some SyntaxProtocol) -> [EnumDeclSyntax] {
	let collector = EnumCollector(viewMode: .sourceAccurate)
	collector.walk(node)
	return collector.nodes
}

private func structs(in node: some SyntaxProtocol) -> [StructDeclSyntax] {
	let collector = StructCollector(viewMode: .sourceAccurate)
	collector.walk(node)
	return collector.nodes
}

private func extensions(in node: some SyntaxProtocol) -> [ExtensionDeclSyntax] {
	let collector = ExtensionCollector(viewMode: .sourceAccurate)
	collector.walk(node)
	return collector.nodes
}

private struct EnumCaseRecord {
	let name: String
	let rawValue: String?
}

/// collect direct enum cases, descending through `#if` member blocks so
/// host-gated cases are part of the source vocabulary.
private func collectEnumCases(from members: MemberBlockItemListSyntax, into records: inout [EnumCaseRecord]) {
	for member in members {
		if let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) {
			for element in caseDecl.elements {
				let raw: String?
				if let expression = element.rawValue?.value {
					raw = stringLiteral(expression)
				} else {
					raw = nil
				}
				records.append(EnumCaseRecord(name: bare(element.name.text), rawValue: raw))
			}
		} else if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
			for clause in conditional.clauses {
				if case .decls(let nested)? = clause.elements {
					collectEnumCases(from: nested, into: &records)
				}
			}
		}
	}
}

private func enumCaseRecords(named name: String, in files: [SourceFileSyntax]) -> [EnumCaseRecord]? {
	for file in files {
		guard let enumNode = enums(in: file).first(where: { $0.name.text == name }) else { continue }
		var records: [EnumCaseRecord] = []
		collectEnumCases(from: enumNode.memberBlock.members, into: &records)
		return records
	}
	return nil
}

private func enumRawValues(named name: String, in files: [SourceFileSyntax]) -> [String: String]? {
	guard let records = enumCaseRecords(named: name, in: files) else { return nil }
	var map: [String: String] = [:]
	for record in records {
		map[record.name] = record.rawValue ?? record.name
	}
	return map
}

/// `CSSProperty`'s name table comes from the computed `rawValue` switch, not
/// from raw-value declarations; parse that switch directly.
private func cssPropertyRawValues(in file: SourceFileSyntax) -> [String: String]? {
	guard let enumNode = enums(in: file).first(where: { $0.name.text == "CSSProperty" }) else { return nil }
	guard let rawValueDecl = enumNode.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).first(where: { variable in
		variable.bindings.contains { binding in
			binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "rawValue"
		}
	}) else { return nil }
	guard let accessorBlock = rawValueDecl.bindings.compactMap({ $0.accessorBlock }).first else { return nil }
	var mapping: [String: String] = [:]
	let cases = switchCases(in: accessorBlock)
	for switchCase in cases {
		guard case .case(let label) = switchCase.label else { continue }
		guard let name = label.caseItems.lazy.compactMap({ patternCaseName($0.pattern) }).first else { continue }
		guard let returned = firstReturnedString(in: switchCase.statements) else { continue }
		mapping[name] = returned
	}
	// a named case with no string return (`custom(_:)` returns its payload)
	// is dynamic and intentionally absent from the table.
	var records: [EnumCaseRecord] = []
	collectEnumCases(from: enumNode.memberBlock.members, into: &records)
	let namedCases = Set(records.map(\.name)).subtracting(["custom"])
	let missing = namedCases.subtracting(mapping.keys)
	if !missing.isEmpty { return nil }
	return mapping
}

private func switchCases(in node: some SyntaxProtocol) -> [SwitchCaseSyntax] {
	let collector = SwitchCaseCollector(viewMode: .sourceAccurate)
	collector.walk(node)
	return collector.cases
}

private func patternCaseName(_ pattern: PatternSyntax) -> String? {
	let text = pattern.trimmedDescription
	guard text.hasPrefix(".") else { return nil }
	let name = text.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "_" }
	return name.isEmpty ? nil : String(name)
}

private func firstReturnedString(in statements: CodeBlockItemListSyntax) -> String? {
	let collector = ReturnCollector(viewMode: .sourceAccurate)
	for item in statements {
		collector.walk(item)
	}
	return collector.value
}

/// the thirteen `--space-N` steps `Space.isSheetStep` names in its switch.
private func sheetSpaceSteps(in file: SourceFileSyntax) -> [Int]? {
	guard let space = structs(in: file).first(where: { $0.name.text == "Space" }) else { return nil }
	let functions = space.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
	guard let isSheetStep = functions.first(where: { $0.name.text == "isSheetStep" }) else { return nil }
	guard let body = isSheetStep.body else { return nil }
	let collector = IntegerLiteralCollector(viewMode: .sourceAccurate)
	collector.walk(body)
	return collector.values
}

// MARK: - the macro tables

private func parseTables(in file: SourceFileSyntax) -> [String: [String: String]] {
	guard let tablesEnum = enums(in: file).first(where: { $0.name.text == "Tables" }) else { return [:] }
	var tables: [String: [String: String]] = [:]
	for member in tablesEnum.memberBlock.members {
		guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
		for binding in variable.bindings {
			guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
			guard let dictionaryType = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self),
				dictionaryType.key.trimmedDescription == "String",
				dictionaryType.value.trimmedDescription == "String"
			else { continue }
			guard let dictionary = binding.initializer?.value.as(DictionaryExprSyntax.self),
				case .elements(let elements) = dictionary.content
			else { continue }
			var entries: [String: String] = [:]
			for element in elements {
				guard let key = stringLiteral(element.key), let value = stringLiteral(element.value) else { continue }
				entries[key] = value
			}
			tables[identifier.identifier.text] = entries
		}
	}
	return tables
}

// MARK: - table → source vocabulary map

private enum TableKind {
	case enumRaw(enumName: String, tokenVariable: Bool)
	case cssProperty
	case spaceSteps
}

private struct TableSpec {
	let file: String
	let kind: TableKind
}

private let tableSpecs: [String: TableSpec] = [
	"styleState": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "StyleState", tokenVariable: false)),
	"displayValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "DisplayValue", tokenVariable: false)),
	"flexDirectionValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "FlexDirectionValue", tokenVariable: false)),
	"flexWrapValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "FlexWrapValue", tokenVariable: false)),
	"alignItemsValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "AlignItemsValue", tokenVariable: false)),
	"alignSelfValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "AlignSelfValue", tokenVariable: false)),
	"justifyContentValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "JustifyContentValue", tokenVariable: false)),
	"overflowValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "OverflowValue", tokenVariable: false)),
	"textAlignValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "TextAlignValue", tokenVariable: false)),
	"positionValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "PositionValue", tokenVariable: false)),
	"fontStyleValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "FontStyleValue", tokenVariable: false)),
	"userSelectValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "UserSelectValue", tokenVariable: false)),
	"boxOrientValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "BoxOrientValue", tokenVariable: false)),
	"cursorValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "CursorValue", tokenVariable: false)),
	"touchActionValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "TouchActionValue", tokenVariable: false)),
	"whiteSpaceValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "WhiteSpaceValue", tokenVariable: false)),
	"edge": TableSpec(file: "Edge.swift", kind: .enumRaw(enumName: "Edge", tokenVariable: false)),
	"textTransformValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "TextTransformValue", tokenVariable: false)),
	"boxSizingValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "BoxSizingValue", tokenVariable: false)),
	"fontVariantNumericValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "FontVariantNumericValue", tokenVariable: false)),
	"wordBreakValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "WordBreakValue", tokenVariable: false)),
	"overflowWrapValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "OverflowWrapValue", tokenVariable: false)),
	"textOverflowValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "TextOverflowValue", tokenVariable: false)),
	"textDecorationValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "TextDecorationValue", tokenVariable: false)),
	"objectFitValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "ObjectFitValue", tokenVariable: false)),
	"pointerEventsValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "PointerEventsValue", tokenVariable: false)),
	"borderStyleValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "BorderStyleValue", tokenVariable: false)),
	"placeItemsValue": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "PlaceItemsValue", tokenVariable: false)),
	"gridRepeat": TableSpec(file: "StyleDecl.swift", kind: .enumRaw(enumName: "GridRepeat", tokenVariable: false)),
	"colorSpace": TableSpec(file: "Tokens.swift", kind: .enumRaw(enumName: "CSSColorSpace", tokenVariable: false)),
	"appearanceValue": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "AppearanceValue", tokenVariable: false)),
	"colorSchemeValue": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "ColorSchemeValue", tokenVariable: false)),
	"cssProperty": TableSpec(file: "CSSProperty.swift", kind: .cssProperty),
	"spaceSteps": TableSpec(file: "Space.swift", kind: .spaceSteps),
	"color": TableSpec(file: "Tokens.swift", kind: .enumRaw(enumName: "ColorToken", tokenVariable: true)),
	"radius": TableSpec(file: "Tokens.swift", kind: .enumRaw(enumName: "RadiusToken", tokenVariable: true)),
	"shadow": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "ShadowToken", tokenVariable: true)),
	"fontSize": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "FontSizeToken", tokenVariable: true)),
	"fontWeight": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "FontWeightToken", tokenVariable: true)),
	"fontFamily": TableSpec(file: "Style.swift", kind: .enumRaw(enumName: "FontFamilyToken", tokenVariable: true)),
]

/// source-enum cases intentionally omitted from a macro table. `positionValue`
/// omits `PositionValue.static`: the case is host-gated in `StyleDecl.swift`
/// (`#if !hasFeature(Embedded)`) and documented there as excluded from the
/// cross-build table so every island artifact stays at its 0-byte-delta ceiling.
private let omittedTableCases: [String: Set<String>] = [
	"positionValue": ["static"],
]

private func expectedTables(from files: [String: SourceFileSyntax]) -> (expected: [String: [String: String]], errors: [String]) {
	var expected: [String: [String: String]] = [:]
	var errors: [String] = []
	for (tableName, spec) in tableSpecs.sorted(by: { $0.key < $1.key }) {
		guard let file = files[spec.file] else {
			errors.append("\(tableName): source \(spec.file) was not parsed")
			continue
		}
		switch spec.kind {
		case .enumRaw(let enumName, let tokenVariable):
			guard let raw = enumRawValues(named: enumName, in: [file]) else {
				errors.append("\(tableName): enum \(enumName) not found in \(spec.file)")
				continue
			}
			var values: [String: String] = [:]
			for (caseName, rawValue) in raw {
				values[caseName] = tokenVariable ? "var(--\(rawValue))" : rawValue
			}
			if let omitted = omittedTableCases[tableName] {
				for caseName in omitted {
					guard values.removeValue(forKey: caseName) != nil else {
						errors.append("\(tableName): omission allowlist names absent case \(enumName).\(caseName)")
						continue
					}
				}
			}
			expected[tableName] = values
		case .cssProperty:
			guard let raw = cssPropertyRawValues(in: file) else {
				errors.append("\(tableName): CSSProperty rawValue switch not parseable")
				continue
			}
			expected[tableName] = raw
		case .spaceSteps:
			guard let steps = sheetSpaceSteps(in: file), !steps.isEmpty else {
				errors.append("\(tableName): Space.isSheetStep switch not parseable")
				continue
			}
			expected[tableName] = Dictionary(uniqueKeysWithValues: steps.map { ("\($0)", "var(--space-\($0))") })
		}
	}
	return (expected, errors)
}

private func tableViolations(parsed: [String: [String: String]], expected: [String: [String: String]]) -> [String] {
	var violations: [String] = []
	for name in Set(parsed.keys).union(expected.keys).sorted() {
		guard let table = parsed[name] else {
			violations.append("\(name): table is missing from StyleScopeMacro.swift")
			continue
		}
		guard let wanted = expected[name] else {
			violations.append("\(name): table has no source vocabulary mapping")
			continue
		}
		let missing = wanted.keys.filter { table[$0] == nil }.sorted()
		if !missing.isEmpty { violations.append("\(name): table is missing cases \(missing)") }
		let extra = table.keys.filter { wanted[$0] == nil }.sorted()
		if !extra.isEmpty { violations.append("\(name): table has extra cases \(extra)") }
		for key in Set(table.keys).intersection(wanted.keys).sorted() where table[key] != wanted[key] {
			violations.append("\(name)[\(key)]: table \(table[key] ?? "nil") != source \(wanted[key] ?? "nil")")
		}
	}
	return violations
}

// MARK: - host ↔ embedded StyleDecl factories

private func isStaticPublic(_ function: FunctionDeclSyntax) -> Bool {
	var isPublic = false
	var isStatic = false
	for modifier in function.modifiers {
		if modifier.name.text == "public" { isPublic = true }
		if modifier.name.text == "static" { isStatic = true }
	}
	return isPublic && isStatic
}

private func collectFactoryNames(from members: MemberBlockItemListSyntax, into names: inout [String]) {
	for member in members {
		if let function = member.decl.as(FunctionDeclSyntax.self) {
			if isStaticPublic(function) { names.append(function.name.text) }
		} else if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
			for clause in conditional.clauses {
				if case .decls(let nested)? = clause.elements {
					collectFactoryNames(from: nested, into: &names)
				}
			}
		}
	}
}

private func factoryDeclarations(in file: SourceFileSyntax) -> (host: [String], embedded: [String]) {
	var host: [String] = []
	var embedded: [String] = []
	for enumNode in enums(in: file) where enumNode.name.text == "StyleDecl" {
		collectFactoryNames(from: enumNode.memberBlock.members, into: &host)
	}
	for structNode in structs(in: file) where structNode.name.text == "EmbeddedStyleDecl" {
		collectFactoryNames(from: structNode.memberBlock.members, into: &embedded)
	}
	for ext in extensions(in: file) {
		switch ext.extendedType.trimmedDescription {
		case "StyleDecl":
			collectFactoryNames(from: ext.memberBlock.members, into: &host)
		case "EmbeddedStyleDecl":
			collectFactoryNames(from: ext.memberBlock.members, into: &embedded)
		default:
			continue
		}
	}
	return (host, embedded)
}

/// host `StyleDecl` public factories with no `EmbeddedStyleDecl` counterpart.
/// every entry is a deliberate host-only door: the embedded surface ships the
/// 30-name island catalog (Documentation/ISLANDS.md §9) while the host enum
/// keeps the full 85-name authoring surface. a reason is required per entry and
/// `factoryParityViolations` fails on an undocumented or stale entry.
private let hostOnlyFactoryReasons: [String: String] = [
	"accentColor": "host-only: accent-color property is outside the embedded catalog",
	"alignSelf": "host-only: align-self factory is omitted from the embedded catalog",
	"aspectRatio": "host-only: aspect-ratio factory is omitted from the embedded catalog",
	"backgroundColor": "host-only: embedded ships background and color only",
	"backgroundImage": "host-only: takes host-only CSSImage",
	"blur": "host-only: filter blur is outside the embedded lean surface",
	"borderCollapse": "host-only: takes host-only BorderCollapseValue",
	"borderColor": "host-only: border-color token factory is omitted from the embedded catalog",
	"borderInlineStart": "host-only: logical border edge is outside the embedded catalog",
	"borderNone": "host-only: border reset is outside the embedded catalog",
	"bottom": "host-only: box-model edge length is outside the embedded catalog",
	"boxOrient": "host-only: -webkit-box-orient clamp helper is outside the embedded catalog",
	"boxSizing": "host-only: takes host-only BoxSizingValue",
	"clipPath": "host-only: clip-path factory is outside the embedded catalog",
	"filter": "host-only: takes host-only FilterValue",
	"flexShrink": "host-only: flex-shrink factory is outside the embedded catalog",
	"fontFamilyInherit": "host-only: inherit keyword door is outside the embedded catalog",
	"fontInherit": "host-only: inherit keyword door is outside the embedded catalog",
	"fontStyle": "host-only: font-style factory is omitted from the embedded catalog",
	"fontVariantNumeric": "host-only: takes host-only FontVariantNumericValue",
	"gridColumns": "host-only: alias over host-only GridTemplate",
	"gridTemplateColumns": "host-only: takes host-only GridTemplate",
	"left": "host-only: box-model edge length is outside the embedded catalog",
	"letterSpacing": "host-only: letter-spacing factory is outside the embedded catalog",
	"lineClamp": "host-only: -webkit-line-clamp helper is outside the embedded catalog",
	"lineHeight": "host-only: line-height factory is outside the embedded catalog",
	"margin": "host-only: margin shorthand is outside the embedded catalog (embedded ships marginInlineStart/End)",
	"maxHeight": "host-only: box-model max-height is outside the embedded catalog",
	"maxWidth": "host-only: box-model max-width is outside the embedded catalog",
	"objectFit": "host-only: takes host-only ObjectFitValue",
	"opacity": "host-only: opacity factory is outside the embedded catalog",
	"outlineOffset": "host-only: outline-offset factory is outside the embedded catalog",
	"overflowWrap": "host-only: takes host-only OverflowWrapValue",
	"overflowX": "host-only: overflow-x longhand is outside the embedded catalog",
	"overflowY": "host-only: overflow-y longhand is outside the embedded catalog",
	"placeItems": "host-only: takes host-only PlaceItemsValue",
	"pointerEvents": "host-only: takes host-only PointerEventsValue",
	"resize": "host-only: takes host-only ResizeValue",
	"right": "host-only: box-model edge length is outside the embedded catalog",
	"rotate": "host-only: transform factory is outside the embedded catalog",
	"scale": "host-only: transform factory is outside the embedded catalog",
	"set": "host-only: takes StyleVar, outside the embedded lean surface",
	"shadow": "host-only: shadow factory is outside the embedded catalog",
	"textAlign": "host-only: text-align factory is omitted from the embedded catalog",
	"textDecoration": "host-only: takes host-only TextDecorationValue",
	"textOverflow": "host-only: takes host-only TextOverflowValue",
	"textTransform": "host-only: takes host-only TextTransformValue",
	"top": "host-only: box-model edge length is outside the embedded catalog",
	"transform": "host-only: transform factory is outside the embedded catalog",
	"transition": "host-only: takes host-only Transition",
	"translate": "host-only: transform factory is outside the embedded catalog",
	"userSelect": "host-only: user-select factory is outside the embedded catalog",
	"whiteSpace": "host-only: white-space factory is outside the embedded catalog",
	"wordBreak": "host-only: takes host-only WordBreakValue",
	"zIndex": "host-only: z-index factory is outside the embedded catalog",
]

private func factoryParityViolations(host: [String], embedded: [String], allowlist: [String: String]) -> [String] {
	var violations: [String] = []
	let hostSet = Set(host)
	let embeddedSet = Set(embedded)
	let embeddedOnly = embeddedSet.subtracting(hostSet).sorted()
	if !embeddedOnly.isEmpty { violations.append("embedded-only factories: \(embeddedOnly)") }
	let hostOnly = hostSet.subtracting(embeddedSet)
	let unallowlisted = hostOnly.filter { allowlist[$0] == nil }.sorted()
	if !unallowlisted.isEmpty { violations.append("host-only factories missing from allowlist: \(unallowlisted)") }
	let stale = allowlist.keys.filter { !hostOnly.contains($0) }.sorted()
	if !stale.isEmpty { violations.append("stale allowlist entries: \(stale)") }
	for name in allowlist.keys.sorted() where (allowlist[name] ?? "").isEmpty {
		violations.append("allowlist entry \(name) has no reason")
	}
	return violations
}

// MARK: - live tables

private func liveTables() -> [String: [String: String]] {
	[
		"styleState": StyleDeclFold.Tables.styleState,
		"displayValue": StyleDeclFold.Tables.displayValue,
		"flexDirectionValue": StyleDeclFold.Tables.flexDirectionValue,
		"flexWrapValue": StyleDeclFold.Tables.flexWrapValue,
		"alignItemsValue": StyleDeclFold.Tables.alignItemsValue,
		"alignSelfValue": StyleDeclFold.Tables.alignSelfValue,
		"justifyContentValue": StyleDeclFold.Tables.justifyContentValue,
		"overflowValue": StyleDeclFold.Tables.overflowValue,
		"textAlignValue": StyleDeclFold.Tables.textAlignValue,
		"positionValue": StyleDeclFold.Tables.positionValue,
		"fontStyleValue": StyleDeclFold.Tables.fontStyleValue,
		"userSelectValue": StyleDeclFold.Tables.userSelectValue,
		"boxOrientValue": StyleDeclFold.Tables.boxOrientValue,
		"cursorValue": StyleDeclFold.Tables.cursorValue,
		"touchActionValue": StyleDeclFold.Tables.touchActionValue,
		"whiteSpaceValue": StyleDeclFold.Tables.whiteSpaceValue,
		"edge": StyleDeclFold.Tables.edge,
		"textTransformValue": StyleDeclFold.Tables.textTransformValue,
		"boxSizingValue": StyleDeclFold.Tables.boxSizingValue,
		"fontVariantNumericValue": StyleDeclFold.Tables.fontVariantNumericValue,
		"wordBreakValue": StyleDeclFold.Tables.wordBreakValue,
		"overflowWrapValue": StyleDeclFold.Tables.overflowWrapValue,
		"textOverflowValue": StyleDeclFold.Tables.textOverflowValue,
		"textDecorationValue": StyleDeclFold.Tables.textDecorationValue,
		"objectFitValue": StyleDeclFold.Tables.objectFitValue,
		"pointerEventsValue": StyleDeclFold.Tables.pointerEventsValue,
		"borderStyleValue": StyleDeclFold.Tables.borderStyleValue,
		"placeItemsValue": StyleDeclFold.Tables.placeItemsValue,
		"gridRepeat": StyleDeclFold.Tables.gridRepeat,
		"colorSpace": StyleDeclFold.Tables.colorSpace,
		"appearanceValue": StyleDeclFold.Tables.appearanceValue,
		"colorSchemeValue": StyleDeclFold.Tables.colorSchemeValue,
		"cssProperty": StyleDeclFold.Tables.cssProperty,
		"spaceSteps": StyleDeclFold.Tables.spaceSteps,
		"color": StyleDeclFold.Tables.color,
		"radius": StyleDeclFold.Tables.radius,
		"shadow": StyleDeclFold.Tables.shadow,
		"fontSize": StyleDeclFold.Tables.fontSize,
		"fontWeight": StyleDeclFold.Tables.fontWeight,
		"fontFamily": StyleDeclFold.Tables.fontFamily,
	]
}

// MARK: - suites

@Suite("StyleScopeTableParity")
struct StyleScopeTableParityTests {
	private func parsedMacroTables() throws -> [String: [String: String]] {
		let source = try packageSources(styleScopeMacroSources)
		return parseTables(in: Parser.parse(source: source))
	}

	private func parsedWireFiles() throws -> [String: SourceFileSyntax] {
		var files: [String: SourceFileSyntax] = [:]
		for name in ["Style.swift", "Tokens.swift", "CSSProperty.swift", "Edge.swift", "Space.swift"] {
			let source = try packageSource("Sources/WebUIWire/\(name)")
			files[name] = Parser.parse(source: source)
		}
		let styleDeclSource = try packageSources(styleDeclSources)
		files["StyleDecl.swift"] = Parser.parse(source: styleDeclSource)
		return files
	}

	@Test("StyleScopeMacro.swift declares exactly 40 Tables dictionaries and they match the live macro tables")
	func tableCensus() throws {
		let parsed = try parsedMacroTables()
		let live = liveTables()
		#expect(parsed.count == 40, "expected 40 [String: String] tables, parsed \(parsed.count): \(parsed.keys.sorted())")
		#expect(live.count == 40)
		#expect(Set(parsed.keys) == Set(live.keys), "parsed tables \(Set(parsed.keys).symmetricDifference(live.keys).sorted()) differ from live")
		for name in Set(parsed.keys).intersection(live.keys).sorted() {
			#expect(parsed[name] == live[name], "parsed table \(name) differs from the compiled StyleDeclFold.Tables.\(name)")
		}
		#expect(Set(tableSpecs.keys) == Set(parsed.keys), "table → source map is missing: \(Set(parsed.keys).subtracting(tableSpecs.keys).sorted())")
	}

	@Test("every one of the 40 Tables dictionaries mirrors its WebUIWire source vocabulary 1:1")
	func tableParity() throws {
		let parsed = try parsedMacroTables()
		let files = try parsedWireFiles()
		let (expected, errors) = expectedTables(from: files)
		#expect(errors.isEmpty, "source vocabulary errors: \(errors)")
		let violations = tableViolations(parsed: parsed, expected: expected)
		#expect(violations.isEmpty, "StyleScope table drift:\n\(violations.joined(separator: "\n"))")
	}

	@Test("table parity checker fails on a drifted raw value and a missing case")
	func tableParityCheckerRejectsDrift() throws {
		let files = try parsedWireFiles()
		let (expected, errors) = expectedTables(from: files)
		#expect(errors.isEmpty)
		var drifted = expected
		drifted["styleState"]?["hover"] = "hover-drift"
		drifted["displayValue"]?.removeValue(forKey: "grid")
		let violations = tableViolations(parsed: drifted, expected: expected)
		#expect(violations.contains { $0.contains("styleState[hover]") }, "value drift was not reported: \(violations)")
		#expect(violations.contains { $0.contains("displayValue") && $0.contains("grid") }, "missing case was not reported: \(violations)")
	}

	@Test("CSSProperty table excludes the dynamic custom door")
	func cssPropertyExcludesCustom() throws {
		let parsed = try parsedMacroTables()
		let table = try #require(parsed["cssProperty"])
		#expect(table["custom"] == nil)
		#expect(table.count == 59)
	}

	@Test("host and embedded StyleDecl public factory sets are pinned with the documented host-only allowlist")
	func factoryParity() throws {
		let source = try packageSources(styleDeclSources)
		let file = Parser.parse(source: source)
		let names = factoryDeclarations(in: file)
		#expect(names.host.count == 115, "host public static func declarations: \(names.host.count)")
		#expect(Set(names.host).count == 91, "host public factory names: \(Set(names.host).count)")
		#expect(names.embedded.count == 38, "embedded public static func declarations: \(names.embedded.count)")
		#expect(Set(names.embedded).count == 36, "embedded public factory names: \(Set(names.embedded).count)")
		#expect(hostOnlyFactoryReasons.count == 55, "host-only allowlist entries: \(hostOnlyFactoryReasons.count)")
		let violations = factoryParityViolations(host: names.host, embedded: names.embedded, allowlist: hostOnlyFactoryReasons)
		#expect(violations.isEmpty, "StyleDecl host/embedded factory drift:\n\(violations.joined(separator: "\n"))")
	}

	@Test("factory parity checker rejects an embedded-only factory, an unallowlisted host-only factory, and a stale entry")
	func factoryParityCheckerRejectsDrift() {
		let violations = factoryParityViolations(
			host: ["color", "background", "shadow"],
			embedded: ["color", "fontSize"],
			allowlist: ["background": "host-only: probe", "radius": "stale: probe"]
		)
		#expect(violations.contains { $0.contains("embedded-only") && $0.contains("fontSize") }, "embedded-only drift: \(violations)")
		#expect(violations.contains { $0.contains("missing from allowlist") && $0.contains("shadow") }, "unallowlisted host-only drift: \(violations)")
		#expect(violations.contains { $0.contains("stale") && $0.contains("radius") }, "stale allowlist drift: \(violations)")
	}
}
