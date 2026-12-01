import Testing
import WebUI

// C2: the form a browser submitted, read by field identity.
//
// `FormValues` keeps its string-keyed 1.x door (pinned by `FormBodyTests`);
// this suite pins the additive `FieldID` door and the `EventData` path the
// engine's submit payload actually travels. `extractFormData`
// (designer/assets/webui-engine.js) sends a checked checkbox as the string
// `"on"` (or its declared `value`) and omits the key when unchecked, so the
// typed boolean reads absence as `false` and parses the browser spellings.

/// a submit payload shaped like the one `extractFormData` builds: text fields
/// as strings, a checked checkbox as `"on"`, an unchecked one absent, plus the
/// structured values the widened event payload can also carry.
private func submitEvent() -> EventData {
	EventData(
		component: "signup-form",
		event: .submit,
		data: [
			"email": .string("ada@example.com"),
			"age": .string("36"),
			"newsletter": .string("on"),
			"digest": .string("0"),
			"plan": .string("pro"),
			"tags": .array([.string("swift"), .string("web")]),
			"attempts": .number(3),
			"remember": .bool(true),
			"cleared": .null,
			"meta": .object(["source": .string("test")]),
		]
	)
}

/// a form carrying exactly `data`, for the spelling table.
private func form(_ data: [String: JSONValue]) -> FormValues {
	FormValues(event: EventData(component: "spellings", event: .submit, data: data))
}

extension WebUITestRoot {
	@Suite("field-keyed form values", .serialized)
	struct FieldFormValuesTests {
		@Test("the FieldID subscript reads a submitted field and defaults to empty")
		func subscriptReadsFields() {
			let values = FormValues(event: submitEvent())
			#expect(values[FieldID("email")] == "ada@example.com")
			#expect(values[FieldID("plan")] == "pro")
			// a field the form did not carry reads as the empty string, never nil:
			// the subscript is the always-renderable door.
			#expect(values[FieldID("absent")] == "")
			// a string literal still resolves to the 1.x String door (R2).
			let literal: String? = values["email"]
			#expect(literal == "ada@example.com")
		}

		@Test("string returns nil for a field the form did not carry")
		func stringMissesAbsent() {
			let values = FormValues(event: submitEvent())
			#expect(values.string(FieldID("email")) == "ada@example.com")
			#expect(values.string(FieldID("absent")) == nil)
		}

		@Test("bool parses the browser's checkbox spellings and defaults to false")
		func boolSpellings() {
			let values = form([
				"on": .string("on"),
				"true": .string("true"),
				"one": .string("1"),
				"yes": .string("yes"),
				"upper": .string("ON"),
				"off": .string("off"),
				"false": .string("false"),
				"zero": .string("0"),
				"no": .string("no"),
				"garbage": .string("maybe"),
				"typed": .bool(true),
			])
			#expect(values.bool(FieldID("on")))
			#expect(values.bool(FieldID("true")))
			#expect(values.bool(FieldID("one")))
			#expect(values.bool(FieldID("yes")))
			#expect(values.bool(FieldID("upper")))
			#expect(values.bool(FieldID("typed")))
			#expect(!values.bool(FieldID("off")))
			#expect(!values.bool(FieldID("false")))
			#expect(!values.bool(FieldID("zero")))
			#expect(!values.bool(FieldID("no")))
			#expect(!values.bool(FieldID("garbage")))
			// an unchecked checkbox never reaches the wire: absent means off.
			#expect(!values.bool(FieldID("unchecked")))

			let submitted = FormValues(event: submitEvent())
			#expect(submitted.bool(FieldID("newsletter")))
			#expect(!submitted.bool(FieldID("digest")))
			#expect(submitted.bool(FieldID("remember")))
			#expect(!submitted.bool(FieldID("email")))
		}

		@Test("int parses a numeric value and misses garbage or absence")
		func intParsing() {
			let values = FormValues(event: submitEvent())
			#expect(values.int(FieldID("age")) == 36)
			#expect(values.int(FieldID("attempts")) == 3)
			#expect(values.int(FieldID("email")) == nil)
			#expect(values.int(FieldID("absent")) == nil)
			#expect(form(["fraction": .string("4.2")]).int(FieldID("fraction")) == nil)
		}

		@Test("init(event:) maps every wire shape the engine can send")
		func initEventMapsWire() {
			let values = FormValues(event: submitEvent())
			#expect(values.string(FieldID("email")) == "ada@example.com")
			#expect(values.all("tags") == ["swift", "web"])
			// a number arrives as its decimal text; a bool as its json spelling.
			#expect(values.all("attempts") == ["3"])
			#expect(values.all("remember") == ["true"])
			// `.null` and `.object` carry no form text, so the key is skipped.
			#expect(values.all("cleared").isEmpty)
			#expect(values.all("meta").isEmpty)
			#expect(values.all("absent").isEmpty)

			#expect(FormValues(event: EventData(component: "empty", event: .submit)).isEmpty)
		}

		@Test("EventData.formValues agrees with init(event:)")
		func formValuesAgreesWithInitEvent() {
			let event = submitEvent()
			let values = event.formValues
			let direct = FormValues(event: event)
			for key in ["email", "age", "newsletter", "digest", "plan", "tags", "attempts", "remember", "cleared", "meta"] {
				#expect(values.all(key) == direct.all(key))
			}
			#expect(values.string(FieldID("email")) == event.string("email"))
			#expect(values.bool(FieldID("remember")) == event.bool("remember"))
			#expect(values.isEmpty == event.data.isEmpty)
		}
	}
}
