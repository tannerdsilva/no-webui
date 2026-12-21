import Foundation
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire

// MARK: - Package root

func packageRootURL() -> URL {
	var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
	while true {
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return url
		}
		let parent = url.deletingLastPathComponent()
		if parent == url {
			return url
		}
		url = parent
	}
}

func readDesignerAsset(_ name: String) throws -> [UInt8] {
	let path = packageRootURL().appendingPathComponent("designer/assets/\(name)")
	return [UInt8]((try String(contentsOf: path, encoding: .utf8)).utf8)
}

// MARK: - Deployment integrity

@Test("embedded css is byte-identical to designer/assets/design-system.css")
func embeddedCSSMatchesSource() throws {
	let source = try readDesignerAsset("design-system.css")
	let embedded = Array(WebUIAssets.css.utf8)
	#expect(source == embedded, "embedded WebUIAssets.css differs from designer/assets/design-system.css (\(embedded.count) vs \(source.count) bytes)")
}

@Test("embedded css pins the progress groove and left-anchor fixes")
func embeddedCSPinsVisualFixes() {
	let css = WebUIAssets.css
	#expect(css.contains("color-mix(in srgb, var(--color-neutral-200) 45%, var(--color-bg))"), "progress groove color missing from embedded css")
	#expect(css.contains("box-shadow: inset 0 1px 2px rgba(15, 23, 42, 0.12)"), "progress groove inset shadow missing from embedded css")
	#expect(css.contains("flex-direction: row"), "progress left-anchor fix missing from embedded css")
	#expect(css.contains("grid-area: 1 / 1"), "zstack overlap fix missing from embedded css")
}

@Test("runtime resolves form controls whose data-component-id sits on their label")
func runtimeResolvesLabelForInputs() throws {
	let js = WebUIAssets.engine
	#expect(js.contains("data-component-id"), "runtime no longer carries the component-id lookup")
	#expect(js.contains("target.labels"), "runtime lost the labels[] resolution for inputs (typing would stop round-tripping)")
	#expect(js.contains("label[for=\""), "runtime lost the label[for=id] fallback for inputs")
}

@Test("runtime sends keydown modifier keys as strings to match the wire protocol")
func runtimeStringifiesKeydownModifiers() throws {
	let js = WebUIAssets.engine
	#expect(js.contains("String(event.ctrlKey)"), "runtime sends ctrlKey as a JS boolean, but WSIncoming.data is [String: String]")
	#expect(js.contains("String(event.shiftKey)"), "runtime sends shiftKey as a JS boolean; Swift decode would reject the event")
	#expect(js.contains("String(event.altKey)"), "runtime sends altKey as a JS boolean; Swift decode would reject the event")
	#expect(js.contains("String(event.metaKey)"), "runtime sends metaKey as a JS boolean; Swift decode would reject the event")
}

@Test("composer submits on Enter; Shift+Enter inserts a newline")
func runtimeComposerEnterSubmits() throws {
	// the composer's Enter-to-submit is the core kernel's `data-submit-on-enter`
	// behavior (S-B08 moved it out of the retired forms shard), not a
	// `form.composer` special case in the core engine: `plain` submits on Enter
	// and leaves Shift+Enter to insert a newline; the bare legacy rule exempts
	// a textarea; the IME guard and the `data-prevent-enter="false"` opt-out
	// hold in every mode.
	let engine = WebUIAssets.kernel
	#expect(!engine.contains("closest('form.composer')"), "the deleted form.composer Enter hack is back in the core engine")
	#expect(!engine.contains("form.composer"), "the core engine still special-cases a composer form")
	#expect(engine.contains("BEHAVIORS['data-submit-on-enter']"), "the kernel lost the Enter-to-submit binder")
	#expect(engine.contains("mode==='plain'"), "the plain-mode branch is missing")
	#expect(engine.contains("submit=!e.shiftKey;"), "plain mode must submit on Enter and let Shift+Enter insert a newline")
	#expect(engine.contains("mode==='meta'"), "the meta-mode branch is missing")
	#expect(engine.contains("el.tagName!=='TEXTAREA'"), "the legacy mode must leave a textarea exempt")
	#expect(engine.contains("e.isComposing||e.keyCode===229"), "the IME guard is missing")
	#expect(engine.contains("getAttribute('data-prevent-enter')==='false'"), "the per-control opt-out is missing")
	#expect(engine.contains("form.requestSubmit()"), "the submit path must requestSubmit")
	#expect(!engine.contains("form.composer"), "the composer hack must not survive in the kernel")
	let forms = WebUIClientModules.fragments["forms"] ?? ""
	#expect(!forms.contains("BEHAVIORS['data-submit-on-enter']"),
		"the retired forms shard must not register a second submit-on-enter binder")
	// the typed door serializes the same attribute: empty for the bare legacy
	// rule, the mode name for plain/meta.
	#expect(SubmitOnEnterAttribute.name == "data-submit-on-enter")
	#expect(SubmitOnEnterAttribute.clientFeature == .core)
	#expect(SubmitOnEnter(mode: .plain).attribute().value == "plain")
	#expect(SubmitOnEnter(mode: .meta).attribute().value == "meta")
	#expect(SubmitOnEnter().attribute().value == "")
}

