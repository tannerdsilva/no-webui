// Aria.swift — the typed aria surface (w4.4).
//
// one case per aria attribute, one `AriaRole` per role the framework emits:
// a component author spells a state, not a string. a value that cannot be
// spelled wrong cannot ship — an aria attribute a component invents out of
// thin air is a compile error, not an unnamed string in the markup.
//
// every value renders through `htmlEscape` (invariant 5) and the framework's
// own emitters build their aria/role attributes through this surface, so the
// served bytes and the typed surface cannot drift.

/// the roles the framework emits, as an enum. `AriaRole` is exhaustive and
/// spelled by case, so `role="cReAtIv3"` is unrepresentable in framework code.

/// one aria role the framework emits, spelled by case so a miscased role cannot reach the markup.
public enum AriaRole: String, Sendable, CaseIterable {
	case alert
	case banner
	case button
	case checkbox
	case complementary
	case dialog
	case form
	case group
	case img
	case listbox
	case log
	case main
	case menu
	case menuitem
	case menuItemCheckbox = "menuitemcheckbox"
	case menuItemRadio = "menuitemradio"
	case navigation
	case option
	case presentation
	case progressbar
	case radioGroup = "radiogroup"
	case region
	case search
	case separator
	case status
	case tab
	case tablist
	case tooltip
	case tree
	case treeitem

	/// ` role="name"`, ready to splice into an opening tag. escape the raw
	/// value exactly like any other attribute value (invariant 5).
	public func render() -> String {
		" role=\"\(htmlEscape(rawValue))\""
	}
}

// MARK: - typed aria values
//
// the plan's spellings are `yes`/`no`/`mixed`, but the ARIA attribute values
// are `true`/`false`/`mixed` — so the case names are the mnemonic and the raw
// values are the served bytes. a component that writes `.expanded(.yes)`
// ships `aria-expanded="true"`.

/// the tri-state family: `aria-checked`, `aria-pressed`.
public enum AriaChecked: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
	case mixed = "mixed"
}

/// `aria-pressed` — same vocabulary as ``AriaChecked``, named by its attribute.
public enum AriaPressed: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
	case mixed = "mixed"
}

/// the yes/no family: `aria-expanded`, and its siblings below.
public enum AriaExpanded: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
}

/// `aria-selected`: whether the element is the chosen one within its set.
public enum AriaSelected: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
}

/// `aria-modal`: whether a dialog makes the rest of the page inert while it is open.
public enum AriaModal: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
}

/// `aria-hidden`: whether assistive technology should ignore the element.
public enum AriaHidden: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
}

/// `aria-busy`: whether a live region is still settling and its updates should wait.
public enum AriaBusy: String, Sendable, CaseIterable {
	case yes = "true"
	case no = "false"
}

/// `aria-live` — the politeness of a live region announcement.
public enum AriaLive: String, Sendable, CaseIterable {
	case off
	case polite
	case assertive
}

/// `aria-current` — which item of the current set is the one in force.
public enum AriaCurrent: String, Sendable, CaseIterable {
	case page
	case step
	case location
	case date
	case time
	case yes = "true"
}

/// `aria-sort` — a sortable column's declared order.
public enum AriaSort: String, Sendable, CaseIterable {
	case none
	case ascending
	case descending
	case other
}

/// `aria-haspopup` — the kind of popup a control reveals.
public enum AriaHasPopup: String, Sendable, CaseIterable {
	case menu
	case listbox
	case tree
	case grid
	case dialog
	case yes = "true"
}

/// `aria-orientation` — a widget's primary axis.
public enum AriaOrientation: String, Sendable, CaseIterable {
	case horizontal
	case vertical
}

// MARK: - Aria (one case per attribute)

