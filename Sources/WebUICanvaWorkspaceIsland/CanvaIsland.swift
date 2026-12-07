import WebUICanvaWorkspace
import WebUIWire

// the canvalite product's island declaration (d8).
//
// the body and the scene math live in the `WebUICanvaWorkspace` library, so the
// server-rendered fallback and the mounted artifact run the same `body`. this
// extension is the product's half: the capability grant the island plugin
// parses, the measured-width flag, and the capability name the engine mounts.
//
// the grant is `.graphics` and only `.graphics`: the artifact imports
// `webui_gfx.canvas_flush` and nothing else from the host. the plugin compiles
// the client ABI for this product and audits the built artifact's imports
// against the grant, so a stray `webui_dom` or `webui_io` import fails the
// cross-build that produced it.
extension CanvaWorkspace: Island {
	public static var name: String { CanvaWorkspace.islandName }

	/// the engine re-renders the region at the measured container width; the
	/// camera reprojects on every resize.
	public static var resizes: Bool { true }

	public static var capabilities: ClientCapabilities { [.graphics] }
}