@Test("an empty fragment html removes the element (ElementRef.remove() contract)")
func runtimeEmptyFragmentRemovesElement() throws {
	let js = WebUIAssets.kernel
	// ElementRef.remove()/me.remove() emit FragmentUpdate(id:, html: "") — the
	// runtime must treat an empty fragment as "remove the element", never as a
	// no-op replace. this is the pinned contract behind the .onDismiss API.
	#expect(js.contains("if(!fragment.firstChild)"), "runtime lost the empty-fragment removal branch (ElementRef.remove() would no-op)")
	#expect(js.contains("el.remove()"), "runtime lost the element removal call")
}

// MARK: - WCAG contrast guardrail
//
// The design system is tuned by eye; this test makes that tuning checkable.
// It reads the actual fg/bg token values out of the embedded CSS (light, and
// the dark @media remap) and asserts every pair below clears WCAG AA (>= 4.5).
// If a future retune darkens a token and breaks legibility, this fails the build.

func wcagLuminance(_ hex: String) -> Double {
	var h = hex
	if h.hasPrefix("#") { h.removeFirst() }
	if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
	guard h.count == 6 else { return 0 }
	let chars = Array(h)
	func channel(_ i: Int) -> Double {
		let v = Double(Int(String(chars[i*2..<i*2+2]), radix: 16) ?? 0) / 255.0
		return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
	}
	let r = channel(0), g = channel(1), b = channel(2)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

func wcagRatio(_ a: String, _ b: String) -> Double {
	let la = wcagLuminance(a), lb = wcagLuminance(b)
	let hi = max(la, lb), lo = min(la, lb)
	return (hi + 0.05) / (lo + 0.05)
}

// Read the hex value of a CSS custom property within a given CSS substring.
func cssTokenValue(_ name: String, in css: String) -> String? {
	guard let range = css.range(of: "--\(name):") else { return nil }
	let tail = css[range.upperBound...]
	let stop = tail.firstIndex(where: { $0 == ";" || $0.isNewline }) ?? tail.endIndex
	return String(tail[..<stop]).trimmingCharacters(in: .whitespaces)
}

// Composite an `rgba(...)` soft token over a substrate — what the browser
// actually paints for a tinted surface. Returns `#rrggbb`, or nil if either
// value cannot be parsed.
func softTint(_ name: String, in css: String, over substrate: String) -> String? {
	guard let raw = cssTokenValue(name, in: css) else { return nil }
	// the light soft tokens are opaque hex; the dark ones are rgba and have to
	// be composited over whatever surface they sit on.
	if raw.hasPrefix("#") { return raw }
	let nums = raw.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
		.filter { !$0.isEmpty }
		.compactMap(Double.init)
	guard nums.count >= 4 else { return nil }
	var hex = substrate
	if hex.hasPrefix("#") { hex.removeFirst() }
	if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
	guard hex.count == 6 else { return nil }
	var channels: [Int] = []
	var idx = hex.startIndex
	while idx < hex.endIndex, let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) {
		guard let v = Int(hex[idx..<next], radix: 16) else { return nil }
		channels.append(v)
		idx = next
	}
	guard channels.count == 3 else { return nil }
	let a = nums[3]
	func mix(_ c: Double, _ s: Int) -> Int { Int((c * a + Double(s) * (1 - a)).rounded()) }
	return String(format: "#%02x%02x%02x", mix(nums[0], channels[0]), mix(nums[1], channels[1]), mix(nums[2], channels[2]))
}

