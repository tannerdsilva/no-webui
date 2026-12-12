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
		/// package-relative directory prefixes this door audits; empty audits
		/// every source file. the canvas colour door uses it so the palette the
		/// tokens are declared in is the door's source, not a violation.
		var scope: [String] = []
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
				the erased `View` existential. 11.0's authoring surface is `ViewNode`; the \
				remaining uses are the documented erasure bridges — a caller building a \
				heterogeneous array from a data model has no builder block to convert — not \
				the authoring surface. every one is named below, so the door is a hard zero \
				outside them.
				""",
			sample: #"let probe: [any View] = []"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 6,
					why: """
						`WebUITable.rows` / `.footer` / `.rowDetails` and their initializer \
						parameters — the runtime-heterogeneous cell arrays. this is the \
						documented erasure bridge, not a freehand call site: the cells are \
						built from a data model at run time, and the generic `WebUITable<RowID>` \
						conversion is the generic-ID slice.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasCommsState.swift",
					count: 1,
					why: """
						`WebUIMessageScroller.init(content:)` — the documented compatibility \
						parameter so a caller holding `[any View]` still compiles; the stored \
						array is `[ViewNode]`, and the `[ViewNode]` initializer is the typed door.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIExtrasLongTail.swift",
					count: 2,
					why: """
						`WebUICarousel.slides` and its `[any View]` initializer — the \
						runtime-heterogeneous slide list. U25c adds the `[ViewNode]` door and \
						converts the block call site, keeping this compatibility initializer \
						(the `WebUITable`/`WebUIMessageScroller` precedent).
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/ElementBuilder.swift",
					count: 1,
					why: """
						`buildExpression(_ views: [any View])` — the erasure door itself, \
						host-only. it is what lets a caller that already holds an erased array \
						reach a `ViewNode` without a second builder; documented bridge.
						"""
				),
				Allowance(
					path: "Sources/WebUIWire/Primitives.swift",
					count: 1,
					why: """
						`Table.init(headers:rows: [[any View]])` — the deprecated compatibility \
						initializer that maps each cell through `.viewNode`; the `[[ViewNode]]` \
						initializer is the 10.0 spelling. documented bridge, zero new callers.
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
				`DOMTarget` (or a `FragmentPatch`), whose token is opaque. the typed sweep \
				converted every patch, so the door is a hard zero: no allowance survives.
				""",
			sample: #"let probe = FragmentUpdate(id: "probe", html: "")"#,
			allowances: []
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
		Door(
			name: "stringInitID",
			pattern: #"\bid:\s*""#,
			note: """
				a string-literal `id:` initializer argument: a hand-authored component or \
				element id. 11.0's spelling is a declared `IDToken` (`@IDScope` case, \
				`ElementID`, `MintedDOMTarget`, or a structural `child`), so the id renders \
				from the token's hash instead of a name a caller can typo twice.
				""",
			sample: #"let probe = Div(id: "probe") { Text("x") }"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIBlocks/Blocks.swift",
					count: 4,
					why: """
						the four readable block ids U25c re-derives from `@IDScope` tokens: \
						`blk-carousel`, `blk-menubar`, `blk-q3`, `block-sidebar`. U25c is the \
						retiring slice; the block pages pass the derived token instead.
						"""
				),
				Allowance(
					path: "Sources/WebUIBlocks/ShowcaseLive.swift",
					count: 2,
					why: """
						the two readable live-region ids U25c re-derives: `content-tabs` and \
						`live-chat`. U25c is the retiring slice.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/SwiftUIControlsBridge.swift",
					count: 1,
					why: """
						the tab control's `id: "\\(base)-\\(tabID)"` — the freehand pair U25c \
						replaces with one structural token, kept identical to the \
						`wiredControlAttributeList` registration so the attribute and the \
						handler name the same element. U25c is the retiring slice.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 4,
					why: """
						the four routed table controls' `wiredControlAttributeList(id: \
						"\\(base)-…")` spellings (`select-all`, `sort-\\(i)`, `select-…`, \
						`expand-…`) that U25c re-derives from one root token. U25c is the \
						retiring slice; the attribute and the registration use the same \
						expression there.
						"""
				),
				Allowance(
					path: "Sources/WebUIProbe/Desktop.swift",
					count: 6,
					why: """
						six `WebUITree<String>` node identities in the desktop probe's explorer \
						fixture (`src`, `main`, `shell`, `views`, `split`, `readme`). these are \
						data-model row keys — the tree is `WebUITree<String>`, and the \
						generic-ID slice owns converting it — not hand-authored DOM element ids; \
						the tree's own element id is typed (`DesktopRegion.tree.idToken`).
						"""
				),
				Allowance(
					path: "Sources/WebUISmokeTest/BehaviourFixturePage.swift",
					count: 4,
					why: """
						three `WebUIDropZone` component ids (`fx-upload-a/b/c`) and one empty \
						`ScrollTo(id: "")`. a drop zone's `id:` is its **component** routing key \
						— the `upload-complete` event names it — documented at the site as not \
						an element id; the empty scroll target is the document-top sentinel, not \
						a freehand element id.
						"""
				),
			]
		),
		Door(
			name: "stringModifierID",
			pattern: #"\.id\(\s*""#,
			note: """
				the `.id("literal")` modifier: a hand-authored element id applied at render. \
				11.0's spelling is the typed modifier (`.id(_ target: some DOMTarget)`, \
				`.id(_ token: IDToken)`, or `.region(...)`), whose id renders from the token.
				""",
			sample: #"let probe = Div { Text("x") }.id("probe")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIDesignSystem/SwiftUIControlsBridge.swift",
					count: 4,
					why: """
						four interpolated sub-element ids: the tab control's `\\(base)-\\(tabID)` is \
						the freehand pair U25c re-derives (its second spelling is the \
						`wiredControlAttributeList` registration, counted by `stringInitID`); the \
						stepper-button, date-picker-day and navbar-link suffixes derive from the \
						component's public `String? id` — the 10.x parameter the generic-ID slice \
						converts.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 8,
					why: """
						eight: five are the routed table controls' `.id("\\(base)-…")` attributes \
						(`select-all`, both `sort-\\(i)` branches, `select-…`, `expand-…`) that \
						U25c re-derives from one root token; three are tree-row, breadcrumb-item \
						and breadcrumb-ellipsis suffixes deriving from the component's public \
						`String? id` (10.x parameter, the generic-ID slice's conversion).
						"""
				),
			]
		),
		Door(
			name: "stringLabelFor",
			pattern: #"Label\([^)]*\bfor:\s*""#,
			note: """
				a form label bound to a string field name: the association is a hand-typed \
				string. 11.0 binds a `FieldID` (or the field's typed id token), so a label \
				and its control cannot disagree. hard zero.
				""",
			sample: #"let probe = Label("Name", for: "probe")"#,
			allowances: []
		),
		Door(
			name: "stringAriaRef",
			pattern: #"\.(?:labelledby|describedby|controls)\(\s*""#,
			note: """
				an aria relationship named by a string id. 11.0's spelling takes the \
				referenced target/token, so the reference is a compile-time identity rather \
				than a copy of another element's id. hard zero.
				""",
			sample: #"let probe = Div {}.labelledby("probe")"#,
			allowances: []
		),
		Door(
			name: "stringBehaviorTarget",
			pattern: #"\.(?:focusReturn|focusInto|drawerToggle|skipTarget|scrollTo)\(\s*""#,
			note: """
				a behaviour targeting an element by string id (focus return, focus into, \
				drawer toggle, skip target, scroll to). 11.0's behaviour doors take a \
				`DOMTarget`/`IDToken`, so the target cannot drift from the element it names. \
				hard zero.
				""",
			sample: #"let probe = Div {}.focusReturn("probe")"#,
			allowances: []
		),
		Door(
			name: "interpolatedChildID",
			pattern: #"\.id\(\s*"\\\([^)]+\)-"#,
			note: """
				a child element id built by string interpolation (`.id("\\(base)-suffix")`). \
				11.0's spelling is structural — `root.child("suffix").domID` over one token — \
				so a parent and its children share one derived identity instead of \
				concatenated names. the two remaining families are audited below.
				""",
			sample: #".id("\(child)-suffix")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIDesignSystem/SwiftUIControlsBridge.swift",
					count: 4,
					why: """
						every `.id("…")` in this file interpolates a base: `\\(id)-suffix`, \
						`\\(id)-day-\\(i)`, `\\(id)-link-\\(index)`, `\\(base)-\\(tabID)`. the tab pair \
						is U25c's (it is also the `wiredControlAttributeList` registration); the \
						other three append a structural suffix to the component's public \
						`String? id` — converting them rides on that parameter's typed \
						replacement.
						"""
				),
				Allowance(
					path: "Sources/WebUIDesignSystem/WebUIComponents.swift",
					count: 8,
					why: """
						every `.id("…")` here interpolates: the five routed table-control \
						attributes are U25c's; the tree-row, breadcrumb-item and \
						breadcrumb-ellipsis suffixes append to the component's public `String? \
						id` (10.x parameter — the generic-ID slice's conversion).
						"""
				),
			]
		),
		Door(
			name: "targetIDSplit",
			pattern: #"\.split\(separator:\s*"-"\)"#,
			note: """
				an id string split on a hyphen to recover structure. re-pointed from the \
				vacuous `targetID.split(` spelling (measured 0 at base): the live construct \
				is `split(separator: "-")`, and a future child id parsed out of a parent id \
				would reappear here. the one current use is the icon manifest's \
				`category-name` parse, not a component id.
				""",
			sample: #"let probe = targetID.split(separator: "-")"#,
			allowances: [
				Allowance(
					path: "Sources/WebUITool/Icons.swift",
					count: 1,
					why: """
						the icon manifest's `category-name` split: an icon name parsed into its \
						category and file name by the generator. it is a manifest name, not a \
						DOM target — the typed identifier surface never derives a child id by \
						splitting a string.
						"""
				),
			]
		),
		Door(
			name: "stringPageRegionID",
			pattern: #"pageRegionID"#,
			note: """
				the legacy string page-region constant. 11.0's door is \
				`WebUIServer.pageRegion` (`ServerRegion.page`), whose id renders from the \
				token; the string spelling survives only as the migration fallback and the \
				one fixture that still renders it.
				""",
			sample: #"let probe = WebUIServer.pageRegionID"#,
			allowances: [
				Allowance(
					path: "Sources/WebUIServer/WebUIServer.swift",
					count: 2,
					why: """
						the public legacy constant (`pageRegionID = "webui-page"`) and the \
						`pageRegionElement` fallback list that accepts it beside the typed token \
						while wave-2–4 pages migrate. the typed door is `pageRegion`; the \
						constant retires when the last page adopts \
						`.region(WebUIServer.pageRegion)`.
						"""
				),
				Allowance(
					path: "Sources/WebUISmokeTest/BehaviourFixturePage.swift",
					count: 1,
					why: """
						the behaviour fixture's `Div(id: WebUIServer.pageRegionID)` — the last \
						page still rendering the legacy region spelling; it moves to \
						`.region(WebUIServer.pageRegion)` with the constant's retirement.
						"""
				),
			]
		),
		Door(
			name: "stringPageScope",
			pattern: #"stylesheetURL\(\s*for:\s*""#,
			note: """
				a stylesheet shard named by a string page scope. 11.0's door is \
				`stylesheetURL(for: PageScope)`: a scope the build did not produce is a \
				compile error, not a silent fallback to the full sheet. the string overload \
				is deprecated and has no caller. hard zero.
				""",
			sample: #"let probe = DesignSystemAssets.stylesheetURL(for: "probe")"#,
			allowances: []
		),
		Door(
			name: "rawDeclHelper",
			pattern: #"func decl\("#,
			note: """
				a copy-pasted local `decl(…)` helper that hand-built a declaration fragment \
				outside the typed style surface. the 10.0 style doors replaced every one; a \
				new `func decl(` is a helper that escaped the type system. hard zero.
				""",
			sample: #"func decl(_ name: String) -> String { name }"#,
			allowances: []
		),
		Door(
			name: "canvasRGBA",
			pattern: #"RGBA8\(\s*r:"#,
			note: """
				a hardcoded canvas colour literal. the canvas renderers, the grid and document \
				workspaces, and the signature pad take their palette from `SurfacePalette` \
				(parity-pinned to `design-system.css`), so a raw `RGBA8(r:g:b:a:)` in those \
				targets is a colour that escaped the tokens. the palette's own declarations \
				live in `WebUIWire/SurfacePalette.swift`, outside this door's scope — it is \
				the door's source, not a violation.
				""",
			sample: #"let probe = RGBA8(r: 1, g: 2, b: 3, a: 4)"#,
			allowances: [],
			scope: [
				"Sources/WebUICanvas/",
				"Sources/WebUICanvaWorkspace/",
				"Sources/WebUICanvaWorkspaceIsland/",
				"Sources/WebUIWorkspaces/",
				"Sources/WebUIWorkspacesIsland/",
				"Sources/WebUISignaturePad/",
				"Sources/WebUISignatureIsland/",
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
		for file in files where door.scope.isEmpty || door.scope.contains(where: { file.path.hasPrefix($0) }) {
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

	/// the census covers exactly the doors the 10.0/11.0 plans retire.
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
		"stringInitID",
		"stringModifierID",
		"stringLabelFor",
		"stringAriaRef",
		"stringBehaviorTarget",
		"interpolatedChildID",
		"targetIDSplit",
		"stringPageRegionID",
		"stringPageScope",
		"rawDeclHelper",
		"canvasRGBA",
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
			let directory = door.scope.first ?? "Sources/"
			let probe = [SourceFile(path: directory + "__census_probe__.swift", text: door.sample)]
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

	/// the doors with no remaining use assert a hard zero, not an empty list.
	///
	/// spelled out rather than left to the empty allowlist, so deleting the door
	/// from the catalogue cannot turn "zero uses" into "not measured". the canvas
	/// colour door is scoped, so its zero is a zero over the canvas targets.
	@Test("the zero-target doors hold no allowances and no uses")
	func retiredDoorsAreAbsent() throws {
		let files = try Self.sourceFiles()
		for name in [
			"declaredIslandNames",
			"styledElementAttribute",
			"fragmentStringID",
			"stringLabelFor",
			"stringAriaRef",
			"stringBehaviorTarget",
			"stringPageScope",
			"rawDeclHelper",
			"canvasRGBA",
		] {
			let door = try #require(Self.doors.first { $0.name == name }, "door '\(name)' left the census")
			#expect(door.allowances.isEmpty, "door '\(name)' is a hard zero; it must not acquire allowances")
			let found = try Self.findings(of: door, in: files)
			#expect(found.isEmpty, "door '\(name)' came back: \(found.map(\.description).joined(separator: " | "))")
		}
	}

	/// the design-system half of the class door is a hard zero.
	///
	/// `classNameLiteral` keeps allowances where a lower layer cannot reach the
	/// generated `SheetClass` catalog (`WebUI`, `WebUIWire`, the showcase swatch
	/// family), but every design-system class is a declared token now: a literal
	/// there is a class that escaped the sheet's vocabulary. spelled out so the
	/// last `SwiftUIControlsBridge` allowance cannot quietly return.
	@Test("the design system speaks no string class literal")
	func designSystemHasNoClassNameLiteral() throws {
		let files = try Self.sourceFiles()
		let door = try #require(Self.doors.first { $0.name == "classNameLiteral" }, "the class door left the census")
		let found = try Self.findings(of: door, in: files)
			.filter { $0.path.hasPrefix("Sources/WebUIDesignSystem/") }
		#expect(
			found.isEmpty,
			"classNameLiteral came back in the design system: \(found.map(\.description).joined(separator: " | "))"
		)
	}
}
