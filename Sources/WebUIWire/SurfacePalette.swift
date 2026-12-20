// the unified DOM ↔ canvas surface palette.
//
// the design sheet's `--color-*` vocabulary is the single source of truth for
// color, and until now only the DOM read it: every canvas renderer carried its
// own hardcoded light-only `RGBA8` literals, so a dark page drew a light
// canvas. this file resolves the same `ColorToken` cases the DOM styles are
// written against into the bytes a canvas frame carries, per appearance, and
// `SurfacePaletteParityTests` parses `design-system.css` and pins the two
// together — a token that moves in the sheet and not here fails the build's
// test gate instead of silently drifting.
//
// the values are transcribed, not computed from the sheet at runtime: a wasm
// island has no css parser and no `getComputedStyle`, and the 11.0 decision was
// zero added javascript bytes. the parity test is what makes transcription safe.
//
// this file is Foundation-free on purpose: it is part of the wire leaf.

// MARK: - ThemeAppearance

/// the two appearances the sheet defines: the unmarked `:root` palette and the
/// palette its `[data-theme="dark"]` rules re-key.
public enum ThemeAppearance: String, CaseIterable, Sendable, Hashable {
	/// the `:root` palette — the sheet's default.
	case light
	/// the `[data-theme="dark"]` palette.
	case dark

	/// the `data-theme` attribute value the sheet's dark rules key on.
	///
	/// `nil` is the light default: the sheet spells it as `:root` with no
	/// attribute, so a renderer that marks the document must write no attribute
	/// rather than `data-theme="light"`.
	public var themeAttribute: String? {
		switch self {
		case .light: return nil
		case .dark: return "dark"
		}
	}

	/// whether the appearance is the dark palette.
	public var isDark: Bool { self == .dark }
}

// MARK: - ColorToken resolution

extension ColorToken {
	/// the token's resolved color for `appearance`, pinned 1:1 to the sheet's
	/// `--color-*` declarations in `designer/assets/design-system.css`.
	///
	/// both branches are exhaustive over the vocabulary, so a new `ColorToken`
	/// case cannot be added without naming its dark value — the compiler refuses
	/// the build before the parity test ever runs.
	public func rgba(for appearance: ThemeAppearance) -> RGBA8 {
		switch appearance {
		case .light: return lightRGBA
		case .dark: return darkRGBA
		}
	}

	/// the `:root` value.
	private var lightRGBA: RGBA8 {
		switch self {
		case .primary: return RGBA8(r: 99, g: 102, b: 241, a: 255)
		case .primarySolid: return RGBA8(r: 79, g: 70, b: 229, a: 255)
		case .onPrimarySolid: return RGBA8(r: 255, g: 255, b: 255, a: 255)
		case .text: return RGBA8(r: 15, g: 23, b: 42, a: 255)
		case .textMuted: return RGBA8(r: 91, g: 107, b: 129, a: 255)
		case .textFaint: return RGBA8(r: 95, g: 111, b: 134, a: 255)
		case .onColor: return RGBA8(r: 255, g: 255, b: 255, a: 255)
		case .border: return RGBA8(r: 226, g: 232, b: 240, a: 255)
		case .borderStrong: return RGBA8(r: 203, g: 213, b: 225, a: 255)
		case .background: return RGBA8(r: 244, g: 246, b: 248, a: 255)
		case .backgroundRaised: return RGBA8(r: 255, g: 255, b: 255, a: 255)
		case .backgroundInset: return RGBA8(r: 238, g: 242, b: 246, a: 255)
		case .backgroundSubtle: return RGBA8(r: 241, g: 245, b: 249, a: 255)
		case .success: return RGBA8(r: 16, g: 185, b: 129, a: 255)
		case .warning: return RGBA8(r: 217, g: 119, b: 6, a: 255)
		case .danger: return RGBA8(r: 220, g: 38, b: 38, a: 255)
		case .info: return RGBA8(r: 37, g: 99, b: 235, a: 255)
		#if !hasFeature(Embedded)
		// host-only arms: the 13 added `ColorToken` cases exist on the host
		// only, so the embedded build compiles the 17-case switch unchanged.
		case .primarySoft: return RGBA8(r: 238, g: 242, b: 255, a: 255)
		case .primaryStrong: return RGBA8(r: 67, g: 56, b: 202, a: 255)
		case .successSoft: return RGBA8(r: 209, g: 250, b: 229, a: 255)
		case .successStrong: return RGBA8(r: 4, g: 120, b: 87, a: 255)
		case .warningSoft: return RGBA8(r: 254, g: 243, b: 199, a: 255)
		case .warningStrong: return RGBA8(r: 180, g: 83, b: 9, a: 255)
		case .dangerSoft: return RGBA8(r: 254, g: 226, b: 226, a: 255)
		case .dangerStrong: return RGBA8(r: 185, g: 28, b: 28, a: 255)
		case .infoSoft: return RGBA8(r: 219, g: 234, b: 254, a: 255)
		case .infoStrong: return RGBA8(r: 29, g: 78, b: 216, a: 255)
		case .textSecondary: return RGBA8(r: 71, g: 85, b: 105, a: 255)
		case .white: return RGBA8(r: 248, g: 250, b: 252, a: 255)
		case .surface: return RGBA8(r: 255, g: 255, b: 255, a: 255)
		#endif
		}
	}

