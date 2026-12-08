// MARK: - the binary host event
//
// one event type for every channel the engine's single multiplexed
// `webui_event(channel, ptr, len)` ingress carries. the channel rides the
// export's first argument; the payload is the bytes at `ptr`, and this file is
// that payload's whole layout.
//
// the order is big-endian, the house wire convention the typed island payload
// already ships (`IslandCodec.swift`). a field's position *is* its binary order:
//
//	pointer      x f32, y f32, pressure f32, kind u8, phase u8, pointerID u32, buttons u8
//	wheel        dx f32, dy f32, deltaMode u8, modifiers u8
//	key          key string, code string, phase u8, modifiers u8, repeat bool
//	ime          kind u8, text string, x f32, y f32, width f32, height f32
//	clipboard    mime string, bytes
//	resize       width i32, height i32, dpr f32
//	a11y         bytes
//	action       region string, action string, value optional-string
//	linkFrame    bytes
//	logReplay    request u32, origin u32, bytes
//	blobReply    request u32, ok bool, bytes
//	workerReply  request u32, ok bool, bytes
//	timer        slot i32
//	fileReply    request u32, ok bool, name string, bytes
//	imageReply   request u32, ok bool, handle u32, width i32, height i32
//
// a string is a u32 utf-8 byte count followed by the bytes; a byte blob is a
// u32 length followed by the bytes; an optional string is a u8 presence tag
// (0 absent, 1 present) followed by the string when present.
//
// decoding is all-or-nothing in both directions: a truncated payload, an
// invalid utf-8 run, a presence tag outside 0/1, an enum value with no case, or
// a trailing byte all decode to `nil`. `nil` is what the event door answers
// with — the module then leaves every region alone, which is the same degrade a
// missing export gets.

// MARK: - the channels

/// the fifteen channels `webui_event` multiplexes.
///
/// the raw values are the wire numbers the engine writes in the export's first
/// argument, so they are pinned here rather than derived from declaration
/// order. the declaration order matches the numbering, which is what lets
/// `allCases` enumerate the wire's channels in order.
public enum EventChannel: Int32, Sendable, CaseIterable {
	/// a pointer sample: down, move, up or cancel, from a mouse, touch or pen.
	case pointer = 1
	/// a wheel delta with its `deltaMode` and modifier bits.
	case wheel = 2
	/// one key transition, with the chord's modifiers and a repeat flag.
	case key = 3
	/// an input-method composition step (`kind` 0 start, 1 update, 2 end,
	/// 3 commit) and the caret rect it belongs at.
	case ime = 4
	/// a clipboard payload under one mime type.
	case clipboard = 5
	/// a new container measurement: css pixels and device-pixel ratio.
	case resize = 6
	/// the accessibility mirror for the frame just flushed.
	case a11y = 7
	/// one local action frame: the region it fired in, its wire id, and the
	/// control's value (absent for a click).
	case action = 8
	/// one opaque link frame from the room relay.
	case linkFrame = 9
	/// the answer to a durable-log replay request.
	case logReplay = 10
	/// the answer to a blob-store request.
	case blobReply = 11
	/// the answer to a worker request.
	case workerReply = 12
	/// a host timer slot fired.
	case timer = 13
	/// the answer to a file open/save request.
	case fileReply = 14
	/// the answer to an image decode or surface export request.
	case imageReply = 15
}

// MARK: - the pointer sample

/// one pointer sample: where it was, how hard, from what, and in which phase.
///
/// the seven fields are the pointer channel's whole payload, in wire order.
public struct PointerSample: Sendable, Equatable {
	/// the input device a sample came from.
	public enum Kind: UInt8, Sendable, CaseIterable {
		case mouse = 0
		case touch = 1
		case pen = 2
	}

	/// where in the pointer's lifetime the sample sits.
	public enum Phase: UInt8, Sendable, CaseIterable {
		case down = 0
		case move = 1
		case up = 2
		case cancel = 3
	}

