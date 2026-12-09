import WebUI

// ============================================================================
// MARK: - Forms & input extras
// ============================================================================

// MARK: WebUI Slider
/// a range slider with fill, thumb, ticks, and labels.
@available(*, deprecated, message: "use Slider(value:in:step:) with .controlSize(_:)")
public struct WebUISlider: View {
    public let value: Double
    public let min: Double
    public let max: Double
    public let size: ControlSize
    public let vertical: Bool
    public let showLabels: Bool
    public let minLabel: String
    public let maxLabel: String
    /// stable id; when set with `onChange` the range input self-wires
    /// (`targetId == "<id>-input"`, event `.input`).
    public let id: String?
    public let onChange: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " slider--sm"
            case .md: return ""
            case .lg: return " slider--lg"
            case .xl: return " slider--xl"
        }
    }

    public init(_ value: Double, min: Double = 0, max: Double = 100, size: ControlSize = .md,
                vertical: Bool = false, showLabels: Bool = false, minLabel: String = "", maxLabel: String = "",
                id: String? = nil, onChange: EventHandler? = nil) {
        self.value = value; self.min = min; self.max = max; self.size = size
        self.vertical = vertical; self.showLabels = showLabels; self.minLabel = minLabel; self.maxLabel = maxLabel
        self.id = id; self.onChange = onChange
    }

    public var body: some View {
        let range = Swift.max(self.max - self.min, 1e-9)
        let pct = Swift.min(Swift.max((self.max - self.min) / range * 100.0, 0), 100)
        var inputAttributes: [ElementAttribute] = [
            .type("range"),
            .class(ClassName("slider__input")),
        ]
        if let id { inputAttributes.append(.id("\(id)-input")) }
        inputAttributes.append(contentsOf: [
            .min("\(min)"),
            .max("\(max)"),
            .value("\(value)"),
            .aria([.valuenowDouble(value)]),
        ])
        if let id {
            inputAttributes += wiredControlAttributeList(id: "\(id)-input", event: .input, handler: onChange)
        }
        return Element(.div, [
            .class(ClassName("slider\(Self.classFor(size))\(vertical ? " slider--vertical" : "")")),
        ]) {
            VoidElement(.input, inputAttributes)
            Element(.div, [.class(ClassName("slider__track"))]) {
                Element(.div, [
                    .class(ClassName("slider__fill")),
                    .custom(name: "style", value: "width:\(webuiFixedPoint(pct, places: 2))%"),
                ])
                Element(.span, [
                    .class(ClassName("slider__thumb")),
                    .custom(name: "style", value: "left:\(webuiFixedPoint(pct, places: 2))%"),
                ])
            }
            Element(.div, [.class(ClassName("slider__ticks"))]) {
                (0..<11).map { _ in Element(.span, [.class(ClassName("slider__tick"))]) }
            }
            if showLabels {
                Element(.div, [.class(ClassName("slider__labels"))]) {
                    Element(.span) { Text(minLabel.isEmpty ? "\(min)" : minLabel) }
                    Element(.span) { Text(maxLabel.isEmpty ? "\(max)" : maxLabel) }
                }
            }
        }
    }
}

