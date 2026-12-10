// MARK: - Style Protocols
//
// the five appearance vocabularies SwiftUI names. four of them are the wire
// leaf's own protocols — `ButtonStyle`, `ToggleStyle`, `PickerStyle`,
// `ProgressViewStyle` are declared once in `WebUIWire/ControlStyles.swift`, over
// the measured `ControlClass` vocabulary, so an island and the host agree on
// what a button looks like without a second copy to drift.
//
// this file used to declare a parallel set over `[ClassName]`, a string a call
// site could mistype: `"toggle--button"` compiled here and named a class the
// sheet has never declared. the typealiases below make the wire protocol the one
// type, `classTokens` (the 1.x requirement) is derived back from it so no call
// site moves, and every `where Self == …` spelling (`.primary`, `.ghost`, `.sm`,
// …) resolves through the wire's own static members.
//
// `LabelStyle` is the exception and stays here: it is structural, not a class —
// there is no sheet token that hides a child, so ``Label/labelStyle(_:)`` reads
// the flags and builds the node it should.

// MARK: - ButtonStyle

/// the appearance a button takes: the sheet's control tokens for it.
public typealias ButtonStyle = WebUIWire.ButtonStyle
/// the primary call to action.
public typealias PrimaryButtonStyle = WebUIWire.PrimaryButtonStyle
/// the secondary action beside a primary one.
public typealias SecondaryButtonStyle = WebUIWire.SecondaryButtonStyle
/// an outlined action.
public typealias OutlineButtonStyle = WebUIWire.OutlineButtonStyle
/// a chromeless action.
public typealias GhostButtonStyle = WebUIWire.GhostButtonStyle
/// a destructive action.
public typealias DangerButtonStyle = WebUIWire.DangerButtonStyle
/// a confirming action.
public typealias SuccessButtonStyle = WebUIWire.SuccessButtonStyle
/// an action that needs attention but is not destructive.
public typealias WarningButtonStyle = WebUIWire.WarningButtonStyle
/// swiftui's prominent bordered button — the sheet's primary appearance.
public typealias BorderedProminentButtonStyle = WebUIWire.BorderedProminentButtonStyle
/// swiftui's bordered button — the sheet's outline appearance.
public typealias BorderedButtonStyle = WebUIWire.BorderedButtonStyle
/// the sheet's bare button: layout only, no appearance colour.
public typealias PlainButtonStyle = WebUIWire.PlainButtonStyle

// MARK: - ToggleStyle

/// the shape a toggle takes.
public typealias ToggleStyle = WebUIWire.ToggleStyle
/// a sliding switch.
public typealias SwitchToggleStyle = WebUIWire.SwitchToggleStyle
/// a drawn checkbox.
public typealias CheckboxToggleStyle = WebUIWire.CheckboxToggleStyle
/// a toggle that looks like a button.
public typealias ButtonToggleStyle = WebUIWire.ButtonToggleStyle

// MARK: - PickerStyle

/// how a picker presents its choices.
public typealias PickerStyle = WebUIWire.PickerStyle
/// a dropdown menu.
public typealias MenuPickerStyle = WebUIWire.MenuPickerStyle
/// a segmented control.
public typealias SegmentedPickerStyle = WebUIWire.SegmentedPickerStyle
/// the choices inline, not in a popup.
public typealias InlinePickerStyle = WebUIWire.InlinePickerStyle
/// a column of radios.
public typealias RadioGroupPickerStyle = WebUIWire.RadioGroupPickerStyle

// MARK: - ProgressViewStyle

/// the shape a progress view takes.
public typealias ProgressViewStyle = WebUIWire.ProgressViewStyle
/// a horizontal bar.
public typealias LinearProgressViewStyle = WebUIWire.LinearProgressViewStyle
/// a ring.
public typealias CircularProgressViewStyle = WebUIWire.CircularProgressViewStyle

// MARK: - the 1.x class list, derived

extension ButtonStyle {
	/// the classes this style contributes to the control's root element.
	///
	/// the 1.x requirement, derived from ``controlClasses`` rather than declared
	/// beside it: a conformer names a ``ControlClass``, and this door spells the
	/// same tokens as class names for a caller that already holds them.
	public var classTokens: [ClassName] {
		controlClasses.map { ClassName($0.cssClass) }
	}
}

extension ToggleStyle {
	/// the classes this style contributes, derived from ``controlClasses``.
	public var classTokens: [ClassName] {
		controlClasses.map { ClassName($0.cssClass) }
	}
}

extension PickerStyle {
	/// the classes this style contributes, derived from ``controlClasses``.
	public var classTokens: [ClassName] {
		controlClasses.map { ClassName($0.cssClass) }
	}
}

extension ProgressViewStyle {
	/// the classes this style contributes, derived from ``controlClasses``.
	public var classTokens: [ClassName] {
		controlClasses.map { ClassName($0.cssClass) }
	}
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

// MARK: - Style Modifiers

extension View {
	/// contribute a button style's classes to this view's root element.
	public consuming func buttonStyle(_ style: some ButtonStyle) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.buttonStyle(style)
	}

	/// contribute a toggle style's classes to this view's root element.
	public consuming func toggleStyle(_ style: some ToggleStyle) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.toggleStyle(style)
	}

	/// contribute a picker style's classes to this view's root element.
	public consuming func pickerStyle(_ style: some PickerStyle) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.pickerStyle(style)
	}

	/// contribute a progress style's classes to this view's root element.
	public consuming func progressViewStyle(_ style: some ProgressViewStyle) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.progressViewStyle(style)
	}
}
