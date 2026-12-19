import Testing
import WebUI
import WebUIWire

// MARK: - T12: the typed core surface
//
// five promises, pinned here, in the order the slice added them:
//
// 1. `UploadedFile` is a `FormFieldValue`, so a file slot is a typed field.
// 2. `IslandView` emits an arena mount carrying the island's descriptor and its
//    declared catalog, while the bytes it serves stay the region div's.
// 3. `ElementRef.target(_:)` mints the id a `DOMTarget` renders.
// 4. `ElementRef.patch(_:)` produces the frame the string path produces.
// 5. every converted class literal and every closed attribute pair emits the
//    bytes the string spelling emitted.

// MARK: - fixtures

/// one concrete style, so a scope that declares something has something to declare.
private let flexStyle = Style([.display(.flex)])

/// an island's declared catalog: the branch the server never took included.
private enum SurfaceScope: StyleScope {
	static var allStyles: [Style] { [flexStyle] }
}

/// a scoped, resizable island with a host grant: every descriptor field differs
/// from its default, so the recorded descriptor cannot pass by accident.
private struct ScopedSurfaceIsland: Island {
	typealias Styles = SurfaceScope
	static let name = "surface-scoped"
	static let resizes = true
	static let capabilities: ClientCapabilities = [.domOps, .graphics]

	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("hi " + input))
	}
}

/// an island that declares nothing: the empty scope, no resize flag, no grant.
private struct BareSurfaceIsland: Island {
	static let name = "surface-bare"

	static func body(_ input: String, width: Int?) -> ViewNode {
		ViewNode.element(tag: .span, attributes: [], children: .text("hi " + input))
	}
}

/// a typed scope: the macro witnesses `token`, and `DOMTarget`'s own default
/// witnesses `idToken`.
@IDScope
private enum SurfaceRegion {
	case panel
}

// MARK: - the suite

@Suite("webui core typed surface")
struct WebUICoreTypedSurfaceTests {

	// MARK: - 1. the UploadedFile conformance

	@Test("a FormField<UploadedFile> decodes the posted file name")
	func fileFieldDecodes() throws {
		let field = FormField<UploadedFile>("avatar")

		// the control a bare field renders is the file picker
		#expect(UploadedFile.defaultInputKind == .file)
		#expect(field.inputKind == .file)

		// the posted text is the file's name; the path and the byte count are
		// the route's facts, so a decoded value carries the name alone
		let decoded = try #require(field.decode("headshot.png"))
		#expect(decoded.name == "headshot.png")
		#expect(decoded.path.isEmpty)
		#expect(decoded.bytes == 0)

		// a picker the reader left untouched posts the empty string: no file
		#expect(field.decode("") == nil)

		// and the decode reads the same text out of a parsed form
		let values = FormValues(["avatar": ["headshot.png"]])
		#expect(field.decode(values)?.name == "headshot.png")
		#expect(FormField<UploadedFile>("missing").decode(values) == nil)
	}

	// MARK: - 2. the island mount

