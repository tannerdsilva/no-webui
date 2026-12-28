import Dispatch
import Foundation
import Logging
import Synchronization
import Testing
import WebUI
@testable import WebUIDesignSystem
import WebUIWire
@testable import WebUIServer

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Pi 5 2 GB backend & constrained-client baseline (R0-P1)
//
// an uncontended baseline capture for every backend-moved path named in the
// post-r2 remediation plan's `R0-P1` slice, plus the invariant assertions that
// keep the measurement honest. when `WEBUI_BENCH_OUT=<path>` is set the capture
// test writes one structured JSON file with the measured rows; the metrics:
//
//   1. `TableBehaviour.order(rowCells:)` + `TableSort.orderedIndices` at 250,
//      1,000 and 5,000 rows (10 columns, mixed numeric + text) — median/p95 ms
//      over 50 iterations.
//   2. `FilterPanel.input(_:labels:)` + `step(_:labels:)` at 500 items with the
//      prefix "/" — median/p95 µs over 500 keystrokes.
//   3. `ShardGuard.guardFragments` + the server's per-session fan-out across 64
//      mock sessions bound to the same pruned shard (4 fragments, ~8 KB HTML
//      each) — median/p95 ms for the fan-out and for the lock-held guard call.
//   4. `DesignSystemAssets.stylesheetURL(declaring:)` across 1,000 distinct
//      class sets — peak RSS delta (`getrusage(RUSAGE_SELF).ru_maxrss`),
//      distinct-URL cache proxy, and the steady-state 50-class call latency.
//   5. `@StyleScope` render cost: 1,000 `writeStyles(into:)` calls of a
//      compile-time folded scope vs one that degrades to the runtime compiler
//      (`.gridColumns(.adaptive(...))` + `.color(.primaryStrong)`).
//
// metric 6 (the constrained-tier browser probe) lives in
// `designer/constrained-tier-probe.mjs`; its JSON row is merged into the
// baseline by the run harness. this suite is `.serialized`: the timings are
// uncontended by construction and a parallel sibling test would pollute them.

// MARK: - timing helpers

private struct TimingStats {
	let count: Int
	let minNs: Double
	let medianNs: Double
	let p95Ns: Double
	let maxNs: Double

	var minMs: Double { minNs / 1_000_000 }
	var medianMs: Double { medianNs / 1_000_000 }
	var p95Ms: Double { p95Ns / 1_000_000 }
	var maxMs: Double { maxNs / 1_000_000 }
	var minUs: Double { minNs / 1_000 }
	var medianUs: Double { medianNs / 1_000 }
	var p95Us: Double { p95Ns / 1_000 }
	var maxUs: Double { maxNs / 1_000 }
}

private func rounded(_ value: Double, _ places: Int = 4) -> Double {
	let scale = pow(10.0, Double(places))
	return (value * scale).rounded() / scale
}

/// nearest-rank percentile over an ascending array.
private func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
	guard !sorted.isEmpty else { return 0 }
	let rank = Int((fraction * Double(sorted.count)).rounded(.up))
	let index = min(max(rank - 1, 0), sorted.count - 1)
	return sorted[index]
}

private func stats(_ samplesNs: [UInt64]) -> TimingStats {
	let sorted = samplesNs.map { Double($0) }.sorted()
	guard !sorted.isEmpty else {
		return TimingStats(count: 0, minNs: 0, medianNs: 0, p95Ns: 0, maxNs: 0)
	}
	return TimingStats(
		count: sorted.count,
		minNs: sorted[0],
		medianNs: percentile(sorted, 0.50),
		p95Ns: percentile(sorted, 0.95),
		maxNs: sorted[sorted.count - 1]
	)
}

private func nowNs() -> UInt64 {
	DispatchTime.now().uptimeNanoseconds
}

// MARK: - host / memory instruments

/// the process's peak resident set size, in bytes.
/// darwin reports bytes in `ru_maxrss`; linux reports kibibytes.
private func peakResidentBytes() -> UInt64 {
	var usage = rusage()
	#if canImport(Darwin)
	getrusage(RUSAGE_SELF, &usage)
	return UInt64(max(0, usage.ru_maxrss))
	#else
	// glibc 2.41: `RUSAGE_SELF` is a `__rusage_who` enum, the parameter takes
	// `__rusage_who_t` (Int32)
	getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
	return UInt64(max(0, usage.ru_maxrss)) * 1024
	#endif
}

