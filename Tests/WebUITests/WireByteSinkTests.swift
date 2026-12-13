import Testing
import WebUIWire

// b09 — the wire layer's byte sink.
//
// `JSONValue`, `FragmentUpdate` and `WSOutgoing` append their json straight
// into a caller's `[UInt8]`; `serialize()` / `jsonText` are that one pass
// decoded, so what a caller reads and what a socket writes cannot drift.
//
// every pin in `shippedFrameBytes` / `shippedValueBytes` is a byte string
// captured from the encoder that shipped *before* the sink (the
// tree-then-serialize path), so the parity claim is against the old output and
// not the new code restated. hex, deliberately: a pin is then a byte
// comparison rather than a re-parse that would accept a different spelling.
//
// the nesting pins cover the other half of the contract: the 128-container cap
// lives on the parse door, and an adversarial frame still throws
// `JSONError.nestingTooDeep` instead of overflowing the stack inside NIO's
// 16 kb frame budget.

// MARK: - helpers

/// the bytes a value appends to a fresh buffer.
private func sinkBytes(_ value: JSONValue) -> [UInt8] {
	var out: [UInt8] = []
	value.writeJSON(into: &out)
	return out
}

/// the bytes a frame appends to a fresh buffer.
private func sinkBytes(_ frame: WSOutgoing) -> [UInt8] {
	var out: [UInt8] = []
	frame.writeJSON(into: &out)
	return out
}

/// the bytes a fragment appends to a fresh buffer.
private func sinkBytes(_ update: FragmentUpdate) -> [UInt8] {
	var out: [UInt8] = []
	update.writeJSON(into: &out)
	return out
}

private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

private func hex(_ bytes: [UInt8]) -> String { HexCodec.encode(bytes) }

/// the pre-sink fragment encoder, rebuilt here as an independent reference: a
/// dictionary of members, serialized with sorted keys. the structure (member
/// set, key order, separators) is what ``FragmentUpdate/writeJSON(into:)`` has
/// to match for every op, and this spelling shares none of its control flow.
private func legacyFragmentJSON(_ update: FragmentUpdate) -> String {
	var encoded: [String: JSONValue] = ["id": .string(update.id), "html": .string(update.html)]
	if let transition = update.transition { encoded["transition"] = .bool(transition) }
	if let op = update.op, op != .replace { encoded["op"] = .string(op.rawValue) }
	if let text = update.text { encoded["text"] = .string(text) }
	if let before = update.before { encoded["before"] = .string(before) }
	if let name = update.name { encoded["name"] = .string(name) }
	if let value = update.value { encoded["value"] = .string(value) }
	if let force = update.force { encoded["force"] = .bool(force) }
	if let order = update.order { encoded["order"] = .array(order.map { .string($0) }) }
	return JSONValue.object(encoded).serialize()
}

// MARK: - the shipped bytes

/// one row per frame the parity test drives; captured from the pre-sink encoder.
private let shippedFrameBytes: [String: String] = [
	"out.update.minimal": "7b22667261676d656e7473223a5b7b2268746d6c223a223c623e68693c2f623e222c226964223a2261227d5d2c2274797065223a22757064617465227d",
	"out.update.seq": "7b22667261676d656e7473223a5b5d2c22736571223a332c2274797065223a22757064617465227d",
	"out.update.allfields": "7b22667261676d656e7473223a5b7b226265666f7265223a22736962222c22666f726365223a747275652c2268746d6c223a223c64697620636c6173733d5c22785c223e743c2f6469763e222c226964223a22636172642d31222c226e616d65223a22617269612d6c6162656c222c226f70223a2274657874222c226f72646572223a5b2262222c2261225d2c2274657874223a2268656c6c6f205c22776f726c645c22222c227472616e736974696f6e223a66616c73652c2276616c7565223a2276227d5d2c22736571223a34322c2274797065223a22757064617465227d",
	"out.update.opreplace": "7b22667261676d656e7473223a5b7b2268746d6c223a22222c226964223a2272227d5d2c2274797065223a22757064617465227d",
	"out.update.opreplace.text": "7b22667261676d656e7473223a5b7b2268746d6c223a22222c226964223a2278222c2274657874223a2274227d5d2c2274797065223a22757064617465227d",
	"out.redirect.true": "7b227265706c616365223a747275652c2274797065223a227265646972656374222c2275726c223a222f227d",
	"out.redirect.escapes": "7b227265706c616365223a66616c73652c2274797065223a227265646972656374222c2275726c223a222f613f623d3126633d5c22785c2223667261675c6e6e657874227d",
	"out.state": "7b2270617468223a22636f756e74222c2274797065223a227374617465222c2276616c7565223a2235227d",
	"out.reload": "7b2274797065223a2272656c6f6164227d",
	"out.error": "7b22636f6465223a226261645f72657175657374222c226d657373616765223a224d697373696e67205c226669656c645c225c6e222c2274797065223a226572726f72227d",
	"out.pong": "7b2274797065223a22706f6e67227d",
	"out.token": "7b22746f6b656e223a22746f6b2d616263222c2274797065223a22746f6b656e227d",
	"out.update.nasty": "7b22667261676d656e7473223a5b7b2268746d6c223a22615c7530303030625c74635c5c645c22657f66f09f988067222c226964223a226e5c7530303031227d5d2c2274797065223a22757064617465227d",
	"out.update.many": "7b22667261676d656e7473223a5b7b2268746d6c223a223c693e313c2f693e222c226964223a226f6e65227d2c7b226265666f7265223a226f6e65222c2268746d6c223a223c693e323c2f693e222c226964223a2274776f222c226f70223a22617070656e64227d2c7b2268746d6c223a223c693e333c2f693e222c226964223a227468726565222c226f70223a226d6f727068222c227472616e736974696f6e223a747275657d5d2c2274797065223a22757064617465227d",
]

