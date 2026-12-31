import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem
import WebUIChartSpec
import WebUIBlocks
import WebUIClientRuntime

// MARK: - expanded public API surface pins
//
// `APISurfaceTests` is the enforcement arm of `Documentation/STABILITY.md` for
// the core and the design system. this suite closes the module gap beside it:
// the four consumer modules a page links next to the core — `WebUIWire`,
// `WebUIChartSpec`, `WebUIBlocks` and `WebUIClientRuntime` — are referenced
// here at compile time. every initializer, label, factory and nested type
// below is a caret: a parameter-type or label change stops the build, and the
// assertions are the behaviour contract each family documents.

// MARK: - conformers and helpers

/// one class token a consumer declares, so `ClassName`'s declared door is
/// pinned against a real `CSSClass` conformance rather than a bare string.
private enum PinWireClass: String, CSSClass {
	case row
	case active
}

/// a parameterless route: the `StaticRoutePath` default derives its href from
/// the pattern's own text.
private struct PinStaticRoute: StaticRoutePath {
	static let pattern = PathPattern("/pin/static")
}

/// one consumer-side chart datum: `ChartPlottable`'s `RawRepresentable` door.
private enum PinQuarter: String, ChartPlottable {
	case q1
}

/// a static string island for the runtime pins.
private struct PinSurfaceIsland: Island {
	static let name = "pin-surface-static"

	static func body(_ input: String, width: Int?) -> ViewNode {
		Text(input).viewNode
	}
}

/// one `inc` verb: the frame an `ActionKey` spells.
private struct PinSurfaceAction: DecodableAction {
	static let family = "pin-surface-counter"

	let verb: String

	init(verb: String) {
		self.verb = verb
	}

	var parts: [ActionPart] { [ActionPart(verb)] }

	init?(parts: [ActionPart]) {
		guard let verb = parts.first?.decoded, verb == "inc" else { return nil }
		self.init(verb: verb)
	}
}

/// a reducer island whose body carries its state into the markup.
private struct PinSurfaceCounter: InteractiveIsland {
	static let name = "pin-surface-counter"
	static var resizes: Bool { true }
	static var capabilities: ClientCapabilities { [.domOps] }

	struct State: Sendable, Equatable {
		var count: Int
	}

	static func initialState(from input: String) -> State {
		State(count: Int(input) ?? 0)
	}

	static func reduce(_ state: inout State, action: PinSurfaceAction) {
		state.count += 1
	}

	static func body(_ state: State, width: Int?) -> ViewNode {
		Text("count=\(state.count) width=\(width.map(String.init) ?? "nil")").viewNode
	}
}

/// a feature declaring nothing but its name and a `.domOps` grant: the builder
/// binds it to `FeatureChannel.domAction`.
private struct PinSurfaceFeature: ClientFeature {
	static let name = "pin-surface-feature"
	static let capabilities: ClientCapabilities = [.domOps]

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		event.isEmpty ? .handled : .reply(event.payload)
	}
}

/// one bundle over the three member kinds.
private struct PinSurfaceBundle: IslandBundle {
	static var islands: IslandList {
		PinSurfaceIsland.self
		PinSurfaceCounter.self
		PinSurfaceFeature.self
	}
}

private func cssBytes(_ writable: some CSSWritable) -> String {
	var bytes: [UInt8] = []
	writable.writeCSS(into: &bytes)
	return String(decoding: bytes, as: UTF8.self)
}

private func routeHref<R: RoutePath>(_ route: R) -> String {
	route.href
}

/// the payload vocabulary's nine cases, spelled exhaustively: a tenth case is
/// a compile error here, exactly as it is at every consumer switch.
private func payloadKind(_ mark: ChartMark) -> String {
	switch mark.payload {
	case .bar: return "bar"
	case .line: return "line"
	case .area: return "area"
	case .point: return "point"
	case .rect: return "rect"
	case .rule: return "rule"
	case .sector: return "sector"
	case .radar: return "radar"
	case .radial: return "radial"
	}
}

// MARK: - WebUIWire

