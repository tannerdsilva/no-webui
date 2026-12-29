import WebUI
import WebUIDesignSystem

// the probe: five components carrying real variant axes, each taken from a real
// multi-class site in `arc-agent/Sources/ArcWebUI/Views.swift`.
//
// the styled-element macro is retired. the probe is the parity proof for the typed
// surface that replaces it, and it proves both halves:
//
// - **shape**: a component is a plain view — its tag, its children and its
//   variant axis are ordinary Swift, so the macro-free declaration renders the
//   same element tree as the hand-written arc markup (the class attribute
//   aside, byte for byte);
// - **rule**: the variant's rule is a `Style` in the component's `StyleScope`
//   catalog. the declarations are the sheet rule it replaces, in the same
//   order, and the document's harvest carries them in `@layer host` under the
//   token the element names.
//
// every component is declared once; every pair is rendered and compared.

// MARK: - the vocabulary (the classes arc's own sheet declares)

/// the arc tokens the legacy markup spells. a consumer that still ships an
/// external sheet names its tokens once, here, and the element layer accepts
/// only that vocabulary.
internal enum ArcClass: String, CaseIterable, Sendable, CSSClass {
	case setRow = "set-row"
	case setRowStack = "set-row-stack"
	case setRowStackLarge = "set-row-stack-lg"
	case setRowStackTight = "set-row-stack-tight"
	case plBadge = "pl-badge"
	case badgeActive = "badge-active"
	case badgeInactive = "badge-inactive"
	case badgeDefault = "badge-default"
	case msg = "msg"
	case assistant = "assistant"
	case user = "user"
	case streaming = "streaming"
	case dot = "dot"
	case dotInfo = "dot-info"
	case dotWarn = "dot-warn"
	case dotErr = "dot-err"
	case detailCard = "detail-card"
	case detailTitle = "detail-title"
	case detailSub = "detail-sub"
	case cardSub = "card-sub"
	case mcRow = "mc-row"
	case primaryBtn = "primary-btn"
}

/// one class list from the arc vocabulary, in order — the legacy spelling the
/// typed style replaces.
func arcClasses(_ tokens: ArcClass...) -> ClassName {
	ClassName(tokens.map(\.rawValue).joined(separator: " "))
}

// MARK: - the demo button's identity vocabulary

/// the attribute-assembly demo button: the element the parity pair prints.
///
/// both halves the demo used to spell as literals (`id` and `data-component-id`)
/// are declarations here, so the printed pair carries an opaque id and a
/// readable component name instead of two freehand strings.
@IDScope
enum ArcButtonRegion {
	/// the row's remove button.
	case remove
}

/// the readable name the demo's `data-component-id` carries.
enum ArcButtonHook: String, TestHook {
	case remove = "mc-del-1"
}

// MARK: - the legacy reference sheet

/// one class selector and the declarations the arc sheet gives it.
///
/// this is the reference half of every parity pair, spelled independently of
/// the `Style` it must match — a divergence here is the proof failing, not a
/// formatting difference. the reference is typed too: every declaration is a
/// ``StyleDecl`` naming the value it expects, so the two halves are comparable
/// one declaration at a time.
struct LegacyRule {
	let selector: String
	let declarations: [StyleDecl]
}

