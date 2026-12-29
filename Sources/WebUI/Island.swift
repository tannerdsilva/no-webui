// MARK: - Capability Islands

import WebUIWire

/// declares an island's capability and mounts a region for it.
///
/// declaring this view is the whole wiring: `WebUIDocument` collects the
/// capability names out of the rendered body and folds them into the emitted
/// `RuntimeConfig`, so the engine's existing lazy fetch grants and mounts the
/// region with no further step. the region renders `I.body(…)` server side as
/// its first-render fallback — an absent artifact degrades to that markup
/// (`data-webui-island-state="unmapped"`) and the page stays fully
/// server-rendered.
///
/// one mount view for every island: static and resizable are `I.resizes`,
/// string and typed `Input` are the initializer, and an interactive island is
/// the same view seeded from `I.initialState(from:)`. the initializers are
/// resolved at compile time — a `String` input keeps the engine's json
/// `{"input": …}` envelope every 4.x string island already ships, and a typed
/// payload rides the versioned binary frame (`{"frame": …}`).
///
/// the type parameter is unconstrained and each initializer carries the
/// protocol it needs, because a static and an interactive island share the
/// mount view without sharing a protocol: the view only ever reads `name`,
/// `resizes`, the mount envelope and the first paint, all of which it captures
/// at construction.
public struct IslandView<I>: ArenaBackedView {
	/// the capability grant the region names.
	private let name: String
	/// whether the engine watches the container.
	private let resize: Bool
	/// the args attribute's payload, already enveloped and escaped-ready.
	private let argsJSON: String
	/// the server-rendered first paint, built when the render walk reaches the
	/// region — `I.body(…)` runs inside the pass's `RenderContext`, so the
	/// fallback harvests its styles and controls like any other subtree instead
	/// of vanishing into trusted markup.
	private let fallbackNode: @Sendable () -> ViewNode
	/// the typed mount descriptor: the grant, the artifact url and the hostcall
	/// capabilities the arena records for this region, so a document reads them
	/// off the walk instead of scanning the bytes it just wrote.
	private let island: IslandDescriptor
	/// the island's declared style catalog — ``Island/Styles`` or
	/// ``InteractiveIsland/Styles`` as the conformer spells it, read once here
	/// because this type's `I` carries no protocol constraint of its own.
	private let styles: [Style]

	/// a string island: the engine's `{"input": …}` mount envelope.
	///
	/// byte-identical to the envelope the 4.x string regions emitted — the
	/// artifact contract did not move, only the protocol that names it.
	public init(_ type: I.Type, input: String) where I: Island, I.Input == String {
		self.name = I.handle.name
		self.resize = I.handle.resizes
		self.island = IslandDescriptor(handle: I.handle)
		self.styles = I.Styles.allStyles
		self.argsJSON = islandArgsJSON(input)
		self.fallbackNode = { I.body(input, width: nil) }
	}

	/// a typed island: the versioned base64 frame in `{"frame": …}`.
	///
	/// the payload's own bytes are the frame's payload, so the artifact decodes
	/// typed values instead of parsing json. the engine stays byte-for-byte
	/// unchanged: it parses the args object and hands the module the mount
	/// envelope, never knowing what a frame is.
	public init(_ type: I.Type, input: I.Input) where I: Island {
		self.name = I.handle.name
		self.resize = I.handle.resizes
		self.island = IslandDescriptor(handle: I.handle)
		self.styles = I.Styles.allStyles
		self.argsJSON = islandFrameArgsJSON(
			IslandEnvelope.encode(input, schemaVersion: I.schemaVersion)
		)
		self.fallbackNode = { I.body(input, width: nil) }
	}

	/// an interactive string island: the same `{"input": …}` envelope, mounted
	/// from the reducer's initial state.
	///
	/// the first paint is `body(initialState(from:), width: nil)` — the same
	/// bytes the artifact produces for the same region before anyone clicks,
	/// which is what makes the fallback and the mount interchangeable.
	public init(_ type: I.Type, input: String) where I: InteractiveIsland, I.Input == String {
		self.name = I.handle.name
		self.resize = I.handle.resizes
		self.island = IslandDescriptor(handle: I.handle)
		self.styles = I.Styles.allStyles
		self.argsJSON = islandArgsJSON(input)
		let state = I.initialState(from: input)
		self.fallbackNode = { I.body(state, width: nil) }
	}

	/// an interactive typed island: the versioned frame, seeded state.
	public init(_ type: I.Type, input: I.Input) where I: InteractiveIsland {
		self.name = I.handle.name
		self.resize = I.handle.resizes
		self.island = IslandDescriptor(handle: I.handle)
		self.styles = I.Styles.allStyles
		self.argsJSON = islandFrameArgsJSON(
			IslandEnvelope.encode(input, schemaVersion: I.schemaVersion)
		)
		let state = I.initialState(from: input)
		self.fallbackNode = { I.body(state, width: nil) }
	}

