import Foundation
import Testing

// hard red reproducer for `raw-send-funnel`.
//
// mega plan invariant 1 (single event-frame funnel) requires `sendFrame` to be
// the only producer of an event frame and every send to go through the token
// stamping funnel. at `bb63333` two raw sends bypass it in
// `designer/assets/webui-engine.js`:
//
// - `debounceInput`'s flush (lines 905-918) builds `send({ type: 'event', ... })`
//   by hand, so a debounced input frame carries no `config.renderToken`.
// - the `popstate` handler (lines 3816-3823) calls
//   `wsClient.send({ type: 'navigate', url: route })` directly.
//
// the wave 2 slice splits the engine (`designer/assets/engine/core/*.js`) and
// routes `debounceInput` through `sendFrame` and `popstate` through
// `sendNavigate` -> `sendMessage`; these pins turn green there.

@Suite("HardeningRedR44Tests")
struct HardeningRedR44Tests {

	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	/// the core engine sources: the split `engine/core/*.js` once it exists,
	/// otherwise the flat `webui-engine.js`.
	private static func coreSources() throws -> [(name: String, source: String)] {
		let coreDirectory = packageRoot
			.appendingPathComponent("designer/assets/engine/core")
		if FileManager.default.fileExists(atPath: coreDirectory.path) {
			let files = try FileManager.default
				.contentsOfDirectory(at: coreDirectory, includingPropertiesForKeys: nil)
				.filter { $0.pathExtension == "js" }
				.sorted { $0.lastPathComponent < $1.lastPathComponent }
			if !files.isEmpty {
				return try files.map {
					(name: $0.lastPathComponent, source: try String(contentsOf: $0, encoding: .utf8))
				}
			}
		}
		return [("webui-engine.js", try read("designer/assets/webui-engine.js"))]
	}

	private static func combinedCoreSource() throws -> String {
		try coreSources().map(\.source).joined(separator: "\n")
	}

	/// the body of a top-level `function <name>(…)`, by brace counting. quotes
	/// are skipped so a brace inside a string literal cannot move the depth.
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

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
				case .missing(let what): return "the source is missing \(what)"
			}
		}
	}

	private static func lineNumbers(of literal: String, in source: String) -> [Int] {
		var result: [Int] = []
		var searchStart = source.startIndex
		while let range = source.range(of: literal, range: searchStart..<source.endIndex) {
			let prefix = source[..<range.lowerBound]
			result.append(prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 })
			searchStart = range.upperBound
		}
		return result
	}

	private static func lineNumbers(of pattern: Regex<Substring>, in source: String) -> [Int] {
		var result: [Int] = []
		for match in source.matches(of: pattern) {
			let prefix = source[..<match.range.lowerBound]
			result.append(prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 })
		}
		return result
	}

	@Test("the event frame literal lives only inside sendFrame")
	func eventFrameLiteralIsFunnelOnly() throws {
		let combined = try Self.combinedCoreSource()
		let sendFrame = try Self.functionBody(named: "sendFrame", in: combined)

		let sendFrameEventFrames = Self.lineNumbers(of: /type:\s*['"]event['"]/, in: sendFrame)
		#expect(!sendFrameEventFrames.isEmpty, "sendFrame no longer builds a `type: 'event'` frame; the pin would pass vacuously")

		let allEventFrames = Self.lineNumbers(of: /type:\s*['"]event['"]/, in: combined)
		#expect(
			allEventFrames.count == sendFrameEventFrames.count,
			"found \(allEventFrames.count - sendFrameEventFrames.count) raw `type: 'event'` frame(s) outside sendFrame at core lines \(allEventFrames) — every event frame must be built by sendFrame so config.renderToken is stamped"
		)
	}

	@Test("no core source calls wsClient.send( directly")
	func noRawWsClientSend() throws {
		let combined = try Self.combinedCoreSource()
		let rawSends = Self.lineNumbers(of: "wsClient.send(", in: combined)
		#expect(
			rawSends.isEmpty,
			"found \(rawSends.count) raw `wsClient.send(` call(s) at core lines \(rawSends) — sends must go through the sendFrame/sendNavigate funnel, not the transport directly"
		)
	}

	@Test("debounceInput flushes through sendFrame")
	func debounceInputUsesSendFrame() throws {
		let combined = try Self.combinedCoreSource()
		let body = try Self.functionBody(named: "debounceInput", in: combined)

		#expect(
			body.contains("sendFrame(componentId, entry.eventType, entry.data)"),
			"debounceInput's flush does not route through `sendFrame(componentId, entry.eventType, entry.data)` — a debounced input frame bypasses the funnel and drops config.renderToken"
		)
		#expect(
			!body.contains("type: 'event'"),
			"debounceInput still hand-builds a `type: 'event'` frame instead of calling sendFrame"
		)
	}

	@Test("popstate and navigation go through the sendNavigate funnel")
	func popstateUsesSendNavigate() throws {
		let combined = try Self.combinedCoreSource()
		let sendNavigate = try? Self.functionBody(named: "sendNavigate", in: combined)
		#expect(
			sendNavigate != nil,
			"the core engine has no `sendNavigate` funnel; popstate still posts a raw `wsClient.send({ type: 'navigate', ... })` frame instead of going through sendMessage"
		)
		guard let sendNavigate else { return }
		#expect(
			sendNavigate.contains("type: 'navigate'") || sendNavigate.contains("type:'navigate'"),
			"sendNavigate does not build the navigate frame"
		)
	}
}
