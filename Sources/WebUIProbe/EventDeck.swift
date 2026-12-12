import WebUI
import WebUIDesignSystem
import WebUIServer

// the wave-4 event deck (W4.1): one control per deck event, each carrying its
// typed modifier and a handler that decodes the typed payload and renders it
// back into the family's log span. the page is what
// `designer/event-deck-probe.mjs` drives: the gate reads the stable control
// names out of the served markup, drives each event in a real browser, asserts
// the outbound frame the engine sent (event name + typed payload), and asserts
// the update frame the server answered with (the decoded payload rendered
// back). a control declares exactly one event — the engine's narrow-by-default
// contract — so driving an un-declared event on a control must send nothing.
//
// the page names no dom id freehand: every control is a ``DeckControl`` case,
// every family log a ``DeckLogRegion`` case, and every name the gate reads is a
// ``DeckHook`` value. a dom target's id is an opaque token (`i-<8 base36>`), so
// the gate addresses `[data-testid="…"]` beside it.

// MARK: - the page's identity vocabulary

/// every family log the deck renders: one declaration per span a patch
/// replaces.
///
/// the id the initial render carries and the id the handler's fragment patch
/// replaces are the same case, so the two halves cannot drift.
@IDScope
enum DeckLogRegion {
	/// the pointer family's log.
	case pointerLog
	/// the touch family's log.
	case touchLog
	/// the drag & drop family's log.
	case dragLog
	/// the clipboard family's log.
	case clipboardLog
	/// the wheel & scroll family's log.
	case scrollLog
	/// the misc family's log.
	case miscLog
	/// the media family's log.
	case mediaLog
	/// the narrow-by-default control's log.
	case clickLog
}

/// every control the deck renders: one declaration per element an event hangs
/// off, plus the two elements inside the scroll control the page addresses.
@IDScope
enum DeckControl {
	/// pointerdown.
	case pointerDown
	/// pointermove.
	case pointerMove
	/// pointerup.
	case pointerUp
	/// pointercancel.
	case pointerCancel
	/// pointerenter.
	case pointerEnter
	/// pointerleave.
	case pointerLeave
	/// touchstart.
	case touchStart
	/// touchmove.
	case touchMove
	/// touchend.
	case touchEnd
	/// dragstart.
	case dragStart
	/// drag.
	case dragMove
	/// dragend.
	case dragEnd
	/// dragenter.
	case dragEnter
	/// dragover.
	case dragOver
	/// dragleave.
	case dragLeave
	/// drop.
	case dropTarget
	/// copy.
	case copy
	/// cut.
	case cut
	/// paste.
	case paste
	/// wheel.
	case wheel
	/// the scrolling box the scroll event reports from.
	case scrollBox
	/// the box's inner content.
	case scrollInner
	/// dblclick.
	case doubleClick
	/// contextmenu.
	case contextMenu
	/// animationend.
	case animation
	/// transitionend.
	case transition
	/// the play fixture.
	case mediaPlay
	/// the pause fixture.
	case mediaPause
	/// the ended fixture.
	case mediaEnded
	/// the timeupdate fixture.
	case mediaTime
	/// the loadedmetadata fixture.
	case mediaMetadata
	/// the error fixture.
	case mediaError
	/// the click-only control.
	case clickOnly
}

/// the readable names `designer/event-deck-probe.mjs` addresses.
///
/// a dom target's id is an opaque token, so a gate never selects one: every
/// element the probe drives or reads carries `data-testid` beside its id, and
/// these raw values are exactly the names the page shipped before the ids were
/// minted.
enum DeckHook: String, TestHook {
	// MARK: pointer
	case pointerDown = "deck-pd"
	case pointerMove = "deck-pm"
	case pointerUp = "deck-pu"
	case pointerCancel = "deck-pc"
	case pointerEnter = "deck-pe"
	case pointerLeave = "deck-pl"

	// MARK: touch
	case touchStart = "deck-ts"
	case touchMove = "deck-tm"
	case touchEnd = "deck-te"

	// MARK: drag & drop
	case dragStart = "deck-ds"
	case dragMove = "deck-dr"
	case dragEnd = "deck-de"
	case dragEnter = "deck-denter"
	case dragOver = "deck-dover"
	case dragLeave = "deck-dleave"
	case dropTarget = "deck-drop"

	// MARK: clipboard
	case copy = "deck-copy"
	case cut = "deck-cut"
	case paste = "deck-paste"

