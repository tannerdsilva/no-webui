import Testing
import WebUICanvas

// the pointer frame's u16 sample count (g03).
//
// the wire's `count` field is a u16, so a move carrying more than 65 535
// coalesced samples cannot be expressed. the encoder used to narrow the count
// with `UInt16(samples.count)`, which traps above the limit — a trap kills the
// island, while a refused frame is one dropped event. the guard therefore
// refuses the frame before any length arithmetic or byte write.

@Suite struct CanvaInputGuardTests {

	private func sample() -> CanvaInputFrame.Sample {
		CanvaInputFrame.Sample(x: 1, y: 2, pressure: 0.5)
	}

	@Test func canvaInputEncodeRefusesSampleCountAboveUInt16Max() {
		// cheap to build: the same sample repeated, not 65 536 distinct ones.
		let samples = [CanvaInputFrame.Sample](repeating: sample(), count: Int(UInt16.max) + 1)
		let frame = CanvaInputFrame(op: .move, samples: samples)
		// the buffer is large enough for the declared count, so the refusal can
		// only come from the u16 guard — not from a short buffer.
		var storage = [UInt8](repeating: 0xAA, count: CanvaInputFrame.headerBytes + samples.count * 12)
		let written = storage.withUnsafeMutableBytes { frame.encode(into: $0) }
		#expect(written == 0)
		// refused before a single byte was written.
		#expect(storage.allSatisfy { $0 == 0xAA })
	}

	@Test func canvaInputEncodeStillWritesTheLargestRepresentableFrame() {
		// 65 535 is the largest count a u16 can name, so the limit itself must
		// still encode: the guard may not be over-broad.
		let samples = [CanvaInputFrame.Sample](repeating: sample(), count: Int(UInt16.max))
		let frame = CanvaInputFrame(op: .move, samples: samples)
		var storage = [UInt8](repeating: 0, count: CanvaInputFrame.headerBytes + samples.count * 12)
		let written = storage.withUnsafeMutableBytes { frame.encode(into: $0) }
		#expect(written == CanvaInputFrame.headerBytes + samples.count * 12)
		#expect(storage[0] == CanvaInputOp.move.rawValue)
		let count = Int(storage[26]) | Int(storage[27]) << 8
		#expect(count == Int(UInt16.max))
	}
}
