import Foundation
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUIWire

// MARK: - the page's identity vocabulary

/// every dom region the behaviour fixture renders, one declaration per
/// element the page writes, its own patches replace, a behavior attribute
/// names, or a probe addresses.
///
/// a case owns both spellings of its element: `idToken` is the minted
/// `i-<8 base36>` id the element ships, and `testID` is the readable hook it
/// carries as `data-testid` beside that id. so a handler, a behavior target
/// and `designer/behaviour-probe.mjs` cannot name different elements, and no
/// selector depends on a spelling the page mints.
///
/// the raw value is the hook — the readable name each element shipped before
/// the ids were minted — never the id itself. the cases are grouped by the
/// builder that renders them, in page order.
@IDScope
enum BehaviourRegion: String, TestHook {
	// MARK: behaviourFeedHTML
	case feed = "feed"
	case feedMore = "feed-more"
	case focusRegion = "focus-region"
	case panelSearch = "panel-search"
	case feedLink = "feed-link"
	case feedTail = "feed-tail"
	// MARK: behaviourLayerAHTML
	case layers = "layers"
	case layerA = "layer-a"
	case openB = "open-b"
	case closeA = "close-a"
	// MARK: behaviourLayerBHTML
	case layerB = "layer-b"
	case closeB = "close-b"
	// MARK: behaviourPopoversHTML
	case fxPopSlot = "fx-pop-slot"
	case fxPopAWrap = "fx-pop-a-wrap"
	case fxPopTriggerA = "fx-pop-trigger-a"
	case fxPopClicksA = "fx-pop-clicks-a"
	case fxPopPanelA = "fx-pop-panel-a"
	case fxPopBWrap = "fx-pop-b-wrap"
	case fxPopTriggerB = "fx-pop-trigger-b"
	case fxPopClicksB = "fx-pop-clicks-b"
	case fxPopPanelB = "fx-pop-panel-b"
	case fxPopClose = "fx-pop-close"
	// MARK: behaviourDialogRegionHTML
	case fxDialog = "fx-dialog"
	case fxDialogField = "fx-dialog-field"
	case fxDialogClose = "fx-dialog-close"
	case fxDialogOpen = "fx-dialog-open"
	case fxDialogRegion = "fx-dialog-region"
	case fxDialogState = "fx-dialog-state"
	// MARK: behaviourDialog2RegionHTML
	case fxDialog2 = "fx-dialog2"
	case fxDialog2Field = "fx-dialog2-field"
	case fxDialog2Close = "fx-dialog2-close"
	case fxDialog2Open = "fx-dialog2-open"
	case fxDialog2Host = "fx-dialog2-host"
	// MARK: behaviourT26HTML
	case t26Region = "t26-region"
	case fxT26 = "fx-t26"
	case t26Out = "t26-out"
	// MARK: behaviourSeedHTML
	case fxSeedRegion = "fx-seed-region"
	case fxSeed = "fx-seed"
	case fxSeedSwitch = "fx-seed-switch"
	case fxSeedRepatch = "fx-seed-repatch"
	case fxSeedState = "fx-seed-state"
	// MARK: behaviourIntoHTML
	case fxIntoDialog = "fx-into-dialog"
	case fxIntoConfirm = "fx-into-confirm"
	case fxIntoOther = "fx-into-other"
	case fxIntoClose = "fx-into-close"
	case fxIntoSelf = "fx-into-self"
	case fxIntoSelfClose = "fx-into-self-close"
	case fxIntoFocusable = "fx-into-focusable"
	case fxIntoButton = "fx-into-button"
	case fxIntoThird = "fx-into-third"
	case fxIntoHost = "fx-into-host"
	case fxIntoOpen = "fx-into-open"
	case fxIntoSelfOpen = "fx-into-self-open"
	case fxIntoFocusableOpen = "fx-into-focusable-open"
	// MARK: behaviourRovingBucketHTML
	case fxRovingBucketHost = "fx-roving-bucket-host"
	case fxRovingRebind = "fx-roving-rebind"
	case fxRovingState = "fx-roving-state"
	case fxRovingBuckets = "fx-roving-buckets"
	case fxBucket1 = "fx-bucket-1"
	case fxBucket1Sum = "fx-bucket-1-sum"
	case rovK1 = "rov-k1"
	case rovK2 = "rov-k2"
	case fxBucket2 = "fx-bucket-2"
	case fxBucket2Sum = "fx-bucket-2-sum"
	case rovK3 = "rov-k3"
	case rovK4 = "rov-k4"
	// MARK: behaviourModalSlotHTML
	case fxModalSlot = "fx-modal-slot"
	case fxModal = "fx-modal"
	case fxModalField = "fx-modal-field"
	// MARK: behaviourModalReturnHTML
	case fxModalHost = "fx-modal-host"
	case fxModalOpen = "fx-modal-open"
	case fxModalReturn = "fx-modal-return"
	// the deliberately dead declaration: mode 2 names a target nothing renders,
	// so the pre-dialog memory is the fallback the probe measures.
	case fxModalGone = "fx-modal-gone"
	case fxModalOpenGone = "fx-modal-open-gone"
	// MARK: behaviourAppearRegionHTML
	case fxAppearSlot = "fx-appear-slot"
	case fxAppearComposer = "fx-appear-composer"
	// MARK: behaviourAppearHTML
	case fxAppearHost = "fx-appear-host"
	case fxAppearAdd = "fx-appear-add"
	case fxAppearOther = "fx-appear-other"
	// MARK: behaviourClearHTML
	case fxClearRegion = "fx-clear-region"
	case fxClearForm = "fx-clear-form"
	case fxClearInput = "fx-clear-input"
	case fxClearSend = "fx-clear-send"
	case fxClearOut = "fx-clear-out"
	// MARK: behaviourActionMenuHTML
	case fxActionReadout = "fx-action-readout"
	case fxActionCount = "fx-action-count"
	case fxActionMenu = "fx-action-menu"
	// MARK: behaviourFixtureBody
	case refresh = "refresh"
	case pageRefresh = "page-refresh"
	case fxDrawerHost = "fx-drawer-host"
	case fxDrawerOpen = "fx-drawer-open"
	case fxDrawer = "fx-drawer"
	case fxDrawerState = "fx-drawer-state"
	case fxNativeDrawer = "fx-native-drawer"
	case fxNativeDrawerOpen = "fx-native-drawer-open"
	case fxNativeDrawerState = "fx-native-drawer-state"
	case hxDialog = "hx-dialog"
	case hxDialogField = "hx-dialog-field"
	case hxMenu = "hx-menu"
	case hxSwitch = "hx-switch"
	case hxPopover = "hx-popover"
	case hxUpload = "hx-upload"
	// MARK: the ?popover=1 variant (the .popover modifier's native panel)
	case fxNativeSlot = "fx-native-slot"
	case fxNativeTrigger = "fx-native-trigger"
	// the headless pair names a drawer root the class-free region never renders:
	// the typed door spells `controls` from it all the same.
	case hxDrawer = "hx-drawer"
	case hxDrawerToggle = "hx-drawer-toggle"
	case hxDrawerScrim = "hx-drawer-scrim"
	case fxHeadless = "fx-headless"
	case fxBootComposer = "fx-boot-composer"
	case fxIntoKeep = "fx-into-keep"
	case fxIntoKeepB = "fx-into-keep-b"
	case fxIntoKeepA = "fx-into-keep-a"
	case reader = "reader"
	case spyNav = "spy-nav"
	case spyLinkA = "spy-link-a"
	case spyLinkB = "spy-link-b"
	case spyLinkC = "spy-link-c"
	case spy = "spy"
	case secA = "sec-a"
	case secB = "sec-b"
	case secC = "sec-c"
	case patch = "patch"
	case stream = "stream"
	case toTarget = "to-target"
	case scrollTarget = "scroll-target"
	case toTop = "to-top"
	case toFeed = "to-feed"
	case followOff = "follow-off"
	case draft = "draft"
	case fxSqText = "fx-sq-text"
	case pageRefreshCount = "page-refresh-count"
	case fxRefreshRegion = "fx-refresh-region"
	case refreshFocus = "refresh-focus"
	case refreshSearch = "refresh-search"
	case refreshLink = "refresh-link"
	case refreshThread = "refresh-thread"
	case refreshDraftForm = "refresh-draft-form"
	case refreshDraft = "refresh-draft"
	case refreshCount = "refresh-count"
	case openA = "open-a"
	case outside = "outside"
	case reorder = "reorder"
	case itemA = "item-a"
	case itemB = "item-b"
	case itemC = "item-c"
	case orderInput = "order-input"
	case orderOut = "order-out"
	case copyText = "copy-text"
	case copyEmpty = "copy-empty"
	case copyFail = "copy-fail"
	case copyNocb = "copy-nocb"
	case fxCopyDetails = "fx-copy-details"
	case fxCopySummary = "fx-copy-summary"
	case copyInSummary = "copy-in-summary"
	case tableRegion = "table-region"
	case tableFilter = "table-filter"
	case fxTable = "fx-table"
	case thName = "th-name"
	case thSize = "th-size"
	case rowB = "row-b"
	case rowA = "row-a"
	case rowC = "row-c"
	case skip = "skip"
	case skipTarget = "skip-target"
	case rel1 = "rel-1"
	case rel2 = "rel-2"
	case rel3 = "rel-3"
	case rel4 = "rel-4"
	case rel5 = "rel-5"
	case elapsed = "elapsed"
	case inlineForm = "inline-form"
	case inline = "inline"
	case inlineLabel = "inline-label"
	case inlineInput = "inline-input"
	case inlineSave = "inline-save"
	case inlineSaved = "inline-saved"
	case inlineEdit = "inline-edit"
	case inlineCancel = "inline-cancel"
	case inlineHost = "inline-host"
	case submitField = "submit-field"
	case roving = "roving"
	case rov1 = "rov-1"
	case rov2 = "rov-2"
	case rov3 = "rov-3"
	case fxFilter = "fx-filter"
	case fxCombo = "fx-combo"
	case fxFilterSource = "fx-filter-source"
	case fxComposer = "fx-composer"
	case fxPalette = "fx-palette"
	case fxItemHello = "fx-item-hello"
	case fxItemHelp = "fx-item-help"
	case fxItemWorld = "fx-item-world"
	case fxFilterToken = "fx-filter-token"
	case fxSlashComposer = "fx-slash-composer"
	case fxSlash = "fx-slash"
	case fxSlashHello = "fx-slash-hello"
	case fxSlashHelp = "fx-slash-help"
	case fxSlashWorld = "fx-slash-world"
	case fxSlashFormHost = "fx-slash-form-host"
	case fxSlashForm = "fx-slash-form"
	case fxSlash2Composer = "fx-slash2-composer"
	case fxSlash2 = "fx-slash2"
	case fxSlash2Hello = "fx-slash2-hello"
	case fxSlash2Help = "fx-slash2-help"
	case fxSlash2World = "fx-slash2-world"
	case fxSlash2Out = "fx-slash2-out"
	case fxActionHost = "fx-action-host"
	case submitForm = "submit-form"
	case submitInput = "submit-input"
	case submitArea = "submit-area"
	case submitPlain = "submit-plain"
	case submitMeta = "submit-meta"
	case submitExempt = "submit-exempt"
	case submitOut = "submit-out"
	case submitMetaOut = "submit-meta-out"
	case grow = "grow"
	case clamp = "clamp"
	case fxUpload = "fx-upload"
	case uploadOutA = "upload-out-a"
	case uploadOutB = "upload-out-b"
	case uploadOutC1 = "upload-out-c1"
	case uploadOutC2 = "upload-out-c2"
	case themeSystem = "theme-system"
	case themeDark = "theme-dark"
	case themeLight = "theme-light"
	case fxIsland = "fx-island"
	case islandFollow = "island-follow"
}

/// the storage keys the fixture's scroll and draft behaviors remember state
/// under: a client-side vocabulary, minted `sk-<8 base36>` so two components
/// cannot collide on one key.
enum BehaviourStoreKey: String, StorageKey {
	case thread = "thread"
	case refreshThread = "refresh-thread"
	case note = "note"
	case refreshDraft = "refresh-draft"
	case clear = "fx-clear"
}

/// the seeded draft's identity: the switch flips it, and the field's store
/// entry moves with it.
enum BehaviourDraftID: String, StorageKey {
	case a = "a"
	case b = "b"
}

// the behavior fixture page: one page that renders every attribute in
// `Documentation/BEHAVIOUR.md`'s register, plus the server handlers the
// client consequences need (a feed that grows, a form that answers with a
// fragment, and a two-panel native popover pair). `designer/behaviour-probe.mjs`
// drives it in a real browser; the page never contains hand-written `data-*`
// literals — each attribute is spliced from the typed value that owns it, folded
// through `HTMLAttributeWritable`'s byte sink (`foldedAttribute(_:)` below), which
// is the same door §22.8 allows a string renderer to use.
//
// the page is a `WebPage`, not a `SceneStatefulPage`: its route carries the
// probe's three variants as query parameters (`?bare=reader`, `?drawer=1`,
// `?boot=appear|keep`), and a scene's body never sees the request. the state is
// still one process-wide `Store`, read once per render and written only through
// its commit door, so the handlers and the `.refresh` re-render see one model.

// MARK: - state

