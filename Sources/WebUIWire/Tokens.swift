// the design vocabulary that both the host and the Embedded-Swift chart
// engine name: the spacing scale, the semantic colour roles, and the chart
// series palette. this leaf has no dependencies — the wasm client can carry
// these enums without dragging in `Logging`, NIO, or `Foundation`.

// MARK: - SpaceToken

/// the spacing scale's named steps, each naming the `--space-N` custom property it renders against.
public enum SpaceToken: Int, CaseIterable, Sendable, Hashable {
	case one = 1, two = 2, three = 3, four = 4, five = 5, six = 6
	case eight = 8, ten = 10, twelve = 12, sixteen = 16, twenty = 20, twentyFour = 24

	public var cssVariable: String { "--space-\(rawValue)" }
}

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

	public var cssVariable: String { "--\(rawValue)" }

	/// compact 1-byte wire tag (`0...16`) for binary island framing.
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

extension SpaceToken: CSSWritable {
	/// `var(--space-N)` — the same bytes ``Space`` writes for a sheet step.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeStatic("var(--space-", into: &buffer)
		writeCSSInt(rawValue, into: &buffer)
		buffer.append(UInt8(ascii: ")"))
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