/// one typed aria attribute. `render()` produces the escaped
/// ` key="value"` pair; `key`/`value` expose the pieces for callers that
/// assemble their own attribute strings (the modifier path uses them).
public enum Aria: Sendable, Equatable, Hashable {
	case label(String)
	case labelledby(String)
	case describedby(String)
	case hidden(AriaHidden)
	case busy(AriaBusy)
	case modal(AriaModal)
	case checked(AriaChecked)
	case pressed(AriaPressed)
	case expanded(AriaExpanded)
	case selected(AriaSelected)
	case current(AriaCurrent)
	case live(AriaLive)
	case sort(AriaSort)
	case hasPopup(AriaHasPopup)
	case orientation(AriaOrientation)
	case disabled(Bool)
	case invalid(Bool)
	case controls(String)

	// identity doors
	//
	// an aria cross-reference points at an element's rendered id. these cases
	// carry the typed identity (or the declaration-site id) instead of a
	// string, so the pair cannot name an id nothing renders; the string
	// `labelledby`/`describedby`/`controls` cases above keep their bytes.

	case labelledbyToken(IDToken)
	case labelledbyScoped(ElementID)
	case describedbyToken(IDToken)
	case describedbyScoped(ElementID)
	case controlsToken(IDToken)
	case controlsScoped(ElementID)
	case level(Int)
	case valuemin(Int)
	case valuemax(Int)
	case valuenow(Int)
	/// fractional `aria-valuenow` for controls whose value is a `Double`
	/// (the slider's native value carries its decimal point, so the aria
	/// copy must too).
	case valuenowDouble(Double)

	/// the attribute name, e.g. `aria-label`.
	public var key: String {
		switch self {
		case .label: return "aria-label"
		case .labelledby: return "aria-labelledby"
		case .describedby: return "aria-describedby"
		case .hidden: return "aria-hidden"
		case .busy: return "aria-busy"
		case .modal: return "aria-modal"
		case .checked: return "aria-checked"
		case .pressed: return "aria-pressed"
		case .expanded: return "aria-expanded"
		case .selected: return "aria-selected"
		case .current: return "aria-current"
		case .live: return "aria-live"
		case .sort: return "aria-sort"
		case .hasPopup: return "aria-haspopup"
		case .orientation: return "aria-orientation"
		case .disabled: return "aria-disabled"
		case .invalid: return "aria-invalid"
		case .controls: return "aria-controls"
		case .labelledbyToken, .labelledbyScoped: return "aria-labelledby"
		case .describedbyToken, .describedbyScoped: return "aria-describedby"
		case .controlsToken, .controlsScoped: return "aria-controls"
		case .level: return "aria-level"
		case .valuemin: return "aria-valuemin"
		case .valuemax: return "aria-valuemax"
		case .valuenow, .valuenowDouble: return "aria-valuenow"
		}
	}

	/// the value, before escaping (the enum's spellings where the attribute
	/// takes a fixed vocabulary, the caller's string otherwise).
	public var value: String {
		switch self {
		case .label(let v), .labelledby(let v), .describedby(let v),
		     .controls(let v): return v
		case .labelledbyToken(let token), .describedbyToken(let token),
		     .controlsToken(let token): return token.domID
		case .labelledbyScoped(let local), .describedbyScoped(let local),
		     .controlsScoped(let local): return local.domID
		case .hidden(let v): return v.rawValue
		case .busy(let v): return v.rawValue
		case .modal(let v): return v.rawValue
		case .checked(let v): return v.rawValue
		case .pressed(let v): return v.rawValue
		case .expanded(let v): return v.rawValue
		case .selected(let v): return v.rawValue
		case .current(let v): return v.rawValue
		case .live(let v): return v.rawValue
		case .sort(let v): return v.rawValue
		case .hasPopup(let v): return v.rawValue
		case .orientation(let v): return v.rawValue
		case .disabled(let v), .invalid(let v): return v ? "true" : "false"
		case .level(let v): return String(v)
		case .valuemin(let v), .valuemax(let v), .valuenow(let v): return String(v)
		case .valuenowDouble(let v): return String(v)
		}
	}