/// the fixture's server-side state: how many times the feed has grown, and the
/// two echoes the form handlers answer with.
struct BehaviourFixtureState: Sendable {
	var feed = 0
	var saved = "(none)"
	var last = "(none)"
	var lastMeta = "(none)"
	var refreshes = 0
	var pageRefreshes = 0
	var dialogOpen = false
	var dialog2Open = false
	var drawerOpen = false
	var nativeDrawerCloses = 0
	var t26 = 0
	var draftIdentity = BehaviourDraftID.a
	var draftSeed = "server-a"
	var into = 0
	var appearOpen = false
	var clearLast = "(none)"
	var uploads: [String: String] = [:]
	var templated: [String] = []
	var streamLines: [String] = []
	var bucketCollapsed = false
	var rovingRebinds = 0
	var slashSubmits = 0
	// the server forms behaviour (WA-16): the inline-edit phases, the
	// clear-on-submit field resets and the submit-on-enter gate.
	var inline = InlineEditBehaviour(value: "untitled")
	var clearSubmission = FormSubmission(clearOnSubmit: ["text"])
	var submitClear = FormSubmission(clearOnSubmit: ["q"])
	var submitGate = SubmitGate()
	var modal = 0
	var popLatch = ""
	var popSerial = 0
	var popAClicks = 0
	var popBClicks = 0
	var actionPick = "(none)"
	var actionPicks = 0
	// the server table/filter behaviour (WA-15): the retired table.js and
	// filter.js shards' state lives on the server now, and one handler per
	// control answers a fragment patch.
	var table = TableBehaviour()
	var comboQuery = ""
	var filterPanel = FilterPanel(template: "{value} ", clearsQuery: true)
	var slashPanel = FilterPanel(prefix: "/", template: "{value} ")
	var slashPanel2 = FilterPanel(prefix: "/", template: "{value} ")
	/// one clock reading for the life of the fixture, NOT one per render.
	///
	/// the ticking labels are painted client-side from `data-reltime`, so the
	/// server's stamp only has to be stable: a per-render `now` would move six
	/// spans on every render, and a re-render (the refresh contract's whole
	/// point) would then change bytes outside every region — the residue — and
	/// escalate to a full page instead of a region patch.
	let stamp: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)

	/// what the upload route received for one drop zone, as the line the
	/// region renders: the destination header, the filename header and the
	/// counted byte total are the proof the transport travelled.
	mutating func recordUpload(zone: String, path: String, name: String, bytes: String) {
		uploads[zone] = "path=\(path) name=\(name) bytes=\(bytes)"
	}

	func upload(zone: String) -> String {
		uploads[zone] ?? "(none)"
	}

	/// appends one templated-zone result, so the region can render both
	/// sequential uploads and the probe can read two composed paths from one
	/// zone without a second page load.
	mutating func recordTemplatedUpload(path: String, name: String, bytes: String) {
		templated.append("path=\(path) name=\(name) bytes=\(bytes)")
	}

	func templatedUpload(_ index: Int) -> String {
		index < templated.count ? templated[index] : "(none)"
	}

	/// the server-armed popover: the trigger's handler counts itself, arms the
	/// latch and bumps the serial; the render that answers consumes the latch,
	/// so the panel is open for exactly one render (a one-render open state).
	mutating func armPopover(_ which: String) {
		popLatch = which
		popSerial += 1
		if which == "a" { popAClicks += 1 } else { popBClicks += 1 }
	}

	/// reads which popover the latch names and its serial, then CLEARS the
	/// latch: exactly the consumer shape where a render consumes the pending
	/// open state and the next render ships the panel closed.
	///
	/// the clear is a write, so the render path calls this through the store's
	/// commit door (see `behaviourPopoversHTML`).
	mutating func takePopover() -> (open: String, serial: Int) {
		let open = popLatch
		popLatch = ""
		return (open, popSerial)
	}

	/// how many clicks each trigger's handler has actually received. the probe
	/// reads these to tell a suppressed click (unchanged) from one the server
	/// heard (moved).
	var popClicksA: Int { popAClicks }
	var popClicksB: Int { popBClicks }

	/// the typed-action fixture: the last value a menu row resolved to, and how
	/// many rows the container has decoded.
	mutating func recordActionPick(_ action: FixtureMenuAction) {
		switch action {
			case .pick(let value):
				actionPick = value
				actionPicks += 1
		}
	}

	/// flips the draft's identity and the seed that travels with it: the switch is
	/// the changed-identity patch, its toggle back is a second one, and the
	/// re-patch control re-renders the same identity without the seed winning.
	mutating func switchDraftIdentity() {
		let next: BehaviourDraftID = draftIdentity == .a ? .b : .a
		draftIdentity = next
		draftSeed = "server-" + next.rawValue
	}

	/// the streamed-delta fixture: `#stream` appends one line and the handler
	/// answers with a **single `text` fragment** carrying the accumulated text
	/// — the patch kind the follow pass has to survive without a replacement.
	mutating func appendStreamLine() -> String {
		streamLines.append("stream line \(streamLines.count + 1) (delta)")
		return streamText
	}

	var streamText: String {
		streamLines.joined(separator: "\n")
	}
}

// MARK: - actions

/// the typed action a menu row carries: one verb, one payload slot.
/// the row emits only `data-action="fx-menu~pick~row-2"`; the engine resolves
/// it from the clicked descendant and the container's `.onAction` is the one
/// place it decodes.
enum FixtureMenuAction: DecodableAction {
	case pick(String)

	static let family = "fx-menu"

	var parts: [ActionPart] {
		switch self {
			case .pick(let value):
				return [ActionPart("pick"), ActionPart(value)]
		}
	}

	init?(parts: [ActionPart]) {
		guard parts.count == 2,
			parts[0].decoded == "pick",
			let value = parts[1].decoded
		else { return nil }
		self = .pick(value)
	}
}

// MARK: - the attribute fold

/// one behavior's attribute text, folded through the typed byte sink.
///
/// the fragments below stay raw html on purpose: each one exercises an engine
/// fixture verbatim, and `designer/behaviour-probe.mjs` reads exactly those
/// bytes, so routing the templates through `Element` would move the fixtures the
/// probe measures. the fold is therefore the attribute itself — the behavior's
/// own `Attribute` writes into an `HTMLBuffer` through `writeAttribute(into:)`,
/// so no intermediate `String` is built for the attribute (the retired
/// `serializedAttribute` spelled one) and the template splices the bytes that
/// door produced. `AttributeByteSinkTests` pins the two spellings equal, and the
/// served pages are captured before/after this slice: byte identity, not intent.
func foldedAttribute(_ behavior: some Behavior) -> String {
	var buffer = HTMLBuffer(capacity: 48)
	buffer.appendAttribute(behavior.attribute())
	return String(decoding: buffer.bytes, as: UTF8.self)
}

// MARK: - fragments

/// the feed: a scroll container that follows new content, a keyed inner
/// scroller whose id changes every render, a `<details>` whose open state is
/// user state, and a focus-return region. the whole element is replaced by the
/// `#patch` control, so every consequence above has to survive a replace.
func behaviourFeedHTML(_ state: BehaviourFixtureState) -> String {
	let n = state.feed
	var rows = ""
	for i in 0..<(6 + n * 4) {
		rows += "<li class=\"fx-item\">feed row \(i + 1) (render \(n))</li>"
	}
	var threadLines = ""
	for i in 0..<30 {
		threadLines += "<p>thread line \(i + 1)</p>"
	}
	return """
	<div id="\(BehaviourRegion.feed.idToken)" data-testid="\(BehaviourRegion.feed.testID)"\(foldedAttribute(ScrollFollow())) class="fx-feed" aria-label="feed">
	<details id="\(BehaviourRegion.feedMore.idToken)" data-testid="\(BehaviourRegion.feedMore.testID)"\(foldedAttribute(Disclosure())) class="fx-details"><summary>More about this feed</summary><p class="fx-muted">the open state is the reader's.</p></details>
	<div id="\(MintedDOMTarget("thread-\(n)").idToken)"\(foldedAttribute(ScrollKey(key: BehaviourStoreKey.thread))) class="fx-thread" aria-label="thread">\(threadLines)</div>
	<div id="\(BehaviourRegion.focusRegion.idToken)" data-testid="\(BehaviourRegion.focusRegion.testID)"\(foldedAttribute(FocusReturn(id: BehaviourRegion.panelSearch))) class="fx-focus"><a id="\(BehaviourRegion.feedLink.idToken)" data-testid="\(BehaviourRegion.feedLink.testID)" href="#\(BehaviourRegion.feedMore.idToken)">a link inside the replaced region</a><input id="\(BehaviourRegion.panelSearch.idToken)" data-testid="\(BehaviourRegion.panelSearch.testID)" type="search" aria-label="search the feed" placeholder="search"></div>
	<ul class="fx-items">\(rows)</ul>
	<pre id="\(BehaviourRegion.feedTail.idToken)" data-testid="\(BehaviourRegion.feedTail.testID)" class="fx-tail">\(htmlEscape(state.streamText))</pre>
	</div>
	"""
}

/// layer a: the first native popover panel, opened by the patch that renders it
/// (the bare `data-popover` server-open marker has the boot bridge call
/// showPopover()). the fragment keeps the `#layers` container, so a later panel
/// can be appended in front of it — two auto popovers share one group, so the
/// second one showing closes the first.
func behaviourLayerAHTML() -> String {
	"""
	<div id="\(BehaviourRegion.layers.idToken)" data-testid="\(BehaviourRegion.layers.testID)" class="fx-layers"><div id="\(BehaviourRegion.layerA.idToken)" data-testid="\(BehaviourRegion.layerA.testID)" class="fx-layer" popover data-popover><p>Layer A — a native popover panel.</p><button id="\(BehaviourRegion.openB.idToken)" data-testid="\(BehaviourRegion.openB.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-open-b").value)" data-event="click">Open layer B</button><button id="\(BehaviourRegion.closeA.idToken)" data-testid="\(BehaviourRegion.closeA.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-close-a").value)" data-event="click">Close A</button></div></div>
	"""
}

/// layer b: the second native popover panel plus layer a with its server-open
/// marker gone. the patch replaces the `#layers` region with both panels: the
/// bridge shows the marked one (`showPopover()`) and hides the one it opened
/// whose marker is now absent (`hidePopover()`).
func behaviourLayerBHTML() -> String {
	"""
	<div id="\(BehaviourRegion.layers.idToken)" data-testid="\(BehaviourRegion.layers.testID)" class="fx-layers"><div id="\(BehaviourRegion.layerB.idToken)" data-testid="\(BehaviourRegion.layerB.testID)" class="fx-layer" popover data-popover><p>Layer B — the second panel, server-open.</p><button id="\(BehaviourRegion.closeB.idToken)" data-testid="\(BehaviourRegion.closeB.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-close-b").value)" data-event="click">Close B</button></div><div id="\(BehaviourRegion.layerA.idToken)" data-testid="\(BehaviourRegion.layerA.testID)" class="fx-layer" popover><p>Layer A — its server-open marker is gone, so the bridge hides the panel it opened.</p><button id="\(BehaviourRegion.closeA.idToken)" data-testid="\(BehaviourRegion.closeA.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-close-a").value)" data-event="click">Close A</button></div></div>
	"""
}

/// the server-armed popover: ONE latch, two triggers. a trigger's click arms the
/// latch (and its own counter) and the render below consumes it, so the panel is
/// open for exactly one render — a later render ships it closed. the counters
/// live beside the panels, inside the patched slot and outside the panels, so a
/// click that should have been suppressed is visible as a counter that moved.
/// the panel is the real `Popover` component: a native popover panel carrying
/// the bare `data-popover` server-open marker while the latch names it, so the
/// boot bridge calls showPopover() after the patch and the browser owns light
/// dismiss and Escape.
///
/// `latch` is the render's one write, taken through the store's commit door by
/// the caller (`behaviourFixtureBody`): the consume is a mutation, and a pure
/// read function must not hide one.
func behaviourPopoversHTML(
	_ state: BehaviourFixtureState,
	latch: (open: String, serial: Int)
) -> String {
	func panel(_ which: String, target: BehaviourRegion) -> String {
		let open = latch.open == which
		return Popover(id: target.idToken, openSerial: open ? latch.serial : nil) {
			Paragraph(open ? "open · serial \(latch.serial)" : "closed")
		}.testHook(target).markup.html
	}
	return """
	<div id="\(BehaviourRegion.fxPopSlot.idToken)" data-testid="\(BehaviourRegion.fxPopSlot.testID)" class="fx-pop-slot"><div id="\(BehaviourRegion.fxPopAWrap.idToken)" data-testid="\(BehaviourRegion.fxPopAWrap.testID)" class="fx-pop-wrap"><button id="\(BehaviourRegion.fxPopTriggerA.idToken)" data-testid="\(BehaviourRegion.fxPopTriggerA.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-pop-a").value)" data-event="click">Open popover A</button><p id="\(BehaviourRegion.fxPopClicksA.idToken)" data-testid="\(BehaviourRegion.fxPopClicksA.testID)" class="fx-muted">a clicks: \(state.popClicksA)</p>\(panel("a", target: .fxPopPanelA))</div><div id="\(BehaviourRegion.fxPopBWrap.idToken)" data-testid="\(BehaviourRegion.fxPopBWrap.testID)" class="fx-pop-wrap"><button id="\(BehaviourRegion.fxPopTriggerB.idToken)" data-testid="\(BehaviourRegion.fxPopTriggerB.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-pop-b").value)" data-event="click">Open popover B</button><p id="\(BehaviourRegion.fxPopClicksB.idToken)" data-testid="\(BehaviourRegion.fxPopClicksB.testID)" class="fx-muted">b clicks: \(state.popClicksB)</p>\(panel("b", target: .fxPopPanelB))</div><button id="\(BehaviourRegion.fxPopClose.idToken)" data-testid="\(BehaviourRegion.fxPopClose.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-pop-close").value)" data-event="click">Close the popover</button></div>
	"""
}

/// the `.popover(isPresented:)` modifier's native panel: the wrapped button is
/// the trigger (`popovertarget="<panel-id>"`) and the panel is a
/// `<div popover data-popover class="popover">`. it lives on its own
/// `?popover=1` variant so the always-open panel never joins the main page's
/// "no popover on screen" measurements.
func behaviourNativePopoverHTML() -> String {
	Button("Toggle the native popover", id: BehaviourRegion.fxNativeTrigger.idToken, type: .button)
		.testHook(BehaviourRegion.fxNativeTrigger)
		.popover(isPresented: .constant(true)) {
			Paragraph("native popover body")
		}
		.markup.html
}

/// the round-trip dialog: `#fx-dialog-open` is a button that names the dialog
/// it opens, and `#fx-dialog-close` names the opener focus must return to.
/// both handlers answer with a patch of `#fx-dialog-region`, so the dialog is
/// removed by a server round trip — never by Escape — which is the path the
/// opener memo and the removal pass exist for.
func behaviourDialogRegionHTML(_ state: BehaviourFixtureState) -> String {
	let dialog: String = state.dialogOpen ? """
	<div id="\(BehaviourRegion.fxDialog.idToken)" data-testid="\(BehaviourRegion.fxDialog.testID)" class="fx-layer" role="dialog" aria-label="round trip dialog"><p class="fx-muted">opened by <code>#\(BehaviourRegion.fxDialogOpen.testID)</code>; closed by a server patch.</p><input id="\(BehaviourRegion.fxDialogField.idToken)" data-testid="\(BehaviourRegion.fxDialogField.testID)" type="text" aria-label="dialog field" value="focus me"><button id="\(BehaviourRegion.fxDialogClose.idToken)" data-testid="\(BehaviourRegion.fxDialogClose.testID)" type="button"\(foldedAttribute(FocusReturn(id: BehaviourRegion.fxDialogOpen))) data-component-id="\(ComponentID(seed: "fx-dialog-close").value)" data-event="click">Close the dialog</button></div>
	""" : ""
	return """
	<section id="\(BehaviourRegion.fxDialogRegion.idToken)" data-testid="\(BehaviourRegion.fxDialogRegion.testID)" class="fx-sec"><h2>focus return by round trip</h2>
	<p class="fx-muted">the close is a server round trip: the patch removes the dialog, and focus returns to the opener by id.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxDialogOpen.idToken)" data-testid="\(BehaviourRegion.fxDialogOpen.testID)" type="button"\(foldedAttribute(FocusReturn(id: BehaviourRegion.fxDialog))) data-component-id="\(ComponentID(seed: "fx-dialog-open").value)" data-event="click">Open the dialog</button><p id="\(BehaviourRegion.fxDialogState.idToken)" data-testid="\(BehaviourRegion.fxDialogState.testID)" class="fx-muted">dialog: \(state.dialogOpen ? "open" : "closed")</p></div>
	\(dialog)</section>
	"""
}

