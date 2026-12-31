import Foundation
import Synchronization
import Testing
import WebUI
import WebUIWire
import WebUIDesignSystem
@testable import WebUIWire

// MARK: - the smoke page's glove showcase
//
// `SmokePage` lives in the `WebUISmokeTest` executable target, so this suite
// cannot import it. it therefore proves the showcase two ways: it reads the
// page's source for the facts a compile cannot state here (which public doors
// the page mounts, and that every `SmokeStyle` member is a closed literal the
// `@StyleScope` macro folds), and it renders the same public doors in-process —
// the shell, the calendar nav, the tappable stat card, the styled `.control`
// and the header-bearing drop zone — to assert the bytes, the wiring and the
// dispatch the served page carries.

// MARK: - package root

/// the package root, found by walking up from this file until `Package.swift` sits beside it.
private func glovePackageRoot() -> URL? {
	var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
	for _ in 0..<8 {
		if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
			return url
		}
		url = url.deletingLastPathComponent()
	}
	return nil
}

/// one package-root-relative source file's text; an unreadable path fails the test.
private func gloveSource(_ relativePath: String) throws -> String {
	let root = try #require(glovePackageRoot(), "the package root was not found above \(#filePath)")
	return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
}

/// every `data-component-id` value in `html`, in document order.
private func componentIDs(in html: String) -> [String] {
	let marker = "data-component-id=\""
	var ids: [String] = []
	var search = html.startIndex..<html.endIndex
	while let range = html.range(of: marker, range: search) {
		let rest = html[range.upperBound...]
		guard let close = rest.firstIndex(of: "\"") else { break }
		ids.append(String(rest[..<close]))
		search = close..<html.endIndex
	}
	return ids
}

// MARK: - the page's own folded scope, member for member

/// the smoke page's `SmokeStyle` shapes that carry branches, folded by the same
/// `@StyleScope` macro the page's scope uses. every literal here is the one the
/// page spells, so the folded bytes asserted below are the page's folded bytes.
@StyleScope
enum SmokePageGloveSheet {
	/// the page frame.
	static let page = Style([
		.maxWidth(.rem(56)),
		.raw(.margin, "0 auto"),
		.raw(.padding, "var(--space-8) var(--space-6) var(--space-10)")
	])

	/// the page frame's `@media` override.
	static let pageNarrow = Style(
		[],
		branches: [.scoped(.media("(max-width: 720px)"), declarations: [.raw(.padding, "var(--space-6) var(--space-4) var(--space-8)")])]
	)

	/// the glove control's `:hover`, `:focus-visible` and `@media` branches.
	static let gloveControl = Style(
		[
			.display(.inlineFlex),
			.raw(.custom("cursor"), "pointer"),
			.raw(.custom("user-select"), "none")
		],
		branches: [
			.scoped(.state(.hover), declarations: [.raw(.custom("text-decoration"), "underline")]),
			.scoped(.state(.focusVisible), declarations: [.raw(.custom("outline"), "2px solid var(--color-primary)")]),
			.scoped(.media("(max-width: 720px)"), declarations: [.raw(.custom("font-size"), "0.9em")])
		]
	)
}

// MARK: - the glove showcase, as the page composes it

/// one rendered copy of the glove showcase: the shell carrying a sidebar slot,
/// the wired calendar nav, the tappable stat card, the styled `.control` reset
/// and the header-bearing drop zone — the page's own calls with plain ids.
private func gloveShowcaseHTML() -> String {
	WebUIAppShell(
		"Glove showcase",
		sidebar: {
			Text("The shell's sidebar slot.")
		},
		content: {
			VStack(alignment: .leading, spacing: 3) {
				WebUICalendar(
					month: "December 2026",
					days: [WebUICalendar.Day(27, today: true)],
					onNavigate: { _ in .refresh }
				)
				WebUIStatCard("Glove taps", value: "0", delta: "+1 per tap", id: "glove-stat-tap") { _ in .refresh }
				Div {
					Text("Reset tap count")
				}
				.styled(SmokePageGloveSheet.gloveControl)
				.control(id: "glove-reset") { _ in .refresh }
				WebUIDropZone(
					"Drop a file here",
					destination: .attachments,
					route: "/upload",
					id: "glove-upload",
					headers: ["X-WebUI-Showcase": "glove", "X-WebUI-Tier": "smoke"],
					onComplete: { _ in .refresh }
				)
			}
		}
	).markup.html
}

