import Testing
import WebUIWire

// the `dom_apply` v2 wire contract, pinned.
//
// the suite holds four agreements:
//
//   1. round-trip — every op 1...14 encodes to version 2 and decodes back to
//      the same value;
//   2. exact bytes — a small v1 and v2 frame are pinned byte-for-byte,
//      including the little-endian scalars, the `append` 65535 sentinel, the
//      `focus` 0xffffffff sentinel and the `scroll` f32 values;
//   3. version matrix — version 1 refuses opcodes 12-14, version 2 accepts
//      them, both refuse opcode 0 and 15+, and unknown version bytes throw;
//   4. refusal — malformed frames throw a typed `DOMApplyError` with the
//      expected reason and never trap.

private func expectReason(
	_ expected: DOMApplyError.Reason,
	sourceLocation: SourceLocation = #_sourceLocation,
	_ body: () throws -> Void
) {
	do {
		try body()
		Issue.record("expected DOMApplyError(\(expected)), but nothing threw", sourceLocation: sourceLocation)
	} catch let error as DOMApplyError {
		#expect(error.reason == expected, "got \(error.reason)", sourceLocation: sourceLocation)
	} catch {
		Issue.record("expected DOMApplyError(\(expected)), got \(error)", sourceLocation: sourceLocation)
	}
}

/// build a raw frame from a version byte and already-encoded op bytes.
private func rawFrame(version: UInt8, count: UInt16, opBytes: [UInt8]) -> [UInt8] {
	var bytes: [UInt8] = [version, UInt8(count & 0xFF), UInt8(count >> 8)]
	bytes.append(contentsOf: opBytes)
	return bytes
}

/// one op's encoded bytes without the frame header, via the public encoder.
private func encodedOp(_ op: DOMApplyOp, version: DOMApplyVersion = .v2) throws -> [UInt8] {
	let frame = try DOMApply.encode([op], version: version)
	return Array(frame.dropFirst(3))
}

@Suite("dom apply wire")
struct DOMApplyTests {

	// MARK: - op round-trips (1...14)

	@Test("op 1 replace round-trips")
	func replaceRoundTrip() throws {
		let ops: [DOMApplyOp] = [.replace(id: "main", html: "<p>hello</p>")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 1)
		#expect(ops[0].targetID == "main")
	}

