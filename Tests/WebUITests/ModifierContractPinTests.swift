import Foundation
import Testing

// the modifier contract has one path, pinned structurally.
//
// `ModifierDecorateTests` proves the two doors agree for every modifier that
// exists today — a behavioural test of the current set. this suite pins the set
// itself. a modifier added later cannot inherit a string round-trip implicitly,
// because the two places that turn generic content into a string are named
// here, and a third one fails this suite instead of quietly landing on the slow
// path the old default `decorate` used to select for it.
//
// the scan is scoped by path, not by a name found in any file. the earlier form
// searched the whole tree for the exact text `content.markup.html`, which is a
// spelling, not a shape: renaming the parameter — `content` to `thing`, or
// `html` to `bytes` — moved the round-trip out of the scan without changing the
// behaviour it was supposed to catch. a modifier file that materialises markup
// at all now fails, whatever the local is called; the same line in a file that
// is not a modifier file is out of scope, because the pin is about what a
// modifier does, not a blanket ban on `.markup` (the server, the example pages
// and the showcase legitimately render documents to strings).
//
// this is a source scan, and a source scan is a weak gate: it cannot prove a new
// modifier is correct, only that the list of round-trips did not grow without
// someone editing this file on purpose. that is exactly the shape of the
// mistake it guards — the previous default made the round-trip invisible, so
// nothing in the tree recorded how many modifiers were paying for it.

@Suite("the modifier contract has one path (source pin)")
struct ModifierContractPinTests {
	enum PinError: Error {
		/// the scan found no sources, or a source it could not read. a pin test
		/// that skips when it cannot see the tree is a pin test that cannot fail.
		case unreadable(String)
	}

	/// one scanned file: its package-relative path and its raw text.
	struct SourceFile: Sendable {
		let path: String
		let text: String
	}

	/// the files the pin is scoped to, by path. measured, not asserted: the
	/// scope rule is "a file under `Sources/WebUI/` that declares a
	/// `ViewModifier` conformance, or one whose name carries the modifier
	/// vocabulary". the equality below is what makes a *new* modifier file a
	/// deliberate edit to this list instead of a silent expansion of the scope.
	static let modifierScope = [
		"Sources/WebUI/ConcreteModifiers.swift",
		"Sources/WebUI/Icon.swift",
		"Sources/WebUI/Modifiers+Controls.swift",
		"Sources/WebUI/Modifiers+Events.swift",
		"Sources/WebUI/Modifiers.swift",
	]

	/// every Swift file under `Sources/`, as (package-relative path, text).
	static func sources() throws -> [SourceFile] {
		let root = packageRootURL().appendingPathComponent("Sources")
		guard let walker = FileManager.default.enumerator(atPath: root.path) else {
			throw PinError.unreadable(root.path)
		}
		var files: [SourceFile] = []
		for case let relative as String in walker where relative.hasSuffix(".swift") {
			let url = root.appendingPathComponent(relative)
			guard let text = try? String(contentsOf: url, encoding: .utf8) else {
				throw PinError.unreadable(url.path)
			}
			files.append(SourceFile(path: "Sources/" + relative, text: text))
		}
		guard !files.isEmpty else { throw PinError.unreadable(root.path) }
		return files.sorted { $0.path < $1.path }
	}

	/// the modifier files in `files`, selected by path and declaration — never
	/// by whether some line happens to name the thing being guarded.
	static func modifierFiles(in files: [SourceFile]) -> [SourceFile] {
		files.filter { file in
			guard file.path.hasPrefix("Sources/WebUI/") else { return false }
			if file.path.hasSuffix("Modifiers.swift") { return true }
			// the split files of the same vocabulary: `Modifiers+…swift`.
			if file.path.hasPrefix("Sources/WebUI/Modifiers+") { return true }
			return file.text.contains(": ViewModifier") || file.text.contains(", ViewModifier")
		}
	}

	/// every line in `files` that turns a view into a string through the markup
	/// door, as `path:line: text`.
	///
	/// the door is `.markup`, not a variable name: `content.markup.html` was a
	/// spelling a rename walked past, so the pin keys on the member access every
	/// round-trip has to go through. `render(into:)` is deliberately not flagged
	/// — writing into the buffer the caller supplied is the path every modifier
	/// is supposed to take.
	static func markupRoundTrips(in files: [SourceFile]) -> [String] {
		files.flatMap { file in
			file.text.components(separatedBy: "\n").enumerated().compactMap { index, line in
				guard line.contains(".markup") else { return nil }
				return "\(file.path):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))"
			}
		}
	}

	/// the local-buffer allocations in `files`, in file order.
	///
	/// a modifier that re-renders its content has to allocate somewhere to put
	/// the bytes; `= HTMLBuffer()` is the type, not the local. the icon size
	/// modifier's retarget is the one site that needs it, and the derived
	/// `apply(to:)` door's own buffer is the other.
	static func scratchBuffers(in files: [SourceFile]) -> [(path: String, line: Int)] {
		files.flatMap { file in
			file.text.components(separatedBy: "\n").enumerated().compactMap { index, line in
				line.contains("= HTMLBuffer()") ? (file.path, index + 1) : nil
			}
		}
	}