@Suite("smoke page glove showcase")
struct SmokePageGloveTests {

	// MARK: the page mounts the four doors

	@Test("the smoke page mounts the shell, calendar, stat card and drop zone")
	func pageMountsTheGloveDoors() throws {
		let source = try gloveSource("Sources/WebUISmokeTest/SmokePage.swift")
		#expect(source.contains("WebUIAppShell("), "the page must mount the shell")
		#expect(source.contains("sidebar: {"), "the shell must carry its sidebar slot")
		#expect(source.contains("WebUICalendar("), "the page must mount the calendar")
		#expect(source.contains("onNavigate:"), "the calendar nav must be wired")
		#expect(source.contains("WebUIStatCard("), "the page must mount a stat card")
		#expect(source.contains("onTap:"), "the stat card must be tappable")
		#expect(source.contains("WebUIDropZone("), "the page must mount a drop zone")
		#expect(
			source.contains("headers: [\"X-WebUI-Showcase\": \"glove\", \"X-WebUI-Tier\": \"smoke\"]"),
			"the drop zone must carry its custom header bag"
		)
		// the `.styled(...).control(id:)` door: a page style composed directly
		// with the arena-native control fold.
		#expect(source.contains(".styled(SmokeStyle.gloveControl)"))
		#expect(source.contains(".control(id: SmokeRegion.gloveReset.idToken)"))
	}

	@Test("the smoke page's regions and hooks name the showcase")
	func pageNamesTheGloveRegions() throws {
		let source = try gloveSource("Sources/WebUISmokeTest/SmokePage.swift")
		for region in ["gloveCalendar", "gloveStatCard", "gloveStatTap", "gloveReset", "gloveDropZone", "gloveUpload"] {
			#expect(source.contains("case \(region)"), "the page must declare region \(region)")
		}
		for hook in ["glove-calendar", "glove-stat-card", "glove-reset", "glove-drop-zone"] {
			#expect(source.contains("= \"\(hook)\""), "the page must declare hook \(hook)")
		}
	}

	// MARK: the folded sheet

	@Test("every SmokeStyle member is a closed literal the macro folds")
	func smokeStyleMembersAreClosedLiterals() throws {
		let source = try gloveSource("Sources/WebUISmokeTest/SmokePage.swift")
		let start = try #require(source.range(of: "@StyleScope\nenum SmokeStyle {"))
		let end = try #require(source.range(of: "// MARK: - Capability islands", range: start.upperBound..<source.endIndex))
		let scope = String(source[start.lowerBound..<end.lowerBound])

		#expect(!scope.contains("decls("), "a helper-composed declaration list blocks the compile-time fold")
		let members = scope.components(separatedBy: "static let ").dropFirst()
		#expect(members.count == 16, "SmokeStyle declares \(members.count) members, expected 16")
		for member in members {
			let name = String(member.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
			let initializer = member.drop { $0 != "=" }.dropFirst()
			let head = initializer.drop { $0.isWhitespace }
			#expect(head.hasPrefix("Style("), "\(name) is not a Style literal")
			let afterStyle = head.dropFirst("Style(".count).drop { $0.isWhitespace }
			#expect(afterStyle.hasPrefix("["), "\(name) does not open with a closed declaration list")
		}
		// the branch shapes the fold mirrors.
		#expect(scope.contains(".scoped(.state(.hover)"))
		#expect(scope.contains(".scoped(.state(.focusVisible)"))
		#expect(scope.contains(".scoped(.media(\"(max-width: 720px)\")"))
	}

	@Test("the folded scope ships the @media, hover and focus-visible branches and matches the runtime compiler")
	func foldedScopeMatchesRuntimeCompiler() {
		var folded: [UInt8] = []
		SmokePageGloveSheet.writeStyles(into: &folded)
		let sheet = String(decoding: folded, as: UTF8.self)

		#expect(sheet.contains("@media (max-width: 720px){"), "the @media branch is missing from the folded sheet: \(sheet)")
		#expect(sheet.contains("padding:var(--space-6) var(--space-4) var(--space-8);"))
		#expect(sheet.contains(":hover{text-decoration:underline;}"), "got: \(sheet)")
		#expect(sheet.contains(":focus-visible{outline:2px solid var(--color-primary);}"), "got: \(sheet)")
		#expect(sheet.contains("@media (max-width: 720px){.\(SmokePageGloveSheet.gloveControl.token.cssClass){font-size:0.9em;}}"), "got: \(sheet)")

		var runtime: [UInt8] = []
		_ = StyleCompiler.write(SmokePageGloveSheet.allStyles, into: &runtime)
		#expect(
			sheet == String(decoding: runtime, as: UTF8.self),
			"the compile-time fold and the runtime compiler disagree on the page's sheet bytes"
		)
	}

	// MARK: the rendered doors

	@Test("the sidebar shell renders its rail beside the main landmark")
	func sidebarShellBytes() {
		let html = WebUIAppShell(
			"Glove showcase",
			sidebar: { Text("The shell's sidebar slot.") },
			content: { Text("Showcase body") }
		).markup.html
		#expect(html.contains(SheetClass.appShellSidebar.css), "the shell root must carry the sidebar modifier: \(html)")
		#expect(html.contains(SheetClass.appShellBody.css), "the sidebar grid must wrap the body: \(html)")
		#expect(html.contains("<aside class=\"\(SheetClass.appShellSidebar2.css)\" aria-label=\"Sidebar\">"), "got: \(html)")
		#expect(html.contains("The shell&#39;s sidebar slot."), "got: \(html)")
		#expect(html.contains(SheetClass.appShellMain.css))
		#expect(html.contains("id=\"main\""))
	}

	@Test("the calendar's header nav is wired and each button dispatches its CalendarNav")
	func calendarNavIsLive() async throws {
		let router = EventRouter()
		let session = RenderSessionID("glove-calendar")
		let context = RenderContext(router: router, session: session)
		let seen = Mutex<[String]>([])
		let html = RenderContext.$current.withValue(context) {
			WebUICalendar(
				month: "December 2026",
				days: [WebUICalendar.Day(27, today: true)],
				onNavigate: { nav in
					seen.withLock { $0.append(nav.rawValue) }
					return .refresh
				}
			).markup.html
		}
		let ids = componentIDs(in: html)
		#expect(ids.count == 3, "one routed button per header nav slot, got \(ids) in \(html)")
		#expect(html.contains(SheetClass.calendarNav.css))
		#expect(html.contains(SheetClass.calendarToday.css))
		#expect(html.contains("aria-label=\"Previous\""), "got: \(html)")
		#expect(html.contains("aria-label=\"Next\""), "got: \(html)")
		for id in ids {
			let component = try #require(ComponentID(domID: id), "the emitted component id did not parse: \(id)")
			let outcome = await router.dispatch(EventData(component: component, event: .click), in: session)
			if case .refresh = outcome {
				// the nav handler ran
			} else {
				Issue.record("calendar nav button \(id) answered \(outcome), expected .refresh")
			}
		}
		#expect(
			seen.withLock { $0 }.sorted() == WebUICalendar.CalendarNav.allCases.map(\.rawValue).sorted(),
			"each CalendarNav case must reach onNavigate exactly once"
		)
	}

	@Test("the tappable stat card routes its click under its own id")
	func statCardOnTap() async throws {
		let router = EventRouter()
		let session = RenderSessionID("glove-stat")
		let context = RenderContext(router: router, session: session)
		let taps = Mutex(0)
		let html = RenderContext.$current.withValue(context) {
			WebUIStatCard("Glove taps", value: "0", delta: "+1 per tap", id: "glove-stat-tap", onTap: { _ in
				taps.withLock { $0 += 1 }
				return .refresh
			}).markup.html
		}
		let ids = componentIDs(in: html)
		#expect(ids == [ComponentID(seed: "glove-stat-tap").value], "got: \(html)")
		#expect(html.hasPrefix("<button type=\"button\""), "the tappable card must be a button: \(html)")
		#expect(html.contains("data-event=\"click\""))
		#expect(html.contains(SheetClass.statCard.css))
		let component = try #require(ComponentID(domID: ids[0]))
		_ = await router.dispatch(EventData(component: component, event: .click), in: session)
		#expect(taps.withLock { $0 } == 1, "the tap handler did not run")
	}

	@Test("the drop zone forwards its headers as data-upload-headers and routes upload-complete")
	func dropZoneHeadersAndRouting() async throws {
		let router = EventRouter()
		let session = RenderSessionID("glove-drop")
		let context = RenderContext(router: router, session: session)
		let completes = Mutex(0)
		let html = RenderContext.$current.withValue(context) {
			WebUIDropZone(
				"Drop a file here",
				hint: "The custom headers ride the upload request.",
				destination: .attachments,
				route: "/upload",
				id: "glove-upload",
				headers: ["X-WebUI-Showcase": "glove", "X-WebUI-Tier": "smoke"],
				onComplete: { _ in
					completes.withLock { $0 += 1 }
					return .refresh
				}
			).markup.html
		}
		#expect(
			html.contains("data-upload-to=\"/upload\" data-upload-headers=\"{&quot;X-WebUI-Showcase&quot;:&quot;glove&quot;,&quot;X-WebUI-Tier&quot;:&quot;smoke&quot;}\""),
			"got: \(html)"
		)
		#expect(html.contains("type=\"file\" hidden"))
		let ids = componentIDs(in: html)
		#expect(ids == [ComponentID(seed: "glove-upload").value], "got: \(html)")
		#expect(html.contains("data-event=\"upload-complete\""))
		let component = try #require(ComponentID(domID: ids[0]))
		_ = await router.dispatch(EventData(component: component, event: .custom("upload-complete")), in: session)
		#expect(completes.withLock { $0 } == 1, "the upload-complete handler did not run")
	}

	@Test("a styled control folds onto the arena and harvests its rule")
	func styledControlHarvests() async throws {
		let router = EventRouter()
		let session = RenderSessionID("glove-control")
		let context = RenderContext(router: router, session: session)
		let style = SmokePageGloveSheet.gloveControl
		let node = Div { Text("Reset tap count") }
			.styled(style)
			.control(id: "glove-reset") { _ in .refresh }
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		RenderContext.$current.withValue(context) {
			node.render(into: &buffer, harvesting: &manifest)
		}
		let html = String(decoding: buffer.bytes, as: UTF8.self)
		let controlID = ComponentID(seed: "glove-reset").value
		#expect(
			html == "<div class=\"\(style.token.cssClass)\" data-component-id=\"\(controlID)\" data-event=\"click\">Reset tap count</div>",
			"got: \(html)"
		)
		let harvested = try #require(manifest)
		#expect(harvested.styles.contains { $0.token == style.token }, "the control's rule was not harvested")
		#expect(harvested.compiledStyles.css.contains(".\(style.token.cssClass)"), "the rule is missing from compiled styles")
		#expect(harvested.compiledStyles.css.contains(":hover{text-decoration:underline;}"))
		#expect(harvested.compiledStyles.css.contains(":focus-visible{"))
		#expect(router.handlerCount(in: session) == 1, "the control did not register its handler")
	}

	// MARK: the interactive-component pin

	@Test("the glove showcase adds six routed components and the smoke gate pins forty-five")
	func gloveShowcaseCountMatchesGate() async throws {
		let router = EventRouter()
		let session = RenderSessionID("glove-count")
		let context = RenderContext(router: router, session: session)
		let html = RenderContext.$current.withValue(context) {
			gloveShowcaseHTML()
		}
		let ids = componentIDs(in: html)
		#expect(ids.count == 6, "3 calendar nav + 1 stat card + 1 reset control + 1 drop zone, got \(ids)")

		let gate = try gloveSource("Plugins/WebUIGatePlugin/WebUIGatePlugin.swift")
		#expect(gate.contains("if interactiveCount == 45 {"), "the smoke gate must pin the post-chart-island count")
		#expect(gate.contains("expected 45 data-component-id attributes"))
		#expect(gate.contains("served page exposes 45 interactive components"))
		#expect(!gate.contains("interactiveCount == 50"), "the gate still pins the pre-chart-island count")
		#expect(!gate.contains("interactiveCount == 16"), "the gate still pins the pre-showcase count")
		#expect(!gate.contains("exposes 22 interactive"), "the gate message still reports the pre-calendar count")
	}

	// MARK: the chart island default and the SVG click witness

	@Test("the smoke page mounts the chart as a default island and keeps an inline svg click witness")
	func smokePageChartIslandAndSVGControl() throws {
		let source = try gloveSource("Sources/WebUISmokeTest/SmokePage.swift")
		#expect(!source.contains("onSelect" + "Mark"), "the retired server-routed mark handler must be gone")
		#expect(!source.contains("chartSelected"), "the server-owned chart selection state must be gone")
		#expect(source.contains("chartMarkHook(SmokeHook.smokeChartMark)"), "the smoke chart must still hook its marks")
		#expect(source.contains(".control(id: SmokeRegion.smokeSVGControl.idToken)"), "the inline svg control must route its click over the websocket")
		#expect(source.contains("case smokeSVGControl = \"smoke-svg-control\""), "the gate addresses the svg control by its data-testid")
	}
}
