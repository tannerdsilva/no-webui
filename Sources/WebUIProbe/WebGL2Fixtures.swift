import Foundation
import WebUICanvas
import WebUIWire

// `WebUIProbe --webgl2-fixtures` (D17).
//
// the node probe drives the real chromium webgl2 backend, so its frames must
// be the real encoder's bytes — not a javascript re-implementation of the
// layout that could drift from swift. this mode prints one json object:
// the VideoCore VII profile, the pinned frame header, and every frame the
// probe renders, base64-encoded, with the encoder's own draw-call and
// instance counts.

enum WebGL2Fixtures {

	static func run() {
		let profile = GraphicsCapabilityProfile.videoCoreVII
		var frames: [String] = []
		frames.append(frame("primitives", primitives()))
		frames.append(frame("alpha", alpha()))
		frames.append(frame("many", many()))
		let header = WebGL2Encoder.header(for: profile).map { String(format: "%02x", $0) }.joined()
		let json = """
		{"version":\(WebGL2Encoder.version),\
		"profile":{"name":"\(profile.name)","maxTextureSize":\(profile.maxTextureSize),\
		"maxTextureUnits":\(profile.maxTextureUnits),"maxSamples":\(profile.maxSamples),\
		"maxUniformVectors":\(profile.maxUniformVectors),\
		"maxInstancesPerBatch":\(profile.maxInstancesPerBatch),\
		"instanceStride":\(WebGL2Encoder.instanceStride),\
		"supportsInstancing":\(profile.supportsInstancing),\
		"supportsCompute":\(profile.supportsCompute)},\
		"header":"\(header)","frames":[\(frames.joined(separator: ","))]}
		"""
		print(json)
	}

	private static func frame(_ name: String, _ built: (base64: String, drawCalls: Int, instances: Int)) -> String {
		"{\"name\":\"\(name)\",\"base64\":\"\(built.base64)\",\"drawCalls\":\(built.drawCalls),\"instances\":\(built.instances)}"
	}

	/// the layout proof: solids, a translated instance, two images, and a
	/// clipping scissor.
	private static func primitives() -> (String, Int, Int) {
		do {
			var encoder = try WebGL2Encoder()
			encoder.fillRect(RectF(x: 0, y: 0, width: 100, height: 100),
							 color: RGBA8(r: 220, g: 30, b: 30, a: 255))
			encoder.fillRect(RectF(x: 100, y: 0, width: 100, height: 100),
							 color: RGBA8(r: 30, g: 60, b: 220, a: 255))
			encoder.save()
			encoder.setTransform(.translation(x: 200, y: 100))
			encoder.fillRect(RectF(x: 0, y: 0, width: 50, height: 50),
							 color: RGBA8(r: 20, g: 180, b: 40, a: 255))
			encoder.restore()
			encoder.drawImage(1, src: RectF(x: 0, y: 0, width: 64, height: 64),
							  dst: RectF(x: 300, y: 0, width: 64, height: 64))
			encoder.drawImage(2, src: RectF(x: 0, y: 0, width: 64, height: 64),
							  dst: RectF(x: 364, y: 0, width: 64, height: 64))
			encoder.save()
			encoder.clipRect(RectF(x: 0, y: 100, width: 100, height: 100))
			encoder.fillRect(RectF(x: 0, y: 0, width: 200, height: 200),
							 color: RGBA8(r: 240, g: 200, b: 20, a: 255))
			encoder.restore()
			try encoder.finish()
			return (Data(encoder.bytes).base64EncodedString(), encoder.drawCalls, encoder.instanceCount)
		} catch {
			print("WebUIProbe --webgl2-fixtures: primitives failed: \(error)")
			exit(1)
		}
	}

	/// alpha blending: white under a 50% black instance.
	private static func alpha() -> (String, Int, Int) {
		do {
			var encoder = try WebGL2Encoder()
			encoder.fillRect(RectF(x: 0, y: 0, width: 100, height: 100), color: .white)
			encoder.fillRect(RectF(x: 0, y: 0, width: 50, height: 50),
							 color: RGBA8(r: 0, g: 0, b: 0, a: 128))
			try encoder.finish()
			return (Data(encoder.bytes).base64EncodedString(), encoder.drawCalls, encoder.instanceCount)
		} catch {
			print("WebUIProbe --webgl2-fixtures: alpha failed: \(error)")
			exit(1)
		}
	}

	/// batch splitting: 4097 instances at the profile's 4096-per-batch ceiling.
	private static func many() -> (String, Int, Int) {
		do {
			var encoder = try WebGL2Encoder()
			for index in 0..<4097 {
				let x = Float(index % 200) * 2
				let y = Float(index / 200) * 2
				encoder.fillRect(RectF(x: x, y: y, width: 1, height: 1), color: .white)
			}
			try encoder.finish()
			return (Data(encoder.bytes).base64EncodedString(), encoder.drawCalls, encoder.instanceCount)
		} catch {
			print("WebUIProbe --webgl2-fixtures: many failed: \(error)")
			exit(1)
		}
	}
}