/// one row per json value the parity test drives; captured from the pre-sink
/// encoder.
private let shippedValueBytes: [String: String] = [
	"json.mixed": "7b2261223a7b2262223a5b7b2263223a2d312e357d5d7d2c22656d707479223a7b7d2c226e6f6e65223a5b5d2c227a223a5b312c747275652c6e756c6c2c2278225d7d",
	"json.unicodekeys": "7b2241223a352c227a223a322c22c3a9223a312c22e697a5e69cac223a332c22f09f9880223a347d",
	"json.escapes": "2271756f74655c22206261636b5c5c20736c6173682f2062656c6c5c622066665c66206e6c5c6e2063725c72207461625c74206e756c5c75303030302075735c75303031662064656c7f20656d6f6a69f09f988022",
	"json.unicode": "2268c3a96c6c6f20e697a5e69cace8aa9e20d8a7d984d8b9d8b1d8a8d98ad8a920f09f87a6f09f87a72065cc8122",
	"json.numbers": "5b302c302c2d34322c312e352c31652d30372c393030373139393235343734303939322c2d393030373139393235343734303939322c343530333539393632373337303439362c302e33303030303030303030303030303030342c2d313030303030303030303030303030302c313233343536373839303132333435362c6e756c6c2c6e756c6c2c6e756c6c2c323134373438333634385d",
	"json.scalars": "5b6e756c6c2c66616c73652c747275652c312c22225d",
	"json.toplevel.object": "7b7d",
	"json.toplevel.array": "5b5d",
]

/// the escaped body of `Values.nastyString` without its quotes, captured from
/// the shipped `JSONValue.escapeString` — the body door and the wire door are
/// one pass, so the two pins are the same bytes modulo the quotes.
private let shippedEscapeBodyHex = "71756f74655c22206261636b5c5c20736c6173682f2062656c6c5c622066665c66206e6c5c6e2063725c72207461625c74206e756c5c75303030302075735c75303031662064656c7f20656d6f6a69f09f9880"
// MARK: - the corpus
//
// the values the pins above were captured from. one set, so a pin and its
// fixture cannot drift; each test also asserts the label sets are equal.

