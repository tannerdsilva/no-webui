import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// MARK: - View Protocol Tests

@Test("Text renders escaped HTML")
func textRendersEscaped() {
    let view = Text("<script>alert('xss')</script>")
    #expect(view.markup.html == "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;")
}

@Test("Raw renders unescaped HTML")
func rawRendersUnescaped() {
    let view = Raw(.trusted("<strong>Bold</strong>"))
    #expect(view.markup.html == "<strong>Bold</strong>")
}

@Test("EmptyView renders nothing")
func emptyViewRendersNothing() {
    let view = EmptyView()
    #expect(view.markup.html == "")
}

// MARK: - Primitives Tests

@Test("Div renders with class and children")
func divRendersWithClass() {
    let view = Div(class: "container") {
        Text("Hello")
        Text("World")
    }
    let html = view.markup.html
    #expect(html.contains("<div class=\"container\">"))
    #expect(html.contains("Hello"))
    #expect(html.contains("World"))
    #expect(html.contains("</div>"))
}

@Test("Button renders with type attribute")
func buttonRendersWithType() {
    let view = Button("Click me")
    let html = view.markup.html
    #expect(html.contains("type=\"submit\""))
    #expect(!html.contains("class="))
}

@Test("Button renders with custom id and class")
func buttonRendersWithCustomAttributes() {
    let view = Button("Send", id: "send-btn", class: "btn-primary")
    let html = view.markup.html
    #expect(html.contains("id=\"send-btn\""))
    #expect(html.contains("class=\"btn-primary\""))
}

@Test("Button renders disabled state")
func buttonRendersDisabled() {
    let view = Button("Delete", disabled: true)
    let html = view.markup.html
    #expect(html.contains("disabled"))
}

@Test("Button renders with button type")
func buttonRendersButtonType() {
    let view = Button("Cancel", type: .button)
    let html = view.markup.html
    #expect(html.contains("type=\"button\""))
}

@Test("Button renders with name attribute")
func buttonRendersWithName() {
    let view = Button("Submit", name: "action")
    let html = view.markup.html
    #expect(html.contains("name=\"action\""))
}

@Test("Input renders with placeholder and type")
func inputRendersWithAttributes() {
    let view = Input(id: "email", placeholder: "Enter email", type: .email)
    let html = view.markup.html
    #expect(html.contains("id=\"email\""))
    #expect(html.contains("placeholder=\"Enter email\""))
    #expect(html.contains("type=\"email\""))
}

@Test("Input renders with name attribute")
func inputRendersWithName() {
    let view = Input(name: "username")
    let html = view.markup.html
    #expect(html.contains("name=\"username\""))
}

@Test("Input renders disabled and required")
func inputRendersDisabledRequired() {
    let view = Input(disabled: true, required: true)
    let html = view.markup.html
    #expect(html.contains("disabled"))
    #expect(html.contains("required"))
}

@Test("Input refuses an attribute key that is not a valid name")
func inputRejectsInvalidAttributeKey() {
    // a key carrying a quote and a space is not an html attribute name, so it
    // is unrepresentable at the `.custom` door (a precondition, not a silent
    // drop) — the grammar is the testable surface.
    #expect(!ElementAttribute.isValidAttributeName("\" onclick=\"alert(1)"))
    #expect(!ElementAttribute.isValidAttributeName(""))
    #expect(ElementAttribute.isValidAttributeName("data-x"))
}

@Test("Input escapes an arbitrary attribute value to prevent XSS")
func inputEscapesAttributeValue() {
    let view = Input(attributes: [("data-x", "\" onclick=\"alert(1)")])
    let html = view.markup.html
    // the value is escaped, so onclick stays inside the attribute value
    #expect(html.contains("&quot;"))
    #expect(!html.contains("onclick=\"alert(1)\""))
}

@Test("Link renders with href")
func linkRendersWithHref() {
    let view = Link("Home", href: "/")
    let html = view.markup.html
    #expect(html.contains("href=\"/\""))
    #expect(html.contains("Home"))
}

@Test("Link renders with target and rel")
func linkRendersWithTargetRel() {
    let view = Link("External", href: "https://example.com", target: .blank, rel: [.noopener])
    let html = view.markup.html
    #expect(html.contains("target=\"_blank\""))
    #expect(html.contains("rel=\"noopener\""))
}

@Test("Heading renders correct level")
func headingRendersCorrectLevel() {
    let h1 = Heading("Title", level: .h1)
    let h3 = Heading("Subtitle", level: .h3)
    #expect(h1.markup.html.hasPrefix("<h1"))
    #expect(h3.markup.html.hasPrefix("<h3"))
}

@Test("Image renders with src and alt")
func imageRendersWithAttributes() {
    let view = Image(src: "/logo.svg", alt: "Logo")
    let html = view.markup.html
    #expect(html.contains("src=\"/logo.svg\""))
    #expect(html.contains("alt=\"Logo\""))
}

@Test("Image renders with loading and decoding")
func imageRendersWithLoadingDecoding() {
    let view = Image(src: "/photo.jpg", alt: "Photo", loading: .lazy, decoding: .async)
    let html = view.markup.html
    #expect(html.contains("loading=\"lazy\""))
    #expect(html.contains("decoding=\"async\""))
}

@Test("TextArea renders with value content")
func textAreaRendersWithValue() {
    let view = TextArea(name: "bio", value: "Hello world")
    let html = view.markup.html
    #expect(html.contains("name=\"bio\""))
    #expect(html.contains(">Hello world</textarea>"))
}

@Test("Select renders with name attribute")
func selectRendersWithName() {
    let view = Select(name: "country", options: [SelectOption(value: "us", label: "USA"), SelectOption(value: "ca", label: "Canada")])
    let html = view.markup.html
    #expect(html.contains("name=\"country\""))
}

// MARK: - Layout Tests

@Test("VStack renders with flexbox classes")
func vstackRendersWithClasses() {
    let view = VStack(alignment: .center, spacing: 4) {
        Text("A")
        Text("B")
    }
    let html = view.markup.html
    #expect(html.contains("class=\"vstack align-center \(Style([.gap(4)]).token.cssClass)\""))
}

@Test("HStack renders with flexbox classes")
func hstackRendersWithClasses() {
    let view = HStack(alignment: .top, spacing: 3) {
        Text("Left")
        Text("Right")
    }
    let html = view.markup.html
    #expect(html.contains("class=\"hstack align-flex-start \(Style([.gap(3)]).token.cssClass)\""))
}

@Test("ZStack renders with grid overlay")
func zstackRendersWithGrid() {
    let view = ZStack {
        Text("Back")
        Text("Front")
    }
    let html = view.markup.html
    #expect(html.contains("style=\"display:grid;"))
}

@Test("Spacer renders with flex:1")
func spacerRendersWithFlex() {
    let view = Spacer(minSize: 8)
    let html = view.markup.html
    #expect(html.contains("flex:1"))
    #expect(html.contains("min-width:8px"))
}

