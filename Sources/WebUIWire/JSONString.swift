// MARK: - one json string literal
//
// five targets hand-rolled the same encoder: the runtime config's build stamp,
// the island envelope's args, the upload protocol's error fields, the canva
// probe's page script and the canvas accessibility mirror. their escape sets
// had drifted in spelling (`String(format:)` in two, a radix-16 pad in
// another) while producing the same bytes — a divergence one edit away from a
// wire bug. this is the one encoder they all call.
//
// the escaping is deliberate and byte-stable:
//
//   backslash        `\\`
//   quote            `\"`
//   newline          `\n`
//   carriage return  `\r`
//   tab              `\t`
//   any scalar < 0x20  `\uXXXX`, four lowercase hex digits (`\u0000` for NUL)
//
// everything else — including `/`, `'` and every non-ASCII scalar — is
// emitted verbatim. that is the set the five encoders already agreed on, so
// the shared door changes no served byte; `WebUIMathAndCodecTests` pins the
// exact output for quote, backslash, controls and a non-BMP surrogate pair.
//
// the two hex digits of a control are computed arithmetically rather than
// looked up in a table: a static `[UInt8]` table costs a data segment and two
// GOT entries in every island that quotes a string, and the nibble arithmetic
// is four bytes of branchless scalar math.

public enum JSONString {

	/// `text` as a quoted, escaped json string literal.
	///
	/// foundation-free: no `String(format:)`, no `CharacterSet`, no locale
	/// tables — the embedded runtime carries none of them.
	@inline(never)
	public static func quote(_ text: String) -> String {
		var result = "\""
		for scalar in text.unicodeScalars {
			switch scalar.value {
			case 0x22: result += "\\\""
			case 0x5C: result += "\\\\"
			case 0x0A: result += "\\n"
			case 0x0D: result += "\\r"
			case 0x09: result += "\\t"
			case 0x00 ... 0x1F:
				result += "\\u00"
				let high = UInt8(scalar.value >> 4)
				result.unicodeScalars.append(Unicode.Scalar(high < 10 ? 48 + high : 87 + high))
				let low = UInt8(scalar.value & 0x0F)
				result.unicodeScalars.append(Unicode.Scalar(low < 10 ? 48 + low : 87 + low))
			default:
				result.unicodeScalars.append(scalar)
			}
		}
		result += "\""
		return result
	}
}
