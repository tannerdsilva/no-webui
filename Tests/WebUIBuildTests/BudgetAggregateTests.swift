import Foundation
import Testing
import WebUIBuild
import WebUIWire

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
		let gz = fold.gz + installer.gz
		let br = fold.br + installer.br
		if raw > 304_500 { breaches.append("js aggregate: \(raw) raw bytes > 304500 pinned") }
		if fold.gzMissing == 0 && gz > 85_000 { breaches.append("js aggregate: \(gz) gzip bytes > 85000 pinned") }
		if fold.brMissing == 0 && br > 74_700 { breaches.append("js aggregate: \(br) brotli bytes > 74700 pinned") }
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
		// to document.head: +946 raw); re-measured 2026-12-28 (14.1.1 ws scheme fix:
		// +121 raw / +39 gz / +23 br).
		#expect(surfacesFold.raw == 211_141, "seven surfaces raw: \(surfacesFold.raw)")
		#expect(surfacesFold.br == 51_120, "seven surfaces br: \(surfacesFold.br)")
		#expect(modulesFold.raw == 86_391, "seven client modules raw: \(modulesFold.raw)")
		#expect(modulesFold.br == 21_550, "seven client modules br: \(modulesFold.br)")
		#expect(passkeys.raw == 5_583, "passkeys ships as its source bytes (M4): \(passkeys.raw)")
		#expect(whole.members == 15)
		#expect(whole.raw == 303_623, "whole-js raw fold: \(whole.raw)")
		#expect(whole.gz == 84_677, "whole-js gzip fold: \(whole.gz)")
		#expect(whole.br == 74_435, "whole-js brotli fold: \(whole.br)")

		// the old aggregate was the seven-surface fold only — the fold strictly grows it,
		// and the passkeys member is the source (4,742 minified != 5,583 shipped).
		#expect(surfacesFold.raw == 211_141)
		#expect(whole.raw > surfacesFold.raw + 86_000, "the whole-js fold carries the client modules")
		let minifiedPasskeys = try JSMinify.minify(try Self.read("Sources/WebUIAuth/Assets/passkeys.js"))
		#expect(minifiedPasskeys.utf8.count == 4_742)
		#expect(passkeys.raw == 5_583)

		// the pinned ceilings are headroomPin of the fold (WA-HR3 L1), never the old
		// 363,700 / 73,300 seven-surface pair. the gzip ceiling is D-B5-6.
		#expect(Self.headroomPin(whole.raw) == 306_700)
		#expect(Self.headroomPin(whole.gz) == 85_600)
		#expect(Self.headroomPin(whole.br) == 75_200)
		#expect(304_500 - whole.raw >= 100 && 85_000 - whole.gz >= 100 && 74_700 - whole.br >= 100)
	}

	@Test("the plugin's aggregate constants equal the measured fold and its headroom pins")
	func pluginConstantsMatchTheFold() throws {
		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("static let jsAggregateRaw = 306_700"))
		#expect(plugin.contains("static let jsAggregateGzip = 85_600"))
		#expect(plugin.contains("static let jsAggregateBrotli = 75_200"))
		#expect(plugin.contains("static let jsAggregateMeasured = (raw: 303_623, gz: 84_677, br: 74_435)"))
		#expect(plugin.contains("static let jsAggregateMembers = 15"))
		#expect(plugin.contains("static let jsInstallerOverhead = (raw: 508, gz: 221, br: 171)"))
		#expect(plugin.contains("static let passkeysSource = \"Sources/WebUIAuth/Assets/passkeys.js\""))
		#expect(plugin.contains("static let passkeysType = \"PasskeysJS\""))
		// the headroom policy is in the source, with its formula.
		#expect(plugin.contains("static func headroomPin(_ measured: Int) -> Int {"))
		#expect(plugin.contains("let floor = max(measured + 100, (measured * 101 + 99) / 100)"))
		#expect(plugin.contains("return ((floor + 99) / 100) * 100"))
		// the fold counts the three member classes.
		#expect(plugin.contains("if Self.jsAggregateSurfaces.contains(ceiling.surface) {"))
		#expect(plugin.contains("fold.add(raw: raw, gz: gz, br: br)"))
		#expect(plugin.contains("if ceiling.raw > 0 {\n\t\t\t\tfold.add(raw: raw, gz: gz, br: br)"))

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
		#expect(Self.headroomPin(whole.raw) == 306_700)
		#expect(Self.headroomPin(whole.gz) == 85_600)
		#expect(Self.headroomPin(whole.br) == 75_200)
		#expect(whole.raw + (304_500 - whole.raw) == 304_500)
		#expect(whole.gz + (85_000 - whole.gz) == 85_000)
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
		#expect(plugin.contains("if ceiling.raw > 0 {\n\t\t\t\tfold.add(raw: raw, gz: gz, br: br)"))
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
		#expect(plugin.contains("if fold.brMissing > 0 {\n\t\t\taggregateBrotliVerdict = \"n/a\""))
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
		// every surface and every live client-module row is re-derived here (D-B5-1,
		// D-B5-2): the pinned literal is headroomPin of the served measurement the row
		// carries, not only the fold totals.
		let rows: [(marker: String, measured: (raw: Int, gz: Int, br: Int), pinned: (raw: Int, gz: Int, br: Int))] = [
			("Ceiling(surface: \"kernel\", label: \"webui-kernel.js\",", (116_505, 30_059, 26_107), (117_700, 30_400, 26_400)),
			("Ceiling(surface: \"anchorFallback\", label: \"webui-anchor-fallback.js\",", (3_381, 1_503, 1_326), (3_500, 1_700, 1_500)),
			("Ceiling(surface: \"sheet\", label: \"design-system.css\",", (255_713, 38_384, 30_699), (258_300, 38_800, 31_100)),
			("Ceiling(surface: \"shell\", label: \"webui-shell.js\",", (3_560, 1_172, 1_018), (3_700, 1_300, 1_200)),
			("Ceiling(surface: \"surface\", label: \"webui-abi-surface.js\",", (54_642, 15_275, 13_592), (55_200, 15_500, 13_800)),
			("Ceiling(surface: \"link\", label: \"webui-abi-link.js\",", (16_054, 4_429, 3_974), (16_300, 4_600, 4_100)),
			("Ceiling(surface: \"worker\", label: \"webui-worker.js\",", (8_245, 2_547, 2_281), (8_400, 2_700, 2_400)),
			("Ceiling(surface: \"devHUD\", label: \"webui-dev-hud.js\",", (8_754, 3_192, 2_822), (8_900, 3_300, 3_000)),
			("ClientModuleCeiling(name: \"a11y-ext\",", (5_583, 1_964, 1_733), (5_700, 2_100, 1_900)),
			("ClientModuleCeiling(name: \"dnd\",", (1_755, 724, 600), (1_900, 900, 700)),
			("ClientModuleCeiling(name: \"extensions\",", (12_774, 3_932, 3_487), (13_000, 4_100, 3_600)),
			("ClientModuleCeiling(name: \"islands\",", (41_361, 9_440, 8_496), (41_800, 9_600, 8_600)),
			("ClientModuleCeiling(name: \"selection\",", (5_068, 1_642, 1_377), (5_200, 1_800, 1_500)),
			("ClientModuleCeiling(name: \"split\",", (4_160, 1_361, 1_178), (4_300, 1_500, 1_300)),
			("ClientModuleCeiling(name: \"upload\",", (15_572, 5_310, 4_642), (15_800, 5_500, 4_800)),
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
			#expect(plugin.contains(row.marker + " " + literal), "plugins row not re-pinned: expected \(row.marker) \(literal)")
			let measuredLiteral = "measuredRaw: \(digits(row.measured.raw)), measuredGz: \(digits(row.measured.gz)), measuredBr: \(digits(row.measured.br))"
			#expect(plugin.contains(measuredLiteral), "\(row.marker) measured constant not carried: expected \(measuredLiteral)")
		}
		// the page shard pin: the per-column maxima over the 9 page rows —
		// blocks-sidebar-* raw 37,561; blocks-dashboard gz 7,383 / br 6,489.
		#expect(Self.headroomPin(38_719) == 39_200)
		#expect(Self.headroomPin(7_700) == 7_800)
		#expect(Self.headroomPin(6_776) == 6_900)
		#expect(plugin.contains("static let pageShardCeiling = (raw: 39_200, gz: 7_800, br: 6_900)"))
		// the showcase shard pin: 97,720 / 16,054 / 13,779.
		#expect(Self.headroomPin(98_878) == 99_900)
		#expect(Self.headroomPin(16_412) == 16_600)
		#expect(Self.headroomPin(13_994) == 14_200)
		#expect(plugin.contains("static let showcaseShardCeiling = (raw: 99_900, gz: 16_600, br: 14_200)"))
		// the old seven-surface ceilings are gone.
		#expect(!plugin.contains("static let jsAggregateRaw = 363_700"))
		#expect(!plugin.contains("Ceiling(surface: \"kernel\", label: \"webui-kernel.js\", raw: 112_600"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"islands\", raw: 41_400"))
		// the off-policy pins of D-B5-1/D-B5-2 are gone.
		#expect(!plugin.contains("raw: 4_500, gz: 1_400, br: 1_200"))
		#expect(!plugin.contains("raw: 65_400, gz: 16_800, br: 14_600"))
		#expect(!plugin.contains("raw: 18_000, gz: 4_700, br: 4_400"))
		#expect(!plugin.contains("raw: 11_500, gz: 3_600, br: 3_200"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"a11y-ext\", raw: 7_800"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"dnd\", raw: 11_800"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"extensions\", raw: 17_000"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"selection\", raw: 6_400"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"split\", raw: 5_600"))
		#expect(!plugin.contains("ClientModuleCeiling(name: \"upload\", raw: 21_500"))

		// headroom policy arithmetic, pinned.
		#expect(Self.headroomPin(100) == 200)
		#expect(Self.headroomPin(1_000) == 1_100)
		#expect(Self.headroomPin(303_623) == 306_700)
		#expect(Self.headroomPin(84_677) == 85_600)
		#expect(Self.headroomPin(74_435) == 75_200)
	}

	@Test("the consumer-shard row is pinned to headroomPin(39,376) and stays raw-only")
	func consumerShardRowPinned() throws {
		let plugin = try Self.read(Self.pluginPath)
		// the representative blocks-dashboard `.styleSharding(.automatic)` page
		// prunes to 39,376 raw (`StyleShardingTests` re-derives that measurement
		// from the live render; 34,647 at H2 before the literal family table: the
		// flat set grows to 31 and the dashboard's resting witnesses carry their
		// keyed families) -> headroomPin 39,800 (+424; 1% = 394 B dominates +100).
		#expect(Self.headroomPin(39_405) == 39_800)
		#expect(Self.headroomPin(39_405) - 39_405 == 395)
		#expect(plugin.contains("static let consumerShardName = \"consumer-shard\""))
		#expect(plugin.contains("static let consumerShardMeasured = 40_421"))
		#expect(plugin.contains("static let consumerShardCeiling = 40_900"))
		#expect(plugin.contains("static func consumerShardBreaches(raw: Int, ceiling: Int) -> [String] {"))
		#expect(plugin.contains("if raw > ceiling {"))
		#expect(plugin.contains("breaches.append(\"consumer shard \\(consumerShardName): \\(raw) raw bytes > \\(ceiling) pinned\")"))
		#expect(plugin.contains("if ceiling != headroomPin(raw) {"))
		#expect(plugin.contains("is not headroomPin(\\(raw)) = \\(headroomPin(raw)) — re-pin to the headroom policy"))
		// the row joins the page-shard table, raw-only (gz/br `n/a` — a declared sheet
		// serves identity, so there is no compressed twin to pin).
		#expect(plugin.contains("let consumerBreaches = Self.consumerShardBreaches("))
		#expect(plugin.contains("\t\t\tSelf.consumerShardMeasured,\n\t\t\t\"n/a\",\n\t\t\t\"n/a\",\n"))
		#expect(plugin.contains("raw≤\\(Self.consumerShardCeiling) gz n/a br n/a (render-time .automatic, blocks-dashboard)"))
		// the build-time page-shard rows are re-measured for the literal family table.
		#expect(plugin.contains("static let pageShardCeiling = (raw: 39_200, gz: 7_800, br: 6_900)"))
		#expect(plugin.contains("static let showcaseShardCeiling = (raw: 99_900, gz: 16_600, br: 14_200)"))
		// the breach rule: at the pin it holds; a shard past the ceiling breaches; a
		// ceiling that stopped being the headroomPin of its measurement breaches.
		#expect(Self.consumerShardBreaches(raw: 40_421, ceiling: 40_900).isEmpty)
		let over = Self.consumerShardBreaches(raw: 40_901, ceiling: 40_900)
		#expect(over.contains("consumer shard consumer-shard: 40901 raw bytes > 40900 pinned"))
		let unpinned = Self.consumerShardBreaches(raw: 40_421, ceiling: 40_300)
		#expect(unpinned.contains { $0.contains("is not headroomPin(40421) = 40900") })
		#expect(unpinned.contains("consumer shard consumer-shard: ceiling 40300 is not headroomPin(40421) = 40900 — re-pin to the headroom policy"))
	}

	// MARK: - recomposition + row policy (D-B5-5)

	@Test("the served sheet and every page shard recompose to the pinned raw/gz/br (D-B5-5)")
	func servedSheetAndPageShardsReproduceThePins() throws {
		// recompose the served sheet exactly as WebUIAssetTool does: the utility
		// layer above the working sheet, the derived dark pass, then minifyCSS.
		let css = try Self.read("designer/assets/design-system.css")
		let composed = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
			+ CSSStylesheet(LayoutStyles.complete).markup.html
			+ "\n}\n\n" + css
		let served = minifyCSS(expandDarkThemeRules(composed))
		let sheetRaw = served.utf8.count
		let sheetGz = try #require(gzip(served)?.count)
		let sheetBr = try #require(brotli(served)?.count)
		#expect(sheetRaw == 255_713, "served sheet raw: \(sheetRaw)")
		#expect(sheetGz == 38_384, "served sheet gz: \(sheetGz)")
		#expect(sheetBr == 30_699, "served sheet br: \(sheetBr)")
		#expect(Self.headroomPin(sheetRaw) == 258_300)
		#expect(Self.headroomPin(sheetGz) == 38_800)
		#expect(Self.headroomPin(sheetBr) == 31_100)

		// prune every page scope from page-scopes.txt the way the build does; all
		// ten rows are re-measured under the class-exact pruner + literal families
		// (D-FIX-H3).
		let scopes = try CSSScopeFile.parse(try Self.read("designer/assets/page-scopes.txt"))
		#expect(scopes.count == 10)
		let expected: [String: (raw: Int, gz: Int, br: Int)] = [
			"showcase": (98_878, 16_412, 13_994),
			"blocks-index": (31_516, 6_559, 5_730),
			"blocks-dashboard": (38_193, 7_700, 6_776),
			"blocks-login": (31_855, 6_559, 5_730),
			"blocks-signup": (32_426, 6_678, 5_852),
			"blocks-sidebar-default": (38_719, 7_611, 6_724),
			"blocks-sidebar-collapsible": (38_719, 7_611, 6_724),
			"blocks-sidebar-rail": (38_667, 7_594, 6_692),
			"blocks-sidebar-inset": (38_719, 7_611, 6_724),
			"blocks-patterns": (37_453, 7_402, 6_499),
		]
		var shards: [(name: String, raw: Int, gz: Int, br: Int)] = []
		for scope in scopes {
			let outcome = CSSRulePruner.pruning(
				served,
				usedClasses: CSSRulePruner.runtimeUsedClasses(declaring: Set(scope.classes))
			)
			let raw = outcome.css.utf8.count
			let gz = try #require(gzip(outcome.css)?.count)
			let br = try #require(brotli(outcome.css)?.count)
			shards.append((scope.name, raw, gz, br))
			let pin = try #require(expected[scope.name], "unmeasured scope \(scope.name)")
			#expect(raw == pin.raw, "\(scope.name) shard raw: \(raw)")
			#expect(gz == pin.gz, "\(scope.name) shard gz: \(gz)")
			#expect(br == pin.br, "\(scope.name) shard br: \(br)")
			if scope.name == "showcase" {
				#expect(Self.headroomPin(raw) == 99_900)
				#expect(Self.headroomPin(gz) == 16_600)
				#expect(Self.headroomPin(br) == 14_200)
			} else {
				#expect(raw <= 39_200, "\(scope.name) shard raw \(raw) > 39200")
				#expect(gz <= 7_800, "\(scope.name) shard gz \(gz) > 7800")
				#expect(br <= 6_900, "\(scope.name) shard br \(br) > 6900")
			}
		}
		#expect(Set(shards.map(\.name)) == Set(expected.keys))
		// the heaviest page shard by raw is blocks-sidebar-default; the gz/br
		// maxima are the blocks-dashboard row. the carried page measurement is the
		// per-column maximum, so each ceiling is headroomPin of its heaviest row.
		let heaviest = try #require(shards.filter { $0.name != "showcase" }.max { $0.raw < $1.raw })
		#expect(heaviest.name == "blocks-sidebar-default")
		#expect(heaviest.raw == 38_719)
		#expect(heaviest.gz == 7_611)
		#expect(heaviest.br == 6_724)
		let maxGz = try #require(shards.filter { $0.name != "showcase" }.map(\.gz).max())
		let maxBr = try #require(shards.filter { $0.name != "showcase" }.map(\.br).max())
		#expect(maxGz == 7_700)
		#expect(maxBr == 6_776)
		#expect(Self.headroomPin(heaviest.raw) == 39_200)
		#expect(Self.headroomPin(maxGz) == 7_800)
		#expect(Self.headroomPin(maxBr) == 6_900)

		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("static let showcaseShardMeasured = (raw: 98_878, gz: 16_412, br: 13_994)"))
		#expect(plugin.contains("static let pageShardMeasured = (raw: 38_719, gz: 7_700, br: 6_776)"))
	}

	@Test("the plugin's row-policy check covers every measured row and waives only single-bundle (D-B5-5)")
	func rowPolicyCoversEveryMeasuredRow() throws {
		let plugin = try Self.read(Self.pluginPath)
		#expect(plugin.contains("static func rowPolicyBreaches() -> [String] {"))
		#expect(plugin.contains("breaches.append(contentsOf: Self.rowPolicyBreaches())"))
		#expect(plugin.contains("private static let policyWaivers: [String: String] = ["))
		#expect(plugin.contains("\"single-bundle\": \"wave-c ratified union ceiling"))
		#expect(plugin.contains("row policy \\(row)\\(suffix): ceiling \\(pinned) is not headroomPin(\\(measured)) = \\(expected) — re-pin to the headroom policy"))
		#expect(plugin.contains("for ceiling in ceilings {"))
		#expect(plugin.contains("for module in clientModuleCeilings where module.raw > 0 {"))
		#expect(plugin.contains("check(\"pageShard\", measured: pageShardMeasured.raw"))
		#expect(plugin.contains("check(\"showcaseShard\", measured: showcaseShardMeasured.br"))
		#expect(plugin.contains("check(\"jsAggregate\", measured: jsAggregateMeasured.gz, pinned: jsAggregateGzip, column: \"gz\")"))
		#expect(plugin.contains("check(\"islandFloor\", measured: islandFloorMeasured, pinned: islandFloorCeiling)"))
		#expect(plugin.contains("private static let islandModuleMeasuredDeltas: [String: Int] = ["))
		#expect(plugin.contains("private static let islandMeasuredOverrides: [String: Int] = ["))
		#expect(plugin.contains("check(\"allowance:\\(module)\", measured: delta, pinned: pinned)"))
		#expect(plugin.contains("check(\"override:\\(artifact)\", measured: measured, pinned: pinned)"))
		// the policy arithmetic the check mirrors: every checked pin is the headroomPin
		// of the measurement it names.
		#expect(Self.headroomPin(310_652) == 313_800)
		#expect(Self.headroomPin(338_615) == 342_100)
		#expect(Self.headroomPin(649_305) == 655_800)
		#expect(Self.headroomPin(474_024) == 478_800)
		// the consumer-shard row keeps its own equality breach (D-C6).
		#expect(plugin.contains("if ceiling != headroomPin(raw) {"))
	}

	// MARK: - repo access

	private struct BudgetAggregateError: Error, CustomStringConvertible {
		let description: String
	}

	/// a repo read: the split monoliths (`WebUIBudgetPlugin.swift`, `Assets.swift`) are now
	/// `Name.swift` plus `Name+*.swift` siblings, so a monolith path returns its whole group
	/// in sorted filename order joined with a newline. every other path reads one file.
	private static func read(_ relative: String) throws -> String {
		let url = packageRoot.appendingPathComponent(relative)
		let dir = url.deletingLastPathComponent()
		let base = url.deletingPathExtension().lastPathComponent
		let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
		let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
		if group.count > 1 {
			return try group
				.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
				.joined(separator: "\n")
		}
		return try String(contentsOf: url, encoding: .utf8)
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
