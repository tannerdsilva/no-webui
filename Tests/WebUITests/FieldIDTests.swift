import Testing
import WebUI

// the contract of `FieldID` / `FieldValues`.
//
// the point of the type is NOT that it is nicer to type — it is that one
// identity has one spelling, so the four-or-five places a field name used to
// appear cannot disagree. every test below is about agreement, not aesthetics.
//
// every field below is built as `FieldID(String("cat-name-input"))`: in an
// initializer position a string literal binds to the deprecated
// `init(stringLiteral:)`, so the doubled spelling is the only literal form that
// reaches `init(_:)`. `FieldID("cat-name-input")` compiles and warns; it is
// reported upward as a deprecation gap, not worked around here.

@Suite("field identity")
struct FieldIDTests {

	private func markup(_ view: some View) -> String { view.markup.html }

	@Test("`field:` sets id and name from one value")
	func inputFromField() {
		let html = markup(Input(field: FieldID(String("cat-name-input"))))
		#expect(html.contains("id=\"cat-name-input\""), "got: \(html)")
		#expect(html.contains("name=\"cat-name-input\""), "got: \(html)")
	}

	@Test("`field:` is byte-identical to spelling id and name by hand")
	func byteIdenticalToManualPair() {
		// the two spellings must not be distinguishable on the wire, or the
		// migration would move goldens and hide real changes among them.
		let viaField = markup(Input(field: FieldID(String("cat-name-input"))))
		let viaPair = markup(Input(id: "cat-name-input", name: "cat-name-input"))
		#expect(viaField == viaPair, "field: \(viaField)\npair:  \(viaPair)")
	}

	@Test("the pair CAN disagree — which is exactly what the type prevents")
	func theDefectItRemoves() {
		// id and name are two independent Strings on the old initializer: a
		// field can post under one name while the handler reads another.
		let drifting = markup(Input(id: "cat-name-input", name: "cat-nam-input"))
		#expect(drifting.contains("id=\"cat-name-input\""))
		#expect(drifting.contains("name=\"cat-nam-input\""))
		// `field:` has no such state.
		let fixed = markup(Input(field: FieldID(String("cat-name-input"))))
		#expect(fixed.contains("name=\"cat-name-input\""))
	}

	@Test("two identities cannot collide on the wire")
	func distinctIdentities() {
		let a = markup(Input(field: FieldID(String("first"))))
		let b = markup(Input(field: FieldID(String("second"))))
		#expect(a != b)
		#expect(!a.contains("second"))
	}

	@Test("textarea and select carry the same identity in both roles")
	func otherControls() {
		let ta = markup(TextArea(field: FieldID(String("notes")), value: "x"))
		#expect(ta.contains("id=\"notes\"") && ta.contains("name=\"notes\""), "got: \(ta)")

		let sel = markup(Select(field: FieldID(String("effort")),
		                        options: [SelectOption(value: "low", label: "Low")], selected: "low"))
		#expect(sel.contains("id=\"effort\"") && sel.contains("name=\"effort\""), "got: \(sel)")
	}

	@Test("a label binds to the same identity")
	func labelBinding() {
		// the typed door: a `FieldID` is a `DOMTarget`, so the label binds to
		// the same identity the input renders.
		let name = FieldID(String("cat-name-input"))
		let html = markup(Label("Name", for: name))
		#expect(html.contains("for=\"cat-name-input\""), "got: \(html)")
	}

	@Test("the CSS selector and the wire id are the same identity")
	func selectorShape() {
		// the fifth role: a sheet targets `#cat-name-input`. deriving it from the
		// same value is what lets a census compare the two files.
		let id = FieldID(String("cat-name-input"))
		#expect(id.selector == "#cat-name-input")
		#expect(id.selector.dropFirst() == Substring(id.rawValue))
	}
}

@Suite("field values")
struct FieldValuesTests {

	@Test("assigning nil removes the field, as distinct from empty")
	func removal() {
		var values: FieldValues = [:]
		values[FieldID("a")] = "typed"
		values[FieldID("a")] = nil
		#expect(values[FieldID("a")] == nil, "removed, not empty")
		#expect(values.isEmpty)
	}

	@Test("dictionary-literal initialization")
	func dictionaryLiteral() {
		let values: FieldValues = [FieldID("a"): "1", FieldID("b"): "2"]
		#expect(values.count == 2)
		#expect(values[FieldID("b")] == "2")
	}

	@Test("the defaulting subscript reads an untouched field as the fallback")
	func defaultingSubscript() {
		var values = FieldValues()
		values[FieldID("edited")] = "new"
		#expect(values[FieldID("edited"), default: "original"] == "new")
		#expect(values[FieldID("untouched"), default: "original"] == "original")
	}

	@Test("a value survives a round trip through an explicit FieldID")
	func explicitIdentity() {
		// the reason the type exists: the write site and the read site can name
		// the same identity without repeating a literal.
		let field = FieldID(String("mcp-command-input"))
		var values = FieldValues()
		values[field] = "npx"
		#expect(values[FieldID(String("mcp-command-input"))] == "npx")
	}
}

// MARK: - scoped groups
//
// a scope names a group of fields by prefix, so a bulk operation (a reset of
// one section of a form) names the group once instead of listing its fields.

