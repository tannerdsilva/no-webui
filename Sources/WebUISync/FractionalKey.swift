import WebUIWire

// MARK: - fractional key
//
// an ordering key for a sibling list (D10). the point is that a reorder writes
// one new key instead of rewriting every sibling's position: inserting between
// two neighbours mints a key strictly between theirs, so no other element's key
// moves. that is what makes a move one op rather than a rewrite of the tail.
//
// the representation is a big-endian base-256 fraction: the bytes are digits
// after an implicit radix point. comparison pads the shorter key with zero
// bytes on the right, and the canonical form strips trailing zero bytes, so
// equal keys have equal bytes and `Hashable` stays structural.

/// an arbitrary-precision ordering key: a big-endian base-256 fraction.
///
/// `[1]` is 1/256, `[1, 128]` is 1/256 + 128/65536, and the empty key is the
/// minimum. ``between(_:_:)`` mints a key strictly between two neighbours (or
/// before / after an open end) without touching any other key.
public struct FractionalKey: Sendable, Hashable, Comparable {

	/// the empty key — the minimum.
	public static let minimum = FractionalKey(bytes: [])

	/// the key's base-256 digits, canonical (no trailing zero byte).
	public private(set) var bytes: [UInt8]

	/// build a key from its digits; trailing zero bytes are stripped.
	public init(bytes: [UInt8]) {
		self.bytes = FractionalKey.canonical(bytes)
	}

	/// build a one-digit key.
	public init(_ byte: UInt8) {
		self.init(bytes: [byte])
	}

	/// whether this key is the minimum (the empty key).
	public var isMinimum: Bool { bytes.isEmpty }

	public static func < (lhs: FractionalKey, rhs: FractionalKey) -> Bool {
		let count = max(lhs.bytes.count, rhs.bytes.count)
		var index = 0
		while index < count {
			let left = index < lhs.bytes.count ? lhs.bytes[index] : 0
			let right = index < rhs.bytes.count ? rhs.bytes[index] : 0
			if left != right { return left < right }
			index += 1
		}
		return false
	}

	/// a key strictly greater than this one.
	public func successor() -> FractionalKey {
		guard let last = bytes.last else { return FractionalKey(bytes: [1]) }
		if last < 255 {
			return FractionalKey(bytes: Array(bytes.dropLast()) + [last + 1])
		}
		return FractionalKey(bytes: bytes + [1])
	}

	/// a key strictly between `lower` and `upper`.
	///
	/// either end may be `nil` (an open end). returns `nil` when the interval is
	/// empty — `lower == upper`, or `upper` is the minimum key.
	public static func between(_ lower: FractionalKey?, _ upper: FractionalKey?) -> FractionalKey? {
		switch (lower, upper) {
		case (nil, nil):
			return FractionalKey(bytes: [128])
		case (nil, .some(let upper)):
			guard let index = upper.bytes.firstIndex(where: { $0 != 0 }) else { return nil }
			if upper.bytes[index] >= 2 {
				return FractionalKey(bytes: Array(upper.bytes[0..<index]) + [upper.bytes[index] / 2])
			}
			return FractionalKey(bytes: Array(upper.bytes[0..<index]) + [0, 128])
		case (.some(let lower), nil):
			return lower.successor()
		case (.some(let lower), .some(let upper)):
			guard lower < upper else { return nil }
			let count = max(lower.bytes.count, upper.bytes.count)
			var index = 0
			var low: UInt8 = 0
			var high: UInt8 = 0
			while index < count {
				low = index < lower.bytes.count ? lower.bytes[index] : 0
				high = index < upper.bytes.count ? upper.bytes[index] : 0
				if low != high { break }
				index += 1
			}
			guard index < count else { return nil }
			if high - low >= 2 {
				var digits = FractionalKey.paddedPrefix(lower.bytes, length: index)
				digits.append(low + (high - low) / 2)
				return FractionalKey(bytes: digits)
			}
			// the digits are adjacent, so the new key keeps `lower`'s prefix and
			// goes deeper than its tail: `prefix + low + successor(tail)` is
			// greater than `lower` (the tail grew) and less than `upper` (the
			// digit at `index` is still `low`).
			var digits = FractionalKey.paddedPrefix(lower.bytes, length: index)
			digits.append(low)
			let tail = Array(lower.bytes.dropFirst(index + 1))
			digits.append(contentsOf: FractionalKey(bytes: tail).successor().bytes)
			return FractionalKey(bytes: digits)
		}
	}

	/// the first `length` digits of `bytes`, zero-padded when `bytes` is shorter.
	///
	/// the padding matters when `lower` ends before the first differing digit:
	/// appending the shared digit without it would shift the new key's digits
	/// left and could mint `upper` itself.
	private static func paddedPrefix(_ bytes: [UInt8], length: Int) -> [UInt8] {
		var prefix = Array(bytes.prefix(length))
		while prefix.count < length { prefix.append(0) }
		return prefix
	}

	/// strip trailing zero bytes, so the same fraction has one representation.
	private static func canonical(_ bytes: [UInt8]) -> [UInt8] {
		var end = bytes.count
		while end > 0 && bytes[end - 1] == 0 { end -= 1 }
		return Array(bytes[0..<end])
	}
}