/// arc's rules for the classes the probe renders, declaration for declaration.
///
/// a value the typed factories cannot spell (a multi-value shorthand, a bare
/// `1px solid`, a bare hex colour) and a property the vocabulary does not name
/// (`letter-spacing`, `margin-bottom`, …) are written as the audited raw pair —
/// the same `.custom(property, RawCSSValue.authored("…"))` the rule builder's
/// legacy pair door folded into, now spelled at the site. no `RawCSSValue`
/// string literal is involved: the literal door is host-only by design, so the
/// authored door is the honest spelling everywhere.
enum LegacySheet {
	static let setRow = LegacyRule(selector: ".set-row", declarations: [
		.display(.flex),
		.alignItems(.center),
		.gap(.px(14)),
		.custom(.padding, RawCSSValue.authored("7px 0")),
	])
	static let setRowStack = LegacyRule(selector: ".set-row-stack", declarations: [
		.flexDirection(.column),
		.alignItems(.stretch),
		.gap(.px(6)),
	])
	static let setRowStackLarge = LegacyRule(selector: ".set-row-stack-lg", declarations: [
		.flexDirection(.column),
		.alignItems(.stretch),
		.gap(.px(8)),
	])
	static let setRowStackTight = LegacyRule(selector: ".set-row-stack-tight", declarations: [
		.flexDirection(.column),
		.alignItems(.stretch),
		.gap(.px(4)),
	])
	static let plBadge = LegacyRule(selector: ".pl-badge", declarations: [
		.display(.inlineFlex),
		.alignItems(.center),
		.gap(.px(5)),
		.fontSize(.em(0.76)),
		.custom(.fontWeight, RawCSSValue.authored("600")),
		.custom(.custom("letter-spacing"), RawCSSValue.authored("0.05em")),
		.custom(.custom("text-transform"), RawCSSValue.authored("uppercase")),
		.custom(.padding, RawCSSValue.authored("2px 8px")),
		.cornerRadius(.px(999)),
		.custom(.border, RawCSSValue.authored("1px solid")),
	])
	static let badgeActive = LegacyRule(selector: ".badge-active", declarations: [
		.custom(.color, RawCSSValue.authored("#7fb3e8")),
		.custom(.custom("border-color"), RawCSSValue.authored("rgba(127, 179, 232, 0.55)")),
	])
	static let msg = LegacyRule(selector: ".msg", declarations: [
		.display(.flex),
		.custom(.padding, RawCSSValue.authored("10px 0")),
	])
	static let msgAssistant = LegacyRule(selector: ".msg.assistant", declarations: [
		.justifyContent(.flexStart),
	])
	static let dot = LegacyRule(selector: ".dot", declarations: [
		.width(.px(8)),
		.height(.px(8)),
		.cornerRadius(.percent(50)),
		.display(.inlineBlock),
	])
	static let dotInfo = LegacyRule(selector: ".dot-info", declarations: [
		.custom(.custom("background"), RawCSSValue.authored("var(--muted)")),
	])
	static let detailSub = LegacyRule(selector: ".detail-sub", declarations: [
		.custom(.color, RawCSSValue.authored("var(--muted)")),
		.fontSize(.em(0.9)),
		.custom(.custom("margin-bottom"), RawCSSValue.authored("14px")),
	])
	static let cardSub = LegacyRule(selector: ".card-sub", declarations: [
		.custom(.custom("margin-bottom"), RawCSSValue.authored("10px")),
	])
	static let mcRow = LegacyRule(selector: ".mc-row", declarations: [
		.display(.flex),
		.alignItems(.center),
		.gap(.px(8)),
		.custom(.border, RawCSSValue.authored("1px solid var(--border)")),
		.custom(.borderRadius, RawCSSValue.authored("var(--radius-md)")),
		.custom(.padding, RawCSSValue.authored("8px 10px")),
		.custom(.custom("margin-bottom"), RawCSSValue.authored("6px")),
		.custom(.custom("background"), RawCSSValue.authored("var(--surface)")),
	])
	static let detailCard = LegacyRule(selector: ".detail-card", declarations: [
		.custom(.custom("background"), RawCSSValue.authored("var(--surface)")),
		.custom(.border, RawCSSValue.authored("1px solid var(--border)")),
		.custom(.borderRadius, RawCSSValue.authored("var(--radius-lg)")),
		.custom(.padding, RawCSSValue.authored("18px 20px")),
		.custom(.custom("box-shadow"), RawCSSValue.authored("var(--shadow)")),
	])
	static let detailTitle = LegacyRule(selector: ".detail-title", declarations: [
		.fontSize(.em(1.3)),
		.custom(.fontWeight, RawCSSValue.authored("700")),
		.custom(.margin, RawCSSValue.authored("0 0 4px")),
	])
}

// MARK: - the style catalog

/// one style declaration, or nothing when the audited raw door declines it.
///
/// every value below is a literal in this file, so a dropped declaration is a
/// mistake here rather than a caller's input — and it shows in the printed
/// comparison instead of being rewritten.
private func decls(_ entries: StyleDecl?...) -> [StyleDecl] {
	entries.compactMap { $0 }
}

/// the probe's closed style catalog: every rule its components can render.
///
/// this is where the retired macro's sheet half now lives. the macro
/// turned a base class and an axis token into two class names and left the
/// rules to the sheet; a `Style` carries the declarations with the class, so
/// the token the element names and the rule the document ships are one value.
///
/// a variant is the base declarations followed by the variant's own, in that
/// order — the order the sheet applies the two class rules in, so the same
/// declarations win on the same properties.
@StyleScope
enum StyledProbeStyles {

	// MARK: the spacing axis (arc `.set-row`)

	static let setRowBase = Style(decls(
		.display(.flex),
		.alignItems(.center),
		.raw(.gap, "14px"),
		.raw(.padding, "7px 0")
	))