// MARK: WebUI Toggle
/// a switch control with label.
@available(*, deprecated, message: "use Toggle(_:isOn:) with .toggleStyle(.switch)")
public struct WebUIToggle: View {
    public let label: String
    public let checked: Bool
    public let size: ControlSize
    public let labelLeft: Bool
    public let loading: Bool
    public let disabled: Bool
    /// stable id; when set with `onChange` the checkbox input self-wires
    /// (`targetId == "<id>-input"`, event `.change`).
    public let id: String?
    public let onChange: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " toggle--sm"
            case .md: return ""
            case .lg: return " toggle--lg"
            case .xl: return " toggle--xl"
        }
    }

    public init(_ label: String = "", checked: Bool = false, size: ControlSize = .md,
                labelLeft: Bool = false, loading: Bool = false, disabled: Bool = false,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.label = label; self.checked = checked; self.size = size
        self.labelLeft = labelLeft; self.loading = loading; self.disabled = disabled
        self.id = id; self.onChange = onChange
    }

    public var body: some View {
        var classes = "toggle\(Self.classFor(size))"
        if labelLeft { classes += " toggle--label-left" }
        if loading { classes += " toggle--loading" }
        if disabled { classes += " toggle--disabled" }

        // the input id is the derived one (`<id>-input`), and the routing pair
        // carries that same id: the handler reads the whole event, so it goes
        // through an explicit binding rather than the switch's Bool door.
        var binding: ControlBinding?
        if let id, let onChange {
            binding = ControlBinding(id: ComponentID("\(id)-input"), event: .change, outcome: { event in
                .fragments(await onChange(event))
            })
        }

        var caption = ViewNode.empty
        if !label.isEmpty {
            caption = Element(.span, [.class(ClassName("toggle__label"))]) { Text(label) }.viewNode
        }

        return Toggle(
            id: id.map { "\($0)-input" },
            isOn: checked,
            disabled: disabled,
            labelClass: ClassName(classes),
            trackClass: ClassName("toggle__track"),
            knobClass: ClassName("toggle__thumb"),
            inputClass: ClassName("toggle__input"),
            noRestore: false,
            caption: caption,
            captionLeading: labelLeft,
            control: binding
        )
    }
}

// MARK: WebUI Stepper
/// a numeric stepper with +/− buttons.
@available(*, deprecated, message: "use Stepper(_:value:in:size:id:onChange:)")
public struct WebUIStepper: View {
    public let value: Int
    public let size: ControlSize
    /// stable container id; when set with `onChange` the +/− buttons
    /// self-wire (`targetId == "<id>-inc" | "<id>-dec"`).
    public let id: String?
    public let onChange: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " stepper--sm"
            case .md: return ""
            case .lg: return " stepper--lg"
            case .xl: return " stepper--xl"
        }
    }

    public init(_ value: Int, size: ControlSize = .md, id: String? = nil, onChange: EventHandler? = nil) {
        self.value = value; self.size = size; self.id = id; self.onChange = onChange
    }

    public var body: some View {
        Stepper(value, size: size, id: id, onChange: onChange)
    }
}

