import Testing
import Foundation
import WebUI

// the engine's markup contract, pinned.
//
// the engine applies consequences by reading `data-*` attributes; a behavior
// exists only because a typed Swift value serialized to one. that makes the
// attribute set a public API, and this suite is its gate: every `data-*` the
// engine mentions must be named in `Documentation/BEHAVIOUR.md`, and every
// canonical behavior name must be a `data-` attribute the document declares.
//
// prove-it-fails: deleting one row from BEHAVIOUR.md turns
// `engineAttributesAreDocumented` red naming exactly that attribute.

@Suite("behaviour vocabulary")
struct BehaviourVocabularyTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	private static func attributes(in text: String) -> Set<String> {
		let pattern = /data-[a-z][a-z0-9-]*/
		return Set(text.matches(of: pattern).map { String($0.output) })
	}

	/// the canonical attribute vocabulary, read from the scope file
	/// (`designer/assets/client-features.txt`) the generated attribute tables are
	/// built from instead of a hand list.
	private static var canonical: Set<String> {
		guard let text = try? read("designer/assets/client-features.txt") else { return [] }
		let lines = text
			.split(separator: "\n", omittingEmptySubsequences: true)
			.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
		return attributes(in: lines.joined(separator: "\n"))
	}

	/// tokens the W2 engine tree reads whose `Documentation/BEHAVIOUR.md` rows were
	/// owned by the W4 doc pass (C9 `W4-D08`): the multi-event wire key
	/// `data-events`, the toast's runtime `data-tone`, and the typed
	/// `DropPassthrough` attribute `data-drop-passthrough`. D08 documented all
	/// three, so the carve-out is empty and must stay empty — the exactness
	/// assertion below keeps it from growing back.
	private static let pendingDocumentation: Set<String> = []

	// MARK: - the engine tree

	/// the assembled core partials (`designer/assets/engine/core/*.js` joined in
	/// lexicographic order — the bytes `WebUIAssets.kernel` embeds) followed by
	/// each feature module (`designer/assets/engine/features/*.js`). one source
	/// per entry so a failure names the file.
	private static func engineSources() throws -> [(path: String, source: String)] {
		let coreDir = "designer/assets/engine/core"
		let featureDir = "designer/assets/engine/features"
		let coreNames = try FileManager.default
			.contentsOfDirectory(atPath: packageRoot.appendingPathComponent(coreDir).path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		let coreText = try coreNames.map { try read(coreDir + "/" + $0) }.joined(separator: "\n")
		var sources: [(path: String, source: String)] = [(coreDir + "/*.js", coreText)]
		let featureNames = try FileManager.default
			.contentsOfDirectory(atPath: packageRoot.appendingPathComponent(featureDir).path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		for name in featureNames {
			sources.append((featureDir + "/" + name, try read(featureDir + "/" + name)))
		}
		return sources
	}

	/// the union of every `BEHAVIORS['data-…']` key the engine tree registers,
	/// read off the modules instead of a hand array.
	private static func dispatched() throws -> Set<String> {
		var keys: Set<String> = []
		for entry in try engineSources() {
			keys.formUnion(try dispatchTableKeys(in: entry.source))
		}
		return keys
	}

	@Test("every attribute the engine reads is named in BEHAVIOUR.md")
	func engineAttributesAreDocumented() throws {
		let doc = try Self.read("Documentation/BEHAVIOUR.md")
		let documented = Self.attributes(in: doc)
		var allEngineAttributes: Set<String> = []
		for (path, source) in try Self.engineSources() {
			let engineAttributes = Self.attributes(in: source)
			#expect(!engineAttributes.isEmpty, "\(path) read as empty — the gate would pass vacuously")
			allEngineAttributes.formUnion(engineAttributes)
			let missing = engineAttributes.subtracting(documented).subtracting(Self.pendingDocumentation).sorted()
			#expect(
				missing.isEmpty,
				"\(path) reads attributes BEHAVIOUR.md does not name: \(missing.joined(separator: ", "))"
			)
		}
		// the pending-documentation carve-out is exact: every omitted token is one
		// of the three W4-D08 rows, and every one of the three is still read.
		let omitted = allEngineAttributes.subtracting(documented)
		#expect(
			omitted == Self.pendingDocumentation,
			"the engine tree's undocumented attributes drifted: \(omitted.sorted())"
		)
	}

	@Test("the document declares every canonical behavior attribute")
	func canonicalAttributesAreDeclared() throws {
		let doc = try Self.read("Documentation/BEHAVIOUR.md")
		let documented = Self.attributes(in: doc)
		let canonical = Self.canonical
		#expect(canonical.count >= 50, "client-features.txt read as \(canonical.count) tokens — the gate would pass vacuously")
		let missing = canonical.subtracting(documented).subtracting(Self.pendingDocumentation).sorted()
		#expect(
			missing.isEmpty,
			"BEHAVIOUR.md is missing canonical attributes: \(missing.joined(separator: ", "))"
		)
	}

	@Test("a behavior serializes through one escaped attribute door")
	func behaviorSerializesThroughOneDoor() {
		struct FixtureAttribute: AttributeRepresentable {
			static let name = "data-fixture"
			static let clientFeature: ClientFeatures = .core
			let value: String
		}
		#expect(FixtureAttribute.clientFeature == .core)

		struct FixtureBehavior: Behavior {
			let value: String
			func attribute() -> FixtureAttribute { FixtureAttribute(value: value) }
		}

		let html = Element(.div) { Text("x") }
			.behavior(FixtureBehavior(value: "a\"b&c"))
			.markup
			.html
		#expect(html.contains("data-fixture=\"a&quot;b&amp;c\""), "attribute was not escaped: \(html)")
		#expect(!html.contains("data-fixture='"), "attribute used the wrong quoting: \(html)")
	}

	@Test("an escaping behavior value cannot break out of the attribute")
	func behaviorValueCannotBreakOut() {
		struct FixtureAttribute: AttributeRepresentable {
			static let name = "data-fixture"
			static let clientFeature: ClientFeatures = .core
			let value: String
		}
		#expect(FixtureAttribute.clientFeature == .core)

		struct FixtureBehavior: Behavior {
			let value: String
			func attribute() -> FixtureAttribute { FixtureAttribute(value: value) }
		}

		let html = Element(.div) { Text("x") }
			.behavior(FixtureBehavior(value: "\" onmouseover=\"alert(1)"))
			.markup
			.html
		#expect(!html.contains("onmouseover=\"alert(1)\""), "attribute value escaped its quotes: \(html)")
	}

	// MARK: - the dispatch table's structural pins (S3)

	enum EngineSourceError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
				case .missing(let what): return "the engine source is missing \(what)"
			}
		}
	}

	/// the keys one engine source registers: every `BEHAVIORS['data-…']`
	/// assignment it spells. the core partials share one scope and one
	/// `var BEHAVIORS = {};` (in `00-boot-config.js`), while each feature module
	/// carries its own table and flushes it to `host.behavior` — reading the
	/// whole source catches both shapes without assuming the table's position.
	private static func dispatchTableKeys(in asset: String) throws -> Set<String> {
		// two modules (`extensions`, `islands`) register no `BEHAVIORS` keys at
		// all — they publish through the host API — so an empty answer is valid
		// for one source; the union's exact count is the non-vacuity guard.
		Set(asset.matches(of: /BEHAVIORS\['(data-[a-z-]+)'\]/).map { String($0.output.1) })
	}

	/// the body of a top-level `function <name>(…)` in the engine, by brace
	/// counting from its opening brace. quotes are skipped so a `{` or `}` in a
	/// string literal cannot move the depth.
	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw EngineSourceError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw EngineSourceError.missing("the body of `\(name)`")
		}
		var depth = 0
		var quote: Character? = nil
		var index = open
		while index < source.endIndex {
			let character = source[index]
			if let active = quote {
				if character == "\\" {
					index = source.index(after: index)
					if index < source.endIndex { index = source.index(after: index) }
					continue
				}
				if character == active { quote = nil }
			} else if character == "\"" || character == "'" || character == "`" {
				quote = character
			} else if character == "{" {
				depth += 1
			} else if character == "}" {
				depth -= 1
				if depth == 0 { return String(source[source.index(after: open)..<index]) }
			}
			index = source.index(after: index)
		}
		throw EngineSourceError.missing("the closing brace of `\(name)`")
	}

	@Test("islandRender never runs patch hooks (islands are behavior-free)")
	func islandRenderIsBehaviorFree() throws {
		let engine = try Self.read("designer/assets/engine/features/islands.js")
		let body = try Self.functionBody(named: "islandRender", in: engine)
		#expect(!body.contains("runHooks("), "islandRender calls runHooks( — island html must stay behavior-free (plan §19.1)")
		#expect(body.contains("webui_render_region"), "the extracted islandRender body does not look like islandRender — the pin would pass vacuously")
	}

	@Test("the dispatch table's keys are exactly the documented behavior attributes")
	func dispatchTableMatchesDocument() throws {
		let sources = try Self.engineSources()
		// the assembled core partials are the first source; the feature modules
		// follow, each with its own `var BEHAVIORS = {};` table flushed to host.
		guard let coreEntry = sources.first else {
			Issue.record("the engine tree read as no sources")
			return
		}
		let core = try Self.dispatchTableKeys(in: coreEntry.source)
		var ext: Set<String> = []
		for entry in sources.dropFirst() {
			ext.formUnion(try Self.dispatchTableKeys(in: entry.source))
		}
		let keys = core.union(ext)
		#expect(keys.count >= 23, "the dispatch table read as \(keys.count) keys — the gate would pass vacuously")
		// the split is a checked property, not a memory: sixteen core binders in
		// the core partials (the five scroll/reading/disclosure binders,
		// the four client-state bindings, the native-dialog driver, the four
		// S-B08 kernel hooks — key activate, submit on enter, toast expiry and
		// focus on appear — and the two S-B09 kanban-reorder binders —
		// data-reorder and data-drag-source; the state-restore seam retired with
		// `50-state-restore.js`, focus-return and theme-choice live on their
		// own core seams, and `data-dismiss` retired with the WA-11 dismiss
		// stack), eleven interaction consequences across the
		// feature modules (the virtual-list pool and the probe's save/open
		// doors were evicted, clear-on-submit and drop-target are document
		// listeners folded into their binders, the forms/a11yExt shards no
		// longer register submit-on-enter / focus-on-appear now that the core
		// kernel owns them — WA-16 deleted the forms shard, so its three
		// binders, data-drawer-toggle / data-inline-edit / data-autogrow,
		// retired with it — the retired dnd shard no longer registers
		// data-reorder / data-drag-source now that the core owns them, and the
		// anchor shard's four binders — data-anchor, data-overlay-trigger,
		// data-overlay-hover, data-overlay-context — retired with the shard in
		// WA-12; the native css anchor path plus the frozen fallback driver own
		// the anchor placement), and no
		// key registered twice (a duplicate binder is a dead copy of a
		// consequence).
		#expect(core.count == 16, "the core partials read as \(core.count) keys, expected the 16 core consequences")
		#expect(ext.count == 11, "the feature modules read as \(ext.count) keys, expected the 11 interaction consequences")
		#expect(
			core.intersection(ext).isEmpty,
			"a consequence is registered in both the core and a feature module: \(core.intersection(ext).sorted().joined(separator: ", "))"
		)
		let doc = try Self.read("Documentation/BEHAVIOUR.md")
		let documented = Self.attributes(in: doc)
		let undocumented = keys.subtracting(documented).sorted()
		#expect(
			undocumented.isEmpty,
			"the dispatch table reads attributes BEHAVIOUR.md does not name: \(undocumented.joined(separator: ", "))"
		)
		let register = try Self.dispatched()
		#expect(
			keys == register,
			"the dispatch table keys drifted from the module registrations — missing: \((register.subtracting(keys)).sorted().joined(separator: ", ")); extra: \((keys.subtracting(register)).sorted().joined(separator: ", "))"
		)
	}

	// MARK: - the clientFeature requirement (§2.3)

	/// every `.swift` file under `relative`, in name order.
	private static func swiftSources(in relative: String) throws -> [(file: String, source: String)] {
		let root = packageRoot.appendingPathComponent(relative)
		let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
			.filter { $0.hasSuffix(".swift") }
			.sorted()
		return try names.map { name in
			(name, try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8))
		}
	}

	/// the top-level `extension <name>` blocks in `source`, opening line through
	/// the closing brace at column 0.
	private static func extensionBlocks(named name: String, in source: String) -> [String] {
		let lines = source.components(separatedBy: "\n")
		let prefixes = [
			"extension \(name)",
			"public extension \(name)",
			"package extension \(name)",
			"internal extension \(name)",
			"private extension \(name)",
			"fileprivate extension \(name)",
		]
		var blocks: [String] = []
		var index = 0
		while index < lines.count {
			let line = lines[index]
			let isTopLevel = !(line.first?.isWhitespace ?? false) && !line.hasPrefix("//")
			if isTopLevel && line.hasSuffix("{") && prefixes.contains(where: { line.hasPrefix($0) }) {
				var end = index + 1
				while end < lines.count, lines[end] != "}" { end += 1 }
				blocks.append(lines[index...min(end, lines.count - 1)].joined(separator: "\n"))
				index = end + 1
			} else {
				index += 1
			}
		}
		return blocks
	}

	@Test("the clientFeature requirement is declared and has no protocol default")
	func clientFeatureHasNoDefault() throws {
		let behavior = try Self.read("Sources/WebUIWire/Behavior.swift")
		let requirement = "static var clientFeature: ClientFeatures { get }"
		#expect(behavior.contains(requirement), "AttributeRepresentable no longer declares `\(requirement)`")

		// the requirement lives inside the protocol body.
		let lines = behavior.components(separatedBy: "\n")
		let protocolStart = try #require(
			lines.firstIndex(where: { $0.hasPrefix("public protocol AttributeRepresentable") }),
			"Behavior.swift has no `public protocol AttributeRepresentable` declaration"
		)
		var protocolEnd = protocolStart + 1
		while protocolEnd < lines.count, lines[protocolEnd] != "}" { protocolEnd += 1 }
		let protocolBlock = lines[protocolStart...min(protocolEnd, lines.count - 1)].joined(separator: "\n")
		#expect(protocolBlock.contains(requirement), "the requirement is not inside the protocol block")

		// no extension of AttributeRepresentable anywhere in WebUIWire supplies a
		// default: a default of `.core` would compile, harvest as core, and ship a
		// page with no module to run the consequence.
		var extensionsSeen = 0
		for (file, source) in try Self.swiftSources(in: "Sources/WebUIWire") {
			for block in Self.extensionBlocks(named: "AttributeRepresentable", in: source) {
				extensionsSeen += 1
				#expect(
					!block.contains("clientFeature"),
					"\(file) supplies a clientFeature default in an AttributeRepresentable extension"
				)
			}
		}
		#expect(extensionsSeen >= 1, "the extension scan found no AttributeRepresentable extension — it would pass vacuously")

		// a behavior's feature is read off its attribute type, never re-declared.
		let projections = Self.extensionBlocks(named: "Behavior", in: behavior).filter { $0.contains("clientFeature") }
		#expect(projections.count == 1, "expected one Behavior.clientFeature projection, found \(projections.count)")
		#expect(
			projections.first?.contains("Attribute.clientFeature") == true,
			"Behavior.clientFeature does not read Attribute.clientFeature"
		)
	}
}
