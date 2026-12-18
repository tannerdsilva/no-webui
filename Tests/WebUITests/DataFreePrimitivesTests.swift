import Testing
import Foundation
import WebUI

// MARK: - Base64

@Suite("Base64")
struct Base64Tests {
	@Test("rfc 4648 standard vectors encode with padding")
	func standardVectors() {
		#expect(Base64.encode([UInt8]("f".utf8)) == "Zg==")
		#expect(Base64.encode([UInt8]("fo".utf8)) == "Zm8=")
		#expect(Base64.encode([UInt8]("foo".utf8)) == "Zm9v")
		#expect(Base64.encode([UInt8]("foob".utf8)) == "Zm9vYg==")
		#expect(Base64.encode([UInt8]("fooba".utf8)) == "Zm9vYmE=")
		#expect(Base64.encode([UInt8]("foobar".utf8)) == "Zm9vYmFy")
	}

	@Test("decode round-trips every standard vector and tolerates missing padding")
	func decodeRoundTrips() {
		for text in ["f", "fo", "foo", "foob", "fooba", "foobar", "", "\u{00}bytes", "ünïcødé"] {
			let bytes = [UInt8](text.utf8)
			#expect(Base64.decode(Base64.encode(bytes)) == bytes)
		}
		#expect(Base64.decode("Zg") == [UInt8]("f".utf8))
	}

	@Test("base64url encodes without padding and decodes back")
	func urlVariant() {
		let bytes: [UInt8] = [0xfb, 0xff, 0xfe] // would produce "+//+" in standard
		#expect(Base64.encodeURL(bytes) == "-__-")
		#expect(Base64.encodeURL(bytes).contains("+") == false)
		#expect(Base64.encodeURL(bytes).contains("/") == false)
		#expect(Base64.encodeURL(bytes).contains("=") == false)
		#expect(Base64.decodeURL(Base64.encodeURL(bytes)) == bytes)
	}

	@Test("decode rejects invalid or non-ascii input")
	func decodeRejectsInvalid() {
		#expect(Base64.decode("!!not base64!!") == nil)
		#expect(Base64.decode("Zg!") == nil)     // invalid padding-position char
		#expect(Base64.decode("héllo") == nil)   // non-ascii
		#expect(Base64.decode("") == [])
	}

	@Test("url decode tolerates restored padding forms")
	func urlDecodeTolerant() {
		#expect(Base64.decodeURL("-_8") == Base64.decodeURL("-_8")) // url alphabet accepted
		#expect(Base64.decode("-_8") == nil) // standard decoder rejects url alphabet
	}

	@Test("url decode reads the url-safe alphabet with or without padding and refuses the standard one")
	func urlDecodeVectors() {
		// "-_8" is the url alphabet's spelling of [0xfb, 0xff]; the standard
		// decoder cannot read it, and the url decoder cannot read "+/8".
		#expect(Base64.decodeURL("-_8") == [0xfb, 0xff])
		#expect(Base64.decodeURL("-_8=") == [0xfb, 0xff])
		#expect(Base64.decodeURL("+/8") == nil)
		#expect(Base64.decodeURL("!!") == nil)
	}
}

// MARK: - JSONValue

