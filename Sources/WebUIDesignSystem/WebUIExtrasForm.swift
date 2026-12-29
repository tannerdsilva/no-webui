import WebUI

// MARK: - ExtrasFormClass

/// the class tokens this file's components emit that the shipped sheet does not declare.
///
/// these are the surface's own host styling hooks: the 1.x components always
/// spelled them, no `design-system.css` selector declares them, so the generated
/// `SheetClass` catalog has no member and a `SheetClass` reference cannot spell
/// them. naming them once here keeps every class literal in the file typed and
/// lists the whole unstyleable vocabulary in one place.
enum ExtrasFormClass: String, Sendable, CSSClass {
	/// the slider's range input.
	case sliderInput = "slider__input"
	/// the slider's `xl` size modifier the sheet never declared.
	case sliderXl = "slider--xl"
	/// the toggle's caption.
	case toggleLabel = "toggle__label"
	/// the toggle's `xl` size modifier the sheet never declared.
	case toggleXl = "toggle--xl"
	/// the stepper's `xl` size modifier the sheet never declared.
	case stepperXl = "stepper--xl"
	/// the otp input's `xl` size modifier the sheet never declared.
	case otpXl = "otp--xl"
	/// the validation row's message span.
	case validationText = "validation__text"
	/// the mfa step currently under way.
	case mfaStepCurrent = "mfa__step--current"
	/// the multi-select's placeholder span.
	case multiselectPlaceholder = "multiselect__placeholder"
	/// the multi-select trigger's chevron.
	case multiselectChevron = "multiselect__chevron"
	/// a selected multi-select option.
	case multiselectOptionSelected = "multiselect__option--selected"
	/// the rating's `xl` size modifier the sheet never declared.
	case ratingXl = "rating--xl"
	/// a filled rating star.
	case ratingStarFilled = "rating__star--filled"
	/// the tag's label span.
	case tagLabel = "tag__label"
	/// the inline edit input's error state.
	case inlineEditInputError = "inline-edit__input--error"
	/// the discover brand glyph; its three siblings are declared, this one is not.
	case cardInputBrandIconDiscover = "card-input__brand-icon--discover"
}

// MARK: - ExtrasIdentity

/// the identity this family's composites derive their child ids from.
///
/// a component that used to spell each child (`"<id>-cell-<i>"`) now names one
/// root and folds a label into it, so a child id is derived instead of built.
/// the two cases are the framework's two identity doors:
///
/// - `readable` keeps a caller's literal id. every child spells the 1.x suffix
///   (`<id>-cell-0`), byte for byte what the component emitted before the
///   structural doors existed, so a page that named its control by string keeps
///   the ids it already addresses.
/// - `token` is an 8-byte identity a declaration site minted (``ElementID``) or
///   a typed door handed over. a child is the fold of a label and, for an
///   indexed child, a slot — `root.child("cell").child(0)` — so no child id is
///   a string the component assembled.
///
/// one value derives the `id=` attribute, the `for=` reference, the
/// `data-component-id` routing id and the handler registration, so an element's
/// dom id and the id the router dispatches cannot drift apart.
enum ExtrasIdentity: Sendable, Hashable {
	/// a caller's literal id, spelling every child the 1.x way.
	case readable(String)
	/// an 8-byte structural identity; children are folds of it.
	case token(IDToken)

	/// the identity a component renders its children under.
	///
	/// a caller's readable id is taken as given. with none, a component that
	/// carries a handler mints a token at the declaring `body` — the default
	/// arguments read that call site — so the handler wires without an id; a
	/// component with neither keeps emitting no ids at all, the bytes a static
	/// render shipped before the door existed. the mint names the declaration,
	/// not one instance: a page with two instances of one component that both
	/// route gives each its own `ElementID()`.
	static func root(
		_ id: String?,
		wired: Bool,
		file: StaticString = #fileID,
		line: UInt = #line,
		column: UInt = #column
	) -> ExtrasIdentity? {
		if let id { return .readable(id) }
		guard wired else { return nil }
		return .token(ElementID(file: file, line: line, column: column).token)
	}

	/// the `id="…"` attribute this identity renders.
	var idAttribute: ElementAttribute {
		switch self {
			case .readable(let id): return .id(id)
			case .token(let token): return .idToken(token)
		}
	}

	/// the `for="…"` reference this identity spells.
	var forAttribute: ElementAttribute {
		switch self {
			case .readable(let id): return .for(id)
			case .token(let token): return .forToken(token)
		}
	}

	/// the `id="…"` spelling, as a string — for a door that takes one.
	var spelling: String {
		switch self {
			case .readable(let id): return id
			case .token(let token): return token.domID
		}
	}

	/// the routing id this identity registers and dispatches under.
	var componentID: ComponentID {
		switch self {
			case .readable(let id): return ComponentID(seed: id)
			case .token(let token): return ComponentID(token)
		}
	}

	/// the child named `label`.
	func child(_ label: StaticString) -> ExtrasIdentity {
		switch self {
			case .readable(let id): return .readable(id + "-" + label.description)
			case .token(let token): return .token(token.child(label))
		}
	}

	/// the `slot`-th child of the group named `label`.
	func child(_ label: StaticString, _ slot: Int) -> ExtrasIdentity {
		switch self {
			case .readable(let id): return .readable(id + "-" + label.description + "-" + String(slot))
			case .token(let token): return .token(token.child(label).child(slot))
		}
	}