	/// the region as arena nodes: the region div's open tag, the fallback
	/// subtree the walk builds now, and the close tag — wrapped in a
	/// transparent mount carrying the descriptor and the island's declared
	/// catalog when it names one.
	///
	/// the mount and the scope write no bytes of their own, so the region a page
	/// serves is exactly the div ``islandRegionMarkup(name:argsJSON:resize:fallback:)``
	/// spells and what the eager init used to bake. the fallback is walked as
	/// real nodes, so the harvest sees its styles and controls. the split keeps
	/// the open and close bytes trusted while the fallback renders through the
	/// walk's own doors.
	public var viewNode: ViewNode {
		let region = ViewNode.group([
			ViewNode.trusted(
				islandRegionOpenTag(name: name, argsJSON: argsJSON, resize: resize),
				from: .other("island-region-open")
			),
			fallbackNode(),
			ViewNode.trusted("</div>", from: .other("island-region-close")),
		])
		let mount = ViewNode.islandMount(island, argsJSON: argsJSON, resize: resize, children: region)
		guard !styles.isEmpty else { return mount }
		return ViewNode.styleScope(styles, children: mount)
	}
}

// MARK: - the handle-backed mount
//
// `IslandView` is the *typed* door: it names the island type so it can read
// `body` for the region's first paint. a page whose product conformance lives
// in a wasm-only target — the probe pages, whose conformance the island plugin
// parses — cannot name that type, so it mounts the same region from the value
// identity instead. one emitter behind both, so the markup cannot drift.

/// a capability island's region, mounted from its ``IslandHandle``.
///
/// the handle is the whole wiring: the grant the engine matches, the artifact
/// url a document publishes, the hostcall capabilities and the resize flag.
/// the caller supplies what only it knows — the mount args and the
/// server-rendered first paint — and the region is byte-identical to the one
/// ``IslandView`` emits for the same island, because both write through
/// ``islandRegionMarkup(name:argsJSON:resize:fallback:)``.
///
/// the node is an `.islandMount`, so a document's harvest records the
/// descriptor exactly as it does for the typed door: mounting a region is the
/// whole grant, and a page that mounts one folds its name and url into the
/// engine's config.
///
/// the island's *style catalog* is the one thing this door cannot see: it is
/// ``Island/Styles``, a witness only the type knows. a page that mounts from a
/// handle scopes those styles itself.
public struct IslandMount: ArenaBackedView {
	/// the island identity the region mounts.
	private let handle: IslandHandle
	/// the args attribute's payload, already enveloped and escaped-ready.
	private let argsJSON: String
	/// the server-rendered first paint.
	private let fallback: ViewNode

	/// a region mounted from an island handle.
	///
	/// `argsJSON` is the mount envelope the artifact decodes — ``islandArgsJSON(_:)``
	/// for a string input, ``islandFrameArgsJSON(_:)`` for a typed one — and
	/// `fallback` is the server-side first paint the region serves until (or
	/// unless) the artifact hydrates.
	public init(_ handle: IslandHandle, argsJSON: String, fallback: ViewNode) {
		self.handle = handle
		self.argsJSON = argsJSON
		self.fallback = fallback
	}

	/// the region as arena nodes, exactly as ``IslandView`` spells it: a
	/// transparent mount carrying the descriptor, whose only child is the
	/// server-rendered region div.
	public var viewNode: ViewNode {
		let region = ViewNode.trusted(
			islandRegionMarkup(
				name: handle.name,
				argsJSON: argsJSON,
				resize: handle.resizes,
				fallback: fallback.markup.html
			),
			from: .other("island-region")
		)
		return ViewNode.islandMount(
			IslandDescriptor(handle: handle),
			argsJSON: argsJSON,
			resize: handle.resizes,
			children: region
		)
	}
}

// MARK: - the shared region emitter
//
// one emitter behind both mount doors, so the markup cannot drift. the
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
	islandRegionOpenTag(name: name, argsJSON: argsJSON, resize: resize) + fallback + "</div>"
}

/// the region div's open tag, everything up to and including the `>`.
///
/// `IslandView` writes this as a trusted node, walks the fallback body nodes,
/// and closes with a trusted `</div>`: the concatenation is byte-identical to
/// ``islandRegionMarkup(name:argsJSON:resize:fallback:)``.
package func islandRegionOpenTag(name: String, argsJSON: String, resize: Bool) -> String {
	var html = "<div data-webui-island=\"\(htmlEscape(name))\""
	if resize {
		html += " data-webui-island-resize=\"true\""
	}
	html += " data-webui-args='\(htmlEscape(argsJSON))'>"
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
/// Foundation): the shared ``JSONString`` encoder, which spells backslash,
/// quote, the three named controls and every other control scalar as
/// `\uXXXX` — the same bytes `RuntimeConfig` emits.
private func islandJSONString(_ string: String) -> String {
	JSONString.quote(string)
}