@Test("ScrollView renders with scrollview class")
func scrollViewRendersWithClass() {
    let view = ScrollView {
        Text("Content")
    }
    let html = view.markup.html
    #expect(html.contains("class=\"scrollview\""))
}

@Test("Grid renders with CSS grid")
func gridRendersWithCSSGrid() {
    let view = Grid(columns: .fraction(3), spacing: 20) {
        Text("A")
        Text("B")
        Text("C")
    }
    let html = view.markup.html
    #expect(html.contains("grid-template-columns:repeat(3, 1fr)"))
    #expect(html.contains("gap:20px"))
}

// MARK: - Modifier Tests

/// the class one folded style ships and the rule the page's harvest compiles,
/// so a modifier's bytes are pinned twice: on the element, and in the sheet the
/// document's walk produces.
private func foldedStyle(_ view: some View, _ style: Style) -> (html: String, sheet: String) {
    let node = view.viewNode
    let page = WebUIDocument(title: "folded", body: { node }, includeRuntime: false, stylesheetURL: nil)
    return (node.markup.html, page.harvestedManifest.compiledStyles.css)
}

@Test("background modifier settles the token class on the root element")
func backgroundColorModifier() {
    let style = Style([.backgroundColor(.primary)])
    let html = foldedStyle(Div { Text("Hello") }.background(.primary), style).html
    // the class should be on the <div>, not wrapped in a <span>
    #expect(html == "<div class=\"\(style.token.cssClass)\">Hello</div>", "got: \(html)")
    #expect(!html.hasPrefix("<span"))
}

@Test("foregroundStyle modifier on Text wraps in span (no root tag)")
func foregroundColorModifierOnText() {
    let style = Style([.color(.danger)])
    let view = Text("Hello").foregroundStyle(.danger)
    let html = view.markup.html
    // Text has no HTML tag, so it wraps in span
    #expect(html.hasPrefix("<span class=\"\(style.token.cssClass)\">"), "got: \(html)")
    #expect(html.contains("Hello"))
}

@Test("font and fontWeight compose")
func fontModifierComposes() {
    let size = Style([.fontSize(.xxl)])
    let view = Text("Hello").font(.title3).fontWeight(.bold)
    let html = view.markup.html
    #expect(html.contains("class=\"\(size.token.cssClass)\""), "got: \(html)")
    #expect(html.contains("font-weight: 700"))
}

@Test("padding modifier")
func paddingModifier() {
    let style = Style([.padding(12)])
    let folded = foldedStyle(Text("Hello").padding(12), style)
    #expect(folded.html.contains("class=\"\(style.token.cssClass)\""), "got: \(folded.html)")
    #expect(
        folded.sheet.contains(".\(style.token.cssClass){padding:var(--space-12);}"),
        "got: \(folded.sheet)"
    )
}

@Test("padding with axis")
func paddingAxisModifier() {
    let view = Text("Hello")
        .padding(.top, 8)
        .padding(.bottom, 8)
        .padding(.left, 16)
        .padding(.right, 16)
    let html = view.markup.html
    #expect(html.contains("padding-top: var(--space-8);"), "got: \(html)")
    #expect(html.contains("padding-bottom: var(--space-8);"), "got: \(html)")
    #expect(html.contains("padding-left: var(--space-16);"), "got: \(html)")
    #expect(html.contains("padding-right: var(--space-16);"), "got: \(html)")
}

@Test("showIf hides when false")
func showIfHides() {
    let view = Text("Secret").showIf(false)
    let html = view.markup.html
    #expect(html.contains("display: none"))
}

@Test("showIf shows when true")
func showIfShows() {
    let view = Text("Visible").showIf(true)
    let html = view.markup.html
    #expect(html == "Visible")
}

@Test("id modifier injects into root element")
func idModifier() {
    let view = Div { Text("Hello") }.id("greeting")
    let html = view.markup.html
    // id should be on the div, not a wrapping span
    #expect(html.contains("<div id=\"greeting\""))
}

@Test("class modifier injects into root element")
func classModifier() {
    let view = Div { Text("Hello") }.class("highlight")
    let html = view.markup.html
    #expect(html.contains("<div class=\"highlight\""))
}

@Test("multiple modifiers chain correctly on block element")
func multipleModifiersChainOnDiv() {
    let font = Style([.fontSize(.base)])
    let color = Style([.color(.text)])
    let padding = Style([.padding(8)])
    let view = Div { Text("Styled") }
        .font(.body)
        .foregroundStyle(.text)
        .padding(8)
    let folded = foldedStyle(view, font)
    // the fold is gone: each modifier stands as its own class and its own rule
    #expect(
        folded.html == "<div class=\"\(font.token.cssClass) \(color.token.cssClass) \(padding.token.cssClass)\">Styled</div>",
        "got: \(folded.html)"
    )
    #expect(folded.sheet.contains("font-size:var(--font-size-base)"), "got: \(folded.sheet)")
    #expect(folded.sheet.contains("color:var(--color-text)"), "got: \(folded.sheet)")
    #expect(folded.sheet.contains("padding:var(--space-8)"), "got: \(folded.sheet)")
}

// MARK: - ElementBuilder Tests

@Test("ElementBuilder builds several views as one node, in order")
func elementBuilderBuildsSeveralViews() {
    let view = Div {
        Text("A")
        Text("B")
        Text("C")
    }
    #expect(view.markup.html == "<div>ABC</div>")
}

@Test("ElementBuilder buildOptional renders nothing for nil")
func elementBuilderOptionalNil() {
    let missing: Text? = nil
    let view = Div { if let missing { missing } }
    #expect(view.markup.html == "<div></div>")
}

@Test("an erased array is the one erasure door, and it renders in order")
func erasedViewsDoorRenders() {
    let erased: [any View] = [Text("Hello"), Text("World")]
    let view = Div { erased }
    #expect(view.markup.html == "<div>HelloWorld</div>")
}

// MARK: - CSS System Tests

@Test("CSSRule renders correctly")
func cssRuleRenders() {
    let rule = CSSRule(".button", [.custom(.custom("color"), .authored("red")), .fontSize(.px(14))])
    let rendered = CSSStylesheet([rule]).markup.html
    #expect(rendered.contains(".button {"))
    #expect(rendered.contains("color: red;"))
    #expect(rendered.contains("font-size: 14px;"))
}

@Test("CSSStylesheet renders multiple rules")
func cssStylesheetRendersMultiple() {
    let sheet = CSSStylesheet([
        CSSRule("body", [.margin(.zero)]),
        CSSRule("p", [.custom(.custom("color"), .authored("#333"))]),
    ])
    let rendered = sheet.markup.html
    #expect(rendered.contains("body {"))
    #expect(rendered.contains("p {"))
}

@Test("CSSMediaQuery renders correctly")
func cssMediaQueryRenders() {
    let mq = CSSMediaQuery("prefers-color-scheme: dark", rules: [
        CSSRule(":root", [.custom(.custom("--color-bg"), .authored("#000"))])
    ])
    let rendered = mq.markup.html
    #expect(rendered.contains("@media (prefers-color-scheme: dark)"))
    #expect(rendered.contains("--color-bg: #000;"))
}

