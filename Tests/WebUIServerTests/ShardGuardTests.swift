import Foundation
import Logging
import Synchronization
import Testing
import WebUI
import WebUIDesignSystem
import WebUIWire
@testable import WebUIServer

// MARK: - the server-side shard guard (D-C5)
//
// a page that links a pruned shard (`.styleSharding(.automatic)`) ships only
// the rules its own render could reach. a server-side fragment can still name
// a class the shard cannot style; the guard prepends the full-sheet fallback
// `<link>` to that fragment, once per session, and leaves every covered frame
// (and every full-sheet page) byte-identical.
//
// the pure suite drives `ShardGuard` directly over real sheets; the server
// suite boots a real listener whose page is a `.automatic` document and reads
// the fallback link off the frames a real socket receives (the dispatch path,
// the refresh diff path, the push door and the broadcast door).

#if !os(Linux)

// MARK: - the page the server suite serves

/// the minted id of the probe region (a token spelling, so the default region
/// policy tracks it as a region the refresh diff can ship).
private let probeRegionID = ComponentID(seed: "shard-probe").value

/// the state a page render reads: the class on the probe region, the class the
/// direct-fragment control answers with, and the count the refresh control
/// bumps.
private final class ShardFixture: Sendable {
	private struct Values: Sendable {
		var probeClass = "card"
		var fragmentClass = "card"
		var count = 0
	}

	private let values = Mutex(Values())

	var probeClass: String {
		get { values.withLock { $0.probeClass } }
		set { values.withLock { $0.probeClass = newValue } }
	}

	var fragmentClass: String {
		get { values.withLock { $0.fragmentClass } }
		set { values.withLock { $0.fragmentClass = newValue } }
	}

	var count: Int { values.withLock { $0.count } }

	func bump() { values.withLock { $0.count += 1 } }

	/// the html the direct-fragment control answers: the probe region carrying
	/// the class the test named.
	func fragmentHTML() -> String {
		let (klass, count) = values.withLock { ($0.fragmentClass, $0.count) }
		return "<div id=\"\(probeRegionID)\" class=\"\(klass)\">patched \(count)</div>"
	}
}

/// one page: a `.automatic` document (or `.full` when the request carries
/// `?shard=full`), a probe region, one control answering a fragment directly
/// (the dispatch path), and one that bumps a count and asks for `.refresh`
/// (the re-render diff path).
private struct ShardPage: Responder {
	let fixture: ShardFixture
	let router: EventRouter

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let session = RenderSessionID(request.renderToken.value)
		router.begin(session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate(id: probeRegionID, html: fixture.fragmentHTML())])
		}, for: ComponentID(seed: "shard-patch"), in: session)
		router.register(outcome: { _ in
			fixture.bump()
			return .refresh
		}, for: ComponentID(seed: "shard-bump"), in: session)

		let body = "<div id=\"\(probeRegionID)\" class=\"\(fixture.probeClass)\">count: \(fixture.count)</div>"
			+ "<button id=\"patch\" data-component-id=\"\(ComponentID(seed: "shard-patch").value)\" data-event=\"click\">patch</button>"
			+ "<button id=\"bump\" data-component-id=\"\(ComponentID(seed: "shard-bump").value)\" data-event=\"click\">bump</button>"
		let document = WebUIDocument(
			title: "shard guard",
			body: { Raw(.trusted(body)) },
			clientMode: ClientBoot(config: RuntimeConfig(renderToken: request.renderToken.value))
		)
		let sharded = request.query["shard"] == "full"
			? document.styleSharding(.full)
			: document.styleSharding(.automatic)
		return HTTPResponse(body: .html(UnsafeMarkup.trusted(sharded.markup.html)))
	}
}

// MARK: - the harness

/// boot a real listener serving the guard page, run `body`, and always stop it.
private func withShardServer<T: Sendable>(
	_ label: String,
	_ body: @Sendable (WebUIServer, Int, ShardFixture) async throws -> T
) async throws -> T {
	let port = try await hostFreePort()
	let fixture = ShardFixture()
	let router = EventRouter()
	let page = ShardPage(fixture: fixture, router: router)
	var config = WebUIServerConfig(requireRenderToken: true)
	config.host = "127.0.0.1"
	config.port = port
	let server = WebUIServer(
		router: Router { Route(method: .get, pattern: "/", responder: page) },
		eventRouter: router,
		config: config,
		logger: Logger(label: label) { _ in SwiftLogNoOpLogHandler() }
	)
	let task = Task { try await server.start() }
	do {
		try await hostWaitForListening(port: port)
		let value = try await body(server, port, fixture)
		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
		return value
	} catch {
		await server.stop()
		task.cancel()
		throw error
	}
}

/// the render token a served page published in its `webui-config` meta.
private func servedRenderToken(of body: String) throws -> String {
	let marker = "&quot;renderToken&quot;:&quot;"
	let start = try #require(body.range(of: marker), "the page published no render token")
	let rest = body[start.upperBound...]
	let end = try #require(rest.range(of: "&quot;"), "the render token is unterminated")
	return String(rest[..<end.lowerBound])
}

/// load the page (an `.automatic` one unless `full`), return its token and the
/// shard the served document linked.
private struct LoadedPage: Sendable {
	let token: String
	let shard: DesignSystemAssets.Sheet
	let body: String
}

private func loadShardPage(port: Int, full: Bool = false) async throws -> LoadedPage {
	let path = full ? "/?shard=full" : "/"
	let served = try await hostGet(path, port: port, cookie: nil)
	#expect(served.status == 200)
	let token = try servedRenderToken(of: served.body)
	if full {
		#expect(served.body.contains(DesignSystemAssets.stylesheetURL), "a full-sheet page links the full sheet")
		let shard = ShardGuard.linkedShard(in: served.body)
		#expect(shard == nil, "a full-sheet page links no pruned shard")
		return LoadedPage(token: token, shard: DesignSystemAssets.fullSheet, body: served.body)
	}
	let shard = try #require(ShardGuard.linkedShard(in: served.body), "the automatic page linked no pruned shard")
	#expect(shard.url != DesignSystemAssets.stylesheetURL, "the automatic page must link a shard, not the full sheet")
	#expect(served.body.contains(shard.url), "the served document carries the shard url")
	#expect(!served.body.contains(DesignSystemAssets.stylesheetURL), "the clean path links no full sheet")
	return LoadedPage(token: token, shard: shard, body: served.body)
}

/// classes the linked shard cannot style but the full sheet can — the miss
/// pool a test draws from.
private func missClasses(of shard: DesignSystemAssets.Sheet) -> [String] {
	DesignSystemAssets.fullSheet.classes.subtracting(shard.classes).sorted()
}