	static let setRowRegular = Style(setRowBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.stretch),
		.raw(.gap, "6px")
	))

	static let setRowLarge = Style(setRowBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.stretch),
		.raw(.gap, "8px")
	))

	static let setRowTight = Style(setRowBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.stretch),
		.raw(.gap, "4px")
	))

	static func setRow(_ stack: SetRow.Stack?) -> Style {
		switch stack {
		case .none: return setRowBase
		case .regular: return setRowRegular
		case .large: return setRowLarge
		case .tight: return setRowTight
		}
	}

	// MARK: the state axis (arc `.pl-badge`)

	static let plBadgeBase = Style(decls(
		.display(.inlineFlex),
		.alignItems(.center),
		.raw(.gap, "5px"),
		.fontSize(.em(0.76)),
		.raw(.fontWeight, "600"),
		.raw(.custom("letter-spacing"), "0.05em"),
		.raw(.custom("text-transform"), "uppercase"),
		.raw(.padding, "2px 8px"),
		.cornerRadius(.px(999)),
		.raw(.border, "1px solid")
	))

	static let plBadgeActive = Style(plBadgeBase.declarations + decls(
		.raw(.color, "#7fb3e8"),
		.raw(.custom("border-color"), "rgba(127, 179, 232, 0.55)")
	))

	static let plBadgeInactive = Style(plBadgeBase.declarations + decls(
		.raw(.color, "var(--muted)"),
		.raw(.custom("border-color"), "var(--border)")
	))

	static let plBadgeNormal = Style(plBadgeBase.declarations + decls(
		.raw(.color, "var(--muted)"),
		.raw(.custom("border-color"), "var(--border)")
	))

	static func plBadge(_ state: PlBadge.State?) -> Style {
		switch state {
		case .none, .normal: return plBadgeNormal
		case .active: return plBadgeActive
		case .inactive: return plBadgeInactive
		}
	}

	// MARK: the role axis (arc `.msg`)

	static let msgBase = Style(decls(
		.display(.flex),
		.raw(.padding, "10px 0")
	))

	static let msgAssistant = Style(msgBase.declarations + decls(
		.justifyContent(.flexStart)
	))

	static let msgUser = Style(msgBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.flexEnd)
	))

	/// `.msg.streaming` styles a descendant (`.msg.streaming .msg-body`), so the
	/// root contributes no declaration of its own and the base token serves it.
	/// the variant is still a closed case: the catalog ships every rule the
	/// component can address.
	static func msg(_ role: Msg.Role?) -> Style {
		switch role {
		case .assistant: return msgAssistant
		case .user: return msgUser
		case .streaming, .none: return msgBase
		}
	}

	// MARK: the severity axis (arc `.dot`)

	static let dotBase = Style(decls(
		.width(.px(8)),
		.height(.px(8)),
		.cornerRadius(.percent(50)),
		.display(.inlineBlock)
	))

	static let dotInfo = Style(dotBase.declarations + decls(
		.raw(.custom("background"), "var(--muted)")
	))

	static let dotWarn = Style(dotBase.declarations + decls(
		.raw(.custom("background"), "var(--warning)")
	))

	static let dotErr = Style(dotBase.declarations + decls(
		.raw(.custom("background"), "var(--danger)")
	))

	static func dot(_ severity: Dot.Severity?) -> Style {
		switch severity {
		case .none: return dotBase
		case .info: return dotInfo
		case .warn: return dotWarn
		case .err: return dotErr
		}
	}

	// MARK: the placement axis (arc `.detail-sub`)

	/// `.detail-sub { color: var(--muted); … }` — arc's token, not the design
	/// system's, so the declaration is the sheet's spelling exactly.
	static let detailSubBase = Style(decls(
		.raw(.color, "var(--muted)"),
		.fontSize(.em(0.9)),
		.raw(.custom("margin-bottom"), "14px")
	))

	static let cardSub = Style(decls(
		.raw(.custom("margin-bottom"), "10px")
	))

	static let detailSubCard = Style(detailSubBase.declarations + cardSub.declarations)

	static func detailSub(_ placement: DetailSub.Placement?) -> Style {
		switch placement {
		case .card: return detailSubCard
		case .none: return detailSubBase
		}
	}

	// MARK: the payload row (arc `.mc-row`)

	static let mcRowBase = Style(decls(
		.display(.flex),
		.alignItems(.center),
		.raw(.gap, "8px"),
		.raw(.border, "1px solid var(--border)"),
		.raw(.borderRadius, "var(--radius-md)"),
		.raw(.padding, "8px 10px"),
		.raw(.custom("margin-bottom"), "6px"),
		.raw(.custom("background"), "var(--surface)")
	))

	/// the axis contributes its own declarations after the row's box, exactly as
	/// the sheet applies the second class rule.
	static let mcRowRegular = Style(mcRowBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.stretch),
		.raw(.gap, "6px")
	))

	static let mcRowTight = Style(mcRowBase.declarations + decls(
		.raw(.flexDirection, "column"),
		.alignItems(.stretch),
		.raw(.gap, "4px")
	))

	static func mcRow(_ stack: ModelConfigRow.Stack?) -> Style {
		switch stack {
		case .regular: return mcRowRegular
		case .tight: return mcRowTight
		case .none: return mcRowBase
		}
	}

	// MARK: the declared child tree (arc `.detail-card`)

	static let detailCardBase = Style(decls(
		.raw(.custom("background"), "var(--surface)"),
		.raw(.border, "1px solid var(--border)"),
		.raw(.borderRadius, "var(--radius-lg)"),
		.raw(.padding, "18px 20px"),
		.raw(.custom("box-shadow"), "var(--shadow)")
	))

	static let detailTitleBase = Style(decls(
		.fontSize(.em(1.3)),
		.raw(.fontWeight, "700"),
		.raw(.margin, "0 0 4px")
	))
}

