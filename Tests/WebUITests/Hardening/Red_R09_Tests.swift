import Testing
import Foundation

// hardening red R09 — a11y-keyboard-runtime
//
// at bb63333 the keymap runtime fires inside editable targets:
//
// - `keymapMatch` (`designer/assets/webui-engine.js:440-475`) returns null only for an
//   empty table, an ime composition, a defaultPrevented event, or a target inside
//   `[data-webui-island]`. it never looks at the focused target's editability, so a
//   chord pressed inside an `input`, `textarea`, `select` or `[contenteditable]` host
//   still matches; `handleEvent` then calls `preventDefault()` and sends the `keymap`
//   frame (`:478-486`). typing the chord's key into a field fires the shortcut and
//   swallows the keystroke.
// - `KeyBinding` (`Sources/WebUIWire/Keymap.swift`) carries no `ignoresEditable` opt-in
//   and `Keymap.match` takes no editability flag, so the swift half cannot decline in an
//   editable either.
//
// the engine check extracts the matcher body and pins the editable guard the ratified
// contract names (`contracts/C2-ratified.md` §2.12 / I4: INPUT / TEXTAREA / SELECT /
// [contenteditable] skipped unless `binding.ignoresEditable === true`). the swift pin
// reads `Keymap.swift` as text because `ignoresEditable` cannot be named at base
// without a compile error. both go green when W1-I08 lands the swift door and W2-I06
// the engine mirror (whichever module the matcher lands in after the split).

@Suite("HardeningRedR09Tests")
struct HardeningRedR09Tests {

	// MARK: - source helpers

	// the shipped engine sources: the modular `designer/assets/engine/**` tree
	// (core partials + feature fragments) when it exists, else the flat legacy
	// `webui-engine.js`. the flat files are the frozen baseline the feature
	// census still compares against until W3-C2-SERVE deletes them; they are
	// never served and cannot be the reference for what the engine does.
	private static func engineSources() -> [(path: String, text: String)] {
		let root = FrozenSurface.packageRoot().appendingPathComponent("designer/assets")
		let modular = root.appendingPathComponent("engine")
		var found: [(path: String, text: String)] = []
		if let enumerator = FileManager.default.enumerator(at: modular, includingPropertiesForKeys: nil) {
			for case let url as URL in enumerator where url.pathExtension == "js" {
				if let text = try? String(contentsOf: url, encoding: .utf8) {
					found.append((url.path, text))
				}
			}
		}
		if found.isEmpty {
			let flat = root.appendingPathComponent("webui-kernel.js")
			if let text = try? String(contentsOf: flat, encoding: .utf8) {
				found.append((flat.path, text))
			}
		}
		return found.sorted { $0.path < $1.path }
	}

	// the text between the opening and closing brace of `function <name>(...)`,
	// skipping string literals so a brace inside a quoted selector cannot unbalance it.
	private static func functionBody(named name: String, in source: String) -> String? {
		guard let start = source.range(of: "function \(name)(") else { return nil }
		guard let open = source[start.upperBound...].firstIndex(of: "{") else { return nil }
		let chars = Array(source[open...])
		var depth = 0
		var quote: Character?
		var index = 0
		while index < chars.count {
			let ch = chars[index]
			if let active = quote {
				if ch == "\\" {
					index += 1
				} else if ch == active {
					quote = nil
				}
			} else if ch == "'" || ch == "\"" || ch == "`" {
				quote = ch
			} else if ch == "{" {
				depth += 1
			} else if ch == "}" {
				depth -= 1
				if depth == 0 {
					return String(chars[0..<index])
				}
			}
			index += 1
		}
		return nil
	}

	private static func source(_ relativePath: String) -> String? {
		let url = FrozenSurface.packageRoot().appendingPathComponent(relativePath)
		return try? String(contentsOf: url, encoding: .utf8)
	}

	// MARK: - checks

	// the matcher must decline when the event target is an editable control unless the
	// matched binding opts in with `ignoresEditable === true` (C2-ratified §2.12).
	@Test("the engine keymap matcher declines an editable target")
	func engineKeymapDeclinesEditableTargets() {
		let candidates = Self.engineSources().compactMap { entry -> (path: String, body: String)? in
			guard let body = Self.functionBody(named: "keymapMatch", in: entry.text) else { return nil }
			return (entry.path, body)
		}
		guard !candidates.isEmpty else {
			Issue.record("no designer/assets/**/*.js defines keymapMatch; the matcher moved with no successor to pin")
			return
		}
		for candidate in candidates {
			let lowered = candidate.body.lowercased()
			let signals = ["input", "textarea", "select", "contenteditable"]
			let missing = signals.filter { !lowered.contains($0) }
			#expect(
				missing.isEmpty,
				"keymapMatch in \(candidate.path) never tests the event target for editability (missing \(missing)); a chord typed into a field still matches, preventDefault runs and the keymap frame fires"
			)
			#expect(
				lowered.contains("ignoreseditable"),
				"keymapMatch in \(candidate.path) ignores no editable opt-in; a binding that must fire inside an editable has no door (`ignoresEditable === true`)"
			)
		}
	}

	// the swift half of the same contract: `KeyBinding` has no `ignoresEditable` field
	// and `Keymap.match` takes no editability flag. read as text because the field does
	// not exist at base and naming it in a call would be a compile error.
	@Test("KeyBinding carries ignoresEditable and Keymap.match takes editable")
	func swiftKeymapCarriesEditableDoor() {
		guard let keymap = Self.source("Sources/WebUIWire/Keymap.swift") else {
			Issue.record("could not read Sources/WebUIWire/Keymap.swift")
			return
		}
		let carriesField = keymap.contains("ignoresEditable")
		let carriesParameter = keymap.contains("editable: Bool")
		#expect(
			carriesField,
			"KeyBinding carries no ignoresEditable field; every binding fires inside an editable target with no way to decline"
		)
		#expect(
			carriesParameter,
			"Keymap.match takes no editable parameter; the host-side matcher cannot skip a binding while an editable target is focused"
		)
	}
}
