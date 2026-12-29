import Testing
import WebUIWire

// MARK: - JSONValue.writeJSON depth bound
//
// `JSONValue.parse` rejects container nesting past 128 containers
// (`JSONError.nestingTooDeep`). a hand-built tree never went through the
// parser, so the writer recursed without a cap. `writeJSON` now enforces the
// same 128-container bound: containers up to the cap emit in full, and the
// first container past it serializes as `null` — valid json, bounded output,
// no trap and no stack overflow.

@Suite("JSONSerializeDepth")
struct JSONSerializeDepthTests {
	private func nestedArrays(_ depth: Int, leaf: JSONValue = .number(1)) -> JSONValue {
		var value = leaf
		for _ in 0..<depth { value = .array([value]) }
		return value
	}

	private func nestedObjects(_ depth: Int, leaf: JSONValue = .number(1)) -> JSONValue {
		var value = leaf
		for _ in 0..<depth { value = .object(["a": value]) }
		return value
	}

	@Test("a shallow document serializes byte-identically")
	func shallowDocumentUnchanged() {
		let mixed: JSONValue = .object([
			"a": .array([.number(1), .object(["b": .bool(true), "c": .null]), .string("x")])
		])
		#expect(mixed.serialize() == #"{"a":[1,{"b":true,"c":null},"x"]}"#)
		let tenArrays = nestedArrays(10)
		#expect(tenArrays.serialize() == String(repeating: "[", count: 10) + "1" + String(repeating: "]", count: 10))
		let tenObjects = nestedObjects(10)
		#expect(
			tenObjects.serialize()
				== String(repeating: "{\"a\":", count: 10) + "1" + String(repeating: "}", count: 10)
		)
	}

	@Test("128 nested arrays serialize in full and round-trip through parse")
	func depth128Arrays() throws {
		let value = nestedArrays(128)
		let text = value.serialize()
		let expected = String(repeating: "[", count: 128) + "1" + String(repeating: "]", count: 128)
		#expect(text == expected)
		#expect(try JSONValue.parse(text) == value)
	}

	@Test("128 nested objects serialize in full and round-trip through parse")
	func depth128Objects() throws {
		let value = nestedObjects(128)
		let text = value.serialize()
		let expected = String(repeating: "{\"a\":", count: 128) + "1" + String(repeating: "}", count: 128)
		#expect(text == expected)
		#expect(try JSONValue.parse(text) == value)
	}

	@Test("the 129th container serializes as null instead of recursing past the cap")
	func depth129Truncates() throws {
		let value = nestedArrays(129)
		let text = value.serialize()
		let expected = String(repeating: "[", count: 128) + "null" + String(repeating: "]", count: 128)
		#expect(text == expected)
		// the bounded output is valid json at the parse cap.
		_ = try JSONValue.parse(text)
	}

	@Test("a 500-deep array serializes bounded without overflowing the stack")
	func depth500Arrays() throws {
		let value = nestedArrays(500)
		let text = value.serialize()
		let expected = String(repeating: "[", count: 128) + "null" + String(repeating: "]", count: 128)
		#expect(text == expected)
		#expect(text.utf8.count == 260)
		_ = try JSONValue.parse(text)
	}

	@Test("a 500-deep object serializes bounded without overflowing the stack")
	func depth500Objects() throws {
		let value = nestedObjects(500)
		let text = value.serialize()
		let expected = String(repeating: "{\"a\":", count: 128) + "null" + String(repeating: "}", count: 128)
		#expect(text == expected)
		#expect(text.utf8.count == 772)
		_ = try JSONValue.parse(text)
	}
}
