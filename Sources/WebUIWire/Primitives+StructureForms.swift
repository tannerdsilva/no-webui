// MARK: - Table Elements
/// a simple table from header labels and rows of views, for tabular data that needs no routing.
///
/// a cell is a ``ViewNode``: the builder's own product, so a row costs no
/// existential box per cell. the `[[any View]]` door stays for the call sites
/// that still hold erased views (deprecated in `T33`); it maps each cell to the
/// node it would have bridged to, which renders the same bytes.
public struct Table: View {
	public let headers: [String]
	public let rows: [[ViewNode]]
	public let `class`: ClassName?
	/// rows of views the caller already erased — each cell becomes its node.
	public init(headers: [String], rows: [[any View]], class: ClassName? = nil) {
		self.headers = headers
		self.rows = rows.map { $0.map { $0.viewNode } }
		self.class = `class`
	}

	/// rows the builder already produced.
	public init(headers: [String], rows: [[ViewNode]], class: ClassName? = nil) {
		self.headers = headers
		self.rows = rows
		self.class = `class`
	}

	public func render(into buffer: inout HTMLBuffer) {
		var attributeText = ""
		if let `class` { attributeText += " class=\"\(htmlEscape(`class`.value))\"" }
		buffer.beginElement("table", attributeText)
		buffer.endOpenTag()

		if !headers.isEmpty {
			buffer.beginElement("thead")
			buffer.endOpenTag()
			buffer.beginElement("tr")
			buffer.endOpenTag()
			for h in headers {
				buffer.beginElement("th")
				buffer.endOpenTag()
				buffer.appendEscaped(h)
				buffer.endElement()
			}
			buffer.endElement()
			buffer.endElement()
		}

		buffer.beginElement("tbody")
		buffer.endOpenTag()
		for row in rows {
			buffer.beginElement("tr")
			buffer.endOpenTag()
			for cell in row {
				buffer.beginElement("td")
				buffer.endOpenTag()
				cell.render(into: &buffer)
				buffer.endElement()
			}
			buffer.endElement()
		}
		buffer.endElement()
		buffer.endElement()
	}
}

// MARK: - Form Elements
/// a `<label>` bound to a control's id, so a click on the text reaches the field.
public struct Label: View {
	public let text: String
	public let `for`: String?
	public let `class`: ClassName?
	/// a leading glyph (the `Label(_:systemImage:)` door renders its icon here).
	/// nil keeps the 8.x byte-identical `<label>` shape.
	public let leading: ViewNode?

	/// the seam every typed `for:` door forwards into: the reference is already resolved.
	init(_ text: String, renderedFor: String?, class: ClassName?) {
		self.text = text
		self.for = renderedFor
		self.class = `class`
		self.leading = nil
	}

	/// a label bound to a dom target's element: `for` is the id the target
	/// renders, so the text a reader clicks and the control that takes the focus
	/// name one identity instead of two strings.
	public init(_ text: String, for target: some DOMTarget, class: ClassName? = nil) {
		self.init(text, renderedFor: target.idToken, class: `class`)
	}

	/// a label bound to a declaration-site element id.
	public init(_ text: String, for local: ElementID, class: ClassName? = nil) {
		self.init(text, renderedFor: local.domID, class: `class`)
	}

	/// a label bound to a typed form field's control: `for` is the field's own
	/// minted `idToken` — the id `Input(field)` writes on the control — while the
	/// control still posts the field's readable `wireName`, so the text a reader
	/// clicks and the input that receives the focus cannot name different fields.
	public init<V: FormFieldValue>(_ text: String, for field: FormField<V>, class: ClassName? = nil) {
		self.init(text, renderedFor: field.idToken, class: `class`)
	}

	/// a label with no control reference — a group heading or a standalone
	/// caption. no `for` attribute is emitted, so the bytes stay
	/// `<label>text</label>`; this is the door the retired string-target
	/// initializer was the only one to reach.
	public init(_ text: String, class: ClassName? = nil) {
		self.init(text, renderedFor: nil, class: `class`)
	}

	/// a label with a leading view — the shape `Label("Save", systemImage: .check)`
	/// settles into. `for` is ignored: an icon label is not a form label.
	public init(_ text: String, leading: ViewNode, class: ClassName? = nil) {
		self.text = text
		self.for = nil
		self.class = `class`
		self.leading = leading
	}

