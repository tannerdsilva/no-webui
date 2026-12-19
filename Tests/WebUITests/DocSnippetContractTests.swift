import Foundation
import Testing

// the always-on arm: text-only checks over the gate-owned docs; no subprocess, no build.
@Suite("doc truth (always-on)")
struct DocTruthTests {
	/// the 21 gate-owned doc paths — must equal `DocSnippetExtractor.documents`
	/// (the opt-in suite asserts equality through `--list-documents`).
	static let ownedDocuments: [String] = [
		"SKILL.md",
		"skills/webui-design-system/SKILL.md",
		"skills/webui-design-system/references/contrast-audit.md",
		"skills/webui-design-system/references/css-layout-shrink-stretch.md",
		"skills/webui-design-system/references/engine-delivery.md",
		"skills/webui-design-system/references/high-level-shell-components.md",
		"skills/webui-design-system/references/interactive-table-recipe.md",
		"skills/webui-design-system/references/live-server-and-showcase.md",
		"skills/webui-design-system/references/pitfalls-and-debugging.md",
		"skills/webui-design-system/references/runtime-provider-effort-settings.md",
		"Documentation/GETTING_STARTED.md",
		"Documentation/API.md",
		"Documentation/AUTH_SESSIONS.md",
		"Documentation/DESIGN_SYSTEM.md",
		"Documentation/BEHAVIOUR.md",
		"Documentation/UPLOAD.md",
		"Documentation/ISLANDS.md",
		"Documentation/ASSETS.md",
		"Documentation/PASSKEYS.md",
		"Documentation/OFFLINE_SYNC.md",
		"Documentation/MIGRATION_NEXT.md",
	]

	/// retired or deleted doors that must not appear in any gate-owned document
	/// other than `Documentation/MIGRATION_NEXT.md`.
	static let docBannedSymbols: [String] = [
		"AppShell", "WebUISelect", "WebUIButton", "WebUIInput", "WebUIServerAsset", "WebUIPasskey",
		"EventHandler", "SSEEvent",
		"onPointerDown", "onDragStart", "onDrop", "onCopy", "onCut", "onPaste", "onWheel",
		"onScroll", "onPlay", "onPause", "onEnded", "onTimeUpdate", "onLoadedMetadata", "onError",
	]

	/// retired tokens `Documentation/MIGRATION_NEXT.md` must name (the migration index).
	static let migrationRequiredSymbols: [String] = [
		"requireRenderToken", "pageRegionID", "data-virtual-list", "data-webui-save",
		"data-webui-open", "data-drop-target", "data-focus-return", "data-clear-on-submit",
		"client-features.txt", "legacy(String)",
	]

	private static let migrationDocument = "Documentation/MIGRATION_NEXT.md"

	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	private static func lines(in text: String) -> [(number: Int, content: String)] {
		text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map {
			(index, line) in (index + 1, String(line))
		}
	}

	@Test("no retired or deleted symbol appears outside MIGRATION_NEXT.md")
	func noRetiredSymbols() throws {
		var stale: [String] = []
		for path in Self.ownedDocuments where path != Self.migrationDocument {
			let text = try Self.read(path)
			for line in Self.lines(in: text) {
				for token in Self.docBannedSymbols {
					let escaped = NSRegularExpression.escapedPattern(for: token)
					let pattern = try Regex("\\b\(escaped)\\b")
					if line.content.firstMatch(of: pattern) != nil {
						stale.append("\(path):\(line.number): banned symbol \(token)")
					}
				}
			}
		}
		#expect(
			stale.isEmpty,
			"retired or deleted symbols still appear in gate-owned documents:\n\(stale.joined(separator: "\n"))"
		)
	}

	@Test("every owned document exists and every Documentation/*.md reference resolves")
	func documentLinksResolve() throws {
		let root = Self.packageRoot
		var missing: [String] = []
		for path in Self.ownedDocuments {
			let file = root.appendingPathComponent(path)
			if !FileManager.default.fileExists(atPath: file.path) {
				missing.append(path)
			}
		}
		#expect(missing.isEmpty, "owned documents missing under \(root.path):\n\(missing.joined(separator: "\n"))")

		let documentationDirectory = root.appendingPathComponent("Documentation", isDirectory: true)
		let names = Set(try FileManager.default.contentsOfDirectory(atPath: documentationDirectory.path))
		let pattern = try Regex("Documentation/[A-Za-z0-9_]+\\.md")
		var deadLinks: [String] = []
		for path in Self.ownedDocuments {
			let text = try Self.read(path)
			for match in text.matches(of: pattern) {
				let reference = String(text[match.range])
				if path == Self.migrationDocument && reference == Self.migrationDocument { continue }
				let fileName = String(reference.dropFirst("Documentation/".count))
				if !names.contains(fileName) {
					deadLinks.append("\(path) references \(reference) (no case-exact file in Documentation/)")
				}
			}
		}
		#expect(deadLinks.isEmpty, "unresolved Documentation/*.md references:\n\(deadLinks.joined(separator: "\n"))")
	}

	@Test("MIGRATION_NEXT.md names every retired symbol in the gate list")
	func migrationNextCoversRetiredDoors() throws {
		let text = try Self.read(Self.migrationDocument)
		var absent: [String] = []
		for token in Self.docBannedSymbols + Self.migrationRequiredSymbols {
			if !text.contains(token) {
				absent.append(token)
			}
		}
		#expect(
			absent.isEmpty,
			"\(Self.migrationDocument) does not name: \(absent.joined(separator: ", "))"
		)
	}

	@Test("every swift fence in an owned document uses the declared grammar")
	func fenceGrammar() throws {
		let illustrative = try Regex("^```swift,illustrative=\"[^\"]+\"$")
		var violations: [String] = []
		for path in Self.ownedDocuments {
			let text = try Self.read(path)
			let docLines = Self.lines(in: text)
			for (offset, line) in docLines.enumerated() where line.content.hasPrefix("```swift") {
				let valid = line.content == "```swift"
					|| line.content == "```swift,body"
					|| line.content.firstMatch(of: illustrative) != nil
				if !valid {
					violations.append("\(path):\(line.number): unknown swift fence info: \(line.content)")
				}
				let hasClose = docLines[(offset + 1)...].contains { $0.content == "```" }
				if !hasClose {
					violations.append("\(path):\(line.number): unclosed swift fence")
				}
			}
		}
		#expect(
			violations.isEmpty,
			"swift fence grammar violations:\n\(violations.joined(separator: "\n"))"
		)
	}
}

