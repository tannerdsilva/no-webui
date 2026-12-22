import Testing
import WebUIClientRuntime
import WebUIWire

// the ascii known-key scanner's contract: the same json semantics the
// parsed-dictionary doors had — same string escapes, same number rules, same
// fallbacks — without building a `JSONValue` tree on the island mount,
// envelope and dispatch path.

@Suite("island envelope scanner")
struct IslandEnvelopeScannerTests {
	// MARK: - string decoding

	@Test("short escapes decode to the same scalars JSONParser produces")
	func shortEscapes() {
		let mount = IslandEnvelopeScanner.stringMount(
			#"{"input":"a\"b\\c\/d\b\f\n\r\t","region":"r\u0031"}"#
		)
		#expect(mount?.input == "a\"b\\c/d\u{08}\u{0C}\n\r\t")
		#expect(mount?.region == "r1")
	}

	@Test("unicode escapes and surrogate pairs decode to utf-8")
	func unicodeEscapes() {
		let mount = IslandEnvelopeScanner.stringMount(
			#"{"input":"\u0041\u00e9\u20ac\ud83d\ude00\u0000","region":"x"}"#
		)
		#expect(mount?.input == "A\u{e9}\u{20ac}\u{1F600}\u{00}")
	}

	@Test("a known key spelled with an escape is still the known key")
	func escapedKey() {
		let mount = IslandEnvelopeScanner.stringMount(#"{"in\u0070ut":"v","w\u0069dth":320}"#)
		#expect(mount?.input == "v")
		#expect(mount?.width == 320)
	}

	// MARK: - the mount width rule

	@Test("width is a number or a quoted number and an absurd one is no width")
	func mountWidths() {
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":774}"#)?.width == 774)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":774.9}"#)?.width == 774)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":-5}"#)?.width == -5)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":1e2}"#)?.width == 100)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":"774"}"#)?.width == 774)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":"-5"}"#)?.width == -5)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":"774.5"}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":true}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":[1]}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.stringMount(#"{"input":"x"}"#)?.width == nil)
		// an absurd magnitude is not a measurement and never traps
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":1e300}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.stringMount(#"{"input":{},"width":1e300}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.stringMount(#"{"width":"99999999999999999999999999"}"#)?.width == nil)
	}

	@Test("duplicate keys are last-wins, as a parsed dictionary keeps the last")
	func duplicateKeys() {
		let mount = IslandEnvelopeScanner.stringMount(
			#"{"input":"first","input":"second","width":1,"width":"42","region":"a","region":"b"}"#
		)
		#expect(mount?.input == "second")
		#expect(mount?.width == 42)
		#expect(mount?.region == "b")

		let nulled = IslandEnvelopeScanner.stringMount(#"{"width":774,"width":null}"#)
		#expect(nulled?.width == nil)
	}

	@Test("the standalone width and region doors require a valid object")
	func standaloneDoors() {
		#expect(IslandEnvelopeScanner.width(#"{"width":320}"#) == 320)
		#expect(IslandEnvelopeScanner.width(#"{"width":"320"}"#) == 320)
		#expect(IslandEnvelopeScanner.width("{}") == nil)
		#expect(IslandEnvelopeScanner.width("[1]") == nil)
		#expect(IslandEnvelopeScanner.width(#"{"width":320} trailing"#) == nil)

		#expect(IslandEnvelopeScanner.region(#"{"region":"r1"}"#) == "r1")
		#expect(IslandEnvelopeScanner.region(#"{"region":5}"#) == "")
		#expect(IslandEnvelopeScanner.region("{}") == "")
		#expect(IslandEnvelopeScanner.region("nope") == "")
		#expect(IslandEnvelopeScanner.region(#"{"region":"r1"} trailing"#) == "")
	}

	// MARK: - the dispatch frame

	@Test("the dispatch door decodes the pinned shapes")
	func dispatchShapes() throws {
		let full = try #require(IslandEnvelopeScanner.dispatch(
			#"{"region":"r1","action":"counter~add~5","value":"text"}"#
		))
		#expect(full == IslandEnvelopeScanner.Dispatch(region: "r1", action: "counter~add~5", value: "text"))

		let click = try #require(IslandEnvelopeScanner.dispatch(#"{"action":"counter~inc"}"#))
		#expect(click.region == "")
		#expect(click.value == nil)

		// a non-string region is ignored, not a refusal
		let bare = try #require(IslandEnvelopeScanner.dispatch(#"{"action":"a","region":7}"#))
		#expect(bare.region == "")

		// an empty value is a value, distinct from an absent one
		let empty = try #require(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":""}"#))
		#expect(empty.value == "")
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a"}"#)?.value == nil)

		// escaped fields decode like JSONParser decodes them
		let escaped = try #require(IslandEnvelopeScanner.dispatch(
			#"{"region":"r\"1","action":"a\nb\ud83d\ude00","value":"\u0041"}"#
		))
		#expect(escaped.region == "r\"1")
		#expect(escaped.action == "a\nb\u{1F600}")
		#expect(escaped.value == "A")
	}

	@Test("the dispatch door is all-or-nothing and refuses trailing bytes")
	func dispatchRejections() {
		#expect(IslandEnvelopeScanner.dispatch("not json") == nil)
		#expect(IslandEnvelopeScanner.dispatch("{}") == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":""}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":5}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":3}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":null}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":{}}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a"} trailing"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":"x","value":3}"#) == nil)
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a","value":3,"value":"x"}"#)?.value == "x")
		// trailing whitespace is fine, trailing bytes are not
		#expect(IslandEnvelopeScanner.dispatch(#"{"action":"a"}   "#)?.action == "a")
	}

	@Test("the dispatch request door decodes through the scanner")
	func dispatchRequestDoor() throws {
		let request = try #require(IslandDispatchRequest(json: #"{"region":"r1","action":"counter~add~5","value":"text"}"#))
		#expect(request == IslandDispatchRequest(region: "r1", action: "counter~add~5", value: "text"))
		let click = try #require(IslandDispatchRequest(json: #"{"action":"counter~inc"}"#))
		#expect(click == IslandDispatchRequest(region: "", action: "counter~inc", value: nil))
		#expect(IslandDispatchRequest(json: #"{"action":"","value":"x"}"#) == nil)
		#expect(IslandDispatchRequest(json: #"{"action":"a","value":3}"#) == nil)
		#expect(IslandDispatchRequest(json: #"{"action":"a"} trailing"#) == nil)
	}

	@Test("the dispatch writer matches JSONValue.serialize byte for byte")
	func dispatchWriterParity() {
		let cases: [(String, String, String?)] = [
			("r1", "counter~inc", nil),
			("", "counter~inc", ""),
			("", "a", "text"),
			("r\"\\\n\t\u{01}", "act\u{1F600}é", "line\n\"quoted\"\\"),
			("", "", nil),
		]
		for (region, action, value) in cases {
			let request = IslandDispatchRequest(region: region, action: action, value: value)
			var object: [String: JSONValue] = ["action": .string(action)]
			if !region.isEmpty { object["region"] = .string(region) }
			if let value { object["value"] = .string(value) }
			#expect(request.json == JSONValue.object(object).serialize())
			if !action.isEmpty {
				#expect(IslandDispatchRequest(json: request.json) == request)
			}
		}
		#expect(IslandDispatchRequest(region: "r1", action: "counter~inc", value: nil).json
			== "{\"action\":\"counter~inc\",\"region\":\"r1\"}")
		#expect(IslandDispatchRequest(region: "", action: "counter~inc", value: "").json
			== "{\"action\":\"counter~inc\",\"value\":\"\"}")
	}

	// MARK: - the render envelope

	@Test("render args unwraps a nested args value raw, braces and quotes intact")
	func renderArgsUnwrap() {
		let args = #"{"value":"a } \" b","rules":["x",{"k":"}"}],"deep":{"a":[1,2,{"b":"\\"}]}}"#
		let envelope = "{\"name\":\"validate\",\"args\":" + args + ",\"region\":\"r1\"}"
		#expect(IslandEnvelopeScanner.renderArgs(envelope, interactive: false) == args)
		#expect((try? JSONValue.parse(args)) != nil)

		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n","args":{"a":1}}"#, interactive: false) == #"{"a":1}"#)
		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n","args":5}"#, interactive: false) == "5")
		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n","args":null}"#, interactive: false) == "null")
		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n","args":"text"}"#, interactive: false) == "\"text\"")
		#expect(IslandEnvelopeScanner.renderArgs(#"{"\u0061rgs":{"a":1}}"#, interactive: false) == #"{"a":1}"#)
	}

	@Test("render args falls back to the whole document when there is no args object")
	func renderArgsFallback() {
		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n"}"#, interactive: false) == #"{"name":"n"}"#)
		#expect(IslandEnvelopeScanner.renderArgs("{}", interactive: true) == "{}")
		#expect(IslandEnvelopeScanner.renderArgs("not json", interactive: true) == "not json")
		#expect(IslandEnvelopeScanner.renderArgs("[1,2]", interactive: true) == "[1,2]")
		#expect(IslandEnvelopeScanner.renderArgs(#"{"name":"n","args":{"a":1}} trailing"#, interactive: true)
			== #"{"name":"n","args":{"a":1}} trailing"#)
	}

	@Test("an interactive island's region is spliced into an object args value")
	func renderArgsRegionInjection() {
		let args = #"{"value":"a } \" b","rules":["x",{"k":"}"}],"deep":{"a":[1,2,{"b":"\\"}]}}"#
		let envelope = "{\"name\":\"validate\",\"args\":" + args + ",\"region\":\"r1\"}"
		let injected = IslandEnvelopeScanner.renderArgs(envelope, interactive: true)
		#expect(injected == String(args.dropLast()) + ",\"region\":\"r1\"}")
		#expect(IslandEnvelopeScanner.renderArgs(envelope, interactive: false) == args)

		// an existing region member is replaced, the rest keep their order
		#expect(IslandEnvelopeScanner.renderArgs(
			#"{"name":"n","args":{"region":"old","a":1},"region":"new"}"#, interactive: true
		) == #"{"a":1,"region":"new"}"#)
		#expect(IslandEnvelopeScanner.renderArgs(
			#"{"name":"n","args":{"region":"only"},"region":"new"}"#, interactive: true
		) == #"{"region":"new"}"#)
		// the injected value is escaped like JSONValue escapes it
		#expect(IslandEnvelopeScanner.renderArgs(
			#"{"args":{"a":1},"region":"r\"\n\u0041"}"#, interactive: true
		) == #"{"a":1,"region":"r\"\nA"}"#)
		#expect(IslandEnvelopeScanner.renderArgs(
			"{\"args\":{},\"region\":\"\\u0001\"}", interactive: true
		) == "{\"region\":\"\\u0001\"}")

		// no injection without a string region or with non-object args
		#expect(IslandEnvelopeScanner.renderArgs(#"{"args":{"a":1}}"#, interactive: true) == #"{"a":1}"#)
		#expect(IslandEnvelopeScanner.renderArgs(#"{"args":{"a":1},"region":7}"#, interactive: true) == #"{"a":1}"#)
		#expect(IslandEnvelopeScanner.renderArgs(#"{"args":[1,2],"region":"r1"}"#, interactive: true) == "[1,2]")
		#expect(IslandEnvelopeScanner.renderArgs(#"{"args":"text","region":"r1"}"#, interactive: true) == "\"text\"")
	}

	// MARK: - the typed mount wrapper

	@Test("the typed mount wrapper reads frame and the number-only width rule")
	func typedMount() {
		let ok = IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":774}"#)
		#expect(ok?.frame == "WUI1abc")
		#expect(ok?.width == 774)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc"}"#)?.width == nil)
		// the typed door accepts a number only, never a quoted number
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":"774"}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":0}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":-5}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":1000000}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":999999}"#)?.width == 999999)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":774.9}"#)?.width == 774)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":1e2}"#)?.width == 100)
		// an absurd width is no measurement, never a trap
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":1e300}"#)?.width == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"WUI1abc","width":1e300}"#)?.frame == "WUI1abc")
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"a\/b\u0031"}"#)?.frame == "a/b1")

		#expect(IslandEnvelopeScanner.typedMount(#"{"width":774}"#) == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":5}"#) == nil)
		#expect(IslandEnvelopeScanner.typedMount("nope") == nil)
		#expect(IslandEnvelopeScanner.typedMount(#"{"frame":"x"} trailing"#) == nil)
	}

	// MARK: - malformed documents

	@Test("malformed documents are refused everywhere JSONValue.parse refuses them")
	func malformedParity() {
		let docs = [
			"",
			"   ",
			"nope",
			"{",
			"}",
			#"{"a":}"#,
			#"{"a":1,}"#,
			#"{"a" 1}"#,
			#"{"a":1 "b":2}"#,
			#"{"input":tru}"#,
			#"{"input":"unterminated}"#,
			#"{"input":"a\qb"}"#,
			#"{"input":"a\u00g0b"}"#,
			#"{"input":"a\u00"}"#,
			#"{"input":"a\ud83d"}"#,
			#"{"input":"a\ude00"}"#,
			#"{"input":"a\ud83d\u0041"}"#,
			"{\"input\":\"a\u{01}b\"}",
			"{\"input\":\"a\u{1F}b\"}",
			#"{"input":"a"} trailing"#,
			#"{"input":"a"}   x"#,
			#"{"input":"a"}{}"#,
			#"{"input":"a","width":1e}"#,
			#"{"input":"a","width":1.}"#,
			#"{"input":"a","width":1e999}"#,
			#"{"input":"a","width":-}"#,
			#"{"input":[1,]}"#,
			#"{"input":{"a":}}"#,
		]
		for doc in docs {
			#expect((try? JSONValue.parse(doc)) == nil, "corpus entry should be malformed: \(doc)")
			#expect(IslandEnvelopeScanner.stringMount(doc) == nil, "mount accepted malformed: \(doc)")
			#expect(IslandEnvelopeScanner.width(doc) == nil, "width accepted malformed: \(doc)")
			#expect(IslandEnvelopeScanner.region(doc) == "", "region accepted malformed: \(doc)")
			#expect(IslandEnvelopeScanner.dispatch(doc) == nil, "dispatch accepted malformed: \(doc)")
			#expect(IslandEnvelopeScanner.typedMount(doc) == nil, "typed mount accepted malformed: \(doc)")
			#expect(IslandEnvelopeScanner.renderArgs(doc, interactive: true) == doc, "render args did not fall back: \(doc)")
			#expect(IslandEnvelopeScanner.renderArgs(doc, interactive: false) == doc, "render args did not fall back: \(doc)")
		}
	}

	@Test("valid json that is not an object is refused by every object door")
	func nonObjectDocuments() {
		for doc in ["[]", #""x""#, "null", "5", "true", "[{}]"] {
			#expect((try? JSONValue.parse(doc)) != nil)
			#expect(IslandEnvelopeScanner.stringMount(doc) == nil, "mount accepted non-object: \(doc)")
			#expect(IslandEnvelopeScanner.width(doc) == nil, "width accepted non-object: \(doc)")
			#expect(IslandEnvelopeScanner.region(doc) == "", "region accepted non-object: \(doc)")
			#expect(IslandEnvelopeScanner.dispatch(doc) == nil, "dispatch accepted non-object: \(doc)")
			#expect(IslandEnvelopeScanner.typedMount(doc) == nil, "typed mount accepted non-object: \(doc)")
			#expect(IslandEnvelopeScanner.renderArgs(doc, interactive: true) == doc, "render args did not fall back: \(doc)")
		}
		let empty = IslandEnvelopeScanner.stringMount("{}")
		#expect(empty == IslandEnvelopeScanner.Mount(input: "", width: nil, region: ""))
	}

	@Test("nesting is bounded at JSONParser's 128 container depth")
	func nestingBound() {
		let okDoc = "{\"a\":" + String(repeating: "[", count: 127) + String(repeating: "]", count: 127) + "}"
		let tooDeep = "{\"a\":" + String(repeating: "[", count: 128) + String(repeating: "]", count: 128) + "}"
		#expect((try? JSONValue.parse(okDoc)) != nil)
		#expect(IslandEnvelopeScanner.stringMount(okDoc) != nil)
		#expect((try? JSONValue.parse(tooDeep)) == nil)
		#expect(IslandEnvelopeScanner.stringMount(tooDeep) == nil)
	}

	// MARK: - parity with the parsed-dictionary doors

	@Test("valid mount and dispatch documents decode as the parsed dictionary did")
	func validParity() {
		let mountDocs = [
			"{}",
			"  {  }  ",
			#"{"input":"hello"}"#,
			#"{"input":"3","width":774,"region":"r1"}"#,
			#"{"region":"r","width":"774","input":"x"}"#,
			#"{"width":774.9}"#,
			#"{"width":-5}"#,
			#"{"width":null,"input":"x"}"#,
			#"{"width":true}"#,
			#"{"width":"12abc"}"#,
			#"{"input":5,"region":7,"width":[1]}"#,
			#"{"input":"first","input":"second"}"#,
			#"{"width":1,"width":"42"}"#,
			#"{"input":"a\nb","region":"r\"\n"}"#,
			#"{"input":"\u0041\ud83d\ude00"}"#,
			#"{"a":[1,2,{"b":"}"}],"input":"nested ok","width":320}"#,
			#"{"input":"a"}   "#,
		]
		for doc in mountDocs {
			let old = Self.parsedMount(doc)
			let new = IslandEnvelopeScanner.stringMount(doc)
			#expect((old != nil) == (new != nil), "mount presence differs for \(doc)")
			if let old, let new {
				#expect(old.input == new.input, "input differs for \(doc)")
				#expect(old.width == new.width, "width differs for \(doc)")
				#expect(old.region == new.region, "region differs for \(doc)")
			}
			#expect(IslandEnvelopeScanner.width(doc) == old?.width, "width door differs for \(doc)")
			#expect(IslandEnvelopeScanner.region(doc) == (old?.region ?? ""), "region door differs for \(doc)")
		}

		let dispatchDocs = [
			#"{"action":"counter~inc"}"#,
			#"{"region":"r1","action":"counter~add~5","value":"text"}"#,
			#"{"action":"a","region":7}"#,
			#"{"action":"a","value":""}"#,
			#"{"action":"a","value":null}"#,
			#"{"action":"a","value":3}"#,
			#"{"action":"first","action":"second"}"#,
			#"{"action":"a","value":3,"value":"x"}"#,
			#"{"action":"a","value":"x","value":3}"#,
			#"{"action":""}"#,
			#"{"action":5}"#,
			#"{"action":"a"} trailing"#,
			#"{"action":"a"}  "#,
			#"{"\u0061ction":"a"}"#,
			#"{"action":"a","value":"x\"y\nz\ud83d\ude00"}"#,
			"[]",
			"{}",
		]
		for doc in dispatchDocs {
			let old = Self.parsedDispatch(doc)
			let new = IslandEnvelopeScanner.dispatch(doc)
			#expect((old != nil) == (new != nil), "dispatch presence differs for \(doc)")
			if let old, let new {
				#expect(old.region == new.region, "dispatch region differs for \(doc)")
				#expect(old.action == new.action, "dispatch action differs for \(doc)")
				#expect(old.value == new.value, "dispatch value differs for \(doc)")
			}
		}
	}

	@Test("render args keeps the parsed envelope's semantics on every shape")
	func renderArgsParity() {
		let cases = [
			#"{"name":"n","args":{"a":1}}"#,
			#"{"name":"n","args":{"a":1},"region":"r1"}"#,
			#"{"name":"n","args":"text"}"#,
			#"{"name":"n","args":5,"region":"r1"}"#,
			#"{"name":"n","args":[1,2],"region":"r1"}"#,
			#"{"name":"n","args":null}"#,
			#"{"name":"n"}"#,
			"{}",
			#"{"name":"n","args":{"region":"old","a":1},"region":"new"}"#,
			#"{"name":"n","args":{"a":1},"region":7}"#,
			#"{"args":{"a":1},"region":"r\"\n\u0041"}"#,
			#"{"args":{"a":{"b":[1,{"c":"}"}]}},"region":"r1"}"#,
			"not json",
			"[1,2]",
			"{} trailing",
		]
		for doc in cases {
			for interactive in [false, true] {
				let old = Self.parsedRenderArgs(doc, interactive: interactive)
				let new = IslandEnvelopeScanner.renderArgs(doc, interactive: interactive)
				#expect(Self.sameJSON(old, new),
					"render args semantics differ for \(doc) interactive=\(interactive): old=\(old) new=\(new)")
			}
		}
	}

	// MARK: - the parsed-dictionary reference doors

	private static func parsedMount(_ doc: String) -> (input: String, width: Int?, region: String)? {
		guard let root = try? JSONValue.parse(doc), case .object(let dict) = root else { return nil }
		var input = ""
		if case .string(let value)? = dict["input"] { input = value }
		var width: Int?
		if case .number(let number)? = dict["width"] {
			// the corpus keeps widths representable; absurd ones are covered above
			if number.isFinite, number >= -9_223_372_036_854_775_808.0, number < 9_223_372_036_854_775_808.0 {
				width = Int(number)
			}
		} else if case .string(let text)? = dict["width"] {
			width = Int(text)
		}
		var region = ""
		if case .string(let id)? = dict["region"] { region = id }
		return (input, width, region)
	}

	private static func parsedDispatch(_ doc: String) -> (region: String, action: String, value: String?)? {
		guard let root = try? JSONValue.parse(doc),
		      case .object(let object) = root,
		      case .string(let action)? = object["action"],
		      !action.isEmpty else { return nil }
		var region = ""
		if case .string(let id)? = object["region"] { region = id }
		var value: String?
		if let raw = object["value"] {
			guard case .string(let text) = raw else { return nil }
			value = text
		}
		return (region, action, value)
	}

	private static func parsedRenderArgs(_ doc: String, interactive: Bool) -> String {
		guard let root = try? JSONValue.parse(doc),
		      case .object(let dict) = root,
		      let argsValue = dict["args"] else { return doc }
		if interactive, case .object(var args) = argsValue,
		   case .string(let region)? = dict["region"] {
			args["region"] = .string(region)
			return JSONValue.object(args).serialize()
		}
		return argsValue.serialize()
	}

	private static func sameJSON(_ lhs: String, _ rhs: String) -> Bool {
		(try? JSONValue.parse(lhs)) == (try? JSONValue.parse(rhs))
	}
}