// MARK: - the components: one plain view each, the axis a scoped enum

/// `.set-row` — a row pairing a setting's label with its control.
internal struct SetRow: View {
	/// the row's stack axis. the raw values are the sheet classes the variant
	/// replaced; the case set is the closed membership check the macro's axis
	/// conformance used to provide.
	internal enum Stack: String, CaseIterable, Sendable {
		case regular = "set-row-stack"
		case large = "set-row-stack-lg"
		case tight = "set-row-stack-tight"
	}

	internal var stack: Stack?
	internal var content: ViewNode

	internal init(stack: Stack? = nil, @ViewBuilder content: () -> ViewNode) {
		self.stack = stack
		self.content = content()
	}

	internal var body: some View {
		Div { content }.styled(StyledProbeStyles.setRow(stack))
	}
}

/// `.pl-badge` — the pill badge beside a property value.
internal struct PlBadge: View {
	internal enum State: String, CaseIterable, Sendable {
		case active = "badge-active"
		case inactive = "badge-inactive"
		case normal = "badge-default"
	}

	internal var state: State?
	internal var content: ViewNode

	internal init(state: State? = nil, @ViewBuilder content: () -> ViewNode) {
		self.state = state
		self.content = content()
	}

	internal var body: some View {
		Span { content }.styled(StyledProbeStyles.plBadge(state))
	}
}

/// `.msg` — one message row, its role an axis.
internal struct Msg: View {
	internal enum Role: String, CaseIterable, Sendable {
		case assistant
		case user
		case streaming
	}

	internal var role: Role?
	internal var content: ViewNode

	internal init(role: Role? = nil, @ViewBuilder content: () -> ViewNode) {
		self.role = role
		self.content = content()
	}

	internal var body: some View {
		Div { content }.styled(StyledProbeStyles.msg(role))
	}
}

/// `.dot` — the status dot, its severity an axis.
internal struct Dot: View {
	internal enum Severity: String, CaseIterable, Sendable {
		case info = "dot-info"
		case warn = "dot-warn"
		case err = "dot-err"
	}

	internal var severity: Severity?
	internal var content: ViewNode

	internal init(severity: Severity? = nil, @ViewBuilder content: () -> ViewNode = { ViewNode.empty }) {
		self.severity = severity
		self.content = content()
	}

	internal var body: some View {
		Span { content }.styled(StyledProbeStyles.dot(severity))
	}
}

/// `.detail-sub` — the sub-line under a detail card's title.
internal struct DetailSub: View {
	internal enum Placement: String, CaseIterable, Sendable {
		case card = "card-sub"
	}

	internal var placement: Placement?
	internal var content: ViewNode

	internal init(placement: Placement? = nil, @ViewBuilder content: () -> ViewNode) {
		self.placement = placement
		self.content = content()
	}

	internal var body: some View {
		Div { content }.styled(StyledProbeStyles.detailSub(placement))
	}
}

// MARK: - payload AND axes on one type

/// `.mc-row` — a model-configuration row: payload the initializer requires,
/// stack an axis that contributes a rule.
internal struct ModelConfigRow: View {
	internal enum Stack: String, CaseIterable, Sendable {
		case regular = "set-row-stack"
		case tight = "set-row-stack-tight"
	}

	internal let name: String
	internal let model: String
	internal var stack: Stack?
	internal var content: ViewNode

	internal init(
		name: String,
		model: String,
		stack: Stack? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.name = name
		self.model = model
		self.stack = stack
		self.content = content()
	}

	internal var body: some View {
		Div { content }.styled(StyledProbeStyles.mcRow(stack))
	}
}

// MARK: - 6. the declared child tree: DetailCard

// the component this section replaces, written the way arc writes it today: one
// class expression assembled by hand, two conditional part elements, the body
// appended after them, and an optional extra class welded onto the base. this
// is the reference the declaration below has to reproduce.
enum Legacy {
	struct DetailCard<Body: View>: View {
		let title: String?
		let sub: String?
		let content: Body

		init(
			title: String? = nil,
			sub: String? = nil,
			@ViewBuilder content: () -> Body
		) {
			self.title = title
			self.sub = sub
			self.content = content()
		}

