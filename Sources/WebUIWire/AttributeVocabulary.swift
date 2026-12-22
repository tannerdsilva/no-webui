// the attribute vocabulary the element layer was missing.
//
// `Aria`, `ClassName`, `HTMLEvent` and `ComponentID` shipped as value types,
// but a page author could only reach them by writing `attribute("aria-label",
// …)` strings — so every consumer re-spelled the framework's own vocabulary.
// this file adds the missing emitters.
//
// two rules hold everything here together:
//
// 1. every modifier contributes through `ViewNode.adding`, whose attributes
//    settle through the one `mergeAttributes`/`serializeAttr` pair — so a
//    duplicate `class` or `style` folds instead of letting the last one win,
//    and a modifier that skips it is a modifier that can silently erase
//    another.
// 2. an attribute modifier takes `when:` — presence-only attributes cannot be
//    expressed by an empty value (`hidden=""` is not "absent"), and the
//    `Group { if … }` dance that works around it is where types get erased.

// MARK: - the contribution

/// contributes raw attribute text to the element that opens next.
///
/// the typed modifiers no longer route through here — they settle through
/// `ViewNode.adding`, which hands the merge the same text — but a caller that
/// already holds attribute text (a component assembled from strings) still
/// needs the buffered door, and this is it. empty text is a no-op.

/// raw attribute text contributed to the element that opens next, for a caller that already holds the bytes.
public struct AttributeContribution: ViewModifier {
	public let text: String

	public init(_ text: String) {
		self.text = text
	}

	public func decorate<C: View>(_ content: C, into buffer: inout HTMLBuffer) {
		guard !text.isEmpty else {
			content.render(into: &buffer)
			return
		}
		let mark = buffer.mark
		buffer.addAttribute(text)
		content.render(into: &buffer)
		buffer.settlePendingAttributes(from: mark)
	}
}

private func renderedAttributes(_ pairs: [(String, String)]) -> String {
	pairs.map { " \(htmlEscape($0.0))=\"\(htmlEscape($0.1))\"" }.joined()
}

// MARK: - wire byte tables
//
// the closed wire vocabularies (html element names, event names) are ascii
// tokens, so a lookup against one is a byte compare. `String ==` and
// `Set<String>` both walk the unicode normalization path — the islands link
// that machinery for other reasons, and for an ascii identifier it is pure
// overhead. one `StaticString` of `0x00`-delimited entries plus one loop is
// the whole table, and the table is spelled once so the forward and reverse
// doors read the same bytes.

/// whether `text`'s utf8 equals one `0x00`-delimited entry of `table`.
///
/// every entry is ascii, so a non-ascii byte never matches — the answer
/// `String ==` gives for an ascii entry too. no `String` comparison, no
/// hashing, no dictionary probe.
package func wireTableContains(_ table: StaticString, _ text: String) -> Bool {
	var hit = false
	let wanted = text.utf8.count
	let input = text.utf8
	table.withUTF8Buffer { buffer in
		let count = buffer.count
		var entryStart = 0
		var index = 0
		while index <= count {
			if index == count || buffer[index] == 0 {
				if index - entryStart == wanted {
					var same = true
					var cursor = entryStart
					for byte in input {
						if buffer[cursor] != byte {
							same = false
							break
						}
						cursor += 1
					}
					if same {
						hit = true
						return
					}
				}
				entryStart = index + 1
			}
			index += 1
		}
	}
	return hit
}

/// whether two strings carry the same utf8 bytes — the wire's equality for
/// ascii identifiers, without the normalization walk `String ==` takes.
package func wireUTF8Equals(_ lhs: String, _ rhs: String) -> Bool {
	let right = rhs.utf8
	guard lhs.utf8.count == right.count else { return false }
	var left = lhs.utf8.makeIterator()
	var other = right.makeIterator()
	while let byte = left.next() {
		guard let partner = other.next(), byte == partner else { return false }
	}
	return true
}

// MARK: - aria

extension View {
	/// several typed aria attributes at once, optionally only when a condition
	/// holds.
	///
	/// the single-attribute `aria(_:)` shipped first; this is the same emitter
	/// with the two things a real form needs: more than one attribute on one
	/// element (`aria-invalid` travels with `aria-describedby`), and the
	/// condition under which both appear.
	public consuming func aria(_ attributes: [Aria], when condition: Bool = true) -> ViewNode {
		guard condition, !attributes.isEmpty else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.aria(attributes)])
	}
}