	/// css pixels, relative to the region's border box.
	public let x: Float
	/// css pixels, relative to the region's border box.
	public let y: Float
	/// normalized `0...1` for a pen or touch, `0`/`1` for a mouse button.
	public let pressure: Float
	/// the device the sample came from.
	public let kind: Kind
	/// where in the pointer's lifetime the sample sits.
	public let phase: Phase
	/// the browser's pointer id — stable across one gesture.
	public let pointerID: UInt32
	/// the pressed-button bitmask (button 0 is `0x01`).
	public let buttons: UInt8

	public init(
		x: Float,
		y: Float,
		pressure: Float,
		kind: Kind,
		phase: Phase,
		pointerID: UInt32,
		buttons: UInt8
	) {
		self.x = x
		self.y = y
		self.pressure = pressure
		self.kind = kind
		self.phase = phase
		self.pointerID = pointerID
		self.buttons = buttons
	}
}

// MARK: - the event

/// one binary host event: a channel and its payload.
///
/// the payload's field order is the wire's; ``encode()`` writes exactly that
/// layout and ``decode(channel:bytes:)`` reads it back. the channel is *not*
/// part of the bytes — it rides `webui_event`'s first argument — which is why
/// ``channel`` exists on the value and why decode takes the channel as an
/// argument.
public enum HostEvent: Sendable, Equatable {
	/// a pointer sample.
	case pointer(PointerSample)
	/// a wheel delta: css pixels (or lines/pages per `deltaMode`) and the
	/// chord's modifier bits.
	case wheel(dx: Float, dy: Float, deltaMode: UInt8, modifiers: UInt8)
	/// one key transition: the key's text, its physical code, the phase
	/// (`0` down, `1` up), the modifier bits, and whether the os repeated it.
	case key(key: String, code: String, phase: UInt8, modifiers: UInt8, isRepeat: Bool)
	/// one input-method step, with the caret rect the composition belongs at.
	case ime(kind: UInt8, text: String, x: Float, y: Float, width: Float, height: Float)
	/// a clipboard payload under one mime type.
	case clipboard(mime: String, bytes: [UInt8])
	/// a new container measurement: css pixels plus the device-pixel ratio.
	case resize(width: Int32, height: Int32, dpr: Float)
	/// the accessibility mirror for the frame just flushed.
	case a11y(bytes: [UInt8])
	/// one local action: the region, the action's wire identity and the value.
	case action(region: String, action: String, value: String?)
	/// one opaque link frame from the room relay.
	case linkFrame(bytes: [UInt8])
	/// the answer to a durable-log replay request.
	case logReplay(request: UInt32, origin: UInt32, bytes: [UInt8])
	/// the answer to a blob-store request.
	case blobReply(request: UInt32, ok: Bool, bytes: [UInt8])
	/// the answer to a worker request.
	case workerReply(request: UInt32, ok: Bool, bytes: [UInt8])
	/// a host timer slot fired.
	case timer(slot: Int32)
	/// the answer to a file open/save request: whether it succeeded, the
	/// chosen name and the bytes.
	case fileReply(request: UInt32, ok: Bool, name: String, bytes: [UInt8])
	/// the answer to an image decode or surface export: the host handle and
	/// the decoded pixel size.
	case imageReply(request: UInt32, ok: Bool, handle: UInt32, width: Int32, height: Int32)

	/// the channel this event arrived on — the number `webui_event` carried.
	public var channel: EventChannel {
		switch self {
		case .pointer: .pointer
		case .wheel: .wheel
		case .key: .key
		case .ime: .ime
		case .clipboard: .clipboard
		case .resize: .resize
		case .a11y: .a11y
		case .action: .action
		case .linkFrame: .linkFrame
		case .logReplay: .logReplay
		case .blobReply: .blobReply
		case .workerReply: .workerReply
		case .timer: .timer
		case .fileReply: .fileReply
		case .imageReply: .imageReply
		}
	}

