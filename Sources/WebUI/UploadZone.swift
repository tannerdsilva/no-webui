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
// present, `data-upload-to`, then the routing pair last.
//
// two opt-in slots default to this file's own bytes: `inputAttributes` is the
// hidden input's bag (the default is `hidden`; a zone whose bytes predate the
// attribute passes `style="display:none"` instead), and `declaredRouting` ships
// the `data-component-id`/`data-event` pair for a zone that declares an event
// without handling it — a component id that is NOT the element's `id`.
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
/// and `path` is the landed path the route composed — the zone reports where
/// the file actually is, not where it asked for it.
public struct UploadedFile: Sendable, Equatable {
	public let name: String
	public let path: String
	public let bytes: Int

	public init(name: String, path: String, bytes: Int) {
		self.name = name
		self.path = path
		self.bytes = bytes
	}
}

/// the headless drop zone and picker: a `div` the caller fills plus the hidden file input the engine's picker drives.
public struct UploadZone: ArenaBackedView {
	private let id: String?
	private let `class`: ClassName?
	private let destination: UploadDestination
	private let route: String
	private let nameTemplate: UploadNameTemplate?
	private let declaredRouting: (component: String, event: HTMLEvent)?
	private let inputAttributes: [ElementAttribute]
	private let onComplete: (@Sendable (UploadedFile) async throws -> Void)?
	private let content: ViewNode

	public init(
		id: String? = nil,
		class: ClassName? = nil,
		destination: UploadDestination,
		route: String,
		nameTemplate: UploadNameTemplate? = nil,
		declaredRouting: (component: String, event: HTMLEvent)? = nil,
		inputAttributes: [ElementAttribute] = [.flag(.hidden)],
		onComplete: (@Sendable (UploadedFile) async throws -> Void)? = nil,
		@ElementBuilder content: () -> ViewNode
	) {
		self.id = id
		self.class = `class`
		self.destination = destination
		self.route = route
		self.nameTemplate = nameTemplate
		self.declaredRouting = declaredRouting
		self.inputAttributes = inputAttributes
		self.onComplete = onComplete
		self.content = content()
	}

	/// the caller's closure as the one binding this zone carries: it routes
	/// under the zone's own `id` (the pass mints when there is none), listens
	/// for the engine's `upload-complete`, and answers `.refresh` after the
	/// handler runs. a frame without both `name` and `path` is malformed and
	/// answers `.fragments([])` without calling the handler.
	private var completionBinding: ControlBinding? {
		onComplete.map { action in
			ControlBinding(id: id.map { ComponentID($0) }, event: .custom("upload-complete"), outcome: { event in
				guard let name = event.string("name"), let path = event.string("path") else {
					return .fragments([])
				}
				// the engine sends `bytes` as a string, never a json number.
				let bytes = Int(event.string("bytes") ?? "") ?? 0
				try await action(UploadedFile(name: name, path: path, bytes: bytes))
				return .refresh
			})
		}
	}

	public var viewNode: ViewNode {
		var attributes: [ElementAttribute] = []
		if let `class` { attributes.append(.class(`class`)) }
		if let id { attributes.append(.id(id)) }
		attributes.append(.role(.button))
		attributes.append(.tabindex(0))
		attributes.append(.attribute(destination))
		if let nameTemplate { attributes.append(.attribute(nameTemplate)) }
		attributes.append(.data(name: "upload-to", value: route))
		// a zone that declares an event without a handler ships the routing pair
		// as pure data — the same pair `wireControls` would fold in last, so the
		// position matches the arena's. a handler's own binding owns the pair.
		if let declaredRouting, onComplete == nil {
			attributes.append(.custom(name: "data-component-id", value: declaredRouting.component))
			attributes.append(.custom(name: "data-event", value: declaredRouting.event.rawValue))
		}

		return Element(.div, attributes, control: completionBinding) {
			content
			VoidElement(.input, [.type("file")] + inputAttributes)
		}.viewNode
	}
}