// MARK: - data-*

extension View {
	/// one `data-*` payload attribute.
	///
	/// the `data-` prefix is added here rather than by the caller: it is the
	/// contract between markup and whatever reads it (the engine, an app's
	/// client script), and 32 hand-written spellings is how one of them ends up
	/// on the wrong element.
	public consuming func data(_ name: String, _ value: String, when condition: Bool = true) -> ViewNode {
		let clean = name.hasPrefix("data-") ? String(name.dropFirst(5)) : name
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.data(name: clean, value: value)])
	}
}

// MARK: - value-bearing html attributes

/// html attributes that carry a value and had no typed spelling.
///
/// `id`, `class` and `style` have their own emitters. `title` and `value` did
/// not, so every consumer wrote them as raw `.attribute("title", …)` strings —
/// 100 sites in one app — where the key is unchecked and a typo compiles
/// silently. one attribute, one emitter: a generic attribute bag would accept
/// any key, which is the defect the typed vocabulary exists to remove.
extension View {
	/// a `title` attribute — the hover tooltip — optionally only when a
	/// condition holds.
	///
	/// concrete return type, not `some View`: an opaque result cannot be
	/// inferred as the element type of an `@ViewBuilder` loop body, so `some View`
	/// here blocks `for` loops that apply a tooltip. the sibling `.id`/`.class`
	/// return the same `ViewNode`.
	public consuming func title(_ text: String, when condition: Bool = true) -> ViewNode {
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.title(text)])
	}

	/// a `value` attribute, optionally only when a condition holds.
	///
	/// the form-control payload a change wire reads back. `WebUIToggle` carries
	/// its own; this is for the raw `<input>`/`<button>`/`<option>` spellings.
	public consuming func value(_ text: String, when condition: Bool = true) -> ViewNode {
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.value(text)])
	}
}

// MARK: - presence-only attributes

/// an attribute whose meaning is its PRESENCE, not its value.
///
/// `hidden=""` is not the same as absent, so these cannot ride the generic
/// attribute emitter and cannot be expressed with a defaulted value.
public enum PresenceAttribute: String, Sendable, CaseIterable {
	case hidden
	case readonly
	case disabled
	case required
	case checked
	case selected
	case multiple
	case autofocus
	case novalidate
	case inert
	case open
	// the media flags: a `<video>`/`<audio>` boolean is its presence, so these
	// belong in the closed set rather than in hand-built attribute text.
	case controls
	case autoplay
	case muted
	case loop
	case playsinline
}

extension View {
	/// a presence-only attribute, emitted bare when `condition` holds and not
	/// at all when it does not.
	public consuming func flag(_ attribute: PresenceAttribute, when condition: Bool = true) -> ViewNode {
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.flag(attribute)])
	}

	// MARK: - boolean shorthands
	//
	// each of these is `flag(_:when:)` with the attribute already named. the
	// common case at a call site is a condition, not a vocabulary lookup, and the
	// default `true` makes an unconditional flag read as one word. the bytes are
	// identical to the `flag` spelling, pinned in `BooleanAriaModifierTests` — a
	// shorthand is a spelling, never a second emitter.

	/// `disabled`, bare — the control cannot be interacted with or submitted.
	public func disabled(_ condition: Bool = true) -> ViewNode { flag(.disabled, when: condition) }

	/// `hidden`, bare. this is the html presence attribute, not the css
	/// `display: none` rule that ``showIf(_:)`` writes.
	public func hidden(_ condition: Bool = true) -> ViewNode { flag(.hidden, when: condition) }

	/// `readonly`, bare — the value renders and submits but takes no edit.
	public func readonly(_ condition: Bool = true) -> ViewNode { flag(.readonly, when: condition) }

	/// `required`, bare.
	public func required(_ condition: Bool = true) -> ViewNode { flag(.required, when: condition) }

	/// `checked`, bare — a checkbox's or radio's state.
	public func checked(_ condition: Bool = true) -> ViewNode { flag(.checked, when: condition) }

	/// `open`, bare — the `<details>`/`<dialog>` presence attribute.
	public func open(_ condition: Bool = true) -> ViewNode { flag(.open, when: condition) }
}