@Test("WebUIWire pins the style vocabulary and its compiled sheet")
func wireStyleVocabularyPins() {
	// Style: content-addressed declarations plus scoped branches.
	let padded = Style([.padding(4)])
	#expect(padded.token.cssClass.hasPrefix("w-"))
	#expect(padded.declarations.count == 1)
	#expect(padded.branches.isEmpty)
	#expect(padded[property: .padding] != nil)
	#expect(padded[property: .color] == nil)
	let overridden = padded.overriding(.padding(8))
	#expect(overridden.declarations.count == 1)
	#expect(overridden.declarations != padded.declarations)
	#expect(overridden.token != padded.token)
	#expect(Style([.padding(4)]) == padded, "two equal declaration lists are one style")
	#expect(Style([.padding(4)]).token == padded.token)

	// the typed media query and the branch vocabulary.
	let narrow = MediaQuery.maxWidth(.px(640))
	#expect(narrow.cssText == "(max-width: 640px)")
	#expect(MediaQuery.minWidth(.rem(30)).cssText == "(min-width: 30rem)")
	#expect(MediaQuery.prefersColorSchemeDark.cssText == "(prefers-color-scheme: dark)")
	#expect(MediaQuery.prefersReducedMotion.cssText == "(prefers-reduced-motion: reduce)")
	#expect(MediaQuery.and(.minWidth(.px(1)), .maxWidth(.px(2))).cssText == "(min-width: 1px) and (max-width: 2px)")
	#expect(StyleRuleBranch.media(narrow).canonicalText == "@media (max-width: 640px)")
	#expect(StyleRuleBranch.state(.hover).canonicalText == ":hover")
	#expect(StyleState.focusVisible.rawValue == "focus-visible")
	let responsive = Style([.padding(4)], branches: [.media(narrow)])
	#expect(responsive.branches.count == 1)
	#expect(responsive.token != padded.token, "a branch folds into the token")

	// StyleDecl factories and their exact css bytes.
	#expect(cssBytes(StyleDecl.padding(4)) == "padding:var(--space-4);")
	#expect(cssBytes(StyleDecl.cornerRadius(.xl)) == "border-radius:var(--radius-xl);")
	#expect(cssBytes(StyleDecl.backgroundColor(.backgroundRaised)) == "background-color:var(--color-bg-raised);")
	#expect(cssBytes(StyleDecl.color(.text)) == "color:var(--color-text);")

	// CSSLength / Space / HexColor: the typed value vocabulary.
	#expect(CSSLength.zero.cssText == "0")
	#expect(CSSLength.auto.cssText == "auto")
	#expect(CSSLength.px(14).cssText == "14px")
	#expect(CSSLength.pxDouble(1.5).cssText == "1.5px")
	#expect(CSSLength.percent(42).cssText == "42%")
	#expect(CSSLength.rem(1.5).cssText == "1.5rem")
	#expect(CSSLength.em(2).cssText == "2em")
	#expect(CSSLength.`var`(CSSVariable("--ws-depth")).cssText == "var(--ws-depth)")
	#expect(CSSLength.custom("calc(1px + 2px)").cssText == "calc(1px + 2px)")
	#expect(Space(4).cssText == "var(--space-4)")
	#expect(Space(7).cssText == "calc(var(--space-1) * 7)")
	#expect(Space(4).cssVariable == "--space-4")
	#expect(Space(7).cssVariable == Space(7).cssText)
	let literalSpace: Space = 12
	#expect(literalSpace.steps == 12)
	#expect(HexColor(validating: "#AABBCC")?.text == "#aabbcc")
	#expect(HexColor(validating: "nope") == nil)
	let literalColor: HexColor = "#abc"
	#expect(literalColor.cssText == "#abc")
	#expect(ChartColorSlot.c1.cssVariable == "--color-chart-1")
	#expect(ChartColorSlot.c8.slotIndex == 7)

	// ClassName: the literal, declared and conditional doors.
	#expect(ClassName("a b").value == "a b")
	#expect(ClassName(PinWireClass.row).value == "row")
	#expect(ClassName.declared(PinWireClass.active) == ClassName("active"))
	#expect(ClassName("card", ClassName.when(true, ClassName(PinWireClass.active)), ClassName.when(false, "off")).value == "card active")
	#expect(ClassName.when(false, "x") == nil)
	let listClasses: [any CSSClass] = [PinWireClass.row, PinWireClass.active]
	#expect(ClassName(listClasses).value == "row active")
	let literalClass: ClassName = "lit"
	#expect(literalClass.value == "lit")

	// StyleCompiler: dedupe, the layer wrapper, and the byte sink.
	let compiled = StyleCompiler.compile([padded, Style([.padding(4)]), Style([.color(.text)])])
	#expect(compiled.ruleCount == 2, "the duplicate style folds to one rule")
	#expect(compiled.css.contains(".\(padded.token.cssClass){padding:var(--space-4);}"))
	#expect(compiled.css.contains("@layer host{"))
	#expect(StyleCompiler.compile([]) == CompiledStyleSheet.empty)
	#expect(StyleCompiler.compile([]).css.isEmpty)
	#expect(CompiledStyleSheet(css: "", ruleCount: 0) == .empty)
	var sheetBytes: [UInt8] = []
	#expect(StyleCompiler.write([padded], into: &sheetBytes) == 1)
	#expect(String(decoding: sheetBytes, as: UTF8.self).contains("padding:var(--space-4);"))

	// CSSRule / CSSStylesheet: the host-side rule vocabulary.
	let rule = CSSRule("a", [.padding(4)])
	#expect(rule.selector == "a")
	#expect(rule.declarations.count == 1)
	let ruleText = cssBytes(rule)
	#expect(ruleText.hasPrefix("a {"))
	#expect(ruleText.contains("padding: var(--space-4);"))
	#expect(ruleText.hasSuffix("\n}"))
	let sheet = CSSStylesheet([rule, CSSRule("b", [.color(.text)])])
	#expect(sheet.rules.count == 2)
	let sheetText = cssBytes(sheet)
	#expect(sheetText.contains("\n\n"), "rules are separated by one blank line")
	#expect(sheetText.contains("color: var(--color-text);"))

	// the minifier and the rule pruner.
	#expect(minifyCSS(".a { color: red; }") == ".a{color:red}")
	#expect(minifyCSS("/* note */ .a { color: red; }") == ".a{color:red}")
	#expect(minifyCSS(minifyCSS(".a { color: red; }")) == ".a{color:red}")
	let prune = CSSRulePruner.pruning(".a { color: red; }\n.b { color: blue; }", usedClasses: ["a"])
	#expect(prune.keptRules == 1)
	#expect(prune.droppedRules == 1)
	#expect(prune.css.contains(".a"))
	#expect(!prune.css.contains(".b"))
	#expect(prune.keptFraction == 0.5)
	#expect(prune.outputBytes <= prune.inputBytes)
}

