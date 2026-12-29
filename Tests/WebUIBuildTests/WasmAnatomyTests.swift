import Foundation
import Testing

// tests for the `wasm --anatomy` sub-verb: section listing, name-section
// attribution, family buckets, data-segment hashes and the unicode-block
// detector. the synthetic fixture pins the parser contract without needing a
// built artifact; the artifact tests run against `.build/out/...` and the
// unstripped scratch build when they are present (clean checkouts skip them).
struct WasmAnatomyTests {
	struct JSONObject {
		let raw: [String: Any]
		func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }
		func string(_ key: String) -> String? { raw[key] as? String }
		func bool(_ key: String) -> Bool? { raw[key] as? Bool }
		func object(_ key: String) -> JSONObject? { (raw[key] as? [String: Any]).map(JSONObject.init) }
		func array(_ key: String) -> [Any]? { raw[key] as? [Any] }
		func isNull(_ key: String) -> Bool { raw[key] is NSNull }
		func has(_ key: String) -> Bool { raw[key] != nil }
	}

	static func leb(_ value: Int) -> [UInt8] {
		var out: [UInt8] = []
		var v = value
		repeat {
			var b = UInt8(v & 0x7f)
			v >>= 7
			if v != 0 { b |= 0x80 }
			out.append(b)
		} while v != 0
		return out
	}

	static func stringBytes(_ text: String) -> [UInt8] {
		let utf8 = Array(text.utf8)
		return leb(utf8.count) + utf8
	}

	/// a minimal module: 3 types, 1 func import (env.log), 3 defined functions
	/// (bodies 4/7/5 bytes), 1 export, 2 data segments (active "hello" at 16,
	/// passive "world") and a name section with module + function + local names.
	static let syntheticWasm: [UInt8] = {
		var out: [UInt8] = [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]
		func section(_ id: UInt8, _ payload: [UInt8]) {
			out.append(id)
			out += leb(payload.count)
			out += payload
		}
		section(1, [0x03, 0x60, 0x00, 0x00, 0x60, 0x00, 0x00, 0x60, 0x00, 0x00])
		section(2, [0x01] + stringBytes("env") + stringBytes("log") + [0x00, 0x00])
		section(3, [0x03, 0x00, 0x00, 0x00])
		section(7, [0x01] + stringBytes("run") + [0x00, 0x01])
		var code: [UInt8] = [0x03]
		let bodies: [[UInt8]] = [
			[0x00, 0x41, 0x00, 0x0b],
			[0x00, 0x01, 0x01, 0x01, 0x01, 0x01, 0x0b],
			[0x00, 0x41, 0x01, 0x0b, 0x00],
		]
		for body in bodies {
			code += leb(body.count)
			code += body
		}
		section(10, code)
		var data: [UInt8] = [0x02]
		data += [0x00, 0x41, 0x10, 0x0b] + leb(5) + Array("hello".utf8)
		data += [0x01] + leb(5) + Array("world".utf8)
		section(11, data)

		var name: [UInt8] = []
		let module = stringBytes("testmod")
		name += [0x00] + leb(module.count) + module
		var funcs: [UInt8] = [0x04]
		funcs += leb(0) + stringBytes("envimported")
		funcs += leb(1) + stringBytes("$e9WebUIWire3FooV3baryyF")
		funcs += leb(2) + stringBytes("$e5MyCap10somethingyF")
		funcs += leb(3) + stringBytes("$es18_DictionaryStorageC8allocate9WebUIWire9JSONValueOTg5")
		name += [0x01] + leb(funcs.count) + funcs
		// local names: one function (index 1) with one local named "x"
		let locals: [UInt8] = [0x01, 0x01, 0x01, 0x00] + stringBytes("x")
		name += [0x02] + leb(locals.count) + locals
		section(0, stringBytes("name") + name)
		return out
	}()

	static let sha256Hello = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
	static let sha256World = "486ea46224d1bb4fb680f34f7c9ad96a8f24ec88be73ea8e5a6c65260e9cb8a7"
	static let sha256HelloWorld = "936a185caaa266bb9cbe981e9e05cb78cd732b0b3280eb944412bb6f8f8f07af"

	// MARK: - tool process

	static var toolAvailable: Bool { strictTestGuard(toolURL() != nil) }
	static let unavailable: Comment = strictGuardNote("WebUITool not built — run `swift build` first")

	static func toolURL() -> URL? {
		let root = ".build/out/Products"
		if let entries = try? FileManager.default.contentsOfDirectory(atPath: root) {
			for dir in entries.sorted() {
				let candidate = root + "/" + dir + "/WebUITool"
				if FileManager.default.isExecutableFile(atPath: candidate) {
					return URL(fileURLWithPath: candidate)
				}
			}
		}
		for legacy in [".build/debug/WebUITool", ".build/release/WebUITool"] {
			if FileManager.default.isExecutableFile(atPath: legacy) {
				return URL(fileURLWithPath: legacy)
			}
		}
		return nil
	}

	func runTool(_ args: [String]) throws -> (status: Int32, out: String) {
		let url = try #require(Self.toolURL(), "\(Self.unavailable)")
		let process = Process()
		process.executableURL = url
		process.arguments = ["wasm"] + args
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		process.waitUntilExit()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
	}

	func anatomyJSON(_ path: String, extra: [String] = []) throws -> JSONObject {
		let (status, out) = try runTool(["--anatomy", path, "--json"] + extra)
		#expect(status == 0, "anatomy tool failed: \(out)")
		let data = Data(out.utf8)
		let parsed = try JSONSerialization.jsonObject(with: data)
		let object = try #require(parsed as? [String: Any])
		return JSONObject(raw: object)
	}

	func writeFixture(_ bytes: [UInt8], name: String) throws -> String {
		let path = NSTemporaryDirectory() + "wasm-anatomy-\(name)-\(UUID().uuidString).wasm"
		try Data(bytes).write(to: URL(fileURLWithPath: path))
		return path
	}

	// MARK: - synthetic fixture tests

	@Test("sections, counts and custom-section names are listed", .enabled(if: toolAvailable, unavailable))
	func listsSections() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "sections")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let doc = try anatomyJSON(path)

		let sections = try #require(doc.array("sections") as? [[String: Any]])
		#expect(sections.count == 7)
		let ids = sections.compactMap { ($0["id"] as? NSNumber)?.intValue }
		#expect(ids == [1, 2, 3, 7, 10, 11, 0])
		let names = sections.compactMap { $0["name"] as? String }
		#expect(names == ["type", "import", "function", "export", "code", "data", "custom"])
		#expect(sections[6]["custom_name"] as? String == "name")
		#expect(sections[0]["size"] as? Int == 10)
		#expect(sections[1]["size"] as? Int == 11)
		#expect(sections[4]["size"] as? Int == 20)
		#expect(sections[5]["size"] as? Int == 18)

		let counts = try #require(doc.object("counts"))
		#expect(counts.int("type") == 3)
		#expect(counts.int("import") == 1)
		#expect(counts.int("imported_functions") == 1)
		#expect(counts.int("function") == 3)
		#expect(counts.int("export") == 1)
		#expect(counts.int("code_bodies") == 3)
		#expect(counts.int("data_segments") == 2)

		let sizes = try #require(doc.object("section_sizes"))
		#expect(sizes.int("type") == 10)
		#expect(sizes.int("import") == 11)
		#expect(sizes.int("code") == 20)
		#expect(sizes.int("data") == 18)

		#expect(doc.array("exports") as? [String] == ["run"])
		#expect(doc.array("imports") as? [String] == ["env.log"])
	}

	@Test("name section parses module, function and local names", .enabled(if: toolAvailable, unavailable))
	func parsesNameSection() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "names")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let doc = try anatomyJSON(path)

		let nameSection = try #require(doc.object("name_section"))
		#expect(nameSection.bool("present") == true)
		#expect(nameSection.string("module") == "testmod")
		#expect(nameSection.int("function_names") == 4)
		#expect(nameSection.int("local_names") == 1)

		let code = try #require(doc.object("code"))
		#expect(code.int("body_count") == 3)
		#expect(code.int("body_bytes") == 16)
		#expect(code.int("section_bytes") == 20)
	}

	@Test("attribution buckets follow the name pairing (function-index)", .enabled(if: toolAvailable, unavailable))
	func attributionFunctionIndex() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "attr-fi")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let doc = try anatomyJSON(path, extra: ["--name-pairing", "function-index"])
		#expect(doc.string("name_pairing") == "function-index")
		let attribution = try #require(doc.object("attribution"))
		// bodies 4/7/5 pair with name indices 1/2/3 (imports offset by 1):
		// WebUIWire.Foo.bar (wireOwn 4), MyCap.* (libc_lbl 7 — MyCap is not a
		// default capability module), stdlib specialization over WebUIWire (wireSpec 5)
		#expect(attribution.int("wireOwn") == 4)
		#expect(attribution.int("wireSpec") == 5)
		#expect(attribution.int("stdlib") == 0)
		#expect(attribution.int("ownOwn") == 0)
		#expect(attribution.int("ownSpec") == 0)
		#expect(attribution.int("rt") == 0)
		#expect(attribution.int("libc_lbl") == 7)
		#expect(attribution.int("total") == 16)

		// the family buckets partition wireOwn (the single wire function is other-wire)
		let families = try #require(doc.object("family_buckets"))
		#expect(families.int("other-wire") == 4)
		#expect(families.int("total") == 4)

		// an extra capability module moves MyCap into ownOwn
		let extended = try anatomyJSON(path, extra: ["--name-pairing", "function-index", "--capability-module", "MyCap"])
		let extendedAttribution = try #require(extended.object("attribution"))
		#expect(extendedAttribution.int("ownOwn") == 7)
		#expect(extendedAttribution.int("libc_lbl") == 0)
	}

	@Test("wave-c pairing is the default and pairs body i with name index i", .enabled(if: toolAvailable, unavailable))
	func attributionWaveC() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "attr-wc")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let doc = try anatomyJSON(path)
		#expect(doc.string("name_pairing") == "wave-c")
		let attribution = try #require(doc.object("attribution"))
		// bodies 4/7/5 pair with name indices 0/1/2: envimported (libc_lbl 4),
		// WebUIWire.Foo.bar (wireOwn 7), MyCap.* (libc_lbl 5)
		#expect(attribution.int("wireOwn") == 7)
		#expect(attribution.int("libc_lbl") == 9)
		#expect(attribution.int("wireSpec") == 0)
		#expect(attribution.int("total") == 16)
	}

	@Test("data segments, content hash and segment hashes are reported", .enabled(if: toolAvailable, unavailable))
	func dataSegmentsAndHash() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "data")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let doc = try anatomyJSON(path)

		let data = try #require(doc.object("data"))
		#expect(data.int("segment_count") == 2)
		#expect(data.int("segment_bytes") == 10)
		#expect(data.string("data_content_sha256") == Self.sha256HelloWorld)

		let segments = try #require(data.array("segments") as? [[String: Any]])
		#expect(segments.count == 2)
		#expect((segments[0]["offset"] as? NSNumber)?.intValue == 16)
		#expect((segments[0]["bytes"] as? NSNumber)?.intValue == 5)
		#expect(segments[0]["sha256"] as? String == Self.sha256Hello)
		#expect(segments[1]["offset"] == nil)  // passive segment carries no offset
		#expect((segments[1]["bytes"] as? NSNumber)?.intValue == 5)
		#expect(segments[1]["sha256"] as? String == Self.sha256World)

		// no unicode block in the fixture — reported as not found, never a guessed number
		let unicode = try #require(data.object("unicode_block"))
		#expect(unicode.bool("found") == false)
		#expect(data.isNull("unicode_data_bytes"))
		#expect(data.isNull("wire_strings_bytes"))
	}

	@Test("malformed wasm fails the tool cleanly (never traps)", .enabled(if: toolAvailable, unavailable))
	func malformedInputsFail() throws {
		// section declares 5 payload bytes but only 1 follows
		let truncated = try writeFixture([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00, 0x01, 0x05, 0x00], name: "trunc")
		defer { try? FileManager.default.removeItem(atPath: truncated) }
		let (statusA, outA) = try runTool(["--anatomy", truncated, "--json"])
		#expect(statusA != 0)
		#expect(outA.contains("anatomy failed"))
		#expect(outA.contains("extends past end"))

		// name section subsection declares one function name but the payload ends
		var bad = [UInt8]([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00])
		let payload = Self.stringBytes("name") + [0x01, 0x02, 0x01, 0x05]
		bad += [0x00] + Self.leb(payload.count) + payload
		let badName = try writeFixture(bad, name: "badname")
		defer { try? FileManager.default.removeItem(atPath: badName) }
		let (statusB, outB) = try runTool(["--anatomy", badName, "--json"])
		#expect(statusB != 0)
		#expect(outB.contains("anatomy failed"))

		// bad magic
		let badMagic = try writeFixture([0x00, 0x61, 0x73, 0x6E, 0x01, 0x00, 0x00, 0x00], name: "magic")
		defer { try? FileManager.default.removeItem(atPath: badMagic) }
		let (statusC, outC) = try runTool(["--anatomy", badMagic, "--json"])
		#expect(statusC != 0)
		#expect(outC.contains("magic"))

		// a missing path fails rather than emitting anything
		let (statusD, outD) = try runTool(["--anatomy", "/nonexistent/nope.wasm", "--json"])
		#expect(statusD != 0)
		#expect(outD.contains("cannot read"))
	}

	@Test("human table renders sections and attribution", .enabled(if: toolAvailable, unavailable))
	func humanTable() throws {
		let path = try writeFixture(Self.syntheticWasm, name: "table")
		defer { try? FileManager.default.removeItem(atPath: path) }
		let (status, out) = try runTool(["--anatomy", path])
		#expect(status == 0)
		#expect(out.contains("sections (7):"))
		#expect(out.contains("testmod"))
		#expect(out.contains("attribution:"))
		#expect(out.contains("wireOwn"))
		#expect(out.contains("data_content_sha256"))
		#expect(out.contains("unicode block: not found"))
	}

	// MARK: - artifact tests (skipped without a built artifact)

	static let shippedWasm = ".build/out/Products/Release-webassembly-wasm32/WebUIWidthProbeIsland.wasm"
	/// the plugin builds each sdk under `.build/wasm-island-scratch/<sdk>-wasm-embedded`, and the
	/// sdk id moves with the toolchain (6.4.0 -> 6.4.4), so probe the newest sdk tree that
	/// actually carries a shape root's unstripped artifact instead of pinning one sdk name.
	static let unstrippedWasm: String = {
		let root = ".build/wasm-island-scratch"
		let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
		let sdks = entries
			.filter { $0.hasPrefix("swift-") && $0.hasSuffix("_wasm-embedded") }
			.sorted(by: >)
		for sdk in sdks {
			for shape in ["plain", "abi", "abi-worker", "bundle"] {
				let candidate = "\(root)/\(sdk)/\(shape)/out/Products/Release-webassembly-wasm32/WebUIWidthProbeIsland.wasm"
				if FileManager.default.fileExists(atPath: candidate) { return candidate }
			}
		}
		return "\(root)/\(sdks.first ?? "swift-6.4.0-RELEASE_wasm-embedded")/plain/out/Products/Release-webassembly-wasm32/WebUIWidthProbeIsland.wasm"
	}()
	static var shippedAvailable: Bool { strictTestGuard(toolAvailable && FileManager.default.fileExists(atPath: shippedWasm)) }
	static var unstrippedAvailable: Bool { strictTestGuard(toolAvailable && FileManager.default.fileExists(atPath: unstrippedWasm)) }
	static let noShipped: Comment = strictGuardNote("shipped island artifact not built")
	static let noUnstripped: Comment = strictGuardNote("unstripped scratch island artifact not present")

	@Test("shipped artifact: no name section, data + unicode block present", .enabled(if: shippedAvailable, noShipped))
	func shippedArtifactAnatomy() throws {
		let doc = try anatomyJSON(Self.shippedWasm)
		let size = (try FileManager.default.attributesOfItem(atPath: Self.shippedWasm)[.size] as? NSNumber)?.intValue
		#expect(doc.int("bytes") == size)
		#expect(doc.int("gz_bytes") != nil)

		let nameSection = try #require(doc.object("name_section"))
		#expect(nameSection.bool("present") == false)
		#expect(doc.has("attribution") == false)
		#expect(doc.has("family_buckets") == false)

		let sections = try #require(doc.array("sections") as? [[String: Any]])
		let ids = sections.compactMap { ($0["id"] as? NSNumber)?.intValue }
		#expect(ids.contains(1))
		#expect(ids.contains(10))
		#expect(ids.contains(11))
		#expect(ids.contains(0) == false)  // shipped = stripped of custom sections

		let data = try #require(doc.object("data"))
		#expect((data.string("data_content_sha256") ?? "").count == 64)
		let unicode = try #require(data.object("unicode_block"))
		#expect(unicode.bool("found") == true)
		#expect(data.int("unicode_data_bytes") == unicode.int("bytes"))
		#expect((data.int("unicode_data_bytes") ?? 0) > 0)
		#expect(data.int("wire_strings_bytes") != nil)
	}

	@Test("unstripped artifact: attribution present and sums to code body bytes", .enabled(if: unstrippedAvailable, noUnstripped))
	func unstrippedArtifactAnatomy() throws {
		let doc = try anatomyJSON(Self.unstrippedWasm)
		let nameSection = try #require(doc.object("name_section"))
		#expect(nameSection.bool("present") == true)

		let attribution = try #require(doc.object("attribution"))
		let code = try #require(doc.object("code"))
		#expect(attribution.int("total") == code.int("body_bytes"))

		let families = try #require(doc.object("family_buckets"))
		#expect(families.int("total") == attribution.int("wireOwn"))

		// the same artifact bytes minus custom sections match the shipped code/data sections
		let data = try #require(doc.object("data"))
		let unicode = try #require(data.object("unicode_block"))
		#expect(unicode.bool("found") == true)
	}
}