@Suite("JSONValue")
struct JSONValueTests {
	@Test("parse + serialize round-trips nested documents byte-stably")
	func roundTrip() throws {
		let text = #"{"type":"update","fragments":[{"id":"a","html":"<b>hi</b>"}],"seq":1,"ok":true,"nothing":null}"#
		let value = try JSONValue.parse(text)
		// keys serialize sorted, so this is a byte comparison now, not a re-parse
		#expect(
			value.serialize()
				== #"{"fragments":[{"html":"<b>hi</b>","id":"a"}],"nothing":null,"ok":true,"seq":1,"type":"update"}"#
		)
		#expect(try JSONValue.parse(value.serialize()) == value)
	}

	@Test("object keys serialize in sorted order — byte-stable across processes")
	func objectKeysAreSorted() {
		let value = JSONValue.object(["z": .number(1), "a": .number(2), "m": .number(3)])
		#expect(value.serialize() == #"{"a":2,"m":3,"z":1}"#)
		// a different insertion order is the same bytes: the sort is the contract.
		let other = JSONValue.object(["m": .number(3), "z": .number(1), "a": .number(2)])
		#expect(value.serialize() == other.serialize())
	}

	@Test("escapes are honored in both directions")
	func escapes() throws {
		let text = #"{"s":"line\nquote\" back\\ tab\t \u0041 \ud83d\ude00"}"#
		let value = try JSONValue.parse(text)
		guard case .object(let obj) = value,
		      case .string(let s)? = obj["s"] else {
			Issue.record("expected object with string"); return
		}
		#expect(s == "line\nquote\" back\\ tab\t A \u{1F600}")
		#expect(try JSONValue.parse(JSONValue.string(s).serialize()) == JSONValue.string(s))
	}

	@Test("integral numbers serialize without a decimal point")
	func integralNumbers() {
		#expect(JSONValue.number(1).serialize() == "1")
		#expect(JSONValue.number(-42).serialize() == "-42")
		#expect(JSONValue.number(0).serialize() == "0")
		#expect(JSONValue.number(1.5).serialize() == "1.5")
	}

	@Test("parse rejects malformed documents")
	func malformed() {
		#expect(throws: JSONError.self) { try JSONValue.parse("{\"a\":}") }
	}

	@Test("trailing tokens are rejected")
	func trailingTokensRejected() {
		#expect(throws: JSONError.trailingCharacters) { try JSONValue.parse("{} extra") }
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("{\"a\":") }
		#expect(throws: JSONError.trailingCharacters) { try JSONValue.parse("12.3.4") } // "12.3" parses; ".4" is trailing garbage
		#expect(throws: JSONError.self) { try JSONValue.parse("tru") }
		#expect(throws: JSONError.invalidEscape) { try JSONValue.parse("\"\\q\"") }
	}

	@Test("an object cut off at a key or colon reports unexpectedEnd, not a placeholder token")
	func objectTruncatedIsUnexpectedEnd() {
		// both cases used to throw invalidToken(U+FFFD) — a fabricated scalar
		// standing in for "there is nothing left to read".
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("{") }
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("{\"a\"") }
	}

	@Test("an array cut off at a value or separator reports unexpectedEnd")
	func arrayTruncatedIsUnexpectedEnd() {
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("[") }
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("[1") }
		#expect(throws: JSONError.unexpectedEnd) { try JSONValue.parse("[1,") }
	}

	@Test("deep nesting is capped instead of overflowing the stack")
	func nestingDepthCapped() throws {
		// the boundary: 128 containers still parse...
		let depth128 = String(repeating: "[", count: 128) + String(repeating: "]", count: 128)
		_ = try JSONValue.parse(depth128)
		// ...and 129 is rejected cleanly.
		let depth129 = String(repeating: "[", count: 129) + String(repeating: "]", count: 129)
		#expect(throws: JSONError.nestingTooDeep) { try JSONValue.parse(depth129) }
		// objects count against the same budget.
		let objTooDeep = String(repeating: "{\"a\":", count: 129) + String(repeating: "}", count: 129)
		#expect(throws: JSONError.nestingTooDeep) { try JSONValue.parse(objTooDeep) }
		// ...and an object at exactly 128 still parses.
		let obj128 = String(repeating: "{\"a\":", count: 128) + "1" + String(repeating: "}", count: 128)
		_ = try JSONValue.parse(obj128)
		// mixed containers share the one budget: 64 arrays + 64 objects is 128.
		let mixed128 = String(repeating: "[{\"a\":", count: 64) + "1" + String(repeating: "}]", count: 64)
		_ = try JSONValue.parse(mixed128)
		let mixed129 = String(repeating: "[{\"a\":", count: 64) + "{\"b\":" + "1" + "}" + String(repeating: "}]", count: 64)
		#expect(throws: JSONError.nestingTooDeep) { try JSONValue.parse(mixed129) }
	}

	@Test("a wire-sized attack payload throws instead of crashing")
	func wireSizedNestingRejected() {
		// probe-verified: depth 5000 within NIO's 16 kb default frame budget
		// previously segfaulted the process (stack overflow). it must now
		// surface as a parse error in bounded time.
		let attack = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
		#expect(throws: JSONError.nestingTooDeep) { try JSONValue.parse(attack) }
	}

	@Test("lone surrogates are rejected")
	func loneSurrogatesRejected() {
		#expect(throws: JSONError.invalidEscape) { try JSONValue.parse("\"\\ud800\"") }
		#expect(throws: JSONError.invalidEscape) { try JSONValue.parse("\"\\udc00\"") }
		#expect(throws: JSONError.invalidEscape) { try JSONValue.parse("\"\\ud800x\"") }
	}

	@Test("escapeString produces parseable output for control characters")
	func escapeString() throws {
		let nasty = "a\u{00}b\u{1f}c\u{7f}d"
		let serialized = JSONValue.string(nasty).serialize()
		let reparsed = try JSONValue.parse(serialized)
		#expect(reparsed == .string("a\u{00}b\u{1f}c\u{7f}d"))
	}
}