@Test("WebUIWire pins the wire codecs and the clock arithmetic")
func wireCodecPins() throws {
	// CRC32 / Base64 / ByteCodec: the framework's data-free codecs.
	#expect(CRC32.checksum(Array("123456789".utf8)) == 0xCBF4_3926)
	#expect(CRC32.checksum([UInt8]()) == 0)
	#expect(Base64.encode([1, 2, 3]) == "AQID")
	#expect(Base64.decode("AQID") == [1, 2, 3])
	#expect(Base64.encodeURL([0xFB, 0xFF]) == "-_8")
	#expect(Base64.decodeURL("-_8") == [0xFB, 0xFF])
	#expect(Base64.decode("!!!!") == nil)
	#expect(HexCodec.nibble(UInt8(ascii: "f")) == 0x0F)
	#expect(HexCodec.encode(UInt64(0x0102_0304)) == "0000000001020304")

	var bytes: [UInt8] = []
	ByteCodec.appendUInt16(0x0102, into: &bytes)
	ByteCodec.appendUInt32(0x0304_0506, into: &bytes)
	ByteCodec.appendUInt64(0x0708_090A_0B0C_0D0E, into: &bytes)
	ByteCodec.appendFloat32(1.5, into: &bytes)
	#expect(Array(bytes.prefix(2)) == [0x01, 0x02], "the wire order is big-endian")
	#expect(ByteCodec.readUInt16(bytes, at: 0) == 0x0102)
	#expect(ByteCodec.readUInt32(bytes, at: 2) == 0x0304_0506)
	#expect(ByteCodec.readUInt64(bytes, at: 6) == 0x0708_090A_0B0C_0D0E)
	#expect(ByteCodec.readFloat32(bytes, at: 14) == 1.5)

	// HLC: the 16-byte causal stamp and its total order.
	#expect(HLC.byteCount == 16)
	let first = HLC(epochSeconds: 1_700_000_000, counter: 3, peerID: 7)
	#expect(first.epochSeconds == 1_700_000_000)
	#expect(first.counter == 3)
	#expect(first.peerID == 7)
	#expect(first.encoded.count == 16)
	#expect(HLC.decode(first.encoded) == first)
	#expect(HLC.decode(first.encoded, at: 0) == first)
	#expect(HLC.decode(first.encoded[0...]) == first)
	#expect(HLC.decode([0, 1, 2]) == nil)
	#expect(HLC.zero < first)
	#expect(first < first.tick())
	#expect(first.tick() == HLC(epochSeconds: 1_700_000_000, counter: 4, peerID: 7))
	#expect(first.next(peer: 7, now: 1_700_000_000) == first.tick())
	#expect(first.next(peer: 9, now: 1_700_000_005) == HLC(epochSeconds: 1_700_000_005, counter: 0, peerID: 9))
	#expect(first.next(peer: 9, now: 1) == HLC(epochSeconds: 1_700_000_000, counter: 4, peerID: 9))

	// JSONValue: strict parse, compact serialize, byte-stable round trip.
	let object: JSONValue = ["a": .number(1), "b": ["x", true, .null]]
	let text = object.serialize()
	let parsedObject = try JSONValue.parse(text)
	#expect(parsedObject == object)
	let one = try JSONValue.parse("1")
	let nothing = try JSONValue.parse("null")
	let pair = try JSONValue.parse("[1,2]")
	#expect(one == .number(1))
	#expect(nothing == .null)
	#expect(pair == .array([.number(1), .number(2)]))
	#expect(JSONValue.escapeString("a\"b") == "a\\\"b")
	#expect(throws: JSONError.self) { _ = try JSONValue.parse("{") }

	// PathPattern / RoutePath: matching is segment-ordered before decoding.
	let pattern = PathPattern("/users/:id")
	#expect(pattern.pattern == "/users/:id")
	#expect(pattern.match("/users/42") == ["id": "42"])
	#expect(pattern.match("/users") == nil)
	#expect(pattern.match("/users/42/extra") == nil)
	let wildcard = PathPattern("/files/*rest")
	#expect(wildcard.match("/files/a/b") == ["rest": "a/b"])
	let literalPattern: PathPattern = "/docs"
	#expect(literalPattern.match("/docs/") == [:])
	#expect(PathPattern("/a/b/c").specificity > wildcard.specificity)
	#expect(routeHref(PinStaticRoute()) == "/pin/static")
	#expect(routeHref(BlockRoute(.dashboard)) == "/blocks/dashboard")

	// DOMApply: the fourteen opcodes encode and decode whole.
	let ops: [DOMApplyOp] = [
		.replace(id: "a", html: "<b>x</b>"),
		.append(id: "a", html: "<i>y</i>", before: nil),
		.text(id: "a", text: "t"),
		.morph(id: "a", html: "<p>z</p>"),
		.setAttr(id: "a", name: "data-k", value: "v"),
		.removeAttr(id: "a", name: "data-k"),
		.setStyle(id: "a", name: "color", value: "red"),
		.toggleClass(id: "a", name: "on", force: .toggle),
		.setProp(id: "a", name: "value", value: "1"),
		.reorder(id: "a", childIDs: ["c1", "c2"]),
		.remove(id: "a"),
		.focus(id: "a", start: 0, end: 1, flags: .select),
		.scroll(id: "a", top: 1, left: 2, smooth: true),
		.dispatch(id: "a", event: "ping", detail: "{}"),
	]
	#expect(ops.map(\.opcode) == (1...14).map { UInt8($0) })
	#expect(ops.map(\.targetID) == [String](repeating: "a", count: ops.count))
	if case .focus(_, _, _, let flags) = DOMApplyOp.focus(id: "a", start: nil, end: nil, flags: .scrollIntoView) {
		#expect(flags.scrollsIntoView)
		#expect(!flags.selects)
	}
	#expect(DOMToggleForce.add.rawValue == 1)
	#expect(DOMApplyVersion.v1.rawValue == 1)
	#expect(DOMApplyVersion.v2.rawValue == 2)
	let frame = try DOMApply.encode(ops, version: .v2)
	let decodedOps = try DOMApply.decode(frame)
	#expect(decodedOps == ops)
	let v1Frame = try DOMApply.encode(Array(ops.prefix(11)), version: .v1)
	let decodedV1 = try DOMApply.decode(v1Frame)
	#expect(decodedV1 == Array(ops.prefix(11)))
	#expect(throws: DOMApplyError.self) { _ = try DOMApply.encode(ops, version: .v1) }
	let focusOp = DOMApplyOp.focus(id: "a", start: nil, end: nil, flags: .select)
	let wide = try DOMApply.encode([focusOp], version: .v2)
	let decodedWide = try DOMApply.decode(wide)
	#expect(decodedWide == [focusOp])
	#expect(!DOMApply.isValidEventName("bad event"))
	#expect(DOMApply.maxOps == 1024)
	#expect(throws: DOMApplyError.self) { _ = try DOMApply.decode([0, 0, 0, 0]) }

	// the escaping and url-safety primitives.
	#expect(htmlEscape("<b>&\"'") == "&lt;b&gt;&amp;&quot;&#39;")
	#expect(htmlEscape("plain") == "plain")
	#expect(sanitizeURL("javascript:alert(1)") == nil)
	#expect(sanitizeURL("https://example.com/a?b=c") == "https://example.com/a?b=c")
	#expect(sanitizeURL(" /go ") == "/go")

	// WebUIMath: the libm-free arithmetic both sides share.
	#expect(abs(WebUIMath.squareRoot(16) - 4) < 1e-12)
	#expect(WebUIMath.squareRoot(-1).isNaN)
	#expect(WebUIMath.sine(0) == 0)
	#expect(abs(WebUIMath.cosine(0) - 1) < 1e-12)
	#expect(abs(WebUIMath.arcTangent2(1, -1) - 3 * Double.pi / 4) < 1e-12)
	#expect(abs(WebUIMath.logarithm(1)) < 1e-12)
	#expect(abs(WebUIMath.exponential(0) - 1) < 1e-12)
	#expect(abs(WebUIMath.power(2, 10) - 1024) < 1e-6)

	// ElementID: the call-site identity and its dom spelling.
	let id = ElementID()
	#expect(id.domID.hasPrefix("i-"))
	#expect(id.token.domID == id.domID)
	#expect(ElementID(file: "pin", line: 1, column: 1) == ElementID(file: "pin", line: 1, column: 1))
}