	/// the routing pair for this identity, registering the outcome `handler` under it.
	///
	/// no handler, no pair — the contract both `wiredControlAttributeList`
	/// doors keep, so a static child renders an id and nothing else.
	func wiring(_ event: HTMLEvent, _ handler: OutcomeHandler?) -> [ElementAttribute] {
		switch self {
			case .readable(let id): return wiredControlAttributeList(id: id, event: event, outcome: handler)
			case .token(let token): return wiredControlAttributeList(token: token, event: event, outcome: handler)
		}
	}

	/// the multi-event routing pair for this identity, registering the outcome
	/// `handler` for every event in `events` under it.
	///
	/// the same no-handler rule as the single-event door: a static child renders
	/// an id and nothing else.
	func wiring(_ events: [HTMLEvent], _ handler: OutcomeHandler?) -> [ElementAttribute] {
		switch self {
			case .readable(let id): return wiredControlAttributeList(id: id, events: events, outcome: handler)
			case .token(let token): return wiredControlAttributeList(token: token, events: events, outcome: handler)
		}
	}
}

// ============================================================================
// MARK: - Forms & input extras
// ============================================================================

// MARK: WebUI OTP
/// a one-time-code input with per-digit cells.
public struct WebUIOTP: View {
    public let length: Int
    public let value: [Int]?
    public let size: ControlSize
    public let error: Bool
    /// stable id; when set each digit cell renders `id="<id>-cell-<index>"` and,
    /// with `onChange`, self-wires (event `.input`).
    public let id: String?
    public let onChange: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " " + SheetClass.otpSm.css
            case .md: return ""
            case .lg: return " " + SheetClass.otpLg.css
            case .xl: return " " + ExtrasFormClass.otpXl.token
        }
    }

    public init(length: Int = 6, value: [Int]? = nil, size: ControlSize = .md, error: Bool = false,
                id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.length = length; self.value = value; self.size = size; self.error = error
        self.id = id; self.onChange = onChange
        self.identity = nil
    }

    /// the typed door: a declaration site names the digit cells.
    public init(length: Int = 6, value: [Int]? = nil, size: ControlSize = .md, error: Bool = false,
                id: ElementID, onChange: OutcomeHandler? = nil) {
        self.length = length; self.value = value; self.size = size; self.error = error
        self.id = id.domID; self.onChange = onChange
        self.identity = .token(id.token)
    }

    /// the identity a cell's id derives from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onChange != nil)
    }

    /// one cell's attributes, in the order the 1.x renderer emitted them.
    /// the value is the only byte that moved: the old renderer spelled
    /// `value="1""` (a stray quote after the value), which is not representable
    /// through a typed attribute and is not valid html either.
    private func cellAttributes(index i: Int, digits: [Int]) -> [ElementAttribute] {
        let filled = i < digits.count
        var attributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.otpCell.css + (filled ? " " + SheetClass.otpCellFilled.css : "") + (i == digits.count ? " " + SheetClass.otpCellActive.css : ""))),
        ]
        let cell = rootIdentity?.child("cell", i)
        if let cell { attributes.append(cell.idAttribute) }
        attributes.append(.type("text"))
        attributes.append(.inputmode("numeric"))
        attributes.append(.maxlength(1))
        attributes.append(.value(filled ? "\(digits[i])" : ""))
        attributes.append(.aria([.label(RenderContext.currentStrings.digit(i + 1))]))
        if let cell {
            attributes.append(contentsOf: cell.wiring(.input, onChange))
        }
        return attributes
    }

    public var body: some View {
        let digits = value ?? []
        let rootAttributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.otp.css + Self.classFor(size) + (error ? " " + SheetClass.otpError.css : ""))),
            .aria([.label(RenderContext.currentStrings.oneTimeCode)]),
        ]

        return Element(.div, rootAttributes) {
            for i in 0..<length {
                VoidElement(.input, cellAttributes(index: i, digits: digits))
            }
        }
    }
}

// MARK: WebUI MFA
/// a multi-factor auth flow: QR, steps, recovery codes.
public struct WebUIMFA: View {
    /// one recovery code a caller shows after enrollment.
    public struct Recovery: Sendable { public let code: String
        public init(_ code: String) { self.code = code } }
    public let recoveryCodes: [Recovery]
    public init(recoveryCodes: [Recovery] = []) { self.recoveryCodes = recoveryCodes }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.mfa)]) {
            Element(.div, [.sheetClass(SheetClass.mfaQr)]) {
                Element(.div, [.sheetClass(SheetClass.qr)]) {
                    Element(.div, [.sheetClass(SheetClass.qrCode)]) {
                        (0..<(11 * 11)).map { _ in Element(.span, [.sheetClass(SheetClass.qrCell)]) }
                    }
                }
            }
            Element(.div, [.sheetClass(SheetClass.mfaSteps)]) {
                Element(.div, [.sheetClass(SheetClass.mfaStep)]) {
                    Element(.span, [.sheetClass(SheetClass.mfaStepLabel)]) {
                        Text(RenderContext.currentStrings.scan)
                    }
                }
                Element(.div, [.class(ClassName(SheetClass.mfaStep.css + " " + ExtrasFormClass.mfaStepCurrent.token))]) {
                    Element(.span, [.sheetClass(SheetClass.mfaStepLabel)]) {
                        Text(RenderContext.currentStrings.enterCode)
                    }
                }
                Element(.div, [.sheetClass(SheetClass.mfaStep)]) {
                    Element(.span, [.sheetClass(SheetClass.mfaStepLabel)]) {
                        Text(RenderContext.currentStrings.verify)
                    }
                }
            }
            Element(.div, [.sheetClass(SheetClass.mfaCode)]) {
                (0..<6).map { index in
                    Element(.span, [.sheetClass(SheetClass.mfaDigit)]) { Text(index < 2 ? "•" : "·") }
                }
            }
            if !recoveryCodes.isEmpty {
                Element(.div, [.sheetClass(SheetClass.mfaRecovery)]) {
                    recoveryCodes.map { recovery in
                        Element(.div, [.sheetClass(SheetClass.mfaRecoveryItem)]) { Text(recovery.code) }
                    }
                }
            }
        }
    }
}

