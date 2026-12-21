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
// sheet has never declared. the wire protocol is the one type — re-exported,
// never re-aliased — `classTokens` (the 1.x requirement) is derived back from it
// so no call site moves, and every `where Self == …` spelling (`.primary`,
// `.ghost`, `.sm`, …) resolves through the wire's own static members.
//
// `LabelStyle` is the exception and stays here: it is structural, not a class —
// there is no sheet token that hides a child, so ``Label/labelStyle(_:)`` reads
// the flags and builds the node it should.

// MARK: - the wire's styles, re-exported
//
// the four appearance vocabularies are declared once, over the measured
// `ControlClass` vocabulary in `WebUIWire/ControlStyles.swift`, so an island and
// the host agree on what a button looks like without a second copy to drift.
// `WebUISharedCoreExport.swift`'s `@_exported import WebUIWire` republishes them
// under `WebUI`, which is why no local alias sits here any more: a second
// spelling of one type would be a second type to keep in step.
//
// `LabelStyle` is the exception and stays here: it is structural, not a class —
// there is no sheet token that hides a child, so ``Label/labelStyle(_:)`` reads
// the flags and builds the node it should.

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

	/// contribute a button style token's classes — the concrete overload, so a
	/// runtime choice infers: `.buttonStyle(active ? .primary : .secondary)`
	/// resolves the ternary against ``ButtonStyleToken`` instead of failing on
	/// the opaque `some ButtonStyle` parameter.
	public consuming func buttonStyle(_ style: ButtonStyleToken) -> ViewNode {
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
