import WebUIWire

// the graphics context (D7).
//
// one protocol, three sinks. scene, chart and spreadsheet renderers encode
// through `GraphicsContext` and never touch a browser API: the canvas 2d
// encoder writes one contiguous little-endian display list per dirty frame,
// the webgl2 encoder writes the instanced gles3 stream D17 fills in, and the
// recording context is the test double that asserts the primitive sequence.
//
// the protocol is synchronous and value-shaped on purpose. every conformer is
// a struct, so a renderer can hold one in a field and mutate it without a
// class, a lock, or an allocation per primitive.

// MARK: - TextAlignment

/// how a text run anchors to its x coordinate.
///
/// the grid aligns numbers to the right edge of a column and labels to the
/// left; the canvas shim maps these to `textAlign`, so the renderer never
/// needs a text metric to place a run.
public enum TextAlignment: UInt8, Sendable {
	/// the run starts at x.
	case left = 0
	/// the run is centred on x.
	case center = 1
	/// the run ends at x.
	case right = 2
}

// MARK: - GraphicsContext

/// the primitive vocabulary a 2d renderer emits.
///
/// a conformer owns the state stack: ``save`` pushes the current transform and
/// clip, ``restore`` pops them. the stack is implicit in the sink — a display
/// list decoder replays it, a test double records it.
public protocol GraphicsContext {
	/// push the current transform and clip onto the sink's state stack.
	mutating func save()
	/// pop the transform and clip pushed by the matching ``save``.
	mutating func restore()
	/// replace the current transform.
	mutating func setTransform(_ transform: AffineTransform2D)
	/// intersect the current clip with `rect`.
	mutating func clipRect(_ rect: RectF)
	/// fill `rect` with `color` under the current transform and clip.
	mutating func fillRect(_ rect: RectF, color: RGBA8)
	/// draw host image `imageID` from the `src` sub-rect into the `dst` rect.
	mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF)
	/// draw one text run with its baseline centred on `y`.
	///
	/// `x` is the anchor the alignment names: the left edge, the centre, or
	/// the right edge. a sink without a text primitive inherits the no-op
	/// default below, which is the additive-evolution door for an external
	/// conformer — every in-tree sink overrides it.
	mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8)
}

extension GraphicsContext {
	/// the compatibility default: a sink written before text existed keeps
	/// compiling and draws its other primitives; an in-tree sink implements
	/// the requirement.
	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8) {
		_ = text
		_ = x
		_ = y
		_ = size
		_ = alignment
		_ = color
	}
}

// MARK: - ByteWriter

/// a little-endian byte sink shared by the two binary encoders.
///
/// every scalar is written least-significant byte first, floats by their
/// `bitPattern`, so the stream is the same bytes on an arm64 host, an x86
/// host, and wasm32.
struct ByteWriter: Sendable {
	private(set) var bytes: [UInt8]

	init(_ initial: [UInt8] = []) {
		bytes = initial
	}

	mutating func append(_ value: UInt8) {
		bytes.append(value)
	}

	mutating func append(_ value: UInt16) {
		bytes.append(UInt8(truncatingIfNeeded: value))
		bytes.append(UInt8(truncatingIfNeeded: value >> 8))
	}

	mutating func append(_ value: UInt32) {
		bytes.append(UInt8(truncatingIfNeeded: value))
		bytes.append(UInt8(truncatingIfNeeded: value >> 8))
		bytes.append(UInt8(truncatingIfNeeded: value >> 16))
		bytes.append(UInt8(truncatingIfNeeded: value >> 24))
	}

	mutating func append(_ value: Float) {
		append(value.bitPattern)
	}

	mutating func append(_ rect: RectF) {
		append(rect.x)
		append(rect.y)
		append(rect.width)
		append(rect.height)
	}

	mutating func append(_ color: RGBA8) {
		append(color.r)
		append(color.g)
		append(color.b)
		append(color.a)
	}

	mutating func append(_ transform: AffineTransform2D) {
		append(transform.a)
		append(transform.b)
		append(transform.c)
		append(transform.d)
		append(transform.tx)
		append(transform.ty)
	}
}

// MARK: - DisplayListEncoder

