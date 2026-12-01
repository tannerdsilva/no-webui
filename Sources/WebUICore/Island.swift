// MARK: - Capability Islands

import WebUIIslandWire

/// declares an island's capability and mounts a region for it.
///
/// declaring this view is the whole wiring: `WebUIDocument` collects the
/// capability names out of the rendered body and folds them into the emitted
/// `RuntimeConfig`, so the engine's existing lazy fetch grants and mounts the
/// region with no further step. the region renders `I.body(input, width: nil)`
/// server side as its first-render fallback — an absent artifact degrades to
/// that markup (`data-webui-island-state="unmapped"`) and the page stays fully
/// server-rendered.
///
/// one mount view for every island: static and resizable are `I.resizes`,
/// string and typed `Input` are the initializer. the two initializers are
/// resolved at compile time — a `String` input keeps the engine's json
/// `{"input": …}` envelope every 4.x string island already ships, and a typed
/// payload rides the versioned binary frame (`{"frame": …}`).
public struct IslandView<I: Island>: View {
	/// the args attribute's payload, already enveloped and escaped-ready.
	private let argsJSON: String
	/// the server-rendered first paint.
	private let fallback: String

	/// a string island: the engine's `{"input": …}` mount envelope.
	///
	/// byte-identical to the envelope the 4.x string regions emitted — the
	/// artifact contract did not move, only the protocol that names it.
	public init(_ type: I.Type, input: String) where I.Input == String {
		self.argsJSON = islandArgsJSON(input)
		self.fallback = I.body(input, width: nil).markup.html
	}

	/// a typed island: the versioned base64 frame in `{"frame": …}`.
	///
	/// the payload's own bytes are the frame's payload, so the artifact decodes
	/// typed values instead of parsing json. the engine stays byte-for-byte
	/// unchanged: it parses the args object and hands the module the mount
	/// envelope, never knowing what a frame is.
	public init(_ type: I.Type, input: I.Input) {
		self.argsJSON = islandFrameArgsJSON(IslandEnvelope.encode(input))
		self.fallback = I.body(input, width: nil).markup.html
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append(islandRegionMarkup(
			name: I.name,
			argsJSON: argsJSON,
			resize: I.resizes,
			fallback: fallback
		))
	}
}

// MARK: - the shared region emitter
//
// one emitter behind the mount view, so the markup cannot drift. the
// single-quoted args attribute follows the engine's region contract
// (`data-webui-args` is JSON the module parses; the mount envelope is
// `{name, args}`), and everything is escaped — the JSON first, then the whole
// attribute value, so a hostile input cannot break the attribute no matter
// which quote it carries.

/// the region div `IslandView` emits.
///
/// `resize` adds the engine's watch flag; nothing else differs between the
/// static and resizable markup, which is what keeps the view's output
/// byte-identical to the 4.x regions' construction.
@discardableResult
package func islandRegionMarkup(name: String, argsJSON: String, resize: Bool, fallback: String) -> String {
	var html = "<div data-webui-island=\"\(htmlEscape(name))\""
	if resize {
		html += " data-webui-island-resize=\"true\""
	}
	html += " data-webui-args='\(htmlEscape(argsJSON))'>"
	html += fallback
	html += "</div>"
	return html
}

/// the engine's mount envelope for a string island: `{"input": <json string>}`.
package func islandArgsJSON(_ input: String) -> String {
	"{\"input\":" + islandJSONString(input) + "}"
}

/// the engine's mount envelope for a typed island: `{"frame": <base64>}`.
package func islandFrameArgsJSON(_ armoredFrame: String) -> String {
	"{\"frame\":" + islandJSONString(armoredFrame) + "}"
}

/// a foundation-free json string literal (WebUICore never imports
/// Foundation): backslash and quote escaped, control characters as
/// `\uXXXX` — the same hand-rolled encoder `RuntimeConfig` uses.
private func islandJSONString(_ string: String) -> String {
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
				result += "\\u" + islandHex4LowerCase(scalar.value)
			} else {
				result.unicodeScalars.append(scalar)
			}
		}
	}
	result += "\""
	return result
}

/// 4 lowercase zero-padded hex digits of a unicode scalar value (the
/// `\uXXXX` half of a foundation-free json escape).
private func islandHex4LowerCase(_ value: UInt32) -> String {
	let digits = Array("0123456789abcdef")
	func d(_ shift: UInt32) -> Character { digits[Int((value >> shift) & 0xf)] }
	return String([d(12), d(8), d(4), d(0)])
}
