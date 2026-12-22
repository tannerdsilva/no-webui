import Testing
import WebUIWire

// `Tag` and `HTMLEvent` look their closed vocabularies up through static byte
// tables (`wireTableContains` / `wireUTF8Equals`) instead of `Set<String>` and
// `String ==`. these pins hold the tables to the public vocabularies they
// spell, and the byte loop to the string semantics it replaced.

/// split a `0x00`-delimited table into its entries.
private func tableEntries(_ table: StaticString) -> [String] {
	var entries: [String] = []
	table.withUTF8Buffer { buffer in
		var start = 0
		for index in 0..<buffer.count where buffer[index] == 0 {
			entries.append(String(decoding: buffer[start..<index], as: UTF8.self))
			start = index + 1
		}
		entries.append(String(decoding: buffer[start..<buffer.count], as: UTF8.self))
	}
	return entries
}

/// the scalar rule `Tag.isCustomElementName` is required to agree with, kept
/// here as the reference the byte loop is measured against.
private func scalarCustomElementRule(_ name: String) -> Bool {
	guard name.contains("-") else { return false }
	let scalars = Array(name.unicodeScalars)
	guard let first = scalars.first, first >= "a", first <= "z" else { return false }
	for s in scalars {
		let ok = (s >= "a" && s <= "z") || (s >= "0" && s <= "9")
			|| s == "-" || s == "." || s == "_"
		if !ok { return false }
	}
	guard let last = scalars.last, last != "-", last != ".", last != "_" else { return false }
	return true
}

@Suite("enum byte tables")
struct EnumTableTests {

	@Test("each tag table spells exactly the set it replaces")
	func tagTablesMirrorTheSets() {
		let content = tableEntries(Tag.contentTable)
		let voids = tableEntries(Tag.voidTable)

		#expect(content.count == Tag.contentElements.count)
		#expect(content.count == 97)
		#expect(voids.count == Tag.voidNames.count)
		#expect(voids.count == 9)
		#expect(Set(content) == Tag.contentElements)
		#expect(Set(voids) == Tag.voidNames)
		#expect(voids.allSatisfy { Tag.contentElements.contains($0) })
		#expect(!content.contains(""))
		#expect(!voids.contains(""))
		// one spelling per entry: a repeated name would shrink the set.
		#expect(Set(content).count == content.count)
		#expect(Set(voids).count == voids.count)
	}

