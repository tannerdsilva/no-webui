// the headless upload zone.
//
// `UploadZone` is a `div` the caller fills, plus the hidden file input the
// engine's picker looks up (`el.querySelector('input[type=file]')`). zero css
// opinion — the caller names the class (or none) and styles the shape the
// structure already describes; `hidden` on the input is an html attribute,
// not a style, so the rule holds.
//
// `role="button"` and `tabindex="0"` are deliberate: the engine binds click
// *and* keydown (Enter/Space) on the zone root, so a zone without a tabindex
// is unreachable for a keyboard reader. the input ships after the content so
// the children the caller wrote keep their order.
//
// the emit order is fixed because a class-based zone reads it: `class`, `id`,
// `role`, `tabindex`, `data-upload-into`, `data-upload-name-template` when
// present, `data-upload-to`, `data-upload-headers` when present, then the
// routing pair last.
//
// two opt-in slots default to this file's own bytes: `inputAttributes` is the
// hidden input's bag (the default is `hidden`; a zone whose bytes predate the
// attribute passes `style="display:none"` instead), and `declaredRouting` ships
// the `data-component-id`/`data-event` pair for a zone that declares an event
// without handling it — a component id that is NOT the element's `id`.
//
// the typed doors take the zone's identity as one symbol — a `DOMTarget` or a
// declaration-site `ElementID` — and settle both ids from it: the `id=` the root
// renders and the component id the completion binding routes under. the string
// door keeps the pair it always built (the caller's string for both).
//
// the event is `.custom("upload-complete")` because that is the name the
// engine dispatches, and `bytes` is read as a *string*: the engine sends
// `String(answer.bytes)`, so `EventData.int("bytes")` — which only reads a
// json number — would silently answer nil and every upload would report 0.
//
// a frame missing `name` or `path` is not an upload: it answers
// `.fragments([])` and never runs the handler.

/// one file an upload zone accepted, as the engine echoed it back.
///
/// `bytes` is the route's own count, parsed from the string the engine sends,
/// `path` is the landed path the route composed — the zone reports where
/// the file actually is, not where it asked for it — and `sha256` is the
/// receipt's hex digest when the engine echoed one (nil when the frame
/// carried none).
public struct UploadedFile: Sendable, Equatable {
	public let name: String
	public let path: String
	public let bytes: Int
	public let sha256: String?

	public init(name: String, path: String, bytes: Int, sha256: String? = nil) {
		self.name = name
		self.path = path
		self.bytes = bytes
		self.sha256 = sha256
	}
}

// MARK: - the form field value

// a file field's posted text is the file's *name* — the browser posts a
// multipart part whose body is the bytes, and `FormValues` keeps only the text.
// that is enough to type a form's file slot: `FormField<UploadedFile>` decodes
// the name, and the zone's own handler (which the engine feeds the landed path
// and the byte count) is what turns a completed upload into an
// ``UploadedFile``. the conformance lives here rather than in the wire leaf
// because `UploadedFile` does.

extension UploadedFile: FormFieldValue {
	/// a file field renders the browser's file picker.
	public static var defaultInputKind: InputKind { .file }

	/// decode the posted text as the chosen file's name.
	///
	/// the path and the byte count are the route's facts, not the form's, so a
	/// decoded value carries the name alone: `path` is empty and `bytes` is 0
	/// until the upload lands. an empty string is no file at all — the browser
	/// posts it for a picker the reader left untouched — so it decodes to nil.
	public static func decodeFormValue(_ raw: String) -> UploadedFile? {
		guard !raw.isEmpty else { return nil }
		return UploadedFile(name: raw, path: "", bytes: 0)
	}
}

/// the headless drop zone and picker: a `div` the caller fills plus the hidden file input the engine's picker drives.
public struct UploadZone: ArenaBackedView {
	private let id: ElementAttribute?
	private let componentID: ComponentID?
	private let `class`: ClassName?
	private let destination: UploadDestination
	private let route: String
	private let nameTemplate: UploadNameTemplate?
	private let declaredRouting: (component: String, event: HTMLEvent)?
	private let headers: [String: String]
	private let inputAttributes: [ElementAttribute]
	private let onComplete: (@Sendable (UploadedFile) async throws -> Void)?
	private let onCompleteOutcome: OutcomeHandler?
	private let content: ViewNode

	public init(
		id: String? = nil,
		class: ClassName? = nil,
		destination: UploadDestination,
		route: String,
		nameTemplate: UploadNameTemplate? = nil,
		declaredRouting: (component: String, event: HTMLEvent)? = nil,
		headers: [String: String] = [:],
		inputAttributes: [ElementAttribute] = [.flag(.hidden)],
		onComplete: (@Sendable (UploadedFile) async throws -> Void)? = nil,
		onCompleteOutcome: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.id = id.map { ElementAttribute.id($0) }
		self.componentID = id.map { ComponentID(seed: $0) }
		self.class = `class`
		self.destination = destination
		self.route = route
		self.nameTemplate = nameTemplate
		self.declaredRouting = declaredRouting
		self.headers = headers
		self.inputAttributes = inputAttributes
		self.onComplete = onComplete
		self.onCompleteOutcome = onCompleteOutcome
		self.content = content()
	}

