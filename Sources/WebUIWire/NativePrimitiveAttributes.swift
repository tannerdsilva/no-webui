// the native primitive attribute contract.
//
// the runtime and the wave b components speak to the browser through one small
// frozen set of attribute names: the native <dialog> hooks, the native
// popover/popovertarget wiring, the css anchor hooks, and the morph-frozen
// hooks (data-dialog, data-key-activate, data-toast-expire,
// data-submit-on-enter, data-reorder). this file is the one typed swift door
// for that vocabulary: a closed enum of attribute names, typed value builders,
// and emitters that produce the exact `name="value"` bytes the engine expects
// (the bare `name` form when the value is empty, the framework's canonical
// presence spelling).
//
// the contract is the shared wire between the frozen kernel drivers, the wave b
// components that emit the attributes, and the css anchor path. a rename in the
// runtime cannot drift from the swift constants: `NativePrimitiveContractTests`
// pins every swift constant against the selector the engine tree reads.
//
// wasm-clean by construction: no Foundation, no Dispatch, no platform imports —
// `String`, `[UInt8]` and the leaf's own `htmlEscape`/`writeEscapedAttributeBytes`
// only. the islands do not reference it today, so it is host-only in practice,
// but it lives ungated in the wire leaf so either side can share the vocabulary.

// MARK: - the attribute names

/// the frozen attribute-name vocabulary shared by the native dialog, popover,
/// css anchor and morph hooks.
///
/// one case per attribute name the runtime reads or writes; the raw value is
/// the exact spelling on the wire. a callsite names a case, never a string.
public enum NativePrimitiveHook: String, Sendable, Hashable, CaseIterable {
	// native <dialog> hooks
	/// the native `<dialog>` driver marker; the value names the close-event
	/// target component id (empty is the bare presence attribute).
	case dialog = "data-dialog"
	/// the native `<dialog open>` server-open presence the driver promotes
	/// with `showModal()`.
	case dialogOpen = "open"
	/// the existing `data-event` token a native primitive control declares
	/// (the dialog close event is `data-event="close"`).
	case dialogEvent = "data-event"

	// native popover hooks
	/// the native `popover` attribute on the panel; bare is `auto`, the
	/// explicit form is `manual`.
	case popover = "popover"
	/// the trigger's native `popovertarget`: the panel id it opens.
	case popoverTarget = "popovertarget"
	/// the trigger's native `popovertargetaction`: `toggle`, `show` or `hide`.
	case popoverTargetAction = "popovertargetaction"
	/// the boot-sync marker the kernel watches for server-state popover
	/// wiring; the value names the paired panel id (empty is a bare marker).
	case popoverSync = "data-popover"

	// css anchor hooks shared by the native path and the frozen fallback
	/// the declared anchor placement (``AnchorPlacement`` serialization).
	case anchor = "data-anchor"
	/// the id of the element a placed layer resolves against.
	case anchorTo = "data-anchor-to"
	/// which resolver placed the layer: `css`, `js` or `cursor`.
	case anchorMode = "data-webui-anchor-mode"
	/// the top-layer promotion the driver recorded: `popover` or `positioned`.
	case layer = "data-webui-layer"

	// morph-frozen hooks (data-dialog is listed with the dialog hooks above)
	/// enter/space activates the element through the click path.
	case keyActivate = "data-key-activate"
	/// the toast time-to-live in milliseconds.
	case toastExpire = "data-toast-expire"
	/// enter submits the control (bare keeps the legacy rule; `plain`/`meta`
	/// opt a textarea in to a submit gesture).
	case submitOnEnter = "data-submit-on-enter"
	/// the hidden input id a reorder writes the new order into.
	case reorder = "data-reorder"
	/// skip value/checked restore across a patch.
	case noRestore = "data-no-restore"
	/// the stable identity a control is keyed by across a replacement.
	case webuiKey = "data-webui-key"
	/// the key a scrolled region's offset is remembered under.
	case scrollKey = "data-scroll-key"
	/// the id focus returns to when a layer closes (empty is the region-self
	/// marker).
	case focusReturn = "data-focus-return"
	/// the open serial a dismissible layer carries while open. **fallback-only:**
	/// no component emits it — the frozen `webui-anchor-fallback.js` driver
	/// writes it for a non-popover anchored layer (the census carve-out).
	case layerOpen = "data-open"
	/// the dismiss marker an open layer carries.
	case layerDismiss = "data-dismiss"
}