@Test("solid action buttons meet WCAG AA in light mode")
func lightSolidButtonContrast() {
	let css = WebUIAssets.css
	#expect(wcagRatio("#ffffff", cssTokenValue("color-success-strong", in: css) ?? "000000") >= 4.5, "light success button label below AA")
	#expect(wcagRatio("#ffffff", cssTokenValue("color-warning-strong", in: css) ?? "000000") >= 4.5, "light warning button label below AA")
	#expect(wcagRatio("#ffffff", cssTokenValue("color-danger", in: css) ?? "000000") >= 4.5, "light danger button label below AA")
}

@Test("faint text and links meet WCAG AA on their surfaces (light + dark)")
func faintAndLinkContrast() {
	let css = WebUIAssets.css
	// light: faint text on the page background
	#expect(wcagRatio(cssTokenValue("color-text-faint", in: css) ?? "000000",
	                  cssTokenValue("color-bg", in: css) ?? "ffffff") >= 4.5, "light faint text below AA on page bg")
	// dark: faint text on the raised surface (the dark rules live under
	// [data-theme="dark"] — the runtime theme contract).
	let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
	let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
	#expect(wcagRatio(cssTokenValue("color-text-faint", in: dark) ?? "000000",
	                  cssTokenValue("color-bg-raised", in: dark) ?? "000000") >= 4.5, "dark faint text below AA on raised surface")
}

@Test("dark-mode solid buttons keep labels legible on the bright fill")
func darkSolidButtonContrast() {
	let css = WebUIAssets.css
	// The dark [data-theme="dark"] block re-tints success/warning/danger to
	// bright fills; the label must be the dark on-color ink (not white) to
	// stay legible.
	let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
	let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
	let ink = cssTokenValue("color-on-color", in: dark) ?? "000000"
	for token in ["color-success", "color-warning", "color-danger"] {
		let fill = cssTokenValue(token, in: dark) ?? "000000"
		#expect(wcagRatio(ink, fill) >= 4.5, "dark \(token) button label below AA on its bright fill")
	}
	// Guard: the override must actually be present, not accidentally dropped.
	#expect(dark.contains(".button.button--success"), "dark solid-button ink override missing (white-on-bright would return)")
}

@Test("tint-ink pairs stay legible in dark: selected list title, active segmented count")
func darkTintInkContrast() {
	let css = WebUIAssets.css
	let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
	let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
	let ink = cssTokenValue("color-primary-400", in: dark) ?? "000000"
	for surface in ["color-primary-50", "color-primary-100"] {
		let tint = cssTokenValue(surface, in: dark) ?? "000000"
		#expect(wcagRatio(ink, tint) >= 4.5, "dark \(surface) tint ink below AA — the tint-ink pair goes dim")
	}
	// Guard: the overrides must be present, not silently dropped. the deep
	// primary inks (700–900) are not remapped for dark, so the pair needs its
	// own rule rather than inheriting the light ink.
	#expect(dark.contains(".list__item--selected .list__title"), "dark selected-title ink override missing")
	#expect(dark.contains(".segmented__item--active .segmented__count"), "dark active-count ink override missing")
}

@Test("the alert and banner close glyphs meet AA on every tint, in both themes")
func alertCloseContrast() {
	let css = WebUIAssets.css
	let darkStart = css.range(of: ":root[data-theme=\"dark\"]")
	let dark = darkStart.map { String(css[$0.lowerBound...]) } ?? css
	let softs = ["color-info-soft", "color-success-soft", "color-warning-soft", "color-danger-soft"]

	let lightInk = cssTokenValue("color-text", in: css) ?? "000000"
	let lightSurface = cssTokenValue("color-bg-raised", in: css) ?? "ffffff"
	for soft in softs {
		guard let tint = softTint(soft, in: css, over: lightSurface) else {
			Issue.record("could not composite light \(soft)")
			continue
		}
		#expect(wcagRatio(lightInk, tint) >= 4.5, "alert close ink below AA on light \(soft)")
	}

	let darkInk = cssTokenValue("color-text", in: dark) ?? "000000"
	let darkSurface = cssTokenValue("color-bg-raised", in: dark) ?? "000000"
	for soft in softs {
		guard let tint = softTint(soft, in: dark, over: darkSurface) else {
			Issue.record("could not composite dark \(soft)")
			continue
		}
		#expect(wcagRatio(darkInk, tint) >= 4.5, "alert close ink below AA on dark \(soft)")
	}

	// Guard: each close must inherit its surface's own ink — re-adding an
	// override is the regression that had both at 4.45:1 on the info tint.
	for rule in [".alert__close {", ".banner__close {"] {
		guard let found = css.range(of: rule) else {
			Issue.record("\(rule) missing from the sheet")
			continue
		}
		let body = css[found.upperBound...].prefix { $0 != "}" }
		#expect(!body.contains("color:"), "\(rule) re-added an ink override; it must inherit its surface ink")
	}
}

