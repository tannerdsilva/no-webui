import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// the form-label slice: `LabeledField` wraps its pair in the sheet's `.field`
// column by default (with a `stacked: false` opt-out that keeps the old flat
// bytes), `Select(field:)` mirrors `Input(field:)` so a `LabeledField(_:field:)`
// over a select pairs its `for=` with the select's own `id=`, and
// `WebUIInlineEdit` names its editing input so restore keys a row by identity
// rather than by position.

private func markup(_ view: some View) -> String { view.markup.html }

private func attributeValue(_ name: String, in html: String) -> String? {
	let open = "\(name)=\""
	guard let start = html.range(of: open) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

/// every `for="…"` reference and every `id="…"` value in the markup.
private func labelReferences(in html: String) -> [String] {
	var out: [String] = []
	var search = html.startIndex..<html.endIndex
	while let range = html.range(of: " for=\"", range: search) {
		let rest = html[range.upperBound...]
		guard let end = rest.firstIndex(of: "\"") else { break }
		out.append(String(rest[..<end]))
		search = end..<html.endIndex
	}
	return out
}

private func ids(in html: String) -> [String] {
	var out: [String] = []
	var search = html.startIndex..<html.endIndex
	while let range = html.range(of: " id=\"", range: search) {
		let rest = html[range.upperBound...]
		guard let end = rest.firstIndex(of: "\"") else { break }
		out.append(String(rest[..<end]))
		search = end..<html.endIndex
	}
	return out
}

// MARK: - LabeledField

@Suite("LabeledField .field wrapper")
struct LabeledFieldWrapperTests {

	@Test("the default shape is a .field wrapper around the label and the control")
	func defaultWrapper() {
		let html = markup(LabeledField("Email") { Input(id: $0, name: "email") })
		let reference = attributeValue("for", in: html)
		#expect(reference?.hasPrefix("i-") == true, "got: \(html)")
		#expect(
			html == "<div class=\"field\"><label for=\"\(reference ?? "")\">Email</label>"
				+ "<input id=\"\(reference ?? "")\" name=\"email\" type=\"text\"></div>",
			"got: \(html)"
		)
	}

	@Test("stacked: false keeps the flat label-then-control shape")
	func flatShape() {
		let html = markup(LabeledField("Email", stacked: false) { Input(id: $0, name: "email") })
		let reference = attributeValue("for", in: html)
		#expect(
			html == "<label for=\"\(reference ?? "")\">Email</label>"
				+ "<input id=\"\(reference ?? "")\" name=\"email\" type=\"text\">",
			"got: \(html)"
		)
		#expect(!html.contains("class=\"field\""), "stacked: false must not wrap: \(html)")
	}

	@Test("the label class stays on the label inside the wrapper")
	func labelClassInsideWrapper() {
		let html = markup(LabeledField("Email", labelClass: "lbl") { Input(id: $0, name: "email") })
		let reference = attributeValue("for", in: html)
		#expect(html.hasPrefix("<div class=\"field\"><label "), "got: \(html)")
		#expect(
			html.contains("<label for=\"\(reference ?? "")\" class=\"lbl\">Email</label>"),
			"got: \(html)"
		)
		#expect(attributeValue("id", in: html) == reference, "got: \(html)")
	}

	@Test("a labeled typed field pairs the field's own identity inside the wrapper")
	func typedFieldWrapper() {
		let field = FormField<EmailAddress>("contact")
		let html = markup(LabeledField("Contact", field: field) { Input(field) })
		#expect(
			html == "<div class=\"field\"><label for=\"\(field.idToken)\">Contact</label>"
				+ "<input id=\"\(field.idToken)\" name=\"contact\" type=\"email\"></div>",
			"got: \(html)"
		)
	}

	@Test("two labeled fields in one file still mint two distinct ids")
	func twoFieldsMintTwoIDs() {
		let first = markup(LabeledField("One") { Input(id: $0, name: "one") })
		let second = markup(LabeledField("Two") { Input(id: $0, name: "two") })
		#expect(
			attributeValue("for", in: first) != attributeValue("for", in: second),
			"first: \(first) second: \(second)"
		)
	}
}

// MARK: - Select(field:)

@Suite("Select(field:)")
struct SelectFieldTests {

	@Test("Select(field:) writes the field's minted id and readable wire name")
	func selectFromField() {
		let field = FormField<String>("material")
		let html = markup(Select(
			field: field,
			options: [.init(value: "wood", label: "Wood"), .init(value: "steel", label: "Steel")],
			selected: "steel"
		))
		#expect(
			html == "<select id=\"\(field.idToken)\" name=\"material\">"
				+ "<option value=\"wood\">Wood</option>"
				+ "<option value=\"steel\" selected>Steel</option></select>",
			"got: \(html)"
		)
	}

	@Test("a LabeledField over a typed select leaves no dangling for=")
	func labeledFieldPairsSelect() {
		let field = FormField<String>("material")
		let html = markup(
			LabeledField("Material", field: field) {
				Select(field: field, options: [.init(value: "wood", label: "Wood")])
			}
		)
		let labelFor = attributeValue("for", in: html)
		let selectID = attributeValue("id", in: html)
		#expect(labelFor == field.idToken, "got: \(html)")
		#expect(selectID == field.idToken, "got: \(html)")
		#expect(html.contains("name=\"material\""), "got: \(html)")
		#expect(html.hasPrefix("<div class=\"field\"><label for=\"\(field.idToken)\">Material</label><select "), "got: \(html)")
		for reference in labelReferences(in: html) {
			#expect(ids(in: html).contains(reference), "dangling for=\(reference) in \(html)")
		}
	}

	@Test("a labeled page of Input(field:) and Select(field:) has zero dangling label references")
	func noDanglingReferences() {
		let email = FormField<EmailAddress>("email")
		let material = FormField<String>("material")
		let html = markup(
			Div {
				LabeledField("Email", field: email) { Input(email) }
				LabeledField("Material", field: material) {
					Select(field: material, options: [.init(value: "wood", label: "Wood")])
				}
			}
		)
		let found = labelReferences(in: html)
		#expect(found.count == 2, "got: \(html)")
		let pageIDs = ids(in: html)
		for reference in found {
			#expect(pageIDs.contains(reference), "dangling for=\(reference) in \(html)")
		}
	}

	@Test("Select(field:) forwards class, noRestore and onChange")
	func selectOptionsForward() {
		let field = FormField<String>("material")
		let handler: @Sendable (String) -> Void = { _ in }
		let html = markup(Select(
			field: field,
			options: [.init(value: "wood", label: "Wood")],
			class: "pick",
			noRestore: true,
			onChange: handler
		))
		#expect(html.contains("class=\"pick\""), "got: \(html)")
		#expect(html.contains("data-no-restore"), "got: \(html)")
		#expect(
			html.contains("data-component-id=\"\(ComponentID(seed: field.idToken).value)\""),
			"got: \(html)"
		)
		#expect(html.contains("data-event=\"change\""), "got: \(html)")
	}
}