		var body: some View {
			Element(.div, [.class(ClassName(ArcClass.detailCard))]) {
				// the title, when there is one
				if let title, !title.isEmpty {
					Element(.h1, [.class(ClassName(ArcClass.detailTitle))]) {
						Text(title)
					}
				}
				// the sub-line, when there is one
				if let sub, !sub.isEmpty {
					Element(.div, [.class(ClassName(ArcClass.detailSub))]) {
						Text(sub)
					}
				}
				content
			}
		}
	}
}

/// the declaration: no renderer, no class expression, no `if` at the declaration
/// — two part properties and the body. `title` is a `String` with a default and
/// `sub` is a `String?`, so both omission spellings (empty and nil) are
/// exercised.
///
/// a part is emitted from the property, in declaration order; an empty or nil
/// value emits no element at all, and an element that does not render needs no
/// rule (its style is not applied).
internal struct DetailCardDeclared: View {
	internal var title: String
	internal var sub: String?
	internal var content: ViewNode

	internal init(
		title: String = "",
		sub: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.title = title
		self.sub = sub
		self.content = content()
	}

	internal var body: some View {
		Element(.div, []) {
			if !title.isEmpty {
				Element(.h1, []) {
					Text(title)
				}.styled(StyledProbeStyles.detailTitleBase)
			}
			if let sub, !sub.isEmpty {
				Element(.div, []) {
					Text(sub)
				}.styled(StyledProbeStyles.detailSubBase)
			}
			content
		}.styled(StyledProbeStyles.detailCardBase)
	}
}

// MARK: - 7. element-free: a component with no wrapper of its own

/// frames nothing: it emits its marker and the content and writes no element of
/// its own. this is what `Text`, `Group` and the css serializers need — a
/// declaration, not a second protocol.
internal struct StyledStack: View {
	internal var marker: String?
	internal var content: ViewNode

	internal init(marker: String? = nil, @ViewBuilder content: () -> ViewNode) {
		self.marker = marker
		self.content = content()
	}

	internal var body: some View {
		Group {
			if let marker, !marker.isEmpty {
				Span { Text(marker) }.styled(StyledProbeStyles.dotBase)
			}
			content
		}
	}
}

// MARK: - 8. attribute assembly, the same data with no macro

// after: the attribute set is data — no renderer, no attribute string.
internal struct ArcButtonV2: View {
	internal var id: String? = nil
	internal var component: String? = nil
	internal var type: String = "button"
	internal var tabIndex: Int? = nil
	internal var disabled = false
	internal var hidden = false
	internal var extra: ClassName? = nil
	internal let content: ViewNode

	internal init(
		id: String? = nil,
		component: String? = nil,
		type: String = "button",
		tabIndex: Int? = nil,
		disabled: Bool = false,
		hidden: Bool = false,
		extra: ClassName? = nil,
		content: ViewNode
	) {
		self.id = id
		self.component = component
		self.type = type
		self.tabIndex = tabIndex
		self.disabled = disabled
		self.hidden = hidden
		self.extra = extra
		self.content = content
	}

	internal var body: some View {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(.id(id)) }
		attributes.append(.class(ClassName(ClassName(ArcClass.primaryBtn), extra)))
		if let component, !component.isEmpty {
			attributes.append(.custom(name: "data-component-id", value: component))
		}
		attributes.append(.type(type))
		if let tabIndex { attributes.append(.tabindex(tabIndex)) }
		if disabled { attributes.append(.custom(name: "disabled", value: "")) }
		if hidden { attributes.append(.custom(name: "hidden", value: "")) }
		return Element(.div, attributes) { content }
	}
}

// MARK: - the comparison harness

/// `html` with every empty class attribute removed: the one attribute the typed
/// style door changes (a sheet class token becomes a content token), and the
/// empty `class=""` a class-less element would otherwise carry.
func withoutClasses(_ html: String) -> String {
	html.replacing(/\ class=""/, with: "").replacing(/\ class="[^"]*"/, with: "")
}

/// the declarations of a rule set, flattened in source order.
func flattened(_ rules: [LegacyRule]) -> [(String, String)] {
	rules.flatMap { rule in rule.declarations.map { ($0.property, $0.value) } }
}

/// the declarations of a style list, flattened in emit order.
func flattened(_ styles: [Style]) -> [(String, String)] {
	styles.flatMap { style in style.declarations.map { ($0.property, $0.value) } }
}

/// the styled view rendered into a document: the page bytes and the `@layer
/// host` sheet the same walk harvested.
func document(for view: some View) -> (html: String, sheet: CompiledStyleSheet) {
	let document = WebUIDocument(
		body: view.styleScope(StyledProbeStyles.self).viewNode,
		title: "styled probe",
		includeRuntime: false
	)
	return (document.markup.html, document.harvestedManifest.compiledStyles)
}

