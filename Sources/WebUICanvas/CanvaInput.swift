import WebUIWire

// the canvalite pointer frame (d8).
//
// the client's gfx shim owns the pointer pipeline: it captures the pointer,
// reads `getCoalescedEvents()`, and folds a whole pointer move — every
// coalesced sample, the stylus pressure and tilt — into one binary frame. this
// file is the decoder, and it is deliberately the only place the layout lives:
//
//     op        u8      one of `CanvaInputOp`
//     flags     u8      bit0 pen, bit1 coalesced, bit2 shift, bit3 primary
//     pointer   u32     the pointer id (op-specific payload for wheel/resize)
//     x         f32     view-space x in css pixels (or op-specific)
//     y         f32     view-space y in css pixels (or op-specific)
//     pressure  f32     stylus pressure in 0...1 (or op-specific)
//     tiltX     f32     stylus tilt in degrees (or op-specific)
//     tiltY     f32     stylus tilt in degrees (or op-specific)
//     count     u16     additional coalesced samples
//     samples   count × (x f32, y f32, pressure f32)
//
// header = 28 bytes, sample = 12 bytes. a frame is all-or-nothing: a length
// that does not match the declared count is refused, never partially applied.

// MARK: - CanvaInputOp

/// the operations a pointer frame can carry.
public enum CanvaInputOp: UInt8, Sendable, CaseIterable {
	/// a press: begin a gesture.
	case down = 0x01
	/// a move: the coalesced tail is in the frame.
	case move = 0x02
	/// a release: finish the gesture.
	case up = 0x03
	/// a cancelled pointer (capture lost).
	case cancel = 0x04
	/// a wheel or trackpad pinch: `pressure` is the zoom scale, `tiltX`/`tiltY`
	/// the pan delta, `x`/`y` the focal point.
	case wheel = 0x10
	/// the canvas was resized: `x`/`y` are css pixels, `pressure` the dpr.
	case resize = 0x11
	/// a toolbar action: the payload is the action name as utf-8.
	case action = 0x12
	/// the canvas attached: seed the camera and paint.
	case attach = 0x13
	/// export the full scene at `x` × `y` device pixels.
	case export = 0x14
	/// a fault-injection door for the gate: read at `pointer` (deliberately
	/// outside linear memory) so the engine's trap-recovery path runs.
	case trap = 0x7F
}

// MARK: - CanvaInputFrame

/// one decoded pointer frame.
public struct CanvaInputFrame: Sendable, Equatable {
	/// one coalesced sample.
	public struct Sample: Sendable, Equatable {
		public var x: Float
		public var y: Float
		public var pressure: Float

		public init(x: Float, y: Float, pressure: Float) {
			self.x = x
			self.y = y
			self.pressure = pressure
		}
	}

	/// the frame's operation.
	public let op: CanvaInputOp
	/// the raw flags byte.
	public let flags: UInt8
	/// the pointer id, or the op-specific payload.
	public let pointerID: UInt32
	/// the view-space x in css pixels, or the op-specific payload.
	public let x: Float
	/// the view-space y in css pixels, or the op-specific payload.
	public let y: Float
	/// the stylus pressure, or the op-specific payload.
	public let pressure: Float
	/// the stylus tilt on x, degrees.
	public let tiltX: Float
	/// the stylus tilt on y, degrees.
	public let tiltY: Float
	/// the additional coalesced samples (empty for a one-sample frame).
	public let samples: [Sample]
	/// the action payload's bytes, when `op == .action`.
	public let actionBytes: [UInt8]

	/// build a frame explicitly.
	public init(
		op: CanvaInputOp,
		flags: UInt8 = 0,
		pointerID: UInt32 = 0,
		x: Float = 0,
		y: Float = 0,
		pressure: Float = 0.5,
		tiltX: Float = 0,
		tiltY: Float = 0,
		samples: [Sample] = [],
		actionBytes: [UInt8] = []
	) {
		self.op = op
		self.flags = flags
		self.pointerID = pointerID
		self.x = x
		self.y = y
		self.pressure = pressure
		self.tiltX = tiltX
		self.tiltY = tiltY
		self.samples = samples
		self.actionBytes = actionBytes
	}

	/// whether the pointer is a pen.
	public var isPen: Bool { flags & 0x01 != 0 }
	/// whether the frame carried coalesced samples.
	public var isCoalesced: Bool { flags & 0x02 != 0 }
	/// whether shift was held.
	public var isShift: Bool { flags & 0x04 != 0 }
	/// whether this is the primary pointer.
	public var isPrimary: Bool { flags & 0x08 != 0 }