/// the empty-fragment close: the patch targets `#fx-dialog2` itself with empty
/// html, so `applyFragments` sees no changed node — the removal pass has to run
/// anyway, which is the branch its removed-element flag exists for.
func behaviourDialog2RegionHTML(_ state: BehaviourFixtureState) -> String {
	let dialog: String = state.dialog2Open ? """
	<div id="\(BehaviourRegion.fxDialog2.idToken)" data-testid="\(BehaviourRegion.fxDialog2.testID)" class="fx-layer" role="dialog" aria-label="empty fragment dialog"><p class="fx-muted">closed by an empty fragment, not a region re-render.</p><input id="\(BehaviourRegion.fxDialog2Field.idToken)" data-testid="\(BehaviourRegion.fxDialog2Field.testID)" type="text" aria-label="dialog2 field" value="focus me"><button id="\(BehaviourRegion.fxDialog2Close.idToken)" data-testid="\(BehaviourRegion.fxDialog2Close.testID)" type="button"\(foldedAttribute(FocusReturn(id: BehaviourRegion.fxDialog2Open))) data-component-id="\(ComponentID(seed: "fx-dialog2-close").value)" data-event="click">Close by empty fragment</button></div>
	""" : ""
	return """
	<section id="\(BehaviourRegion.fxDialog2Host.idToken)" data-testid="\(BehaviourRegion.fxDialog2Host.testID)" class="fx-sec"><h2>focus return by empty-fragment close</h2>
	<div class="fx-row"><button id="\(BehaviourRegion.fxDialog2Open.idToken)" data-testid="\(BehaviourRegion.fxDialog2Open.testID)" type="button"\(foldedAttribute(FocusReturn(id: BehaviourRegion.fxDialog2))) data-component-id="\(ComponentID(seed: "fx-dialog2-open").value)" data-event="click">Open the empty-fragment dialog</button></div>
	\(dialog)</section>
	"""
}

/// T26: a focused button whose own click returns a fragment replacing the
/// region it lives in. the button is not an input, so it records `focus:<id>`
/// and the replacement's new `#fx-t26` gets the focus back by id.
func behaviourT26HTML(_ state: BehaviourFixtureState) -> String {
	"""
	<div id="\(BehaviourRegion.t26Region.idToken)" data-testid="\(BehaviourRegion.t26Region.testID)" class="fx-sec"><h2>a focused button, replaced</h2>
	<p class="fx-muted">the button returns a fragment that replaces this whole region; focus has to come back to <code>#\(BehaviourRegion.fxT26.testID)</code>.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxT26.idToken)" data-testid="\(BehaviourRegion.fxT26.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-t26").value)" data-event="click">Replace me (render \(state.t26))</button><p id="\(BehaviourRegion.t26Out.idToken)" data-testid="\(BehaviourRegion.t26Out.testID)" class="fx-muted">t26: \(state.t26)</p></div></div>
	"""
}

/// the seeded field: a server-rendered value the reader may type over, plus the
/// two controls the clean morph's rules need. the draft door is retired (WA-13):
/// the attributes still serialize but the shipped kernel reads neither, so what
/// the probe measures is the morph — the switch changes the identity and the
/// server text (an unfocused control adopts the changed server value); the
/// re-patch re-renders the same identity (the reader's keystrokes survive).
func behaviourSeedHTML(_ state: BehaviourFixtureState) -> String {
	let identity = state.draftIdentity
	let seed = state.draftSeed
	return """
	<section id="\(BehaviourRegion.fxSeedRegion.idToken)" data-testid="\(BehaviourRegion.fxSeedRegion.testID)" class="fx-sec"><h2>seeded draft · identity precedence</h2>
	<p class="fx-muted">the draft door is retired (WA-13): <code>DraftIdentity(key:)</code> and <code>DraftSeed(text:)</code> still serialize but the shipped kernel reads neither. the clean morph owns the outcome — a patch that changes the control's key and server text adopts the server's text, and a same-key patch keeps the reader's keystrokes.</p>
	<div class="fx-row"><input id="\(BehaviourRegion.fxSeed.idToken)" data-testid="\(BehaviourRegion.fxSeed.testID)" type="text" aria-label="seeded draft" placeholder="draft" value="\(htmlEscape(seed))"\(foldedAttribute(DraftIdentity(key: identity)))\(foldedAttribute(DraftSeed(text: seed)))><button id="\(BehaviourRegion.fxSeedSwitch.idToken)" data-testid="\(BehaviourRegion.fxSeedSwitch.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-seed-switch").value)" data-event="click">Switch identity</button><button id="\(BehaviourRegion.fxSeedRepatch.idToken)" data-testid="\(BehaviourRegion.fxSeedRepatch.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-seed-repatch").value)" data-event="click">Re-patch the same identity</button></div>
	<p id="\(BehaviourRegion.fxSeedState.idToken)" data-testid="\(BehaviourRegion.fxSeedState.testID)" class="fx-muted">identity: \(htmlEscape(identity.rawValue)) · seed: \(htmlEscape(seed))</p>
	</section>
	"""
}

/// the focus-into fixture: a region a patch inserts (or replaces) whose binder
/// focuses the field the reader came for. `into` is 0 closed, 1 the named
/// target, 2 the region itself — the empty value, which is the `tabindex="-1"`
/// path. the close control declares no focus behavior, so what the probe
/// measures after a close is the ordinary patch path and nothing else.
func behaviourIntoHTML(_ state: BehaviourFixtureState) -> String {
	let dialog: String
	switch state.into {
		case 1:
			dialog = """
			<div id="\(BehaviourRegion.fxIntoDialog.idToken)" data-testid="\(BehaviourRegion.fxIntoDialog.testID)" class="fx-layer" role="dialog" aria-label="confirm"\(foldedAttribute(FocusInto(id: BehaviourRegion.fxIntoConfirm)))><p class="fx-muted">patch-inserted: the binder focuses <code>#\(BehaviourRegion.fxIntoConfirm.testID)</code> when the live focus is vacant or outside this region.</p><input id="\(BehaviourRegion.fxIntoConfirm.idToken)" data-testid="\(BehaviourRegion.fxIntoConfirm.testID)" type="text" aria-label="confirm text" value=""><input id="\(BehaviourRegion.fxIntoOther.idToken)" data-testid="\(BehaviourRegion.fxIntoOther.testID)" type="text" aria-label="second field" value=""><button id="\(BehaviourRegion.fxIntoClose.idToken)" data-testid="\(BehaviourRegion.fxIntoClose.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-close").value)" data-event="click">Close the confirm</button></div>
			"""
		case 2:
			dialog = """
			<div id="\(BehaviourRegion.fxIntoSelf.idToken)" data-testid="\(BehaviourRegion.fxIntoSelf.testID)" class="fx-layer" role="dialog" aria-label="self focusing region"\(foldedAttribute(FocusInto()))><p class="fx-muted">the empty value is the region itself; the engine adds <code>tabindex="-1"</code> so the promise lands.</p><button id="\(BehaviourRegion.fxIntoSelfClose.idToken)" data-testid="\(BehaviourRegion.fxIntoSelfClose.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-close").value)" data-event="click">Close</button></div>
			"""
		case 3:
			dialog = """
			<div id="\(BehaviourRegion.fxIntoFocusable.idToken)" data-testid="\(BehaviourRegion.fxIntoFocusable.testID)" class="fx-layer" role="dialog" aria-label="natively focusable target"\(foldedAttribute(FocusInto(id: BehaviourRegion.fxIntoButton)))><p class="fx-muted">the named target is a <code>button</code>: focusable on its own, so the binder focuses it and stamps no <code>tabindex</code>.</p><button id="\(BehaviourRegion.fxIntoButton.idToken)" data-testid="\(BehaviourRegion.fxIntoButton.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-close").value)" data-event="click">Natively focusable</button><input id="\(BehaviourRegion.fxIntoThird.idToken)" data-testid="\(BehaviourRegion.fxIntoThird.testID)" type="text" aria-label="third field" value=""></div>
			"""
		default:
			dialog = ""
	}
	return """
	<section id="\(BehaviourRegion.fxIntoHost.idToken)" data-testid="\(BehaviourRegion.fxIntoHost.testID)" class="fx-sec"><h2>focus into · a patch-inserted region</h2>
	<p class="fx-muted">the confirm dialog is inserted by a patch. its binder takes focus only while the live one is vacant or outside the region, so a reader mid-field is never yanked; <code>data-focus-return</code> restores after the bind pass.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxIntoOpen.idToken)" data-testid="\(BehaviourRegion.fxIntoOpen.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-open").value)" data-event="click">Open the confirm</button><button id="\(BehaviourRegion.fxIntoSelfOpen.idToken)" data-testid="\(BehaviourRegion.fxIntoSelfOpen.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-self-open").value)" data-event="click">Open the self-focusing region</button><button id="\(BehaviourRegion.fxIntoFocusableOpen.idToken)" data-testid="\(BehaviourRegion.fxIntoFocusableOpen.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-into-focusable").value)" data-event="click">Open onto a button</button></div>
	\(dialog)</section>
	"""
}

/// the roving bucket fixture: two `details` buckets in ONE roving group. the
/// collapse is server state, so the re-bind patch renders bucket 1 closed and
/// the binder has to pick a kid it can actually see — the D5.5 contract.
func behaviourRovingBucketHTML(_ state: BehaviourFixtureState) -> String {
	let firstOpen = state.bucketCollapsed ? "" : " open"
	return """
	<section id="\(BehaviourRegion.fxRovingBucketHost.idToken)" data-testid="\(BehaviourRegion.fxRovingBucketHost.testID)" class="fx-sec"><h2>roving · a collapsed bucket</h2>
	<p class="fx-muted">two <code>details</code> buckets share one roving group. the tab stop can be inside a bucket the reader then collapses: the re-bind below renders bucket 1 closed, so the binder must skip the kids with no box and leave a rendered row as the group's one tab stop.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxRovingRebind.idToken)" data-testid="\(BehaviourRegion.fxRovingRebind.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-roving-rebind").value)" data-event="click">Collapse bucket 1 and re-bind</button><p id="\(BehaviourRegion.fxRovingState.idToken)" data-testid="\(BehaviourRegion.fxRovingState.testID)" class="fx-muted">rebinds: \(state.rovingRebinds)</p></div>
	<div id="\(BehaviourRegion.fxRovingBuckets.idToken)" data-testid="\(BehaviourRegion.fxRovingBuckets.testID)"\(foldedAttribute(Roving())) class="fx-roving" role="toolbar" aria-label="Buckets">
	<details id="\(BehaviourRegion.fxBucket1.idToken)" data-testid="\(BehaviourRegion.fxBucket1.testID)"\(firstOpen)><summary id="\(BehaviourRegion.fxBucket1Sum.idToken)" data-testid="\(BehaviourRegion.fxBucket1Sum.testID)">bucket 1</summary><button id="\(BehaviourRegion.rovK1.idToken)" data-testid="\(BehaviourRegion.rovK1.testID)" type="button">k1</button><button id="\(BehaviourRegion.rovK2.idToken)" data-testid="\(BehaviourRegion.rovK2.testID)" type="button">k2</button></details>
	<details id="\(BehaviourRegion.fxBucket2.idToken)" data-testid="\(BehaviourRegion.fxBucket2.testID)" open><summary id="\(BehaviourRegion.fxBucket2Sum.idToken)" data-testid="\(BehaviourRegion.fxBucket2Sum.testID)">bucket 2</summary><button id="\(BehaviourRegion.rovK3.idToken)" data-testid="\(BehaviourRegion.rovK3.testID)" type="button">k3</button><button id="\(BehaviourRegion.rovK4.idToken)" data-testid="\(BehaviourRegion.rovK4.testID)" type="button">k4</button></details>
	</div>
	</section>
	"""
}

/// the native dialog focus-return fixture: a `<dialog data-dialog open>` opened
/// from a button. Escape closes natively (the bridge restores the opener); a
/// wired close control whose click declares `FocusReturn` lets the declaration
/// win (the 80 restore path), and the opener memory is the fallback when the
/// declared id names nothing in the page.
func behaviourModalSlotHTML(_ state: BehaviourFixtureState) -> String {
	guard state.modal != 0 else { return "<div id=\"\(BehaviourRegion.fxModalSlot.idToken)\" data-testid=\"\(BehaviourRegion.fxModalSlot.testID)\"></div>" }
	let declared: BehaviourRegion = state.modal == 2 ? .fxModalGone : .fxModalReturn
	let closeID = ComponentID(seed: "fx-modal-close").value
	return """
	<div id="\(BehaviourRegion.fxModalSlot.idToken)" data-testid="\(BehaviourRegion.fxModalSlot.testID)"><dialog id="\(BehaviourRegion.fxModal.idToken)" data-testid="\(BehaviourRegion.fxModal.testID)" class="lightbox lightbox--modal" data-dialog open data-component-id="\(closeID)" data-event="click" data-dialog-close="\(closeID)" aria-label="declared return dialog"><div class="modal__header"><h2 class="modal__title">declared return</h2><button type="button" class="modal__close" data-testid="fx-modal-close"\(foldedAttribute(FocusReturn(id: declared))) data-component-id="\(closeID)" data-event="click">Close</button></div>
	<div class="modal__body"><p class="fx-muted">the close control declares <code>#\(declared.testID)</code>; the bridge's opener memory is the fallback.</p><input id="\(BehaviourRegion.fxModalField.idToken)" data-testid="\(BehaviourRegion.fxModalField.testID)" type="text" aria-label="modal field" value="park focus here"></div></dialog></div>
	"""
}

func behaviourModalReturnHTML(_ state: BehaviourFixtureState) -> String {
	return """
	<section id="\(BehaviourRegion.fxModalHost.idToken)" data-testid="\(BehaviourRegion.fxModalHost.testID)" class="fx-sec"><h2>modal focus return · declaration beats memory</h2>
	<p class="fx-muted">the dialog opens from <code>#\(BehaviourRegion.fxModalOpen.testID)</code> — the control the engine remembers before the dialog — and its close control declares <code>#\(BehaviourRegion.fxModalReturn.testID)</code>. <code>Escape</code> closes it through the dismiss control and the server's patch, and focus goes to the DECLARATION while that control exists; the second button opens a dialog whose declaration names an id nothing renders, so the memory is the fallback.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxModalOpen.idToken)" data-testid="\(BehaviourRegion.fxModalOpen.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-modal-open").value)" data-event="click">Open the modal</button><button id="\(BehaviourRegion.fxModalReturn.idToken)" data-testid="\(BehaviourRegion.fxModalReturn.testID)" type="button">The declared return</button><button id="\(BehaviourRegion.fxModalOpenGone.idToken)" data-testid="\(BehaviourRegion.fxModalOpenGone.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-modal-open-gone").value)" data-event="click">Open with a missing declaration</button><p class="fx-muted">modal: \(state.modal == 0 ? "closed" : "open")</p></div>
	<div id="\(BehaviourRegion.fxModalSlot.idToken)" data-testid="\(BehaviourRegion.fxModalSlot.testID)">\(behaviourModalSlotHTML(state))</div></section>
	"""
}