@Suite("field scope")
struct FieldScopeTests {

	@Test("a scope matches a field whose id starts with its prefix")
	func prefixMatch() {
		let scope = FieldScope("billing-")
		#expect(scope.matches(FieldID(String("billing-email"))))
		#expect(scope.matches(FieldID(String("billing-"))))
		#expect(!scope.matches(FieldID(String("shipping-email"))))
		#expect(!scope.matches(FieldID(String("billing"))))
	}

	@Test("the empty scope matches every field")
	func emptyScopeMatchesEverything() {
		#expect(FieldScope("").matches(FieldID(String("anything"))))
	}

	@Test("matching compares utf-8 bytes, so a multi-byte prefix never splits a code point")
	func utf8Bytes() {
		let scope = FieldScope("naïve-")
		#expect(scope.matches(FieldID(String("naïve-1"))))
		#expect(!scope.matches(FieldID(String("naive-1"))))
		#expect(!scope.matches(FieldID(String("naï"))))
	}

	@Test("the prefix is compared literally, never interpreted")
	func literalPrefix() {
		#expect(FieldScope("a.b").matches(FieldID(String("a.b.c"))))
		#expect(!FieldScope("a.b").matches(FieldID(String("axb"))))
	}

	@Test("clear(scope:) removes only the fields the scope matches")
	func clearScope() {
		var values: FieldValues = [
			FieldID(String("billing-email")): "ada@example.com",
			FieldID(String("billing-city")): "london",
			FieldID(String("shipping-city")): "paris",
		]
		values.clear(scope: FieldScope("billing-"))
		#expect(values[FieldID(String("billing-email"))] == nil)
		#expect(values[FieldID(String("billing-city"))] == nil)
		#expect(values[FieldID(String("shipping-city"))] == "paris")
		#expect(values.count == 1)
	}

	@Test("clear(scope:) with the empty scope is removeAll")
	func clearEverything() {
		var values: FieldValues = [FieldID(String("a")): "1", FieldID(String("b")): "2"]
		values.clear(scope: FieldScope(""))
		#expect(values.isEmpty)
	}

	@Test("clear(scope:) leaves a scope nothing matches alone")
	func clearAbsentScope() {
		var values: FieldValues = [FieldID(String("a")): "1"]
		values.clear(scope: FieldScope("z-"))
		#expect(values[FieldID(String("a"))] == "1")
	}
}

// MARK: - typed accessors
//
// the draft value is stored as text; the subscript for a value type decodes it
// on read and stores its wire spelling on write, so a page never spells the
// conversion twice.

@Suite("field values typed accessors")
struct FieldValuesTypedAccessorTests {

	private enum Plan: String, Sendable {
		case free
		case pro
	}

	@Test("the bool subscript reads the checkbox spellings a form posts")
	func boolReads() {
		let values: FieldValues = [
			FieldID(String("on")): "on",
			FieldID(String("true")): "true",
			FieldID(String("upper")): "TRUE",
			FieldID(String("one")): "1",
			FieldID(String("yes")): "yes",
			FieldID(String("off")): "off",
			FieldID(String("false")): "false",
			FieldID(String("zero")): "0",
			FieldID(String("no")): "no",
			FieldID(String("garbage")): "maybe",
		]
		#expect(values[bool: FieldID(String("on"))] == true)
		#expect(values[bool: FieldID(String("true"))] == true)
		#expect(values[bool: FieldID(String("upper"))] == true)
		#expect(values[bool: FieldID(String("one"))] == true)
		#expect(values[bool: FieldID(String("yes"))] == true)
		#expect(values[bool: FieldID(String("off"))] == false)
		#expect(values[bool: FieldID(String("false"))] == false)
		#expect(values[bool: FieldID(String("zero"))] == false)
		#expect(values[bool: FieldID(String("no"))] == false)
		#expect(values[bool: FieldID(String("garbage"))] == nil)
		#expect(values[bool: FieldID(String("absent"))] == nil)
	}

	@Test("assigning a bool writes its wire spelling and nil removes the field")
	func boolWrites() {
		var values = FieldValues()
		values[bool: FieldID(String("remember"))] = true
		#expect(values[FieldID(String("remember"))] == "true")
		values[bool: FieldID(String("remember"))] = false
		#expect(values[FieldID(String("remember"))] == "false")
		values[bool: FieldID(String("remember"))] = nil
		#expect(values[FieldID(String("remember"))] == nil)
		#expect(values.isEmpty)
	}

	@Test("the raw subscript decodes a RawRepresentable field and writes its raw value")
	func rawEnum() {
		var values = FieldValues()
		values[raw: FieldID(String("plan"))] = Plan.pro
		#expect(values[FieldID(String("plan"))] == "pro")

		let read: Plan? = values[raw: FieldID(String("plan"))]
		#expect(read == .pro)

		values[FieldID(String("bad"))] = "enterprise"
		let undecodable: Plan? = values[raw: FieldID(String("bad"))]
		#expect(undecodable == nil)

		let missing: Plan? = values[raw: FieldID(String("absent"))]
		#expect(missing == nil)

		let removed: Plan? = nil
		values[raw: FieldID(String("plan"))] = removed
		#expect(values[FieldID(String("plan"))] == nil)
	}
}