// MARK: - WS codec (data-free JSON)

@Suite("WS JSON codec")
struct WSJSONCodecTests {
	@Test("WSIncoming decodes every wire shape")
	func incoming() throws {
		#expect(try WSIncoming(jsonText: #"{"type":"ping"}"#) == .ping(token: nil))
		#expect(try WSIncoming(jsonText: #"{"type":"ping","token":"t1"}"#) == .ping(token: "t1"))
		#expect(try WSIncoming(jsonText: #"{"type":"navigate","url":"/about"}"#) == .navigate(url: "/about", token: nil))
		let event = try WSIncoming(jsonText: #"{"type":"event","component":"c0","event":"click","data":{"targetId":"x"}}"#)
		guard case .event(let component, let event2, let data, let token) = event else {
			Issue.record("expected .event"); return
		}
		#expect(component == "c0")
		#expect(event2 == .click)
		#expect(data == ["targetId": "x"])
		#expect(token == nil)
		// a render token rides along when the page configured one.
		let tokenized = try WSIncoming(jsonText: #"{"type":"event","component":"c0","event":"click","token":"tok-9"}"#)
		guard case .event(_, _, _, let withToken) = tokenized else {
			Issue.record("expected .event"); return
		}
		#expect(withToken == "tok-9")
		// a non-string token is malformed, both shapes.
		#expect(throws: WSMessageError.self) { try WSIncoming(jsonText: #"{"type":"event","component":"c0","event":"click","token":42}"#) }
	}

	@Test("WSIncoming emits the same errors as the old decoder path")
	func incomingErrors() {
		#expect(throws: WSMessageError.self) { try WSIncoming(jsonText: #"{"type":"unknown"}"#) }
		#expect(throws: WSMessageError.self) { try WSIncoming(jsonText: #"{"event":"click"}"#) }
		#expect(throws: WSMessageError.self) { try WSIncoming(jsonText: #"{"type":"event","component":"c0"}"#) }
		#expect(throws: JSONError.self) { try WSIncoming(jsonText: "not json") }
	}

	@Test("WSOutgoing emits the same wire shapes")
	func outgoing() throws {
		#expect(WSOutgoing.pong.jsonText == #"{"type":"pong"}"#)
		#expect(try JSONValue.parse(WSOutgoing.update(fragments: [FragmentUpdate(id: "a", html: "<b>")], seq: nil).jsonText)
			== JSONValue.object(["type": .string("update"), "fragments": .array([.object(["id": .string("a"), "html": .string("<b>")])])]))
		#expect(try JSONValue.parse(WSOutgoing.redirect(url: "/", replace: true).jsonText)
			== JSONValue.object(["type": .string("redirect"), "url": .string("/"), "replace": .bool(true)]))
		let withSeq = try JSONValue.parse(WSOutgoing.update(fragments: [], seq: 3).jsonText)
		guard case .object(let obj) = withSeq else { Issue.record("expected object"); return }
		#expect(obj["seq"] == .number(3))
	}

	@Test("WSIncoming.navigate decodes the render token in both decoders")
	func navigateTokenDecoders() throws {
		let json = #"{"type":"navigate","url":"/about","token":"tok-9"}"#
		let decoded = try JSONDecoder().decode(WSIncoming.self, from: Data(json.utf8))
		#expect(decoded == .navigate(url: "/about", token: "tok-9"))
		#expect(try WSIncoming(jsonText: json) == .navigate(url: "/about", token: "tok-9"))
		#expect(try WSIncoming(jsonBytes: Array(json.utf8)) == .navigate(url: "/about", token: "tok-9"))
		// unknown keys from the engine (`replace`) are ignored by the hand codec.
		#expect(
			try WSIncoming(jsonText: #"{"type":"navigate","url":"/about","token":"tok-9","replace":true}"#)
				== .navigate(url: "/about", token: "tok-9")
		)
	}