	/// the `[data-theme="dark"]` value.
	private var darkRGBA: RGBA8 {
		switch self {
		case .primary: return RGBA8(r: 99, g: 102, b: 241, a: 255)
		case .primarySolid: return RGBA8(r: 79, g: 70, b: 229, a: 255)
		case .onPrimarySolid: return RGBA8(r: 255, g: 255, b: 255, a: 255)
		case .text: return RGBA8(r: 231, g: 236, b: 245, a: 255)
		case .textMuted: return RGBA8(r: 151, g: 163, b: 184, a: 255)
		case .textFaint: return RGBA8(r: 132, g: 148, b: 171, a: 255)
		case .onColor: return RGBA8(r: 6, g: 9, b: 16, a: 255)
		case .border: return RGBA8(r: 28, g: 36, b: 54, a: 255)
		case .borderStrong: return RGBA8(r: 45, g: 58, b: 85, a: 255)
		case .background: return RGBA8(r: 6, g: 9, b: 16, a: 255)
		case .backgroundRaised: return RGBA8(r: 12, g: 17, b: 28, a: 255)
		case .backgroundInset: return RGBA8(r: 10, g: 14, b: 24, a: 255)
		case .backgroundSubtle: return RGBA8(r: 20, g: 27, b: 43, a: 255)
		case .success: return RGBA8(r: 52, g: 211, b: 153, a: 255)
		case .warning: return RGBA8(r: 251, g: 191, b: 36, a: 255)
		case .danger: return RGBA8(r: 248, g: 113, b: 113, a: 255)
		case .info: return RGBA8(r: 96, g: 165, b: 250, a: 255)
		#if !hasFeature(Embedded)
		case .primarySoft: return RGBA8(r: 99, g: 102, b: 241, a: 41)
		case .primaryStrong: return RGBA8(r: 165, g: 180, b: 252, a: 255)
		case .successSoft: return RGBA8(r: 16, g: 185, b: 129, a: 38)
		case .successStrong: return RGBA8(r: 52, g: 211, b: 153, a: 255)
		case .warningSoft: return RGBA8(r: 245, g: 158, b: 11, a: 38)
		case .warningStrong: return RGBA8(r: 251, g: 191, b: 36, a: 255)
		case .dangerSoft: return RGBA8(r: 239, g: 68, b: 68, a: 38)
		case .dangerStrong: return RGBA8(r: 248, g: 113, b: 113, a: 255)
		case .infoSoft: return RGBA8(r: 59, g: 130, b: 246, a: 38)
		case .infoStrong: return RGBA8(r: 96, g: 165, b: 250, a: 255)
		case .textSecondary: return RGBA8(r: 203, g: 213, b: 225, a: 255)
		case .white: return RGBA8(r: 248, g: 250, b: 252, a: 255)
		case .surface: return RGBA8(r: 12, g: 17, b: 28, a: 255)
		#endif
		}
	}
}

// MARK: - SurfacePalette

/// the eight surface colors one renderer draws with, resolved once per frame for
/// one appearance.
///
/// the palette is a plain value: eight `RGBA8`s and the appearance they were
/// resolved for, no references and no heap. a renderer takes it by value, so a
/// frame's colors are a parameter rather than eight global statics, and a dark
/// frame is one initializer away from a light one. ``color(_:)`` reaches the
/// rest of the vocabulary (status tones, tints) through the same table.
public struct SurfacePalette: Sendable, Hashable {
	/// the appearance every slot was resolved for.
	public let appearance: ThemeAppearance
	/// the surface background — `--color-bg`.
	public let background: RGBA8
	/// the raised surface (a card, a cell, a page) — `--color-bg-raised`.
	public let backgroundRaised: RGBA8
	/// a recessed surface (a gutter, a header strip) — `--color-bg-inset`.
	public let backgroundInset: RGBA8
	/// the hairline border — `--color-border`.
	public let border: RGBA8
	/// the emphasized border (a divider, a focus edge) — `--color-border-strong`.
	public let borderStrong: RGBA8
	/// the primary text color — `--color-text`.
	public let text: RGBA8
	/// the secondary text color — `--color-text-muted`.
	public let textMuted: RGBA8
	/// the selection and brand accent — `--color-primary`.
	public let accent: RGBA8

	/// the palette for `appearance`.
	public init(appearance: ThemeAppearance) {
		self.appearance = appearance
		self.background = ColorToken.background.rgba(for: appearance)
		self.backgroundRaised = ColorToken.backgroundRaised.rgba(for: appearance)
		self.backgroundInset = ColorToken.backgroundInset.rgba(for: appearance)
		self.border = ColorToken.border.rgba(for: appearance)
		self.borderStrong = ColorToken.borderStrong.rgba(for: appearance)
		self.text = ColorToken.text.rgba(for: appearance)
		self.textMuted = ColorToken.textMuted.rgba(for: appearance)
		self.accent = ColorToken.primary.rgba(for: appearance)
	}

	/// the resolved color of any semantic token in this palette's appearance.
	public func color(_ token: ColorToken) -> RGBA8 {
		token.rgba(for: appearance)
	}

	/// the same surfaces, with a translucent alpha applied — the marquee fill and
	/// the hover wash a renderer draws over a surface.
	///
	/// the alpha is applied here rather than stored, so a caller cannot carry a
	/// half-transparent surface by accident.
	public func translucent(_ token: ColorToken, alpha: UInt8) -> RGBA8 {
		let color = token.rgba(for: appearance)
		return RGBA8(r: color.r, g: color.g, b: color.b, a: alpha)
	}
}