// MARK: - WebUIInlineEdit editing input name

@Suite("WebUIInlineEdit editing input identity")
struct InlineEditNameTests {

	@Test("two rows in the editing state carry distinct input names/ids")
	func twoRowsDistinct() {
		let first = markup(WebUIInlineEdit("one", state: .editing, id: "row-a"))
		let second = markup(WebUIInlineEdit("two", state: .editing, id: "row-b"))
		#expect(first.contains("id=\"row-a-input\""), "got: \(first)")
		#expect(first.contains("name=\"row-a-input\""), "got: \(first)")
		#expect(second.contains("id=\"row-b-input\""), "got: \(second)")
		#expect(second.contains("name=\"row-b-input\""), "got: \(second)")
		#expect(attributeValue("name", in: first) != attributeValue("name", in: second))
	}

	@Test("the same row carries the same spelling across two renders")
	func sameRowStable() {
		let render = { markup(WebUIInlineEdit("one", state: .editing, id: "row-a")) }
		let first = render()
		let second = render()
		#expect(first == second)
		#expect(first.contains("id=\"row-a\""), "got: \(first)")
		#expect(first.contains("id=\"row-a-input\""), "got: \(first)")
		#expect(first.contains("name=\"row-a-input\""), "got: \(first)")
	}

	@Test("an unnamed inline edit falls back to the shared inline-edit name and mints no id")
	func unnamedFallback() {
		let html = markup(WebUIInlineEdit("v", state: .editing))
		#expect(
			html.contains("<input class=\"inline-edit__input\" name=\"inline-edit\" value=\"v\" data-focus-on-appear>"),
			"got: \(html)"
		)
		#expect(!html.contains("id=\"inline-edit\""), "got: \(html)")
		// the editing block is a form whose submit carries the named field; with
		// no identity there is no wiring pair on it.
		#expect(html.contains("<form><div class=\"inline-edit__editing\">"), "got: \(html)")
		#expect(html.contains("<div class=\"inline-edit inline-edit--editing\" data-editing>"), "got: \(html)")
	}

	@Test("a typed ElementID root derives the input name from its token")
	func typedIdentity() {
		let id = ElementID()
		let inputID = id.token.child("input").domID
		let html = markup(WebUIInlineEdit("v", state: .editing, id: id))
		#expect(html.contains("id=\"\(id.domID)\""), "got: \(html)")
		#expect(html.contains("id=\"\(inputID)\""), "got: \(html)")
		#expect(html.contains("name=\"\(inputID)\""), "got: \(html)")
		#expect(inputID != id.domID)
	}

	@Test("ariaLabel names the editing input (both inits) and the default emits no label")
	func ariaLabelOnEditingInput() {
		// the editable-row case from slot 04 step 3 (E6): the editing input had no
		// accessible name. `ariaLabel:` lands on the input as aria-label.
		let labelled = markup(WebUIInlineEdit("v", state: .editing, id: "row-a", ariaLabel: "Row name"))
		#expect(labelled.contains("aria-label=\"Row name\""), "got: \(labelled)")
		#expect(labelled.contains("<input class=\"inline-edit__input\" id=\"row-a-input\" name=\"row-a-input\" value=\"v\" aria-label=\"Row name\" data-focus-on-appear>"), "got: \(labelled)")
		// the typed ElementID twin carries the label too
		let id = ElementID()
		let typed = markup(WebUIInlineEdit("v", state: .editing, id: id, ariaLabel: "Row name"))
		#expect(typed.contains("aria-label=\"Row name\""), "got: \(typed)")
		#expect(typed.contains("name=\"\(id.token.child("input").domID)\""), "got: \(typed)")
		// the defaulted call site compiles and emits no label (bytes unchanged)
		let plain = markup(WebUIInlineEdit("v", state: .editing, id: "row-a"))
		#expect(!plain.contains("aria-label=\"Row name\""))
		#expect(plain.contains("<input class=\"inline-edit__input\" id=\"row-a-input\" name=\"row-a-input\" value=\"v\" data-focus-on-appear>"), "got: \(plain)")
		// the root's aria label is a different door: the input is the labelled node
		let labelledWithRoot = markup(WebUIInlineEdit("v", state: .editing, id: "row-a", ariaLabel: "Row name").ariaLabel("Edit row"))
		#expect(labelledWithRoot.contains("aria-label=\"Row name\""), "got: \(labelledWithRoot)")
	}
}
