import WebUICanvas
import WebUIWire

// the signature pad as an interactive island (n3a).
//
// `WebUISignature` shipped as a plain view whose strokes the graphics shim
// captured and smoothed in javascript. the hard js boundary charter moves that
// logic into swift: this file is the pad's island conformance — the pointer
// samples become `CanvaStroke`s (the same pressure-weighted smoothing the
// canvas leaf uses), the render door flushes the stroke display list through
// `host.flushSurface`, and the reducer is the pad's whole command vocabulary.
//
// it has no product target: no page in the tree mounts `signature` as a
// capability island yet, so the conformance is proven through
// `HostTestRig<WebUISignature>` in `CanvaIslandTests` rather than through an
// artifact and a gate. when a page does mount it, the grant and the entry are
// the only things missing — the state machine is already here.

// MARK: - SignatureState

/// one pad's state: the committed strokes and the stroke in progress.
public struct SignatureState: Sendable, Equatable {
	/// the committed strokes, in draw order.
	public var strokes: [CanvaStroke]
	/// the stroke the pointer is drawing, or `nil`.
	public var active: CanvaStroke?
	/// the pad's accessible label.
	public var label: String

	public init(label: String = "Signature") {
		self.strokes = []
		self.active = nil
		self.label = label
	}

	/// the stroke count including the one in progress.
	public var strokeCount: Int {
		strokes.count + (active == nil ? 0 : 1)
	}
}

// MARK: - SignatureAction

/// the pad's command vocabulary: clear the sheet, or take back the last stroke.
public enum SignatureAction: DecodableAction {
	/// the family every pad verb belongs to.
	public static let family = "signature"

	/// discard every stroke.
	case clear
	/// remove the last committed stroke.
	case undo

	/// the verb slot.
	public var verb: String {
		switch self {
		case .clear: return "clear"
		case .undo: return "undo"
		}
	}

	public var parts: [ActionPart] { [ActionPart(verb)] }

	public init?(parts: [ActionPart]) {
		guard parts.count == 1, let verb = parts[0].decoded else { return nil }
		switch verb {
		case "clear": self = .clear
		case "undo": self = .undo
		default: return nil
		}
	}
}

// MARK: - the conformance

extension WebUISignature: InteractiveIsland {
	/// the per-region state: the strokes the pad is holding.
	public typealias State = SignatureState
	/// the pad's command vocabulary.
	public typealias Action = SignatureAction

	/// the capability name a mounting page would grant.
	public static var name: String { "signature" }

	/// a pad repaints at the measured container width.
	public static var resizes: Bool { true }

	/// the pad draws on a surface and reads pointer samples: two doors.
	public static var capabilities: ClientCapabilities { [.graphics, .input] }

	/// the state a mount starts in.
	public static func initialState(from input: String) -> State {
		SignatureState(label: input.isEmpty ? "Signature" : input)
	}

	/// the reducer: the two verbs.
	public static func reduce(_ state: inout State, action: SignatureAction) {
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
		}
	}

	/// the region: the pad's canvas and its two controls.
	///
	/// the control verbs are the island's own wire ids, so the same markup works
	/// server-rendered (the controls are inert) and mounted (the engine reduces
	/// them locally).
	public static func body(_ state: State, width: Int?) -> ViewNode {
		Div(class: "sigpad") {
			Element(.canvas, [
				.class(ClassName("sigpad__canvas")),
				.data(name: "webui-gfx", value: "signature"),
				.custom(name: "data-sig-strokes", value: String(state.strokeCount)),
				.custom(name: "width", value: "520"),
				.custom(name: "height", value: "128"),
				.role(.img),
				.aria([.label(state.label)]),
			])
			Div(class: "sigpad__tools") {
				Button("Clear", class: "button button--ghost button--sm", type: .button)
					.islandAction(SignatureAction.clear)
				Button("Undo", class: "button button--ghost button--sm", type: .button)
					.islandAction(SignatureAction.undo)
			}
		}.viewNode
	}

	/// step the pad by one host event: pointer samples become stroke samples.
	public static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {
		guard case .pointer(let sample) = event else { return }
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

	/// paint the pad: one thin rotated rect per segment, pressure-scaled.
	public static func render(_ state: State, host: inout some HostSink) {
		var encoder = DisplayListEncoder()
		draw(state, into: &encoder)
		encoder.finish()
		let bytes = encoder.bytes
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.flushSurface(base, length: buffer.count)
		}
	}

	/// encode every stroke as segments; the pad's ink is one colour.
	private static func draw(_ state: State, into encoder: inout DisplayListEncoder) {
		var all = state.strokes
		if let active = state.active { all.append(active) }
		for stroke in all {
			let samples = stroke.samples
			let widths = stroke.widths()
			guard samples.count > 1 else { continue }
			for index in 1..<samples.count {
				let start = samples[index - 1]
				let end = samples[index]
				let dx = end.x - start.x
				let dy = end.y - start.y
				let length = geometryLength(dx: dx, dy: dy)
				guard length > 0.01 else { continue }
				let angle = geometryAngle(y: dy, x: dx)
				let width = widths[index]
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

	/// the pad's ink.
	private static var signatureInk: RGBA8 {
		RGBA8(r: 28, g: 28, b: 30, a: 255)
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
