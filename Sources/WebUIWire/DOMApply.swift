// MARK: - the `dom_apply` binary wire contract (version 2)
//
// the typed model of the bytes a wasm island hands the host through
// `webui_core.dom_apply`: a `u8 version` (1 or 2), a `u16` little-endian op
// count, then `count` ops. every op is a `u8` opcode, a length-prefixed
// (`u16` little-endian) target element id of at most 256 bytes, and the op's
// payload.
//
// version 1 carries opcodes 1-11 (the shape the existing js decoder reads);
// version 2 adds 12-14 (focus, scroll, dispatch). both reject an unknown
// opcode; version 1 additionally refuses the version-2 opcodes.
//
// the decoder is total: malformed input throws a typed `DOMApplyError` with
// the byte offset anchored at the failing field, never traps and never reads
// out of bounds. the caps (1 MiB payload, 1024 ops, 256-byte id) are enforced
// on both the encode and decode sides so a frame that encodes always decodes.
//
// foundation-free by construction: the leaf is compiled for the embedded wasm
// sdk, so the utf-8 door is `IslandUTF8` and the bytes are `[UInt8]` only.

// MARK: - versions

/// the wire version byte of a `dom_apply` frame.
public enum DOMApplyVersion: UInt8, Sendable, Equatable, CaseIterable {
	/// the original 11-op frame.
	case v1 = 1
	/// adds `focus`, `scroll` and `dispatch`.
	case v2 = 2
}

// MARK: - the error

/// why a `dom_apply` frame could not be encoded or decoded.
///
/// `offset` is the byte offset the failure is anchored at: the start of the
/// field that broke the contract (on encode, in the bytes built so far).
public struct DOMApplyError: Error, Equatable, Sendable {
	/// which invariant the bytes broke.
	public enum Reason: Equatable, Sendable {
		/// the buffer ended inside a read, or a length prefix claimed more bytes
		/// than are left.
		case truncated
		/// the version byte was neither 1 nor 2.
		case unsupportedVersion(UInt8)
		/// the op count was 0 or above the 1024-op cap.
		case opCountOutOfRange(Int)
		/// the frame (or one length-prefixed field) claimed more than 1 MiB.
		case payloadTooLarge(Int)
		/// a string's bytes were not valid utf-8.
		case invalidUTF8
		/// a target element id (or reorder child id) was the empty string.
		case emptyID
		/// a target element id (or reorder child id) was over 256 bytes.
		case idTooLong(Int)
		/// an opcode outside 1...14 was read.
		case unknownOpcode(UInt8)
		/// a version-2 opcode (12-14) was read in a version-1 frame.
		case opcodeNotInVersion(opcode: UInt8, version: UInt8)
		/// a length-prefixed string was too long for its wire width.
		case stringTooLong(Int)
		/// an attribute name (`setAttr`/`removeAttr`) was empty or outside the
		/// attribute-name grammar (`[-A-Za-z_:][A-Za-z0-9_.:-]*`).
		case invalidAttributeName(String)
		/// a style name (`setStyle`) was empty or outside the style-name
		/// grammar (`[A-Za-z_-][A-Za-z0-9_-]*`, at least one letter or `_`).
		case invalidStyleName(String)
		/// the `toggleClass` force byte was outside 0/1/2.
		case invalidToggleForce(UInt8)
		/// the `reorder` child-id count exceeded 4096.
		case reorderCountOutOfRange(Int)
		/// the `dispatch` event name was not `[a-zA-Z0-9_-]+`.
		case invalidEventName(String)
		/// a reserved flag bit was set in a flags byte.
		case invalidFlags(UInt8)
		/// a `focus` selection position did not fit the u32 range or the
		/// platform's `Int`.
		case selectionOutOfRange
		/// bytes were left over after the declared op count was read.
		case trailingBytes(Int)
	}

	/// the invariant that broke.
	public let reason: Reason
	/// the byte offset the failure is anchored at.
	public let offset: Int

	public init(reason: Reason, offset: Int = 0) {
		self.reason = reason
		self.offset = offset
	}
}

// MARK: - the op vocabulary

/// the `toggleClass` force byte: 0 remove, 1 add, 2 toggle.
public enum DOMToggleForce: UInt8, Sendable, Equatable, CaseIterable {
	case remove = 0
	case add = 1
	case toggle = 2
}