	// MARK: wheel & scroll
	case wheel = "deck-wheel"
	case scrollBox = "deck-scroll"
	case scrollInner = "deck-scroll-inner"

	// MARK: misc
	case doubleClick = "deck-dbl"
	case contextMenu = "deck-ctx"
	case animation = "deck-anim"
	case transition = "deck-tran"

	// MARK: media
	case mediaPlay = "deck-m-play"
	case mediaPause = "deck-m-pause"
	case mediaEnded = "deck-m-ended"
	case mediaTime = "deck-m-time"
	case mediaMetadata = "deck-m-meta"
	case mediaError = "deck-m-err"

	// MARK: narrow by default
	case clickOnly = "deck-click"

	// MARK: the family logs
	case pointerLog = "pointer-log"
	case touchLog = "touch-log"
	case dragLog = "drag-log"
	case clipboardLog = "clipboard-log"
	case scrollLog = "scroll-log"
	case miscLog = "misc-log"
	case mediaLog = "media-log"
	case clickLog = "click-log"
}

extension DeckLogRegion {
	/// the gate-facing name of this family log.
	///
	/// the switch is total, so a region added later is a compile error here
	/// rather than a log the probe cannot read.
	var hook: DeckHook {
		switch self {
		case .pointerLog: return .pointerLog
		case .touchLog: return .touchLog
		case .dragLog: return .dragLog
		case .clipboardLog: return .clipboardLog
		case .scrollLog: return .scrollLog
		case .miscLog: return .miscLog
		case .mediaLog: return .mediaLog
		case .clickLog: return .clickLog
		}
	}
}

// MARK: - payload echo helpers
//
// every handler renders its decoded typed payload back into the family log, so
// the inbound update frame a gate asserts on is proof the server decoded the
// exact payload the wire carried.

func fmt(_ n: Double) -> String {
	n == n.rounded() ? String(Int(n)) : String(n)
}

func pointerMessage(_ name: String, _ p: PointerPayload?) -> String {
	guard let p else { return "\(name) no-pointer-payload" }
	return "\(name) x=\(fmt(p.x)) y=\(fmt(p.y)) button=\(p.button) buttons=\(p.buttons)"
}

func touchMessage(_ name: String, _ t: TouchPayload?) -> String {
	guard let t else { return "\(name) no-touch-payload" }
	return "\(name) x=\(fmt(t.x)) y=\(fmt(t.y)) id=\(t.identifier) touches=\(t.touches)"
}

func dragMessage(_ name: String, _ d: DragPayload) -> String {
	var parts = [name]
	for (key, value) in d.data.sorted(by: { $0.key < $1.key }) {
		parts.append("\(key)=\(value)")
	}
	for file in d.files {
		parts.append("file=\(file.name) size=\(file.size) type=\(file.type)")
	}
	return parts.joined(separator: " ")
}

func pasteMessage(_ name: String, _ p: PastePayload) -> String {
	"\(name) text=\(p.text ?? "<nil>") html=\(p.html ?? "<nil>")"
}

func mediaMessage(_ name: String, _ m: MediaPayload) -> String {
	let code = m.code.map { " code=\($0)" } ?? ""
	return "\(name) t=\(fmt(m.currentTime)) d=\(fmt(m.duration)) rs=\(m.readyState)\(code)"
}

/// the log span, through the typed element bag: the region's minted id, the
/// gate's hook, and the escaped text.
func logSpan(_ region: DeckLogRegion, _ message: String) -> ViewNode {
	Element(.span, [.id(region), .testHook(region.hook)]) { Text(message) }.viewNode
}

/// one family log's tip as a typed patch: the region the span carries is the
/// target the engine replaces, and the content is the same span the page
/// renders, so a patch cannot address a log the page does not have.
func logUpdate(_ region: DeckLogRegion, _ message: String) -> [FragmentUpdate] {
	[FragmentUpdate(.replace(region) { logSpan(region, message) })]
}

func deckLog(_ region: DeckLogRegion, _ leading: String) -> ViewNode {
	Element(.pre, []) { logSpan(region, leading) }.styled(DeckStyles.log)
}

// MARK: - the deck's style catalog