@Test("CSSKeyframes renders correctly")
func cssKeyframesRenders() {
    let kf = CSSKeyframes("fadeIn", [
        ("from", [.opacity(0)]),
        ("to", [.opacity(1)]),
    ])
    let rendered = kf.markup.html
    #expect(rendered.contains("@keyframes fadeIn"))
    #expect(rendered.contains("from {"))
    #expect(rendered.contains("to {"))
}

@Test("LayoutStyles provides vstack and hstack CSS")
func layoutStylesProvidesLayoutCSS() {
    let styles = LayoutStyles.all
    let rendered = CSSStylesheet(styles).markup.html
    #expect(rendered.contains(".vstack {"))
    #expect(rendered.contains(".hstack {"))
    #expect(rendered.contains(".zstack {"))
    #expect(rendered.contains(".spacer {"))
    #expect(rendered.contains(".scrollview {"))
    #expect(rendered.contains(".grid {"))
}

@Test("LayoutStyles.complete includes spacing and alignment classes")
func layoutStylesComplete() {
    let rendered = CSSStylesheet(LayoutStyles.complete).markup.html
    #expect(rendered.contains(".spacing-8 {"))
    #expect(rendered.contains(".spacing-16 {"))
    #expect(rendered.contains(".align-flex-start {"))
    #expect(rendered.contains(".align-center {"))
    #expect(rendered.contains(".align-flex-end {"))
}

@Test("generateSpacingClasses creates correct rules")
func generateSpacingClassesTest() {
    let rules = generateSpacingClasses([4, 8, 16])
    #expect(rules.count == 3)
    let rendered = CSSStylesheet(rules).markup.html
    #expect(rendered.contains(".spacing-4 {") && rendered.contains("gap: 4px;"))
    #expect(rendered.contains(".spacing-8 {") && rendered.contains("gap: 8px;"))
    #expect(rendered.contains(".spacing-16 {") && rendered.contains("gap: 16px;"))
}

@Test("generateAlignmentClasses creates correct rules")
func generateAlignmentClassesTest() {
    let rules = generateAlignmentClasses(["flex-start", "center"])
    #expect(rules.count == 2)
    let rendered = CSSStylesheet(rules).markup.html
    #expect(rendered.contains(".align-flex-start {") && rendered.contains("align-items: flex-start;"))
    #expect(rendered.contains(".align-center {") && rendered.contains("align-items: center;"))
}

// MARK: - HTMLDocument Tests

@Test("HTMLDocument renders complete page")
func htmlDocumentRenders() {
    let doc = HTMLDocument(
        title: "Test Page",
        body: { Raw(.trusted("<p>Hello</p>")) },
        styles: CSSStylesheet([CSSRule("p", [.custom(.custom("color"), .authored("red"))])]),
        scripts: "console.log('hello');"
    )
    let html = doc.markup.html
    #expect(html.hasPrefix("<!DOCTYPE html>"))
    #expect(html.contains("<title>Test Page</title>"))
    #expect(html.contains("<p>Hello</p>"))
    #expect(html.contains("<style>"))
    #expect(html.contains("color: red;"))
    #expect(html.contains("<meta name=\"webui-config\""))
    #expect(html.contains("<script src=\"/ui/webui-engine.js\">"))
    #expect(!html.contains("console.log('hello');"))
}

@Test("HTMLDocument dev mode links external assets")
func htmlDocumentDevMode() {
    let doc = HTMLDocument(
        title: "Dev",
        body: { Raw(.trusted("<p>Dev mode</p>")) },
        styles: CSSStylesheet([CSSRule("p", [.custom(.custom("color"), .authored("red"))])]),
        scripts: "console.log('dev');",
        devMode: true
    )
    let html = doc.markup.html
    #expect(html.contains("<link rel=\"stylesheet\" href=\"/ui/styles.css\">"))
    #expect(html.contains("<script src=\"/ui/webui-engine.js\">"))
    #expect(!html.contains("<script src=\"/ui/scripts.js\">"))
    #expect(!html.contains("<style>"))
}

// MARK: - Utility Tests

@Test("htmlEscape escapes special characters")
func htmlEscapeEscapes() {
    #expect(htmlEscape("&") == "&amp;")
    #expect(htmlEscape("<") == "&lt;")
    #expect(htmlEscape(">") == "&gt;")
    #expect(htmlEscape("\"") == "&quot;")
    #expect(htmlEscape("'") == "&#39;")
    #expect(htmlEscape("safe text") == "safe text")
}

@Test("attrIf conditionally includes attribute")
func attrIfConditional() {
    #expect(attrIf("disabled", "true", true) == " disabled=\"true\"")
    #expect(attrIf("disabled", "true", false) == "")
}

@Test("classIf conditionally includes class")
func classIfConditional() {
    #expect(classIf("active", true) == " active")
    #expect(classIf("active", false) == "")
}

@Test("injectAttributes injects into first HTML tag")
func injectAttributesIntoTag() {
    let result = injectAttributes(into: "<div>content</div>", "class=\"foo\"")
    #expect(result == "<div class=\"foo\">content</div>")
}

@Test("injectAttributes wraps text in span when no tag exists")
func injectAttributesWrapsText() {
    let result = injectAttributes(into: "plain text", "class=\"foo\"")
    #expect(result == "<span class=\"foo\">plain text</span>")
}

@Test("injectAttributes handles self-closing tags")
func injectAttributesSelfClosing() {
    let result = injectAttributes(into: "<br>", "class=\"foo\"")
    #expect(result == "<br class=\"foo\">")
}

@Test("injectAttributes passes closing tags through unchanged")
func injectAttributesSkipsClosingTag() {
    let result = injectAttributes(into: "</div>", "class=\"foo\"")
    // closing tags have no opening tag to inject into — pass through unchanged
    #expect(result == "</div>")
}

@Test("injectAttributes merges a duplicate style attribute instead of emitting a dead one")
func injectAttributesMergesDuplicateStyle() {
    // browsers honor only the FIRST of duplicated attributes — a naive append
    // of a second `style` ships dead bytes and silently drops the modifier.
    // the merge appends declarations, so both halves survive in one attribute.
    let result = injectAttributes(
        into: "<div style=\"display: block;\">x</div>",
        "style=\"padding: 12px;\""
    )
    #expect(result == "<div style=\"display: block; padding: 12px;\">x</div>")
}

@Test("injectAttributes merges style into a pre-existing inline style")
func injectAttributesMergesExistingStyle() {
    let result = injectAttributes(
        into: "<span style=\"font-size: 16px;\">x</span>",
        "style=\"color: red;\""
    )
    // the original declaration keeps its trailing `;` — no stray separator
    #expect(result == "<span style=\"font-size: 16px; color: red;\">x</span>")
}

@Test("injectAttributes replaces a duplicate non-style attribute with the later value")
func injectAttributesReplacesDuplicateAttribute() {
    let result = injectAttributes(
        into: "<a href=\"/old\">x</a>",
        "href=\"/new\""
    )
    #expect(result == "<a href=\"/new\">x</a>")
}

