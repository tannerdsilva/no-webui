import WebUIWire

// the webgl2 sink (D17).
//
// one instanced gles3 draw stream per dirty frame. every primitive becomes a
// 64-byte instance record; contiguous records that share a texture coalesce
// into one `drawArraysInstanced` batch. the stream is gles 3.0 end to end —
// no compute, no es 3.1 entry point, one sampler bound per batch, a bounded
// texture working set — because the raspberry pi 5's VideoCore VII is the
// floor this backend targets.
//
// the profile is enforced here, at encode time. a primitive the profile
// cannot represent sets a typed ``WebGL2EncodeError`` and ``finish()``
// throws: the encoder never truncates an over-budget primitive, drops a
// texture, or ships a frame that silently lost geometry.
//
// buffer layout (all scalars little-endian, floats by bit pattern):
//
//     header   24 B
//       0..4   magic `WGL2`
//       4      version 2
//       5      flags: bit0 instanced, bit1 gles3 — 0x03
//       6..8   instance stride 64 (u16)
//       8..10  quad vertex count 4 (u16)
//       10..12 max instances per batch (u16)
//       12..14 max texture size (u16)
//       14..16 max samples (u16)
//       16..18 max texture units (u16)
//       18..20 max uniform vectors (u16)
//       20..24 reserved 0 (u32)
//
//     op 0x13 scissor   18 B: enable u8, then x/y/width/height f32×4
//     op 0x18 image      7 B: slot u16, then the host image id u32
//     op 0x20 batch      9 B + 64·count: slot u16, flags u16, count u32,
//                        then `count` instance records
//     op 0x00 end        1 B
//
// instance record, 64 B:
//
//       0..12  f32×3  transform a, b, tx
//       12..24 f32×3  transform c, d, ty
//       24..40 f32×4  local rect x, y, width, height
//       40..44 u8×4   color r, g, b, a
//       44..60 f32×4  source rect u0, v0, u1, v1 in texture pixels
//       60..62 u16    texture slot — 0 solid, 1…units an image
//       62..64 u16    flags — bit0 textured
//
// the vertex shader maps the rect corner through the per-instance transform,
// then to clip space with the canvas viewport; the fragment shader samples
// `uTex` at `uv / uTexSize` when the batch is textured and writes the
// instance color otherwise. one texture is bound per batch, so no sampler
// array is indexed dynamically — the es 3.0 restriction that rules out the
// obvious "texture slot per instance" shader.
//
// scissor is device-space and absolute: `save`/`restore`/`setTransform` are
// resolved inside the encoder (the per-instance transform is the live ctm at
// emit time), and only an effective clip change emits a new scissor. a clip
// under a rotated transform is its device-space bounding box — the tier-2
// approximation, documented rather than hidden.
//
// text is not in this backend yet: a glyph atlas is its own slice, so
// `fillText` fails typed instead of silently dropping labels. the canvas 2d
// sink remains the text-capable tier-1 path.

// MARK: - GraphicsCapabilityProfile

/// the gles3 limits a backend is allowed to assume.
///
/// a profile is a floor, not a wish: the encoder refuses to emit a frame that
/// needs more texture units, samples, or uniform vectors than the profile
/// names. every limit is a `UInt16` because the frame header carries each one
/// as a u16 (see ``WebGL2Encoder/header(for:)``): a profile that cannot be
/// written to the wire cannot be constructed, so the header path copies the
/// fields instead of narrowing them. a literal above 65535 is a compile error,
/// not a `SIGTRAP` at encode time. ``videoCoreVII`` is the raspberry pi 5's
/// VideoCore VII + V3D (gles 3.1 hardware, driven through its gles 3.0 core).
public struct GraphicsCapabilityProfile: Sendable, Equatable {

	/// a human-readable name, carried into errors and the frame header.
	public let name: String

	/// the largest texture edge, in pixels.
	public let maxTextureSize: UInt16

	/// the number of texture image units.
	public let maxTextureUnits: UInt16

	/// the largest supported multisample count.
	public let maxSamples: UInt16

	/// the vertex uniform budget, in vec4 slots.
	public let maxUniformVectors: UInt16

	/// the largest instance count one draw call may carry.
	public let maxInstancesPerBatch: UInt16

	/// whether instanced draws are available.
	public let supportsInstancing: Bool

	/// whether compute shaders are available.
	public let supportsCompute: Bool

