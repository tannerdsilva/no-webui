import Testing
import WebUI

// MARK: - the typed field subscript, after the move to the wire leaf
//
// `FormValues[FormField<V>]` lives in `WebUIWire/FormValues.swift` now; `import
// WebUI` re-exports it, so the consumer spelling is unchanged and the symbol is
// reachable from the module every handler already imports.

@Suite("typed form field subscript")
struct FormValuesTypedFieldTests {

	private func form(_ fields: [String: JSONValue]) -> FormValues {
		FormValues(event: EventData(component: ComponentID(seed: "typed"), event: .submit, data: fields))
	}

	@Test("a typed field decodes its value type and a missing field answers nil")
	func typedSubscribe() {
		let values = form([
			"username": .string("alice"),
			"age": .string("42"),
			"password": .string("s3cret"),
		])
		let username = FormField<String>("username")
		let age = FormField<Int>("age")
		let password = FormField<Password>("password")

		#expect(values[username] == "alice")
		#expect(values[age] == 42)
		#expect(values[password]?.secret == "s3cret")
		#expect(values[FormField<Int>("missing")] == nil)
		#expect(values[FormField<Int>("username")] == nil, "text that is not an integer decodes to nil")
	}

	@Test("a string key still resolves through the string-keyed subscript")
	func stringKeyUnchanged() {
		let values = form(["username": .string("alice")])
		#expect(values["username"] == "alice")
		#expect(values["missing"] == nil)
	}
}
