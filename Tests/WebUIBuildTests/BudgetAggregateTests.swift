import Foundation
import Testing
import WebUIBuild

/// pure whole-js budget arithmetic (WA-21 / WA-HR3 M1, M4, M5, L1).
///
/// the budget plugin is a separate executable the test target cannot import, so this
/// suite mirrors its fold arithmetic (`JsFold` + `headroomPin`) and pins it against the
/// bytes on disk: the seven surfaces, the seven live client modules, passkeys and the
/// 508 B shard installer. a number that moves on either side fails here before the
/// budget gate has to.
@Suite("budget aggregate arithmetic")
struct BudgetAggregateTests {

	private static let pluginPath = "Plugins/WebUIBudgetPlugin/WebUIBudgetPlugin.swift"

	/// the mirror of the plugin's `JsFold`: each member adds raw/gz/br; a missing
	/// compressed size counts as missing so strict mode can refuse it (M5).
	private struct Fold {
		var raw = 0
		var gz = 0
		var br = 0
		var members = 0
		var gzMissing = 0
		var brMissing = 0
		mutating func add(raw: Int, gz: Int?, br: Int?) {
			self.raw += raw
			members += 1
			if let gz { self.gz += gz } else { gzMissing += 1 }
			if let br { self.br += br } else { brMissing += 1 }
		}
	}

	/// the mirror of the plugin's `headroomPin` (WA-HR3 L1): the smallest hundred at or
	/// above max(measured + 100, ceil(1% of measured)).
	private static func headroomPin(_ measured: Int) -> Int {
		let floor = max(measured + 100, (measured * 101 + 99) / 100)
		return ((floor + 99) / 100) * 100
	}

	/// the mirror of the plugin's `consumerShardBreaches` (D-C6): the render-time
	/// `.styleSharding(.automatic)` shard row breaches when its measured bytes pass
	/// the pinned ceiling, or when the ceiling is not the headroomPin of the
	/// measurement (the never-padded policy).
	private static func consumerShardBreaches(raw: Int, ceiling: Int) -> [String] {
		var breaches: [String] = []
		if raw > ceiling {
			breaches.append("consumer shard consumer-shard: \(raw) raw bytes > \(ceiling) pinned")
		}
		if ceiling != headroomPin(raw) {
			breaches.append("consumer shard consumer-shard: ceiling \(ceiling) is not headroomPin(\(raw)) = \(headroomPin(raw)) — re-pin to the headroom policy")
		}
		return breaches
	}

	/// the breaches the plugin's aggregate step raises for a fold (the strict-mode rules).
	private static func foldBreaches(_ fold: Fold, installer: (raw: Int, gz: Int, br: Int), strict: Bool) -> [String] {
		var breaches: [String] = []
		if fold.members != 15 {
			breaches.append("js aggregate: \(fold.members) member(s) folded, expected 15 (7 surfaces + 7 client modules + passkeys)")
		}
		if fold.gzMissing > 0 && strict { breaches.append("js aggregate: gz missing") }
		if fold.brMissing > 0 && strict { breaches.append("js aggregate: br missing") }
		let raw = fold.raw + installer.raw
		let br = fold.br + installer.br
		if raw > 303_700 { breaches.append("js aggregate: \(raw) raw bytes > 303700 pinned") }
		if fold.brMissing == 0 && br > 74_600 { breaches.append("js aggregate: \(br) brotli bytes > 74600 pinned") }
		return breaches
	}

	// MARK: - the shipped bytes

	/// one surface or module's served bytes with their compressed sizes.
	private struct Member {
		let name: String
		let raw: Int
		let gz: Int?
		let br: Int?
	}

