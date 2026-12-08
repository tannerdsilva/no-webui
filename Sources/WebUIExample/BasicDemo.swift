import Foundation
import WebUI
import WebUIDesignSystem
import WebUIServer

// MARK: - the acceptance demo, as a WebApp
//
// one `WebApp` value is the whole server: the route table is `body`, the client
// config every page carries is folded in by `main()`, and the process's state is
// one `Store` the POST handlers and the dashboard share. the routes, field
// names, control ids and response contracts are the ones `designer/acceptance-demo.mjs`
// drives — that gate is the contract, so it does not move here:
//
//   GET  /        the dashboard (a stateful page: counter, sign-in, upload, sse)
//   POST /login   a native urlencoded form → 303 back to /
//   POST /upload  a multipart upload, persisted + proven by bytes and sha-256
//   GET  /events  three server-sent events, then a clean close
//
// what this file no longer has: a hand-rolled `Mutex` state class, four
// `Raw(UnsafeMarkup.trusted(…))` fragment builders, a manual `ServiceGroup` and
// a hand-threaded `renderToken`. the state is a `Store`, the markup is views,
// and the token/stamp/capabilities are the app's, not each route's.

// MARK: - the model

/// everything the demo remembers, as one value: the counter, the two bound
/// controls' state, and the proof each POST left behind.
struct DemoModel: Sendable {
	/// one persisted upload's receipt, rendered on the dashboard as proof.
	struct UploadReceipt: Sendable {
		let filename: String
		let bytes: Int
		let digest: String
		let path: String
	}

	var count = 0
	/// the `TextField`'s two-way state — dogfoods `@Binding` on a String field.
	var greeting = ""
	/// the `Toggle`'s two-way state.
	var notify = false
	var signIn: String?
	var upload: UploadReceipt?
	var uploadError: String?
}

// MARK: - routes
//
// one type per destination: the pattern is spelled once, and the href a value
// emits is derived from the same pattern (`StaticRoutePath`).

struct DashboardPath: StaticRoutePath { static let pattern: PathPattern = "/" }
struct LoginPath: StaticRoutePath { static let pattern: PathPattern = "/login" }
struct UploadPath: StaticRoutePath { static let pattern: PathPattern = "/upload" }
struct EventsPath: StaticRoutePath { static let pattern: PathPattern = "/events" }

/// the W5.4 theming routes: the same body under three themes. the default route
/// is the control — a host that never themes.
struct ThemeDefaultPath: StaticRoutePath { static let pattern: PathPattern = "/theme-default" }
struct ThemeLightPath: StaticRoutePath { static let pattern: PathPattern = "/theme-light" }
struct ThemeDarkPath: StaticRoutePath { static let pattern: PathPattern = "/theme-dark" }

// MARK: - upload persistence

/// persist one uploaded file under the system temp dir and return the receipt
/// that proves it: the exact byte count, the sha-256 of those bytes, and the
/// on-disk path.
func persistUpload(_ file: MultipartPart) throws -> DemoModel.UploadReceipt {
	let dir = FileManager.default.temporaryDirectory
		.appendingPathComponent("webui-acceptance-demo", isDirectory: true)
	try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
	let filename = sanitizedFilename(file.filename)
	let url = dir.appendingPathComponent(filename, isDirectory: false)
	try Data(file.bytes).write(to: url, options: .atomic)
	return DemoModel.UploadReceipt(
		filename: filename,
		bytes: file.bytes.count,
		digest: SHA256.hex(file.bytes),
		path: url.path
	)
}

/// the client controls the filename; keep only path-safe characters so a
/// traversal or absolute path can never escape the demo's temp dir.
func sanitizedFilename(_ raw: String) -> String {
	let safe = raw.map { ch -> Character in
		if ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-" { return ch }
		return "_"
	}
	let trimmed = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "."))
	return trimmed.isEmpty ? "upload.bin" : trimmed
}

