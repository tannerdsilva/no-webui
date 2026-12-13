import Testing
import WebUICanvas
import WebUIWire

// the webgl2 sink's suite (D17): the frame header, the 64-byte instance
// record, the batch coalescing rules, the profile's typed refusals, the
// src-only texture bound, the post-finish seal, the reused batch/frame
// buffers, and one pinned byte frame — the exact bytes the browser probe
// renders.

@Suite struct WebGL2EncoderTests {

	// MARK: - profile

	@Test func videoCoreVIIProfile() {
		let profile = GraphicsCapabilityProfile.videoCoreVII
		#expect(profile.name == "VideoCore VII")
		#expect(profile.maxTextureSize == 4096)
		#expect(profile.maxTextureUnits == 16)
		#expect(profile.maxSamples == 4)
		#expect(profile.maxUniformVectors == 256)
		#expect(profile.maxInstancesPerBatch == 4096)
		#expect(profile.supportsInstancing)
		#expect(!profile.supportsCompute)
	}

	@Test func frameHeaderCarriesTheProfile() throws {
		let encoder = try WebGL2Encoder()
		#expect(encoder.byteCount == 24)
		#expect(encoder.bytes == [
			0x57, 0x47, 0x4C, 0x32,  // "WGL2"
			0x02,                    // version 2
			0x03,                    // instanced | gles3
			0x40, 0x00,              // instance stride 64
			0x04, 0x00,              // quad vertex count 4
			0x00, 0x10,              // max instances per batch 4096
			0x00, 0x10,              // max texture size 4096
			0x04, 0x00,              // max samples 4
			0x10, 0x00,              // max texture units 16
			0x00, 0x01,              // max uniform vectors 256
			0x00, 0x00, 0x00, 0x00,  // reserved
		])
		#expect(WebGL2Encoder.header == encoder.bytes)
	}

	// MARK: - the pinned frame

	/// one solid and one image under a transform — the smallest frame that
	/// exercises both instance records.
	@Test func pinnedInstancedFrame() throws {
		var encoder = try WebGL2Encoder()
		encoder.setTransform(.translation(x: 10, y: 20))
		encoder.fillRect(RectF(x: 0, y: 0, width: 2, height: 2),
						 color: RGBA8(r: 255, g: 0, b: 0, a: 255))
		encoder.drawImage(7, src: RectF(x: 0, y: 0, width: 8, height: 8),
						  dst: RectF(x: 0, y: 0, width: 4, height: 4))
		try encoder.finish()
		#expect(encoder.byteCount == 178)
		#expect(encoder.drawCalls == 2)
		#expect(encoder.instanceCount == 2)
		#expect(encoder.bytes == [
			0x57, 0x47, 0x4C, 0x32, 0x02, 0x03, 0x40, 0x00,
			0x04, 0x00, 0x00, 0x10, 0x00, 0x10, 0x04, 0x00,
			0x10, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
			// batch: slot 0, solid, one instance
			0x20, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00,
			// transform a, b, tx
			0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20, 0x41,
			// transform c, d, ty
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0xA0, 0x41,
			// rect x, y, width, height
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0x40,
			// color
			0xFF, 0x00, 0x00, 0xFF,
			// source uv
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
			// slot, flags
			0x00, 0x00, 0x00, 0x00,
			// image: slot 1 is host image 7
			0x18, 0x01, 0x00, 0x07, 0x00, 0x00, 0x00,
			// batch: slot 1, textured, one instance
			0x20, 0x01, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00,
			0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20, 0x41,
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0xA0, 0x41,
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x40, 0x00, 0x00, 0x80, 0x40,
			0xFF, 0xFF, 0xFF, 0xFF,
			0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00, 0x41,
			0x01, 0x00, 0x01, 0x00,
			// end
			0x00,
		])
	}

	// MARK: - batching

	@Test func instancesBatchByTexture() throws {
		var encoder = try WebGL2Encoder()
		encoder.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: .white)
		encoder.fillRect(RectF(x: 1, y: 0, width: 1, height: 1), color: .white)
		encoder.drawImage(1, src: RectF(x: 0, y: 0, width: 8, height: 8),
						  dst: RectF(x: 0, y: 0, width: 8, height: 8))
		encoder.drawImage(2, src: RectF(x: 0, y: 0, width: 8, height: 8),
						  dst: RectF(x: 8, y: 0, width: 8, height: 8))
		encoder.fillRect(RectF(x: 2, y: 0, width: 1, height: 1), color: .white)
		try encoder.finish()
		#expect(encoder.drawCalls == 4)
		#expect(encoder.instanceCount == 5)
		// 24 header + 2·7 image + (9 + 2·64) + 3·(9 + 64) + 1 end
		#expect(encoder.byteCount == 395)
	}

	@Test func batchSplitsAtTheProfileCeiling() throws {
		var encoder = try WebGL2Encoder()
		for index in 0..<4097 {
			encoder.fillRect(RectF(x: Float(index % 64), y: Float(index / 64), width: 1, height: 1), color: .white)
		}
		try encoder.finish()
		#expect(encoder.drawCalls == 2)
		#expect(encoder.instanceCount == 4097)
		// 24 header + (9 + 4096·64) + (9 + 64) + 1 end
		#expect(encoder.byteCount == 24 + 9 + 4096 * 64 + 9 + 64 + 1)
	}

	// MARK: - state

	@Test func scissorIsAbsoluteAndIntersected() throws {
		var encoder = try WebGL2Encoder()
		encoder.save()
		encoder.clipRect(RectF(x: 0, y: 0, width: 100, height: 100))
		encoder.fillRect(RectF(x: 0, y: 0, width: 10, height: 10), color: .white)
		encoder.clipRect(RectF(x: 0, y: 0, width: 50, height: 50))
		encoder.fillRect(RectF(x: 0, y: 0, width: 10, height: 10), color: .white)
		encoder.restore()
		try encoder.finish()
		#expect(encoder.drawCalls == 2)
		// 24 + 18 + 73 + 18 + 73 + 18 + 1
		#expect(encoder.byteCount == 225)
		#expect(encoder.bytes[24] == 0x13)
		#expect(encoder.bytes[25] == 1)
		#expect(float(encoder.bytes, 26) == 0)
		#expect(float(encoder.bytes, 38) == 100)
		#expect(encoder.bytes[115] == 0x13)
		#expect(float(encoder.bytes, 117) == 0)
		#expect(float(encoder.bytes, 129) == 50)
		#expect(encoder.bytes[206] == 0x13)
		#expect(encoder.bytes[207] == 0)
	}

	@Test func transformIsBakedPerInstance() throws {
		var encoder = try WebGL2Encoder()
		encoder.save()
		encoder.setTransform(AffineTransform2D(a: 2, b: 0, c: 0, d: 3, tx: 7, ty: 11))
		encoder.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: .white)
		encoder.setTransform(.translation(x: 100, y: 200))
		encoder.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: .white)
		encoder.restore()
		try encoder.finish()
		#expect(encoder.drawCalls == 1)
		#expect(encoder.instanceCount == 2)
		#expect(float(encoder.bytes, 33) == 2)   // first instance a
		#expect(float(encoder.bytes, 49) == 3)   // first instance d
		#expect(float(encoder.bytes, 41) == 7)   // first instance tx
		#expect(float(encoder.bytes, 53) == 11)  // first instance ty
		#expect(float(encoder.bytes, 97) == 1)   // second instance a
		#expect(float(encoder.bytes, 105) == 100)  // second instance tx
	}

	// MARK: - profile enforcement

	@Test func capabilityRequestsAreTypedErrors() {
		let tiny = GraphicsCapabilityProfile(
			name: "tiny", maxTextureSize: 16, maxTextureUnits: 0, maxSamples: 1,
			maxUniformVectors: 4, maxInstancesPerBatch: 4,
			supportsInstancing: true, supportsCompute: false)
		#expect(throws: GraphicsCapabilityError.textureUnitsInsufficient(profile: "tiny", required: 1, limit: 0)) {
			_ = try WebGL2Encoder(profile: tiny)
		}
		let lowUniforms = GraphicsCapabilityProfile(
			name: "low-uniforms", maxTextureSize: 16, maxTextureUnits: 1, maxSamples: 1,
			maxUniformVectors: 4, maxInstancesPerBatch: 4,
			supportsInstancing: true, supportsCompute: false)
		#expect(throws: GraphicsCapabilityError.uniformVectorsInsufficient(
			profile: "low-uniforms", required: WebGL2Encoder.requiredUniformVectors, limit: 4)) {
			_ = try WebGL2Encoder(profile: lowUniforms)
		}
		let noBatch = GraphicsCapabilityProfile(
			name: "no-batch", maxTextureSize: 16, maxTextureUnits: 1, maxSamples: 1,
			maxUniformVectors: 256, maxInstancesPerBatch: 0,
			supportsInstancing: true, supportsCompute: false)
		#expect(throws: GraphicsCapabilityError.instanceBatchInsufficient(profile: "no-batch", limit: 0)) {
			_ = try WebGL2Encoder(profile: noBatch)
		}
		#expect(throws: GraphicsCapabilityError.samplesExceeded(profile: "VideoCore VII", requested: 5, limit: 4)) {
			_ = try WebGL2Encoder(samples: 5)
		}
		let noInstancing = GraphicsCapabilityProfile(
			name: "no-instancing", maxTextureSize: 16, maxTextureUnits: 1, maxSamples: 1,
			maxUniformVectors: 256, maxInstancesPerBatch: 4,
			supportsInstancing: false, supportsCompute: false)
		#expect(throws: GraphicsCapabilityError.instancingUnsupported(profile: "no-instancing")) {
			_ = try WebGL2Encoder(profile: noInstancing)
		}
		#expect(throws: GraphicsCapabilityError.computeUnsupported(profile: "VideoCore VII")) {
			_ = try WebGL2Encoder(requiresCompute: true)
		}
	}

	@Test func textureSizeIsEnforced() throws {
		var encoder = try WebGL2Encoder()
		encoder.drawImage(3, src: RectF(x: 0, y: 0, width: 4097, height: 8),
						  dst: RectF(x: 0, y: 0, width: 8, height: 8))
		#expect(encoder.failure == .textureSizeExceeded(limit: 4096, width: 4097, height: 8))
		#expect(encoder.instanceCount == 0)
		#expect(throws: WebGL2EncodeError.textureSizeExceeded(limit: 4096, width: 4097, height: 8)) {
			try encoder.finish()
		}
		#expect(throws: WebGL2EncodeError.textureSizeExceeded(limit: 4096, width: 4097, height: 8)) {
			try encoder.flush()
		}
	}

	@Test func textureUnitsAreEnforced() throws {
		var encoder = try WebGL2Encoder()
		for id in 0..<17 {
			encoder.drawImage(UInt32(id), src: RectF(x: 0, y: 0, width: 8, height: 8),
							  dst: RectF(x: 0, y: 0, width: 8, height: 8))
		}
		#expect(encoder.failure == .textureUnitsExceeded(limit: 16))
		#expect(encoder.instanceCount == 16)
		#expect(throws: WebGL2EncodeError.textureUnitsExceeded(limit: 16)) {
			try encoder.finish()
		}
	}

	@Test func textIsATypedRefusal() throws {
		var encoder = try WebGL2Encoder()
		encoder.fillText("x", x: 0, y: 0, size: 12, alignment: .left, color: .white)
		#expect(encoder.failure == .textUnsupported)
		#expect(throws: WebGL2EncodeError.textUnsupported) {
			try encoder.finish()
		}
	}

	@Test func resetDropsTheFailure() throws {
		var encoder = try WebGL2Encoder()
		encoder.fillText("x", x: 0, y: 0, size: 12, alignment: .left, color: .white)
		#expect(encoder.failure != nil)
		encoder.reset()
		#expect(encoder.failure == nil)
		#expect(encoder.byteCount == 24)
		encoder.fillRect(.zero, color: .white)
		try encoder.finish()
		#expect(encoder.instanceCount == 1)
	}

	// MARK: - sealing, source bounds, and buffer reuse

	/// a write after `finish()` must not reach the stream (F06): the encoder is
	/// sealed, so late primitives neither count nor grow the frame.
	@Test func writesAfterFinishAreIgnored() throws {
		var encoder = try WebGL2Encoder()
		encoder.fillRect(RectF(x: 0, y: 0, width: 1, height: 1), color: .white)
		try encoder.finish()
		let sealedBytes = encoder.byteCount
		let sealedInstances = encoder.instanceCount
		let sealedDrawCalls = encoder.drawCalls
		#expect(sealedInstances == 1)
		#expect(sealedDrawCalls == 1)
		#expect(encoder.isFinished)

		encoder.fillRect(RectF(x: 2, y: 0, width: 1, height: 1), color: .white)
		encoder.drawImage(9, src: RectF(x: 0, y: 0, width: 4, height: 4),
						  dst: RectF(x: 0, y: 0, width: 4, height: 4))
		encoder.save()
		#expect(encoder.stackDepth == 0)
		encoder.setTransform(.translation(x: 5, y: 5))
		encoder.clipRect(RectF(x: 0, y: 0, width: 1, height: 1))
		encoder.restore()
		encoder.fillText("x", x: 0, y: 0, size: 12, alignment: .left, color: .white)

		#expect(encoder.instanceCount == sealedInstances)
		#expect(encoder.byteCount == sealedBytes)
		#expect(encoder.stackDepth == 0)
		#expect(encoder.failure == nil)

		// a second finish() stays a no-op: no second end opcode, no throw.
		try encoder.finish()
		#expect(encoder.byteCount == sealedBytes)
		#expect(encoder.instanceCount == sealedInstances)
	}

	/// the profile's texture edge bounds the *source* rect only (F11): a small
	/// sprite may legally cover a destination larger than the texture.
	@Test func drawImageAllowsLargeDestinationForSmallSource() throws {
		var encoder = try WebGL2Encoder()
		encoder.drawImage(3, src: RectF(x: 0, y: 0, width: 10, height: 10),
						  dst: RectF(x: 0, y: 0, width: 5000, height: 5000))
		#expect(encoder.failure == nil)
		#expect(encoder.instanceCount == 1)
		try encoder.finish()
		#expect(encoder.instanceCount == 1)

		// the source rect is what the profile caps.
		var overSrc = try WebGL2Encoder()
		overSrc.drawImage(4, src: RectF(x: 0, y: 0, width: 4097, height: 8),
						  dst: RectF(x: 0, y: 0, width: 8, height: 8))
		#expect(overSrc.failure == .textureSizeExceeded(limit: 4096, width: 4097, height: 8))
		#expect(overSrc.instanceCount == 0)
		#expect(throws: WebGL2EncodeError.textureSizeExceeded(limit: 4096, width: 4097, height: 8)) {
			try overSrc.finish()
		}
	}

	/// two frames through one encoder: the batch flush and the frame reset both
	/// reopen their buffers in place, so the second frame is byte-identical to
	/// the first and carries nothing over from it (F16).
	@Test func resetAndBatchFlushRetainCapacity() throws {
		var encoder = try WebGL2Encoder()
		encoder.save()
		#expect(encoder.stackDepth == 1)
		encoder.clipRect(RectF(x: 0, y: 0, width: 32, height: 32))
		encoder.fillRect(RectF(x: 0, y: 0, width: 2, height: 2), color: .white)
		encoder.drawImage(1, src: RectF(x: 0, y: 0, width: 8, height: 8),
						  dst: RectF(x: 0, y: 0, width: 4, height: 4))
		encoder.restore()
		#expect(encoder.stackDepth == 0)
		try encoder.finish()
		let firstFrame = encoder.bytes
		#expect(encoder.instanceCount == 2)
		#expect(encoder.drawCalls == 2)

		encoder.reset()
		#expect(encoder.byteCount == 24)
		#expect(encoder.instanceCount == 0)
		#expect(encoder.drawCalls == 0)
		#expect(encoder.stackDepth == 0)
		#expect(!encoder.isFinished)

		encoder.save()
		#expect(encoder.stackDepth == 1)
		encoder.clipRect(RectF(x: 0, y: 0, width: 32, height: 32))
		encoder.fillRect(RectF(x: 0, y: 0, width: 2, height: 2), color: .white)
		encoder.drawImage(1, src: RectF(x: 0, y: 0, width: 8, height: 8),
						  dst: RectF(x: 0, y: 0, width: 4, height: 4))
		encoder.restore()
		try encoder.finish()
		#expect(encoder.bytes == firstFrame)
		#expect(encoder.instanceCount == 2)
		#expect(encoder.drawCalls == 2)

		// a batch split inside one frame: the flushed batch's buffer is reused
		// for the tail, which must hold exactly the remaining instances.
		let narrow = GraphicsCapabilityProfile(
			name: "narrow", maxTextureSize: 64, maxTextureUnits: 4, maxSamples: 1,
			maxUniformVectors: 8, maxInstancesPerBatch: 2,
			supportsInstancing: true, supportsCompute: false)
		var split = try WebGL2Encoder(profile: narrow)
		for index in 0..<5 {
			split.fillRect(RectF(x: Float(index), y: 0, width: 1, height: 1), color: .white)
		}
		try split.finish()
		#expect(split.drawCalls == 3)
		#expect(split.instanceCount == 5)
		// 24 header + 2 batches of (9 + 2·64) + one of (9 + 64) + 1 end
		#expect(split.byteCount == 24 + 2 * (9 + 2 * 64) + (9 + 64) + 1)
	}

	private func float(_ bytes: [UInt8], _ offset: Int) -> Float {
		Float(bitPattern: UInt32(bytes[offset])
			| UInt32(bytes[offset + 1]) << 8
			| UInt32(bytes[offset + 2]) << 16
			| UInt32(bytes[offset + 3]) << 24)
	}
}
