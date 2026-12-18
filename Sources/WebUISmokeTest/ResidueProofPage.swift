import Foundation
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIWire

// MARK: - the page's identity vocabulary

/// every dom region the residue proof renders, one declaration per element the
/// page writes or a patch replaces.
///
/// a case owns both spellings: `idToken` is the minted `i-<8 base36>` id the
/// element ships and `testID` is the readable hook it carries as `data-testid`
/// beside it. the proof page is what `designer/behaviour-probe.mjs`'s residue
/// group drives, so a selector names a hook and never a minted id.
@IDScope
enum ResidueRegion: String, TestHook {
	// MARK: residueMenuAHTML
	case resLayers = "res-layers"
	case resMenuA = "res-menu-a"
	case resOpenB = "res-open-b"
	case resMenuAClose = "res-menu-a-close"
	// MARK: residueMenuBHTML
	case resMenuB = "res-menu-b"
	case resMenuBClose = "res-menu-b-close"
	// MARK: ResiduePage.body
	case resTranscript = "res-transcript"
	case resOutline = "res-outline"
	case resRename = "res-rename"
	case resRenameForm = "res-rename-form"
	case resInline = "res-inline"
	case resRenameValue = "res-rename-value"
	case resNameInput = "res-name-input"
	case resRenameSave = "res-rename-save"
	case resCard = "res-card"
	case resCardForm = "res-card-form"
	case resCardInline = "res-card-inline"
	case resCardValue = "res-card-value"
	case resCardInput = "res-card-input"
	case resCardSave = "res-card-save"
	case resMenus = "res-menus"
	case resOpenA = "res-open-a"
	case resDisclosures = "res-disclosures"
	case resChip = "res-chip"
	case resGroup = "res-group"
	case resSkills = "res-skills"
	case resChatRow = "res-chat-row"
	case resCopy = "res-copy"
	case resCode = "res-code"
	case resCopyBtn = "res-copy-btn"
}

/// a hook whose name is data rather than a declaration: the three outline
/// sections are one loop, so their readable names come from the index.
struct ResidueMintedHook: TestHook {
	let testID: String
}

// the residue proof page: every §20 row expressed with zero consumer
// JavaScript — server fragments, typed behavior attributes, native HTML
// semantics (`<details>`), and typed render-time handlers. the proof is the
// page itself plus `designer/behaviour-probe.mjs`'s residue group, which
// asserts the served page carries no consumer script and that each row's
// interaction works in a real browser.
//
// the rows (and the expression each one proves):
//   transcript          server-rendered fragments
//   outline             server-rendered anchors + `data-scroll-to` (flash)
//   conversation rename `data-inline-edit` + native form submit + `.refresh`
//   kanban card rename  same shape, a second region
//   session menus       two `data-dismiss` layers, LIFO Escape ordering
//   context chip        `<details data-preserve-open>` (DisclosureGroup)
//   session group       `<details data-preserve-open>`
//   skill category      `<details data-preserve-open>`
//   chat-row menus      `data-dismiss` layer + disclosure
//   copy halves         `data-copy` (clipboard + engine toast)

// MARK: - classes

/// the class tokens this page's own rules dress.
///
/// none of these selectors is declared by `design-system.css`: the page's rules
/// live in `residueStyle` below, which the framework sheet knows nothing about.
/// so there is no `SheetClass` token to name — the generated catalog is the
/// shipped sheet's vocabulary, and spelling one of these through it would claim
/// a rule the sheet never declares — and a file-local `CSSClass` enum is the
/// sanctioned pattern: the strings are spelled once, here, and the page names
/// tokens. `.sheetClass(_:)` is deliberately not used either: that door resolves
/// to a sheet selector, so it marks the page `usesDesignSystem`, and this page
/// renders no design-system class.
enum ResidueClass: String, Sendable, CSSClass {
	/// the page shell: the centred column every section sits in.
	case page = "res"
	/// the menu layers' container, the patch target for both dismiss layers.
	case layers = "res-layers"
	/// one dismiss layer's panel.
	case menu = "res-menu"
	/// a scrolling section, tall enough for the outline to move.
	case section = "res-sec"
	/// the inline-edit row: a value span, a field and a save control.
	case inline = "res-inline"
	/// one transcript line. no sheet declares it — neither
	/// `design-system.css` nor the page's own block carries a `.res-msg` rule —
	/// so this token is the page's one piece of unstyled debt. the class stays
	/// because deleting an attribute is a byte change, and this slice's subject
	/// is the typed door, not the typography.
	case message = "res-msg"
}

