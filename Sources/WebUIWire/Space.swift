// the numeric spacing step.
//
// `SpaceToken` names twelve steps and refuses every other one; a layout that
// wanted `--space-7`, or a multiple of the base unit, had to spell a css string
// and lost the type. `Space` is the numeric form: one `UInt16` of steps, two
// bytes, no `String` on the emit path, and every step the sheet does not
// declare still resolves through `calc(var(--space-1) * N)`.
//
// `SpaceToken` stays where it is: this type is additive until the wave that
// retires the old vocabulary.

// MARK: - Space

/// one step of the design system's `--space-*` scale.
///
/// the thirteen steps the sheet declares render as their own custom property;
/// every other step renders as a multiple of the base unit, so a layout that
/// needs `--space-7` or `--space-32` is still a typed value rather than a
/// string a call site can mistype.
public struct Space: CSSWritable, ExpressibleByIntegerLiteral {
	/// the step count: `1` is the sheet's base unit, `--space-1`.
	public let steps: UInt16

	/// a step from its count: `Space(4)` is `var(--space-4)`, `Space(7)` is
	/// `calc(var(--space-1) * 7)`.
	public init(_ steps: UInt16) {
		self.steps = steps
	}

	/// the literal door, so `padding: 4` reads as a number: `Space`'s literal
	/// type is `UInt16`, not `Int`.
	public init(integerLiteral value: UInt16) {
		self.steps = value
	}

	// MARK: emitting

	/// append the css text: `var(--space-N)` on the sheet scale, otherwise
	/// `calc(var(--space-1) * N)`.
	public func writeCSS(into buffer: inout [UInt8]) {
		buffer.reserveCapacity(buffer.count + 24)
		if Self.isSheetStep(steps) {
			writeStatic("var(--space-", into: &buffer)
			Self.writeUInt16(steps, into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		} else {
			// the sheet declares thirteen steps; a step outside them has no
			// property to name, but the base unit times a count is the same
			// length the scale would have declared for it.
			writeStatic("calc(var(--space-1) * ", into: &buffer)
			Self.writeUInt16(steps, into: &buffer)
			buffer.append(UInt8(ascii: ")"))
		}
	}

	/// the css text, built from one small byte pass.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		writeCSS(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// the custom property this step names: `--space-N` for a sheet step.
	///
	/// an off-scale step has no property of its own — the sheet declares only
	/// thirteen — so this returns the full ``cssText`` (`calc(var(--space-1) *
	/// N)`) instead of a name no stylesheet defines. a caller that needs a bare
	/// property name must stay on the sheet scale.
	public var cssVariable: String {
		guard Self.isSheetStep(steps) else { return cssText }
		var bytes: [UInt8] = []
		bytes.reserveCapacity(16)
		writeStatic("--space-", into: &bytes)
		Self.writeUInt16(steps, into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	// MARK: the scale

	/// true when the sheet declares this step as its own `--space-N` property.
	///
	/// the thirteen steps measured in `designer/assets/design-system.css`
	/// (`--space-0` through `--space-24`).
	@inline(__always)
	static func isSheetStep(_ steps: UInt16) -> Bool {
		switch steps {
			case 0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24: return true
			default: return false
		}
	}

	// MARK: digits

	/// append `value`'s decimal digits, most significant first.
	///
	/// the digits are packed into one `UInt64` eight bits apart and unpacked in
	/// reverse, so the only storage is the integer itself: no `String`, no
	/// intermediate array, no formatter. a `UInt16` is at most five digits
	/// (`65535`), which is why five bytes of packing is the whole budget.
	@inline(__always)
	static func writeUInt16(_ value: UInt16, into buffer: inout [UInt8]) {
		var remainder = value
		var packed: UInt64 = 0
		var digits = 0
		repeat {
			let digit = UInt8(remainder % 10)
			remainder /= 10
			packed |= UInt64(digit) << (digits * 8)
			digits += 1
		} while remainder != 0

		buffer.reserveCapacity(buffer.count + digits)
		while digits > 0 {
			digits -= 1
			let digit = UInt8((packed >> (digits * 8)) & 0xff)
			buffer.append(UInt8(ascii: "0") + digit)
		}
	}
}
