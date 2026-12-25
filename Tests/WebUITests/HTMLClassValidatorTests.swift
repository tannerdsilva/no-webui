import Foundation
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIBlocks

// MARK: - HTMLClassValidator

@Suite("HTMLClassValidator", .serialized)
struct HTMLClassValidatorTests {
	@Test("definedClasses parses component, modifier, and __body selectors")
	func definedClassesCore() {
		let defined = HTMLClassValidator.definedClasses()
		#expect(defined.contains("button"))
		#expect(defined.contains("button--primary"))
		#expect(defined.contains("card"))
		#expect(defined.contains("card__body"))
		#expect(defined.contains("input"))
	}

	@Test("parse skips decimal-number dots")
	func parseSkipsDecimals() {
		// `1.5rem`, `0.5`, and `.25` are values, not classes.
		let css = "a{width:1.5rem;line-height:0.5;opacity:.25}div.card{display:block}"
		let defined = HTMLClassValidator.definedClasses(css: css)
		#expect(defined.contains("card"))
		#expect(!defined.contains("5rem"))
		#expect(!defined.contains("25"))
	}

	@Test("class attributes are read like the browser reads them: case, quoting, boundaries, inert text")
	func classAttributeForms() {
		// D-C9-L4: the name matches ascii case-insensitively at an attribute-name
		// boundary, unquoted values count, and comments / raw-text / template
		// content carry no element.
		#expect(HTMLClassValidator.classes(in: #"<div CLASS="card alert">x</div>"#) == ["card", "alert"])
		#expect(HTMLClassValidator.classes(in: "<div class=card>x</div>") == ["card"])
		#expect(HTMLClassValidator.classes(in: "<div class='card\talert'>x</div>") == ["card", "alert"])
		#expect(HTMLClassValidator.classes(in: "<div\nclass=\"card\"\tdata-x=\"1\">x</div>") == ["card"])
		// boundaries: a longer attribute name is not `class`
		#expect(HTMLClassValidator.classes(in: #"<div data-class="alert">x</div>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<div class-name="alert">x</div>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<div xclass="alert">x</div>"#).isEmpty)
		// a class in a text node, a comment, or inert element content is not a token
		#expect(HTMLClassValidator.classes(in: #"<p>class="alert"</p>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<!-- <div class="alert"> -->"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<div class="card"><!-- <span class="alert"> --></div>"#) == ["card"])
		#expect(HTMLClassValidator.classes(in: #"<script>var s = '<div class="alert">';</script>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<style>.x{content:"class=\"alert\""}</style>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<template><div class="alert">t</div></template>"#).isEmpty)
		#expect(HTMLClassValidator.classes(in: #"<textarea class="card"><div class="alert"></textarea>"#) == ["card"])
		// the tag scanner still finds the tags around them
		#expect(HTMLClassValidator.classes(in: #"<template><div class="alert"></div></template><div class="card">x</div>"#) == ["card"])
		#expect(HTMLClassValidator.classes(in: #"<script>var h = "<div class='alert'>";</script><div class="card">x</div>"#) == ["card"])
		// an escaped quote inside a value is not a quote end: the value runs to its own quote
		#expect(HTMLClassValidator.classes(in: #"<div class="card" title="a > b">x</div>"#) == ["card"])
	}

	@Test("undefinedClasses flags a bogus class but accepts real ones")
	func flagsBogusOnly() {
		let html = #"<div class="card card--elevated bogus-undefined-xyz"><button class="button button--primary">go</button></div>"#
		let undefined = HTMLClassValidator.undefinedClasses(in: html)
		#expect(undefined == ["bogus-undefined-xyz"])
	}

	@Test("extra silences page-scoped classes")
	func extraAllowsPageClasses() {
		let html = #"<div class="page-shell demo-card-body">x</div>"#
		let undefined = HTMLClassValidator.undefinedClasses(
			in: html,
			extra: ["page-shell", "demo-card-body"]
		)
		#expect(undefined.isEmpty)
	}

