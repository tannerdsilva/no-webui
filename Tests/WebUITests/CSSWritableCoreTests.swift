import Testing
import WebUIWire

// the B01 slice's contract: two byte-sink protocols and the two value types
// they carry.
//
// every claim here is an exact byte string or an exact size. the allocation
// claims the types are built for are structural (a pre-reserved buffer, a
// stack digit pack), so they are asserted as "the buffer never grew", never as
// an allocator counter a host test process cannot measure.

/// render a css value to its bytes through the protocol, so the conformance is
/// what compiles.
private func cssBytes(_ value: some CSSWritable) -> [UInt8] {
	var bytes: [UInt8] = []
	value.writeCSS(into: &bytes)
	return bytes
}

/// render a css value to its text.
private func cssText(_ value: some CSSWritable) -> String {
	String(decoding: cssBytes(value), as: UTF8.self)
}

/// read a value through a `Sendable` constraint, so a lost conformance fails to
/// compile rather than going unnoticed.
private func asSendable<T: Sendable>(_ value: T) -> T { value }

/// the thirteen `--space-*` steps the sheet declares, read from
/// `designer/assets/design-system.css`.
private let sheetSteps: [UInt16] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24]

@Suite("CSSWritable core")

struct CSSWritableCoreTests {

	// MARK: - Space layout

	@Test("a space step is two bytes")
	func spaceLayout() {
		#expect(MemoryLayout<Space>.size == 2)
		#expect(MemoryLayout<Space>.stride == 2)
		#expect(asSendable(Space(4)) == Space(4))
		#expect(Set([Space(1), Space(1), Space(2)]).count == 2)
	}

	@Test("a space is its step count whatever door it came through")
	func spaceDoors() {
		let literal: Space = 4
		#expect(literal == Space(4))
		#expect(literal.steps == 4)
		let zero: Space = 0
		#expect(zero.steps == 0)
	}

	// MARK: - the scale

	@Test("the thirteen sheet steps render their own custom property")
	func sheetScale() {
		#expect(sheetSteps.count == 13)
		for step in sheetSteps {
			#expect(cssText(Space(step)) == "var(--space-\(step))")
			#expect(Space(step).cssText == "var(--space-\(step))")
			#expect(Space(step).cssVariable == "--space-\(step)")
		}
		#expect(cssText(Space(0)) == "var(--space-0)")
		#expect(cssBytes(Space(24)) == Array("var(--space-24)".utf8))
	}

	@Test("an off-scale step renders as a multiple of the base unit")
	func offScale() {
		#expect(cssText(Space(7)) == "calc(var(--space-1) * 7)")
		#expect(cssText(Space(9)) == "calc(var(--space-1) * 9)")
		#expect(cssText(Space(11)) == "calc(var(--space-1) * 11)")
		#expect(cssText(Space(25)) == "calc(var(--space-1) * 25)")
		// five digits: the widest a `UInt16` step can be.
		#expect(cssText(Space(65_535)) == "calc(var(--space-1) * 65535)")
		// off-scale, `cssVariable` is the whole value rather than a name no
		// stylesheet declares.
		#expect(Space(7).cssVariable == "calc(var(--space-1) * 7)")
	}

	// MARK: - RawCSSValue

	@Test("a raw value writes its bytes and the runtime door refuses an escape")
	func rawValueValidation() {
		let literal: RawCSSValue = "1rem solid var(--color-border)"
		#expect(cssText(literal) == "1rem solid var(--color-border)")
		#expect(literal.bytes == Array("1rem solid var(--color-border)".utf8))
		#expect(literal.isValid)

		let validated = RawCSSValue(validating: "clamp(1rem, 2vw, 2rem)")
		#expect(validated != nil)
		#expect(validated?.isValid == true)
		#expect(validated.map(cssText) == "clamp(1rem, 2vw, 2rem)")

		// the authored door is what an embedded build calls in place of the
		// literal one, so it must store exactly the same bytes and agree with
		// the validating door's verdict.
		let viaAuthoredDoor = RawCSSValue.authored("1rem solid var(--color-border)")
		#expect(viaAuthoredDoor.bytes == literal.bytes)
		#expect(viaAuthoredDoor.isValid)
		#expect(!RawCSSValue.authored("red;display:none").isValid)

		// the `<style>` end tag, in any casing, and the three structural bytes.
		#expect(RawCSSValue(validating: "</style>") == nil)
		#expect(RawCSSValue(validating: "</STYLE>") == nil)
		#expect(RawCSSValue(validating: "</Style >") == nil)
		#expect(RawCSSValue(validating: "red;display:none") == nil)
		#expect(RawCSSValue(validating: "a{b}") == nil)
		#expect(RawCSSValue(validating: "}") == nil)

		// the literal door is the audited hatch: it stores what was authored, and
		// `isValid` is what reports the difference.
		let authored: RawCSSValue = "red;display:none"
		#expect(authored.bytes == Array("red;display:none".utf8))
		#expect(!authored.isValid)
	}

