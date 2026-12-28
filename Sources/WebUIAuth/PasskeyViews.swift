import WebUI

// MARK: - PasskeyRuntime

/// the client half's two constants: the path a host serves the bridge at, and
/// the tag a page includes once.
///
/// the tag is built from the path so the two cannot drift; `defer` is
/// load-bearing — the bridge reads the options blocks and the controls, which
/// only exist once the document is parsed.
public enum PasskeyRuntime {
	/// the path the host serves `PasskeysJS` at.
	public static let scriptPath = "/ui/passkeys.js"
	/// the script element a page carries, exactly once.
	public static let scriptTag = "<script src=\"" + scriptPath + "\" defer></script>"
}

// MARK: - PasskeyField

/// the typed form field a passkey autofill control posts under.
///
/// `name=` stays the readable `username` a password manager reads — the
/// spelling the `autocomplete` hint already advertises — while the control's
/// `id=` is a declaration-site ``ElementID`` the visible label references.
/// the field names the wire; the element id names the label↔input pair.
public enum PasskeyField {
	/// the username control every passkey autofill pairs with its label.
	public static let username = FormField<String>("username")
}

// MARK: - PasskeyCSRF

/// a csrf token paired with the scope it was minted for.
///
/// `CSRFProtection` binds a token's payload to a scope's wire name; this value
/// carries the token and that name together, so a view can demand a scoped
/// token instead of a bare string and a token minted for `.login` cannot be
/// handed to a control that runs `.register` without the scope saying so.
/// `some CSRFScope` is erased to its name at the door — the spelling the token
/// payload already carries — so no existential is stored.
public struct PasskeyCSRF: Sendable, Hashable {
	/// the scope's wire name — the csrf payload's form id.
	public let scopeName: String
	/// the token's payload, verbatim.
	public let token: String

	/// pair a minted token with the scope it was minted for.
	public init(token: String, scope: some CSRFScope) {
		self.scopeName = scope.scopeName
		self.token = token
	}

	/// mint a token for `scope` and pair the two in one step.
	public static func mint(
		for scope: some CSRFScope,
		secret: String,
		maxAge: Epoch = CSRFProtection.defaultMaxAge,
		now instant: Epoch? = nil
	) throws -> PasskeyCSRF {
		PasskeyCSRF(
			token: try CSRFProtection.token(for: scope, secret: secret, maxAge: maxAge, now: instant),
			scope: scope
		)
	}

	/// whether this pair's token is valid for this pair's scope.
	///
	/// the compare is `CSRFProtection`'s constant-time one — this door exists
	/// so a caller holding the pair does not have to re-spell the scope name.
	public func validate(secret: String, now instant: Epoch? = nil) -> Bool {
		CSRFProtection.validate(token, for: scopeName, secret: secret, now: instant)
	}
}

// MARK: - PasskeyMarkup

/// the one place the views' bytes are written, so the button and the autofill
/// field cannot disagree about the options id, the escaping, or the error
/// paragraph the bridge reveals.
enum PasskeyMarkup {
	/// the prefix every options block id carries: `webui-passkey-<8 hex>`.
	static let optionsIDPrefix = "webui-passkey-"

	/// the full id for one control's options: `webui-passkey-<8 hex>-<kind>`.
	///
	/// the hex is the first eight characters of `sha256(optionsJSON)`. it is
	/// stable across renders (the options bytes are the ceremony's) and unique
	/// per ceremony (the challenge inside them is), so a re-render patches by id
	/// rather than duplicating the block. the `kind` suffix is load-bearing: a
	/// page that renders a button AND an autofill field over one ceremony would
	/// otherwise emit the same `id` twice, which is invalid html and breaks the
	/// differ's id-keyed region map.
	static func optionsID(for optionsJSON: String, kind: String) -> String {
		let digits: [Character] = Array("0123456789abcdef")
		var out = ""
		out.reserveCapacity(optionsIDPrefix.count + 8 + kind.count + 1)
		out += optionsIDPrefix
		for byte in PasskeyHash.sha256(Array(optionsJSON.utf8)).prefix(4) {
			out.append(digits[Int(byte >> 4)])
			out.append(digits[Int(byte & 0x0F)])
		}
		out += "-"
		out += kind
		return out
	}

