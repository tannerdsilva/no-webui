// the design vocabulary that both the host and the Embedded-Swift chart
// engine name: the semantic colour roles, the radius and type scales, and the
// chart series palette. this leaf has no dependencies — the wasm client can
// carry these enums without dragging in `Logging`, NIO, or `Foundation`. the
// spacing scale lives in `Space.swift` as one numeric step type.

// MARK: - ColorToken

/// the semantic color vocabulary: role names that resolve to the sheet's `--color-*` variables.
public enum ColorToken: String, CaseIterable, Sendable, Hashable {
	case primary = "color-primary-500"
	case primarySolid = "color-primary-solid"
	case onPrimarySolid = "color-on-primary-solid"
	case text = "color-text"
	case textMuted = "color-text-muted"
	case textFaint = "color-text-faint"
	case onColor = "color-on-color"
	case border = "color-border"
	case borderStrong = "color-border-strong"
	case background = "color-bg"
	case backgroundRaised = "color-bg-raised"
	case backgroundInset = "color-bg-inset"
	case backgroundSubtle = "color-bg-subtle"
	case success = "color-success"
	case warning = "color-warning"
	case danger = "color-danger"
	case info = "color-info"
#if !hasFeature(Embedded)
	// host-only additions: the chart island links `ColorToken.rawValue` and
	// `init?(wireIndex:)`, so an un-gated case would move every island's data
	// section and break the 0-byte-delta gate. embedded keeps the 17 base cases.
	case primarySoft = "color-primary-soft"
	case primaryStrong = "color-primary-strong"
	case successSoft = "color-success-soft"
	case successStrong = "color-success-strong"
	case warningSoft = "color-warning-soft"
	case warningStrong = "color-warning-strong"
	case dangerSoft = "color-danger-soft"
	case dangerStrong = "color-danger-strong"
	case infoSoft = "color-info-soft"
	case infoStrong = "color-info-strong"
	case textSecondary = "color-text-secondary"
	case white = "color-white"
	case surface = "color-surface"
#endif

	public var cssVariable: String { "--\(rawValue)" }

	/// compact 1-byte wire tag (`0...16` in embedded builds, `0...29` on the host) for binary island framing.
	public var wireIndex: UInt8 {
		switch self {
		case .primary: return 0
		case .primarySolid: return 1
		case .onPrimarySolid: return 2
		case .text: return 3
		case .textMuted: return 4
		case .textFaint: return 5
		case .onColor: return 6
		case .border: return 7
		case .borderStrong: return 8
		case .background: return 9
		case .backgroundRaised: return 10
		case .backgroundInset: return 11
		case .backgroundSubtle: return 12
		case .success: return 13
		case .warning: return 14
		case .danger: return 15
		case .info: return 16
#if !hasFeature(Embedded)
		case .primarySoft: return 17
		case .primaryStrong: return 18
		case .successSoft: return 19
		case .successStrong: return 20
		case .warningSoft: return 21
		case .warningStrong: return 22
		case .dangerSoft: return 23
		case .dangerStrong: return 24
		case .infoSoft: return 25
		case .infoStrong: return 26
		case .textSecondary: return 27
		case .white: return 28
		case .surface: return 29
#endif
		}
	}

	public init?(wireIndex: UInt8) {
		switch wireIndex {
		case 0: self = .primary
		case 1: self = .primarySolid
		case 2: self = .onPrimarySolid
		case 3: self = .text
		case 4: self = .textMuted
		case 5: self = .textFaint
		case 6: self = .onColor
		case 7: self = .border
		case 8: self = .borderStrong
		case 9: self = .background
		case 10: self = .backgroundRaised
		case 11: self = .backgroundInset
		case 12: self = .backgroundSubtle
		case 13: self = .success
		case 14: self = .warning
		case 15: self = .danger
		case 16: self = .info
#if !hasFeature(Embedded)
		case 17: self = .primarySoft
		case 18: self = .primaryStrong
		case 19: self = .successSoft
		case 20: self = .successStrong
		case 21: self = .warningSoft
		case 22: self = .warningStrong
		case 23: self = .dangerSoft
		case 24: self = .dangerStrong
		case 25: self = .infoSoft
		case 26: self = .infoStrong
		case 27: self = .textSecondary
		case 28: self = .white
		case 29: self = .surface
#endif
		default: return nil
		}
	}
}

// MARK: - ChartColorSlot

/// a chart series colour slot, naming `--color-chart-1` … `--color-chart-8` and `.chart__c1` … `.chart__c8`.
public enum ChartColorSlot: String, Sendable, Hashable, CaseIterable {
	case c1, c2, c3, c4, c5, c6, c7, c8

	/// zero-based slot index (`0...7`).
	public var slotIndex: UInt8 {
		switch self {
		case .c1: return 0; case .c2: return 1; case .c3: return 2; case .c4: return 3
		case .c5: return 4; case .c6: return 5; case .c7: return 6; case .c8: return 7
		}
	}

	public init?(slotIndex: UInt8) {
		switch slotIndex {
		case 0: self = .c1; case 1: self = .c2; case 2: self = .c3; case 3: self = .c4
		case 4: self = .c5; case 5: self = .c6; case 6: self = .c7; case 7: self = .c8
		default: return nil
		}
	}