@Test("injectAttributes appends an attribute that does not already exist")
func injectAttributesAppendsNewAttribute() {
    let result = injectAttributes(into: "<div class=\"a\">x</div>", "id=\"b\"")
    #expect(result == "<div class=\"a\" id=\"b\">x</div>")
}

// MARK: - Design System Tests

@Test("shipped css defines the nexus token set")
func webuiShippedCssDefinesTokens() {
    let css = WebUIAssets.css
    #expect(css.contains("--color-neutral-50"))
    #expect(css.contains("--color-primary-500"))
    #expect(css.contains("--color-success"))
    #expect(css.contains("--color-bg"))
    #expect(css.contains("--font-sans"))
    #expect(css.contains("--space-4"))
    #expect(css.contains("--radius-lg"))
    #expect(css.contains("--shadow-md"))
    #expect(css.contains("--transition-fast"))
    #expect(css.contains("--z-modal"))
}

@Test("shipped css includes the dark-mode remap (runtime theme contract)")
func webuiShippedCssIncludesDarkMode() {
    let css = WebUIAssets.css
    #expect(css.contains(":root[data-theme=\"dark\"]"))
}

@Test("Button renders with the sheet's BEM classes")
func webuiButtonRenders() {
    let view = Button("Submit") {}.buttonStyle(.primary).controlSize(.lg)
    let html = view.markup.html
    #expect(html.contains("class=\"button button--primary button--lg\""))
    #expect(html.contains("Submit"))
}

@Test("Button disabled adds attribute")
func webuiButtonDisabled() {
    let view = Button("Disabled", disabled: true) {}.buttonStyle(.primary)
    let html = view.markup.html
    #expect(html.contains("disabled"))
}

@Test("WebUICard renders with variant")
func webuiCardRenders() {
    let view = WebUICard(elevation: .elevated) {
        Text("Card content")
    }
    let html = view.markup.html
    #expect(html.contains("class=\"card card--elevated\""))
    // content is wrapped in the padded interior so `.card__body`'s token
    // padding (an overridable CSS default) actually applies.
    #expect(html.contains("class=\"card__body\""))
    #expect(html.contains("Card content"))
}

@Test("WebUIBadge renders with variant and size")
func webuiBadgeRenders() {
    let view = WebUIBadge("New", tone: .primary, size: .sm)
    let html = view.markup.html
    #expect(html.contains("class=\"badge badge--primary badge--sm\""))
    #expect(html.contains("New"))
}

/// the sheet's alert panel, composed rather than owned: the tone's class,
/// `role="alert"`, the tone's glyph in the icon slot and the body columns.
private func alertPanel(
    tone: Tone,
    title: String? = nil,
    message: String,
    icon: IconName? = nil
) -> ViewNode {
    let toneClass: String
    let glyph: IconName
    switch tone {
    case .info: toneClass = SheetClass.alertInfo.css; glyph = .info
    case .success: toneClass = SheetClass.alertSuccess.css; glyph = .checkCircle
    case .warning: toneClass = SheetClass.alertWarning.css; glyph = .alertTriangle
    case .danger: toneClass = SheetClass.alertDanger.css; glyph = .xCircle
    case .neutral: toneClass = SheetClass.alertNeutral.css; glyph = .info
    case .primary: toneClass = "alert--primary"; glyph = .info
    case .secondary: toneClass = "alert--secondary"; glyph = .info
    }
    return Element(.div, [.class(ClassName(SheetClass.alert.css + " " + toneClass)), .role(.alert)]) {
        Element(.div, [.class(ClassName(SheetClass.alertIcon.css + " fill-slot"))]) {
            WebUIIcon(icon ?? glyph, size: .slot)
        }
        Element(.div, [.sheetClass(SheetClass.alertBody)]) {
            if let title {
                Element(.div, [.sheetClass(SheetClass.alertTitle)]) { Text(title) }
            }
            Element(.div, [.sheetClass(SheetClass.alertMessage)]) { Text(message) }
        }
    }.viewNode
}

@Test("an alert panel renders with role and tone")
func webuiAlertRenders() {
    let html = alertPanel(tone: .danger, title: "Error", message: "Something went wrong").markup.html
    #expect(html.contains("class=\"alert alert--danger\""))
    #expect(html.contains("role=\"alert\""))
    #expect(html.contains("Error"))
    #expect(html.contains("Something went wrong"))
}

@Test("an alert panel carries the tone's glyph by default")
func webuiAlertOmitsIcon() {
    let html = alertPanel(tone: .info, message: "Info").markup.html
    // an info panel carries its `.info` glyph as inline SVG
    #expect(html.contains("alert__icon"))
    #expect(html.contains("<svg"))
    #expect(!html.contains("📭") && !html.contains("ℹ️"))
}

@Test("an alert panel renders the glyph it is given")
func webuiAlertRendersIcon() {
    let html = alertPanel(tone: .info, message: "Info", icon: .checkCircle).markup.html
    #expect(html.contains("alert__icon"))
    #expect(html.contains("<svg"))
    #expect(!html.contains("ℹ️"))
    // the caller's glyph wins over the tone's default
    #expect(html != alertPanel(tone: .info, message: "Info").markup.html)
}

@Test("TabView renders with active tab")
func webuiTabsRenders() {
    let view = TabView<String>(
        tabs: [.init(id: "tab1", label: "Tab 1"), .init(id: "tab2", label: "Tab 2")],
        activeTab: "tab1"
    )
    let html = view.markup.html
    #expect(html.contains("class=\"tabs__tab tabs__tab--active\""))
    #expect(html.contains("aria-selected=\"true\""))
}

@Test("WebUIAvatar renders with initials")
func webuiAvatarRenders() {
    let view = WebUIAvatar(initials: "JD", size: .lg)
    let html = view.markup.html
    #expect(html.contains("class=\"avatar avatar--lg\""))
    #expect(html.contains("JD"))
}

@Test("ProgressView renders with correct width")
func webuiProgressRenders() {
    let view = ProgressView(value: 0.45, showLabel: true)
    let html = view.markup.html
    #expect(html.contains("style=\"width: 45%\""))
    #expect(html.contains("45%"))
    #expect(html.contains("role=\"progressbar\""))
}

@Test("ProgressView uses typed enums for tone and size")
func webuiProgressTypedEnums() {
    let view = ProgressView(value: 0.5, tone: .success, size: .lg)
    let html = view.markup.html
    #expect(html.contains("progress--success"))
    #expect(html.contains("progress--lg"))
}

@Test("WebUISkeleton renders with variant")
func webuiSkeletonRenders() {
    let view = WebUISkeleton(shape: .title)
    let html = view.markup.html
    #expect(html.contains("class=\"skeleton skeleton--title\""))
    #expect(html.contains("aria-hidden=\"true\""))
}

