import WebUICanvas
import WebUIWire

// the signature pad's capability module (n3c-fix).
//
// `WebUISignature` shipped as a plain design-system view whose strokes the
// graphics shim captured and smoothed in javascript. the hard js boundary
// charter moved that logic into swift, and n3a wrote the island conformance —
// but it lived in `WebUIDesignSystem`, which links `WebUI` and swift-log and
// therefore cannot join an embedded wasm build, so the pad had no artifact.
//
// this target is the pad's capability module: the state machine, the stroke
// display list and the region markup, foundation-free and reaching no host
// door. the product target's `SignatureIsland.swift` is the one conformance
// the island plugin parses (its grant, its name, its four doors), and this
// library is what the server-rendered fallback and `HostTestRig` drive — the
// same split the canvalite workspace uses.
//
// the pad's third verb is the export: the reducer arms a png request, the
// render hands it to `host.exportSurface`, and the host's answer arrives on
// `.fileReply` as the image's bytes, which the region then carries as base64.

// MARK: - SignatureStyle

/// the class tokens the pad's region names.
///
/// the sheet declares all three (`design-system.css` spells `.sigpad`,
/// `.sigpad__canvas` and `.sigpad__tools`), but `SheetClass` is generated into
/// `WebUIDesignSystem`, which this capability library cannot link: the island
/// artifact must stay embedded-legal, and the design system reaches `WebUI`
/// and swift-log. so the pad declares the three names it renders here, once,
/// instead of spelling them at each element.
enum SignatureClass: String, CSSClass {
	/// the pad's frame, its border and its sheet background.
	case pad = "sigpad"
	/// the stroke surface the graphics shim binds to pointer capture.
	case canvas = "sigpad__canvas"
	/// the control row under the surface.
	case tools = "sigpad__tools"
}

/// the pad's declared style catalog.
///
/// every rule the region's markup needs is a selector the design-system sheet
/// declares, so the pad owns no rule of its own and the catalog is empty —
/// restating a sheet rule here would ship it twice. the type is still named:
/// it is the pad's `StyleScope` witness (``SignaturePad``'s `Styles` in the
/// product target), so the island's style scope is a compile-time fact at the
/// pad, and a rule the pad ever does own has exactly one home.
///
/// `@StyleScope` synthesizes both witnesses for the empty case: an empty
/// `allStyles` and a `writeStyles(into:)` that appends nothing, so the folded
/// scope ships no bytes and costs no declaration walk.
@StyleScope
public enum SignatureStyle {
}

// MARK: - SignatureState

/// one pad's state: the committed strokes, the stroke in progress, and the
/// export the host answered.
public struct SignatureState: Sendable, Equatable {
	/// the committed strokes, in draw order.
	public var strokes: [CanvaStroke]
	/// the stroke the pointer is drawing, or `nil`.
	public var active: CanvaStroke?
	/// the pad's accessible label.
	public var label: String
	/// whether a png export is armed and waiting for the host's answer.
	public var exportRequested: Bool
	/// the png the host returned, or `nil`.
	public var export: [UInt8]?

	public init(label: String = "Signature") {
		self.strokes = []
		self.active = nil
		self.label = label
		self.exportRequested = false
		self.export = nil
	}

	/// the stroke count including the one in progress.
	public var strokeCount: Int {
		strokes.count + (active == nil ? 0 : 1)
	}
}

// MARK: - SignatureAction

/// the pad's command vocabulary: clear the sheet, take back the last stroke, or
/// export the sheet as a png.
public enum SignatureAction: DecodableAction {
	/// the family every pad verb belongs to.
	public static let family = "signature"

	/// discard every stroke.
	case clear
	/// remove the last committed stroke.
	case undo
	/// export the pad as a png through the host's surface door.
	case export

	/// the verb slot.
	public var verb: String {
		switch self {
		case .clear: return "clear"
		case .undo: return "undo"
		case .export: return "export"
		}
	}