// MARK: WebUI Multi Select
/// a searchable multi-value select.
public struct WebUIMultiSelect: View {
    /// one selectable value: its label and whether it starts selected.
    public struct Option: Sendable { public let label: String; public let selected: Bool
        public init(_ label: String, selected: Bool = false) { self.label = label; self.selected = selected } }
    public let options: [Option]
    public let placeholder: String
    /// stable id; when set with `onChange` the root div self-wires
    /// (`targetId == "<id>"`, event `.click`); each option gets
    /// `id == "<id>-opt-<index>"`.
    public let id: String?
    public let onChange: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    public init(options: [Option], placeholder: String = WebUIStrings.english.select,
                id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.options = options; self.placeholder = placeholder
        self.id = id; self.onChange = onChange
        self.identity = nil
    }

    /// the typed door: a declaration site names the root and its options.
    public init(options: [Option], placeholder: String = WebUIStrings.english.select,
                id: ElementID, onChange: OutcomeHandler? = nil) {
        self.options = options; self.placeholder = placeholder
        self.id = id.domID; self.onChange = onChange
        self.identity = .token(id.token)
    }

    /// the identity the root and its options derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onChange != nil)
    }

    public var body: some View {
        let selectedOptions = options.filter(\.selected)
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.multiselect)]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onChange) }
        return Element(.div, attributes) {
            Element(.button, [.sheetClass(SheetClass.multiselectTrigger)]) {
                if selectedOptions.isEmpty {
                    Element(.span, [.class(ClassName(ExtrasFormClass.multiselectPlaceholder))]) { Text(placeholder) }
                } else {
                    selectedOptions.map { option in
                        Element(.span, [.class(ClassName(SheetClass.chip.css + " " + SheetClass.chipSm.css))]) { Text(option.label) }
                    }
                    if selectedOptions.count > 2 {
                        Element(.span, [.sheetClass(SheetClass.multiselectMore)]) {
                            Text("+\(selectedOptions.count - 2)")
                        }
                    }
                }
                Element(.span, [.class(ClassName(ExtrasFormClass.multiselectChevron))]) { Text("▾") }
            }
            Element(.div, [.sheetClass(SheetClass.multiselectPanel)]) {
                Element(.div, [.sheetClass(SheetClass.multiselectSearch)]) {
                    VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.filter)])
                }
                options.enumerated().map { optIndex, option in
                    var row: [ElementAttribute] = [
                        .class(ClassName(SheetClass.multiselectOption.css + (option.selected ? " " + ExtrasFormClass.multiselectOptionSelected.token : ""))),
                    ]
                    if let option = rootIdentity?.child("opt", optIndex) { row.append(option.idAttribute) }
                    return Element(.div, row) { Text(option.label) }
                }
            }
        }
    }
}

// MARK: WebUI Validation
/// an inline validation message.
public struct WebUIValidation: View {

    public let message: String
    public let state: ValidationState

    /// this component's own class for a shared validation state — `none` maps to
    /// the empty string, the base surface.
    private static func classFor(_ state: ValidationState) -> String {
        switch state {
            case .none: return ""
            case .success: return " " + SheetClass.validationSuccess.css
            case .warning: return " " + SheetClass.validationWarning.css
            case .error: return " " + SheetClass.validationError.css
        }
    }

    /// a state's glyph. `none` renders nothing — an untouched field has no verdict.
    private static func icon(for state: ValidationState) -> String {
        switch state {
            case .none: return ""
            case .success: return "✓"
            case .warning: return "!"
            case .error: return "✗"
        }
    }

    public init(_ message: String, state: ValidationState = .error) { self.message = message; self.state = state }

    public var body: some View {
        Element(.div, [
            .class(ClassName(SheetClass.validation.css + Self.classFor(state))),
            .role(.status),
        ]) {
            Element(.span, [
                .sheetClass(SheetClass.validationIcon),
                .aria([.hidden(.yes)]),
            ]) {
                Text(Self.icon(for: state))
            }
            Element(.span, [.class(ClassName(ExtrasFormClass.validationText))]) { Text(message) }
        }
    }
}