/// the focus-on-appear fixture: a composer the `+` control patches into a stable
/// slot, carrying the marker itself (the caret-at-end half needs a text
/// control). the field parked beside it is the "live field" the binder must
/// never interrupt — it lives outside the patched slot on purpose, so a patch
/// cannot destroy it and hand the binder a vacant focus by accident.
func behaviourAppearRegionHTML(_ state: BehaviourFixtureState) -> String {
	// the fragment's root carries the patch target's id, which is what makes
	// `replaceElement` hand the new node to the after-patch bind pass — the
	// pass the marker's consequence runs in.
	state.appearOpen ? """
	<div id="\(BehaviourRegion.fxAppearSlot.idToken)" data-testid="\(BehaviourRegion.fxAppearSlot.testID)" class="fx-row"><textarea id="\(BehaviourRegion.fxAppearComposer.idToken)" data-testid="\(BehaviourRegion.fxAppearComposer.testID)" rows="2" aria-label="composer"\(foldedAttribute(FocusOnAppear()))>drafting</textarea></div>
	""" : "<div id=\"\(BehaviourRegion.fxAppearSlot.idToken)\" data-testid=\"\(BehaviourRegion.fxAppearSlot.testID)\"></div>"
}

func behaviourAppearHTML(_ state: BehaviourFixtureState) -> String {
	"""
	<section id="\(BehaviourRegion.fxAppearHost.idToken)" data-testid="\(BehaviourRegion.fxAppearHost.testID)" class="fx-sec"><h2>focus on appear · the new-chat composer</h2>
	<p class="fx-muted">the <code>+</code> control patches the composer into the slot. the marker takes focus and puts the caret at the end only while nothing else holds it, so a reader typing in the field beside it keeps it (that field is outside the slot, so the patch cannot remove it).</p>
	<div class="fx-row"><button id="\(BehaviourRegion.fxAppearAdd.idToken)" data-testid="\(BehaviourRegion.fxAppearAdd.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-appear-add").value)" data-event="click">New chat (+)</button><input id="\(BehaviourRegion.fxAppearOther.idToken)" data-testid="\(BehaviourRegion.fxAppearOther.testID)" type="text" aria-label="another field" placeholder="park focus here"></div>
	\(behaviourAppearRegionHTML(state))
	</section>
	"""
}

/// the clear-on-submit fixture: the control carries a retired `data-draft-id`
/// marker (inert — the draft store is gone) and the clear-on-submit server state.
/// a successful submit runs `FormSubmission.submit(_:)`, which rotates the
/// control's identity (a fresh clean-morph control key) and stamps the core
/// focus marker; the replacing patch renders that state, so the focused
/// control adopts the server's empty value and keeps focus.
func behaviourClearHTML(_ state: BehaviourFixtureState) -> String {
	let clear = state.clearSubmission
	let inputID = clear.renderedID(BehaviourRegion.fxClearInput.idToken, field: "text")
	let value = clear.values["text"] ?? ""
	let focus = clear.refocuses("text") ? " \(FormSubmission.refocusMarker)" : ""
	return """
	<section id="\(BehaviourRegion.fxClearRegion.idToken)" data-testid="\(BehaviourRegion.fxClearRegion.testID)" class="fx-sec"><h2>server clear on submit</h2>
	<p class="fx-muted">a successful submit clears the control server-side (<code>FormSubmission</code>), the replacing patch renders it under a fresh identity with <code>\(FormSubmission.refocusMarker)</code>, so the focused control adopts the empty value and keeps focus. the retired draft store writes nothing.</p>
	<form id="\(BehaviourRegion.fxClearForm.idToken)" data-testid="\(BehaviourRegion.fxClearForm.testID)" class="fx-row" data-component-id="\(ComponentID(seed: "fx-clear").value)" data-event="submit">
	<input id="\(inputID)" data-testid="\(BehaviourRegion.fxClearInput.testID)" name="text" type="text" aria-label="clear on submit" placeholder="type and press enter" value="\(htmlEscape(value))"\(focus)\(foldedAttribute(DraftIdentity(key: BehaviourStoreKey.clear)))>
	<button id="\(BehaviourRegion.fxClearSend.idToken)" data-testid="\(BehaviourRegion.fxClearSend.testID)" type="submit">Send</button>
	</form>
	<p id="\(BehaviourRegion.fxClearOut.idToken)" data-testid="\(BehaviourRegion.fxClearOut.testID)" class="fx-muted">last: \(htmlEscape(state.clearLast))</p>
	</section>
	"""
}

/// the inline-edit section: the server phases drive the real `WebUIInlineEdit`.
/// the edit control asks the server to enter editing; the patch renders the
/// root with `data-editing` and the editing input with `data-focus-on-appear`
/// (focus lands in it); the save is the editing form's submit (the value rides
/// the named field) and the cancel is a native reset.
func behaviourInlineSectionHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	let edit = state.inline
	let component = WebUIInlineEdit(
		edit.value,
		state: edit.phase == .editing ? .editing : .idle,
		error: edit.error,
		id: BehaviourRegion.inline.idToken,
		onSave: { value in
			store.commit { _ = $0.inline.commit(value) }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.inlineHost) {
				Raw(.trusted(behaviourInlineSectionHTML(store.read(), store: store)))
			})])
		}
	).testHook(BehaviourRegion.inline)
	return """
	<section id="\(BehaviourRegion.inlineHost.idToken)" data-testid="\(BehaviourRegion.inlineHost.testID)" class="fx-sec"><h2>inline edit · server phases</h2>
	<p class="fx-muted">the edit control asks the server to enter editing; the patch renders the root with <code>data-editing</code> (the sheet keys the editing chrome on it) and the editing input with <code>data-focus-on-appear</code> (focus lands in it). the save is the editing form's submit (the value rides the named field) and the cancel is a native reset.</p>
	<div class="fx-row"><button id="\(BehaviourRegion.inlineEdit.idToken)" data-testid="\(BehaviourRegion.inlineEdit.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-inline-edit").value)" data-event="click">Edit title</button><p id="\(BehaviourRegion.inlineSaved.idToken)" data-testid="\(BehaviourRegion.inlineSaved.testID)" class="fx-muted">saved: \(htmlEscape(edit.value))</p></div>
	<div class="fx-inline">\(component.markup.html)</div>
	</section>
	"""
}

// MARK: - page

/// the submit form's cleared field: the server `FormSubmission` rotates the
/// control's identity on each submit and stamps the focus marker, so the
/// focused control adopts the server's empty value and keeps focus. the span is
/// the patch target (its id is stable; the input inside rotates).
func behaviourSubmitFieldHTML(_ state: BehaviourFixtureState) -> String {
	let clear = state.submitClear
	let inputID = clear.renderedID(BehaviourRegion.submitInput.idToken, field: "q")
	let value = clear.values["q"] ?? ""
	let focus = clear.refocuses("q") ? " \(FormSubmission.refocusMarker)" : ""
	return "<span id=\"\(BehaviourRegion.submitField.idToken)\" data-testid=\"\(BehaviourRegion.submitField.testID)\"><input id=\"\(inputID)\" data-testid=\"\(BehaviourRegion.submitInput.testID)\" name=\"q\" type=\"text\" aria-label=\"query\" placeholder=\"type and press enter\" value=\"\(htmlEscape(value))\"\(focus)\(foldedAttribute(SubmitOnEnter()))></span>"
}

/// the typed-action fixture: one container routes, three descendant controls
/// carry only `data-action`. the container's handler answers `.refresh`, so
/// the readout below it changes through a real server round trip — a frame
/// the engine resolved, never a client-side echo.
func behaviourActionMenuHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	func row(_ n: Int) -> String {
		Button("row-\(n)", id: MintedDOMTarget("fx-action-row-\(n)").idToken, type: .button)
			.action(FixtureMenuAction.pick("row-\(n)"))
			.markup.html
	}
	let readout = """
	<p id="\(BehaviourRegion.fxActionReadout.idToken)" data-testid="\(BehaviourRegion.fxActionReadout.testID)" class="fx-muted">\(htmlEscape(state.actionPick))</p><p id="\(BehaviourRegion.fxActionCount.idToken)" data-testid="\(BehaviourRegion.fxActionCount.testID)" class="fx-muted">picks: \(state.actionPicks)</p>
	"""
	return Div(id: BehaviourRegion.fxActionMenu.idToken) {
		Raw(UnsafeMarkup.trusted(readout))
		Raw(UnsafeMarkup.trusted("<div class=\"fx-row\">" + row(1) + row(2) + row(3) + "</div>"))
	}
	.onAction(FixtureMenuAction.self, target: BehaviourRegion.fxActionMenu) { action in
		store.commit { $0.recordActionPick(action) }
	}
	.markup.html
}

/// the fixture's own layout: enough height to scroll, a real overflow on each
/// scroller, and nothing that depends on the framework sheet's cascade.
let behaviourFixtureStyle: String = """
	<style>
	body { margin: 0; font-family: system-ui, sans-serif; }
	.fx { max-width: 60rem; margin: 0 auto; padding: 16px; }
	.fx h1 { font-size: 1.4rem; margin: 0 0 8px; }
	.fx h2 { font-size: 1rem; margin: 0 0 6px; }
	.fx-muted { color: #666; font-size: 0.85rem; }
	.fx-sec { min-height: 320px; border-top: 1px solid #ddd; padding: 12px 0; }
	.fx-feed { height: 160px; overflow-y: auto; border: 1px solid #ccc; padding: 6px; }
	.fx-thread { height: 70px; overflow-y: auto; border: 1px dashed #bbb; }
	.fx-thread p { margin: 0; }
	.fx-focus { margin-top: 6px; }
	.fx-items { margin: 6px 0 0; padding-left: 18px; }
	.fx-item { padding: 2px 0; }
	.fx-layer { border: 1px solid #444; background: #f7f7f7; padding: 10px; margin: 8px 0; }
	.fx-pop-wrap { border: 1px dashed #999; padding: 8px; margin: 8px 0; }
	[data-testid="fx-pop-panel-a"], [data-testid="fx-pop-panel-b"] { border: 1px solid #444; background: #f7f7f7; padding: 8px; }
	dialog.fx-layer::backdrop { background: rgba(0, 0, 0, 0.5); }
	.fx-list { list-style: none; margin: 0; padding: 0; }
	.fx-list li { border: 1px solid #ccc; padding: 4px 8px; margin: 2px 0; }
	.fx-row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 6px 0; }
	.fx-table { border-collapse: collapse; margin-top: 6px; }
	.fx-table th, .fx-table td { border: 1px solid #ccc; padding: 4px 10px; text-align: left; }
	.fx-nav a { margin-right: 10px; }
	.fx-nav a[aria-current="true"] { font-weight: 700; text-decoration: none; }
	.fx-inline { border: 1px solid #ccc; padding: 6px; }
	.fx-inline:has([data-editing]) { border-color: #06c; }
	.fx-roving button { margin-right: 4px; }
	.fx-tail { margin: 6px 0 0; }
	.fx-reader { height: 120px; overflow-y: auto; border: 1px solid #ccc; padding: 6px; }
	.fx-upload-zone { width: 22rem; max-width: 100%; }
	</style>
	"""

// MARK: - the server table/filter sections (WA-15)

/// the palette rows the fixture's filter panels filter.
let behaviourFilterLabels = ["hello", "help", "world"]

/// the table section: the sort headers and the filter field are server
/// controls; the body renders in the server's order (the query's visible rows,
/// then the active sort). the retired `table.js` shard did this in the browser.
func behaviourTableHTML(_ state: BehaviourFixtureState) -> String {
	let rows: [(hook: BehaviourRegion, cells: [String])] = [
		(.rowB, ["beta", "20"]),
		(.rowA, ["alpha", "3"]),
		(.rowC, ["gamma", "100"]),
	]
	let table = state.table
	var body = ""
	for index in table.order(rowCells: rows.map(\.cells)) {
		let row = rows[index]
		body += "<tr id=\"\(row.hook.idToken)\" data-testid=\"\(row.hook.testID)\"><td>\(row.cells[0])</td><td>\(row.cells[1])</td></tr>"
	}
	func header(_ hook: BehaviourRegion, _ column: Int, _ title: String) -> String {
		var attrs = " data-component-id=\"\(ComponentID(seed: "fx-table-sort-\(column)").value)\" data-event=\"click\""
		if let aria = table.ariaSort(column: column) { attrs += " aria-sort=\"\(aria)\"" }
		return "<th id=\"\(hook.idToken)\" data-testid=\"\(hook.testID)\" scope=\"col\"\(attrs)>\(title)</th>"
	}
	return """
	<div id="\(BehaviourRegion.tableRegion.idToken)" data-testid="\(BehaviourRegion.tableRegion.testID)" class="fx-table-region">
	<input id="\(BehaviourRegion.tableFilter.idToken)" data-testid="\(BehaviourRegion.tableFilter.testID)" type="search" aria-label="filter rows" placeholder="filter" data-component-id="\(ComponentID(seed: "fx-table-filter").value)" data-event="input" value="\(htmlEscape(state.table.query))">
	<table id="\(BehaviourRegion.fxTable.idToken)" data-testid="\(BehaviourRegion.fxTable.testID)" class="fx-table"><thead><tr>\(header(.thName, 0, "Name"))\(header(.thSize, 1, "Size"))</tr></thead>
	<tbody>\(body)</tbody></table>
	</div>
	"""
}

/// the combo section: the real `WebUIComboBox` with its panel as a native
/// popover (the chevron is the trigger). the field's input event carries the
/// query to the server; the handler answers a patch of this section with the
/// filtered options — no client filter marker, no `data-open`.
func behaviourComboSectionHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	let labels = ["alpha", "beta", "gamma"]
	let visible = FilterPanel(value: state.comboQuery).visible(labels: labels)
	let options = visible.map { WebUIComboBox.Option(labels[$0]) }
	let combo = WebUIComboBox(
		placeholder: "filter the options",
		options: options,
		emptyMessage: "nothing matches",
		target: BehaviourRegion.fxCombo,
		onChange: { event in
			guard event.event == .input else { return .fragments([]) }
			store.commit { $0.comboQuery = event.value ?? "" }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxFilter) {
				Raw(.trusted(behaviourComboSectionHTML(store.read(), store: store)))
			})])
		}
	)
	return """
	<section class="fx-sec" id="\(BehaviourRegion.fxFilter.idToken)" data-testid="\(BehaviourRegion.fxFilter.testID)"><h2>filter list</h2>
	<p class="fx-muted">the combo below is the real component: the panel is a native popover (the chevron's <code>popovertarget</code> is its trigger, the browser owns light dismiss and Escape) and the server filters the options from the field's <code>input</code> event.</p>
	\(combo.markup.html)
	</section>
	"""
}