	/// the seven JS surfaces, minified exactly as `WebUIAssetTool` serves them.
	private static func surfaceMembers() throws -> [Member] {
		let labels = [
			"kernel": "webui-kernel.js",
			"anchorFallback": "webui-anchor-fallback.js",
			"shell": "webui-shell.js",
			"surface": "webui-abi-surface.js",
			"link": "webui-abi-link.js",
			"worker": "webui-worker.js",
			"devHUD": "webui-dev-hud.js",
		]
		var members: [Member] = []
		for (name, label) in labels.sorted(by: { $0.key < $1.key }) {
			let source = try read("designer/assets/\(label)")
			let served = try JSMinify.minify(source)
			members.append(Member(
				name: name,
				raw: served.utf8.count,
				gz: gzip(served)?.count,
				br: brotli(served)?.count
			))
		}
		return members
	}

	/// the seven live client modules: the feature body wrapped in the frozen module
	/// envelope and minified (the bytes `served.clientModules` records).
	private static func clientModuleMembers() throws -> [Member] {
		let directory = "designer/assets/engine/features"
		let files = try FileManager.default
			.contentsOfDirectory(atPath: packageRoot.appendingPathComponent(directory).path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		var members: [Member] = []
		for file in files {
			let name = String(file.dropLast(3))
			let source = try read("\(directory)/\(file)")
			guard let newline = source.firstIndex(of: "\n") else {
				throw BudgetAggregateError(description: "feature \(file) has no leading attrs line")
			}
			let body = String(source[source.index(after: newline)...])
			let fragment = "window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\n"
				+ "window.WebUIEngineExtModules[\"\(name)\"]=function(host){\n"
				+ body
				+ "\n};\n"
			let served = try JSMinify.minify(fragment)
			members.append(Member(
				name: name,
				raw: served.utf8.count,
				gz: gzip(served)?.count,
				br: brotli(served)?.count
			))
		}
		return members
	}

	/// the passkeys asset: its embed manifest carries no `minify` flag, so its served
	/// bytes ARE its source bytes (M4).
	private static func passkeysMember() throws -> Member {
		let source = try read("Sources/WebUIAuth/Assets/passkeys.js")
		return Member(name: "passkeys", raw: source.utf8.count, gz: gzip(source)?.count, br: brotli(source)?.count)
	}

	private static func fold(_ members: [Member], installer: (raw: Int, gz: Int, br: Int)) -> Fold {
		var fold = Fold()
		for member in members {
			fold.add(raw: member.raw, gz: member.gz, br: member.br)
		}
		fold.raw += installer.raw
		fold.gz += installer.gz
		fold.br += installer.br
		return fold
	}

	// MARK: - tests

	@Test("the whole-js fold is surfaces + live client modules + passkeys + installer, 15 members")
	func wholeJsFold() throws {
		let surfaces = try Self.surfaceMembers()
		let modules = try Self.clientModuleMembers()
		let passkeys = try Self.passkeysMember()
		let installer = (
			raw: KernelFreeze.installerOverheadBytes,
			gz: KernelFreeze.installerOverheadGzipBytes,
			br: KernelFreeze.installerOverheadBrotliBytes
		)
		#expect(surfaces.count == 7)
		#expect(modules.count == 7, "live client modules: \(modules.map(\.name))")
		#expect(installer.raw == 508 && installer.gz == 221 && installer.br == 171)

		let surfacesFold = Self.fold(surfaces, installer: (0, 0, 0))
		let modulesFold = Self.fold(modules, installer: (0, 0, 0))
		let whole = Self.fold(surfaces + modules + [passkeys], installer: installer)

		// measured at HEAD f0e7a70 (WA-HR3 M1's numbers, re-measured); re-measured
		// 2026-12-23 (WA-23-fix, the worker's cross-engine `renameTemp`); re-measured
		// 2026-12-24 (round 2, D-C5-fix, the kernel's shard fallback link: +419 raw);
		// re-measured 2026-12-24 (round 2, D-C9-fix, the kernel's fallback-link hoist
		// to document.head: +946 raw).
		#expect(surfacesFold.raw == 208_521, "seven surfaces raw: \(surfacesFold.raw)")
		#expect(surfacesFold.br == 50_547, "seven surfaces br: \(surfacesFold.br)")
		#expect(modulesFold.raw == 86_042, "seven client modules raw: \(modulesFold.raw)")
		#expect(modulesFold.br == 21_460, "seven client modules br: \(modulesFold.br)")
		#expect(passkeys.raw == 5_583, "passkeys ships as its source bytes (M4): \(passkeys.raw)")
		#expect(whole.members == 15)
		#expect(whole.raw == 300_654, "whole-js raw fold: \(whole.raw)")
		#expect(whole.gz == 83_863, "whole-js gzip fold: \(whole.gz)")
		#expect(whole.br == 73_772, "whole-js brotli fold: \(whole.br)")

		// the old aggregate was the seven-surface fold only — the fold strictly grows it,
		// and the passkeys member is the source (4,742 minified != 5,583 shipped).
		#expect(surfacesFold.raw == 208_521)
		#expect(whole.raw > surfacesFold.raw + 86_000, "the whole-js fold carries the client modules")
		let minifiedPasskeys = try JSMinify.minify(try Self.read("Sources/WebUIAuth/Assets/passkeys.js"))
		#expect(minifiedPasskeys.utf8.count == 4_742)
		#expect(passkeys.raw == 5_583)

		// the pinned ceilings are headroomPin of the fold (WA-HR3 L1), never the old
		// 363,700 / 73,300 seven-surface pair.
		#expect(Self.headroomPin(whole.raw) == 303_700)
		#expect(Self.headroomPin(whole.br) == 74_600)
		#expect(303_700 - whole.raw >= 100 && 74_600 - whole.br >= 100)
	}

	@Test("the plugin's aggregate constants equal the measured fold and its headroom pins")
	func pluginConstantsMatchTheFold() throws {
		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("private static let jsAggregateRaw = 303_700"))
		#expect(plugin.contains("private static let jsAggregateBrotli = 74_600"))
		#expect(plugin.contains("private static let jsAggregateMembers = 15"))
		#expect(plugin.contains("private static let jsInstallerOverhead = (raw: 508, gz: 221, br: 171)"))
		#expect(plugin.contains("private static let passkeysSource = \"Sources/WebUIAuth/Assets/passkeys.js\""))
		#expect(plugin.contains("private static let passkeysType = \"PasskeysJS\""))
		// the headroom policy is in the source, with its formula.
		#expect(plugin.contains("private static func headroomPin(_ measured: Int) -> Int {"))
		#expect(plugin.contains("let floor = max(measured + 100, (measured * 101 + 99) / 100)"))
		#expect(plugin.contains("return ((floor + 99) / 100) * 100"))
		// the fold counts the three member classes.
		#expect(plugin.contains("if Self.jsAggregateSurfaces.contains(ceiling.surface) {"))
		#expect(plugin.contains("fold.add(raw: raw, gz: gz, br: br)"))
		#expect(plugin.contains("if ceiling.raw > 0 {\n                fold.add(raw: raw, gz: gz, br: br)"))

		// the pinned installer overhead equals the freeze's constants.
		#expect(KernelFreeze.installerOverheadBytes == 508)
		#expect(KernelFreeze.installerOverheadGzipBytes == 221)
		#expect(KernelFreeze.installerOverheadBrotliBytes == 171)

		let surfaceMembers = try Self.surfaceMembers()
		let clientModuleMembers = try Self.clientModuleMembers()
		let passkeysMember = try Self.passkeysMember()
		let whole = Self.fold(
			surfaceMembers + clientModuleMembers + [passkeysMember],
			installer: (
				KernelFreeze.installerOverheadBytes,
				KernelFreeze.installerOverheadGzipBytes,
				KernelFreeze.installerOverheadBrotliBytes
			)
		)
		#expect(Self.headroomPin(whole.raw) == 303_700)
		#expect(Self.headroomPin(whole.br) == 74_600)
		#expect(whole.raw + (303_700 - whole.raw) == 303_700)
	}

