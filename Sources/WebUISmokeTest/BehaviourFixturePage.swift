import Foundation
import Synchronization
import WebUI
import WebUIDesignSystem
import WebUIServer
import WebUISharedCore

// the behavior fixture page: one page that renders every attribute in
// `Documentation/BEHAVIOUR.md`'s register, plus the server handlers the
// client consequences need (a feed that grows, a form that answers with a
// fragment, and a two-layer dismiss stack). `designer/behaviour-probe.mjs`
// drives it in a real browser; the page never contains hand-written `data-*`
// literals — each attribute is spliced from the typed value that owns it
// (`Behavior.serializedAttribute`), which is the same door §22.8 allows a string
// renderer to use.

// MARK: - state

/// the fixture's server-side state: how many times the feed has grown, and the
/// two echoes the form handlers answer with.
final class BehaviourFixtureState: Sendable {
	private struct Values {
		var feed = 0
		var saved = "(none)"
		var last = "(none)"
		var lastMeta = "(none)"
		var refreshes = 0
		var pageRefreshes = 0
		var dialogOpen = false
		var dialog2Open = false
		var t26 = 0
		var draftIdentity = "a"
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
		var modal = 0
		var popLatch = ""
		var popSerial = 0
		var popAClicks = 0
		var popBClicks = 0
		var actionPick = "(none)"
		var actionPicks = 0
	}
	private let values = Mutex(Values())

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
	func recordUpload(zone: String, path: String, name: String, bytes: String) {
		values.withLock { $0.uploads[zone] = "path=\(path) name=\(name) bytes=\(bytes)" }
	}

	func upload(zone: String) -> String {
		values.withLock { $0.uploads[zone] ?? "(none)" }
	}

	/// appends one templated-zone result, so the region can render both
	/// sequential uploads and the probe can read two composed paths from one
	/// zone without a second page load.
	func recordTemplatedUpload(path: String, name: String, bytes: String) {
		values.withLock { $0.templated.append("path=\(path) name=\(name) bytes=\(bytes)") }
	}

	func templatedUpload(_ index: Int) -> String {
		values.withLock { index < $0.templated.count ? $0.templated[index] : "(none)" }
	}

	var feed: Int {
		get { values.withLock { $0.feed } }
		set { values.withLock { $0.feed = newValue } }
	}
	var saved: String {
		get { values.withLock { $0.saved } }
		set { values.withLock { $0.saved = newValue } }
	}
	var last: String {
		get { values.withLock { $0.last } }
		set { values.withLock { $0.last = newValue } }
	}
	var lastMeta: String {
		get { values.withLock { $0.lastMeta } }
		set { values.withLock { $0.lastMeta = newValue } }
	}
	var refreshes: Int {
		get { values.withLock { $0.refreshes } }
		set { values.withLock { $0.refreshes = newValue } }
	}
	/// the page-level counter: it renders OUTSIDE every `data-component-id`
	/// region, so a change to it is residue — the differ's whole-page answer.
	var pageRefreshes: Int {
		get { values.withLock { $0.pageRefreshes } }
		set { values.withLock { $0.pageRefreshes = newValue } }
	}
	var dialogOpen: Bool {
		get { values.withLock { $0.dialogOpen } }
		set { values.withLock { $0.dialogOpen = newValue } }
	}

	var dialog2Open: Bool {
		get { values.withLock { $0.dialog2Open } }
		set { values.withLock { $0.dialog2Open = newValue } }
	}
	var t26: Int {
		get { values.withLock { $0.t26 } }
		set { values.withLock { $0.t26 = newValue } }
	}

	/// the draft the seeded field names, and the text the server renders for it.
	var draftIdentity: String {
		get { values.withLock { $0.draftIdentity } }
		set { values.withLock { $0.draftIdentity = newValue } }
	}
	var draftSeed: String {
		get { values.withLock { $0.draftSeed } }
		set { values.withLock { $0.draftSeed = newValue } }
	}

	/// the focus-into fixture's dialog: 0 closed, 1 the named target, 2 the
	/// region itself (the empty value).
	var into: Int {
		get { values.withLock { $0.into } }
		set { values.withLock { $0.into = newValue } }
	}

	/// whether the patch-inserted focus-on-appear region is present.
	var appearOpen: Bool {
		get { values.withLock { $0.appearOpen } }
		set { values.withLock { $0.appearOpen = newValue } }
	}

	/// the roving bucket fixture: whether bucket 1 renders collapsed, and how
	/// many re-bind patches have run (the probe reads both).
	var bucketCollapsed: Bool {
		get { values.withLock { $0.bucketCollapsed } }
		set { values.withLock { $0.bucketCollapsed = newValue } }
	}
	var rovingRebinds: Int {
		get { values.withLock { $0.rovingRebinds } }
		set { values.withLock { $0.rovingRebinds = newValue } }
	}

	/// how many times the token form inside a form actually submitted — the
	/// echo the D5.1 row reads to prove the Enter was taken by the palette.
	var slashSubmits: Int {
		get { values.withLock { $0.slashSubmits } }
		set { values.withLock { $0.slashSubmits = newValue } }
	}

	/// the modal focus-return fixture: 0 closed, 1 a declaration that resolves,
	/// 2 a declaration that names an id nothing renders.
	var modal: Int {
		get { values.withLock { $0.modal } }
		set { values.withLock { $0.modal = newValue } }
	}

	/// the server-armed popover: the trigger's handler counts itself, arms the
	/// latch and bumps the serial; the render that answers consumes the latch,
	/// so the panel is open for exactly one render (a one-render open state).
	func armPopover(_ which: String) {
		values.withLock {
			$0.popLatch = which
			$0.popSerial += 1
			if which == "a" { $0.popAClicks += 1 } else { $0.popBClicks += 1 }
		}
	}

	/// reads which popover the latch names and its serial, then CLEARS the
	/// latch: exactly the consumer shape where a render consumes the pending
	/// open state and the next render ships the panel closed.
	func takePopover() -> (open: String, serial: Int) {
		values.withLock {
			let open = $0.popLatch
			$0.popLatch = ""
			return (open, $0.popSerial)
		}
	}

	/// how many clicks each trigger's handler has actually received. the probe
	/// reads these to tell a suppressed click (unchanged) from one the server
	/// heard (moved).
	var popClicksA: Int { values.withLock { $0.popAClicks } }
	var popClicksB: Int { values.withLock { $0.popBClicks } }

	/// the typed-action fixture: the last value a menu row resolved to, and how
	/// many rows the container has decoded. one lock acquisition, so the
	/// readout never renders a value its count does not belong to.
	var actionPick: String {
		get { values.withLock { $0.actionPick } }
		set { values.withLock { $0.actionPick = newValue } }
	}
	var actionPicks: Int {
		get { values.withLock { $0.actionPicks } }
		set { values.withLock { $0.actionPicks = newValue } }
	}

	func recordActionPick(_ action: FixtureMenuAction) {
		values.withLock {
			switch action {
				case .pick(let value):
					$0.actionPick = value
					$0.actionPicks += 1
			}
		}
	}

	/// the last text a clear-on-submit form sent, as the region renders it.
	var clearLast: String {
		get { values.withLock { $0.clearLast } }
		set { values.withLock { $0.clearLast = newValue } }
	}

	/// flips the draft's identity and the seed that travels with it: the switch is
	/// the changed-identity patch, its toggle back is a second one, and the
	/// re-patch control re-renders the same identity without the seed winning.
	func switchDraftIdentity() {
		values.withLock {
			let next = $0.draftIdentity == "a" ? "b" : "a"
			$0.draftIdentity = next
			$0.draftSeed = "server-" + next
		}
	}

	/// the streamed-delta fixture: `#stream` appends one line and the handler
	/// answers with a **single `text` fragment** carrying the accumulated text
	/// — the patch kind the follow pass has to survive without a replacement.
	func appendStreamLine() -> String {
		values.withLock {
			$0.streamLines.append("stream line \($0.streamLines.count + 1) (delta)")
			return $0.streamLines.joined(separator: "\n")
		}
	}