	public init(
		name: String,
		maxTextureSize: UInt16,
		maxTextureUnits: UInt16,
		maxSamples: UInt16,
		maxUniformVectors: UInt16,
		maxInstancesPerBatch: UInt16,
		supportsInstancing: Bool,
		supportsCompute: Bool
	) {
		self.name = name
		self.maxTextureSize = maxTextureSize
		self.maxTextureUnits = maxTextureUnits
		self.maxSamples = maxSamples
		self.maxUniformVectors = maxUniformVectors
		self.maxInstancesPerBatch = maxInstancesPerBatch
		self.supportsInstancing = supportsInstancing
		self.supportsCompute = supportsCompute
	}

	/// the raspberry pi 5 gpu: gles 3.1 via its gles 3.0 core.
	///
	/// measured against the shipped V3D driver on the Pi 5 (S1): 16 texture
	/// image units, 4096 texture edge, 4× msaa, 256 vertex uniform vectors.
	/// compute exists only at es 3.1 and is not part of the tier-2 contract,
	/// so it stays false and the encoder has no compute path to reach.
	public static let videoCoreVII = GraphicsCapabilityProfile(
		name: "VideoCore VII",
		maxTextureSize: 4096,
		maxTextureUnits: 16,
		maxSamples: 4,
		maxUniformVectors: 256,
		maxInstancesPerBatch: 4096,
		supportsInstancing: true,
		supportsCompute: false
	)
}

// MARK: - errors

/// a capability request the profile cannot satisfy, raised at encoder init.
///
/// the payloads are `Int` diagnostics rather than the profile's wire-width
/// `UInt16`: an error names a count a caller compares against, and widening a
/// `UInt16` is infallible.
public enum GraphicsCapabilityError: Error, Equatable, Sendable {
	/// the caller asked for compute on a profile without it.
	case computeUnsupported(profile: String)
	/// the profile has no instanced draws.
	case instancingUnsupported(profile: String)
	/// the encoder's single texture binding needs more units than the profile.
	case textureUnitsInsufficient(profile: String, required: Int, limit: Int)
	/// the profile cannot carry one quad instance in a batch.
	case instanceBatchInsufficient(profile: String, limit: Int)
	/// the shader pair needs more uniform vectors than the profile.
	case uniformVectorsInsufficient(profile: String, required: Int, limit: Int)
	/// the requested msaa sample count exceeds the profile.
	case samplesExceeded(profile: String, requested: Int, limit: Int)
}

/// a primitive the gles3 stream cannot represent within the profile.
///
/// these are recorded on the encoder and rethrown by ``WebGL2Encoder/finish()``
/// and ``WebGL2Encoder/flush()``: a failed frame is never silently short.
public enum WebGL2EncodeError: Error, Equatable, Sendable {
	/// an image rect is larger than the profile's texture edge.
	case textureSizeExceeded(limit: Int, width: Float, height: Float)
	/// the frame names more images than the profile has texture units.
	case textureUnitsExceeded(limit: Int)
	/// this backend has no glyph atlas yet.
	case textUnsupported
}

// MARK: - WebGL2Encoder

/// the webgl2 sink: an instanced gles3 stream, one batch per texture run.
public struct WebGL2Encoder: GraphicsContext, Sendable {

	/// the stream's opcodes. the raw values are the wire numbers a decoder
	/// switches on.
	public enum Opcode: UInt8, Sendable, CaseIterable {
		/// end of frame; a decoder stops here.
		case end = 0x00
		/// device-space scissor: `enable u8` + four f32.
		case scissor = 0x13
		/// bind a texture slot to a host image: `slot u16` + `image id u32`.
		case image = 0x18
		/// one instanced draw: `slot u16` + `flags u16` + `count u32` +
		/// `count` × 64-byte instances.
		case batch = 0x20
	}

	/// the byte size of one instance record.
	public static let instanceStride: UInt16 = 64

	/// the vertices one quad expands to (a triangle strip).
	public static let quadVertexCount: UInt16 = 4

	/// the uniform vectors the shader pair declares: viewport, texture size,
	/// textured flag and padding, rounded up to a vec4 count.
	public static let requiredUniformVectors = 8

	/// the format version this encoder writes.
	public static let version: UInt8 = 2

	/// the default frame header: the VideoCore VII profile.
	public static var header: [UInt8] { header(for: .videoCoreVII) }

