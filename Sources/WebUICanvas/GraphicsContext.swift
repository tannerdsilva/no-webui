import WebUIWire

// the graphics context (D7).
//
// one protocol, three sinks. scene, chart and spreadsheet renderers encode
// through `GraphicsContext` and never touch a browser API: the canvas 2d
// encoder writes one contiguous little-endian display list per dirty frame,
// the webgl2 encoder (`WebGL2Encoder.swift`) writes a gles3 instanced stream
// under the VideoCore VII profile, and the recording context is the test
// double that asserts the primitive sequence.
//
// the protocol is synchronous and value-shaped on purpose. every conformer is
// a struct, so a renderer can hold one in a field and mutate it without a
// class, a lock, or an allocation per primitive.

// MARK: - CanvasTextAlignment

/// how a text run anchors to its x coordinate.
///
/// the grid aligns numbers to the right edge of a column and labels to the
/// left; the canvas shim maps these to `textAlign`, so the renderer never
/// needs a text metric to place a run.
///
/// `CanvasTextAlignment` rather than `TextAlignment`: the DOM side's
/// `WebUI.TextAlignment` also carries `justify`, and a file that imports both
/// modules would otherwise have to qualify every use.
public enum CanvasTextAlignment: UInt8, Sendable {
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
	mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8)
}

extension GraphicsContext {
	/// the compatibility default: a sink written before text existed keeps
	/// compiling and draws its other primitives; an in-tree sink implements
	/// the requirement.
	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8) {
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

	/// the buffer's allocated capacity in bytes.
	var capacity: Int { bytes.capacity }

	/// reserve at least `minimum` bytes so a steady-state frame reuses the
	/// allocation instead of growing into a new one.
	mutating func reserveCapacity(_ minimum: Int) {
		bytes.reserveCapacity(minimum)
	}

	/// drop the buffered bytes and reopen the stream at `header`.
	///
	/// capacity is kept by default: a frame buffer is reset every frame, and
	/// a wasm island's steady state is the frame that reallocates nothing.
	mutating func reset(keepingCapacity: Bool, header: [UInt8]) {
		bytes.removeAll(keepingCapacity: keepingCapacity)
		bytes.append(contentsOf: header)
	}

	mutating func append(_ value: UInt8) {
		bytes.append(value)
	}

	mutating func append(contentsOf values: [UInt8]) {
		bytes.append(contentsOf: values)
	}

	/// append a u16 byte count, then the longest utf-8 prefix of `utf8` that
	/// fits in `limit` bytes without splitting a scalar.
	///
	/// a text run is length-prefixed by a u16, so a longer run must truncate —
	/// and truncating at an arbitrary byte hands the decoder invalid utf-8,
	/// which it can only answer with a replacement glyph. the prefix therefore
	/// backs off continuation bytes (`0b10xxxxxx`) until it ends on a lead or
	/// ascii byte. the run is appended straight into the array: no temporary
	/// copy of the (up to 64 KiB) text on every frame.
	mutating func append(utf8Slice utf8: String.UTF8View, limit: Int) {
		var count = Swift.min(utf8.count, limit)
		var boundary = utf8.endIndex
		if count < utf8.count {
			boundary = utf8.index(utf8.startIndex, offsetBy: count)
			// a continuation byte *at* the boundary belongs to a scalar that
			// started before it, so walk back to that scalar's lead byte.
			while boundary > utf8.startIndex, utf8[boundary] & 0xC0 == 0x80 {
				boundary = utf8.index(before: boundary)
				count -= 1
			}
		}
		append(UInt16(count))
		bytes.append(contentsOf: utf8[utf8.startIndex..<boundary])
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
///     header  8 B   magic `WDL1` | version 1 | flags | reserved 0
///     op      1 B   opcode, then its payload
///     ...
///     end     1 B   opcode 0x00
///
/// payloads: `save`/`restore` none; `setTransform` six f32; `clipRect` four
/// f32; `fillRect` four f32 + four u8; `drawImage` one u32 + four f32 src +
/// four f32 dst. ``finish()`` seals the frame with the end opcode and
/// ``reset()`` opens the next one.
///
/// flags: bit 0 is `opaqueBackground` — the frame paints a surface with no
/// transparency, so a compositor may skip the blend. every other bit is
/// reserved and written 0.
///
/// a sealed frame is inert: every primitive is a no-op once ``finish()`` has
/// run, so a render path cannot append a primitive after the end opcode and
/// ship a stream whose tail a decoder reads as payload.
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

	/// the 8-byte header with the flags byte set for `opaqueBackground`.
	///
	/// the additive overload leaves ``header`` — the constant every existing
	/// call site reads — exactly as it was; a frame that declares an opaque
	/// surface sets bit 0 and nothing else.
	public static func header(opaqueBackground: Bool = false) -> [UInt8] {
		[0x57, 0x44, 0x4C, 0x31, version, opaqueBackground ? 0x01 : 0x00, 0x00, 0x00]
	}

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

	/// the buffer's allocated capacity in bytes, kept across ``reset``.
	public var capacity: Int { writer.capacity }

	/// reserve at least `minimum` bytes so a frame of that size never grows
	/// the buffer mid-encode.
	public mutating func reserveCapacity(_ minimum: Int) {
		writer.reserveCapacity(minimum)
	}

	public mutating func save() {
		guard !isFinished else { return }
		writer.append(Opcode.save.rawValue)
	}

	public mutating func restore() {
		guard !isFinished else { return }
		writer.append(Opcode.restore.rawValue)
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		guard !isFinished else { return }
		writer.append(Opcode.setTransform.rawValue)
		writer.append(transform)
	}

	public mutating func clipRect(_ rect: RectF) {
		guard !isFinished else { return }
		writer.append(Opcode.clipRect.rawValue)
		writer.append(rect)
	}

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		guard !isFinished else { return }
		writer.append(Opcode.fillRect.rawValue)
		writer.append(rect)
		writer.append(color)
	}

	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		guard !isFinished else { return }
		writer.append(Opcode.drawImage.rawValue)
		writer.append(imageID)
		writer.append(src)
		writer.append(dst)
	}

	/// one text run: the anchor, the size, the alignment, the colour, then the
	/// utf-8 payload length-prefixed by its u16 byte count.
	///
	/// a run longer than the u16 count can name is truncated on a scalar
	/// boundary, so the decoder never answers a split scalar with U+FFFD; the
	/// payload is appended in place rather than through a temporary array.
	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8) {
		guard !isFinished else { return }
		writer.append(Opcode.fillText.rawValue)
		writer.append(x)
		writer.append(y)
		writer.append(size)
		writer.append(alignment.rawValue)
		writer.append(color)
		writer.append(utf8Slice: text.utf8, limit: 0xFFFF)
	}

	/// append the end opcode; idempotent until ``reset``.
	public mutating func finish() {
		guard !isFinished else { return }
		writer.append(Opcode.end.rawValue)
		isFinished = true
	}

	/// drop the frame and reopen at the header, keeping the buffer capacity.
	public mutating func reset(opaqueBackground: Bool = false) {
		writer.reset(keepingCapacity: true, header: Self.header(opaqueBackground: opaqueBackground))
		isFinished = false
	}

	/// seal the frame, then flush the current stream through the one graphics
	/// hostcall.
	///
	/// on a host build this is the documented no-op (`WebUIGraphics` answers
	/// with a stub); on wasm it is `webui_gfx.canvas_flush`, one call per
	/// frame. the stream is not copied: the pointer is the array's own buffer.
	///
	/// sealing is part of flushing because a display list is only meaningful
	/// complete: the end opcode is what tells a decoder where the last payload
	/// stops. ``finish`` is idempotent, so a caller that already sealed the
	/// frame — every in-tree render path does — ships the same bytes.
	public mutating func flush() {
		finish()
		writer.bytes.withUnsafeBytes { raw in
			WebUIGraphics.flushCanvas(raw.baseAddress, length: raw.count)
		}
	}
}

