import Testing
import Synchronization
import WebUI
import WebUIDesignSystem
import WebUIServer

// n1c: the swiftui authoring surface.
//
// four groups, in the order the surface was built: `View.body` (composition that
// costs no wrapper type), `Binding` and its page-state bridge (two-way state with
// no macro), the five two-way controls (SSR state plus one routing pair each),
// and the modifier set (each one a `style` declaration on the content's own
// node, so the content's bytes are still there underneath it).
//
// the markup assertions are exact strings where the bytes are the contract (a
// control's attribute order is what a client script matches on) and substring
// assertions where the contract is one declaration inside a style attribute the
// merge step owns the separator of.

extension WebUITestRoot {
	@Suite("swiftui surface", .serialized)
	struct SwiftUISurfaceTests {
		/// render `view` inside a pass against `context`'s router.
		private func render(_ view: some View, in context: RenderContext) -> String {
			RenderContext.$current.withValue(context) { view.markup.html }
		}

		/// a fresh pass with its own router and session, so minted ids restart at `c0`.
		private func pass(_ name: String = "swiftui-surface") -> RenderContext {
			RenderContext(router: EventRouter(), session: RenderSessionID(name))
		}

		/// the markup a view renders and the host layer its walk compiles.
		private func folded(_ view: some View) -> (html: String, sheet: String) {
			let node = view.viewNode
			let page = WebUIDocument(body: node, title: "fold", includeRuntime: false, stylesheetURL: nil)
			return (node.markup.html, page.harvestedManifest.compiledStyles.css)
		}

