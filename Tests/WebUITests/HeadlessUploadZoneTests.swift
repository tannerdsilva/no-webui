import Synchronization
import Testing
import WebUI

// `UploadZone` is the headless upload surface: the caller's content and the
// hidden file input the engine's picker looks up (`el.querySelector('input[type=file]')`),
// framed by one `div` that carries the destination, the route and an optional
// filename template. zero css opinion — the caller names the class (or none).
//
// `role="button"` and `tabindex="0"` are the zone's own statement that it is a
// control: the engine binds click *and* keydown (Enter/Space) on the zone root,
// so without a tabindex a keyboard reader could never reach it. the hidden
// `<input type="file" hidden>` is a plain html attribute, not a style — the
// zero-css rule holds.
//
// the emit order is fixed because a class-based zone reads it: `class`, `id`,
// `role`, `tabindex`, `data-upload-into`, `data-upload-name-template`,
// `data-upload-to`, `data-upload-headers` when present, and the arena appends
// the routing pair last.
//
// the decode side is the trap: the engine sends `bytes` as a *string*
// (`String(answer.bytes)`), so `EventData.int("bytes")` — which only reads a
// json number — would silently answer nil and every upload would report 0.
// the handler reads `event.string("bytes")` and parses it.

@Suite("headless upload zone")
struct HeadlessUploadZoneTests {

	// MARK: - rendered bytes

