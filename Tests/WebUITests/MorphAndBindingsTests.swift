import Testing
import Foundation
import WebUI

// the FragmentOp v2 wire and the client signal bindings, pinned.
//
// two contracts live here. the first is the wire shape the engine reads: every
// op carries its payload fields, `replace` stays implicit (absent `op`), and
// every update round-trips through `Codable`. the second is the engine's morph
// discipline, read from source: sanitize into a detached subtree with the
// target as parse context before anything is patched in place, match children
// by key, and move only what the longest increasing subsequence does not
// already place.
//
// the behavioural half — a 1k-row keyed reorder under 2 ms, and a `<video>`,
// a `<canvas>`, a focused `<input>` and a running CSS transition surviving a
// morph — is `designer/morph-probe.mjs`; a Swift suite cannot drive a DOM.
//
// prove-it-fails: dropping a payload field from `jsonText`, or removing the
// sanitizer call from `morphElement`, turns the matching test red.

@Suite("morph and client bindings")
struct MorphAndBindingsTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	private static func parsed(_ json: String) throws -> JSONValue {
		try JSONValue.parse(json)
	}

	/// the one fragment object out of an `update` frame, so a payload assertion
	/// reads the bytes the client receives rather than the Swift value.
	private static func fragmentObject(_ update: WSOutgoing) throws -> [String: JSONValue] {
		guard case .object(let root) = try parsed(update.jsonText),
		      case .array(let fragments) = root["fragments"],
		      case .object(let first) = fragments.first else {
			throw PinError.missing("an update frame with one fragment: \(update.jsonText)")
		}
		return first
	}

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
				case .missing(let what): return "the source is missing \(what)"
			}
		}
	}

	/// the body of a top-level `function <name>(…)`, by brace counting. quotes
	/// are skipped so a `{` or `}` inside a string literal cannot move the depth.
	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw PinError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw PinError.missing("the body of `\(name)`")
		}
		var depth = 0
		var quote: Character? = nil
		var index = open
		while index < source.endIndex {
			let character = source[index]
			if let active = quote {
				if character == "\\" {
					index = source.index(after: index)
					if index < source.endIndex { index = source.index(after: index) }
					continue
				}
				if character == active { quote = nil }
			} else if character == "\"" || character == "'" || character == "`" {
				quote = character
			} else if character == "{" {
				depth += 1
			} else if character == "}" {
				depth -= 1
				if depth == 0 { return String(source[source.index(after: open)..<index]) }
			}
			index = source.index(after: index)
		}
		throw PinError.missing("the closing brace of `\(name)`")
	}

	// MARK: - the op vocabulary

	@Test("FragmentOp v2 keeps replace the default and adds the eight surgical ops")
	func opVocabulary() {
		#expect(FragmentOp(rawValue: "") == nil)
		#expect(
			FragmentOp.allCases.map(\.rawValue) == [
				"replace", "append", "text", "morph", "setAttr", "removeAttr",
				"setStyle", "toggleClass", "setProp", "reorder", "remove",
			],
			"the op vocabulary drifted: \(FragmentOp.allCases.map(\.rawValue))"
		)
	}

	@Test("a replace fragment still emits no op field")
	func replaceStaysImplicit() throws {
		let object = try Self.fragmentObject(
			WSOutgoing.update(fragments: [FragmentUpdate(id: "a", html: "<b>x</b>")], seq: nil)
		)
		#expect(object["op"] == nil, "replace must stay implicit: \(object)")
		#expect(object["html"] == .string("<b>x</b>"))
		#expect(object["id"] == .string("a"))
		#expect(object.keys.sorted() == ["html", "id"], "a replace fragment grew a field: \(object.keys.sorted())")
	}

	@Test("append and text keep their 2.x payload shape")
	func legacyOpsUnchanged() throws {
		let append = try Self.fragmentObject(
			WSOutgoing.update(fragments: [FragmentUpdate.append(id: "feed", html: "<li id=\"x\">x</li>", before: "y")], seq: nil)
		)
		#expect(append["op"] == .string("append"))
		#expect(append["before"] == .string("y"))
		#expect(append["name"] == nil && append["value"] == nil && append["order"] == nil)

		let text = try Self.fragmentObject(
			WSOutgoing.update(fragments: [FragmentUpdate.text(id: "tail", value: "line")], seq: nil)
		)
		#expect(text["op"] == .string("text"))
		#expect(text["text"] == .string("line"))
	}

	@Test("every surgical op carries its payload fields on the wire")
	func surgicalPayloads() throws {
		let cases: [(FragmentUpdate, [String: JSONValue])] = [
			(.morph(id: "rows", html: "<li id=\"r1\">1</li>"), [
				"op": .string("morph"), "html": .string("<li id=\"r1\">1</li>"),
			]),
			(.setAttr(id: "badge", name: "aria-label", value: "3 unread"), [
				"op": .string("setAttr"), "name": .string("aria-label"), "value": .string("3 unread"),
			]),
			(.removeAttr(id: "badge", name: "title"), [
				"op": .string("removeAttr"), "name": .string("title"),
			]),
			(.setStyle(id: "meter", name: "--meter-fill", value: "42%"), [
				"op": .string("setStyle"), "name": .string("--meter-fill"), "value": .string("42%"),
			]),
			(.toggleClass(id: "row", name: "is-selected", force: true), [
				"op": .string("toggleClass"), "name": .string("is-selected"), "force": .bool(true),
			]),
			(.toggleClass(id: "row", name: "is-selected"), [
				"op": .string("toggleClass"), "name": .string("is-selected"),
			]),
			(.setProp(id: "field", name: "value", value: "typed"), [
				"op": .string("setProp"), "name": .string("value"), "value": .string("typed"),
			]),
			(.reorder(id: "rows", order: ["r3", "r1", "r2"]), [
				"op": .string("reorder"), "order": .array([.string("r3"), .string("r1"), .string("r2")]),
			]),
			(.remove(id: "row-9"), ["op": .string("remove")]),
		]

		for (update, expected) in cases {
			let object = try Self.fragmentObject(WSOutgoing.update(fragments: [update], seq: nil))
			for (key, value) in expected {
				#expect(object[key] == value, "\(update.op?.rawValue ?? "replace") lost \(key): \(object)")
			}
		}
	}

	@Test("a toggleClass with no force carries no force field")
	func toggleWithoutForceOmitsForce() throws {
		let object = try Self.fragmentObject(
			WSOutgoing.update(fragments: [FragmentUpdate.toggleClass(id: "r", name: "on")], seq: nil)
		)
		#expect(object["force"] == nil, "an absent force must stay absent: \(object)")
	}

	@Test("every fragment update round-trips through Codable")
	func codableRoundTrip() throws {
		let updates: [FragmentUpdate] = [
			FragmentUpdate(id: "a", html: "<b>x</b>"),
			FragmentUpdate(id: "a", html: "<b>x</b>", transition: false),
			FragmentUpdate.append(id: "feed", html: "<li id=\"x\">x</li>", before: "y", transition: true),
			FragmentUpdate.text(id: "tail", value: "line"),
			FragmentUpdate.morph(id: "rows", html: "<li id=\"r1\">1</li>"),
			FragmentUpdate.setAttr(id: "badge", name: "aria-label", value: "3 unread"),
			FragmentUpdate.removeAttr(id: "badge", name: "title"),
			FragmentUpdate.setStyle(id: "meter", name: "--meter-fill", value: "42%"),
			FragmentUpdate.toggleClass(id: "row", name: "is-selected", force: false),
			FragmentUpdate.toggleClass(id: "row", name: "is-selected"),
			FragmentUpdate.setProp(id: "field", name: "value", value: "typed"),
			FragmentUpdate.reorder(id: "rows", order: ["r3", "r1", "r2"]),
			FragmentUpdate.remove(id: "row-9"),
		]

		let encoder = JSONEncoder()
		let decoder = JSONDecoder()
		for update in updates {
			let bytes = try encoder.encode(update)
			let decoded = try decoder.decode(FragmentUpdate.self, from: bytes)
			#expect(decoded == update, "\(update.op?.rawValue ?? "replace") did not round-trip")
		}
	}

	@Test("an absent op decodes as the replace default")
	func absentOpDecodesAsReplace() throws {
		let decoded = try JSONDecoder().decode(
			FragmentUpdate.self,
			from: Data(#"{"id":"a","html":"<b>x</b>"}"#.utf8)
		)
		#expect(decoded.op == nil, "an absent op must stay nil, not .replace")
		#expect(decoded.name == nil && decoded.value == nil && decoded.force == nil && decoded.order == nil)
	}

	// MARK: - the behavior types

	private func rendered(_ behavior: some Behavior) -> String {
		Element(.div) { Text("x") }.behavior(behavior).markup.html
	}

	@Test("BindText serializes data-bind-text")
	func bindText() {
		#expect(BindTextAttribute.name == "data-bind-text")
		#expect(BindText(path: "user.name").attribute().value == "user.name")
		#expect(rendered(BindText(path: "user.name")).contains(" data-bind-text=\"user.name\""))
	}

	@Test("BindAttr serializes data-bind-attr as name:path")
	func bindAttr() {
		#expect(BindAttrAttribute.name == "data-bind-attr")
		#expect(BindAttr(attribute: "title", path: "user.name").attribute().value == "title:user.name")
		#expect(rendered(BindAttr(attribute: "title", path: "user.name")).contains(" data-bind-attr=\"title:user.name\""))
	}

	@Test("BindStyle serializes data-bind-style as property:path")
	func bindStyle() {
		#expect(BindStyleAttribute.name == "data-bind-style")
		#expect(BindStyle(property: "color", path: "user.color").attribute().value == "color:user.color")
		#expect(rendered(BindStyle(property: "--meter-fill", path: "meter.used")).contains(" data-bind-style=\"--meter-fill:meter.used\""))
	}

	@Test("BindClass serializes data-bind-class as class:path")
	func bindClass() {
		#expect(BindClassAttribute.name == "data-bind-class")
		#expect(BindClass(className: "active", path: "user.active").attribute().value == "active:user.active")
		#expect(rendered(BindClass(className: "active", path: "user.active")).contains(" data-bind-class=\"active:user.active\""))
	}

	@Test("a binding value escapes through the one attribute door")
	func bindingValueEscapes() {
		let html = rendered(BindAttr(attribute: "title", path: "a\"b&c"))
		#expect(html.contains("data-bind-attr=\"title:a&quot;b&amp;c\""), "binding value was not escaped: \(html)")
		#expect(!html.contains("data-bind-attr='"), "binding used the wrong quoting: \(html)")
	}

	@Test("the bind modifiers settle the same attribute as the bag")
	func bindModifierParity() {
		let fluent = Element(.span) { Text("x") }
			.bindText("user.name")
			.bindAttr("title", "user.name")
			.bindStyle("color", "user.color")
			.bindClass("active", "user.active")
			.markup
			.html
		let bag = Element(.span, [
			.behavior(BindText(path: "user.name")),
			.behavior(BindAttr(attribute: "title", path: "user.name")),
			.behavior(BindStyle(property: "color", path: "user.color")),
			.behavior(BindClass(className: "active", path: "user.active")),
		]) { Text("x") }.markup.html
		#expect(fluent == bag, "the two doors disagree: \(fluent) vs \(bag)")
	}

	// MARK: - the engine's morph discipline

	@Test("the engine's op table names exactly the FragmentOp cases")
	func engineOpTableMatchesFragmentOp() throws {
		let engine = WebUIAssets.kernel
		guard let match = engine.firstMatch(of: /var OPS=\s*\{([^}]+)\}/) else {
			throw PinError.missing("the `var OPS` table")
		}
		let names = String(match.output.1)
			.split(separator: ",")
			.map { $0.split(separator: ":")[0].trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
		#expect(
			Set(names) == Set(FragmentOp.allCases.map(\.rawValue)),
			"the engine handles \(names.sorted()); the wire declares \(FragmentOp.allCases.map(\.rawValue).sorted())"
		)
	}

	@Test("morphElement sanitizes into a detached subtree before it patches in place")
	func morphSanitizesBeforePatching() throws {
		let engine = WebUIAssets.kernel
		let body = try Self.functionBody(named: "morphElement", in: engine)
		#expect(body.contains("sanitizeFragment(html,el)"), "the morph must parse with the target as context: \(body)")
		guard let sanitize = body.range(of: "sanitizeFragment(html,el)"),
		      let morph = body.range(of: "morphInto(") else {
			Issue.record("morphElement no longer sanitizes then morphs: \(body)")
			return
		}
		#expect(sanitize.lowerBound < morph.lowerBound, "the sanitizer must run before any in-place patch")
		#expect(body.contains("replaceElement(id,html,scope)"), "a tag change must fall back to a whole replacement with the scope")
	}

	@Test("morphChildren matches by key and skips atomic subtrees")
	func morphChildrenIsKeyed() throws {
		let engine = WebUIAssets.kernel
		let body = try Self.functionBody(named: "morphChildren", in: engine)
		#expect(body.contains("childKey("), "children must be matched by key: \(body)")
		let key = try Self.functionBody(named: "childKey", in: engine)
		#expect(key.contains("data-webui-key"), "the key attribute must be read: \(key)")
		#expect(key.contains("node.id"), "an id must win over the key attribute: \(key)")
		#expect(body.contains("ATOMIC_TAGS"), "media/canvas subtrees must not be reconciled: \(body)")
		#expect(engine.contains("CANVAS:1") && engine.contains("VIDEO:1"), "the atomic set lost a tag")
	}

	@Test("reorder moves only what the LIS already places")
	func reorderUsesLis() throws {
		let engine = WebUIAssets.kernel
		let reorder = try Self.functionBody(named: "reorderChildren", in: engine)
		#expect(reorder.contains("lisKeep("), "the reorder must consult the LIS: \(reorder)")
		#expect(reorder.contains("insertBefore("), "a moved child must be inserted, never cloned")
		let lis = try Self.functionBody(named: "lisKeep", in: engine)
		#expect(lis.contains("while(low<high)"), "the LIS must be the O(n log n) patience pass: \(lis)")
	}

	@Test("the surgical ops refuse the sanitizer bypasses")
	func surgicalOpsRefuseBypasses() throws {
		let engine = WebUIAssets.kernel
		let setAttr = try Self.functionBody(named: "setAttrOp", in: engine)
		#expect(setAttr.contains("attrNameRefused("), "setAttr must route the shared attribute-name guard: \(setAttr)")
		#expect(setAttr.contains("attrValueRefused("), "setAttr must route the shared attribute-value guard: \(setAttr)")
		let nameGuard = try Self.functionBody(named: "attrNameRefused", in: engine)
		#expect(nameGuard.contains("/^on/i"), "the shared attribute guard must refuse on* handlers: \(nameGuard)")
		#expect(nameGuard.contains("srcdoc"), "the shared attribute guard must refuse srcdoc: \(nameGuard)")
		let valueGuard = try Self.functionBody(named: "attrValueRefused", in: engine)
		#expect(valueGuard.contains("isSafeUrl("), "the shared value guard must refuse unsafe urls: \(valueGuard)")
		#expect(valueGuard.contains("STYLE_URL"), "the shared value guard must refuse a style url(): \(valueGuard)")
		let setProp = try Self.functionBody(named: "setPropOp", in: engine)
		#expect(setProp.contains("PROP_NAMES"), "setProp must be allow-listed: \(setProp)")
		#expect(!setProp.contains("innerHTML"), "setProp must not reach innerHTML")
	}

	@Test("the client bindings read the state store, not the fragment wire")
	func bindingsUseTheStateStore() throws {
		let engine = WebUIAssets.kernel
		let body = try Self.functionBody(named: "bindState", in: engine)
		#expect(body.contains("stateStore.subscribe("), "a binding must subscribe to its path: \(body)")
		#expect(body.contains("stateStore.get("), "a binding must apply the current value at bind time: \(body)")
		#expect(body.contains("__webuiBindings"), "a re-bind must not double-subscribe: \(body)")
	}

	// MARK: - clean morph identity and replace re-stamp

	@Test("replaceElement re-stamps a missing root id and warns once")
	func replaceElementReStampsId() throws {
		let engine = WebUIAssets.kernel
		let body = try Self.functionBody(named: "replaceElement", in: engine)
		#expect(body.firstMatch(of: /root\.id\s*!==\s*id/) != nil, "a root without the target id must be detected: \(body)")
		#expect(body.firstMatch(of: /root\.setAttribute\('id',\s*id\)/) != nil, "the replacement root must be re-stamped: \(body)")
		#expect(body.contains("REPLACEMENT_ID_WARNED"), "the re-stamp warning must fire once per id: \(body)")
		#expect(body.contains("lacked id="), "the re-stamp warning must name the missing id: \(body)")
		#expect(body.contains("saveInputState(el)") && body.contains("restoreInputState(id,savedState)"),
			"replace must snapshot and restore dirty/focused controls through the clean morph table: \(body)")
	}

	@Test("clean morph lives in the fragment patcher and retires createStateRestore")
	func cleanMorphReplacesStateRestore() throws {
		let engine = WebUIAssets.kernel
		#expect(!engine.contains("createStateRestore"), "the old index-keyed restore must be gone")
		#expect(engine.contains("createCleanMorph"), "the clean morph helper must exist")
		let keyBody = try Self.functionBody(named: "controlKey", in: engine)
		#expect(keyBody.contains("el.id"), "id is the first identity rung: \(keyBody)")
		#expect(keyBody.contains("data-webui-key"), "data-webui-key is an identity rung: \(keyBody)")
		#expect(keyBody.contains("ancestorKey"), "a keyed ancestor + name is an identity rung: \(keyBody)")
		let morph = try Self.functionBody(named: "morphElement", in: engine)
		#expect(morph.contains("beginMorph(") && morph.contains("endMorph("),
			"morph must open and close the clean morph plan: \(morph)")
		let plan = try Self.functionBody(named: "makePlan", in: engine)
		#expect(plan.contains("serverValueBefore") && plan.contains("pendingServerValue") && plan.contains("dirty"),
			"the decision plan must carry serverValueBefore/dirty/pendingServerValue: \(plan)")
	}

	@Test("the state store denies the prototype keys for real")
	func stateStoreDeniesPrototypeKeys() throws {
		let engine = WebUIAssets.kernel
		let body = try Self.functionBody(named: "createStateStore", in: engine)
		// an object-literal `__proto__` key is a prototype setter, so it never
		// becomes an own property and the old guard let the path through.
		#expect(
			body.contains("var PROTO_DENY=['__proto__','constructor','prototype']"),
			"the deny list must be an array: \(body)"
		)
		#expect(body.contains("PROTO_DENY.indexOf(key)===-1"), "the guard must test membership: \(body)")
		#expect(body.contains("Object.create(null)"), "the store must have no inherited prototype: \(body)")
	}
}