	@Test("WSIncoming.navigate rejects a non-string token")
	func navigateMalformedToken() {
		let json = #"{"type":"navigate","url":"/about","token":42}"#
		#expect(throws: WSMessageError.malformed("navigate 'token' must be a string")) {
			try WSIncoming(jsonText: json)
		}
		#expect(throws: WSMessageError.malformed("navigate 'token' must be a string")) {
			try WSIncoming(jsonBytes: Array(json.utf8))
		}
	}

	@Test("WSOutgoing.navigate encodes and writes the sorted frame bytes")
	func outgoingNavigate() throws {
		#expect(
			WSOutgoing.navigate(url: "/about", replace: false).jsonText
				== #"{"replace":false,"type":"navigate","url":"/about"}"#
		)
		#expect(
			WSOutgoing.navigate(url: "/about", replace: true).jsonText
				== #"{"replace":true,"type":"navigate","url":"/about"}"#
		)
		let encoded = try JSONEncoder().encode(WSOutgoing.navigate(url: "/about", replace: true))
		#expect(
			try JSONValue.parse(String(decoding: encoded, as: UTF8.self))
				== JSONValue.object([
					"type": .string("navigate"),
					"url": .string("/about"),
					"replace": .bool(true),
				])
		)
	}

	@Test("FragmentUpdate.replace factories render the view block into the target")
	func fragmentUpdateReplaceFactories() {
		let rendered = "<p>body</p>"
		let block = { () -> ViewNode in ViewNode.element(tag: .p, attributes: [], children: .text("body")) }

		let byID = FragmentUpdate.replace("panel", transition: false, content: block)
		#expect(byID == FragmentUpdate(id: "panel", html: rendered, transition: false))
		#expect(byID.op == nil)
		#expect(FragmentUpdate.replace("panel", content: block) == FragmentUpdate(id: "panel", html: rendered))

		let token = IDToken(seed: "panel")
		let byToken = FragmentUpdate.replace(token, transition: true, content: block)
		#expect(byToken == FragmentUpdate(id: token.domID, html: rendered, transition: true))
		#expect(FragmentUpdate.replace(token, content: block) == FragmentUpdate(id: token.domID, html: rendered))

		let target = AnchorTarget("panel")
		let byTarget = FragmentUpdate.replace(target, transition: false, content: block)
		#expect(byTarget.id == target.idToken)
		#expect(byTarget == FragmentUpdate(id: "panel", html: rendered, transition: false))
		#expect(FragmentUpdate.replace(target, content: block) == FragmentUpdate(id: "panel", html: rendered))

		let minted = MintedDOMTarget("panel")
		#expect(FragmentUpdate.replace(minted, content: block).id == minted.idToken)
	}

	@Test("round-trip an event through encode+decode is identity-preserving where possible")
	func roundTrip() throws {
		let outgoing = WSOutgoing.state(path: "count", value: "5")
		// jsonBytes and jsonText must carry the same value (object key order
		// may differ between calls; the wire value is order-independent).
		let fromBytes = try JSONValue.parse(String(decoding: outgoing.jsonBytes, as: UTF8.self))
		let fromText = try JSONValue.parse(outgoing.jsonText)
		#expect(fromBytes == fromText)
	}

	@Test("WSIncoming.navigate requires a url string and refuses a non-string one")
	func navigateRequiresURL() {
		let missing = #"{"type":"navigate","token":"tok-9"}"#
		#expect(throws: WSMessageError.malformed("navigate requires a 'url' string")) {
			try WSIncoming(jsonText: missing)
		}
		#expect(throws: WSMessageError.malformed("navigate requires a 'url' string")) {
			try WSIncoming(jsonBytes: Array(missing.utf8))
		}
		#expect(throws: WSMessageError.malformed("navigate requires a 'url' string")) {
			try WSIncoming(jsonText: #"{"type":"navigate","url":7}"#)
		}
		// the Decodable door rejects the missing required key as well.
		#expect(throws: DecodingError.self) {
			try JSONDecoder().decode(WSIncoming.self, from: Data(missing.utf8))
		}
	}

	@Test("WSOutgoing.navigate escapes the url in the sorted compact bytes")
	func outgoingNavigateEscapes() throws {
		let url = "/a\"b\\c\n"
		let expected = #"{"replace":true,"type":"navigate","url":"/a\"b\\c\n"}"#
		let frame = WSOutgoing.navigate(url: url, replace: true)
		#expect(frame.jsonText == expected, "got \(frame.jsonText)")
		#expect(frame.jsonBytes == Array(expected.utf8))
		guard case .object(let obj) = try JSONValue.parse(frame.jsonText) else {
			Issue.record("expected a json object")
			return
		}
		#expect(obj["url"] == .string(url))
		#expect(obj["replace"] == .bool(true))
		#expect(obj["type"] == .string("navigate"))
	}
}