@Test("WebUIWire pins the typed element attribute vocabulary")
func wireElementVocabularyPins() {
	let element = Element(.div, [
		.id("box"),
		.class(ClassName("row", ClassName(PinWireClass.active))),
		.data(name: "probe", value: "1"),
		.custom(name: "data-extra", value: "two"),
		.style(.padding, "4px"),
		.role(.img),
		.aria([.label("Box")]),
		.title("Box title"),
	]) {
		Text("in")
	}
	let html = element.markup.html
	#expect(html.contains("<div "))
	#expect(html.contains("id=\"box\""))
	#expect(html.contains("class=\"row active\""))
	#expect(html.contains("data-probe=\"1\""))
	#expect(html.contains("data-extra=\"two\""))
	#expect(html.contains("role=\"img\""))
	#expect(html.contains("aria-label=\"Box\""))
	#expect(html.contains("title=\"Box title\""))
	#expect(html.contains("in"))
	#expect(html.contains("</div>"))

	// the convenience door emits id then class, the bytes the pre-4.0 element
	// carried.
	let convenience = Div(id: "d", class: ClassName("c")) { Text("x") }
	#expect(convenience.markup.html.contains("<div id=\"d\" class=\"c\">"))

	// an href is sanitized at the attribute door: a rejected url ships nothing.
	let link = Element(.a, [.href("javascript:alert(1)")]) { Text("bad") }
	#expect(!link.markup.html.contains("javascript:"))
	let goodLink = Element(.a, [.href("/docs")]) { Text("docs") }
	#expect(goodLink.markup.html.contains("href=\"/docs\""))
}

// MARK: - WebUIChartSpec

