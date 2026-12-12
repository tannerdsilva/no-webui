import Foundation
import WebUI
import WebUIDesignSystem
import WebUIServer

// MARK: - the page's own vocabulary

/// the sign-in form's one field: the input's `name` and the handler's decode
/// read the same declaration, so the control and the parse cannot drift.
private let loginNameField = FormField<String>("name")

/// the upload form's one field: the file picker the page renders and the
/// multipart part the handler reads name one declaration, so the control that
/// posts the file and the parse that receives it cannot drift.
private let uploadFileField = FormField<UploadedFile>("file")

/// every dom region the dashboard renders, one declaration per element a
/// patch addresses.
///
/// the id an element ships is its minted token (`i-<8 base36>`); the readable
/// name the acceptance gate selects by is the matching ``DemoHook``. both halves
/// come from a declaration, so neither can drift onto a spelling a handler
/// invents.
@IDScope
enum DemoRegion {
	/// the live counter's readout.
	case dashCount
	/// the counter's decrement button.
	case btnDec
	/// the counter's increment button.
	case btnInc
	/// the counter's reset button.
	case btnReset
	/// the bound toggle's readout.
	case notifyState
	/// the sse log box.
	case sseLog
	/// the sign-in proof.
	case signinStatus
	/// the sign-in form's submit button.
	case loginSubmit
	/// the upload form's submit button.
	case uploadSubmit
	/// the upload proof.
	case uploadStatus
}

/// the readable `data-testid` names the acceptance gate addresses.
///
/// these are the exact legacy id spellings the page shipped, now carried by
/// `data-testid` beside each element's opaque id, so a selector stays readable
/// while the id stays minted.
enum DemoHook: String, TestHook {
	/// the counter's value span.
	case dashCount = "dash-count"
	/// the increment button.
	case btnInc = "btn-inc"
	/// the decrement button.
	case btnDec = "btn-dec"
	/// the reset button.
	case btnReset = "btn-reset"
	/// the sign-in name input.
	case loginName = "login-name"
	/// the sign-in submit button.
	case loginSubmit = "login-submit"
	/// the upload file picker.
	case uploadFile = "upload-file"
	/// the upload submit button.
	case uploadSubmit = "upload-submit"
	/// the sse log box.
	case sseLog = "sse-log"
	/// the sign-in proof.
	case signinStatus = "signin-status"
	/// the upload proof.
	case uploadStatus = "upload-status"
	/// the bound toggle's readout.
	case notifyState = "notify-state"
}

/// the declarations of one style.
///
/// `StyleDecl.raw` answers `nil` for a value that would end the declaration or
/// escape the style element; every value below is a literal in this file, so a
/// drop is a mistake here rather than a caller's input — and a dropped
/// declaration shows in the page instead of being rewritten.
private func decls(_ entries: StyleDecl?...) -> [StyleDecl] {
	entries.compactMap { $0 }
}

/// one `class` attribute from control tokens, in emit order.
///
/// a `ClassName` names one token by construction and a control carries several
/// (`button button--secondary button--sm`); this joins the declared tokens with
/// the space the element merge uses, so no call site spells a class list by hand.
private func controlClasses(_ tokens: ControlClass...) -> ClassName {
	ClassName(tokens.map(\.rawValue).joined(separator: " "))
}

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
		parsed = loginNameField.decode(values) ?? ""
	}
	let name = parsed.isEmpty ? "anonymous" : parsed
	model.commit { $0.signIn = name }
	return HTTPResponse(body: .redirect(to: "/"))
}