// MARK: - the value vocabularies

/// the native `popover` attribute's kind: bare (`auto`) or explicit `manual`.
public enum NativePopoverKind: String, Sendable, Hashable, CaseIterable {
	/// the html default: light dismiss, one open popover per group.
	case auto
	/// manual: the page owns open/close with `showPopover()`/`hidePopover()`.
	case manual
}

/// the values the native `popovertargetaction` attribute accepts.
public enum NativePopoverTargetAction: String, Sendable, Hashable, CaseIterable {
	case toggle, show, hide
}

/// which resolver placed an anchored layer — the value `data-webui-anchor-mode`
/// carries.
public enum NativeAnchorMode: String, Sendable, Hashable, CaseIterable {
	/// native css anchor positioning placed the layer.
	case css
	/// the frozen js fallback placed the layer.
	case js
	/// a pointer-anchored layer (context menu) placed the layer.
	case cursor
}

/// the top-layer promotion `data-webui-layer` records.
public enum NativeLayerKind: String, Sendable, Hashable, CaseIterable {
	/// the driver promoted the layer to a native popover.
	case popover
	/// the driver positioned the layer with fixed coordinates.
	case positioned
}

/// the native `<dialog>` close semantics the kernel bridge normalizes.
///
/// escape raises the browser `cancel` event and a `<form method="dialog">`
/// submit (or backdrop click) raises `close`; the driver maps both onto the
/// one server close event (`data-event="close"`), and the browser owns focus
/// trap, inert background and scroll lock for `showModal()`. there is no
/// `closedby` dependency.
public enum NativeDialogEvent: String, Sendable, Hashable, CaseIterable {
	/// the browser raised `cancel` (escape).
	case cancel
	/// the browser raised `close` (form submit or backdrop close).
	case close
}

// MARK: - css anchor hook names

/// the css anchor hook names the native css path and the frozen fallback share.
public enum NativeAnchorCSS: Sendable {
	/// the css custom-ident the capability probe tests (`anchor-name: --webui-anchor`).
	public static let anchorNameProbe = "--webui-anchor"
	/// the prefix the driver mints per-anchor custom-idents from (`--webui-a1`, …).
	public static let anchorNamePrefix = "--webui-a"
	/// the css property that names an anchor.
	public static let anchorNameProperty = "anchor-name"
	/// the css property that points a positioned layer at an anchor name.
	public static let positionAnchorProperty = "position-anchor"
	/// the css property that places a layer relative to its anchor.
	public static let positionAreaProperty = "position-area"
	/// the css property that declares the overflow flip fallbacks.
	public static let positionTryFallbacksProperty = "position-try-fallbacks"
	/// the fallback chain both paths declare.
	public static let tryFallbacksValue = "flip-block, flip-inline, flip-block flip-inline"

	/// the minted anchor custom-ident for one anchor's sequence number.
	public static func mintedAnchorName(_ sequence: Int) -> String {
		"\(anchorNamePrefix)\(sequence)"
	}

	/// the `position-area` value for a declared side/align pair, resolving the
	/// logical `leading`/`trailing` sides under `direction`.
	///
	/// matches the fallback's `areaOf` computation: a start-aligned block axis
	/// spans `span-right`, an end-aligned one `span-left`; an inline axis
	/// uses `span-bottom`/`span-top`; centre carries no span.
	public static func positionAreaValue(
		side: AnchorPlacement.Side,
		align: AnchorPlacement.Align,
		direction: Directionality = .ltr
	) -> String {
		let resolved: AnchorPlacement.Side
		switch side {
			case .leading: resolved = direction == .rtl ? .right : .left
			case .trailing: resolved = direction == .rtl ? .left : .right
			default: resolved = side
		}
		let span: String?
		if resolved == .bottom || resolved == .top {
			span = align == .start ? "span-right" : align == .end ? "span-left" : nil
		} else {
			span = align == .start ? "span-bottom" : align == .end ? "span-top" : nil
		}
		guard let span else { return resolved.rawValue }
		return "\(resolved.rawValue) \(span)"
	}
}

