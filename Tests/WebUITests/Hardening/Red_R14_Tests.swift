import Foundation
import Testing

// hard red reproducer for `docs-stale-deleted-types`.
//
// at `bb63333` the gate-owned docs and skills still name deleted types and
// event modifiers that have no declaration in `Sources/`:
//
// - `skills/webui-design-system/SKILL.md:458-470` claims a seven-family "event
//   deck" with `14` typed `.on…` modifiers (`.onPointerDown`, `.onDragStart`,
//   `.onDrop`, `.onCopy`, `.onCut`, `.onPaste`, `.onWheel`, `.onScroll`,
//   `.onPlay`, `.onPause`, `.onEnded`, `.onTimeUpdate`, `.onLoadedMetadata`,
//   `.onError`). no typed `on*` modifier exists in `Sources/`; the real door is
//   `.on(_:id:outcome:)` over `HTMLEvent` / `HTMLEvent.custom(_:)`.
// - the docs name deleted or nonexistent types: `AppShell`, `WebUISelect`,
//   `WebUIButton`, `WebUIInput`, `WebUIPasskey` (a module that does not exist;
//   the real one is `WebUIAuth`), plus `WebUIServerAsset`, `EventHandler`,
//   `SSEEvent` which the Wave 4 rewrite retires everywhere.
//
// these tests stay red while the docs name those symbols and turn green once
// the Wave 4 doc/skill rewrite removes every occurrence (the always-on doc
// truth gate of C9 §3.5).

@Suite("HardeningRedR14Tests")
struct HardeningRedR14Tests {

	// MARK: - fixture

	/// the 21 gate-owned documents of C9 §3.2; `Documentation/MIGRATION_NEXT.md`
	/// does not exist at base and is excluded from the banned-symbol scan.
	private static let ownedDocuments: [String] = [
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
	]

	/// retired or deleted doors that must not appear in any gate-owned document
	/// other than `Documentation/MIGRATION_NEXT.md`.
	private static let bannedSymbols: [String] = [
		"AppShell", "WebUISelect", "WebUIButton", "WebUIInput", "WebUIServerAsset", "WebUIPasskey",
		"EventHandler", "SSEEvent",
		"onPointerDown", "onDragStart", "onDrop", "onCopy", "onCut", "onPaste", "onWheel",
		"onScroll", "onPlay", "onPause", "onEnded", "onTimeUpdate", "onLoadedMetadata", "onError",
	]

	private static let nonexistentEventModifiers: [String] = [
		"onPointerDown", "onDragStart", "onDrop", "onCopy", "onCut", "onPaste", "onWheel",
		"onScroll", "onPlay", "onPause", "onEnded", "onTimeUpdate", "onLoadedMetadata", "onError",
	]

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

	// MARK: - the red reproducers

	@Test("no owned document names a deleted type or a nonexistent event modifier")
	func ownedDocsNameNoStaleSymbols() throws {
		var stale: [String] = []
		for path in Self.ownedDocuments {
			let text = try Self.read(path)
			for line in Self.lines(in: text) {
				for token in Self.bannedSymbols {
					let pattern = try Regex("\\b\(token)\\b")
					if line.content.firstMatch(of: pattern) != nil {
						stale.append("\(path):\(line.number) names \(token)")
					}
				}
			}
		}
		#expect(
			stale.isEmpty,
			"owned documents still name deleted/nonexistent symbols:\n\(stale.joined(separator: "\n"))"
		)
	}

	@Test("the design-system skill lists no typed event modifier absent from Sources/")
	func skillListsNoNonexistentTypedEventModifiers() throws {
		let skill = try Self.read("skills/webui-design-system/SKILL.md")
		var listed: [String] = []
		for line in Self.lines(in: skill) {
			for modifier in Self.nonexistentEventModifiers {
				let pattern = try Regex("\\b\(modifier)\\b")
				if line.content.firstMatch(of: pattern) != nil {
					listed.append("skills/webui-design-system/SKILL.md:\(line.number) names \(modifier)")
				}
			}
		}

		// tree proof: none of the 14 has a `func on…(` declaration in `Sources/`.
		var declared: [String] = []
		let sourcesRoot = Self.packageRoot.appendingPathComponent("Sources")
		let enumerator = FileManager.default.enumerator(
			at: sourcesRoot,
			includingPropertiesForKeys: nil
		)
		var swiftFiles: [URL] = []
		while let entry = enumerator?.nextObject() as? URL {
			if entry.pathExtension == "swift" { swiftFiles.append(entry) }
		}
		swiftFiles.sort { $0.path < $1.path }
		for file in swiftFiles {
			let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
			for modifier in Self.nonexistentEventModifiers {
				let pattern = try Regex("func\\s+\(modifier)\\s*\\(")
				if text.firstMatch(of: pattern) != nil {
					declared.append("\(file.path) declares \(modifier)")
				}
			}
		}

		#expect(
			declared.isEmpty,
			"the 14 modifiers are expected to be absent from Sources/:\n\(declared.joined(separator: "\n"))"
		)
		#expect(
			listed.isEmpty,
			"the skill still lists nonexistent typed event modifiers:\n\(listed.joined(separator: "\n"))"
		)
	}
}
