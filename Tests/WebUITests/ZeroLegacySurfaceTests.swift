import Foundation
import Testing

// MARK: - the zero-legacy census
//
// 10.0 replaced the string-literal authoring surface with typed doors: a class
// is a declared token (`ClassName(some CSSClass)`, `SheetClass`) or a folded
// `Style`; a raw stylesheet payload is a `StyleScope` catalog; an island is
// harvested from the `ViewNode` walk instead of scanned out of html; a
// heterogeneous slot is `ViewNode`; a patched region is a `DOMTarget`.
//
// this suite is the mechanical half of the wave-6 lock. it reads every
// `Sources/**/*.swift` file and holds the tree to the **audited** state, not to
// an aspirational zero: every remaining use is named below, with the file that
// owns it, the number of matches in that file, and why it is still there. the
// assertion is therefore two-sided —
//
//   * a use in a file the census does not name fails, and
//   * a *new* use in a file it does name fails, because the pinned count moved.
//
// that is deliberate. a guard that asserted zero would either fail on correct
// code or get weakened until it asserted nothing; a guard with pinned counts
// can only be changed by editing the audit, which is the reviewable moment this
// file exists to create. when a door's last use is removed, delete its entry in
// the same commit (the count assertion then goes to zero, never away).
//
// a doc comment is not a use: a finding whose line begins with `//` is not
// counted, which is why the two retired names below (`declaredIslandNames`,
// `@StyledElement`) legitimately audit to zero while the macro target still
// spells its own name in diagnostics. `Plugins/` is out of scope — the census
// is the authoring surface, and the plan's ladder is `Sources/` targets only.

@Suite("zero legacy surface")
struct ZeroLegacySurfaceTests {

	// MARK: the doors and their audited owners

	/// one replaced authoring door, its pattern, and the code that still speaks it.
	struct Door: Sendable {
		let name: String
		/// matched over the file's raw text; a finding whose line starts with
		/// `//` is dropped (see `findings(of:in:)`).
		let pattern: String
		/// what the door is and what replaced it.
		let note: String
		/// one line the pattern must still match — the census's own alarm.
		let sample: String
		let allowances: [Allowance]
	}

	/// one audited file: the owner of `count` remaining matches, and why.
	///
	/// `path` is package-relative and must exist; `count` is the measured number
	/// in that file at the audit, not a ceiling.
	struct Allowance: Sendable {
		let path: String
		let count: Int
		let why: String
	}