/// the `focus` op's flags byte: bit 0 selects the element's contents, bit 1
/// requests a scroll into view. unknown bits are preserved on the wire.
public struct DOMFocusFlags: Equatable, Sendable {
	/// the raw flags byte.
	public let rawValue: UInt8

	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	/// bit 0 — select the focused element's contents.
	public static let select = DOMFocusFlags(rawValue: 1 << 0)
	/// bit 1 — scroll the focused element into view.
	public static let scrollIntoView = DOMFocusFlags(rawValue: 1 << 1)

	/// whether bit 0 (select) is set.
	public var selects: Bool { rawValue & 0x01 != 0 }
	/// whether bit 1 (scroll into view) is set.
	public var scrollsIntoView: Bool { rawValue & 0x02 != 0 }
}

/// one decoded or to-be-encoded `dom_apply` operation.
public enum DOMApplyOp: Equatable, Sendable {
	/// op 1 — replace the target's markup; the target id is re-stamped.
	case replace(id: String, html: String)
	/// op 2 — append `html` before the child named `before` (`nil` = end);
	/// the append is idempotent.
	case append(id: String, html: String, before: String?)
	/// op 3 — set the target's text content.
	case text(id: String, text: String)
	/// op 4 — keyed morph the target into `html`.
	case morph(id: String, html: String)
	/// op 5 — set one attribute (`name16`, `value32`).
	case setAttr(id: String, name: String, value: String)
	/// op 6 — remove one attribute.
	case removeAttr(id: String, name: String)
	/// op 7 — set one inline style declaration.
	case setStyle(id: String, name: String, value: String)
	/// op 8 — toggle a class token under a forced add/remove/toggle.
	case toggleClass(id: String, name: String, force: DOMToggleForce)
	/// op 9 — set one dom property from the allow-list.
	case setProp(id: String, name: String, value: String)
	/// op 10 — reorder the target's children to `childIDs`.
	case reorder(id: String, childIDs: [String])
	/// op 11 — remove the target node.
	case remove(id: String)
	/// op 12 — focus the target and place its selection (`nil` = the
	/// `0xffffffff` sentinel, meaning "none").
	case focus(id: String, start: Int?, end: Int?, flags: DOMFocusFlags)
	/// op 13 — set the target's scroll position (`f32` little-endian).
	case scroll(id: String, top: Float, left: Float, smooth: Bool)
	/// op 14 — dispatch a bubbling `CustomEvent(event, {detail})` on the
	/// target; `event` is `[a-zA-Z0-9_-]+`.
	case dispatch(id: String, event: String, detail: String)

	/// the opcode byte this case encodes to.
	public var opcode: UInt8 {
		switch self {
		case .replace: return 1
		case .append: return 2
		case .text: return 3
		case .morph: return 4
		case .setAttr: return 5
		case .removeAttr: return 6
		case .setStyle: return 7
		case .toggleClass: return 8
		case .setProp: return 9
		case .reorder: return 10
		case .remove: return 11
		case .focus: return 12
		case .scroll: return 13
		case .dispatch: return 14
		}
	}

	/// the target element id the op addresses.
	public var targetID: String {
		switch self {
		case .replace(let id, _): return id
		case .append(let id, _, _): return id
		case .text(let id, _): return id
		case .morph(let id, _): return id
		case .setAttr(let id, _, _): return id
		case .removeAttr(let id, _): return id
		case .setStyle(let id, _, _): return id
		case .toggleClass(let id, _, _): return id
		case .setProp(let id, _, _): return id
		case .reorder(let id, _): return id
		case .remove(let id): return id
		case .focus(let id, _, _, _): return id
		case .scroll(let id, _, _, _): return id
		case .dispatch(let id, _, _): return id
		}
	}
}

// MARK: - the codec

/// the `dom_apply` frame codec.
public enum DOMApply {
	/// the largest frame the contract accepts: 1 MiB.
	public static let maxPayloadBytes = 1_048_576
	/// the largest op count the contract accepts.
	public static let maxOps = 1024
	/// the largest target element id (in utf-8 bytes) the contract accepts.
	public static let maxIDBytes = 256
	/// the largest `reorder` child-id list the contract accepts.
	public static let maxReorderChildren = 4096
	/// the `append` `before` sentinel meaning "append at the end".
	public static let beforeEndSentinel: UInt16 = 65535
	/// the `focus` selection sentinel meaning "no position".
	public static let focusNoneSentinel: UInt32 = 0xFFFF_FFFF

	/// the wire type of a decoded op list, aliased for consumers.
	public typealias Op = DOMApplyOp

	// MARK: event-name grammar

