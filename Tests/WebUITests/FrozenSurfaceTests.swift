import Testing
import Foundation

// the frozen surface, generated — the enforcement arm of
// `Documentation/STABILITY.md`. `Documentation/frozen-surface.symbols` is a
// generated list, not hand-maintained: `swift-symbolgraph-extract` (a real
// toolchain tool — `swift package` has no `api` verb, and the external
// `swift-package-tool` binary enumerates top-level declarations only) runs
// over the built product modules and emits member-level symbols — public
// inits, methods, properties, enum cases, typealiases, macros — which are
// canonicalized here into sorted, deduplicated per-module sections.
//
// the gate fails when the committed list and a fresh extraction diverge,
// naming every added and removed symbol, so the list cannot go stale
// silently. moving the surface means regenerating: `FROZEN_SURFACE_EMIT=1
// swift test --filter FrozenSurfaceTests` rewrites the file in place, and the
// regeneration is committed in the same commit as the api change, justified
// there.
//
// the tool is a stated prerequisite: any swift toolchain ships
// `swift-symbolgraph-extract` (this package builds with swiftpm 6.4 / swift
// 6). it is deliberately NOT wired into `swift build` — this repo has no CI,
// and an undeclared build dependency would break a fresh clone.

enum FrozenSurface {
	// the pinned modules: every shipping product's public surface, the leaf a
	// consumer names directly (`WebUIWire`) and the island capability target
	// whose payload type other islands copy. the former split libraries are
	// merged into their product modules (`WebUI`, `WebUIDesignSystem`,
	// `WebUIAuth`, `WebUIServer`), so their surfaces are pinned there.
	static let modules: [String] = [
		// the wire leaf: the foundation-free shared core (`JSONValue`,
		// `htmlEscape`, the attribute model, the http model), the markup DSL
		// (`ViewNode`, `ElementBuilder`, `ClassName`) and the island contract
		// (`Island`/`InteractiveIsland`, `IslandEnvelope`, `IslandWriter`/
		// `IslandReader`, `@IslandPayload`) are one target now — the rawdog
		// payload bridge included — so their surfaces are pinned as one module.
		// an island author names exactly this module.
		"WebUIWire",
		// the 2d canvas leaf (D7): a shipping `.library` product, so its public
		// surface is pinned like every other product's. the geometry and
		// spatial-index types a consumer names live on the wire leaf above, so
		// this section is the sink side — the contexts, the camera, and the two
		// resource ceilings.
		"WebUICanvas",
		// the sync leaf (D10): the crdt engine and the collaborative undo
		// manager, a shipping `.library` product, so its public surface is
		// pinned like every other product's.
		"WebUISync",
		// the island capability target behind `#island-chart`, a `.library`
		// product, so its public surface is pinned like every other product's.
		// its `@IslandPayload` type is the reference payload an island author
		// copies, so the copy is the only consumer that shape will ever have.
		"WebUIChartSpec",
		"WebUI",
		"WebUIDesignSystem",
		"WebUIAuth", "WebUIChart", "WebUIServer",
		// the host product. without this a whole shipping product's public
		// surface is invisible to the pin.
		"WebUIHost",
		// the host-side build library (gzip, generated-source emission, the asset
		// manifest) and the standalone page scaffolds. both are `.library`
		// products a consumer can depend on, so both are pinned.
		"WebUIBuild", "WebUIBlocks",
		// the island runtime and app-bundle leaf: `IslandEntry`, `IslandBundle`,
		// `IslandList`/`IslandMember`, `IslandBundleBuilder`, `BundleRegistry`,
		// `ClientFeature`/`FeatureEvent`, `FeatureChannel`, `DOMApply`. a
		// `.library` product a bundle target depends on, so its public surface is
		// pinned like every other product's. it builds and links on the host
		// (`IslandEntry.run` installs nothing there); the host extraction sees
		// every unconditionally-declared symbol, while the `#if os(WASI)` seams
		// (`IslandEntry.render`/`dispatch`/`bundleRender`/`framePointer`/
		// `inputPointer`/`frameLength` — the six `package` hooks installed through
		// `IslandEntry.run` — plus `decode`/`writeFrame`) are compiled out of a
		// host build and are therefore outside the host pin — see the header note.
		// it used to be omitted on the stale belief that a host build extracted
		// zero symbols; wave C's bundle/feature API moved it in (C6-C nit N1).
		"WebUIClientRuntime",
	]

