// the control-role vocabulary: the class tokens the sheet actually declares for a
// button, a toggle, a picker and a progress view, plus the compact inheritance
// context a render pass threads through a subtree.
//
// every token here was measured against `designer/assets/design-system.css` — the
// 17 names below are the control selectors that file styles. that is the whole
// difference from the stringly surface it replaces: `"toggle--button"`, which the
// sheet never declared, was a class that rendered an unstyled control, and it now
// does not compile.

// MARK: - ControlClass

/// one control class token the design-system sheet declares.
///
/// the 17 cases are the measured control vocabulary. the sheet has no other
/// control selector, so this enum is closed: a control the sheet does not style is
/// a control the framework does not offer.
public enum ControlClass: String, Sendable, Hashable, CaseIterable {
	/// the bare button: layout and reset, no appearance colour.
	case button
	/// the primary call to action.
	case buttonPrimary = "button--primary"
	/// the secondary action beside a primary one.
	case buttonSecondary = "button--secondary"
	/// an outlined button.
	case buttonOutline = "button--outline"
	/// a chromeless button.
	case buttonGhost = "button--ghost"
	/// a destructive button.
	case buttonDanger = "button--danger"
	/// a confirming button.
	case buttonSuccess = "button--success"
	/// a button that needs attention without being destructive.
	case buttonWarning = "button--warning"
	/// the small size step.
	case buttonSmall = "button--sm"
	/// the large size step.
	case buttonLarge = "button--lg"
	/// a sliding switch.
	case toggle
	/// a drawn checkbox.
	case checkbox
	/// a dropdown select.
	case select
	/// a segmented control.
	case segmented
	/// a column of radios.
	case radioGroup = "radio-group"
	/// a horizontal progress bar.
	case progress
	/// a progress ring.
	case ring

	/// the class token exactly as the sheet spells it.
	public var cssClass: String { rawValue }

	/// the bit this token owns in a ``ControlClassSet``.
	///
	/// the index is a fact about the enum, so the set's 17 statics derive from here
	/// rather than repeating the numbering.
	public var bitIndex: UInt8 {
		switch self {
		case .button:          return 0
		case .buttonPrimary:   return 1
		case .buttonSecondary: return 2
		case .buttonOutline:   return 3
		case .buttonGhost:     return 4
		case .buttonDanger:    return 5
		case .buttonSuccess:   return 6
		case .buttonWarning:   return 7
		case .buttonSmall:     return 8
		case .buttonLarge:     return 9
		case .toggle:          return 10
		case .checkbox:        return 11
		case .select:          return 12
		case .segmented:       return 13
		case .radioGroup:      return 14
		case .progress:        return 15
		case .ring:            return 16
		}
	}
}

extension ControlClass: SheetClassToken {}

// MARK: - ControlClassSet

/// a bit-packed set of control tokens: 4 bytes, zero heap allocation.
///
/// the inherited context carries two of these through a render subtree, so the
/// representation matters — a `Set<ControlClass>` would be a heap object and an ARC
/// hop per node.
public struct ControlClassSet: OptionSet, Sendable, Hashable {
	/// the bit mask.
	public let rawValue: UInt32

	/// one set from a bit mask.
	public init(rawValue: UInt32) {
		self.rawValue = rawValue
	}

	/// the set holding exactly `token`.
	public init(_ token: ControlClass) {
		self.rawValue = 1 << UInt32(token.bitIndex)
	}

	/// the set holding every token in `tokens`.
	public init(_ tokens: [ControlClass]) {
		self.rawValue = tokens.reduce(into: UInt32(0)) { mask, token in
			mask |= 1 << UInt32(token.bitIndex)
		}
	}

	/// the bare button token.
	public static let button = ControlClassSet(.button)
	/// the primary appearance.
	public static let buttonPrimary = ControlClassSet(.buttonPrimary)
	/// the secondary appearance.
	public static let buttonSecondary = ControlClassSet(.buttonSecondary)
	/// the outline appearance.
	public static let buttonOutline = ControlClassSet(.buttonOutline)
	/// the ghost appearance.
	public static let buttonGhost = ControlClassSet(.buttonGhost)
	/// the danger appearance.
	public static let buttonDanger = ControlClassSet(.buttonDanger)
	/// the success appearance.
	public static let buttonSuccess = ControlClassSet(.buttonSuccess)
	/// the warning appearance.
	public static let buttonWarning = ControlClassSet(.buttonWarning)
	/// the small size step.
	public static let buttonSmall = ControlClassSet(.buttonSmall)
	/// the large size step.
	public static let buttonLarge = ControlClassSet(.buttonLarge)
	/// the switch token.
	public static let toggle = ControlClassSet(.toggle)
	/// the checkbox token.
	public static let checkbox = ControlClassSet(.checkbox)
	/// the select token.
	public static let select = ControlClassSet(.select)
	/// the segmented token.
	public static let segmented = ControlClassSet(.segmented)
	/// the radio-group token.
	public static let radioGroup = ControlClassSet(.radioGroup)
	/// the progress token.
	public static let progress = ControlClassSet(.progress)
	/// the ring token.
	public static let ring = ControlClassSet(.ring)