	public func render(into buffer: inout HTMLBuffer) {
		if let leading {
			// the swiftui shape: glyph then title, inside one inline span.
			// no class is invented — the sheet declares no `.label` token, so
			// the span borrows its context's typography.
			Element(.span, `class`.map { [.class($0)] } ?? []) {
				Group {
					leading
					Text(text)
				}
			}.render(into: &buffer)
			return
		}
		// `for` then `class` — the emitted order, each conditional.
		var bag: [ElementAttribute] = []
		if let forVal = `for` { bag.append(.for(forVal)) }
		if let `class` { bag.append(.class(`class`)) }
		Element(.label, bag) { Text(text) }.render(into: &buffer)
	}
}

// MARK: - ForEach
//
// the builder closure is non-escaping and non-`@Sendable`: it runs once per
// element at init, synchronously, on the caller's isolation. a `View` is
// `Sendable`, but the closure never becomes part of the view — only the built
// `ViewNode` does — so a loop written inside an `actor` may read actor-isolated
// state:
//
//     actor Store {
//         var rows: [Row] = []
//         func row(_ row: Row) -> ViewNode { /* reads self */ ... }
//         func list() -> ForEach {
//             ForEach(self.rows) { self.row($0) }   // same isolation: compiles
//         }
//     }
//
// this inverted the pre-5.0 guidance, which required hoisting the data out of
// the actor (or spelling the loop inside a `Group`) because an escaping
// `@Sendable` closure could not touch isolated state.
/// repeats one view per element of `data`.
///
/// `data` is any ``Sequence`` — an array, a `Range`, a dictionary, a slice, an
/// `enumerated()` pair — so `ForEach` is not a collection and carries no
/// element type: the closure runs at init and the view is the node it built.
///
/// `content` is one ``ViewBuilder`` body per element, so a row may hold
/// several views, an `if`/`else` with different element types, or a nested
/// loop; every element still contributes exactly one node, in sequence order,
/// and the whole loop is one flat group — no array of views, no existential
/// box, no wrapper node per row.
///
/// an empty sequence is `.empty`, exactly like an empty block: the two arity
/// probes take one branch — a component's "did the caller supply children"
/// question is about bytes, not about whether the caller wrote a loop
/// (pinned by `APISurfaceTests.emptyBlockArityPin`).
public struct ForEach: ArenaBackedView {
	/// the loop as one node: one part per element, in data order.
	public let viewNode: ViewNode

	/// builds `content` once per element, now, in the caller's isolation, each
	/// row under its own index scope.
	public init<S: Sequence>(_ data: S, @ViewBuilder content: (S.Element) -> ViewNode) {
		var rows: [ViewNode] = []
		rows.reserveCapacity(data.underestimatedCount)
		for (index, element) in data.enumerated() {
			rows.append(content(element).idScope(UInt64(index)))
		}
		self.viewNode = .group(rows)
	}
}

// MARK: - Group
/// a container that frames nothing: its node is its children's node, so nesting costs no depth.
public struct Group: ArenaBackedView {
	public let content: ViewNode
	public init(@ViewBuilder content: () -> ViewNode) {
		self.content = content()
	}

	/// a group frames nothing: its node is its content's node, so nesting a
	/// group costs no depth and keeps the payloads its content carries.
	public var viewNode: ViewNode { content }
}

// MARK: - FormMethod

/// the `method` attribute of a ``Form``.
///
/// `dialog` is html's third value: it closes the nearest `<dialog>` and fires no
/// request, which is why it is not simply a spelling of get or post.
public enum FormMethod: String, Sendable, CaseIterable {
	case get
	case post
	case dialog
}

// MARK: - Form
/// a `<form>` with its action, method and encoding, plus the submission wiring a handler needs.
public struct Form: ArenaBackedView {
	public let action: String
	/// the emitted `method`, when non-nil. the default is `.post`, which is
	/// what the framework's own `WebUIServer` does *not* answer — see the
	/// render-time diagnostic in `render(into:)`. pass `method: nil` to omit
	/// the attribute entirely (the browser then uses its GET default).
	public let method: FormMethod?
	/// the emitted `enctype`, when non-empty. a form with a file input should
	/// set `enctype: "multipart/form-data"` so the browser's native submit
	/// sends a multipart body the server can parse (plan w3.3).
	public let enctype: String
	public let id: String?
	public let `class`: ClassName?
	public let csrfToken: String?
	public let content: ViewNode
	/// the submit handler, when the caller passed one. one closure,
	/// deliberately — a tag carries one `data-component-id`/`data-event` pair,
	/// so a second typed handler here could never route.
	public let onSubmit: (@Sendable (FormValues) -> Void)?
	/// the verbatim attribute text when the caller passed a raw string.
	///
	/// the typed initializer leaves this nil. the raw initializer needs
	/// byte-for-byte fidelity — an attribute-escaping test pins a hostile method
	/// string — and an enum with three named cases cannot carry an arbitrary
	/// value, so the raw spelling is kept beside it rather than mapped onto it.
	private let rawMethod: String?

