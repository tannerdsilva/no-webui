import Testing
import WebUI
import WebUIDesignSystem

// `WebUIDropZone(id:)` keeps its id when an outcome handler replaces the
// declared upload-complete pair: the id reaches `UploadZone` as both the root's
// `id=` and the component id the completion binding routes under. without a
// handler the zone still declares the `upload-complete` pair under the same id.

private let handler: OutcomeHandler = { _ in .fragments([]) }

@Suite("WebUIDropZone identity")
struct DropZoneIdentityTests {

	@Test("id with an onComplete handler keeps the id and wires the outcome under it")
	func idWithHandler() {
		let html = WebUIDropZone("Drop files", id: "dz", onComplete: handler).markup.html
		#expect(html.contains("id=\"dz\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "dz").value)\""), "got: \(html)")
		#expect(html.contains("data-event=\"upload-complete\""), "got: \(html)")
		#expect(html.contains("class=\"dropzone\" id=\"dz\" role=\"button\" tabindex=\"0\""), "got: \(html)")
	}

	@Test("id without a handler emits the declared upload-complete pair under the same id")
	func idWithoutHandler() {
		let html = WebUIDropZone("Drop files", id: "dz").markup.html
		#expect(html.contains("id=\"dz\""), "got: \(html)")
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "dz").value)\""), "got: \(html)")
		#expect(html.contains("data-event=\"upload-complete\""), "got: \(html)")
	}

	// MARK: - the default hidden input

	@Test("no id and no handler emits neither an id nor a routing pair")
	func bareZone() {
		let html = WebUIDropZone("Drop files").markup.html
		#expect(!html.contains(" id=\""), "got: \(html)")
		#expect(!html.contains("data-component-id"), "got: \(html)")
		#expect(!html.contains("data-event"), "got: \(html)")
		#expect(!html.contains("style="), "got: \(html)")
		#expect(html.contains("<input type=\"file\" hidden>"), "got: \(html)")
	}

	// MARK: - custom headers

	@Test("custom headers reach the engine as sorted data-upload-headers after data-upload-to")
	func headersForwarded() {
		let html = WebUIDropZone("Drop files", headers: ["X-B": "2", "X-A": "1"]).markup.html
		#expect(
			html.contains("data-upload-to=\"/upload\" data-upload-headers=\"{&quot;X-A&quot;:&quot;1&quot;,&quot;X-B&quot;:&quot;2&quot;}\""),
			"got: \(html)"
		)
	}

	@Test("a zone without headers emits no data-upload-headers")
	func noHeadersEmitNothing() {
		let html = WebUIDropZone("Drop files").markup.html
		#expect(!html.contains("data-upload-headers"), "got: \(html)")
	}
}
