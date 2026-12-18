import Testing
import WebUI
@testable import WebUIServer

// C3 §2.1/§2.2/§6: the default region policy is elementID identity, coarse
// coverage, nearest-tracked-ancestor escalation, nothing excluded, no
// transition override. these tests pin that exact value and the behavior it
// implies, plus the page-region helpers moved to WebUIServer+Regions.swift.

/// the minted `i-<8 base36>` spelling a seed renders.
private func minted(_ seed: String) -> String { ComponentID(seed: seed).value }

@Suite("region policy — default contract")
struct RegionPolicyDefaultTests {
	@Test("RegionPolicy.default is elementID / coarse / nearestTrackedAncestor with nothing excluded")
	func defaultIsExactC3Value() {
		let expected = RegionPolicy(
			identity: .elementID,
			coverage: .coarse,
			escalation: .nearestTrackedAncestor,
			excluded: [],
			transition: nil)
		#expect(RegionPolicy.default == expected)
		#expect(RegionPolicy.default.identity == .elementID)
		#expect(RegionPolicy.default.coverage == .coarse)
		#expect(RegionPolicy.default.escalation == .nearestTrackedAncestor)
		#expect(RegionPolicy.default.excluded.isEmpty)
		#expect(RegionPolicy.default.transition == nil)
	}

	@Test("both region policy inits default every field to .default's")
	func initDefaultsFollowDefault() {
		#expect(RegionPolicy() == RegionPolicy.default)
		#expect(RegionPolicy(excluding: []) == RegionPolicy.default)
		let token = IDToken(seed: "live-text")
		let excluding = RegionPolicy(excluding: [token])
		#expect(excluding.identity == .elementID)
		#expect(excluding.coverage == .coarse)
		#expect(excluding.escalation == .nearestTrackedAncestor)
		#expect(excluding.excluded == [RegionID(token)])
		#expect(excluding.transition == nil)
	}

	@Test("excluding(targets:) stores each target's token as the RegionID the scan derives")
	func excludingTargetsStoresTokens() {
		let live = MintedDOMTarget("live-text")
		let thinking = MintedDOMTarget("live-thinking")
		let policy = RegionPolicy.default.excluding(live, thinking)
		#expect(policy.excluded == [RegionID(live), RegionID(thinking)])
		#expect(policy.identity == .elementID)
		#expect(policy.coverage == .coarse)
		#expect(policy.escalation == .nearestTrackedAncestor)
		#expect(policy.transition == nil)
	}

	// MARK: elementID identity

	@Test(".elementID accepts only token-spelling ids; a readable id is not a region")
	func elementIDAcceptsOnlyTokenSpellings() {
		let token = minted("panel")
		let html = #"<div id="main"><span id="\#(token)">x</span></div>"#
		let snapshot = RenderSnapshot.derived(fromMarkup: html, policy: .default)
		#expect(snapshot.spans.map(\.id.rawValue) == [token])
		#expect(!snapshot.spans.contains { $0.id.rawValue == "main" })
		#expect(RegionID(domID: "main") == nil)
		#expect(RenderSnapshot.derived(fromMarkup: #"<div id="main">x</div>"#).spans.isEmpty)
	}

	@Test("an element without an id is not a region under .default")
	func elementWithoutIDIsNotARegion() {
		let html = #"<button data-component-id="\#(minted("skill-delete"))">x</button>"#
		let snapshot = RenderSnapshot.derived(fromMarkup: html)
		#expect(snapshot.spans.isEmpty)
	}

	// MARK: exclusion

	@Test("an excluded root skips its entire subtree in coarse mode")
	func exclusionSkipsWholeSubtreeInCoarseMode() {
		let app = minted("app")
		func page(_ text: String) -> String {
			#"<div id="\#(app)"><span id="\#(minted("live"))">\#(text)</span><span id="\#(minted("static"))">ok</span></div>"#
		}
		let policy = RegionPolicy(identity: .elementID, coverage: .coarse, excluded: [RegionID(seed: "app")])
		let before = RenderSnapshot.derived(fromMarkup: page("a"), policy: policy)
		let after = RenderSnapshot.derived(fromMarkup: page("b"), policy: policy)
		#expect(before.own[RegionID(seed: "app")] == nil, "an excluded root keeps no own hash")
		let patch = RenderDiffer(previous: before.baseline, policy: policy).patch(after)
		#expect(!patch.isFullPage)
		#expect(patch.changed.isEmpty, "nothing inside an excluded root ships")
		#expect(patch.isEmpty)
	}

	@Test("a data-webui-diff exclusion marker excludes the region it sits on")
	func diffExclusionMarkerExcludesRegion() {
		let live = MintedDOMTarget("live-marker")
		func page(_ text: String) -> String {
			#"<div id="\#(live.idToken)" data-webui-diff="exclude">\#(text)</div><span id="\#(minted("static"))">ok</span>"#
		}
		let before = RenderSnapshot.derived(fromMarkup: page("a"))
		let after = RenderSnapshot.derived(fromMarkup: page("b"))
		#expect(before.excluded.contains(RegionID(live)))
		#expect(after.excluded.contains(RegionID(live)))
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(!patch.isFullPage)
		#expect(patch.isEmpty, "an excluded region's bytes cannot force a page")
	}