// MARK: - JS runtime event-pipeline resilience
//
// These guardrails pin the debounce + liveness + focus behavior of the JS
// runtime so a regression that re-introduces per-keystroke flooding, a dead
// keepalive, or focus loss on fragment patch fails the build.

@Test("runtime debounces input with trailing + max-wait semantics")
func runtimeInputDebounceSemantics() {
	let js = WebUIAssets.kernel
	#expect(js.contains("setTimeout(entry.flush,config.debounceInputMs)"), "input debounce no longer schedules a trailing flush on debounceInputMs")
	#expect(js.contains("config.debounceMaxWaitMs"), "input debounce lost its max-wait cap")
	#expect(js.contains("entry.lastSent"), "input debounce lost its last-send timestamp (max-wait would stop enforcing)")
}

@Test("runtime clears the keepalive timer when a pong arrives")
func runtimePongClearsKeepalive() {
	let js = WebUIAssets.kernel
	#expect(js.contains("msg.type==='pong'"), "runtime no longer detects pong messages")
	#expect(js.contains("clearTimeout(pongTimer)"), "pong no longer cancels the pending reconnect timer (liveness detection is dead)")
}

@Test("runtime preserves focus across fragment patches")
func runtimePreservesFocusOnPatch() {
	let js = WebUIAssets.kernel
	#expect(js.contains("document.activeElement"), "runtime no longer records which input had focus before a patch")
	#expect(js.contains("function isFocused(el,kind)"), "runtime lost the per-control focus probe")
	#expect(js.contains("plan.focused"), "runtime lost the per-input focused flag")
	#expect(js.contains("el.focus()"), "runtime no longer restores focus after replacing a fragment")
}

@Test("runtime coerces multi-select form values to a string for the wire protocol")
func runtimeStringifiesMultiSelect() {
	let js = WebUIAssets.kernel
	#expect(js.contains("values.join(',')"), "select-multiple now sends an array, but WSIncoming.data is [String: String] (Swift decode would reject the form)")
}

@Test("runtime guards against a missing WebSocket")
func runtimeHandlesNoWebSocket() {
	let js = WebUIAssets.kernel
	#expect(js.contains("typeof WebSocket==='undefined'"), "runtime lost its guard for environments without WebSocket")
}

@Test("shipped page carries a single nexus token set (no stale teal block)")
func shippedPageCarriesOnlyNexusTokens() {
	let page = WebUIDocument(title: "token pin", body: { Raw(.trusted("")) }).markup.html
	let sheet = DesignSystemAssets.minifiedCss
	#expect(!sheet.contains("#10b89f"), "stale teal primary shipped on the wire")
	#expect(!sheet.contains("#16a34a"), "stale teal success shipped on the wire")
	#expect(!sheet.contains("#f6f8fa"), "stale teal surface shipped on the wire")
	#expect(sheet.contains("#6366f1"), "nexus primary missing from shipped sheet")
	#expect(sheet.components(separatedBy: "--color-primary-500:").count == 2, "more than one --color-primary-500 definition on the wire")
	let cssURL = DesignSystemAssets.stylesheetURL
	#expect(cssURL.hasPrefix("/__assets/css."), "stylesheet url must be content-addressed")
	#expect(page.contains("href=\"\(cssURL)\""), "page must link the asset-backed sheet")
	#expect(cssURL.hasSuffix(DesignSystemAssets.cssSHA256), "url must carry the sheet sha256")
}

@Test("every token documented in DESIGN_SYSTEM.md exists in the shipped css")
func documentedTokensExistInCss() throws {
	let url = packageRootURL().appendingPathComponent("Documentation/DESIGN_SYSTEM.md")
	let doc = try String(contentsOf: url, encoding: .utf8)
	let css = WebUIAssets.css
	let regex = /`(--[a-z0-9-]+)`/
	var checked = 0
	var missing: [String] = []
	for m in doc.matches(of: regex) {
		let token = String(m.1)
		if css.contains(token) {
			checked += 1
		} else {
			missing.append(token)
		}
	}
	#expect(missing.isEmpty, "documented tokens missing from shipped css: \(missing)")
	#expect(checked > 20, "drift guard parsed too few backticked tokens from DESIGN_SYSTEM.md (\(checked))")
}