// MARK: WebUI OTP
/// a one-time-code input with per-digit cells.
public struct WebUIOTP: View {
    public let length: Int
    public let value: [Int]?
    public let size: ControlSize
    public let error: Bool
    /// stable id; when set with `onChange` each digit cell self-wires
    /// (`targetId == "<id>-cell-<index>"`, event `.input`).
    public let id: String?
    public let onChange: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " otp--sm"
            case .md: return ""
            case .lg: return " otp--lg"
            case .xl: return " otp--xl"
        }
    }

    public init(length: Int = 6, value: [Int]? = nil, size: ControlSize = .md, error: Bool = false,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.length = length; self.value = value; self.size = size; self.error = error
        self.id = id; self.onChange = onChange
    }

    /// one cell's attributes, in the order the 1.x renderer emitted them.
    /// the value is the only byte that moved: the old renderer spelled
    /// `value="1""` (a stray quote after the value), which is not representable
    /// through a typed attribute and is not valid html either.
    private func cellAttributes(index i: Int, digits: [Int]) -> [ElementAttribute] {
        let filled = i < digits.count
        var attributes: [ElementAttribute] = [
            .class(ClassName("otp__cell\(filled ? " otp__cell--filled" : "")\(i == digits.count ? " otp__cell--active" : "")")),
        ]
        if let id { attributes.append(.id("\(id)-cell-\(i)")) }
        attributes.append(.type("text"))
        attributes.append(.inputmode("numeric"))
        attributes.append(.maxlength(1))
        attributes.append(.value(filled ? "\(digits[i])" : ""))
        attributes.append(.aria([.label(RenderContext.currentStrings.digit(i + 1))]))
        if let id {
            attributes.append(contentsOf: wiredControlAttributeList(
                id: "\(id)-cell-\(i)", event: .input, handler: onChange
            ))
        }
        return attributes
    }

    public var body: some View {
        let digits = value ?? []
        let rootAttributes: [ElementAttribute] = [
            .class(ClassName("otp\(Self.classFor(size))\(error ? " otp--error" : "")")),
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
    public struct Recovery: Sendable { public let code: String
        public init(_ code: String) { self.code = code } }
    public let recoveryCodes: [Recovery]
    public init(recoveryCodes: [Recovery] = []) { self.recoveryCodes = recoveryCodes }

    public var body: some View {
        Element(.div, [.class(ClassName("mfa"))]) {
            Element(.div, [.class(ClassName("mfa__qr"))]) {
                Element(.div, [.class(ClassName("qr"))]) {
                    Element(.div, [.class(ClassName("qr__code"))]) {
                        (0..<(11 * 11)).map { _ in Element(.span, [.class(ClassName("qr__cell"))]) }
                    }
                }
            }
            Element(.div, [.class(ClassName("mfa__steps"))]) {
                Element(.div, [.class(ClassName("mfa__step"))]) {
                    Element(.span, [.class(ClassName("mfa__step-label"))]) {
                        Text(RenderContext.currentStrings.scan)
                    }
                }
                Element(.div, [.class(ClassName("mfa__step mfa__step--current"))]) {
                    Element(.span, [.class(ClassName("mfa__step-label"))]) {
                        Text(RenderContext.currentStrings.enterCode)
                    }
                }
                Element(.div, [.class(ClassName("mfa__step"))]) {
                    Element(.span, [.class(ClassName("mfa__step-label"))]) {
                        Text(RenderContext.currentStrings.verify)
                    }
                }
            }
            Element(.div, [.class(ClassName("mfa__code"))]) {
                (0..<6).map { index in
                    Element(.span, [.class(ClassName("mfa__digit"))]) { Text(index < 2 ? "•" : "·") }
                }
            }
            if !recoveryCodes.isEmpty {
                Element(.div, [.class(ClassName("mfa__recovery"))]) {
                    recoveryCodes.map { recovery in
                        Element(.div, [.class(ClassName("mfa__recovery-item"))]) { Text(recovery.code) }
                    }
                }
            }
        }
    }
}

// MARK: WebUI Multi Select
/// a searchable multi-value select.
public struct WebUIMultiSelect: View {
    public struct Option: Sendable { public let label: String; public let selected: Bool
        public init(_ label: String, selected: Bool = false) { self.label = label; self.selected = selected } }
    public let options: [Option]
    public let placeholder: String
    /// stable id; when set with `onChange` the root div self-wires
    /// (`targetId == "<id>"`, event `.click`); each option gets
    /// `id == "<id>-opt-<index>"`.
    public let id: String?
    public let onChange: EventHandler?
    public init(options: [Option], placeholder: String = WebUIStrings.english.select,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.options = options; self.placeholder = placeholder
        self.id = id; self.onChange = onChange
    }

    public var body: some View {
        let selectedOptions = options.filter(\.selected)
        var attributes: [ElementAttribute] = [.class(ClassName("multiselect"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onChange) }
        return Element(.div, attributes) {
            Element(.button, [.class(ClassName("multiselect__trigger"))]) {
                if selectedOptions.isEmpty {
                    Element(.span, [.class(ClassName("multiselect__placeholder"))]) { Text(placeholder) }
                } else {
                    selectedOptions.map { option in
                        Element(.span, [.class(ClassName("chip chip--sm"))]) { Text(option.label) }
                    }
                    if selectedOptions.count > 2 {
                        Element(.span, [.class(ClassName("multiselect__more"))]) {
                            Text("+\(selectedOptions.count - 2)")
                        }
                    }
                }
                Element(.span, [.class(ClassName("multiselect__chevron"))]) { Text("▾") }
            }
            Element(.div, [.class(ClassName("multiselect__panel"))]) {
                Element(.div, [.class(ClassName("multiselect__search"))]) {
                    VoidElement(.input, [.type("search"), .placeholder(RenderContext.currentStrings.filter)])
                }
                options.enumerated().map { optIndex, option in
                    var row: [ElementAttribute] = [
                        .class(ClassName("multiselect__option" + (option.selected ? " multiselect__option--selected" : ""))),
                    ]
                    if let id { row.append(.id("\(id)-opt-\(optIndex)")) }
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
            case .success: return " validation--success"
            case .warning: return " validation--warning"
            case .error: return " validation--error"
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
            .class(ClassName("validation\(Self.classFor(state))")),
            .role(.status),
        ]) {
            Element(.span, [
                .class(ClassName("validation__icon")),
                .aria([.hidden(.yes)]),
            ]) {
                Text(Self.icon(for: state))
            }
            Element(.span, [.class(ClassName("validation__text"))]) { Text(message) }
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

    public init(
        _ title: String,
        hint: String = "",
        hover: Bool = false,
        destination: UploadDestination = .attachments,
        route: String = "/upload",
        id: String? = nil,
        nameTemplate: UploadNameTemplate? = nil
    ) {
        self.title = title
        self.hint = hint
        self.hover = hover
        self.destination = destination
        self.route = route
        self.id = id
        self.nameTemplate = nameTemplate
    }

    public var body: some View {
        // the declared event is what keeps a DOM click from being routed as
        // one: the engine delivers only the event a component declares, and
        // this component's event is the one its transport dispatches. the id
        // is a component id, never an element id, so it rides `declaredRouting`.
        UploadZone(
            class: ClassName("dropzone" + (hover ? " dropzone--hover" : "")),
            destination: destination,
            route: route,
            nameTemplate: nameTemplate,
            declaredRouting: id.map { ($0, HTMLEvent.custom("upload-complete")) },
            inputAttributes: [.custom(name: "style", value: "display:none")]
        ) {
            Element(.div, [.class(ClassName("file-drop__icon")), .aria([.hidden(.yes)])]) {
                Text("⇪")
            }
            Element(.div, [.class(ClassName("file-drop__title"))]) {
                Text(title)
            }
            if !hint.isEmpty {
                Element(.div, [.class(ClassName("file-drop__hint"))]) {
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
        Element(.div, [.class(ClassName("sigpad"))]) {
            Element(.canvas, [
                .class(ClassName("sigpad__canvas")),
                .data(name: "webui-gfx", value: "signature"),
                .custom(name: "width", value: "520"),
                .custom(name: "height", value: "128"),
                .role(.img),
                .aria([.label(label)]),
            ])
            Element(.div, [.class(ClassName("sigpad__tools"))]) {
                Element(.button, [
                    .class(ClassName("button button--ghost button--sm")),
                    .type("button"),
                    .data(name: "gfx-action", value: "signature-clear"),
                ]) {
                    Text(RenderContext.currentStrings.clear)
                }
                Element(.button, [
                    .class(ClassName("button button--ghost button--sm")),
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
/// an editable inline value with idle/editing/saved states.
public struct WebUIInlineEdit: View {

    public let value: String
    public let state: EditState
    public let error: Bool
    /// stable id; when set with `onSave` the root div self-wires
    /// (`targetId == "<id>"`, event `.click`); the save button gets
    /// `id == "<id>-save"` and cancel `<id>-cancel`.
    public let id: String?
    public let onSave: EventHandler?

    /// this component's own class for a shared edit state — same three values,
    /// same bytes.
    private static func classFor(_ state: EditState) -> String {
        switch state {
            case .idle: return " inline-edit--idle"
            case .editing: return " inline-edit--editing"
            case .saved: return " inline-edit--saved"
        }
    }

    public init(_ value: String, state: EditState = .idle, error: Bool = false,
                id: String? = nil, onSave: EventHandler? = nil) {
        self.value = value; self.state = state; self.error = error
        self.id = id; self.onSave = onSave
    }

    public var body: some View {
        // the check is the save control: the handler registers against
        // "<id>-save", never the root, so a click on the value display or the
        // cancel pencil cannot save an edit the reader meant to discard.
        // the save is a typed click (the form-submit door is the other allowed
        // shape, but this component has no <form> to submit from).
        var rootAttributes: [ElementAttribute] = [
            .class(ClassName("inline-edit\(Self.classFor(state))\(error ? " inline-edit--error" : "")")),
        ]
        if let id { rootAttributes.append(.id(id)) }
        rootAttributes.append(.behavior(InlineEdit()))

        var saveAttributes: [ElementAttribute] = [
            .class(ClassName("inline-edit__check")),
            .type("button"),
        ]
        if let id { saveAttributes.append(.id("\(id)-save")) }
        if let id {
            saveAttributes += wiredControlAttributeList(id: "\(id)-save", event: .click, handler: onSave)
        }
        saveAttributes.append(.aria([.label(RenderContext.currentStrings.save)]))

        var cancelAttributes: [ElementAttribute] = [
            .class(ClassName("inline-edit__pencil")),
            .type("button"),
        ]
        if let id { cancelAttributes.append(.id("\(id)-cancel")) }
        cancelAttributes.append(.aria([.label(RenderContext.currentStrings.cancel)]))

        return Element(.div, rootAttributes) {
            Element(.div, [.class(ClassName("inline-edit__value"))]) {
                Text(value)
                Element(.span, [
                    .class(ClassName("inline-edit__pencil")),
                    .aria([.hidden(.yes)]),
                ]) {
                    Text("✎")
                }
            }
            if state == .editing {
                Element(.div, [.class(ClassName("inline-edit__editing"))]) {
                    VoidElement(.input, [
                        .class(ClassName("inline-edit__input\(error ? " inline-edit__input--error" : "")")),
                        .value(value),
                    ])
                    // the check saves through its own typed handler; the cancel is
                    // explicitly a plain button — the engine's inline-edit binder
                    // reads it as the local cancel gesture.
                    Element(.div, [.class(ClassName("inline-edit__actions"))]) {
                        Element(.button, saveAttributes) { Text("✓") }
                        Element(.button, cancelAttributes) { Text("✕") }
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
        return Element(.div, [.class(ClassName("masked"))]) {
            if let prefix { Element(.span, [.class(ClassName("masked__prefix"))]) { Text(prefix) } }
            VoidElement(.input, [
                .type("text"),
                .value(display),
                .aria([.label(RenderContext.currentStrings.maskedValue)]),
            ])
            Element(.span, [
                .class(ClassName("masked__caret")),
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
    public let onChange: EventHandler?
    /// this component's own class for a shared size — the sheet's bytes are
    /// unchanged for sm/md/lg; xl forwards the same pattern (a theme can honor it).
    private static func classFor(_ size: ControlSize) -> String {
        switch size {
            case .sm: return " rating--sm"
            case .md: return ""
            case .lg: return " rating--lg"
            case .xl: return " rating--xl"
        }
    }

    public init(_ value: Double, max: Int = 5, size: ControlSize = .md, heart: Bool = false, showValue: Bool = false,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.value = value; self.max = max; self.size = size; self.heart = heart; self.showValue = showValue
        self.id = id; self.onChange = onChange
    }

    public var body: some View {
        let full = Int(value)
        var classes = "rating\(Self.classFor(size))"
        if heart { classes += " rating--heart" }
        if full > 0 { classes += " rating--filled" }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onChange) }
        attributes.append(.role(.img))
        attributes.append(.aria([.label(RenderContext.currentStrings.ratingValue(value, max))]))
        return Element(.div, attributes) {
            (1...max).map { starIndex in
                let filled = starIndex <= full
                var star: [ElementAttribute] = [
                    .class(ClassName("rating__star" + (filled ? " rating__star--filled" : ""))),
                ]
                if let id { star.append(.id("\(id)-star-\(starIndex)")) }
                star.append(.aria([.hidden(.yes)]))
                return Element(.span, star) { Text(heart ? "♥" : "★") }
            }
            if showValue {
                Element(.span, [.class(ClassName("rating__value"))]) { Text("\(value)") }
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
    public let onRemove: EventHandler?
    public init(_ label: String, appearance: Appearance = .solid, removable: Bool = false, clickable: Bool = false,
                count: Int? = nil, icon: IconName? = nil,
                id: String? = nil, onRemove: EventHandler? = nil) {
        self.label = label; self.appearance = appearance; self.removable = removable
        self.clickable = clickable; self.count = count; self.icon = icon
        self.id = id; self.onRemove = onRemove
    }

    public var body: some View {
        var classes = "tag\(appearance.rawValue)"
        if clickable { classes += " tag--clickable" }
        var attributes: [ElementAttribute] = [.class(ClassName(classes))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onRemove) }
        var removeAttributes: [ElementAttribute] = [.class(ClassName("tag__remove"))]
        if let id { removeAttributes.append(.id("\(id)-remove")) }
        removeAttributes.append(.aria([.label(RenderContext.currentStrings.removeItem(label))]))
        return Element(.span, attributes) {
            if let icon {
                Element(.span, [.class(ClassName("tag__icon"))]) { WebUIIcon(icon, size: .small) }
            }
            Element(.span, [.class(ClassName("tag__label"))]) { Text(label) }
            if let count {
                Element(.span, [.class(ClassName("tag__count"))]) { Text(String(count)) }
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
    public let onChange: EventHandler?
    public init(chips: [String], placeholder: String = WebUIStrings.english.typeAndPressEnter,
                id: String? = nil, onChange: EventHandler? = nil) {
        self.chips = chips; self.placeholder = placeholder
        self.id = id; self.onChange = onChange
    }

    public var body: some View {
        var attributes: [ElementAttribute] = [.class(ClassName("chip-input"))]
        if let id { attributes += wiredControlAttributeList(id: id, event: .click, handler: onChange) }
        return Element(.div, attributes) {
            chips.enumerated().map { chipIndex, chip in
                var removeAttributes: [ElementAttribute] = [.class(ClassName("chip__remove"))]
                if let id { removeAttributes.append(.id("\(id)-chip-\(chipIndex)")) }
                removeAttributes.append(.aria([.label(RenderContext.currentStrings.remove)]))
                return Element(.span, [.class(ClassName("chip chip--sm chip--primary"))]) {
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
            case .visa: return " card-input__brand-icon--visa"
            case .mc: return " card-input__brand-icon--mc"
            case .amex: return " card-input__brand-icon--amex"
            case .discover: return " card-input__brand-icon--discover"
        }
    }

    public init(number: String, holder: String, brand: WebUIDesignSystem.Brand? = nil) { self.number = number; self.holder = holder; self.brand = brand }

    public var body: some View {
        Element(.div, [.class(ClassName("card-input"))]) {
            Element(.div, [.class(ClassName("card-input__row"))]) {
                Element(.div, [.class(ClassName("card-input__preview"))]) {
                    Element(.span, [.class(ClassName("card-input__chip"))])
                    Element(.span, [.class(ClassName("card-input__number"))]) { Text(number) }
                    Element(.span, [.class(ClassName("card-input__holder"))]) { Text(holder) }
                    if let brand {
                        Element(.span, [.class(ClassName("card-input__brand-icon\(Self.classFor(brand))"))])
                    }
                }
            }
            Element(.div, [.class(ClassName("card-input__row"))]) {
                Element(.div, [.class(ClassName("card-input__field"))]) {
                    Element(.label) { Text(RenderContext.currentStrings.cardNumber) }
                    VoidElement(.input, [.class(ClassName("input")), .value(number)])
                }
            }
            Element(.div, [.class(ClassName("card-input__row"))]) {
                Element(.div, [.class(ClassName("card-input__field"))]) {
                    Element(.label) { Text(RenderContext.currentStrings.cardHolder) }
                    VoidElement(.input, [.class(ClassName("input")), .value(holder)])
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
    /// `WebUIInput.State` resolving to the shared type is not enough by itself:
    /// the raw value stopped being a class fragment, so every reader of it had
    /// to move to a `classFor` map.)
    private static func classFor(_ state: ValidationState) -> String {
        switch state {
            case .none: return ""
            case .success: return "input--success"
            case .warning: return "input--warning"
            case .error: return "input--error"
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
        var classes = "input input--with-affix"
        let stateClass = Self.classFor(state)
        if !stateClass.isEmpty { classes += " \(stateClass)" }

        var inputAttributes: [ElementAttribute] = [
            .class(ClassName("input__el")),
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
                Element(.span, [.class(ClassName("input__affix input__affix--left"))]) {
                    WebUIIcon(icon, size: .small)
                }
            }
            if let prefix {
                Element(.span, [.class(ClassName("input__prefix"))]) { Text(prefix) }
            }
            VoidElement(.input, inputAttributes)
            if let suffix {
                Element(.span, [
                    .class(ClassName(state == .error ? "input__suffix input__suffix--error" : "input__suffix")),
                ]) {
                    Text(suffix)
                }
            }
        }
    }
}


// MARK: WebUI Field
/// a labelled form row: a label (with an optional required marker, a
/// validation note and a counter on its row) above the control, and helper
/// text below it. the control is whatever the caller passes as content.
@available(*, deprecated, message: "use LabeledContent(label:controlID:required:note:noteKind:count:helper:helperIsError:content:)")
public struct WebUIField: View {
    public enum Note: String, Sendable {
        case neutral = ""
        case error = "field__hint--error"
        case success = "field__hint--success"
    }

    public let label: String?
    /// associates the label with the control (`for=`).
    public let controlID: String?
    public let required: Bool
    /// inline note on the label row.
    public let note: String?
    public let noteKind: Note
    /// right-aligned counter on the label row, e.g. "12 / 80".
    public let count: String?
    /// helper text under the control; tinted when `helperIsError`.
    public let helper: String?
    public let helperIsError: Bool
    public let children: ViewNode

    public init(
        label: String? = nil,
        controlID: String? = nil,
        required: Bool = false,
        note: String? = nil,
        noteKind: Note = .neutral,
        count: String? = nil,
        helper: String? = nil,
        helperIsError: Bool = false,
        @ViewBuilder content: () -> ViewNode
    ) {
        self.label = label
        self.controlID = controlID
        self.required = required
        self.note = note
        self.noteKind = noteKind
        self.count = count
        self.helper = helper
        self.helperIsError = helperIsError
        self.children = content()
    }

    public var body: some View {
        let kind: LabeledContent.Note
        switch noteKind {
            case .neutral: kind = .neutral
            case .error: kind = .error
            case .success: kind = .success
        }
        return LabeledContent(
            label: label,
            controlID: controlID,
            required: required,
            note: note,
            noteKind: kind,
            count: count,
            helper: helper,
            helperIsError: helperIsError,
            content: { children }
        )
    }
}

// MARK: WebUI Toggle Group
/// a row of independently toggleable filter chips (several may be active). single-select
/// segmentation is `WebUISegmentedControl`'s shape; this is the filter bar: the
/// sheet's `chip--filter` / `chip--filter-active` pair.
@available(*, deprecated, message: "use Toggle(_:isOn:) with .toggleStyle(.button) inside a ControlGroup")
public struct WebUIToggleGroup: View {
    public struct Option: Sendable {
        public let id: String
        public let label: String
        public let selected: Bool
        public init(_ id: String, _ label: String, selected: Bool = false) {
            self.id = id
            self.label = label
            self.selected = selected
        }
    }

    public let options: [Option]
    /// stable container id; when set with `onToggle` the group self-wires and
    /// each chip carries `id + "-opt-<index>"`, so the handler can tell which
    /// chip was clicked from `targetId`.
    public let id: String?
    public let onToggle: EventHandler?

    public init(options: [Option], id: String? = nil, onToggle: EventHandler? = nil) {
        self.options = options
        self.id = id
        self.onToggle = onToggle
    }

    public var body: some View {
        var attributes: [ElementAttribute] = [
            .custom(name: "style", value: "display: flex; flex-wrap: wrap; gap: var(--space-2)"),
        ]
        if let id { attributes.append(.id(id)) }
        attributes.append(.role(.group))
        if let id {
            attributes += wiredControlAttributeList(id: id, event: .click, handler: onToggle)
        }
        return Element(.div, attributes) {
            options.enumerated().map { optIndex, option in
                var chipAttributes: [ElementAttribute] = [
                    .type("button"),
                    .class(ClassName("chip chip--filter" + (option.selected ? " chip--filter-active" : ""))),
                ]
                if let id { chipAttributes.append(.id("\(id)-opt-\(optIndex)")) }
                if option.selected { chipAttributes.append(.aria([.pressed(.yes)])) }
                return Element(.button, chipAttributes) { Text(option.label) }
            }
        }
    }
}