private enum Frames {
	static let updateMinimal = WSOutgoing.update(fragments: [FragmentUpdate(id: "a", html: "<b>hi</b>")])
	static let updateSeq = WSOutgoing.update(fragments: [], seq: 3)
	static let updateAllFields = WSOutgoing.update(
		fragments: [
			FragmentUpdate(
				id: "card-1",
				html: "<div class=\"x\">t</div>",
				transition: false,
				op: .text,
				text: "hello \"world\"",
				before: "sib",
				name: "aria-label",
				value: "v",
				force: true,
				order: ["b", "a"]
			)
		],
		seq: 42
	)
	static let updateOpReplace = WSOutgoing.update(fragments: [FragmentUpdate(id: "r", html: "", op: .replace)])
	static let updateOpReplaceText = WSOutgoing.update(
		fragments: [FragmentUpdate(id: "x", html: "", op: .replace, text: "t")]
	)
	static let redirectTrue = WSOutgoing.redirect(url: "/", replace: true)
	static let redirectEscapes = WSOutgoing.redirect(url: "/a?b=1&c=\"x\"#frag\nnext", replace: false)
	static let state = WSOutgoing.state(path: "count", value: "5")
	static let reload = WSOutgoing.reload
	static let error = WSOutgoing.error(code: "bad_request", message: "Missing \"field\"\n")
	static let pong = WSOutgoing.pong
	static let token = WSOutgoing.token("tok-abc")
	static let updateNasty = WSOutgoing.update(
		fragments: [FragmentUpdate(id: "n\u{1}", html: "a\u{0}b\tc\\d\"e\u{7f}f\u{1F600}g")]
	)
	static let updateMany = WSOutgoing.update(
		fragments: [
			FragmentUpdate(id: "one", html: "<i>1</i>"),
			FragmentUpdate.append(id: "two", html: "<i>2</i>", before: "one"),
			FragmentUpdate.morph(id: "three", html: "<i>3</i>", transition: true),
		]
	)

	static let all: [(label: String, frame: WSOutgoing)] = [
		("out.update.minimal", updateMinimal),
		("out.update.seq", updateSeq),
		("out.update.allfields", updateAllFields),
		("out.update.opreplace", updateOpReplace),
		("out.update.opreplace.text", updateOpReplaceText),
		("out.redirect.true", redirectTrue),
		("out.redirect.escapes", redirectEscapes),
		("out.state", state),
		("out.reload", reload),
		("out.error", error),
		("out.pong", pong),
		("out.token", token),
		("out.update.nasty", updateNasty),
		("out.update.many", updateMany),
	]
}

private enum Values {
	static let mixed: JSONValue = .object([
		"z": .array([.number(1), .bool(true), .null, .string("x")]),
		"a": .object(["b": .array([.object(["c": .number(-1.5)])])]),
		"empty": .object([:]),
		"none": .array([]),
	])
	static let unicodeKeys: JSONValue = .object([
		"é": .number(1),
		"z": .number(2),
		"日本": .number(3),
		"😀": .number(4),
		"A": .number(5),
	])
	/// every escape the encoder has a name for, the numeric fallback, the one
	/// control byte it leaves raw (0x7f) and a surrogate pair.
	static let nastyString = "quote\" back\\ slash/ bell\u{08} ff\u{0C} nl\n cr\r tab\t nul\u{00} us\u{1F} del\u{7F} emoji\u{1F600}"
	static let escapes: JSONValue = .string(nastyString)
	static let unicode: JSONValue = .string("héllo 日本語 العربية \u{1F1E6}\u{1F1E7} e\u{0301}")
	static let numbers: JSONValue = .array([
		.number(0),
		.number(-0.0),
		.number(-42),
		.number(1.5),
		.number(1e-7),
		.number(9_007_199_254_740_992),
		.number(-9_007_199_254_740_992),
		.number(4_503_599_627_370_496),
		.number(0.1 + 0.2),
		.number(-1.0e15),
		.number(1_234_567_890_123_456),
		.number(.infinity),
		.number(-.infinity),
		.number(.nan),
		.number(2_147_483_648),
	])
	static let scalars: JSONValue = .array([.null, .bool(false), .bool(true), .number(1), .string("")])
	static let emptyObject: JSONValue = .object([:])
	static let emptyArray: JSONValue = .array([])

	static let all: [(label: String, value: JSONValue)] = [
		("json.mixed", mixed),
		("json.unicodekeys", unicodeKeys),
		("json.escapes", escapes),
		("json.unicode", unicode),
		("json.numbers", numbers),
		("json.scalars", scalars),
		("json.toplevel.object", emptyObject),
		("json.toplevel.array", emptyArray),
	]
}

// MARK: - the suite

@Suite("WireByteSinkTests")
struct WireByteSinkTests {

	// MARK: parity

	@Test("every outgoing frame appends the bytes the shipped encoder emitted")
	func frameParity() {
		#expect(Frames.all.map { $0.label }.sorted() == shippedFrameBytes.keys.sorted())
		for fixture in Frames.all {
			guard let expected = shippedFrameBytes[fixture.label] else {
				Issue.record("no pin for \(fixture.label)")
				continue
			}
			#expect(hex(sinkBytes(fixture.frame)) == expected, "\(fixture.label)")
		}
	}