private func hostDescription() -> [String: Any] {
	let info = ProcessInfo.processInfo
	var arch = "unknown"
	#if arch(arm64)
	arch = "arm64"
	#elseif arch(x86_64)
	arch = "x86_64"
	#endif
	return [
		"os": info.operatingSystemVersionString,
		"architecture": arch,
		"activeProcessorCount": info.activeProcessorCount,
		"physicalMemoryBytes": info.physicalMemory,
		"rssInstrument": "getrusage(RUSAGE_SELF).ru_maxrss (darwin bytes, peak RSS)",
	]
}

// MARK: - fixtures

/// 10 columns of mixed text + numeric cells, deterministic for a given count.
private func benchRows(_ count: Int) -> [[String]] {
	let words = ["alpha", "beta", "gamma", "delta", "epsilon"]
	return (0..<count).map { row in
		(0..<10).map { column in
			switch column % 3 {
			case 0:
				return "row-\(row)-\(words[(row + column) % words.count])"
			case 1:
				return "\(((row * 37) + (column * 101)) % 100_000)"
			default:
				return "\(words[(row * 3 + column) % words.count])-\(row % 97)"
			}
		}
	}
}

private func panelLabels(_ count: Int) -> [String] {
	(0..<count).map { "item-\($0)" }
}

/// four ~8 KB fragments whose class is a miss for `shard`, so the guard's
/// decision path runs.
private func benchFragments(for shard: DesignSystemAssets.Sheet) throws -> (
	fragments: [FragmentUpdate], missClass: String
) {
	let misses = DesignSystemAssets.fullSheet.classes.subtracting(shard.classes).sorted()
	let missClass = try #require(misses.first, "the full sheet has no class outside the shard")
	let filler = String(repeating: "<p>bench-filler-cell</p>", count: 340)
	let fragments = (0..<4).map { index in
		FragmentUpdate(
			id: "bench-frag-\(index)",
			html: "<div id=\"bench-frag-\(index)\" class=\"\(missClass)\">\(filler)</div>"
		)
	}
	return (fragments, missClass)
}

// MARK: - the server whose runner the fan-out bench drives

private struct BenchShardResponder: Responder {
	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let body = "<div id=\"bench-region\" class=\"card\">bench</div>"
		let document = WebUIDocument(
			title: "pi5-bench-shard",
			body: { Raw(.trusted(body)) },
			clientMode: ClientBoot(config: RuntimeConfig(renderToken: request.renderToken.value))
		).styleSharding(.automatic)
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(document.markup.html)))
	}
}

private func servedRenderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

// MARK: - the measured style scopes

/// round-1 closed literals only: the macro folds this sheet at compile time.
@StyleScope
enum Pi5BenchFoldedScope {
	static let row = Style([.display(.flex), .color(.text)])
}

/// round-2 factories (`.gridColumns(.adaptive(...))` + `.color(.primaryStrong)`):
/// at this base the macro fold cannot read them and falls back to the runtime
/// `StyleCompiler` (finding P-F5; not fixed in this slice).
@StyleScope
enum Pi5BenchDegradedScope {
	static let grid = Style([.gridColumns(.adaptive(minimum: 240)), .color(.primaryStrong)])
}

// MARK: - the suite

@Suite("Pi5EfficiencyBenchTests", .serialized)
struct Pi5EfficiencyBenchTests {

	// MARK: invariant — table sort + behaviour

	@Test("TableSort.orderedIndices is a stable numeric-aware order and TableBehaviour.order agrees with it")
	func tableOrderInvariants() {
		let rows = benchRows(250)
		let ascending = TableSort.orderedIndices(rowCells: rows, column: 1, direction: .ascending)
		#expect(ascending.count == rows.count)
		#expect(Set(ascending) == Set(0..<rows.count), "every row index appears once")
		for pair in zip(ascending, ascending.dropFirst()) {
			let left = TableSort.numeric(TableSort.cell(rows[pair.0], 1)) ?? .nan
			let right = TableSort.numeric(TableSort.cell(rows[pair.1], 1)) ?? .nan
			#expect(left <= right, "ascending numeric column is non-decreasing at \(pair.0) → \(pair.1)")
		}

		let behaviour = TableBehaviour(sort: TableSortState(column: 1, direction: .ascending))
		#expect(
			behaviour.order(rowCells: rows) == ascending,
			"an unfiltered sorted TableBehaviour orders exactly like orderedIndices"
		)

