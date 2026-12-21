import Testing
import WebUI
import WebUIDesignSystem

// composition parity: the styled drop zone still composes over the headless
// `UploadZone`, and these are the exact bytes it shipped BEFORE the
// composition landed. every expectation is a whole document, so a reordered
// attribute, a stray class or an extra wrapper is a failure rather than a
// detail.
//
// `WebUIDropZone` is the one styled overlay in this family that 12.0 keeps, so
// its pin is the one parity case that survives here. the modal, drawer, menu,
// popover and toggle pins retired with their deprecated twins: they asserted
// pre-composition bytes of a type Wave 4 deletes, and no canonical door
// reproduces those documents (core `Menu` rows carry `type="button"`, and
// `Dialog`/`Drawer`/`Popover`/`Toggle` emit their own shapes).

@Suite("overlay composition parity")
struct OverlayCompositionParityTests {

	@Test("WebUIDropZone composes over UploadZone with unchanged bytes")
	func dropzone() {

		#expect(WebUIDropZone("Drop files").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.bare bytes moved")
		#expect(WebUIDropZone("Drop files", hint: "or click", hover: true).markup.html == "<div class=\"dropzone dropzone--hover\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><div class=\"file-drop__hint\">or click</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.hint.hover bytes moved")
		#expect(WebUIDropZone("Drop files", id: "dz").markup.html == "<div class=\"dropzone\" id=\"dz\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\" data-component-id=\"\(ComponentID(seed: "dz").value)\" data-event=\"upload-complete\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.id bytes moved")
		#expect(WebUIDropZone("Drop files", nameTemplate: UploadNameTemplate(template: "{name}-{date}")).markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-name-template=\"{name}-{date}\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.template bytes moved")
		#expect(WebUIDropZone("Drop files", destination: .folder(path: "a/b")).markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"a/b\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">Drop files</div><input type=\"file\" style=\"display:none\"></div>", "dropzone.folder bytes moved")
		#expect(WebUIDropZone("<d>", hint: "&\"").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">&lt;d&gt;</div><div class=\"file-drop__hint\">&amp;&quot;</div><input type=\"file\" style=\"display:none\"></div>", "h.dropzone bytes moved")
		#expect(WebUIDropZone("d", route: "/u\"p").markup.html == "<div class=\"dropzone\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/u&quot;p\"><div class=\"file-drop__icon\" aria-hidden=\"true\">⇪</div><div class=\"file-drop__title\">d</div><input type=\"file\" style=\"display:none\"></div>", "h.dropzone.route bytes moved")
	}

	@Test("WebUIDropZone.inputAttributes defaults to the hidden-input bytes and passes a caller's bag through verbatim")
	func dropzoneInputAttributes() {
		// the default bag is the exact bytes the zone shipped before the parameter existed
		let plain = WebUIDropZone("Drop files").markup.html
		#expect(plain.contains("<input type=\"file\" style=\"display:none\">"), "got: \(plain)")
		// an empty bag passes through verbatim: UploadZone's own `hidden` default is not substituted
		let bare = WebUIDropZone("Drop files", inputAttributes: []).markup.html
		#expect(bare.contains("<input type=\"file\"></div>"), "got: \(bare)")
		#expect(!bare.contains("style="), "got: \(bare)")
		#expect(!bare.contains(" hidden"), "got: \(bare)")
		// a caller's bag merges after the input's own type
		let classes = WebUIDropZone("Drop files", inputAttributes: [.class(ClassName("visually-hidden"))]).markup.html
		#expect(classes.contains("<input type=\"file\" class=\"visually-hidden\"></div>"), "got: \(classes)")
	}

}