	static let fileName = "Documentation/frozen-surface.symbols"

	// symbol kinds that represent declared, callable public surface. extension
	// blocks and generic type parameters are structural, not callable; their
	// members are attributed to the extended nominal by the extractor.
	private static let wantedKinds: Set<String> = [
		"swift.enum", "swift.struct", "swift.class", "swift.protocol",
		"swift.typealias", "swift.func", "swift.func.op",
		"swift.enum.case", "swift.init", "swift.method", "swift.type.method",
		"swift.property", "swift.type.property",
		"swift.subscript", "swift.type.subscript",
		"swift.associatedtype", "swift.macro",
	]

	struct Surface {
		var symbols: [String: Set<String>] = [:]
		var total: Int { symbols.values.reduce(0) { $0 + $1.count } }
	}

	// MARK: - tool resolution

	static func packageRoot(from file: String = #filePath) -> URL {
		var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
		while dir.path != "/" {
			if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) {
				return dir
			}
			dir = dir.deletingLastPathComponent()
		}
		return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
	}

	private static func run(_ executable: String, _ arguments: [String]) async throws -> (code: Int32, out: String, err: String) {
		let result = try await runProcess(
			executable: URL(fileURLWithPath: "/usr/bin/env"),
			arguments: [executable] + arguments
		)
		let out = String(data: result.out, encoding: .utf8) ?? ""
		let err = String(data: result.err, encoding: .utf8) ?? ""
		return (result.code, out, err)
	}

	static func extractorPath() async throws -> String {
		// PATH first, xcrun second: the extractor must be the SAME toolchain
		// that built the modules. xcrun answers with Xcode's default
		// toolchain, and a module built by a Swiftly toolchain is rejected by
		// Xcode's extractor ("compiled module was created by a different
		// version of the compiler"). a caller running a non-Xcode toolchain
		// prefixes PATH with it, which is what the error message already says.
		let viaWhich = try await run("which", ["swift-symbolgraph-extract"])
		if viaWhich.code == 0 {
			let path = viaWhich.out.trimmingCharacters(in: .whitespacesAndNewlines)
			if !path.isEmpty { return path }
		}
		let viaXcrun = try await run("xcrun", ["-f", "swift-symbolgraph-extract"])
		if viaXcrun.code == 0, !viaXcrun.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return viaXcrun.out.trimmingCharacters(in: .whitespacesAndNewlines)
		}
		throw FrozenSurfaceError.toolMissing
	}

	static func sdkPath() async throws -> String {
		let result = try await run("xcrun", ["--show-sdk-path"])
		guard result.code == 0 else { throw FrozenSurfaceError.contextUnavailable("xcrun --show-sdk-path failed: \(result.err)") }
		return result.out.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func hostTriple() async throws -> String {
		let result = try await run("swiftc", ["-print-target-info"])
		guard result.code == 0,
			let data = result.out.data(using: .utf8),
			let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let target = json["target"] as? [String: Any],
			let triple = target["triple"] as? String
		else { throw FrozenSurfaceError.contextUnavailable("swiftc -print-target-info failed: \(result.err)") }
		return triple
	}

	// the package's .build is probed at runtime: the module dir and the
	// generated C-module modulemaps move with the scratch path, and the
	// rawdog `CRAW` c-family modules need explicit -fmodule-map-file flags.
	static func buildContext(root: URL) -> (includeDirs: [String], moduleMaps: [String]) {
		var includeDirs: [String] = []
		var moduleMaps: [String] = []
		let buildRoot = root.appendingPathComponent(".build")
		guard let enumerator = FileManager.default.enumerator(
			at: buildRoot,
			includingPropertiesForKeys: [.isDirectoryKey],
			options: [.skipsHiddenFiles]
		) else { return (includeDirs, moduleMaps) }
		var moduleMapDirs: [String] = []
		while let element = enumerator.nextObject() as? URL {
			let last = element.lastPathComponent
			if ["repositories", "artifacts"].contains(last) {
				enumerator.skipDescendants()
				continue
			}
			var isDir: ObjCBool = false
			FileManager.default.fileExists(atPath: element.path, isDirectory: &isDir)
			guard isDir.boolValue else { continue }
			if last == "GeneratedModuleMaps" {
				moduleMapDirs.append(element.path)
			}
			// swift modules live in a directory that contains a WebUI.swiftmodule
			if FileManager.default.fileExists(atPath: element.appendingPathComponent("WebUI.swiftmodule").path) {
				includeDirs.append(element.path)
			}
		}
		// `.build/debug` and `.build/out/Products/Debug` are the canonical ones
		for candidate in ["debug", "out/Products/Debug"] {
			let path = buildRoot.appendingPathComponent(candidate)
			if FileManager.default.fileExists(atPath: path.appendingPathComponent("WebUI.swiftmodule").path) {
				includeDirs.append(path.path)
			}
		}
		// c-family modulemaps come from two places: the build's generated ones
		// (rawdog CRAW, the swift-nio CNIOnes, …) and the ones dependency
		// checkouts ship themselves (swift-atomics `_AtomicsShims`, …).
		for dir in moduleMapDirs + [buildRoot.appendingPathComponent("checkouts").path] {
			guard let walker = FileManager.default.enumerator(
				at: URL(fileURLWithPath: dir),
				includingPropertiesForKeys: [.isDirectoryKey],
				options: []
			) else { continue }
			while let element = walker.nextObject() as? URL {
				if element.pathExtension == "modulemap" {
					moduleMaps.append(element.path)
				}
			}
		}
		includeDirs = Array(Set(includeDirs))
		// dedupe by MODULE NAME, not path: two build directories can carry the
		// same module's map, and passing both makes clang abort with
		// "module X … previously defined here". the canonical generated map is
		// preferred, then any other generated one, then a checkout-shipped map.
		func priority(_ path: String) -> Int {
			if path.contains("/Intermediates.noindex/GeneratedModuleMaps/") { return 0 }
			if path.contains("GeneratedModuleMaps") { return 1 }
			return 2
		}
		var byModule: [String: String] = [:]
		for path in moduleMaps.sorted(by: { priority($0) < priority($1) }) {
			guard let name = Self.moduleName(inModuleMap: path), byModule[name] == nil else { continue }
			byModule[name] = path
		}
		return (includeDirs.sorted(), byModule.values.sorted())
	}

	/// the declared module name of a clang modulemap (`module CRAW [system] {`).
	private static func moduleName(inModuleMap path: String) -> String? {
		guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
		for line in text.split(separator: "\n") {
			let trimmed = line.trimmingCharacters(in: .whitespaces)
			guard trimmed.hasPrefix("module ") else { continue }
			let rest = trimmed.dropFirst("module ".count)
			let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
			return name.isEmpty ? nil : String(name)
		}
		return nil
	}

	// MARK: - extraction

	static func extractModule(_ name: String, extractor: String, sdk: String, triple: String, includeDirs: [String], moduleMaps: [String]) async throws -> Set<String> {
		let workDir = URL(fileURLWithPath: NSTemporaryDirectory())
			.appendingPathComponent("frozen-surface-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		var arguments: [String] = []
		arguments += ["-module-name", name]
		for dir in includeDirs { arguments += ["-I", dir] }
		for map in moduleMaps { arguments += ["-Xcc", "-fmodule-map-file=\(map)"] }
		arguments += ["-sdk", sdk, "-output-dir", workDir.path, "-target", triple, "-minimum-access-level", "public", "-pretty-print"]

		let result = try await run(extractor, arguments)
		guard result.code == 0 else {
			throw FrozenSurfaceError.extractionFailed(name, result.err)
		}

		var symbols = Set<String>()
		let files = (try? FileManager.default.contentsOfDirectory(atPath: workDir.path)) ?? []
		for file in files.sorted() where file.hasSuffix(".symbols.json") {
			// attribute the module's own file plus any re-export (`@`) files
			let isOwn = file == "\(name).symbols.json" || file.hasPrefix("\(name)@")
			guard isOwn, let data = try? Data(contentsOf: workDir.appendingPathComponent(file)) else { continue }
			guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
				let rawSymbols = json["symbols"] as? [[String: Any]]
			else { continue }
			for symbol in rawSymbols {
				guard let kind = (symbol["kind"] as? [String: Any])?["identifier"] as? String,
					wantedKinds.contains(kind),
					let identifier = (symbol["identifier"] as? [String: Any])?["precise"] as? String,
					!identifier.contains("SYNTHESIZED"),
					let pathComponents = symbol["pathComponents"] as? [String],
					!pathComponents.isEmpty
				else { continue }
				symbols.insert(pathComponents.joined(separator: "."))
			}
		}
		return symbols
	}

	static func extractAll(root: URL) async throws -> Surface {
		let extractor = try await extractorPath()
		let sdk = try await sdkPath()
		let triple = try await hostTriple()
		let context = buildContext(root: root)
		guard !context.includeDirs.isEmpty else {
			throw FrozenSurfaceError.contextUnavailable("no .build product modules found (\(root.path)/.build); run `swift build` first")
		}
		var surface = Surface()
		for module in modules {
			surface.symbols[module] = try await extractModule(module, extractor: extractor, sdk: sdk, triple: triple, includeDirs: context.includeDirs, moduleMaps: context.moduleMaps)
		}
		return surface
	}

	// MARK: - the committed list

	static func render(_ surface: Surface) -> String {
		var lines: [String] = []
		lines.append("# generated — do not hand-edit.")
		lines.append("#")
		lines.append("# the frozen surface, emitted by `swift-symbolgraph-extract` (a real toolchain")
		lines.append("# tool — `swift package` has no `api` verb — over the built product modules,")
		lines.append("# canonicalized to member-level symbols: public inits, methods, properties,")
		lines.append("# enum cases, typealiases, macros. compiler-synthesized members are excluded.")
		lines.append("#")
		lines.append("# regenerate (`FROZEN_SURFACE_EMIT=1 swift test --filter FrozenSurfaceTests`")
		lines.append("# rewrites this file in place) and commit alongside the api change that")
		lines.append("# forced it. `Tests/WebUITests/FrozenSurfaceTests.swift` fails when this")
		lines.append("# file and a fresh extraction diverge, naming every added and removed symbol.")
		lines.append("#")
		lines.append("# note: the host extraction omits `#if os(WASI)` public statics — the")
		lines.append("# `IslandEntry` wasm seams (`render`, `dispatch`, `bundleRender`,")
		lines.append("# `framePointer`, `inputPointer`, `frameLength`, `decode`, `writeFrame`).")
		lines.append("# the six hooks are `package` and installed through `IslandEntry.run`; a")
		lines.append("# host build compiles their bodies out, so those WASI-only seams are")
		lines.append("# outside the host pin; they are runtime-installed, never consumer-assigned.")
		lines.append("#")
		lines.append("# re-measured \(remeasuredOn()): \(surface.total) symbols across \(FrozenSurface.modules.count) modules.")
		lines.append("")
		for module in FrozenSurface.modules {
			lines.append("## \(module)")
			lines.append("")
			let symbols = surface.symbols[module] ?? []
			lines.append(contentsOf: symbols.sorted())
			lines.append("")
		}
		return lines.joined(separator: "\n")
	}

	/// today, in UTC, as `yyyy-MM-dd` — the date this file was actually regenerated.
	///
	/// it used to be a hardcoded literal, so the line kept claiming an old measurement
	/// while the symbol count beneath it moved with every api change.
	private static func remeasuredOn() -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "yyyy-MM-dd"
		return formatter.string(from: Date())
	}

	static func parse(_ text: String) -> Surface {
		var surface = Surface()
		var current: String? = nil
		for rawLine in text.components(separatedBy: "\n") {
			let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
			if line.isEmpty { continue }
			if line.hasPrefix("## ") {
				current = String(line.dropFirst(3))
				continue
			}
			if line.hasPrefix("#") { continue }
			if let current {
				surface.symbols[current, default: []].insert(line)
			}
		}
		return surface
	}

	static func committedURL(root: URL) -> URL {
		root.appendingPathComponent(fileName)
	}

	// MARK: - committed-file integrity

	/// the `# re-measured <date>: <N> symbols across <M> modules.` header: the
	/// counts the file claims about the body beneath it.
	struct Header: Equatable {
		var date: String
		var symbolCount: Int
		var moduleCount: Int
	}

	static let headerPrefix = "# re-measured "

	/// the raw `# re-measured` header line, so a failure can name it verbatim.
	static func headerLine(_ text: String) -> String? {
		text.components(separatedBy: "\n")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.first { $0.hasPrefix(headerPrefix) }
	}

	/// parse the `# re-measured <date>: <N> symbols across <M> modules.` header.
	/// returns `nil` when the line is absent or does not carry two integers;
	/// `headerLine(_:)` names the offending line for the failure message.
	static func parseHeader(_ text: String) -> Header? {
		guard let line = headerLine(text) else { return nil }
		let rest = line.dropFirst(headerPrefix.count)
		guard let colon = rest.range(of: ": ") else { return nil }
		let date = String(rest[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
		guard !date.isEmpty else { return nil }
		// "<N> symbols across <M> modules."
		let fields = rest[colon.upperBound...].split(separator: " ").map(String.init)
		guard fields.count == 5, fields[1] == "symbols", fields[2] == "across", fields[4] == "modules.",
			let symbolCount = Int(fields[0]), let moduleCount = Int(fields[3])
		else { return nil }
		return Header(date: date, symbolCount: symbolCount, moduleCount: moduleCount)
	}

	/// duplicate symbol lines in a surface text, keyed by module section, in
	/// file order. `parse` collapses a repeated line in its `Set`; this reads
	/// the raw lines so a duplicate is named instead of silently absorbed.
	///
	/// scoped per module: a name may legitimately live in two modules — four
	/// do today (`Directionality`, `ControlSize`, `PageScope`,
	/// `View.padding(_:_:)`).
	static func duplicates(_ text: String) -> [String: [String]] {
		var seen: [String: Set<String>] = [:]
		var repeated: [String: [String]] = [:]
		var current: String? = nil
		for rawLine in text.components(separatedBy: "\n") {
			let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
			if line.isEmpty { continue }
			if line.hasPrefix("## ") {
				current = String(line.dropFirst(3))
				continue
			}
			if line.hasPrefix("#") { continue }
			guard let current else { continue }
			if !seen[current, default: []].contains(line) {
				seen[current, default: []].insert(line)
			} else if !repeated[current, default: []].contains(line) {
				repeated[current, default: []].append(line)
			}
		}
		return repeated
	}

	/// symbol lines that stand before any `## <module>` section — `parse`
	/// silently drops them, so the integrity check names them instead.
	static func orphans(_ text: String) -> [String] {
		var found: [String] = []
		var inSection = false
		for rawLine in text.components(separatedBy: "\n") {
			let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
			if line.isEmpty { continue }
			if line.hasPrefix("## ") {
				inSection = true
				continue
			}
			if line.hasPrefix("#") { continue }
			if !inSection { found.append(line) }
		}
		return found
	}

	/// the committed list's own integrity, independent of any extraction: no
	/// duplicate symbol lines (which `parse` would collapse in a `Set`), no
	/// symbol lines outside a module section, and a `# re-measured` header
	/// whose symbol and module counts match the body beneath it. empty means
	/// the file is internally sound.
	static func integrityIssues(_ text: String) -> [String] {
		var issues: [String] = []
		for (module, symbols) in duplicates(text).sorted(by: { $0.key < $1.key }) {
			issues.append("duplicate symbol lines in `\(module)` (parse would collapse them): \(symbols.joined(separator: ", "))")
		}
		let stray = orphans(text)
		if !stray.isEmpty {
			issues.append("symbol lines outside any `## <module>` section: \(stray.joined(separator: ", "))")
		}
		guard let header = parseHeader(text) else {
			issues.append("missing or malformed `\(headerPrefix)` header line: \(headerLine(text) ?? "(absent)")")
			return issues
		}
		let line = headerLine(text) ?? ""
		let surface = parse(text)
		if header.symbolCount != surface.total {
			issues.append("stale header count: `\(line)` claims \(header.symbolCount) symbols, the body parses to \(surface.total)")
		}
		if header.moduleCount != modules.count {
			issues.append("stale header count: `\(line)` claims \(header.moduleCount) modules, the pin lists \(modules.count)")
		}
		return issues
	}
}

enum FrozenSurfaceError: Error, CustomStringConvertible {
	case toolMissing
	case contextUnavailable(String)
	case extractionFailed(String, String)

	var description: String {
		switch self {
		case .toolMissing:
			return "swift-symbolgraph-extract not found (via xcrun or PATH). it ships with every swift toolchain — install one (this package builds with swiftpm 6.4 / swift 6), or point PATH/DEVELOPER_DIR at it."
		case .contextUnavailable(let message):
			return message
		case .extractionFailed(let module, let stderr):
			return "swift-symbolgraph-extract failed for \(module): \(stderr)"
		}
	}
}

@Suite struct FrozenSurfaceTests {
	// the frozen surface is generated, not hand-maintained: this fails when
	// the committed list and a fresh toolchain extraction diverge, naming the
	// added and removed symbols. to move the surface, run with
	// `FROZEN_SURFACE_EMIT=1` and commit the rewritten file with the change.
	//
	// before anything is extracted the committed file is audited against
	// itself: a duplicate symbol line (which `parse` would collapse in a `Set`)
	// and a stale `# re-measured` header count (which would claim a total the
	// body no longer holds) both fail loudly, naming the module, the symbols
	// and the header line.
	@Test func frozenSurfaceIsGeneratedAndComplete() async throws {
		let root = FrozenSurface.packageRoot()

		if ProcessInfo.processInfo.environment["FROZEN_SURFACE_EMIT"] == "1" {
			let live = try await FrozenSurface.extractAll(root: root)
			let text = FrozenSurface.render(live)
			try text.write(to: FrozenSurface.committedURL(root: root), atomically: true, encoding: .utf8)
			return
		}

		let committedText: String
		do {
			committedText = try String(contentsOf: FrozenSurface.committedURL(root: root), encoding: .utf8)
		} catch {
			Issue.record(Comment(rawValue: "missing \(FrozenSurface.fileName) — run `FROZEN_SURFACE_EMIT=1 swift test --filter FrozenSurfaceTests` to generate it"))
			return
		}
		for issue in FrozenSurface.integrityIssues(committedText) {
			Issue.record(Comment(rawValue: issue))
		}

		let live = try await FrozenSurface.extractAll(root: root)
		let committed = FrozenSurface.parse(committedText)

		var added: [String] = []
		var removed: [String] = []
		for module in FrozenSurface.modules {
			let liveSet = live.symbols[module] ?? []
			let committedSet = committed.symbols[module] ?? []
			for symbol in liveSet.subtracting(committedSet).sorted() {
				added.append("\(module).\(symbol)")
			}
			for symbol in committedSet.subtracting(liveSet).sorted() {
				removed.append("\(module).\(symbol)")
			}
		}

		if !added.isEmpty || !removed.isEmpty {
			var message = "frozen surface drifted (\(added.count) added, \(removed.count) removed). regenerate with `FROZEN_SURFACE_EMIT=1 swift test --filter FrozenSurfaceTests` and commit with the change:\n"
			for symbol in added.prefix(60) { message += "  + \(symbol)\n" }
			for symbol in removed.prefix(60) { message += "  - \(symbol)\n" }
			if added.count > 60 || removed.count > 60 {
				message += "  …"
			}
			Issue.record(Comment(rawValue: message))
		}
	}

	// the integrity checkers are pure over text, so their non-vacuity is pinned
	// here instead of by perturbing the committed file: a sound body passes, a
	// repeated symbol line is named with its module, a header whose counts
	// disagree with the body fails naming the line, and a symbol line outside
	// any section is caught rather than dropped.
	@Test func frozenSurfaceIntegrityCheckersAreNotVacuous() throws {
		let pinnedModules = FrozenSurface.modules.count
		let clean = [
			"# generated — do not hand-edit.",
			"# re-measured 2026-12-29: 3 symbols across \(pinnedModules) modules.",
			"",
			"## WebUI",
			"",
			"Alpha",
			"Beta",
			"Gamma",
			"",
		].joined(separator: "\n")
		#expect(FrozenSurface.integrityIssues(clean).isEmpty)

		let duplicated = clean.replacingOccurrences(of: "Beta\n", with: "Beta\nBeta\n")
		let duplicateIssues = FrozenSurface.integrityIssues(duplicated)
		#expect(duplicateIssues.contains { $0.contains("duplicate symbol lines in `WebUI`") && $0.contains("Beta") })

		let staleSymbols = clean.replacingOccurrences(of: "-29: 3 symbols", with: "-29: 4 symbols")
		#expect(FrozenSurface.integrityIssues(staleSymbols).contains { $0.contains("claims 4 symbols") && $0.contains("parses to 3") })

		let staleModules = clean.replacingOccurrences(of: "across \(pinnedModules) modules", with: "across \(pinnedModules + 1) modules")
		let moduleIssues = FrozenSurface.integrityIssues(staleModules)
		#expect(moduleIssues.contains { $0.contains("claims \(pinnedModules + 1) modules") })
		#expect(moduleIssues.contains { $0.contains("3 symbols across \(pinnedModules + 1) modules") })

		let malformed = clean.replacingOccurrences(of: "-29: 3 symbols", with: "-29: three symbols")
		#expect(FrozenSurface.integrityIssues(malformed).contains { $0.contains("malformed") && $0.contains("three symbols") })

		let orphaned = clean.replacingOccurrences(of: "## WebUI\n", with: "")
		#expect(FrozenSurface.integrityIssues(orphaned).contains { $0.contains("outside any") && $0.contains("Alpha") })
	}
}