@Test("WebUISkeleton renders multiple items")
func webuiSkeletonMultiple() {
    let view = WebUISkeleton(shape: .text, count: 3)
    let html = view.markup.html
    let count = html.components(separatedBy: "skeleton--text").count - 1
    #expect(count == 3)
}

@Test("WebUITable renders with view-based rows")
func webuiTableRenders() {
    let view = WebUITable<String>(
        headers: ["Name", "Age"],
        rows: [[Text("Alice"), Text("30")], [Text("Bob"), Text("25")]]
    )
    let html = view.markup.html
    #expect(html.contains("<table class=\"table table--striped table--hoverable\">"))
    #expect(html.contains("<th>Name</th>"))
    #expect(html.contains("<td>Alice</td>"))
}

@Test("WebUIEmptyState renders with action button")
func webuiEmptyStateWithAction() {
    let view = WebUIEmptyState(
        icon: .package,
        title: "No items",
        message: "Get started by adding an item.",
        action: ("Add Item", "add-btn")
    )
    let html = view.markup.html
    #expect(html.contains("No items"))
    #expect(html.contains("Add Item"))
    #expect(html.contains("id=\"add-btn\""))
    #expect(html.contains("<svg"))
    #expect(!html.contains("📦"))
}

@Test("WebUITooltip renders with position")
func webuiTooltipRenders() {
    let view = WebUITooltip("Helpful info", position: .bottom) {
        Text("Hover me")
    }
    let html = view.markup.html
    #expect(html.contains("class=\"tooltip tooltip--bottom\""))
    #expect(html.contains("Hover me"))
    #expect(html.contains("Helpful info"))
}

/// the dialog card, composed rather than owned: the card's own class and role,
/// the titled heading its `aria-labelledby` names, and the body column.
private func dialogCard(title: String, body: String) -> ViewNode {
    let titleID = "dialog-title"
    return Dialog(titleID: titleID, cardClass: ClassName(SheetClass.modal.css)) {
        Element(.h2, [.id(titleID)]) { Text(title) }
        Element(.div, [.sheetClass(SheetClass.modalBody)]) { Text(body) }
    }.viewNode
}

@Test("Dialog renders the card, the role and the body")
func webuiModalRenders() {
    let html = dialogCard(title: "Confirm", body: "Are you sure?").markup.html
    #expect(html.contains("class=\"modal\""))
    #expect(html.contains("role=\"dialog\""))
    #expect(html.contains("Confirm"))
    #expect(html.contains("Are you sure?"))
}

@Test("Dialog omits the footer when the caller adds none")
func webuiModalOmitsFooter() {
    let html = dialogCard(title: "Confirm", body: "Are you sure?").markup.html
    #expect(!html.contains("modal__footer"))
}

@Test("Dialog renders the footer when the caller adds one")
func webuiModalRendersFooter() {
    let html = Dialog(titleID: "dialog-title", cardClass: ClassName(SheetClass.modal.css)) {
        Element(.h2, [.id("dialog-title")]) { Text("Confirm") }
        Element(.div, [.sheetClass(SheetClass.modalBody)]) { Text("Content") }
        Element(.div, [.sheetClass(SheetClass.modalFooter)]) { Button("OK") {} }
    }.markup.html
    #expect(html.contains("modal__footer"))
    #expect(html.contains("OK"))
}

@Test("WebUIToast renders with dismissible close button")
func webuiToastRenders() {
    let view = WebUIToast(message: "Saved")
    let html = view.markup.html
    #expect(html.contains("toast__close"))
}

@Test("WebUIToast hides close button when not dismissible")
func webuiToastNotDismissible() {
    let view = WebUIToast(message: "Saved", dismissible: false)
    let html = view.markup.html
    #expect(!html.contains("toast__close"))
}

// MARK: - Integration Tests

@Test("composing a page with multiple components")
func composePage() {
    let page = Div(class: "page") {
        Header(class: "page-header") {
            Button("Menu") {}.buttonStyle(.ghost).controlSize(.sm)
            Heading("My App", level: .h1)
        }
        Main(class: "page-content") {
            WebUICard(elevation: .outlined) {
                alertPanel(tone: .info, message: "Welcome back!")
                WebUITable<String>(
                    headers: ["Item", "Status"],
                    rows: [[Text("Task 1"), Text("Done")], [Text("Task 2"), Text("Pending")]]
                )
            }
        }
        Footer(class: "page-footer") {
            Text("© 2026")
        }
    }

    let html = page.markup.html
    #expect(html.contains("class=\"page\""))
    #expect(html.contains("class=\"page-header\""))
    #expect(html.contains("class=\"page-content\""))
    #expect(html.contains("class=\"page-footer\""))
    #expect(html.contains("My App"))
    #expect(html.contains("Welcome back!"))
    #expect(html.contains("Task 1"))
    #expect(html.contains("© 2026"))
}

@Test("HTMLDocument with full WebUI theme")
func htmlDocumentWithTheme() {
    let body = Div(class: "app") {
        Button("Get Started") {}.buttonStyle(.primary)
    }.markup.html

    let doc = HTMLDocument(
        title: "WebUI App",
        body: { Raw(.trusted(body)) },
        styles: CSSStylesheet([CSSRule(":root", [.custom(.custom("--color-primary-500"), .authored("#6366f1"))])]),
        head: "<meta name=\"theme-color\" content=\"#6366f1\">"
    )

    let html = doc.markup.html
    #expect(html.contains("<title>WebUI App</title>"))
    #expect(html.contains("--color-primary-500"))
    #expect(html.contains("Get Started"))
    #expect(html.contains("<meta name=\"theme-color\""))
}

// MARK: - New API Tests

@Test("Input renders with value attribute")
func inputWithValue() {
    let view = Input(id: "name", value: "John")
    let html = view.markup.html
    #expect(html.contains("value=\"John\""))
}

@Test("Input omits value when empty")
func inputOmitsEmptyValue() {
    let view = Input(placeholder: "Enter name")
    let html = view.markup.html
    #expect(!html.contains("value="))
}

@Test("Input omits placeholder when empty")
func inputOmitsEmptyPlaceholder() {
    let view = Input(value: "John")
    let html = view.markup.html
    #expect(!html.contains("placeholder="))
}

@Test("ForEach renders collection elements")
func forEachRendersCollection() {
    let view = ForEach(["A", "B", "C"]) { item in
        Text(item)
    }
    #expect(view.markup.html == "ABC")
}

@Test("ForEach renders integer range")
func forEachRendersRange() {
    let view = ForEach(0..<3) { i in
        Text("\(i)")
    }
    #expect(view.markup.html == "012")
}

@Test("ForEach with complex content")
func forEachComplex() {
    let view = ForEach(["X", "Y"]) { item in
        Span {
            Text(item)
        }
    }
    let html = view.markup.html
    #expect(html == "<span>X</span><span>Y</span>")
}

@Test("ForEach works with non-Hashable elements")
func forEachNonHashable() {
    struct Item: Sendable {
        let name: String
    }
    let items = [Item(name: "A"), Item(name: "B")]
    let view = ForEach(items) { item in
        Text(item.name)
    }
    #expect(view.markup.html == "AB")
}