/// the deck page's closed style catalog, co-located with the markup it dresses.
///
/// this replaces the page-scoped css table the document used to hand its
/// raw-styles door. the declarations are the table's, in the table's order;
/// the selectors are the catalog's own style tokens, so the deck names no class
/// the shipped sheet might also declare.
///
/// two rules the table spelled as descendant selectors are element-scoped here:
/// `.deck-intro p` and `.deck-scroll-box span` carry declarations their parent
/// does not, and a ``Style``'s branch re-emits the style's own declarations
/// under the scoped selector rather than a child's — so each rides the element
/// it dresses.
///
/// the table's `@keyframes deck-pulse` block has no home in this vocabulary: a
/// ``Style`` compiles to one class rule and its branches, and an at-rule block
/// is neither, so the animation names the sheet's own `br-pulse-soft` — the
/// same one-shot opacity flash, declared once in `designer/assets/design-system.css`
/// instead of twice.
///
/// every declaration the typed factory list names is a factory; the rest ride
/// the audited ``StyleDecl/raw(_:_:)`` door through `compactMap`, so a value
/// that door rejects is dropped from the rule rather than trapped.
enum DeckStyles: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] {
		[deck, intro, row, control, controlAnim, controlTran, log, scrollBox, scrollInner, audio]
	}

	/// the page frame: one bounded column of cards.
	static let deck = Style([
		.maxWidth(.px(1100)),
		StyleDecl.raw(.margin, "0 auto"),
		.padding(.eight),
		.display(.flex),
		.flexDirection(.column),
		.gap(.five),
	].compactMap { $0 })

	/// the intro paragraph: the rule the table spelled `.deck-intro p`.
	static let intro = Style([
		.color(.textMuted),
		.margin(.zero),
	])

	/// a row of controls.
	static let row = Style([
		.display(.flex),
		.flexWrap(.wrap),
		.gap(.two),
		.alignItems(.center),
	])

	/// the control pill every deck event hangs off.
	///
	/// the two variants below concatenate these declarations rather than stacking
	/// a second style on the element, so the catalog has no rule no element
	/// names.
	private static let controlDecls: [StyleDecl] = [
		.display(.inlineBlock),
		StyleDecl.raw(.padding, "6px 12px"),
		StyleDecl.raw(.border, "1px solid var(--color-border-subtle, #d1d5db)"),
		.cornerRadius(.px(999)),
		StyleDecl.raw(.custom("background"), "var(--color-surface-muted, #f3f4f6)"),
		.fontSize(.px(13)),
		.cursor(.default),
		.userSelect(.none),
	].compactMap { $0 }

	/// the pill, as every plain control wears it.
	static let control = Style(controlDecls)

	/// the pill plus the one-shot flash the `animationend` control fires.
	static let controlAnim = Style(controlDecls + [
		StyleDecl.raw(.custom("animation"), "br-pulse-soft 0.35s ease"),
	].compactMap { $0 })

	/// the pill plus the width transition the `transitionend` control fires.
	///
	/// the width is explicit because a css transition cannot interpolate from
	/// `auto`: the gate drives this control's width to a longer value, and an
	/// element that starts at `auto` jumps there without ever firing
	/// `transitionend`.
	static let controlTran = Style(controlDecls + [
		.width(.px(120)),
		StyleDecl.raw(.custom("transition"), "width 0.3s ease"),
	].compactMap { $0 })

	/// a family log: the box the decoded payload lands in.
	static let log = Style([
		StyleDecl.raw(.margin, "var(--space-3) 0 0"),
		.padding(.three),
		StyleDecl.raw(.custom("background"), "var(--color-surface-muted, #f3f4f6)"),
		.cornerRadius(.px(8)),
		StyleDecl.raw(.fontFamily, "ui-monospace, SFMono-Regular, Menlo, monospace"),
		.fontSize(.px(12)),
		.minHeight(.em(2.2)),
		.whiteSpace(.preWrap),
		StyleDecl.raw(.custom("word-break"), "break-all"),
	].compactMap { $0 })

	/// the scroll box the `scroll` control reports from.
	static let scrollBox = Style([
		.width(.px(360)),
		.height(.px(90)),
		.overflow(.auto),
		StyleDecl.raw(.border, "1px solid var(--color-border-subtle, #d1d5db)"),
		.cornerRadius(.px(8)),
		.padding(.px(8)),
	].compactMap { $0 })

	/// the box's inner content — a `Text` span, not a div, so this rule rides
	/// the span itself (the table spelled it `.deck-scroll-box span`).
	static let scrollInner = Style([
		.height(.px(280)),
		.display(.block),
		.whiteSpace(.nowrap),
	])

	/// the silent media fixture beside the media controls.
	static let audio = Style([
		.width(.px(320)),
	])
}