/// the canvas 2d sink: one batched little-endian display list per dirty frame.
///
/// the stream is
///
///     header  8 B   magic `WDL1` | version 1 | flags 0 | reserved 0
///     op      1 B   opcode, then its payload
///     ...
///     end     1 B   opcode 0x00
///
/// payloads: `save`/`restore` none; `setTransform` six f32; `clipRect` four
/// f32; `fillRect` four f32 + four u8; `drawImage` one u32 + four f32 src +
/// four f32 dst. ``finish()`` seals the frame with the end opcode and
/// ``reset()`` opens the next one.
public struct DisplayListEncoder: GraphicsContext, Sendable {

	/// the display list's opcodes. the raw values are the wire numbers a
	/// decoder switches on, so they are pinned here rather than derived from
	/// declaration order.
	public enum Opcode: UInt8, Sendable, CaseIterable {
		/// end of frame; a decoder stops here.
		case end = 0x00
		/// push transform + clip.
		case save = 0x01
		/// pop transform + clip.
		case restore = 0x02
		/// six f32: `a, b, c, d, tx, ty`.
		case setTransform = 0x03
		/// four f32: `x, y, width, height`.
		case clipRect = 0x04
		/// four f32 + four u8: rect then `r, g, b, a`.
		case fillRect = 0x05
		/// u32 image id + four f32 src + four f32 dst.
		case drawImage = 0x06
		/// four f32 + u8 alignment + four u8 color + u16 length + utf8 bytes: one
		/// text run. `x`/`y` are the anchor and the vertically centred baseline.
		case fillText = 0x07
	}

	/// the stream magic `WDL1`, version 1, flags 0, reserved 0 — 8 bytes.
	public static let header: [UInt8] = [0x57, 0x44, 0x4C, 0x31, 0x01, 0x00, 0x00, 0x00]

	/// the format version this encoder writes.
	public static let version: UInt8 = 1

	private var writer: ByteWriter

	/// whether ``finish()`` has sealed the frame.
	public private(set) var isFinished: Bool

	public init() {
		writer = ByteWriter(Self.header)
		isFinished = false
	}

	/// the encoded stream so far, header included.
	public var bytes: [UInt8] { writer.bytes }

	/// the encoded byte count, header included.
	public var byteCount: Int { writer.bytes.count }

	public mutating func save() {
		writer.append(Opcode.save.rawValue)
	}

	public mutating func restore() {
		writer.append(Opcode.restore.rawValue)
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		writer.append(Opcode.setTransform.rawValue)
		writer.append(transform)
	}

	public mutating func clipRect(_ rect: RectF) {
		writer.append(Opcode.clipRect.rawValue)
		writer.append(rect)
	}

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		writer.append(Opcode.fillRect.rawValue)
		writer.append(rect)
		writer.append(color)
	}

	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		writer.append(Opcode.drawImage.rawValue)
		writer.append(imageID)
		writer.append(src)
		writer.append(dst)
	}

	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8) {
		let utf8 = Array(text.utf8.prefix(0xFFFF))
		writer.append(Opcode.fillText.rawValue)
		writer.append(x)
		writer.append(y)
		writer.append(size)
		writer.append(alignment.rawValue)
		writer.append(color)
		writer.append(UInt16(utf8.count))
		for byte in utf8 { writer.append(byte) }
	}

	/// append the end opcode; idempotent until ``reset()``.
	public mutating func finish() {
		guard !isFinished else { return }
		writer.append(Opcode.end.rawValue)
		isFinished = true
	}

	/// drop the frame and reopen at the header.
	public mutating func reset() {
		writer = ByteWriter(Self.header)
		isFinished = false
	}

	/// flush the current stream through the one graphics hostcall.
	///
	/// on a host build this is the documented no-op (`WebUIGraphics` answers
	/// with a stub); on wasm it is `webui_gfx.canvas_flush`, one call per
	/// frame. the stream is not copied: the pointer is the array's own buffer.
	public func flush() {
		writer.bytes.withUnsafeBytes { raw in
			WebUIGraphics.flushCanvas(raw.baseAddress, length: raw.count)
		}
	}
}

// MARK: - WebGL2Encoder

/// the webgl2 sink: an instanced gles3 stream header plus one instance record
/// per primitive.
///
/// this is the D7 stub, deliberately: it encodes the stream a D17 backend will
/// consume — the header names the format and marks it instanced, every
/// `fillRect` becomes one quad instance and every `drawImage` one textured
/// quad — and leaves the shader/program pair, the uniform buffer and the
/// instance attributes to D17. the opcode values are distinct from the canvas
/// stream's so a decoder cannot confuse the two.
public struct WebGL2Encoder: GraphicsContext, Sendable {