/// the upload POST: parse the multipart body, persist the file, and answer the
/// same 303 — the dashboard reports what was stored.
func handleUpload(request: HTTPRequest, model: Store<DemoModel>) async -> HTTPResponse {
	if case .multipart(let form) = request.body {
		if let file = form[uploadFileField] {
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
			model.commit { $0.uploadError = "no file part under the name \"\(uploadFileField.wireName)\"" }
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
/// every element whose bytes move carries a region id — a minted ``DemoRegion``
/// token — so a counter click ships that span and not the document.
struct DashboardPage: SceneStatefulPage {
	typealias State = DemoModel

	func initialState() -> DemoModel { DemoModel() }

	/// the document the rendered body is wrapped in. the node the render loop
	/// produced travels in whole, so the document's own walk harvests the page's
	/// style catalog into one `@layer host` block. the runtime config (this
	/// render's token, the build's stamp) travels verbatim, so a page's socket
	/// binds back to the session that rendered it.
	static func document(_ body: ViewNode, _ runtime: RuntimeConfig) -> any BufferRendering {
		WebUIDocument(
			body: body,
			title: "Wave 3 · acceptance demo",
			includeRuntime: true,
			runtimeConfig: runtime
		)
	}

	func body(_ state: Binding<DemoModel>) -> some View {
		Div {
			Header {
				Heading("Wave 3 · acceptance demo", level: .h1)
				Paragraph("one server, four routes — click, submit a form, upload a file, receive an SSE stream.")
					.styled(DemoPageStyles.headerText)
			}
			.styled(DemoPageStyles.header)
			WebUICard(elevation: .flat) {
				Heading("The routes", level: .h3)
				Div {
					Span { Text("GET  /") }.styled(DemoPageStyles.routeLabel)
					Span { Text("the dashboard you are reading") }
					Span { Text("POST /login") }.styled(DemoPageStyles.routeLabel)
					Span { Text("a real form POST, parsed via FormValues, answered with a 303 redirect") }
					Span { Text("POST /upload") }.styled(DemoPageStyles.routeLabel)
					Span { Text("multipart upload, persisted to the temp dir, answered with a byte + sha-256 proof") }
					Span { Text("GET  /events") }.styled(DemoPageStyles.routeLabel)
					Span { Text("a server-sent-event feed of three events") }
				}
				.styled(DemoPageStyles.routes)
			}
			Div {
				WebUICard(elevation: .elevated) {
					Heading("Live counter", level: .h3)
					Paragraph("a click mutates the page's state; the server re-renders and ships only what moved.")
					Div {
						Button("−", id: DemoRegion.btnDec, class: controlClasses(.button, .buttonSecondary, .buttonSmall), action: {
							state.count.wrappedValue -= 1
						})
						.testHook(DemoHook.btnDec)
						Span(id: DemoRegion.dashCount) { Text("count: \(state.count.wrappedValue)") }
							.styled(DemoPageStyles.count)
							.role(.status)
							.testHook(DemoHook.dashCount)
						Button("+", id: DemoRegion.btnInc, class: controlClasses(.button, .buttonPrimary, .buttonSmall), action: {
							state.count.wrappedValue += 1
						})
						.testHook(DemoHook.btnInc)
						Button("reset", id: DemoRegion.btnReset, class: controlClasses(.button, .buttonGhost, .buttonSmall), action: {
							state.count.wrappedValue = 0
						})
						.testHook(DemoHook.btnReset)
					}
					.styled(DemoPageStyles.actions)
				}
				WebUICard(elevation: .elevated) {
					Heading("Sign in", level: .h3)
					Paragraph("a native urlencoded POST — no script intercepts the submit; the server parses it and redirects back here.")
					Form(to: LoginPath()) {
						LabeledField("Username", field: loginNameField) {
							Input(loginNameField, placeholder: "ada lovelace", required: true)
								.testHook(DemoHook.loginName)
						}
						Div {
							Button("Sign in", id: DemoRegion.loginSubmit, class: controlClasses(.button, .buttonPrimary, .buttonSmall), type: .submit)
								.testHook(DemoHook.loginSubmit)
						}
						.styled(DemoPageStyles.actions)
					}
				}
				WebUICard(elevation: .elevated) {
					Heading("Upload a file", level: .h3)
					Paragraph("the file is persisted to the temp dir; the dashboard reports the exact bytes and their sha-256.")
					Form(to: UploadPath(), encoding: .multipart) {
						Input(uploadFileField, accept: [.octetStream, .plainText])
							.testHook(DemoHook.uploadFile)
						Div {
							Button("Upload", id: DemoRegion.uploadSubmit, class: controlClasses(.button, .buttonPrimary, .buttonSmall), type: .submit)
								.testHook(DemoHook.uploadSubmit)
						}
						.styled(DemoPageStyles.actions)
					}
				}
				WebUICard(elevation: .elevated) {
					Heading("Server-sent events", level: .h3)
					Paragraph("open /events against this page's origin and the feed delivers three events before closing.")
					Element(.pre, [.styled(DemoPageStyles.log)]) {
						Span(id: DemoRegion.sseLog) { Text("waiting for /events…") }
							.testHook(DemoHook.sseLog)
					}
				}
			}
			.styled(DemoPageStyles.grid)
			WebUICard(elevation: .elevated) {
				Heading("Bound state", level: .h3)
				Paragraph("two controls wired through the page's binding: typing or toggling re-renders the page it is on.")
				Div {
					TextField("your name", text: state.greeting)
					Toggle("notify me", isOn: state.notify)
					Span(id: DemoRegion.notifyState) { Text(state.notify.wrappedValue ? "notify: on" : "notify: off") }
						.testHook(DemoHook.notifyState)
				}
				.styled(DemoPageStyles.form)
			}
			WebUICard(elevation: .outlined) {
				Heading("What the server has done", level: .h3)
				Div {
					Div {
						Text("sign-in: ")
						signInStatus(state.signIn.wrappedValue)
					}
					Div {
						Text("upload: ")
						uploadStatus(state.upload.wrappedValue, state.uploadError.wrappedValue)
					}
				}
				.styled(DemoPageStyles.form)
			}
			Footer {
				Paragraph("served by Sources/WebUIExample — the wave-3 acceptance surface (W3.7).")
			}
		}
		.region(WebUIServer.pageRegion)
		.styled(DemoPageStyles.page)
		.styleScope(DemoPageStyles.self)
	}

	/// the rendered sign-in proof: the last name the /login POST parsed.
	@ElementBuilder
	private func signInStatus(_ name: String?) -> ViewNode {
		Span(id: DemoRegion.signinStatus) {
			if let name {
				Text("signed in as ")
				Element(.strong) { Text(name) }
			} else {
				Text("not signed in yet — submit the form above")
			}
		}
		.testHook(DemoHook.signinStatus)
	}

	/// the rendered upload proof: byte count, sha-256 digest, and the persisted
	/// path, each drawn from the real receipt the /upload POST produced.
	@ElementBuilder
	private func uploadStatus(_ receipt: DemoModel.UploadReceipt?, _ error: String?) -> ViewNode {
		Span(id: DemoRegion.uploadStatus) {
			if let receipt {
				Text("stored \(receipt.filename) — \(receipt.bytes) bytes · sha-256 \(receipt.digest) · \(receipt.path)")
			} else if let error {
				Text("error: \(error)")
			} else {
				Text("no upload yet — choose a file above")
			}
		}
		.testHook(DemoHook.uploadStatus)
	}
}

// MARK: - the page's style catalog

/// the dashboard's own style vocabulary.
///
/// the shipped sheet declares none of the demo's classes, so the page scopes
/// them as `Style` values: each one is applied with ``View/styled(_:)``, so the
/// class token on the element and the rule in the document's `@layer host`
/// block arrive together. the declarations are the ones the page-scoped css
/// string carried, in the order it carried them.
enum DemoPageStyles: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] { [page, header, headerText, grid, form, actions, routes, routeLabel, count, log] }

	/// the page frame: one centred column, bounded and spaced by tokens.
	static let page = Style(decls(
		.maxWidth(.px(1000)),
		.raw(.margin, "0 auto"),
		.padding(.eight),
		.display(.flex),
		.raw(.flexDirection, "column"),
		.raw(.gap, "var(--space-5)")
	))

	/// the banner under the page title.
	static let header = Style(decls(
		.raw(.custom("padding-bottom"), "var(--space-2)"),
		.raw(.custom("border-bottom"), "1px solid var(--color-border-subtle, #e5e7eb)")
	))

	/// the banner's caption — the rule the sheet leaves to the page.
	static let headerText = Style(decls(
		.color(.textMuted),
		.margin(.zero)
	))

	/// the card grid.
	static let grid = Style(decls(
		.display(.grid),
		.raw(.gridTemplateColumns, "repeat(auto-fit, minmax(280px, 1fr))"),
		.raw(.gap, "var(--space-4)")
	))

	/// a column of bound controls.
	static let form = Style(decls(
		.display(.flex),
		.raw(.flexDirection, "column"),
		.raw(.gap, "var(--space-3)")
	))

	/// a row of controls.
	static let actions = Style(decls(
		.display(.flex),
		.alignItems(.center),
		.raw(.gap, "var(--space-2)")
	))

	/// the route table: method column, description column.
	static let routes = Style(decls(
		.display(.grid),
		.raw(.gridTemplateColumns, "auto 1fr"),
		.raw(.gap, "var(--space-2) var(--space-4)"),
		.fontSize(.px(14))
	))

	/// a method name in the route table.
	static let routeLabel = Style(decls(
		.raw(.fontFamily, "ui-monospace, SFMono-Regular, Menlo, monospace")
	))

	/// the live count: digits that do not shimmy as they change.
	static let count = Style(decls(
		.raw(.custom("font-variant-numeric"), "tabular-nums"),
		.raw(.fontWeight, "600")
	))

	/// the sse log box.
	static let log = Style(decls(
		.margin(.zero),
		.padding(.three),
		.raw(.custom("background"), "var(--color-surface-muted, #f3f4f6)"),
		.cornerRadius(.px(8)),
		.raw(.fontFamily, "ui-monospace, SFMono-Regular, Menlo, monospace"),
		.fontSize(.px(13)),
		.minHeight(.em(4)),
		.raw(.custom("white-space"), "pre-wrap"),
		.raw(.custom("word-break"), "break-all")
	))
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