// MARK: - state

/// the residue page's server-side state: the two renamed values, as one value
/// the render pass binds to.
struct ResidueState: Sendable {
	var name = "quarterly plan"
	var card = "ship the slice"
}

// MARK: - fragments

/// the first dismiss layer: a server-rendered menu with its own close control.
func residueMenuAHTML() -> String {
	Element(
		.div,
		[.id(ResidueRegion.resLayers), .testHook(ResidueRegion.resLayers), .class(ClassName(ResidueClass.layers))]
	) {
		Element(
			.div,
			[
				.id(ResidueRegion.resMenuA),
				.testHook(ResidueRegion.resMenuA),
				.behavior(DismissStack(layer: "a")),
				.class(ClassName(ResidueClass.menu)),
			]
		) {
			Element(.p) { Text("session menu — pinned, rename, delete") }
			Element(
				.button,
				[
					.id(ResidueRegion.resOpenB),
					.testHook(ResidueRegion.resOpenB),
					.type("button"),
					.data(name: "component-id", value: ComponentID(seed: "res-open-b").value),
					.data(name: "event", value: "click"),
				]
			) { Text("Open workspace menu") }
			Element(
				.button,
				[
					.id(ResidueRegion.resMenuAClose),
					.testHook(ResidueRegion.resMenuAClose),
					.type("button"),
					.behavior(DismissStack(layer: "a")),
					.data(name: "component-id", value: ComponentID(seed: "res-menu-a-close").value),
					.data(name: "event", value: "click"),
				]
			) { Text("Close menu") }
		}
	}.markup.html
}

/// the second layer: opened later, rendered first, so document order and LIFO
/// disagree and the probe can tell which ordering the engine built.
func residueMenuBHTML() -> String {
	Element(
		.div,
		[
			.id(ResidueRegion.resMenuB),
			.testHook(ResidueRegion.resMenuB),
			.behavior(DismissStack(layer: "b")),
			.class(ClassName(ResidueClass.menu)),
		]
	) {
		Element(.p) { Text("workspace menu — settings, members") }
		Element(
			.button,
			[
				.id(ResidueRegion.resMenuBClose),
				.testHook(ResidueRegion.resMenuBClose),
				.type("button"),
				.behavior(DismissStack(layer: "b")),
				.data(name: "component-id", value: ComponentID(seed: "res-menu-b-close").value),
				.data(name: "event", value: "click"),
			]
		) { Text("Close workspace menu") }
	}.markup.html
}

// MARK: - page

/// the page's own layout: enough height for the outline to scroll, and no
/// dependency on the framework sheet's cascade.
let residueStyle: String = """
	<style>
	body { margin: 0; font-family: system-ui, sans-serif; }
	.res { max-width: 56rem; margin: 0 auto; padding: 16px; }
	.res h1 { font-size: 1.4rem; margin: 0 0 8px; }
	.res h2 { font-size: 1rem; margin: 24px 0 8px; }
	.res nav a { margin-right: 12px; }
	.res-sec { min-height: 320px; }
	.res-menu { border: 1px solid #888; padding: 8px; margin: 8px 0; }
	.res-layers { display: block; }
	.res-inline { display: flex; gap: 8px; align-items: center; }
	</style>
	"""

/// the whole page as a stateful scene: a pure function of ``ResidueState``
/// rendered from the pass's binding.
struct ResiduePage: SceneStatefulPage {
	typealias State = ResidueState

	/// the proof page's state belongs to the process: a rename lands in one
	/// store, and a refresh re-renders the page from it.
	static let store = Store(ResidueState())

	func initialState() -> ResidueState { ResidueState() }