	/// the frame header for `profile` — the limits travel with the frame so a
	/// client can refuse a stream encoded for a hotter gpu.
	///
	/// every field but the magic, the version, the flags and the reserved word
	/// is a u16 the profile already holds, so nothing on this path narrows.
	public static func header(for profile: GraphicsCapabilityProfile) -> [UInt8] {
		var writer = ByteWriter([0x57, 0x47, 0x4C, 0x32, version, 0x03])
		writer.append(instanceStride)
		writer.append(quadVertexCount)
		writer.append(profile.maxInstancesPerBatch)
		writer.append(profile.maxTextureSize)
		writer.append(profile.maxSamples)
		writer.append(profile.maxTextureUnits)
		writer.append(profile.maxUniformVectors)
		writer.append(UInt32(0))
		return writer.bytes
	}

	/// the profile this encoder enforces.
	public let profile: GraphicsCapabilityProfile

	/// the requested msaa sample count, checked against the profile.
	public let samples: UInt16

	/// the first typed failure this frame hit, if any.
	public private(set) var failure: WebGL2EncodeError?

	/// the batches emitted so far — one instanced draw each.
	public private(set) var drawCalls = 0

	/// the instances emitted so far, pending batch included.
	public var instanceCount: Int { flushedInstances + pendingCount }

	private var flushedInstances = 0

	/// whether ``finish()`` has sealed the frame.
	public private(set) var isFinished = false

	/// the frame stream. reopened in place by ``reset()`` so the backing store
	/// is bought once per encoder, not once per frame.
	private var writer: FrameByteWriter

	/// the header bytes ``reset()`` reopens the stream with.
	private let frameHeader: [UInt8]

	/// the live transform; baked into each instance at emit time.
	private var ctm: AffineTransform2D = .identity

	/// the live clip in device space, or nil for "no clip".
	private var clip: RectF?

	/// the clip the stream most recently declared.
	private var emittedClip: ClipState = .disabled

	/// saved `(transform, clip)` pairs.
	private var stateStack: [(AffineTransform2D, RectF?)] = []

	/// the depth of the saved-state stack — a balanced `save`/`restore` pair
	/// leaves it at zero, and a sink that silently drops a `restore` shows up
	/// here.
	public var stackDepth: Int { stateStack.count }

	/// pending instance bytes and their batch key.
	private var pending = FrameByteWriter()

	private var pendingCount = 0

	private var pendingSlot: UInt16 = 0

	private var pendingTextured = false

	/// the image id → texture slot map for this frame. slot 0 is solid.
	private var imageSlots: [UInt32: UInt16] = [:]

	/// the clip as the stream sees it.
	private enum ClipState: Equatable {
		case disabled
		case rect(RectF)
	}

	/// open a frame for `profile`, requesting `samples` msaa and, optionally,
	/// compute.
	///
	/// throws ``GraphicsCapabilityError`` when the request exceeds the
	/// profile — the capability check is part of encoding, not a caller
	/// convention.
	public init(
		profile: GraphicsCapabilityProfile = .videoCoreVII,
		samples: UInt16 = 1,
		requiresCompute: Bool = false
	) throws {
		guard profile.supportsInstancing else {
			throw GraphicsCapabilityError.instancingUnsupported(profile: profile.name)
		}
		guard !requiresCompute || profile.supportsCompute else {
			throw GraphicsCapabilityError.computeUnsupported(profile: profile.name)
		}
		guard profile.maxTextureUnits >= 1 else {
			throw GraphicsCapabilityError.textureUnitsInsufficient(
				profile: profile.name, required: 1, limit: Int(profile.maxTextureUnits))
		}
		guard profile.maxInstancesPerBatch >= 1 else {
			throw GraphicsCapabilityError.instanceBatchInsufficient(
				profile: profile.name, limit: Int(profile.maxInstancesPerBatch))
		}
		guard Int(profile.maxUniformVectors) >= Self.requiredUniformVectors else {
			throw GraphicsCapabilityError.uniformVectorsInsufficient(
				profile: profile.name,
				required: Self.requiredUniformVectors,
				limit: Int(profile.maxUniformVectors))
		}
		guard samples >= 1, samples <= profile.maxSamples else {
			throw GraphicsCapabilityError.samplesExceeded(
				profile: profile.name, requested: Int(samples), limit: Int(profile.maxSamples))
		}
		let header = Self.header(for: profile)
		self.profile = profile
		self.samples = samples
		self.frameHeader = header
		self.writer = FrameByteWriter(header)
	}