	public var parts: [ActionPart] { [ActionPart(verb)] }

	public init?(parts: [ActionPart]) {
		guard parts.count == 1, let verb = parts[0].decoded else { return nil }
		switch verb {
		case "clear": self = .clear
		case "undo": self = .undo
		case "export": self = .export
		default: return nil
		}
	}
}

// MARK: - SignatureAction + GfxAction

extension SignatureAction: GfxAction {
	/// the verb the surface shim reads out of `data-gfx-action`: the family and
	/// the verb joined by the one separator the shim strips, so the button's
	/// attribute and the island action's frame are the same declaration's two
	/// spellings.
	public var wireVerb: String { SignatureAction.family + "-" + verb }
}

// MARK: - SignaturePad

/// the pad's state machine, its region markup and its two host doors.
///
/// stateless by construction: every function takes the state it reads, so the
/// product's `InteractiveIsland` conformance is a delegation and the same code
/// renders the server fallback, drives a `HostTestRig`, and runs inside the
/// artifact.
public enum SignaturePad: Sendable {
	/// the capability name the engine mounts (`data-webui-island`).
	///
	/// the product's `InteractiveIsland.name` returns this, so the page's mount
	/// markup, the engine's grant and the artifact's own name are one spelling.
	public static let islandName = "signature"

	/// the pad's identity as a value: the grant, the artifact url the engine
	/// fetches, the two hostcall doors and the resize flag.
	///
	/// this is the one declaration a page mounts from — the probe passes the
	/// handle to `RuntimeConfig(islands:)` and `IslandMount`, so no page spells
	/// the name or the `/__assets/…` path. the product's `InteractiveIsland`
	/// conformance reads `name`/`capabilities`/`resizes` from it, so the grant
	/// the plugin audits and the grant the page publishes cannot drift.
	public static let handle = IslandHandle(
		name: islandName,
		capabilities: [.graphics, .input],
		resizes: true
	)

	/// the pad's logical width in css pixels.
	public static let width = 520
	/// the pad's logical height in css pixels.
	public static let height = 128

	/// the request id the pad's export arms.
	///
	/// the pad exports one kind (png), so one id is the whole table; the reply
	/// carries it back and the pad stores the bytes it answers with.
	public static let exportRequestID: UInt32 = 1

	/// the state a mount starts in.
	public static func initialState(from input: String) -> SignatureState {
		SignatureState(label: input.isEmpty ? "Signature" : input)
	}

	/// the reducer: the three verbs.
	///
	/// a verb that only arms a host capture — the export — leaves the sheet's
	/// bytes alone, so `clear`/`undo` are the only edits here.
	public static func reduce(_ state: inout SignatureState, action: SignatureAction) {
		switch action {
		case .clear:
			state.strokes = []
			state.active = nil
		case .undo:
			if state.strokes.isEmpty {
				state.active = nil
			} else {
				state.strokes.removeLast()
			}
		case .export:
			state.exportRequested = true
		}
	}

	/// store the host's answer; `true` when it was the export this pad armed.
	///
	/// the armed request is spent on any answer — a second render must not
	/// re-fire the capture — and a failed one stores nothing, so a host without
	/// an encoder cannot leave the pad exporting forever.
	@discardableResult
	public static func capture(_ state: inout SignatureState, request: UInt32, ok: Bool, bytes: [UInt8]) -> Bool {
		guard request == exportRequestID, state.exportRequested else { return false }
		state.exportRequested = false
		guard ok, !bytes.isEmpty else { return false }
		state.export = bytes
		return true
	}

