// the css byte sink.
//
// a css value writes its own utf8 bytes into a caller's buffer. nothing on the
// path builds a `String`: a declaration rendered into a page reuses the page's
// own storage, and a wasm island links no formatter it does not call.
//
// the protocol is the value side of the contract. the sheet compiler owns the
// buffer, the separators between declarations, and the selector a rule wraps
// them in.

// MARK: - CSSWritable

/// a css value that writes its own utf8 bytes.
///
/// one requirement: append the css text. `Hashable` is part of the contract
/// because a value is also a token's input — the fold is over the same bytes,
/// so two values that write the same bytes must be the same value.
public protocol CSSWritable: Sendable, Hashable {
	/// append this value's css text, as utf8 bytes.
	func writeCSS(into buffer: inout [UInt8])
}

// MARK: - the default fold

extension CSSWritable {
	/// fold the bytes ``writeCSS(into:)`` emits into `hash`, without building a
	/// `String`.
	///
	/// the fold is `StyleHash`'s own (`state ^= byte; state &*= prime`) over
	/// exactly the bytes `writeCSS` writes, so a token minted from a value and a
	/// token minted from the value's text agree.
	///
	/// no `0xff` terminator. `StyleHash.combine(_ text:)` appends one because
	/// two texts could otherwise concatenate into a third text's byte stream,
	/// and `Style`'s declaration fold depends on that per-component separation
	/// (`property`, `":"`, `value`, `";"`). a value's byte stream is composed by
	/// its caller, so a terminator here would change every hash the existing
	/// declaration fold mints and would make a hash depend on how many fragments
	/// a value happened to be built from. the relation is `combine(text)` ==
	/// this fold followed by one `combine` of `0xff`, and
	/// `CSSWritableCoreTests` pins it.
	public func foldCSSHash(into hash: inout StyleHash) {
		// a scratch buffer, not a `String`: the bytes are the hash's input and
		// nothing outside this call observes them.
		var scratch: [UInt8] = []
		scratch.reserveCapacity(32)
		writeCSS(into: &scratch)
		for byte in scratch { hash.combine(byte) }
	}
}

// MARK: - static text

/// append a compile-time string's bytes to `buffer`, with no `String` on the path.
///
/// `StaticString` is the framework's spelling for css vocabulary the compiler
/// already holds (`var(--space-`, `calc(`, a closing `)`), so the emitters never
/// allocate for text that is fixed at compile time.
@inline(__always)
public func writeStatic(_ text: StaticString, into buffer: inout [UInt8]) {
	text.withUTF8Buffer { buffer.append(contentsOf: $0) }
}

// MARK: - RawCSSValue

/// a raw css value — the one audited escape hatch for text the typed vocabulary
/// does not carry yet.
///
/// two doors, and the difference is who authored the text:
///
/// - ``init(stringLiteral:)`` is the escape hatch. a string literal is
///   compile-time authored, so its bytes are stored unchanged; a reader audits
///   it where it is written, and `ExpressibleByStringLiteral` is what lets
///   `let value: RawCSSValue = "..."` read like the string it replaces.
/// - ``init(validating:)`` is the runtime door. it refuses the bytes that would
///   end the value's own context early (`;`, `{`, `}`) and the sequence that
///   would end a `<style>` element (`</style`, any casing).
///
/// there is no trapping initializer: a library never crashes on a caller's
/// value. a caller holding untrusted text gets `nil` from the validating door
/// and decides what to do, and ``isValid`` reports the same verdict for bytes
/// that came in through the literal door.
///
/// the `ExpressibleByStringLiteral` conformance lives in a `#if
/// !hasFeature(Embedded)` extension below: embedded swift marks the protocol's
/// `StringLiteralType` associated type unavailable, and `WebUIWire` is the leaf
/// the wasm islands compile, so the literal door is a host convenience while the
/// validating and unchecked doors are the ones an island can call.
public struct RawCSSValue: CSSWritable {
	/// the value's utf8 bytes, exactly as authored.
	public let bytes: [UInt8]

	/// the validated door: `nil` when `text` carries a structural escape.
	public init?(validating text: String) {
		let bytes = Array(text.utf8)
		guard Self.isInjectionFree(bytes) else { return nil }
		self.bytes = bytes
	}

	/// the authored door an embedded build uses in place of the literal one.
	///
	/// embedded swift cannot express `ExpressibleByStringLiteral`, and the wasm
	/// leaves still author declarations. this stores the text unchanged, exactly
	/// like the literal door, and ``isValid`` reports what the validating door
	/// would have refused.
	public static func authored(_ text: String) -> RawCSSValue {
		RawCSSValue(rawBytes: Array(text.utf8))
	}

	/// the unchecked door both authoring paths end at.
	private init(rawBytes: [UInt8]) {
		self.bytes = rawBytes
	}

	/// true when the stored bytes carry no structural escape.
	public var isValid: Bool {
		Self.isInjectionFree(bytes)
	}

	/// append the stored bytes, verbatim.
	public func writeCSS(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: bytes)
	}

	/// true when `bytes` contains no `;`, `{`, `}` and no `</style`.
	///
	/// the scan is over bytes: every character it looks for is ascii, and an
	/// ascii byte never appears inside a multi-byte scalar's encoding, so a
	/// byte scan sees exactly what a scalar scan sees. the end-tag match is
	/// case-insensitive because html's own raw-text end-tag scan is.
	static func isInjectionFree(_ bytes: [UInt8]) -> Bool {
		let semicolon = UInt8(ascii: ";")
		let openBrace = UInt8(ascii: "{")
		let closeBrace = UInt8(ascii: "}")
		let lessThan = UInt8(ascii: "<")

		var index = 0
		while index < bytes.count {
			let byte = bytes[index]
			switch byte {
				case semicolon, openBrace, closeBrace:
					return false
				case lessThan:
					if Self.opensEndTag(bytes, at: index) { return false }
				default:
					break
			}
			index += 1
		}
		return true
	}

	/// true when `bytes` holds `</style` at `index`, any casing.
	///
	/// the length check runs before any subscript so the scan needs no bounds
	/// arithmetic at the call site.
	private static func opensEndTag(_ bytes: [UInt8], at index: Int) -> Bool {
		// `</` then five letters of `style`, lowercased.
		guard index + 7 <= bytes.count else { return false }
		guard bytes[index + 1] == UInt8(ascii: "/") else { return false }
		let style: [UInt8] = [0x73, 0x74, 0x79, 0x6c, 0x65]
		for offset in 0..<5 {
			// `| 0x20` folds an ascii letter's case and changes no other byte
			// into a letter's value.
			if bytes[index + 2 + offset] | 0x20 != style[offset] { return false }
		}
		return true
	}
}

#if !hasFeature(Embedded)
extension RawCSSValue: ExpressibleByStringLiteral {
	/// the literal door: stores the literal's bytes unchanged.
	///
	/// a string literal is compile-time authored, which is what makes this the
	/// audited hatch rather than an unchecked one. ``isValid`` reports whether
	/// the authored bytes carry a structural escape.
	public init(stringLiteral value: String) {
		self.bytes = Array(value.utf8)
	}
}
#endif