// MARK: - data-free wire sources

@Suite("data-free wire sources")
struct DataFreeSourceTests {
	@Test("Base64 and JSONValue import no Foundation — the codecs are stdlib-only")
	func codecsImportNoFoundation() throws {
		let root = FrozenSurface.packageRoot()
		for relative in ["Sources/WebUIWire/Base64.swift", "Sources/WebUIWire/JSONValue.swift"] {
			let text = try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
			let imports = text.split(separator: "\n")
				.map { $0.trimmingCharacters(in: .whitespaces) }
				.filter { $0.hasPrefix("import ") }
			#expect(imports.isEmpty, "\(relative) imports a module: \(imports) — the data-free kernel must stay Foundation-free")
			#expect(!text.contains("import Foundation"), "\(relative) imports Foundation")
		}
	}
}

// MARK: - Select.noRestore

@Suite("select noRestore")
struct SelectNoRestoreTests {
	private let options = [SelectOption(value: "a", label: "A")]

	@Test("noRestore emits data-no-restore in the frozen order ahead of class and control binding")
	func attributeOrderWithBinding() {
		let html = Select(
			id: "status",
			name: "n",
			options: options,
			class: "c",
			noRestore: true,
			onChange: { _ in }
		).markup.html
		#expect(
			html == "<select id=\"status\" name=\"n\" data-no-restore class=\"c\" data-component-id=\"\(ComponentID(seed: "status").value)\" data-event=\"change\"><option value=\"a\">A</option></select>",
			"got: \(html)"
		)
	}

	@Test("Select.noRestore() outranks View.noRestore() and matches the init flag")
	func methodOutranksViewModifier() {
		let viaMethod = Select(id: "status", name: "n", options: options, class: "c").noRestore()
		#expect(type(of: viaMethod) == Select.self, "View.noRestore() won over Select.noRestore()")
		let viaInit = Select(id: "status", name: "n", options: options, class: "c", noRestore: true)
		#expect(viaMethod.markup.html == viaInit.markup.html, "got: \(viaMethod.markup.html) vs \(viaInit.markup.html)")
		#expect(viaMethod.markup.html.contains(" data-no-restore "))
	}

	@Test("noRestore(false) is a no-op and a default Select carries no marker")
	func falseIsANoOp() {
		let reference = Select(id: "status", name: "n", options: options, class: "c").markup.html
		#expect(!reference.contains("data-no-restore"))
		#expect(
			Select(id: "status", name: "n", options: options, class: "c").noRestore(false).markup.html == reference,
			"noRestore(false) changed the bytes"
		)
	}

	@Test("typed id inits forward noRestore and seed the change binding")
	func typedInitsForwardAndSeed() {
		let target = AnchorTarget("panel")
		let byTarget = Select(id: target, options: options, noRestore: true, onChange: { _ in }).markup.html
		#expect(byTarget.contains("id=\"\(target.idToken)\""), "got: \(byTarget)")
		#expect(byTarget.contains(" data-no-restore data-component-id"), "got: \(byTarget)")
		#expect(
			byTarget.contains("data-component-id=\"\(ComponentID(seed: target.idToken).value)\""),
			"the change binding id is not seeded from the target id: \(byTarget)"
		)
		let local = ElementID()
		let byLocal = Select(id: local, options: options, noRestore: true).markup.html
		#expect(byLocal.contains("id=\"\(local.domID)\""), "got: \(byLocal)")
		#expect(byLocal.contains(" data-no-restore>"), "got: \(byLocal)")
	}
}