	static func document(_ body: String, _ runtime: RuntimeConfig) -> String {
		WebUIDocument(
			title: "Residue proof",
			body: { Raw(.trusted(body)) },
			head: residueStyle,
			clientMode: ClientBoot(config: RuntimeConfig(renderToken: runtime.renderToken))
		).markup.html
	}

	@ViewBuilder
	func body(_ state: Binding<ResidueState>) -> some View {
		let snapshot = state.wrappedValue
		Element(.main, [.class(ClassName(ResidueClass.page))]) {
			Heading("Residue proof — zero consumer JavaScript", level: .h1)

			// transcript · server-rendered fragments
			Element(.section, [.id(ResidueRegion.resTranscript), .testHook(ResidueRegion.resTranscript)]) {
				Heading("transcript · server fragments", level: .h2)
				for (who, text) in [
					("reader", "the transcript is server-rendered."),
					("assistant", "every message is a fragment."),
					("reader", "no client script builds these."),
				] {
					Div(class: ClassName(ResidueClass.message)) {
						Element(.strong) { Text(who) }
						Text(" — \(text)")
					}
				}
			}

			// outline · server-rendered anchors + data-scroll-to
			Element(.nav, [.id(ResidueRegion.resOutline), .testHook(ResidueRegion.resOutline), .aria([.label("outline")])]) {
				Heading("outline · data-scroll-to", level: .h2)
				for i in 1...3 {
					let section = MintedDOMTarget("res-sec-\(i)")
					Element(
						.a,
						[.href("#" + section.idToken), .behavior(ScrollTo(id: section))]
					) { Text("Section \(i)") }
				}
			}

			for i in 1...3 {
				let section = MintedDOMTarget("res-sec-\(i)")
				Element(.section, [.id(section), .testHook(ResidueMintedHook(testID: "res-sec-\(i)")), .class(ClassName(ResidueClass.section))]) {
					Heading("Section \(i)", level: .h2)
					for p in 1...10 {
						Paragraph("section \(i), paragraph \(p)")
					}
				}
			}

			// conversation rename · inline edit + refresh
			Element(.section, [.id(ResidueRegion.resRename), .testHook(ResidueRegion.resRename)]) {
				Heading("conversation rename · inline edit + refresh", level: .h2)
				Element(
					.form,
					[
						.id(ResidueRegion.resRenameForm),
						.testHook(ResidueRegion.resRenameForm),
						.data(name: "prevent-enter", value: "false"),
					],
					control: ControlBinding(id: ComponentID(seed: "res-rename"), event: .submit) { event in
						var next = state.wrappedValue
						next.name = event.string("res-name") ?? next.name
						state.wrappedValue = next
						return .refresh
					}
				) {
					Element(
						.div,
						[
							.id(ResidueRegion.resInline),
							.testHook(ResidueRegion.resInline),
							.behavior(InlineEdit()),
							.class(ClassName(ResidueClass.inline)),
						]
					) {
						Element(.span, [.id(ResidueRegion.resRenameValue), .testHook(ResidueRegion.resRenameValue)]) { Text(snapshot.name) }
						VoidElement(
							.input,
							[
								.id(ResidueRegion.resNameInput),
								.testHook(ResidueRegion.resNameInput),
								.name("res-name"),
								.type("text"),
								.value(snapshot.name),
								.aria([.label("conversation name")]),
							]
						)
						Element(.button, [.id(ResidueRegion.resRenameSave), .testHook(ResidueRegion.resRenameSave), .type("submit")]) { Text("Save name") }
					}
				}
			}

			// kanban card rename · inline edit + refresh
			Element(.section, [.id(ResidueRegion.resCard), .testHook(ResidueRegion.resCard)]) {
				Heading("kanban card rename · inline edit + refresh", level: .h2)
				Element(
					.form,
					[
						.id(ResidueRegion.resCardForm),
						.testHook(ResidueRegion.resCardForm),
						.data(name: "prevent-enter", value: "false"),
					],
					control: ControlBinding(id: ComponentID(seed: "res-card"), event: .submit) { event in
						var next = state.wrappedValue
						next.card = event.string("res-card-title") ?? next.card
						state.wrappedValue = next
						return .refresh
					}
				) {
					Element(
						.div,
						[
							.id(ResidueRegion.resCardInline),
							.testHook(ResidueRegion.resCardInline),
							.behavior(InlineEdit()),
							.class(ClassName(ResidueClass.inline)),
						]
					) {
						Element(.span, [.id(ResidueRegion.resCardValue), .testHook(ResidueRegion.resCardValue)]) { Text(snapshot.card) }
						VoidElement(
							.input,
							[
								.id(ResidueRegion.resCardInput),
								.testHook(ResidueRegion.resCardInput),
								.name("res-card-title"),
								.type("text"),
								.value(snapshot.card),
								.aria([.label("card title")]),
							]
						)
						Element(.button, [.id(ResidueRegion.resCardSave), .testHook(ResidueRegion.resCardSave), .type("submit")]) { Text("Save card") }
					}
				}
			}

			// session menus · dismiss stack (LIFO)
			Element(.section, [.id(ResidueRegion.resMenus), .testHook(ResidueRegion.resMenus)]) {
				Heading("session menus · dismiss stack (LIFO)", level: .h2)
				Element(
					.button,
					[.id(ResidueRegion.resOpenA), .testHook(ResidueRegion.resOpenA), .type("button")],
					control: ControlBinding(id: ComponentID(seed: "res-open-a")) { _ in
						.fragments([FragmentUpdate(FragmentPatch.replace(ResidueRegion.resLayers) { Raw(.trusted(residueMenuAHTML())) })])
					}
				) { Text("Open session menu") }
				Div(id: ResidueRegion.resLayers.idToken, class: ClassName(ResidueClass.layers)) {}.testHook(ResidueRegion.resLayers)
				RenderPassHandlers(registrations: [
					(ComponentID(seed: "res-open-b"), { @Sendable _ in
						.fragments([FragmentUpdate(FragmentPatch.append(ResidueRegion.resLayers, before: ResidueRegion.resMenuA) { Raw(.trusted(residueMenuBHTML())) })])
					}),
					(ComponentID(seed: "res-menu-a-close"), { @Sendable _ in
						.fragments([FragmentUpdate(FragmentPatch.replace(ResidueRegion.resMenuA) { Raw(.trusted("")) })])
					}),
					(ComponentID(seed: "res-menu-b-close"), { @Sendable _ in
						.fragments([FragmentUpdate(FragmentPatch.replace(ResidueRegion.resMenuB) { Raw(.trusted("")) })])
					}),
				])
			}

			// disclosures · native details
			Element(.section, [.id(ResidueRegion.resDisclosures), .testHook(ResidueRegion.resDisclosures)]) {
				Heading("disclosures · native details", level: .h2)
				DisclosureGroup("Context chip", id: ResidueRegion.resChip.idToken) { Text("the chip's content is native details content") }.testHook(ResidueRegion.resChip)
				DisclosureGroup("Session group", id: ResidueRegion.resGroup.idToken) { Text("three sessions, one summary") }.testHook(ResidueRegion.resGroup)
				DisclosureGroup("Skill category", id: ResidueRegion.resSkills.idToken) { Text("collapsed categories stay collapsed across a patch") }.testHook(ResidueRegion.resSkills)
				DisclosureGroup("Chat row menu", id: ResidueRegion.resChatRow.idToken) { Text("rename · copy link · archive") }.testHook(ResidueRegion.resChatRow)
			}

			// copy halves · data-copy + engine toast
			Element(.section, [.id(ResidueRegion.resCopy), .testHook(ResidueRegion.resCopy)]) {
				Heading("copy halves · data-copy + engine toast", level: .h2)
				Element(.pre) {
					Element(.code, [.id(ResidueRegion.resCode), .testHook(ResidueRegion.resCode)]) { Text("echo hello") }
				}
				Element(
					.button,
					[.id(ResidueRegion.resCopyBtn), .testHook(ResidueRegion.resCopyBtn), .type("button"), .behavior(Clipboard(text: "echo hello"))]
				) { Text("Copy code") }
			}
		}
	}
}