@Test("runtime wires the router with its logger in scope")
func runtimeRouterLoggerInScope() {
	let js = WebUIAssets.kernel
	#expect(js.contains("function createRouter(log)"), "router lost its logger param — redirect/navigate would reference an out-of-scope log")
	#expect(js.contains("createMessageDispatcher(log,fragmentPatcher,stateStore,router,config)"), "dispatcher no longer receives the router and config — the client redirect/token-refresh paths are dead")
	#expect(js.contains("if(msg.token)config.renderToken=msg.token"), "runtime lost the in-place render-token refresh handler")
}

@Test("runtime preserves the server-minted render token in init")
func runtimeInitPreservesRenderToken() {
	let js = WebUIAssets.kernel
	// `init` builds `config` by copying only the keys named in `DEFAULTS`.
	// the server mints a per-render token into the bootstrap config; if it is
	// not listed in `DEFAULTS`, `init` silently drops it and every subsequent
	// ping/event goes out tokenless — the token-gated server then redirects
	// the page and closes the socket (a logged-in user bounced to /chat after
	// idling). pin the key so the whitelist cannot regress.
	#expect(
		js.contains("renderToken:null"),
		"renderToken missing from the init() DEFAULTS whitelist — the bootstrap render token would be dropped and the token-gated server would close the socket"
	)
}

@Test("runtime applies optimistic predictions before sending the event")
func runtimeAppliesOptimisticPredictions() {
	let js = WebUIAssets.kernel
	#expect(js.contains("data-optimistic"), "runtime lost the optimistic prediction hook")
	#expect(js.contains("optimisticSettleMs"), "runtime lost the optimistic settle timeout knob")
	#expect(js.contains("patch(pred,null,true)"), "runtime no longer patches predictions with the optimistic flag before send")
}

@Test("runtime EVENT_TYPES covers every fluent event modifier")
func runtimeEventTypesCoverFluentModifiers() {
	let js = WebUIAssets.kernel
	#expect(js.contains("'click','input','change','submit','keydown','keyup','keypress','focus','blur','focusin','focusout','mouseover','mouseout','mousedown','mouseup'"), "EVENT_TYPES drifted from the delivered set")
}

@Test("runtime saves and restores scroll position across fragment patches")
func runtimePreservesScrollOnPatch() {
	let js = WebUIAssets.kernel
	#expect(js.contains("saveInputState"), "runtime lost the control-state snapshot helper")
	#expect(js.contains("scrollTop") && js.contains("scrollLeft"), "runtime no longer reads scroll positions")
	#expect(js.contains("sTop:") && js.contains("sLeft:"), "runtime scroll records missing")
	#expect(js.contains("focusId"), "runtime non-form focus records missing")
}

@Test("every ColorToken case resolves to a token defined in the shipped css")
func colorTokensResolveInCss() {
	let css = WebUIAssets.css
	var missing: [String] = []
	for token in ColorToken.allCases where !css.contains("--\(token.rawValue):") {
		missing.append("--\(token.rawValue)")
	}
	#expect(missing.isEmpty, "color tokens missing from shipped css: \(missing)")
}

@Test("every Space sheet step resolves to a token defined in the shipped css")
func spaceStepsResolveInCss() {
	let css = WebUIAssets.css
	// the thirteen steps `design-system.css` declares as their own `--space-N`
	// property. every other step renders through `calc(var(--space-1) * N)` and
	// names no property, so this is the whole vocabulary that must be defined.
	let sheetSteps: [UInt16] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24]
	var missing: [String] = []
	for steps in sheetSteps {
		let variable = Space(steps).cssVariable
		if !css.contains("\(variable):") { missing.append(variable) }
	}
	#expect(missing.isEmpty, "space steps missing from shipped css: \(missing)")
}