	@Test("tag vocabulary lookup agrees with the set lookup")
	func tagLookupMatchesTheSetLookup() {
		// every real name, then near misses built from them: case flips,
		// prefixes, suffixes, whitespace, a combining mark and an empty name.
		var corpus = Array(Tag.contentElements)
		for name in Tag.contentElements {
			corpus.append(name.uppercased())
			corpus.append(name + "x")
			corpus.append("x" + name)
			corpus.append(name + " ")
			corpus.append(name + "\u{0301}")
			corpus.append(String(name.dropLast()))
		}
		corpus.append(contentsOf: ["", "div ", "DIV", "d\u{00ED}v", "h", "h7", "address2", "my-widget"])

		for name in corpus {
			#expect(
				wireTableContains(Tag.contentTable, name) == Tag.contentElements.contains(name),
				"contentTable lookup drifted from contentElements for '\(name)'"
			)
			#expect(
				wireTableContains(Tag.voidTable, name) == Tag.voidNames.contains(name),
				"voidTable lookup drifted from voidNames for '\(name)'"
			)
		}

		// `isValidElementName` is the content table plus the custom-element door,
		// and `isVoid` is the void table alone.
		for name in corpus where !Tag.isCustomElementName(name) {
			#expect(Tag.isValidElementName(name) == Tag.contentElements.contains(name))
		}
		for name in Tag.contentElements {
			#expect(Tag.isValidElementName(name))
			let tag = Tag(rawValue: name)
			#expect(tag.isVoid == Tag.voidNames.contains(name))
		}
		for name in Tag.voidNames {
			#expect(Tag(rawValue: name).isVoid)
		}
		#expect(Tag.div.isVoid == false)
		#expect(Tag.br.isVoid)
		#expect(Tag.custom("my-widget").isVoid == false)
	}

	@Test("custom element names follow the ascii scalar rule byte for byte")
	func customElementNamesMatchTheScalarRule() {
		var corpus = Array(Tag.contentElements)
		corpus.append(contentsOf: [
			"", "-", "a", "a-", "a.", "a_", "-a", "a-b", "a--b", "a-b-", "a-b_c.d",
			"my-widget", "x-1", "1-x", "A-b", "a-B", "a-b\u{00E9}", "\u{00E9}-a",
			"a-b c", "a-b\t", "a.b-c", "a_b-c", "x--", "--", "my-widget-2",
		])
		for name in Tag.contentElements {
			corpus.append(name + "-x")
			corpus.append("x-" + name)
		}
		for name in corpus {
			#expect(
				Tag.isCustomElementName(name) == scalarCustomElementRule(name),
				"isCustomElementName drifted from the scalar rule for '\(name)'"
			)
		}
		#expect(Tag.isCustomElementName("my-widget"))
		#expect(!Tag.isCustomElementName("my-widget-"))
		#expect(!Tag.isCustomElementName("My-widget"))
		#expect(!Tag.isCustomElementName("m\u{00FD}-widget"))
	}

	@Test("event reverse lookup round-trips and rejects non-ascii")
	func htmlEventReverseLookup() {
		for event in HTMLEvent.named {
			#expect(HTMLEvent(rawValue: event.rawValue) == event)
			#expect(wireUTF8Equals(event.rawValue, event.rawValue))
			#expect(HTMLEvent(rawValue: event.rawValue.uppercased()) == .custom(event.rawValue.uppercased()))
		}
		#expect(HTMLEvent.named.count == 46)
		#expect(HTMLEvent(rawValue: "futuristicgesture") == .custom("futuristicgesture"))
		#expect(HTMLEvent(rawValue: "click\u{0301}") == .custom("click\u{0301}"))
		#expect(HTMLEvent(rawValue: "cl\u{00ED}ck") == .custom("cl\u{00ED}ck"))
		#expect(HTMLEvent(rawValue: "") == .custom(""))
		#expect(HTMLEvent(stringLiteral: "submit") == .submit)

		// the byte compare itself: equal, differing, length mismatch, empty.
		#expect(wireUTF8Equals("click", "click"))
		#expect(wireUTF8Equals("", ""))
		#expect(!wireUTF8Equals("click", "clack"))
		#expect(!wireUTF8Equals("click", "clickk"))
		#expect(!wireUTF8Equals("", "c"))
		#expect(!wireUTF8Equals("click", "click\u{0301}"))
	}

	@Test("byte table loop edges: first, last, prefix, suffix, nul, empty")
	func byteTableLoopEdges() {
		#expect(wireTableContains(Tag.voidTable, "area"))
		#expect(wireTableContains(Tag.voidTable, "wbr"))
		#expect(!wireTableContains(Tag.voidTable, "ar"))
		#expect(!wireTableContains(Tag.voidTable, "areaa"))
		#expect(!wireTableContains(Tag.voidTable, "area\0"))
		#expect(!wireTableContains(Tag.voidTable, ""))
		#expect(!wireTableContains(Tag.voidTable, "ar\u{0301}a"))

		#expect(wireTableContains(Tag.contentTable, "address"))
		#expect(wireTableContains(Tag.contentTable, "h6"))
		#expect(!wireTableContains(Tag.contentTable, "addressx"))
		#expect(!wireTableContains(Tag.contentTable, "h"))
		#expect(!wireTableContains(Tag.contentTable, "d\u{00ED}v"))
		#expect(!wireTableContains(Tag.contentTable, "DIV"))
		#expect(!wireTableContains(Tag.contentTable, "div\0"))
		#expect(!wireTableContains(Tag.contentTable, ""))

		// the enum vocabularies' own round-trips stay total and nil-rejecting.
		for attribute in PresenceAttribute.allCases {
			#expect(PresenceAttribute(rawValue: attribute.rawValue) == attribute)
		}
		#expect(PresenceAttribute(rawValue: "nope") == nil)
		#expect(PresenceAttribute(rawValue: "hidden\u{200B}") == nil)
		#expect(PresenceAttribute(rawValue: "Hidden") == nil)
		for role in AriaRole.allCases {
			#expect(AriaRole(rawValue: role.rawValue) == role)
			#expect(!role.rawValue.isEmpty)
		}
		#expect(AriaRole(rawValue: "nope") == nil)
		#expect(AriaRole(rawValue: "button\u{0301}") == nil)
		#expect(AriaRole(rawValue: "Button") == nil)
	}
}