// MARK: - the sse producer

/// three events, spaced so a client observes three distinct sse dispatch: two
/// `tick`s and a final `done`. the stream finishes itself after the third, so
/// the connection closes cleanly and the browser's EventSource ends.
func tickStream() -> AsyncStream<SSEEvent> {
	AsyncStream { continuation in
		let task = Task {
			let payloads = ["tick-1", "tick-2", "done-3"]
			for (index, data) in payloads.enumerated() {
				try? await Task.sleep(for: .milliseconds(150))
				continuation.yield(SSEEvent(
					event: index == payloads.count - 1 ? "done" : "tick",
					data: data
				))
			}
			continuation.finish()
		}
		continuation.onTermination = { _ in task.cancel() }
	}
}

// MARK: - route handlers

/// the sign-in POST: parse the urlencoded body, commit the name, and answer a
/// 303 so the browser re-GETs `/` and the dashboard renders the proof.
func handleLogin(request: HTTPRequest, model: Store<DemoModel>) async -> HTTPResponse {
	var parsed = ""
	if case .form(let values) = request.body {
		parsed = values.string("name") ?? ""
	}
	let name = parsed.isEmpty ? "anonymous" : parsed
	model.commit { $0.signIn = name }
	return HTTPResponse(body: .redirect(to: "/"))
}

/// the upload POST: parse the multipart body, persist the file, and answer the
/// same 303 — the dashboard reports what was stored.
func handleUpload(request: HTTPRequest, model: Store<DemoModel>) async -> HTTPResponse {
	if case .multipart(let form) = request.body {
		if let file = form.file("file") {
			do {
				let receipt = try persistUpload(file)
				model.commit {
					$0.upload = receipt
					$0.uploadError = nil
				}
			} catch {
				model.commit { $0.uploadError = "persist failed: \(error)" }
			}
		} else {
			model.commit { $0.uploadError = "no file part under the name \"file\"" }
		}
	} else {
		let contentType = request.headers.first(name: "Content-Type") ?? "?"
		model.commit { $0.uploadError = "expected multipart/form-data, got \(contentType)" }
	}
	return HTTPResponse(body: .redirect(to: "/"))
}

// MARK: - the dashboard page

/// the dashboard: a `StatefulPage` whose body renders from a `Binding` to the
/// app's model, so a control mutates the store and the server re-renders.
///
/// every element whose bytes move carries a region id (`data-component-id`), so
/// a counter click ships that span and not the document.
struct DashboardPage: SceneStatefulPage {
	typealias State = DemoModel

	func initialState() -> DemoModel { DemoModel() }

	/// the document the rendered body is wrapped in. the runtime config (this
	/// render's token, the build's stamp) travels verbatim, so a page's socket
	/// binds back to the session that rendered it.
	static func document(_ body: String, _ runtime: RuntimeConfig) -> String {
		WebUIDocument(
			title: "Wave 3 · acceptance demo",
			body: .trusted(body),
			includeRuntime: true,
			runtimeConfig: runtime,
			rawStyles: demoStyles
		).markup.html
	}

