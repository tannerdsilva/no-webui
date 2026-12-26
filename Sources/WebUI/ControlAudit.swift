import Logging

// the read side of control wiring: an emitted routing id with no registered
// handler is a dropped click, and the framework says so once rather than
// failing silently.

/// the one warning for an emitted routing id with no registered handler.
/// latched per id for the process (`RenderDiagnostics.warnOnce`).
package func warnUnregisteredControl(_ id: ComponentID, element: String) {
	RenderDiagnostics.warnOnce(
		"unregistered-control-\(id.value)",
		"\(element) emits data-component-id=\"\(id.value)\" with no registered handler: a click routes to a nil RenderContext and is dropped. render inside a session RenderContext (WebUIServer.dispatch installs one) or give the binding a handler."
	)
}

/// every raw `data-component-id="…"` value in `html`, in first-occurrence
/// order and de-duplicated after entity decoding.
///
/// the scan reads the value as written up to the closing quote, then decodes
/// `&lt;`, `&gt;`, `&quot;`, `&#39;` and finally `&amp;` (last, so an escaped
/// `&amp;lt;` stays `&lt;` rather than becoming `<`).
package func emittedControlIDs(in html: String) -> [String] {
	let bytes = Array(html.utf8)
	let needle = Array("data-component-id=\"".utf8)
	var seen = Set<String>()
	var ids: [String] = []
	var index = 0
	while index + needle.count <= bytes.count {
		guard bytes[index] == needle[0] else {
			index += 1
			continue
		}
		var matched = true
		for offset in 1..<needle.count where bytes[index + offset] != needle[offset] {
			matched = false
			break
		}
		guard matched else {
			index += 1
			continue
		}
		let start = index + needle.count
		var end = start
		while end < bytes.count, bytes[end] != 0x22 {
			end += 1
		}
		guard end < bytes.count else { break }
		let raw = String(decoding: bytes[start..<end], as: UTF8.self)
		let decoded = decodeEntities(raw)
		if seen.insert(decoded).inserted {
			ids.append(decoded)
		}
		index = end + 1
	}
	return ids
}

/// decode the five html entities a rendered attribute can carry; `&amp;` is
/// decoded last so a double-escaped entity keeps its inner spelling.
private func decodeEntities(_ raw: String) -> String {
	var value = raw
	value = value.components(separatedBy: "&lt;").joined(separator: "<")
	value = value.components(separatedBy: "&gt;").joined(separator: ">")
	value = value.components(separatedBy: "&quot;").joined(separator: "\"")
	value = value.components(separatedBy: "&#39;").joined(separator: "'")
	value = value.components(separatedBy: "&amp;").joined(separator: "&")
	return value
}

/// audit one fragment list against the router: one warning per emitted
/// minted id that has no handler in the session (nor in the host table).
/// non-minted spellings are skipped here — the inbound decode rejects them.
package func auditEmittedControls(
	in fragments: [FragmentUpdate],
	router: EventRouter,
	session: RenderSessionID
) {
	for fragment in fragments {
		for spelling in emittedControlIDs(in: fragment.html) {
			guard let id = ComponentID(domID: spelling) else { continue }
			guard !router.hasHandler(for: id, in: session) else { continue }
			warnUnregisteredControl(id, element: "fragment")
		}
	}
}

/// audit an event outcome: `.fragments` renders its updates and `.fail`
/// ships its fallback fragments; every other answer emits no html.
package func auditEmittedControls(
	in outcome: HandlerOutcome,
	router: EventRouter,
	session: RenderSessionID
) {
	switch outcome {
		case .fragments(let fragments):
			auditEmittedControls(in: fragments, router: router, session: session)
		case .fail(_, _, let fallback):
			auditEmittedControls(in: fallback, router: router, session: session)
		case .refresh, .redirect, .navigate, .state, .reload, .response, .unchanged:
			break
	}
}