	/// the gles3 stream's opcodes.
	public enum Opcode: UInt8, Sendable, CaseIterable {
		/// end of frame; a decoder stops here.
		case end = 0x00
		/// push transform + scissor state.
		case pushState = 0x10
		/// pop transform + scissor state.
		case popState = 0x11
		/// six f32: the `mat3` uniform.
		case transform = 0x12
		/// four f32: the scissor rect.
		case scissor = 0x13
		/// four f32 rect + four u8 color: one quad instance.
		case fillQuad = 0x14
		/// u32 texture id + four f32 src + four f32 dst: one textured quad.
		case imageQuad = 0x15
		/// four f32 + u8 alignment + four u8 color + u16 length + utf8: a text
		/// run a D17 glyph-atlas backend will instance.
		case textRun = 0x16
	}

	/// `WGL2`, version 1, the instanced flag set, one reserved byte — 8 bytes.
	public static let header: [UInt8] = [0x57, 0x47, 0x4C, 0x32, 0x01, 0x01, 0x00, 0x00]

	/// the format version this encoder writes.
	public static let version: UInt8 = 1

	private var writer: ByteWriter

	/// whether ``finish()`` has sealed the frame.
	public private(set) var isFinished: Bool

	public init() {
		writer = ByteWriter(Self.header)
		isFinished = false
	}

	/// the encoded stream so far, header included.
	public var bytes: [UInt8] { writer.bytes }

	/// the encoded byte count, header included.
	public var byteCount: Int { writer.bytes.count }

	public mutating func save() {
		writer.append(Opcode.pushState.rawValue)
	}

	public mutating func restore() {
		writer.append(Opcode.popState.rawValue)
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		writer.append(Opcode.transform.rawValue)
		writer.append(transform)
	}

	public mutating func clipRect(_ rect: RectF) {
		writer.append(Opcode.scissor.rawValue)
		writer.append(rect)
	}

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		writer.append(Opcode.fillQuad.rawValue)
		writer.append(rect)
		writer.append(color)
	}

	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		writer.append(Opcode.imageQuad.rawValue)
		writer.append(imageID)
		writer.append(src)
		writer.append(dst)
	}

	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8) {
		let utf8 = Array(text.utf8.prefix(0xFFFF))
		writer.append(Opcode.textRun.rawValue)
		writer.append(x)
		writer.append(y)
		writer.append(size)
		writer.append(alignment.rawValue)
		writer.append(color)
		writer.append(UInt16(utf8.count))
		for byte in utf8 { writer.append(byte) }
	}

	/// append the end opcode; idempotent until ``reset()``.
	public mutating func finish() {
		guard !isFinished else { return }
		writer.append(Opcode.end.rawValue)
		isFinished = true
	}

	/// drop the frame and reopen at the header.
	public mutating func reset() {
		writer = ByteWriter(Self.header)
		isFinished = false
	}
}

// MARK: - RecordingGraphicsContext

/// the test double: every primitive lands in an ordered, equatable log.
///
/// this is the conformance a renderer's tests drive when they want to assert
/// the *sequence* a scene emitted — a save/restore pair, the transform it set,
/// the rect and color it filled — without decoding bytes.
public struct RecordingGraphicsContext: GraphicsContext, Sendable {

	/// one recorded primitive, exactly as the renderer emitted it.
	public enum Primitive: Sendable, Hashable {
		case save
		case restore
		case setTransform(AffineTransform2D)
		case clipRect(RectF)
		case fillRect(RectF, RGBA8)
		case drawImage(imageID: UInt32, src: RectF, dst: RectF)
		case fillText(String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8)
	}

	/// the primitives in emission order.
	public private(set) var primitives: [Primitive] = []

	public init() {}

	public mutating func save() {
		primitives.append(.save)
	}

	public mutating func restore() {
		primitives.append(.restore)
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		primitives.append(.setTransform(transform))
	}

	public mutating func clipRect(_ rect: RectF) {
		primitives.append(.clipRect(rect))
	}

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		primitives.append(.fillRect(rect, color))
	}

	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		primitives.append(.drawImage(imageID: imageID, src: src, dst: dst))
	}

	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: TextAlignment, color: RGBA8) {
		primitives.append(.fillText(text, x: x, y: y, size: size, alignment: alignment, color: color))
	}

	/// drop the log.
	public mutating func reset() {
		primitives.removeAll()
	}
}