// MARK: WebUI Drop Zone
/// a drag-and-drop file target that uploads into a typed destination.
///
/// the component states the destination, the route and its component id; the
/// engine owns the transport — the picker, the XHR, progress, the tray, paste
/// and directory drop — and dispatches one `upload-complete` event per
/// finished file, so a host handler can answer `.refresh` (plan §22.3). the
/// hidden file input is what the zone's click opens; nothing here posts.
public struct WebUIDropZone: View {
    public let title: String
    public let hint: String
    public let hover: Bool
    /// where the file lands: `data-upload-into`, a relative directory the
    /// engine prefixes the filename with when it composes `X-Upload-Path`.
    public let destination: UploadDestination
    /// the route the engine posts the body to.
    public let route: String
    /// the filename template the engine resolves before composing the path;
    /// `nil` sends the file's own name, and nothing is emitted at all.
    public let nameTemplate: UploadNameTemplate?
    /// stable id; when set the zone carries `data-component-id` and declares
    /// `data-event="upload-complete"` — the one event it accepts.
    public let id: String?
    /// the hidden file input's attributes; the default is the `hidden`
    /// attribute (no inline style), and a caller can replace the bag outright
    /// (`[]` yields a bare `<input type="file">`).
    public let inputAttributes: [ElementAttribute]
    /// custom request headers forwarded to the engine as `data-upload-headers`;
    /// an empty bag emits nothing at all.
    public let headers: [String: String]
    /// the outcome a finished upload answers with; when set, the zone routes its
    /// `upload-complete` event through this handler instead of the declared pair.
    public let onComplete: OutcomeHandler?

    public init(
        _ title: String,
        hint: String = "",
        hover: Bool = false,
        destination: UploadDestination = .attachments,
        route: String = "/upload",
        id: String? = nil,
        nameTemplate: UploadNameTemplate? = nil,
        headers: [String: String] = [:],
        inputAttributes: [ElementAttribute] = [.flag(.hidden)],
        onComplete: OutcomeHandler? = nil
    ) {
        self.title = title
        self.hint = hint
        self.hover = hover
        self.destination = destination
        self.route = route
        self.id = id
        self.nameTemplate = nameTemplate
        self.headers = headers
        self.inputAttributes = inputAttributes
        self.onComplete = onComplete
    }

    public var body: some View {
        // the declared event is what keeps a DOM click from being routed as
        // one: the engine delivers only the event a component declares, and
        // this component's event is the one its transport dispatches. the id
        // is a component id, never an element id, so it rides `declaredRouting`;
        // an outcome handler owns the completion binding instead, so the
        // declared pair is omitted when one is present.
        //
        // the id itself always reaches `UploadZone`: it settles both the `id=`
        // the root renders and the component id the completion binding routes
        // under, so a zone keeps its identity when an outcome handler replaces
        // the declared pair.
        UploadZone(
            id: id,
            class: ClassName(SheetClass.dropzone.css + (hover ? " " + SheetClass.dropzoneHover.css : "")),
            destination: destination,
            route: route,
            nameTemplate: nameTemplate,
            declaredRouting: onComplete == nil ? id.map { ($0, HTMLEvent.custom("upload-complete")) } : nil,
            headers: headers,
            inputAttributes: inputAttributes,
            onCompleteOutcome: onComplete
        ) {
            Element(.div, [.sheetClass(SheetClass.fileDropIcon), .aria([.hidden(.yes)])]) {
                Text("⇪")
            }
            Element(.div, [.sheetClass(SheetClass.fileDropTitle)]) {
                Text(title)
            }
            if !hint.isEmpty {
                Element(.div, [.sheetClass(SheetClass.fileDropHint)]) {
                    Text(hint)
                }
            }
        }
    }
}

// MARK: WebUI Signature
/// a signature capture pad.
public struct WebUISignature: View {
    public let label: String
    public init(_ label: String = WebUIStrings.english.signHere) { self.label = label }

    public var body: some View {
        // the pad is a real stroke surface (d8): a canvas the graphics shim binds
        // to pointer capture, coalesced samples and stylus pressure. the canvas
        // ships transparent, so the ruled baseline stays the sheet's background;
        // `data-webui-gfx` is what makes the engine lazy-load `webui-abi-gfx.js`
        // for this page, and the two tool buttons are the shim's actions.
        Element(.div, [.sheetClass(SheetClass.sigpad)]) {
            Element(.canvas, [
                .sheetClass(SheetClass.sigpadCanvas),
                .data(name: "webui-gfx", value: "signature"),
                .custom(name: "width", value: "520"),
                .custom(name: "height", value: "128"),
                .role(.img),
                .aria([.label(label)]),
            ])
            Element(.div, [.sheetClass(SheetClass.sigpadTools)]) {
                Element(.button, [
                    .class(ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css + " " + SheetClass.buttonSm.css)),
                    .type("button"),
                    .data(name: "gfx-action", value: "signature-clear"),
                ]) {
                    Text(RenderContext.currentStrings.clear)
                }
                Element(.button, [
                    .class(ClassName(SheetClass.button.css + " " + SheetClass.buttonGhost.css + " " + SheetClass.buttonSm.css)),
                    .type("button"),
                    .data(name: "gfx-action", value: "signature-export"),
                ]) {
                    Text("Export PNG")
                }
            }
        }
    }
}

// MARK: WebUI Inline Edit
/// the outcome a save answers with; the editing form's named input text
/// (`event.string(<input name>)`, else `event.value ?? ""`) on form submit.
public typealias InlineEditSaveHandler = @Sendable (String) async throws -> HandlerOutcome

/// an editable inline value with idle/editing/saved states.
public struct WebUIInlineEdit: View {

