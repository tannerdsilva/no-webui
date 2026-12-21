#if !os(WASI)
import WebUIWire

/// an svg sink for the canvalite renderer: one graphics context over a string
/// element list, so a host page can ship a zoomable svg of the same frame
/// `CanvaRenderer` encodes for the browser.
public struct SVGContext: GraphicsContext, Sendable {

	/// one entry of the state stack: the current transform and clip rect.
	private struct Frame: Sendable {
		var transform: AffineTransform2D = .identity
		var clip: RectF?
	}

	private var stack: [Frame] = []
	private var frame = Frame()

	/// the emitted svg elements in paint order (no root `<svg>` wrapper).
	public private(set) var elements: [String] = []

	/// the elements joined into one string (no root `<svg>` wrapper).
	public var markup: String { elements.joined() }

	public init() {}

	public mutating func save() {
		stack.append(frame)
	}

	public mutating func restore() {
		guard let previous = stack.popLast() else { return }
		frame = previous
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		frame.transform = transform
	}

	public mutating func clipRect(_ rect: RectF) {
		frame.clip = frame.clip.map { $0.intersection(rect) } ?? rect
	}

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		guard color.a != 0, rect.width > 0, rect.height > 0 else { return }
		guard visible(rect) else { return }
		let element = "<rect x=\"\(Self.svgNumber(rect.x))\" y=\"\(Self.svgNumber(rect.y))\""
			+ " width=\"\(Self.svgNumber(rect.width))\" height=\"\(Self.svgNumber(rect.height))\""
			+ Self.fillAttributes(color)
			+ transformAttribute()
			+ "/>"
		elements.append(element)
	}

	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		// image ids name the wasm/host bitmap store and have no url at render
		// time, so an svg frame omits image quads; documented, not silent.
		_ = imageID
		_ = src
		_ = dst
	}

	public mutating func fillText(
		_ text: String, x: Float, y: Float, size: Float,
		alignment: CanvasTextAlignment, color: RGBA8
	) {
		guard color.a != 0, !text.isEmpty else { return }
		let bounds = RectF(
			x: x - size * Float(text.count) * 0.6,
			y: y - size,
			width: size * Float(text.count) * 1.2,
			height: size * 2
		)
		guard visible(bounds) else { return }
		let anchor: String
		switch alignment {
		case .left: anchor = "start"
		case .center: anchor = "middle"
		case .right: anchor = "end"
		}
		let element = "<text x=\"\(Self.svgNumber(x))\" y=\"\(Self.svgNumber(y))\""
			+ " font-size=\"\(Self.svgNumber(size))\" text-anchor=\"\(anchor)\""
			+ Self.fillAttributes(color)
			+ transformAttribute()
			+ ">"
			+ Self.escaped(text)
			+ "</text>"
		elements.append(element)
	}

	// MARK: - internals

	/// whether `bounds` survives the current clip: a disjoint clip drops the
	/// primitive, a partial overlap emits it unclipped (documented limitation).
	private func visible(_ bounds: RectF) -> Bool {
		guard let clip = frame.clip else { return true }
		return clip.intersects(bounds)
	}

	fileprivate static func svgNumber(_ value: Float) -> String {
		guard value.isFinite else { return "0" }
		var text = NumberFormat.fixed(Double(value), decimals: 2)
		// fixed's out-of-range fallback is exponential (String(value)); trimming
		// trailing zeros there would corrupt an exponent such as e+20.
		let isExponential = text.utf8.contains(UInt8(ascii: "e")) || text.utf8.contains(UInt8(ascii: "E"))
		if !isExponential, text.utf8.contains(UInt8(ascii: ".")) {
			while text.hasSuffix("0") { text.removeLast() }
			if text.hasSuffix(".") { text.removeLast() }
		}
		return text == "-0" || text.isEmpty ? "0" : text
	}

	fileprivate static func escaped(_ text: String) -> String {
		var result = ""
		result.reserveCapacity(text.count)
		for character in text {
			switch character {
			case "&": result += "&amp;"
			case "<": result += "&lt;"
			case ">": result += "&gt;"
			case "\"": result += "&quot;"
			case "'": result += "&#39;"
			default: result.append(character)
			}
		}
		return result
	}

	private func transformAttribute() -> String {
		guard frame.transform.isIdentity == false else { return "" }
		let t = frame.transform
		return " transform=\"matrix(\(Self.svgNumber(t.a)) \(Self.svgNumber(t.b))"
			+ " \(Self.svgNumber(t.c)) \(Self.svgNumber(t.d))"
			+ " \(Self.svgNumber(t.tx)) \(Self.svgNumber(t.ty)))\""
	}

	private static func fillAttributes(_ color: RGBA8) -> String {
		var attributes = " fill=\"rgb(\(color.r),\(color.g),\(color.b))\""
		if color.a != 255 {
			attributes += " fill-opacity=\"\(NumberFormat.fixed(Double(color.a) / 255, decimals: 3))\""
		}
		return attributes
	}
}

extension CanvaRenderer {

	/// the whole frame as one svg document. width/height/viewBox come from
	/// `camera.viewport` (each axis clamped to at least 1). with a label the
	/// root carries `role="img" aria-label="…"`; all text is xml-escaped.
	public static func svg(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome = CanvaChrome(),
		palette: SurfacePalette = SurfacePalette(appearance: .light),
		accessibilityLabel: String? = nil
	) -> UnsafeMarkup {
		var context = SVGContext()
		render(scene: scene, camera: camera, chrome: chrome, palette: palette, into: &context)
		let width = SVGContext.svgNumber(max(1, camera.viewport.width))
		let height = SVGContext.svgNumber(max(1, camera.viewport.height))
		var root = "<svg xmlns=\"http://www.w3.org/2000/svg\""
			+ " viewBox=\"0 0 \(width) \(height)\""
			+ " width=\"\(width)\" height=\"\(height)\""
			+ " preserveAspectRatio=\"xMidYMid meet\""
		if let label = accessibilityLabel {
			root += " role=\"img\" aria-label=\"\(SVGContext.escaped(label))\""
		}
		root += ">"
			+ context.elements.joined()
			+ "</svg>"
		return UnsafeMarkup.trusted(root)
	}
}

#if !hasFeature(Embedded)
// MARK: - CanvaSVG

/// a `CanvaRenderer` frame as a view: the rendered `<svg>` document, emitted
/// verbatim at its place in the page.
///
/// the typed door for a host page that ships a static svg of a canvas frame:
/// ``CanvaRenderer/svg(scene:camera:chrome:palette:accessibilityLabel:)``
/// produces the markup (the leaf's trust token) and this view writes it — a
/// page writes `CanvaSVG(scene: scene, camera: camera)` instead of
/// `Raw(board())`.
///
/// host-only: the renderer's svg sink is a host concern, so the embedded
/// build compiles none of this.
public struct CanvaSVG: View {
	/// the rendered svg document, root `<svg>` included.
	public let markup: UnsafeMarkup

	/// one frame as svg, from the renderer's own encoder.
	public init(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome = CanvaChrome(),
		palette: SurfacePalette = SurfacePalette(appearance: .light),
		accessibilityLabel: String? = nil
	) {
		self.markup = CanvaRenderer.svg(
			scene: scene,
			camera: camera,
			chrome: chrome,
			palette: palette,
			accessibilityLabel: accessibilityLabel
		)
	}

	/// the buffer route appends the svg verbatim — the renderer already
	/// escaped its own text — through the framework-internal trust door.
	public func render(into buffer: inout HTMLBuffer) {
		Raw(markup).render(into: &buffer)
	}
}
#endif
#endif
