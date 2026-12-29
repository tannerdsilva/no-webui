import Testing
import Foundation

// the promised surface — the semver promise, machine-checked.
//
// `Documentation/STABILITY.md` splits two lists that both wear the word
// "frozen": the *record* (`Documentation/frozen-surface.symbols`, a census of
// every public symbol of the thirteen pinned modules, enforced by
// `FrozenSurfaceTests`) and the *promise* (the exercised subset a release is
// bound to — the bullets under "the frozen surface is:" plus the components a
// shipped page renders). `Documentation/promised-surface.txt` names the
// promise as bare top-level public type symbols, one per line.
//
// this suite proves the promise is a verified subset of the record: every
// promised name is a symbol line of at least one pinned module, every pinned
// module is covered by at least one promised name, and each name resolves to
// exactly one module so the coverage claim cannot be satisfied by accident.

@Suite struct PromisedSurfaceTests {
	static let fileName = "Documentation/promised-surface.txt"

	static var packageRoot: URL { FrozenSurface.packageRoot() }

	/// the manifest entries: one bare symbol per line, `#` comments and blank
	/// lines skipped, trimmed, in file order. duplicates are NOT collapsed —
	/// `promisedSurfaceEntriesAreUnique` reports them.
	static func entries(_ text: String) -> [String] {
		text.components(separatedBy: "\n").compactMap { rawLine in
			let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
			if line.isEmpty || line.hasPrefix("#") { return nil }
			return line
		}
	}

	/// the entries that are not a symbol line of any pinned module's record.
	static func missingEntries(_ entries: [String], in surface: FrozenSurface.Surface) -> [String] {
		entries.filter { entry in
			!surface.symbols.values.contains { $0.contains(entry) }
		}
	}

	/// the pinned modules whose own symbol set holds no manifest entry.
	static func uncoveredModules(_ entries: [String], in surface: FrozenSurface.Surface) -> [String] {
		FrozenSurface.modules.filter { module in
			let symbols = surface.symbols[module] ?? []
			return !entries.contains { symbols.contains($0) }
		}
	}

	/// the entries that resolve to other than exactly one pinned module: a bare
	/// name in two modules would make its section's coverage ambiguous.
	static func ambiguousEntries(_ entries: [String], in surface: FrozenSurface.Surface) -> [String] {
		entries.compactMap { entry in
			let hits = FrozenSurface.modules.filter { (surface.symbols[$0] ?? []).contains(entry) }
			return hits.count == 1 ? nil : "\(entry) (\(hits.isEmpty ? "none" : hits.joined(separator: "/")))"
		}
	}

	static func load() throws -> (entries: [String], surface: FrozenSurface.Surface) {
		let root = Self.packageRoot
		let promisedText = try String(contentsOf: root.appendingPathComponent(Self.fileName), encoding: .utf8)
		let surfaceText = try String(contentsOf: FrozenSurface.committedURL(root: root), encoding: .utf8)
		return (entries(promisedText), FrozenSurface.parse(surfaceText))
	}

	@Test func promisedSurfaceIsANonEmptyVerifiedSubsetOfTheFrozenRecord() throws {
		let loaded = try Self.load()
		let entries = loaded.entries
		let surface = loaded.surface
		#expect(!entries.isEmpty, "\(Self.fileName) names no symbols")

		let missing = Self.missingEntries(entries, in: surface)
		if !missing.isEmpty {
			Issue.record(Comment(rawValue: "promised surface names \(missing.count) symbol(s) absent from \(FrozenSurface.fileName): \(missing.joined(separator: ", "))"))
		}

		let ambiguous = Self.ambiguousEntries(entries, in: surface)
		if !ambiguous.isEmpty {
			Issue.record(Comment(rawValue: "promised surface names \(ambiguous.count) entry(ies) not resolving to exactly one pinned module: \(ambiguous.joined(separator: ", "))"))
		}
	}

	@Test func promisedSurfaceCoversEveryPinnedModule() throws {
		let loaded = try Self.load()
		#expect(!loaded.entries.isEmpty, "\(Self.fileName) names no symbols")
		#expect(loaded.surface.symbols.count == FrozenSurface.modules.count, "\(FrozenSurface.fileName) does not parse to all \(FrozenSurface.modules.count) pinned module sections")

		let uncovered = Self.uncoveredModules(loaded.entries, in: loaded.surface)
		if !uncovered.isEmpty {
			Issue.record(Comment(rawValue: "promised surface has no entry in \(uncovered.count) pinned module(s): \(uncovered.joined(separator: ", "))"))
		}
	}

	@Test func promisedSurfaceEntriesAreUnique() throws {
		let root = Self.packageRoot
		let entries = Self.entries(try String(contentsOf: root.appendingPathComponent(Self.fileName), encoding: .utf8))
		var seen = Set<String>()
		var repeated: [String] = []
		for entry in entries where !seen.insert(entry).inserted {
			repeated.append(entry)
		}
		if !repeated.isEmpty {
			Issue.record(Comment(rawValue: "duplicate promised-surface entries: \(repeated.joined(separator: ", "))"))
		}
	}

	// the subset and coverage checkers are pure over the parsed record, so the
	// gate's non-vacuity is pinned here over synthetic text: a sound pair
	// passes, an unfrozen name is reported, and a module with no entry is
	// named. (no perturbed manifest is ever committed.)
	@Test func promisedSurfaceCheckersAreNotVacuous() {
		let surface = FrozenSurface.Surface(symbols: [
			"WebUIWire": ["JSONValue", "Tag"],
			"WebUI": ["HTMLDocument"],
		])
		let sound = ["JSONValue", "Tag", "HTMLDocument"]
		#expect(Self.missingEntries(sound, in: surface).isEmpty)
		#expect(Self.ambiguousEntries(sound, in: surface).isEmpty)

		#expect(Self.missingEntries(sound + ["NotAFrozenSymbol"], in: surface) == ["NotAFrozenSymbol"])

		let uncovered = Self.uncoveredModules(sound, in: surface)
		#expect(uncovered == FrozenSurface.modules.filter { $0 != "WebUIWire" && $0 != "WebUI" })
		#expect(Self.uncoveredModules(["JSONValue"], in: surface).contains("WebUI"))

		let ambiguousSurface = FrozenSurface.Surface(symbols: [
			"WebUIWire": ["ControlSize"],
			"WebUIDesignSystem": ["ControlSize"],
		])
		#expect(Self.ambiguousEntries(["ControlSize"], in: ambiguousSurface) == ["ControlSize (WebUIWire/WebUIDesignSystem)"])
	}
}