	/// the region: the pad's canvas, its controls and — once the host has
	/// answered — the exported png as base64 in the DOM.
	///
	/// the control verbs are the island's own wire ids, so the same markup works
	/// server-rendered (the controls are inert) and mounted (the engine reduces
	/// them locally). the export button carries `data-gfx-action` as well: it is
	/// the name the phase-2 probe clicks, and the shim's own action listener
	/// drops a frame it cannot resolve while the engine's island-action listener
	/// reduces it.
	public static func region(_ state: SignatureState, width: Int?) -> ViewNode {
		Div(class: ClassName(SignatureClass.pad)) {
			Element(.canvas, [
				.class(ClassName(SignatureClass.canvas)),
				.data(name: "webui-gfx", value: GfxSurfaceKind.signature.rawValue),
				.custom(name: "data-sig-strokes", value: String(state.strokeCount)),
				.custom(name: "width", value: String(Self.width)),
				.custom(name: "height", value: String(Self.height)),
				.role(.img),
				.aria([.label(state.label)]),
			])
			Div(class: ClassName(SignatureClass.tools)) {
				Element(.button, [
					.sheetClass(ControlClass.button),
					.sheetClass(ControlClass.buttonGhost),
					.sheetClass(ControlClass.buttonSmall),
					.behavior(name: ClientAttribute.islandAction.name.description, value: SignatureAction.clear.key.wireID),
					.type("button"),
				]) { Text("Clear") }
				Element(.button, [
					.sheetClass(ControlClass.button),
					.sheetClass(ControlClass.buttonGhost),
					.sheetClass(ControlClass.buttonSmall),
					.behavior(name: ClientAttribute.islandAction.name.description, value: SignatureAction.undo.key.wireID),
					.type("button"),
				]) { Text("Undo") }
				Element(.button, [
					.sheetClass(ControlClass.button),
					.sheetClass(ControlClass.buttonGhost),
					.sheetClass(ControlClass.buttonSmall),
					.custom(name: SignatureAction.export.attributeName, value: SignatureAction.export.wireVerb),
					.behavior(name: ClientAttribute.islandAction.name.description, value: SignatureAction.export.key.wireID),
					.type("button"),
				]) { Text("PNG") }
			}
			// the exported png, base64, so a probe reads it from the DOM with no
			// javascript. the pad's raster is a few kilobytes, so the payload is
			// whole; `data-bytes-total` is the length the host returned. the
			// carrier is unstyled on purpose — an empty div takes no box, and
			// the class it used to carry (`.sigpad__export`) was a selector the
			// sheet never declared.
			if let export = state.export {
				Element(.div, [
					.custom(name: "data-signature-export", value: "png"),
					.custom(name: "data-bytes", value: Base64.encode(export)),
					.custom(name: "data-bytes-total", value: String(export.count)),
				])
			}
		}.viewNode
	}

	/// step the pad by one host event: pointer samples become stroke samples,
	/// and the host's file reply becomes the exported png.
	public static func handle(_ event: HostEvent, state: inout SignatureState, host: inout some HostSink) {
		switch event {
		case .fileReply(let request, let ok, _, let bytes):
			capture(&state, request: request, ok: ok, bytes: bytes)
		case .pointer(let sample):
			append(sample, to: &state)
		default:
			break
		}
	}

	/// one pointer sample into the pad's stroke list.
	private static func append(_ sample: PointerSample, to state: inout SignatureState) {
		switch sample.phase {
		case .down:
			var stroke = CanvaStroke(baseWidth: 3.2, color: signatureInk)
			stroke.append(CanvaStroke.Sample(x: sample.x, y: sample.y, pressure: sample.pressure))
			state.active = stroke
		case .move:
			guard var stroke = state.active else { return }
			stroke.append(CanvaStroke.Sample(x: sample.x, y: sample.y, pressure: sample.pressure))
			state.active = stroke
		case .up:
			guard let stroke = state.active else { return }
			if !stroke.isEmpty { state.strokes.append(stroke) }
			state.active = nil
		case .cancel:
			state.active = nil
		}
	}

