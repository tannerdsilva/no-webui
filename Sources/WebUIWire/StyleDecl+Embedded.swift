#if hasFeature(Embedded)

// MARK: - StyleDecl (embedded)

/// one css declaration on the embedded build: the property and value bytes a
/// typed factory emits.
///
/// the host-facing ``StyleDecl`` enum (its full typed case set, projections and
/// audited raw door) is host surface; an island is size-bound and the
/// lean-symbol gate fails any artifact that names it. the embedded build keeps
/// the one shape the island style catalogs need — the canonical
/// `property:value;` byte pair — under a nominal type the gate does not claim,
/// and `StyleDecl` stays the source spelling through the typealias below.
public struct EmbeddedStyleDecl: CSSWritable, Sendable, Hashable {
	/// the css property name, as emitted bytes.
	let propertyBytes: [UInt8]
	/// the css value, as emitted bytes.
	let valueBytes: [UInt8]

	init(property: StaticString, value: [UInt8]) {
		self.propertyBytes = property.withUTF8Buffer { Array($0) }
		self.valueBytes = value
	}

	init(propertyBytes: [UInt8], valueBytes: [UInt8]) {
		self.propertyBytes = propertyBytes
		self.valueBytes = valueBytes
	}

	/// the emitted bytes of a typed value.
	static func emitted<V: CSSWritable>(_ value: V) -> [UInt8] {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(24)
		value.writeCSS(into: &bytes)
		return bytes
	}

	/// the emitted bytes of a raw integer value.
	static func emittedInt(_ value: Int) -> [UInt8] {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(8)
		writeCSSInt(value, into: &bytes)
		return bytes
	}

	// MARK: colour

	public static func background(_ color: ColorToken) -> Self {
		Self(property: "background", value: emitted(color))
	}

	public static func color(_ color: ColorToken) -> Self {
		Self(property: "color", value: emitted(color))
	}

	// MARK: typography

	public static func fontSize(_ token: FontSizeToken) -> Self {
		Self(property: "font-size", value: emitted(token))
	}

	public static func fontWeight(_ token: FontWeightToken) -> Self {
		Self(property: "font-weight", value: emitted(token))
	}

	public static func fontFamily(_ token: FontFamilyToken) -> Self {
		Self(property: "font-family", value: emitted(token))
	}

	// MARK: spacing

	public static func gap(_ space: Space) -> Self {
		Self(property: "gap", value: emitted(space))
	}

	public static func gap(_ length: CSSLength) -> Self {
		Self(property: "gap", value: emitted(length))
	}

	public static func padding(_ space: Space) -> Self {
		Self(property: "padding", value: emitted(space))
	}

	public static func padding(vertical: Space, horizontal: Space) -> Self {
		var value: [UInt8] = []
		value.reserveCapacity(32)
		vertical.writeCSS(into: &value)
		value.append(UInt8(ascii: " "))
		horizontal.writeCSS(into: &value)
		return Self(property: "padding", value: value)
	}

	public static func marginInlineEnd(_ space: Space) -> Self {
		Self(property: "margin-inline-end", value: emitted(space))
	}

	public static func marginInlineStart(_ space: Space) -> Self {
		Self(property: "margin-inline-start", value: emitted(space))
	}

	// MARK: box model

	public static func width(_ length: CSSLength) -> Self {
		Self(property: "width", value: emitted(length))
	}

	public static func height(_ length: CSSLength) -> Self {
		Self(property: "height", value: emitted(length))
	}

	public static func minWidth(_ length: CSSLength) -> Self {
		Self(property: "min-width", value: emitted(length))
	}

	public static func minHeight(_ length: CSSLength) -> Self {
		Self(property: "min-height", value: emitted(length))
	}

	// MARK: layout

	public static func display(_ value: DisplayValue) -> Self {
		Self(property: "display", value: emitted(value))
	}

	public static func flex(_ shorthand: FlexShorthand) -> Self {
		Self(property: "flex", value: emitted(shorthand))
	}

	public static func flexDirection(_ value: FlexDirectionValue) -> Self {
		Self(property: "flex-direction", value: emitted(value))
	}

	public static func flexWrap(_ value: FlexWrapValue) -> Self {
		Self(property: "flex-wrap", value: emitted(value))
	}

	public static func alignItems(_ value: AlignItemsValue) -> Self {
		Self(property: "align-items", value: emitted(value))
	}

	public static func justifyContent(_ value: JustifyContentValue) -> Self {
		Self(property: "justify-content", value: emitted(value))
	}

	public static func overflow(_ value: OverflowValue) -> Self {
		Self(property: "overflow", value: emitted(value))
	}

	public static func position(_ value: PositionValue) -> Self {
		Self(property: "position", value: emitted(value))
	}

	public static func order(_ value: Int) -> Self {
		Self(property: "order", value: emittedInt(value))
	}

	public static func appearance(_ value: AppearanceValue) -> Self {
		Self(property: "appearance", value: emitted(value))
	}

	public static func gridColumn(_ value: GridLineValue) -> Self {
		Self(property: "grid-column", value: emitted(value))
	}

	public static func gridRow(_ value: GridLineValue) -> Self {
		Self(property: "grid-row", value: emitted(value))
	}