    public let value: String
    public let state: EditState
    public let error: Bool
    /// stable id; when set with `onSave` the root carries `data-editing` while
    /// editing and the editing `<form>`'s `submit` is wired to `onSave` (no click
    /// wiring); save is the submit (`<id>-save`), cancel a reset (`<id>-cancel`).
    public let id: String?
    /// the editing `<input>`'s accessible name (`aria-label`). nil emits no
    /// label; pass the edited field's name so the input is not unlabelled
    /// (E6: every input carries an accessible name).
    public let ariaLabel: String?
    /// the save handler answers with the edited value read from the editing
    /// form's named input on submit (WA-16: submit carries named fields).
    public let onSave: InlineEditSaveHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?

    /// this component's own class for a shared edit state — same three values,
    /// same bytes.
    private static func classFor(_ state: EditState) -> String {
        switch state {
            case .idle: return " " + SheetClass.inlineEditIdle.css
            case .editing: return " " + SheetClass.inlineEditEditing2.css
            case .saved: return " " + SheetClass.inlineEditSaved.css
        }
    }

    public init(_ value: String, state: EditState = .idle, error: Bool = false,
                id: String? = nil, ariaLabel: String? = nil, onSave: InlineEditSaveHandler? = nil) {
        self.value = value; self.state = state; self.error = error
        self.id = id; self.ariaLabel = ariaLabel; self.onSave = onSave
        self.identity = nil
    }

    /// the typed door: a declaration site names the root, the save and the cancel.
    public init(_ value: String, state: EditState = .idle, error: Bool = false,
                id: ElementID, ariaLabel: String? = nil, onSave: InlineEditSaveHandler? = nil) {
        self.value = value; self.state = state; self.error = error
        self.id = id.domID; self.ariaLabel = ariaLabel; self.onSave = onSave
        self.identity = .token(id.token)
    }

    /// the identity the root and its two buttons derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onSave != nil)
    }

    public var body: some View {
        // WA-16: the inline-edit cycle is server-driven. the root carries the
        // server's `data-editing` marker while the phase is editing (no client
        // toggle, no `data-inline-edit` marker); the editing block is a form
        // whose submit carries the input's named value to `onSave` (a click
        // payload names no value — the submit payload is the form's named
        // fields); the check is the form's submit and the cancel is a native
        // reset button that restores the input to the server-rendered value.
        // the editing input carries the core `data-focus-on-appear` marker, so
        // the idle → editing patch lands focus in it.
        var rootAttributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.inlineEdit.css + Self.classFor(state) + (error ? " " + SheetClass.inlineEditError.css : ""))),
        ]
        if let rootIdentity { rootAttributes.append(rootIdentity.idAttribute) }
        if state == .editing {
            rootAttributes.append(.behavior(name: "data-editing", value: ""))
        }

        let inputIdentity = rootIdentity?.child("input")
        let inputName = inputIdentity?.spelling ?? "inline-edit"

        var saveAttributes: [ElementAttribute] = [
            .sheetClass(SheetClass.inlineEditCheck),
            .type("submit"),
        ]
        let save = rootIdentity?.child("save")
        if let save { saveAttributes.append(save.idAttribute) }
        saveAttributes.append(.aria([.label(RenderContext.currentStrings.save)]))

        var cancelAttributes: [ElementAttribute] = [
            .sheetClass(SheetClass.inlineEditPencil),
            .type("reset"),
        ]
        if let cancel = rootIdentity?.child("cancel") { cancelAttributes.append(cancel.idAttribute) }
        cancelAttributes.append(.aria([.label(RenderContext.currentStrings.cancel)]))

        // the editing input carries a stable identity: the root identity's
        // `input` child when the component is named (`<id>-input`), else the
        // shared `inline-edit` name. the clean morph's control-key pass reads the
        // input's `id` first and a form scope's `name` second, so each named
        // row keeps its own value across a patch and two rows never collide.
        var inputAttributes: [ElementAttribute] = [
            .class(ClassName(SheetClass.inlineEditInput.css + (error ? " " + ExtrasFormClass.inlineEditInputError.token : ""))),
        ]
        if let inputIdentity { inputAttributes.append(inputIdentity.idAttribute) }
        inputAttributes.append(.name(inputName))
        inputAttributes.append(.value(value))
        if let ariaLabel { inputAttributes.append(.aria([.label(ariaLabel)])) }
        inputAttributes.append(.behavior(FocusOnAppear()))

        var formAttributes: [ElementAttribute] = []
        if let save, let onSave {
            formAttributes += save.wiring(.submit, { event in
                try await onSave(event.string(inputName) ?? event.value ?? "")
            })
        }

        return Element(.div, rootAttributes) {
            Element(.div, [.sheetClass(SheetClass.inlineEditValue)]) {
                Text(value)
                Element(.span, [
                    .sheetClass(SheetClass.inlineEditPencil),
                    .aria([.hidden(.yes)]),
                ]) {
                    Text("✎")
                }
            }
            if state == .editing {
                Element(.form, formAttributes) {
                    Element(.div, [.sheetClass(SheetClass.inlineEditEditing)]) {
                        VoidElement(.input, inputAttributes)
                        // the check saves through the form's submit handler; the
                        // cancel is a native reset (it discards the draft without
                        // a round trip).
                        Element(.div, [.sheetClass(SheetClass.inlineEditActions)]) {
                            Element(.button, saveAttributes) { Text("✓") }
                            Element(.button, cancelAttributes) { Text("✕") }
                        }
                    }
                }
            }
        }
    }
}

