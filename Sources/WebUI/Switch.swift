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
//
// two typed doors ride beside the string one: `id: some DOMTarget` and
// `id: ElementID`. both settle the input's `id=` and the routing pair's
// `data-component-id` from one symbol, so the element the engine reports and
// the element a fragment patch replaces cannot disagree.

/// the headless switch: a checkbox inside a label, with the track and knob spans the caller styles.
///
/// deprecated in favour of ``Toggle``: the same slots ride `Toggle`'s headless
/// initializer, and `.toggleStyle(.switch)` selects the shape. this type is a
/// forwarder — the markup moved, byte for byte, into `Toggle`.
@available(*, deprecated, message: "use Toggle(…) with .toggleStyle(.switch)")
public struct Switch: ArenaBackedView {
	private let toggle: Toggle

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
		self.toggle = Toggle(
			id: id,
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	/// the typed door: one dom target names the input the control renders.
	public init(
		id: some DOMTarget,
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
		self.toggle = Toggle(
			id: id,
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	/// the typed door for an input named by a declaration site.
	public init(
		id: ElementID,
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
		self.toggle = Toggle(
			id: id,
			isOn: isOn,
			value: value,
			ariaLabel: ariaLabel,
			disabled: disabled,
			labelClass: labelClass,
			trackClass: trackClass,
			knobClass: knobClass,
			inputClass: inputClass,
			noRestore: noRestore,
			caption: caption,
			captionLeading: captionLeading,
			control: control,
			onChange: onChange
		)
	}

	public var viewNode: ViewNode { toggle.viewNode }
}