// MARK: - the attribute value

/// one native primitive attribute: a hook name from the closed vocabulary plus
/// its raw value.
///
/// escaping happens at every emit door, never at the call site: the string
/// spelling, the byte door, the render-buffer contribution and the typed
/// attribute bag all escape the value exactly once through the framework's
/// attribute escaping, and all four spell an empty value as the bare attribute.
public struct NativePrimitiveAttribute: Sendable, Hashable, HTMLAttributeWritable {
	/// the attribute name, from the closed vocabulary.
	public let hook: NativePrimitiveHook
	/// the unescaped value; empty is the bare presence form.
	public let value: String

	public init(_ hook: NativePrimitiveHook, value: String = "") {
		self.hook = hook
		self.value = value
	}

	/// the exact attribute name (`data-dialog`, `popover`, …).
	public var name: String { hook.rawValue }

	/// true for a presence attribute — the bare `name` form.
	public var isPresence: Bool { value.isEmpty }

	/// the splice-ready spelling: ` name="escaped"` for a value, ` name` for a
	/// presence attribute. matches `AttributeRepresentable.serializedAttribute`.
	public var serialized: String {
		guard !value.isEmpty else { return " \(name)" }
		return " \(name)=\"\(htmlEscape(value))\""
	}

	/// the typed attribute-bag door: escapes at `parsed()` like every other
	/// `.behavior` entry and keeps the bare form for an empty value.
	public var elementAttribute: ElementAttribute {
		.behavior(name: name, value: value)
	}

	/// append this attribute's exact bytes to a raw buffer (`HTMLAttributeWritable`).
	public func writeAttribute(into buffer: inout [UInt8]) {
		buffer.append(UInt8(ascii: " "))
		buffer.append(contentsOf: name.utf8)
		guard !value.isEmpty else { return }
		buffer.append(UInt8(ascii: "="))
		buffer.append(UInt8(ascii: "\""))
		writeEscapedAttributeBytes(value.utf8, into: &buffer)
		buffer.append(UInt8(ascii: "\""))
	}

	/// contribute this attribute to the next element the render buffer opens.
	public func write(into buffer: inout HTMLBuffer) {
		guard !value.isEmpty else {
			buffer.addAttribute(name)
			return
		}
		buffer.addAttributeValue(name, value)
	}
}

// MARK: - typed builders

/// typed builders for the native primitive attribute vocabulary.
///
/// every builder returns a ``NativePrimitiveAttribute`` whose bytes are exact:
/// the engine's selectors read the attribute names in ``NativePrimitiveHook``,
/// and the framework's one attribute serializer owns the escaping.
public enum NativePrimitiveAttributes {
	// MARK: - native <dialog>