		// query filters first, then the active sort orders the survivors.
		var filtered = TableBehaviour(sort: TableSortState(column: 0, direction: .descending))
		filtered.filter("alpha")
		let kept = filtered.order(rowCells: rows)
		#expect(!kept.isEmpty)
		for index in kept {
			let text = TableFilter.rowText(rows[index]).lowercased()
			#expect(text.contains("alpha"), "every kept row matches the query")
		}

		// a tie keeps the incoming order in both directions (stable).
		let ties = [["same", "1"], ["same", "2"], ["same", "3"]]
		#expect(TableSort.orderedIndices(rowCells: ties, column: 0, direction: .ascending) == [0, 1, 2])
		#expect(TableSort.orderedIndices(rowCells: ties, column: 0, direction: .descending) == [0, 1, 2])
	}

	// MARK: invariant — filter panel

	@Test("FilterPanel token gate, visible set and highlight step wrap on the 500-item list")
	func filterPanelInvariants() throws {
		let labels = panelLabels(500)
		var panel = FilterPanel(prefix: "/", template: "{value}", value: "", isOpen: false)
		let shown = panel.input("/item-1", labels: labels)
		#expect(panel.isOpen, "a '/'-prefixed token opens the panel")
		#expect(panel.query == "item-1")
		#expect(
			shown == labels.indices.filter { labels[$0].lowercased().contains("item-1") },
			"input answers the visible indices for the gated token"
		)
		let firstHighlight = try #require(panel.highlight)
		#expect(firstHighlight == shown.first, "input moves the highlight to the first visible item")

		panel.step(-1, labels: labels)
		#expect(panel.highlight == shown.last, "ArrowUp from the first visible wraps to the last")
		panel.step(1, labels: labels)
		#expect(panel.highlight == shown.first, "ArrowDown from the last visible wraps to the first")

		// an ungated token closes the panel; a whole-value panel ignores the prefix.
		_ = panel.input("plain", labels: labels)
		#expect(!panel.isOpen, "a value without the prefix closes the token panel")
		#expect(panel.query.isEmpty)
		var whole = FilterPanel()
		let all = whole.input("ITEM", labels: labels)
		#expect(whole.isOpen)
		#expect(all.count == labels.count, "an empty query after lowercasing keeps every item")
	}

	// MARK: invariant — shard guard (pure)

	@Test("ShardGuard.guardFragments injects the fallback link once and passes later frames through")
	func shardGuardInvariants() throws {
		let shard = try #require(DesignSystemAssets.shards.first, "no build-time shard in WebUIAssets")
		let (fragments, missClass) = try benchFragments(for: shard)
		#expect(fragments.allSatisfy { $0.html.utf8.count > 7_000 && $0.html.utf8.count < 9_000 })

		let first = ShardGuard.guardFragments(fragments, shard: shard, fallbackSent: false)
		#expect(first.sendsFallback, "a miss class the shard cannot style sends the full-sheet fallback")
		#expect(first.fragments.count == fragments.count)
		#expect(
			first.fragments[0].html.contains(ShardGuard.fallbackAttribute),
			"the first fragment carries the fallback link attribute"
		)
		#expect(first.fragments[0].html.contains(missClass))
		for later in first.fragments.dropFirst() {
			#expect(!later.html.contains(ShardGuard.fallbackAttribute), "only the first miss carries the link")
		}

		let second = ShardGuard.guardFragments(fragments, shard: shard, fallbackSent: true)
		#expect(!second.sendsFallback, "once the link shipped the flag stops a second link")
		#expect(second.fragments == fragments, "a covered frame passes through byte-identical")

		// a frame without a miss leaves the flag alone.
		let covered = [FragmentUpdate(id: "ok", html: "<div id=\"ok\" class=\"card\">x</div>")]
		let clean = ShardGuard.guardFragments(covered, shard: shard, fallbackSent: false)
		#expect(!clean.sendsFallback)
		#expect(clean.fragments == covered)
	}

	// MARK: invariant — @StyleScope byte equality

	@Test("both @StyleScope paths emit the runtime compiler's exact bytes")
	func styleScopeByteInvariants() {
		let scopes: [(String, [Style], (inout [UInt8]) -> Void)] = [
			("folded", Pi5BenchFoldedScope.allStyles, Pi5BenchFoldedScope.writeStyles),
			("degraded", Pi5BenchDegradedScope.allStyles, Pi5BenchDegradedScope.writeStyles),
		]
		for (label, styles, write) in scopes {
			var bytes: [UInt8] = []
			write(&bytes)
			let expected = StyleCompiler.compile(styles).css
			#expect(!bytes.isEmpty, "\(label) scope emits a non-empty sheet")
			#expect(
				String(decoding: bytes, as: UTF8.self) == expected,
				"\(label) scope bytes equal StyleCompiler.compile(allStyles)"
			)
		}
		#expect(Pi5BenchFoldedScope.allStyles.count == 1)
		#expect(Pi5BenchDegradedScope.allStyles.count == 1)
	}

	// MARK: the capture

	@Test("captures the five backend metrics (and writes WEBUI_BENCH_OUT when set)")
	func captureBaseline() async throws {
		// hard invariants the post-r2 optimisations pinned (R5-P3):
		// the pi5_2GB preset honours the documented 256 KiB buffered POST budget,
		// and the declared-sheet cache is bounded at 64 entries by default.
		#expect(WebUIServerConfig.pi5_2GB().maxBodyBytes == 262_144,
			"the pi5_2GB preset must cap a buffered POST at 256 KiB")
		#expect(DesignSystemAssets.maxDeclaredSheets() == 64,
			"the declared-sheet cache default cap is 64")

		var metrics: [[String: Any]] = []

		// 1 — table sort / behaviour order at 250, 1,000, 5,000 rows.
		metrics.append(measureTableOrder())

		// 2 — filter panel keystrokes at 500 items, prefix "/".
		metrics.append(measureFilterPanel())

		// 3 — shard guard + server fan-out across 64 sessions on one shard.
		metrics.append(try await measureShardFanOut())

		// 4 — DesignSystemAssets declared-sheet memo, 1,000 distinct class sets.
		metrics.append(measureDeclaredSheets())

		// 5 — @StyleScope folded vs degraded runtime compile, 1,000 renders each.
		metrics.append(measureStyleScopes())

		try writeBaselineIfRequested(metrics: metrics)
	}

	// MARK: metric 1

	private func measureTableOrder() -> [String: Any] {
		let sizes = [250, 1_000, 5_000]
		let iterations = 50
		struct Case {
			let rows: Int
			let order: TimingStats
			let indices: TimingStats
		}
		var cases: [Case] = []
		for size in sizes {
			let rows = benchRows(size)
			let behaviour = TableBehaviour(sort: TableSortState(column: 1, direction: .ascending))
			// warmup
			for _ in 0..<2 {
				_ = behaviour.order(rowCells: rows)
				_ = TableSort.orderedIndices(rowCells: rows, column: 1, direction: .ascending)
			}
			var orderSamples: [UInt64] = []
			var indexSamples: [UInt64] = []
			for _ in 0..<iterations {
				let t0 = nowNs()
				_ = behaviour.order(rowCells: rows)
				let t1 = nowNs()
				orderSamples.append(t1 - t0)

				let t2 = nowNs()
				_ = TableSort.orderedIndices(rowCells: rows, column: 1, direction: .ascending)
				let t3 = nowNs()
				indexSamples.append(t3 - t2)
			}
			cases.append(Case(rows: size, order: stats(orderSamples), indices: stats(indexSamples)))
		}
		let largest = cases.last!
		return [
			"id": 1,
			"name": "table-order",
			"unit": "ms",
			"method": "TableBehaviour.order(rowCells:) and TableSort.orderedIndices(rowCells:column:direction:) on 10-column mixed numeric+text rows; per-call wall time, nearest-rank median/p95 over 50 iterations after 2 warmups",
			"rowsLargest": largest.rows,
			"iterations": iterations,
			"medianMs": rounded(largest.order.medianMs),
			"p95Ms": rounded(largest.order.p95Ms),
			"orderedIndicesMedianMs": rounded(largest.indices.medianMs),
			"orderedIndicesP95Ms": rounded(largest.indices.p95Ms),
			"cases": cases.map { item in
				[
					"rows": item.rows,
					"iterations": iterations,
					"orderMedianMs": rounded(item.order.medianMs),
					"orderP95Ms": rounded(item.order.p95Ms),
					"orderedIndicesMedianMs": rounded(item.indices.medianMs),
					"orderedIndicesP95Ms": rounded(item.indices.p95Ms),
				] as [String: Any]
			},
		]
	}

	// MARK: metric 2

	private func measureFilterPanel() -> [String: Any] {
		let labels = panelLabels(500)
		let keystrokes = 500
		var panel = FilterPanel(prefix: "/", template: "{value}", value: "", isOpen: false)
		// warmup
		for index in 0..<10 {
			_ = panel.input("/" + String(labels[index].prefix(2)), labels: labels)
		}
		panel = FilterPanel(prefix: "/", template: "{value}", value: "", isOpen: false)

		var inputSamples: [UInt64] = []
		var stepSamples: [UInt64] = []
		var combinedSamples: [UInt64] = []
		for keystroke in 0..<keystrokes {
			let label = labels[(keystroke * 37) % labels.count]
			let value = "/" + String(label.prefix(1 + (keystroke % 4)))
			let t0 = nowNs()
			_ = panel.input(value, labels: labels)
			let t1 = nowNs()
			panel.step(keystroke % 2 == 0 ? 1 : -1, labels: labels)
			let t2 = nowNs()
			inputSamples.append(t1 - t0)
			stepSamples.append(t2 - t1)
			combinedSamples.append(t2 - t0)
		}
		let input = stats(inputSamples)
		let step = stats(stepSamples)
		let combined = stats(combinedSamples)
		return [
			"id": 2,
			"name": "filter-panel",
			"unit": "us",
			"method": "FilterPanel(prefix: \"/\").input(_:labels:) followed by step(_:labels:) over 500 labels; 500 keystrokes cycling 1–4-char prefixes of distinct labels; per-keystroke wall time, nearest-rank median/p95",
			"items": labels.count,
			"keystrokes": keystrokes,
			"medianUs": rounded(combined.medianUs, 3),
			"p95Us": rounded(combined.p95Us, 3),
			"inputMedianUs": rounded(input.medianUs, 3),
			"inputP95Us": rounded(input.p95Us, 3),
			"stepMedianUs": rounded(step.medianUs, 3),
			"stepP95Us": rounded(step.p95Us, 3),
		]
	}

	// MARK: metric 3

	private func measureShardFanOut() async throws -> [String: Any] {
		let sessionCount = 64
		let iterations = 50

		let port = try await hostFreePort()
		var config = WebUIServerConfig(requireRenderToken: true)
		config.host = "127.0.0.1"
		config.port = port
		let server = WebUIServer(
			router: Router { Route(method: .get, pattern: "/", responder: BenchShardResponder()) },
			eventRouter: EventRouter(),
			config: config,
			logger: Logger(label: "pi5.bench.shard") { _ in SwiftLogNoOpLogHandler() }
		)
		let startTask = Task { try await server.start() }
		var metrics: [String: Any] = [:]
		do {
			try await hostWaitForListening(port: port)
			// serve the .automatic document `sessionCount` times: each render
			// mints a fresh render session and records the linked shard.
			var tokens: [String] = []
			var firstBody = ""
			for index in 0..<sessionCount {
				let served = try await hostGet("/", port: port, cookie: nil)
				#expect(served.status == 200)
				if index == 0 { firstBody = served.body }
				tokens.append(try servedRenderToken(of: served.body))
			}
			let uniqueTokens = Set(tokens)
			#expect(uniqueTokens.count == sessionCount, "each served page got its own render session")
			let shard = try #require(
				ShardGuard.linkedShard(in: firstBody), "the automatic document linked no pruned shard")
			let (fragments, missClass) = try benchFragments(for: shard)
			let fragmentBytes = fragments.reduce(0) { $0 + $1.html.utf8.count }
			let maybeRunner = await server.runner
			let runner = try #require(maybeRunner, "start() built the runner")

			// cold: each session's first miss ships the fallback link once.
			var coldSamples: [UInt64] = []
			var coldGuarded: [FragmentUpdate]?
			for token in tokens {
				let session = RenderSessionID(token)
				let t0 = nowNs()
				let guarded = runner.guardedFragments(fragments, for: session)
				let t1 = nowNs()
				coldSamples.append(t1 - t0)
				if coldGuarded == nil { coldGuarded = guarded }
			}
			let coldFirst = try #require(coldGuarded)
			#expect(
				coldFirst.contains { $0.html.contains(ShardGuard.fallbackAttribute) },
				"the first guarded frame carried the full-sheet fallback link"
			)

			// steady: the flag is set on every session, so each call is the
			// pass-through decision inside the diff Mutex plus the frame encode.
			var fanOutSamples: [UInt64] = []
			var lockHoldSamples: [UInt64] = []
			var encodeSamples: [UInt64] = []
			var totalBytes = 0
			for iteration in 0..<iterations {
				let frameStart = nowNs()
				for token in tokens {
					let session = RenderSessionID(token)
					let t0 = nowNs()
					let guarded = runner.guardedFragments(fragments, for: session)
					let t1 = nowNs()
					let bytes = WSOutgoing.update(fragments: guarded, seq: iteration).jsonBytes
					let t2 = nowNs()
					lockHoldSamples.append(t1 - t0)
					encodeSamples.append(t2 - t1)
					totalBytes += bytes.count
				}
				let frameEnd = nowNs()
				fanOutSamples.append(frameEnd - frameStart)
			}
			#expect(totalBytes > 0)
			#expect(
				lockHoldSamples.count == sessionCount * iterations,
				"every session of every broadcast iteration was guarded once"
			)
			let fanOut = stats(fanOutSamples)
			let lockHold = stats(lockHoldSamples)
			let encode = stats(encodeSamples)
			let cold = stats(coldSamples)
			metrics = [
				"id": 3,
				"name": "shard-fanout",
				"unit": "ms",
				"method": "in-process fan-out mirroring Runner.broadcast: a live WebUIServer served \(sessionCount) distinct .automatic render sessions (all linked to the same pruned shard), then per iteration Runner.guardedFragments(fragments, for:) over 4 fragments (~8 KB HTML each, class \"\(missClass)\") and WSOutgoing.update(...).jsonBytes per session. cold = first miss per session (link injection); steady = flag-set pass-through over \(iterations) iterations. lockHold = wall time of Runner.guardedFragments per session, whose whole body runs under the server's diff Mutex (includes lock acquisition). websocket sink writes (sinks.send/fanOut to real sockets) are NOT timed; the broadcast grouping map is not timed.",
				"sessions": sessionCount,
				"fragments": fragments.count,
				"fragmentBytesTotal": fragmentBytes,
				"iterations": iterations,
				"fanOutMedianMs": rounded(fanOut.medianMs),
				"fanOutP95Ms": rounded(fanOut.p95Ms),
				"lockHoldMedianUs": rounded(lockHold.medianUs, 3),
				"lockHoldP95Us": rounded(lockHold.p95Us, 3),
				"jsonEncodeMedianUs": rounded(encode.medianUs, 3),
				"jsonEncodeP95Us": rounded(encode.p95Us, 3),
				"coldGuardMedianMs": rounded(cold.medianMs),
				"coldGuardP95Ms": rounded(cold.p95Ms),
				"shardName": shard.name,
				"encodedBytesPerIteration": totalBytes / iterations,
			]
			await server.stop()
			startTask.cancel()
			_ = try? await hostRun(bounded: .seconds(10), "the bench server to stop") { try await startTask.value }
			try await hostAssertClosed(port: port)
		} catch {
			await server.stop()
			startTask.cancel()
			throw error
		}
		return metrics
	}

	// MARK: metric 4

	private func measureDeclaredSheets() -> [String: Any] {
		DesignSystemAssets.prewarm()
		let vocabulary = DesignSystemAssets.fullSheet.classes.sorted()
		#expect(vocabulary.count > 100, "the full sheet's class vocabulary is populated")

		// 1,000 deterministic distinct class sets drawn from the real vocabulary.
		var state: UInt64 = 0x9E37_79B9_7F4A_7C15
		func next() -> UInt64 {
			state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
			return state >> 33
		}
		var sets: [Set<String>] = []
		var seen = Set<String>()
		while sets.count < 1_000 {
			var set = Set<String>()
			while set.count < 8 {
				let index = Int(next() % UInt64(vocabulary.count))
				set.insert(vocabulary[index])
			}
			let key = set.sorted().joined(separator: " ")
			if seen.insert(key).inserted {
				sets.append(set)
			}
		}
		#expect(sets.count == 1_000)
		#expect(Set(sets.map { $0.sorted().joined(separator: " ") }).count == 1_000, "all 1,000 class sets are distinct")

		let peakBefore = peakResidentBytes()
		var urls = Set<String>()
		var coldSamples: [UInt64] = []
		for set in sets {
			let t0 = nowNs()
			let url = DesignSystemAssets.stylesheetURL(declaring: set)
			let t1 = nowNs()
			coldSamples.append(t1 - t0)
			urls.insert(url)
		}
		let peakAfter = peakResidentBytes()
		let cold = stats(coldSamples)

		// steady state: one 50-class set repeated 1,000 times after a warm call.
		let steadySet = Set(vocabulary.prefix(50))
		#expect(steadySet.count == 50)
		let steadyURL = DesignSystemAssets.stylesheetURL(declaring: steadySet)
		#expect(DesignSystemAssets.stylesheetURL(declaring: steadySet) == steadyURL, "the memoised sheet is stable")
		var steadySamples: [UInt64] = []
		for _ in 0..<1_000 {
			let t0 = nowNs()
			let url = DesignSystemAssets.stylesheetURL(declaring: steadySet)
			let t1 = nowNs()
			steadySamples.append(t1 - t0)
			#expect(url == steadyURL)
		}
		let steady = stats(steadySamples)

		// invariant: distinct class sets that name real sheet classes produce
		// distinct content addresses.
		#expect(urls.count > 900, "distinct class sets mostly yield distinct content-addressed sheets; got \(urls.count)")
		// invariant (R1-P2a): 1,000 distinct declarations never leave more than the
		// bounded cap in the live cache, and the registry stays bounded with it.
		#expect(DesignSystemAssets.declaredSheetCount() <= DesignSystemAssets.maxDeclaredSheets(),
			"the declared-sheet cache must stay within its cap: \(DesignSystemAssets.declaredSheetCount()) > \(DesignSystemAssets.maxDeclaredSheets())")
		#expect(DesignSystemAssets.registeredSheetCount() <= DesignSystemAssets.maxDeclaredSheets() + DesignSystemAssets.shards.count + 1,
			"the sheet registry must stay bounded: \(DesignSystemAssets.registeredSheetCount())")
		#expect(
			DesignSystemAssets.sheet(tag: String(steadyURL.dropFirst("/__assets/css.".count))) != nil,
			"a declared sheet's url resolves in the asset registry"
		)

		let peakDelta = peakAfter > peakBefore ? peakAfter - peakBefore : 0
		return [
			"id": 4,
			"name": "declared-sheet-memo",
			"unit": "ms",
			"method": "DesignSystemAssets.stylesheetURL(declaring:) over 1,000 deterministic distinct 8-class sets drawn from DesignSystemAssets.fullSheet.classes (each first call prunes + memoises), then one 50-class set repeated 1,000× after a warm call. cold wall time per call (median/p95 ms) and steady-state per call (median/p95 µs). RSS: getrusage(RUSAGE_SELF).ru_maxrss peak delta, darwin bytes, before/after the 1,000-set pass. cache entry count is reported as its observable proxy: the number of distinct content-addressed URLs returned (the private declaredSheets Map is not readable from this target).",
			"sets": sets.count,
			"distinctURLs": urls.count,
			"peakRssBeforeBytes": peakBefore,
			"peakRssAfterBytes": peakAfter,
			"peakRssDeltaBytes": peakDelta,
			"coldMedianMs": rounded(cold.medianMs),
			"coldP95Ms": rounded(cold.p95Ms),
			"steadySetClasses": 50,
			"steadyIterations": 1_000,
			"steadyMedianUs": rounded(steady.medianUs, 3),
			"steadyP95Us": rounded(steady.p95Us, 3),
			"steadyUrl": steadyURL,
		]
	}

	// MARK: metric 5

	private func measureStyleScopes() -> [String: Any] {
		let iterations = 1_000

		func measure<T: StyleScope>(_ scope: T.Type) -> TimingStats {
			var buffer: [UInt8] = []
			buffer.reserveCapacity(1024)
			// warmup
			for _ in 0..<10 {
				buffer.removeAll(keepingCapacity: true)
				T.writeStyles(into: &buffer)
			}
			var samples: [UInt64] = []
			for _ in 0..<iterations {
				buffer.removeAll(keepingCapacity: true)
				let t0 = nowNs()
				T.writeStyles(into: &buffer)
				let t1 = nowNs()
				samples.append(t1 - t0)
			}
			#expect(!buffer.isEmpty, "\(T.self) wrote sheet bytes")
			return stats(samples)
		}

		let folded = measure(Pi5BenchFoldedScope.self)
		let degraded = measure(Pi5BenchDegradedScope.self)
		var foldedBytes: [UInt8] = []
		Pi5BenchFoldedScope.writeStyles(into: &foldedBytes)
		var degradedBytes: [UInt8] = []
		Pi5BenchDegradedScope.writeStyles(into: &degradedBytes)
		let ratio = folded.medianUs > 0 ? degraded.medianUs / folded.medianUs : 0
		return [
			"id": 5,
			"name": "style-scope-render",
			"unit": "us",
			"method": "1,000 writeStyles(into:) calls into a reused buffer after 10 warmups: Pi5BenchFoldedScope (closed literals .display(.flex)/.color(.text), compile-time folded) vs Pi5BenchDegradedScope (.gridColumns(.adaptive(minimum: 240)) + .color(.primaryStrong), runtime StyleCompiler fallback at this base — P-F5). per-call wall time, nearest-rank median/p95 µs.",
			"iterations": iterations,
			"foldedMedianUs": rounded(folded.medianUs, 3),
			"foldedP95Us": rounded(folded.p95Us, 3),
			"foldedMedianMs": rounded(folded.medianMs, 5),
			"degradedMedianUs": rounded(degraded.medianUs, 3),
			"degradedP95Us": rounded(degraded.p95Us, 3),
			"degradedMedianMs": rounded(degraded.medianMs, 5),
			"degradedOverFoldedMedianRatio": rounded(ratio, 3),
			"foldedBytes": foldedBytes.count,
			"degradedBytes": degradedBytes.count,
		]
	}

	// MARK: JSON output

	private func writeBaselineIfRequested(metrics: [[String: Any]]) throws {
		guard let rawPath = ProcessInfo.processInfo.environment["WEBUI_BENCH_OUT"], !rawPath.isEmpty else {
			return
		}
		let path: String
		if rawPath.hasPrefix("/") {
			path = rawPath
		} else {
			path = URL(fileURLWithPath: #filePath)
				.deletingLastPathComponent()   // Pi5EfficiencyBenchTests.swift
				.deletingLastPathComponent()   // WebUIServerTests
				.deletingLastPathComponent()   // Tests
				.appendingPathComponent(rawPath).path
		}
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withInternetDateTime]
		let payload: [String: Any] = [
			"schema": "webui.pi5-efficiency-baseline/1",
			"baseCommit": "ddd0408ea40c06dd670b7e19927107b4624510bc",
			"capturedAt": formatter.string(from: Date()),
			"host": hostDescription(),
			"metrics": metrics.sorted { ($0["id"] as? Int ?? 0) < ($1["id"] as? Int ?? 0) },
		]
		let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
		let url = URL(fileURLWithPath: path)
		try FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		try data.write(to: url, options: .atomic)
	}
}