// MARK: - wiring

/// the client-owned half of an event: the component id and event name a client
/// script matches on.
///
/// the server-owned half is `on(_:perform:)`, which allocates an id and
/// dispatches back to a Swift handler. both spellings must agree on the
/// attribute names, so both go through `ComponentID` and `HTMLEvent` — a second
/// enum here would be the duplication this file exists to remove.
public struct Wire: Sendable, Hashable {
	public let component: ComponentID
	/// never empty; order-preserving unique.
	public let events: [HTMLEvent]
	/// `events.first`; the value `data-event` spells.
	public var event: HTMLEvent { events.first ?? .click }

	public init(_ component: ComponentID, on event: HTMLEvent = .click) {
		self.component = component
		self.events = [event]
	}

	/// address a component on several events at once.
	///
	/// the event list is deduped in first-occurrence order; it is never empty.
	public init(_ component: ComponentID, on events: [HTMLEvent]) {
		precondition(!events.isEmpty, "a wire needs at least one event")
		self.component = component
		self.events = dedupedEvents(events)
	}
}

extension Wire {
	/// the wire's attribute pairs in attribute order: `data-component-id`,
	/// `data-event`, and `data-events` when the wire names more than one event.
	///
	/// the one pair list both worlds read: ``attributeText`` splices the escaped
	/// text, and `.wire`'s `ElementAttribute.appendParsed` builds the same
	/// escaped `ParsedAttr` pairs without a string re-parse.
	package var attributePairs: [(String, String)] {
		var pairs: [(String, String)] = [
			("data-component-id", component.value),
			("data-event", event.rawValue),
		]
		if events.count > 1 {
			pairs.append(("data-events", events.map { $0.rawValue }.joined(separator: ",")))
		}
		return pairs
	}

	/// single event: ` data-component-id="…" data-event="…"` (byte-identical).
	/// >1: appends ` data-events="a,b,c"` (raw values, comma-separated, no spaces, in order).
	///
	/// the design system still builds some components as html strings, so the
	/// attributes exist in two worlds. this property is what keeps them one
	/// text: the modifier contributes it, and a string builder splices it.
	public var attributeText: String {
		renderedAttributes(attributePairs)
	}
}

extension View {
	/// address this element from the client: `data-component-id` +
	/// `data-event`.
	public consuming func wire(_ wire: Wire) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.wire(wire)])
	}

	/// the common case: a click, addressed by component id.
	public func wire(_ component: ComponentID, on event: HTMLEvent = .click) -> ViewNode {
		wire(Wire(component, on: event))
	}

	/// emit this element's wire identity for `action` on `event`.
	///
	/// pure, like every render: this registers nothing. the identity carries its
	/// own payload — `family~verb~payload` — so one attribute is the routing
	/// attribute and the row identity at once, and the family registration
	/// (`EventRouter.on(_:_:)`) is what routes.
	public consuming func action(_ action: some Action, on event: HTMLEvent = .click) -> ViewNode {
		let payload = action.key.wireID
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [
			.wire(Wire(ComponentID(seed: payload), on: event)),
			.data(name: "action", value: payload)
		])
	}

	/// emit this element's action identity as `data-action`, for a container
	/// that resolves the clicked descendant with `onAction(_:id:on:)`.
	///
	/// deliberately *not* the wire pair: a typed child must not route itself,
	/// or the container would never see the click. one attribute, one
	/// `data-event` on the container — the child says what it means, the
	/// container says where it goes.
	public consuming func action(_ action: some DecodableAction) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.data(name: "action", value: action.key.wireID)])
	}
}

extension View where Self: Identified {
	/// wire this view under the id it already promises across renders.
	///
	/// `Identified.stableID` exists so a view can name itself once; asking the
	/// same view for its component id at every wire site is how the two drift.
	public consuming func wire(on event: HTMLEvent = .click) -> ViewNode {
		guard let id = stableID else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.wire(Wire(ComponentID(seed: id), on: event))])
	}
}

// MARK: - engine identity

extension View {
	/// the key the engine uses to reconcile this node across patches.
	///
	/// the engine already reads `data-webui-key`; emitting it from the same
	/// place that reads it is what stops a keyed list from silently losing its
	/// identity (and with it, focus) on the next render.
	public consuming func webuiKey(_ key: String, when condition: Bool = true) -> ViewNode {
		guard condition else { return viewNode }
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.data(name: "webui-key", value: key)])
	}
}