	@Test("the default zone is the bare div, the content and the hidden picker")
	func defaultBytes() {
		let html = UploadZone(destination: .attachments, route: "/upload") {
			Text("body")
		}.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\">body<input type=\"file\" hidden></div>",
			"the default bytes moved: \(html)"
		)
	}

	@Test("every option lands in the documented order")
	func allOptionsBytes() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(
				id: "u1",
				class: ClassName("z"),
				destination: .folder(path: "docs"),
				route: "/files",
				nameTemplate: UploadNameTemplate(template: "{name}-{seq}.{ext}"),
				onComplete: { _ in }
			) {
				Text("body")
			}.markup.html
		}
		#expect(router.handlerCount == 1, "the zone registered \(router.handlerCount) handlers")
		#expect(
			html == "<div class=\"z\" id=\"u1\" role=\"button\" tabindex=\"0\" data-upload-into=\"docs\" data-upload-name-template=\"{name}-{seq}.{ext}\" data-upload-to=\"/files\" data-component-id=\"\(ComponentID(seed: "u1").value)\" data-event=\"upload-complete\">body<input type=\"file\" hidden></div>",
			"the layered bytes moved: \(html)"
		)
	}

	// MARK: - destination

	@Test("a folder destination normalizes its dot-dot segments away")
	func folderDestinationNormalizes() {
		let html = UploadZone(destination: .folder(path: "a/../b"), route: "/upload") {
			Text("body")
		}.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"a/b\" data-upload-to=\"/upload\">body<input type=\"file\" hidden></div>",
			"the destination did not normalize: \(html)"
		)
	}

	@Test("the name template only ships when the caller passes one")
	func nameTemplateIsOptional() {
		let bare = UploadZone(destination: .attachments, route: "/upload") { Text("body") }.markup.html
		let templated = UploadZone(
			destination: .attachments,
			route: "/upload",
			nameTemplate: UploadNameTemplate(template: "{name}.{ext}")
		) { Text("body") }.markup.html
		#expect(!bare.contains("data-upload-name-template"), "a nil template shipped an attribute: \(bare)")
		#expect(templated.contains("data-upload-name-template=\"{name}.{ext}\""), "the template went missing: \(templated)")
	}

	// MARK: - zero css opinion

	@Test("the default emits no class attribute anywhere")
	func noDefaultClasses() {
		let html = UploadZone(destination: .attachments, route: "/upload") { Text("body") }.markup.html
		#expect(!html.contains("class="), "a class attribute shipped on the default: \(html)")
		#expect(!html.contains("style="), "a style attribute shipped on the default: \(html)")
	}

	// MARK: - the completion binding

	@Test("onComplete nil mints nothing and registers nothing")
	func nilHandlerIsSilent() {
		let router = EventRouter()
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload") {
				Text("body")
			}.markup.html
		}
		#expect(router.handlerCount == 0, "a static zone registered \(router.handlerCount) handlers")
		#expect(!html.contains("data-component-id"), "a static zone shipped a routing id: \(html)")
		#expect(
			html == "<div id=\"u1\" role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\">body<input type=\"file\" hidden></div>",
			"got: \(html)"
		)
	}

	@Test("the handler receives the engine's string bytes as an UploadedFile")
	func handlerReceivesUploadedFile() async {
		let router = EventRouter()
		let received = Mutex<[UploadedFile]>([])
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload", onComplete: { file in
				received.withLock { $0.append(file) }
			}) {
				Text("body")
			}.markup.html
		}
		#expect(html.contains("data-event=\"upload-complete\""), "the zone did not name the engine's event: \(html)")

		let outcome = await router.dispatch(
			EventData(
				component: ComponentID(seed: "u1"),
				event: .custom("upload-complete"),
				data: [
					"name": .string("note.txt"),
					"path": .string("attachments/note.txt"),
					"bytes": .string("13"),
				]
			)
		)
		#expect(
			received.withLock { $0 } == [UploadedFile(name: "note.txt", path: "attachments/note.txt", bytes: 13)],
			"the handler read \(received.withLock { $0 }) instead of the upload payload"
		)
		if case .refresh = outcome {
			// the documented answer: the handler moved state, the page ships it.
		} else {
			Issue.record("the upload-complete handler answered \(outcome) instead of .refresh")
		}
	}

	@Test("a frame with no path is not an upload and calls no handler")
	func missingPathCallsNoHandler() async {
		let router = EventRouter()
		let calls = Mutex<Int>(0)
		let html = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload", onComplete: { _ in
				calls.withLock { $0 += 1 }
			}) {
				Text("body")
			}.markup.html
		}
		#expect(html.contains("data-component-id=\"\(ComponentID(seed: "u1").value)\""), "the zone did not wire: \(html)")

		let outcome = await router.dispatch(
			EventData(
				component: ComponentID(seed: "u1"),
				event: .custom("upload-complete"),
				data: ["name": .string("note.txt"), "bytes": .string("13")]
			)
		)
		#expect(calls.withLock { $0 } == 0, "a malformed frame ran the handler")
		if case .fragments(let updates) = outcome {
			#expect(updates.isEmpty, "a malformed frame answered \(updates.count) fragment updates")
		} else {
			Issue.record("a malformed frame answered \(outcome) instead of .fragments([])")
		}
	}

	@Test("a frame with no bytes decodes zero instead of failing")
	func missingBytesDecodesZero() async {
		let router = EventRouter()
		let received = Mutex<[UploadedFile]>([])
		_ = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload", onComplete: { file in
				received.withLock { $0.append(file) }
			}) {
				Text("body")
			}.markup.html
		}

		_ = await router.dispatch(
			EventData(
				component: ComponentID(seed: "u1"),
				event: .custom("upload-complete"),
				data: ["name": .string("note.txt"), "path": .string("attachments/note.txt")]
			)
		)
		#expect(
			received.withLock { $0 } == [UploadedFile(name: "note.txt", path: "attachments/note.txt", bytes: 0)],
			"the missing byte count decoded as \(received.withLock { $0 })"
		)
	}

	@Test("the handler receives the receipt's sha256 when the engine echoes one")
	func handlerReceivesSha256() async {
		let router = EventRouter()
		let received = Mutex<[UploadedFile]>([])
		_ = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload", onComplete: { file in
				received.withLock { $0.append(file) }
			}) {
				Text("body")
			}.markup.html
		}
		let digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
		_ = await router.dispatch(
			EventData(
				component: ComponentID(seed: "u1"),
				event: .custom("upload-complete"),
				data: [
					"name": .string("note.txt"),
					"path": .string("attachments/note.txt"),
					"bytes": .string("13"),
					"sha256": .string(digest),
				]
			)
		)
		#expect(
			received.withLock { $0 } == [UploadedFile(name: "note.txt", path: "attachments/note.txt", bytes: 13, sha256: digest)],
			"the handler read \(received.withLock { $0 }) instead of the receipt digest"
		)
	}

	@Test("an empty or missing sha256 decodes nil")
	func missingSha256DecodesNil() async {
		let router = EventRouter()
		let received = Mutex<[UploadedFile]>([])
		_ = RenderContext.$current.withValue(RenderContext(router: router)) {
			UploadZone(id: "u1", destination: .attachments, route: "/upload", onComplete: { file in
				received.withLock { $0.append(file) }
			}) {
				Text("body")
			}.markup.html
		}
		let payloads: [[String: JSONValue]] = [
			["name": .string("a.txt"), "path": .string("attachments/a.txt"), "bytes": .string("1"), "sha256": .string("")],
			["name": .string("b.txt"), "path": .string("attachments/b.txt"), "bytes": .string("1")],
		]
		for payload in payloads {
			_ = await router.dispatch(
				EventData(
					component: ComponentID(seed: "u1"),
					event: .custom("upload-complete"),
					data: payload
				)
			)
		}
		let files = received.withLock { $0 }
		#expect(files.count == 2)
		#expect(files.allSatisfy { $0.sha256 == nil }, "got \(files)")
		#expect(UploadedFile(name: "a", path: "p", bytes: 1).sha256 == nil)
	}

	// MARK: - escaping

	@Test("a hostile route escapes inside data-upload-to")
	func hostileRouteEscapes() {
		let html = UploadZone(
			destination: .attachments,
			route: "\"><script>alert(1)</script>"
		) {
			Text("body")
		}.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;\">body<input type=\"file\" hidden></div>",
			"the route did not escape: \(html)"
		)
		#expect(!html.contains("<script>"), "raw markup escaped the route: \(html)")
	}

	@Test("a hostile destination path escapes inside data-upload-into")
	func hostileDestinationEscapes() {
		let html = UploadZone(
			destination: .folder(path: "docs\" onload=\"x"),
			route: "/upload"
		) {
			Text("body")
		}.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"docs&quot; onload=&quot;x\" data-upload-to=\"/upload\">body<input type=\"file\" hidden></div>",
			"the destination did not escape: \(html)"
		)
	}

	// MARK: - custom headers

	@Test("custom headers emit sorted as one data-upload-headers object after data-upload-to")
	func headersEmitSorted() {
		let html = UploadZone(
			destination: .attachments,
			route: "/upload",
			headers: ["X-B": "two", "X-A": "one"]
		) {
			Text("body")
		}.markup.html
		#expect(
			html == "<div role=\"button\" tabindex=\"0\" data-upload-into=\"attachments\" data-upload-to=\"/upload\" data-upload-headers=\"{&quot;X-A&quot;:&quot;one&quot;,&quot;X-B&quot;:&quot;two&quot;}\">body<input type=\"file\" hidden></div>",
			"the headers did not emit: \(html)"
		)
	}

	@Test("headers precede the routing pair")
	func headersPrecedeRouting() {
		let html = UploadZone(
			id: "u1",
			destination: .attachments,
			route: "/upload",
			declaredRouting: (component: "u1", event: .custom("upload-complete")),
			headers: ["X-A": "1"]
		) {
			Text("body")
		}.markup.html
		#expect(
			html.contains("data-upload-to=\"/upload\" data-upload-headers=\"{&quot;X-A&quot;:&quot;1&quot;}\" data-component-id=\""),
			"the routing pair moved: \(html)"
		)
	}

	@Test("an empty header bag emits no data-upload-headers")
	func emptyHeadersEmitNothing() {
		let html = UploadZone(destination: .attachments, route: "/upload") {
			Text("body")
		}.markup.html
		#expect(!html.contains("data-upload-headers"), "got: \(html)")
	}

	@Test("a hostile header value escapes inside data-upload-headers")
	func hostileHeadersEscape() {
		let html = UploadZone(
			destination: .attachments,
			route: "/upload",
			headers: ["X-A": "a\"b&c<d"]
		) {
			Text("body")
		}.markup.html
		#expect(
			html.contains("data-upload-headers=\"{&quot;X-A&quot;:&quot;a\\&quot;b&amp;c&lt;d&quot;}\""),
			"the header value did not escape: \(html)"
		)
		#expect(!html.contains("<script>"), "got: \(html)")
	}
}