	/// whether `token` is a member.
	public func contains(_ token: ControlClass) -> Bool {
		rawValue & (1 << UInt32(token.bitIndex)) != 0
	}

	/// the members, in declaration order.
	public var classes: [ControlClass] {
		ControlClass.allCases.filter { contains($0) }
	}
}

// MARK: - ControlSize

/// a control's size, on the sheet's four-step scale.
///
/// the wire spelling of the design system's `ControlSize`; the two are the same
/// four cases, so the host one becomes a `typealias` rather than a second
/// vocabulary.
public enum ControlSize: String, Sendable, Hashable, CaseIterable {
	case sm
	case md
	case lg
	case xl

	/// the one-byte code ``InheritedStyleContext/controlSize`` carries.
	///
	/// `0` is reserved for "no size inherited", so the codes start at `1` and a
	/// default-constructed context cannot be read as `.sm`.
	public var wireIndex: UInt8 {
		switch self {
		case .sm: return 1
		case .md: return 2
		case .lg: return 3
		case .xl: return 4
		}
	}

	/// the size's sheet class as a compile-time literal, or `nil` for a step the sheet does not declare.
	///
	/// `.sm` and `.lg` are the two steps the sheet declares a control rule for; `.md`
	/// is the sheet's own default and `.xl` has no control rule at all, so both are
	/// `nil` — exactly the split ``ViewStyleModifiers/controlSize(_:)`` emits today.
	public var staticButtonSizeClass: StaticString? {
		switch self {
		case .sm: return "button--sm"
		case .lg: return "button--lg"
		case .md, .xl: return nil
		}
	}

	/// the size for a wire code, or `nil` for `0` and anything out of range.
	public init?(wireIndex: UInt8) {
		switch wireIndex {
		case 1: self = .sm
		case 2: self = .md
		case 3: self = .lg
		case 4: self = .xl
		default: return nil
		}
	}
}

// MARK: - InheritedStyleContext

/// the control roles a subtree inherits from its parent, as 9 bytes.
///
/// a toolbar declares its button appearance once and each button in it reads the
/// context instead of repeating three class names; an explicit child override wins
/// because the child writes its own set over the inherited one. the whole value is
/// `2 × UInt32 + UInt8`, so it rides a render frame as a copy with no ARC traffic.
public struct InheritedStyleContext: Sendable, Equatable {
	/// the button tokens inherited by a button-shaped control.
	public var buttonClasses: ControlClassSet = []
	/// the toggle tokens inherited by a toggle-shaped control.
	public var toggleClasses: ControlClassSet = []
	/// the inherited size, as a ``ControlSize/wireIndex``; `0` is "none".
	public var controlSize: UInt8 = 0

	/// an empty context: no inherited roles, no inherited size.
	public init(
		buttonClasses: ControlClassSet = [],
		toggleClasses: ControlClassSet = [],
		controlSize: UInt8 = 0
	) {
		self.buttonClasses = buttonClasses
		self.toggleClasses = toggleClasses
		self.controlSize = controlSize
	}
}

// MARK: - ButtonStyle

/// the appearance a button takes, as the verified tokens it contributes.
///
/// evolved from the host's `ButtonStyle`, whose requirement was `[ClassName]` — a
/// string a call site could mistype. a conformer here can only name a
/// ``ControlClass``, so a class the sheet does not declare is unrepresentable.
public protocol ButtonStyle: Sendable {
	/// the control tokens this style contributes to the button's root element.
	var controlClasses: [ControlClass] { get }
	/// the same tokens as one space-joined utf-8 literal, when the style can spell them at compile time.
	///
	/// `nil` is the third-party door: a conformer that does not override this
	/// keeps working, and an emitter that reads `nil` falls back to ``controlClasses``.
	var staticClassBytes: StaticString? { get }
}

extension ButtonStyle {
	/// no compile-time projection: the emitter falls back to ``controlClasses``.
	public var staticClassBytes: StaticString? { nil }
}