	/// the payload bytes, in the wire layout above.
	///
	/// the channel is not written: the export already carries it.
	public func encode() -> [UInt8] {
		var writer = ByteWriter()
		switch self {
		case .pointer(let sample):
			writer.writeFloat32(sample.x)
			writer.writeFloat32(sample.y)
			writer.writeFloat32(sample.pressure)
			writer.writeUInt8(sample.kind.rawValue)
			writer.writeUInt8(sample.phase.rawValue)
			writer.writeUInt32(sample.pointerID)
			writer.writeUInt8(sample.buttons)
		case .wheel(let dx, let dy, let deltaMode, let modifiers):
			writer.writeFloat32(dx)
			writer.writeFloat32(dy)
			writer.writeUInt8(deltaMode)
			writer.writeUInt8(modifiers)
		case .key(let key, let code, let phase, let modifiers, let isRepeat):
			writer.writeString(key)
			writer.writeString(code)
			writer.writeUInt8(phase)
			writer.writeUInt8(modifiers)
			writer.writeBool(isRepeat)
		case .ime(let kind, let text, let x, let y, let width, let height):
			writer.writeUInt8(kind)
			writer.writeString(text)
			writer.writeFloat32(x)
			writer.writeFloat32(y)
			writer.writeFloat32(width)
			writer.writeFloat32(height)
		case .clipboard(let mime, let bytes):
			writer.writeString(mime)
			writer.writeBytes(bytes)
		case .resize(let width, let height, let dpr):
			writer.writeInt32(width)
			writer.writeInt32(height)
			writer.writeFloat32(dpr)
		case .a11y(let bytes):
			writer.writeBytes(bytes)
		case .action(let region, let action, let value):
			writer.writeString(region)
			writer.writeString(action)
			writer.writeOptionalString(value)
		case .linkFrame(let bytes):
			writer.writeBytes(bytes)
		case .logReplay(let request, let origin, let bytes):
			writer.writeUInt32(request)
			writer.writeUInt32(origin)
			writer.writeBytes(bytes)
		case .blobReply(let request, let ok, let bytes):
			writer.writeUInt32(request)
			writer.writeBool(ok)
			writer.writeBytes(bytes)
		case .workerReply(let request, let ok, let bytes):
			writer.writeUInt32(request)
			writer.writeBool(ok)
			writer.writeBytes(bytes)
		case .timer(let slot):
			writer.writeInt32(slot)
		case .fileReply(let request, let ok, let name, let bytes):
			writer.writeUInt32(request)
			writer.writeBool(ok)
			writer.writeString(name)
			writer.writeBytes(bytes)
		case .imageReply(let request, let ok, let handle, let width, let height):
			writer.writeUInt32(request)
			writer.writeBool(ok)
			writer.writeUInt32(handle)
			writer.writeInt32(width)
			writer.writeInt32(height)
		}
		return writer.bytes
	}

	/// decode one payload for `channel`; `nil` on any malformation.
	///
	/// all-or-nothing: a payload that decodes with bytes left over is not the
	/// event the engine wrote, so a trailing byte rejects.
	public static func decode(channel: EventChannel, bytes: [UInt8]) -> HostEvent? {
		var reader = ByteReader(bytes)
		guard let event = try? read(channel: channel, from: &reader) else { return nil }
		guard reader.finish() else { return nil }
		return event
	}

	/// the same decode over any byte collection — a slice, a buffer view, a
	/// `Data`'s bytes.
	public static func decode(channel: EventChannel, bytes: some Collection<UInt8>) -> HostEvent? {
		decode(channel: channel, bytes: Array(bytes))
	}

	/// the same decode over an untyped buffer, which is the shape the wasm
	/// hook holds before it knows what the bytes are.
	public static func decode(channel: EventChannel, bytes: UnsafeRawBufferPointer) -> HostEvent? {
		decode(channel: channel, bytes: Array(bytes))
	}

