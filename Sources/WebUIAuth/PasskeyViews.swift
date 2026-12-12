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

// MARK: - PasskeyErrorIdentity

/// the element id a passkey control's error paragraph renders under.
///
/// one identity feeds both ends of the pair: the paragraph's `id=` and the
/// control's `aria-describedby`. the legacy doors keep the options-block
/// suffix (`<options>-error`); the typed doors derive the id structurally
/// from the control's own declaration-site token, so no string is folded from
/// another string.
enum PasskeyErrorIdentity: Sendable, Hashable {
	/// `<optionsID>-error` — the legacy options-block pair.
	case options(String)
	/// a child token of the control's own declaration-site id.
	case token(IDToken)

	/// the paragraph's `id=` attribute.
	var attribute: ElementAttribute {
		switch self {
		case .options(let optionsID): return .id(optionsID + "-error")
		case .token(let token): return .idToken(token)
		}
	}

	/// the control's `aria-describedby` reference — the same id.
	var aria: Aria {
		switch self {
		case .options(let optionsID): return .describedby(optionsID + "-error")
		case .token(let token): return .describedbyToken(token)
		}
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

	/// the data and aria attributes both controls share — endpoint, options id,
	/// the csrf token only when a host passed one, and the error paragraph the
	/// bridge reveals — as the typed attribute bag the serializer escapes.
	///
	/// this was a pre-rendered attribute string; the bag is its typed
	/// equivalent. the order is the string's order (it is part of the pinned
	/// markup), and every value is escaped at `ElementAttribute.parsed()` — the
	/// one door — so a data payload cannot ship unescaped.
	///
	/// `error` is the one identity both ends of the describedby pair read: the
	/// paragraph's `id=` and the control's `aria-describedby`.
	static func controlAttributes(
		endpoint: String,
		optionsID: String,
		csrfToken: String?,
		error: PasskeyErrorIdentity
	) -> [ElementAttribute] {
		var bag: [ElementAttribute] = [
			.data(name: "endpoint", value: endpoint),
			.data(name: "options", value: optionsID),
		]
		if let csrfToken {
			bag.append(.data(name: "csrf", value: csrfToken))
		}
		bag.append(.aria([error.aria]))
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
	/// the `role="alert"` paragraph the bridge fills in and reveals.
	case error = "webui-passkey-error"
}

/// the `role="alert"` paragraph the bridge fills in and reveals.
///
/// typed: the id, the class, the alert role and the bare `hidden` flag are all
/// entries in the one attribute vocabulary, so the paragraph's bytes are the
/// serializer's and not a hand-built string.
private struct PasskeyErrorParagraph: View {
	let error: PasskeyErrorIdentity

	var body: some View {
		Element(
			.p,
			[
				error.attribute,
				.class(ClassName(PasskeyClass.error)),
				.role(.alert),
				.flag(.hidden),
			]
		)
	}
}

// MARK: - PasskeyButton

/// a button that runs one passkey ceremony in the browser and POSTs the answer
/// to `endpoint`.
///
/// the markup is fixed: an inert `application/json` options block, the control,
/// the error paragraph the bridge reveals, and the bridge's script tag. the
/// options block's id is the options hash, so rendering the same ceremony twice
/// produces the same bytes.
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

	public init(_ label: String? = nil, ceremony: C, endpoint: String, csrfToken: String? = nil) {
		self.label = label
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.csrfToken = csrfToken
	}

	/// the typed csrf door: the token arrives paired with the scope it was
	/// minted for, so the scope travels with the declaration instead of being
	/// dropped at the call site. the server validates the token against that
	/// scope, which is what makes a mismatch a rejection rather than a leak.
	public init(_ label: String? = nil, ceremony: C, endpoint: String, csrf: PasskeyCSRF) {
		self.init(label, ceremony: ceremony, endpoint: endpoint, csrfToken: csrf.token)
	}

	/// the control's attributes: `type`, the ceremony mode, then the shared
	/// pair (endpoint, options id, csrf, describedby), in the pinned order.
	private func attributes(optionsID: String, error: PasskeyErrorIdentity) -> [ElementAttribute] {
		[
			.type("button"),
			.data(name: "webui-passkey", value: C.mode.rawValue),
		] + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken,
			error: error
		)
	}

	@ViewBuilder
	public var body: some View {
		let id = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "button")
		let error = PasskeyErrorIdentity.options(id)
		PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: id)
		Element(.button, attributes(optionsID: id, error: error)) {
			Text(label ?? C.defaultLabel)
		}
		PasskeyErrorParagraph(error: error)
		PasskeyRuntimeScript()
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
/// two doors. the bare door is the original input-only control and keeps its
/// bytes. the labelled door pairs a visible `<label for>` with the input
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

	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		csrfToken: String? = nil
	) {
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.placeholder = placeholder
		self.csrfToken = csrfToken
		self.label = nil
		self.fieldID = nil
	}

	/// the labelled door: one `ElementID` is the label's `for=`, the input's
	/// `id=`, and the parent of the error paragraph's token; the input posts
	/// the typed username field; a csrf token arrives paired with its scope.
	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		label: String,
		csrf: PasskeyCSRF? = nil
	) {
		self.ceremony = ceremony
		self.endpoint = endpoint
		self.placeholder = placeholder
		self.csrfToken = csrf?.token
		self.label = label
		self.fieldID = ElementID()
	}

	/// the field's attributes: `type`, the autofill hint, the placeholder, the
	/// ceremony mode, then the shared pair — in the pinned order.
	private func attributes(optionsID: String, error: PasskeyErrorIdentity) -> [ElementAttribute] {
		[
			.type("text"),
			.autocomplete("username webauthn"),
			.placeholder(placeholder),
			.data(name: "webui-passkey-autofill", value: C.mode.rawValue),
		] + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken,
			error: error
		)
	}

	/// the labelled door's input bag: the declaration-site id and the typed
	/// wire name lead, then the bare door's attributes.
	private func labelledAttributes(
		optionsID: String,
		fieldID: ElementID,
		error: PasskeyErrorIdentity
	) -> [ElementAttribute] {
		var bag: [ElementAttribute] = [
			.id(fieldID),
			.name(PasskeyField.username.wireName),
		]
		bag += attributes(optionsID: optionsID, error: error)
		return bag
	}

	@ViewBuilder
	public var body: some View {
		let optionsID = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "autofill")
		PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: optionsID)
		if let fieldID, let label {
			let error = PasskeyErrorIdentity.token(fieldID.token.child("error"))
			Element(.label, [.for(fieldID)]) {
				Text(label)
			}
			VoidElement(.input, labelledAttributes(optionsID: optionsID, fieldID: fieldID, error: error))
			PasskeyErrorParagraph(error: error)
		} else {
			let error = PasskeyErrorIdentity.options(optionsID)
			VoidElement(.input, attributes(optionsID: optionsID, error: error))
			PasskeyErrorParagraph(error: error)
		}
		PasskeyRuntimeScript()
	}
}