// MARK: - the deck document

struct DeckDocument: View {
	/// the per-render token the server minted, echoed into the page's
	/// `RuntimeConfig` so the websocket frames bind back to this render's
	/// session (AGENTS.md security invariant 11).
	let renderToken: String
	/// the build stamp the app minted, folded into the page's config.
	let buildStamp: String?

	init(renderToken: String = "", buildStamp: String? = nil) {
		self.renderToken = renderToken
		self.buildStamp = buildStamp
	}

	var body: some View {
		WebUIDocument(
			title: "Event deck · wave 4",
			body: { deckBody() },
			runtimeConfig: renderToken.isEmpty ? nil : RuntimeConfig(
				renderToken: renderToken,
				buildStamp: buildStamp
			),
			// the deck is a probe fixture: `designer/event-deck-probe.mjs`
			// drives its media controls with data:-uri wavs, which the default
			// `default-src 'self'` policy blocks with MEDIA_ERR_SRC_NOT_SUPPORTED.
			// this one page relaxes media-src so the media pipeline is real;
			// framework defaults are untouched.
			contentSecurityPolicyExtras: "media-src 'self' data: blob:;"
		)
	}
}

// MARK: - the deck body

func deckBody() -> ViewNode {
	Div {
		Div {
			Heading("Event deck", level: .h1)
			Paragraph("one control per wave-4 event, each declaring exactly the one event its typed modifier names — the engine's narrow-by-default contract. drive a control and the outbound frame round-trips; the server decodes the typed payload and renders it into the family log.")
				.styled(DeckStyles.intro)
		}

		// ── pointer ──
		WebUICard(elevation: .outlined) {
			Heading("pointer", level: .h2)
			Div {
				Text("down").styled(DeckStyles.control)
					.region(DeckControl.pointerDown)
					.testHook(DeckHook.pointerDown)
					.onFragments(.pointerdown) { e in
						logUpdate(.pointerLog, pointerMessage("pointerdown", e.pointer()))
					}
				Text("move").styled(DeckStyles.control)
					.region(DeckControl.pointerMove)
					.testHook(DeckHook.pointerMove)
					.onFragments(.pointermove) { e in
						logUpdate(.pointerLog, pointerMessage("pointermove", e.pointer()))
					}
				Text("up").styled(DeckStyles.control)
					.region(DeckControl.pointerUp)
					.testHook(DeckHook.pointerUp)
					.onFragments(.pointerup) { e in
						logUpdate(.pointerLog, pointerMessage("pointerup", e.pointer()))
					}
				Text("cancel").styled(DeckStyles.control)
					.region(DeckControl.pointerCancel)
					.testHook(DeckHook.pointerCancel)
					.onFragments(.pointercancel) { e in
						logUpdate(.pointerLog, pointerMessage("pointercancel", e.pointer()))
					}
				Text("enter").styled(DeckStyles.control)
					.region(DeckControl.pointerEnter)
					.testHook(DeckHook.pointerEnter)
					.onFragments(.pointerenter) { e in
						logUpdate(.pointerLog, pointerMessage("pointerenter", e.pointer()))
					}
				Text("leave").styled(DeckStyles.control)
					.region(DeckControl.pointerLeave)
					.testHook(DeckHook.pointerLeave)
					.onFragments(.pointerleave) { e in
						logUpdate(.pointerLog, pointerMessage("pointerleave", e.pointer()))
					}
			}
			.styled(DeckStyles.row)
			deckLog(.pointerLog, "pointer log")
		}

		// ── touch ──
		WebUICard(elevation: .outlined) {
			Heading("touch", level: .h2)
			Div {
				Text("start").styled(DeckStyles.control)
					.region(DeckControl.touchStart)
					.testHook(DeckHook.touchStart)
					.onFragments(.touchstart) { e in
						logUpdate(.touchLog, touchMessage("touchstart", e.touch()))
					}
				Text("move").styled(DeckStyles.control)
					.region(DeckControl.touchMove)
					.testHook(DeckHook.touchMove)
					.onFragments(.touchmove) { e in
						logUpdate(.touchLog, touchMessage("touchmove", e.touch()))
					}
				Text("end").styled(DeckStyles.control)
					.region(DeckControl.touchEnd)
					.testHook(DeckHook.touchEnd)
					.onFragments(.touchend) { e in
						logUpdate(.touchLog, touchMessage("touchend", e.touch()))
					}
			}
			.styled(DeckStyles.row)
			deckLog(.touchLog, "touch log")
		}

		// ── drag & drop ──
		WebUICard(elevation: .outlined) {
			Heading("drag & drop", level: .h2)
			Div {
				Text("start").styled(DeckStyles.control)
					.region(DeckControl.dragStart)
					.testHook(DeckHook.dragStart)
					.onFragments(.dragstart) { e in
						logUpdate(.dragLog, dragMessage("dragstart", e.drag()))
					}
				Text("drag").styled(DeckStyles.control)
					.region(DeckControl.dragMove)
					.testHook(DeckHook.dragMove)
					.onFragments(.drag) { e in
						logUpdate(.dragLog, dragMessage("drag", e.drag()))
					}
				Text("end").styled(DeckStyles.control)
					.region(DeckControl.dragEnd)
					.testHook(DeckHook.dragEnd)
					.onFragments(.dragend) { e in
						logUpdate(.dragLog, dragMessage("dragend", e.drag()))
					}
				Text("enter").styled(DeckStyles.control)
					.region(DeckControl.dragEnter)
					.testHook(DeckHook.dragEnter)
					.onFragments(.dragenter) { e in
						logUpdate(.dragLog, dragMessage("dragenter", e.drag()))
					}
				Text("over").styled(DeckStyles.control)
					.region(DeckControl.dragOver)
					.testHook(DeckHook.dragOver)
					.onFragments(.dragover) { e in
						logUpdate(.dragLog, dragMessage("dragover", e.drag()))
					}
				Text("leave").styled(DeckStyles.control)
					.region(DeckControl.dragLeave)
					.testHook(DeckHook.dragLeave)
					.onFragments(.dragleave) { e in
						logUpdate(.dragLog, dragMessage("dragleave", e.drag()))
					}
				Text("drop").styled(DeckStyles.control)
					.region(DeckControl.dropTarget)
					.testHook(DeckHook.dropTarget)
					.onFragments(.drop) { e in
						logUpdate(.dragLog, dragMessage("drop", e.drag()))
					}
			}
			.styled(DeckStyles.row)
			deckLog(.dragLog, "drag log")
		}

		// ── clipboard ──
		WebUICard(elevation: .outlined) {
			Heading("clipboard", level: .h2)
			Div {
				Text("copy").styled(DeckStyles.control)
					.region(DeckControl.copy)
					.testHook(DeckHook.copy)
					.onFragments(.copy) { e in
						logUpdate(.clipboardLog, pasteMessage("copy", e.paste()))
					}
				Text("cut").styled(DeckStyles.control)
					.region(DeckControl.cut)
					.testHook(DeckHook.cut)
					.onFragments(.cut) { e in
						logUpdate(.clipboardLog, pasteMessage("cut", e.paste()))
					}
				Text("paste").styled(DeckStyles.control)
					.region(DeckControl.paste)
					.testHook(DeckHook.paste)
					.onFragments(.paste) { e in
						logUpdate(.clipboardLog, pasteMessage("paste", e.paste()))
					}
			}
			.styled(DeckStyles.row)
			deckLog(.clipboardLog, "clipboard log")
		}

		// ── wheel & scroll ──
		WebUICard(elevation: .outlined) {
			Heading("wheel & scroll", level: .h2)
			Div {
				Text("wheel").styled(DeckStyles.control)
					.region(DeckControl.wheel)
					.testHook(DeckHook.wheel)
					.onFragments(.wheel) { e in
						logUpdate(.scrollLog, "wheel dx=\(fmt(e.wheel().deltaX)) dy=\(fmt(e.wheel().deltaY))")
					}
				Div {
					Text("scroll me — the box reports its scrollTop/scrollLeft.")
						.styled(DeckStyles.scrollInner)
						.region(DeckControl.scrollInner)
						.testHook(DeckHook.scrollInner)
				}
				.styled(DeckStyles.scrollBox)
				.region(DeckControl.scrollBox)
				.testHook(DeckHook.scrollBox)
				.onFragments(.scroll) { e in
					logUpdate(.scrollLog, "scroll top=\(fmt(e.scroll().scrollTop)) left=\(fmt(e.scroll().scrollLeft))")
				}
			}
			.styled(DeckStyles.row)
			deckLog(.scrollLog, "scroll log")
		}

		// ── misc ──
		WebUICard(elevation: .outlined) {
			Heading("misc", level: .h2)
			Div {
				Text("dblclick").styled(DeckStyles.control)
					.region(DeckControl.doubleClick)
					.testHook(DeckHook.doubleClick)
					.onFragments(.dblclick) { e in
						logUpdate(.miscLog, pointerMessage("dblclick", e.pointer()))
					}
				Text("context menu").styled(DeckStyles.control)
					.region(DeckControl.contextMenu)
					.testHook(DeckHook.contextMenu)
					.onFragments(.contextmenu) { e in
						logUpdate(.miscLog, pointerMessage("contextmenu", e.pointer()))
					}
				Text("animation").styled(DeckStyles.controlAnim)
					.region(DeckControl.animation)
					.testHook(DeckHook.animation)
					.onFragments(.animationend) { e in
						logUpdate(.miscLog, "animationend name=\(e.animation().animationName)")
					}
				Text("transition").styled(DeckStyles.controlTran)
					.region(DeckControl.transition)
					.testHook(DeckHook.transition)
					.onFragments(.transitionend) { e in
						logUpdate(.miscLog, "transitionend prop=\(e.transition().propertyName) t=\(fmt(e.transition().elapsedTime))")
					}
			}
			.styled(DeckStyles.row)
			deckLog(.miscLog, "misc log")
		}

		// ── media ──
		WebUICard(elevation: .outlined) {
			Heading("media", level: .h2)
			Div {
				// the typed media primitive: the deck's silent fixtures mount
				// with `src` empty and are pointed at a data: wav by the gate.
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaPlay)
					.testHook(DeckHook.mediaPlay)
					.onFragments(.play) { e in
						logUpdate(.mediaLog, mediaMessage("play", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaPause)
					.testHook(DeckHook.mediaPause)
					.onFragments(.pause) { e in
						logUpdate(.mediaLog, mediaMessage("pause", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaEnded)
					.testHook(DeckHook.mediaEnded)
					.onFragments(.ended) { e in
						logUpdate(.mediaLog, mediaMessage("ended", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaTime)
					.testHook(DeckHook.mediaTime)
					.onFragments(.timeupdate) { e in
						logUpdate(.mediaLog, mediaMessage("timeupdate", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaMetadata)
					.testHook(DeckHook.mediaMetadata)
					.onFragments(.loadedmetadata) { e in
						logUpdate(.mediaLog, mediaMessage("loadedmetadata", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.region(DeckControl.mediaError)
					.testHook(DeckHook.mediaError)
					.onFragments(.error) { e in
						logUpdate(.mediaLog, mediaMessage("error", e.media()))
					}
			}
			.styled(DeckStyles.row)
			deckLog(.mediaLog, "media log")
		}

		// ── narrow by default: a click-only control ──
		WebUICard(elevation: .outlined) {
			Heading("narrow by default", level: .h2)
			Paragraph("this control declares click only — hover/press noise must never reach it.")
			Div {
				Text("click only").styled(DeckStyles.control)
					.region(DeckControl.clickOnly)
					.testHook(DeckHook.clickOnly)
					.onFragments(.click) { e in
						logUpdate(.clickLog, "click target=\(e.targetID ?? "<none>")")
					}
			}
			.styled(DeckStyles.row)
			deckLog(.clickLog, "click log")
		}
	}
	.styled(DeckStyles.deck)
	.styleScope(DeckStyles.self)
}

// MARK: - the page and its app

/// `/` — the deck document, rendered per request.
struct DeckPage: WebPage {
	static func document(for request: HTTPRequest, runtime: RuntimeConfig) throws -> any BufferRendering {
		DeckDocument(
			renderToken: runtime.renderToken ?? request.renderToken.value,
			buildStamp: runtime.buildStamp
		)
	}
}

struct DeckPath: StaticRoutePath {
	static let pattern = PathPattern("/")
}

/// `WebUIProbe --event-deck [port]` — the wave-4 deck server.
///
/// the port rides the selector positionally (`--event-deck 39000`), which is
/// what the designer script passes; `--port N` still works.
struct EventDeckApp: WebApp {
	let port: Int

	init() {
		self.port = selectorPort("--event-deck", default: 39000)
	}

	var configuration: WebUIServerConfig { WebUIServerConfig(port: port) }

	var body: [WebSceneItem] {
		WebSceneItem.page(DeckPath.self, DeckPage.self)
	}
}