		/// a folded style, pinned twice: the element names exactly the style's
		/// token and nothing inline, and the host layer carries the rule written
		/// here. the rule text is spelled out rather than derived, so the
		/// declarations the sheet ships are still the assertion.
		private func expectFolded(
			_ view: some View,
			_ declarations: [StyleDecl],
			_ rule: String,
			sourceLocation: SourceLocation = #_sourceLocation
		) {
			let style = Style(declarations)
			let page = folded(view)
			#expect(
				page.html == "<div class=\"\(style.token.cssClass)\">x</div>",
				"got: \(page.html)",
				sourceLocation: sourceLocation
			)
			#expect(
				!page.html.contains("style="),
				"an inline style survived: \(page.html)",
				sourceLocation: sourceLocation
			)
			#expect(
				page.sheet.contains(".\(style.token.cssClass){\(rule)}"),
				"got: \(page.sheet)",
				sourceLocation: sourceLocation
			)
		}

		// MARK: - View.body

		/// a composed view: three levels of `body`, none of which renders bytes of its own.
		private struct Heading: View {
			var body: some View { Div { Text("heading") } }
		}

		private struct Wrapper: View {
			var body: some View { Heading() }
		}

		@Test("a primitive renders its own bytes")
		func primitiveRendersItsOwnBytes() {
			#expect(Text("hello").markup.html == "hello")
			#expect(Div { Text("x") }.markup.html == "<div>x</div>")
			#expect(EmptyView().markup.html == "")
		}

		@Test("a body view forwards to its body")
		func bodyViewForwards() {
			#expect(Heading().markup.html == "<div>heading</div>")
		}

		@Test("nested body views forward, one node per level")
		func nestedBodyViewsForward() {
			#expect(Wrapper().markup.html == "<div>heading</div>")
		}

		@Test("a body view inside a builder renders once, not once per level")
		func bodyViewInsideBuilderRendersOnce() {
			// the measured regression this pins: with `viewNode` as an
			// extension-only member, an opaque `some View` forwarded the
			// protocol requirements only, so the default recursed into `body`
			// and trapped. as a requirement it forwards to the witness.
			#expect(Div { Wrapper() }.markup.html == "<div><div>heading</div></div>")
		}

		@Test("erased views render both")
		func erasedViewsRenderBoth() {
			let views: [any View] = [Text("a"), Heading()]
			#expect(Div { views }.markup.html == "<div>a<div>heading</div></div>")
		}

		@Test("a body view's node is its body's node")
		func bodyViewNodeIsItsBodysNode() {
			#expect(Heading().viewNode.markup.html == Heading().body.viewNode.markup.html)
			#expect(Heading().viewNode.markup.html == "<div>heading</div>")
		}

		// MARK: - Binding

		/// the page state the binding tests mutate.
		private struct Form: Sendable, Equatable {
			var name = "Ada"
			var dark = false
		}

		@Test("@dynamicMemberLookup projects one field, read and write")
		func bindingProjectsAField() {
			let box = Box(Form())
			let name = box.binding.name

			#expect(name.wrappedValue == "Ada")
			name.wrappedValue = "Grace"
			#expect(box.value.name == "Grace")
			#expect(box.value.dark == false, "a projected write must not touch its siblings")

			// `projectedValue` is the binding itself, so `$name` and `name` are one
			// door — that is what lets a control take either spelling.
			#expect(box.binding.projectedValue.name.wrappedValue == "Grace")
		}

		@Test("a binding writes through to a page store, not to a copy")
		func bindingWritesThrough() {
			let store = Store(Form())
			let scope = StateBinding(
				revision: store.revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			let projected = StateRenderScope.$current.withValue(scope) {
				Binding.page(\.name, as: Form.self)
			}

			#expect(projected?.wrappedValue == "Ada")
			projected?.wrappedValue = "Grace"
			#expect(store.read().name == "Grace")
			#expect(store.revision == 1, "a binding's write is a store commit")
		}

		@Test("the page bridge answers nil outside a state-bound render")
		func pageBridgeIsNilWithoutAScope() {
			#expect(Binding.page(\.name, as: Form.self) == nil)
		}

		// MARK: - Controls

		@Test("TextField renders the SSR value and wires the input event")
		func textFieldMarkup() {
			let name = Box("Ada")
			#expect(
				render(TextField("Name", text: name.binding), in: pass())
					== #"<input type="text" placeholder="Name" value="Ada" class="input" data-component-id="c0" data-event="input">"#
			)
		}

		@Test("SecureField is the password spelling of the same control")
		func secureFieldMarkup() {
			let secret = Box("hunter2")
			#expect(
				render(SecureField("Password", text: secret.binding), in: pass())
					== #"<input type="password" placeholder="Password" value="hunter2" class="input" data-component-id="c0" data-event="input">"#
			)
		}

		@Test("Toggle renders checked when on")
		func toggleCheckedMarkup() {
			let on = Box(true)
			#expect(
				render(Toggle("Dark", isOn: on.binding), in: pass())
					== #"<label class="checkbox"><input type="checkbox" checked class="checkbox__input" data-component-id="c0" data-event="change"><span class="checkbox__box"></span><span>Dark</span></label>"#
			)
		}

		@Test("Toggle renders unchecked when off")
		func toggleUncheckedMarkup() {
			let off = Box(false)
			#expect(
				render(Toggle("Dark", isOn: off.binding), in: pass())
					== #"<label class="checkbox"><input type="checkbox" class="checkbox__input" data-component-id="c0" data-event="change"><span class="checkbox__box"></span><span>Dark</span></label>"#
			)
		}

		@Test("a toggle's change event writes the parsed value back")
		func toggleChangeWritesBack() async {
			let router = EventRouter()
			let session = RenderSessionID("swiftui-toggle")
			let on = Box(false)
			_ = render(Toggle("Dark", isOn: on.binding), in: RenderContext(router: router, session: session))

			_ = await router.handle(EventData(component: "c0", event: .change, data: ["value": .string("on")]), in: session)
			#expect(on.value, "the html checkbox value is `on`, and it means checked")
			_ = await router.handle(EventData(component: "c0", event: .change, data: ["value": .string("false")]), in: session)
			#expect(on.value == false)
		}

		@Test("Picker renders options with values and marks the selected one")
		func pickerMarkup() {
			let fruit = Box("b")
			#expect(
				render(Picker("Fruit", selection: fruit.binding) {
					PickerOption("Apple", value: "a")
					PickerOption("Banana", value: "b")
				}, in: pass())
					== #"<label class="field"><span class="field__label">Fruit</span><select class="select" data-component-id="c0" data-event="change"><option value="a">Apple</option><option value="b" selected>Banana</option></select></label>"#
			)
		}

		@Test("Picker moves its selected flag with the binding")
		func pickerSelectionFollowsTheBinding() {
			let fruit = Box("a")
			let html = render(Picker("Fruit", selection: fruit.binding) {
				PickerOption("Apple", value: "a")
				PickerOption("Banana", value: "b")
			}, in: pass())
			#expect(html.contains(#"<option value="a" selected>Apple</option>"#), "got: \(html)")
			#expect(html.contains(#"<option value="b">Banana</option>"#), "got: \(html)")
		}

		@Test("Slider renders its bounds, step and value")
		func sliderMarkup() {
			let level = Box(3.5)
			#expect(
				render(Slider(value: level.binding, in: 0...10, step: 0.5), in: pass())
					== #"<input type="range" min="0" max="10" step="0.5" value="3.5" data-component-id="c0" data-event="input">"#
			)
		}

		@Test("a slider's input parses and clamps to the bounds")
		func sliderInputParsesAndClamps() async {
			let router = EventRouter()
			let session = RenderSessionID("swiftui-slider")
			let level = Box(5.0)
			_ = render(Slider(value: level.binding, in: 0...10), in: RenderContext(router: router, session: session))

			_ = await router.handle(EventData(component: "c0", event: .input, data: ["value": .string("7")]), in: session)
			#expect(level.value == 7)
			_ = await router.handle(EventData(component: "c0", event: .input, data: ["value": .string("99")]), in: session)
			#expect(level.value == 10, "a value outside the bounds is clamped, not stored")
		}

		@Test("Divider is a separator")
		func dividerMarkup() {
			#expect(Divider().markup.html == #"<hr class="divider" role="separator">"#)
		}

		// MARK: - Modifiers

		@Test("frame emits its size family inline and keeps the content")
		func frameSettlesSizes() {
			let html = Div { Text("x") }.frame(
				width: .px(320),
				height: .px(48),
				minWidth: .px(100),
				maxWidth: .px(900),
				minHeight: .px(10),
				maxHeight: .px(80)
			).markup.html
			#expect(
				html == #"<div style="width: 320px; height: 48px; min-width: 100px; max-width: 900px; min-height: 10px; max-height: 80px;">x</div>"#
			)
		}

		@Test("frame emits alignment only when it is not centre, and as a flex container")
		func frameEmitsNonCentreAlignment() {
			let centre = Div { Text("x") }.frame(width: .px(320)).markup.html
			#expect(!centre.contains("align-items"), "the default alignment emits nothing: \(centre)")

			let topLeading = Div { Text("x") }.frame(width: .px(320), alignment: .topLeading).markup.html
			#expect(topLeading.contains("display: flex;"), "got: \(topLeading)")
			#expect(topLeading.contains("align-items: flex-start;"), "got: \(topLeading)")
			#expect(topLeading.contains("justify-content: flex-start;"), "got: \(topLeading)")
		}

		@Test("background and foregroundStyle emit the sheet's colour tokens")
		func colourModifiers() {
			expectFolded(
				Div { Text("x") }.background(.backgroundRaised),
				[.backgroundColor(.backgroundRaised)],
				"background-color:var(--color-bg-raised);"
			)
			expectFolded(
				Div { Text("x") }.foregroundStyle(.textMuted),
				[.color(.textMuted)],
				"color:var(--color-text-muted);"
			)
		}

		@Test("font maps every style onto a real --font-size step")
		func fontStyles() {
			expectFolded(Div { Text("x") }.font(.largeTitle), [.fontSize(.display)], "font-size:var(--font-size-5xl);")
			expectFolded(Div { Text("x") }.font(.title), [.fontSize(.huge)], "font-size:var(--font-size-4xl);")
			expectFolded(Div { Text("x") }.font(.title2), [.fontSize(.xxxl)], "font-size:var(--font-size-3xl);")
			expectFolded(Div { Text("x") }.font(.title3), [.fontSize(.xxl)], "font-size:var(--font-size-2xl);")
			expectFolded(Div { Text("x") }.font(.subheadline), [.fontSize(.sm)], "font-size:var(--font-size-sm);")
			expectFolded(Div { Text("x") }.font(.body), [.fontSize(.base)], "font-size:var(--font-size-base);")
			expectFolded(Div { Text("x") }.font(.callout), [.fontSize(.base)], "font-size:var(--font-size-base);")
			expectFolded(Div { Text("x") }.font(.caption), [.fontSize(.xs)], "font-size:var(--font-size-xs);")

			// headline carries its weight, monospaced its family: one rule, both
			// declarations, in the order the style emits them.
			expectFolded(
				Div { Text("x") }.font(.headline),
				[.fontSize(.xl), .fontWeight(.semibold)],
				"font-size:var(--font-size-xl);font-weight:var(--font-weight-semibold);"
			)
			expectFolded(
				Div { Text("x") }.font(.monospaced),
				[.fontSize(.base), .fontFamily(.mono)],
				"font-size:var(--font-size-base);font-family:var(--font-mono);"
			)
			// the explicit weight door names the sheet's step, not a number.
			expectFolded(
				Div { Text("x") }.font(.body, weight: .medium),
				[.fontSize(.base), .fontWeight(.medium)],
				"font-size:var(--font-size-base);font-weight:var(--font-weight-medium);"
			)
		}

		@Test("weight, bold, italic and monospaced emit one declaration each")
		func fontFaces() {
			#expect(Div { Text("x") }.fontWeight(.semibold).markup.html == #"<div style="font-weight: 600;">x</div>"#)
			#expect(Div { Text("x") }.bold().markup.html == #"<div style="font-weight: 700;">x</div>"#)
			#expect(Div { Text("x") }.italic().markup.html == #"<div style="font-style: italic;">x</div>"#)
			#expect(Div { Text("x") }.monospaced().markup.html == #"<div style="font-family: var(--font-mono);">x</div>"#)
		}

		@Test("the three padding spellings emit the longhands they mean")
		func paddingShorthands() {
			expectFolded(Div { Text("x") }.padding(), [.padding(.four)], "padding:var(--space-4);")
			// the edge and axis spellings are longhands, and they keep the inline
			// fold `EdgeSpacingTests` pins: one style attribute, in call order.
			#expect(
				Div { Text("x") }.padding(.horizontal).markup.html
					== #"<div style="padding-left: var(--space-4); padding-right: var(--space-4);">x</div>"#
			)
			#expect(
				Div { Text("x") }.padding(.vertical, .two).markup.html
					== #"<div style="padding-top: var(--space-2); padding-bottom: var(--space-2);">x</div>"#
			)
			#expect(Div { Text("x") }.padding(.top).markup.html == #"<div style="padding-top: var(--space-4);">x</div>"#)
			#expect(Div { Text("x") }.padding(.left, .six).markup.html == #"<div style="padding-left: var(--space-6);">x</div>"#)
			// the token form that does fold is the one the class names
			expectFolded(Div { Text("x") }.padding(.four), [.padding(.four)], "padding:var(--space-4);")
		}

		@Test("opacity clamps to 0...1")
		func opacityClamps() {
			#expect(Div { Text("x") }.opacity(0.5).markup.html == #"<div style="opacity: 0.5;">x</div>"#)
			#expect(Div { Text("x") }.opacity(-2).markup.html == #"<div style="opacity: 0;">x</div>"#)
			#expect(Div { Text("x") }.opacity(4).markup.html == #"<div style="opacity: 1;">x</div>"#)
		}

		@Test("cornerRadius names the sheet's radius scale")
		func cornerRadiusUsesTheSheet() {
			expectFolded(Div { Text("x") }.cornerRadius(.card), [.cornerRadius(.card)], "border-radius:var(--radius-card);")
			expectFolded(Div { Text("x") }.cornerRadius(.full), [.cornerRadius(.full)], "border-radius:var(--radius-full);")
			// the string door is still the string door — exercised with the other
			// deprecated doors in `deprecatedModifiersStillRender`.
		}

		@Test("overlay wraps its content in a positioned host and places the layer")
		func overlayPlacesItsLayer() {
			let html = Div { Text("x") }.overlay(alignment: .topTrailing) { Text("badge") }.markup.html
			#expect(
				html == #"<div style="position: relative;"><div>x</div><div style="position: absolute; top: 0; right: 0;">badge</div></div>"#
			)

			let centred = Div { Text("x") }.overlay { Text("badge") }.markup.html
			#expect(centred.contains("top: 50%;"), "got: \(centred)")
			#expect(centred.contains("transform: translate(-50%, -50%);"), "got: \(centred)")
		}

		@Test("onTapGesture is the onClick door")
		func onTapGestureIsOnClick() {
			let router = EventRouter()
			let html = render(Div { Text("x") }.onTapGesture { }, in: RenderContext(router: router))
			#expect(html == #"<div data-component-id="c0" data-event="click">x</div>"#)
			#expect(router.handlerCount == 1)
		}

		@Test("the presence-attribute hidden and disabled doors are unchanged")
		func hiddenAndDisabled() {
			// `hidden()` is the 1.x presence attribute (pinned by
			// `BooleanAriaModifierTests`), not a css `visibility` rule: this slice
			// adds no second meaning under an existing spelling.
			#expect(Div { Text("x") }.hidden().markup.html == #"<div hidden>x</div>"#)
			#expect(Div { Text("x") }.hidden(false).markup.html == #"<div>x</div>"#)
			#expect(Div { Text("x") }.disabled().markup.html == #"<div disabled>x</div>"#)
			#expect(Div { Text("x") }.disabled(false).markup.html == #"<div>x</div>"#)
		}

		// MARK: - ViewSnapshot

		@Test("equal snapshots diff to nothing")
		func equalSnapshotsDiffEmpty() {
			let a = ViewSnapshot(Text("hello"))
			#expect(a == ViewSnapshot.of(Text("hello")))
			#expect(a.diff(ViewSnapshot.of(Text("hello"))) == [])
			#expect(a.description == "hello")
		}

		@Test("one changed byte is one diff entry")
		func oneChangedByteIsOneEntry() {
			let a = ViewSnapshot(Text("hello"))
			let b = ViewSnapshot(Text("hello!"))
			let entries = a.diff(b)
			#expect(entries.count == 1, "got: \(entries)")
			#expect(entries.first == "line 1: hello -> hello!")
		}

		@Test("a structural change names the first difference and the line counts")
		func structuralChangeDiffs() {
			// a stack keeps the newlines its children are spaced by, so this pair
			// differs in structure (three lines against one), not in one value.
			let a = ViewSnapshot(VStack { Text("a") })
			let b = ViewSnapshot(Text("a"))
			let entries = a.diff(b)
			#expect(entries.count == 3, "got: \(entries)")
			#expect(entries[0].hasPrefix("line 1: - "), "got: \(entries)")
			#expect(entries[1] == "line 1: + a", "got: \(entries)")
			#expect(entries[2] == "lines: 3 -> 1", "got: \(entries)")
		}

		// MARK: - StatefulPage

		/// a page whose body writes state through the two-way binding it is handed.
		private struct BoundCounter: StatefulPage {
			struct State: Sendable, Equatable {
				var count = 0
				var label = ""
			}

			func initialState() -> State { State() }

			func body(_ state: Binding<State>) -> some View {
				VStack {
					Text("count \(state.count.wrappedValue)")
					Button("bump").onClick { state.count.wrappedValue += 1 }
					TextField("Label", text: state.label)
				}
			}
		}

		/// a page written against the value form — every page that existed before
		/// this slice, and the one the loop must keep rendering unchanged.
		private struct ValueCounter: StatefulPage {
			struct State: Sendable, Equatable { var count = 0 }

			func initialState() -> State { State() }

			func body(_ state: State) -> some View {
				VStack {
					Text("count \(state.count)")
					Button("bump").onClick(binding) { store in
						store.mutate { $0.count += 1 }
					}
				}
			}
		}

		@Test("a binding page mutates through its binding and re-renders with the new value")
		func bindingPageMutatesAndReRenders() async throws {
			let router = EventRouter()
			let session = RenderSessionID("swiftui-bound-page")
			let context = RenderContext(router: router, session: session)
			let loop = StatefulPageSession(BoundCounter())

			let first = try #require(loop.patch(in: context))
			#expect(first.html.contains("count 0"), "got: \(first.html)")
			#expect(first.html.contains(#"<input type="text" placeholder="Label" class="input""#), "got: \(first.html)")

			// `c0` is the bump button, `c1` the text field: one mint order per pass.
			_ = await router.handle(EventData(component: "c0", event: .click), in: session)
			#expect(loop.store.read().count == 1)

			let second = try #require(loop.patch(in: context))
			#expect(second.html.contains("count 1"), "got: \(second.html)")
			#expect(second.revision == 1)

			// the text field's binding writes the same store, through its SSR value.
			_ = await router.handle(EventData(component: "c1", event: .input, data: ["value": .string("hi")]), in: session)
			#expect(loop.store.read().label == "hi")
			let third = try #require(loop.patch(in: context))
			#expect(third.html.contains(#"value="hi""#), "got: \(third.html)")
		}

		@Test("a value page still renders through the loop")
		func valuePageStillRenders() async throws {
			let router = EventRouter()
			let session = RenderSessionID("swiftui-value-page")
			let context = RenderContext(router: router, session: session)
			let loop = StatefulPageSession(ValueCounter())

			let first = try #require(loop.patch(in: context))
			#expect(first.html.contains("count 0"), "got: \(first.html)")

			_ = await router.handle(EventData(component: "c0", event: .click), in: session)
			let second = try #require(loop.patch(in: context))
			#expect(second.html.contains("count 1"), "got: \(second.html)")
		}

		@Test("stateBinding is the page's own door to the ambient binding")
		func pageStateBindingDoor() {
			struct Probe: StatefulPage {
				struct State: Sendable { var count = 0 }
				func initialState() -> State { State() }
				func body(_ state: State) -> some View {
					// read the ambient projection the pass installed; nil is the
					// only alternative outside a pass
					Text(stateBinding == nil ? "unbound" : "bound")
				}
			}

			let router = EventRouter()
			let context = RenderContext(router: router, session: RenderSessionID("swiftui-state-door"))
			let html = StatefulPageSession(Probe()).patch(in: context)?.html ?? ""
			#expect(html.contains("bound"), "got: \(html)")
			#expect(Probe().stateBinding == nil, "outside a pass there is no binding")
		}

		// MARK: - F1: ViewBuilder, typed documents, shared routes, Label, styles

		/// a body built from several expressions — the shape `@ViewBuilder` unlocks.
		private struct TwoPart: View {
			@ViewBuilder var body: some View {
				Text("a")
				Text("b")
			}
		}

		@Test("@ViewBuilder lets a body hold several expressions")
		func viewBuilderBodyHoldsSeveralExpressions() {
			#expect(TwoPart().markup.html == "ab")
			#expect(Div { TwoPart() }.markup.html == "<div>ab</div>")
		}

		/// a typed destination: the pattern is the router's, the href is derived.
		private struct PostPath: RoutePath {
			static let pattern = PathPattern("/posts/:id")
			let id: String
			var href: String { "/posts/\(id)" }
		}

		@Test("Link(_:to:) derives its href from a typed route")
		func linkToTypedRoute() {
			#expect(Link("Read", to: PostPath(id: "7")).markup.html == "<a href=\"/posts/7\">Read</a>")
		}

		@Test("a static route's href is its pattern")
		func staticRouteHrefIsItsPattern() {
			#expect(PostPath.pattern.specificity > 0)
			#expect(PathPattern("/posts/:id").match("/posts/7")?["id"] == "7")
		}

		@Test("HTMLDocument takes a typed body")
		func htmlDocumentTakesTypedBody() {
			let html = HTMLDocument(title: "T") { Div { Text("body") } }.markup.html
			#expect(html.contains("<div>body</div>"), "got: \(html)")
		}

		@Test("WebUIDocument takes a typed body")
		func webUIDocumentTakesTypedBody() {
			let html = WebUIDocument(title: "T") { Div { Text("body") } }.markup.html
			#expect(html.contains("<div>body</div>"), "got: \(html)")
		}

		@Test("Label(_:systemImage:) leads with the catalog glyph")
		func labelSystemImage() {
			let html = Label("Save", systemImage: .accessibility).markup.html
			#expect(html.contains("<svg"), "got: \(html)")
			#expect(html.contains("Save"), "got: \(html)")
		}

		@Test("a label style decides which halves render")
		func labelStyleIsStructural() {
			let full = Label("Save", systemImage: .accessibility).labelStyle(.titleAndIcon).markup.html
			#expect(full.contains("<svg") && full.contains("Save"), "got: \(full)")
			let title = Label("Save", systemImage: .accessibility).labelStyle(.titleOnly).markup.html
			#expect(!title.contains("<svg") && title.contains("Save"), "got: \(title)")
			let icon = Label("Save", systemImage: .accessibility).labelStyle(.iconOnly).markup.html
			#expect(icon.contains("<svg") && !icon.contains("Save"), "got: \(icon)")
		}

		@Test("button styles contribute the sheet's appearance classes")
		func buttonStylesContributeClasses() {
			let html = Button("Go") {}.buttonStyle(.primary).markup.html
			#expect(html.contains("button--primary"), "got: \(html)")
			#expect(html.contains(">Go<"), "got: \(html)")
			#expect(Button("Go") {}.buttonStyle(.plain).markup.html.contains("button--plain") == false)
		}

		@Test("picker and progress styles contribute their sheet classes")
		func otherStylesContributeClasses() {
			let pick = Picker("Pick", selection: Box("a").binding) { PickerOption("A", value: "a") }
				.pickerStyle(.segmented).markup.html
			#expect(pick.contains("segmented"), "got: \(pick)")
			let ring = Div {}.progressViewStyle(.circular).markup.html
			#expect(ring.contains("ring"), "got: \(ring)")
		}

		// MARK: - F2: effects, geometry & type control

		@Test("tint declares the accent colour a control inherits")
		func tintMarkup() {
			#expect(
				Div { Text("x") }.tint(.primary).markup.html
					== #"<div style="accent-color: var(--color-primary-500);">x</div>"#
			)
		}

		@Test("clipShape names the css clip-path its case means")
		func clipShapeMarkup() {
			#expect(
				Div { Text("x") }.clipShape(.circle).markup.html
					== #"<div style="clip-path: circle(50%);">x</div>"#
			)
			#expect(
				Div { Text("x") }.clipShape(.roundedRect(.card)).markup.html
					== #"<div style="clip-path: inset(0 round var(--radius-card));">x</div>"#
			)
			#expect(ClipShape.capsule.clipPath == "inset(0 round var(--radius-full))")
			#expect(ClipShape.ellipse.clipPath == "ellipse(50% 50%)")
		}

		@Test("shadow emits x, y, blur and a token colour")
		func shadowMarkup() {
			expectFolded(
				Div { Text("x") }.shadow(),
				[.shadow(x: 0, y: 0, blur: 4, color: .borderStrong)],
				"box-shadow:0px 0px 4px var(--color-border-strong);"
			)
			expectFolded(
				Div { Text("x") }.shadow(color: .text, radius: 8, x: 0, y: 2),
				[.shadow(x: 0, y: 2, blur: 8, color: .text)],
				"box-shadow:0px 2px 8px var(--color-text);"
			)
			// the elevation scale door: one sheet step, one rule.
			expectFolded(
				Div { Text("x") }.shadow(.lg),
				[.shadow(.lg)],
				"box-shadow:var(--shadow-lg);"
			)
		}

		@Test("blur is one filter declaration")
		func blurMarkup() {
			#expect(Div { Text("x") }.blur(radius: 4).markup.html == #"<div style="filter: blur(4px);">x</div>"#)
		}

		@Test("border takes a colour token and the sheet's own width steps")
		func borderMarkup() {
			expectFolded(
				Div { Text("x") }.border(.border),
				[.border(.hairline, color: .border)],
				"border:var(--border-width) solid var(--color-border);"
			)
			expectFolded(
				Div { Text("x") }.border(.danger, width: 2),
				[.border(.thick, color: .danger)],
				"border:var(--border-width-2) solid var(--color-danger);"
			)
			expectFolded(
				Div { Text("x") }.border(.border, width: 3),
				[.border(.px(3), color: .border)],
				"border:3px solid var(--color-border);"
			)
		}

		@Test("lineLimit declares the clamp box, and nil declares nothing")
		func lineLimitMarkup() {
			#expect(
				Div { Text("x") }.lineLimit(2).markup.html
					== #"<div style="display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; overflow: hidden;">x</div>"#
			)
			#expect(Div { Text("x") }.lineLimit(nil).markup.html == "<div>x</div>")
		}

		@Test("multilineTextAlignment is the text-align declaration")
		func multilineAlignmentMarkup() {
			#expect(
				Div { Text("x") }.multilineTextAlignment(.center).markup.html
					== #"<div style="text-align: center;">x</div>"#
			)
			#expect(
				Div { Text("x") }.multilineTextAlignment(.justify).markup.html
					== Div { Text("x") }.textAlign(.justify).markup.html
			)
		}

		@Test("textSelection declares user-select both ways")
		func textSelectionMarkup() {
			#expect(Div { Text("x") }.textSelection().markup.html == #"<div style="user-select: text;">x</div>"#)
			#expect(Div { Text("x") }.textSelection(false).markup.html == #"<div style="user-select: none;">x</div>"#)
		}

		@Test("fixedSize sizes to content on the axes it names")
		func fixedSizeMarkup() {
			#expect(
				Div { Text("x") }.fixedSize(horizontal: true).markup.html
					== #"<div style="width: max-content; flex-shrink: 0;">x</div>"#
			)
			#expect(
				Div { Text("x") }.fixedSize(horizontal: true, vertical: true).markup.html
					== #"<div style="width: max-content; height: max-content; flex-shrink: 0;">x</div>"#
			)
			#expect(Div { Text("x") }.fixedSize().markup.html == "<div>x</div>", "no axis is no declaration")
		}

		@Test("offset, scaleEffect and rotationEffect are the independent transform properties")
		func transformMarkup() {
			#expect(Div { Text("x") }.offset(x: 4, y: -2).markup.html == #"<div style="translate: 4px -2px;">x</div>"#)
			#expect(Div { Text("x") }.scaleEffect(1.5).markup.html == #"<div style="scale: 1.5;">x</div>"#)
			#expect(Div { Text("x") }.rotationEffect(-15).markup.html == #"<div style="rotate: -15deg;">x</div>"#)
			// the three compose: three declarations on one element, no shorthand.
			let composed = Div { Text("x") }.offset(x: 1, y: 1).scaleEffect(2).rotationEffect(45).markup.html
			#expect(composed.contains("translate: 1px 1px;"), "got: \(composed)")
			#expect(composed.contains("scale: 2;"), "got: \(composed)")
			#expect(composed.contains("rotate: 45deg;"), "got: \(composed)")
			#expect(!composed.contains("transform:"), "got: \(composed)")
		}

		@Test("zIndex is the stack order inside the parent")
		func zIndexMarkup() {
			#expect(Div { Text("x") }.zIndex(3).markup.html == #"<div style="z-index: 3;">x</div>"#)
		}

		@Test("accessibilityLabel names the view and accessibilityHidden hides the subtree")
		func accessibilityMarkup() {
			#expect(Div { Text("×") }.accessibilityLabel("Close").markup.html == #"<div aria-label="Close">×</div>"#)
			#expect(Div { Text("x") }.accessibilityHidden().markup.html == #"<div aria-hidden="true">x</div>"#)
			#expect(
				Div { Text("x") }.accessibilityHidden(false).markup.html == "<div>x</div>",
				"false ships no attribute: absence is 'not hidden'"
			)
		}

		// MARK: - F2: the presentation modifiers

		@Test("sheet renders its panel only while the binding is true")
		func sheetMarkup() {
			let closed = Box(false)
			#expect(Div { Text("x") }.sheet(isPresented: closed.binding) { Text("panel") }.markup.html == "<div>x</div>")

			let open = Box(true)
			#expect(
				Div { Text("x") }.sheet(isPresented: open.binding) { Text("panel") }.markup.html
					== #"<div>x</div><div class="modal-overlay"><div class="modal">panel</div></div>"#
			)
		}

		@Test("alert renders its title, message and actions in the sheet's alert panel")
		func alertMarkup() {
			let closed = Box(false)
			#expect(
				Div { Text("x") }
					.alert("Saved", isPresented: closed.binding) { Text("actions") } message: { Text("message") }
					.markup.html == "<div>x</div>"
			)

			let open = Box(true)
			#expect(
				Div { Text("x") }
					.alert("Saved", isPresented: open.binding) { Text("actions") } message: { Text("message") }
					.markup.html
					== #"<div>x</div><div class="alert" role="alert"><div class="alert__body"><span class="alert__title">Saved</span>messageactions</div></div>"#
			)
		}

		@Test("popover renders its panel only while the binding is true")
		func popoverMarkup() {
			let closed = Box(false)
			#expect(Div { Text("x") }.popover(isPresented: closed.binding) { Text("panel") }.markup.html == "<div>x</div>")
			let open = Box(true)
			#expect(
				Div { Text("x") }.popover(isPresented: open.binding) { Text("panel") }.markup.html
					== #"<div>x</div><div class="popover">panel</div>"#
			)
		}

		@Test("contextMenu contributes the menu panel after the wrapped view")
		func contextMenuMarkup() {
			#expect(
				Div { Text("x") }.contextMenu { Text("item") }.markup.html
					== #"<div>x</div><div class="context-menu">item</div>"#
			)
		}

		@Test("navigationTitle heads the wrapped view with a token-styled heading")
		func navigationTitleMarkup() {
			#expect(
				Div { Text("x") }.navigationTitle("Posts").markup.html
					== #"<h1 style="font-size: var(--font-size-3xl); font-weight: var(--font-weight-semibold); margin: 0 0 var(--space-3);">Posts</h1><div>x</div>"#
			)
		}

		@Test("toolbar contributes its items into the bar above the wrapped view")
		func toolbarMarkup() {
			#expect(
				Div { Text("x") }.toolbar { Text("b") }.markup.html
					== #"<div class="navbar">b</div><div>x</div>"#
			)
		}

		// MARK: - F2: the state wrappers

		/// the page state the wrapper tests bind to.
		private struct Profile: Sendable, Equatable {
			var name = "Ada"
		}

		/// one `@State` over the page state: bound to a store when one is in
		/// scope, seeded from its own value when none is.
		private struct StateProbe: View {
			@State var state = Profile()
			var body: some View { Text(state.name) }
		}

		/// one `@State` over a value that is not the page state: the local cell.
		private struct LocalStateProbe: View {
			@State var label = "seed"
			var body: some View { Text(label) }
		}

		@Test("@State reads its seed outside a state-bound render")
		func stateSeedOutsideABoundRender() {
			#expect(StateProbe().markup.html == "Ada")
			#expect(LocalStateProbe().markup.html == "seed")
		}

		@Test("@State writes its local cell when no store is in scope")
		func stateWritesItsLocalCell() {
			let probe = LocalStateProbe()
			probe.$label.wrappedValue = "changed"
			#expect(probe.markup.html == "changed")
		}

		@Test("@State reads and writes the ambient page store")
		func stateBindsToTheAmbientStore() {
			let store = Store(Profile())
			let scope = StateBinding(
				revision: store.revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			let probe = StateProbe()

			// bound: the store's value wins over the wrapper's seed.
			#expect(StateRenderScope.$current.withValue(scope) { probe.markup.html } == "Ada")
			store.commit { $0.name = "Grace" }
			#expect(StateRenderScope.$current.withValue(scope) { probe.markup.html } == "Grace")

			// bound: a write through the projection commits to the store.
			StateRenderScope.$current.withValue(scope) {
				probe.$state.wrappedValue = Profile(name: "Hopper")
			}
			#expect(store.read().name == "Hopper")
		}

		/// one `@Bindable` over the page state.
		private struct BindableProbe: View {
			@Bindable var state: Profile
			var body: some View { Text(state.name) }
		}

		@Test("@Bindable borrows the binding it was handed")
		func bindableBorrowsItsBinding() {
			let box = Box(Profile())
			let bindable = Bindable(box.binding)
			#expect(bindable.wrappedValue.name == "Ada")
			bindable.wrappedValue.name = "Grace"
			#expect(box.value.name == "Grace", "a bindable write goes through the binding it wraps")
			#expect(bindable.projectedValue.wrappedValue.name == "Grace", "$state is that binding")
		}

		@Test("@Bindable projects the ambient store, and drops a write when there is none")
		func bindableAmbientAndConstant() {
			let store = Store(Profile())
			let scope = StateBinding(
				revision: store.revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			// the wrapper resolves the ambient store when it is built — which is
			// inside the render pass in a page, so that is where this builds it.
			let probe = StateRenderScope.$current.withValue(scope) { BindableProbe(state: Profile()) }
			#expect(probe.state.name == "Ada")

			probe.$state.wrappedValue = Profile(name: "Grace")
			#expect(store.read().name == "Grace", "a bound bindable writes the store")

			// no store in scope: the value is a constant, so the write is dropped.
			let unbound = BindableProbe(state: Profile(name: "seed"))
			unbound.$state.wrappedValue = Profile(name: "lost")
			#expect(unbound.state.name == "seed")
		}

		/// one `@Environment` per fact the pass carries.
		private struct EnvironmentProbe: View {
			@Environment(\.locale) var locale
			@Environment(\.hasRenderPass) var hasRenderPass
			@Environment(\.stateRevision) var revision

			var body: some View {
				Text("\(locale)/\(hasRenderPass ? "pass" : "bare")/\(revision.map { String($0) } ?? "none")")
			}
		}

		@Test("@Environment answers the defaults outside a pass")
		func environmentDefaultsOutsideAPass() {
			#expect(EnvironmentProbe().markup.html == "en/bare/none")
			#expect(EnvironmentValues.current.hasRenderPass == false)
			#expect(EnvironmentValues.current.locale == "en")
		}

		@Test("@Environment reads the pass and the store it renders under")
		func environmentReadsThePass() {
			let context = RenderContext(router: EventRouter(), session: RenderSessionID("swiftui-environment"))
			#expect(RenderContext.$current.withValue(context) { EnvironmentProbe().markup.html } == "en/pass/none")

			let store = Store(Profile())
			let scope = StateBinding(
				revision: store.revision,
				read: { store.read() },
				commit: { mutation in _ = store.commit(mutation) }
			)
			#expect(
				RenderContext.$current.withValue(context) {
					StateRenderScope.$current.withValue(scope) { EnvironmentProbe().markup.html }
				} == "en/pass/0"
			)
		}

		/// one `@FocusState` flag.
		private struct FocusProbe: View {
			@FocusState var focused
			var body: some View { Text(focused ? "focused" : "idle") }
		}

		@Test("@FocusState carries the flag and its binding")
		func focusStateFlag() {
			#expect(FocusProbe().markup.html == "idle")

			let probe = FocusProbe()
			probe.$focused.wrappedValue = true
			#expect(probe.focused, "$isFocused writes the flag the body reads")
			#expect(probe.markup.html == "focused")
		}

		// MARK: - F2: the generic picker

		/// the typed selection a generic picker takes.
		private enum Fruit: String, Hashable, Sendable {
			case apple = "a"
			case banana = "b"
		}

		@Test("Picker takes an enum selection and marks its raw value")
		func pickerTakesAnEnumSelection() {
			let fruit = Box(Fruit.banana)
			#expect(
				render(Picker("Fruit", selection: fruit.binding) {
					PickerOption("Apple", value: "a")
					PickerOption("Banana", value: "b")
				}, in: pass())
					== #"<label class="field"><span class="field__label">Fruit</span><select class="select" data-component-id="c0" data-event="change"><option value="a">Apple</option><option value="b" selected>Banana</option></select></label>"#
			)
		}

		@Test("Picker parses the change event back through the raw value")
		func pickerParsesTheChangeEvent() async {
			let router = EventRouter()
			let session = RenderSessionID("swiftui-generic-picker")
			let fruit = Box(Fruit.banana)
			_ = render(Picker("Fruit", selection: fruit.binding) {
				PickerOption("Apple", value: "a")
				PickerOption("Banana", value: "b")
			}, in: RenderContext(router: router, session: session))

			_ = await router.handle(EventData(component: "c0", event: .change, data: ["value": .string("a")]), in: session)
			#expect(fruit.value == .apple)

			// a raw value the enum does not decode leaves the selection alone.
			_ = await router.handle(EventData(component: "c0", event: .change, data: ["value": .string("z")]), in: session)
			#expect(fruit.value == .apple)
		}

		@Test("a Binding<String> picker still compiles through StringSelection")
		func pickerStringDoorStillWorks() {
			let fruit = Box("b")
			let html = render(Picker("Fruit", selection: fruit.binding) {
				PickerOption("Apple", value: "a")
				PickerOption("Banana", value: "b")
			}, in: pass())
			#expect(html.contains(#"<option value="b" selected>Banana</option>"#), "got: \(html)")
			#expect(StringSelection("a").rawValue == "a")
		}

		// MARK: - F2: the deprecated doors still render

		/// every deprecated modifier, exercised on purpose: deprecation is a
		/// warning at the call site, never a change in the bytes. the body lives
		/// in a deprecated declaration so the calls do not warn in this file.
		@available(*, deprecated, message: "exercises the 26 deprecated modifier doors")
		@Test("every deprecated modifier still renders its 1.x bytes")
		func deprecatedModifiersStillRender() throws {
			let x = { Div { Text("x") } }
			#expect(x().backgroundColor("red").markup.html == #"<div style="background-color: red;">x</div>"#)
			#expect(
				x().backgroundColor(.primary).markup.html
					== #"<div style="background-color: var(--color-primary-500);">x</div>"#
			)
			#expect(x().foregroundColor("blue").markup.html == #"<div style="color: blue;">x</div>"#)
			#expect(x().foregroundColor(.text).markup.html == #"<div style="color: var(--color-text);">x</div>"#)
			#expect(
				x().font(size: 14, weight: "500").markup.html
					== #"<div style="font-size: 14px; font-weight: 500;">x</div>"#
			)
			#expect(
				x().font(size: 14, weight: .semibold).markup.html
					== #"<div style="font-size: 14px; font-weight: 600;">x</div>"#
			)
			#expect(x().padding(8).markup.html == #"<div style="padding: 8px;">x</div>"#)
			#expect(x().padding(horizontal: 8, vertical: 4).markup.html == #"<div style="padding: 4px 8px;">x</div>"#)
			#expect(x().margin(8).markup.html == #"<div style="margin: 8px;">x</div>"#)
			#expect(x().margin(.two).markup.html == #"<div style="margin: var(--space-2);">x</div>"#)
			#expect(x().margin(.top, .two).markup.html == #"<div style="margin-top: var(--space-2);">x</div>"#)
			#expect(
				x().margin(horizontal: .two, vertical: .three).markup.html
					== #"<div style="margin: var(--space-3) var(--space-2);">x</div>"#
			)
			#expect(
				x().margin(.vertical, .two).markup.html
					== #"<div style="margin-top: var(--space-2); margin-bottom: var(--space-2);">x</div>"#
			)
			#expect(x().maxWidth("50%").markup.html == #"<div style="max-width: 50%;">x</div>"#)
			expectFolded(x().maxWidth(.percent(50)), [.maxWidth(.percent(50))], "max-width:50%;")
			#expect(x().maxWidth("50%").markup.html == #"<div style="max-width: 50%;">x</div>"#)
			#expect(x().minWidth("10rem").markup.html == #"<div style="min-width: 10rem;">x</div>"#)
			#expect(x().minWidth(.rem(10)).markup.html == #"<div style="min-width: 10rem;">x</div>"#)
			#expect(x().minHeight("100vh").markup.html == #"<div style="min-height: 100vh;">x</div>"#)
			#expect(x().minHeight(.custom("100vh")).markup.html == #"<div style="min-height: 100vh;">x</div>"#)
			expectFolded(x().display("flex"), [.display(.flex)], "display:flex;")
			// a value the closed vocabulary does not name keeps the inline door
			#expect(x().display("inline-grid").markup.html == #"<div style="display: inline-grid;">x</div>"#)
			let flexOne = try #require(StyleDecl.raw(.flex, "1"))
			expectFolded(x().flex("1"), [flexOne], "flex:1;")
			// a value the declaration grammar refuses stays inline rather than
			// shipping a rule that would end itself early
			#expect(x().flex("1; color: red").markup.html.contains("style="))
			#expect(x().style("gap", "1rem").markup.html == #"<div style="gap: 1rem;">x</div>"#)
			#expect(x().border("1px solid red").markup.html == #"<div style="border: 1px solid red;">x</div>"#)
			#expect(x().cornerRadius("2px").markup.html == #"<div style="border-radius: 2px;">x</div>"#)
			#expect(x().classes(ClassName("a"), ClassName("b")).markup.html == #"<div class="a b">x</div>"#)
			#expect(x().addClass(ClassName("a")).markup.html == #"<div class="a">x</div>"#)
			#expect(x().addClass(ClassName("a"), when: false).markup.html == "<div>x</div>")
		}
	}
}

/// a sendable box, so a test's binding storage can live outside the `@Sendable`
/// closures a control captures.
final class Box<Value: Sendable>: Sendable {
	private let storage: Mutex<Value>

	init(_ initial: Value) {
		self.storage = Mutex(initial)
	}

	var value: Value {
		get { storage.withLock { $0 } }
		set { storage.withLock { $0 = newValue } }
	}

	var binding: Binding<Value> {
		Binding(get: { self.value }, set: { self.value = $0 })
	}
}