	/// paint the pad — and, when one is armed, the export the host captures.
	///
	/// the order is load-bearing: the export door arms the surface shim's
	/// **active** module target, and a flush is what names it. the pad therefore
	/// flushes its own frame first (the frame the canvas shows), then arms, then
	/// flushes the same list again — the capture replays the bytes the flush
	/// carried, so the export is exactly the sheet on screen.
	public static func render(_ state: SignatureState, host: inout some HostSink) {
		// one buffer, opened at a capacity a full pad already fits: the frame is
		// one small rect per stroke segment, and a fresh encoder would grow it
		// by doubling from empty on every sample.
		var frame = DisplayListBuffer(initialCapacity: 8_192)
		// the pad paints no background — its strokes are the whole frame and the
		// page's own surface shows between them — so the frame is transparent
		// and the host's clear stays.
		frame.encode(opaqueBackground: false) { encoder in
			draw(state, into: &encoder)
		}
		let bytes = frame.bytes
		flush(bytes, host: &host)
		guard state.exportRequested else { return }
		_ = host.exportSurface(
			request: exportRequestID,
			kind: 0,
			width: Int32(width),
			height: Int32(height)
		)
		flush(bytes, host: &host)
	}

	/// hand one display list to the surface door.
	private static func flush(_ bytes: [UInt8], host: inout some HostSink) {
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.flushSurface(base, length: buffer.count)
		}
	}

	/// encode every stroke as segments; the pad's ink is one colour.
	private static func draw(_ state: SignatureState, into encoder: inout DisplayListEncoder) {
		var all = state.strokes
		if let active = state.active { all.append(active) }
		for stroke in all {
			let samples = stroke.samples
			guard samples.count > 1 else { continue }
			for index in 1..<samples.count {
				let start = samples[index - 1]
				let end = samples[index]
				let dx = end.x - start.x
				let dy = end.y - start.y
				let length = geometryLength(dx: dx, dy: dy)
				guard length > 0.01 else { continue }
				let angle = geometryAngle(y: dy, x: dx)
				// the scalar width door: `widths()` built one array per stroke per
				// frame for a value this loop reads exactly once per index.
				let width = stroke.width(at: index)
				let transform = AffineTransform2D.translation(x: start.x, y: start.y)
					.concatenating(.rotation(radians: angle))
				encoder.setTransform(transform)
				encoder.fillRect(
					RectF(x: 0, y: -width / 2, width: length, height: width),
					color: signatureInk
				)
			}
		}
		encoder.setTransform(.identity)
	}

	/// the pad's ink: the sheet's text token, so the pad draws the same ink a
	/// document does and a dark page's signature is legible.
	private static var signatureInk: RGBA8 {
		SurfacePalette(appearance: .light).text
	}
}

// MARK: - geometry

/// the length of a vector, without libm.
private func geometryLength(dx: Float, dy: Float) -> Float {
	let squared = dx * dx + dy * dy
	guard squared > 0 else { return 0 }
	// newton's iteration: four passes converge past f32 precision for the
	// segment lengths a signature produces.
	var guess = max(abs(dx), abs(dy))
	guard guess > 0 else { return 0 }
	for _ in 0..<8 {
		guess = (guess + squared / guess) / 2
	}
	return guess
}

/// `atan2(y, x)` by the wire leaf's series, folded into the quadrant.
private func geometryAngle(y: Float, x: Float) -> Float {
	if x == 0 && y == 0 { return 0 }
	let absX = abs(x)
	let absY = abs(y)
	let maximum = max(absX, absY)
	let minimum = min(absX, absY)
	let ratio = minimum / maximum
	let r2 = ratio * ratio
	var angle = ratio * (1 - r2 / 3 + r2 * r2 / 5 - r2 * r2 * r2 / 7 + r2 * r2 * r2 * r2 / 9)
	if absY > absX { angle = Float.pi / 2 - angle }
	if x < 0 { angle = Float.pi - angle }
	if y < 0 { angle = -angle }
	return angle
}