@Test("the dark-mode link hover differs from its resting tint (feedback, not a no-op)")
func darkLinkHoverIsNotANoOp() throws {
	let css = WebUIAssets.css
	// the dark block tints anchors for legibility; the hover override exists to
	// replace the light hover ink (primary-800, illegible on dark). it once
	// repeated the resting token instead, which silently removed hover feedback:
	// `.navbar__brand` read #818cf8 both hovered and unhovered in dark while the
	// light theme steps the same element to primary-800. both rules must move.
	func colorToken(after selector: String) throws -> String {
		let rule = try #require(css.range(of: selector), "missing rule: \(selector)")
		let rest = css[rule.upperBound...]
		let open = try #require(rest.firstIndex(of: "{"), "no body for \(selector)")
		let close = try #require(rest[open...].firstIndex(of: "}"), "unterminated rule: \(selector)")
		let body = rest[rest.index(after: open)..<close]
		let color = try #require(body.range(of: "color:"), "no color declaration in \(selector)")
		return body[color.upperBound...].prefix { $0 != ";" }
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
	let resting = try colorToken(after: "[data-theme=\"dark\"] a, [data-theme=\"dark\"] .button--link")
	let hovered = try colorToken(after: "[data-theme=\"dark\"] a:hover, [data-theme=\"dark\"] .button--link:hover")
	#expect(
		resting != hovered,
		"the dark hover repeats \(hovered) — the legibility override silently removes hover feedback"
	)
}

@Test("dark active-variant overrides do not swallow their family's hover")
func darkActiveVariantsKeepTheirHover() {
	let css = WebUIAssets.css
	// every dark `--active`/`--selected` override ties its family's `:hover` rule
	// on specificity and sits later in source order, so without an explicit dark
	// hover the state never moves at all — measured in dark as
	// property-for-property identical while `:hover` matched:
	// `.navbar__link--active`, `.tabs__tab--active`, `.sidebar__item--active`,
	// `.tree__row--selected`. both halves are pinned: the resting treatment must
	// stay, and a hover rule must exist so the state can move.
	let pairs: [(rest: String, hover: String)] = [
		("[data-theme=\"dark\"] .navbar__link--active {", "[data-theme=\"dark\"] .navbar__link--active:hover"),
		("[data-theme=\"dark\"] .tabs__tab--active {", "[data-theme=\"dark\"] .tabs__tab--active:hover"),
		("[data-theme=\"dark\"] .tabs--bordered .tabs__tab--active {", "[data-theme=\"dark\"] .tabs--bordered .tabs__tab--active:hover"),
		("[data-theme=\"dark\"] .sidebar__item--active {", "[data-theme=\"dark\"] .sidebar__item--active:hover"),
		("[data-theme=\"dark\"] .tree__row--selected {", "[data-theme=\"dark\"] .tree__row--selected:hover"),
		("[data-theme=\"dark\"] .toc__link--active {", "[data-theme=\"dark\"] .toc__link--active:hover"),
		("[data-theme=\"dark\"] .bottom-nav__item--active {", "[data-theme=\"dark\"] .bottom-nav__item--active:hover"),
	]
	for (rest, hover) in pairs {
		#expect(css.contains(rest), "dark rest treatment vanished: \(rest)")
		#expect(css.contains(hover), "dark override has no hover rule — the state cannot move: \(hover)")
	}
}

@Test("a declared stack alignment beats the block-fill shim, keyed on the emitted class")
func declaredStackAlignmentPlacesCappedChildren() {
	let css = WebUIAssets.css
	// the fill exists because a flex column (any host's, too) sizes block
	// children to their content unless something restores the block behavior.
	#expect(css.contains("align-self: stretch"), "the block-fill shim left the sheet")
	// …but the alignment a stack *declares* wins over it: a width-capped child
	// (the auth card's `max-width: 26rem`) must be placed by the stack, not
	// parked at the cross-start edge — measured before the fix at x=24 in a
	// 1280 px viewport, where the column's center is 640.
	#expect(css.contains(".vstack.align-center > :is(.card,"), "centered columns lost the placement rule")
	#expect(css.contains(".vstack.align-flex-end > :is(.card,"), "end-aligned columns lost the placement rule")
	#expect(css.contains("align-self: auto;"), "the placement rule no longer yields to the stack")
	// and the pairing is the contract: the classes the emitted markup carries are
	// exactly the ones the rule keys on, so a rename on either side fails here
	// rather than silently re-parking the card.
	let emit: [(HorizontalAlignment, String)] = [
		(.stretch, "align-stretch"), (.leading, "align-flex-start"), (.center, "align-center"), (.trailing, "align-flex-end"),
	]
	for (alignment, klass) in emit {
		let html = VStack(alignment: alignment, spacing: 2) { Text("x") }.markup.html
		#expect(html.contains("vstack \(klass)"), "\(alignment) should emit \(klass): \(html.prefix(90))")
		#expect(html.contains(Style([.gap(2)]).token.cssClass), "the gap must name its rule: \(html.prefix(90))")
		#expect(!html.contains("gap:"), "the gap must not ride an inline style: \(html.prefix(90))")
	}
}