	/// `--color-chart-1` … `--color-chart-8`.
	public var cssVariable: String { "--color-chart-\(slotIndex + 1)" }

	/// `chart__c1` … `chart__c8`.
	public var cssClass: String { "chart__c\(slotIndex + 1)" }
}

// MARK: - RadiusToken

/// the sheet's corner-radius scale: named steps that resolve to its `--radius-*` custom properties.
///
/// the first seven are the raw scale the sheet defines; the last four are the
/// component aliases it defines over that scale (`--radius-button` is
/// `var(--radius-md)`), so a control names its intent rather than a step and
/// re-skinning the sheet moves the control with it.
public enum RadiusToken: String, CaseIterable, Sendable, Hashable {
	case none = "radius-none"
	case sm = "radius-sm"
	case md = "radius-md"
	case lg = "radius-lg"
	case xl = "radius-xl"
	/// the sheet spells the largest step `2xl`; the case cannot lead with a digit.
	case xxl = "radius-2xl"
	/// the pill radius (`9999px`).
	case full = "radius-full"
	case button = "radius-button"
	case input = "radius-input"
	case card = "radius-card"
	case elevated = "radius-elevated"

	public var cssVariable: String { "--\(rawValue)" }
}

// MARK: - the byte sink
//
// a token writes `var(--…)` from its own raw value with no interpolation: the
// bytes a declaration hashes are the bytes it ships.

/// append `var(--`, `name`, `)`, with no `String` built on the path.
@inline(__always)
func writeTokenVariable(_ name: String, into buffer: inout [UInt8]) {
	writeStatic("var(--", into: &buffer)
	buffer.append(contentsOf: name.utf8)
	buffer.append(UInt8(ascii: ")"))
}

extension ColorToken: CSSWritable {
	/// `var(--color-…)`.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeTokenVariable(rawValue, into: &buffer)
	}
}

extension RadiusToken: CSSWritable {
	/// `var(--radius-…)`.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeTokenVariable(rawValue, into: &buffer)
	}
}

extension ChartColorSlot: CSSWritable {
	/// `var(--color-chart-N)`.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeStatic("var(--color-chart-", into: &buffer)
		writeCSSInt(Int(slotIndex) + 1, into: &buffer)
		buffer.append(UInt8(ascii: ")"))
	}
}

// MARK: - CSSColor
//
// typed colour values: `ColorToken` names the sheet's semantic roles, and this
// section is the door for the values a token cannot name — a hex swatch, an
// `rgba()` wash, and the `transparent` / `inherit` / `current` keywords.
//
// it lives beside the token vocabulary rather than in a file of its own: a new
// source file in this target adds its name to the embedded build's file table,
// which costs every wasm island 16 bytes even when every line of it is gated
// out. the section is host-only, so the embedded build compiles none of it and
// the island artifacts stay byte-identical.

#if !hasFeature(Embedded)

// MARK: HexColor

/// one `#rgb` / `#rrggbb` / `#rrggbbaa` colour, validated once at init.
///
/// the runtime door is failable (`init?(validating:)`) — the shape the wire
/// leaf's other validating doors use (`StyleDecl.rawIfValid`,
/// `ColorToken.init?(wireIndex:)`): anything that is not a `#` followed by
/// exactly 3, 6 or 8 ascii hex digits has no value to be spelled into css. an
/// authored literal goes through ``init(stringLiteral:)`` (`HexColor("#a5b4fc")`)
/// and traps on an invalid value. the stored text is the canonical lowercase
/// form, `#` included, so `#AABBCC` and `#aabbcc` are one value with one hash —
/// `writeCSS` emits exactly that text.
public struct HexColor: Sendable, Hashable {
	/// the canonical lowercase text, `#` included.
	public let text: String

	/// one validated hex colour, or `nil` when `text` is not `#rgb` / `#rrggbb` /
	/// `#rrggbbaa` — the runtime door. a string literal goes through the
	/// non-failable ``init(stringLiteral:)`` instead (`HexColor("#a5b4fc")`).
	public init?(validating text: String) {
		guard let canonical = HexColor.canonical(text) else { return nil }
		self.text = canonical
	}

	/// the canonical lowercase spelling of `text`, or `nil` when it is not a hex
	/// colour. scanned on the utf8 view: no regex, no Foundation.
	private static func canonical(_ text: String) -> String? {
		let bytes = Array(text.utf8)
		guard bytes.first == UInt8(ascii: "#") else { return nil }
		let digits = bytes.dropFirst()
		guard digits.count == 3 || digits.count == 6 || digits.count == 8 else { return nil }
		var out: [UInt8] = []
		out.reserveCapacity(bytes.count)
		out.append(UInt8(ascii: "#"))
		for byte in digits {
			if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
				out.append(byte)
			} else if byte >= UInt8(ascii: "a"), byte <= UInt8(ascii: "f") {
				out.append(byte)
			} else if byte >= UInt8(ascii: "A"), byte <= UInt8(ascii: "F") {
				out.append(byte + 32)
			} else {
				return nil
			}
		}
		return String(decoding: out, as: UTF8.self)
	}

	/// the css text: the canonical `#…` form.
	public var cssText: String { text }
}