	@Test("every json value appends the bytes the shipped encoder emitted")
	func valueParity() {
		#expect(Values.all.map { $0.label }.sorted() == shippedValueBytes.keys.sorted())
		for fixture in Values.all {
			guard let expected = shippedValueBytes[fixture.label] else {
				Issue.record("no pin for \(fixture.label)")
				continue
			}
			#expect(hex(sinkBytes(fixture.value)) == expected, "\(fixture.label)")
		}
		// the escaping door is the same pass: the body pin is the string pin minus
		// its two quote bytes.
		#expect(
			hex([UInt8](JSONValue.escapeString(Values.nastyString).utf8)) == shippedEscapeBodyHex,
			"json.escapebody"
		)
	}

	@Test("every fragment op spells the members the pre-sink encoder spelled")
	func fragmentParity() {
		let updates: [FragmentUpdate] = [
			FragmentUpdate(id: "a", html: "<b>hi</b>"),
			FragmentUpdate.append(id: "a", html: "<i>", before: "b"),
			FragmentUpdate.text(id: "a", value: "v"),
			FragmentUpdate.morph(id: "a", html: "<i>", transition: true),
			FragmentUpdate.setAttr(id: "a", name: "n", value: "v"),
			FragmentUpdate.removeAttr(id: "a", name: "n"),
			FragmentUpdate.setStyle(id: "a", name: "color", value: "red"),
			FragmentUpdate.toggleClass(id: "a", name: "on"),
			FragmentUpdate.toggleClass(id: "a", name: "on", force: false),
			FragmentUpdate.setProp(id: "a", name: "disabled", value: "true"),
			FragmentUpdate.reorder(id: "a", order: ["b", "c"]),
			FragmentUpdate.remove(id: "a"),
			FragmentUpdate(id: "a", html: "", op: .replace),
			FragmentUpdate(id: "a", html: "x", transition: false, op: .replace, text: "t"),
		]
		for update in updates {
			#expect(
				text(sinkBytes(update)) == legacyFragmentJSON(update),
				"\(update.id)/\(String(describing: update.op))"
			)
		}
	}

	// MARK: the derived doors

	@Test("jsonBytes and jsonText are the one byte pass, decoded")
	func derivedDoors() {
		for fixture in Frames.all {
			let direct = sinkBytes(fixture.frame)
			#expect(fixture.frame.jsonBytes == direct, "\(fixture.label)")
			#expect(fixture.frame.jsonText == text(direct), "\(fixture.label)")
		}
		for fixture in Values.all {
			#expect(fixture.value.serialize() == text(sinkBytes(fixture.value)), "\(fixture.label)")
		}
	}

	@Test("the sink appends in place instead of replacing the buffer")
	func appendsInPlace() {
		var buffer: [UInt8] = Array("preamble|".utf8)
		WSOutgoing.pong.writeJSON(into: &buffer)
		FragmentUpdate(id: "a", html: "<b>").writeJSON(into: &buffer)
		JSONValue.object(["k": .number(7)]).writeJSON(into: &buffer)
		#expect(
			text(buffer)
				== "preamble|" + ##"{"type":"pong"}"## + ##"{"html":"<b>","id":"a"}"## + ##"{"k":7}"##
		)
	}

	// MARK: readable pins

	@Test("the frames read as the json a client decodes")
	func readableFrames() {
		#expect(text(sinkBytes(Frames.pong)) == ##"{"type":"pong"}"##)
		#expect(text(sinkBytes(Frames.reload)) == ##"{"type":"reload"}"##)
		#expect(text(sinkBytes(Frames.redirectTrue)) == ##"{"replace":true,"type":"redirect","url":"/"}"##)
		#expect(text(sinkBytes(Frames.state)) == ##"{"path":"count","type":"state","value":"5"}"##)
		#expect(text(sinkBytes(Frames.token)) == ##"{"token":"tok-abc","type":"token"}"##)
		#expect(text(sinkBytes(Frames.updateMinimal)) == ##"{"fragments":[{"html":"<b>hi</b>","id":"a"}],"type":"update"}"##)
		#expect(text(sinkBytes(Frames.updateSeq)) == ##"{"fragments":[],"seq":3,"type":"update"}"##)
		#expect(text(sinkBytes(Frames.error)) == ##"{"code":"bad_request","message":"Missing \"field\"\n","type":"error"}"##)
		#expect(
			text(sinkBytes(Frames.updateAllFields))
				== ##"{"fragments":[{"before":"sib","force":true,"html":"<div class=\"x\">t</div>","id":"card-1","name":"aria-label","op":"text","order":["b","a"],"text":"hello \"world\"","transition":false,"value":"v"}],"seq":42,"type":"update"}"##
		)
	}

	@Test("the values read as the json a client decodes")
	func readableValues() {
		#expect(text(sinkBytes(Values.mixed)) == ##"{"a":{"b":[{"c":-1.5}]},"empty":{},"none":[],"z":[1,true,null,"x"]}"##)
		#expect(text(sinkBytes(Values.unicodeKeys)) == ##"{"A":5,"z":2,"é":1,"日本":3,"😀":4}"##)
		#expect(text(sinkBytes(Values.unicode)) == "\"héllo 日本語 العربية \u{1F1E6}\u{1F1E7} e\u{0301}\"")
		#expect(
			text(sinkBytes(Values.numbers))
				== ##"[0,0,-42,1.5,1e-07,9007199254740992,-9007199254740992,4503599627370496,0.30000000000000004,-1000000000000000,1234567890123456,null,null,null,2147483648]"##
		)
		#expect(text(sinkBytes(Values.scalars)) == ##"[null,false,true,1,""]"##)
		#expect(text(sinkBytes(.string("a\u{0}b\u{1f}c\"d\\e\tf\ng"))) == ##""a\u0000b\u001fc\"d\\e\tf\ng""##)
	}

	// MARK: the nesting bound

	@Test("128 containers parse; 129 throw on both doors")
	func nestingBoundary() throws {
		let ok = String(repeating: "[", count: 128) + String(repeating: "]", count: 128)
		_ = try JSONValue.parse(ok)
		let tooDeep = String(repeating: "[", count: 129) + String(repeating: "]", count: 129)
		#expect(throws: JSONError.nestingTooDeep) { try JSONValue.parse(tooDeep) }
		#expect(throws: JSONError.nestingTooDeep) { try WSIncoming(jsonBytes: Array(tooDeep.utf8)) }
	}

	@Test("an adversarial frame past the cap throws instead of overflowing the stack")
	func wireSizedNestingRejected() {
		// probe-verified: depth 5000 fits NIO's 16 kb default frame budget and used
		// to segfault the process.
		let attack = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
		#expect(attack.utf8.count <= 16 * 1024)
		#expect(throws: JSONError.nestingTooDeep) { try WSIncoming(jsonBytes: Array(attack.utf8)) }
		// the realistic shape: the depth rides inside an event's `data`, behind the
		// object the message door requires.
		let nested = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
		let frame = #"{"type":"event","component":"c0","event":"click","data":{"deep":"# + nested + "}}"
		#expect(throws: JSONError.nestingTooDeep) { try WSIncoming(jsonBytes: Array(frame.utf8)) }
	}

	@Test("an integral double past the safe range spells itself instead of trapping")
	func outOfRangeIntegralNumbers() {
		// the pre-sink encoder tested integrality before the magnitude bound, so
		// `Int64(1e300)` trapped (probe-verified). the sink bounds first.
		#expect(text(sinkBytes(.number(1e21))) == "1e+21")
		#expect(text(sinkBytes(.number(1e300))) == "1e+300")
		#expect(text(sinkBytes(.number(-1e300))) == "-1e+300")
		#expect(text(sinkBytes(.number(9_223_372_036_854_775_808))) == "9.223372036854776e+18")
		#expect(text(sinkBytes(.number(.infinity))) == "null")
		#expect(text(sinkBytes(.number(.nan))) == "null")
	}

	// MARK: the client's view

	@Test("a client parses the members the frame carries")
	func clientDecode() throws {
		let parsed = try JSONValue.parse(Frames.updateAllFields.jsonText)
		#expect(
			parsed
				== .object([
					"type": .string("update"),
					"seq": .number(42),
					"fragments": .array([
						.object([
							"id": .string("card-1"),
							"html": .string("<div class=\"x\">t</div>"),
							"transition": .bool(false),
							"op": .string("text"),
							"text": .string("hello \"world\""),
							"before": .string("sib"),
							"name": .string("aria-label"),
							"value": .string("v"),
							"force": .bool(true),
							"order": .array([.string("b"), .string("a")]),
						])
					]),
				])
		)
	}
}