	/// the typed door: a dom target names the zone, and the routing pair the
	/// completion binding ships reports the same identity.
	public init(
		root: some DOMTarget,
		class: ClassName? = nil,
		destination: UploadDestination,
		route: String,
		nameTemplate: UploadNameTemplate? = nil,
		declaredRouting: (component: String, event: HTMLEvent)? = nil,
		headers: [String: String] = [:],
		inputAttributes: [ElementAttribute] = [.flag(.hidden)],
		onComplete: (@Sendable (UploadedFile) async throws -> Void)? = nil,
		onCompleteOutcome: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			componentID: ComponentID(root),
			class: `class`,
			destination: destination,
			route: route,
			nameTemplate: nameTemplate,
			declaredRouting: declaredRouting,
			headers: headers,
			inputAttributes: inputAttributes,
			onComplete: onComplete,
			onCompleteOutcome: onCompleteOutcome,
			content: content()
		)
	}

	/// the typed door for a zone named by a declaration site.
	///
	/// at the root the rendered id and the routing id are the same spelling;
	/// inside a render scope the element id folds while the routing id keeps the
	/// declaration, which is the id the router registered.
	public init(
		root: ElementID,
		class: ClassName? = nil,
		destination: UploadDestination,
		route: String,
		nameTemplate: UploadNameTemplate? = nil,
		declaredRouting: (component: String, event: HTMLEvent)? = nil,
		headers: [String: String] = [:],
		inputAttributes: [ElementAttribute] = [.flag(.hidden)],
		onComplete: (@Sendable (UploadedFile) async throws -> Void)? = nil,
		onCompleteOutcome: OutcomeHandler? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			id: ElementAttribute.id(root),
			componentID: ComponentID(root.token),
			class: `class`,
			destination: destination,
			route: route,
			nameTemplate: nameTemplate,
			declaredRouting: declaredRouting,
			headers: headers,
			inputAttributes: inputAttributes,
			onComplete: onComplete,
			onCompleteOutcome: onCompleteOutcome,
			content: content()
		)
	}

	private init(
		id: ElementAttribute?,
		componentID: ComponentID?,
		class: ClassName?,
		destination: UploadDestination,
		route: String,
		nameTemplate: UploadNameTemplate?,
		declaredRouting: (component: String, event: HTMLEvent)?,
		headers: [String: String],
		inputAttributes: [ElementAttribute],
		onComplete: (@Sendable (UploadedFile) async throws -> Void)?,
		onCompleteOutcome: OutcomeHandler?,
		content: ViewNode
	) {
		self.id = id
		self.componentID = componentID
		self.class = `class`
		self.destination = destination
		self.route = route
		self.nameTemplate = nameTemplate
		self.declaredRouting = declaredRouting
		self.headers = headers
		self.inputAttributes = inputAttributes
		self.onComplete = onComplete
		self.onCompleteOutcome = onCompleteOutcome
		self.content = content
	}

	/// the caller's closure as the one binding this zone carries: it routes
	/// under the zone's own identity (the pass mints when there is none),
	/// listens for the engine's `upload-complete`, and answers `.refresh` after
	/// the handler runs. a frame without both `name` and `path` is malformed and
	/// answers `.fragments([])` without calling the handler.
	///
	/// an ``onCompleteOutcome`` handler is preferred: it answers with its own
	/// outcome and reads the frame itself.
	private var completionBinding: ControlBinding? {
		if let onCompleteOutcome {
			return ControlBinding(id: componentID, event: .custom("upload-complete"), outcome: onCompleteOutcome)
		}
		return onComplete.map { action in
			ControlBinding(id: componentID, event: .custom("upload-complete"), outcome: { event in
				guard let name = event.string("name"), let path = event.string("path") else {
					return .fragments([])
				}
				// the engine sends `bytes` as a string, never a json number.
				let bytes = Int(event.string("bytes") ?? "") ?? 0
				// the receipt's digest is optional: an engine that does not send
				// one (or sends it empty) yields nil, never a blank string.
				let sha256 = event.string("sha256").flatMap { $0.isEmpty ? nil : $0 }
				try await action(UploadedFile(name: name, path: path, bytes: bytes, sha256: sha256))
				return .refresh
			})
		}
	}

	/// the `data-upload-headers` payload: a compact json object with its keys
	/// sorted, so two zones carrying the same bag render the same bytes. the
	/// attribute door escapes the quotes and ampersands; the browser decodes
	/// them back to a string that still parses as json.
	private static func headersJSON(_ headers: [String: String]) -> String {
		var out = "{"
		var first = true
		for key in headers.keys.sorted() {
			if !first { out += "," }
			first = false
			out += jsonString(key) + ":" + jsonString(headers[key] ?? "")
		}
		return out + "}"
	}

	/// one json string literal: quotes, backslashes and control scalars become
	/// escapes so a header name or value round-trips through `JSON.parse`.
	private static func jsonString(_ value: String) -> String {
		var out = "\""
		for scalar in value.unicodeScalars {
			switch scalar.value {
			case 0x22: out += "\\\""
			case 0x5C: out += "\\\\"
			case 0x0A: out += "\\n"
			case 0x0D: out += "\\r"
			default:
				if scalar.value < 0x20 {
					let hex = String(scalar.value, radix: 16)
					out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
				} else {
					out.unicodeScalars.append(scalar)
				}
			}
		}
		return out + "\""
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(id) }
		attributes.append(.role(.button))
		attributes.append(.tabindex(0))
		attributes.append(.attribute(destination))
		if let nameTemplate { attributes.append(.attribute(nameTemplate)) }
		attributes.append(.data(name: "upload-to", value: route))
		if !headers.isEmpty {
			attributes.append(.data(name: "upload-headers", value: Self.headersJSON(headers)))
		}
		// a zone that declares an event without a handler ships the routing pair
		// as pure data — the same pair `wireControls` would fold in last, so the
		// position matches the arena's. a handler's own binding owns the pair.
		if let declaredRouting, onComplete == nil, onCompleteOutcome == nil {
			attributes.append(.wire(Wire(ComponentID(seed: declaredRouting.component), on: declaredRouting.event)))
		}

		return Element(.div, attributes, control: completionBinding) {
			content
			VoidElement(.input, [.type("file")] + inputAttributes)
		}.viewNode
	}
}
