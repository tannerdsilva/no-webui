// the headless switch.
//
// `Switch` is the whole control and nothing else: a `<label>` wrapping a
// checkbox, then a track span wrapping a knob span. zero css opinion — the
// caller names the label, track and knob classes (or none) and styles the
// shape the structure already describes.
//
// `data-no-restore` is always emitted. a patch replaces markup, and the
// engine's restore pass would put the reader's pre-patch checked state back
// over the state the server round-trip just delivered, so the marker is the
// control saying its state belongs to the round-trip instead.
//
// the emit order inside the input is fixed because a class-based switch reads
// it: `type`, `class`, `id`, `checked`, `disabled`, `value`, `aria-label`,
// `data-no-restore`, then the routing pair the arena appends last.
//
// the three slots a styled switch needs are opt-in and default to this file's
// own bytes: `inputClass` names the checkbox's own class (the `class` slot
// above), `noRestore: false` drops the restore marker for a control whose state
// is client-owned, and `caption`/`captionLeading` place one node beside the
// track — before the input or after it. `control` replaces the Bool door when a
// caller already holds the routing pair.
//
// `onChange` takes a Bool, never a String: the engine sends the checkbox's
// `checked` in the change payload, so the typed door reads `EventData.checked`
// instead of parsing the control's `value`.

/// the headless switch: a checkbox inside a label, with the track and knob spans the caller styles.
public struct Switch: ArenaBackedView {
	private let id: String?
	private let isOn: Bool
	private let value: String?
	private let ariaLabel: String?
	private let disabled: Bool
	private let labelClass: ClassName?
	private let trackClass: ClassName?
	private let knobClass: ClassName?
	private let inputClass: ClassName?
	private let noRestore: Bool
	private let caption: ViewNode
	private let captionLeading: Bool
	private let control: ControlBinding?
	private let onChange: (@Sendable (Bool) async throws -> Void)?

	public init(
		id: String? = nil,
		isOn: Bool,
		value: String? = nil,
		ariaLabel: String? = nil,
		disabled: Bool = false,
		labelClass: ClassName? = nil,
		trackClass: ClassName? = nil,
		knobClass: ClassName? = nil,
		inputClass: ClassName? = nil,
		noRestore: Bool = true,
		caption: ViewNode = .empty,
		captionLeading: Bool = false,
		control: ControlBinding? = nil,
		onChange: (@Sendable (Bool) async throws -> Void)? = nil
	) {
		self.id = id
		self.isOn = isOn
		self.value = value
		self.ariaLabel = ariaLabel
		self.disabled = disabled
		self.labelClass = labelClass
		self.trackClass = trackClass
		self.knobClass = knobClass
		self.inputClass = inputClass
		self.noRestore = noRestore
		self.caption = caption
		self.captionLeading = captionLeading
		self.control = control
		self.onChange = onChange
	}

	/// the caller's closure as the one binding this control carries: it routes
	/// under the switch's own `id` (the pass mints when there is none) and
	/// answers `.refresh`, like every other control door. the Bool is the
	/// event's `checked` field — never the control's `value` string.
	///
	/// an explicit `control` wins: it is the door for a caller that already
	/// holds the routing pair (a styled switch whose input id is derived, and
	/// whose handler reads the whole event).
	private var changeBinding: ControlBinding? {
		if let control { return control }
		return onChange.map { action in
			ControlBinding(id: id.map { ComponentID($0) }, event: .change, outcome: { event in
				try await action(event.checked ?? false)
				return .refresh
			})
		}
	}

	public var viewNode: ViewNode {
		var input: [ElementAttribute] = [.type("checkbox")]
		// the input's own class slot sits right after `type`: a class-based
		// switch pins `type`, `class`, `id`, then the state flags.
		if let inputClass { input.append(.class(inputClass)) }
		if let id { input.append(.id(id)) }
		if isOn { input.append(.flag(.checked)) }
		if disabled { input.append(.flag(.disabled)) }
		if let value { input.append(.value(value)) }
		if let ariaLabel { input.append(.aria([.label(ariaLabel)])) }
		if noRestore { input.append(.behavior(NoRestore())) }

		var label: [ElementAttribute] = []
		if let labelClass { label.append(.class(labelClass)) }
		var track: [ElementAttribute] = []
		if let trackClass { track.append(.class(trackClass)) }
		var knob: [ElementAttribute] = []
		if let knobClass { knob.append(.class(knobClass)) }

		return Element(.label, label) {
			if captionLeading { caption }
			VoidElement(.input, input, control: changeBinding)
			Element(.span, track) {
				Element(.span, knob) {}
			}
			if !captionLeading { caption }
		}.viewNode
	}
}