	public static func columns(_ count: Int) -> Self {
		Self(property: "columns", value: emittedInt(count))
	}

	public static func colorScheme(_ value: ColorSchemeValue) -> Self {
		Self(property: "color-scheme", value: emitted(value))
	}

	// MARK: borders, radii and elevation

	static func borderValue(_ width: BorderWidth, _ color: ColorToken) -> [UInt8] {
		var value: [UInt8] = []
		value.reserveCapacity(48)
		width.writeCSS(into: &value)
		writeStatic(" solid ", into: &value)
		color.writeCSS(into: &value)
		return value
	}

	public static func border(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border", value: borderValue(width, color))
	}

	public static func borderTop(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border-top", value: borderValue(width, color))
	}

	public static func borderBottom(_ width: BorderWidth, color: ColorToken) -> Self {
		Self(property: "border-bottom", value: borderValue(width, color))
	}

	public static func cornerRadius(_ radius: RadiusToken) -> Self {
		Self(property: "border-radius", value: emitted(radius))
	}

	// MARK: interaction and text flow

	public static func cursor(_ value: CursorValue) -> Self {
		Self(property: "cursor", value: emitted(value))
	}

	public static func touchAction(_ value: TouchActionValue) -> Self {
		Self(property: "touch-action", value: emitted(value))
	}

	public static func outline(_ value: OutlineValue) -> Self {
		Self(property: "outline", value: emitted(value))
	}

	// MARK: the audited door

	/// one declaration from a property and a value the vocabulary does not name.
	static func custom(_ property: CSSProperty, _ value: RawCSSValue) -> Self {
		Self(propertyBytes: Array(property.rawValue.utf8), valueBytes: emitted(value))
	}

	/// the authored door: traps on an invalid property name, an empty value, or
	/// a value carrying a structural escape.
	public static func raw(_ property: CSSProperty, _ value: String) -> Self {
		guard let declaration = rawIfValid(property, value) else {
			preconditionFailure("StyleDecl.raw: invalid property name or unsafe value for \(property.rawValue)")
		}
		return declaration
	}

	/// one declaration from a property and a value the vocabulary does not name,
	/// or `nil` when the name or value would end the declaration or the style
	/// element.
	public static func rawIfValid(_ property: CSSProperty, _ value: String) -> Self? {
		guard isValidPropertyName(property.rawValue) else { return nil }
		guard !value.isEmpty else { return nil }
		let lowered = value.lowercased()
		for sequence in ["{", "}", ";", "/*", "</style"] {
			if containsUTF8(value, sequence) || containsUTF8(lowered, sequence) { return nil }
		}
		return .custom(property, RawCSSValue.authored(value))
	}

	// MARK: emitting

	/// append `property:value;` — the canonical declaration bytes.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeProperty(into: &buffer)
		buffer.append(UInt8(ascii: ":"))
		writeValue(into: &buffer)
		buffer.append(UInt8(ascii: ";"))
	}

	/// append the css property name.
	public func writeProperty(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: propertyBytes)
	}

	/// append the css value.
	public func writeValue(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: valueBytes)
	}

	/// whether this declaration names `property`, compared by the emitted name.
	public func names(_ property: CSSProperty) -> Bool {
		var theirs: [UInt8] = []
		theirs.reserveCapacity(24)
		property.writeCSS(into: &theirs)
		return propertyBytes == theirs
	}

	/// whether this declaration and `other` name the same property.
	public func namesSameProperty(as other: StyleDecl) -> Bool {
		propertyBytes == other.propertyBytes
	}

	/// fold this declaration into `hash` exactly as the string fold did: four
	/// terminated segments — `property`, `:`, `value`, `;`.
	public func writeHash(into hash: inout StyleHash) {
		var scratch: [UInt8] = []
		scratch.reserveCapacity(32)

		writeProperty(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ":"))
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		writeValue(into: &scratch)
		hash.combine(scratch, terminator: 0xff)

		scratch.removeAll(keepingCapacity: true)
		scratch.append(UInt8(ascii: ";"))
		hash.combine(scratch, terminator: 0xff)
	}

	// MARK: spelling

	/// a double without a trailing `.0`: `1.0` prints `1`, not `1.0`.
	static func number(_ value: Double) -> String {
		var text = String(value)
		if text.hasSuffix(".0") { text.removeLast(2) }
		return text
	}

	/// whether `name` is a css property name: letters, digits, `-` and `_`, with
	/// no leading digit and at least one thing that is not a dash.
	static func isValidPropertyName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		var isFirst = true
		var hasIdentCharacter = false
		for scalar in name.unicodeScalars {
			let code = scalar.value
			let isLetter = (code >= 97 && code <= 122) || (code >= 65 && code <= 90)
			let isDigit = code >= 48 && code <= 57
			let isDash = code == 45
			let isUnderscore = code == 95
			guard isLetter || isDigit || isDash || isUnderscore else { return false }
			if isFirst, isDigit { return false }
			if isLetter || isDigit || isUnderscore { hasIdentCharacter = true }
			isFirst = false
		}
		return hasIdentCharacter
	}
}

/// the source spelling the wire leaf and the island style catalogs use.
public typealias StyleDecl = EmbeddedStyleDecl

#endif