@Test("WebUIChartSpec pins the declaration vocabulary")
func chartVocabularyPins() {
	// Plottable / PlottableValue / ChartEpoch: the data grammar.
	#expect(Plottable.number(2).scaleKind == .linear)
	#expect(Plottable.timestamp(1).scaleKind == .timestamp)
	#expect(Plottable.category("jan").scaleKind == .categorical)
	#expect(Plottable.number(2).numericValue == 2)
	#expect(Plottable.timestamp(3).numericValue == 3)
	#expect(Plottable.category("jan").numericValue == nil)
	#expect(PlottableValue.value("month", 3.0) == PlottableValue(label: "month", value: .number(3)))
	#expect(PlottableValue.epoch("day", 1_700_000_000) == PlottableValue(label: "day", value: .timestamp(1_700_000_000)))
	#expect(PlottableValue.epoch("day", ChartEpoch(10)) == PlottableValue(label: "day", value: .timestamp(10)))
	#expect(PlottableValue(label: "x", value: .category("jan")).label == "x")
	#expect(ChartEpoch(5).seconds == 5)
	#expect(ChartEpoch(1) < ChartEpoch(2))
	#expect(ChartEpoch(5).plottable == .timestamp(5))
	#expect(PinQuarter.q1.plottable == .category("q1"))
	#expect("jan".plottable == .category("jan"))

	// axes, legend, selection, donut centre: the config vocabulary.
	#expect(ChartAxis.x != ChartAxis.y)
	#expect(AxisPosition.bottom != AxisPosition.top)
	#expect(AxisLabelFormat.hidden != AxisLabelFormat.automatic)
	let axis = AxisConfig(
		position: .leading,
		labelFormat: .decimal(2),
		showsGrid: false,
		showsTicks: false,
		axisLabel: "units",
		tickCount: 4,
		explicitValues: [0, 1]
	)
	#expect(axis.position == .leading)
	#expect(axis.labelFormat == .decimal(2))
	#expect(axis.showsGrid == false)
	#expect(axis.showsTicks == false)
	#expect(axis.axisLabel == "units")
	#expect(axis.tickCount == 4)
	#expect(axis.explicitValues == [0, 1])
	#expect(LegendConfig(position: .hidden).position == .hidden)
	#expect(LegendConfig.automatic.position == .automatic)
	let selection = SelectionConfig(axis: .x, value: .category("jan"))
	#expect(selection.axis == .x)
	#expect(selection.value == .category("jan"))
	#expect(DonutCenterConfig.hidden != DonutCenterConfig.custom(value: "1", label: nil))
	#expect(ChartScaleType.linear == .linear(domain: nil))
	#expect(ChartScaleType.logarithmic(base: 2, domain: 0...10) == .logarithmic(base: 2, domain: 0...10))
	#expect(ChartScaleType.timestamp(domain: nil) == .timestamp)
	#expect(ChartScaleType.categorical(domain: ["a"]) == .categorical(domain: ["a"]))

	// colours, lines, gradients, mark style: the appearance vocabulary.
	#expect(ChartColor.c1.cssExpression() == "var(--color-chart-1)")
	#expect(ChartColor.automatic.cssExpression(fallbackSlot: .c2) == "var(--color-chart-2)")
	#expect(ChartColor.token(.text).cssExpression() == "var(--color-text)")
	#expect(ChartLineStyle.`default`.width == 2)
	#expect(ChartLineStyle(width: 3, dash: [4, 2]).dash == [4, 2])
	let fade = ChartGradient.fade(.c1)
	#expect(fade.stops.count == 2)
	#expect(fade.stops[0].opacity == 1)
	#expect(fade.stops[1].opacity == 0)
	#expect(ChartGradient(colors: [.c1, .c2]).stops.count == 2)
	#expect(ChartGradient([ChartGradientStop(color: .c1, opacity: 0.5)]).stops[0].opacity == 0.5)
	#expect(ChartGradientStop(color: .c1).opacity == 1)
	let annotation = ChartAnnotation(text: "peak", position: .top)
	#expect(annotation.text == "peak")
	#expect(annotation.position == .top)
	let style = MarkStyle(color: .c1, series: "s", opacity: 0.5, annotation: annotation, tooltip: "tip")
	#expect(style.color == .c1)
	#expect(style.series == "s")
	#expect(style.opacity == 0.5)
	#expect(style.annotation == annotation)
	#expect(style.tooltip == "tip")
	#expect(BarOrientation.horizontal != BarOrientation.vertical)
	#expect(ChartSymbolShape.none != ChartSymbolShape.circle)
	#expect(InterpolationMethod.monotone != InterpolationMethod.linear)
	#expect(MarkStackingMethod.normalized != MarkStackingMethod.stacked)
	#expect(MarkDimension.fixed(4) == .fixed(4))
	#expect(AnnotationPosition.overlay != AnnotationPosition.automatic)

	// the nine mark geometries, each through its own factory. the payload
	// kinds come from the exhaustive switch, so a tenth case fails the build.
	let x = PlottableValue.value("x", "jan")
	let y = PlottableValue.value("y", 3.0)
	let verticalBar = ChartMark.bar(x: x, y: y, width: .fixed(8), stacking: .stacked, cornerRadius: 2)
	#expect(payloadKind(verticalBar) == "bar")
	if case .bar(let spec) = verticalBar.payload {
		#expect(spec.orientation == .vertical)
		#expect(spec.width == .fixed(8))
		#expect(spec.stacking == .stacked)
		#expect(spec.cornerRadius == 2)
		#expect(spec.x == .value(x))
		#expect(spec.y == .value(y))
	}
	#expect(payloadKind(ChartMark.bar(x: x, yStart: y, yEnd: y)) == "bar")
	if case .bar(let horizontal) = ChartMark.bar(xStart: y, xEnd: y, y: x).payload {
		#expect(horizontal.orientation == .horizontal)
		#expect(horizontal.y == .value(x))
	}
	let line = ChartMark.line(x: x, y: y, interpolation: .catmullRom, symbol: .circle, symbolSize: 4)
	#expect(payloadKind(line) == "line")
	if case .line(let spec) = line.payload {
		#expect(spec.interpolation == .catmullRom)
		#expect(spec.symbol == .circle)
		#expect(spec.symbolSize == 4)
		#expect(spec.lineStyle == ChartLineStyle.`default`)
	}
	let area = ChartMark.area(x: x, y: y, stacking: .stacked, gradient: fade, symbol: .square, symbolSize: 5)
	#expect(payloadKind(area) == "area")
	if case .area(let spec) = area.payload {
		#expect(spec.gradient == fade)
		#expect(spec.stacking == .stacked)
		#expect(spec.symbol == .square)
		#expect(spec.y == .value(y))
	}
	#expect(payloadKind(ChartMark.area(x: x, yStart: y, yEnd: y, gradient: fade)) == "area")
	let point = ChartMark.point(x: x, y: y, symbol: .square, size: 5)
	#expect(payloadKind(point) == "point")
	if case .point(let spec) = point.payload {
		#expect(spec.symbol == .square)
		#expect(spec.size == 5)
	}
	let rect = ChartMark.rect(x: x, y: y, intensity: 0.5, cornerRadius: 2)
	#expect(payloadKind(rect) == "rect")
	if case .rect(let spec) = rect.payload {
		#expect(spec.intensity == 0.5)
		#expect(spec.cornerRadius == 2)
	}
	#expect(payloadKind(ChartMark.rect(xStart: y, xEnd: y, yStart: y, yEnd: y, intensity: 0.25)) == "rect")
	let rule = ChartMark.rule(y: y)
	#expect(payloadKind(rule) == "rule")
	if case .rule(let spec) = rule.payload {
		#expect(spec.line == .horizontal(y: y))
		#expect(spec.lineStyle == ChartLineStyle.`default`)
	}
	#expect(payloadKind(ChartMark.rule(y: y, xStart: y, xEnd: y)) == "rule")
	#expect(payloadKind(ChartMark.rule(x: x)) == "rule")
	#expect(payloadKind(ChartMark.rule(x: x, yStart: y, yEnd: y)) == "rule")
	let sector = ChartMark.sector(angle: y, category: "a", innerRadiusRatio: 0.4, angularInset: 2)
	#expect(payloadKind(sector) == "sector")
	if case .sector(let spec) = sector.payload {
		#expect(spec.category == "a")
		#expect(spec.innerRadiusRatio == 0.4)
		#expect(spec.angularInset == 2)
	}
	let radarAxis = RadarAxisValue(label: "speed", value: 8)
	#expect(radarAxis.label == "speed")
	#expect(radarAxis.value == 8)
	let radar = ChartMark.radar([radarAxis], series: "s")
	#expect(payloadKind(radar) == "radar")
	#expect(radar.style.series == "s")
	if case .radar(let axes) = radar.payload {
		#expect(axes == [radarAxis])
	}
	#expect(payloadKind(ChartMark.radar([(label: "speed", value: 8)])) == "radar")
	let radial = ChartMark.radial(value: 40, of: 100, series: "g")
	#expect(payloadKind(radial) == "radial")
	if case .radial(let spec) = radial.payload {
		#expect(spec.value == 40)
		#expect(spec.total == 100)
	}

	// the universal metadata chain and its consuming doors.
	let decorated = ChartMark.bar(x: x, y: y)
		.foregroundStyle(.c2)
		.foregroundStyle(by: "series")
		.opacity(0.75)
		.annotation("peak", position: .overlay)
		.tooltip("tip")
	#expect(decorated.style.color == .c2)
	#expect(decorated.style.series == "series")
	#expect(decorated.style.opacity == 0.75)
	#expect(decorated.style.annotation?.position == .overlay)
	#expect(decorated.style.tooltip == "tip")
	let explicit = ChartMark(payload: radial.payload, style: style)
	#expect(explicit.style == style)
	#expect(explicit.payload == radial.payload)
	let _: [Any.Type] = [
		BarMarkSpec.self, LineMarkSpec.self, AreaMarkSpec.self,
		PointMarkSpec.self, RectMarkSpec.self, RuleMarkSpec.self,
		SectorMarkSpec.self, RadialMarkSpec.self,
	]
}