	/// the encoded stream so far, header included.
	public var bytes: [UInt8] { writer.bytes }

	/// the encoded byte count, header included.
	public var byteCount: Int { writer.bytes.count }

	// MARK: state

	public mutating func save() {
		guard failure == nil, !isFinished else { return }
		stateStack.append((ctm, clip))
	}

	public mutating func restore() {
		guard failure == nil, !isFinished, let saved = stateStack.popLast() else { return }
		ctm = saved.0
		clip = saved.1
		syncClip()
	}

	public mutating func setTransform(_ transform: AffineTransform2D) {
		guard failure == nil, !isFinished else { return }
		ctm = transform
	}

	/// intersect the current clip with `rect`, mapped through the live
	/// transform into device space.
	public mutating func clipRect(_ rect: RectF) {
		guard failure == nil, !isFinished else { return }
		let device = deviceBounds(rect)
		clip = clip.map { $0.intersection(device) } ?? device
		syncClip()
	}

	// MARK: primitives

	public mutating func fillRect(_ rect: RectF, color: RGBA8) {
		guard failure == nil, !isFinished else { return }
		appendInstance(rect: rect, color: color, source: .zero, slot: 0, textured: false)
	}

	/// draw host image `imageID` from `src` into `dst`.
	///
	/// only `src` is bounded by the profile: it indexes the texture, whose
	/// largest edge is `maxTextureSize`, while `dst` is geometry the vertex
	/// stage scales to — a 10 px sprite may legally cover the whole viewport.
	public mutating func drawImage(_ imageID: UInt32, src: RectF, dst: RectF) {
		guard failure == nil, !isFinished else { return }
		guard !src.isEmpty, !dst.isEmpty else { return }
		let limit = Float(profile.maxTextureSize)
		if src.x < 0 || src.y < 0 || src.maxX > limit || src.maxY > limit {
			fail(.textureSizeExceeded(limit: Int(profile.maxTextureSize),
									  width: src.maxX,
									  height: src.maxY))
			return
		}
		let slot: UInt16
		if let existing = imageSlots[imageID] {
			slot = existing
		} else {
			// one sampler per batch, rebound between batches — the profile's
			// texture units bound the frame's distinct-image working set.
			let next = imageSlots.count + 1
			guard next <= Int(profile.maxTextureUnits), let fresh = UInt16(exactly: next) else {
				fail(.textureUnitsExceeded(limit: Int(profile.maxTextureUnits)))
				return
			}
			slot = fresh
			imageSlots[imageID] = slot
			flushBatch()
			writer.append(Opcode.image.rawValue)
			writer.append(slot)
			writer.append(imageID)
		}
		appendInstance(rect: dst, color: .white, source: src, slot: slot, textured: true)
	}

	/// no glyph atlas in this backend: fail the frame typed rather than drop a
	/// label silently.
	public mutating func fillText(_ text: String, x: Float, y: Float, size: Float, alignment: CanvasTextAlignment, color: RGBA8) {
		guard failure == nil, !isFinished else { return }
		_ = text
		_ = x
		_ = y
		_ = size
		_ = alignment
		_ = color
		fail(.textUnsupported)
	}

	// MARK: sealing

	/// flush the pending batch, append the end opcode, and rethrow any typed
	/// failure the frame collected.
	public mutating func finish() throws {
		guard !isFinished else {
			if let failure { throw failure }
			return
		}
		flushBatch()
		writer.append(Opcode.end.rawValue)
		isFinished = true
		if let failure { throw failure }
	}

	/// seal (if needed) and flush through the graphics hostcall.
	public mutating func flush() throws {
		if !isFinished { try finish() }
		if let failure { throw failure }
		writer.bytes.withUnsafeBytes { raw in
			WebUIGraphics.flushCanvas(raw.baseAddress, length: raw.count)
		}
	}