	/// the options json with every `<` written as the six characters
	/// backslash-u-0-0-3-c, so a display name containing a closing script tag
	/// cannot terminate the block.
	///
	/// safe on the serialized document: `<` can only occur inside a json string
	/// (no structural member of json produces one), so the replacement cannot
	/// change what the document means. `JSONValue.escapeString` does not escape
	/// `<`, and a json encoder that did would be wrong for the wire — so the
	/// substitution happens here, on the finished bytes.
	static func escapedJSON(_ optionsJSON: String) -> String {
		var out = ""
		out.reserveCapacity(optionsJSON.utf8.count + 16)
		for character in optionsJSON {
			if character == "<" {
				out += "\\u003c"
			} else {
				out.append(character)
			}
		}
		return out
	}

	/// the deterministic error-paragraph token for one options block: distinct
	/// per kind (`<optionsID>` already ends in `-button` / `-autofill`), stable
	/// across renders of the same ceremony.
	static func errorToken(for optionsID: String) -> IDToken {
		MintedDOMTarget("passkey-error:" + optionsID).token
	}

	/// the data and aria attributes both controls share, in the pinned order:
	/// endpoint, options id, csrf token (only when given), `between` (the
	/// button's `class` and `data-testid`), then `aria-describedby` pointing at
	/// the error paragraph's token.
	///
	/// every value is escaped at `ElementAttribute.parsed()` — the one door —
	/// so a data payload cannot ship unescaped.
	static func controlAttributes(
		endpoint: String,
		optionsID: String,
		csrfToken: String?,
		errorToken: IDToken,
		between: [ElementAttribute] = []
	) -> [ElementAttribute] {
		var bag: [ElementAttribute] = [
			.data(name: "endpoint", value: endpoint),
			.data(name: "options", value: optionsID),
		]
		if let csrfToken {
			bag.append(.data(name: "csrf", value: csrfToken))
		}
		bag.append(contentsOf: between)
		bag.append(.aria([.describedbyToken(errorToken)]))
		return bag
	}

	/// the inert options block the bridge reads by id.
	///
	/// a `<script>` element is outside `Tag`'s element vocabulary by
	/// construction (document-level and scripting tags belong to
	/// `HTMLDocument`), so this is the one narrow primitive that writes it — the
	/// same shape `Iframe` takes: a typed attribute bag folded through the one
	/// serializer, then the json (whose `<` is already a unicode escape) as the
	/// element's raw text.
	static func writeOptionsScript(_ optionsJSON: String, id: String, into buffer: inout HTMLBuffer) {
		let bag: [ElementAttribute] = [.type("application/json"), .id(id)]
		buffer.beginElement("script", bag.flatMap { $0.parsed() }.map(serializeAttr).joined())
		buffer.endOpenTag()
		buffer.append(escapedJSON(optionsJSON))
		buffer.endElement()
	}
}

// MARK: - the two script primitives

/// the inert options block, as a view.
private struct PasskeyOptionsScript: View {
	let optionsJSON: String
	let id: String

	func render(into buffer: inout HTMLBuffer) {
		PasskeyMarkup.writeOptionsScript(optionsJSON, id: id, into: &buffer)
	}
}

/// the bridge's script tag, as a view. same reason: a `<script>` is not a
/// content element the typed `Tag` vocabulary names.
private struct PasskeyRuntimeScript: View {
	func render(into buffer: inout HTMLBuffer) {
		buffer.append(PasskeyRuntime.scriptTag)
	}
}

// MARK: - PasskeyClass