@Test("WebUIChartSpec pins ChartSpec and the fluent modifiers")
func chartSpecPins() {
	let x = PlottableValue.value("x", "jan")
	let y = PlottableValue.value("y", 3.0)
	let marksBar = ChartMark.bar(x: x, y: y)

	// the four construction doors, each with its labels.
	let direct = ChartSpec([marksBar], config: ChartConfig(title: "T"), id: "c1", ariaLabel: "Chart")
	#expect(direct.marks.count == 1)
	#expect(direct.config.title == "T")
	#expect(direct.title == "T")
	#expect(direct.id == "c1")
	#expect(direct.ariaLabel == "Chart")
	#expect(ChartSpec().marks.isEmpty)
	let layered = ChartSpec(layers: [marksBar], [ChartMark.rule(y: y)], config: ChartConfig())
	#expect(layered.marks.count == 2)
	let mapped = ChartSpec([1.0, 2.0], mark: { value in
		.bar(x: .value("i", value), y: .value("v", value))
	})
	#expect(mapped.marks.count == 2)
	#expect(mapped.values == [1.0, 2.0])
	let multi = ChartSpec([1.0], marks: { value in
		[.bar(x: .value("i", value), y: .value("v", value)), .point(x: .value("i", value), y: .value("v", value))]
	})
	#expect(multi.marks.count == 2)
	#expect(ChartSpec([marksBar]).values == [3.0])

	// ChartConfig: every knob by label.
	let config = ChartConfig(
		title: "Sales",
		xScale: .categorical(domain: ["jan"]),
		yScale: .linear(domain: 0...10),
		xAxis: AxisConfig(axisLabel: "month"),
		yAxis: AxisConfig(axisLabel: "units"),
		foregroundScale: ["a": .c1],
		xDomain: 0...1,
		yDomain: 0...2,
		legend: LegendConfig(position: .bottom),
		selection: SelectionConfig(axis: .x, value: .category("jan")),
		innerRadius: 0.4,
		angularInset: 2,
		donutCenter: .hidden,
		tooltips: false,
		height: 280,
		aspectRatio: 1.5,
		enablesIslandSelection: true,
		markHook: "probe-mark"
	)
	#expect(config.title == "Sales")
	#expect(config.xScale == .categorical(domain: ["jan"]))
	#expect(config.yScale == .linear(domain: 0...10))
	#expect(config.xAxis.axisLabel == "month")
	#expect(config.yAxis.axisLabel == "units")
	#expect(config.foregroundScale["a"] == .c1)
	#expect(config.xDomain == 0...1)
	#expect(config.yDomain == 0...2)
	#expect(config.legend.position == .bottom)
	#expect(config.selection?.value == .category("jan"))
	#expect(config.innerRadius == 0.4)
	#expect(config.angularInset == 2)
	#expect(config.donutCenter == .hidden)
	#expect(config.tooltips == false)
	#expect(config.height == 280)
	#expect(config.aspectRatio == 1.5)
	#expect(config.enablesIslandSelection == true)
	#expect(config.markHook == "probe-mark")
	// the defaults the island-first chart relies on: selection on, no hook.
	#expect(ChartConfig().enablesIslandSelection == true, "island selection is on by default")
	#expect(ChartConfig().markHook == nil, "no mark hook ships by default")

	// the twenty fluent modifiers live on `ChartConfigurable`, so the spec and
	// the host `Chart` view cannot drift apart.
	let configured = direct
		.chartTitle("New")
		.chartXScale(.linear)
		.chartYScale(.logarithmic(base: 10))
		.chartXAxis(AxisConfig(axisLabel: "month"))
		.chartYAxis(AxisConfig(axisLabel: "units"))
		.chartForegroundStyleScale(["a": .c2])
		.chartXDomain(0...5)
		.chartYDomain(0...6)
		.chartLegend(LegendConfig(position: .top))
		.chartSelection(SelectionConfig(axis: .y, value: .number(1)))
		.chartInnerRadius(0.5)
		.chartAngularInset(3)
		.chartDonutCenter(.custom(value: "10", label: "total"))
		.chartTooltips(false)
		.chartHeight(240)
		.chartAspectRatio(2.5)
		.chartID("c2")
		.chartAccessibilityLabel("Accessible")
	let chartSpec = configured.chartSpec
	#expect(chartSpec.config.title == "New")
	#expect(chartSpec.config.xScale == .linear)
	#expect(chartSpec.config.yScale == .logarithmic(base: 10, domain: nil))
	#expect(chartSpec.config.xAxis.axisLabel == "month")
	#expect(chartSpec.config.yAxis.axisLabel == "units")
	#expect(chartSpec.config.foregroundScale["a"] == .c2)
	#expect(chartSpec.config.xDomain == 0...5)
	#expect(chartSpec.config.yDomain == 0...6)
	#expect(chartSpec.config.legend.position == .top)
	#expect(chartSpec.config.selection?.axis == .y)
	#expect(chartSpec.config.innerRadius == 0.5)
	#expect(chartSpec.config.angularInset == 3)
	#expect(chartSpec.config.donutCenter == .custom(value: "10", label: "total"))
	#expect(chartSpec.config.tooltips == false)
	#expect(chartSpec.config.height == 240)
	#expect(chartSpec.config.aspectRatio == 2.5)
	#expect(chartSpec.id == "c2")
	#expect(chartSpec.ariaLabel == "Accessible")
	#expect(direct.chartXSelection(.category("jan")).chartSpec.config.selection?.axis == .x)
	#expect(direct.chartYSelection(.number(2)).chartSpec.config.selection?.value == .number(2))
	#expect(direct.chartSelection(nil).chartSpec.config.selection == nil)
	let erased: any ChartConfigurable = direct
	#expect(erased.chartSpec.id == "c1")

	// ChartIsland: the state, the action and the reducer.
	#expect(ChartIsland.name == "chart")
	#expect(ChartIsland.resizes == true)
	#expect(ChartIsland.handle.name == "chart")
	let seeded = ChartSpec([marksBar], config: ChartConfig(selection: SelectionConfig(axis: .x, value: .category("jan"))))
	#expect(ChartIslandState(spec: seeded).selectedCategory == "jan")
	#expect(ChartIslandState(spec: direct).selectedCategory == nil)
	#expect(ChartIslandState(spec: direct, selectedCategory: "feb").selectedCategory == "feb")
	var state = ChartIsland.initialState(from: direct)
	#expect(state.selectedCategory == nil)
	let action = ChartIslandAction(category: "jan")
	#expect(action.category == "jan")
	#expect(ChartIslandAction.family == "chart-select")
	#expect(ChartIslandAction(parts: action.parts) == action)
	#expect(ChartIslandAction(parts: []) == nil)
	ChartIsland.reduce(&state, action: action)
	#expect(state.selectedCategory == "jan")
	ChartIsland.reduce(&state, action: action)
	#expect(state.selectedCategory == nil, "a repeat click clears the selection")
	let rendered = ChartIsland.body(state, width: 320).markup.html
	#expect(rendered.contains("island-chart"))
	#expect(rendered.contains("<svg"))
}