	static let doors: [Door] = [
		Door(
			name: "classNameLiteral",
			pattern: #"ClassName\(\s*""#,
			note: """
				the string-literal class door. 10.0's spelling is a declared token \
				(`ClassName(some CSSClass)`, `SheetClass.card`) or a folded `Style`; a literal \
				is how a class name escapes the sheet's vocabulary and ships unscoped.
				""",
			sample: #"let probe: ClassName = ClassName("probe")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUI/Modifiers.swift",
					count: 8,
					why: """
						the overlay and sheet modifiers name `modal-overlay`, `modal`, `alert`, \
						`alert__body`, `alert__title`, `popover`, `context-menu` and `navbar`. \
						`WebUI` sits below `WebUIDesignSystem`, so the generated `SheetClass` \
						catalog is not importable here — the dependency edge would be a cycle. \
						the words are declared by `design-system.css`; naming them from `WebUI` \
						needs a catalog the wire layer can reach, which does not exist.
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/Layouts.swift",
					count: 5,
					why: """
						`vstack`, `hstack`, `zstack`, `scrollview`, `grid` — the wire leaf is the \
						bottom of the graph, so `SheetClass` (generated into `WebUIDesignSystem`) \
						is unreachable by construction. `LayoutStyles` in `CSSRule.swift` declares \
						them; `scrollview` is declared there and nowhere else, so no generated \
						token exists for it even in principle.
						"""
				),
				Allowance(
					path: "Sources/WebUIBlocks/ShowcasePage.swift",
					count: 1,
					why: """
						`"swatch swatch-<token>"`, built by lowercasing a token name at render \
						time — the family is composed from that name, so the class is one of the \
						sheet's `swatch-*` words only after interpolation; no static token names \
						the result.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/SwiftUIControlsBridge.swift",
					count: 12,
					why: """
						runtime composition: `stepper<size>`, `progress <tone> <size>`, \
						`list__item<selected>`, `navbar<sticky ? " navbar--sticky" : "">`, \
						`tabs__tab--active`, `field__label--required`, `aspect <rawValue>`. the \
						composed word set includes selectors `design-system.css` never declares \
						(`progress--xl`, `stepper--xl`), so the codegen has no token for the \
						result; the typed spelling is a `ClassName.when(...)` composition, not a \
						token swap.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 11,
					why: """
						the same runtime composition shape: `input <state>`, `alert <tone>`, \
						`avatar <size>`, `skeleton <shape>`, `toast <tone>`, `sort--active`, \
						`tooltip <position>`, `stat__trend`, `timeline__event`, `breadcrumb`, \
						`aspect <ratio>`. every one appends a `--word` chosen at render time.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasData.swift",
					count: 1,
					why: """
						`kanban__card-tags` — `design-system.css` declares no such selector, so \
						the generated catalog has no token for it. the component renders unstyled \
						today (wave-3 inventory); the fix belongs to a sheet pass, not a sweep.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasNavOverlay.swift",
					count: 1,
					why: """
						`menu--submenu` — undeclared in the sheet, so there is no token to name.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUISplitView.swift",
					count: 2,
					why: """
						`split-view--horizontal` and `tab-bar__title` — both undeclared in the \
						sheet, so neither has a generated token.
						"""
				),
			]
		),
		Door(
			name: "rawStyleSheet",
			pattern: #"\brawStyles\s*:"#,
			note: """
				the raw css payload door: a `[String]` of rules a document renders verbatim, \
				unpruned and unscoped. 10.0's spelling is a `StyleScope`/`Style` catalog the \
				render walk harvests into `@layer host`.
				""",
			sample: #"let probe: [String] = []; let rawStyles: [String] = probe"#,
			allowances: [
				Allowance(
					path: "Sources/WebUI/HTMLDocument.swift",
					count: 8,
					why: """
						the door's own declaration: the stored property and the initializer \
						parameters that carry it. this is the site T33 deprecates (a declaration, \
						not a caller) — no in-repo page passes a non-empty payload through it.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIDocument.swift",
					count: 10,
					why: """
						the same door's design-system twin (property, initializer parameters, and \
						the assembler's local), and the site T33 deprecates.
						"""
				),
				Allowance(
					path: "Sources/WebUIProbe/Canva.swift",
					count: 1,
					why: """
						a caller: `rawStyles: CanvaPageStyle.regionStyles`. the region's selectors \
						are keyed on classes only `WebUICanvaWorkspace` can render, so the rules \
						travel with the region instead of a `StyleScope` the probe could own. \
						named owner for the removal: the `CanvaWorkspace` `.styled(...)` adoption \
						recorded in the wave-5 findings.
						"""
				),
				Allowance(
					path: "Sources/WebUIProbe/CanvaSync.swift",
					count: 1,
					why: """
						the same caller in the sync page (`CanvaPageStyle.regionStyles`).
						"""
				),
			]
		),
		Door(
			name: "declaredIslandNames",
			pattern: #"declaredIslandNames"#,
			note: """
				the deleted runtime html scan: it recovered island names from rendered bytes \
				with a regex. the fused `DocumentManifest` harvest replaced it, and an html scan \
				is exactly the class of code 10.0 removes — so the audit is a hard zero, not an \
				allowlist. (the name survives only in doc comments, which are not uses.)
				""",
			sample: #"let declaredIslandNames = 0"#,
			allowances: []
		),
		Door(
			name: "anyView",
			pattern: #"\bany\s+View\b"#,
			note: """
				the erased `View` existential. 10.0's authoring surface is `ViewNode`; what \
				remains is the compatibility parameter the generic-ID slice has not converted \
				yet, plus the erasure door's own declaration.
				""",
			sample: #"let probe: [any View] = []"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 6,
					why: """
						`WebUITable.rows` / `.footer` / `.rowDetails` — the erased \
						heterogeneous-row door, declined in wave 3 because every call site lived in \
						a wave-4/5 file. the generic `WebUITable<RowID>` conversion is the deferred \
						generic-ID slice.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasCommsState.swift",
					count: 2,
					why: """
						`WebUIMessageScroller.children` — the same wave-3 declination: the \
						scroller reverses a mixed bubble/marker array, so it takes the erased \
						array.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasLongTail.swift",
					count: 2,
					why: """
						`WebUICarousel.slides` — the same wave-3 declination (heterogeneous slide \
						views).
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIShell.swift",
					count: 4,
					why: """
						`WebUIPanel.actions` and `WebUIItem.actions` — the same wave-3 \
						declination: a caller-built array of heterogeneous action controls.
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/ElementBuilder.swift",
					count: 1,
					why: """
						`buildExpression(_ views: [any View])` — the erasure door itself. it stays \
						callable so a heterogeneous array can reach a `ViewNode` without a second \
						builder; removing it is the generic-ID slice, not a sweep.
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/Primitives.swift",
					count: 1,
					why: """
						`Table.init(headers:rows: [[any View]])` — the compatibility door that \
						maps each cell through `.viewNode`. the `[[ViewNode]]` door is the 10.0 \
						spelling and is what the wave-3/4 migrations call.
						"""
				),
				Allowance(
					path: "Sources/WebUIBlocks/ShowcaseLive.swift",
					count: 1,
					why: """
						a local `var lines: [any View]` holding the marker plus the session's chat \
						bubbles; it is handed to `WebUIMessageScroller`, whose parameter is the \
						erased array above. it converts when the scroller does.
						"""
				),
			]
		),
		Door(
			name: "styledElementAttribute",
			pattern: #"(?:^|\n)[ \t]*@StyledElement\b"#,
			note: """
				the retired `@StyledElement` macro application. wave 5 removed its last use \
				(10 → 0); the macro target still spells the name inside its diagnostics and \
				error strings, which is a name, not an application — the line-start anchor is \
				what separates the two. hard zero, no allowlist.
				""",
			sample: "@StyledElement(.div) struct Probe {}",
			allowances: []
		),
		Door(
			name: "rawAttribute",
			pattern: #"\.attribute\(\s*"[^"]*"\s*,"#,
			note: """
				the two-string attribute door `View.attribute(String, String)`: any key, any \
				value, outside the closed `ElementAttribute` vocabulary. the one audited escape \
				is `.unsafeCustom`. the one-argument `.attribute("aria-checked")` presence form \
				is a different door and is not counted here (it carries a `String`, not a pair).
				""",
			sample: #"let probe = Div { Text("x") }.attribute("data-probe", "1")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIBlocks/ShowcasePage.swift",
					count: 1,
					why: """
						`.attribute("style", "box-shadow: var(…)")` — a `var()` reference \
						built from a runtime token string in the shadow demo. the typed \
						`.dynamicStyle(.boxShadow, "var(…)")` spells the same bytes, so this \
						one is convertible; it is left because `Sources/` is outside this slice's \
						file list.
						"""
				),
				Allowance(
					path: "Sources/WebUIExample/BasicDemo.swift",
					count: 3,
					why: """
						`data-component-id` on the two gate-addressed demo controls plus \
						`role="status"`. no typed door names `data-component-id` (it is the smoke \
						gate's contract id), and the demo is the worked example a reader copies — \
						both are decisions for T33, not a sweep.
						"""
				),
				Allowance(
					path: "Sources/WebUIProbe/EventDeck.swift",
					count: 6,
					why: """
						`preload="metadata"` on the deck's media elements. the closed vocabulary \
						has no `preload` case, so there is no typed door to move to; adding one is \
						a wire change.
						"""
				),
			]
		),
		Door(
			name: "fragmentStringID",
			pattern: #"FragmentUpdate\(\s*id\s*:\s*""#,
			note: """
				a fragment patch addressed by a string-literal id. 10.0's spelling is a \
				`DOMTarget` (or a `FragmentPatch`), whose token is opaque — so typing these \
				sites renumbers ids the smoke / fullstack / browser gates address by hand. that \
				is why the gate-pinned ids still use the literal form.
				""",
			sample: #"let probe = FragmentUpdate(id: "probe", html: "")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIBlocks/ShowcaseLive.swift",
					count: 4,
					why: """
						gate-addressed region ids in the live showcase (the websocket demo's \
						patched panels). the ids are the assertion surface of the live gates.
						"""
				),
				Allowance(
					path: "Sources/WebUIBlocks/ShowcasePage.swift",
					count: 8,
					why: """
						the same: the showcase's interactive demos patch regions whose ids the \
						browser gates query.
						"""
				),
				Allowance(
					path: "Sources/WebUIProbe/Desktop.swift",
					count: 1,
					why: """
						the desktop probe's shell patch, addressed by the id its gate drives.
						"""
				),
				Allowance(
					path: "Sources/WebUISmokeTest/BehaviourFixturePage.swift",
					count: 27,
					why: """
						the behaviour fixture patches regions whose payloads are raw html string \
						fragments (wave-5 finding: its 184 classes live inside those fragments, \
						not a typed door). same id-pinning reason.
						"""
				),
				Allowance(
					path: "Sources/WebUISmokeTest/ResidueProofPage.swift",
					count: 3,
					why: """
						the residue proof's patches, on ids the smoke gate asserts by name.
						"""
				),
				Allowance(
					path: "Sources/WebUISmokeTest/SmokePage.swift",
					count: 9,
					why: """
						the 27-control smoke contract's patches (`counter-value`, \
						`progress-value`, `echo-out`, `interactive-table`, `island-width`). typing \
						them mints new tokens and moves the ids the smoke + browser gates address.
						"""
				),
			]
		),
		Door(
			name: "customStyleAttribute",
			pattern: #"\.custom\(\s*name\s*:\s*"style""#,
			note: """
				an inline style written through the custom-attribute door. the typed \
				`.style(_:_:)` / `.dynamicStyle(_:_:)` doors exist, but they spell `prop: value;` \
				while `.custom` passes the caller's bytes through (`prop:value`), so converting \
				a site moves served bytes — a door-shape decision for T33, recorded in wave 3, \
				not a sweep.
				""",
			sample: #"let probe: ElementAttribute = .custom(name: "style", value: "color:red")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIDesignSystem/SwiftUIControlsBridge.swift",
					count: 2,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 2,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasCommsState.swift",
					count: 1,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasData.swift",
					count: 1,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasForm.swift",
					count: 4,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUISplitView.swift",
					count: 1,
					why: "the whitespace-pinned inline style described in the door note."
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIVirtualList.swift",
					count: 4,
					why: """
						the same door, and the one place the bytes matter most: a virtualized \
						row's geometry is written per instance, where `.dynamicStyle` would be the \
						typed spelling.
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/Layouts.swift",
					count: 4,
					why: """
						`gap:<n>px;` and `display:grid;place-items:…` on the stack and grid \
						layouts. `Layouts` predates the typed style surface and its gap bytes are \
						pinned by `TypedPrimitivesTests`.
						"""
				),
			]
		),
	]

	// MARK: reading the tree

	/// the package root, from this file's location — the test runner's working
	/// directory is not the package root.
	static var packageRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()	// ZeroLegacySurfaceTests.swift
			.deletingLastPathComponent()	// WebUITests
			.deletingLastPathComponent()	// Tests
	}

	/// one scanned file: its package-relative path and its raw text.
	struct SourceFile: Sendable {
		let path: String
		let text: String
	}

	/// every `Sources/**/*.swift` file, sorted so a failure reads the same twice.
	static func sourceFiles() throws -> [SourceFile] {
		let root = packageRoot
		let sources = root.appendingPathComponent("Sources")
		guard let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil) else {
			return []
		}
		var urls: [URL] = []
		for case let url as URL in walker where url.pathExtension == "swift" {
			urls.append(url)
		}
		urls.sort { $0.path < $1.path }
		let prefix = root.path + "/"
		return try urls.map { url in
			SourceFile(
				path: String(url.path.replacingOccurrences(of: prefix, with: "")),
				text: try String(contentsOf: url, encoding: .utf8)
			)
		}
	}

	/// one counted use: where it is and what the line says.
	struct Finding: Sendable, Hashable {
		let path: String
		let line: Int
		let text: String

		/// `path:line: text` — the shape a failure names its offender with.
		var description: String { "\(path):\(line): \(text)" }
	}

	/// the findings for one door across `files`.
	///
	/// a finding whose line begins with `//` is not counted: a doc comment that
	/// names a retired door is documentation of the removal, not a use. every
	/// other line is counted wherever the pattern matches, including a trailing
	/// comment on a code line — over-reporting is allowlistable, under-reporting
	/// is the failure mode this census cannot have.
	static func findings(of door: Door, in files: [SourceFile]) throws -> [Finding] {
		let regex = try Regex(door.pattern)
		var findings: [Finding] = []
		for file in files {
			let lines = file.text.components(separatedBy: "\n")
			for match in file.text.matches(of: regex) {
				var line = file.text[file.text.startIndex..<match.range.lowerBound]
					.reduce(0) { $1 == "\n" ? $0 + 1 : $0 } + 1
				// the line-start anchor's `\n` alternative belongs to the line after it
				if file.text[match.range].hasPrefix("\n") { line += 1 }
				guard line >= 1, line <= lines.count else { continue }
				let text = lines[line - 1]
				if text.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
				findings.append(Finding(path: file.path, line: line, text: text.trimmingCharacters(in: .whitespaces)))
			}
		}
		return findings
	}

	// MARK: the assertions

	/// the census covers exactly the doors the 10.0 plan retires.
	///
	/// pinned by name so deleting a door — the cheapest way to make a census pass
	/// — fails here instead of silently narrowing the audit.
	static let doorNames = [
		"classNameLiteral",
		"rawStyleSheet",
		"declaredIslandNames",
		"anyView",
		"styledElementAttribute",
		"rawAttribute",
		"fragmentStringID",
		"customStyleAttribute",
	]

	@Test("the census scans every source file and covers exactly the retired doors")
	func censusCoversTheTree() throws {
		let files = try Self.sourceFiles()
		#expect(files.count >= 300, "the census scanned \(files.count) files — a scan that reads nothing passes vacuously")
		#expect(
			files.allSatisfy { $0.path.hasPrefix("Sources/") },
			"a scanned path escaped Sources/: \(files.map(\.path).filter { !$0.hasPrefix("Sources/") })"
		)
		#expect(Self.doors.map(\.name) == Self.doorNames, "the census's door set moved")
	}

	/// each pattern must still match a violation, or the door is measuring nothing.
	@Test("every door's pattern still matches its violation sample")
	func everyDoorDiscriminates() throws {
		for door in Self.doors {
			let probe = [SourceFile(path: "Sources/__census_probe__.swift", text: door.sample)]
			let found = try Self.findings(of: door, in: probe)
			#expect(
				!found.isEmpty,
				"door '\(door.name)' no longer matches '\(door.sample)' — the census would pass without measuring it"
			)
		}
	}

	/// the one-sided rule: a use in a file the audit does not name.
	@Test("no source file speaks a legacy door the census does not name")
	func noUnaccountedUse() throws {
		let files = try Self.sourceFiles()
		for door in Self.doors {
			let found = try Self.findings(of: door, in: files)
			let accounted = Set(door.allowances.map(\.path))
			let unaccounted = found.filter { !accounted.contains($0.path) }
			#expect(
				unaccounted.isEmpty,
				"door '\(door.name)': \(unaccounted.count) use(s) in files the census does not name"
			)
			for finding in unaccounted { Issue.record("unaccounted \(door.name): \(finding.description)") }
		}
	}

	/// the other side: an audited file whose count moved, in either direction.
	///
	/// a *new* use in a known file fails here; so does a removal nobody recorded,
	/// which keeps the audit from describing a tree that no longer exists.
	@Test("every audited file still holds exactly its audited count")
	func auditedCountsHold() throws {
		let files = try Self.sourceFiles()
		let paths = Set(files.map(\.path))
		for door in Self.doors {
			let found = try Self.findings(of: door, in: files)
			for allowance in door.allowances {
				#expect(paths.contains(allowance.path), "\(door.name): allowlisted file is gone — \(allowance.path)")
				let measured = found.filter { $0.path == allowance.path }
				#expect(
					measured.count == allowance.count,
					"""
					\(door.name): \(allowance.path) holds \(measured.count) use(s), the audit says \(allowance.count). \
					if the change is intended, update this entry (and its count) in the same commit — \
					otherwise the use is a regression: \(measured.map(\.description).joined(separator: " | "))
					"""
				)
			}
		}
	}

	/// the two doors with no remaining use assert a hard zero, not an empty list.
	///
	/// spelled out rather than left to the empty allowlist, so deleting the door
	/// from the catalogue cannot turn "zero uses" into "not measured".
	@Test("the retired html scan and the retired macro application are gone from code")
	func retiredDoorsAreAbsent() throws {
		let files = try Self.sourceFiles()
		for name in ["declaredIslandNames", "styledElementAttribute"] {
			let door = try #require(Self.doors.first { $0.name == name }, "door '\(name)' left the census")
			#expect(door.allowances.isEmpty, "door '\(name)' is a hard zero; it must not acquire allowances")
			let found = try Self.findings(of: door, in: files)
			#expect(found.isEmpty, "door '\(name)' came back: \(found.map(\.description).joined(separator: " | "))")
		}
	}
}