	public init(
		action: String = "",
		method: FormMethod? = .post,
		enctype: String = "",
		id: String? = nil,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.action = action
		self.method = method
		self.enctype = enctype
		self.rawMethod = nil
		self.id = id
		self.class = `class`
		self.csrfToken = csrfToken
		self.onSubmit = onSubmit
		self.content = content()
	}

	/// the raw-string spelling, kept so a 1.x call site emits exactly what it
	/// always did.
	public init(
		action: String = "",
		method: String,
		enctype: String = "",
		id: String? = nil,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.action = action
		self.method = FormMethod(rawValue: method) ?? .post
		self.enctype = enctype
		self.rawMethod = method
		self.id = id
		self.class = `class`
		self.csrfToken = csrfToken
		self.onSubmit = onSubmit
		self.content = content()
	}

	/// a form named by a dom target: the id a patch replaces is the one its
	/// declaration minted.
	public init(
		action: String = "",
		method: FormMethod? = .post,
		enctype: String = "",
		id: some DOMTarget,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: action,
			method: method,
			enctype: enctype,
			id: id.idToken,
			class: `class`,
			csrfToken: csrfToken,
			onSubmit: onSubmit,
			content: content
		)
	}

	/// a form named by a declaration-site element id.
	public init(
		action: String = "",
		method: FormMethod? = .post,
		enctype: String = "",
		id: ElementID,
		class: ClassName? = nil,
		csrfToken: String? = nil,
		onSubmit: (@Sendable (FormValues) -> Void)? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: action,
			method: method,
			enctype: enctype,
			id: id.domID,
			class: `class`,
			csrfToken: csrfToken,
			onSubmit: onSubmit,
			content: content
		)
	}

	/// a form that posts to a typed route, under a typed encoding.
	///
	/// `action` is the route's own ``RoutePath/href`` and `enctype` is the
	/// encoding's mime spelling, so the path a form posts to and the pattern the
	/// router registers cannot drift — and a form cannot post a body encoding the
	/// server was never told to parse.
	///
	/// the default encoding is `urlencoded`, so this door always emits
	/// `enctype`; the string door emits it only when asked. the two are
	/// byte-identical once the string door is given the same enctype (pinned by
	/// `TypedPrimitivesTests`).
	public init(
		to route: some RoutePath,
		method: FormMethod = .post,
		encoding: FormEncoding = .urlencoded,
		csrfToken: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.init(
			action: route.href,
			method: method,
			enctype: encoding.rawValue,
			csrfToken: csrfToken,
			content: content
		)
	}

	/// the exact `method` attribute value this form emits, or nil when the
	/// attribute should be omitted entirely.
	private var emittedMethod: String? { rawMethod ?? method?.rawValue }

	/// the caller's closure as the one binding this element carries: the
	/// submitted field set reaches it as ``FormValues``, and the page
	/// re-renders after the body ran.
	private var submitBinding: ControlBinding? {
		onSubmit.map { action in
			ControlBinding(id: id.map { ComponentID(seed: $0) }, event: .submit, outcome: { event in
				action(event.formValues)
				return .refresh
			})
		}
	}

	public var viewNode: ViewNode {
		// the framework's own default is the one its own server refuses: a POST
		// form with no render context has nothing to intercept its submit, so the
		// browser sends a real POST and `WebUIServer` answers 405 with no
		// explanation anywhere. say so once, where the welder can act on it.
		//
		// the leaf cannot see a render pass, so it asks the environment; the
		// installed hook decides whether a pass is in force and owns the text.
		if let m = emittedMethod, m.lowercased() == "post" {
			RenderEnvironment.current?.formWithoutRenderPass()
		}
		// the emitted order is `id`, `class`, `action`, `method`, `enctype`.
		var bag: [ElementAttribute] = []
		if let id { bag.append(.id(id)) }
		if let `class` { bag.append(.class(`class`)) }
		let safeAction = sanitizeURL(action) ?? ""
		if !safeAction.isEmpty {
			bag.append(.custom(name: "action", value: safeAction))
		}
		if let m = emittedMethod {
			bag.append(.custom(name: "method", value: m))
		}
		if !enctype.isEmpty { bag.append(.custom(name: "enctype", value: enctype)) }
		// the csrf field leads the content, exactly as the explicit void
		// element did before the form was a single arena node.
		var children: [ViewNode] = []
		if let token = csrfToken {
			children.append(.element(tag: .input, attributes: [.type("hidden"), .name("_csrf"), .value(token)]))
		}
		children.append(content)
		return .element(tag: .form, attributes: bag, controls: submitBinding.map { [$0] } ?? [], children: .group(children))
	}
}