/// one filter-panel section's item rows: only the query's visible items render,
/// each a wired control whose click selects it on the server.
func behaviourFilterItemsHTML(
	_ panel: FilterPanel,
	hook: (String) -> BehaviourRegion,
	seed: String
) -> String {
	let visible = panel.visible(labels: behaviourFilterLabels)
	var items = ""
	for index in visible {
		let label = behaviourFilterLabels[index]
		let item = hook(label)
		var attrs = " data-component-id=\"\(ComponentID(seed: "\(seed)-\(label)").value)\" data-event=\"click\""
		if panel.highlight == index, panel.isOpen { attrs += " data-highlight" }
		items += "<button id=\"\(item.idToken)\" data-testid=\"\(item.testID)\" type=\"button\" class=\"fx-item combo__option\" role=\"menuitem\" tabindex=\"-1\"\(attrs)>\(label)</button>"
	}
	return items
}

/// the external-source filter panel (10d): the query lives in the composer
/// outside the list, the server filters the palette's items and writes the
/// `{value}` template back into the composer on a select.
func behaviourFilterSectionHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	let panel = state.filterPanel
	let rows = behaviourFilterItemsHTML(panel, hook: { label in
		switch label {
			case "hello": return .fxItemHello
			case "help": return .fxItemHelp
			default: return .fxItemWorld
		}
	}, seed: "fx-pick")
	return """
	<section class="fx-sec" id="\(BehaviourRegion.fxFilterSource.idToken)" data-testid="\(BehaviourRegion.fxFilterSource.testID)"><h2>filter list · external source · write-back</h2>
	<p class="fx-muted">the query lives in the composer, outside the list, and the server owns both the filtering and the write-back: the field's input event moves the query, a click on an item inserts the <code>{value} </code> template at the end of the composer and closes the list.</p>
	<textarea id="\(BehaviourRegion.fxComposer.idToken)" data-testid="\(BehaviourRegion.fxComposer.testID)" rows="2" aria-label="composer" data-component-id="\(ComponentID(seed: "fx-composer").value)" data-event="input">\(htmlEscape(panel.value))</textarea>
	<div id="\(BehaviourRegion.fxPalette.idToken)" data-testid="\(BehaviourRegion.fxPalette.testID)" role="menu" aria-label="palette">\(rows)</div>
	</section>
	"""
}

/// the token-form filter panel (10g): the query is the last whitespace-delimited
/// token of the composer, the panel opens only while that token starts with
/// `/` (its open state is the native popover's server-open `data-popover`
/// marker), and a select replaces the token with the template.
func behaviourSlashSectionHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	let panel = state.slashPanel
	var panelAttrs = " class=\"combo__panel\" role=\"menu\" aria-label=\"slash palette\" popover"
	if let marker = panel.openMarker { panelAttrs += " \(marker)" }
	let rows = behaviourFilterItemsHTML(panel, hook: { label in
		switch label {
			case "hello": return .fxSlashHello
			case "help": return .fxSlashHelp
			default: return .fxSlashWorld
		}
	}, seed: "fx-slash-pick")
	return """
	<section class="fx-sec" id="\(BehaviourRegion.fxFilterToken.idToken)" data-testid="\(BehaviourRegion.fxFilterToken.testID)"><h2>filter list · token prefix · slash menu</h2>
	<p class="fx-muted">the composer is the source and the palette lives outside it. the query is the last whitespace-delimited token of the field minus <code>/</code>; the server opens the native popover panel only while that token starts with <code>/</code>, and a selection replaces the whole token — prefix included — with the template.</p>
	<textarea id="\(BehaviourRegion.fxSlashComposer.idToken)" data-testid="\(BehaviourRegion.fxSlashComposer.testID)" rows="2" aria-label="slash composer" data-component-id="\(ComponentID(seed: "fx-slash-input").value)" data-event="input">\(htmlEscape(panel.value))</textarea>
	<div id="\(BehaviourRegion.fxSlash.idToken)" data-testid="\(BehaviourRegion.fxSlash.testID)" class="combo"><div\(panelAttrs)>\(rows)</div></div>
	</section>
	"""
}

/// the token-form filter panel inside a form (10h): the composer sends keydown
/// with its input, the server moves the highlight on ArrowDown/ArrowUp and
/// selects the highlighted row on Enter. the submit the submit-on-enter hook
/// fires for that same Enter is dropped once (the selection consumed it).
func behaviourSlash2SectionHTML(_ state: BehaviourFixtureState, store: Store<BehaviourFixtureState>) -> String {
	let panel = state.slashPanel2
	var panelAttrs = " class=\"combo__panel\" role=\"menu\" aria-label=\"slash palette in a form\" popover"
	if let marker = panel.openMarker { panelAttrs += " \(marker)" }
	let rows = behaviourFilterItemsHTML(panel, hook: { label in
		switch label {
			case "hello": return .fxSlash2Hello
			case "help": return .fxSlash2Help
			default: return .fxSlash2World
		}
	}, seed: "fx-slash2-pick")
	var active = ""
	if panel.isOpen, let highlight = panel.highlight, highlight < behaviourFilterLabels.count {
		let item = [BehaviourRegion.fxSlash2Hello, .fxSlash2Help, .fxSlash2World][highlight]
		active = " aria-activedescendant=\"\(item.idToken)\""
	}
	return """
	<section class="fx-sec" id="\(BehaviourRegion.fxSlashFormHost.idToken)" data-testid="\(BehaviourRegion.fxSlashFormHost.testID)"><h2>filter list · token prefix inside a form</h2>
	<p class="fx-muted">the same slash palette, with its source field in a form that submits on <code>Enter</code> (<code>data-submit-on-enter="plain"</code>). the server moves the highlight on <code>ArrowDown</code>/<code>ArrowUp</code> and selects the highlighted row on <code>Enter</code>; the submit that same Enter fires is consumed by the selection. with the panel closed, <code>Enter</code> submits as it always did.</p>
	<form id="\(BehaviourRegion.fxSlashForm.idToken)" data-testid="\(BehaviourRegion.fxSlashForm.testID)" class="fx-row" data-component-id="\(ComponentID(seed: "fx-slash-submit").value)" data-event="submit">
	<textarea id="\(BehaviourRegion.fxSlash2Composer.idToken)" data-testid="\(BehaviourRegion.fxSlash2Composer.testID)" rows="2" aria-label="slash composer in a form"\(active) data-component-id="\(ComponentID(seed: "fx-slash2-input").value)" data-events="input,keydown"\(foldedAttribute(SubmitOnEnter(mode: .plain)))>\(htmlEscape(panel.value))</textarea>
	<div id="\(BehaviourRegion.fxSlash2.idToken)" data-testid="\(BehaviourRegion.fxSlash2.testID)" class="combo"><div\(panelAttrs)>\(rows)</div></div>
	<p id="\(BehaviourRegion.fxSlash2Out.idToken)" data-testid="\(BehaviourRegion.fxSlash2Out.testID)" class="fx-muted">submits: \(state.slashSubmits)</p>
	</form>
	</section>
	"""
}