// MARK: - DisplayListBuffer

/// a reusable display-list buffer whose `encode` closure seals deterministically.
///
/// ``DisplayListEncoder`` is a value type, so a render path can hold one, hand
/// it to a body, and still write to it afterwards — each write is a silent
/// no-op now, but the shape allows "half a frame plus a stray primitive". this
/// wrapper removes the shape: ``encode`` opens the frame at the header, runs the
/// body, and seals it, so the bytes a caller can reach always end in the end
/// opcode. the allocation is kept across frames, which is the wasm win — a
/// steady-state frame never reallocates.
///
/// the buffer is deliberately not generic and holds ``DisplayListEncoder``
/// directly: the four graphics islands each pay for whatever this type
/// instantiates, and a generic wrapper over a sequence would specialize a
/// second copy of the encoder's append path in every one of them.
public struct DisplayListBuffer: Sendable {
	private var encoder: DisplayListEncoder

	/// open the buffer with at least `initialCapacity` bytes reserved.
	public init(initialCapacity: Int = 0) {
		encoder = DisplayListEncoder()
		encoder.reserveCapacity(initialCapacity)
	}

	/// the buffer's allocated capacity in bytes, kept across frames.
	public var capacity: Int { encoder.capacity }

	/// the sealed frame's byte count, header included.
	public var byteCount: Int { encoder.byteCount }

	/// the sealed frame's bytes, header included.
	public var bytes: [UInt8] { encoder.bytes }

	/// open a frame, run `body`, seal it, and answer its byte count.
	///
	/// the encoder handed to `body` is the buffer's own, reset to the header
	/// first; `body` cannot leave it unsealed, and a write it attempts after
	/// its own ``DisplayListEncoder/finish()`` is ignored.
	@discardableResult
	public mutating func encode(
		opaqueBackground: Bool = false,
		_ body: (inout DisplayListEncoder) -> Void
	) -> Int {
		encoder.reset(opaqueBackground: opaqueBackground)
		body(&encoder)
		encoder.finish()
		return encoder.byteCount
	}

	/// run `body` over the sealed frame's bytes without copying them.
	public func withSealedBytes<R>(_ body: (UnsafeBufferPointer<UInt8>) throws -> R) rethrows -> R {
		try encoder.bytes.withUnsafeBufferPointer(body)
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
		case fillText(String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8)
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

	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8) {
		primitives.append(.fillText(text, x: x, y: y, size: size, alignment: alignment, color: color))
	}

	/// drop the log.
	public mutating func reset() {
		primitives.removeAll()
	}
}