	@Test("report routes each undefined class through the hook once")
	func reportHooks() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let seen = LockedBox([String]())
			HTMLClassValidator.onUndefined = { seen.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let html = #"<div class="card nope-a nope-b"><button class="button">ok</button></div>"#
			let report = HTMLClassValidator.report(html: html, extra: ["ok"])
			#expect(report.undefined == ["nope-a", "nope-b"])
			#expect(seen.value.sorted() == ["nope-a", "nope-b"])
		}
	}

	@Test("a clean component page produces no undefined classes")
	func cleanPageIsQuiet() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let seen = LockedBox([String]())
			HTMLClassValidator.onUndefined = { seen.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let html = WebUIDocument(
				title: "Clean",
				body: {
					VStack(spacing: 4) {
						Button("Go").buttonStyle(.primary)
						WebUICard { Text("card") }
						LabeledContent { TextField("type", value: "") }
					}
					.padding(24)
				},
				checkClasses: true
			).markup.html

			#expect(seen.value.isEmpty)
			#expect(html.contains("<button"))
		}
	}

	@Test("the showcase's only undefined classes are its documented page-scoped set")
	func showcaseHasNoStrayClasses() {
		// everything the showcase emits is either in the sheet, in the
		// inline-styled chart family (chart__* prefix), or this one page-scoped
		// structural wrapper. anything else is a typo that renders silently
		// unstyled — so the pin fails.
		let html = ShowcasePage(state: ShowcaseState()).markup.html
		// a folded style's `w-…` class is declared by the page's own `@layer host`
		// block, so it is defined — by the page, not by the sheet. the scan cannot
		// tell the two layers apart from the class token alone, so the page's own
		// tokens join the allowlist.
		let hostLayer = Set(HTMLClassValidator.classes(in: html).filter { $0.hasPrefix("w-") })
		// the showcase's chrome styles live in `ShowcaseStyles` now, not the
		// shared sheet; the same `checkClasses` extra the showcase document
		// attaches carries those declared classes.
		let showcaseClasses = HTMLClassValidator.definedClasses(
			css: ShowcaseStyles.sheet.css + "\n" + ShowcaseStyles.narrowCSS
		)
		let allowlist: Set<String> = Set(["demo-section"]).union(hostLayer).union(showcaseClasses)
		let undefined = HTMLClassValidator.undefinedClasses(in: html, extra: allowlist)
		#expect(undefined.isEmpty, "undefined classes were: \(undefined)")
	}

	@Test("WebUIDocument.checkClasses flags an injected bogus class")
	func documentFlagsBogus() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let seen = LockedBox([String]())
			HTMLClassValidator.onUndefined = { seen.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let html = #"<div class="totally-bogus-42">x</div>"#
			let doc = WebUIDocument(
				title: "Bogus",
				body: { Raw(.trusted(html)) },
				checkClasses: true
			).markup.html
			#expect(seen.value == ["totally-bogus-42"])
			#expect(doc.contains("totally-bogus-42"))
		}
	}

	// MARK: - orphan ratchet (the sheet's inverse check)

	/// class tokens only the client engine writes — `webui-engine.js` builds its
	/// own status element via `className = ...`, so these can never appear in a
	/// Swift render. the vocabulary lives in `HTMLClassValidator.engineClasses`
	/// now: the pruner needs the same list (a page that declares its classes must
	/// declare the engine's own DOM too), so one list serves both, and the engine
	/// growing a className write is a one-place edit.
	private static let jsOnlyClasses: Set<String> = HTMLClassValidator.engineClasses

	private static let baselinePath = "Tests/WebUITests/orphan-class-baseline.txt"

	/// the growth direction's census: what the sheet defines and *nothing* can
	/// reach. a class that a component *can* emit but the showcase never demos
	/// also reads as an orphan — add the demo, or accept it into the baseline and
	/// keep the count honest.
	///
	/// reachability has two signals, unioned on purpose:
	///   1. the class name appears anywhere in the swift sources — a
	///      deliberately lenient floor, and a *floor only*: a token collision (the
	///      english word `comment`, an unrelated message string) can only *under*-
	///      report an orphan, it can never invent one;
	///   2. the class is actually emitted by a rendered page (catches names
	///      composed at render time, which a source scan cannot see).
	///
	/// signal 1 must not be used in the other direction — see `measuredUnemitted()`.
	private func measuredOrphans() throws -> Set<String> {
		let html = ShowcasePage(state: ShowcaseState()).markup.html
		let extra = try swiftTokens().union(Self.jsOnlyClasses)
		return Set(HTMLClassValidator.orphanClasses(
			in: [html], extra: extra, defined: Self.declaredSheetClasses()
		))
	}

	/// the classes the *reachable* sheet defines: the union of the page shards
	/// the build prunes (D19). the census measures this rather than the full
	/// sheet, because the full sheet is the fallback — no page ships it whole —
	/// and a rule no declared page can reach is exactly the weight pruning
	/// removes. a class that survives here but no page emits is still an orphan,
	/// and still trips the ratchet.
	private static func declaredSheetClasses() -> Set<String> {
		HTMLClassValidator.definedClasses(css: DesignSystemAssets.declaredCss)
	}

	/// the tightness direction's census: what the sheet defines and no rendered
	/// page emits. the mention signal is *excluded* here, and the asymmetry is the
	/// point.
	///
	/// measured, not argued: the word "comment" reaching any swift source — a
	/// prose note, or a message string such as "would ship N comment(s) to
	/// clients" — made the tightness ratchet declare the sheet's genuinely
	/// orphaned `.comment` class reachable and demand its removal from the
	/// baseline. deleting it would have rotted the ratchet *on the strength of a
	/// mention*, which is the exact rot this pair of tests exists to prevent. a
	/// mention is not an emitter, so tightness measures emissions: rendered pages,
	/// plus the js-only names the engine writes.
	private func measuredUnemitted() throws -> Set<String> {
		let html = ShowcasePage(state: ShowcaseState()).markup.html
		return Set(HTMLClassValidator.orphanClasses(
			in: [html], extra: Self.jsOnlyClasses, defined: Self.declaredSheetClasses()
		))
	}

	/// every word token across `Sources/**/*.swift` — the growth direction's
	/// lenient floor, never an evictor (`measuredUnemitted()` is what tightness
	/// measures against; see its note).
	private func swiftTokens() throws -> Set<String> {
		var tokens = Set<String>()
		let root = "Sources"
		guard let walker = FileManager.default.enumerator(atPath: root) else { return tokens }
		for case let path as String in walker where path.hasSuffix(".swift") {
			let text = (try? String(contentsOfFile: "\(root)/\(path)", encoding: .utf8)) ?? ""
			for match in text.matches(of: /[A-Za-z0-9_-]+/) {
				tokens.insert(String(match.output))
			}
		}
		return tokens
	}

	private func baselineClasses() -> Set<String> {
		// the baseline ships as a test resource (declared in Package.swift); the
		// package-root path is a fallback for runners that do not vend Bundle.module.
		var text = ""
		if let url = Bundle.module.url(forResource: "orphan-class-baseline", withExtension: "txt"),
		   let bundled = try? String(contentsOf: url, encoding: .utf8) {
			text = bundled
		} else {
			text = (try? String(contentsOfFile: Self.baselinePath, encoding: .utf8)) ?? ""
		}
		return Set(text.split(separator: "\n")
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty && !$0.hasPrefix("#") })
	}

	/// the committed file's header, reproduced byte for byte on emit so a
	/// regenerated baseline is a pure data change.
	private static let baselineHeader = """
		# orphan-class baseline: classes the reachable (pruned) sheet defines but no
		# swift source names and no rendered page emits (see HTMLClassValidatorTests.swift).
		# the ratchet fails when this list grows; the tightness test fails when it rots.
		# regenerate: WEBUI_ORPHANS_EMIT=1 swift test --filter HTMLClassValidatorTests
		"""

	@Test("orphan classes do not grow: every class the sheet defines is reachable")
	func orphanRatchet() throws {
		if ProcessInfo.processInfo.environment["WEBUI_ORPHANS_EMIT"] == "1" {
			let emitted = try measuredUnemitted().sorted()
			let text = Self.baselineHeader + "\n" + emitted.joined(separator: "\n") + "\n"
			try text.write(toFile: Self.baselinePath, atomically: true, encoding: .utf8)
			print("orphan baseline: wrote \(emitted.count) classes to \(Self.baselinePath)")
		}
		let grown = try measuredOrphans().subtracting(baselineClasses())
		#expect(grown.isEmpty, """
			orphan classes with no emitter in swift and none on a rendered page — wire a \
			component that emits them, or record them in \(Self.baselinePath) in the same commit:
			ORPHANS-BEGIN
			\(grown.sorted().joined(separator: "\n"))
			ORPHANS-END
			""")
	}

	@Test("the orphan baseline is tight: no entry lingers once a rendered page emits its class")
	func orphanBaselineIsTight() throws {
		let stale = baselineClasses().subtracting(try measuredUnemitted())
		#expect(stale.isEmpty, """
			these classes are now emitted by a rendered page — delete them from \(Self.baselinePath) \
			so the ratchet cannot silently rot (a mention in swift is not an emission, so it never \
			retires a baseline entry):
			\(stale.sorted().joined(separator: "\n"))
			""")
	}
}

/// tiny test-side thread-safe accumulator (validator callbacks fire from
/// whatever thread renders, which in the test suite is the task's thread).
private final class LockedBox<Value: Sendable>: @unchecked Sendable {
	private let lock: Mutex<Value>
	init(_ initial: Value) { lock = Mutex(initial) }
	var value: Value { lock.withLock { $0 } }
	func append(_ item: Value.Element) where Value: RangeReplaceableCollection {
		lock.withLock { $0.append(item) }
	}
}
