import Logging
import WebUI

// MARK: - WebUI Toast
/// a transient notification card, dismissible, for the outcome of an action.
public struct WebUIToast: View, Dismissible {

	/// this component's own class for a shared tone. a tone this component
	/// never offered forwards the same pattern (`"toast--neutral"`) rather than
	/// silently rendering the default — the class stays an extension point.
	private static func classFor(_ tone: Tone) -> String {
		// `toast--primary` and `toast--secondary` have no rule in the sheet: the
		// component has always forwarded the pattern as an extension point.
		switch tone {
			case .neutral: return SheetClass.toastNeutral.css
			case .primary: return SheetClass("toast--primary").css
			case .secondary: return SheetClass("toast--secondary").css
			case .info: return SheetClass.toastInfo.css
			case .success: return SheetClass.toastSuccess.css
			case .warning: return SheetClass.toastWarning.css
			case .danger: return SheetClass.toastDanger.css
		}
	}

	public let tone: Tone
	public let message: String
	public let id: String?
	public let dismissible: Bool
	/// how long the toast stays before the engine dismisses it; `nil` ships no
	/// `data-toast-expire` attribute, so the toast lives until a patch removes it.
	public let expiresAfter: Duration?
	/// handler wired onto the close button; `nil` renders the static
	/// `data-dismiss` close-control marker only (the engine's `data-toast-expire`
	/// fallback fires that control when the toast declares no close event).
	public var onDismiss: DismissHandler?


	public init(
		tone: Tone = .info,
		message: String,
		id: String? = nil,
		dismissible: Bool = true,
		expiresAfter: Duration? = nil
	) {
		self.tone = tone
		self.message = message
		self.id = id
		self.dismissible = dismissible
		self.expiresAfter = expiresAfter
		self.onDismiss = nil
	}

	/// the toast's time-to-live in whole milliseconds — `Duration.seconds(4)` is
	/// `4000`. sub-millisecond fractions truncate, and a negative duration
	/// clamps to zero (the engine arms no timer for a non-positive value).
	package static func milliseconds(_ duration: Duration) -> Int {
		let parts = duration.components
		let ms = Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
		return max(0, ms)
	}

	public var dismissButtonClass: String { "toast__close" }
	public var dismissMarker: String { "data-dismiss" }
	public var dismissRootIdentifier: String? { id }

	public var body: some View {
		let dismissal = makeDismissal(ariaLabel: RenderContext.currentStrings.dismiss)
		// the toast root is not a dismiss layer: the close control keeps
		// `data-dismiss` as its own selector (the `data-toast-expire` fallback),
		// and the toast's TTL rides `data-toast-expire`.
		var attributes: [ElementAttribute] = [
			.class(ClassName(SheetClass.toast.css + " " + Self.classFor(tone))),
			.role(.alert),
		]
		if let elementID = dismissal.elementID ?? id {
			attributes.append(.id(elementID))
		}
		if let expiresAfter {
			attributes.append(.behavior(name: ClientAttribute.toastExpire.name.description,
										value: String(Self.milliseconds(expiresAfter))))
		}
		return Element(.div, attributes) {
			Element(.span, [.sheetClass(SheetClass.toastIcon)]) { EmptyView() }
			Element(.span, [.sheetClass(SheetClass.toastMessage)]) { Text(message) }
			if dismissible || onDismiss != nil {
				// the close button is `Dismissible`'s own bytes, so the root id
				// above is the token-seeded identity its handler receives.
				TrustedMarkup(dismissal.buttonHTML, from: .other("dismiss-button"))
			}
		}
	}
}

// MARK: - WebUI Empty State
/// the placeholder a page shows when a collection holds nothing: icon, title, message and one optional action.
///
/// the action can be a wired `<button>` (`action:`) or a real navigation link
/// (`linkAction:`), whose `href` runs through `sanitizeURL` like every other
/// link in the system.
public struct WebUIEmptyState: View {
	public let icon: IconName
	public let title: String
	public let message: String
	public let action: (label: String, id: String)?
	/// a navigation action: `(label, href)` renders an `<a class="button button--primary">`.
	public let linkAction: (label: String, href: String)?