@Test("Group renders children without wrapper")
func groupRendersWithoutWrapper() {
    let view = Group {
        Text("A")
        Text("B")
    }
    #expect(view.markup.html == "AB")
}

@Test("Form renders with action and method")
func formRendersWithAction() {
    let view = Form(action: "/submit", method: "post") {
        Input(id: "name", placeholder: "Name")
        Button("Submit")
    }
    let html = view.markup.html
    #expect(html.hasPrefix("<form"))
    #expect(html.contains("action=\"/submit\""))
    #expect(html.contains("method=\"post\""))
    #expect(html.contains("</form>"))
}

@Test("Form renders without action when empty")
func formEmptyAction() {
	let view = Form {
		Text("No action")
	}
	let html = view.markup.html
	#expect(html.contains(" action=") == false, "got \\(html)")
}

@Test("WebUIDocument renders complete page with theme")
func webuiDocumentRenders() {
    let doc = WebUIDocument(title: "Test") {
        Button("Go") {}.buttonStyle(.primary)
    }
    let html = doc.markup.html
    #expect(html.hasPrefix("<!DOCTYPE html>"))
    #expect(html.contains("<title>Test</title>"))
    #expect(html.contains("href=\"\(DesignSystemAssets.stylesheetURL)\""))
    #expect(DesignSystemAssets.minifiedCss.contains("--color-primary-500"))
    #expect(html.contains("class=\"button button--primary\""))
}

@Test("WebUIDocument dev mode links external assets")
func webuiDocumentDevMode() {
    let doc = WebUIDocument(
        title: "Dev",
        body: { Raw(.trusted("<p>Dev</p>")) },
        devMode: true
    )
    let html = doc.markup.html
    #expect(html.contains("<link rel=\"stylesheet\" href=\"/ui/styles.css\">"))
    #expect(!html.contains("<style>"))
}

@Test("htmlEscape fast path returns original for safe strings")
func htmlEscapeFastPath() {
    let safe = "hello world"
    let result = htmlEscape(safe)
    #expect(result == safe)
}

@Test("htmlEscape single-pass produces correct output")
func htmlEscapeSinglePass() {
    #expect(htmlEscape("") == "")
    #expect(htmlEscape("safe") == "safe")
    #expect(htmlEscape("a&b<c>d\"e'f") == "a&amp;b&lt;c&gt;d&quot;e&#39;f")
    #expect(htmlEscape("&&&") == "&amp;&amp;&amp;")
    #expect(htmlEscape("<<<") == "&lt;&lt;&lt;")
}

// MARK: - WebSocket Protocol Tests

@Test("WSOutgoing.update encodes with optional seq")
func wsOutgoingUpdateWithSeq() throws {
    let msg = WSOutgoing.update(fragments: [
        FragmentUpdate(id: "test", html: "<p>Hello</p>")
    ], seq: 42)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"update\""))
    #expect(json.contains("\"seq\":42"))
    #expect(json.contains("\"id\":\"test\""))
}

@Test("WSOutgoing.update encodes without seq")
func wsOutgoingUpdateWithoutSeq() throws {
    let msg = WSOutgoing.update(fragments: [
        FragmentUpdate(id: "a", html: "<span>A</span>")
    ])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"update\""))
    #expect(!json.contains("\"seq\""))
}

@Test("WSOutgoing.update encodes the per-fragment transition flag")
func wsOutgoingUpdateTransitionFlag() throws {
    let msg = WSOutgoing.update(fragments: [
        FragmentUpdate(id: "animated", html: "<p>A</p>"),
        FragmentUpdate(id: "hot", html: "<p>B</p>", transition: false)
    ])
    // the data-free jsonText path is the wire encoder (broadcast + per-connection).
    let json = msg.jsonText
    #expect(json.contains("\"transition\":false"))
    // exactly one fragment carries the flag — the default stays absent.
    #expect(json.components(separatedBy: "\"transition\"").count == 2)
    // the Codable path agrees and never emits an explicit null.
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let encoded = String(data: try encoder.encode(msg), encoding: .utf8)!
    #expect(encoded.contains("\"transition\":false"))
    #expect(!encoded.contains("\"transition\":null"))
}

@Test("WSOutgoing.update encodes append and text ops")
func wsOutgoingUpdateOps() throws {
    let msg = WSOutgoing.update(fragments: [
        FragmentUpdate.append(id: "chat-inner", html: "<div id=\"msg-1\">m</div>", before: "live-turn"),
        FragmentUpdate.text(id: "live-turn-body", value: "hello"),
        FragmentUpdate(id: "plain", html: "<p>x</p>"),
    ])
    let json = msg.jsonText
    #expect(json.contains("\"op\":\"append\""))
    #expect(json.contains("\"before\":\"live-turn\""))
    #expect(json.contains("\"op\":\"text\""))
    #expect(json.contains("\"text\":\"hello\""))
    // exactly the two op fragments carry "op"; the default replace emits none.
    #expect(json.components(separatedBy: "\"op\"").count == 3)
}

@Test("FragmentUpdate ops round-trip")
func fragmentUpdateOpsRoundTrip() throws {
    let appended = FragmentUpdate.append(id: "c", html: "<div id=\"k\">k</div>", before: "anchor")
    let appendBack = try JSONDecoder().decode(FragmentUpdate.self, from: try JSONEncoder().encode(appended))
    #expect(appendBack.op == .append)
    #expect(appendBack.before == "anchor")
    let texted = FragmentUpdate.text(id: "t", value: "v")
    let textBack = try JSONDecoder().decode(FragmentUpdate.self, from: try JSONEncoder().encode(texted))
    #expect(textBack.op == .text)
    #expect(textBack.text == "v")
    // legacy payloads (no op fields) decode with a nil op = replace.
    let legacy = Data("{\"id\":\"legacy\",\"html\":\"<p>L</p>\"}".utf8)
    let legacyBack = try JSONDecoder().decode(FragmentUpdate.self, from: legacy)
    #expect(legacyBack.op == nil)
    #expect(legacyBack.text == nil)
}

@Test("WSOutgoing.redirect encodes with replace")
func wsOutgoingRedirect() throws {
    let msg = WSOutgoing.redirect(url: "/login", replace: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"redirect\""))
    #expect(json.contains("\"url\":\"/login\""))
    #expect(json.contains("\"replace\":true"))
}

@Test("WSOutgoing.state encodes path and value")
func wsOutgoingState() throws {
    let msg = WSOutgoing.state(path: "user.name", value: "Alice")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"state\""))
    #expect(json.contains("\"path\":\"user.name\""))
    #expect(json.contains("\"value\":\"Alice\""))
}

@Test("WSOutgoing.error encodes code and message")
func wsOutgoingError() throws {
    let msg = WSOutgoing.error(code: "NOT_FOUND", message: "Resource not found")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"error\""))
    #expect(json.contains("\"code\":\"NOT_FOUND\""))
    #expect(json.contains("\"message\":\"Resource not found\""))
}