/// the primary call to action.
public struct PrimaryButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonPrimary] }
	public var staticClassBytes: StaticString? { "button button--primary" }
}
/// the secondary action beside a primary one.
public struct SecondaryButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonSecondary] }
	public var staticClassBytes: StaticString? { "button button--secondary" }
}
/// an outlined action.
public struct OutlineButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonOutline] }
	public var staticClassBytes: StaticString? { "button button--outline" }
}
/// a chromeless action.
public struct GhostButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonGhost] }
	public var staticClassBytes: StaticString? { "button button--ghost" }
}
/// a destructive action.
public struct DangerButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonDanger] }
	public var staticClassBytes: StaticString? { "button button--danger" }
}
/// a confirming action.
public struct SuccessButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonSuccess] }
	public var staticClassBytes: StaticString? { "button button--success" }
}
/// an action that needs attention but is not destructive.
public struct WarningButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonWarning] }
	public var staticClassBytes: StaticString? { "button button--warning" }
}
/// swiftui's prominent bordered button — the sheet's primary appearance.
public struct BorderedProminentButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonPrimary] }
	public var staticClassBytes: StaticString? { "button button--primary" }
}
/// swiftui's bordered button — the sheet's outline appearance.
public struct BorderedButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button, .buttonOutline] }
	public var staticClassBytes: StaticString? { "button button--outline" }
}
/// the sheet's bare button: layout only, no appearance colour.
public struct PlainButtonStyle: ButtonStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.button] }
	public var staticClassBytes: StaticString? { "button" }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
	/// the primary call to action.
	public static var primary: PrimaryButtonStyle { .init() }
}
extension ButtonStyle where Self == SecondaryButtonStyle {
	/// the secondary action beside a primary one.
	public static var secondary: SecondaryButtonStyle { .init() }
}
extension ButtonStyle where Self == OutlineButtonStyle {
	/// an outlined action.
	public static var outline: OutlineButtonStyle { .init() }
}
extension ButtonStyle where Self == GhostButtonStyle {
	/// a chromeless action.
	public static var ghost: GhostButtonStyle { .init() }
}
extension ButtonStyle where Self == DangerButtonStyle {
	/// a destructive action.
	public static var danger: DangerButtonStyle { .init() }
}
extension ButtonStyle where Self == SuccessButtonStyle {
	/// a confirming action.
	public static var success: SuccessButtonStyle { .init() }
}
extension ButtonStyle where Self == WarningButtonStyle {
	/// an action that needs attention without being destructive.
	public static var warning: WarningButtonStyle { .init() }
}
extension ButtonStyle where Self == BorderedProminentButtonStyle {
	/// swiftui's prominent bordered button.
	public static var borderedProminent: BorderedProminentButtonStyle { .init() }
}
extension ButtonStyle where Self == BorderedButtonStyle {
	/// swiftui's bordered button.
	public static var bordered: BorderedButtonStyle { .init() }
}
extension ButtonStyle where Self == PlainButtonStyle {
	/// the bare button.
	public static var plain: PlainButtonStyle { .init() }
}

/// a button appearance as a value, so an appearance chosen at run time is one
/// type and a ternary infers.
public struct ButtonStyleToken: ButtonStyle, Sendable, Hashable {
	public let controlClasses: [ControlClass]

	public init(_ style: some ButtonStyle) { self.controlClasses = style.controlClasses }

	public static var primary: ButtonStyleToken { ButtonStyleToken(PrimaryButtonStyle()) }
	public static var secondary: ButtonStyleToken { ButtonStyleToken(SecondaryButtonStyle()) }
	public static var outline: ButtonStyleToken { ButtonStyleToken(OutlineButtonStyle()) }
	public static var ghost: ButtonStyleToken { ButtonStyleToken(GhostButtonStyle()) }
	public static var danger: ButtonStyleToken { ButtonStyleToken(DangerButtonStyle()) }
	public static var success: ButtonStyleToken { ButtonStyleToken(SuccessButtonStyle()) }
	public static var warning: ButtonStyleToken { ButtonStyleToken(WarningButtonStyle()) }
	public static var borderedProminent: ButtonStyleToken { ButtonStyleToken(BorderedProminentButtonStyle()) }
	public static var bordered: ButtonStyleToken { ButtonStyleToken(BorderedButtonStyle()) }
	public static var plain: ButtonStyleToken { ButtonStyleToken(PlainButtonStyle()) }
}

extension ButtonStyle {
	/// this appearance when `condition` holds, `fallback` otherwise.
	public func when(_ condition: Bool, else fallback: ButtonStyleToken) -> ButtonStyleToken {
		condition ? ButtonStyleToken(self) : fallback
	}
}

// MARK: - ToggleStyle

/// the shape a toggle takes.
public protocol ToggleStyle: Sendable {
	/// the control tokens this style contributes to the toggle's root element.
	var controlClasses: [ControlClass] { get }
	/// the same tokens as one space-joined utf-8 literal, when the style can spell them at compile time.
	///
	/// `nil` is the third-party door: a conformer that does not override this
	/// keeps working, and an emitter that reads `nil` falls back to ``controlClasses``.
	var staticClassBytes: StaticString? { get }
}

