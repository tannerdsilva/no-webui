import Foundation
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIWire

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
//   context chip        `<details data-preserve-open>` (WebUIDisclosure)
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
		[.id("res-layers"), .class(ClassName(ResidueClass.layers))]
	) {
		Element(
			.div,
			[
				.id("res-menu-a"),
				.behavior(DismissStack(layer: "a")),
				.class(ClassName(ResidueClass.menu)),
			]
		) {
			Element(.p) { Text("session menu — pinned, rename, delete") }
			Element(
				.button,
				[
					.id("res-open-b"),
					.type("button"),
					.data(name: "component-id", value: "res-open-b"),
					.data(name: "event", value: "click"),
				]
			) { Text("Open workspace menu") }
			Element(
				.button,
				[
					.id("res-menu-a-close"),
					.type("button"),
					.behavior(DismissStack(layer: "a")),
					.data(name: "component-id", value: "res-menu-a-close"),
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
			.id("res-menu-b"),
			.behavior(DismissStack(layer: "b")),
			.class(ClassName(ResidueClass.menu)),
		]
	) {
		Element(.p) { Text("workspace menu — settings, members") }
		Element(
			.button,
			[
				.id("res-menu-b-close"),
				.type("button"),
				.behavior(DismissStack(layer: "b")),
				.data(name: "component-id", value: "res-menu-b-close"),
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
			Element(.section, [.id("res-transcript")]) {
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
			Element(.nav, [.id("res-outline"), .aria([.label("outline")])]) {
				Heading("outline · data-scroll-to", level: .h2)
				for i in 1...3 {
					Element(
						.a,
						[.href("#res-sec-\(i)"), .behavior(ScrollTo(id: "res-sec-\(i)"))]
					) { Text("Section \(i)") }
				}
			}

			for i in 1...3 {
				Element(.section, [.id("res-sec-\(i)"), .class(ClassName(ResidueClass.section))]) {
					Heading("Section \(i)", level: .h2)
					for p in 1...10 {
						Paragraph("section \(i), paragraph \(p)")
					}
				}
			}

			// conversation rename · inline edit + refresh
			Element(.section, [.id("res-rename")]) {
				Heading("conversation rename · inline edit + refresh", level: .h2)
				Element(
					.form,
					[
						.id("res-rename-form"),
						.data(name: "prevent-enter", value: "false"),
					],
					control: ControlBinding(id: ComponentID("res-rename"), event: .submit) { event in
						var next = state.wrappedValue
						next.name = event.string("res-name") ?? next.name
						state.wrappedValue = next
						return .refresh
					}
				) {
					Element(
						.div,
						[
							.id("res-inline"),
							.behavior(InlineEdit()),
							.class(ClassName(ResidueClass.inline)),
						]
					) {
						Element(.span, [.id("res-rename-value")]) { Text(snapshot.name) }
						VoidElement(
							.input,
							[
								.id("res-name-input"),
								.name("res-name"),
								.type("text"),
								.value(snapshot.name),
								.aria([.label("conversation name")]),
							]
						)
						Element(.button, [.id("res-rename-save"), .type("submit")]) { Text("Save name") }
					}
				}
			}

			// kanban card rename · inline edit + refresh
			Element(.section, [.id("res-card")]) {
				Heading("kanban card rename · inline edit + refresh", level: .h2)
				Element(
					.form,
					[
						.id("res-card-form"),
						.data(name: "prevent-enter", value: "false"),
					],
					control: ControlBinding(id: ComponentID("res-card"), event: .submit) { event in
						var next = state.wrappedValue
						next.card = event.string("res-card-title") ?? next.card
						state.wrappedValue = next
						return .refresh
					}
				) {
					Element(
						.div,
						[
							.id("res-card-inline"),
							.behavior(InlineEdit()),
							.class(ClassName(ResidueClass.inline)),
						]
					) {
						Element(.span, [.id("res-card-value")]) { Text(snapshot.card) }
						VoidElement(
							.input,
							[
								.id("res-card-input"),
								.name("res-card-title"),
								.type("text"),
								.value(snapshot.card),
								.aria([.label("card title")]),
							]
						)
						Element(.button, [.id("res-card-save"), .type("submit")]) { Text("Save card") }
					}
				}
			}

			// session menus · dismiss stack (LIFO)
			Element(.section, [.id("res-menus")]) {
				Heading("session menus · dismiss stack (LIFO)", level: .h2)
				Element(
					.button,
					[.id("res-open-a"), .type("button")],
					control: ControlBinding(id: ComponentID("res-open-a")) { _ in
						.fragments([FragmentUpdate(id: "res-layers", html: residueMenuAHTML())])
					}
				) { Text("Open session menu") }
				Div(id: "res-layers", class: ClassName(ResidueClass.layers)) {}
				RenderPassHandlers(registrations: [
					(ComponentID("res-open-b"), { @Sendable _ in
						.fragments([FragmentUpdate.append(id: "res-layers", html: residueMenuBHTML(), before: "res-menu-a")])
					}),
					(ComponentID("res-menu-a-close"), { @Sendable _ in
						.fragments([FragmentUpdate(id: "res-menu-a", html: "")])
					}),
					(ComponentID("res-menu-b-close"), { @Sendable _ in
						.fragments([FragmentUpdate(id: "res-menu-b", html: "")])
					}),
				])
			}

			// disclosures · native details
			Element(.section, [.id("res-disclosures")]) {
				Heading("disclosures · native details", level: .h2)
				WebUIDisclosure("Context chip", id: "res-chip") { Text("the chip's content is native details content") }
				WebUIDisclosure("Session group", id: "res-group") { Text("three sessions, one summary") }
				WebUIDisclosure("Skill category", id: "res-skills") { Text("collapsed categories stay collapsed across a patch") }
				WebUIDisclosure("Chat row menu", id: "res-chat-row") { Text("rename · copy link · archive") }
			}

			// copy halves · data-copy + engine toast
			Element(.section, [.id("res-copy")]) {
				Heading("copy halves · data-copy + engine toast", level: .h2)
				Element(.pre) {
					Element(.code, [.id("res-code")]) { Text("echo hello") }
				}
				Element(
					.button,
					[.id("res-copy-btn"), .type("button"), .behavior(Clipboard(text: "echo hello"))]
				) { Text("Copy code") }
			}
		}
	}
}