	@Test("apply(to:) is declared once, as the derived door")
	func applyIsDerivedOnly() throws {
		let declarations = try Self.sources()
			.filter { $0.text.contains("func apply(to") }
			.map(\.path)
		// a second declaration is a conformer that kept the 1.x requirement. the
		// derived door is the only legitimate one: it runs `decorate`, so both
		// doors are one behaviour.
		#expect(declarations == ["Sources/WebUI/ConcreteModifiers.swift"])
	}

	@Test("the ViewModifier protocol requires decorate and nothing else")
	func protocolRequiresOnlyDecorate() throws {
		let files = try Self.sources()
		let file = try #require(files.first { $0.path == "Sources/WebUIWire/View.swift" })
		let body = try #require(Self.protocolBody(named: "ViewModifier", in: file.text))
		#expect(body.contains("func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer)"))
		#expect(!body.contains("func apply("))

		// one requirement, counted off the declaration lines rather than asserted
		// in a comment: a second `func` in this body is a second thing every
		// modifier must implement.
		let requirements = body.split(separator: "\n").filter { line in
			let trimmed = line.trimmingCharacters(in: .whitespaces)
			return trimmed.hasPrefix("func ") || trimmed.hasPrefix("public func ")
		}
		#expect(requirements.count == 1)
	}

	@Test("the pin's scope is exactly the modifier files")
	func scopeIsTheModifierFiles() throws {
		let discovered = Self.modifierFiles(in: try Self.sources()).map(\.path)
		// a new modifier file must be added here on purpose: the scan below is
		// only as wide as this list, so an unlisted modifier is an unscanned one.
		#expect(discovered == Self.modifierScope)
	}

	@Test("no modifier file materialises its content as markup")
	func noModifierMaterialisesItsContent() throws {
		let modifiers = Self.modifierFiles(in: try Self.sources())
		#expect(!modifiers.isEmpty, "the pin scanned no modifier files — it would pass vacuously")
		let roundTrips = Self.markupRoundTrips(in: modifiers)
		#expect(roundTrips.isEmpty, """
			a modifier file renders its content to a string through `.markup`, which is the \
			slow path the buffered door exists to replace:
			\(roundTrips.joined(separator: "\n"))
			""")
	}

	@Test("only the icon size modifier allocates a scratch buffer")
	func onlyIconRewritesRenderedBytes() throws {
		let buffers = Self.scratchBuffers(in: Self.modifierFiles(in: try Self.sources()))
		// `ConcreteModifiers.apply(to:)` owns the derived string door's buffer;
		// `IconSizeModifier` owns the retarget's. a third buffer is a modifier
		// that re-renders content it should have decorated in place.
		#expect(buffers.map(\.path) == [
			"Sources/WebUI/ConcreteModifiers.swift",
			"Sources/WebUI/Icon.swift",
		])
		#expect(buffers.count == 2)
	}

	@Test("the round-trip scan fails a modifier file and ignores the same line elsewhere")
	func roundTripScanDiscriminates() {
		// a violating line, spelled with a renamed local: the old pin looked for
		// the exact text `content.markup.html`, so this line was invisible to it.
		let violation = "let renamed = thing.markup.html"
		#expect(!violation.contains("content.markup.html"), "the probe must use a spelling the old pin could not see")

		// the name branch of the scope: a `…Modifiers.swift` file.
		let byName = Self.modifierFiles(in: [
			SourceFile(path: "Sources/WebUI/ConcreteModifiers.swift", text: violation),
		])
		#expect(Self.markupRoundTrips(in: byName).count == 1)

		// the declaration branch of the scope: a file that only declares.
		let byDeclaration = Self.modifierFiles(in: [
			SourceFile(path: "Sources/WebUI/Probe.swift", text: "struct Probe: ViewModifier { " + violation + " }"),
		])
		#expect(Self.markupRoundTrips(in: byDeclaration).count == 1)

		// and the same line in a file that is neither: out of scope by design.
		let inHelper = Self.modifierFiles(in: [
			SourceFile(path: "Sources/WebUI/Utilities.swift", text: violation),
		])
		#expect(Self.markupRoundTrips(in: inHelper).isEmpty)
	}

	/// the text between `protocol <name>` and its closing brace, brace-counted so
	/// an unrelated `}` inside the body cannot truncate it early.
	static func protocolBody(named name: String, in text: String) -> String? {
		guard let start = text.range(of: "protocol \(name)") else { return nil }
		var depth = 0
		var began = false
		var end = start.upperBound
		for index in text[start.upperBound...].indices {
			switch text[index] {
			case "{":
				depth += 1
				began = true
			case "}":
				depth -= 1
				if began && depth == 0 {
					end = index
					return String(text[start.upperBound..<end])
				}
			default:
				continue
			}
		}
		return began ? String(text[start.upperBound..<end]) : nil
	}
}
