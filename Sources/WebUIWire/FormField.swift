// MARK: - FormField
//
// one compile-checked form field: a wire name, the value type it decodes to,
// and the input kind a control renders for it. `FormValues` stays the runtime
// carrier of posted text; `FormFieldValue` is the typed door onto it, so a
// handler cannot read an int field as a string without saying so.
//
// `FormValues` already owns the untyped getters (`string`, `int`, `bool`) and
// the `FieldID` door. this file adds no member to it — a field is a
// declaration, and the decode is a static function on the value type.

/// the control kind a form field renders as.
///
/// closed on purpose: the set is the html input types a typed value maps to,
/// so a `FormFieldValue` names one it can actually round-trip.
public enum InputKind: String, Sendable, Hashable, CaseIterable {
	/// a single-line text entry.
	case text
	/// a numeric entry.
	case number
	/// a checkbox.
	case checkbox
	/// an email address entry.
	case email
	/// a masked password entry.
	case password
	/// a file upload.
	case file
	/// a value carried in the form but not shown.
	case hidden
	/// a search entry.
	case search
	/// a telephone number entry.
	case tel
	/// a url entry.
	case url
	/// a date entry.
	case date
	/// a multi-line text entry.
	case textarea
}

/// the accept vocabulary a file field advertises.
///
/// a closed set of the mime types the framework's own controls accept; the raw
/// value is the exact `accept="…"` token.
public enum MIMEType: String, Sendable, Hashable, CaseIterable {
	/// plain text.
	case plainText = "text/plain"
	/// comma-separated values.
	case csv = "text/csv"
	/// json.
	case json = "application/json"
	/// a pdf document.
	case pdf = "application/pdf"
	/// a png image.
	case png = "image/png"
	/// a jpeg image.
	case jpeg = "image/jpeg"
	/// a gif image.
	case gif = "image/gif"
	/// a webp image.
	case webp = "image/webp"
	/// an svg image.
	case svg = "image/svg+xml"
	/// a zip archive.
	case zip = "application/zip"
	/// a gzip archive.
	case gzip = "application/gzip"
	/// an untyped byte stream.
	case octetStream = "application/octet-stream"
}

/// how a form's fields are encoded into the request body.
public enum FormEncoding: String, Sendable, Hashable, CaseIterable {
	/// `application/x-www-form-urlencoded` — the browser default.
	case urlencoded = "application/x-www-form-urlencoded"
	/// `multipart/form-data` — required for file uploads.
	case multipart = "multipart/form-data"
	/// `text/plain` — the browser's debugging encoding.
	case plainText = "text/plain"
}

/// a value type that can round-trip through an html form input and the
/// server's form decode.
public protocol FormFieldValue: Sendable {
	/// the input kind a control renders for this value type by default.
	static var defaultInputKind: InputKind { get }
	/// decode the posted text into a value, or nil when the text is not one.
	static func decodeFormValue(_ raw: String) -> Self?
}

// MARK: - the stdlib conformances

extension String: FormFieldValue {
	/// a string field is a text entry.
	public static var defaultInputKind: InputKind { .text }

	/// text decodes as itself, the empty string included.
	public static func decodeFormValue(_ raw: String) -> String? { raw }
}

extension Int: FormFieldValue {
	/// an integer field is a numeric entry.
	public static var defaultInputKind: InputKind { .number }

	/// decode the strict integer spelling; anything else is not an integer.
	public static func decodeFormValue(_ raw: String) -> Int? { Int(raw) }
}

extension Double: FormFieldValue {
	/// a double field is a numeric entry.
	public static var defaultInputKind: InputKind { .number }

	/// decode the stdlib's decimal spelling; anything else is not a double.
	public static func decodeFormValue(_ raw: String) -> Double? { Double(raw) }
}

extension Bool: FormFieldValue {
	/// a bool field is a checkbox.
	public static var defaultInputKind: InputKind { .checkbox }

	/// decode the spellings a browser posts for checkboxes and switches —
	/// the same vocabulary `FormValues.bool(_:)` reads.
	public static func decodeFormValue(_ raw: String) -> Bool? {
		switch raw.lowercased() {
		case "true", "1", "on", "yes": return true
		case "false", "0", "off", "no": return false
		default: return nil
		}
	}
}

// MARK: - the wire value types

/// a form value that is a syntactically plausible email address.
///
/// the check is a shape check, not a deliverability check: one `@`, a
/// non-empty local part, a dotted domain, and no whitespace. it rejects the
/// typos a form actually carries; it never claims an address exists.
public struct EmailAddress: FormFieldValue, Hashable {
	/// the address as posted.
	public let rawValue: String

	/// make an address from its posted text, or nil when the text is not one.
	public init?(_ raw: String) {
		guard Self.isWellFormed(raw) else { return nil }
		self.rawValue = raw
	}

	/// an email field is an email entry.
	public static var defaultInputKind: InputKind { .email }

	/// decode posted text into an address, or nil when the text is not one.
	public static func decodeFormValue(_ raw: String) -> EmailAddress? { EmailAddress(raw) }

	/// the shape check: one `@`, text on both sides, a dotted domain, and no
	/// whitespace anywhere.
	private static func isWellFormed(_ raw: String) -> Bool {
		guard !raw.isEmpty, raw.utf8.count <= 254 else { return false }
		guard !raw.contains(where: { $0.isWhitespace }) else { return false }
		let parts = raw.split(separator: "@", omittingEmptySubsequences: false)
		guard parts.count == 2 else { return false }
		let local = parts[0]
		let domain = parts[1]
		guard !local.isEmpty, !domain.isEmpty else { return false }
		guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix(".") else { return false }
		guard !local.hasPrefix("."), !local.hasSuffix(".") else { return false }
		return true
	}
}