	@Test("a missing member breaches: 14 members is not the pinned 15-member fold")
	func missingMemberBreaches() throws {
		let surfaces = try Self.surfaceMembers()
		let modules = try Self.clientModuleMembers()
		let passkeys = try Self.passkeysMember()
		let installer = (
			raw: KernelFreeze.installerOverheadBytes,
			gz: KernelFreeze.installerOverheadGzipBytes,
			br: KernelFreeze.installerOverheadBrotliBytes
		)
		// the plugin's fold: a missing client module or a dropped passkeys member trips
		// the member-count breach even when the bytes still sit under the ceiling.
		var withoutClientModule = Fold()
		for member in surfaces + modules + [passkeys] where member.name != "islands" {
			withoutClientModule.add(raw: member.raw, gz: member.gz, br: member.br)
		}
		withoutClientModule.raw += installer.raw
		withoutClientModule.gz += installer.gz
		withoutClientModule.br += installer.br
		#expect(withoutClientModule.members == 14)
		let breaches = Self.foldBreaches(withoutClientModule, installer: installer, strict: true)
		#expect(breaches.contains { $0.contains("14 member(s) folded, expected 15") },
			"a dropped client module must breach the member count: \(breaches)")

		var withoutPasskeys = Fold()
		for member in surfaces + modules { withoutPasskeys.add(raw: member.raw, gz: member.gz, br: member.br) }
		withoutPasskeys.raw += installer.raw
		withoutPasskeys.gz += installer.gz
		withoutPasskeys.br += installer.br
		#expect(withoutPasskeys.members == 14)
		#expect(Self.foldBreaches(withoutPasskeys, installer: installer, strict: true)
			.contains { $0.contains("expected 15") })

		// the plugin raises the same breach, in the fold's own words.
		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("if fold.members != Self.jsAggregateMembers {"))
		#expect(plugin.contains("member(s) folded, expected \\(Self.jsAggregateMembers) (7 surfaces + 7 client modules + passkeys)"))
		// the retired zero rows carry no bytes and are not members.
		#expect(plugin.contains("if ceiling.raw > 0 {\n                fold.add(raw: raw, gz: gz, br: br)"))
	}

	@Test("a nil compressed size breaches in strict mode and cannot degrade the aggregate to n/a")
	func nilCompressedSizeBreaches() throws {
		let surfaces = try Self.surfaceMembers()
		let modules = try Self.clientModuleMembers()
		let installer = (
			raw: KernelFreeze.installerOverheadBytes,
			gz: KernelFreeze.installerOverheadGzipBytes,
			br: KernelFreeze.installerOverheadBrotliBytes
		)
		// one surface member without a brotli measurement: strict mode records the
		// breach; non-strict reports `n/a` (so it cannot fail-open a release).
		var foldWithNilBrotli = Fold()
		for (index, member) in (surfaces + modules).enumerated() {
			foldWithNilBrotli.add(raw: member.raw, gz: member.gz, br: index == 0 ? nil : member.br)
		}
		foldWithNilBrotli.add(raw: 5_583, gz: 1_862, br: 1_594)
		foldWithNilBrotli.raw += installer.raw
		foldWithNilBrotli.gz += installer.gz
		foldWithNilBrotli.br += installer.br
		#expect(foldWithNilBrotli.brMissing == 1)
		#expect(Self.foldBreaches(foldWithNilBrotli, installer: installer, strict: true)
			.contains { $0.contains("br missing") })
		#expect(!Self.foldBreaches(foldWithNilBrotli, installer: installer, strict: false)
			.contains { $0.contains("br missing") })

		// the plugin's own M5 gates: strict breaches on a missing br/gz per row and on
		// the aggregate; the writer refuses a nil measurement instead of writing 0.
		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("every pinned row carries gz and br in strict mode (M5)"))
		#expect(plugin.contains("if fold.gzMissing > 0 && strict {"))
		#expect(plugin.contains("if fold.brMissing > 0 && strict {"))
		#expect(plugin.contains("if fold.brMissing > 0 {\n            aggregateBrotliVerdict = \"n/a\""))
		let writer = try Self.read("Sources/WebUITool/Assets.swift")
		#expect(writer.contains("if present && (gz == nil || br == nil) { uncompressed.append(name) }"))
		#expect(writer.contains("guard uncompressed.isEmpty else {"))
		#expect(writer.contains("no compressed measurement for \\(uncompressed.sorted().joined(separator: \", \"))"))
		// the writer fails the build naming the surfaces instead of writing 0 into them.
		#expect(writer.contains("for shard in shards where shard.gzip == nil || shard.brotli == nil {"))
	}

	@Test("the re-pinned tight rows carry headroomPin headroom, at least 100 B")
	func tightRowsRePinnedWithHeadroom() throws {
		let plugin = try Self.read(Self.pluginPath)
		let rows: [(marker: String, measured: (raw: Int, gz: Int, br: Int), pinned: (raw: Int, gz: Int, br: Int))] = [
			("Ceiling(surface: \"kernel\", label: \"webui-kernel.js\",", (113_885, 29_361, 25_534), (115_100, 29_700, 25_800)),
			("Ceiling(surface: \"anchorFallback\", label: \"webui-anchor-fallback.js\",", (3_381, 1_503, 1_326), (3_500, 1_700, 1_500)),
			("Ceiling(surface: \"sheet\", label: \"design-system.css\",", (252_661, 37_741, 30_254), (255_200, 38_200, 30_600)),
			("Ceiling(surface: \"worker\", label: \"webui-worker.js\",", (8_245, 2_547, 2_281), (8_400, 2_700, 2_400)),
			("ClientModuleCeiling(name: \"islands\",", (41_361, 9_440, 8_496), (41_800, 9_600, 8_600)),
		]
		for row in rows {
			#expect(Self.headroomPin(row.measured.raw) == row.pinned.raw, "\(row.marker) raw")
			#expect(Self.headroomPin(row.measured.gz) == row.pinned.gz, "\(row.marker) gz")
			#expect(Self.headroomPin(row.measured.br) == row.pinned.br, "\(row.marker) br")
			#expect(row.pinned.raw - row.measured.raw >= 100)
			#expect(row.pinned.br - row.measured.br >= 100)
			let digits = { (value: Int) -> String in
				let text = String(value)
				var out = ""
				for (index, character) in text.enumerated() {
					if index > 0, (text.count - index) % 3 == 0 { out.append("_") }
					out.append(character)
				}
				return out
			}
			let literal = "raw: \(digits(row.pinned.raw)), gz: \(digits(row.pinned.gz)), br: \(digits(row.pinned.br))"
			#expect(plugin.contains(literal), "plugins row not re-pinned: expected \(literal)")
		}
		// the page shard pin: blocks-dashboard 39,543 / 7,787 / 6,726.
		#expect(Self.headroomPin(39_543) == 40_000)
		#expect(Self.headroomPin(7_787) == 7_900)
		#expect(Self.headroomPin(6_726) == 6_900)
		#expect(plugin.contains("private static let pageShardCeiling = (raw: 40_000, gz: 7_900, br: 6_900)"))
		// the showcase shard pin: 113,866 / 18,362 / 15,534.
		#expect(Self.headroomPin(113_866) == 115_100)
		#expect(Self.headroomPin(18_362) == 18_600)
		#expect(Self.headroomPin(15_534) == 15_700)
		#expect(plugin.contains("private static let showcaseShardCeiling = (raw: 115_100, gz: 18_600, br: 15_700)"))
		// the old seven-surface ceilings are gone.
		#expect(!plugin.contains("private static let jsAggregateRaw = 363_700"))
		#expect(!plugin.contains("Ceiling(surface: \"kernel\", label: \"webui-kernel.js\", raw: 112_600"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"islands\", raw: 41_400"))

		// headroom policy arithmetic, pinned.
		#expect(Self.headroomPin(100) == 200)
		#expect(Self.headroomPin(1_000) == 1_100)
		#expect(Self.headroomPin(300_654) == 303_700)
		#expect(Self.headroomPin(73_772) == 74_600)
	}

	@Test("the consumer-shard row is pinned to headroomPin(41,771) and stays raw-only")
	func consumerShardRowPinned() throws {
		let plugin = try Self.read(Self.pluginPath)
		// the representative blocks-dashboard `.styleSharding(.automatic)` page
		// prunes to 41,771 raw (`StyleShardingTests` re-derives that measurement from
		// the live render) -> headroomPin 42,200 (+429; 1% = 418 B dominates +100).
		#expect(Self.headroomPin(41_771) == 42_200)
		#expect(Self.headroomPin(41_771) - 41_771 == 429)
		#expect(plugin.contains("private static let consumerShardName = \"consumer-shard\""))
		#expect(plugin.contains("private static let consumerShardMeasured = 41_771"))
		#expect(plugin.contains("private static let consumerShardCeiling = 42_200"))
		#expect(plugin.contains("private static func consumerShardBreaches(raw: Int, ceiling: Int) -> [String] {"))
		#expect(plugin.contains("if raw > ceiling {"))
		#expect(plugin.contains("breaches.append(\"consumer shard \\(consumerShardName): \\(raw) raw bytes > \\(ceiling) pinned\")"))
		#expect(plugin.contains("if ceiling != headroomPin(raw) {"))
		#expect(plugin.contains("is not headroomPin(\\(raw)) = \\(headroomPin(raw)) — re-pin to the headroom policy"))
		// the row joins the page-shard table, raw-only (gz/br `n/a` — a declared sheet
		// serves identity, so there is no compressed twin to pin).
		#expect(plugin.contains("let consumerBreaches = Self.consumerShardBreaches("))
		#expect(plugin.contains("            Self.consumerShardMeasured,\n            \"n/a\",\n            \"n/a\",\n"))
		#expect(plugin.contains("raw≤\\(Self.consumerShardCeiling) gz n/a br n/a (render-time .automatic, blocks-dashboard)"))
		// the build-time page-shard rows stay as they are.
		#expect(plugin.contains("private static let pageShardCeiling = (raw: 40_000, gz: 7_900, br: 6_900)"))
		#expect(plugin.contains("private static let showcaseShardCeiling = (raw: 115_100, gz: 18_600, br: 15_700)"))
		// the breach rule: at the pin it holds; a shard past the ceiling breaches; a
		// ceiling that stopped being the headroomPin of its measurement breaches.
		#expect(Self.consumerShardBreaches(raw: 41_771, ceiling: 42_200).isEmpty)
		let over = Self.consumerShardBreaches(raw: 42_201, ceiling: 42_200)
		#expect(over.contains("consumer shard consumer-shard: 42201 raw bytes > 42200 pinned"))
		let unpinned = Self.consumerShardBreaches(raw: 41_771, ceiling: 41_900)
		#expect(unpinned.contains { $0.contains("is not headroomPin(41771) = 42200") })
		#expect(unpinned.contains("consumer shard consumer-shard: ceiling 41900 is not headroomPin(41771) = 42200 — re-pin to the headroom policy"))
	}

	// MARK: - repo access

	private struct BudgetAggregateError: Error, CustomStringConvertible {
		let description: String
	}

	private static func read(_ relative: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
	}

	private static var packageRoot: URL {
		var url = URL(fileURLWithPath: #filePath)
		while url.path != "/" {
			url = url.deletingLastPathComponent()
			if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
				return url
			}
		}
		return URL(fileURLWithPath: "/")
	}
}