/// the passkey surface's own class token.
///
/// the design-system sheet does not declare it — `passkeys.js` addresses its
/// controls by `data-webui-passkey*`, so the class is a host styling hook, not a
/// control role. `ControlClass` holds only the sheet's 17 control selectors and
/// the generated `SheetClass` catalog lives above the wire leaf, so the host
/// names its own vocabulary here and spells the token once.
enum PasskeyClass: String, Sendable, CSSClass {
	/// the single wrapping root of a passkey control.
	case root = "webui-passkey"
	/// the single wrapping root of a passkey autofill control.
	///
	/// the sheet declares this one as a layout-neutral rule (`display:
	/// contents`), so wrapping the four siblings changes no layout while
	/// giving a host one element to class and hook.
	case autofill = "passkey-autofill"
	/// the `role="alert"` paragraph the bridge fills in and reveals.
	case error = "webui-passkey-error"

	/// the root token as a `ClassName` for the wrapping `div`.
	///
	/// spelled through the case itself so the wrapping markup never repeats the
	/// class string.
	static var wrapper: ClassName { ClassName(root) }
}

/// the `role="alert"` paragraph the bridge fills in and reveals.
///
/// typed: the id, the class, the alert role and the bare `hidden` flag are all
/// entries in the one attribute vocabulary, so the paragraph's bytes are the
/// serializer's and not a hand-built string.
private struct PasskeyErrorParagraph: View {
	let token: IDToken

	var body: some View {
		Element(
			.p,
			[
				.idToken(token),
				.class(ClassName(PasskeyClass.error)),
				.role(.alert),
				.flag(.hidden),
			]
		)
	}
}

// MARK: - PasskeyButtonVariant

/// the appearance a passkey button takes: the same sheet control tokens a
/// `ButtonStyle` contributes (`button` plus one variant class).
public enum PasskeyButtonVariant: Sendable, ButtonStyle {
	case primary, secondary, outline, ghost, danger

	public var controlClasses: [ControlClass] {
		switch self {
		case .primary: return [.button, .buttonPrimary]
		case .secondary: return [.button, .buttonSecondary]
		case .outline: return [.button, .buttonOutline]
		case .ghost: return [.button, .buttonGhost]
		case .danger: return [.button, .buttonDanger]
		}
	}

	public var staticClassBytes: StaticString? {
		switch self {
		case .primary: return "button button--primary"
		case .secondary: return "button button--secondary"
		case .outline: return "button button--outline"
		case .ghost: return "button button--ghost"
		case .danger: return "button button--danger"
		}
	}
}

// MARK: - PasskeyButton

/// a button that runs one passkey ceremony in the browser and POSTs the answer
/// to `endpoint`.
///
/// the markup is fixed: one wrapping `<div class="webui-passkey">` root holds an
/// inert `application/json` options block, the control, the error paragraph the
/// bridge reveals, and the bridge's script tag. the options block's id is the
/// options hash, so rendering the same ceremony twice produces the same bytes.
///
/// the bridge needs no nonce: the framework's default content security policy
/// names `'self'` (`ClientBoot.swift`), which an external same-origin script
/// satisfies. a host that restates the policy must keep `'self'`.
public struct PasskeyButton<C: PasskeyCeremonyKind>: View {
	/// the visible label; the ceremony's `defaultLabel` when nil.
	private let label: String?
	private let ceremony: C
	/// where the browser POSTs the serialized credential.
	private let endpoint: String
	/// the csrf token, when the host's endpoint is protected by one.
	private let csrfToken: String?
	/// an extra host class merged after the variant's tokens.
	private let className: ClassName?
	/// the sheet appearance; `.primary` when nil.
	private let variant: PasskeyButtonVariant
	/// the opt-in `data-testid` hook a gate addresses.
	private let testHook: (any TestHook)?

	public init(
		_ label: String? = nil,
		ceremony: C,
		endpoint: String,
		csrfToken: String? = nil,
		class className: ClassName? = nil,
		variant: PasskeyButtonVariant = .primary,
		testHook: (any TestHook)? = nil
	) {
		self.label = label
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.csrfToken = csrfToken
		self.className = className
		self.variant = variant
		self.testHook = testHook
	}

	/// the typed csrf door: the token arrives paired with the scope it was
	/// minted for, so the scope travels with the declaration instead of being
	/// dropped at the call site. the server validates the token against that
	/// scope, which is what makes a mismatch a rejection rather than a leak.
	public init(
		_ label: String? = nil,
		ceremony: C,
		endpoint: String,
		csrf: PasskeyCSRF,
		class className: ClassName? = nil,
		variant: PasskeyButtonVariant = .primary,
		testHook: (any TestHook)? = nil
	) {
		self.init(
			label,
			ceremony: ceremony,
			endpoint: endpoint,
			csrfToken: csrf.token,
			class: className,
			variant: variant,
			testHook: testHook
		)
	}

