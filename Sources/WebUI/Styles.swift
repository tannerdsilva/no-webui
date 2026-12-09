// MARK: - Style Protocols
//
// the five appearance vocabularies SwiftUI names. each is a protocol with one
// requirement — the class tokens it contributes — so a call site says what a
// control looks like without the control growing an appearance enum, and an app
// adds its own conformance without touching the framework.
//
// `.buttonStyle(.primary)` and friends resolve through `where Self == …` static
// members, so the dot-shorthand reads exactly like SwiftUI's.
//
// the tokens are the design system's own, not invented: `.button` and
// `button--<appearance>`, `.toggle`, `.checkbox`, `.select`, `.segmented`,
// `.radio-group`, `.progress`, `.ring`. the hard css boundary holds — these
// modifiers never add a class the sheet does not declare.

// MARK: - ButtonStyle

/// the appearance a button takes.
public protocol ButtonStyle: Sendable {
    /// the classes this style contributes to the control's root element.
    var classTokens: [ClassName] { get }
}

/// the primary call to action.
public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--primary")] }
}
/// the secondary action beside a primary one.
public struct SecondaryButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--secondary")] }
}
/// an outlined action.
public struct OutlineButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--outline")] }
}
/// a chromeless action.
public struct GhostButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--ghost")] }
}
/// a destructive action.
public struct DangerButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--danger")] }
}
/// a confirming action.
public struct SuccessButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--success")] }
}
/// an action that needs attention but is not destructive.
public struct WarningButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--warning")] }
}
/// swiftui's prominent bordered button — the sheet's primary appearance.
public struct BorderedProminentButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--primary")] }
}
/// swiftui's bordered button — the sheet's outline appearance.
public struct BorderedButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button"), ClassName("button--outline")] }
}
/// the sheet's bare button: layout only, no appearance colour.
public struct PlainButtonStyle: ButtonStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("button")] }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    public static var primary: PrimaryButtonStyle { .init() }
}
extension ButtonStyle where Self == SecondaryButtonStyle {
    public static var secondary: SecondaryButtonStyle { .init() }
}
extension ButtonStyle where Self == OutlineButtonStyle {
    public static var outline: OutlineButtonStyle { .init() }
}
extension ButtonStyle where Self == GhostButtonStyle {
    public static var ghost: GhostButtonStyle { .init() }
}
extension ButtonStyle where Self == DangerButtonStyle {
    public static var danger: DangerButtonStyle { .init() }
}
extension ButtonStyle where Self == SuccessButtonStyle {
    public static var success: SuccessButtonStyle { .init() }
}
extension ButtonStyle where Self == WarningButtonStyle {
    public static var warning: WarningButtonStyle { .init() }
}
extension ButtonStyle where Self == BorderedProminentButtonStyle {
    public static var borderedProminent: BorderedProminentButtonStyle { .init() }
}
extension ButtonStyle where Self == BorderedButtonStyle {
    public static var bordered: BorderedButtonStyle { .init() }
}
extension ButtonStyle where Self == PlainButtonStyle {
    public static var plain: PlainButtonStyle { .init() }
}

// MARK: - ToggleStyle

/// the shape a toggle takes.
public protocol ToggleStyle: Sendable {
    var classTokens: [ClassName] { get }
}
/// a sliding switch.
public struct SwitchToggleStyle: ToggleStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("toggle")] }
}
/// a drawn checkbox.
public struct CheckboxToggleStyle: ToggleStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("checkbox")] }
}
/// a toggle that looks like a button.
public struct ButtonToggleStyle: ToggleStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("toggle"), ClassName("toggle--button")] }
}
extension ToggleStyle where Self == SwitchToggleStyle {
    public static var `switch`: SwitchToggleStyle { .init() }
}
extension ToggleStyle where Self == CheckboxToggleStyle {
    public static var checkbox: CheckboxToggleStyle { .init() }
}
extension ToggleStyle where Self == ButtonToggleStyle {
    public static var button: ButtonToggleStyle { .init() }
}

// MARK: - PickerStyle