	public init(
		icon: IconName = .inbox,
		title: String,
		message: String,
		action: (String, String)? = nil,
		linkAction: (String, String)? = nil
	) {
		self.icon = icon
		self.title = title
		self.message = message
		self.action = action
		self.linkAction = linkAction
	}

	public var body: some View {
		Element(.div, [.sheetClass(SheetClass.emptyState)]) {
			Element(.div, [.class("empty-state__icon fill-slot")]) {
				WebUIIcon(icon, size: .slot)
			}
			Element(.h3, [.sheetClass(SheetClass.emptyStateTitle)]) { Text(title) }
			Element(.p, [.sheetClass(SheetClass.emptyStateMessage)]) { Text(message) }
			if let (label, actionId) = action {
				Element(.button, [.class("button button--primary"), .id(actionId)]) { Text(label) }
			}
			if let (label, href) = linkAction {
				Element(.a, [.class("button button--primary"), .href(href)]) { Text(label) }
			}
		}
	}
}

// MARK: - WebUI Tooltip
/// a short label revealed around the content it describes.
///
/// the bubble is the sheet's css hover door: the container is the hover and
/// focus surface, and `.tooltip-container:hover .tooltip` /
/// `.tooltip-container:focus-within .tooltip` reveal the bubble. the component
/// emits no anchor attribute and no engine marker — no tooltip-specific script
/// ships and the engine's deleted hover group is not depended on.
public struct WebUITooltip: View {
	/// which edge of the content the bubble sits on.
	public enum Position: String, Sendable {
		case top    = "tooltip--top"
		case bottom = "tooltip--bottom"
		case left   = "tooltip--left"
		case right  = "tooltip--right"
	}

	public let text: String
	public let position: Position
	/// explicit id for the bubble; nil derives a stable slug from the label
	/// and position, so identical tooltips share one panel (and a caller that
	/// needs two distinct panels on one page names them).
	public let id: String?
	public let children: ViewNode

	public init(
	_ text: String,
		position: Position = .top,
		id: String? = nil,
		@ViewBuilder content: () -> ViewNode
	) {
		self.text = text
		self.position = position
		self.id = id
		self.children = content()
	}

	/// the sheet token for this side: the class the bubble carries, named once
	/// rather than derived from the raw value at the call site.
	private var sideToken: SheetClass {
		switch position {
			case .top: return SheetClass.tooltipTop
			case .bottom: return SheetClass.tooltipBottom
			case .left: return SheetClass.tooltipLeft
			case .right: return SheetClass.tooltipRight
		}
	}

	/// fnv-1a over the bubble's own content: stable across renders and
	/// processes, so the server-rendered id and a later re-render agree.
	private var panelID: String {
		if let id { return id }
		var hash: UInt32 = 2_166_136_261
		for byte in "\(position.rawValue)|\(text)".utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16_777_619
		}
		return "tooltip-\(String(hash, radix: 16))"
	}

	public var body: some View {
		let panel = panelID
		return Element(.div, [
			.sheetClass(SheetClass.tooltipContainer),
			.aria([.describedby(panel)]),
		]) {
			children
			Element(.div, [
				.class(ClassName(SheetClass.tooltip.css + " " + sideToken.css)),
				.id(panel),
				.role(.tooltip),
			]) {
				Element(.span, [.sheetClass(SheetClass.tooltipArrow)]) { EmptyView() }
				Element(.span, [.sheetClass(SheetClass.tooltipText)]) { Text(text) }
			}
		}
	}
}

// MARK: - WebUIToast typed identity door

public extension WebUIToast {
	/// the typed door: the toast's root id is the identity its dismiss handler
	/// receives as `me`.
	init(
		tone: Tone = .info,
		message: String,
		id: some DOMTarget,
		dismissible: Bool = true
	) {
		self.init(tone: tone, message: message, id: id.idToken, dismissible: dismissible)
	}

	/// the typed door for a declaration-site identity.
	init(
		tone: Tone = .info,
		message: String,
		id: ElementID,
		dismissible: Bool = true
	) {
		self.init(tone: tone, message: message, id: id.domID, dismissible: dismissible)
	}
}