/// open a socket bound to `token` (a ping is answered with a pong), so the
/// session's frames are addressed to it.
private func bindSocket(port: Int, token: String) async throws -> HostSocket {
	let socket = try HostSocket(port: port, cookie: "")
	try await socket.send("{\"type\":\"ping\",\"token\":\"\(token)\"}")
	let pong = try await socket.receiveText(bounded: .seconds(5))
	#expect(frameObject(pong)?["type"] as? String == "pong", "a bound ping must answer a pong; got \(pong.prefix(120))")
	return socket
}

// MARK: - frame decoding

private func frameObject(_ frame: String) -> [String: Any]? {
	guard let data = frame.data(using: .utf8),
		let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
	else { return nil }
	return object
}

private func fragments(in frame: String) -> [[String: Any]] {
	frameObject(frame)?["fragments"] as? [[String: Any]] ?? []
}

/// how many fallback links a fragment's html carries.
private func fallbackLinkCount(in html: String) -> Int {
	html.components(separatedBy: ShardGuard.fallbackAttribute).count - 1
}

/// the fallback link the guard prepends for the full sheet.
private var expectedFallbackLink: String {
	ShardGuard.fallbackLink(href: DesignSystemAssets.stylesheetURL)
}

// MARK: - the suite

@Suite("shard guard")
struct ShardGuardTests {

	// MARK: the pure guard — the linked sheet

	@Test("a rendered .automatic document's shard is the linked sheet the guard reads")
	func linkedShardOfAutomaticDocument() throws {
		let html = WebUIDocument(
			title: "automatic",
			body: { Raw(.trusted("<div class=\"card\">x</div>")) },
			includeRuntime: false
		).styleSharding(.automatic).markup.html
		let shard = try #require(ShardGuard.linkedShard(in: html))
		#expect(shard.url != DesignSystemAssets.stylesheetURL)
		#expect(shard.url.hasPrefix(ShardGuard.sheetPathPrefix))
		#expect(shard.tag == String(shard.url.dropFirst(ShardGuard.sheetPathPrefix.count)))
		#expect(shard.classes.contains("card"), "the shard keeps the class its page declared")
		#expect(shard.classes.isSubset(of: DesignSystemAssets.fullSheet.classes))
		#expect(shard.fallbackURL == DesignSystemAssets.stylesheetURL)
	}

	@Test("a .full document links the full sheet, so the guard reads no shard")
	func linkedShardOfFullDocument() {
		let html = WebUIDocument(
			title: "full",
			body: { Raw(.trusted("<div class=\"card\">x</div>")) },
			includeRuntime: false
		).styleSharding(.full).markup.html
		#expect(html.contains(DesignSystemAssets.stylesheetURL))
		#expect(ShardGuard.linkedShard(in: html) == nil)
	}

	@Test("an inlined document (stylesheetURL nil) links no sheet and is never guarded")
	func linkedShardOfInlineDocument() {
		let html = WebUIDocument(
			title: "inline",
			body: { Raw(.trusted("<div class=\"card\">x</div>")) },
			includeRuntime: false
		).stylesheetURL(nil).styleSharding(.automatic).markup.html
		#expect(ShardGuard.linkedShard(in: html) == nil)
	}

	@Test("an unknown shard tag and a body link are not a guarded shard")
	func linkedShardIgnoresUnknownAndBodyLinks() {
		let unknown = "<html><head><link rel=\"stylesheet\" href=\"/__assets/css.deadbeef\"></head><body>x</body></html>"
		#expect(ShardGuard.linkedShard(in: unknown) == nil)
		let bodyLink = "<html><head></head><body><link rel=\"stylesheet\" href=\"/__assets/css."
			+ DesignSystemAssets.fullSheet.tag + "\"></body></html>"
		#expect(ShardGuard.linkedShard(in: bodyLink) == nil)
		let themeFirst = "<html><head>"
			+ "<link rel=\"stylesheet\" href=\"/__assets/theme.abc.css\">"
			+ "<link rel=\"stylesheet\" href=\"\(DesignSystemAssets.stylesheetURL)\">"
			+ "</head><body></body></html>"
		#expect(ShardGuard.linkedShard(in: themeFirst) == nil)
	}

	@Test("the sheet link is read from the head's attribute order and single quotes too")
	func linkedShardReadsAttributesInAnyOrder() throws {
		let shard = try #require(DesignSystemAssets.shards.first)
		let single = "<html><head><link href='\(shard.url)' rel='stylesheet'></head><body></body></html>"
		#expect(ShardGuard.linkedShard(in: single)?.tag == shard.tag)
		let commented = "<html><head><!-- <link rel=\"stylesheet\" href=\"\(shard.url)\"> --></head><body></body></html>"
		#expect(ShardGuard.linkedShard(in: commented) == nil)
	}

	// MARK: the pure guard — the miss, the link, the once flag

	/// a two-class probe shard, so a miss is a class the probe sheet has no
	/// rule for and the full sheet does.
	private static let probeShard = DesignSystemAssets.Sheet(
		name: "probe", css: ".card{color:red}.probe-only{color:blue}", gzip: nil, brotli: nil
	)