	func body(_ state: Binding<DemoModel>) -> some View {
		Div(id: WebUIServer.pageRegionID, class: "demo-app") {
			Header(class: "demo-app__header") {
				Heading("Wave 3 · acceptance demo", level: .h1)
				Paragraph("one server, four routes — click, submit a form, upload a file, receive an SSE stream.")
			}
			WebUICard(elevation: .flat) {
				Heading("The routes", level: .h3)
				Div(class: "demo-routes") {
					Span(class: "demo-routes__label") { Text("GET  /") }
					Span { Text("the dashboard you are reading") }
					Span(class: "demo-routes__label") { Text("POST /login") }
					Span { Text("a real form POST, parsed via FormValues, answered with a 303 redirect") }
					Span(class: "demo-routes__label") { Text("POST /upload") }
					Span { Text("multipart upload, persisted to the temp dir, answered with a byte + sha-256 proof") }
					Span(class: "demo-routes__label") { Text("GET  /events") }
					Span { Text("a server-sent-event feed of three events") }
				}
			}
			Div(class: "demo-grid") {
				WebUICard(elevation: .elevated) {
					Heading("Live counter", level: .h3)
					Paragraph("a click mutates the page's state; the server re-renders and ships only what moved.")
					Div(class: "demo-actions") {
						Button("−", id: "btn-dec", class: ClassName("button button--secondary button--sm"), action: {
							state.count.wrappedValue -= 1
						})
						Span(class: "demo-count") { Text("count: \(state.count.wrappedValue)") }
							.id("dash-count")
							.attribute("data-component-id", "dash-count")
							.attribute("role", "status")
						Button("+", id: "btn-inc", class: ClassName("button button--primary button--sm"), action: {
							state.count.wrappedValue += 1
						})
						Button("reset", id: "btn-reset", class: ClassName("button button--ghost button--sm"), action: {
							state.count.wrappedValue = 0
						})
					}
				}
				WebUICard(elevation: .elevated) {
					Heading("Sign in", level: .h3)
					Paragraph("a native urlencoded POST — no script intercepts the submit; the server parses it and redirects back here.")
					Form(action: "/login", method: .post) {
						Input(id: "login-name", name: "name", placeholder: "ada lovelace", type: .text)
						Div(class: "demo-actions") {
							Button("Sign in", id: "login-submit", class: ClassName("button button--primary button--sm"))
						}
					}
				}
				WebUICard(elevation: .elevated) {
					Heading("Upload a file", level: .h3)
					Paragraph("the file is persisted to the temp dir; the dashboard reports the exact bytes and their sha-256.")
					Form(action: "/upload", method: .post, enctype: "multipart/form-data") {
						Input(id: "upload-file", name: "file", type: .file, accept: "application/octet-stream,text/plain")
						Div(class: "demo-actions") {
							Button("Upload", id: "upload-submit", class: ClassName("button button--primary button--sm"))
						}
					}
				}
				WebUICard(elevation: .elevated) {
					Heading("Server-sent events", level: .h3)
					Paragraph("open /events against this page's origin and the feed delivers three events before closing.")
					Element(.pre, class: ClassName("demo-log")) {
						Span(id: "sse-log") { Text("waiting for /events…") }
					}
				}
			}
			WebUICard(elevation: .elevated) {
				Heading("Bound state", level: .h3)
				Paragraph("two controls wired through the page's binding: typing or toggling re-renders the page it is on.")
				Div(class: "demo-form") {
					TextField("your name", text: state.greeting)
					Toggle("notify me", isOn: state.notify)
					Span { Text(state.notify.wrappedValue ? "notify: on" : "notify: off") }
						.id("notify-state")
						.attribute("data-component-id", "notify-state")
				}
			}
			WebUICard(elevation: .outlined) {
				Heading("What the server has done", level: .h3)
				Div(class: "demo-form") {
					Div {
						Text("sign-in: ")
						signInStatus(state.signIn.wrappedValue)
					}
					Div {
						Text("upload: ")
						uploadStatus(state.upload.wrappedValue, state.uploadError.wrappedValue)
					}
				}
			}
			Footer {
				Paragraph("served by Sources/WebUIExample — the wave-3 acceptance surface (W3.7).")
			}
		}
	}

	/// the rendered sign-in proof: the last name the /login POST parsed.
	@ElementBuilder
	private func signInStatus(_ name: String?) -> ViewNode {
		Span(id: "signin-status") {
			if let name {
				Text("signed in as ")
				Element(.strong) { Text(name) }
			} else {
				Text("not signed in yet — submit the form above")
			}
		}
	}