	@Test("op 2 append round-trips with a before id and the end sentinel")
	func appendRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.append(id: "list", html: "<li>x</li>", before: "row-3"),
			.append(id: "list", html: "<li>y</li>", before: nil),
			.append(id: "list", html: "<li>z</li>", before: ""),
		]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 2)
	}

	@Test("op 3 text round-trips")
	func textRoundTrip() throws {
		let ops: [DOMApplyOp] = [.text(id: "title", text: "héllo — 世界")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 3)
	}

	@Test("op 4 morph round-trips")
	func morphRoundTrip() throws {
		let ops: [DOMApplyOp] = [.morph(id: "panel", html: "<div data-k=\"v\">m</div>")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 4)
	}

	@Test("op 5 setAttr round-trips")
	func setAttrRoundTrip() throws {
		let ops: [DOMApplyOp] = [.setAttr(id: "link", name: "aria-label", value: "open \"now\"")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 5)
	}

	@Test("op 6 removeAttr round-trips")
	func removeAttrRoundTrip() throws {
		let ops: [DOMApplyOp] = [.removeAttr(id: "link", name: "disabled")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 6)
	}

	@Test("op 7 setStyle round-trips")
	func setStyleRoundTrip() throws {
		let ops: [DOMApplyOp] = [.setStyle(id: "box", name: "transform", value: "translateX(2px)")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 7)
	}

	@Test("attribute and style name grammars are enforced on encode and decode")
	func nameGrammarsEnforced() throws {
		expectReason(.invalidAttributeName("")) {
			_ = try DOMApply.encode([.setAttr(id: "el", name: "", value: "v")])
		}
		expectReason(.invalidAttributeName("a b")) {
			_ = try DOMApply.encode([.setAttr(id: "el", name: "a b", value: "v")])
		}
		expectReason(.invalidAttributeName("a b")) {
			_ = try DOMApply.encode([.removeAttr(id: "el", name: "a b")])
		}
		expectReason(.invalidAttributeName("1abc")) {
			_ = try DOMApply.encode([.setAttr(id: "el", name: "1abc", value: "v")])
		}
		expectReason(.invalidStyleName("")) {
			_ = try DOMApply.encode([.setStyle(id: "el", name: "", value: "red")])
		}
		expectReason(.invalidStyleName("a b")) {
			_ = try DOMApply.encode([.setStyle(id: "el", name: "a b", value: "red")])
		}
		expectReason(.invalidStyleName("--")) {
			_ = try DOMApply.encode([.setStyle(id: "el", name: "--", value: "1")])
		}
		// decode refuses the same names from raw bytes: op 5 id "el", name "",
		// value "v" (a v1 frame the old encoder would have produced).
		expectReason(.invalidAttributeName("")) {
			_ = try DOMApply.decode(rawFrame(
				version: 1, count: 1,
				opBytes: [5, 2, 0, 0x65, 0x6c, 0, 0, 1, 0, 0, 0, 0x76]))
		}
		expectReason(.invalidStyleName("a b")) {
			_ = try DOMApply.decode(rawFrame(
				version: 1, count: 1,
				opBytes: [7, 2, 0, 0x65, 0x6c, 3, 0, 0x61, 0x20, 0x62, 1, 0, 0, 0, 0x76]))
		}
		// valid names still round-trip (including custom properties and vendor prefixes)
		let ok: [DOMApplyOp] = [
			.setAttr(id: "el", name: "data-x_1:y", value: "v"),
			.removeAttr(id: "el", name: "disabled"),
			.setStyle(id: "el", name: "-webkit-transform", value: "none"),
			.setStyle(id: "el", name: "--custom-prop", value: "1"),
		]
		let encoded = try DOMApply.encode(ok)
		#expect(try DOMApply.decode(encoded) == ok)
	}

	@Test("op 8 toggleClass round-trips all three forces")
	func toggleClassRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.toggleClass(id: "row", name: "is-open", force: .remove),
			.toggleClass(id: "row", name: "is-open", force: .add),
			.toggleClass(id: "row", name: "is-open", force: .toggle),
		]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 8)
		#expect(DOMToggleForce.remove.rawValue == 0)
		#expect(DOMToggleForce.add.rawValue == 1)
		#expect(DOMToggleForce.toggle.rawValue == 2)
	}

	@Test("op 9 setProp round-trips")
	func setPropRoundTrip() throws {
		let ops: [DOMApplyOp] = [.setProp(id: "input", name: "value", value: "draft")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 9)
	}

	@Test("op 10 reorder round-trips")
	func reorderRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.reorder(id: "list", childIDs: ["a", "b", "c"]),
			.reorder(id: "list", childIDs: []),
		]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 10)
	}

	@Test("op 11 remove round-trips")
	func removeRoundTrip() throws {
		let ops: [DOMApplyOp] = [.remove(id: "row-1")]
		let bytes = try DOMApply.encode(ops)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 11)
	}

	@Test("op 12 focus round-trips positions, sentinel and flags")
	func focusRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.focus(id: "field", start: 2, end: 5, flags: .select),
			.focus(id: "field", start: nil, end: nil, flags: DOMFocusFlags(rawValue: 0)),
			.focus(id: "field", start: 0, end: 0, flags: DOMFocusFlags(rawValue: 0x03)),
		]
		let bytes = try DOMApply.encode(ops, version: .v2)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 12)
		#expect(ops[0].targetID == "field")
	}

	@Test("op 13 scroll round-trips f32 values and the smooth flag")
	func scrollRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.scroll(id: "pane", top: 1.5, left: -2.0, smooth: true),
			.scroll(id: "pane", top: 0, left: 0, smooth: false),
			.scroll(id: "pane", top: 120.25, left: 33.125, smooth: true),
		]
		let bytes = try DOMApply.encode(ops, version: .v2)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 13)
	}

	@Test("op 14 dispatch round-trips")
	func dispatchRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.dispatch(id: "panel", event: "webui-open", detail: "{\"n\":1}"),
			.dispatch(id: "panel", event: "go", detail: ""),
		]
		let bytes = try DOMApply.encode(ops, version: .v2)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(ops[0].opcode == 14)
		#expect(DOMApply.isValidEventName("webui:open") == false)
	}

	@Test("op 14 dispatch accepts the grammar characters")
	func dispatchEventNameGrammar() throws {
		let ops: [DOMApplyOp] = [
			.dispatch(id: "panel", event: "abcXYZ019_-", detail: "d"),
			.dispatch(id: "panel", event: "a", detail: ""),
		]
		let bytes = try DOMApply.encode(ops, version: .v2)
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(DOMApply.isValidEventName("abcXYZ019_-"))
		#expect(!DOMApply.isValidEventName(""))
		#expect(!DOMApply.isValidEventName("a b"))
		#expect(!DOMApply.isValidEventName("a.b"))
		#expect(!DOMApply.isValidEventName("a:b"))
	}

	// MARK: - exact-byte fixtures

	@Test("v1 exact bytes: remove and append-at-end")
	func v1ExactBytes() throws {
		let ops: [DOMApplyOp] = [
			.remove(id: "a"),
			.append(id: "b", html: "<i>", before: nil),
		]
		let expected: [UInt8] = [
			// version 1, count 2 (LE)
			0x01, 0x02, 0x00,
			// op 11 remove: id16("a")
			0x0B, 0x01, 0x00, 0x61,
			// op 2 append: id16("b"), html32("<i>"), before16 = 0xffff
			0x02, 0x01, 0x00, 0x62,
			0x03, 0x00, 0x00, 0x00, 0x3C, 0x69, 0x3E,
			0xFF, 0xFF,
		]
		let encoded = try DOMApply.encode(ops, version: .v1)
		#expect(encoded == expected)
		#expect(try DOMApply.decode(expected) == ops)
		#expect(try ops.encode(version: .v1) == expected)
	}

	@Test("v2 exact bytes: focus sentinel, scroll f32, dispatch")
	func v2ExactBytes() throws {
		let ops: [DOMApplyOp] = [
			.focus(id: "i", start: nil, end: nil, flags: .select),
			.scroll(id: "s", top: 1.5, left: -2.0, smooth: true),
			.dispatch(id: "d", event: "go", detail: "x"),
		]
		let expected: [UInt8] = [
			// version 2, count 3 (LE)
			0x02, 0x03, 0x00,
			// op 12 focus: id16("i"), start 0xffffffff LE, end 0xffffffff LE, flags
			0x0C, 0x01, 0x00, 0x69,
			0xFF, 0xFF, 0xFF, 0xFF,
			0xFF, 0xFF, 0xFF, 0xFF,
			0x01,
			// op 13 scroll: id16("s"), top 1.5 (0x3fc00000 LE), left -2.0 (0xc0000000 LE), flags
			0x0D, 0x01, 0x00, 0x73,
			0x00, 0x00, 0xC0, 0x3F,
			0x00, 0x00, 0x00, 0xC0,
			0x01,
			// op 14 dispatch: id16("d"), event16("go"), detail32("x")
			0x0E, 0x01, 0x00, 0x64,
			0x02, 0x00, 0x67, 0x6F,
			0x01, 0x00, 0x00, 0x00, 0x78,
		]
		let encoded = try DOMApply.encode(ops, version: .v2)
		#expect(encoded == expected)
		#expect(try DOMApply.decode(expected) == ops)
	}

	@Test("exact bytes: toggleClass force and id16 length")
	func toggleClassExactBytes() throws {
		let op = DOMApplyOp.toggleClass(id: "ab", name: "on", force: .add)
		#expect(try encodedOp(op) == [
			0x08,
			0x02, 0x00, 0x61, 0x62,
			0x02, 0x00, 0x6F, 0x6E,
			0x01,
		])
	}

	// MARK: - version matrix

	@Test("version 1 refuses opcodes 12-14")
	func v1RefusesV2Opcodes() throws {
		for op in [
			DOMApplyOp.focus(id: "a", start: 0, end: 0, flags: DOMFocusFlags(rawValue: 0)),
			.scroll(id: "a", top: 1, left: 2, smooth: false),
			.dispatch(id: "a", event: "go", detail: ""),
		] {
			expectReason(.opcodeNotInVersion(opcode: op.opcode, version: 1)) {
				_ = try DOMApply.encode([op], version: .v1)
			}
			let full = try DOMApply.encode([op], version: .v2)
			var asV1 = full
			asV1[0] = 1
			expectReason(.opcodeNotInVersion(opcode: op.opcode, version: 1)) {
				_ = try DOMApply.decode(asV1)
			}
		}
		// minimal frame: the opcode gate fires before the id/payload read
		expectReason(.opcodeNotInVersion(opcode: 12, version: 1)) {
			_ = try DOMApply.decode([0x01, 0x01, 0x00, 0x0C])
		}
	}

	@Test("version 2 accepts opcodes 12-14")
	func v2AcceptsV2Opcodes() throws {
		let ops: [DOMApplyOp] = [
			.focus(id: "a", start: 1, end: 1, flags: .select),
			.scroll(id: "a", top: 0, left: 0, smooth: false),
			.dispatch(id: "a", event: "go", detail: "x"),
		]
		let bytes = try DOMApply.encode(ops, version: .v2)
		#expect(bytes[0] == 2)
		#expect(try DOMApply.decode(bytes) == ops)
	}

	@Test("the default encode version is 1 — the only version the engine applies")
	func defaultEncodeVersionIsV1() throws {
		let ops: [DOMApplyOp] = [
			.replace(id: "a", html: "<p>x</p>"),
			.setAttr(id: "a", name: "title", value: "t"),
		]
		let bytes = try DOMApply.encode(ops)
		#expect(bytes[0] == 1, "default encode emitted version \\(bytes[0])")
		#expect(try DOMApply.decode(bytes) == ops)
		#expect(try ops.encode() == bytes, "the array sugar default must match DOMApply.encode")
		// a v2 opcode is refused by the v1 default (the documented v2 deferral)
		expectReason(.opcodeNotInVersion(opcode: 12, version: 1)) {
			_ = try DOMApply.encode([.focus(id: "a", start: nil, end: nil, flags: DOMFocusFlags(rawValue: 0))])
		}
		// v2 stays reachable on request and round-trips through the swift codec
		let v2 = try DOMApply.encode([.dispatch(id: "a", event: "go", detail: "x")], version: .v2)
		#expect(v2[0] == 2)
	}

	@Test("version 2 decodes and re-encodes through the explicit version door")
	func v2ExplicitRoundTrip() throws {
		let ops: [DOMApplyOp] = [
			.focus(id: "a", start: 0, end: 2, flags: .select),
			.scroll(id: "a", top: 1.5, left: -2.0, smooth: true),
			.dispatch(id: "a", event: "go", detail: "x"),
		]
		#expect(try DOMApply.decode(try DOMApply.encode(ops, version: .v2)) == ops)
	}

	@Test("both versions refuse opcode 0 and 15+")
	func unknownOpcodesRejected() throws {
		for version: UInt8 in [1, 2] {
			for code: UInt8 in [0, 15, 16, 255] {
				let frame = rawFrame(version: version, count: 1, opBytes: [code, 0x01, 0x00, 0x61])
				expectReason(.unknownOpcode(code)) {
					_ = try DOMApply.decode(frame)
				}
			}
		}
		// the opcode gate fires before the id read
		expectReason(.unknownOpcode(15)) {
			_ = try DOMApply.decode([0x02, 0x01, 0x00, 0x0F])
		}
	}

	@Test("unknown version bytes are refused")
	func unknownVersionRejected() throws {
		for version: UInt8 in [0, 3, 255] {
			expectReason(.unsupportedVersion(version)) {
				_ = try DOMApply.decode([version, 0x01, 0x00, 0x0B, 0x01, 0x00, 0x61])
			}
		}
	}

	// MARK: - bounds and refusal

	@Test("truncated header throws truncated")
	func truncatedHeader() throws {
		expectReason(.truncated) { _ = try DOMApply.decode([]) }
		expectReason(.truncated) { _ = try DOMApply.decode([0x02]) }
		expectReason(.truncated) { _ = try DOMApply.decode([0x02, 0x01]) }
		// header intact, op bytes missing
		expectReason(.truncated) { _ = try DOMApply.decode([0x02, 0x01, 0x00]) }
		expectReason(.truncated) { _ = try DOMApply.decode([0x02, 0x01, 0x00, 0x0B]) }
	}

	@Test("truncated strings throw truncated")
	func truncatedStrings() throws {
		// id16 claims 5 bytes, 2 remain
		expectReason(.truncated) {
			_ = try DOMApply.decode([0x02, 0x01, 0x00, 0x0B, 0x05, 0x00, 0x61, 0x62])
		}
		// html32 claims 10 bytes, 3 remain
		expectReason(.truncated) {
			_ = try DOMApply.decode([0x02, 0x01, 0x00, 0x01, 0x01, 0x00, 0x61, 0x0A, 0x00, 0x00, 0x00, 0x78, 0x79, 0x7A])
		}
		// value32 claims 4 bytes, 1 remains
		expectReason(.truncated) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x05, 0x01, 0x00, 0x61,
				0x01, 0x00, 0x6E,
				0x04, 0x00, 0x00, 0x00, 0x76,
			])
		}
		// append before16 claims 4 bytes, 1 remains
		expectReason(.truncated) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x02, 0x01, 0x00, 0x61,
				0x01, 0x00, 0x00, 0x00, 0x78,
				0x04, 0x00, 0x62,
			])
		}
	}

	@Test("count mismatch throws truncated or trailingBytes")
	func countMismatch() throws {
		let oneOp = try encodedOp(.remove(id: "a"))
		// count says 2, only one op present
		expectReason(.truncated) {
			_ = try DOMApply.decode(rawFrame(version: 2, count: 2, opBytes: oneOp))
		}
		// count says 1, two ops present
		expectReason(.trailingBytes(oneOp.count)) {
			_ = try DOMApply.decode(rawFrame(version: 2, count: 1, opBytes: oneOp + oneOp))
		}
		// count 0 is outside the contract
		expectReason(.opCountOutOfRange(0)) {
			_ = try DOMApply.decode([0x02, 0x00, 0x00])
		}
		expectReason(.opCountOutOfRange(0)) {
			_ = try DOMApply.encode([])
		}
	}

	@Test("payload over 1 MiB is refused")
	func oversizePayload() throws {
		let oversize = [UInt8](repeating: 0, count: DOMApply.maxPayloadBytes + 1)
		expectReason(.payloadTooLarge(DOMApply.maxPayloadBytes + 1)) {
			_ = try DOMApply.decode(oversize)
		}
		// a string32 length prefix claiming over 1 MiB in a tiny frame
		var frame: [UInt8] = [0x02, 0x01, 0x00, 0x03, 0x01, 0x00, 0x61]
		let declared = UInt32(DOMApply.maxPayloadBytes + 1)
		frame.append(contentsOf: [
			UInt8(declared & 0xFF),
			UInt8((declared >> 8) & 0xFF),
			UInt8((declared >> 16) & 0xFF),
			UInt8((declared >> 24) & 0xFF),
		])
		expectReason(.payloadTooLarge(DOMApply.maxPayloadBytes + 1)) {
			_ = try DOMApply.decode(frame)
		}
		// encoding a string over 1 MiB is refused too
		let big = String(repeating: "x", count: DOMApply.maxPayloadBytes + 1)
		expectReason(.payloadTooLarge(DOMApply.maxPayloadBytes + 1)) {
			_ = try DOMApply.encode([.text(id: "a", text: big)])
		}
	}

	@Test("more than 1024 ops is refused")
	func tooManyOps() throws {
		let tooMany = [DOMApplyOp](repeating: .remove(id: "a"), count: DOMApply.maxOps + 1)
		expectReason(.opCountOutOfRange(DOMApply.maxOps + 1)) {
			_ = try DOMApply.encode(tooMany)
		}
		// header count 1025 (0x0401 LE), no op bytes needed — the count gate fires first
		expectReason(.opCountOutOfRange(1025)) {
			_ = try DOMApply.decode([0x02, 0x01, 0x04])
		}
		// 1024 is allowed (count header only; op read then truncates)
		expectReason(.truncated) {
			_ = try DOMApply.decode([0x02, 0x00, 0x04])
		}
	}

	@Test("ids over 256 bytes and empty ids are refused")
	func idBounds() throws {
		let longID = String(repeating: "a", count: 257)
		expectReason(.idTooLong(257)) {
			_ = try DOMApply.encode([.remove(id: longID)])
		}
		expectReason(.emptyID) {
			_ = try DOMApply.encode([.remove(id: "")])
		}
		// decode: id16 length 257 with the bytes present
		var frame: [UInt8] = [0x02, 0x01, 0x00, 0x0B, 0x01, 0x01]
		frame.append(contentsOf: [UInt8](repeating: 0x61, count: 257))
		expectReason(.idTooLong(257)) {
			_ = try DOMApply.decode(frame)
		}
		// decode: id16 length 0
		expectReason(.emptyID) {
			_ = try DOMApply.decode([0x02, 0x01, 0x00, 0x0B, 0x00, 0x00])
		}
		// 256 bytes is allowed
		let exactID = String(repeating: "a", count: 256)
		let bytes = try DOMApply.encode([.remove(id: exactID)])
		#expect(try DOMApply.decode(bytes) == [.remove(id: exactID)])
		// reorder child ids obey the same cap
		expectReason(.idTooLong(257)) {
			_ = try DOMApply.encode([.reorder(id: "a", childIDs: [longID])])
		}
		expectReason(.emptyID) {
			_ = try DOMApply.encode([.reorder(id: "a", childIDs: [""])])
		}
	}

	@Test("bad dispatch event names are refused on both sides")
	func badDispatchEventName() throws {
		for name in ["", "a b", "a.b", "a:b", "a/b", "é", "a\n"] {
			expectReason(.invalidEventName(name)) {
				_ = try DOMApply.encode([.dispatch(id: "a", event: name, detail: "")], version: .v2)
			}
		}
		// decode: event16 "a b"
		let frame: [UInt8] = [
			0x02, 0x01, 0x00,
			0x0E, 0x01, 0x00, 0x61,
			0x03, 0x00, 0x61, 0x20, 0x62,
			0x00, 0x00, 0x00, 0x00,
		]
		expectReason(.invalidEventName("a b")) {
			_ = try DOMApply.decode(frame)
		}
	}

	@Test("toggleClass force outside 0/1/2 is refused")
	func invalidToggleForce() throws {
		let frame: [UInt8] = [
			0x02, 0x01, 0x00,
			0x08, 0x01, 0x00, 0x61,
			0x01, 0x00, 0x6E,
			0x03,
		]
		expectReason(.invalidToggleForce(3)) {
			_ = try DOMApply.decode(frame)
		}
	}

	@Test("reorder child list bounds are enforced")
	func reorderBounds() throws {
		let tooMany = [String](repeating: "a", count: DOMApply.maxReorderChildren + 1)
		expectReason(.reorderCountOutOfRange(DOMApply.maxReorderChildren + 1)) {
			_ = try DOMApply.encode([.reorder(id: "a", childIDs: tooMany)])
		}
		// count 4097 (0x1001 LE)
		expectReason(.reorderCountOutOfRange(4097)) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x0A, 0x01, 0x00, 0x61,
				0x01, 0x10,
			])
		}
		// count says 2 children, only one id present
		expectReason(.truncated) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x0A, 0x01, 0x00, 0x61,
				0x02, 0x00,
				0x01, 0x00, 0x62,
			])
		}
		// count says 2, the second id's length overruns
		expectReason(.truncated) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x0A, 0x01, 0x00, 0x61,
				0x02, 0x00,
				0x01, 0x00, 0x62,
				0x05, 0x00, 0x63,
			])
		}
	}

	@Test("invalid utf-8 in ids and strings is refused")
	func invalidUTF8() throws {
		// id byte 0xFF
		expectReason(.invalidUTF8) {
			_ = try DOMApply.decode([0x02, 0x01, 0x00, 0x0B, 0x01, 0x00, 0xFF])
		}
		// html32 with a lone continuation byte
		expectReason(.invalidUTF8) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x03, 0x01, 0x00, 0x61,
				0x01, 0x00, 0x00, 0x00, 0x80,
			])
		}
	}

	@Test("focus selection bounds and scroll flag bits are refused")
	func fieldBounds() throws {
		expectReason(.selectionOutOfRange) {
			_ = try DOMApply.encode([.focus(id: "a", start: -1, end: nil, flags: .select)], version: .v2)
		}
		expectReason(.selectionOutOfRange) {
			_ = try DOMApply.encode([
				.focus(id: "a", start: nil, end: Int(DOMApply.focusNoneSentinel), flags: .select),
			], version: .v2)
		}
		// scroll flags with an unknown bit set
		expectReason(.invalidFlags(0x02)) {
			_ = try DOMApply.decode([
				0x02, 0x01, 0x00,
				0x0D, 0x01, 0x00, 0x61,
				0x00, 0x00, 0x00, 0x00,
				0x00, 0x00, 0x00, 0x00,
				0x02,
			])
		}
	}

	@Test("append before16 colliding with the end sentinel is refused")
	func appendBeforeSentinelCollision() throws {
		let huge = String(repeating: "b", count: 65_535)
		expectReason(.stringTooLong(65_535)) {
			_ = try DOMApply.encode([.append(id: "a", html: "", before: huge)])
		}
	}
}
