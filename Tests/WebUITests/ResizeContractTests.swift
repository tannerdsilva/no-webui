import Foundation
import Testing
import WebUI
import WebUICore
import WebUIDesignSystem

// MARK: - the resizable-island contract (rev 3, one protocol)
//
// `Island.resizes` is the width-aware flag: the protocol is one, the door is
// the flag, and `body(_:width:)` always receives the measured width. these
// tests pin the region markup, the server-side `width == nil` fact, and the
// byte-identity of the mount view after the shared-emitter refactor.

/// a resizable conformer that renders the width it was given, so the test
/// reads the contract off the output rather than off shared mutable state.
struct RecordingWidthIsland: Island {
	static let name = "width-probe-test"
	static var resizes: Bool { true }
	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<span data-width=\"\(width.map(String.init) ?? "nil")\">\(htmlEscape(input))</span>")).viewNode
	}
}

/// a base conformer for the byte-identity pin.
struct GoldIsland: Island {
	static let name = "gold"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<b>\(htmlEscape(input))</b>")).viewNode
	}
}

@Suite("resizable islands")
struct ResizeContractTests {

	@Test("a resizable island emits the resize flag and the mount attributes")
	func resizableRegionAttributes() {
		let html = IslandView(RecordingWidthIsland.self, input: "seed").markup.html
		#expect(html.hasPrefix("<div "))
		#expect(html.contains("data-webui-island=\"width-probe-test\""))
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(html.hasSuffix("</div>"))
	}

	@Test("the server render passes width nil — the width is a client fact")
	func serverRenderHasNoWidth() {
		let html = IslandView(RecordingWidthIsland.self, input: "seed").markup.html
		#expect(html.contains("data-width=\"nil\""))
	}

	@Test("the region carries the engine's args envelope with the input under 'input'")
	func resizableRegionArgsEnvelope() throws {
		let html = IslandView(RecordingWidthIsland.self, input: "hello world").markup.html
		let decoded = try #require(IslandTests.decodedArgs(from: html))
		let object = try #require(
			try JSONSerialization.jsonObject(with: Data(decoded.utf8)) as? [String: String]
		)
		#expect(object == ["input": "hello world"])
	}

	@Test("IslandView output is byte-identical to the pre-sibling markup")
	func baseRegionByteIdentity() {
		// the emitter refactor must not move a byte of the frozen view's
		// output: this expectation is the old construction, written out.
		let input = "say \"hi\" & <bye>"
		let argsJSON = "{\"input\":" + goldenJSONString(input) + "}"
		let expected = "<div data-webui-island=\"gold\" data-webui-args='\(htmlEscape(argsJSON))'><b>\(htmlEscape(input))</b></div>"
		let actual = IslandView(GoldIsland.self, input: input).markup.html
		#expect(actual == expected)
	}

	@Test("one protocol covers a resizable island and a static one")
	func resizesIsTheOneDoor() {
		func takesAnIsland<I: Island>(_ type: I.Type) -> (name: String, resizes: Bool) {
			(I.name, I.resizes)
		}
		let probe = takesAnIsland(RecordingWidthIsland.self)
		#expect(probe.name == "width-probe-test")
		#expect(probe.resizes)
		let gold = takesAnIsland(GoldIsland.self)
		#expect(gold.name == "gold")
		#expect(!gold.resizes)
	}
}

// the pre-refactor json-string encoder, reproduced for the golden pin.
private func goldenJSONString(_ string: String) -> String {
	var result = "\""
	for scalar in string.unicodeScalars {
		switch scalar {
		case "\\": result += "\\\\"
		case "\"": result += "\\\""
		case "\n": result += "\\n"
		case "\r": result += "\\r"
		case "\t": result += "\\t"
		case "\0": result += "\\u0000"
		default:
			if scalar.value < 0x20 {
				result += "\\u" + String(format: "%04x", scalar.value)
			} else {
				result.unicodeScalars.append(scalar)
			}
		}
	}
	result += "\""
	return result
}