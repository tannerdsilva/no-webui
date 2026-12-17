import Testing
import WebUI

// `ElementAttribute` admits behaviors and attribute-representable values, not
// just the closed primitive vocabulary: a behavior's attribute is typed data
// in the bag, so the one `parsed()` → `mergeAttributes` → `serializeAttr`
// path emits it.
//
// the rules are the ones `AttributeRepresentable.attributeText` already
// fixed — an empty value is the bare form (`data-dismiss`, never
// `data-dismiss=""`), a non-empty value is quoted and escaped exactly once —
// now spelled as an attribute instead of a leading-space string.
//
// prove-it-fails: dropping the empty-value arm from `parsed()` turns the bare
// tests red with `data-dismiss=""`; escaping in `parsed()`'s caller turns the
// escaping test red with a raw `"` inside the value.

/// a caller-supplied value, for the escaping and duplicate-key rules.
private struct FixtureAttribute: AttributeRepresentable {
	static let name = "data-fixture"
	static let clientFeature: ClientFeatures = .core
	let value: String
}

private struct FixtureBehavior: Behavior {
	let value: String
	func attribute() -> FixtureAttribute { FixtureAttribute(value: value) }
}

@Suite("element behavior attributes")
struct ElementBehaviorAttributeTests {

	// MARK: - presence

	@Test("a behavior with an empty value is the bare attribute in the bag")
	func barePresenceInTheBag() {
		let html = Element(.div, [.id("x"), .behavior(DismissStack())]) { Text("ok") }.markup.html
		#expect(html.contains("id=\"x\" data-dismiss"), "the bare marker did not follow the id: \(html)")
		#expect(!html.contains("data-dismiss=\"\""), "an empty value must not be spelled `=\"\"`: \(html)")
	}

	@Test("an attribute-representable value with an empty value is bare too")
	func bareAttributeValueInTheBag() {
		let html = Element(.div, [.attribute(DisclosureAttribute())]) { Text("ok") }.markup.html
		#expect(html.contains(" data-preserve-open"), "the bare marker is missing: \(html)")
		#expect(!html.contains("data-preserve-open=\"\""), "an empty value must not be spelled `=\"\"`: \(html)")
	}

	// MARK: - values

	@Test("a behavior with a value is a quoted attribute")
	func behaviorValueInTheBag() {
		let html = Element(.div, [.behavior(FocusReturn(id: "btn"))]) { Text("ok") }.markup.html
		#expect(html.contains("data-focus-return=\"btn\""), "the value is missing: \(html)")
	}

	@Test("an attribute-representable value is a quoted attribute")
	func attributeRepresentableValueInTheBag() {
		let html = Element(.div, [.attribute(UploadDestination.attachments)]) { Text("ok") }.markup.html
		#expect(html.contains("data-upload-into=\"attachments\""), "the value is missing: \(html)")
	}

	@Test("a behavior value is escaped exactly once")
	func behaviorValueIsEscapedOnce() {
		let html = Element(.div, [.behavior(FixtureBehavior(value: "a\"b&c"))]) { Text("ok") }.markup.html
		#expect(html.contains("data-fixture=\"a&quot;b&amp;c\""), "the value was not escaped: \(html)")
		#expect(!html.contains("a\"b&c"), "the value escaped its quotes: \(html)")
	}

	// MARK: - the bag's own rules

	@Test("the behavior case is Hashable, so two identical entries are one")
	func behaviorCaseIsHashable() {
		let a: ElementAttribute = .behavior(name: "data-x", value: "")
		let b: ElementAttribute = .behavior(name: "data-x", value: "")
		#expect(a == b)
		#expect(Set([a, b]).count == 1)
		// a value difference is a different attribute, not a duplicate.
		#expect(Set([a, .behavior(name: "data-x", value: "v")]).count == 2)
	}

	@Test("a duplicate key keeps its first value, behavior before custom")
	func duplicateKeyKeepsTheFirstValue() {
		let html = Element(.div, [
			.behavior(DismissStack(layer: "first")),
			.custom(name: "data-dismiss", value: "later"),
		]) { Text("ok") }.markup.html
		#expect(html.contains("data-dismiss=\"first\""), "the first value did not survive: \(html)")
		#expect(!html.contains("data-dismiss=\"later\""), "a duplicate key replaced the first value: \(html)")
		#expect(html.components(separatedBy: "data-dismiss").count == 2, "the key was emitted twice: \(html)")
	}

	// MARK: - the fluent door

	@Test("View.behavior settles as the element's own attribute, byte for byte")
	func fluentBehaviorMatchesTheAttributeBag() {
		let fluent = Element(.div) { Text("x") }.behavior(DismissStack()).markup.html
		#expect(fluent == "<div data-dismiss>x</div>", "the fluent door moved the bytes: \(fluent)")

		let bag = Element(.div, [.behavior(DismissStack())]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	@Test("a chained fluent behavior appends to the same element")
	func chainedFluentBehaviorsAppend() {
		let html = Element(.div) { Text("x") }
			.behavior(FocusReturn(id: "btn"))
			.behavior(DismissStack())
			.markup
			.html
		#expect(html == "<div data-focus-return=\"btn\" data-dismiss>x</div>", "chained behaviors did not settle on one tag: \(html)")
	}

	// MARK: - the client feature projection

	@Test("a behavior's client feature is its attribute's, and matches the table")
	func clientFeatureProjectsThroughBehavior() {
		#expect(FixtureBehavior.clientFeature == FixtureAttribute.clientFeature)
		#expect(NoRestore.clientFeature == NoRestoreAttribute.clientFeature)
		#expect(NoRestore.clientFeature == .core)
		#expect(Reorder.clientFeature == ReorderAttribute.clientFeature)
		#expect(Reorder.clientFeature == .dnd)
		#expect(AnchorPlacement.clientFeature == AnchorPlacementAttribute.clientFeature)
		#expect(AnchorPlacement.clientFeature == .anchor)
		#expect(ClientFeatureTable.feature(forAttributeName: "data-reorder") == .dnd)
	}
}