	/// ` key="value"`, escaped, with the leading space so a component can
	/// splice the pair into an opening tag the way it splices class and id.
	public func render() -> String {
		" \(key)=\"\(htmlEscape(value))\""
	}

	/// assemble a run of attributes into one string, role first (the
	/// framework's opening-tag convention), then each attribute in order.
	public static func attributes(_ attributes: [Aria], role: AriaRole? = nil) -> String {
		var out = ""
		if let role { out += role.render() }
		for attribute in attributes { out += attribute.render() }
		return out
	}
}

// MARK: - typed identity doors
//
// an aria cross-reference names an element that must exist. these factories
// take the typed identity and store the rendered spelling, so the reference and
// the element's own `id=` are derived from one declaration instead of two
// strings that can drift. a `some DOMTarget` uses its rendered id — an anchor
// target's slug, not its opaque token — while a bare `IDToken` case stores the
// token it was handed.

public extension Aria {
	/// `aria-labelledby` pointing at a dom target's rendered id.
	static func labelledby(_ target: some DOMTarget) -> Aria {
		Aria.labelledby(target.idToken)
	}

	/// `aria-labelledby` pointing at a declaration-site element id.
	static func labelledby(_ local: ElementID) -> Aria {
		Aria.labelledbyScoped(local)
	}

	/// `aria-describedby` pointing at a dom target's rendered id.
	static func describedby(_ target: some DOMTarget) -> Aria {
		Aria.describedby(target.idToken)
	}

	/// `aria-describedby` pointing at a declaration-site element id.
	static func describedby(_ local: ElementID) -> Aria {
		Aria.describedbyScoped(local)
	}

	/// `aria-controls` pointing at a dom target's rendered id.
	static func controls(_ target: some DOMTarget) -> Aria {
		Aria.controls(target.idToken)
	}

	/// `aria-controls` pointing at a declaration-site element id.
	static func controls(_ local: ElementID) -> Aria {
		Aria.controlsScoped(local)
	}
}

// MARK: - view modifiers
//
// the plan's typed surface for page authors: a `role`, a typed `aria`, and
// the two sugars, each going through the framework's attribute merge so the
// value rides the same escaped path as every other attribute.

public extension View {
	/// expose this element with the given role: ` role="..."`.
	consuming func role(_ role: AriaRole) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.role(role)])
	}

	/// one typed aria attribute.
	consuming func aria(_ attribute: Aria) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria([attribute])])
	}

	/// `aria-label`, the most common attribute, spelled as its own modifier.
	func ariaLabel(_ label: String) -> ViewNode {
		aria(.label(label))
	}

	/// `aria-hidden`. unlike the bare `hidden` presence attribute, this one
	/// always carries a value — `aria-hidden="false"` is a declaration, not an
	/// absence — so it takes a `Bool` and emits `true`/`false` through
	/// ``AriaHidden``.
	func ariaHidden(_ hidden: Bool = true) -> ViewNode {
		aria(.hidden(hidden ? .yes : .no))
	}

	/// `aria-expanded` — a disclosure's state.
	func ariaExpanded(_ expanded: Bool) -> ViewNode {
		aria(.expanded(expanded ? .yes : .no))
	}

	/// `aria-current`, optionally only when a condition holds.
	func ariaCurrent(_ current: AriaCurrent, when condition: Bool = true) -> ViewNode {
		aria([.current(current)], when: condition)
	}

	/// `aria-live`, for live regions.
	func ariaLive(_ live: AriaLive) -> ViewNode {
		aria(.live(live))
	}

	/// make this element keyboard-focusable (`tabindex="0"`); passing `false`
	/// makes it explicitly unfocusable (`tabindex="-1"`).
	consuming func focusable(_ on: Bool = true) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.tabindex(on ? 0 : -1)])
	}
}