// MARK: WebUI Masked
/// a masked input with a prefix marker.
public struct WebUIMasked: View {
    public let value: String
    public let prefix: String?
    public let masked: Bool
    public init(_ value: String, prefix: String? = nil, masked: Bool = true) { self.value = value; self.prefix = prefix; self.masked = masked }

    public var body: some View {
        let display = masked ? String(repeating: "•", count: value.count) : value
        return Element(.div, [.sheetClass(SheetClass.masked)]) {
            if let prefix { Element(.span, [.sheetClass(SheetClass.maskedPrefix)]) { Text(prefix) } }
            VoidElement(.input, [
                .type("text"),
                .value(display),
                .aria([.label(RenderContext.currentStrings.maskedValue)]),
            ])
            Element(.span, [
                .sheetClass(SheetClass.maskedCaret),
                .aria([.hidden(.yes)]),
            ])
        }
    }
}

// MARK: WebUI Rating
/// a star rating.
public struct WebUIRating: View {
    public let value: Double
    public let max: Int
    public let size: ControlSize
    public let heart: Bool
    public let showValue: Bool
    /// stable id; when set with `onChange` the root div self-wires
    /// (`targetId == "<id>"`, event `.click`); each star gets
    /// `id == "<id>-star-<index>"` (1-based).
    public let id: String?
    public let onChange: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " " + SheetClass.ratingSm.css
            case .md: return ""
            case .lg: return " " + SheetClass.ratingLg.css
            case .xl: return " " + ExtrasFormClass.ratingXl.token
        }
    }

    public init(_ value: Double, max: Int = 5, size: ControlSize = .md, heart: Bool = false, showValue: Bool = false,
                id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.value = value; self.max = max; self.size = size; self.heart = heart; self.showValue = showValue
        self.id = id; self.onChange = onChange
        self.identity = nil
    }

    /// the typed door: a declaration site names the root and its stars.
    public init(_ value: Double, max: Int = 5, size: ControlSize = .md, heart: Bool = false, showValue: Bool = false,
                id: ElementID, onChange: OutcomeHandler? = nil) {
        self.value = value; self.max = max; self.size = size; self.heart = heart; self.showValue = showValue
        self.id = id.domID; self.onChange = onChange
        self.identity = .token(id.token)
    }

    /// the identity the root and its stars derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onChange != nil)
    }

    public var body: some View {
        let full = Int(value)
        var classes = SheetClass.rating.css + Self.classFor(size)
        if heart { classes += " " + SheetClass.ratingHeart.css }
        if full > 0 { classes += " " + SheetClass.ratingFilled.css }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onChange) }
        attributes.append(.role(.img))
        attributes.append(.aria([.label(RenderContext.currentStrings.ratingValue(value, max))]))
        return Element(.div, attributes) {
            (1...max).map { starIndex in
                let filled = starIndex <= full
                var star: [ElementAttribute] = [
                    .class(ClassName(SheetClass.ratingStar.css + (filled ? " " + ExtrasFormClass.ratingStarFilled.token : ""))),
                ]
                if let starID = rootIdentity?.child("star", starIndex) { star.append(starID.idAttribute) }
                star.append(.aria([.hidden(.yes)]))
                return Element(.span, star) { Text(heart ? "♥" : "★") }
            }
            if showValue {
                Element(.span, [.sheetClass(SheetClass.ratingValue)]) { Text("\(value)") }
            }
        }
    }
}

// MARK: WebUI Tag
/// an inline tag/label.
public struct WebUITag: View {
    /// the tag's ONE appearance axis — eight discrete named appearances whose
    /// sheet classes CONFLICT (they set the same `background`/`border-color`/
    /// `color` properties), so there is nothing to split along. renamed from
    /// `Variant`.
    public enum Appearance: String, Sendable { case solid = " tag--solid", outlined = " tag--outlined", ghost = " tag--ghost",
        primary = " tag--primary", success = " tag--success", warning = " tag--warning", danger = " tag--danger", info = " tag--info" }

    public let label: String
    public let appearance: Appearance
    public let removable: Bool
    public let clickable: Bool
    public let count: Int?
    public let icon: IconName?
    /// stable id; when set with `onRemove` the root span self-wires
    /// (`targetId == "<id>"`, event `.click`); the remove button gets
    /// `id == "<id>-remove"`.
    public let id: String?
    public let onRemove: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    public init(_ label: String, appearance: Appearance = .solid, removable: Bool = false, clickable: Bool = false,
                count: Int? = nil, icon: IconName? = nil,
                id: String? = nil, onRemove: OutcomeHandler? = nil) {
        self.label = label; self.appearance = appearance; self.removable = removable
        self.clickable = clickable; self.count = count; self.icon = icon
        self.id = id; self.onRemove = onRemove
        self.identity = nil
    }

    /// the typed door: a declaration site names the root and the remove button.
    public init(_ label: String, appearance: Appearance = .solid, removable: Bool = false, clickable: Bool = false,
                count: Int? = nil, icon: IconName? = nil,
                id: ElementID, onRemove: OutcomeHandler? = nil) {
        self.label = label; self.appearance = appearance; self.removable = removable
        self.clickable = clickable; self.count = count; self.icon = icon
        self.id = id.domID; self.onRemove = onRemove
        self.identity = .token(id.token)
    }

