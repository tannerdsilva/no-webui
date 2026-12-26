import Testing
import WebUIWire

// pins for the embedded C2-C byte-level attribute path: the embedded
// `writeOpenTag` / `settlePendingAttributes` / `renderRaw` / `openElement`
// paths scan attribute text and opening tags byte-wise and append with
// `appendSerializedAttr` instead of calling the host-only
// `parseAttributeString` / `parseOpeningTag` / `serializeAttr` helpers. these
// tests run on host and assert the byte scanner and `appendSerializedAttr`
// produce the same model and bytes as the host parser/serializer.
struct EmbeddedAttributeScannerTests {

	private static let attributeSamples: [String] = [
		"",
		" ",
		"class=\"a b\"",
		"class=\"a\" class=\"b\"",
		"style=\"margin: 0\" style=\"padding: 1px\"",
		"id=\"x\" disabled required",
		"data-x=\"1\" data-x=\"2\"",
		"a='single' b=\"double\"",
		"a=unquoted b",
		"a= b=\"\"",
		"title=\"a > b\" data-y='c \" d'",
		"data-quote=\"&quot;\"",
		"key=\"\"",
		"a=\"x\" a=\"y\" style=\"color: red\" style=\"color: blue\"",
		"  leading=\"1\"   trailing=\"2\"  ",
		"a=\"1\"\u{00A0}b=\"2\"",
		"x\u{00A0}y=z",
	]

	private static let incomingSamples: [String] = [
		"class=\"c\"",
		"class=\"c\" style=\"padding: 2px\"",
		"id=\"y\" data-x=\"3\"",
		"style=\"margin: 0\"",
		"a=\"1\" b=\"2\"",
	]