/// one page with every behavior the register names. the order is the probe's
/// order, so a failure names the attribute and the section it lives in.
///
/// the state is read once from `store` and threaded through the section
/// builders by value; the only writes are the popover latch consume below and
/// the control handlers, and both go through the store's commit door.
func behaviourFixtureBody(
	store: Store<BehaviourFixtureState>,
	bareReader: Bool = false,
	drawer: Bool = false,
	popover: Bool = false,
	boot: String = ""
) throws -> String {
	let state = store.read()
	// the popover latch is consumed by the render that shows the popover
	// slot — the full page. the bare and boot variants never render that
	// region, so they leave a pending latch alone (the pre-migration shape).
	let latched: (open: String, serial: Int)
	if boot.isEmpty, !bareReader {
		latched = try store.mutate { $0.takePopover() }
	} else {
		latched = ("", 0)
	}
	let now = state.stamp
	let followOff = foldedAttribute(ScrollFollow(mode: .off))
	// the table/filter sections render through the server behaviour (WA-15):
	// the retired table.js/filter.js shards no longer ship a fragment.
	// the refresh control is a `.control`, and it is the ONE owner of its
	// handler: this page is rendered inside the server's render pass, so the
	// modifier registers here and emits the routing pair. the handler moves the
	// only state the region renders, then answers `.refresh` — the server
	// re-renders this page in the same session, diffs it against that session's
	// baseline under the default coarse policy (the outermost moved region — the
	// page-region wrapper around the body — ships whole), and the engine's
	// afterPatch funnel restores focus, scroll and draft inside the patch.
	let refreshButton = Button("Refresh this page", id: BehaviourRegion.refresh.idToken, type: .button)
		.testHook(BehaviourRegion.refresh)
		.control(target: BehaviourRegion.refresh) { _ in
			store.commit { $0.refreshes += 1 }
			return .refresh
		}
		.markup.html
	// the page-level refresh: the same `.refresh` outcome from a control whose
	// state renders OUTSIDE every region, so the differ cannot express the
	// change as a region patch and answers with the whole page region instead.
	let pageRefreshButton = Button("Refresh the whole page", id: BehaviourRegion.pageRefresh.idToken, type: .button)
		.testHook(BehaviourRegion.pageRefresh)
		.control(target: BehaviourRegion.pageRefresh) { _ in
			store.commit { $0.pageRefreshes += 1 }
			return .refresh
		}
		.markup.html
	// the upload fixture: three typed destinations against one contract route,
	// so the probe can prove the destination travelled (the server echoes the
	// composed path it received) and that one engine transport serves every
	// zone. the third zone carries a name template and is uploaded to twice,
	// so the region can show two composed paths from the same zone.
	//
	// a zone's `id:` is its **component** id — the routing key its
	// `upload-complete` event names — not an element id, so it stays readable
	// exactly like the `data-component-id` its markup carries.
	let zoneA = WebUIDropZone(
		"Drop a file here", hint: "attachments", destination: .attachments,
		route: "/upload/contract", id: "fx-upload-a"
	).markup.html
	let zoneB = WebUIDropZone(
		"Drop a file here", hint: "docs", destination: .folder(path: "docs"),
		route: "/upload/contract", id: "fx-upload-b"
	).markup.html
	let zoneC = WebUIDropZone(
		"Drop a file here", hint: "docs, templated {name}-{seq}-{ts}.{ext}",
		destination: .folder(path: "docs"),
		route: "/upload/contract", id: "fx-upload-c",
		nameTemplate: UploadNameTemplate(template: "{name}-{seq}-{ts}.{ext}")
	).markup.html
	var refreshLines = ""
	for i in 0..<30 {
		refreshLines += "<p>refresh line \(i + 1)</p>"
	}
	var readerLines = ""
	for i in 0..<24 {
		readerLines += "<p>reader line \(i + 1)</p>"
	}
	let drawerToggle = DrawerToggleButton(
		"Open the drawer",
		id: BehaviourRegion.fxDrawerOpen.idToken,
		target: BehaviourRegion.fxDrawer,
		ariaLabel: "Open the drawer",
		onOpen: { _ in
			store.commit { $0.drawerOpen = true }
			return .refresh
		}
	).testHook(BehaviourRegion.fxDrawerOpen)
	let nativeDrawerToggle = DrawerToggleButton(
		"Open native drawer",
		id: BehaviourRegion.fxNativeDrawerOpen.idToken,
		target: BehaviourRegion.fxNativeDrawer,
		ariaLabel: "Open native drawer"
	).testHook(BehaviourRegion.fxNativeDrawerOpen)
	let drawerSection = drawer ? """
	<section class="fx-sec" id="\(BehaviourRegion.fxDrawerHost.idToken)" data-testid="\(BehaviourRegion.fxDrawerHost.testID)"><h2>drawer · native modal dialog</h2>
	<p class="fx-muted">the open control is a <code>DrawerToggleButton(onOpen:)</code> — the server open door: its wired click re-renders the page with the <code>Drawer</code> (presence = open), a native modal <code>&lt;dialog data-dialog&gt;</code> the WA-10 bridge promotes with <code>showModal()</code>. the browser owns the top layer, the inert background, <code>Escape</code>, the backdrop and the focus return; the close control is a <code>form method="dialog"</code> submit, and every close path fires the one declared close event whose handler removes the drawer.</p>
	<div class="fx-row">\(drawerToggle.markup.html)<p id="\(BehaviourRegion.fxDrawerState.idToken)" data-testid="\(BehaviourRegion.fxDrawerState.testID)" class="fx-muted">drawer: \(state.drawerOpen ? "open" : "closed")</p></div>
	<p class="fx-muted">the native invoker door: a <code>DrawerToggleButton</code> without <code>onOpen</code> carries <code>commandfor</code> and <code>command="show-modal"</code> for the always-rendered drawer below. the bridge treats a dialog a <code>[commandfor]</code> control names as command-managed — it is closed at load and the invoker opens it modally; <code>Escape</code> closes it, the declared close event fires, and focus returns to the invoker.</p>
	<div class="fx-row">\(nativeDrawerToggle.markup.html)<p id="\(BehaviourRegion.fxNativeDrawerState.idToken)" data-testid="\(BehaviourRegion.fxNativeDrawerState.testID)" class="fx-muted">native closes: \(state.nativeDrawerCloses)</p></div>
	</section>
	""" : ""
	// the `.popover(isPresented:)` modifier's native panel, on its own variant so
	// the always-open panel never joins the main page's popover census.
	let nativePopoverSection = popover ? """
	<section class="fx-sec" id="\(BehaviourRegion.fxNativeSlot.idToken)" data-testid="\(BehaviourRegion.fxNativeSlot.testID)"><h2>popover · the native panel</h2>
	<p class="fx-muted">the <code>.popover(isPresented:)</code> modifier: the wrapped button is the trigger (<code>popovertarget</code> names the panel) and the panel is a native <code>&lt;div popover data-popover&gt;</code>. the browser owns the top layer, light dismiss and <code>Escape</code>.</p>
	\(behaviourNativePopoverHTML())
	</section>
	""" : ""
	// the headless primitives, rendered class-free: the five zero-css-opinion
	// shapes plus the drawer control pair. `designer/browser-smoke.mjs`'s
	// headless group is the reader — it asserts the aria contract and the
	// engine-written state, never the bytes, so the region carries no handlers
	// and no state.
	//
	// the section is `hidden` on purpose: an always-visible `Dialog` overlay over
	// a page's real content is noise, and the bind pass still runs inside a
	// hidden subtree — roving still stamps one tab stop, every aria attribute is
	// present, and `data-focus-into` still names a live element. the `Menu` and
	// `Popover` roots render closed (no server-open marker), so the boot
	// bridge leaves them shut.
	let headlessDialog = Dialog(
		id: BehaviourRegion.hxDialog,
		overlayClass: nil,
		cardClass: nil,
		initialFocusID: BehaviourRegion.hxDialogField.idToken
	) { title in
		Element(.h2, [.id(title)]) { Text("Headless dialog") }
		Input(id: BehaviourRegion.hxDialogField.idToken).testHook(BehaviourRegion.hxDialogField)
	}.markup.html
	let headlessMenu = Menu(id: BehaviourRegion.hxMenu.idToken) {
		Element(.button, [.type("button")]) { Text("One") }
		Element(.button, [.type("button")]) { Text("Two") }
		Element(.button, [.type("button")]) { Text("Three") }
	}.testHook(BehaviourRegion.hxMenu).markup.html
	let headlessSwitch = Toggle(id: BehaviourRegion.hxSwitch.idToken, isOn: true, ariaLabel: "Headless switch")
		.testHook(BehaviourRegion.hxSwitch).markup.html
	let headlessPopover = Popover(id: BehaviourRegion.hxPopover.idToken, openSerial: nil) {
		Paragraph("popover body")
	}.testHook(BehaviourRegion.hxPopover).markup.html
	let headlessUpload = UploadZone(id: BehaviourRegion.hxUpload.idToken, destination: .attachments, route: "/upload") {
		Element(.span, []) { Text("drop here") }
	}.testHook(BehaviourRegion.hxUpload).markup.html
	let headlessDrawerControls =
		DrawerToggleButton("Menu", id: BehaviourRegion.hxDrawerToggle.idToken, target: BehaviourRegion.hxDrawer, ariaLabel: "Open drawer")
		.testHook(BehaviourRegion.hxDrawerToggle).markup.html
		+ DrawerScrim(id: BehaviourRegion.hxDrawerScrim.idToken, target: BehaviourRegion.hxDrawer)
		.testHook(BehaviourRegion.hxDrawerScrim).markup.html
	let headlessRegion = """
	<section class="fx-sec" id="\(BehaviourRegion.fxHeadless.idToken)" data-testid="\(BehaviourRegion.fxHeadless.testID)" hidden><h2>headless primitives</h2>
	<p class="fx-muted">the five zero-css-opinion primitives and the drawer pair, rendered with no classes at all. the section is hidden so the primitives' layout never disturbs the page this fixture probes; every semantic below it is live.</p>
	\(headlessDialog)
	\(headlessMenu)
	\(headlessSwitch)
	\(headlessPopover)
	\(headlessUpload)
	\(headlessDrawerControls)
	</section>
	"""
	// two single-purpose pages for the boot half of the focus binders: one where
	// the marker is already rendered at load (the caret-at-end row), one where a
	// live field inside the region holds focus before the extension binds (the
	// never-yank row). separate pages, because each needs the boot focus to
	// itself.
	let bootBody: String = boot == "appear" ? """
	<main class="fx">
	<h1>Focus on appear, at boot</h1>
	<p class="fx-muted">the composer is already rendered: the bind pass puts focus and the caret at the end while nothing else holds it.</p>
	<textarea id="\(BehaviourRegion.fxBootComposer.idToken)" data-testid="\(BehaviourRegion.fxBootComposer.testID)" rows="2" aria-label="boot composer"\(foldedAttribute(FocusOnAppear()))>boot text</textarea>
	</main>
	""" : (boot == "keep" ? """
	<main class="fx">
	<h1>Focus into, a live field</h1>
	<p class="fx-muted">the probe parks the caret in the field inside the region <em>before</em> the extension binds (its fetch is held); the binder must leave it there.</p>
	<div id="\(BehaviourRegion.fxIntoKeep.idToken)" data-testid="\(BehaviourRegion.fxIntoKeep.testID)" class="fx-layer"\(foldedAttribute(FocusInto(id: BehaviourRegion.fxIntoKeepB)))><input id="\(BehaviourRegion.fxIntoKeepA.idToken)" data-testid="\(BehaviourRegion.fxIntoKeepA.testID)" type="text" aria-label="live field" value="live"><input id="\(BehaviourRegion.fxIntoKeepB.idToken)" data-testid="\(BehaviourRegion.fxIntoKeepB.testID)" type="text" aria-label="target field" value="target"></div>
	</main>
	""" : "")
	let mainBody = bareReader ? """
	<main class="fx">
	<h1>Reading keys, bare</h1>
	<p class="fx-muted">the same reader on a page that renders no layer at all: with no layer open, Escape returns it to the live tail.</p>
	<div id="\(BehaviourRegion.reader.idToken)" data-testid="\(BehaviourRegion.reader.testID)" class="fx-reader" tabindex="0" aria-label="reader"\(foldedAttribute(ReadingKeys()))>\(readerLines)</div>
	</main>
	""" : """
	<main class="fx">
	<h1>Behavior fixture</h1>
	<p class="fx-muted">Every attribute in the register, on one page, driven by <code>designer/behaviour-probe.mjs</code>.</p>

	<nav id="\(BehaviourRegion.spyNav.idToken)" data-testid="\(BehaviourRegion.spyNav.testID)" class="fx-nav" aria-label="Sections"><a id="\(BehaviourRegion.spyLinkA.idToken)" data-testid="\(BehaviourRegion.spyLinkA.testID)" href="#\(BehaviourRegion.secA.idToken)">Section A</a><a id="\(BehaviourRegion.spyLinkB.idToken)" data-testid="\(BehaviourRegion.spyLinkB.testID)" href="#\(BehaviourRegion.secB.idToken)">Section B</a><a id="\(BehaviourRegion.spyLinkC.idToken)" data-testid="\(BehaviourRegion.spyLinkC.testID)" href="#\(BehaviourRegion.secC.idToken)">Section C</a></nav>

	<div id="\(BehaviourRegion.spy.idToken)" data-testid="\(BehaviourRegion.spy.testID)"\(foldedAttribute(Scrollspy())) class="fx-spy">
	<section id="\(BehaviourRegion.secA.idToken)" data-testid="\(BehaviourRegion.secA.testID)" class="fx-sec"><h2>Section A</h2><p class="fx-muted">scrollspy marks this link while A is in view</p></section>
	<section id="\(BehaviourRegion.secB.idToken)" data-testid="\(BehaviourRegion.secB.testID)" class="fx-sec"><h2>Section B</h2><p class="fx-muted">scrollspy marks this link while B is in view</p></section>
	<section id="\(BehaviourRegion.secC.idToken)" data-testid="\(BehaviourRegion.secC.testID)" class="fx-sec"><h2>Section C</h2><p class="fx-muted">scrollspy marks this link while C is in view</p></section>
	</div>

	<section class="fx-sec"><h2>scroll follow · scroll key · disclosure · focus return</h2>
	<div class="fx-row"><button id="\(BehaviourRegion.patch.idToken)" data-testid="\(BehaviourRegion.patch.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-patch").value)" data-event="click">Grow feed</button><button id="\(BehaviourRegion.stream.idToken)" data-testid="\(BehaviourRegion.stream.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-stream").value)" data-event="click">Stream a line</button><button id="\(BehaviourRegion.toTarget.idToken)" data-testid="\(BehaviourRegion.toTarget.testID)" type="button"\(foldedAttribute(ScrollTo(id: BehaviourRegion.scrollTarget)))>Jump to the marker</button><button id="\(BehaviourRegion.toTop.idToken)" data-testid="\(BehaviourRegion.toTop.testID)" type="button"\(foldedAttribute(ScrollTo(id: "")))>Back to the document top</button></div>
	\(behaviourFeedHTML(state))
	<div class="fx-row"><button id="\(BehaviourRegion.toFeed.idToken)" data-testid="\(BehaviourRegion.toFeed.testID)" type="button"\(foldedAttribute(ScrollTo(id: BehaviourRegion.feed)))>Jump to the feed</button></div>
	<div id="\(BehaviourRegion.followOff.idToken)" data-testid="\(BehaviourRegion.followOff.testID)"\(followOff) class="fx-thread" aria-label="not followed"><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p></div>
	<input id="\(BehaviourRegion.draft.idToken)" data-testid="\(BehaviourRegion.draft.testID)" type="text" aria-label="draft" placeholder="draft"\(foldedAttribute(DraftIdentity(key: BehaviourStoreKey.note)))>
	</section>

	<section class="fx-sec"><h2>reading keys</h2>
	<p class="fx-muted">focus the reader, then use ArrowUp/PageUp/Home/End; Escape returns to the live tail unless a layer is open.</p>
	<div id="\(BehaviourRegion.reader.idToken)" data-testid="\(BehaviourRegion.reader.testID)" class="fx-reader" tabindex="0" aria-label="reader"\(foldedAttribute(ReadingKeys()))>\(readerLines)</div>
	</section>

	<section class="fx-sec"><h2>selection quote</h2>
	<p class="fx-muted">select a phrase inside the paragraph below; the floating pill names itself from the attribute and sends the selection to the region's component.</p>
	<p id="\(BehaviourRegion.fxSqText.idToken)" data-testid="\(BehaviourRegion.fxSqText.testID)" class="fx-muted"\(foldedAttribute(SelectionQuote(component: ComponentID(seed: "fx-sq"))))>The quick brown fox jumps over the lazy dog.</p>
	</section>

	<section class="fx-sec"><h2>page-level refresh</h2>
	<p class="fx-muted">the control below is a <code>.control</code> whose handler returns <code>.refresh</code> too, but the state it moves renders <em>outside</em> every <code>data-component-id</code> region: the differ cannot express that change as a region patch, so the server ships the whole page region — as a fragment with no document head.</p>
	<div class="fx-row">\(pageRefreshButton)</div>
	<p id="\(BehaviourRegion.pageRefreshCount.idToken)" data-testid="\(BehaviourRegion.pageRefreshCount.testID)" class="fx-muted">page refreshes: \(state.pageRefreshes)</p>
	</section>

	<section class="fx-sec" id="\(BehaviourRegion.fxRefreshRegion.idToken)" data-testid="\(BehaviourRegion.fxRefreshRegion.testID)" data-component-id="\(ComponentID(seed: "fx-refresh-region").value)"><h2>refresh contract</h2>
	<p class="fx-muted">the button below is a <code>.control</code> whose handler returns <code>.refresh</code>: the server re-renders this page and patches only this region, then the engine's afterPatch funnel restores focus, scroll and draft inside it.</p>
	<div class="fx-row">\(refreshButton)</div>
	<div id="\(BehaviourRegion.refreshFocus.idToken)" data-testid="\(BehaviourRegion.refreshFocus.testID)"\(foldedAttribute(FocusReturn(id: BehaviourRegion.refreshSearch))) class="fx-focus"><a id="\(BehaviourRegion.refreshLink.idToken)" data-testid="\(BehaviourRegion.refreshLink.testID)" href="#\(BehaviourRegion.fxRefreshRegion.idToken)">a link inside the refreshed region</a><input id="\(BehaviourRegion.refreshSearch.idToken)" data-testid="\(BehaviourRegion.refreshSearch.testID)" type="search" aria-label="search the refreshed region" placeholder="search"></div>
	<div id="\(BehaviourRegion.refreshThread.idToken)" data-testid="\(BehaviourRegion.refreshThread.testID)"\(foldedAttribute(ScrollKey(key: BehaviourStoreKey.refreshThread))) class="fx-thread" aria-label="refresh thread">\(refreshLines)</div>
	<form id="\(BehaviourRegion.refreshDraftForm.idToken)" data-testid="\(BehaviourRegion.refreshDraftForm.testID)" class="fx-row" data-component-id="\(ComponentID(seed: "fx-refresh-draft").value)" data-event="submit"><input id="\(BehaviourRegion.refreshDraft.idToken)" data-testid="\(BehaviourRegion.refreshDraft.testID)" type="text" aria-label="refresh draft" placeholder="draft"\(foldedAttribute(DraftIdentity(key: BehaviourStoreKey.refreshDraft)))></form>
	<p id="\(BehaviourRegion.refreshCount.idToken)" data-testid="\(BehaviourRegion.refreshCount.testID)" class="fx-muted">refreshes: \(state.refreshes)</p>
	</section>

	<section class="fx-sec"><h2>popover panels</h2>
	<div class="fx-row"><button id="\(BehaviourRegion.openA.idToken)" data-testid="\(BehaviourRegion.openA.testID)" type="button" data-component-id="\(ComponentID(seed: "fx-open-a").value)" data-event="click">Open layer A</button><div id="\(BehaviourRegion.outside.idToken)" data-testid="\(BehaviourRegion.outside.testID)" class="fx-muted">click here to close the top layer</div></div>
	<div id="\(BehaviourRegion.layers.idToken)" data-testid="\(BehaviourRegion.layers.testID)" class="fx-layers"></div>
	</section>

	<section class="fx-sec"><h2>popover · one-render latch</h2>
	<p class="fx-muted">the trigger's click reaches the server, which arms a latch; the render that answers consumes it, so the <code>Popover</code> panel is open for exactly one render — the bare <code>data-popover</code> marker has the boot bridge call <code>showPopover()</code> after the patch. Escape and an outside click light-dismiss it natively, and a later render ships it closed.</p>
	\(behaviourPopoversHTML(state, latch: latched))
	</section>

	\(behaviourDialogRegionHTML(state))

	\(behaviourDialog2RegionHTML(state))

	\(behaviourT26HTML(state))

	\(behaviourSeedHTML(state))

	<section class="fx-sec"><h2>reorder</h2>
	<ul id="\(BehaviourRegion.reorder.idToken)" data-testid="\(BehaviourRegion.reorder.testID)" class="fx-list"\(foldedAttribute(Reorder(target: BehaviourRegion.orderInput)))><li id="\(BehaviourRegion.itemA.idToken)" data-testid="\(BehaviourRegion.itemA.testID)">item a</li><li id="\(BehaviourRegion.itemB.idToken)" data-testid="\(BehaviourRegion.itemB.testID)">item b</li><li id="\(BehaviourRegion.itemC.idToken)" data-testid="\(BehaviourRegion.itemC.testID)">item c</li></ul>
	<input id="\(BehaviourRegion.orderInput.idToken)" data-testid="\(BehaviourRegion.orderInput.testID)" type="hidden" name="order" value="">
	<p id="\(BehaviourRegion.orderOut.idToken)" data-testid="\(BehaviourRegion.orderOut.testID)" class="fx-muted">order: (none)</p>
	</section>

	<section class="fx-sec"><h2>clipboard</h2>
	<div class="fx-row"><button id="\(BehaviourRegion.copyText.idToken)" data-testid="\(BehaviourRegion.copyText.testID)" type="button"\(foldedAttribute(Clipboard(text: "pinned text")))>Copy the pinned text</button><button id="\(BehaviourRegion.copyEmpty.idToken)" data-testid="\(BehaviourRegion.copyEmpty.testID)" type="button"\(foldedAttribute(Clipboard()))>Copy me</button><button id="\(BehaviourRegion.copyFail.idToken)" data-testid="\(BehaviourRegion.copyFail.testID)" type="button"\(foldedAttribute(Clipboard(text: "unreachable")))>Copy with a refusing clipboard</button><button id="\(BehaviourRegion.copyNocb.idToken)" data-testid="\(BehaviourRegion.copyNocb.testID)" type="button"\(foldedAttribute(Clipboard(text: "unreachable too")))>Copy with no clipboard API</button></div>
	<details id="\(BehaviourRegion.fxCopyDetails.idToken)" data-testid="\(BehaviourRegion.fxCopyDetails.testID)" class="fx-details"><summary id="\(BehaviourRegion.fxCopySummary.idToken)" data-testid="\(BehaviourRegion.fxCopySummary.testID)">a disclosure holding a copy control<button id="\(BehaviourRegion.copyInSummary.idToken)" data-testid="\(BehaviourRegion.copyInSummary.testID)" type="button" class="fx-row"\(foldedAttribute(Clipboard(text: "in summary")))>Copy inside a summary</button></summary><p class="fx-muted">the copy control's activation does not also toggle this disclosure.</p></details>
	</section>

	<section class="fx-sec"><h2>table · server sort + filter</h2>
	\(behaviourTableHTML(state))
	</section>

	<section class="fx-sec"><h2>skip target</h2>
	<div class="fx-row"><a id="\(BehaviourRegion.skip.idToken)" data-testid="\(BehaviourRegion.skip.testID)" href="#\(BehaviourRegion.skipTarget.idToken)"\(foldedAttribute(SkipTarget(id: BehaviourRegion.skipTarget)))>Skip to the content</a></div>
	<div id="\(BehaviourRegion.skipTarget.idToken)" data-testid="\(BehaviourRegion.skipTarget.testID)" class="fx-muted">the skip target: focus lands here, and the engine adds tabindex when it is absent.</div>
	</section>

	<section class="fx-sec"><h2>ticking labels</h2>
	<p><span id="\(BehaviourRegion.rel1.idToken)" data-testid="\(BehaviourRegion.rel1.testID)"\(foldedAttribute(TickingLabel(epochMilliseconds: now - 30_000)))>-</span>
	<span id="\(BehaviourRegion.rel2.idToken)" data-testid="\(BehaviourRegion.rel2.testID)"\(foldedAttribute(TickingLabel(epochMilliseconds: now - 300_000)))>-</span>
	<span id="\(BehaviourRegion.rel3.idToken)" data-testid="\(BehaviourRegion.rel3.testID)"\(foldedAttribute(TickingLabel(epochMilliseconds: now - 10_800_000)))>-</span>
	<span id="\(BehaviourRegion.rel4.idToken)" data-testid="\(BehaviourRegion.rel4.testID)"\(foldedAttribute(TickingLabel(epochMilliseconds: now - 172_800_000)))>-</span>
	<span id="\(BehaviourRegion.rel5.idToken)" data-testid="\(BehaviourRegion.rel5.testID)"\(foldedAttribute(TickingLabel(epochMilliseconds: 1_577_880_000_000)))>-</span></p>
	<p><span id="\(BehaviourRegion.elapsed.idToken)" data-testid="\(BehaviourRegion.elapsed.testID)"\(foldedAttribute(ElapsedClock(startedMilliseconds: now - 125_000)))>-</span></p>
	</section>

	<section class="fx-sec"><h2>inline edit</h2>
	\(behaviourInlineSectionHTML(state, store: store))
	</section>

	<section class="fx-sec"><h2>roving</h2>
	<div id="\(BehaviourRegion.roving.idToken)" data-testid="\(BehaviourRegion.roving.testID)"\(foldedAttribute(Roving())) class="fx-roving" role="toolbar" aria-label="Letters"><button id="\(BehaviourRegion.rov1.idToken)" data-testid="\(BehaviourRegion.rov1.testID)" type="button">1</button><button id="\(BehaviourRegion.rov2.idToken)" data-testid="\(BehaviourRegion.rov2.testID)" type="button">2</button><button id="\(BehaviourRegion.rov3.idToken)" data-testid="\(BehaviourRegion.rov3.testID)" type="button">3</button></div>
	</section>

	\(behaviourRovingBucketHTML(state))

	\(behaviourComboSectionHTML(state, store: store))

	\(behaviourFilterSectionHTML(state, store: store))

	\(behaviourSlashSectionHTML(state, store: store))

	\(behaviourSlash2SectionHTML(state, store: store))

	\(behaviourModalReturnHTML(state))

	\(behaviourIntoHTML(state))

	\(behaviourAppearHTML(state))

	\(behaviourClearHTML(state))

	<section class="fx-sec" id="\(BehaviourRegion.fxActionHost.idToken)" data-testid="\(BehaviourRegion.fxActionHost.testID)"><h2>typed action · ancestor action key</h2>
	<p class="fx-muted">the rows carry only <code>data-action</code> and register nothing; the engine resolves the nearest one inside the container's boundary into <code>actionKey</code> on the event payload, and the container's <code>.onAction</code> decodes it into a typed value.</p>
	\(behaviourActionMenuHTML(state, store: store))
	</section>

	\(drawerSection)

	\(nativePopoverSection)

	<section class="fx-sec"><h2>form semantics</h2>
	<form id="\(BehaviourRegion.submitForm.idToken)" data-testid="\(BehaviourRegion.submitForm.testID)" class="fx-form" data-component-id="\(ComponentID(seed: "fx-submit").value)" data-event="submit">
	<p>\(behaviourSubmitFieldHTML(state))</p>
	<p><textarea id="\(BehaviourRegion.submitArea.idToken)" data-testid="\(BehaviourRegion.submitArea.testID)" name="body" rows="2" aria-label="body"\(foldedAttribute(SubmitOnEnter()))></textarea></p>
	<p><textarea id="\(BehaviourRegion.submitPlain.idToken)" data-testid="\(BehaviourRegion.submitPlain.testID)" name="plain" rows="2" aria-label="plain submit"\(foldedAttribute(SubmitOnEnter(mode: .plain)))></textarea></p>
	<p><textarea id="\(BehaviourRegion.submitMeta.idToken)" data-testid="\(BehaviourRegion.submitMeta.testID)" name="meta" rows="2" aria-label="meta submit"\(foldedAttribute(SubmitOnEnter(mode: .meta)))></textarea></p>
	<p><input id="\(BehaviourRegion.submitExempt.idToken)" data-testid="\(BehaviourRegion.submitExempt.testID)" name="x" type="text" aria-label="exempt" placeholder="enter stays here"\(foldedAttribute(SubmitOnEnter())) data-prevent-enter="false"></p>
	<p id="\(BehaviourRegion.submitOut.idToken)" data-testid="\(BehaviourRegion.submitOut.testID)" class="fx-muted">last: \(htmlEscape(state.last))</p>
	<p id="\(BehaviourRegion.submitMetaOut.idToken)" data-testid="\(BehaviourRegion.submitMetaOut.testID)" class="fx-muted">meta: \(htmlEscape(state.lastMeta))</p>
	</form>
	<textarea id="\(BehaviourRegion.grow.idToken)" data-testid="\(BehaviourRegion.grow.testID)" rows="1" aria-label="grow"\(foldedAttribute(Autogrow()))></textarea>
	<p><input id="\(BehaviourRegion.clamp.idToken)" data-testid="\(BehaviourRegion.clamp.testID)" type="number" value="5" aria-label="clamp"\(foldedAttribute(NumberClamp(min: 1, max: 10)))></p>
	</section>

	<section class="fx-sec" id="\(BehaviourRegion.fxUpload.idToken)" data-testid="\(BehaviourRegion.fxUpload.testID)" data-component-id="\(ComponentID(seed: "fx-upload").value)"><h2>upload contract</h2>
	<p class="fx-muted">each zone posts to <code>/upload/contract</code> through the engine's XHR transport; the engine composes <code>&lt;destination&gt;/&lt;name&gt;</code> into <code>X-Upload-Path</code>, and the route echoes the path it received. the handler answers <code>.refresh</code>.</p>
	<div class="fx-upload-zone">\(zoneA)</div>
	<div class="fx-upload-zone">\(zoneB)</div>
	<div class="fx-upload-zone">\(zoneC)</div>
	<p id="\(BehaviourRegion.uploadOutA.idToken)" data-testid="\(BehaviourRegion.uploadOutA.testID)" class="fx-muted">attachments: \(htmlEscape(state.upload(zone: "a")))</p>
	<p id="\(BehaviourRegion.uploadOutB.idToken)" data-testid="\(BehaviourRegion.uploadOutB.testID)" class="fx-muted">docs: \(htmlEscape(state.upload(zone: "b")))</p>
	<p id="\(BehaviourRegion.uploadOutC1.idToken)" data-testid="\(BehaviourRegion.uploadOutC1.testID)" class="fx-muted">templated 1: \(htmlEscape(state.templatedUpload(0)))</p>
	<p id="\(BehaviourRegion.uploadOutC2.idToken)" data-testid="\(BehaviourRegion.uploadOutC2.testID)" class="fx-muted">templated 2: \(htmlEscape(state.templatedUpload(1)))</p>
	</section>

	<section class="fx-sec"><h2>theme choice</h2>
	<div class="fx-row"><button id="\(BehaviourRegion.themeSystem.idToken)" data-testid="\(BehaviourRegion.themeSystem.testID)" type="button"\(foldedAttribute(ThemeChoice(mode: .system)))>System</button><button id="\(BehaviourRegion.themeDark.idToken)" data-testid="\(BehaviourRegion.themeDark.testID)" type="button"\(foldedAttribute(ThemeChoice(mode: .dark)))>Dark</button><button id="\(BehaviourRegion.themeLight.idToken)" data-testid="\(BehaviourRegion.themeLight.testID)" type="button"\(foldedAttribute(ThemeChoice(mode: .light)))>Light</button></div>
	</section>

	<div id="\(BehaviourRegion.scrollTarget.idToken)" data-testid="\(BehaviourRegion.scrollTarget.testID)" class="fx-sec"><h2>The scroll marker</h2><p class="fx-muted">data-scroll-to lands here.</p></div>

	<section class="fx-sec"><h2>island inertness</h2>
	<p class="fx-muted">the region below is island-mounted; a behavior inside it must stay inert.</p>
	<div id="\(BehaviourRegion.fxIsland.idToken)" data-testid="\(BehaviourRegion.fxIsland.testID)" data-webui-island="behaviour-island" data-webui-args='{}'>
	<div id="\(BehaviourRegion.islandFollow.idToken)" data-testid="\(BehaviourRegion.islandFollow.testID)"\(foldedAttribute(ScrollFollow())) class="fx-thread" aria-label="island scroller"><p>island 1</p><p>island 2</p><p>island 3</p><p>island 4</p><p>island 5</p><p>island 6</p><p>island 7</p><p>island 8</p><p>island 9</p><p>island 10</p><p>island 11</p><p>island 12</p></div>
	</div>
	</section>

	\(headlessRegion)
	</main>
	"""
	return bootBody.isEmpty ? mainBody : bootBody
}

