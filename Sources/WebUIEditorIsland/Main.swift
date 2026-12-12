import WebUIClientRuntime
import WebUIWire
import WebUIWorkspaces

// the docslite wasm product (d16, n3c).
//
// one line, exactly as every other island product's entry is: the shared
// `IslandEntry` harness owns the wasi plumbing (the input/frame buffers, the
// wire exports, the per-region state table, the client ABI's binary event and
// frame doors, the room join and the durable-log replay), and the product owns
// only its `InteractiveIsland` conformance below.
//
// the old bespoke entry — `ClientABI.install()`, the `EditorRuntime` singleton,
// `EditorDoor`'s json protocol, `webui_editor_call`, the hex codec and the
// static response buffer — is gone. nothing in this product names an
// `@_expose` anymore, and the export surface is exactly wire ∪ ABI.
//
// the conformance lives in the product target, not in `WebUIWorkspaces`,
// because the island plugin parses the grant from the product's own sources
// (`declaredCapabilities(product:package:)`) — the same shape `SheetsIsland`
// and `CanvaIsland` use. the editing doors themselves are `DocsSurface` in
// `WebUIWorkspaces`.
@main
struct WebUIEditorIsland {
	static func main() {
		IslandEntry.run(DocsLite.self)
	}
}

// MARK: - the island conformance

extension DocsLite: InteractiveIsland {
	/// the per-region state: one reference to the live editing session.
	public typealias State = DocsState

	/// the region's rule catalog: the chrome's rules, co-located with the markup
	/// they dress in ``DocsStyle``. the mount view compiles them into
	/// `@layer host`, so a page that mounts the island carries the document's own
	/// declarations instead of a second copy of the css.
	public typealias Styles = DocsStyle

	/// the capability name the engine mounts (`data-webui-island`).
	public static var name: String { DocsLite.handle.name }

	/// the engine re-renders the region at the measured container width; the
	/// text layout re-wraps on every resize.
	public static var resizes: Bool { DocsLite.handle.resizes }

	/// the four doors this artifact reaches: a canvas and its a11y mirror, the
	/// IME/clipboard/keymap surface, the WUI2 room and the durable byte log.
	///
	/// the literal is the declaration the island plugin parses out of this
	/// target's own sources and audits the artifact's imports against; a grant
	/// that drifted from ``DocsLite/handle`` fails the cross-build.
	public static var capabilities: ClientCapabilities { [.graphics, .input, .sync, .storage] }

	/// the mount frame's payload schema.
	public static var schemaVersion: UInt16 { 1 }

	/// the WUI2 room the `DocStep` batches ride.
	public static var syncRoom: String? { DocsRoom.main.roomID.rawValue }

	/// the region starts from its mount input: the demo document seeded for
	/// this replica's peer.
	public static func initialState(from input: String) -> State {
		let config = DocsLiteConfig.decode(input)
		let editor = DocsEditor(document: DocsLite.seedDocument(), peerID: config.peer)
		return DocsState(DocsSession(
			config: config,
			editor: editor,
			viewport: SizeF(width: 900, height: 520),
			persistsSteps: capabilities.contains(.storage)
		))
	}

	/// the region's markup for a state — the same chrome the server fallback
	/// renders.
	public static func body(_ state: State, width: Int?) -> ViewNode {
		state.withSession { session in
			DocsLite.body(session.config)
		}
	}

	/// step the state by one binary host event (pointer, key, IME, clipboard,
	/// link frame, log replay, resize).
	public static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {
		state.withSession { session in
			DocsSurface.handle(event, session: &session, host: &host)
		}
	}

	/// paint the display list, the accessibility mirror and the caret rectangle
	/// the IME element is positioned at.
	public static func render(_ state: State, host: inout some HostSink) {
		state.withSession { session in
			DocsSurface.render(&session, host: &host)
		}
	}
}
