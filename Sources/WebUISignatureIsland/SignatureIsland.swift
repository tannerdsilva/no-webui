import WebUICanvas
import WebUISignaturePad
import WebUIWire

// the signature pad's island declaration (n3c-fix).
//
// the state machine, the stroke display list and the region markup live in the
// `WebUISignaturePad` capability library, so the server-rendered fallback, the
// host test rig and the artifact run the same code. this file is the product's
// half: the one conformance the island plugin parses (name, grant, resizes flag)
// and the four doors the unified `InteractiveIsland` contract asks for —
// `initialState`, `reduce`, `body`, `handle`, `render`.
//
// the conformance lives in the *product* target rather than in the library for
// the same reason the canvalite workspace's does: the plugin reads a product's
// grant from its own target's sources, and an island that imports a host door
// without declaring it fails the cross-build that produced it.
//
// the grant is `.graphics` (the stroke display list and the export the surface
// door captures) and `.input` (the pointer samples the pad draws from).

extension SignaturePad: InteractiveIsland {
	/// the per-region state: the strokes the pad is holding.
	public typealias State = SignatureState
	/// the pad's command vocabulary.
	public typealias Action = SignatureAction
	/// the pad's style catalog — named at the pad, wired here so the artifact's
	/// mount carries the scope the server fallback renders under.
	public typealias Styles = SignatureStyle

	/// the capability name the engine mounts (`data-webui-island`).
	public static var name: String { SignaturePad.handle.name }

	/// the engine re-renders the region at the measured container width.
	public static var resizes: Bool { SignaturePad.handle.resizes }

	/// the pad draws on a surface and reads pointer samples: two doors.
	///
	/// the literal is the declaration the island plugin parses out of this
	/// target's own sources and audits the artifact's imports against; a grant
	/// that drifted from ``SignaturePad/handle`` fails the cross-build.
	public static var capabilities: ClientCapabilities { [.graphics, .input] }

	/// the region's markup for a state — the same `region` the server fallback
	/// renders.
	public static func body(_ state: State, width: Int?) -> ViewNode {
		SignaturePad.region(state, width: width)
	}
}