	/// the hook's own shape: `len` bytes at `ptr`, the pair `webui_event`
	/// hands the module.
	///
	/// a null pointer or a non-positive length is not a payload — every
	/// channel's layout is at least one byte wide, so `nil` is the only
	/// honest answer.
	public static func decode(channel: EventChannel, pointer: UnsafeRawPointer?, length: Int) -> HostEvent? {
		guard let pointer, length > 0 else { return nil }
		return decode(channel: channel, bytes: UnsafeRawBufferPointer(start: pointer, count: length))
	}

	private static func read(channel: EventChannel, from reader: inout ByteReader) throws(ByteCodecError) -> HostEvent? {
		switch channel {
		case .pointer:
			let x = try reader.readFloat32()
			let y = try reader.readFloat32()
			let pressure = try reader.readFloat32()
			let kind = try reader.readUInt8()
			let phase = try reader.readUInt8()
			let pointerID = try reader.readUInt32()
			let buttons = try reader.readUInt8()
			guard let pointerKind = PointerSample.Kind(rawValue: kind),
			      let pointerPhase = PointerSample.Phase(rawValue: phase) else {
				return nil
			}
			return .pointer(PointerSample(
				x: x,
				y: y,
				pressure: pressure,
				kind: pointerKind,
				phase: pointerPhase,
				pointerID: pointerID,
				buttons: buttons
			))
		case .wheel:
			let dx = try reader.readFloat32()
			let dy = try reader.readFloat32()
			let deltaMode = try reader.readUInt8()
			let modifiers = try reader.readUInt8()
			return .wheel(dx: dx, dy: dy, deltaMode: deltaMode, modifiers: modifiers)
		case .key:
			let key = try reader.readString()
			let code = try reader.readString()
			let phase = try reader.readUInt8()
			let modifiers = try reader.readUInt8()
			let isRepeat = try reader.readBool()
			return .key(key: key, code: code, phase: phase, modifiers: modifiers, isRepeat: isRepeat)
		case .ime:
			let kind = try reader.readUInt8()
			let text = try reader.readString()
			let x = try reader.readFloat32()
			let y = try reader.readFloat32()
			let width = try reader.readFloat32()
			let height = try reader.readFloat32()
			return .ime(kind: kind, text: text, x: x, y: y, width: width, height: height)
		case .clipboard:
			let mime = try reader.readString()
			let bytes = try reader.readBytes()
			return .clipboard(mime: mime, bytes: bytes)
		case .resize:
			let width = try reader.readInt32()
			let height = try reader.readInt32()
			let dpr = try reader.readFloat32()
			return .resize(width: width, height: height, dpr: dpr)
		case .a11y:
			return .a11y(bytes: try reader.readBytes())
		case .action:
			let region = try reader.readString()
			let action = try reader.readString()
			let value = try reader.readOptionalString()
			return .action(region: region, action: action, value: value)
		case .linkFrame:
			return .linkFrame(bytes: try reader.readBytes())
		case .logReplay:
			let request = try reader.readUInt32()
			let origin = try reader.readUInt32()
			let bytes = try reader.readBytes()
			return .logReplay(request: request, origin: origin, bytes: bytes)
		case .blobReply:
			let request = try reader.readUInt32()
			let ok = try reader.readBool()
			let bytes = try reader.readBytes()
			return .blobReply(request: request, ok: ok, bytes: bytes)
		case .workerReply:
			let request = try reader.readUInt32()
			let ok = try reader.readBool()
			let bytes = try reader.readBytes()
			return .workerReply(request: request, ok: ok, bytes: bytes)
		case .timer:
			return .timer(slot: try reader.readInt32())
		case .fileReply:
			let request = try reader.readUInt32()
			let ok = try reader.readBool()
			let name = try reader.readString()
			let bytes = try reader.readBytes()
			return .fileReply(request: request, ok: ok, name: name, bytes: bytes)
		case .imageReply:
			let request = try reader.readUInt32()
			let ok = try reader.readBool()
			let handle = try reader.readUInt32()
			let width = try reader.readInt32()
			let height = try reader.readInt32()
			return .imageReply(request: request, ok: ok, handle: handle, width: width, height: height)
		}
	}
}