extension HexColor: CSSWritable {
	/// append the canonical `#…` text.
	public func writeCSS(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: text.utf8)
	}
}

extension HexColor: StyleValue {}

extension HexColor: ExpressibleByStringLiteral {
	/// an authored hex colour: `#rgb`, `#rrggbb` or `#rrggbbaa`.
	///
	/// a literal that is not one is a programmer error: it traps when the
	/// literal is constructed, the way `StyleDecl.raw` treats authored text, so
	/// an invalid authored value never reaches the bytes. a runtime string goes
	/// through the failable ``init?(validating:)`` instead.
	public init(stringLiteral value: String) {
		guard let canonical = HexColor.canonical(value) else {
			preconditionFailure("HexColor literal '\(value)' is not #rgb, #rrggbb or #rrggbbaa")
		}
		self.text = canonical
	}
}

// MARK: CSSColorSpace

/// one css colour-interpolation space for `color-mix()`.
public enum CSSColorSpace: String, Sendable, Hashable, CaseIterable {
	/// `in srgb`.
	case srgb
}

extension CSSColorSpace: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

// MARK: CSSColor

/// one typed css colour: a sheet token, a hex, an `rgba()`, a `color-mix()` or
/// the three keywords.
///
/// no static conveniences live here on purpose: `.white` and `.surface` name
/// `ColorToken` cases, and a convenience of the same spelling would make
/// `.background(.white)` ambiguous. a token is spelled `.token(.white)`, a hex
/// `.hex("#ffffff")` (a string literal goes through `HexColor`'s literal
/// initializer) and a runtime hex `.hex(HexColor(validating: runtimeString))`;
/// the declaration factories take either this type or `ColorToken`, so the two
/// doors never collide.
public enum CSSColor: Sendable, Hashable {
	/// `var(--color-…)` — a semantic sheet token.
	case token(ColorToken)
	/// `#rgb` / `#rrggbb` / `#rrggbbaa` — a validated hex.
	case hex(HexColor)
	/// `rgba(<r>, <g>, <b>, <a>)`; channels clamp to `0...255`, alpha to `0...1`.
	case rgba(r: Int, g: Int, b: Int, a: Double)
	/// `color-mix(in <space>, <color> <percent>%, <with>)` — a mix of two colours.
	indirect case mix(space: CSSColorSpace, color: CSSColor, percent: Double, with: CSSColor)
	/// `transparent`.
	case transparent
	/// `inherit`.
	case inherit
	/// `currentColor` — the css keyword that inherits the element's `color`.
	case current

	/// the css text for this colour, built from one byte pass.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}
}

extension CSSColor: CSSWritable {
	/// append the colour's css text.
	///
	/// the `rgba()` channels clamp to `0...255` and its alpha to `0...1` (a
	/// non-finite alpha becomes `0` or `1`); a `color-mix` weight clamps to
	/// `0...100`. an out-of-range value therefore emits the nearest color css
	/// can show rather than an invalid `rgba(300, -1, …)`.
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
		case .token(let token):
			token.writeCSS(into: &buffer)
		case .hex(let hex):
			hex.writeCSS(into: &buffer)
		case .rgba(let r, let g, let b, let a):
			writeStatic("rgba(", into: &buffer)
			writeCSSInt(clampedChannel(r), into: &buffer)
			writeStatic(", ", into: &buffer)
			writeCSSInt(clampedChannel(g), into: &buffer)
			writeStatic(", ", into: &buffer)
			writeCSSInt(clampedChannel(b), into: &buffer)
			writeStatic(", ", into: &buffer)
			writeCSSDouble(clampedAlpha(a), into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .mix(let space, let color, let percent, let with):
			writeStatic("color-mix(in ", into: &buffer)
			space.writeCSS(into: &buffer)
			writeStatic(", ", into: &buffer)
			color.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: " "))
			writeCSSDouble(clampedPercent(percent), into: &buffer)
			writeStatic("%, ", into: &buffer)
			with.writeCSS(into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		case .transparent:
			writeStatic("transparent", into: &buffer)
		case .inherit:
			writeStatic("inherit", into: &buffer)
		case .current:
			writeStatic("currentColor", into: &buffer)
		}
	}
}

/// an `rgba` channel clamped to `0...255`.
private func clampedChannel(_ value: Int) -> Int {
	Swift.min(Swift.max(value, 0), 255)
}

/// an `rgba` alpha clamped to `0...1`; a non-finite value snaps to its bound.
private func clampedAlpha(_ value: Double) -> Double {
	guard value.isFinite else { return value > 0 ? 1 : 0 }
	return Swift.min(Swift.max(value, 0), 1)
}

/// a `color-mix` weight clamped to `0...100`; a non-finite value becomes `0`.
private func clampedPercent(_ value: Double) -> Double {
	guard value.isFinite else { return 0 }
	return Swift.min(Swift.max(value, 0), 100)
}

extension CSSColor: StyleValue {}

#endif
