import WebUI
import WebUIDesignSystem
import WebUIServer

// the wave-4 event deck (W4.1): one control per deck event, each carrying its
// typed modifier and a handler that decodes the typed payload and renders it
// back into the family's log span. the page is what
// `designer/event-deck-probe.mjs` drives: the gate reads the stable control
// ids out of the served markup, drives each event in a real browser, asserts
// the outbound frame the engine sent (event name + typed payload), and asserts
// the update frame the server answered with (the decoded payload rendered
// back). a control declares exactly one event — the engine's narrow-by-default
// contract — so driving an un-declared event on a control must send nothing.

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

/// the log span, through the typed element bag: the id and the escaped text
/// are the two facts the gate reads.
func logSpan(_ spanID: String, _ message: String) -> ViewNode {
	Element(.span, [.id(spanID)]) { Text(message) }.viewNode
}

func logUpdate(_ spanID: String, _ message: String) -> [FragmentUpdate] {
	[FragmentUpdate(id: spanID, html: logSpan(spanID, message).markup.html)]
}

func deckLog(_ spanID: String, _ leading: String) -> ViewNode {
	Element(.pre, []) { logSpan(spanID, leading) }.styled(DeckStyles.log)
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
enum DeckStyles: StyleScope {
	/// every style the page can render, in emit order.
	static var allStyles: [Style] {
		[deck, intro, row, control, controlAnim, controlTran, log, scrollBox, scrollInner, audio]
	}

	/// the page frame: one bounded column of cards.
	static let deck = Style([
		.maxWidth(.px(1100)),
		decl(.margin, "0 auto"),
		.padding(.eight),
		.display(.flex),
		decl(.flexDirection, "column"),
		decl(.gap, "var(--space-5)"),
	])

	/// the intro paragraph: the rule the table spelled `.deck-intro p`.
	static let intro = Style([
		.color(.textMuted),
		.margin(.zero),
	])

	/// a row of controls.
	static let row = Style([
		.display(.flex),
		decl(.custom("flex-wrap"), "wrap"),
		decl(.gap, "var(--space-2)"),
		.alignItems(.center),
	])

	/// the control pill every deck event hangs off.
	///
	/// the two variants below concatenate these declarations rather than stacking
	/// a second style on the element, so the catalog has no rule no element
	/// names.
	private static let controlDecls: [StyleDecl] = [
		.display(.inlineBlock),
		decl(.custom("padding"), "6px 12px"),
		decl(.border, "1px solid var(--color-border-subtle, #d1d5db)"),
		.cornerRadius(.px(999)),
		decl(.custom("background"), "var(--color-surface-muted, #f3f4f6)"),
		.fontSize(.px(13)),
		decl(.custom("cursor"), "default"),
		.userSelect(.none),
	]

	/// the pill, as every plain control wears it.
	static let control = Style(controlDecls)

	/// the pill plus the one-shot flash the `animationend` control fires.
	static let controlAnim = Style(controlDecls + [decl(.custom("animation"), "br-pulse-soft 0.35s ease")])

	/// the pill plus the width transition the `transitionend` control fires.
	static let controlTran = Style(controlDecls + [decl(.custom("transition"), "width 0.3s ease")])

	/// a family log: the box the decoded payload lands in.
	static let log = Style([
		decl(.margin, "var(--space-3) 0 0"),
		.padding(.three),
		decl(.custom("background"), "var(--color-surface-muted, #f3f4f6)"),
		.cornerRadius(.px(8)),
		decl(.fontFamily, "ui-monospace, SFMono-Regular, Menlo, monospace"),
		.fontSize(.px(12)),
		decl(.custom("min-height"), "2.2em"),
		decl(.custom("white-space"), "pre-wrap"),
		decl(.custom("word-break"), "break-all"),
	])

	/// the scroll box the `scroll` control reports from.
	static let scrollBox = Style([
		.width(.px(360)),
		.height(.px(90)),
		.overflow(.auto),
		decl(.border, "1px solid var(--color-border-subtle, #d1d5db)"),
		.cornerRadius(.px(8)),
		.padding(.px(8)),
	])

	/// the box's inner content — a `Text` span, not a div, so this rule rides
	/// the span itself (the table spelled it `.deck-scroll-box span`).
	static let scrollInner = Style([
		.height(.px(280)),
		.display(.block),
		decl(.custom("white-space"), "nowrap"),
	])

	/// the silent media fixture beside the media controls.
	static let audio = Style([
		.width(.px(320)),
	])

	/// one declaration the typed factory list does not name, through the audited
	/// `raw` door.
	///
	/// the value is a literal, so a rejection is a programming error rather than
	/// a runtime input: it traps at the first render instead of shipping a rule
	/// that silently lost a declaration.
	private static func decl(_ property: CSSProperty, _ value: String) -> StyleDecl {
		guard let declaration = StyleDecl.raw(property, value) else {
			preconditionFailure("DeckStyles: a raw declaration is not legal css")
		}
		return declaration
	}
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
				Text("down").styled(DeckStyles.control).id("deck-pd").onFragments(.pointerdown) { e in
					logUpdate("pointer-log", pointerMessage("pointerdown", e.pointer()))
				}
				Text("move").styled(DeckStyles.control).id("deck-pm").onFragments(.pointermove) { e in
					logUpdate("pointer-log", pointerMessage("pointermove", e.pointer()))
				}
				Text("up").styled(DeckStyles.control).id("deck-pu").onFragments(.pointerup) { e in
					logUpdate("pointer-log", pointerMessage("pointerup", e.pointer()))
				}
				Text("cancel").styled(DeckStyles.control).id("deck-pc").onFragments(.pointercancel) { e in
					logUpdate("pointer-log", pointerMessage("pointercancel", e.pointer()))
				}
				Text("enter").styled(DeckStyles.control).id("deck-pe").onFragments(.pointerenter) { e in
					logUpdate("pointer-log", pointerMessage("pointerenter", e.pointer()))
				}
				Text("leave").styled(DeckStyles.control).id("deck-pl").onFragments(.pointerleave) { e in
					logUpdate("pointer-log", pointerMessage("pointerleave", e.pointer()))
				}
			}
			.styled(DeckStyles.row)
			deckLog("pointer-log", "pointer log")
		}

		// ── touch ──
		WebUICard(elevation: .outlined) {
			Heading("touch", level: .h2)
			Div {
				Text("start").styled(DeckStyles.control).id("deck-ts").onFragments(.touchstart) { e in
					logUpdate("touch-log", touchMessage("touchstart", e.touch()))
				}
				Text("move").styled(DeckStyles.control).id("deck-tm").onFragments(.touchmove) { e in
					logUpdate("touch-log", touchMessage("touchmove", e.touch()))
				}
				Text("end").styled(DeckStyles.control).id("deck-te").onFragments(.touchend) { e in
					logUpdate("touch-log", touchMessage("touchend", e.touch()))
				}
			}
			.styled(DeckStyles.row)
			deckLog("touch-log", "touch log")
		}

		// ── drag & drop ──
		WebUICard(elevation: .outlined) {
			Heading("drag & drop", level: .h2)
			Div {
				Text("start").styled(DeckStyles.control).id("deck-ds").onFragments(.dragstart) { e in
					logUpdate("drag-log", dragMessage("dragstart", e.drag()))
				}
				Text("drag").styled(DeckStyles.control).id("deck-dr").onFragments(.drag) { e in
					logUpdate("drag-log", dragMessage("drag", e.drag()))
				}
				Text("end").styled(DeckStyles.control).id("deck-de").onFragments(.dragend) { e in
					logUpdate("drag-log", dragMessage("dragend", e.drag()))
				}
				Text("enter").styled(DeckStyles.control).id("deck-denter").onFragments(.dragenter) { e in
					logUpdate("drag-log", dragMessage("dragenter", e.drag()))
				}
				Text("over").styled(DeckStyles.control).id("deck-dover").onFragments(.dragover) { e in
					logUpdate("drag-log", dragMessage("dragover", e.drag()))
				}
				Text("leave").styled(DeckStyles.control).id("deck-dleave").onFragments(.dragleave) { e in
					logUpdate("drag-log", dragMessage("dragleave", e.drag()))
				}
				Text("drop").styled(DeckStyles.control).id("deck-drop").onFragments(.drop) { e in
					logUpdate("drag-log", dragMessage("drop", e.drag()))
				}
			}
			.styled(DeckStyles.row)
			deckLog("drag-log", "drag log")
		}

		// ── clipboard ──
		WebUICard(elevation: .outlined) {
			Heading("clipboard", level: .h2)
			Div {
				Text("copy").styled(DeckStyles.control).id("deck-copy").onFragments(.copy) { e in
					logUpdate("clipboard-log", pasteMessage("copy", e.paste()))
				}
				Text("cut").styled(DeckStyles.control).id("deck-cut").onFragments(.cut) { e in
					logUpdate("clipboard-log", pasteMessage("cut", e.paste()))
				}
				Text("paste").styled(DeckStyles.control).id("deck-paste").onFragments(.paste) { e in
					logUpdate("clipboard-log", pasteMessage("paste", e.paste()))
				}
			}
			.styled(DeckStyles.row)
			deckLog("clipboard-log", "clipboard log")
		}

		// ── wheel & scroll ──
		WebUICard(elevation: .outlined) {
			Heading("wheel & scroll", level: .h2)
			Div {
				Text("wheel").styled(DeckStyles.control).id("deck-wheel").onFragments(.wheel) { e in
					logUpdate("scroll-log", "wheel dx=\(fmt(e.wheel().deltaX)) dy=\(fmt(e.wheel().deltaY))")
				}
				Div {
					Text("scroll me — the box reports its scrollTop/scrollLeft.")
						.styled(DeckStyles.scrollInner)
						.id("deck-scroll-inner")
				}
				.styled(DeckStyles.scrollBox)
				.id("deck-scroll")
				.onFragments(.scroll) { e in
					logUpdate("scroll-log", "scroll top=\(fmt(e.scroll().scrollTop)) left=\(fmt(e.scroll().scrollLeft))")
				}
			}
			.styled(DeckStyles.row)
			deckLog("scroll-log", "scroll log")
		}

		// ── misc ──
		WebUICard(elevation: .outlined) {
			Heading("misc", level: .h2)
			Div {
				Text("dblclick").styled(DeckStyles.control).id("deck-dbl").onFragments(.dblclick) { e in
					logUpdate("misc-log", pointerMessage("dblclick", e.pointer()))
				}
				Text("context menu").styled(DeckStyles.control).id("deck-ctx").onFragments(.contextmenu) { e in
					logUpdate("misc-log", pointerMessage("contextmenu", e.pointer()))
				}
				Text("animation").styled(DeckStyles.controlAnim).id("deck-anim").onFragments(.animationend) { e in
					logUpdate("misc-log", "animationend name=\(e.animation().animationName)")
				}
				Text("transition").styled(DeckStyles.controlTran).id("deck-tran").onFragments(.transitionend) { e in
					logUpdate("misc-log", "transitionend prop=\(e.transition().propertyName) t=\(fmt(e.transition().elapsedTime))")
				}
			}
			.styled(DeckStyles.row)
			deckLog("misc-log", "misc log")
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
					.id("deck-m-play")
					.onFragments(.play) { e in
						logUpdate("media-log", mediaMessage("play", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.id("deck-m-pause")
					.onFragments(.pause) { e in
						logUpdate("media-log", mediaMessage("pause", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.id("deck-m-ended")
					.onFragments(.ended) { e in
						logUpdate("media-log", mediaMessage("ended", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.id("deck-m-time")
					.onFragments(.timeupdate) { e in
						logUpdate("media-log", mediaMessage("timeupdate", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.id("deck-m-meta")
					.onFragments(.loadedmetadata) { e in
						logUpdate("media-log", mediaMessage("loadedmetadata", e.media()))
					}
				Audio(src: "about:blank", controls: false, muted: true) {}
					.flag(.playsinline)
					.attribute("preload", "metadata")
					.styled(DeckStyles.audio)
					.id("deck-m-err")
					.onFragments(.error) { e in
						logUpdate("media-log", mediaMessage("error", e.media()))
					}
			}
			.styled(DeckStyles.row)
			deckLog("media-log", "media log")
		}

		// ── narrow by default: a click-only control ──
		WebUICard(elevation: .outlined) {
			Heading("narrow by default", level: .h2)
			Paragraph("this control declares click only — hover/press noise must never reach it.")
			Div {
				Text("click only").styled(DeckStyles.control).id("deck-click").onFragments(.click) { e in
					logUpdate("click-log", "click target=\(e.targetID ?? "<none>")")
				}
			}
			.styled(DeckStyles.row)
			deckLog("click-log", "click log")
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
