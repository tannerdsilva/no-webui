import Testing
import WebUICanvas
import WebUIWire

// the display list's seal (g03).
//
// four promises, each one a regression this slice closes:
//
//   * a sealed frame is inert — a primitive written after `finish()` must not
//     land after the end opcode (f06);
//   * a text run truncated by the u16 byte count must stop on a utf-8 scalar
//     boundary, never mid-scalar (f07);
//   * `flush()` seals the list it ships, so no frame reaches a host without
//     its end opcode;
//   * `DisplayListBuffer` seals every frame it encodes, keeps its capacity
//     across frames, and writes the opaque-background flag bit.
//
// the first three fail against the pre-g03 encoder; they are the proof the
// guards they name are load-bearing rather than decorative.

@Suite struct DisplayListSealingTests {

	private let rect = RectF(x: 1, y: 2, width: 3, height: 4)
	private let color = RGBA8(r: 10, g: 20, b: 30, a: 255)

	@Test func writesAfterFinishAreIgnored() {
		var encoder = DisplayListEncoder()
		encoder.fillRect(rect, color: color)
		encoder.finish()
		let sealed = encoder.bytes
		let sealedCount = encoder.byteCount
		#expect(sealed.last == 0x00)

		// every mutator the protocol exposes, on a sealed frame.
		encoder.save()
		encoder.setTransform(.identity)
		encoder.clipRect(rect)
		encoder.fillRect(rect, color: color)
		encoder.drawImage(1, src: rect, dst: rect)
		encoder.fillText("after the seal", x: 0, y: 0, size: 12, alignment: .left, color: color)
		encoder.restore()
		encoder.finish()

		#expect(encoder.byteCount == sealedCount)
		#expect(encoder.bytes == sealed)
		#expect(encoder.bytes.last == 0x00)
		#expect(encoder.isFinished)
	}

	@Test func fillTextTruncationRespectsUTF8ScalarBoundaries() {
		// 80 000 utf-8 bytes of a two-byte scalar. the u16 length field caps a
		// run at 0xFFFF bytes, which lands *inside* the 32 768th scalar, so an
		// encoder that truncates by byte count splits it.
		let text = String(repeating: "é", count: 40_000)
		#expect(text.utf8.count == 80_000)

		var encoder = DisplayListEncoder()
		encoder.fillText(text, x: 0, y: 0, size: 12, alignment: .left, color: color)

		// header 8 + opcode 1 + x, y, size 12 + alignment 1 + color 4
		let lengthOffset = 8 + 1 + 4 * 3 + 1 + 4
		let length = Int(encoder.bytes[lengthOffset]) | Int(encoder.bytes[lengthOffset + 1]) << 8
		#expect(length == 0xFFFE)

		let start = lengthOffset + 2
		let payload = Array(encoder.bytes[start..<start + length])
		let decoded = String(decoding: payload, as: UTF8.self)
		#expect(encoder.byteCount == start + length)
		#expect(decoded.unicodeScalars.count == 0xFFFE / 2)
		#expect(decoded.unicodeScalars.allSatisfy { $0.value == 0x00E9 })
		#expect(!decoded.unicodeScalars.contains { $0.value == 0xFFFD })
	}

	@Test func flushSealsAnOpenFrame() {
		// the host flush is the documented no-op; what it must not do is ship a
		// stream with no end opcode, so `flush()` seals first.
		var encoder = DisplayListEncoder()
		encoder.fillRect(rect, color: color)
		#expect(!encoder.isFinished)
		encoder.flush()
		#expect(encoder.isFinished)
		#expect(encoder.bytes.last == DisplayListEncoder.Opcode.end.rawValue)
		#expect(encoder.byteCount == 8 + 1 + 16 + 4 + 1)
	}

	@Test func displayListBufferRetainsCapacityAndSealsOpaqueFlag() {
		var buffer = DisplayListBuffer(initialCapacity: 4_096)
		let capacity = buffer.capacity
		#expect(capacity >= 4_096)

		for frame in 0..<50 {
			let written = buffer.encode(opaqueBackground: true) { encoder in
				encoder.fillRect(
					RectF(x: Float(frame), y: 0, width: 10, height: 10),
					color: RGBA8(r: 1, g: 2, b: 3, a: 255)
				)
			}
			// header 8 + opcode 1 + rect 16 + color 4 + end 1
			#expect(written == 30)
			#expect(buffer.byteCount == written)
			#expect(buffer.bytes.count == written)
			#expect(buffer.bytes[5] == 0x01)
			#expect(buffer.bytes.last == 0x00)
			let seen = buffer.withSealedBytes { Array($0) }
			#expect(seen == buffer.bytes)
		}

		// fifty frames of a 30-byte payload never grew the allocation.
		#expect(buffer.capacity == capacity)

		// the flag is per frame, not sticky.
		_ = buffer.encode { encoder in
			encoder.save()
		}
		#expect(buffer.bytes[5] == 0x00)
		#expect(buffer.byteCount == 8 + 1 + 1)

		// a body that seals early cannot append past its own seal: the stray
		// fill lands nowhere, so the frame is exactly the one just written.
		let sealed = buffer.bytes
		_ = buffer.encode { encoder in
			encoder.save()
			encoder.finish()
			encoder.fillRect(rect, color: color)
		}
		#expect(buffer.byteCount == 8 + 1 + 1)
		#expect(buffer.bytes == sealed)
		#expect(buffer.bytes.last == 0x00)
	}
}