	/// the `data-dialog` driver marker on a native `<dialog>`.
	///
	/// a non-empty `closeTarget` names the component id whose close event the
	/// kernel dispatches as `<id>-close`; the bare marker uses the dialog's
	/// own id. the native `showModal()` promotion, the browser `cancel` event,
	/// backdrop click, focus trap/restore and scroll lock are the driver's
	/// contract (`NativeDialogEvent` names the two dom events it normalizes).
	public static func dialog(closeTarget: String = "") -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.dialog, value: closeTarget)
	}

	/// the native `<dialog open>` presence — the server-open state the kernel
	/// promotes with `showModal()`.
	public static let dialogOpen = NativePrimitiveAttribute(.dialogOpen)

	/// the close event a dialog dispatches (`data-event="close"`).
	public static let dialogCloseEvent = NativePrimitiveAttribute(.dialogEvent, value: "close")

	/// a generic `data-event` on a native primitive control.
	public static func dataEvent(_ event: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.dialogEvent, value: event)
	}

	// MARK: - native popover

	/// the native `popover` attribute on the panel: bare (`auto`) or `manual`.
	public static func popover(_ kind: NativePopoverKind = .auto) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.popover, value: kind == .auto ? "" : kind.rawValue)
	}

	/// the trigger's `popovertarget`: the panel id it opens.
	public static func popoverTarget(_ id: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.popoverTarget, value: id)
	}

	/// the trigger's `popovertargetaction`.
	public static func popoverTargetAction(_ action: NativePopoverTargetAction) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.popoverTargetAction, value: action.rawValue)
	}

	/// the `data-popover` boot-sync marker: a non-empty `target` names the
	/// paired panel id the sync mirrors; bare marks the element itself.
	public static func popoverSync(target: String = "") -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.popoverSync, value: target)
	}

	// MARK: - css anchor hooks

	/// the declared anchor placement as `data-anchor`.
	public static func anchor(_ placement: AnchorPlacement) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.anchor, value: placement.serialized)
	}

	/// the id of the element a placed layer resolves against.
	public static func anchorTo(_ id: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.anchorTo, value: id)
	}

	/// a dom target as the element a placed layer resolves against.
	public static func anchorTo(_ target: some DOMTarget) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.anchorTo, value: target.idToken)
	}

	/// which resolver placed the layer.
	public static func anchorMode(_ mode: NativeAnchorMode) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.anchorMode, value: mode.rawValue)
	}

	/// the top-layer promotion the driver recorded.
	public static func layer(_ kind: NativeLayerKind) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.layer, value: kind.rawValue)
	}

	// MARK: - morph-frozen hooks

	/// enter/space activates the element through the click path.
	public static let keyActivate = NativePrimitiveAttribute(.keyActivate)

	/// a toast's time-to-live in milliseconds (negative clamps to zero).
	public static func toastExpire(milliseconds: Int) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.toastExpire, value: String(max(0, milliseconds)))
	}

	/// the enter-submit gesture; `.legacy` is the bare attribute.
	public static func submitOnEnter(_ mode: SubmitOnEnterMode = .legacy) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.submitOnEnter, value: mode == .legacy ? "" : mode.rawValue)
	}

	/// the hidden input id a reorder writes the new order into.
	public static func reorder(inputID: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.reorder, value: inputID)
	}

	/// a dom target as the hidden input a reorder writes into.
	public static func reorder(target: some DOMTarget) -> NativePrimitiveAttribute {
		reorder(inputID: target.idToken)
	}

	/// a declaration-site element id as the hidden input a reorder writes into.
	public static func reorder(target: ElementID) -> NativePrimitiveAttribute {
		reorder(inputID: target.domID)
	}

	/// skip value/checked restore across a patch.
	public static let noRestore = NativePrimitiveAttribute(.noRestore)

	/// the stable identity a control is keyed by across a replacement.
	public static func webuiKey(_ key: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.webuiKey, value: key)
	}

	/// the key a scrolled region's offset is remembered under.
	public static func scrollKey(_ key: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.scrollKey, value: key)
	}

	/// the id focus returns to when a layer closes (empty is the region-self
	/// marker).
	public static func focusReturn(id: String = "") -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.focusReturn, value: id)
	}

	/// the open-serial marker a dismissible layer carries while open.
	public static let layerOpen = NativePrimitiveAttribute(.layerOpen)

	/// the open-serial marker carrying a specific serial.
	public static func layerOpen(serial: Int) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.layerOpen, value: String(serial))
	}

	/// the bare dismiss marker an open layer carries.
	public static let layerDismiss = NativePrimitiveAttribute(.layerDismiss)

	/// the dismiss marker naming the layer to close.
	public static func layerDismiss(layer: String) -> NativePrimitiveAttribute {
		NativePrimitiveAttribute(.layerDismiss, value: layer)
	}
}
