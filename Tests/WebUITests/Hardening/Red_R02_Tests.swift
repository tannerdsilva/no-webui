import Testing
import Foundation

// hardening red R02: the debounced-input flush bypasses sendFrame, so the
// frame it sends carries no renderToken. an `input` event is routed into
// `debounceInput` before the sendFrame call in the delegator, and the
// `entry.flush` closure inside `debounceInput` calls the raw `send({...})`
// instead of sendFrame — the only function that stamps `config.renderToken`.
// a server with `requireRenderToken` enabled refuses that tokenless frame, so
// typing into a debounced input never reaches its handler.

@Suite("hardening red R02 — debounced input render token")
struct HardeningRedR02Tests {
	private static let packageRoot = FrozenSurface.packageRoot()

	// after the W1-I16 split the delegator lives in its own shard; at base it
	// is still inside the single assembled engine file.
	private static func readEngine() -> String? {
		let candidates = [
			"designer/assets/engine/core/30-event-delegator.js",
			"designer/assets/webui-kernel.js",
		]
		for relative in candidates {
			let url = packageRoot.appendingPathComponent(relative)
			if let source = try? String(contentsOf: url, encoding: .utf8) {
				return source
			}
		}
		return nil
	}

	// the text of one top-level `function name(...)` declaration, up to the
	// next line at the same indentation.
	private static func functionBody(named name: String, in source: String) -> String? {
		let lines = source.components(separatedBy: "\n")
		guard let start = lines.firstIndex(where: { $0.contains("function \(name)(") }) else {
			return nil
		}
		let indent = String(lines[start].prefix(while: { $0 == " " || $0 == "\t" }))
		var body: [String] = [lines[start]]
		for line in lines[(start + 1)...] {
			body.append(line)
			if !line.isEmpty && line.hasPrefix(indent) {
				let rest = line.dropFirst(indent.count)
				if let first = rest.first, first != " " && first != "\t" {
					break
				}
			}
		}
		return body.joined(separator: "\n")
	}

	@Test("the debounced input flush sends through the render-token funnel")
	func debouncedFlushCarriesRenderToken() {
		guard let engine = Self.readEngine() else {
			Issue.record("the engine source could not be read")
			return
		}
		#expect(engine.contains("if (config.renderToken) eventMsg.token = config.renderToken;"),
			"sendFrame is the function that stamps the render token; that stamp is missing")
		#expect(engine.contains("debounceInput(componentId, event, eventData)"),
			"the input event no longer enters debounceInput")
		guard let debounce = Self.functionBody(named: "debounceInput", in: engine) else {
			Issue.record("debounceInput is missing from the engine")
			return
		}
		#expect(debounce.contains("sendFrame("),
			"the debounced-input flush bypasses sendFrame and sends a frame with no renderToken")
		guard let flushStart = debounce.range(of: "entry.flush = function") else {
			Issue.record("the debounce flush closure is missing")
			return
		}
		let flush = String(debounce[flushStart.lowerBound...])
		#expect(!flush.contains("send({"),
			"the debounced-input flush still builds a raw frame via send({...}) without a renderToken")
	}
}
