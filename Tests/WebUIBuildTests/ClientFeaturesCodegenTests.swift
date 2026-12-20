import Foundation
import Testing

@testable import WebUIBuild

// MARK: - ScopeFile and ClientFeaturesCodegen
//
// the shared scope grammar and the client-feature generators. every case reads
// the shipped `designer/assets/client-features.txt` through `#filePath`, the way
// the page-scope suite reads its scope file. the one freshness case (G1b)
// compares the committed leaf outputs against the generator; those leaf files
// land with W1-I02, so it names the missing file until that slice commits them.

@Suite("ScopeFile and ClientFeaturesCodegen")
struct ClientFeaturesCodegenTests {

	/// the package root, from this file's location.
	static var packageRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()   // ClientFeaturesCodegenTests.swift
			.deletingLastPathComponent()   // WebUIBuildTests
			.deletingLastPathComponent()   // Tests
	}

	/// the shipped client-feature scope file.
	static var clientFeaturesURL: URL {
		packageRoot.appendingPathComponent("designer/assets/client-features.txt")
	}

	/// the shipped client-feature scope file, parsed by the shared reader.
	static func parsedEntries() throws -> [ScopeEntry] {
		try ScopeFile.load(from: clientFeaturesURL.path, label: "client-features")
	}

	// MARK: - scope file grammar

	@Test("ScopeFile round-trips the committed client-features file")
	func scopeFileRoundTripsCommittedFile() throws {
		let entries = try Self.parsedEntries()
		#expect(entries.count == 12)
		#expect(entries.map(\.name) == [
			"core", "islands", "extensions", "upload", "anchor", "dnd",
			"split", "filter", "selection", "table", "forms", "a11yExt",
		])
		let rendered = ScopeFile.render(entries, header: "# round-trip header")
		let reparsed = try ScopeFile.parse(rendered, label: "client-features")
		#expect(reparsed == entries)
	}

	@Test("ScopeFile round-trips multi-line continuations")
	func scopeFileRoundTripsContinuations() throws {
		let longTokens = (0..<40).map { "data-long-token-name-\(String(format: "%02d", $0))" }
		let entries = [
			ScopeEntry(name: "core", tokens: Array(longTokens.prefix(20))),
			ScopeEntry(name: "forms", tokens: ["data-autogrow", "data-clear-on-submit"]),
			ScopeEntry(name: "a11yExt", tokens: Array(longTokens.suffix(20))),
		]
		let rendered = ScopeFile.render(entries, header: "# header\n#\n# continuation lines follow")
		#expect(rendered.contains("\n  data-long-token-name-"))
		let reparsed = try ScopeFile.parse(rendered, label: "client-features")
		#expect(reparsed == entries)
	}

	@Test("ScopeFile malformed line failure names label, line and token noun")
	func scopeFileMalformedLineFailure() {
		do {
			_ = try ScopeFile.parse("core: data-a\ncore: data-b\n", label: "client-features")
			Issue.record("expected a malformedLine failure")
		} catch let failure as ScopeFile.Failure {
			if case .malformedLine(let label, let line, let text) = failure {
				#expect(label == "client-features")
				#expect(line == 2)
				#expect(text == "duplicate scope 'core'")
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "client-features: line 2 is not `name: token token …` — duplicate scope 'core'")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
		do {
			_ = try ScopeFile.parse("not a declaration\n", label: "client-features")
			Issue.record("expected a malformedLine failure")
		} catch let failure as ScopeFile.Failure {
			#expect(failure.description == "client-features: line 1 is not `name: token token …` — not a declaration")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	@Test("ScopeFile ignores whole-line comments between rows and inside continuations")
	func scopeFileIgnoresComments() throws {
		let text = """
		# header
		core: data-a data-b
		# retired: anchor (bit kept; fragment retired)
		anchor: data-anchor
		  # a comment between continuation lines
		  data-anchor-to
		"""
		let entries = try ScopeFile.parse(text, label: "client-features")
		#expect(entries.map(\.name) == ["core", "anchor"])
		#expect(entries[0].tokens == ["data-a", "data-b"])
		#expect(entries[1].tokens == ["data-anchor", "data-anchor-to"])

		// the committed file's retired-row annotations parse to the same twelve
		// entries the file declared before they were added.
		let committed = try Self.parsedEntries()
		#expect(committed.count == 12)
		#expect(committed.map(\.name) == [
			"core", "islands", "extensions", "upload", "anchor", "dnd",
			"split", "filter", "selection", "table", "forms", "a11yExt",
		])
	}

	@Test("ScopeFile empty scope failure names label, name and token noun")
	func scopeFileEmptyScopeFailure() {
		do {
			_ = try ScopeFile.parse("core:\n", label: "client-features")
			Issue.record("expected an emptyScope failure")
		} catch let failure as ScopeFile.Failure {
			if case .emptyScope(let label, let name) = failure {
				#expect(label == "client-features")
				#expect(name == "core")
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "client-features: scope 'core' declares no tokens")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	@Test("ScopeFile continuation-without-scope failure names label and line")
	func scopeFileContinuationWithoutScopeFailure() {
		do {
			_ = try ScopeFile.parse("  data-orphan\n", label: "client-features")
			Issue.record("expected a continuationWithoutScope failure")
		} catch let failure as ScopeFile.Failure {
			if case .continuationWithoutScope(let label, let line) = failure {
				#expect(label == "client-features")
				#expect(line == 1)
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "client-features: line 1 continues a scope that was never opened")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	@Test("CSSScopeFile maps every shared failure onto its legacy case and message")
	func cssScopeFileFailureMapping() {
		do {
			_ = try CSSScopeFile.parse("core: x\ncore: y\n")
			Issue.record("expected a malformedLine failure")
		} catch let failure as CSSScopeFile.Failure {
			if case .malformedLine(let line, let text) = failure {
				#expect(line == 2)
				#expect(text == "duplicate scope 'core'")
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "page-scopes: line 2 is not `name: class class …` — duplicate scope 'core'")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
		do {
			_ = try CSSScopeFile.parse("core:\n")
			Issue.record("expected an emptyScope failure")
		} catch let failure as CSSScopeFile.Failure {
			if case .emptyScope(let name) = failure {
				#expect(name == "core")
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "page-scopes: scope 'core' declares no classes")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
		do {
			_ = try CSSScopeFile.parse("  orphan\n")
			Issue.record("expected a continuationWithoutScope failure")
		} catch let failure as CSSScopeFile.Failure {
			if case .continuationWithoutScope(let line) = failure {
				#expect(line == 1)
			} else {
				Issue.record("unexpected failure case: \(failure)")
			}
			#expect(failure.description == "page-scopes: line 1 continues a scope that was never opened")
		} catch {
			Issue.record("unexpected error: \(error)")
		}
	}

	// MARK: - members

	@Test("members strips data- and maps tokens to identifiers and features")
	func membersMapTokens() throws {
		#expect(ClientFeaturesCodegen.identifier(forToken: "data-split-pane") == "splitPane")
		#expect(ClientFeaturesCodegen.identifier(forToken: "data-anchor") == "anchor")
		#expect(ClientFeaturesCodegen.identifier(forToken: "anchor") == "anchor")

		let entries = try Self.parsedEntries()
		let members = ClientFeaturesCodegen.members(for: entries)
		let splitPane = try #require(members.first { $0.token == "data-split-pane" })
		#expect(splitPane.identifier == "splitPane")
		#expect(splitPane.feature == "split")
		let anchor = try #require(members.first { $0.token == "data-anchor" })
		#expect(anchor.identifier == "anchor")
		#expect(anchor.feature == "anchor")
		let totalTokens = entries.reduce(0) { $0 + $1.tokens.count }
		#expect(members.count == totalTokens)
		#expect(Set(members.map(\.identifier)).count == members.count)
	}

	@Test("identifier collisions take the PageScopeCodegen numeric suffix rule")
	func identifierCollisionSuffix() {
		let entries = [ScopeEntry(name: "core", tokens: ["data-blocks-a", "data-blocksA"])]
		let members = ClientFeaturesCodegen.members(for: entries)
		#expect(members.map(\.token) == ["data-blocks-a", "data-blocksA"])
		#expect(members.map(\.identifier) == ["blocksA", "blocksA2"])
	}

	// MARK: - emitted source

	@Test("bitsSource emits 12 ordered bit statics, the union all, and the attribute table")
	func bitsSourceShape() throws {
		let entries = try Self.parsedEntries()
		let source = ClientFeaturesCodegen.bitsSource(for: entries)
		#expect(source == ClientFeaturesCodegen.bitsSource(for: entries))
		#expect(source.hasPrefix("// generated from designer/assets/client-features.txt — do not edit.\n"))
		#expect(source.contains("#if !hasFeature(Embedded)\nextension ClientFeatureTable {"))
		#expect(source.hasSuffix("#endif\n"))

		for (index, entry) in entries.enumerated() {
			let line = "\t@inlinable public static var \(entry.name): ClientFeatures { ClientFeatures(rawValue: 1 << \(index)) }"
			#expect(source.contains(line), "missing bit line for \(entry.name)")
		}

		let allStart = try #require(source.range(of: "@inlinable public static var all: ClientFeatures {"))
		let allEnd = try #require(source.range(of: "\n\t}", range: allStart.upperBound..<source.endIndex))
		let allBlock = String(source[allStart.lowerBound..<allEnd.upperBound])
		#expect(allBlock.contains("[.core, .islands, .extensions, .upload, .anchor, .dnd, .split, .filter, .selection, .table, .forms, .a11yExt]"))
		#expect(!allBlock.contains("rawValue"))
		#expect(!allBlock.contains("UInt16.max"))

		let rows = source.split(separator: "\n").filter { $0.hasPrefix("\t\t\"data-") }
		#expect(rows.count == entries.reduce(0) { $0 + $1.tokens.count })
		#expect(source.contains("\t\t\"data-split-pane\": .split,"))
		#expect(source.contains("\t\t\"data-anchor\": .anchor,"))
		let coreRow = try #require(source.range(of: "\"data-action\": .core,"))
		let islandsRow = try #require(source.range(of: "\"data-island-action\": .islands,"))
		#expect(coreRow.lowerBound < islandsRow.lowerBound)
		#expect(source.contains("\tpackage static let byAttribute: [String: ClientFeatures] = ["))
		#expect(source.contains("byAttribute[name] ?? .core"))
	}

	@Test("attributeSource emits one documented ClientAttribute static per token")
	func attributeSourceShape() throws {
		let entries = try Self.parsedEntries()
		let source = ClientFeaturesCodegen.attributeSource(for: entries)
		#expect(source == ClientFeaturesCodegen.attributeSource(for: entries))
		#expect(source.hasPrefix("// generated from designer/assets/client-features.txt — do not edit.\nextension ClientAttribute {\n"))
		#expect(source.hasSuffix("}\n"))

		let members = ClientFeaturesCodegen.members(for: entries)
		for member in members {
			#expect(source.contains("\t/// the `\(member.token)` token.\n"))
		}
		#expect(source.contains(
			"\t/// the `data-split-pane` token.\n" +
			"\t@inlinable public static var splitPane: ClientAttribute {\n" +
			"\t\tClientAttribute(name: \"data-split-pane\", feature: .split)\n" +
			"\t}"
		))
		#expect(source.contains(
			"\t/// the `data-anchor` token.\n" +
			"\t@inlinable public static var anchor: ClientAttribute {\n" +
			"\t\tClientAttribute(name: \"data-anchor\", feature: .anchor)\n" +
			"\t}"
		))
		let statics = source.split(separator: "\n").filter { $0.hasPrefix("\t@inlinable public static var ") }
		#expect(statics.count == members.count)
	}

	@Test("namesSource emits the ClientCapabilities-shaped name vocabulary")
	func namesSourceShape() throws {
		let entries = try Self.parsedEntries()
		let source = ClientFeaturesCodegen.namesSource(for: entries)
		#expect(source == ClientFeaturesCodegen.namesSource(for: entries))
		#expect(source.hasPrefix("// generated from designer/assets/client-features.txt — do not edit.\nextension ClientFeatures {\n"))
		#expect(source.contains("public static let orderedNames: [String] = ["))
		#expect(source.contains("\"core\", \"islands\", \"extensions\", \"upload\", \"anchor\", \"dnd\", \"split\", \"filter\", \"selection\", \"table\", \"forms\", \"a11yExt\","))
		#expect(source.contains("public static func named(_ name: String) -> ClientFeatures?"))
		#expect(source.contains("public var names: [String]"))
		#expect(source.contains("public var spelling: String"))
		#expect(source.contains("public init?(spelling: String)"))
		#expect(source.hasSuffix("}\n"))
	}

	@Test("namesSource emits a valid empty array when the vocabulary is empty")
	func namesSourceEmptyVocabulary() {
		let source = ClientFeaturesCodegen.namesSource(for: [])
		#expect(source.contains("public static let orderedNames: [String] = [\n\t]"))
		#expect(!source.contains("\t\t,\n"))
	}


		@Test("clientAssetsSource emits a row per non-core feature in feature order, empty for an absent fragment")
		func clientAssetsSourceShape() throws {
			let entries = try Self.parsedEntries()
			let fragments = ["split": "window.split=1;\n", "anchor": "window.anchor=\"ok\";"]
			let source = ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries)
			#expect(source == ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries))
			#expect(source.contains("public enum WebUIClientModules {"))
			#expect(source.contains("public static let fragments: [String: String] = ["))
			#expect(source.contains("\"anchor\": \"window.anchor=\\\"ok\\\";\","))
			#expect(source.contains("\"split\": \"window.split=1;\\n\","))
			let anchorRow = try #require(source.range(of: "\"anchor\":"))
			let splitRow = try #require(source.range(of: "\"split\":"))
			#expect(anchorRow.lowerBound < splitRow.lowerBound)
	
			// every non-core entry has a row in feature order; a feature with no
			// fragment file keeps its row as the empty literal (retired = zero bytes).
			for entry in entries where entry.name != "core" {
				let key = ClientFeaturesCodegen.fragmentKey(for: entry.name)
				#expect(source.contains("\t\t\"\(key)\": "), "missing fragment row for \(entry.name)")
			}
			for name in ["islands", "extensions", "upload", "dnd", "filter", "selection", "table", "forms"] {
				#expect(source.contains("\t\t\"\(name)\": \"\","), "\(name) should be the empty literal")
			}
			#expect(source.contains("\t\t\"a11y-ext\": \"\","), "a11yExt maps to the hyphenated fragment key")
			#expect(!source.contains("\t\t\"a11yExt\":"))
			#expect(!source.contains("\t\t\"core\":"), "core is the kernel, never a fragment row")
			let rows = source.split(separator: "\n").filter { $0.hasPrefix("\t\t\"") }
			#expect(rows.count == 11, "one row per non-core feature bit")
	
			let extra = ClientFeaturesCodegen.clientAssetsSource(
				fragments: ["zeta": "z", "alpha": "a", "split": "s"],
				entries: entries
			)
			let alphaRow = try #require(extra.range(of: "\"alpha\":"))
			let zetaRow = try #require(extra.range(of: "\"zeta\":"))
			#expect(alphaRow.lowerBound < zetaRow.lowerBound)
		}
	
		@Test("fixture: a retired feature with no fragment file emits zero bytes and keeps its bit and attribute rows")
		func missingRetiredFragmentEmitsEmptyAndKeepsBit() throws {
			let entries = try Self.parsedEntries()
	
			// only the three active capability modules ship fragments: the eight
			// retired modules have no file (WA-12..WA-18 delete their shards).
			let fragments = [
				"islands": "window.islands=1;",
				"extensions": "window.extensions=1;",
				"upload": "window.upload=1;",
			]
			let source = ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries)
	
			// every retired feature still has a row, and the row is the empty literal:
			// zero bytes, so `ClientAssets.assemble` adds no fragment and no installer line.
			for name in ["anchor", "dnd", "split", "filter", "selection", "table", "forms"] {
				#expect(source.contains("\t\t\"\(name)\": \"\","),
					"retired \(name) must emit the empty fragment")
			}
			#expect(source.contains("\t\t\"a11y-ext\": \"\","), "retired a11yExt must emit the empty fragment")
			for active in ["islands", "extensions", "upload"] {
				#expect(source.contains("\t\t\"\(active)\": \"\(fragments[active]!)\","),
					"active \(active) fragment was dropped")
			}
			#expect(!source.contains("\t\t\"core\":"))
	
			// an explicit empty fragment from the caller is the same empty literal.
			let explicitEmpty = ClientFeaturesCodegen.clientAssetsSource(
				fragments: fragments.merging(["anchor": ""]) { _, new in new },
				entries: entries
			)
			#expect(explicitEmpty == source)
	
			// the bits and the attribute rows are unaffected by the missing fragment:
			// the retired bit survives at its frozen position and every retired token
			// still resolves to it, so a page's attribute set selects the (empty) shard.
			let bits = ClientFeaturesCodegen.bitsSource(for: entries)
			let attributes = ClientFeaturesCodegen.attributeSource(for: entries)
			let retired: [(name: String, token: String)] = [
				("anchor", "data-anchor"), ("dnd", "data-reorder"), ("split", "data-split-pane"),
				("filter", "data-filter-list"), ("selection", "data-selection-quote"),
				("table", "data-table-enhance"), ("forms", "data-autogrow"), ("a11yExt", "data-roving"),
			]
			for item in retired {
				let index = try #require(entries.firstIndex { $0.name == item.name })
				#expect(bits.contains("\t@inlinable public static var \(item.name): ClientFeatures { ClientFeatures(rawValue: 1 << \(index)) }"),
					"the bit for retired \(item.name) moved or vanished")
				#expect(bits.contains("\t\t\"\(item.token)\": .\(item.name),"),
					"retired token \(item.token) lost its attribute row")
				#expect(attributes.contains("feature: .\(item.name)"),
					"retired \(item.name) lost its typed attribute")
			}
			#expect(bits.contains("all: ClientFeatures {\n\t\t[.core, .islands, .extensions, .upload, .anchor, .dnd, .split, .filter, .selection, .table, .forms, .a11yExt]"))
			let generatedFileRows = source.split(separator: "\n").filter { $0.hasPrefix("\t\t\"") }
			#expect(generatedFileRows.count == 11)
		}
	
	
	// MARK: - freshness gate (G1b)

	@Test("G1b: committed leaf generated files match the generator")
	func committedLeafOutputsMatchGenerator() throws {
		let entries = try Self.parsedEntries()
		let bitsURL = Self.packageRoot.appendingPathComponent("Sources/WebUIWire/ClientFeatures+Generated.swift")
		let attributesURL = Self.packageRoot.appendingPathComponent("Sources/WebUIWire/ClientAttribute+Generated.swift")
		let bitsCommitted = String(decoding: try Data(contentsOf: bitsURL), as: UTF8.self)
		#expect(bitsCommitted == ClientFeaturesCodegen.bitsSource(for: entries), "ClientFeatures+Generated.swift is stale")
		let attributeCommitted = String(decoding: try Data(contentsOf: attributesURL), as: UTF8.self)
		#expect(attributeCommitted == ClientFeaturesCodegen.attributeSource(for: entries), "ClientAttribute+Generated.swift is stale")
	}
}