	var streamText: String {
		values.withLock { $0.streamLines.joined(separator: "\n") }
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
	<div id="feed"\(ScrollFollow().serializedAttribute) class="fx-feed" aria-label="feed">
	<details id="feed-more"\(Disclosure().serializedAttribute) class="fx-details"><summary>More about this feed</summary><p class="fx-muted">the open state is the reader's.</p></details>
	<div id="thread-\(n)"\(ScrollKey(key: "thread").serializedAttribute) class="fx-thread" aria-label="thread">\(threadLines)</div>
	<div id="focus-region"\(FocusReturn(id: "panel-search").serializedAttribute) class="fx-focus"><a id="feed-link" href="#feed-more">a link inside the replaced region</a><input id="panel-search" type="search" aria-label="search the feed" placeholder="search"></div>
	<ul class="fx-items">\(rows)</ul>
	<pre id="feed-tail" class="fx-tail">\(htmlEscape(state.streamText))</pre>
	</div>
	"""
}

/// layer a: the first dismiss layer, carrying its own close affordance. the
/// fragment keeps the `#layers` container, so a later layer can be appended
/// in front of it.
func behaviourLayerAHTML() -> String {
	"""
	<div id="layers" class="fx-layers"><div id="layer-a"\(DismissStack(layer: "a").serializedAttribute) class="fx-layer"><p>Layer A — the first layer.</p><button id="open-b" type="button" data-component-id="fx-open-b" data-event="click">Open layer B</button><button id="close-a" type="button"\(DismissStack(layer: "a").serializedAttribute) data-component-id="fx-close-a" data-event="click">Close A</button></div></div>
	"""
}

/// layer b: opened later, rendered first — so a document-order stack and a
/// LIFO stack disagree, and the probe can tell which one the engine built.
func behaviourLayerBHTML() -> String {
	"""
	<div id="layer-b"\(DismissStack(layer: "b").serializedAttribute) class="fx-layer"><p>Layer B — opened later, first in the document.</p><button id="close-b" type="button"\(DismissStack(layer: "b").serializedAttribute) data-component-id="fx-close-b" data-event="click">Close B</button></div>
	"""
}

/// the server-armed popover: ONE latch, two triggers. a trigger's click arms the
/// latch (and its own counter) and the render below consumes it, so the panel is
/// open for exactly one render — a later render ships it closed. the counters
/// live beside the panels, inside the patched slot and outside the panels, so a
/// click that should have been suppressed is visible as a counter that moved.
/// the panel carries `data-open="<serial>"` and `data-dismiss`, which is the
/// dismiss stack's shape: Escape and an outside click close it there.
func behaviourPopoversHTML(_ state: BehaviourFixtureState) -> String {
	let latch = state.takePopover()
	func panel(_ which: String, id: String) -> String {
		guard latch.open == which else {
			return "<div id=\"\(id)\" class=\"fx-pop-panel\"><p class=\"fx-muted\">closed</p></div>"
		}
		return "<div id=\"\(id)\" class=\"fx-pop-panel\" data-open=\"\(latch.serial)\" data-dismiss=\"\"><p class=\"fx-muted\">open · serial \(latch.serial)</p></div>"
	}
	return """
	<div id="fx-pop-slot" class="fx-pop-slot"><div id="fx-pop-a-wrap" class="fx-pop-wrap"><button id="fx-pop-trigger-a" type="button" data-component-id="fx-pop-a" data-event="click">Open popover A</button><p id="fx-pop-clicks-a" class="fx-muted">a clicks: \(state.popClicksA)</p>\(panel("a", id: "fx-pop-panel-a"))</div><div id="fx-pop-b-wrap" class="fx-pop-wrap"><button id="fx-pop-trigger-b" type="button" data-component-id="fx-pop-b" data-event="click">Open popover B</button><p id="fx-pop-clicks-b" class="fx-muted">b clicks: \(state.popClicksB)</p>\(panel("b", id: "fx-pop-panel-b"))</div></div>
	"""
}

/// the round-trip dialog: `#fx-dialog-open` is a button that names the dialog
/// it opens, and `#fx-dialog-close` names the opener focus must return to.
/// both handlers answer with a patch of `#fx-dialog-region`, so the dialog is
/// removed by a server round trip — never by Escape — which is the path the
/// opener memo and the removal pass exist for.
func behaviourDialogRegionHTML(_ state: BehaviourFixtureState) -> String {
	let dialog: String = state.dialogOpen ? """
	<div id="fx-dialog" class="fx-layer" role="dialog" aria-label="round trip dialog"><p class="fx-muted">opened by <code>#fx-dialog-open</code>; closed by a server patch.</p><input id="fx-dialog-field" type="text" aria-label="dialog field" value="focus me"><button id="fx-dialog-close" type="button"\(FocusReturn(id: "fx-dialog-open").serializedAttribute) data-component-id="fx-dialog-close" data-event="click">Close the dialog</button></div>
	""" : ""
	return """
	<section id="fx-dialog-region" class="fx-sec"><h2>focus return by round trip</h2>
	<p class="fx-muted">the close is a server round trip: the patch removes the dialog, and focus returns to the opener by id.</p>
	<div class="fx-row"><button id="fx-dialog-open" type="button"\(FocusReturn(id: "fx-dialog").serializedAttribute) data-component-id="fx-dialog-open" data-event="click">Open the dialog</button><p id="fx-dialog-state" class="fx-muted">dialog: \(state.dialogOpen ? "open" : "closed")</p></div>
	\(dialog)</section>
	"""
}

/// the empty-fragment close: the patch targets `#fx-dialog2` itself with empty
/// html, so `applyFragments` sees no changed node — the removal pass has to run
/// anyway, which is the branch its removed-element flag exists for.
func behaviourDialog2RegionHTML(_ state: BehaviourFixtureState) -> String {
	let dialog: String = state.dialog2Open ? """
	<div id="fx-dialog2" class="fx-layer" role="dialog" aria-label="empty fragment dialog"><p class="fx-muted">closed by an empty fragment, not a region re-render.</p><input id="fx-dialog2-field" type="text" aria-label="dialog2 field" value="focus me"><button id="fx-dialog2-close" type="button"\(FocusReturn(id: "fx-dialog2-open").serializedAttribute) data-component-id="fx-dialog2-close" data-event="click">Close by empty fragment</button></div>
	""" : ""
	return """
	<section id="fx-dialog2-host" class="fx-sec"><h2>focus return by empty-fragment close</h2>
	<div class="fx-row"><button id="fx-dialog2-open" type="button"\(FocusReturn(id: "fx-dialog2").serializedAttribute) data-component-id="fx-dialog2-open" data-event="click">Open the empty-fragment dialog</button></div>
	\(dialog)</section>
	"""
}

/// T26: a focused button whose own click returns a fragment replacing the
/// region it lives in. the button is not an input, so it records `focus:<id>`
/// and the replacement's new `#fx-t26` gets the focus back by id.
func behaviourT26HTML(_ state: BehaviourFixtureState) -> String {
	"""
	<div id="t26-region" class="fx-sec"><h2>a focused button, replaced</h2>
	<p class="fx-muted">the button returns a fragment that replaces this whole region; focus has to come back to <code>#fx-t26</code>.</p>
	<div class="fx-row"><button id="fx-t26" type="button" data-component-id="fx-t26" data-event="click">Replace me (render \(state.t26))</button><p id="t26-out" class="fx-muted">t26: \(state.t26)</p></div></div>
	"""
}

/// the seeded draft: a server-rendered value the reader may type over, plus the
/// two controls the precedence rule needs. the switch changes the identity (the
/// seed wins over the reader's keystrokes and over the old store); the re-patch
/// re-renders the same identity (the reader's keystrokes survive).
func behaviourSeedHTML(_ state: BehaviourFixtureState) -> String {
	let identity = state.draftIdentity
	let seed = state.draftSeed
	return """
	<section id="fx-seed-region" class="fx-sec"><h2>seeded draft · identity precedence</h2>
	<p class="fx-muted">two behaviors on one control: <code>DraftIdentity(key:)</code> names the store, <code>DraftSeed(text:)</code> carries the server's text. a patch that changes the identity writes the seed — the server wins — and a patch that keeps it leaves the reader's keystrokes alone. a seed with no identity is inert: the engine iterates <code>[data-draft-id]</code> only.</p>
	<div class="fx-row"><input id="fx-seed" type="text" aria-label="seeded draft" placeholder="draft" value="\(htmlEscape(seed))"\(DraftIdentity(key: identity).serializedAttribute)\(DraftSeed(text: seed).serializedAttribute)><button id="fx-seed-switch" type="button" data-component-id="fx-seed-switch" data-event="click">Switch identity</button><button id="fx-seed-repatch" type="button" data-component-id="fx-seed-repatch" data-event="click">Re-patch the same identity</button></div>
	<p id="fx-seed-state" class="fx-muted">identity: \(htmlEscape(identity)) · seed: \(htmlEscape(seed))</p>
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
			<div id="fx-into-dialog" class="fx-layer" role="dialog" aria-label="confirm"\(FocusInto(id: "fx-into-confirm").serializedAttribute)><p class="fx-muted">patch-inserted: the binder focuses <code>#fx-into-confirm</code> when the live focus is vacant or outside this region.</p><input id="fx-into-confirm" type="text" aria-label="confirm text" value=""><input id="fx-into-other" type="text" aria-label="second field" value=""><button id="fx-into-close" type="button" data-component-id="fx-into-close" data-event="click">Close the confirm</button></div>
			"""
		case 2:
			dialog = """
			<div id="fx-into-self" class="fx-layer" role="dialog" aria-label="self focusing region"\(FocusInto().serializedAttribute)><p class="fx-muted">the empty value is the region itself; the engine adds <code>tabindex="-1"</code> so the promise lands.</p><button id="fx-into-self-close" type="button" data-component-id="fx-into-close" data-event="click">Close</button></div>
			"""
		case 3:
			dialog = """
			<div id="fx-into-focusable" class="fx-layer" role="dialog" aria-label="natively focusable target"\(FocusInto(id: "fx-into-button").serializedAttribute)><p class="fx-muted">the named target is a <code>button</code>: focusable on its own, so the binder focuses it and stamps no <code>tabindex</code>.</p><button id="fx-into-button" type="button" data-component-id="fx-into-close" data-event="click">Natively focusable</button><input id="fx-into-third" type="text" aria-label="third field" value=""></div>
			"""
		default:
			dialog = ""
	}
	return """
	<section id="fx-into-host" class="fx-sec"><h2>focus into · a patch-inserted region</h2>
	<p class="fx-muted">the confirm dialog is inserted by a patch. its binder takes focus only while the live one is vacant or outside the region, so a reader mid-field is never yanked; <code>data-focus-return</code> restores after the bind pass.</p>
	<div class="fx-row"><button id="fx-into-open" type="button" data-component-id="fx-into-open" data-event="click">Open the confirm</button><button id="fx-into-self-open" type="button" data-component-id="fx-into-self-open" data-event="click">Open the self-focusing region</button><button id="fx-into-focusable-open" type="button" data-component-id="fx-into-focusable" data-event="click">Open onto a button</button></div>
	\(dialog)</section>
	"""
}

/// the roving bucket fixture: two `details` buckets in ONE roving group. the
/// collapse is server state, so the re-bind patch renders bucket 1 closed and
/// the binder has to pick a kid it can actually see — the D5.5 contract.
func behaviourRovingBucketHTML(_ state: BehaviourFixtureState) -> String {
	let firstOpen = state.bucketCollapsed ? "" : " open"
	return """
	<section id="fx-roving-bucket-host" class="fx-sec"><h2>roving · a collapsed bucket</h2>
	<p class="fx-muted">two <code>details</code> buckets share one roving group. the tab stop can be inside a bucket the reader then collapses: the re-bind below renders bucket 1 closed, so the binder must skip the kids with no box and leave a rendered row as the group's one tab stop.</p>
	<div class="fx-row"><button id="fx-roving-rebind" type="button" data-component-id="fx-roving-rebind" data-event="click">Collapse bucket 1 and re-bind</button><p id="fx-roving-state" class="fx-muted">rebinds: \(state.rovingRebinds)</p></div>
	<div id="fx-roving-buckets"\(Roving().serializedAttribute) class="fx-roving" role="toolbar" aria-label="Buckets">
	<details id="fx-bucket-1"\(firstOpen)><summary id="fx-bucket-1-sum">bucket 1</summary><button id="rov-k1" type="button">k1</button><button id="rov-k2" type="button">k2</button></details>
	<details id="fx-bucket-2" open><summary id="fx-bucket-2-sum">bucket 2</summary><button id="rov-k3" type="button">k3</button><button id="rov-k4" type="button">k4</button></details>
	</div>
	</section>
	"""
}

/// the modal focus-return fixture: a real `.modal-overlay` opened from a
/// button, whose close control DECLARES where focus goes. the close control
/// carries no id on purpose — the opener memo is keyed by the control's own id,
/// so with none it cannot be the mechanism, and only the pre-dialog memory and
/// the declaration are in play. mode 2 declares an id nothing renders, which is
/// the memory's turn as the fallback.
func behaviourModalSlotHTML(_ state: BehaviourFixtureState) -> String {
	guard state.modal != 0 else { return "<div id=\"fx-modal-slot\"></div>" }
	let declared = state.modal == 2 ? "fx-modal-gone" : "fx-modal-return"
	return """
	<div id="fx-modal-slot"><div id="fx-modal" class="modal-overlay" role="dialog" aria-label="declared return dialog"><div class="modal"><div class="modal__header"><h2 class="modal__title">declared return</h2><button type="button" class="modal__close"\(DismissStack().serializedAttribute)\(FocusReturn(id: declared).serializedAttribute) data-component-id="fx-modal-close" data-event="click">Close</button></div>
	<div class="modal__body"><p class="fx-muted">the close control declares <code>#\(declared)</code>; the engine's pre-dialog memory is the fallback.</p><input id="fx-modal-field" type="text" aria-label="modal field" value="park focus here"></div></div></div></div>
	"""
}

func behaviourModalReturnHTML(_ state: BehaviourFixtureState) -> String {
	return """
	<section id="fx-modal-host" class="fx-sec"><h2>modal focus return · declaration beats memory</h2>
	<p class="fx-muted">the dialog opens from <code>#fx-modal-open</code> — the control the engine remembers before the dialog — and its close control declares <code>#fx-modal-return</code>. <code>Escape</code> closes it through the dismiss control and the server's patch, and focus goes to the DECLARATION while that control exists; the second button opens a dialog whose declaration names an id nothing renders, so the memory is the fallback.</p>
	<div class="fx-row"><button id="fx-modal-open" type="button" data-component-id="fx-modal-open" data-event="click">Open the modal</button><button id="fx-modal-return" type="button">The declared return</button><button id="fx-modal-open-gone" type="button" data-component-id="fx-modal-open-gone" data-event="click">Open with a missing declaration</button><p class="fx-muted">modal: \(state.modal == 0 ? "closed" : "open")</p></div>
	<div id="fx-modal-slot">\(behaviourModalSlotHTML(state))</div></section>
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
	<div id="fx-appear-slot" class="fx-row"><textarea id="fx-appear-composer" rows="2" aria-label="composer"\(FocusOnAppear().serializedAttribute)>drafting</textarea></div>
	""" : "<div id=\"fx-appear-slot\"></div>"
}

func behaviourAppearHTML(_ state: BehaviourFixtureState) -> String {
	"""
	<section id="fx-appear-host" class="fx-sec"><h2>focus on appear · the new-chat composer</h2>
	<p class="fx-muted">the <code>+</code> control patches the composer into the slot. the marker takes focus and puts the caret at the end only while nothing else holds it, so a reader typing in the field beside it keeps it (that field is outside the slot, so the patch cannot remove it).</p>
	<div class="fx-row"><button id="fx-appear-add" type="button" data-component-id="fx-appear-add" data-event="click">New chat (+)</button><input id="fx-appear-other" type="text" aria-label="another field" placeholder="park focus here"></div>
	\(behaviourAppearRegionHTML(state))
	</section>
	"""
}

/// the draft-store fixture: one control carries both `data-clear-on-submit` and
/// `data-draft-id`, so the submit clears the control **and** its store entry. the
/// handler answers with a replacing patch of this region — the patch that used
/// to refill the field from `webui-draft:fx-clear`.
func behaviourClearHTML(_ state: BehaviourFixtureState) -> String {
	"""
	<section id="fx-clear-region" class="fx-sec"><h2>draft store · clear on submit</h2>
	<p class="fx-muted">the control carries both markers. a successful submit clears it <em>and</em> <code>webui-draft:fx-clear</code>, so the replacing patch below cannot refill it; typing again re-populates the store.</p>
	<form id="fx-clear-form" class="fx-row" data-component-id="fx-clear" data-event="submit">
	<input id="fx-clear-input" name="text" type="text" aria-label="clear on submit" placeholder="type and press enter"\(SubmitOnEnter().serializedAttribute)\(ClearOnSubmit().serializedAttribute)\(DraftIdentity(key: "fx-clear").serializedAttribute)>
	<button id="fx-clear-send" type="submit">Send</button>
	</form>
	<p id="fx-clear-out" class="fx-muted">last: \(htmlEscape(state.clearLast))</p>
	</section>
	"""
}

// MARK: - page

/// the typed-action fixture: one container routes, three descendant controls
/// carry only `data-action`. the container's handler answers `.refresh`, so
/// the readout below it changes through a real server round trip — a frame
/// the engine resolved, never a client-side echo.
func behaviourActionMenuHTML(_ state: BehaviourFixtureState) -> String {
	func row(_ n: Int) -> String {
		Button("row-\(n)", id: "fx-action-row-\(n)", type: .button)
			.action(FixtureMenuAction.pick("row-\(n)"))
			.markup.html
	}
	let readout = """
	<p id="fx-action-readout" class="fx-muted">\(htmlEscape(state.actionPick))</p><p id="fx-action-count" class="fx-muted">picks: \(state.actionPicks)</p>
	"""
	return Div(id: "fx-action-menu") {
		Raw(UnsafeMarkup.trusted(readout))
		Raw(UnsafeMarkup.trusted("<div class=\"fx-row\">" + row(1) + row(2) + row(3) + "</div>"))
	}
	.onAction(FixtureMenuAction.self, id: "fx-action-menu") { action in
		state.recordActionPick(action)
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
	.fx-pop-panel { display: none; border: 1px solid #444; background: #f7f7f7; padding: 8px; margin-top: 6px; }
	.fx-pop-panel[data-open] { display: block; }
	.fx-list { list-style: none; margin: 0; padding: 0; }
	.fx-list li { border: 1px solid #ccc; padding: 4px 8px; margin: 2px 0; }
	.fx-row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 6px 0; }
	.fx-table { border-collapse: collapse; margin-top: 6px; }
	.fx-table th, .fx-table td { border: 1px solid #ccc; padding: 4px 10px; text-align: left; }
	.fx-nav a { margin-right: 10px; }
	.fx-nav a[aria-current="true"] { font-weight: 700; text-decoration: none; }
	.fx-inline { border: 1px solid #ccc; padding: 6px; }
	.fx-inline[data-editing] { border-color: #06c; }
	.fx-roving button { margin-right: 4px; }
	.fx-tail { margin: 6px 0 0; }
	.fx-reader { height: 120px; overflow-y: auto; border: 1px solid #ccc; padding: 6px; }
	.fx-upload-zone { width: 22rem; max-width: 100%; }
	</style>
	"""

/// one page with every behavior the register names. the order is the probe's
/// order, so a failure names the attribute and the section it lives in.
func renderBehaviourPage(
	state: BehaviourFixtureState,
	renderToken: String,
	bareReader: Bool = false,
	drawer: Bool = false,
	boot: String = ""
) -> String {
	let now = state.stamp
	let followOff = ScrollFollow(mode: .off).serializedAttribute
	let table = TableEnhance(mode: .sortAndFilter).serializedAttribute
	// the refresh control is a `.control`, and it is the ONE owner of its
	// handler: this page is rendered inside the server's render pass, so the
	// modifier registers here and emits the routing pair. the handler moves the
	// only state the region renders, then answers `.refresh` — the server
	// re-renders this page in the same session, diffs it against that session's
	// baseline and ships the section whose bytes moved.
	let refreshButton = Button("Refresh this page", id: "refresh", type: .button)
		.control(id: "fx-refresh") { _ in
			state.refreshes += 1
			return .refresh
		}
		.markup.html
	// the page-level refresh: the same `.refresh` outcome from a control whose
	// state renders OUTSIDE every region, so the differ cannot express the
	// change as a region patch and answers with the whole page region instead.
	let pageRefreshButton = Button("Refresh the whole page", id: "page-refresh", type: .button)
		.control(id: "fx-page-refresh") { _ in
			state.pageRefreshes += 1
			return .refresh
		}
		.markup.html
	// the upload fixture: three typed destinations against one contract route,
	// so the probe can prove the destination travelled (the server echoes the
	// composed path it received) and that one engine transport serves every
	// zone. the third zone carries a name template and is uploaded to twice,
	// so the region can show two composed paths from the same zone.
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
	let drawerSection = drawer ? """
	<section class="fx-sec" id="fx-drawer-host"><h2>drawer open state</h2>
	<p class="fx-muted">below 860px the drawer is an off-canvas layer: the host button opens it, and the scrim, <code>Escape</code> or its own close control shuts it, with focus moving into the panel and back to the toggle. above 860px it is the static rail and the toggle changes nothing.</p>
	<div class="fx-row"><button id="fx-drawer-open" type="button" data-drawer-toggle="fx-drawer">Open the drawer</button></div>
	\(WebUIDrawer(title: "fx drawer", id: "fx-drawer") { Text("drawer body") }.markup.html)
	</section>
	""" : ""
	// the headless primitives, rendered class-free: the five zero-css-opinion
	// shapes plus the drawer control pair. `designer/browser-smoke.mjs`'s
	// headless group is the reader — it asserts the aria contract and the
	// engine-written state, never the bytes, so the region carries no handlers
	// and no state.
	//
	// the section is `hidden` on purpose. this region renders its `Menu` and
	// `Popover` OPEN, and an open layer carries `data-dismiss` by design —
	// `designer/behaviour-probe.mjs` counts every ON-SCREEN `[data-dismiss]` as
	// a dismiss layer, so a visible one would join that page's layer census and
	// its LIFO stack for a layer the fixture never opens. `hidden` is an html
	// attribute, not a css opinion (the same line
	// `UploadZone` draws for its own file input), and the bind pass still runs:
	// roving still stamps one tab stop, every aria attribute is present, and
	// `data-focus-into` still names a live element.
	let headlessDialog = Dialog(
		id: "hx-dialog",
		titleID: "hx-dialog-title",
		overlayClass: nil,
		cardClass: nil,
		initialFocusID: "hx-dialog-field"
	) {
		Element(.h2, [.id("hx-dialog-title")]) { Text("Headless dialog") }
		Input(id: "hx-dialog-field")
	}.markup.html
	let headlessMenu = Menu(id: "hx-menu", openSerial: 1) {
		Element(.button, [.type("button")]) { Text("One") }
		Element(.button, [.type("button")]) { Text("Two") }
		Element(.button, [.type("button")]) { Text("Three") }
	}.markup.html
	let headlessSwitch = Switch(id: "hx-switch", isOn: true, ariaLabel: "Headless switch").markup.html
	let headlessPopover = Popover(id: "hx-popover", openSerial: 1) {
		Paragraph("popover body")
	}.markup.html
	let headlessUpload = UploadZone(id: "hx-upload", destination: .attachments, route: "/upload") {
		Element(.span, []) { Text("drop here") }
	}.markup.html
	let headlessDrawerControls =
		DrawerToggleButton("Menu", id: "hx-drawer-toggle", target: "hx-drawer", ariaLabel: "Open drawer").markup.html
		+ DrawerScrim(id: "hx-drawer-scrim", target: "hx-drawer").markup.html
	let headlessRegion = """
	<section class="fx-sec" id="fx-headless" hidden><h2>headless primitives</h2>
	<p class="fx-muted">the five zero-css-opinion primitives and the drawer pair, rendered with no classes at all. the section is hidden so an always-open popover never joins the dismiss stack this page probes; every semantic below it is live.</p>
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
	<textarea id="fx-boot-composer" rows="2" aria-label="boot composer"\(FocusOnAppear().serializedAttribute)>boot text</textarea>
	</main>
	""" : (boot == "keep" ? """
	<main class="fx">
	<h1>Focus into, a live field</h1>
	<p class="fx-muted">the probe parks the caret in the field inside the region <em>before</em> the extension binds (its fetch is held); the binder must leave it there.</p>
	<div id="fx-into-keep" class="fx-layer"\(FocusInto(id: "fx-into-keep-b").serializedAttribute)><input id="fx-into-keep-a" type="text" aria-label="live field" value="live"><input id="fx-into-keep-b" type="text" aria-label="target field" value="target"></div>
	</main>
	""" : "")
	let mainBody = bareReader ? """
	<main class="fx">
	<h1>Reading keys, bare</h1>
	<p class="fx-muted">the same reader on a page that renders no layer at all: with no layer open, Escape returns it to the live tail.</p>
	<div id="reader" class="fx-reader" tabindex="0" aria-label="reader"\(ReadingKeys().serializedAttribute)>\(readerLines)</div>
	</main>
	""" : """
	<main class="fx">
	<h1>Behavior fixture</h1>
	<p class="fx-muted">Every attribute in the register, on one page, driven by <code>designer/behaviour-probe.mjs</code>.</p>

	<nav id="spy-nav" class="fx-nav" aria-label="Sections"><a id="spy-link-a" href="#sec-a">Section A</a><a id="spy-link-b" href="#sec-b">Section B</a><a id="spy-link-c" href="#sec-c">Section C</a></nav>

	<div id="spy"\(Scrollspy().serializedAttribute) class="fx-spy">
	<section id="sec-a" class="fx-sec"><h2>Section A</h2><p class="fx-muted">scrollspy marks this link while A is in view</p></section>
	<section id="sec-b" class="fx-sec"><h2>Section B</h2><p class="fx-muted">scrollspy marks this link while B is in view</p></section>
	<section id="sec-c" class="fx-sec"><h2>Section C</h2><p class="fx-muted">scrollspy marks this link while C is in view</p></section>
	</div>

	<section class="fx-sec"><h2>scroll follow · scroll key · disclosure · focus return</h2>
	<div class="fx-row"><button id="patch" type="button" data-component-id="fx-patch" data-event="click">Grow feed</button><button id="stream" type="button" data-component-id="fx-stream" data-event="click">Stream a line</button><button id="to-target" type="button"\(ScrollTo(id: "scroll-target").serializedAttribute)>Jump to the marker</button><button id="to-top" type="button"\(ScrollTo(id: "").serializedAttribute)>Back to the document top</button></div>
	\(behaviourFeedHTML(state))
	<div class="fx-row"><button id="to-feed" type="button"\(ScrollTo(id: "feed").serializedAttribute)>Jump to the feed</button></div>
	<div id="follow-off"\(followOff) class="fx-thread" aria-label="not followed"><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p><p>off</p></div>
	<input id="draft" type="text" aria-label="draft" placeholder="draft"\(DraftIdentity(key: "note").serializedAttribute)>
	</section>

	<section class="fx-sec"><h2>reading keys</h2>
	<p class="fx-muted">focus the reader, then use ArrowUp/PageUp/Home/End; Escape returns to the live tail unless a layer is open.</p>
	<div id="reader" class="fx-reader" tabindex="0" aria-label="reader"\(ReadingKeys().serializedAttribute)>\(readerLines)</div>
	</section>

	<section class="fx-sec"><h2>selection quote</h2>
	<p class="fx-muted">select a phrase inside the paragraph below; the floating pill names itself from the attribute and sends the selection to the region's component.</p>
	<p id="fx-sq-text" class="fx-muted"\(SelectionQuote(component: ComponentID("fx-sq")).serializedAttribute)>The quick brown fox jumps over the lazy dog.</p>
	</section>

	<section class="fx-sec"><h2>page-level refresh</h2>
	<p class="fx-muted">the control below is a <code>.control</code> whose handler returns <code>.refresh</code> too, but the state it moves renders <em>outside</em> every <code>data-component-id</code> region: the differ cannot express that change as a region patch, so the server ships the whole page region — as a fragment with no document head.</p>
	<div class="fx-row">\(pageRefreshButton)</div>
	<p id="page-refresh-count" class="fx-muted">page refreshes: \(state.pageRefreshes)</p>
	</section>

	<section class="fx-sec" id="fx-refresh-region" data-component-id="fx-refresh-region"><h2>refresh contract</h2>
	<p class="fx-muted">the button below is a <code>.control</code> whose handler returns <code>.refresh</code>: the server re-renders this page and patches only this region, then the engine's afterPatch funnel restores focus, scroll and draft inside it.</p>
	<div class="fx-row">\(refreshButton)</div>
	<div id="refresh-focus"\(FocusReturn(id: "refresh-search").serializedAttribute) class="fx-focus"><a id="refresh-link" href="#fx-refresh-region">a link inside the refreshed region</a><input id="refresh-search" type="search" aria-label="search the refreshed region" placeholder="search"></div>
	<div id="refresh-thread"\(ScrollKey(key: "refresh-thread").serializedAttribute) class="fx-thread" aria-label="refresh thread">\(refreshLines)</div>
	<form id="refresh-draft-form" class="fx-row" data-component-id="fx-refresh-draft" data-event="submit"><input id="refresh-draft" type="text" aria-label="refresh draft" placeholder="draft"\(DraftIdentity(key: "refresh-draft").serializedAttribute)></form>
	<p id="refresh-count" class="fx-muted">refreshes: \(state.refreshes)</p>
	</section>

	<section class="fx-sec"><h2>dismiss stack</h2>
	<div class="fx-row"><button id="open-a" type="button" data-component-id="fx-open-a" data-event="click">Open layer A</button><div id="outside" class="fx-muted">click here to close the top layer</div></div>
	<div id="layers" class="fx-layers"></div>
	</section>

	<section class="fx-sec"><h2>popover · one-render latch</h2>
	<p class="fx-muted">the trigger's click reaches the server, which arms a latch; the render that answers consumes it, so the panel is open for exactly one render. a second click on the same trigger must close the panel <em>and</em> never reach the server — otherwise the latch re-arms and the panel re-states. Escape and an outside click close it through the dismiss stack, and the other trigger's click closes it too (mutual exclusion).</p>
	\(behaviourPopoversHTML(state))
	</section>

	\(behaviourDialogRegionHTML(state))

	\(behaviourDialog2RegionHTML(state))

	\(behaviourT26HTML(state))

	\(behaviourSeedHTML(state))

	<section class="fx-sec"><h2>reorder</h2>
	<ul id="reorder" class="fx-list"\(Reorder(inputID: "order-input").serializedAttribute)><li id="item-a">item a</li><li id="item-b">item b</li><li id="item-c">item c</li></ul>
	<input id="order-input" type="hidden" name="order" value="">
	<p id="order-out" class="fx-muted">order: (none)</p>
	</section>

	<section class="fx-sec"><h2>clipboard</h2>
	<div class="fx-row"><button id="copy-text" type="button"\(Clipboard(text: "pinned text").serializedAttribute)>Copy the pinned text</button><button id="copy-empty" type="button"\(Clipboard().serializedAttribute)>Copy me</button><button id="copy-fail" type="button"\(Clipboard(text: "unreachable").serializedAttribute)>Copy with a refusing clipboard</button><button id="copy-nocb" type="button"\(Clipboard(text: "unreachable too").serializedAttribute)>Copy with no clipboard API</button></div>
	<details id="fx-copy-details" class="fx-details"><summary id="fx-copy-summary">a disclosure holding a copy control<button id="copy-in-summary" type="button" class="fx-row"\(Clipboard(text: "in summary").serializedAttribute)>Copy inside a summary</button></summary><p class="fx-muted">the copy control's activation does not also toggle this disclosure.</p></details>
	</section>

	<section class="fx-sec"><h2>table enhance</h2>
	<div id="table-region" class="fx-table-region"\(table)>
	<input id="table-filter" type="search" aria-label="filter rows" placeholder="filter" data-table-filter>
	<table id="fx-table" class="fx-table"><thead><tr><th id="th-name" scope="col">Name</th><th id="th-size" scope="col">Size</th></tr></thead>
	<tbody><tr id="row-b"><td>beta</td><td>20</td></tr><tr id="row-a"><td>alpha</td><td>3</td></tr><tr id="row-c"><td>gamma</td><td>100</td></tr></tbody></table>
	</div>
	</section>

	<section class="fx-sec"><h2>skip target</h2>
	<div class="fx-row"><a id="skip" href="#skip-target"\(SkipTarget(id: "skip-target").serializedAttribute)>Skip to the content</a></div>
	<div id="skip-target" class="fx-muted">the skip target: focus lands here, and the engine adds tabindex when it is absent.</div>
	</section>

	<section class="fx-sec"><h2>ticking labels</h2>
	<p><span id="rel-1"\(TickingLabel(epochMilliseconds: now - 30_000).serializedAttribute)>-</span>
	<span id="rel-2"\(TickingLabel(epochMilliseconds: now - 300_000).serializedAttribute)>-</span>
	<span id="rel-3"\(TickingLabel(epochMilliseconds: now - 10_800_000).serializedAttribute)>-</span>
	<span id="rel-4"\(TickingLabel(epochMilliseconds: now - 172_800_000).serializedAttribute)>-</span>
	<span id="rel-5"\(TickingLabel(epochMilliseconds: 1_577_880_000_000).serializedAttribute)>-</span></p>
	<p><span id="elapsed"\(ElapsedClock(startedMilliseconds: now - 125_000).serializedAttribute)>-</span></p>
	</section>

	<section class="fx-sec"><h2>inline edit</h2>
	<form id="inline-form" class="fx-inline" data-component-id="fx-inline" data-event="submit" data-prevent-enter="false">
	<div id="inline"\(InlineEdit().serializedAttribute)><span id="inline-label" class="fx-muted">title: </span><input id="inline-input" name="title" type="text" value="untitled"><button id="inline-save" type="submit">Save</button></div>
	<p id="inline-saved" class="fx-muted">saved: \(htmlEscape(state.saved))</p>
	</form>
	</section>

	<section class="fx-sec"><h2>roving</h2>
	<div id="roving"\(Roving().serializedAttribute) class="fx-roving" role="toolbar" aria-label="Letters"><button id="rov-1" type="button">1</button><button id="rov-2" type="button">2</button><button id="rov-3" type="button">3</button></div>
	</section>

	\(behaviourRovingBucketHTML(state))

	<section class="fx-sec" id="fx-filter"><h2>filter list</h2>
	<p class="fx-muted">the combo below is the real component: its region carries the marker, its panel carries the dismiss layer and the roving group.</p>
	\(WebUIComboBox(placeholder: "filter the options", options: [.init("alpha"), .init("beta"), .init("gamma")], emptyMessage: "nothing matches").markup.html)
	</section>

	<section class="fx-sec" id="fx-filter-source"><h2>filter list · external source · write-back</h2>
	<p class="fx-muted">the query lives in the composer, outside the list. typing filters the items; a click, or <code>Enter</code> on a focused item, writes the item back at the composer's caret and strips the typed token first.</p>
	<textarea id="fx-composer" rows="2" aria-label="composer"></textarea>
	<div id="fx-palette"\(FilterList(source: "#fx-composer").serializedAttribute)\(FilterInsert(target: "fx-composer").serializedAttribute)\(FilterTemplate(text: "{value} ").serializedAttribute)\(FilterClear().serializedAttribute) role="menu" aria-label="palette">
	<div id="fx-item-hello" class="fx-item" role="menuitem" tabindex="-1">hello</div>
	<div id="fx-item-help" class="fx-item" role="menuitem" tabindex="-1">help</div>
	<div id="fx-item-world" class="fx-item" role="menuitem" tabindex="-1">world</div>
	</div>
	</section>

	<section class="fx-sec" id="fx-filter-token"><h2>filter list · token prefix · slash menu</h2>
	<p class="fx-muted">the composer is the source and the palette lives outside it. the query is the last whitespace-delimited token <em>before the caret</em> with <code>/</code> stripped, the panel carries <code>data-open</code> only while that token starts with <code>/</code>, and a selection replaces the whole token — prefix included — with the template. no <code>data-filter-clear</code> here: the token form implies it.</p>
	<textarea id="fx-slash-composer" rows="2" aria-label="slash composer"></textarea>
	<div id="fx-slash" class="combo"\(FilterList(source: "#fx-slash-composer", token: "/").serializedAttribute)\(FilterInsert(target: "fx-slash-composer").serializedAttribute)\(FilterTemplate(text: "{value} ").serializedAttribute)>
	<div class="combo__panel" role="menu" aria-label="slash palette"><div id="fx-slash-hello" class="combo__option" role="option" tabindex="-1">hello</div><div id="fx-slash-help" class="combo__option" role="option" tabindex="-1">help</div><div id="fx-slash-world" class="combo__option" role="option" tabindex="-1">world</div></div>
	</div>
	</section>

	<section class="fx-sec" id="fx-slash-form-host"><h2>filter list · token prefix inside a form</h2>
	<p class="fx-muted">the same slash palette, with its source field in a form that submits on <code>Enter</code> (<code>data-submit-on-enter="plain"</code>). while the panel is open and a row is highlighted, <code>Enter</code> in the field selects that row and the submit never fires; <code>ArrowDown</code>/<code>ArrowUp</code> move the highlight. with the panel closed, <code>Enter</code> submits as it always did.</p>
	<form id="fx-slash-form" class="fx-row" data-component-id="fx-slash-submit" data-event="submit">
	<textarea id="fx-slash2-composer" rows="2" aria-label="slash composer in a form"\(SubmitOnEnter(mode: .plain).serializedAttribute)></textarea>
	<div id="fx-slash2" class="combo"\(FilterList(source: "#fx-slash2-composer", token: "/").serializedAttribute)\(FilterInsert(target: "fx-slash2-composer").serializedAttribute)\(FilterTemplate(text: "{value} ").serializedAttribute)>
	<div class="combo__panel" role="menu" aria-label="slash palette in a form"><div id="fx-slash2-hello" class="combo__option" role="option" tabindex="-1">hello</div><div id="fx-slash2-help" class="combo__option" role="option" tabindex="-1">help</div><div id="fx-slash2-world" class="combo__option" role="option" tabindex="-1">world</div></div>
	</div>
	<p id="fx-slash2-out" class="fx-muted">submits: \(state.slashSubmits)</p>
	</form>
	</section>

	\(behaviourModalReturnHTML(state))

	\(behaviourIntoHTML(state))

	\(behaviourAppearHTML(state))

	\(behaviourClearHTML(state))

	<section class="fx-sec" id="fx-action-host"><h2>typed action · ancestor action key</h2>
	<p class="fx-muted">the rows carry only <code>data-action</code> and register nothing; the engine resolves the nearest one inside the container's boundary into <code>actionKey</code> on the event payload, and the container's <code>.onAction</code> decodes it into a typed value.</p>
	\(behaviourActionMenuHTML(state))
	</section>

	\(drawerSection)

	<section class="fx-sec"><h2>form semantics</h2>
	<form id="submit-form" class="fx-form" data-component-id="fx-submit" data-event="submit">
	<p><input id="submit-input" name="q" type="text" aria-label="query" placeholder="type and press enter"\(SubmitOnEnter().serializedAttribute)\(ClearOnSubmit().serializedAttribute)></p>
	<p><textarea id="submit-area" name="body" rows="2" aria-label="body"\(SubmitOnEnter().serializedAttribute)></textarea></p>
	<p><textarea id="submit-plain" name="plain" rows="2" aria-label="plain submit"\(SubmitOnEnter(mode: .plain).serializedAttribute)></textarea></p>
	<p><textarea id="submit-meta" name="meta" rows="2" aria-label="meta submit"\(SubmitOnEnter(mode: .meta).serializedAttribute)></textarea></p>
	<p><input id="submit-exempt" name="x" type="text" aria-label="exempt" placeholder="enter stays here"\(SubmitOnEnter().serializedAttribute) data-prevent-enter="false"></p>
	<p id="submit-out" class="fx-muted">last: \(htmlEscape(state.last))</p>
	<p id="submit-meta-out" class="fx-muted">meta: \(htmlEscape(state.lastMeta))</p>
	</form>
	<textarea id="grow" rows="1" aria-label="grow"\(Autogrow().serializedAttribute)></textarea>
	<p><input id="clamp" type="number" value="5" aria-label="clamp"\(NumberClamp(min: 1, max: 10).serializedAttribute)></p>
	</section>

	<section class="fx-sec" id="fx-upload" data-component-id="fx-upload"><h2>upload contract</h2>
	<p class="fx-muted">each zone posts to <code>/upload/contract</code> through the engine's XHR transport; the engine composes <code>&lt;destination&gt;/&lt;name&gt;</code> into <code>X-Upload-Path</code>, and the route echoes the path it received. the handler answers <code>.refresh</code>.</p>
	<div class="fx-upload-zone">\(zoneA)</div>
	<div class="fx-upload-zone">\(zoneB)</div>
	<div class="fx-upload-zone">\(zoneC)</div>
	<p id="upload-out-a" class="fx-muted">attachments: \(htmlEscape(state.upload(zone: "a")))</p>
	<p id="upload-out-b" class="fx-muted">docs: \(htmlEscape(state.upload(zone: "b")))</p>
	<p id="upload-out-c1" class="fx-muted">templated 1: \(htmlEscape(state.templatedUpload(0)))</p>
	<p id="upload-out-c2" class="fx-muted">templated 2: \(htmlEscape(state.templatedUpload(1)))</p>
	</section>

	<section class="fx-sec"><h2>theme choice</h2>
	<div class="fx-row"><button id="theme-system" type="button"\(ThemeChoice(mode: .system).serializedAttribute)>System</button><button id="theme-dark" type="button"\(ThemeChoice(mode: .dark).serializedAttribute)>Dark</button><button id="theme-light" type="button"\(ThemeChoice(mode: .light).serializedAttribute)>Light</button></div>
	</section>

	<div id="scroll-target" class="fx-sec"><h2>The scroll marker</h2><p class="fx-muted">data-scroll-to lands here.</p></div>

	<section class="fx-sec"><h2>island inertness</h2>
	<p class="fx-muted">the region below is island-mounted; a behavior inside it must stay inert.</p>
	<div id="fx-island" data-webui-island="behaviour-island" data-webui-args='{}'>
	<div id="island-follow"\(ScrollFollow().serializedAttribute) class="fx-thread" aria-label="island scroller"><p>island 1</p><p>island 2</p><p>island 3</p><p>island 4</p><p>island 5</p><p>island 6</p><p>island 7</p><p>island 8</p><p>island 9</p><p>island 10</p><p>island 11</p><p>island 12</p></div>
	</div>
	</section>

	\(headlessRegion)
	</main>
	"""
	let body = bootBody.isEmpty ? mainBody : bootBody
	// every behaviour page carries the patchable root, so a whole-page refresh
	// has an element to receive the bytes: the server names it
	// `WebUIServer.pageRegionID`.
	return WebUIDocument(
		title: "Behavior fixture",
		body: .trusted(Div(id: WebUIServer.pageRegionID) { Raw(.trusted(body)) }.markup.html),
		head: behaviourFixtureStyle,
		clientMode: ClientBoot(config: RuntimeConfig(
			renderToken: renderToken,
			capabilities: ["behaviour-island"]
		))
	).markup.html
}

// MARK: - responder

/// `/behaviour`: renders the fixture and registers the handlers its controls
/// name. every handler answers with a fragment, so the client consequences
/// that need a round trip (a dismiss close, a save, a submit) are driven by the
/// same wire path a real page uses — nothing is faked client-side.
struct BehaviourPageResponder: Responder {
	let state: BehaviourFixtureState
	let router: EventRouter

	func respond(to request: HTTPRequest) async throws -> HTTPResponse {
		let session = RenderSessionID(request.renderToken.value)
		router.begin(session)
		let state = self.state
		router.register(outcome: { _ in
			state.feed += 1
			return .fragments([FragmentUpdate(id: "feed", html: behaviourFeedHTML(state))])
		}, for: ComponentID("fx-patch"), in: session)
		// the streamed-delta fixture: one text op per click, never a replace —
		// the patch kind `capture()`'s follow loop has to see.
		router.register(outcome: { _ in
			.fragments([FragmentUpdate.text(id: "feed-tail", value: state.appendStreamLine())])
		}, for: ComponentID("fx-stream"), in: session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate(id: "layers", html: behaviourLayerAHTML())])
		}, for: ComponentID("fx-open-a"), in: session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate.append(id: "layers", html: behaviourLayerBHTML(), before: "layer-a")])
		}, for: ComponentID("fx-open-b"), in: session)
		// the server-armed popover: each trigger counts itself, arms the one
		// shared latch and answers with a patch of the slot. the render inside
		// `behaviourPopoversHTML` consumes the latch, so a click the browser
		// suppressed leaves the panel closed for every later render.
		router.register(outcome: { _ in
			state.armPopover("a")
			return .fragments([FragmentUpdate(id: "fx-pop-slot", html: behaviourPopoversHTML(state))])
		}, for: ComponentID("fx-pop-a"), in: session)
		router.register(outcome: { _ in
			state.armPopover("b")
			return .fragments([FragmentUpdate(id: "fx-pop-slot", html: behaviourPopoversHTML(state))])
		}, for: ComponentID("fx-pop-b"), in: session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate(id: "layer-a", html: "")])
		}, for: ComponentID("fx-close-a"), in: session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate(id: "layer-b", html: "")])
		}, for: ComponentID("fx-close-b"), in: session)
		// the round-trip dialog: open and close are both patches of the region
		// holding it, so the removal path — not Escape — returns focus to the
		// opener the close control names.
		router.register(outcome: { _ in
			state.dialogOpen = true
			return .fragments([FragmentUpdate(id: "fx-dialog-region", html: behaviourDialogRegionHTML(state))])
		}, for: ComponentID("fx-dialog-open"), in: session)
		router.register(outcome: { _ in
			state.dialogOpen = false
			return .fragments([FragmentUpdate(id: "fx-dialog-region", html: behaviourDialogRegionHTML(state))])
		}, for: ComponentID("fx-dialog-close"), in: session)
		// the empty-fragment dialog: open re-renders its host, close removes the
		// dialog element itself — a patch with no changed node.
		router.register(outcome: { _ in
			state.dialog2Open = true
			return .fragments([FragmentUpdate(id: "fx-dialog2-host", html: behaviourDialog2RegionHTML(state))])
		}, for: ComponentID("fx-dialog2-open"), in: session)
		router.register(outcome: { _ in
			state.dialog2Open = false
			return .fragments([FragmentUpdate(id: "fx-dialog2", html: "")])
		}, for: ComponentID("fx-dialog2-close"), in: session)
		// T26: the clicked button's own answer replaces the region holding it.
		router.register(outcome: { _ in
			state.t26 += 1
			return .fragments([FragmentUpdate(id: "t26-region", html: behaviourT26HTML(state))])
		}, for: ComponentID("fx-t26"), in: session)
		// the seeded draft: the switch changes the identity (and the seed with
		// it), the re-patch re-renders the same identity — both replace the region.
		router.register(outcome: { _ in
			state.switchDraftIdentity()
			return .fragments([FragmentUpdate(id: "fx-seed-region", html: behaviourSeedHTML(state))])
		}, for: ComponentID("fx-seed-switch"), in: session)
		router.register(outcome: { _ in
			.fragments([FragmentUpdate(id: "fx-seed-region", html: behaviourSeedHTML(state))])
		}, for: ComponentID("fx-seed-repatch"), in: session)
		// the roving bucket: one patch that renders bucket 1 collapsed and hands
		// the group to a fresh bind pass — the pass D5.5 is about.
		router.register(outcome: { _ in
			state.bucketCollapsed = true
			state.rovingRebinds += 1
			return .fragments([FragmentUpdate(id: "fx-roving-bucket-host", html: behaviourRovingBucketHTML(state))])
		}, for: ComponentID("fx-roving-rebind"), in: session)
		// the token form's submit: it must NOT fire while the palette holds a
		// highlighted row, so the echo is the D5.1 row's counter-evidence.
		router.register(outcome: { _ in
			state.slashSubmits += 1
			return .fragments([FragmentUpdate(id: "fx-slash2-out", html: "<p id=\"fx-slash2-out\" class=\"fx-muted\">submits: \(state.slashSubmits)</p>")])
		}, for: ComponentID("fx-slash-submit"), in: session)
		// the modal focus-return fixture: open, open-with-a-dead-declaration,
		// and the close both open buttons share. every answer replaces the
		// host, so the dialog is removed by a patch (D5.3's path).
		router.register(outcome: { _ in
			state.modal = 1
			return .fragments([FragmentUpdate(id: "fx-modal-slot", html: behaviourModalSlotHTML(state))])
		}, for: ComponentID("fx-modal-open"), in: session)
		router.register(outcome: { _ in
			state.modal = 2
			return .fragments([FragmentUpdate(id: "fx-modal-slot", html: behaviourModalSlotHTML(state))])
		}, for: ComponentID("fx-modal-open-gone"), in: session)
		router.register(outcome: { _ in
			state.modal = 0
			return .fragments([FragmentUpdate(id: "fx-modal-slot", html: behaviourModalSlotHTML(state))])
		}, for: ComponentID("fx-modal-close"), in: session)
		// focus into: opening inserts the dialog (a patch, so the binder runs on
		// a fresh node); closing replaces the host again, which removes the
		// dialog. the same handler serves both dialog shapes.
		router.register(outcome: { _ in
			if state.into == 1 { state.into = 0 } else { state.into = 1 }
			return .fragments([FragmentUpdate(id: "fx-into-host", html: behaviourIntoHTML(state))])
		}, for: ComponentID("fx-into-open"), in: session)
		router.register(outcome: { _ in
			if state.into == 2 { state.into = 0 } else { state.into = 2 }
			return .fragments([FragmentUpdate(id: "fx-into-host", html: behaviourIntoHTML(state))])
		}, for: ComponentID("fx-into-self-open"), in: session)
		// the same binder onto a target that is focusable on its own: the
		// stamp is the contract (D5.2) — a button keeps its own tab order.
		router.register(outcome: { _ in
			if state.into == 3 { state.into = 0 } else { state.into = 3 }
			return .fragments([FragmentUpdate(id: "fx-into-host", html: behaviourIntoHTML(state))])
		}, for: ComponentID("fx-into-focusable"), in: session)
		router.register(outcome: { _ in
			state.into = 0
			return .fragments([FragmentUpdate(id: "fx-into-host", html: behaviourIntoHTML(state))])
		}, for: ComponentID("fx-into-close"), in: session)
		// focus on appear: the `+` control patches the composer in, and the
		// binder on the fresh textarea takes focus only while it is vacant.
		router.register(outcome: { _ in
			state.appearOpen = true
			return .fragments([FragmentUpdate(id: "fx-appear-slot", html: behaviourAppearRegionHTML(state))])
		}, for: ComponentID("fx-appear-add"), in: session)
		// the draft store: a submit clears the control (the document handler) and
		// answers with a replacing patch of the region — the patch that used to
		// refill the field from `webui-draft:fx-clear`.
		router.register(outcome: { event in
			state.clearLast = event.string("text") ?? "(none)"
			return .fragments([FragmentUpdate(id: "fx-clear-region", html: behaviourClearHTML(state))])
		}, for: ComponentID("fx-clear"), in: session)
		router.register(outcome: { event in
			state.saved = event.string("title") ?? "(none)"
			return .fragments([
				FragmentUpdate(id: "inline-saved", html: "<p id=\"inline-saved\" class=\"fx-muted\">saved: \(htmlEscape(state.saved))</p>"),
			])
		}, for: ComponentID("fx-inline"), in: session)
		router.register(outcome: { event in
			let plain = event.string("plain") ?? ""
			state.last = !plain.isEmpty ? plain : (event.string("q") ?? "(none)")
			state.lastMeta = event.string("meta") ?? "(none)"
			return .fragments([
				FragmentUpdate(id: "submit-out", html: "<p id=\"submit-out\" class=\"fx-muted\">last: \(htmlEscape(state.last))</p>"),
				FragmentUpdate(id: "submit-meta-out", html: "<p id=\"submit-meta-out\" class=\"fx-muted\">meta: \(htmlEscape(state.lastMeta))</p>"),
			])
		}, for: ComponentID("fx-submit"), in: session)
		// one handler per destination: the engine's `upload-complete` event
		// carries the route's echo, the region renders it, and `.refresh` ships
		// the patch — no consumer JavaScript in the loop.
		router.register(outcome: { event in
			state.recordUpload(
				zone: "a",
				path: event.string("path") ?? "",
				name: event.string("name") ?? "",
				bytes: event.string("bytes") ?? ""
			)
			return .refresh
		}, for: ComponentID("fx-upload-a"), in: session)
		router.register(outcome: { event in
			state.recordUpload(
				zone: "b",
				path: event.string("path") ?? "",
				name: event.string("name") ?? "",
				bytes: event.string("bytes") ?? ""
			)
			return .refresh
		}, for: ComponentID("fx-upload-b"), in: session)
		// the templated zone: two uploads, two composed paths. the region keeps
		// both lines so the probe can read them without a reload, and the
		// handler answers `.refresh` exactly like the untemplated zones — the
		// template is a transport detail, not a second contract.
		router.register(outcome: { event in
			state.recordTemplatedUpload(
				path: event.string("path") ?? "",
				name: event.string("name") ?? "",
				bytes: event.string("bytes") ?? ""
			)
			return .refresh
		}, for: ComponentID("fx-upload-c"), in: session)
		let html = renderBehaviourPage(
			state: state,
			renderToken: request.renderToken.value,
			bareReader: request.query["bare"] == "reader",
			drawer: request.query["drawer"] == "1",
			boot: request.query["boot"] ?? ""
		)
		return HTTPResponse(headers: smokeHeaders(), body: .html(UnsafeMarkup.trusted(html)))
	}
}