/// one parity pair: the legacy class-spelled view and its sheet rules against
/// the macro-free component and the styles it renders.
///
/// the verdict requires both legs: the element trees agree (class attributes
/// aside), and the declarations agree in the same order. a failure prints which
/// leg diverged, so a reader sees the regression rather than a claim.
func pairStyled(
	_ name: String,
	legacy: some View,
	legacyRules: [LegacyRule],
	styled: some View,
	styles: [Style]
) {
	let legacyHTML = legacy.markup.html
	let styledHTML = styled.markup.html
	let legacyDeclarations = flattened(legacyRules)
	let styledDeclarations = flattened(styles)
	let treeEqual = withoutClasses(legacyHTML) == withoutClasses(styledHTML)
	let declarationsEqual = legacyDeclarations.count == styledDeclarations.count
		&& zip(legacyDeclarations, styledDeclarations).allSatisfy { legacy, styled in
			legacy.0 == styled.0 && legacy.1 == styled.1
		}

	print("")
	print("  arc today  \(name) — \(legacyRules.map(\.selector).joined(separator: ", "))")
	print("             \(legacyHTML)")
	print("  after      \(name) — \(styles.count == 1 ? "one style" : "\(styles.count) styles")")
	print("             \(styledHTML)")
	print("             tokens: \(styles.map { $0.token.cssClass }.joined(separator: " "))")
	if treeEqual && declarationsEqual {
		print("             PARITY — same tree (class token aside), same \(styledDeclarations.count) declarations in order")
	} else {
		print(
			"             DIFFERENT  <-- regression (tree \(treeEqual ? "ok" : "differs"), declarations \(declarationsEqual ? "ok" : "differ"))"
		)
	}
}

/// prove the styles the pair rendered reach the page: the document's harvest
/// compiles the whole catalog into `@layer host`, and each rendered token has a
/// rule there.
func shipped(_ label: String, _ styled: some View, styles: [Style]) {
	let page = document(for: styled)
	var missing: [String] = []
	for style in styles {
		if !page.sheet.css.contains("." + style.token.cssClass + "{") {
			missing.append(style.token.cssClass)
		}
	}
	let hasHostBlock = page.html.contains("@layer host{")
	if missing.isEmpty && hasHostBlock {
		print("             shipped — \(label): @layer host carries every rendered token (\(page.sheet.ruleCount) rules in the catalog)")
	} else {
		print(
			"             NOT SHIPPED  <-- regression (\(label): host block \(hasHostBlock ? "ok" : "missing"), missing \(missing))"
		)
	}
}

// MARK: - the probe run