@Test("WSOutgoing.reload encodes correctly")
func wsOutgoingReload() throws {
    let msg = WSOutgoing.reload
    let data = try JSONEncoder().encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json == "{\"type\":\"reload\"}")
}

@Test("WSOutgoing.pong encodes correctly")
func wsOutgoingPong() throws {
    let msg = WSOutgoing.pong
    let data = try JSONEncoder().encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json == "{\"type\":\"pong\"}")
}

@Test("WSOutgoing.token encodes the refresh token")
func wsOutgoingToken() throws {
    let msg = WSOutgoing.token("tok-abc")
    let data = try JSONEncoder().encode(msg)
    let json = String(data: data, encoding: .utf8)!
    #expect(json.contains("\"type\":\"token\""))
    #expect(json.contains("\"token\":\"tok-abc\""))
    // the data-free jsonText path agrees with the Codable emission.
    #expect(msg.jsonText.contains("\"type\":\"token\""))
    #expect(msg.jsonText.contains("\"token\":\"tok-abc\""))
}

@Test("WSOutgoing does not include script type")
func wsOutgoingNoScriptType() throws {
    let mirror = Mirror(reflecting: WSOutgoing.pong)
    let cases = mirror.children
    let hasScript = cases.contains { String(describing: $0.0) == "script" }
    #expect(!hasScript)
}

@Test("WSIncoming.event decodes correctly")
func wsIncomingEvent() throws {
    let json = "{\"type\":\"event\",\"component\":\"btn-1\",\"event\":\"click\",\"data\":{\"key\":\"val\"}}"
    let data = json.data(using: .utf8)!
    let msg = try JSONDecoder().decode(WSIncoming.self, from: data)
    guard case .event(let component, let event, let data, let token) = msg else {
        Issue.record("Expected .event")
        return
    }
    #expect(component == "btn-1")
    #expect(event == .click)
    #expect(data["key"] == "val")
    #expect(token == nil)
}

@Test("WSIncoming.event decodes an optional render token")
func wsIncomingEventToken() throws {
    let json = "{\"type\":\"event\",\"component\":\"btn-1\",\"event\":\"click\",\"data\":{},\"token\":\"tok-abc\"}"
    let data = json.data(using: .utf8)!
    let msg = try JSONDecoder().decode(WSIncoming.self, from: data)
    guard case .event(_, _, _, let token) = msg else {
        Issue.record("Expected .event")
        return
    }
    #expect(token == "tok-abc")
}

@Test("WSIncoming.ping decodes correctly")
func wsIncomingPing() throws {
    let json = "{\"type\":\"ping\"}"
    let data = json.data(using: .utf8)!
    let msg = try JSONDecoder().decode(WSIncoming.self, from: data)
    guard case .ping(let token) = msg else {
        Issue.record("Expected .ping")
        return
    }
    #expect(token == nil)
}

@Test("WSIncoming.navigate decodes correctly")
func wsIncomingNavigate() throws {
    let json = "{\"type\":\"navigate\",\"url\":\"/dashboard\"}"
    let data = json.data(using: .utf8)!
    let msg = try JSONDecoder().decode(WSIncoming.self, from: data)
    guard case .navigate(let url, let token) = msg else {
        Issue.record("Expected .navigate")
        return
    }
    #expect(url == "/dashboard")
    #expect(token == nil)
}

// MARK: - Content Security Policy Tests

@Test("HTMLDocument with CSP includes meta tag")
func htmlDocumentWithCSP() {
    let doc = HTMLDocument(
        title: "Secure",
        body: { Raw(.trusted("<p>Content</p>")) },
        contentSecurityPolicy: "default-src 'self'; script-src 'self'"
    )
    let html = doc.markup.html
    #expect(html.contains("Content-Security-Policy"))
    #expect(html.contains("default-src 'self'"))
    #expect(html.contains("script-src 'self'"))
}

@Test("HTMLDocument without CSP omits meta tag when disabled")
func htmlDocumentWithoutCSP() {
    let doc = HTMLDocument(title: "Plain", body: { Raw(.trusted("<p>Content</p>")) }, contentSecurityPolicy: "")
    let html = doc.markup.html
    #expect(!html.contains("Content-Security-Policy"))
}

@Test("WebUIDocument with CSP includes meta tag")
func webuiDocumentWithCSP() {
    let doc = WebUIDocument(
        title: "Secure",
        body: { Raw(.trusted("<p>Content</p>")) },
        contentSecurityPolicy: "default-src 'self'"
    )
    let html = doc.markup.html
    #expect(html.contains("Content-Security-Policy"))
    #expect(html.contains("default-src 'self'"))
}

@Test("FragmentUpdate encodes and decodes")
func fragmentUpdateRoundTrip() throws {
    let original = FragmentUpdate(id: "test-id", html: "<div>Content</div>")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    let data = try encoder.encode(original)
    let decoded = try JSONDecoder().decode(FragmentUpdate.self, from: data)
    #expect(decoded.id == "test-id")
    #expect(decoded.html == "<div>Content</div>")
    #expect(decoded.transition == nil)
    #expect(!String(data: data, encoding: .utf8)!.contains("\"transition\""))
    // the per-fragment transition flag round-trips.
    let flagged = FragmentUpdate(id: "hot", html: "<p>B</p>", transition: false)
    let flaggedData = try encoder.encode(flagged)
    let flaggedDecoded = try JSONDecoder().decode(FragmentUpdate.self, from: flaggedData)
    #expect(flaggedDecoded.transition == false)
    // legacy payloads (no flag) decode with the transition policy in charge.
    let legacy = Data("{\"id\":\"legacy\",\"html\":\"<p>L</p>\"}".utf8)
    let legacyDecoded = try JSONDecoder().decode(FragmentUpdate.self, from: legacy)
    #expect(legacyDecoded.id == "legacy")
    #expect(legacyDecoded.transition == nil)
}

// MARK: - Event Handling Tests

@Test("EventRouter generates unique component IDs")
func eventRouterUniqueIDs() {
    let router = EventRouter()
    let id1 = router.nextComponentID()
    let id2 = router.nextComponentID()
    let id3 = router.nextComponentID()
    #expect(id1 == ComponentID(IDToken(rawHash: 0)))
    #expect(id2 == ComponentID(IDToken(rawHash: 1)))
    #expect(id3 == ComponentID(IDToken(rawHash: 2)))
    #expect(id1.value.hasPrefix("i-"))
    #expect(id1 != id2)
    #expect(id2 != id3)
}

@Test("EventRouter registers and dispatches handlers")
func eventRouterDispatch() async {
    let router = EventRouter()
    let componentID = router.nextComponentID()

    router.register(outcome: { event in
        #expect(event.component == componentID)
        #expect(event.event == "click")
        #expect(event.data["key"] == "value")
        return .fragments([FragmentUpdate(id: "result", html: "<span>Done</span>")])
    }, for: componentID)

    let updates = await router.handle(EventData(
        component: componentID,
        event: "click",
        data: ["key": "value"]
    ))

    #expect(updates.count == 1)
    #expect(updates[0].id == "result")
    #expect(updates[0].html == "<span>Done</span>")
}