// MARK: - the page

/// `/behaviour` as a `WebPage`: the request's query picks the probe's variant,
/// and one process-wide store holds the fixture's state. the handlers register
/// from inside the render pass (`BehaviourFixtureHandlers`), so a re-render
/// re-registers them under the same ids — no manual router or session bookkeeping
/// in this file.
struct BehaviourFixturePage: WebPage {
	/// the fixture's state belongs to the process: the probe loads variants of
	/// one page and expects the counters it moved to stay moved.
	static let store = Store(BehaviourFixtureState())

	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		let drawer = request.query["drawer"] == "1"
		let body = try behaviourFixtureBody(
			store: store,
			bareReader: request.query["bare"] == "reader",
			drawer: drawer,
			popover: request.query["popover"] == "1",
			boot: request.query["boot"] ?? ""
		)
		return WebUIDocument(
			title: "Behavior fixture",
			body: {
				// every behaviour page carries the patchable root, so a whole-page
				// refresh has an element to receive the bytes: the server names it
				// `WebUIServer.pageRegion`, and both spellings (the typed token and
				// the legacy string) are read back by the server.
				Div(id: WebUIServer.pageRegion) {
					Raw(.trusted(body))
					// the drawer is a native modal <dialog>: it renders inside the
					// page render pass (so its onDismiss registers the one declared
					// close event), and only while the server state says open — the
					// bridge promotes it with showModal() on the patch that lands it.
					if drawer, store.read().drawerOpen {
						let closeID = BehaviourRegion.fxDrawer.token.child("drawer.close").domID
						Drawer(
							target: BehaviourRegion.fxDrawer,
							title: "fx drawer",
							class: ClassName(SheetClass.drawer.css + " drawer--right"),
							style: .drawer,
							onDismiss: { event in
								// the dialog root carries the declared pair, so a click
								// inside its content routes here too; only the declared
								// close target (the bridge's close event) closes it.
								guard event.targetID == closeID else { return .fragments([]) }
								store.commit { $0.drawerOpen = false }
								return .refresh
							}
						) {
							Text("drawer body")
						}
						.testHook(BehaviourRegion.fxDrawer)
					}
					// the native-invoker drawer: rendered beside its `onOpen: nil`
					// toggle for the whole surface. the toggle's `commandfor` makes
					// the dialog command-managed, so the bridge leaves it closed
					// until the invoker opens it; the declared close event only
					// bumps the server readout.
					if drawer {
						let nativeCloseID = BehaviourRegion.fxNativeDrawer.token.child("drawer.close").domID
						Drawer(
							target: BehaviourRegion.fxNativeDrawer,
							title: "native drawer",
							class: ClassName(SheetClass.drawer.css + " drawer--right"),
							style: .drawer,
							onDismiss: { event in
								guard event.targetID == nativeCloseID else { return .fragments([]) }
								store.commit { $0.nativeDrawerCloses += 1 }
								let count = store.read().nativeDrawerCloses
								return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxNativeDrawerState) {
									Raw(.trusted("<p id=\"\(BehaviourRegion.fxNativeDrawerState.idToken)\" data-testid=\"\(BehaviourRegion.fxNativeDrawerState.testID)\" class=\"fx-muted\">native closes: \(count)</p>"))
								})])
							}
						) {
							Text("native drawer body")
						}
						.testHook(BehaviourRegion.fxNativeDrawer)
					}
					BehaviourFixtureHandlers(store: store)
				}
			},
			head: behaviourFixtureStyle,
			clientMode: ClientBoot(config: RuntimeConfig(
				renderToken: runtime.renderToken,
				capabilities: ["behaviour-island"]
			))
		)
	}
}

// MARK: - the handlers

/// registers the fixture's outcome handlers into the ambient render pass,
/// emitting no markup. every handler answers with a fragment or a `.refresh`, so
/// the client consequences that need a round trip (a dismiss close, a save, a
/// submit) are driven by the same wire path a real page uses — nothing is faked
/// client-side.
struct BehaviourFixtureHandlers: View {
	let store: Store<BehaviourFixtureState>