	/// the `dispatch` event-name grammar: non-empty `[a-zA-Z0-9_-]+`.
	public static func isValidEventName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		for byte in name.utf8 {
			switch byte {
			case 48 ... 57, 65 ... 90, 97 ... 122, 95, 45:
				continue
			default:
				return false
			}
		}
		return true
	}

	/// the attribute-name grammar: non-empty
	/// `[-A-Za-z_:][A-Za-z0-9_.:-]*` — mirrors the js decoder's
	/// `attrNameValid` so a name the encoder accepts never throws out of
	/// `setAttribute` at apply time.
	static func isValidAttributeName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		var first = true
		for byte in name.utf8 {
			let ok: Bool
			if first {
				ok = isASCIILetter(byte) || byte == 95 || byte == 58 || byte == 45
			} else {
				ok = isASCIILetter(byte) || isASCIIDigit(byte) || byte == 95 || byte == 46 || byte == 58 || byte == 45
			}
			if !ok { return false }
			first = false
		}
		return true
	}

	/// the style-name grammar: non-empty `[A-Za-z_-][A-Za-z0-9_-]*` carrying at
	/// least one letter or underscore — mirrors the js decoder's `styleNameValid`.
	static func isValidStyleName(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		var first = true
		var hasLetter = false
		for byte in name.utf8 {
			let ok: Bool
			if first {
				ok = isASCIILetter(byte) || byte == 95 || byte == 45
			} else {
				ok = isASCIILetter(byte) || isASCIIDigit(byte) || byte == 95 || byte == 45
			}
			if !ok { return false }
			if isASCIILetter(byte) || byte == 95 { hasLetter = true }
			first = false
		}
		return hasLetter
	}

	private static func isASCIILetter(_ byte: UInt8) -> Bool {
		(byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
	}

	private static func isASCIIDigit(_ byte: UInt8) -> Bool {
		byte >= 48 && byte <= 57
	}

	// MARK: encode

	/// encode `ops` into a `dom_apply` frame of `version`.
	///
	/// throws when the op list or any field violates the contract (empty or
	/// oversized id, invalid event name, version-1 frame carrying a version-2
	/// op, frame over 1 MiB), so a frame that encodes always decodes.
	///
	/// the default is version 1, the only version the engine's host decoder
	/// applies (opcodes 1–11). version 2 adds `focus`/`scroll`/`dispatch` (12–14)
	/// and is encoded only when a caller asks for it; the engine does not decode
	/// a v2 frame yet — that host side is a documented deferral (a v2 frame is
	/// refused as malformed, applying nothing).
	public static func encode(_ ops: [DOMApplyOp], version: DOMApplyVersion = .v1) throws(DOMApplyError) -> [UInt8] {
		guard !ops.isEmpty else {
			throw DOMApplyError(reason: .opCountOutOfRange(0), offset: 0)
		}
		guard ops.count <= maxOps else {
			throw DOMApplyError(reason: .opCountOutOfRange(ops.count), offset: 0)
		}
		var out: [UInt8] = []
		out.reserveCapacity(3 + ops.count * 16)
		out.append(version.rawValue)
		appendU16(UInt16(ops.count), to: &out)
		for op in ops {
			let code = op.opcode
			if code >= 12 && version == .v1 {
				throw DOMApplyError(
					reason: .opcodeNotInVersion(opcode: code, version: version.rawValue),
					offset: out.count
				)
			}
			out.append(code)
			try appendID(op.targetID, to: &out)
			switch op {
			case .replace(_, let html):
				try appendString32(html, to: &out)
			case .append(_, let html, let before):
				try appendString32(html, to: &out)
				if let before {
					// 65535 is the end sentinel, so a literal before string
					// may carry at most 65534 bytes.
					try appendString16(before, limit: 65_534, to: &out)
				} else {
					appendU16(beforeEndSentinel, to: &out)
				}
			case .text(_, let text):
				try appendString32(text, to: &out)
			case .morph(_, let html):
				try appendString32(html, to: &out)
			case .setAttr(_, let name, let value):
				guard isValidAttributeName(name) else {
					throw DOMApplyError(reason: .invalidAttributeName(name), offset: out.count)
				}
				try appendString16(name, to: &out)
				try appendString32(value, to: &out)
			case .removeAttr(_, let name):
				guard isValidAttributeName(name) else {
					throw DOMApplyError(reason: .invalidAttributeName(name), offset: out.count)
				}
				try appendString16(name, to: &out)
			case .setStyle(_, let name, let value):
				guard isValidStyleName(name) else {
					throw DOMApplyError(reason: .invalidStyleName(name), offset: out.count)
				}
				try appendString16(name, to: &out)
				try appendString32(value, to: &out)
			case .toggleClass(_, let name, let force):
				try appendString16(name, to: &out)
				out.append(force.rawValue)
			case .setProp(_, let name, let value):
				try appendString16(name, to: &out)
				try appendString32(value, to: &out)
			case .reorder(_, let childIDs):
				guard childIDs.count <= maxReorderChildren else {
					throw DOMApplyError(reason: .reorderCountOutOfRange(childIDs.count), offset: out.count)
				}
				appendU16(UInt16(childIDs.count), to: &out)
				for child in childIDs {
					try appendID(child, to: &out)
				}
			case .remove:
				break
			case .focus(_, let start, let end, let flags):
				try appendFocusPosition(start, to: &out)
				try appendFocusPosition(end, to: &out)
				out.append(flags.rawValue)
			case .scroll(_, let top, let left, let smooth):
				appendU32(top.bitPattern, to: &out)
				appendU32(left.bitPattern, to: &out)
				out.append(smooth ? 1 : 0)
			case .dispatch(_, let event, let detail):
				guard isValidEventName(event) else {
					throw DOMApplyError(reason: .invalidEventName(event), offset: out.count)
				}
				try appendString16(event, to: &out)
				try appendString32(detail, to: &out)
			}
		}
		guard out.count <= maxPayloadBytes else {
			throw DOMApplyError(reason: .payloadTooLarge(out.count), offset: 0)
		}
		return out
	}

	// MARK: decode

	/// decode a `dom_apply` frame into its ops.
	///
	/// throws a typed ``DOMApplyError`` on any malformed input: bad version,
	/// op count outside 1...1024, truncated header/op/string, unknown opcode,
	/// a version-2 opcode in a version-1 frame, invalid utf-8, id over 256
	/// bytes, invalid event name, out-of-range flags/force, trailing bytes, or
	/// a frame over 1 MiB.
	public static func decode(_ bytes: [UInt8]) throws(DOMApplyError) -> [DOMApplyOp] {
		guard bytes.count <= maxPayloadBytes else {
			throw DOMApplyError(reason: .payloadTooLarge(bytes.count), offset: 0)
		}
		var reader = Reader(bytes)
		let versionOffset = reader.at
		let versionByte = try reader.u8()
		guard let version = DOMApplyVersion(rawValue: versionByte) else {
			throw DOMApplyError(reason: .unsupportedVersion(versionByte), offset: versionOffset)
		}
		let countOffset = reader.at
		let count = Int(try reader.u16())
		guard count >= 1 && count <= maxOps else {
			throw DOMApplyError(reason: .opCountOutOfRange(count), offset: countOffset)
		}
		var ops: [DOMApplyOp] = []
		ops.reserveCapacity(count)
		for _ in 0 ..< count {
			let opcodeOffset = reader.at
			let code = try reader.u8()
			if code == 0 || code > 14 {
				throw DOMApplyError(reason: .unknownOpcode(code), offset: opcodeOffset)
			}
			if code >= 12 && version == .v1 {
				throw DOMApplyError(
					reason: .opcodeNotInVersion(opcode: code, version: version.rawValue),
					offset: opcodeOffset
				)
			}
			let id = try reader.id16()
			switch code {
			case 1:
				ops.append(.replace(id: id, html: try reader.string32()))
			case 2:
				let html = try reader.string32()
				let beforeLength = try reader.u16()
				if beforeLength == beforeEndSentinel {
					ops.append(.append(id: id, html: html, before: nil))
				} else {
					let before = try reader.rawString(count: Int(beforeLength))
					ops.append(.append(id: id, html: html, before: before))
				}
			case 3:
				ops.append(.text(id: id, text: try reader.string32()))
			case 4:
				ops.append(.morph(id: id, html: try reader.string32()))
			case 5:
				let nameOffset = reader.at
				let name = try reader.string16()
				guard isValidAttributeName(name) else {
					throw DOMApplyError(reason: .invalidAttributeName(name), offset: nameOffset)
				}
				ops.append(.setAttr(id: id, name: name, value: try reader.string32()))
			case 6:
				let nameOffset = reader.at
				let name = try reader.string16()
				guard isValidAttributeName(name) else {
					throw DOMApplyError(reason: .invalidAttributeName(name), offset: nameOffset)
				}
				ops.append(.removeAttr(id: id, name: name))
			case 7:
				let nameOffset = reader.at
				let name = try reader.string16()
				guard isValidStyleName(name) else {
					throw DOMApplyError(reason: .invalidStyleName(name), offset: nameOffset)
				}
				ops.append(.setStyle(id: id, name: name, value: try reader.string32()))
			case 8:
				let name = try reader.string16()
				let forceOffset = reader.at
				let raw = try reader.u8()
				guard let force = DOMToggleForce(rawValue: raw) else {
					throw DOMApplyError(reason: .invalidToggleForce(raw), offset: forceOffset)
				}
				ops.append(.toggleClass(id: id, name: name, force: force))
			case 9:
				let name = try reader.string16()
				ops.append(.setProp(id: id, name: name, value: try reader.string32()))
			case 10:
				let countOffset = reader.at
				let childCount = Int(try reader.u16())
				guard childCount <= maxReorderChildren else {
					throw DOMApplyError(reason: .reorderCountOutOfRange(childCount), offset: countOffset)
				}
				var children: [String] = []
				children.reserveCapacity(childCount)
				for _ in 0 ..< childCount {
					children.append(try reader.id16())
				}
				ops.append(.reorder(id: id, childIDs: children))
			case 11:
				ops.append(.remove(id: id))
			case 12:
				let startOffset = reader.at
				let startRaw = try reader.u32()
				let endOffset = reader.at
				let endRaw = try reader.u32()
				let flags = try reader.u8()
				ops.append(.focus(
					id: id,
					start: try focusPosition(startRaw, offset: startOffset),
					end: try focusPosition(endRaw, offset: endOffset),
					flags: DOMFocusFlags(rawValue: flags)
				))
			case 13:
				let top = Float(bitPattern: try reader.u32())
				let left = Float(bitPattern: try reader.u32())
				let flagsOffset = reader.at
				let flags = try reader.u8()
				guard flags & 0xFE == 0 else {
					throw DOMApplyError(reason: .invalidFlags(flags), offset: flagsOffset)
				}
				ops.append(.scroll(id: id, top: top, left: left, smooth: flags & 0x01 != 0))
			case 14:
				let eventOffset = reader.at
				let event = try reader.string16()
				guard isValidEventName(event) else {
					throw DOMApplyError(reason: .invalidEventName(event), offset: eventOffset)
				}
				ops.append(.dispatch(id: id, event: event, detail: try reader.string32()))
			default:
				throw DOMApplyError(reason: .unknownOpcode(code), offset: opcodeOffset)
			}
		}
		guard reader.at == bytes.count else {
			throw DOMApplyError(reason: .trailingBytes(bytes.count - reader.at), offset: reader.at)
		}
		return ops
	}

	// MARK: encode helpers

	private static func appendU16(_ value: UInt16, to out: inout [UInt8]) {
		out.append(UInt8(truncatingIfNeeded: value))
		out.append(UInt8(truncatingIfNeeded: value >> 8))
	}

	private static func appendU32(_ value: UInt32, to out: inout [UInt8]) {
		out.append(UInt8(truncatingIfNeeded: value))
		out.append(UInt8(truncatingIfNeeded: value >> 8))
		out.append(UInt8(truncatingIfNeeded: value >> 16))
		out.append(UInt8(truncatingIfNeeded: value >> 24))
	}

	private static func appendUTF8(_ text: String, to out: inout [UInt8]) {
		for byte in text.utf8 {
			out.append(byte)
		}
	}

	private static func appendID(_ id: String, to out: inout [UInt8]) throws(DOMApplyError) {
		let count = id.utf8.count
		if count == 0 {
			throw DOMApplyError(reason: .emptyID, offset: out.count)
		}
		if count > maxIDBytes {
			throw DOMApplyError(reason: .idTooLong(count), offset: out.count)
		}
		appendU16(UInt16(count), to: &out)
		appendUTF8(id, to: &out)
	}

	private static func appendString16(_ text: String, limit: Int = 65_535, to out: inout [UInt8]) throws(DOMApplyError) {
		let count = text.utf8.count
		guard count <= limit else {
			throw DOMApplyError(reason: .stringTooLong(count), offset: out.count)
		}
		appendU16(UInt16(count), to: &out)
		appendUTF8(text, to: &out)
	}

	private static func appendString32(_ text: String, to out: inout [UInt8]) throws(DOMApplyError) {
		let count = text.utf8.count
		if count > maxPayloadBytes {
			throw DOMApplyError(reason: .payloadTooLarge(count), offset: out.count)
		}
		guard let declared = UInt32(exactly: count) else {
			throw DOMApplyError(reason: .stringTooLong(count), offset: out.count)
		}
		appendU32(declared, to: &out)
		appendUTF8(text, to: &out)
	}

	private static func appendFocusPosition(_ value: Int?, to out: inout [UInt8]) throws(DOMApplyError) {
		guard let value else {
			appendU32(focusNoneSentinel, to: &out)
			return
		}
		guard value >= 0, let raw = UInt32(exactly: value), raw != focusNoneSentinel else {
			throw DOMApplyError(reason: .selectionOutOfRange, offset: out.count)
		}
		appendU32(raw, to: &out)
	}

	private static func focusPosition(_ raw: UInt32, offset: Int) throws(DOMApplyError) -> Int? {
		if raw == focusNoneSentinel { return nil }
		guard let value = Int(exactly: raw) else {
			throw DOMApplyError(reason: .selectionOutOfRange, offset: offset)
		}
		return value
	}

	// MARK: decode cursor

	private struct Reader {
		let bytes: [UInt8]
		var at: Int

		init(_ bytes: [UInt8]) {
			self.bytes = bytes
			self.at = 0
		}

		var remaining: Int { bytes.count - at }

		mutating func u8() throws(DOMApplyError) -> UInt8 {
			guard remaining >= 1 else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let value = bytes[at]
			at += 1
			return value
		}

		mutating func u16() throws(DOMApplyError) -> UInt16 {
			guard remaining >= 2 else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let value = UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
			at += 2
			return value
		}

		mutating func u32() throws(DOMApplyError) -> UInt32 {
			guard remaining >= 4 else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let value = UInt32(bytes[at])
				| UInt32(bytes[at + 1]) << 8
				| UInt32(bytes[at + 2]) << 16
				| UInt32(bytes[at + 3]) << 24
			at += 4
			return value
		}

		/// decode `count` utf-8 bytes starting at `start` without advancing.
		func decodeUTF8(count: Int, at start: Int) throws(DOMApplyError) -> String {
			let range = start ..< start + count
			let text = bytes.withUnsafeBytes { raw -> String? in
				IslandUTF8.decode(UnsafeRawBufferPointer(rebasing: raw[range]))
			}
			guard let text else {
				throw DOMApplyError(reason: .invalidUTF8, offset: start)
			}
			return text
		}

		/// `count` raw bytes as strict utf-8; advances past them.
		mutating func rawString(count: Int) throws(DOMApplyError) -> String {
			guard remaining >= count else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let start = at
			at += count
			return try decodeUTF8(count: count, at: start)
		}

		/// a u16 length-prefixed utf-8 string; advances past it.
		mutating func string16() throws(DOMApplyError) -> String {
			let count = Int(try u16())
			return try rawString(count: count)
		}

		/// a u16 length-prefixed target id: non-empty, at most 256 bytes.
		mutating func id16() throws(DOMApplyError) -> String {
			let start = at
			let count = Int(try u16())
			if count == 0 {
				throw DOMApplyError(reason: .emptyID, offset: start)
			}
			if count > maxIDBytes {
				throw DOMApplyError(reason: .idTooLong(count), offset: start)
			}
			guard remaining >= count else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let textStart = at
			at += count
			return try decodeUTF8(count: count, at: textStart)
		}

		/// a u32 length-prefixed utf-8 string; advances past it.
		mutating func string32() throws(DOMApplyError) -> String {
			let start = at
			let declared = try u32()
			if declared > UInt32(maxPayloadBytes) {
				throw DOMApplyError(reason: .payloadTooLarge(Int(declared)), offset: start)
			}
			let count = Int(declared)
			guard remaining >= count else {
				throw DOMApplyError(reason: .truncated, offset: at)
			}
			let textStart = at
			at += count
			return try decodeUTF8(count: count, at: textStart)
		}
	}
}

// MARK: - the op-list sugar

public extension Array where Element == DOMApplyOp {
	/// encode this op list as a `dom_apply` frame.
	///
	/// the default is version 1, matching ``DOMApply/encode(_:version:)``: the
	/// engine's host decoder applies v1 only, so a v2 frame (opcodes 12–14) is
	/// the documented deferral.
	func encode(version: DOMApplyVersion = .v1) throws(DOMApplyError) -> [UInt8] {
		try DOMApply.encode(self, version: version)
	}
}
