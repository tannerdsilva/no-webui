import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIBlocks

// MARK: - ShowcaseStyles

@Suite("ShowcaseStyles", .serialized)
struct ShowcaseStylesTests {

	/// the shipped shared sheet, read from the package root.
	static var sharedSheet: String {
		let url = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // ShowcaseStylesTests.swift
			.deletingLastPathComponent() // WebUITests
			.deletingLastPathComponent() // Tests
			.appendingPathComponent("designer/assets/design-system.css")
		return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
	}

	/// the classes the showcase sheet declares, read with the validator's rule.
	static var showcaseClasses: Set<String> {
		HTMLClassValidator.definedClasses(css: ShowcaseStyles.sheet.css)
	}

	@Test("the showcase sheet declares the extracted classes and their dark twins")
	func sheetDeclaresExtractedClasses() {
		let declared = Self.showcaseClasses
		let expected = [
			"showcase-header", "showcase-title", "showcase-shell", "showcase-badge",
			"showcase-status", "showcase-sidebar", "showcase-sidebar-link",
			"showcase-content", "showcase-section",
			"demo-box", "demo-card-title", "demo-label", "demo-image",
			"demo-image--sanitized", "demo-list", "demo-nav", "demo-semantic",
			"demo-table", "demo-overlay", "demo-highlight",
			"swatch", "swatch-primary", "swatch-success", "swatch-warning",
			"swatch-danger", "swatch-info", "swatch-neutral",
			"text-escaped", "highlight-box", "counter-display", "counter-number",
			"preview-box", "tab-content-box", "spacing-sample", "radius-sample",
			"shadow-sample",
		]
		var missing: [String] = []
		for token in expected where !declared.contains(token) {
			missing.append(token)
		}
		#expect(missing.isEmpty, "classes the showcase sheet does not declare: \(missing)")

		let css = ShowcaseStyles.sheet.css
		#expect(css.contains("[data-theme=\"dark\"] .showcase-badge"))
		#expect(css.contains("[data-theme=\"dark\"] .demo-highlight"))
	}

	@Test("the shared sheet no longer declares showcase or demo component rules")
	func sharedSheetHasNoShowcaseRules() {
		let selectors = Self.ruleSelectors(in: Self.sharedSheet)
		#expect(!selectors.isEmpty)
		let showcaseSelectors = selectors.filter { $0.contains(".showcase-") }
		#expect(showcaseSelectors.isEmpty, "showcase rules still in the shared sheet: \(showcaseSelectors.prefix(8))")

		// the two retained generic lines name `.demo-card-body` inside shared
		// alignment selectors; every other `.demo-` class token must be gone.
		let demoToken = /\.(demo-[A-Za-z0-9_-]*)/
		var stray: [String] = []
		for selector in selectors {
			for match in selector.matches(of: demoToken) {
				let token = String(match.output.1)
				if token != "demo-card-body" {
					stray.append("\(token) in \(selector.prefix(60))")
				}
			}
		}
		#expect(stray.isEmpty, "demo component rules still in the shared sheet: \(stray.prefix(8))")

		let named = [
			".showcase-header", ".showcase-title", ".showcase-shell",
			".demo-card-title", ".demo-box", ".demo-highlight", ".demo-label",
			".swatch-primary", ".text-escaped", ".counter-display",
			".preview-box", ".tab-content-box", ".spacing-sample",
			".radius-sample", ".shadow-sample",
		]
		var present: [String] = []
		for selector in selectors {
			for needle in named where selector.contains(needle) {
				present.append(needle)
			}
		}
		#expect(present.isEmpty, "extracted selectors still in the shared sheet: \(Set(present).sorted())")
	}


	@Test("the two .demo-highlight dark twins were deduplicated to one")
	func demoHighlightDarkTwinIsSingle() {
		let needle = "[data-theme=\"dark\"] .demo-highlight"
		let sheetCount = Self.occurrences(of: needle, in: ShowcaseStyles.sheet.css)
		#expect(sheetCount == 1, "showcase sheet has \(sheetCount) dark .demo-highlight twins")
		let sharedCount = Self.occurrences(of: needle, in: Self.sharedSheet)
		#expect(sharedCount == 0, "shared sheet still has \(sharedCount) dark .demo-highlight twins")
	}

	@Test("narrowCSS is the single narrow media block and is not inside the sheet")
	func narrowCSSIsStandalone() {
		let narrow = ShowcaseStyles.narrowCSS
		#expect(narrow.hasPrefix("@media (max-width: 48rem)"))
		#expect(narrow.contains(".showcase-shell > .hstack"))
		#expect(narrow.contains(".showcase-header .hstack"))
		#expect(narrow.contains(".showcase-content"))
		#expect(narrow.contains(".showcase-sidebar"))
		#expect(!ShowcaseStyles.sheet.css.contains("@media"))
		#expect(!ShowcaseStyles.sheet.css.contains(".showcase-shell > .hstack"))
	}

	@Test("checkClasses honors classes declared by the attached showcase sheet")
	func documentCheckClassesHonorsAttachedSheet() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let seen = ShowcaseLockedBox([String]())
			HTMLClassValidator.onUndefined = { seen.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let known = WebUIDocument(
				title: "Showcase Styles",
				body: { Raw(.trusted(#"<div class="showcase-header showcase-title">x</div>"#)) },
				styleSheets: [ShowcaseStyles.sheet],
				checkClasses: true
			).markup.html
			#expect(known.contains("showcase-header"))
			#expect(seen.value.isEmpty, "undefined classes fired for showcase sheet classes: \(seen.value)")

			_ = WebUIDocument(
				title: "Showcase Styles",
				body: { Raw(.trusted(#"<div class="showcase-header not-a-showcase-class">x</div>"#)) },
				styleSheets: [ShowcaseStyles.sheet],
				checkClasses: true
			).markup.html
			#expect(seen.value == ["not-a-showcase-class"])
		}
	}

	// MARK: - helpers

	/// every rule selector in a stylesheet, skipping comments and declaration
	/// blocks, including nested at-rule bodies.
	static func ruleSelectors(in css: String) -> [String] {
		var selectors: [String] = []
		var current = ""
		var inComment = false
		var quote: Character?
		var previous: Character = " "
		for character in css {
			if inComment {
				if previous == "*" && character == "/" { inComment = false }
				previous = character
				continue
			}
			if let open = quote {
				current.append(character)
				if character == open && previous != "\\" { quote = nil }
				previous = character
				continue
			}
			if previous == "/" && character == "*" {
				inComment = true
				previous = character
				continue
			}
			if character == "\"" || character == "'" {
				quote = character
				current.append(character)
			} else if character == "{" {
				let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmed.isEmpty && !trimmed.hasPrefix("@") {
					selectors.append(trimmed)
				}
				current = ""
			} else if character == "}" || character == ";" {
				current = ""
			} else {
				current.append(character)
			}
			previous = character
		}
		return selectors
	}

	static func occurrences(of needle: String, in text: String) -> Int {
		var count = 0
		var search = text.startIndex..<text.endIndex
		while let range = text.range(of: needle, range: search) {
			count += 1
			search = range.upperBound..<text.endIndex
		}
		return count
	}
}

/// tiny test-side thread-safe accumulator (validator callbacks fire from the
/// task's thread).
private final class ShowcaseLockedBox<Value: Sendable>: @unchecked Sendable {
	private let lock: Mutex<Value>
	init(_ initial: Value) { lock = Mutex(initial) }
	var value: Value { lock.withLock { $0 } }
	func append(_ item: Value.Element) where Value: RangeReplaceableCollection {
		lock.withLock { $0.append(item) }
	}
}