// MARK: - css custom properties

/// a CSS custom property name.
///
/// the `--` prefix is part of the type, not a convention: a property that does
/// not start with `--` is not a custom property, and the browser drops it
/// silently.
public struct CSSVariable: Sendable, Hashable, ExpressibleByStringLiteral, CustomStringConvertible {
	public let name: String

	public init(_ name: String) {
		precondition(name.hasPrefix("--"), "a css custom property starts with `--`: \(name)")
		self.name = name
	}

	public init(stringLiteral value: String) {
		self.init(value)
	}

	public var description: String { name }
}

/// the value kinds a custom property carries in this codebase: a count, a
/// length, or a colour. anything richer belongs in the sheet, not in markup.
public enum CSSValue: Sendable, Hashable {
	case number(Int)
	case length(Int)
	case color(String)
	case raw(String)

	public var text: String {
		switch self {
		case .number(let n): return "\(n)"
		case .length(let n): return "\(n)px"
		case .color(let hex): return hex
		case .raw(let s): return s
		}
	}
}

#if !hasFeature(Embedded)
extension View {
	/// set one CSS custom property on this element.
	///
	/// a `style` attribute may carry these and nothing else: the value is data
	/// the sheet cannot know (a depth, a colour the user picked), while every
	/// layout decision stays in the stylesheet. chained calls fold into ONE
	/// `style` attribute with the declarations in order.
	public consuming func cssVar(_ variable: CSSVariable, _ value: CSSValue, when condition: Bool = true) -> ViewNode {
		let node = viewNode
		_ = consume self
		return node.adding(attributes: [.style(.custom(variable.name), condition ? value.text : "")])
	}
}
#endif

// MARK: - trusted markup

/// where a block of pre-rendered html came from.
public enum TrustedSource: Sendable, Hashable {
	case markdown
	case plugin(String)
	case icon
	case other(String)

	public var label: String {
		switch self {
		case .markdown: return "markdown"
		case .plugin(let name): return "plugin:" + name
		case .icon: return "icon"
		case .other(let name): return name
		}
	}
}

/// markup that is deliberately NOT escaped, carrying the reason it is trusted.
///
/// `Raw(.trusted(…))` says "trust me" and nothing else, so every one of those
/// call sites has to be found by reading the file. naming the source makes the
/// set enumerable — a census test can count the seams and fail when one appears
/// where it should not.
public struct TrustedMarkup: View {
	public let html: String
	public let source: TrustedSource

	public init(_ html: String, from source: TrustedSource) {
		self.html = html
		self.source = source
	}

	public func render(into buffer: inout HTMLBuffer) {
		buffer.append(html)
	}
}

// MARK: - class-name audit

/// checks a page's class names against the set its stylesheet declares.
///
/// `ClassName` is a type, but nothing stops a typo: `addClass("dd-pop-profie")`
/// renders, ships, and styles nothing. the sheet is the only authority on which
/// names exist, so the audit takes it as an argument rather than pretending the
/// framework knows.
public enum ClassNameAudit {
	/// class names used by views that the stylesheet does not declare.
	public static func undeclared(used: [ClassName], declared: Set<String>) -> [String] {
		var seen = Set<String>()
		var missing: [String] = []
		for name in used where !declared.contains(name.value) {
			if seen.insert(name.value).inserted { missing.append(name.value) }
		}
		return missing.sorted()
	}

	/// class names the stylesheet declares that no view uses.
	///
	/// reported separately because the two failures are different: a class used
	/// but not declared renders nothing, a class declared but unused is dead
	/// weight. collapsing them would hide one behind the other.
	public static func unused(declared: Set<String>, used: [ClassName]) -> [String] {
		declared.subtracting(used.map { $0.value }).sorted()
	}
}

// MARK: - closed html vocabularies
//
// the three vocabularies below were string arguments on `ElementAttribute`
// (`inputmode`, `autocomplete`, `data-*`) with no closed set behind them, so a
// typo compiled and shipped a token no browser reads. each is now a type with
// one canonical spelling, and the attribute door takes the type.
//
// `Button.ButtonType` is the fourth of that family and already lives on
// `Button` (`Primitives.swift`), so it is reused rather than redeclared — the
// brief for this slice named it as new, and the tree is the authority.