	@Test("the byte scanner yields the host parser's attributes")
	func scannerMatchesParseAttributeString() {
		for sample in Self.attributeSamples {
			let scanned = scanAttributeBytes(sample)
			let parsed = parseAttributeString(sample)
			#expect(scanned.count == parsed.count, "count mismatch for \(sample)")
			#expect(
				scanned.map(serializeAttr).joined() == parsed.map(serializeAttr).joined(),
				"byte mismatch for \(sample)"
			)
		}
	}

	@Test("the byte scanner folds through mergeAttributes with the host bytes")
	func scannerMergeMatchesHostMerge() {
		for base in Self.attributeSamples {
			for incoming in Self.incomingSamples {
				let scanned = mergeAttributes(
					base: scanAttributeBytes(base),
					incoming: scanAttributeBytes(incoming)
				)
				let parsed = mergeAttributes(
					base: parseAttributeString(base),
					incoming: parseAttributeString(incoming)
				)
				#expect(
					scanned.map(serializeAttr).joined() == parsed.map(serializeAttr).joined(),
					"merge mismatch for \(base) + \(incoming)"
				)
			}
		}
	}

	@Test("the opening-tag byte scanner yields the host parse")
	func openingTagScannerMatchesParseOpeningTag() {
		let tags = [
			"<div",
			"<div class=\"a\" class=\"b\"",
			"<div class=\"a\" id=x",
			"<div class=\"a\" id=x/",
			"<div title=\"a>b\" data-y='c \" d'",
			"<custom-element data-x=\"1\" disabled",
			"<svg:path fill='red'",
			"hi<div class=\"a\"",
			"<div foo=>",
			"<div foo= >",
			"<div =\"stray\" id=\"x\"",
			"<div class=\"unterminated",
			"<div\u{00A0}class=\"a\"",
			"<caf\u{00E9} data-x=\"1\"",
		]
		for tag in tags {
			let host = parseOpeningTag(tag)
			let scanned = scanOpeningTagBytes(Array(tag.utf8))
			#expect((host == nil) == (scanned == nil), "nil mismatch for \(tag)")
			guard let host, let scanned else { continue }
			#expect(
				String(decoding: scanned.name, as: UTF8.self) == host.name,
				"name mismatch for \(tag)"
			)
			#expect(
				scanned.attrs.map(serializeAttr).joined() == host.attrs.map(serializeAttr).joined(),
				"attrs mismatch for \(tag)"
			)
		}
		#expect(scanOpeningTagBytes(Array("".utf8)) == nil)
		#expect(scanOpeningTagBytes(Array("<".utf8)) == nil)
		#expect(scanOpeningTagBytes(Array("<>".utf8)) == nil)
		#expect(scanOpeningTagBytes(Array("< div".utf8)) == nil)
	}

	@Test("appendSerializedAttr writes serializeAttr's bytes for every quote shape")
	func appendSerializedAttrMatchesSerializeAttr() {
		let cases: [(key: String, value: String, hadValue: Bool, quote: Character?)] = [
			("disabled", "", false, nil),
			("class", "a b", true, "\""),
			("class", "a b", true, "'"),
			("title", "say \"hi\"", true, "\""),
			("title", "say \"hi\"", true, "'"),
			("title", "it's", true, "\""),
			("title", "it's", true, "'"),
			("title", "both \" and '", true, "\""),
			("title", "both \" and '", true, "'"),
			("data-x", "a&b<c>", true, "\""),
		]
		for item in cases {
			let attribute = ParsedAttr(
				key: item.key,
				keyLower: item.key.lowercased(),
				value: item.value,
				hadValue: item.hadValue,
				sourceQuote: item.quote
			)
			var bytes: [UInt8] = []
			appendSerializedAttr(attribute, into: &bytes)
			#expect(
				String(decoding: bytes, as: UTF8.self) == serializeAttr(attribute),
				"byte mismatch for \(item.key)=\(item.value)"
			)
		}
		for sample in Self.attributeSamples {
			for attribute in parseAttributeString(sample) {
				var bytes: [UInt8] = []
				appendSerializedAttr(attribute, into: &bytes)
				#expect(String(decoding: bytes, as: UTF8.self) == serializeAttr(attribute))
			}
		}
	}

	@Test("the wire pair builds the same bytes as its attribute text")
	func wirePairsMatchAttributeText() {
		let single = Wire(ComponentID(seed: "row-7"))
		#expect(ElementAttribute.wire(single).parsed().map(serializeAttr).joined() == single.attributeText)
		let multi = Wire(ComponentID(seed: "row-8"), on: [.click, .change, .input])
		#expect(ElementAttribute.wire(multi).parsed().map(serializeAttr).joined() == multi.attributeText)
	}

	@Test("the embedded inlineStyle doors emit a style attribute the host style case also spells")
	func inlineStyleEmitsStyleAttribute() {
		let single = ElementAttribute.inlineStyle(.padding, .px(4))
		#expect(single.plainPair()?.key == "style")
		#expect(single.plainPair()?.value == "padding: 4px;")
		#expect(single.parsed().map(serializeAttr).joined() == #" style="padding: 4px;""#)

		let pair = ElementAttribute.inlineStyle([(.padding, .px(4)), (.width, .percent(50))])
		#expect(pair.plainPair()?.value == "padding: 4px; width: 50%;")
		#expect(pair.parsed().map(serializeAttr).joined() == #" style="padding: 4px; width: 50%;""#)

		// an empty pair list is still a well-formed empty style attribute.
		#expect(ElementAttribute.inlineStyle([]).plainPair()?.value == "")

		// a hostile length value escapes at the one render door.
		let hostile = ElementAttribute.inlineStyle(.width, .custom(#"1px" onclick="x"#))
		#expect(hostile.parsed().map(serializeAttr).joined() == #" style="width: 1px&quot; onclick=&quot;x;""#)

		#if !hasFeature(Embedded)
		// identical bytes to the host `.style` case for a typed property and a
		// length's cssText, so switching doors moves nothing on the wire.
		#expect(
			single.parsed().map(serializeAttr).joined()
				== ElementAttribute.style(.padding, CSSLength.px(4).cssText).parsed().map(serializeAttr).joined()
		)
		#endif
	}
}