extension ToggleStyle {
	/// no compile-time projection: the emitter falls back to ``controlClasses``.
	public var staticClassBytes: StaticString? { nil }
}
/// a sliding switch.
public struct SwitchToggleStyle: ToggleStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.toggle] }
	public var staticClassBytes: StaticString? { "toggle" }
}
/// a drawn checkbox.
public struct CheckboxToggleStyle: ToggleStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.checkbox] }
	public var staticClassBytes: StaticString? { "checkbox" }
}
/// a toggle that looks like a button: the toggle behaviour in a button's shape.
///
/// the host's copy also emitted `"toggle--button"`, which the sheet has never
/// declared — the control rendered with no button styling at all. the two tokens
/// below are the ones the sheet defines.
public struct ButtonToggleStyle: ToggleStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.toggle, .button] }
	public var staticClassBytes: StaticString? { "toggle button" }
}
extension ToggleStyle where Self == SwitchToggleStyle {
	/// a sliding switch.
	public static var `switch`: SwitchToggleStyle { .init() }
}
extension ToggleStyle where Self == CheckboxToggleStyle {
	/// a drawn checkbox.
	public static var checkbox: CheckboxToggleStyle { .init() }
}
extension ToggleStyle where Self == ButtonToggleStyle {
	/// the toggle behaviour in a button's shape.
	public static var button: ButtonToggleStyle { .init() }
}

// MARK: - PickerStyle

/// how a picker presents its choices.
public protocol PickerStyle: Sendable {
	/// the control tokens this style contributes to the picker's root element.
	var controlClasses: [ControlClass] { get }
	/// the same tokens as one space-joined utf-8 literal, when the style can spell them at compile time.
	///
	/// `nil` is the third-party door: a conformer that does not override this
	/// keeps working, and an emitter that reads `nil` falls back to ``controlClasses``.
	var staticClassBytes: StaticString? { get }
}

extension PickerStyle {
	/// no compile-time projection: the emitter falls back to ``controlClasses``.
	public var staticClassBytes: StaticString? { nil }
}
/// a dropdown menu.
public struct MenuPickerStyle: PickerStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.select] }
	public var staticClassBytes: StaticString? { "select" }
}
/// a segmented control.
public struct SegmentedPickerStyle: PickerStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.segmented] }
	public var staticClassBytes: StaticString? { "segmented" }
}
/// the choices inline, not in a popup — the sheet's select with no menu chrome.
public struct InlinePickerStyle: PickerStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.select] }
	public var staticClassBytes: StaticString? { "select" }
}
/// a column of radios.
public struct RadioGroupPickerStyle: PickerStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.radioGroup] }
	public var staticClassBytes: StaticString? { "radio-group" }
}
extension PickerStyle where Self == MenuPickerStyle {
	/// a dropdown menu.
	public static var menu: MenuPickerStyle { .init() }
}
extension PickerStyle where Self == SegmentedPickerStyle {
	/// a segmented control.
	public static var segmented: SegmentedPickerStyle { .init() }
}
extension PickerStyle where Self == InlinePickerStyle {
	/// the choices inline, with no menu chrome.
	public static var inline: InlinePickerStyle { .init() }
}
extension PickerStyle where Self == RadioGroupPickerStyle {
	/// a column of radios.
	public static var radioGroup: RadioGroupPickerStyle { .init() }
}

// MARK: - ProgressViewStyle

/// the shape a progress view takes.
public protocol ProgressViewStyle: Sendable {
	/// the control tokens this style contributes to the progress view's root element.
	var controlClasses: [ControlClass] { get }
	/// the same tokens as one space-joined utf-8 literal, when the style can spell them at compile time.
	///
	/// `nil` is the third-party door: a conformer that does not override this
	/// keeps working, and an emitter that reads `nil` falls back to ``controlClasses``.
	var staticClassBytes: StaticString? { get }
}

extension ProgressViewStyle {
	/// no compile-time projection: the emitter falls back to ``controlClasses``.
	public var staticClassBytes: StaticString? { nil }
}
/// a horizontal bar.
public struct LinearProgressViewStyle: ProgressViewStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.progress] }
	public var staticClassBytes: StaticString? { "progress" }
}
/// a ring.
public struct CircularProgressViewStyle: ProgressViewStyle {
	public init() {}
	public var controlClasses: [ControlClass] { [.ring] }
	public var staticClassBytes: StaticString? { "ring" }
}
extension ProgressViewStyle where Self == LinearProgressViewStyle {
	/// a horizontal bar.
	public static var linear: LinearProgressViewStyle { .init() }
}
extension ProgressViewStyle where Self == CircularProgressViewStyle {
	/// a ring.
	public static var circular: CircularProgressViewStyle { .init() }
}
