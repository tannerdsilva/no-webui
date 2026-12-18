import Testing
import WebUICanvas
import WebUIWire

// the svg sink suite (C8 §2.1): the element vocabulary, number trimming, the
// state stack, clip intersection, text alignment and escaping, and the
// one-call `CanvaRenderer.svg` document door.

@Suite("SVGRenderTests")
struct SVGRenderTests {

	private func rgba(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) -> RGBA8 {
		RGBA8(r: r, g: g, b: b, a: a)
	}

	// MARK: - rects

	@Test func fillRectEmitsExactElement() {
		var context = SVGContext()
		context.fillRect(RectF(x: 10, y: 20.5, width: 30, height: 40.25), color: rgba(255, 0, 0))
		#expect(context.elements == [
			"<rect x=\"10\" y=\"20.5\" width=\"30\" height=\"40.25\" fill=\"rgb(255,0,0)\"/>"
		])
		#expect(context.markup == context.elements.joined())
	}

	@Test func fillRectSkipsTransparentAndDegenerate() {
		var context = SVGContext()
		context.fillRect(RectF(x: 0, y: 0, width: 10, height: 10), color: rgba(10, 20, 30, 0))
		context.fillRect(RectF(x: 0, y: 0, width: 0, height: 10), color: rgba(10, 20, 30))
		context.fillRect(RectF(x: 0, y: 0, width: 10, height: -4), color: rgba(10, 20, 30))
		#expect(context.elements.isEmpty)
		#expect(context.markup.isEmpty)
	}

	@Test func fillRectAlphaAddsFillOpacity() {
		var context = SVGContext()
		context.fillRect(RectF(x: 0, y: 0, width: 4, height: 4), color: rgba(1, 2, 3, 128))
		#expect(context.elements == [
			"<rect x=\"0\" y=\"0\" width=\"4\" height=\"4\" fill=\"rgb(1,2,3)\" fill-opacity=\"0.502\"/>"
		])
	}

	// MARK: - numbers

	@Test func numbersTrimToTwoDecimals() {
		var context = SVGContext()
		context.fillRect(RectF(x: 1.004, y: 2.5, width: 3.333, height: 100), color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<rect x=\"1\" y=\"2.5\" width=\"3.33\" height=\"100\" fill=\"rgb(0,0,0)\"/>"
		])
	}

	@Test func numbersPreserveExponentialFallbackExponent() {
		var context = SVGContext()
		let huge: Float = 1.5e20
		context.fillRect(RectF(x: huge, y: -huge, width: 1, height: 1), color: rgba(0, 0, 0))
		let expected = String(Double(huge))
		#expect(expected.hasSuffix("e+20"))
		#expect(context.elements == [
			"<rect x=\"\(expected)\" y=\"-\(expected)\" width=\"1\" height=\"1\" fill=\"rgb(0,0,0)\"/>"
		])
	}

	@Test func numbersMapNonFiniteAndNegativeZeroToZero() {
		var context = SVGContext()
		context.setTransform(AffineTransform2D(a: 1, b: 0, c: 0, d: 1, tx: .infinity, ty: -0.0))
		context.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<rect x=\"0\" y=\"0\" width=\"1\" height=\"1\" fill=\"rgb(0,0,0)\" transform=\"matrix(1 0 0 1 0 0)\"/>"
		])
	}

	// MARK: - state stack and transform

	@Test func saveSetTransformRestore() {
		var context = SVGContext()
		context.save()
		context.setTransform(AffineTransform2D(a: 2, b: 0, c: 0, d: 2, tx: 10, ty: 20))
		context.fillRect(RectF(x: 0, y: 0, width: 5, height: 5), color: rgba(255, 0, 0))
		context.restore()
		context.fillRect(RectF(x: 1, y: 2, width: 3, height: 4), color: rgba(0, 255, 0))
		#expect(context.elements == [
			"<rect x=\"0\" y=\"0\" width=\"5\" height=\"5\" fill=\"rgb(255,0,0)\" transform=\"matrix(2 0 0 2 10 20)\"/>",
			"<rect x=\"1\" y=\"2\" width=\"3\" height=\"4\" fill=\"rgb(0,255,0)\"/>"
		])
	}

	@Test func restoreOnEmptyStackKeepsFrame() {
		var context = SVGContext()
		context.setTransform(AffineTransform2D(a: 1, b: 0, c: 0, d: 1, tx: 4, ty: 5))
		context.restore()
		context.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<rect x=\"0\" y=\"0\" width=\"1\" height=\"1\" fill=\"rgb(0,0,0)\" transform=\"matrix(1 0 0 1 4 5)\"/>"
		])
	}

	@Test func transformComposesAllSixFields() {
		var context = SVGContext()
		context.setTransform(AffineTransform2D(a: 1.5, b: 0.25, c: -0.25, d: 1.5, tx: -3.5, ty: 7))
		context.fillRect(RectF(x: 0, y: 0, width: 2, height: 2), color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<rect x=\"0\" y=\"0\" width=\"2\" height=\"2\" fill=\"rgb(0,0,0)\" transform=\"matrix(1.5 0.25 -0.25 1.5 -3.5 7)\"/>"
		])
	}

	// MARK: - text

	@Test func fillTextAlignmentAndEscaping() {
		var context = SVGContext()
		context.fillText("left", x: 1, y: 2, size: 12, alignment: .left, color: rgba(0, 0, 0))
		context.fillText("mid", x: 3, y: 4, size: 12, alignment: .center, color: rgba(0, 0, 0))
		context.fillText("right", x: 5, y: 6, size: 12, alignment: .right, color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<text x=\"1\" y=\"2\" font-size=\"12\" text-anchor=\"start\" fill=\"rgb(0,0,0)\">left</text>",
			"<text x=\"3\" y=\"4\" font-size=\"12\" text-anchor=\"middle\" fill=\"rgb(0,0,0)\">mid</text>",
			"<text x=\"5\" y=\"6\" font-size=\"12\" text-anchor=\"end\" fill=\"rgb(0,0,0)\">right</text>"
		])
	}

	@Test func fillTextEscapesXmlMetacharacters() {
		var context = SVGContext()
		context.fillText("a<b>c&d\"e'f", x: 0, y: 0, size: 10, alignment: .left, color: rgba(0, 0, 0))
		#expect(context.elements == [
			"<text x=\"0\" y=\"0\" font-size=\"10\" text-anchor=\"start\" fill=\"rgb(0,0,0)\">a&lt;b&gt;c&amp;d&quot;e&#39;f</text>"
		])
	}

	@Test func fillTextSkipsEmptyAndTransparent() {
		var context = SVGContext()
		context.fillText("", x: 0, y: 0, size: 10, alignment: .left, color: rgba(0, 0, 0))
		context.fillText("hidden", x: 0, y: 0, size: 10, alignment: .left, color: rgba(0, 0, 0, 0))
		#expect(context.elements.isEmpty)
	}

	@Test func fillTextCarriesTransformAndOpacity() {
		var context = SVGContext()
		context.setTransform(AffineTransform2D(a: 1, b: 0, c: 0, d: 1, tx: 10, ty: 0))
		context.fillText("x", x: 1, y: 2, size: 12, alignment: .center, color: rgba(9, 8, 7, 38))
		#expect(context.elements == [
			"<text x=\"1\" y=\"2\" font-size=\"12\" text-anchor=\"middle\" fill=\"rgb(9,8,7)\" fill-opacity=\"0.149\" transform=\"matrix(1 0 0 1 10 0)\">x</text>"
		])
	}

	// MARK: - clip and images

	@Test func clipIntersectsAndRestorePops() {
		var context = SVGContext()
		context.clipRect(RectF(x: 0, y: 0, width: 100, height: 100))
		context.fillRect(RectF(x: 10, y: 10, width: 10, height: 10), color: rgba(0, 0, 0))
		context.fillRect(RectF(x: 200, y: 200, width: 10, height: 10), color: rgba(0, 0, 0))
		context.save()
		context.clipRect(RectF(x: 50, y: 50, width: 100, height: 100))
		context.fillRect(RectF(x: 10, y: 10, width: 10, height: 10), color: rgba(0, 0, 0))
		context.fillRect(RectF(x: 60, y: 60, width: 10, height: 10), color: rgba(0, 0, 0))
		context.restore()
		context.fillRect(RectF(x: 20, y: 20, width: 10, height: 10), color: rgba(0, 0, 0))
		#expect(context.elements.count == 3)
		#expect(context.elements[0] == "<rect x=\"10\" y=\"10\" width=\"10\" height=\"10\" fill=\"rgb(0,0,0)\"/>")
		#expect(context.elements[1] == "<rect x=\"60\" y=\"60\" width=\"10\" height=\"10\" fill=\"rgb(0,0,0)\"/>")
		#expect(context.elements[2] == "<rect x=\"20\" y=\"20\" width=\"10\" height=\"10\" fill=\"rgb(0,0,0)\"/>")
	}

	@Test func disjointClipIntersectionEmitsNothingAndPartialOverlapIsUnclipped() {
		var context = SVGContext()
		context.save()
		context.clipRect(RectF(x: 0, y: 0, width: 50, height: 50))
		context.save()
		context.clipRect(RectF(x: 100, y: 100, width: 20, height: 20))
		context.fillRect(RectF(x: 0, y: 0, width: 5, height: 5), color: rgba(0, 0, 0))
		context.fillText("hidden", x: 1, y: 1, size: 10, alignment: .left, color: rgba(0, 0, 0))
		#expect(context.elements.isEmpty)
		context.restore()
		context.fillRect(RectF(x: -4, y: 0, width: 8, height: 4), color: rgba(255, 0, 0))
		#expect(context.elements == [
			"<rect x=\"-4\" y=\"0\" width=\"8\" height=\"4\" fill=\"rgb(255,0,0)\"/>"
		])
	}

	@Test func fillTextRespectsClipBounds() {
		var context = SVGContext()
		context.clipRect(RectF(x: 0, y: 0, width: 50, height: 50))
		context.fillText("far", x: 400, y: 400, size: 10, alignment: .left, color: rgba(0, 0, 0))
		context.fillText("near", x: 10, y: 20, size: 10, alignment: .left, color: rgba(0, 0, 0))
		#expect(context.elements.count == 1)
		#expect(context.elements[0].contains(">near</text>"))
	}

	@Test func drawImageEmitsNothing() {
		var context = SVGContext()
		context.drawImage(7, src: RectF(x: 0, y: 0, width: 8, height: 8),
			dst: RectF(x: 0, y: 0, width: 4, height: 4))
		context.clipRect(RectF(x: 0, y: 0, width: 10, height: 10))
		context.drawImage(7, src: RectF(x: 0, y: 0, width: 8, height: 8),
			dst: RectF(x: 0, y: 0, width: 4, height: 4))
		#expect(context.elements.isEmpty)
		#expect(context.markup.isEmpty)
	}

	// MARK: - the svg document door

	@Test func svgRootAndDocumentShape() {
		let scene = CanvaScene(count: 3, seed: 7)
		#expect(scene.count == 3)
		let camera = CanvasCamera(viewport: SizeF(width: 320, height: 200))
		let markup = CanvaRenderer.svg(scene: scene, camera: camera, chrome: CanvaChrome(), palette: SurfacePalette(appearance: .light))
		let html = markup.html
		let prefix = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 320 200\" width=\"320\" height=\"200\" preserveAspectRatio=\"xMidYMid meet\""
		#expect(html.hasPrefix(prefix))
		#expect(html.hasSuffix("</svg>"))
		#expect(!html.contains("role=\"img\""))
		#expect(!html.contains("aria-label"))
		#expect(!html.contains("class="))
	}

	@Test func svgClampsViewportToAtLeastOne() {
		let scene = CanvaScene(count: 1, seed: 1)
		let zero = CanvasCamera(viewport: SizeF(width: 0, height: 0))
		let zeroHTML = CanvaRenderer.svg(scene: scene, camera: zero, chrome: CanvaChrome(), palette: SurfacePalette(appearance: .light)).html
		#expect(zeroHTML.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\" width=\"1\" height=\"1\" preserveAspectRatio=\"xMidYMid meet\""))
		let negative = CanvasCamera(viewport: SizeF(width: -50, height: -10))
		let negativeHTML = CanvaRenderer.svg(scene: scene, camera: negative, chrome: CanvaChrome(), palette: SurfacePalette(appearance: .light)).html
		#expect(negativeHTML.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\" width=\"1\" height=\"1\" preserveAspectRatio=\"xMidYMid meet\""))
	}

	@Test func svgAccessibilityLabelOnRootOnly() {
		let scene = CanvaScene(count: 2, seed: 3)
		let camera = CanvasCamera(viewport: SizeF(width: 100, height: 80))
		let markup = CanvaRenderer.svg(
			scene: scene,
			camera: camera,
			chrome: CanvaChrome(),
			palette: SurfacePalette(appearance: .light),
			accessibilityLabel: "Diagram <a&b>"
		)
		let html = markup.html
		#expect(html.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 80\" width=\"100\" height=\"80\" preserveAspectRatio=\"xMidYMid meet\" role=\"img\" aria-label=\"Diagram &lt;a&amp;b&gt;\">"))
		#expect(html.components(separatedBy: "role=\"img\"").count - 1 == 1)
		#expect(html.components(separatedBy: "aria-label").count - 1 == 1)
		#expect(html.hasSuffix("</svg>"))
	}

	@Test func svgIsTheSameFrameAsTheGenericDoor() {
		let scene = CanvaScene(count: 5, seed: 11)
		let camera = CanvasCamera(viewport: SizeF(width: 320, height: 200))
		let chrome = CanvaChrome()
		let palette = SurfacePalette(appearance: .dark)

		var context = SVGContext()
		CanvaRenderer.render(scene: scene, camera: camera, chrome: chrome, palette: palette, into: &context)

		var recording = RecordingGraphicsContext()
		CanvaRenderer.render(scene: scene, camera: camera, chrome: chrome, palette: palette, into: &recording)

		let markup = CanvaRenderer.svg(scene: scene, camera: camera, chrome: chrome, palette: palette)
		let open = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 320 200\" width=\"320\" height=\"200\" preserveAspectRatio=\"xMidYMid meet\">"
		#expect(markup.html == open + context.elements.joined() + "</svg>")
		#expect(context.markup == context.elements.joined())

		var emittedRects = 0
		var emittedImages = 0
		for primitive in recording.primitives {
			switch primitive {
			case let .fillRect(rect, color):
				if color.a != 0, rect.width > 0, rect.height > 0 { emittedRects += 1 }
			case .drawImage:
				emittedImages += 1
			default:
				break
			}
		}
		#expect(emittedRects > 0)
		#expect(context.elements.count == emittedRects)
		#expect(recording.primitives.contains { if case .fillRect = $0 { return true } else { return false } })
		_ = emittedImages
		#expect(!markup.html.contains("<image"))
	}

	@Test func svgReturnsUnsafeMarkupAndFourArgumentSpellingCompiles() {
		let scene = CanvaScene(count: 1, seed: 7)
		let camera = CanvasCamera(viewport: SizeF(width: 64, height: 64))
		let markup: UnsafeMarkup = CanvaRenderer.svg(scene: scene, camera: camera, chrome: CanvaChrome(), palette: SurfacePalette(appearance: .light))
		#expect(markup.html.hasPrefix("<svg "))
	}
}