// MARK: - WebUIBlocks

@Test("WebUIBlocks pins the shipped block namespace")
func blocksNamespacePins() {
	#expect(WebUIBlocks.all == Block.allCases)
	#expect(Block.allCases.count == 8)
	#expect(Block.dashboard.rawValue == "dashboard")
	#expect(Block.sidebarDefault.rawValue == "sidebar-default")
	#expect(BlockRoute(.dashboard).href == "/blocks/dashboard")
	#expect(BlockRoute.pattern.match("/blocks/login") == ["name": "login"])

	// the doors, each with its labels.
	let body = WebUIBlocks.body(for: .login)
	#expect(!body.isEmpty)
	#expect(!body.contains("data-component-id"), "a scaffold registers no handler")
	#expect(WebUIBlocks.view(for: .login).markup.html == body)
	let page = WebUIBlocks.page(for: .login, dir: nil)
	#expect(page.contains("<!DOCTYPE html>"))
	#expect(page.contains(body))
	let document = WebUIBlocks.document(for: .login, dir: nil, runtime: nil)
	#expect(document.title == "WebUI block - Login")
	#expect(document.markup.html.contains(body))
	#expect(WebUIBlocks.indexPage(dir: nil).contains("<!DOCTYPE html>"))
	#expect(WebUIBlocks.indexDocument(dir: nil, runtime: nil).title == "WebUI blocks")
}