	@Test("an island view mounts its descriptor and records its declared catalog")
	func islandMountCarriesDescriptorAndStyles() throws {
		var buffer = HTMLBuffer()
		var manifest: DocumentManifest? = DocumentManifest()
		IslandView(ScopedSurfaceIsland.self, input: "seed").viewNode
			.render(into: &buffer, harvesting: &manifest)

		// the mount and the scope are transparent: the served bytes are the
		// region div the string emitter spells, and nothing else
		#expect(String(decoding: buffer.bytes, as: UTF8.self) == """
		<div data-webui-island="surface-scoped" data-webui-island-resize="true" \
		data-webui-args='{&quot;input&quot;:&quot;seed&quot;}'><span>hi seed</span></div>
		""")

		let recorded = try #require(manifest)
		#expect(recorded.islands.count == 1)
		#expect(recorded.islands == [
			IslandDescriptor(name: "surface-scoped", capabilities: [.domOps, .graphics], resizes: true),
		])
		// the default entry url is the engine's lazy-fetch path for the name
		#expect(recorded.islands.first?.entryURL == "/__assets/webui-surface-scoped.wasm")
		// the declared catalog reached the harvest, so a document can compile it
		#expect(recorded.styles == [flexStyle])
	}

	@Test("an island that declares no catalog records no styles")
	func islandWithoutScopeRecordsNoStyles() throws {
		var buffer = HTMLBuffer()
		var manifest: DocumentManifest? = DocumentManifest()
		IslandView(BareSurfaceIsland.self, input: "seed").viewNode
			.render(into: &buffer, harvesting: &manifest)

		#expect(String(decoding: buffer.bytes, as: UTF8.self) == """
		<div data-webui-island="surface-bare" \
		data-webui-args='{&quot;input&quot;:&quot;seed&quot;}'><span>hi seed</span></div>
		""")

		let recorded = try #require(manifest)
		#expect(recorded.styles.isEmpty)
		#expect(recorded.islands == [IslandDescriptor(name: "surface-bare")])
	}

	// MARK: - 3. the typed ref

	@Test("a typed target mints the id the string door carries")
	func typedTargetMintsTheStringID() {
		let target = SurfaceRegion.panel
		let typed = ElementRef.target(target)

		// the two doors describe one element
		#expect(typed == ElementRef.stable(target.idToken))

		// the typed attribute door ships that same id on the element
		#expect(Div { Text("x") }.attributes([.id(target)]).markup.html == "<div id=\"\(target.idToken)\">x</div>")

		// and every frame the ref builds addresses it
		#expect(typed.remove() == FragmentUpdate(id: target.idToken, html: ""))
		#expect(typed.remove().id == ElementRef.stable(target.idToken).remove().id)
	}

	// MARK: - 4. the typed patch

	@Test("a typed patch through a ref produces the frame the string path produces")
	func refPatchMatchesTheStringFrame() {
		let ref = ElementRef.target(SurfaceRegion.panel)
		let content = ViewNode.element(tag: .p, attributes: [], children: .text("body"))

		// a patch declared for another element is aimed at the ref: a ref only
		// ever addresses the element it was minted for
		let elsewhere = FragmentPatch.replace(AnchorTarget("elsewhere")) { content }
		#expect(elsewhere.targetToken == "elsewhere")

		let frame = ref.patch(elsewhere)
		#expect(frame.id == SurfaceRegion.panel.idToken)
		#expect(frame.op == nil)
		#expect(frame == ref.replace(with: content.markup.html))
		#expect(frame == FragmentUpdate(id: SurfaceRegion.panel.idToken, html: "<p>body</p>"))

		// the ref's own builder declares the same patch, so the two spellings agree
		let own = ref.replace { content }
		#expect(own.targetToken == SurfaceRegion.panel.idToken)
		#expect(ref.patch(own) == frame)
	}

	// MARK: - 5. the converted class literals

	@Test("every converted class literal emits the bytes the literal emitted")
	func convertedClassLiteralsKeepTheirBytes() {
		// the three role tokens are the sheet's own spelling, so a token door and
		// a literal door cannot disagree
		#expect(ControlClass.toggle.cssClass == "toggle")
		#expect(ControlClass.checkbox.cssClass == "checkbox")
		#expect(ControlClass.select.cssClass == "select")

		// one pass, in this order, so the minted component ids are the literals
		// below; each render is the whole control, not a substring
		let context = RenderContext(router: EventRouter(), session: RenderSessionID("typed-surface"))
		func render(_ view: some View) -> String {
			RenderContext.$current.withValue(context) { view.markup.html }
		}

		#expect(render(Toggle("Sync", isOn: .constant(true))) == """
		<label class="checkbox"><input type="checkbox" checked class="checkbox__input" \
		data-component-id="\(ComponentID(IDToken(rawHash: 0)).value)" data-event="change"><span class="checkbox__box"></span>\
		<span>Sync</span></label>
		""")

		#expect(render(Toggle("Sync", isOn: .constant(true)).toggleStyle(.switch)) == """
		<label class="toggle"><input type="checkbox" class="toggle__input" checked \
		data-component-id="\(ComponentID(IDToken(rawHash: 1)).value)" data-event="change"><span class="toggle__track">\
		<span class="toggle__thumb"></span></span><span class="toggle__label">Sync</span></label>
		""")

		let picker = render(Picker("Pick", selection: Binding<String>.constant("a")) {
			PickerOption("A", value: "a")
			PickerOption("B", value: "b")
		})
		#expect(picker == """
		<label class="field"><span class="field__label">Pick</span>\
		<select class="select" data-component-id="\(ComponentID(IDToken(rawHash: 2)).value)" data-event="change">\
		<option value="a" selected>A</option><option value="b">B</option></select></label>
		""")

		#expect(render(Divider()) == "<hr class=\"divider\" role=\"separator\">")

		#expect(render(TextField("name", text: .constant("x"))) == """
		<input type="text" placeholder="name" value="x" class="input" \
		data-component-id="\(ComponentID(IDToken(rawHash: 3)).value)" data-event="input">
		""")

		#expect(render(SecureField("pw", text: .constant("s"))) == """
		<input type="password" placeholder="pw" value="s" class="input" \
		data-component-id="\(ComponentID(IDToken(rawHash: 4)).value)" data-event="input">
		""")

		#expect(render(Slider(value: .constant(3), in: 0 ... 10)) == """
		<input type="range" min="0" max="10" step="1" value="3" \
		data-component-id="\(ComponentID(IDToken(rawHash: 5)).value)" data-event="input">
		""")
	}

	@Test("the closed wire pair is one typed entry emitting the string's two attributes")
	func closedWirePairMatchesTheStringBytes() {
		// the routing pair is one `.wire` entry, not two `.custom` strings
		let bag = wiredControlAttributeList(id: "row-3", event: .click, outcome: { _ in .fragments([]) })
		#expect(bag == [.wire(Wire(ComponentID(seed: "row-3"), on: .click))])

		// and the element it settles on spells exactly the two attributes
		#expect(Element(.div, bag) {}.markup.html == "<div data-component-id=\"\(ComponentID(seed: "row-3").value)\" data-event=\"click\"></div>")

		// a declared-routing upload zone carries the same pair, in the same place
		let zone = UploadZone(
			destination: .attachments,
			route: "/upload",
			declaredRouting: (component: "c7", event: .click)
		) {
			Text("drop")
		}
		#expect(zone.markup.html == """
		<div role="button" tabindex="0" data-upload-into="attachments" \
		data-upload-to="/upload" data-component-id="\(ComponentID(seed: "c7").value)" data-event="click">\
		drop<input type="file" hidden></div>
		""")
	}
}