	/// the button's merged class: the variant's tokens, then the host's class
	/// when one was given, space-joined into one token.
	private var mergedClass: ClassName? {
		var tokens = variant.controlClasses.map { $0.cssClass }
		if let className { tokens.append(className.value) }
		let merged = tokens.joined(separator: " ")
		return merged.isEmpty ? nil : ClassName(merged)
	}

	/// the control's attributes: `type`, the ceremony mode, then the shared
	/// pair (endpoint, options id, csrf, class, test hook, describedby), in the
	/// pinned order.
	private func attributes(optionsID: String, errorToken: IDToken) -> [ElementAttribute] {
		var between: [ElementAttribute] = []
		if let mergedClass {
			between.append(.class(mergedClass))
		}
		if let testHook {
			between.append(.testHook(testHook.testID))
		}
		return [
			.type("button"),
			.data(name: "webui-passkey", value: C.mode.rawValue),
		] + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken,
			errorToken: errorToken,
			between: between
		)
	}

	@ViewBuilder
	public var body: some View {
		let optionsID = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "button")
		let errorToken = PasskeyMarkup.errorToken(for: optionsID)
		Element(.div, [.class(PasskeyClass.wrapper)]) {
			PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: optionsID)
			Element(.button, attributes(optionsID: optionsID, errorToken: errorToken)) {
				Text(label ?? C.defaultLabel)
			}
			PasskeyErrorParagraph(token: errorToken)
			PasskeyRuntimeScript()
		}
	}
}

// MARK: - PasskeyAutofill