	/// the rendered upload proof: byte count, sha-256 digest, and the persisted
	/// path, each drawn from the real receipt the /upload POST produced.
	@ElementBuilder
	private func uploadStatus(_ receipt: DemoModel.UploadReceipt?, _ error: String?) -> ViewNode {
		Span(id: "upload-status") {
			if let receipt {
				Text("stored \(receipt.filename) — \(receipt.bytes) bytes · sha-256 \(receipt.digest) · \(receipt.path)")
			} else if let error {
				Text("error: \(error)")
			} else {
				Text("no upload yet — choose a file above")
			}
		}
	}

	/// the page-scoped shell styles: the shared sheet leaves the demo's classes
	/// unstyled, so give them token-based defaults here.
	static let demoStyles: [String] = [
		".demo-app { max-width: 1000px; margin: 0 auto; padding: var(--space-8); display: flex; flex-direction: column; gap: var(--space-5); }",
		".demo-app__header { padding-bottom: var(--space-2); border-bottom: 1px solid var(--color-border-subtle, #e5e7eb); }",
		".demo-app__header p { color: var(--color-text-muted); margin: 0; }",
		".demo-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: var(--space-4); }",
		".demo-form { display: flex; flex-direction: column; gap: var(--space-3); }",
		".demo-actions { display: flex; align-items: center; gap: var(--space-2); }",
		".demo-routes { display: grid; grid-template-columns: auto 1fr; gap: var(--space-2) var(--space-4); font-size: 14px; }",
		".demo-routes__label { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }",
		".demo-count { font-variant-numeric: tabular-nums; font-weight: 600; }",
		".demo-log { margin: 0; padding: var(--space-3); background: var(--color-surface-muted, #f3f4f6); border-radius: 8px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13px; min-height: 4em; white-space: pre-wrap; word-break: break-all; }",
	]
}

// MARK: - the theming routes

/// the W5.4 demo page: one `WebPage` serving three theme routes, its mode read
/// off the path it was asked for.
struct ThemePage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		switch request.path {
		case "/theme-light": return ThemeDemo.document(mode: .light)
		case "/theme-dark": return ThemeDemo.document(mode: .dark)
		default: return ThemeDemo.document(mode: nil)
		}
	}
}

// MARK: - the app

/// the acceptance demo as one `WebApp`: four routes and the theming surface,
/// one shared model, one `ServiceGroup`.
struct BasicDemo: WebApp {
	/// the demo's state belongs to the process, not to a tab: the POST handlers
	/// write it and the dashboard renders it, so a page load does not reset the
	/// counter and a receipt survives the 303.
	let model = Store(DemoModel())
	let port: Int

	init() {
		self.init(port: selectorPort("--basic", default: 9090))
	}

	init(port: Int) {
		self.port = port
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	@WebSceneBuilder var body: [WebSceneItem] {
		WebSceneItem.stateful(
			DashboardPath.self,
			DashboardPage.self,
			store: model,
			document: DashboardPage.document
		)
		WebSceneItem.post(LoginPath.self) { request in
			await handleLogin(request: request, model: model)
		}
		WebSceneItem.post(UploadPath.self) { request in
			await handleUpload(request: request, model: model)
		}
		WebSceneItem.sse(EventsPath.self) { _ in tickStream() }
		WebSceneItem.page(ThemeDefaultPath.self, ThemePage.self)
		WebSceneItem.page(ThemeLightPath.self, ThemePage.self)
		WebSceneItem.page(ThemeDarkPath.self, ThemePage.self)
	}
}

// MARK: - the process door
//
// `Sources/WebUIExample/main.swift` is this module's top-level entry (it also
// dispatches `--auth`), so the app is launched through it rather than through
// `@main`: `WebUIExample.run(port:)` is that dispatcher's call and
// `BasicDemo.run()` — `WebApp`'s one launch body — is what it runs.

enum WebUIExample {
	static func run(port: Int) async throws {
		try await BasicDemo(port: port).run()
	}
}