	@Test("a class the shard cannot style but the full sheet can is a miss")
	func missClassesAreFullMinusShard() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		#expect(miss != "card")
		#expect(Self.probeShard.classes.contains("card"))
		#expect(ShardGuard.missedClasses(in: "<div class=\"card\">x</div>", shard: Self.probeShard).isEmpty)
		#expect(ShardGuard.missedClasses(in: "<div class=\"\(miss)\">x</div>", shard: Self.probeShard) == [miss])
		#expect(
			ShardGuard.missedClasses(
				in: "<div class=\"not-a-design-system-class\">x</div>", shard: Self.probeShard
			).isEmpty,
			"an unknown class is not a miss — the full sheet would not help it")
		#expect(ShardGuard.missedClasses(in: "<p>no class attribute</p>", shard: Self.probeShard).isEmpty)
	}

	@Test("a miss prepends the fallback link as the first child of the fragment root")
	func missCarriesOneFallbackLink() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let fragment = FragmentUpdate(id: "i-probe", html: "<div id=\"i-probe\" class=\"\(miss)\">x</div>")
		let outcome = ShardGuard.guardFragments([fragment], shard: Self.probeShard, fallbackSent: false)
		#expect(outcome.sendsFallback)
		let html = try #require(outcome.fragments.first?.html)
		#expect(outcome.fragments.first?.id == "i-probe")
		#expect(fallbackLinkCount(in: html) == 1)
		#expect(
			html == "<div id=\"i-probe\" class=\"\(miss)\">\(expectedFallbackLink)x</div>",
			"the root keeps its id and the link is its first child; got \(html)")
		#expect(
			expectedFallbackLink
				== "<link rel=\"stylesheet\" href=\"\(DesignSystemAssets.stylesheetURL)\" data-webui-shard-fallback>")
	}

	@Test("a covered, unknown or empty fragment carries no link and leaves the flag for a later miss")
	func coveredFramesShipNoLink() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let covered = FragmentUpdate(id: "a", html: "<div id=\"a\" class=\"card\">hit</div>")
		let unknown = FragmentUpdate(id: "b", html: "<div id=\"b\" class=\"not-a-design-system-class\">u</div>")
		let plain = FragmentUpdate(id: "c", html: "<p>no classes</p>")
		for fragment in [covered, unknown, plain] {
			let outcome = ShardGuard.guardFragments([fragment], shard: Self.probeShard, fallbackSent: false)
			#expect(outcome.sendsFallback == false)
			#expect(outcome.fragments == [fragment], "a non-missing fragment is byte-identical")
			#expect(fallbackLinkCount(in: fragment.html) == 0)
		}
		// the frame after a covered one is still checked: the flag is the
		// caller's, and nothing above set it.
		let next = ShardGuard.guardFragments(
			[FragmentUpdate(id: "d", html: "<div id=\"d\" class=\"\(miss)\">m</div>")],
			shard: Self.probeShard, fallbackSent: false)
		#expect(next.sendsFallback)
	}

	@Test("once the session has the fallback, a later miss ships no second link")
	func secondMissShipsNoLink() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let second = try #require(missClasses(of: Self.probeShard).dropFirst().first)
		let first = ShardGuard.guardFragments(
			[FragmentUpdate(id: "a", html: "<div id=\"a\" class=\"\(miss)\">m</div>")],
			shard: Self.probeShard, fallbackSent: false)
		#expect(first.sendsFallback)
		let later = FragmentUpdate(id: "b", html: "<div id=\"b\" class=\"\(second)\">m2</div>")
		let outcome = ShardGuard.guardFragments([later], shard: Self.probeShard, fallbackSent: true)
		#expect(outcome.sendsFallback == false)
		#expect(outcome.fragments == [later])
	}

	@Test("the precomputed-classes overload decides exactly as the scanning guard")
	func precomputedClassesMatchTheScanningGuard() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let fragments = [
			FragmentUpdate(id: "a", html: "<div id=\"a\" class=\"card\">hit</div>"),
			FragmentUpdate(id: "b", html: "<div id=\"b\" class=\"\(miss)\">miss</div>"),
			FragmentUpdate(id: "c", html: "<p>no classes</p>"),
		]
		let classes = fragments.map(ShardGuard.classes(in:))
		for fallbackSent in [false, true] {
			let scanned = ShardGuard.guardFragments(
				fragments, shard: Self.probeShard, fallbackSent: fallbackSent)
			let precomputed = ShardGuard.guardFragments(
				fragments,
				precomputedClasses: classes,
				shard: Self.probeShard,
				fallbackSent: fallbackSent)
			#expect(precomputed == scanned, "fallbackSent \(fallbackSent)")
		}
		// a short class array falls back to scanning the fragment it lacks.
		let short = ShardGuard.guardFragments(
			fragments,
			precomputedClasses: [classes[0]],
			shard: Self.probeShard,
			fallbackSent: false)
		let scanned = ShardGuard.guardFragments(
			fragments, shard: Self.probeShard, fallbackSent: false)
		#expect(short == scanned)
		#expect(short.sendsFallback)
	}

	@Test("only the first missing fragment of a batch carries the link")
	func firstMissingFragmentOfBatchCarriesTheLink() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let hit = FragmentUpdate(id: "a", html: "<div id=\"a\" class=\"card\">hit</div>")
		let missOne = FragmentUpdate(id: "b", html: "<div id=\"b\" class=\"\(miss)\">m1</div>")
		let missTwo = FragmentUpdate(id: "c", html: "<div id=\"c\" class=\"\(miss)\">m2</div>")
		let outcome = ShardGuard.guardFragments([hit, missOne, missTwo], shard: Self.probeShard, fallbackSent: false)
		#expect(outcome.sendsFallback)
		#expect(outcome.fragments.count == 3)
		#expect(outcome.fragments[0] == hit)
		#expect(fallbackLinkCount(in: outcome.fragments[1].html) == 1)
		#expect(outcome.fragments[2] == missTwo, "one link per session, not one per fragment")
	}

	@Test("a void or self-closing root takes the link after it; other fragment fields survive")
	func voidRootsAndFragmentFields() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let void = FragmentUpdate(id: "a", html: "<img id=\"a\" class=\"\(miss)\" src=\"/x.png\">")
		let outcome = ShardGuard.guardFragments([void], shard: Self.probeShard, fallbackSent: false)
		#expect(outcome.fragments.first?.html == "<img id=\"a\" class=\"\(miss)\" src=\"/x.png\">\(expectedFallbackLink)")

		let morphMiss = FragmentUpdate(
			id: "b", html: "<div id=\"b\" class=\"\(miss)\">m</div>", transition: false, op: .morph)
		let guarded = ShardGuard.guardFragments([morphMiss], shard: Self.probeShard, fallbackSent: false)
		let rewritten = try #require(guarded.fragments.first)
		#expect(rewritten.id == "b")
		#expect(rewritten.op == .morph)
		#expect(rewritten.transition == false)
		#expect(fallbackLinkCount(in: rewritten.html) == 1)
	}

	// MARK: the pure guard — runtime-state classes (D-FIX-G1)

	@Test("a table's runtime-state rows and the empty state are 0-miss on a declared shard")
	func runtimeStateClassesAreZeroMiss() throws {
		// a table page: the body declares the table component class, so its
		// state rows and the zero-row empty state are styled by the shard.
		let html = WebUIDocument(
			title: "table-state",
			body: { Raw(.trusted("<div class=\"card table\">table</div>")) },
			includeRuntime: false
		).styleSharding(.automatic).markup.html
		let shard = try #require(ShardGuard.linkedShard(in: html))
		#expect(ShardGuard.missedClasses(in: "<tr class=\"tr--selected\">row</tr>", shard: shard) == [])
		#expect(ShardGuard.missedClasses(in: "<tr class=\"tr--expanded\">row</tr>", shard: shard) == [])
		// the zero-row branch: `fill-slot` + `icon` are applied only when the
		// table has no rows to show.
		let zeroRow = "<div class=\"table__empty-icon fill-slot\"><svg class=\"icon\"></svg></div>"
		#expect(ShardGuard.missedClasses(in: zeroRow, shard: shard) == [])
		// a pushed WebUIEmptyState fragment carries no miss either.
		let emptyState = WebUIEmptyState(icon: .inbox, title: "No rows", message: "Try another search").markup.html
		#expect(emptyState.contains("empty-state"))
		#expect(ShardGuard.missedClasses(in: emptyState, shard: shard) == [])
		// a class op that toggles a row state is covered, so no link companion.
		let toggle = FragmentUpdate.toggleClass(id: "row", name: "tr--selected", force: true)
		#expect(ShardGuard.missedClasses(in: toggle, shard: shard) == [])
		let row = FragmentUpdate(id: "rows", html: "<tr id=\"rows\" class=\"tr--selected\">r</tr>")
		let outcome = ShardGuard.guardFragments([row], shard: shard, fallbackSent: false)
		#expect(outcome.sendsFallback == false)
		#expect(outcome.fragments == [row])
		// a class genuinely outside the shard is still a miss: the union does not
		// disarm the guard.
		let miss = try #require(missClasses(of: shard).first)
		#expect(ShardGuard.missedClasses(in: "<div class=\"\(miss)\">x</div>", shard: shard) == [miss])
	}

	// MARK: the pure guard — the runtime families (D-FIX-H2, D-FIX-H3)

	@Test("the runtime families are 0-miss: typing, validation, avatar-stack, table rows, a pushed empty state and the literal family state classes")
	func runtimeFamiliesAreZeroMiss() throws {
		func shard(_ declaring: String) throws -> DesignSystemAssets.Sheet {
			let html = WebUIDocument(
				title: "families",
				body: { Raw(.trusted(declaring)) },
				includeRuntime: false
			).styleSharding(.automatic).markup.html
			return try #require(ShardGuard.linkedShard(in: html))
		}
		// a page that declares no runtime class at all still ships the flat table.
		let plain = try shard("<div class=\"card\">x</div>")
		let typingInline = WebUITypingIndicator(inline: true).markup.html
		#expect(typingInline.contains("typing--inline"))
		#expect(typingInline.contains("typing__dot"))
		#expect(ShardGuard.missedClasses(in: typingInline, shard: plain) == [])
		#expect(ShardGuard.missedClasses(in: WebUITypingIndicator().markup.html, shard: plain) == [])
		for state: ValidationState in [.none, .success, .warning, .error] {
			let validation = WebUIValidation("must be a number", state: state).markup.html
			#expect(validation.contains("validation"))
			#expect(ShardGuard.missedClasses(in: validation, shard: plain) == [], "validation \(state) missed the shard")
		}
		// the avatar stack's family is keyed on `avatar-stack`: a page that renders
		// it (even empty at the first paint) carries the whole roster family.
		let avatar = WebUIAvatarStack(initials: ["AB", "CD"], more: 2).markup.html
		#expect(avatar.contains("avatar--initials") && avatar.contains("avatar--more"))
		let avatarShard = try shard(avatar)
		#expect(ShardGuard.missedClasses(in: avatar, shard: avatarShard) == [])
		#expect(ShardGuard.missedClasses(in: "<span class=\"avatar__img avatar__img--letter avatar__img--sm avatar__status avatar__initials\">x</span>", shard: avatarShard) == [])
		// a table page carries the keyed table family: row select/expand, the
		// detail row and the empty state are 0-miss.
		let table = WebUITable<String>(
			headers: ["Name"],
			rows: [[Text("a")]],
			id: "t",
			selectable: true,
			rowIds: ["r1"],
			selectedRows: ["r1"],
			expandedRows: ["r1"],
			rowDetails: ["r1": Text("detail")]
		).markup.html
		#expect(table.contains("tr--selected"))
		let tableShard = try shard(table)
		let tableMisses = ShardGuard.missedClasses(in: table, shard: tableShard)
		#expect(tableMisses.isEmpty, "table markup missed: \(tableMisses.sorted())")
		// the row state a later fragment applies is in the keyed family, not just
		// the first paint's markup.
		let rowFragment = FragmentUpdate(
			id: "rows",
			html: "<tr class=\"tr--expanded\"><td class=\"table__detail\">d</td></tr>"
		)
		#expect(ShardGuard.missedClasses(in: rowFragment, shard: tableShard) == [])
		// a pushed empty state carries no miss either (its whole family is flat).
		let emptyState = WebUIEmptyState(icon: .inbox, title: "Nothing", message: "Add a row").markup.html
		#expect(ShardGuard.missedClasses(in: emptyState, shard: tableShard) == [])
		#expect(ShardGuard.missedClasses(in: emptyState, shard: plain) == [])
		// D-FIX-H3 re-probe misses: a page whose declared set carries the component's
		// resting class gets 0 miss for the state class a later prop or fragment applies.
		// button: a button page carries every ControlClass variant (slot 01 button--success).
		let buttonShard = try shard("<button class=\"button button--primary\">go</button>")
		let buttonFragment = "<button class=\"button button--success\">resolve</button>"
		#expect(ShardGuard.missedClasses(in: buttonFragment, shard: buttonShard) == [])
		// stat: a stat page carries the sparkline family (slot 02 stat__spark*).
		let statRest = WebUIStat(label: "cpu", value: "0%").markup.html
		let statShard = try shard(statRest)
		let statSpark = WebUIStat(label: "cpu", value: "12%", spark: [1, 2, 3]).markup.html
		#expect(statSpark.contains("stat__spark") && statSpark.contains("stat__spark-area") && statSpark.contains("stat__spark-line"))
		#expect(ShardGuard.missedClasses(in: statSpark, shard: statShard) == [])
		// chart: a chart page carries the area/line marks and the empty branch
		// (slot 02 chart__area*/chart__line, slot 03 chart--empty*).
		let chartShard = try shard("<svg class=\"chart\"></svg>")
		let chartMarks = "<svg class=\"chart\"><polygon class=\"chart__area chart__area--fade\"></polygon><polyline class=\"chart__line\"></polyline></svg>"
		#expect(ShardGuard.missedClasses(in: chartMarks, shard: chartShard) == [])
		let chartEmpty = "<div class=\"chart chart--empty\"><figcaption class=\"chart__empty\"><span class=\"chart__empty-title\">No data</span><span class=\"chart__empty-message\">Add points</span></figcaption></div>"
		#expect(ShardGuard.missedClasses(in: chartEmpty, shard: chartShard) == [])
		// badge: a badge page carries every tone and the dot pair (slot 03).
		let badgeShard = try shard("<span class=\"badge\">x</span>")
		let badge = WebUIBadge("selected", tone: .primary, dot: true).markup.html
		#expect(badge.contains("badge--primary") && badge.contains("badge--dot") && badge.contains("badge__dot"))
		#expect(ShardGuard.missedClasses(in: badge, shard: badgeShard) == [])
		#expect(ShardGuard.missedClasses(in: WebUIBadge("audit", tone: .info).markup.html, shard: badgeShard) == [])
		// wizard: a wizard page carries every step status (slot 04 wizard__step--completed).
		let wizardRest = WebUIWizard(steps: [.init("One", status: .current)]).markup.html
		let wizardShard = try shard(wizardRest)
		let wizardDone = WebUIWizard(steps: [.init("Done", status: .completed)]).markup.html
		#expect(wizardDone.contains("wizard__step--completed"))
		#expect(ShardGuard.missedClasses(in: wizardDone, shard: wizardShard) == [])
		// inline-edit: flat — even the card-only shard carries the whole cycle (slot 04).
		let inlineIdle = WebUIInlineEdit("Title").markup.html
		let inlineEditing = WebUIInlineEdit("Title", state: .editing).markup.html
		let inlineSaved = WebUIInlineEdit("Title", state: .saved).markup.html
		for markup in [inlineIdle, inlineEditing, inlineSaved] {
			#expect(markup.contains("inline-edit"))
			#expect(ShardGuard.missedClasses(in: markup, shard: plain) == [])
		}
		let inlineFragment = "<div class=\"inline-edit inline-edit--saved\"><span class=\"inline-edit__value\"></span>"
			+ "<div class=\"inline-edit__editing\"><input class=\"inline-edit__input\"><div class=\"inline-edit__actions\">"
			+ "<button class=\"inline-edit__check\"></button><button class=\"inline-edit__pencil\"></button></div></div></div>"
		#expect(ShardGuard.missedClasses(in: inlineFragment, shard: plain) == [])
		// the new keyed families are not paid without their witness; the flat
		// inline-edit cycle rides every shard.
		for token in ["button--success", "stat__spark", "chart__area", "chart--empty", "badge--primary", "wizard__step--completed"] {
			#expect(!plain.classes.contains(token), "a card-only declaration carried the keyed class \(token)")
		}
		#expect(plain.classes.contains("inline-edit"))
		// negative control: a design-system class in a fragment that is neither
		// declared nor in the runtime table still ships the fallback link.
		let undeclared = FragmentUpdate(id: "panel", html: "<div id=\"panel\" class=\"carousel\">x</div>")
		let outcome = ShardGuard.guardFragments([undeclared], shard: plain, fallbackSent: false)
		#expect(outcome.sendsFallback)
		#expect(fallbackLinkCount(in: outcome.fragments.first?.html ?? "") == 1)
		// and the keyed families are not paid without their witness: plain has no avatar.
		#expect(!plain.classes.contains("avatar"))
		#expect(!plain.classes.contains("table__detail"))
	}

	// MARK: the pure guard — the head scanner (D-C9-L1, L2)

	@Test("the stylesheet link is read the way the browser reads it: attribute case, rel tokens, unquoted values")
	func stylesheetLinkAttributeForms() throws {
		let shard = try #require(DesignSystemAssets.shards.first)
		let forms = [
			"<html><head><link REL=\"stylesheet\" href=\"\(shard.url)\"></head></html>",
			"<html><head><link rel=\" stylesheet \" href=\"\(shard.url)\"></head></html>",
			"<html><head><link rel=\"stylesheet preload\" href=\"\(shard.url)\"></head></html>",
			"<html><head><link rel = \"stylesheet\" href = \"\(shard.url)\"></head></html>",
			"<html><head><link rel=stylesheet href=\(shard.url)></head></html>",
			"<html><head><link rel=\"STYLESHEET\" href=\"\(shard.url)\"></head></html>",
			"<html><head><link href='\(shard.url)' rel='stylesheet'></head></html>",
		]
		for html in forms {
			#expect(ShardGuard.linkedShard(in: html)?.tag == shard.tag, "attribute form not read: \(html)")
		}
		// a non-stylesheet token list is not a sheet link
		let preload = "<html><head><link rel=\"preload stylesheet-x\" href=\"\(shard.url)\"></head></html>"
		#expect(ShardGuard.linkedShard(in: preload) == nil)
		// the head ends at </head>, at <body>, or at </html>; an unclosed head
		// must not read a body link.
		let unclosed = "<html><head><link rel=\"stylesheet\" href=\"\(shard.url)\"><body><p>x</p>"
		#expect(ShardGuard.linkedShard(in: unclosed)?.tag == shard.tag)
		let bodyOnly = "<html><head><meta charset=\"utf-8\"><body><link rel=\"stylesheet\" href=\"\(shard.url)\"><p>x</p></html>"
		#expect(ShardGuard.linkedShard(in: bodyOnly) == nil, "a body link past an unclosed head is not a head link")
		let noHead = "<html><body><div><link rel=\"stylesheet\" href=\"\(shard.url)\"></div></body></html>"
		#expect(ShardGuard.linkedShard(in: noHead) == nil, "a body link is not a head link")
		let afterHtml = "<html><head></head></html><link rel=\"stylesheet\" href=\"\(shard.url)\">"
		#expect(ShardGuard.linkedShard(in: afterHtml) == nil)
	}

	@Test("a literal shard link in script, style, textarea, title or template text is not a sheet link")
	func rawTextAndTemplateLinksAreNotRead() throws {
		let shard = try #require(DesignSystemAssets.shards.first)
		let link = "<link rel=\"stylesheet\" href=\"\(shard.url)\">"
		let shapes = [
			"<html><head><script>var s = '\(link)';</script></head><body></body></html>",
			"<html><head><style>/* \(link) */</style></head><body></body></html>",
			"<html><head><textarea>\(link)</textarea></head><body></body></html>",
			"<html><head><title>\(link)</title></head><body></body></html>",
			"<html><head><template>\(link)</template></head><body></body></html>",
			"<html><head><template><template>\(link)</template></template></head><body></body></html>",
		]
		for html in shapes {
			#expect(ShardGuard.linkedShard(in: html) == nil, "link text inside an inert element selected a shard: \(html)")
		}
		// a real link after the raw-text element is still read
		let afterScript = "<html><head><script>var s = '\(link)';</script><link rel=\"stylesheet\" href=\"\(shard.url)\"></head></html>"
		#expect(ShardGuard.linkedShard(in: afterScript)?.tag == shard.tag)
		let afterTemplate = "<html><head><template>\(link)</template><link rel=\"stylesheet\" href=\"\(shard.url)\"></head></html>"
		#expect(ShardGuard.linkedShard(in: afterTemplate)?.tag == shard.tag)
		// a class attribute in template/style/script/comment text is not a class (L4)
		let inert = #"<template><div class="alert">t</div></template><style>.x{content:"class=\"alert\""}</style><script>var h='<div class="alert">';</script><!-- <div class="alert"> --><div class="card">x</div>"#
		#expect(HTMLClassValidator.classes(in: inert) == ["card"])
	}

	// MARK: the pure guard — class-carrying ops (D-C9-L3)

	@Test("a class applied by setAttr or toggleClass is a miss and rides a link companion fragment")
	func classOpMisses() throws {
		let miss = try #require(missClasses(of: Self.probeShard).first)
		let setAttr = FragmentUpdate.setAttr(id: "a", name: "class", value: "card \(miss)")
		#expect(ShardGuard.classes(in: setAttr) == ["card", miss])
		#expect(ShardGuard.missedClasses(in: setAttr, shard: Self.probeShard) == [miss])
		let outcome = ShardGuard.guardFragments([setAttr], shard: Self.probeShard, fallbackSent: false)
		#expect(outcome.sendsFallback)
		#expect(outcome.fragments.count == 2)
		#expect(outcome.fragments[0] == setAttr, "the class op stays byte-identical")
		#expect(outcome.fragments[1].id == "a")
		#expect(outcome.fragments[1].op == .append)
		#expect(outcome.fragments[1].html == expectedFallbackLink)

		let toggle = FragmentUpdate.toggleClass(id: "b", name: miss, force: true)
		#expect(ShardGuard.missedClasses(in: toggle, shard: Self.probeShard) == [miss])
		let toggleOutcome = ShardGuard.guardFragments([toggle], shard: Self.probeShard, fallbackSent: false)
		#expect(toggleOutcome.sendsFallback)
		#expect(toggleOutcome.fragments.count == 2)
		#expect(toggleOutcome.fragments[0] == toggle)
		#expect(toggleOutcome.fragments[1].html == expectedFallbackLink)

		// removing a class is not a miss; a non-class attribute carries no class
		let removing = FragmentUpdate.toggleClass(id: "c", name: miss, force: false)
		#expect(ShardGuard.missedClasses(in: removing, shard: Self.probeShard).isEmpty)
		let titled = FragmentUpdate.setAttr(id: "d", name: "title", value: miss)
		#expect(ShardGuard.missedClasses(in: titled, shard: Self.probeShard).isEmpty)
		// a covered class op stays byte-identical and adds no companion
		let covered = FragmentUpdate.setAttr(id: "e", name: "class", value: "card")
		let hitOutcome = ShardGuard.guardFragments([covered], shard: Self.probeShard, fallbackSent: false)
		#expect(hitOutcome.sendsFallback == false)
		#expect(hitOutcome.fragments == [covered])
	}

	@Test("the kernel hoists a fallback link to document.head at every fragment apply path")
	func kernelHoistsFallbackLink() throws {
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("webuiShardFallback") && kernel.contains("function hoistShardFallback(fragment)"))
		for name in ["replaceElement", "appendChildFragment", "morphElement", "islandMorphInto"] {
			let body = try functionBody(named: name, in: kernel)
			#expect(body.contains("hoistShardFallback(fragment)"), "\(name) must hoist the fallback link: \(body.prefix(200))")
		}
		#expect(!functionBodyContains(named: "sanitizeFragment", "hoistShardFallback", in: kernel),
			"the hoist is the apply path's, not the sanitizer's")
	}

	@Test("the guard records shard state only for a token-bearing render, never the shared default session")
	func tokenlessRenderIsNotGuarded() throws {
		// D-C9-L6: a tokenless page routes in the shared `.default` session, so the
		// guard state must not be recorded for it (refusing to guard tokenless
		// renders is the lower-risk fix — a tokenless HTTP render has no connection
		// to key on).
		let server = try serverSource()
		#expect(server.contains("if case .html(let markup) = response.body, !token.value.isEmpty {"))
		#expect(!server.contains("for: token.value.isEmpty ? RenderSessionID.default : session"))
	}

	// MARK: the server — the dispatch path

	@Test("a miss on the dispatch path sends one fallback link, and a second miss sends none")
	func dispatchMissOncePerSession() async throws {
		try await withShardServer("shard.dispatch.miss") { server, port, fixture in
			let page = try await loadShardPage(port: port)
			#expect(missClasses(of: page.shard).count > 1, "the shard must leave classes the full sheet styles")
			let misses = missClasses(of: page.shard)
			let firstMiss = misses[0]
			let secondMiss = misses[1]
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			fixture.fragmentClass = firstMiss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let firstFrame = try await socket.receiveText(bounded: .seconds(5))
			let firstFragments = fragments(in: firstFrame)
			#expect(firstFragments.count == 1, "got \(firstFrame.prefix(200))")
			let firstHTML = firstFragments.first?["html"] as? String ?? ""
			#expect(firstFragments.first?["id"] as? String == probeRegionID)
			#expect(firstHTML.contains("class=\"\(firstMiss)\""))
			#expect(fallbackLinkCount(in: firstHTML) == 1, "one fallback link on the miss; got \(firstHTML)")
			#expect(firstHTML.contains(expectedFallbackLink))

			fixture.fragmentClass = secondMiss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let secondFrame = try await socket.receiveText(bounded: .seconds(5))
			let secondFragments = fragments(in: secondFrame)
			let secondHTML = secondFragments.first?["html"] as? String ?? ""
			#expect(secondHTML.contains("class=\"\(secondMiss)\""), "got \(secondFrame.prefix(200))")
			#expect(fallbackLinkCount(in: secondHTML) == 0, "the session already has the fallback; got \(secondHTML)")
		}
	}

	@Test("a hit on the dispatch path sends no link and does not spend the session's fallback")
	func dispatchHitThenMiss() async throws {
		try await withShardServer("shard.dispatch.hit") { _, port, fixture in
			let page = try await loadShardPage(port: port)
			#expect(page.shard.classes.contains("card"))
			let miss = try #require(missClasses(of: page.shard).first)
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			fixture.fragmentClass = "card"
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let hitFrame = try await socket.receiveText(bounded: .seconds(5))
			let hitHTML = fragments(in: hitFrame).first?["html"] as? String ?? ""
			#expect(hitHTML.contains("class=\"card\""), "got \(hitFrame.prefix(200))")
			#expect(fallbackLinkCount(in: hitHTML) == 0, "a covered fragment carries no link; got \(hitHTML)")

			fixture.fragmentClass = miss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let missFrame = try await socket.receiveText(bounded: .seconds(5))
			let missHTML = fragments(in: missFrame).first?["html"] as? String ?? ""
			#expect(missHTML.contains("class=\"\(miss)\""), "got \(missFrame.prefix(200))")
			#expect(fallbackLinkCount(in: missHTML) == 1, "a hit leaves the fallback for the first miss; got \(missHTML)")
		}
	}

	@Test("an unknown class travels without a link")
	func dispatchUnknownClassShipsNoLink() async throws {
		try await withShardServer("shard.dispatch.unknown") { _, port, fixture in
			let page = try await loadShardPage(port: port)
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			fixture.fragmentClass = "not-a-design-system-class"
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let frame = try await socket.receiveText(bounded: .seconds(5))
			let html = fragments(in: frame).first?["html"] as? String ?? ""
			#expect(html.contains("class=\"not-a-design-system-class\""), "got \(frame.prefix(200))")
			#expect(fallbackLinkCount(in: html) == 0, "an unknown class is not a miss; got \(html)")
		}
	}

	// MARK: the server — the refresh diff path

	@Test("a refresh re-render that introduces a missing class ships the fallback link once")
	func refreshMissShipsLinkOnce() async throws {
		try await withShardServer("shard.refresh.miss") { _, port, fixture in
			let page = try await loadShardPage(port: port)
			let misses = missClasses(of: page.shard)
			let firstMiss = misses[0]
			let secondMiss = misses[1]
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			// the document was rendered with `class="card"`; the state-driven
			// class moves to a class the linked shard cannot style, so the
			// diff's fragment is the miss.
			fixture.probeClass = firstMiss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-bump").value, token: page.token))
			let firstFrame = try await socket.receiveText(bounded: .seconds(5))
			let firstHTML = fragments(in: firstFrame).first?["html"] as? String ?? ""
			#expect(firstHTML.contains("class=\"\(firstMiss)\""), "got \(firstFrame.prefix(200))")
			#expect(firstHTML.contains("count: 1"))
			#expect(fallbackLinkCount(in: firstHTML) == 1, "the diff fragment carries the link; got \(firstHTML)")
			#expect(firstHTML.hasPrefix("<div id=\"\(probeRegionID)\" class=\"\(firstMiss)\">"),
				"the region root stays the fragment root; got \(firstHTML)")

			// the re-render's document links a *different* shard for the new
			// class set, but the browser never left the page load: the flag is
			// the session's and the link is not sent twice.
			fixture.probeClass = secondMiss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-bump").value, token: page.token))
			let secondFrame = try await socket.receiveText(bounded: .seconds(5))
			let secondHTML = fragments(in: secondFrame).first?["html"] as? String ?? ""
			#expect(secondHTML.contains("class=\"\(secondMiss)\""), "got \(secondFrame.prefix(200))")
			#expect(fallbackLinkCount(in: secondHTML) == 0, "only once per session; got \(secondHTML)")
		}
	}

	@Test("a clean journey — an automatic page and its normal patches — sends 0 fallbacks")
	func cleanJourneySendsZeroFallbacks() async throws {
		try await withShardServer("shard.clean-journey") { _, port, fixture in
			let page = try await loadShardPage(port: port)
			#expect(page.shard.classes.contains("card"))
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			var fallbacks = 0
			var frames = 0
			// the direct-fragment control, twice, then the refresh control three
			// times: the page's own declared class on every frame.
			fixture.fragmentClass = "card"
			for _ in 0..<2 {
				try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
				let frame = try await socket.receiveText(bounded: .seconds(5))
				let html = fragments(in: frame).first?["html"] as? String ?? ""
				#expect(html.contains("class=\"card\""), "got \(frame.prefix(200))")
				fallbacks += fallbackLinkCount(in: html)
				frames += 1
			}
			for expected in 1...3 {
				try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-bump").value, token: page.token))
				let frame = try await socket.receiveText(bounded: .seconds(5))
				let html = fragments(in: frame).first?["html"] as? String ?? ""
				#expect(html.contains("class=\"card\""), "got \(frame.prefix(200))")
				#expect(html.contains("count: \(expected)"))
				fallbacks += fallbackLinkCount(in: html)
				frames += 1
			}
			#expect(frames == 5)
			#expect(fallbacks == 0, "a clean journey must ship 0 fallback links")
		}
	}

	// MARK: the server — the full-sheet page and a new document render

	@Test("a full-sheet page is never guarded, even for a class the full sheet styles")
	func fullSheetPageIsNeverGuarded() async throws {
		try await withShardServer("shard.full-page") { _, port, fixture in
			let page = try await loadShardPage(port: port, full: true)
			let miss = try #require(DesignSystemAssets.fullSheet.classes.subtracting(["card"]).sorted().first)
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }

			fixture.fragmentClass = miss
			try await socket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: page.token))
			let frame = try await socket.receiveText(bounded: .seconds(5))
			let html = fragments(in: frame).first?["html"] as? String ?? ""
			#expect(html.contains("class=\"\(miss)\""), "got \(frame.prefix(200))")
			#expect(fallbackLinkCount(in: html) == 0, "a full-sheet page is never guarded; got \(html)")
		}
	}

	@Test("a fresh document render re-arms the guard: every page load may send its own fallback")
	func freshDocumentRenderReArmsTheGuard() async throws {
		try await withShardServer("shard.rearm") { _, port, fixture in
			let first = try await loadShardPage(port: port)
			let miss = try #require(missClasses(of: first.shard).first)
			let firstSocket = try await bindSocket(port: port, token: first.token)
			defer { firstSocket.cancel() }

			fixture.fragmentClass = miss
			try await firstSocket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: first.token))
			let firstHTML = fragments(in: try await firstSocket.receiveText(bounded: .seconds(5))).first?["html"] as? String ?? ""
			#expect(fallbackLinkCount(in: firstHTML) == 1)

			// a reload: a new document render, a new session, the shard link
			// re-emitted — the guard is armed again for the new page load.
			let second = try await loadShardPage(port: port)
			#expect(second.token != first.token)
			let secondSocket = try await bindSocket(port: port, token: second.token)
			defer { secondSocket.cancel() }
			fixture.fragmentClass = miss
			try await secondSocket.send(hostEventFrame(component: ComponentID(seed: "shard-patch").value, token: second.token))
			let secondHTML = fragments(in: try await secondSocket.receiveText(bounded: .seconds(5))).first?["html"] as? String ?? ""
			#expect(fallbackLinkCount(in: secondHTML) == 1, "the new document's first miss sends the fallback again")
		}
	}

	// MARK: the server — the push and broadcast doors

	@Test("the push door guards a sharded session once and leaves another session alone")
	func pushDoorGuardsOncePerSession() async throws {
		try await withShardServer("shard.push") { server, port, _ in
			let page = try await loadShardPage(port: port)
			let misses = missClasses(of: page.shard)
			let socket = try await bindSocket(port: port, token: page.token)
			defer { socket.cancel() }
			let session = RenderSessionID(page.token)

			let missHTML = "<div id=\"\(probeRegionID)\" class=\"\(misses[0])\">pushed</div>"
			await server.push([FragmentUpdate(id: probeRegionID, html: missHTML)], to: session)
			let firstFrame = try await socket.receiveText(bounded: .seconds(5))
			let firstHTML = fragments(in: firstFrame).first?["html"] as? String ?? ""
			#expect(fallbackLinkCount(in: firstHTML) == 1, "the push door carries the link on the miss; got \(firstHTML)")

			let secondHTML = "<div id=\"\(probeRegionID)\" class=\"\(misses[1])\">pushed again</div>"
			await server.push([FragmentUpdate(id: probeRegionID, html: secondHTML)], to: session)
			let secondFrame = try await socket.receiveText(bounded: .seconds(5))
			let guarded = fragments(in: secondFrame).first?["html"] as? String ?? ""
			#expect(fallbackLinkCount(in: guarded) == 0, "once per session; got \(guarded)")
		}
	}

	@Test("a broadcast guards each session by its own linked sheet")
	func broadcastGuardsPerSession() async throws {
		try await withShardServer("shard.broadcast") { server, port, _ in
			let sharded = try await loadShardPage(port: port)
			let full = try await loadShardPage(port: port, full: true)
			let miss = try #require(missClasses(of: sharded.shard).first)
			let shardedSocket = try await bindSocket(port: port, token: sharded.token)
			defer { shardedSocket.cancel() }
			let fullSocket = try await bindSocket(port: port, token: full.token)
			defer { fullSocket.cancel() }

			let html = "<div id=\"\(probeRegionID)\" class=\"\(miss)\">broadcast</div>"
			await server.broadcast([FragmentUpdate(id: probeRegionID, html: html)])

			let shardedFrame = try await shardedSocket.receiveText(bounded: .seconds(5))
			let shardedHTML = fragments(in: shardedFrame).first?["html"] as? String ?? ""
			#expect(shardedHTML.contains("class=\"\(miss)\""), "got \(shardedFrame.prefix(200))")
			#expect(fallbackLinkCount(in: shardedHTML) == 1, "the sharded session gets the link; got \(shardedHTML)")

			let fullFrame = try await fullSocket.receiveText(bounded: .seconds(5))
			let fullHTML = fragments(in: fullFrame).first?["html"] as? String ?? ""
			#expect(fullHTML == html, "the full-sheet session gets the frame byte-identical; got \(fullHTML)")
			#expect(fallbackLinkCount(in: fullHTML) == 0)
		}
	}

	@Test("a broadcast groups identical shards and ships the fallback once per session across a concurrent miss race")
	func broadcastGroupsIdenticalShardsAndSendsOncePerMiss() async throws {
		try await withShardServer("shard.broadcast-race") { server, port, _ in
			let sessionCount = 64
			let racers = 4
			// 64 render sessions, each its own `.automatic` document, all
			// linked to the same pruned shard — one broadcast group.
			var pages: [LoadedPage] = []
			pages.reserveCapacity(sessionCount)
			for _ in 0..<sessionCount {
				pages.append(try await loadShardPage(port: port))
			}
			let shard = pages[0].shard
			#expect(
				pages.allSatisfy { $0.shard.tag == shard.tag },
				"every page linked the same pruned shard")
			let miss = try #require(missClasses(of: shard).first)
			var sockets: [HostSocket] = []
			sockets.reserveCapacity(sessionCount)
			for page in pages {
				sockets.append(try await bindSocket(port: port, token: page.token))
			}
			defer { for socket in sockets { socket.cancel() } }

			// the concurrent miss race: four broadcasts of the same failing
			// frame, all racing to claim each session's once-only flag.
			let html = "<div id=\"\(probeRegionID)\" class=\"\(miss)\">broadcast race</div>"
			await withTaskGroup(of: Void.self) { group in
				for _ in 0..<racers {
					group.addTask {
						await server.broadcast([FragmentUpdate(id: probeRegionID, html: html)])
					}
				}
			}

			var framesChecked = 0
			var linksShipped = 0
			for (index, socket) in sockets.enumerated() {
				var links = 0
				for _ in 0..<racers {
					let frame = try await socket.receiveText(bounded: .seconds(10))
					let shipped = fragments(in: frame)
					#expect(shipped.count == 1, "socket \(index): got \(frame.prefix(200))")
					let frameHTML = shipped.first?["html"] as? String ?? ""
					#expect(
						frameHTML.contains("class=\"\(miss)\""),
						"socket \(index): the miss class survives every broadcast; got \(frameHTML)")
					links += fallbackLinkCount(in: frameHTML)
					framesChecked += 1
				}
				#expect(
					links == 1,
					"session \(index) must receive the fallback link exactly once across \(racers) racing broadcasts; got \(links)")
				linksShipped += links
			}
			#expect(framesChecked == sessionCount * racers)
			#expect(linksShipped == sessionCount, "one link per session, 64 sessions")
		}
	}
}