	// MARK: escalation

	@Test("an appeared region in coarse mode ships its nearest tracked ancestor, never itself")
	func appearedRegionEscalatesInCoarseMode() {
		let panel = minted("panel")
		let row = minted("row")
		func page(_ extra: String) -> String {
			#"<div id="\#(panel)">\#(extra)</div>"#
		}
		let before = RenderSnapshot.derived(fromMarkup: page(""))
		let after = RenderSnapshot.derived(fromMarkup: page(#"<span id="\#(row)">x</span>"#))
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(!patch.isFullPage)
		#expect(patch.changed.map(\.id) == [panel])
		#expect(!patch.changed.contains { $0.id == row })
		#expect(patch.removed.isEmpty)
	}

	@Test("a vanished region escalates to its nearest ancestor tracked in both renders")
	func vanishedRegionEscalatesToTrackedAncestor() {
		let panel = minted("panel")
		let row = minted("row")
		func page(withRow: Bool) -> String {
			#"<div id="\#(panel)">\#(withRow ? #"<span id="\#(row)">x</span>"# : "")</div>"#
		}
		let before = RenderSnapshot.derived(fromMarkup: page(withRow: true))
		let after = RenderSnapshot.derived(fromMarkup: page(withRow: false))
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(!patch.isFullPage)
		#expect(patch.changed.map(\.id) == [panel])
		#expect(patch.changed.first?.html == #"<div id="\#(panel)"></div>"#)
		#expect(patch.removed.map(\.rawValue) == [row])
	}

	@Test("a vanished region with no tracked ancestor is a full page under .nearestTrackedAncestor")
	func vanishedWithoutTrackedAncestorIsFullPage() {
		let row = minted("row")
		let before = RenderSnapshot.derived(fromMarkup: #"<div><span id="\#(row)">x</span></div>"#)
		let after = RenderSnapshot.derived(fromMarkup: "<div></div>")
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(patch.isFullPage)
		#expect(patch.changed.isEmpty)
		#expect(patch.removed.map(\.rawValue) == [row])
	}

	@Test(".fullPage escalation answers an appeared and a vanished region with a full page")
	func fullPageEscalation() {
		let panel = minted("panel")
		let row = minted("row")
		func page(withRow: Bool) -> String {
			#"<div id="\#(panel)">\#(withRow ? #"<span id="\#(row)">x</span>"# : "")</div>"#
		}
		let policy = RegionPolicy(escalation: .fullPage)
		let before = RenderSnapshot.derived(fromMarkup: page(withRow: true), policy: policy)
		let after = RenderSnapshot.derived(fromMarkup: page(withRow: false), policy: policy)
		let patch = RenderDiffer(previous: before.baseline, policy: policy).patch(after)
		#expect(patch.isFullPage)
		#expect(patch.changed.isEmpty)
		#expect(patch.removed.map(\.rawValue) == [row])
	}

	@Test("a moved residue is a full page under the default coarse policy")
	func residueMoveIsFullPage() {
		let panel = minted("panel")
		let before = RenderSnapshot.derived(fromMarkup: #"<p>a</p><div id="\#(panel)">x</div>"#)
		let after = RenderSnapshot.derived(fromMarkup: #"<p>b</p><div id="\#(panel)">x</div>"#)
		let patch = RenderDiffer(previous: before.baseline).patch(after)
		#expect(patch.isFullPage)
		#expect(patch.changed.isEmpty)
	}
}

@Suite("webui server — page region helpers")
struct PageRegionHelperTests {
	@Test("pageRegionElement accepts only the typed token spelling")
	func pageRegionElementIsTypedOnly() {
		let typed = #"<div id="\#(WebUIServer.pageRegion.idToken)">x</div>"#
		#expect(WebUIServer.pageRegionElement(in: typed) == WebUIServer.pageRegion.idToken)
		#expect(WebUIServer.pageRegionElement(in: #"<div id="webui-page">x</div>"#) == nil)
		#expect(WebUIServer.pageRegionElement(in: "<div>x</div>") == nil)
	}

	@Test("pageRegionFragment drops the head and leaves headless or unclosed input unchanged")
	func pageRegionFragmentDropsHead() {
		let html = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body><div>x</div></body></html>"
		let fragment = WebUIServer.pageRegionFragment(html)
		#expect(!fragment.contains("<head"))
		#expect(!fragment.contains("</head>"))
		#expect(fragment.contains("<body><div>x</div></body>"))
		#expect(WebUIServer.pageRegionFragment("<div>x</div>") == "<div>x</div>")
		#expect(WebUIServer.pageRegionFragment("<html><head><meta>") == "<html><head><meta>")
	}

	@Test("excludedFromDiff emits the data-webui-diff attribute")
	func excludedFromDiffEmitsAttribute() {
		let html = Div { Text("x") }.excludedFromDiff().markup.html
		#expect(html.contains("data-webui-diff=\"exclude\""))
		#expect(DiffExclusion.attributeName == "data-webui-diff")
		#expect(DiffExclusion.attributeValue == "exclude")
	}
}