	// MARK: - the zero-alloc shape

	@Test("five declarations write into one pre-reserved buffer")
	func fiveDeclarationsIntoReservedBuffer() {
		var buffer: [UInt8] = []
		buffer.reserveCapacity(160)
		let reserved = buffer.capacity
		let steps: [Space] = [0, 1, 2, 7, 24]
		for (index, step) in steps.enumerated() {
			if index > 0 { writeStatic("; ", into: &buffer) }
			writeStatic("padding: ", into: &buffer)
			step.writeCSS(into: &buffer)
		}
		let expected = "padding: var(--space-0); padding: var(--space-1); padding: var(--space-2); "
			+ "padding: calc(var(--space-1) * 7); padding: var(--space-24)"
		#expect(buffer.count == 134)
		#expect(buffer.capacity == reserved, "the reservation covered every byte")
		#expect(String(decoding: buffer, as: UTF8.self) == expected)
	}

	@Test("static text and escaped attribute bytes are exact")
	func byteEmitters() {
		var staticBuffer: [UInt8] = []
		writeStatic("calc(", into: &staticBuffer)
		writeStatic(")", into: &staticBuffer)
		#expect(String(decoding: staticBuffer, as: UTF8.self) == "calc()")

		let raw = "a&b<c>d\"e'f"
		var escaped: [UInt8] = []
		writeEscapedAttributeBytes(raw.utf8, into: &escaped)
		#expect(String(decoding: escaped, as: UTF8.self) == "a&amp;b&lt;c&gt;d&quot;e&#39;f")
		// the sink and the string path emit the same bytes, character for
		// character: that is the byte-identity a declaration migration needs.
		#expect(String(decoding: escaped, as: UTF8.self) == htmlEscape(raw))

		var attribute: [UInt8] = []
		writeStaticAttribute(" role=\"button\"", into: &attribute)
		#expect(String(decoding: attribute, as: UTF8.self) == " role=\"button\"")

		// nothing to escape is copied, not rewritten.
		var plain: [UInt8] = []
		writeEscapedAttributeBytes("card__body".utf8, into: &plain)
		#expect(String(decoding: plain, as: UTF8.self) == "card__body")
	}

	// MARK: - the fold

	@Test("the css fold is StyleHash over the same bytes, with no terminator")
	func foldMatchesStyleHash() {
		let value: RawCSSValue = "padding:1rem"
		var folded = StyleHash()
		value.foldCSSHash(into: &folded)

		var bytes = StyleHash()
		for byte in "padding:1rem".utf8 { bytes.combine(byte) }
		#expect(folded.state == bytes.state)

		// the documented relation to the string door: `combine(_ text:)` is this
		// fold followed by one `0xff`.
		var withTerminator = folded
		withTerminator.combine(0xff as UInt8)
		var byText = StyleHash()
		byText.combine("padding:1rem")
		#expect(withTerminator.state == byText.state)
		#expect(folded.state != byText.state, "the terminator is the caller's, not the value's")

		// a value's fold is its text's bytes, so a token minted from either agrees.
		var spaceFold = StyleHash()
		Space(3).foldCSSHash(into: &spaceFold)
		var spaceText = StyleHash()
		for byte in "var(--space-3)".utf8 { spaceText.combine(byte) }
		#expect(spaceFold.state == spaceText.state)

		var offScale = StyleHash()
		Space(7).foldCSSHash(into: &offScale)
		var offScaleText = StyleHash()
		for byte in "calc(var(--space-1) * 7)".utf8 { offScaleText.combine(byte) }
		#expect(offScale.state == offScaleText.state)
	}
}
