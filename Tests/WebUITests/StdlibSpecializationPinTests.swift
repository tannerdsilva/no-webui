@testable import WebUIWire
import Testing

// pins for the C2-E stdlib-specialization conversions on the island-reachable
// wire paths: the embedded merge scan against the host large-bag index path,
// the class-list membership scan, the byte-table url scheme check, the event
// dedupe scan, and the host region digest the embedded build leaves empty.

/// one attribute in the shape a parsed bag carries.
private func attr(_ key: String, _ value: String, hadValue: Bool = true) -> ParsedAttr {
	ParsedAttr(
		key: key,
		keyLower: key.lowercased(),
		value: value,
		hadValue: hadValue,
		sourceQuote: hadValue ? "\"" : nil
	)
}

/// the serialized text of a merged bag (each attribute leads with a space).
private func serialized(_ attributes: [ParsedAttr]) -> String {
	attributes.map(serializeAttr).joined()
}

struct StdlibSpecializationPinTests {

	@Test("the scan merge matches the large-bag index path past eight attributes")
	func scanMergeMatchesLargeIndexPath() {
		let base = [
			attr("k0", "0"), attr("k1", "1"), attr("class", "a b"),
			attr("style", "color: red"), attr("data-x", "1"),
			attr("k2", "2"), attr("k3", "3"), attr("k4", "4"),
			attr("k5", "5"), attr("k6", "6"), attr("k7", "7"),
			attr("class", "b c"), attr("style", "margin: 0"), attr("data-x", "2"),
		]
		let incoming = [
			attr("k1", "new1"), attr("class", "c"), attr("style", "padding: 1px"),
			attr("data-x", "3"), attr("k8", "8"), attr("k9", "9"),
		]
		let indexed = mergeAttributes(base: base, incoming: incoming)
		let scanned = mergeSmallBag(base: base, incoming: incoming)
		#expect(indexed.count == scanned.count)
		#expect(serialized(indexed) == serialized(scanned))
		#expect(serialized(scanned) == " k0=\"0\" k1=\"new1\" class=\"a b c\" style=\"color: red; margin: 0; padding: 1px\" data-x=\"3\" k2=\"2\" k3=\"3\" k4=\"4\" k5=\"5\" k6=\"6\" k7=\"7\" k8=\"8\" k9=\"9\"")
	}

	@Test("the scan merge matches the index path when the incoming bag is the large one")
	func incomingLargeBagParity() {
		let base = [attr("class", "x"), attr("id", "a")]
		let incoming = [
			attr("id", "b"), attr("class", "x y"),
			attr("k0", "0"), attr("k1", "1"), attr("k2", "2"), attr("k3", "3"),
			attr("k4", "4"), attr("k5", "5"), attr("k6", "6"), attr("k7", "7"),
		]
		let indexed = mergeAttributes(base: base, incoming: incoming)
		let scanned = mergeSmallBag(base: base, incoming: incoming)
		#expect(serialized(indexed) == serialized(scanned))
		#expect(serialized(scanned) == " class=\"x y\" id=\"b\" k0=\"0\" k1=\"1\" k2=\"2\" k3=\"3\" k4=\"4\" k5=\"5\" k6=\"6\" k7=\"7\"")
	}

	@Test("the scan merge keeps duplicate-incoming and boolean rules identical")
	func duplicateIncomingAndBooleanRules() {
		let base = [
			attr("k0", "0"), attr("k1", "1"), attr("k2", "2"), attr("k3", "3"),
			attr("k4", "4"), attr("k5", "5"), attr("k6", "6"), attr("k7", "7"),
			attr("k8", "8"), attr("style", "color: red"), attr("disabled", "", hadValue: false),
		]
		let incoming = [
			attr("style", ""), attr("disabled", "yes"), attr("k9", "9"),
			attr("k9", "ten"), attr("class", "one"), attr("class", "two three"),
		]
		let indexed = mergeAttributes(base: base, incoming: incoming)
		let scanned = mergeSmallBag(base: base, incoming: incoming)
		#expect(serialized(indexed) == serialized(scanned))
		#expect(serialized(scanned) == " k0=\"0\" k1=\"1\" k2=\"2\" k3=\"3\" k4=\"4\" k5=\"5\" k6=\"6\" k7=\"7\" k8=\"8\" style=\"color: red\" disabled=\"yes\" k9=\"ten\" class=\"one two three\"")
	}

	@Test("appendClassList keeps first-seen class order without a set")
	func appendClassListOrder() {
		#expect(appendClassList(existing: "button button--ghost", incoming: "button--ghost button--sm") == "button button--ghost button--sm")
		#expect(appendClassList(existing: "", incoming: "x x y") == "x y")
		#expect(appendClassList(existing: "a b a", incoming: "b c c d a") == "a b a c d")
		#expect(appendClassList(existing: "a", incoming: "") == "a")
	}

	@Test("sanitizeURL rejects the unsafe schemes through the byte table")
	func sanitizeURLByteTable() {
		#expect(sanitizeURL("javascript:alert(1)") == nil)
		#expect(sanitizeURL("JaVaScRiPt:alert(1)") == nil)
		#expect(sanitizeURL(" javascript:alert(1)") == nil)
		#expect(sanitizeURL("java\tscript:alert(1)") == nil)
		#expect(sanitizeURL("data:text/html,x") == nil)
		#expect(sanitizeURL("vbscript:msgbox(1)") == nil)
		#expect(sanitizeURL("https://example.com/a?q=1") == "https://example.com/a?q=1")
		#expect(sanitizeURL("mailto:a@b.c") == "mailto:a@b.c")
		#expect(sanitizeURL("/relative/path") == "/relative/path")
		#expect(sanitizeURL("java script:alert(1)") == "java script:alert(1)")
		#expect(sanitizeURL("javascript") == "javascript")
	}

	@Test("dedupedEvents keeps the first occurrence in order")
	func dedupedEventsOrder() {
		#expect(dedupedEvents([.click, .input, .click, .change, .input]) == [.click, .input, .change])
		#expect(dedupedEvents([]) == [])
		#expect(dedupedEvents([.keydown]) == [.keydown])
	}

	@Test("the host buffer still records regions and leaves the bytes alone")
	func hostRegionDigest() {
		var buffer = HTMLBuffer()
		let region = RegionID(seed: "body")
		let mark = buffer.beginRegion(region)
		buffer.append("<div>hi</div>")
		buffer.endRegion(region, from: mark)
		let digest = buffer.renderDigest
		#expect(digest.regions.count == 1)
		#expect(digest.regions[region] != nil)
		#expect(buffer.finish() == "<div>hi</div>")

		var plain = HTMLBuffer()
		plain.append("<div>hi</div>")
		#expect(plain.renderDigest.regions.isEmpty)
		#expect(plain.finish() == buffer.finish())
	}
}
