import WebUICanvaWorkspace
import WebUICanvas
import WebUIClientRuntime
import WebUIWire

// the canvalite wasm entry (d8).
//
// this product is a workspace island, not a kernel: it renders its region once
// through `webui_render_region`, then every pointer frame arrives on the
// client ABI's binary `webui_event` door — no json parse on the hot path. the
// render closure and the event hook share one `CanvaInteraction`, so a drag
// mutates the same scene the next paint encodes.
//
// the artifact's frame path is the graphics hostcall: `DisplayListEncoder.flush`
// calls `webui_gfx.canvas_flush`, the engine forwards the bytes to the client's
// `webui-abi-gfx.js`, and the shim replays them into the canvas. a trap in the
// event hook is a real wasm trap; the shim catches it and asks the engine to
// re-instantiate the module.

@main
struct WebUICanvaWorkspaceIsland {
	static func main() {
		#if os(WASI)
		CanvaRuntime.install()
		#endif
	}
}

// MARK: - CanvaRuntime

/// the wasm-side singleton behind the render and event exports.
enum CanvaRuntime {
	/// the one interaction. wasm32-wasi is single-threaded, so a plain global is
	/// the whole concurrency story; the host build never reaches this file's
	/// install path.
	nonisolated(unsafe) static var interaction = CanvaInteraction()

	/// whether the mount input has seeded the document.
	nonisolated(unsafe) static var seeded = false

	#if os(WASI)
	/// install the renderer and the binary event door.
	///
	/// `ClientABI.install()` turns on the allocator and the `webui_event` door;
	/// the island plugin only compiles those exports for a capability product,
	/// which this one is.
	static func install() {
		ClientABI.install()
		IslandEntry.render = { argsJSON in
			renderRegion(argsJSON)
		}
		ClientABI.eventHook = { _, pointer, length in
			guard let pointer, length > 0 else { return 0 }
			let bytes = UnsafeRawBufferPointer(start: pointer, count: length)
			guard let frame = CanvaInputFrame.decode(bytes) else { return 0 }
			if frame.op == .export {
				let written = interaction.renderExport(width: frame.x, height: frame.y)
				return Int32(written > 0 ? 1 : 0)
			}
			let needsFullPaint = !interaction.didPaintFullDocument
			let dirty = interaction.handle(frame)
			guard dirty else { return 0 }
			interaction.renderFrame(fullDocument: needsFullPaint)
			if needsFullPaint { interaction.markFullDocumentPainted() }
			return 1
		}
	}

	/// the region render: seed the document from the mount input, paint the
	/// whole thing once, then return the region's markup.
	static func renderRegion(_ argsJSON: String) -> String {
		let mount = mountArguments(argsJSON)
		if !seeded {
			interaction = CanvaInteraction(config: CanvaWorkspaceConfig.decode(mount.input))
			seeded = true
		}
		// the first paint belongs to the attach frame, not the mount render: the
		// camera's viewport is unknown until the client measures the canvas, and a
		// full-document frame at a zero viewport would cull everything.
		return CanvaWorkspace.body(mount.input, width: mount.width).markup.html
	}

	/// decode `{"input": …, "width": …, "region": …}`; a malformed envelope
	/// keeps the proof document rather than rendering nothing.
	private static func mountArguments(_ argsJSON: String) -> (input: String, width: Int?) {
		guard let root = try? JSONValue.parse(argsJSON),
			  case .object(let object) = root else {
			return ("", nil)
		}
		var input = ""
		if case .string(let value)? = object["input"] { input = value }
		var width: Int?
		if case .number(let number)? = object["width"] { width = Int(number) }
		else if case .string(let text)? = object["width"] { width = Int(text) }
		return (input, width)
	}
	#endif
}