	/// drop the frame and reopen at the header.
	///
	/// the stream and the pending batch are reopened in place
	/// (`keepingCapacity: true`), so a 60 Hz loop on the pi 5 pays the
	/// allocation once instead of once per frame and once per batch.
	public mutating func reset() {
		writer.removeAll(keepingCapacity: true)
		writer.append(contentsOf: frameHeader)
		ctm = .identity
		clip = nil
		emittedClip = .disabled
		stateStack.removeAll(keepingCapacity: true)
		pending.removeAll(keepingCapacity: true)
		pendingCount = 0
		pendingSlot = 0
		pendingTextured = false
		imageSlots.removeAll(keepingCapacity: true)
		failure = nil
		drawCalls = 0
		flushedInstances = 0
		isFinished = false
	}

	// MARK: encoding

	private mutating func fail(_ error: WebGL2EncodeError) {
		if failure == nil { failure = error }
	}

	/// a little-endian byte sink that reopens in place.
	///
	/// the display list's `ByteWriter` (`GraphicsContext.swift`) is built to be
	/// replaced on every reopen — its backing array's setter is private to that
	/// file, so a `keepingCapacity` clear cannot live there. this sink writes
	/// the same wire encoding and adds the one door this encoder needs: a
	/// `removeAll(keepingCapacity:)` that keeps the allocation, which is what a
	/// 60 Hz frame on the pi 5 would otherwise pay per batch and per frame.
	private struct FrameByteWriter: Sendable {
		private(set) var bytes: [UInt8]

		init(_ initial: [UInt8] = []) {
			bytes = initial
		}

		mutating func removeAll(keepingCapacity: Bool) {
			bytes.removeAll(keepingCapacity: keepingCapacity)
		}

		mutating func append(_ value: UInt8) {
			bytes.append(value)
		}

		mutating func append(contentsOf values: [UInt8]) {
			bytes.append(contentsOf: values)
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
	}

	private mutating func appendInstance(rect: RectF, color: RGBA8, source: RectF, slot: UInt16, textured: Bool) {
		if pendingCount > 0 && (pendingTextured != textured || pendingSlot != slot) {
			flushBatch()
		}
		if pendingCount == Int(profile.maxInstancesPerBatch) { flushBatch() }
		pendingSlot = slot
		pendingTextured = textured
		pending.append(ctm.a)
		pending.append(ctm.b)
		pending.append(ctm.tx)
		pending.append(ctm.c)
		pending.append(ctm.d)
		pending.append(ctm.ty)
		pending.append(rect)
		pending.append(color)
		pending.append(source)
		pending.append(slot)
		pending.append(textured ? UInt16(1) : UInt16(0))
		pendingCount += 1
	}

	private mutating func flushBatch() {
		guard pendingCount > 0 else { return }
		writer.append(Opcode.batch.rawValue)
		writer.append(pendingSlot)
		writer.append(pendingTextured ? UInt16(1) : UInt16(0))
		writer.append(UInt32(pendingCount))
		writer.append(contentsOf: pending.bytes)
		drawCalls += 1
		flushedInstances += pendingCount
		pending.removeAll(keepingCapacity: true)
		pendingCount = 0
	}

	private mutating func syncClip() {
		let next: ClipState
		if let clip, clip.width > 0, clip.height > 0 {
			next = .rect(clip)
		} else if clip != nil {
			next = .rect(RectF(x: 0, y: 0, width: 0, height: 0))
		} else {
			next = .disabled
		}
		guard next != emittedClip else { return }
		flushBatch()
		writer.append(Opcode.scissor.rawValue)
		switch next {
		case .disabled:
			writer.append(UInt8(0))
			writer.append(RectF.zero)
		case .rect(let rect):
			writer.append(UInt8(1))
			writer.append(rect)
		}
		emittedClip = next
	}

	/// the device-space bounding box of `rect` under the live transform.
	private func deviceBounds(_ rect: RectF) -> RectF {
		let corners = [
			ctm.applying(to: PointF(x: rect.x, y: rect.y)),
			ctm.applying(to: PointF(x: rect.maxX, y: rect.y)),
			ctm.applying(to: PointF(x: rect.x, y: rect.maxY)),
			ctm.applying(to: PointF(x: rect.maxX, y: rect.maxY)),
		]
		var minX = corners[0].x
		var minY = corners[0].y
		var maxX = corners[0].x
		var maxY = corners[0].y
		for corner in corners.dropFirst() {
			minX = min(minX, corner.x)
			minY = min(minY, corner.y)
			maxX = max(maxX, corner.x)
			maxY = max(maxY, corner.y)
		}
		return RectF(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
	}
}