// the opt-in arm: drives the extractor + the external canary compile.
@Suite("doc snippet compile gate (opt-in)")
struct DocSnippetCompileTests {
	static var gateAvailable: Bool {
		ProcessInfo.processInfo.environment["WEBUI_DOC_SNIPPET_GATE"] == "1"
	}

	static let unavailable: Comment =
		"set WEBUI_DOC_SNIPPET_GATE=1 and WEBUI_EXTERNAL_CANARY=<path to external-canary> to run the doc-snippet compile gate"

	static func canaryRoot() throws -> URL {
		let path = try #require(ProcessInfo.processInfo.environment["WEBUI_EXTERNAL_CANARY"],
			"WEBUI_EXTERNAL_CANARY is required when WEBUI_DOC_SNIPPET_GATE=1")
		return URL(fileURLWithPath: path, isDirectory: true)
	}

	private static func run(_ arguments: [String]) throws -> (code: Int32, out: String, err: String) {
		let root = try canaryRoot()
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
		// `--package-path` is an option of the subcommand (`swift run …`,
		// `swift build …`), not of the driver: it goes right after the verb.
		var argv = ["swift"]
		if let verb = arguments.first {
			argv += [verb, "--package-path", root.path]
			argv += arguments.dropFirst()
		} else {
			argv += ["--package-path", root.path]
		}
		process.arguments = argv
		let outPipe = Pipe()
		let errPipe = Pipe()
		process.standardOutput = outPipe
		process.standardError = errPipe
		try process.run()
		let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
		let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		let out = String(data: outData, encoding: .utf8) ?? ""
		let err = String(data: errData, encoding: .utf8) ?? ""
		return (process.terminationStatus, out, err)
	}

	private struct Census: Decodable, Sendable {
		struct Entry: Decodable, Sendable {
			let document: String
			let compiled: Int
			let illustrative: Int
		}

		let documents: [String]
		let compiled: Int
		let illustrative: Int
		let diagnostics: Int
		let perDocument: [Entry]
	}

	private static func decodeCensus() throws -> Census {
		let url = try canaryRoot().appendingPathComponent("doc-snippet-census.json")
		let data = try Data(contentsOf: url)
		return try JSONDecoder().decode(Census.self, from: data)
	}

	@Test("extractor document set equals the repo test's owned set", .enabled(if: gateAvailable, unavailable))
	func extractorDocumentSetMatches() throws {
		let result = try Self.run(["run", "DocSnippetExtractor", "--list-documents"])
		#expect(result.code == 0, "DocSnippetExtractor --list-documents exited \(result.code):\n\(result.err)")
		var lines = result.out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		while lines.last == "" { lines.removeLast() }
		#expect(lines == DocTruthTests.ownedDocuments)
	}

	@Test("every documented swift snippet compiles outside no-webui", .enabled(if: gateAvailable, unavailable))
	func compileAllDocumentedSnippets() throws {
		let extract = try Self.run([
			"run", "DocSnippetExtractor",
			"--repo", FrozenSurface.packageRoot().path,
			"--canary", try Self.canaryRoot().path,
		])
		#expect(extract.code == 0, "DocSnippetExtractor failed (\(extract.code)):\n\(extract.err)")

		let build = try Self.run(["build", "--target", "CanaryDocSnippets"])
		let tail = build.err.split(separator: "\n").suffix(40).joined(separator: "\n")
		#expect(build.code == 0, "CanaryDocSnippets build failed (\(build.code)):\n\(tail)")

		let census = try Self.decodeCensus()
		#expect(census.documents == DocTruthTests.ownedDocuments)
		#expect(census.diagnostics == 0)
		#expect(census.compiled >= 18)
	}

	@Test("the census is non-vacuous: every owned document contributes a classified snippet", .enabled(if: gateAvailable, unavailable))
	func censusIsNonVacuous() throws {
		let census = try Self.decodeCensus()
		#expect(census.perDocument.count == 21)
		var vacuous: [String] = []
		var illustrativeOnly: Set<String> = []
		for entry in census.perDocument {
			if entry.compiled + entry.illustrative < 1 {
				vacuous.append(entry.document)
			}
			if entry.compiled == 0 {
				illustrativeOnly.insert(entry.document)
			}
		}
		#expect(vacuous.isEmpty, "documents with no classified swift fence:\n\(vacuous.joined(separator: "\n"))")
		let allowance: Set<String> = [
			"Documentation/BEHAVIOUR.md",
			"skills/webui-design-system/references/engine-delivery.md",
			"skills/webui-design-system/references/pitfalls-and-debugging.md",
		]
		let unexpected = illustrativeOnly.subtracting(allowance)
		#expect(unexpected.isEmpty, "documents with zero compiled snippets outside the allowance:\n\(unexpected.sorted().joined(separator: "\n"))")
		#expect(census.compiled >= 18)
	}
}