    /// the identity the root and the remove button derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onRemove != nil)
    }

    public var body: some View {
        var classes = SheetClass.tag.css + appearance.rawValue
        if clickable { classes += " " + SheetClass.tagClickable.css }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onRemove) }
        var removeAttributes: [ElementAttribute] = [.sheetClass(SheetClass.tagRemove)]
        if let remove = rootIdentity?.child("remove") { removeAttributes.append(remove.idAttribute) }
        removeAttributes.append(.aria([.label(RenderContext.currentStrings.removeItem(label))]))
        return Element(.span, attributes) {
            if let icon {
                Element(.span, [.sheetClass(SheetClass.tagIcon)]) { WebUIIcon(icon, size: .small) }
            }
            Element(.span, [.class(ClassName(ExtrasFormClass.tagLabel))]) { Text(label) }
            if let count {
                Element(.span, [.sheetClass(SheetClass.tagCount)]) { Text(String(count)) }
            }
            if removable {
                Element(.button, removeAttributes) { Text("×") }
            }
        }
    }
}

// MARK: WebUI Chip Input
/// a chip-in-array input.
public struct WebUIChipInput: View {
    public let chips: [String]
    public let placeholder: String
    /// stable id; when set with `onChange` the root div self-wires
    /// (`targetId == "<id>"`, event `.click`); each remove button gets
    /// `id == "<id>-chip-<index>"`.
    public let id: String?
    public let onChange: OutcomeHandler?
    /// the identity a typed door named; see ``ExtrasIdentity``.
    private let identity: ExtrasIdentity?
    public init(chips: [String], placeholder: String = WebUIStrings.english.typeAndPressEnter,
                id: String? = nil, onChange: OutcomeHandler? = nil) {
        self.chips = chips; self.placeholder = placeholder
        self.id = id; self.onChange = onChange
        self.identity = nil
    }

    /// the typed door: a declaration site names the root and the remove buttons.
    public init(chips: [String], placeholder: String = WebUIStrings.english.typeAndPressEnter,
                id: ElementID, onChange: OutcomeHandler? = nil) {
        self.chips = chips; self.placeholder = placeholder
        self.id = id.domID; self.onChange = onChange
        self.identity = .token(id.token)
    }

    /// the identity the root and the remove buttons derive their ids from.
    private var rootIdentity: ExtrasIdentity? {
        identity ?? ExtrasIdentity.root(id, wired: onChange != nil)
    }

    public var body: some View {
        var attributes: [ElementAttribute] = [.sheetClass(SheetClass.chipInput)]
        if let rootIdentity { attributes += rootIdentity.wiring(.click, onChange) }
        return Element(.div, attributes) {
            chips.enumerated().map { chipIndex, chip in
                var removeAttributes: [ElementAttribute] = [.sheetClass(SheetClass.chipRemove)]
                if let remove = rootIdentity?.child("chip", chipIndex) { removeAttributes.append(remove.idAttribute) }
                removeAttributes.append(.aria([.label(RenderContext.currentStrings.remove)]))
                return Element(.span, [.class(ClassName(SheetClass.chip.css + " " + SheetClass.chipSm.css + " " + SheetClass.chipPrimary.css))]) {
                    Text(chip)
                    Element(.button, removeAttributes) { Text("×") }
                }
            }
            VoidElement(.input, [.type("text"), .placeholder(placeholder)])
        }
    }
}

// MARK: WebUI Card Input
/// a payment-card input with brand detection and preview.
public struct WebUICardInput: View {

    public let number: String
    public let holder: String
    public let brand: WebUIDesignSystem.Brand?

    /// this component's own class for a shared brand — the 1.x raw values were
    /// class fragments, so the map carries them; `discover` forwards the pattern.
    private static func classFor(_ brand: WebUIDesignSystem.Brand) -> String {
        switch brand {
            case .visa: return " " + SheetClass.cardInputBrandIconVisa.css
            case .mc: return " " + SheetClass.cardInputBrandIconMc.css
            case .amex: return " " + SheetClass.cardInputBrandIconAmex.css
            case .discover: return " " + ExtrasFormClass.cardInputBrandIconDiscover.token
        }
    }

    /// the identity a typed door named, when one did: the two label/field pairs
    /// derive from it. `nil` keeps the bytes a caller that named no id gets —
    /// the labels and inputs carry no id, exactly as before the door existed.
    private let identity: ExtrasIdentity?

    public init(number: String, holder: String, brand: WebUIDesignSystem.Brand? = nil, id: ElementID? = nil) {
        self.number = number; self.holder = holder; self.brand = brand
        self.identity = id.map { .token($0.token) }
    }

    /// the card-number field's identity.
    private var numberField: ExtrasIdentity? { identity?.child("number") }
    /// the card-holder field's identity.
    private var holderField: ExtrasIdentity? { identity?.child("holder") }

    /// a field row's label: the `for=` reference when the field has an identity.
    private static func labelAttributes(_ field: ExtrasIdentity?) -> [ElementAttribute] {
        guard let field else { return [] }
        return [field.forAttribute]
    }