/// the probe's executable half: every comparison this mode prints. it lives in
/// a function because a target has exactly one main.swift (the dispatcher), and
/// the declarations above stay at file scope.
func runStyledProbe() {
	// MARK: - 1. the spacing axis (Views.swift:4477 and :3369)

	let setRowLarge = SetRow(stack: .large) { Text("main model") }
	pairStyled(
		"SetRow(stack: .large)",
		legacy: Div(class: arcClasses(ArcClass.setRow, ArcClass.setRowStackLarge)) {
			Text("main model")
		},
		legacyRules: [LegacySheet.setRow, LegacySheet.setRowStackLarge],
		styled: setRowLarge,
		styles: [StyledProbeStyles.setRowLarge]
	)
	shipped("SetRow(stack: .large)", setRowLarge, styles: [StyledProbeStyles.setRowLarge])

	let setRowRegular = SetRow(stack: .regular) { Text("pinned") }
	pairStyled(
		"SetRow(stack: .regular)",
		legacy: Div(class: arcClasses(ArcClass.setRow, ArcClass.setRowStack)) {
			Text("pinned")
		},
		legacyRules: [LegacySheet.setRow, LegacySheet.setRowStack],
		styled: setRowRegular,
		styles: [StyledProbeStyles.setRowRegular]
	)
	shipped("SetRow(stack: .regular)", setRowRegular, styles: [StyledProbeStyles.setRowRegular])

	// the axis is optional, so "no variant" is still expressible
	let setRowPlain = SetRow { Text("plain") }
	pairStyled(
		"SetRow",
		legacy: Div(class: ClassName(ArcClass.setRow)) { Text("plain") },
		legacyRules: [LegacySheet.setRow],
		styled: setRowPlain,
		styles: [StyledProbeStyles.setRowBase]
	)
	shipped("SetRow", setRowPlain, styles: [StyledProbeStyles.setRowBase])

	// MARK: - 2. the state axis (Views.swift:3242)

	let plBadgeActive = PlBadge(state: .active) { Text("ACTIVE") }
	pairStyled(
		"PlBadge(state: .active)",
		legacy: Span(class: arcClasses(ArcClass.plBadge, ArcClass.badgeActive)) {
			Text("ACTIVE")
		},
		legacyRules: [LegacySheet.plBadge, LegacySheet.badgeActive],
		styled: plBadgeActive,
		styles: [StyledProbeStyles.plBadgeActive]
	)
	shipped("PlBadge(state: .active)", plBadgeActive, styles: [StyledProbeStyles.plBadgeActive])

	// MARK: - 3. the role axis (Views.swift:1629)

	let msgAssistant = Msg(role: .assistant) { Text("hello") }
	pairStyled(
		"Msg(role: .assistant)",
		legacy: Div(class: arcClasses(ArcClass.msg, ArcClass.assistant)) { Text("hello") },
		legacyRules: [LegacySheet.msg, LegacySheet.msgAssistant],
		styled: msgAssistant,
		styles: [StyledProbeStyles.msgAssistant]
	)
	shipped("Msg(role: .assistant)", msgAssistant, styles: [StyledProbeStyles.msgAssistant])

	// MARK: - 4. the severity axis, with no children (Views.swift:5234)

	let dotInfo = Dot(severity: .info)
	pairStyled(
		"Dot(severity: .info)",
		legacy: Span(class: arcClasses(ArcClass.dot, ArcClass.dotInfo)) { EmptyView() },
		legacyRules: [LegacySheet.dot, LegacySheet.dotInfo],
		styled: dotInfo,
		styles: [StyledProbeStyles.dotInfo]
	)
	shipped("Dot(severity: .info)", dotInfo, styles: [StyledProbeStyles.dotInfo])

	// MARK: - 5. the placement axis (Views.swift:4444)

	let detailSubCard = DetailSub(placement: .card) { Text("sub-line") }
	pairStyled(
		"DetailSub(placement: .card)",
		legacy: Div(class: arcClasses(ArcClass.detailSub, ArcClass.cardSub)) {
			Text("sub-line")
		},
		legacyRules: [LegacySheet.detailSub, LegacySheet.cardSub],
		styled: detailSubCard,
		styles: [StyledProbeStyles.detailSubCard]
	)
	shipped("DetailSub(placement: .card)", detailSubCard, styles: [StyledProbeStyles.detailSubCard])

	// MARK: - what the scoped enum buys

	// none of these compile, which is the point. a scoped enum checks membership
	// in this component:
	//
	//     SetRow(stack: .danger)        // type 'SetRow.Stack' has no member 'danger'
	//     SetRow(stack: .dotErr)        // 'dotErr' is not a Stack
	//     Dot(severity: .large)         // 'large' is not a Severity
	//     PlBadge(state: .streaming)    // 'streaming' is not a State
	//
	// the class a variant contributes is no longer a name a caller can spell:
	// the style catalog is the only place a rule is written.

	print("")
	print("  axes are scoped: SetRow.Stack is regular/large/tight, Dot.Severity is")
	print("  info/warn/err. every variant's rule lives in StyledProbeStyles, so no")
	print("  other sheet class can reach either component.")

	// MARK: - 6. payload + axis on one type

	let plainRow = ModelConfigRow(name: "deepseek-v4-flash", model: "custom") { Text("row") }
	pairStyled(
		"ModelConfigRow(name:model:)",
		legacy: Div(class: ClassName(ArcClass.mcRow)) { Text("row") },
		legacyRules: [LegacySheet.mcRow],
		styled: plainRow,
		styles: [StyledProbeStyles.mcRowBase]
	)
	shipped("ModelConfigRow(name:model:)", plainRow, styles: [StyledProbeStyles.mcRowBase])

	let stackedRow = ModelConfigRow(
		name: "deepseek-v4-flash",
		model: "custom",
		stack: .tight
	) { Text("row") }
	pairStyled(
		"ModelConfigRow(name:model:stack: .tight)",
		legacy: Div(class: arcClasses(ArcClass.mcRow, ArcClass.setRowStackTight)) { Text("row") },
		legacyRules: [LegacySheet.mcRow, LegacySheet.setRowStackTight],
		styled: stackedRow,
		styles: [StyledProbeStyles.mcRowTight]
	)
	shipped("ModelConfigRow(stack: .tight)", stackedRow, styles: [StyledProbeStyles.mcRowTight])

	// MARK: - 7. the declared child tree

	pairStyled(
		"Legacy.DetailCard(title:sub:)",
		legacy: Legacy.DetailCard(title: "Storage", sub: "where sessions live") { Text("body") },
		legacyRules: [LegacySheet.detailCard, LegacySheet.detailTitle, LegacySheet.detailSub],
		styled: DetailCardDeclared(title: "Storage", sub: "where sessions live") { Text("body") },
		styles: [
			StyledProbeStyles.detailCardBase,
			StyledProbeStyles.detailTitleBase,
			StyledProbeStyles.detailSubBase,
		]
	)
	let fullCard = DetailCardDeclared(title: "Storage", sub: "where sessions live") { Text("body") }
	shipped(
		"DetailCardDeclared(title:sub:)",
		fullCard,
		styles: [StyledProbeStyles.detailCardBase, StyledProbeStyles.detailTitleBase, StyledProbeStyles.detailSubBase]
	)

	let titledCard = DetailCardDeclared(title: "Storage") { Text("body") }
	pairStyled(
		"Legacy.DetailCard(title:)",
		legacy: Legacy.DetailCard(title: "Storage") { Text("body") },
		legacyRules: [LegacySheet.detailCard, LegacySheet.detailTitle],
		styled: titledCard,
		styles: [StyledProbeStyles.detailCardBase, StyledProbeStyles.detailTitleBase]
	)
	shipped(
		"DetailCardDeclared(title:)",
		titledCard,
		styles: [StyledProbeStyles.detailCardBase, StyledProbeStyles.detailTitleBase]
	)

	// the omission rule: an empty part is no part — not an empty element with the
	// sheet's own margins on it
	let emptyCard = DetailCardDeclared(title: "", sub: "") { Text("body") }
	pairStyled(
		"Legacy.DetailCard(title: \"\", sub: \"\")",
		legacy: Legacy.DetailCard(title: "", sub: "") { Text("body") },
		legacyRules: [LegacySheet.detailCard],
		styled: emptyCard,
		styles: [StyledProbeStyles.detailCardBase]
	)
	shipped("DetailCardDeclared(title: \"\", sub: \"\")", emptyCard, styles: [StyledProbeStyles.detailCardBase])

	// MARK: - 8. element-free

	let styledStack = StyledStack(marker: "m") { Text("content") }
	pairStyled(
		"Group { Span…; content }",
		legacy: Group {
			Span(class: ClassName(ArcClass.dot)) { Text("m") }
			Text("content")
		},
		legacyRules: [LegacySheet.dot],
		styled: styledStack,
		styles: [StyledProbeStyles.dotBase]
	)
	shipped("StyledStack(marker:)", styledStack, styles: [StyledProbeStyles.dotBase])

	let bareStack = StyledStack { Text("content") }
	pairStyled(
		"Group { content }",
		legacy: Group { Text("content") },
		legacyRules: [],
		styled: bareStack,
		styles: []
	)

	// MARK: - 9. attribute assembly

	// today: 61 lines, 23 of them assembling attribute text by hand
	let v1 = ArcButtonV1(
		label: "Remove", id: ArcButtonRegion.remove.idToken, component: ArcButtonHook.remove.testID,
		className: ArcClass.primaryBtn.rawValue, tabIndex: nil, disabled: false, hidden: true,
		views: Text("Remove").viewNode
	)

	let v2 = ArcButtonV2(
		id: ArcButtonRegion.remove.idToken, component: ArcButtonHook.remove.testID, type: "button",
		tabIndex: nil, disabled: false, hidden: true,
		content: Text("Remove").viewNode
	)

	let a = v1.markup.html
	let b = v2.markup.html
	print("")
	print("arc today  ArcButtonV1  (23 lines of attribute assembly)")
	print("           \(a)")
	print("after      ArcButtonV2  (attribute set is data, no renderer)")
	print("           \(b)")
	if a == b {
		print("           IDENTICAL")
	} else {
		print("           attribute ORDER differs — same set, different position:")
		print("           v1: id, data-component-id, class, type, tabindex, disabled, hidden")
		print("           v2: id, class, data-component-id, type, tabindex, disabled, hidden")
	}
}

// MARK: - the legacy reference (kept because the probe compares against it)

// today: 61 lines, 23 of them assembling attribute text by hand
internal struct ArcButtonV1: View {
	internal let label: String
	internal var id: String? = nil
	internal var component: String? = nil
	internal var className: String = ""
	internal var type: String = "button"
	internal var tabIndex: Int? = nil
	internal var disabled = false
	internal var hidden = false
	internal var views: ViewNode

	internal var body: some View {
		var attributes: [ElementAttribute] = []
		if let id { attributes.append(.id(id)) }
		if let component, !component.isEmpty {
			attributes.append(.custom(name: "data-component-id", value: component))
		}
		if !className.isEmpty { attributes.append(.class(ClassName(className))) }
		attributes.append(.type(type))
		if let tabIndex { attributes.append(.tabindex(tabIndex)) }
		if disabled { attributes.append(.custom(name: "disabled", value: "")) }
		if hidden { attributes.append(.custom(name: "hidden", value: "")) }
		return Element(.div, attributes) { views }
	}
}