/// the package root, from this file's location — the test runner's working
/// directory is not the package root.
private func packageRoot() -> URL {
	URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()   // ShardGuardTests.swift
		.deletingLastPathComponent()   // WebUIServerTests
		.deletingLastPathComponent()   // Tests
}

/// every `Sources/WebUIServer/WebUIServer*.swift` file, concatenated in name
/// order: the server source is split across sibling files, so a source pin
/// reads them all rather than one that a declaration may have moved out of.
private func serverSource() throws -> String {
	let directory = packageRoot().appendingPathComponent("Sources/WebUIServer")
	let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
		.filter { $0.hasPrefix("WebUIServer") && $0.hasSuffix(".swift") }
		.sorted()
	var source = ""
	for name in names {
		source += try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
		source += "\n"
	}
	return source
}

/// the source of a `function name(…) { … }` declaration in `source`, braces
/// balanced with quoted strings respected (the served kernel is minified).
private func functionBody(named name: String, in source: String) throws -> String {
	struct Missing: Error, CustomStringConvertible {
		let what: String
		var description: String { "the source is missing \(what)" }
	}
	guard let declaration = source.range(of: "function \(name)(") else {
		throw Missing(what: "`function \(name)`")
	}
	guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
		throw Missing(what: "the body of `\(name)`")
	}
	var depth = 0
	var quote: Character?
	var index = open
	while index < source.endIndex {
		let character = source[index]
		if let active = quote {
			if character == "\\" {
				index = source.index(after: index)
				if index < source.endIndex { index = source.index(after: index) }
				continue
			}
			if character == active { quote = nil }
		} else if character == "\"" || character == "'" || character == "`" {
			quote = character
		} else if character == "{" {
			depth += 1
		} else if character == "}" {
			depth -= 1
			if depth == 0 { return String(source[source.index(after: declaration.upperBound)...index]) }
		}
		index = source.index(after: index)
	}
	throw Missing(what: "the closing brace of `\(name)`")
}

private func functionBodyContains(named name: String, _ needle: String, in source: String) -> Bool {
	((try? functionBody(named: name, in: source)) ?? "").contains(needle)
}

#endif