/// a text field the browser offers a passkey for as the user focuses it
/// (conditional mediation), posting the assertion exactly like `PasskeyButton`.
///
/// intended for an `AuthenticationCeremony`: the browser's conditional ui only
/// applies to `navigator.credentials.get`. the attribute carries the ceremony's
/// mode, so an autofill field over a registration ceremony is honest about what
/// it runs rather than silently pretending to sign in.
///
/// the markup is one `<div class="passkey-autofill">` root holding the inert
/// options block, the control (the label, the input and the error paragraph
/// for the labelled door; the input and the error paragraph for the bare door),
/// and the bridge's script tag — the same single-root shape `PasskeyButton`
/// has. a caller's `class` merges after `passkey-autofill` on the root, and
/// `testHook` lands on the `<input>` as `data-testid` (the root is
/// `display: contents`, so a gate must address the control itself).
///
/// two doors. the bare door is the original input-only control: no label, no
/// name, a bare csrf string, and an error paragraph token minted from the
/// options id. the labelled door pairs a visible `<label for>` with the input
/// through one declaration-site `ElementID`, posts the typed
/// ``PasskeyField/username`` wire name, derives the error paragraph's id from
/// the same token, and takes a csrf token only as a scope-paired
/// ``PasskeyCSRF``.
///
/// the id is a declaration site, not a per-instance counter — two labelled
/// autofills on one page belong in distinct scopes (keyed `ForEach` rows, the
/// arms of an `if`/`else`), which is how every declaration-site identity in
/// the framework stays instance-distinct without a global registry.
public struct PasskeyAutofill<C: PasskeyCeremonyKind>: View {
	private let ceremony: C
	/// where the browser POSTs the serialized credential.
	private let endpoint: String
	private let placeholder: String
	/// the csrf token, when the host's endpoint is protected by one.
	private let csrfToken: String?
	/// the visible label of the labelled door; nil is the bare door.
	private let label: String?
	/// the declaration-site id the label and the input pair under, when a
	/// label was declared.
	private let fieldID: ElementID?
	/// an extra host class merged after the root's own token.
	private let className: ClassName?
	/// the opt-in `data-testid` hook a gate addresses on the `<input>`.
	private let testHook: (any TestHook)?

	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		csrfToken: String? = nil,
		class className: ClassName? = nil,
		testHook: (any TestHook)? = nil
	) {
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.placeholder = placeholder
		self.csrfToken = csrfToken
		self.label = nil
		self.fieldID = nil
		self.className = className
		self.testHook = testHook
	}

	/// the labelled door: one `ElementID` is the label's `for=`, the input's
	/// `id=`, and the parent of the error paragraph's token; the input posts
	/// the typed username field; a csrf token arrives paired with its scope.
	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		label: String,
		csrf: PasskeyCSRF? = nil,
		class className: ClassName? = nil,
		testHook: (any TestHook)? = nil
	) {
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.placeholder = placeholder
		self.csrfToken = csrf?.token
		self.label = label
		self.fieldID = ElementID()
		self.className = className
		self.testHook = testHook
	}

	/// the labelled door with a bare csrf string: the same label/input pair as
	/// the scoped door, for a host whose endpoint takes an unpaired token.
	///
	/// `csrfToken` is required (not defaulted): with a nil default both
	/// labelled doors would match a `label:`-only call, and the scoped door is
	/// the one that names the no-token case.
	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		label: String,
		csrfToken: String?,
		class className: ClassName? = nil,
		testHook: (any TestHook)? = nil
	) {
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.placeholder = placeholder
		self.csrfToken = csrfToken
		self.label = label
		self.fieldID = ElementID()
		self.className = className
		self.testHook = testHook
	}

	/// the field's attributes: `type`, the autofill hint, the placeholder, the
	/// accessible name (the bare door passes its placeholder so an unnamed
	/// input is never announced without a name), the ceremony mode, then the
	/// shared pair with the opt-in test hook between the data attributes and
	/// `aria-describedby` — in the pinned order.
	private func attributes(optionsID: String, errorToken: IDToken, accessibleName: String? = nil) -> [ElementAttribute] {
		var between: [ElementAttribute] = []
		if let testHook {
			between.append(.testHook(testHook.testID))
		}
		var field: [ElementAttribute] = [
			.type("text"),
			.autocomplete("username webauthn"),
			.placeholder(placeholder),
		]
		if let accessibleName {
			field.append(.aria([.label(accessibleName)]))
		}
		field.append(.data(name: "webui-passkey-autofill", value: C.mode.rawValue))
		return field + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken,
			errorToken: errorToken,
			between: between
		)
	}

	/// the labelled door's input bag: the declaration-site id and the typed
	/// wire name lead, then the bare door's attributes.
	private func labelledAttributes(
		optionsID: String,
		fieldID: ElementID,
		errorToken: IDToken
	) -> [ElementAttribute] {
		var bag: [ElementAttribute] = [
			.id(fieldID),
			.name(PasskeyField.username.wireName),
		]
		bag += attributes(optionsID: optionsID, errorToken: errorToken)
		return bag
	}

	/// the root's attributes: the `passkey-autofill` token, then the caller's
	/// class merged after it. the opt-in test hook rides the `<input>` (see
	/// ``attributes(optionsID:errorToken:)``), not the `display: contents` root.
	private var rootAttributes: [ElementAttribute] {
		[
			.class(ClassName(ClassName(PasskeyClass.autofill), className)),
		]
	}

	public var body: some View {
		let optionsID = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "autofill")
		return Element(.div, rootAttributes) {
			PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: optionsID)
			if let fieldID, let label {
				let errorToken = fieldID.token.child("error")
				Element(.label, [.for(fieldID)]) {
					Text(label)
				}
				VoidElement(.input, labelledAttributes(optionsID: optionsID, fieldID: fieldID, errorToken: errorToken))
				PasskeyErrorParagraph(token: errorToken)
			} else {
				let errorToken = PasskeyMarkup.errorToken(for: optionsID)
				let name: String? = placeholder.isEmpty ? nil : placeholder
				VoidElement(.input, attributes(optionsID: optionsID, errorToken: errorToken, accessibleName: name))
				PasskeyErrorParagraph(token: errorToken)
			}
			PasskeyRuntimeScript()
		}
	}
}
