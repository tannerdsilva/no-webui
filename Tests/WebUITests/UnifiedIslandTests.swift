import Foundation
import Testing
import WebUI
import WebUICore
import WebUIIslandWire
import WebUIIslandRuntime
import WebUIChartSpec

// the unified island surface (5.0, F9): one protocol returning a `ViewNode`,
// one mount view, one entry call. these tests pin the three things the slice
// promised — the string wire did not move, the typed wire is the versioned
// frame, and `IslandEntry.run` is callable with no `#if os(WASI)` in sight.

// MARK: - conformers

/// a static string island: the 4.x shape, one protocol later.
struct UnifiedTextIsland: Island {
	static let name = "unified-text"
	static func body(_ input: String, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<span>text:\(htmlEscape(input))</span>")).viewNode
	}
}

/// a resizable string island: `resizes` is the one width-aware door.
struct UnifiedResizableIsland: Island {
	static let name = "unified-resizable"
	static var resizes: Bool { true }
	static func body(_ input: String, width: Int?) -> ViewNode {
		let measured = width.map(String.init) ?? "nil"
		return Raw(UnsafeMarkup.trusted("<i data-width=\"\(measured)\">\(htmlEscape(input))</i>")).viewNode
	}
}

/// a static typed island: the input rides a versioned binary frame.
struct UnifiedTypedIsland: Island {
	static let name = "unified-typed"
	static func body(_ input: ChartSpec, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted(ChartSpecIsland.render(input, width: nil))).viewNode
	}
}

/// a resizable typed island: frame plus the engine's width.
struct UnifiedTypedResizableIsland: Island {
	static let name = "unified-typed-resizable"
	static var resizes: Bool { true }
	static func body(_ input: ChartSpec, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted(ChartSpecIsland.render(input, width: width))).viewNode
	}
}

// MARK: - the mount view

@Suite("unified island")
struct UnifiedIslandTests {
	private let spec = ChartSpec(title: "series", values: [3, 5])

	@Test("a static string island emits the 4.x json envelope, byte for byte")
	func staticStringMarkup() {
		let html = IslandView(UnifiedTextIsland.self, input: "world").markup.html
		let expected = "<div data-webui-island=\"unified-text\""
			+ " data-webui-args='{&quot;input&quot;:&quot;world&quot;}'"
			+ "><span>text:world</span></div>"
		#expect(html == expected)
	}

	@Test("a resizable string island adds the watch flag and renders width nil")
	func resizableStringMarkup() {
		let html = IslandView(UnifiedResizableIsland.self, input: "seed").markup.html
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(html.contains("data-webui-island=\"unified-resizable\""))
		// the server has no layout: the first paint is the nil-width render
		#expect(html.contains("<i data-width=\"nil\">seed</i>"))
	}

	@Test("a static string island never carries the watch flag")
	func staticStringHasNoWatchFlag() {
		let html = IslandView(UnifiedTextIsland.self, input: "x").markup.html
		#expect(!html.contains("data-webui-island-resize"))
	}

	@Test("a typed island carries the versioned frame and decodes back to the input")
	func typedMarkup() throws {
		let html = IslandView(UnifiedTypedIsland.self, input: spec).markup.html
		#expect(html.contains("data-webui-island=\"unified-typed\""))
		#expect(html.contains("data-webui-args='{&quot;frame&quot;:&quot;"))
		#expect(!html.contains("data-webui-island-resize"))
		// the fallback is the nil-width render, the same swift the artifact runs
		#expect(html.contains("data-chart-width=\"320\""))

		let armored = try #require(IslandTests.rawArgs(from: html)).replacingOccurrences(of: "&quot;", with: "\"")
		let object = try #require(try JSONSerialization.jsonObject(with: Data(armored.utf8)) as? [String: String])
		let frame = try #require(object["frame"])
		let decoded: ChartSpec? = IslandEnvelope.decode(frame)
		#expect(decoded == spec)
	}

	@Test("a resizable typed island carries both the frame and the watch flag")
	func typedResizableMarkup() {
		let html = IslandView(UnifiedTypedResizableIsland.self, input: spec).markup.html
		#expect(html.contains("data-webui-island=\"unified-typed-resizable\""))
		#expect(html.contains("data-webui-island-resize=\"true\""))
		#expect(html.contains("data-chart-width=\"320\""))
	}

	@Test("the initializer picks the wire from Input at compile time")
	func initializerSelection() throws {
		// `Input == String` keeps the engine's json object …
		let stringHTML = IslandView(UnifiedTextIsland.self, input: "a").markup.html
		let stringArgs = try #require(IslandTests.decodedArgs(from: stringHTML))
		let object = try #require(try JSONSerialization.jsonObject(with: Data(stringArgs.utf8)) as? [String: String])
		#expect(object == ["input": "a"])

		// … and a typed Input emits the frame envelope instead
		let typedHTML = IslandView(UnifiedTypedIsland.self, input: spec).markup.html
		let typedArgs = try #require(IslandTests.decodedArgs(from: typedHTML))
		#expect(typedArgs.hasPrefix("{\"frame\":\""))
	}

	// MARK: - the one-line entry

	@Test("IslandEntry.run is one unconditional call for all four combinations")
	func entryRunIsUnconditional() {
		// the call sites below carry no `#if os(WASI)`: the host build must
		// compile every shape to a no-op, which is exactly what a product's
		// `main` needs.
		IslandEntry.run(UnifiedTextIsland.self)
		IslandEntry.run(UnifiedResizableIsland.self)
		IslandEntry.run(UnifiedTypedIsland.self)
		IslandEntry.run(UnifiedTypedResizableIsland.self)
		// the mount view is unchanged by the entry call
		#expect(IslandView(UnifiedTextIsland.self, input: "a").markup.html.contains("unified-text"))
	}

	// MARK: - the String payload witness

	@Test("String crosses the frame wire as a u16 byte count plus utf-8")
	func stringPayloadRoundTrip() throws {
		let text = "hello, island — ✓"
		var count = 0
		text.islandEncode(count: &count)
		#expect(count == 2 + text.utf8.count)

		var bytes = [UInt8](repeating: 0, count: count)
		bytes.withUnsafeMutableBytes { raw in
			_ = text.islandEncode(UnsafeMutableRawPointer.self, destination: raw.baseAddress!)
		}
		// big-endian u16 length, then the bytes
		#expect(bytes[0] == UInt8(truncatingIfNeeded: text.utf8.count >> 8))
		#expect(bytes[1] == UInt8(truncatingIfNeeded: text.utf8.count))

		let decoded = bytes.withUnsafeBytes { raw in
			String(islandDecode: UnsafeRawBufferPointer(start: raw.baseAddress, count: raw.count))
		}
		#expect(decoded == text)
	}

	@Test("a truncated or over-long string payload is rejected, never partially read")
	func stringPayloadRejectsMismatch() {
		var bytes = [UInt8](repeating: 0, count: 2)
		// a length that claims more bytes than are present
		bytes[1] = 4
		let decoded = bytes.withUnsafeBytes { raw in
			String(islandDecode: UnsafeRawBufferPointer(start: raw.baseAddress, count: raw.count))
		}
		#expect(decoded == nil)
	}
}
