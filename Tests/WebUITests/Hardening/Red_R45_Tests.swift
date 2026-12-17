import Foundation
import Testing

// hard red reproducer for `fragment-op-isolation`.
//
// mega plan invariant 2 (per-op patch isolation & wrapper-id post-condition)
// requires three guarantees from the fragment patcher at `bb63333`
// (`designer/assets/webui-engine.js`):
//
// - `applyFragments` runs each fragment op inside its own `try/catch`, so one
//   throwing op (a bad `setProp`, a sanitizer failure) cannot abort the rest
//   of the batch;
// - `saveInputState` / `restoreInputStateIn` skip `input[type=file]` and guard
//   the value assignment in `try/catch`, so restoring a file input cannot
//   throw and abort the remaining state restore;
// - `afterPatchHooks` ALWAYS run, even when an op throws or nothing changed;
//   at base they sit behind `if (changed.length || removedAny)` after the
//   unguarded op loop, so a throw skips them entirely.
//
// the wave 2 slice splits the engine into `designer/assets/engine/core/*.js`
// and moves these fixes into `40-fragment-patcher.js` and
// `50-state-restore.js`; these pins read whichever source layout is present
// and turn green there.

@Suite("HardeningRedR45Tests")
struct HardeningRedR45Tests {

	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	/// the core engine sources: the split `engine/core/*.js` once it exists,
	/// otherwise the flat `webui-engine.js`.
	private static func coreSources() throws -> [(name: String, source: String)] {
		let coreDirectory = packageRoot
			.appendingPathComponent("designer/assets/engine/core")
		if FileManager.default.fileExists(atPath: coreDirectory.path) {
			let files = try FileManager.default
				.contentsOfDirectory(at: coreDirectory, includingPropertiesForKeys: nil)
				.filter { $0.pathExtension == "js" }
				.sorted { $0.lastPathComponent < $1.lastPathComponent }
			if !files.isEmpty {
				return try files.map {
					(name: $0.lastPathComponent, source: try String(contentsOf: $0, encoding: .utf8))
				}
			}
		}
		return [("webui-engine.js", try read("designer/assets/webui-engine.js"))]
	}

	private static func combinedCoreSource() throws -> String {
		try coreSources().map(\.source).joined(separator: "\n")
	}

	/// the body of a top-level `function <name>(…)`, by brace counting. quotes
	/// are skipped so a brace inside a string literal cannot move the depth.
	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw PinError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw PinError.missing("the body of `\(name)`")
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
		throw PinError.missing("the closing brace of `\(name)`")
	}

	/// the header text of the innermost block that encloses `index` — e.g.
	/// `if (changed.length || removedAny) ` or `finally `. walks backwards from
	/// `index`: a `}` opens a skipped block (depth + 1), its matching `{`
	/// closes it (depth - 1), and the first `{` seen at depth 0 is the
	/// enclosing block.
	private static func enclosingBlockHeader(before index: String.Index, in source: String) -> String? {
		var depth = 0
		var cursor = index
		while cursor > source.startIndex {
			cursor = source.index(before: cursor)
			let character = source[cursor]
			if character == "}" {
				depth += 1
			} else if character == "{" {
				if depth == 0 {
					var headIndex = cursor
					var reversed = ""
					while headIndex > source.startIndex {
						let previous = source.index(before: headIndex)
						let c = source[previous]
						if c == "\n" || c == ";" || c == "{" || c == "}" { break }
						reversed.append(c)
						headIndex = previous
					}
					return String(reversed.reversed())
				}
				depth -= 1
			}
		}
		return nil
	}

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
				case .missing(let what): return "the source is missing \(what)"
			}
		}
	}

	@Test("applyFragments isolates each fragment op in its own try/catch")
	func applyFragmentsIsolatesEachOp() throws {
		let combined = try Self.combinedCoreSource()
		let body = try Self.functionBody(named: "applyFragments", in: combined)

		guard let switchRange = body.range(of: "switch (op)") else {
			throw Self.PinError.missing("the op `switch (op)` in applyFragments")
		}

		let beforeSwitch = body[..<switchRange.lowerBound]
		guard let loopRange = beforeSwitch.range(of: "for (", options: .backwards) else {
			throw Self.PinError.missing("the fragments loop in applyFragments")
		}
		let loopHead = beforeSwitch[loopRange.lowerBound...]
		#expect(
			loopHead.contains("try"),
			"applyFragments opens no `try` before the op `switch (op)` — the per-op dispatch is unguarded, so one throwing op aborts the rest of the batch"
		)

		let afterSwitch = body[switchRange.upperBound...]
		guard let nodeRange = afterSwitch.range(of: "if (node)") else {
			throw Self.PinError.missing("the `if (node)` bookkeeping after the op switch in applyFragments")
		}
		let dispatchTail = afterSwitch[..<nodeRange.lowerBound]
		#expect(
			dispatchTail.contains("catch"),
			"the op switch in applyFragments has no enclosing `catch` before the `if (node)` bookkeeping — a throwing op escapes the loop and skips the remaining fragments"
		)
	}

	@Test("input state save and restore skip file inputs and guard value assignment")
	func fileInputRestoreIsGuarded() throws {
		let combined = try Self.combinedCoreSource()
		let saveBody = try Self.functionBody(named: "saveInputState", in: combined)
		let restoreBody = try Self.functionBody(named: "restoreInputStateIn", in: combined)

		let fileType = /type\s*={2,3}\s*['"]file['"]/
		#expect(
			saveBody.firstMatch(of: fileType) != nil,
			"saveInputState does not skip `input[type=file]` — a file input's value is captured for restore"
		)
		#expect(
			restoreBody.firstMatch(of: fileType) != nil,
			"restoreInputStateIn does not skip `input[type=file]` — assigning a saved value back to a file input is not allowed and throws"
		)

		let guardedAssign = /(?s)try\s*\{.*?\.value\s*=\s*saved\.value/
		#expect(
			restoreBody.firstMatch(of: guardedAssign) != nil,
			"restoreInputStateIn assigns `el.value = saved.value` outside a `try/catch` — one throwing assignment aborts the remaining input, contenteditable, scroll, focus, and details restore"
		)
	}

	@Test("afterPatchHooks are not gated on changed state and run on throw")
	func afterPatchHooksAlwaysRun() throws {
		let combined = try Self.combinedCoreSource()
		let body = try Self.functionBody(named: "applyFragments", in: combined)

		guard let hookRange = body.range(of: "runHooks(afterPatchHooks") else {
			throw Self.PinError.missing("the `runHooks(afterPatchHooks, …)` call in applyFragments")
		}
		let header = Self.enclosingBlockHeader(before: hookRange.lowerBound, in: body) ?? ""
		let gated = header.contains("changed.length") && header.contains("removedAny")
		#expect(
			!gated,
			"`runHooks(afterPatchHooks, …)` is gated behind `if (changed.length || removedAny)` (header: `\(header)`) — a throwing or no-op batch skips every after-patch hook"
		)
	}
}