    /// a field row's input: its `id=` (when named), then the sheet's class and the value.
    private static func fieldAttributes(_ field: ExtrasIdentity?, value: String) -> [ElementAttribute] {
        var attributes: [ElementAttribute] = []
        if let field { attributes.append(field.idAttribute) }
        attributes.append(.sheetClass(SheetClass.input))
        attributes.append(.value(value))
        return attributes
    }

    public var body: some View {
        Element(.div, [.sheetClass(SheetClass.cardInput)]) {
            Element(.div, [.sheetClass(SheetClass.cardInputRow)]) {
                Element(.div, [.sheetClass(SheetClass.cardInputPreview)]) {
                    Element(.span, [.sheetClass(SheetClass.cardInputChip)])
                    Element(.span, [.sheetClass(SheetClass.cardInputNumber)]) { Text(number) }
                    Element(.span, [.sheetClass(SheetClass.cardInputHolder)]) { Text(holder) }
                    if let brand {
                        Element(.span, [.class(ClassName(SheetClass.cardInputBrandIcon.css + Self.classFor(brand)))])
                    }
                }
            }
            Element(.div, [.sheetClass(SheetClass.cardInputRow)]) {
                Element(.div, [.sheetClass(SheetClass.cardInputField)]) {
                    Element(.label, Self.labelAttributes(numberField)) { Text(RenderContext.currentStrings.cardNumber) }
                    VoidElement(.input, Self.fieldAttributes(numberField, value: number))
                }
            }
            Element(.div, [.sheetClass(SheetClass.cardInputRow)]) {
                Element(.div, [.sheetClass(SheetClass.cardInputField)]) {
                    Element(.label, Self.labelAttributes(holderField)) { Text(RenderContext.currentStrings.cardHolder) }
                    VoidElement(.input, Self.fieldAttributes(holderField, value: holder))
                }
            }
        }
    }
}

// MARK: WebUI Input Group
/// an input with affixes inside one field box: a leading glyph, a leading text
/// (currency, protocol) and a trailing text (unit, domain, or the error note).
/// the sheet styles the container as `input--with-affix` around a bare
/// `input__el`, so the box, focus ring and state colours come from the shared
/// `.input` rules rather than a parallel set.
public struct WebUIInputGroup: View {
    public let placeholder: String
    /// text before the field. rendered in the muted prefix tone.
    public let prefix: String?
    /// glyph before the field, rendered outside the input itself.
    public let icon: IconName?
    /// text after the field. turns danger-coloured in the error state.
    public let suffix: String?
    public let type: InputType
    public let state: ValidationState
    public let name: String?
    public let id: String?
    public let value: String?
    public let disabled: Bool
    /// the input's accessible name (aria-label) when the caller has no
    /// wrapping <label> to lean on; rendered through the typed aria surface.
    public let ariaLabel: String?

    /// this component's own class for a shared validation state — the sheet's
    /// bytes are unchanged, `none`'s empty string included. (this is why
    /// a shared `ValidationState` on its own is not enough:
    /// the raw value stopped being a class fragment, so every reader of it had
    /// to move to a `classFor` map.)
    private static func classFor(_ state: ValidationState) -> String {
        switch state {
            case .none: return ""
            case .success: return SheetClass.inputSuccess.css
            case .warning: return SheetClass.inputWarning.css
            case .error: return SheetClass.inputError.css
        }
    }

    public init(
        placeholder: String = "",
        prefix: String? = nil,
        icon: IconName? = nil,
        suffix: String? = nil,
        type: InputType = .text,
        state: ValidationState = .none,
        name: String? = nil,
        id: String? = nil,
        value: String? = nil,
        disabled: Bool = false,
        ariaLabel: String? = nil
    ) {
        self.placeholder = placeholder
        self.prefix = prefix
        self.icon = icon
        self.suffix = suffix
        self.type = type
        self.state = state
        self.name = name
        self.id = id
        self.value = value
        self.disabled = disabled
        self.ariaLabel = ariaLabel
    }

    public var body: some View {
        var classes = SheetClass.input.css + " " + SheetClass.inputWithAffix.css
        let stateClass = Self.classFor(state)
        if !stateClass.isEmpty { classes += " \(stateClass)" }

        var inputAttributes: [ElementAttribute] = [
            .sheetClass(SheetClass.inputEl),
            .type(type.rawValue),
        ]
        if let id { inputAttributes.append(.id(id)) }
        if let ariaLabel { inputAttributes.append(.aria([.label(ariaLabel)])) }
        if let name { inputAttributes.append(.name(name)) }
        inputAttributes.append(.placeholder(placeholder))
        if let value { inputAttributes.append(.value(value)) }
        if state == .error { inputAttributes.append(.aria([.invalid(true)])) }
        if disabled { inputAttributes.append(.flag(.disabled)) }

        return Element(.div, [.class(ClassName(classes))]) {
            if let icon {
                Element(.span, [.class(ClassName(SheetClass.inputAffix.css + " " + SheetClass.inputAffixLeft.css))]) {
                    WebUIIcon(icon, size: .small)
                }
            }
            if let prefix {
                Element(.span, [.sheetClass(SheetClass.inputPrefix)]) { Text(prefix) }
            }
            VoidElement(.input, inputAttributes)
            if let suffix {
                Element(.span, [
                    .class(ClassName(state == .error ? SheetClass.inputSuffix.css + " " + SheetClass.inputSuffixError.css : SheetClass.inputSuffix.css)),
                ]) {
                    Text(suffix)
                }
            }
        }
    }
}