/// the on-screen keyboard a text control requests, as `inputmode`.
///
/// closed on purpose: the attribute is a hint to a soft keyboard, and a value
/// outside this set is one no keyboard claims.
public enum InputMode: String, Sendable, Hashable, CaseIterable {
	/// no virtual keyboard — for a control that only takes hardware input.
	case none
	/// the platform's default text keyboard.
	case text
	/// a telephone keypad.
	case tel
	/// a keyboard with a `/` and `.` key, for urls.
	case url
	/// a keyboard with an `@` and `.` key, for addresses.
	case email
	/// a digit keyboard that also carries a sign.
	case numeric
	/// a digit keyboard that also carries a decimal separator.
	case decimal
	/// a text keyboard whose return key is labelled search.
	case search
}

/// the autofill token a control advertises, as `autocomplete`.
///
/// the tokens are the html autofill field names, verbatim: a browser matches
/// them exactly, so the case name is the readable spelling and the raw value is
/// the token the browser keys on. the set is the field names a form UI actually
/// renders; `off` and `on` stay the two doors that switch autofill wholesale.
public enum Autocomplete: String, Sendable, Hashable, CaseIterable {
	/// disable autofill for this control.
	case off
	/// let the browser decide.
	case on

	// the contact fields
	case name
	case honorificPrefix = "honorific-prefix"
	case givenName = "given-name"
	case additionalName = "additional-name"
	case familyName = "family-name"
	case honorificSuffix = "honorific-suffix"
	case nickname
	case organizationTitle = "organization-title"
	case organization

	// the credential fields
	case username
	case newPassword = "new-password"
	case currentPassword = "current-password"
	case oneTimeCode = "one-time-code"

	// the postal address fields
	case streetAddress = "street-address"
	case addressLine1 = "address-line1"
	case addressLine2 = "address-line2"
	case addressLine3 = "address-line3"
	case addressLevel4 = "address-level4"
	case addressLevel3 = "address-level3"
	case addressLevel2 = "address-level2"
	case addressLevel1 = "address-level1"
	case country
	case countryName = "country-name"
	case postalCode = "postal-code"

	// the payment fields
	case ccName = "cc-name"
	case ccGivenName = "cc-given-name"
	case ccAdditionalName = "cc-additional-name"
	case ccFamilyName = "cc-family-name"
	case ccNumber = "cc-number"
	case ccExp = "cc-exp"
	case ccExpMonth = "cc-exp-month"
	case ccExpYear = "cc-exp-year"
	case ccCsc = "cc-csc"
	case ccType = "cc-type"
	case transactionCurrency = "transaction-currency"
	case transactionAmount = "transaction-amount"

	// the remaining identity fields
	case language
	case bday
	case bdayDay = "bday-day"
	case bdayMonth = "bday-month"
	case bdayYear = "bday-year"
	case sex
	case url
	case photo

	// the telephony fields
	case tel
	case telCountryCode = "tel-country-code"
	case telNational = "tel-national"
	case telAreaCode = "tel-area-code"
	case telLocal = "tel-local"
	case telLocalPrefix = "tel-local-prefix"
	case telLocalSuffix = "tel-local-suffix"
	case telExtension = "tel-extension"

	// the messaging fields
	case email
	case impp
	/// a passkey credential, for the browser's webauthn autofill.
	case webauthn
}

/// a `data-*` key, tied to the value type it carries.
///
/// the `data-` prefix is composed by the attribute door, so the key names the
/// suffix alone: `DataKey<CSSLength>("depth")` renders `data-depth="4px"`. the
/// value type is the point of the type — a key that carries a length cannot be
/// handed a string, so the payload reaches the markup through its one canonical
/// spelling (``StyleValue/cssText``).
public struct DataKey<Value: StyleValue>: Sendable, Hashable {
	/// the key without its `data-` prefix.
	public let name: String

	/// name a data key. a name that already carries the prefix keeps exactly
	/// one, the same idempotence `View.data(_:_:)` applies.
	public init(_ name: String) {
		self.name = name.hasPrefix("data-") ? String(name.dropFirst(5)) : name
	}

	/// `data-<name>` — the attribute this key spells.
	public var attributeName: String { "data-" + name }
}