/// a form value that is a password entry.
///
/// the secret is carried as posted and never rendered back; validation is
/// only what a password field can know synchronously — non-empty, bounded,
/// and free of line breaks.
public struct Password: FormFieldValue, Hashable {
	/// the secret as posted.
	public let secret: String

	/// make a password from its posted text, or nil when the text cannot be a
	/// password entry.
	public init?(_ raw: String) {
		guard !raw.isEmpty, raw.utf8.count <= 1_024 else { return nil }
		guard !raw.contains(where: { $0 == "\n" || $0 == "\r" }) else { return nil }
		self.secret = raw
	}

	/// a password field is a masked password entry.
	public static var defaultInputKind: InputKind { .password }

	/// decode posted text into a password, or nil when the text cannot be one.
	public static func decodeFormValue(_ raw: String) -> Password? { Password(raw) }
}

extension Password: CustomStringConvertible {
	/// the redacted form — a secret never prints itself into a log.
	public var description: String { "Password(redacted)" }
}

// MARK: - FormField

/// one compile-checked form field: its wire name, its value type, and the
/// declaration-site identity its control renders as a dom id.
///
/// `Label(for:)`, `Input(field:)`, and `FormValues` decoding all name the same
/// `FormField`, so a field's name and its value type cannot disagree at a call
/// site.
///
/// the hybrid contract: `name=` stays the readable ``wireName`` — the spelling a
/// password manager and a browser's autofill heuristics key off — while the
/// `id=` / `for=` pair is the obfuscated ``token`` folded from the declaration
/// site. two forms that both declare `"email"` in different files therefore
/// render distinct dom ids and post the same `name="email"`. a field that wants
/// neither readable spelling is minted by ``obfuscated(_:file:line:)``.
public struct FormField<Value: FormFieldValue>: Sendable, Hashable, DOMTarget {
	/// the name the browser posts the field under.
	///
	/// readable on purpose: it is the one spelling the client's autofill reads.
	public let wireName: String

	/// the 8-byte identity this field's control renders as its dom id.
	///
	/// folded from `(#fileID, #line, wireName)` under the form-field domain
	/// salt, so identity is the declaration site, not the posted text.
	public let token: IDToken

	/// name the field with a static string — the spelling every site shares.
	///
	/// `file` and `line` default to the caller's own position, so two
	/// declarations of the same name in different files mint different tokens.
	public init(_ name: StaticString, file: StaticString = #fileID, line: UInt = #line) {
		let wireName = "\(name)"
		self.wireName = wireName
		self.token = formFieldToken(file: file, line: line, wireName: wireName)
	}

	/// name the field with a runtime string, for a field generated from data.
	public init(wireName: String, file: StaticString = #fileID, line: UInt = #line) {
		self.wireName = wireName
		self.token = formFieldToken(file: file, line: line, wireName: wireName)
	}

	/// an internal field whose posted name is obfuscated too.
	///
	/// the readable `key` never reaches the wire: the wire name is
	/// `f-<8 base36>` folded from `(key, file, line)`. this is the door for a
	/// form the framework itself composes, where there is no autofill
	/// heuristic to serve and no reason to expose the field's meaning in the
	/// markup.
	public static func obfuscated(
		_ key: StaticString,
		file: StaticString = #fileID,
		line: UInt = #line
	) -> FormField<Value> {
		FormField<Value>(
			wireName: obfuscatedWireName(key, file: file, line: line),
			file: file,
			line: line
		)
	}

	/// the input kind a bare field of this value type renders as.
	public var inputKind: InputKind { Value.defaultInputKind }

	/// decode posted text into this field's value type.
	public func decode(_ raw: String) -> Value? { Value.decodeFormValue(raw) }

	/// decode this field out of a parsed form, or nil when the form did not
	/// carry the field or its text is not the value type.
	public func decode(_ values: FormValues) -> Value? {
		values[wireName].flatMap(Value.decodeFormValue)
	}
}

// MARK: - the mint
//
// a field's identity is its declaration site, not its text: two forms that both
// post `"email"` from different files are different controls, and the dom ids
// they render must not collide. the fold runs under a domain salt so a field
// token can never equal a `MintedDOMTarget` minted from the same text.

/// the form-field domain salt: `formfld` in ascii, folded as a seed word.
private let formFieldDomainSalt: UInt64 = 0x666f_726d_666c_64

/// the minted identity for one field declaration.
private func formFieldToken(file: StaticString, line: UInt, wireName: String) -> IDToken {
	var hash = StyleHash(seed: formFieldDomainSalt)
	fold(file, into: &hash)
	hash.combine(UInt64(line))
	hash.combine(wireName)
	return IDToken(rawHash: hash.state)
}

/// the `f-<8 base36>` wire name an obfuscated field posts under.
private func obfuscatedWireName(_ key: StaticString, file: StaticString, line: UInt) -> String {
	var hash = StyleHash(seed: formFieldDomainSalt)
	fold(file, into: &hash)
	hash.combine(UInt64(line))
	fold(key, into: &hash)
	return hash.token(prefix: "f-")
}

/// fold a static string's utf8 bytes, then the `0xff` terminator
/// ``StyleHash/combine(_:)-(String)`` appends — the static-string twin of that
/// door, so a compile-time spelling costs no `String`.
private func fold(_ text: StaticString, into hash: inout StyleHash) {
	text.withUTF8Buffer { bytes in
		for byte in bytes { hash.combine(byte) }
	}
	hash.combine(0xff as UInt8)
}
