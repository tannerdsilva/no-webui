import Foundation
import Testing
import WebUIDesignSystem

@testable import WebUIBuild
@testable import WebUITool

// MARK: - the generated constant backing
//
// `SheetClass` and `PageScope` are emitted into `WebUIDesignSystem` by the
// build plugin, so this suite reads the generator's source text and then drives
// the compiled catalogs: the `StaticString` backing must carry exactly the
// bytes the `String` door does, and every generated member must pass its token
// into that backing. the test target reaches `WebUIDesignSystem` through
// `WebUIServer`, which it already depends on.

@Suite("Static codegen backing")
struct StaticCodegenTests {

	/// the shipped working sheet, read from the package root.
	static var sheet: String {
		let path = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("designer/assets/design-system.css")
		return (try? String(contentsOf: path, encoding: .utf8)) ?? ""
	}

	/// the shipped scope file, read from the package root.
	static var scopeFileURL: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("designer/assets/page-scopes.txt")
	}

	/// the shipped scope file, parsed by the reader the shard pass uses.
	static func parsedScopes() throws -> [CSSPageScope] {
		try CSSScopeFile.parse(String(contentsOf: scopeFileURL, encoding: .utf8))
	}

	// MARK: - SheetClass: the emitted source

	/// every emitted member line, as (identifier, backing literal), in first
	/// appearance order. the line shape is
	/// `\t@inlinable public static var <id>: SheetClass { SheetClass(staticCSS: "<token>") }`.
	static func emittedSheetClassMembers() throws -> [(identifier: String, literal: String)] {
		let css = try #require(sheet.isEmpty ? nil : sheet)
		let source = WebUIAssetTool.sheetClassSource(from: css)
		let prefix = "\t@inlinable public static var "
		let opening = "SheetClass(staticCSS: \""
		let closing = "\") }"
		var parsed: [(identifier: String, literal: String)] = []
		for line in source.split(separator: "\n", omittingEmptySubsequences: false) where line.hasPrefix(prefix) {
			let rest = line.dropFirst(prefix.count)
			guard let colon = rest.firstIndex(of: ":"),
			      let open = rest.range(of: opening),
			      let close = rest.range(of: closing, options: .backwards)
			else { continue }
			parsed.append((String(rest[rest.startIndex..<colon]), String(rest[open.upperBound..<close.lowerBound])))
		}
		return parsed
	}

	@Test("the generated SheetClass keeps its token as a StaticString")
	func sheetClassCarriesStaticBacking() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let source = WebUIAssetTool.sheetClassSource(from: css)
		#expect(source.contains("public let staticCSS: StaticString"))
		#expect(source.contains("public var css: String { dynamicCSS ?? String(describing: staticCSS) }"))
		#expect(source.contains("public var cssClass: String { css }"))
		#expect(source.contains("public init(_ css: String) {"))
		#expect(!source.contains("public let css: String"), "the String door must be derived, not stored")
		#expect(source.contains("@inlinable public static var"))
	}

	@Test("every emitted member passes its token into the StaticString backing")
	func everyEmittedMemberPassesItsTokenToTheBacking() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let members = WebUIAssetTool.sheetClassMembers(in: css)
		let emitted = try Self.emittedSheetClassMembers()
		#expect(emitted.count == members.count)
		#expect(emitted.count == 1_506)
		var mismatched: [String] = []
		for (index, member) in members.enumerated() where index < emitted.count {
			let entry = emitted[index]
			guard entry.identifier == member.identifier, entry.literal == member.css else {
				mismatched.append("\(member.css) -> \(entry.identifier)/\(entry.literal)")
				continue
			}
		}
		#expect(mismatched.isEmpty, "members whose backing literal is not the token: \(mismatched.prefix(8))")
	}

	// MARK: - SheetClass: the compiled catalog

	/// twelve catalog members spread across the sheet's first-appearance order:
	/// the first, the last, and ten between them. the test asserts each pair is
	/// the generator's own mapping, so a stale sample fails loudly.
	static let sampledMembers: [(identifier: String, token: String, value: SheetClass)] = [
		("input", "input", SheetClass.input),
		("segmentedItem", "segmented__item", SheetClass.segmentedItem),
		("listDesc", "list--desc", SheetClass.listDesc),
		("codeOp", "code__op", SheetClass.codeOp),
		("statusOffline", "status--offline", SheetClass.statusOffline),
		("composerAttachment", "composer__attachment", SheetClass.composerAttachment),
		("addressForm", "address-form", SheetClass.addressForm),
		("tkCmt", "tk--cmt", SheetClass.tkCmt),
		("lightboxModal", "lightbox--modal", SheetClass.lightboxModal),
		("tableRowExpanded", "table__row--expanded", SheetClass.tableRowExpanded),
		("toastTitle", "toast__title", SheetClass.toastTitle),
		("statusBarValue", "status-bar__value", SheetClass.statusBarValue),
	]

	@Test("a spread sample of members answers the same bytes through both doors")
	func sampledMembersAgreeThroughBothDoors() throws {
		#expect(Self.sampledMembers.count >= 12)
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		var identifiers: [String: String] = [:]
		for member in WebUIAssetTool.sheetClassMembers(in: css) {
			identifiers[member.css] = member.identifier
		}
		var mismatched: [String] = []
		for sample in Self.sampledMembers {
			guard identifiers[sample.token] == sample.identifier else {
				mismatched.append("\(sample.token) is \(identifiers[sample.token] ?? "missing") in the catalog")
				continue
			}
			guard String(describing: sample.value.staticCSS) == sample.token,
			      sample.value.css == sample.token,
			      sample.value.cssClass == sample.value.css
			else {
				mismatched.append("\(sample.identifier) disagrees with its token")
				continue
			}
		}
		#expect(mismatched.isEmpty, "sampled members that disagree: \(mismatched.prefix(8))")
	}

	@Test("the extracted showcase members still answer their tokens through the extension")
	func extractedMembersAnswerTheirTokens() {
		#expect(SheetClass.demoImage.css == "demo-image")
		#expect(SheetClass.demoImage.cssClass == "demo-image")
		#expect(SheetClass.demoBox.css == "demo-box")
		#expect(SheetClass.demoBox.cssClass == "demo-box")
	}

	@Test("every generated class token is non-empty and a legal class name")
	func everyTokenIsALegalClassName() {
		let tokens = SheetClass.allTokens()
		#expect(tokens.count == SheetClass.allCount)
		#expect(tokens.count == 1_506)
		var invalid: [String] = []
		for token in tokens where !Self.isClassToken(token) {
			invalid.append(token)
		}
		#expect(invalid.isEmpty, "tokens that are not one class name: \(invalid.prefix(8))")

		var mismatched: [String] = []
		for token in tokens {
			let value = SheetClass(token)
			guard value.css == token, value.cssClass == token else {
				mismatched.append(token)
				continue
			}
		}
		#expect(mismatched.isEmpty, "runtime-spelled tokens whose String door disagrees: \(mismatched.prefix(8))")
	}

	@Test("a runtime-spelled token equals its generated sibling")
	func equalitySpansBothDoors() {
		#expect(SheetClass("button--primary") == SheetClass.buttonPrimary)
		#expect(SheetClass("button--primary").hashValue == SheetClass.buttonPrimary.hashValue)
		#expect(Set([SheetClass.buttonPrimary, SheetClass("button--primary")]).count == 1)
		#expect(SheetClass("button--primary") != SheetClass.buttonSm)
	}

	// MARK: - the generator's list and the catalog's count

	@Test("the generated token list and the generator's list agree in count and order")
	func tokenListCountsAgree() throws {
		let css = try #require(Self.sheet.isEmpty ? nil : Self.sheet)
		let members = WebUIAssetTool.sheetClassMembers(in: css)
		#expect(SheetClass.allCount == members.count)
		#expect(SheetClass.allTokens().count == members.count)
		#expect(SheetClass.allTokens() == members.map(\.css))
	}

	// MARK: - PageScope: the pre-change spellings

	/// the ten scopes `designer/assets/page-scopes.txt` declared before the
	/// constant backing existed, in file order, with the member each emits.
	static let committedScopes: [(name: String, identifier: String)] = [
		("showcase", "showcase"),
		("blocks-index", "blocksIndex"),
		("blocks-dashboard", "blocksDashboard"),
		("blocks-login", "blocksLogin"),
		("blocks-signup", "blocksSignup"),
		("blocks-sidebar-default", "blocksSidebarDefault"),
		("blocks-sidebar-collapsible", "blocksSidebarCollapsible"),
		("blocks-sidebar-rail", "blocksSidebarRail"),
		("blocks-sidebar-inset", "blocksSidebarInset"),
		("blocks-patterns", "blocksPatterns"),
	]

	@Test("PageScope keeps every pre-change name and member")
	func pageScopeNamesAreUnchanged() throws {
		let members = PageScopeCodegen.members(for: try Self.parsedScopes())
		#expect(members.map(\.name) == Self.committedScopes.map(\.name))
		#expect(members.map(\.identifier) == Self.committedScopes.map(\.identifier))
		#expect(PageScope.allCount == Self.committedScopes.count)
	}

	@Test("the emitted PageScope keeps its name door and adds the constant table")
	func pageScopeSourceKeepsNameAndAddsTable() throws {
		let scopes = try Self.parsedScopes()
		let source = PageScopeCodegen.source(for: scopes)
		#expect(source.contains("public let name: String"))
		#expect(source.contains("public init(_ name: String)"))
		#expect(source.contains("@inlinable public var staticName: StaticString"))
		#expect(source.contains("package static let allCount = \(scopes.count)"))
		var missing: [String] = []
		for scope in Self.committedScopes {
			guard source.contains("PageScope(\"\(scope.name)\")"),
			      source.contains("case \"\(scope.name)\": return \"\(scope.name)\"")
			else {
				missing.append(scope.name)
				continue
			}
		}
		#expect(missing.isEmpty, "scopes whose String or constant door changed: \(missing)")
		#expect(scopes.count == Self.committedScopes.count)
	}

	@Test("every PageScope member answers its name through the constant door")
	func pageScopeMembersAnswerThroughTheConstantDoor() {
		let scopes: [(scope: PageScope, name: String)] = [
			(.showcase, "showcase"),
			(.blocksIndex, "blocks-index"),
			(.blocksDashboard, "blocks-dashboard"),
			(.blocksLogin, "blocks-login"),
			(.blocksSignup, "blocks-signup"),
			(.blocksSidebarDefault, "blocks-sidebar-default"),
			(.blocksSidebarCollapsible, "blocks-sidebar-collapsible"),
			(.blocksSidebarRail, "blocks-sidebar-rail"),
			(.blocksSidebarInset, "blocks-sidebar-inset"),
			(.blocksPatterns, "blocks-patterns"),
		]
		var mismatched: [String] = []
		for entry in scopes {
			guard entry.scope.name == entry.name,
			      String(describing: entry.scope.staticName) == entry.name,
			      String(describing: PageScope(entry.name).staticName) == entry.name
			else {
				mismatched.append(entry.name)
				continue
			}
		}
		#expect(mismatched.isEmpty, "scopes whose constant door disagrees: \(mismatched)")
		#expect(String(describing: PageScope("no-such-scope").staticName) == "")
	}

	// MARK: - helpers

	/// `-?[A-Za-z_][A-Za-z0-9_-]*`: the class-name shape the selector scan
	/// can yield, minus the leading dot.
	private static func isClassToken(_ token: String) -> Bool {
		var body = Substring(token)
		if body.hasPrefix("-") { body = body.dropFirst() }
		guard let head = body.first, head.isASCII, head.isLetter || head == "_" else { return false }
		for character in body {
			guard character.isASCII,
			      character.isLetter || character.isNumber || character == "-" || character == "_"
			else { return false }
		}
		return true
	}
}