@Test("EventRouter returns empty for unregistered component")
func eventRouterUnregistered() async {
    let router = EventRouter()
    let updates = await router.handle(EventData(
        component: ComponentID(seed: "nonexistent"),
        event: "click",
        data: [:]
    ))
    #expect(updates.isEmpty)
}

@Test("EventRouter reset clears all handlers")
func eventRouterReset() async {
    let router = EventRouter()
    let id = router.nextComponentID()
    router.register(outcome: { _ in .fragments([FragmentUpdate(id: "x", html: "x")]) }, for: id)
    router.reset()

    let updates = await router.handle(EventData(
        component: id,
        event: "click",
        data: [:]
    ))
    #expect(updates.isEmpty)
}

@Test("EventHandlerModifier emits data-component-id when context is set")
func eventHandlerModifierEmitsComponentID() {
    let router = EventRouter()
    let context = RenderContext(router: router)

    let html = RenderContext.$current.withValue(context) {
        Text("Hello")
            .on(.click) { _ in .fragments([]) }
            .markup.html
    }

    #expect(html.contains("data-component-id"))
    #expect(html.contains("data-event=\"click\""))
    #expect(html.contains("Hello"))
}

@Test("EventHandlerModifier emits the raw component id, not the struct's debug description")
func eventHandlerModifierEmitsRawComponentID() {
    let router = EventRouter()
    let context = RenderContext(router: router)

    let html = RenderContext.$current.withValue(context) {
        Text("Hello")
            .on(.click) { _ in .fragments([]) }
            .markup.html
    }

    // The attribute must carry the bare id (c0), never the Swift struct's
    // debugDescription ("ComponentID(value: \"c0\")"), or the runtime's event
    // delegation can't route the click back to the registered handler.
    #expect(html.contains("data-component-id=\"\(ComponentID(IDToken(rawHash: 0)).value)\""), "emitted: \(html)")
    #expect(!html.contains("ComponentID(value:"))
}

@Test("EventHandlerModifier passes through without context")
func eventHandlerModifierWithoutContext() {
    let html = Text("Hello")
        .on(.click) { _ in .fragments([]) }
        .markup.html

    // Without RenderContext, the modifier passes content through unchanged
    #expect(html == "Hello")
}

@Test("EventHandlerModifier injects into root element of block view")
func eventHandlerModifierOnBlockView() {
    let router = EventRouter()
    let context = RenderContext(router: router)

    let html = RenderContext.$current.withValue(context) {
        Div { Text("Click me") }
            .on(.click) { _ in .fragments([FragmentUpdate(id: "result", html: "<span>Clicked</span>")]) }
            .markup.html
    }

    // data-component-id should be on the div, not a wrapping span
    #expect(html.contains("<div data-component-id="))
    #expect(!html.hasPrefix("<span"))
}

@Test("every rendered data-component-id has a registered handler")
func handlerRegistrationMatchesRenderedComponents() async {
    let counter = ClickCounter()
    let router = EventRouter()
    let html: String = RenderContext.$current.withValue(RenderContext(router: router)) {
        Div(class: "demo") {
            Button("+")
                .on(.click) { _ in counter.clicks += 1; return .fragments([]) }
            Button("-")
                .on(.click) { _ in counter.clicks -= 1; return .fragments([]) }
            Input(id: "echo-field", name: "echo")
                .on(.input) { _ in .fragments([]) }
        }.markup.html
    }
    let renderedHandlers = html.components(separatedBy: "data-component-id=").count - 1
    #expect(renderedHandlers == 3, "render should emit one data-component-id per handler")
    #expect(router.handlerCount == 3, "router should register one handler per modifier")
    _ = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
    #expect(counter.clicks == 1, "registered c0 handler should have run")
}

@Test("onOptimisticClick emits a data-optimistic prediction and registers the perform handler")
func optimisticClickModifierWiring() async {
    let counter = ClickCounter()
    let router = EventRouter()
    let html: String = RenderContext.$current.withValue(RenderContext(router: router)) {
        Button("Reset")
            .onOptimisticClick(
                predict: { [FragmentUpdate(id: "counter-value", html: "<div>0</div>")] },
                perform: { _ in counter.resets += 1; return .fragments([]) }
            )
            .markup.html
    }
    #expect(html.contains("data-optimistic="), "prediction attribute missing: \(html)")
    #expect(html.contains("&quot;counter-value&quot;"), "prediction json not attribute-escaped: \(html)")
    #expect(router.handlerCount == 1, "optimistic click should register the perform handler")
    _ = await router.handle(EventData(component: ComponentID(IDToken(rawHash: 0)), event: "click", data: [:]))
    #expect(counter.resets == 1, "perform handler should have run")
}

final class ClickCounter: @unchecked Sendable {
    var clicks = 0
    var resets = 0
}

@Test("token-backed modifiers emit var() references")
func tokenModifiersEmitVarReferences() {
    // each declaration folds into its own harvested rule: the element names the
    // class, and the page's host layer carries the token spelling.
    let padding = Style([.padding(4)])
    let color = Style([.color(.primary)])
    let node = Text("Hi")
        .padding(4)
        .foregroundStyle(.primary)
    let html = node.markup.html
    // a text node's own tag is the span wrapper, so each fold stacks its class
    // in call order — the div-rooted case merges into one rule instead.
    #expect(
        html.contains("class=\"\(padding.token.cssClass) \(color.token.cssClass)\""),
        "got: \(html)"
    )
    let page = WebUIDocument(title: "tokens", body: { node }, includeRuntime: false, stylesheetURL: nil)
    let sheet = page.harvestedManifest.compiledStyles.css
    #expect(
        sheet.contains(".\(padding.token.cssClass){padding:var(--space-4);}"),
        "got: \(sheet)"
    )
    #expect(
        sheet.contains(".\(color.token.cssClass){color:var(--color-primary-500);}"),
        "got: \(sheet)"
    )
}

@Test("expanded fluent event modifiers emit data-event attributes the runtime delegates")
func expandedEventModifiersEmitDataEvent() {
    let router = EventRouter()
    let html: String = RenderContext.$current.withValue(RenderContext(router: router)) {
        Div {
            Button("k").on(.keydown) { _ in .fragments([]) }
            Button("u").on(.keyup) { _ in .fragments([]) }
            Button("p").on(.keypress) { _ in .fragments([]) }
            Button("md").on(.mousedown) { _ in .fragments([]) }
            Button("mo").on(.mouseover) { _ in .fragments([]) }
            Button("mu").on(.mouseup) { _ in .fragments([]) }
            Button("mout").on(.mouseout) { _ in .fragments([]) }
        }.markup.html
    }
    for event in ["keydown", "keyup", "keypress", "mousedown", "mouseup", "mouseover", "mouseout"] {
        #expect(html.contains("data-event=\"\(event)\""), "missing \(event) in: \(html)")
    }
    #expect(router.handlerCount == 7, "one handler per event modifier")
}