/// how a picker presents its choices.
public protocol PickerStyle: Sendable {
    var classTokens: [ClassName] { get }
}
/// a dropdown menu.
public struct MenuPickerStyle: PickerStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("select")] }
}
/// a segmented control.
public struct SegmentedPickerStyle: PickerStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("segmented")] }
}
/// the choices inline, not in a popup — the sheet's select with no menu chrome.
public struct InlinePickerStyle: PickerStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("select")] }
}
/// a column of radios.
public struct RadioGroupPickerStyle: PickerStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("radio-group")] }
}
extension PickerStyle where Self == MenuPickerStyle {
    public static var menu: MenuPickerStyle { .init() }
}
extension PickerStyle where Self == SegmentedPickerStyle {
    public static var segmented: SegmentedPickerStyle { .init() }
}
extension PickerStyle where Self == InlinePickerStyle {
    public static var inline: InlinePickerStyle { .init() }
}
extension PickerStyle where Self == RadioGroupPickerStyle {
    public static var radioGroup: RadioGroupPickerStyle { .init() }
}

// MARK: - LabelStyle

/// which halves of a label the reader sees.
///
/// unlike the other styles this one is structural, not a class: there is no
/// sheet token that hides a child. ``Label/labelStyle(_:)`` reads the flags and
/// builds the node it should, so the style is honoured exactly.
public protocol LabelStyle: Sendable {
    /// whether the leading glyph renders.
    var showsIcon: Bool { get }
    /// whether the title renders.
    var showsTitle: Bool { get }
}
/// icon and title — the default.
public struct TitleAndIconLabelStyle: LabelStyle {
    public init() {}
    public var showsIcon: Bool { true }
    public var showsTitle: Bool { true }
}
/// the title alone.
public struct TitleOnlyLabelStyle: LabelStyle {
    public init() {}
    public var showsIcon: Bool { false }
    public var showsTitle: Bool { true }
}
/// the glyph alone.
public struct IconOnlyLabelStyle: LabelStyle {
    public init() {}
    public var showsIcon: Bool { true }
    public var showsTitle: Bool { false }
}
extension LabelStyle where Self == TitleAndIconLabelStyle {
    public static var titleAndIcon: TitleAndIconLabelStyle { .init() }
}
extension LabelStyle where Self == TitleOnlyLabelStyle {
    public static var titleOnly: TitleOnlyLabelStyle { .init() }
}
extension LabelStyle where Self == IconOnlyLabelStyle {
    public static var iconOnly: IconOnlyLabelStyle { .init() }
}

// MARK: - ProgressViewStyle

/// the shape a progress view takes.
public protocol ProgressViewStyle: Sendable {
    var classTokens: [ClassName] { get }
}
/// a horizontal bar.
public struct LinearProgressViewStyle: ProgressViewStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("progress")] }
}
/// a ring.
public struct CircularProgressViewStyle: ProgressViewStyle {
    public init() {}
    public var classTokens: [ClassName] { [ClassName("ring")] }
}
extension ProgressViewStyle where Self == LinearProgressViewStyle {
    public static var linear: LinearProgressViewStyle { .init() }
}
extension ProgressViewStyle where Self == CircularProgressViewStyle {
    public static var circular: CircularProgressViewStyle { .init() }
}

// MARK: - Style Modifiers

extension View {
    /// contribute a button style's classes to this view's root element.
    public consuming func buttonStyle(_ style: some ButtonStyle) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: style.classTokens.map { .class($0) })
    }

    /// contribute a toggle style's classes to this view's root element.
    public consuming func toggleStyle(_ style: some ToggleStyle) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: style.classTokens.map { .class($0) })
    }

    /// contribute a picker style's classes to this view's root element.
    public consuming func pickerStyle(_ style: some PickerStyle) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: style.classTokens.map { .class($0) })
    }

    /// contribute a progress style's classes to this view's root element.
    public consuming func progressViewStyle(_ style: some ProgressViewStyle) -> ViewNode {
        let node = viewNode
        _ = consume self
        return node.adding(attributes: style.classTokens.map { .class($0) })
    }
}