	/// the frame's byte count: header plus samples, or the action payload.
	public static let headerBytes = 28

	/// decode one frame from `bytes`; `nil` when it is malformed.
	///
	/// the decoder is strict about the declared sample count: a truncated tail
	/// is a refusal, not a partial gesture. action frames carry their payload
	/// after the six floats and are length-checked the same way.
	public static func decode(_ bytes: UnsafeRawBufferPointer) -> CanvaInputFrame? {
		guard bytes.count >= 6, let op = CanvaInputOp(rawValue: bytes[0]) else { return nil }
		let flags = bytes[1]
		let pointerID = bytes.loadUnaligned(fromByteOffset: 2, as: UInt32.self)
		if op == .action {
			let payload = Array(bytes[6..<bytes.count])
			guard !payload.isEmpty else { return nil }
			return CanvaInputFrame(
				op: op, flags: flags, pointerID: pointerID,
				x: 0, y: 0, pressure: 0, tiltX: 0, tiltY: 0,
				samples: [], actionBytes: payload
			)
		}
		guard bytes.count >= Self.headerBytes else { return nil }
		let x = bytes.loadUnaligned(fromByteOffset: 6, as: Float.self)
		let y = bytes.loadUnaligned(fromByteOffset: 10, as: Float.self)
		let pressure = bytes.loadUnaligned(fromByteOffset: 14, as: Float.self)
		let tiltX = bytes.loadUnaligned(fromByteOffset: 18, as: Float.self)
		let tiltY = bytes.loadUnaligned(fromByteOffset: 22, as: Float.self)
		let count = Int(bytes.loadUnaligned(fromByteOffset: 26, as: UInt16.self))
		guard bytes.count == Self.headerBytes + count * 12 else { return nil }
		var samples: [Sample] = []
		samples.reserveCapacity(count)
		for index in 0..<count {
			let offset = Self.headerBytes + index * 12
			samples.append(Sample(
				x: bytes.loadUnaligned(fromByteOffset: offset, as: Float.self),
				y: bytes.loadUnaligned(fromByteOffset: offset + 4, as: Float.self),
				pressure: bytes.loadUnaligned(fromByteOffset: offset + 8, as: Float.self)
			))
		}
		return CanvaInputFrame(
			op: op, flags: flags, pointerID: pointerID,
			x: x, y: y, pressure: pressure, tiltX: tiltX, tiltY: tiltY,
			samples: samples, actionBytes: []
		)
	}

	/// encode a frame into `bytes`; returns the byte count written.
	///
	/// this is the host-side twin the tests pin: a frame encoded here decodes
	/// through ``decode(_:)`` byte for byte, so the js shim's layout has one
	/// executable specification on both sides of the wire.
	public func encode(into bytes: UnsafeMutableRawBufferPointer) -> Int {
		// the wire's sample count is a u16. a frame carrying more coalesced
		// samples than that cannot be expressed, and narrowing it would trap —
		// a dead island rather than a dropped event. refuse it instead: the
		// frame is all-or-nothing, so nothing is written.
		guard samples.count <= Int(UInt16.max) else { return 0 }
		let needed = op == .action ? 6 + actionBytes.count : Self.headerBytes + samples.count * 12
		guard bytes.count >= needed else { return 0 }
		bytes[0] = op.rawValue
		bytes[1] = flags
		bytes.storeBytes(of: pointerID, toByteOffset: 2, as: UInt32.self)
		if op == .action {
			for (index, byte) in actionBytes.enumerated() { bytes[6 + index] = byte }
			return needed
		}
		bytes.storeBytes(of: x, toByteOffset: 6, as: Float.self)
		bytes.storeBytes(of: y, toByteOffset: 10, as: Float.self)
		bytes.storeBytes(of: pressure, toByteOffset: 14, as: Float.self)
		bytes.storeBytes(of: tiltX, toByteOffset: 18, as: Float.self)
		bytes.storeBytes(of: tiltY, toByteOffset: 22, as: Float.self)
		bytes.storeBytes(of: UInt16(samples.count), toByteOffset: 26, as: UInt16.self)
		for (index, sample) in samples.enumerated() {
			let offset = Self.headerBytes + index * 12
			bytes.storeBytes(of: sample.x, toByteOffset: offset, as: Float.self)
			bytes.storeBytes(of: sample.y, toByteOffset: offset + 4, as: Float.self)
			bytes.storeBytes(of: sample.pressure, toByteOffset: offset + 8, as: Float.self)
		}
		return needed
	}
}
