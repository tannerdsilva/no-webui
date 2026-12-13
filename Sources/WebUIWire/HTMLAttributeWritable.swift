// the html attribute byte sink.
//
// an attribute value writes escaped utf8 bytes into the caller's buffer, so a
// value that needs no escaping costs one scan and no `String`, and a value that
// needs it pays only for the bytes it actually rewrites.
//
// the escape set is `htmlEscape`'s, byte for byte. that is the point of the
// type: a value that moves off the string path onto this sink keeps the served
// bytes identical, and `CSSWritableCoreTests` asserts the two agree.

// MARK: - HTMLAttributeWritable

/// an html attribute value that writes its own escaped bytes.
///
/// one requirement: append the attribute text. the caller owns the quotes; this
/// protocol owns the escaping of what goes between them.
public protocol HTMLAttributeWritable: Sendable {
	/// append this value's escaped attribute bytes.
	func writeAttribute(into buffer: inout [UInt8])
}

// MARK: - the byte emitters

/// append a compile-time string's bytes to `buffer` — attribute text that is
/// already safe (a name, a quoted pair, a separating space) and needs no escape
/// pass.
@inline(__always)
public func writeStaticAttribute(_ text: StaticString, into buffer: inout [UInt8]) {
	writeStatic(text, into: &buffer)
}

/// append `bytes`, escaped as html attribute text.
///
/// `&`, `"`, `<`, `>` and `'` become `&amp;`, `&quot;`, `&lt;`, `&gt;` and
/// `&#39;` — the exact sequences `htmlEscape` emits, so the byte-identity a
/// style migration depends on holds for the apostrophe too, not only for the
/// four structural characters.
///
/// every escaped form is a pure ascii byte sequence: nothing here allocates a
/// `String`, and because an ascii byte never appears inside a multi-byte
/// scalar's encoding, a byte scan sees exactly what a scalar scan sees.
@inline(__always)
public func writeEscapedAttributeBytes(_ bytes: some Sequence<UInt8>, into buffer: inout [UInt8]) {
	for byte in bytes {
		switch byte {
			case UInt8(ascii: "&"): writeStatic("&amp;", into: &buffer)
			case UInt8(ascii: "\""): writeStatic("&quot;", into: &buffer)
			case UInt8(ascii: "<"): writeStatic("&lt;", into: &buffer)
			case UInt8(ascii: ">"): writeStatic("&gt;", into: &buffer)
			case UInt8(ascii: "'"): writeStatic("&#39;", into: &buffer)
			default: buffer.append(byte)
		}
	}
}