	func render(into buffer: inout HTMLBuffer) {
		guard var context = RenderContext.current else { return }

		context.register(outcome: { _ in
			store.commit { $0.feed += 1 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.feed) { Raw(.trusted(behaviourFeedHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-patch"))
		// the streamed-delta fixture: one text op per click, never a replace —
		// the patch kind `capture()`'s follow loop has to see.
		context.register(outcome: { _ in
			let text = try store.mutate { $0.appendStreamLine() }
			return .fragments([FragmentUpdate(FragmentPatch.text(BehaviourRegion.feedTail, text))])
		}, for: ComponentID(seed: "fx-stream"))
		context.register(outcome: { _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.layers) { Raw(.trusted(behaviourLayerAHTML())) })])
		}, for: ComponentID(seed: "fx-open-a"))
		context.register(outcome: { _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.layers) { Raw(.trusted(behaviourLayerBHTML())) })])
		}, for: ComponentID(seed: "fx-open-b"))
		// the server-armed popover: each trigger counts itself, arms the one
		// shared latch and answers with a patch of the slot. the render inside
		// `behaviourPopoversHTML` consumes the latch, so a click the browser
		// suppressed leaves the panel closed for every later render.
		context.register(outcome: { _ in
			store.commit { $0.armPopover("a") }
			let latch = try store.mutate { $0.takePopover() }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxPopSlot) { Raw(.trusted(behaviourPopoversHTML(store.read(), latch: latch))) })])
		}, for: ComponentID(seed: "fx-pop-a"))
		context.register(outcome: { _ in
			store.commit { $0.armPopover("b") }
			let latch = try store.mutate { $0.takePopover() }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxPopSlot) { Raw(.trusted(behaviourPopoversHTML(store.read(), latch: latch))) })])
		}, for: ComponentID(seed: "fx-pop-b"))
		// the popover slot's own close control: consumes no latch and re-renders
		// the slot with both panels shut, so no server-open marker is left behind
		// for a later patch to re-show.
		context.register(outcome: { _ in
			let latch = try store.mutate { $0.takePopover() }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxPopSlot) { Raw(.trusted(behaviourPopoversHTML(store.read(), latch: latch))) })])
		}, for: ComponentID(seed: "fx-pop-close"))
		context.register(outcome: { _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.layerA) { Raw(.trusted("")) })])
		}, for: ComponentID(seed: "fx-close-a"))
		context.register(outcome: { _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.layerB) { Raw(.trusted("")) })])
		}, for: ComponentID(seed: "fx-close-b"))
		// the round-trip dialog: open and close are both patches of the region
		// holding it, so the removal path — not Escape — returns focus to the
		// opener the close control names.
		context.register(outcome: { _ in
			store.commit { $0.dialogOpen = true }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxDialogRegion) { Raw(.trusted(behaviourDialogRegionHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-dialog-open"))
		context.register(outcome: { _ in
			store.commit { $0.dialogOpen = false }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxDialogRegion) { Raw(.trusted(behaviourDialogRegionHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-dialog-close"))
		// the empty-fragment dialog: open re-renders its host, close removes the
		// dialog element itself — a patch with no changed node.
		context.register(outcome: { _ in
			store.commit { $0.dialog2Open = true }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxDialog2Host) { Raw(.trusted(behaviourDialog2RegionHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-dialog2-open"))
		context.register(outcome: { _ in
			store.commit { $0.dialog2Open = false }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxDialog2) { Raw(.trusted("")) })])
		}, for: ComponentID(seed: "fx-dialog2-close"))
		// T26: the clicked button's own answer replaces the region holding it.
		context.register(outcome: { _ in
			store.commit { $0.t26 += 1 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.t26Region) { Raw(.trusted(behaviourT26HTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-t26"))
		// the seeded draft: the switch changes the identity (and the seed with
		// it), the re-patch re-renders the same identity — both replace the region.
		context.register(outcome: { _ in
			store.commit { $0.switchDraftIdentity() }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxSeedRegion) { Raw(.trusted(behaviourSeedHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-seed-switch"))
		context.register(outcome: { _ in
			.fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxSeedRegion) { Raw(.trusted(behaviourSeedHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-seed-repatch"))
		// the roving bucket: one patch that renders bucket 1 collapsed and hands
		// the group to a fresh bind pass — the pass D5.5 is about.
		context.register(outcome: { _ in
			store.commit {
				$0.bucketCollapsed = true
				$0.rovingRebinds += 1
			}
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxRovingBucketHost) { Raw(.trusted(behaviourRovingBucketHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-roving-rebind"))
		// MARK: the server table/filter behaviour (WA-15)
		// one handler per control; every answer replaces the section, whose
		// controls keep their ids, so the focused field survives the patch.
		for column in 0..<2 {
			context.register(outcome: { _ in
				store.commit { _ = $0.table.sortClick(column: column) }
				return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.tableRegion) {
					Raw(.trusted(behaviourTableHTML(store.read())))
				})])
			}, for: ComponentID(seed: "fx-table-sort-\(column)"))
		}
		context.register(outcome: { event in
			store.commit { $0.table.filter(event.value ?? "") }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.tableRegion) {
				Raw(.trusted(behaviourTableHTML(store.read())))
			})])
		}, for: ComponentID(seed: "fx-table-filter"))
		// the external-source filter panel: the composer's input moves the query,
		// an item click writes the template back and closes the list.
		context.register(outcome: { event in
			store.commit { _ = $0.filterPanel.input(event.value ?? "", labels: behaviourFilterLabels) }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxFilterSource) {
				Raw(.trusted(behaviourFilterSectionHTML(store.read(), store: store)))
			})])
		}, for: ComponentID(seed: "fx-composer"))
		for label in behaviourFilterLabels {
			context.register(outcome: { _ in
				store.commit { _ = $0.filterPanel.select(item: label, labels: behaviourFilterLabels) }
				return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxFilterSource) {
					Raw(.trusted(behaviourFilterSectionHTML(store.read(), store: store)))
				})])
			}, for: ComponentID(seed: "fx-pick-\(label)"))
		}
		// the token-form slash menu: the composer's input gates and opens the native
		// popover panel (its `data-popover` marker), a click selects.
		context.register(outcome: { event in
			store.commit { _ = $0.slashPanel.input(event.value ?? "", labels: behaviourFilterLabels) }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxFilterToken) {
				Raw(.trusted(behaviourSlashSectionHTML(store.read(), store: store)))
			})])
		}, for: ComponentID(seed: "fx-slash-input"))
		for label in behaviourFilterLabels {
			context.register(outcome: { _ in
				store.commit { _ = $0.slashPanel.select(item: label, labels: behaviourFilterLabels) }
				return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxFilterToken) {
					Raw(.trusted(behaviourSlashSectionHTML(store.read(), store: store)))
				})])
			}, for: ComponentID(seed: "fx-slash-pick-\(label)"))
		}
		// the token form inside a form: input gates the panel, keydown steps the
		// highlight (ArrowDown/ArrowUp) and selects it (Enter). selecting an item
		// consumes the Enter, so the submit the submit-on-enter hook fires for
		// that key is swallowed once.
		context.register(outcome: { event in
			if event.event == .keydown {
				switch event.key {
					case "ArrowDown":
						store.commit { $0.slashPanel2.step(1, labels: behaviourFilterLabels) }
					case "ArrowUp":
						store.commit { $0.slashPanel2.step(-1, labels: behaviourFilterLabels) }
					case "Enter":
						store.commit { state in
							guard let highlight = state.slashPanel2.highlightedSelection,
								highlight < behaviourFilterLabels.count else { return }
							_ = state.slashPanel2.select(item: behaviourFilterLabels[highlight], labels: behaviourFilterLabels)
							state.submitGate.consume()
						}
					default:
						break
				}
			} else {
				store.commit { state in
					state.submitGate.input()
					_ = state.slashPanel2.input(event.value ?? "", labels: behaviourFilterLabels)
				}
			}
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxSlashFormHost) {
				Raw(.trusted(behaviourSlash2SectionHTML(store.read(), store: store)))
			})])
		}, for: ComponentID(seed: "fx-slash2-input"))
		for label in behaviourFilterLabels {
			context.register(outcome: { _ in
				store.commit { _ = $0.slashPanel2.select(item: label, labels: behaviourFilterLabels) }
				return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxSlashFormHost) {
					Raw(.trusted(behaviourSlash2SectionHTML(store.read(), store: store)))
				})])
			}, for: ComponentID(seed: "fx-slash2-pick-\(label)"))
		}
		// the token form's submit: a highlighted row owns Enter (drop it), and the
		// Enter that selected a row is swallowed once; otherwise the echo counts.
		context.register(outcome: { _ in
			if store.read().slashPanel2.highlightedSelection != nil { return .fragments([]) }
			let before = store.read().slashSubmits
			store.commit { state in
				if !state.submitGate.submit() { state.slashSubmits += 1 }
			}
			let submits = store.read().slashSubmits
			if submits == before { return .fragments([]) }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxSlash2Out) { Raw(.trusted("<p id=\"\(BehaviourRegion.fxSlash2Out.idToken)\" data-testid=\"\(BehaviourRegion.fxSlash2Out.testID)\" class=\"fx-muted\">submits: \(submits)</p>")) })])
		}, for: ComponentID(seed: "fx-slash-submit"))
		// the modal focus-return fixture: open, open-with-a-dead-declaration,
		// and the close both open buttons share. every answer replaces the
		// host, so the dialog is removed by a patch (D5.3's path).
		context.register(outcome: { _ in
			store.commit { $0.modal = 1 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxModalSlot) { Raw(.trusted(behaviourModalSlotHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-modal-open"))
		context.register(outcome: { _ in
			store.commit { $0.modal = 2 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxModalSlot) { Raw(.trusted(behaviourModalSlotHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-modal-open-gone"))
		context.register(outcome: { _ in
			store.commit { $0.modal = 0 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxModalSlot) { Raw(.trusted(behaviourModalSlotHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-modal-close"))
		// focus into: opening inserts the dialog (a patch, so the binder runs on
		// a fresh node); closing replaces the host again, which removes the
		// dialog. the same handler serves both dialog shapes.
		context.register(outcome: { _ in
			store.commit { $0.into = $0.into == 1 ? 0 : 1 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxIntoHost) { Raw(.trusted(behaviourIntoHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-into-open"))
		context.register(outcome: { _ in
			store.commit { $0.into = $0.into == 2 ? 0 : 2 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxIntoHost) { Raw(.trusted(behaviourIntoHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-into-self-open"))
		// the same binder onto a target that is focusable on its own: the
		// stamp is the contract (D5.2) — a button keeps its own tab order.
		context.register(outcome: { _ in
			store.commit { $0.into = $0.into == 3 ? 0 : 3 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxIntoHost) { Raw(.trusted(behaviourIntoHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-into-focusable"))
		context.register(outcome: { _ in
			store.commit { $0.into = 0 }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxIntoHost) { Raw(.trusted(behaviourIntoHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-into-close"))
		// focus on appear: the `+` control patches the composer in, and the
		// binder on the fresh textarea takes focus only while it is vacant.
		context.register(outcome: { _ in
			store.commit { $0.appearOpen = true }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxAppearSlot) { Raw(.trusted(behaviourAppearRegionHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-appear-add"))
		// the draft store: a submit clears the control (the document handler) and
		// answers with a replacing patch of the region — the patch that used to
		// refill the field from the clear control's own store entry.
		// the server clear on submit: the submit clears the marked field in the
		// server state (a per-submit identity + the focus marker) and answers a
		// replacing patch of the region.
		context.register(outcome: { event in
			store.commit { state in
				state.clearLast = event.string("text") ?? "(none)"
				_ = state.clearSubmission.submit(["text": event.string("text") ?? ""])
			}
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.fxClearRegion) { Raw(.trusted(behaviourClearHTML(store.read()))) })])
		}, for: ComponentID(seed: "fx-clear"))
		// the inline-edit entry: the server moves to the editing phase and the
		// patch renders the editing root (`data-editing`) with the focused input.
		context.register(outcome: { _ in
			store.commit { _ = $0.inline.beginEdit() }
			return .fragments([FragmentUpdate(FragmentPatch.replace(BehaviourRegion.inlineHost) {
				Raw(.trusted(behaviourInlineSectionHTML(store.read(), store: store)))
			})])
		}, for: ComponentID(seed: "fx-inline-edit"))
		context.register(outcome: { event in
			let plain = event.string("plain") ?? ""
			store.commit { state in
				state.last = !plain.isEmpty ? plain : (event.string("q") ?? "(none)")
				state.lastMeta = event.string("meta") ?? "(none)"
				_ = state.submitClear.submit(["q": event.string("q") ?? ""])
			}
			let next = store.read()
			return .fragments([
				FragmentUpdate(FragmentPatch.replace(BehaviourRegion.submitOut) { Raw(.trusted("<p id=\"\(BehaviourRegion.submitOut.idToken)\" data-testid=\"\(BehaviourRegion.submitOut.testID)\" class=\"fx-muted\">last: \(htmlEscape(next.last))</p>")) }),
				FragmentUpdate(FragmentPatch.replace(BehaviourRegion.submitMetaOut) { Raw(.trusted("<p id=\"\(BehaviourRegion.submitMetaOut.idToken)\" data-testid=\"\(BehaviourRegion.submitMetaOut.testID)\" class=\"fx-muted\">meta: \(htmlEscape(next.lastMeta))</p>")) }),
				FragmentUpdate(FragmentPatch.replace(BehaviourRegion.submitField) { Raw(.trusted(behaviourSubmitFieldHTML(next))) }),
			])
		}, for: ComponentID(seed: "fx-submit"))
		// one handler per destination: the engine's `upload-complete` event
		// carries the route's echo, the region renders it, and `.refresh` ships
		// the patch — no consumer JavaScript in the loop.
		context.register(outcome: { event in
			store.commit {
				$0.recordUpload(
					zone: "a",
					path: event.string("path") ?? "",
					name: event.string("name") ?? "",
					bytes: event.string("bytes") ?? ""
				)
			}
			return .refresh
		}, for: ComponentID(seed: "fx-upload-a"))
		context.register(outcome: { event in
			store.commit {
				$0.recordUpload(
					zone: "b",
					path: event.string("path") ?? "",
					name: event.string("name") ?? "",
					bytes: event.string("bytes") ?? ""
				)
			}
			return .refresh
		}, for: ComponentID(seed: "fx-upload-b"))
		// the templated zone: two uploads, two composed paths. the region keeps
		// both lines so the probe can read them without a reload, and the
		// handler answers `.refresh` exactly like the untemplated zones — the
		// template is a transport detail, not a second contract.
		context.register(outcome: { event in
			store.commit {
				$0.recordTemplatedUpload(
					path: event.string("path") ?? "",
					name: event.string("name") ?? "",
					bytes: event.string("bytes") ?? ""
				)
			}
			return .refresh
		}, for: ComponentID(seed: "fx-upload-c"))
	}
}