// MARK: - WebUIClientRuntime

@Test("WebUIClientRuntime pins the bundle contract and its registry doors")
func clientRuntimeBundlePins() {
	// the builder collects the three member kinds in declaration order.
	let list = PinSurfaceBundle.islands
	#expect(list.members.map(\.name) == ["pin-surface-static", "pin-surface-counter", "pin-surface-feature"])
	#expect(list.members.map(\.isFeature) == [false, false, true])
	#expect(list.members.map(\.isInteractive) == [false, true, false])
	#expect(list.members.map(\.resizes) == [false, true, false])
	#expect(list.members.map(\.grant) == [[], [.domOps], [.domOps]])
	#expect(IslandList.empty.members.isEmpty)
	#expect(PinSurfaceBundle.capabilities == [.domOps], "capabilities is the union of every member's grant")
	let feature = list.members.last
	#expect(feature?.channels == [.domAction], "a .domOps feature with no channels binds domAction")
	#expect(FeatureChannel.domAction.rawValue == 16)

	// the entry doors: `main()` installs the members, and the single-island
	// runs are host no-ops at the same call site.
	PinSurfaceBundle.main()
	IslandEntry.run(PinSurfaceIsland.self)
	IslandEntry.runArgs(PinSurfaceIsland.self)
	IslandEntry.run(PinSurfaceCounter.self)

	// IslandMember metadata and the feature protocol's defaults.
	#expect(PinSurfaceFeature.capabilities == [.domOps])
	#expect(PinSurfaceFeature.channels.isEmpty)
	#expect(PinSurfaceIsland.capabilities.isEmpty)
	#expect(PinSurfaceIsland.handle.name == "pin-surface-static")
	#expect(PinSurfaceCounter.handle.resizes)

	// the registry: signatures at compile time, and the read-only doors called.
	let install: (IslandList) -> Void = BundleRegistry.install(_:)
	let memberNamed: (String) -> IslandMember? = BundleRegistry.member(named:)
	let registerInt: (Int32, String) -> Void = BundleRegistry.register(channel:member:)
	let memberInt: (Int32) -> IslandMember? = BundleRegistry.member(forChannel:)
	let registerTyped: (FeatureChannel, String) -> Void = BundleRegistry.register(channel:member:)
	let memberTyped: (FeatureChannel) -> IslandMember? = BundleRegistry.member(forChannel:)
	_ = install
	_ = registerInt
	_ = registerTyped
	BundleRegistryTestLock.withLock {
		#expect(memberNamed("pin-surface-absent") == nil)
		#expect(memberInt(4_099) == nil)
		#expect(memberTyped(FeatureChannel(rawValue: 4_099)) == nil)
		#expect(BundleRegistry.infoJSON.hasPrefix("{\"schema\":1,\"islands\":["))
	}
}

@Suite("expanded api surface runtime pins")
struct ExpandedAPISurfaceRuntimePins {

	@Test("the dispatch frame, the event and the outcome pin their shapes")
	func dispatchAndEventPins() throws {
		let request = IslandDispatchRequest(region: "r1", action: "pin~inc", value: nil)
		#expect(request.region == "r1")
		#expect(request.action == "pin~inc")
		#expect(request.value == nil)
		#expect(request.json == "{\"action\":\"pin~inc\",\"region\":\"r1\"}")
		#expect(IslandDispatchRequest(json: request.json) == request)
		let valued = IslandDispatchRequest(region: "r1", action: "pin~add", value: "5")
		#expect(IslandDispatchRequest(json: valued.json) == valued)
		#expect(valued.json.contains("\"value\":\"5\""))
		#expect(IslandDispatchRequest(json: "{}") == nil)
		#expect(IslandDispatchRequest(json: "not json") == nil)

		let event = FeatureEvent(channel: 16, payload: Array("hi".utf8))
		#expect(event.channel == 16)
		#expect(event.payload == Array("hi".utf8))
		#expect(event.isEmpty == false)
		#expect(event.text == "hi")
		#expect(event.featureChannel == .domAction)
		#expect(FeatureEvent(channel: 1).isEmpty)
		#expect(FeatureEvent(channel: 1, pointer: nil, length: 0).isEmpty)

		#expect(FeatureOutcome.handled.encodedOps == nil)
		#expect(FeatureOutcome.reply([1, 2]).encodedOps == nil)
		let opsOutcome = FeatureOutcome.ops([.text(id: "a", text: "t")])
		let encoded = try #require(opsOutcome.encodedOps)
		let decodedOps = try DOMApply.decode(encoded)
		#expect(decodedOps == [.text(id: "a", text: "t")])
	}

	@Test("the per-region state table pins its doors")
	func regionTablePins() throws {
		let table = InteractiveRegionTable<PinSurfaceCounter>()
		#expect(table.render(region: "a", input: "3", width: nil) == "count=3 width=nil")
		let next = try #require(table.dispatch(region: "a", wireAction: "pin-surface-counter~inc", value: nil))
		#expect(next == "count=4 width=nil")
		#expect(table.render(region: "a", input: "3", width: 640) == "count=4 width=640")
		#expect(table.dispatch(region: "unknown", wireAction: "pin-surface-counter~inc", value: nil) == nil)
		#expect(table.handle(channel: 1, pointer: nil, length: 0) == 0)
		#expect(table.renderHost(nowMilliseconds: 16) == 1, "a region that rendered paints on the tick")
		#expect(InteractiveRegionTable<PinSurfaceCounter>().renderHost(nowMilliseconds: 16) == 0, "an empty table paints nothing")
	}
}
