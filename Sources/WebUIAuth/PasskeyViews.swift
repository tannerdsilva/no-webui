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
	static func controlAttributes(
		endpoint: String,
		optionsID: String,
		csrfToken: String?
	) -> [ElementAttribute] {
		var bag: [ElementAttribute] = [
			.data(name: "endpoint", value: endpoint),
			.data(name: "options", value: optionsID),
		]
		if let csrfToken {
			bag.append(.data(name: "csrf", value: csrfToken))
		}
		bag.append(.aria([.describedby(optionsID + "-error")]))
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
	let id: String

	var body: some View {
		Element(
			.p,
			[
				.id(id + "-error"),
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

	/// the control's attributes: `type`, the ceremony mode, then the shared
	/// pair (endpoint, options id, csrf, describedby), in the pinned order.
	private func attributes(optionsID: String) -> [ElementAttribute] {
		[
			.type("button"),
			.data(name: "webui-passkey", value: C.mode.rawValue),
		] + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken
		)
	}

	@ViewBuilder
	public var body: some View {
		let id = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "button")
		PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: id)
		Element(.button, attributes(optionsID: id)) {
			Text(label ?? C.defaultLabel)
		}
		PasskeyErrorParagraph(id: id)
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
public struct PasskeyAutofill<C: PasskeyCeremonyKind>: View {
	private let ceremony: C
	/// where the browser POSTs the serialized credential.
	private let endpoint: String
	private let placeholder: String
	/// the csrf token, when the host's endpoint is protected by one.
	private let csrfToken: String?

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
	}

	/// the field's attributes: `type`, the autofill hint, the placeholder, the
	/// ceremony mode, then the shared pair — in the pinned order.
	private func attributes(optionsID: String) -> [ElementAttribute] {
		[
			.type("text"),
			.autocomplete("username webauthn"),
			.placeholder(placeholder),
			.data(name: "webui-passkey-autofill", value: C.mode.rawValue),
		] + PasskeyMarkup.controlAttributes(
			endpoint: endpoint,
			optionsID: optionsID,
			csrfToken: csrfToken
		)
	}

	@ViewBuilder
	public var body: some View {
		let id = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "autofill")
		PasskeyOptionsScript(optionsJSON: ceremony.optionsJSON, id: id)
		VoidElement(.input, attributes(optionsID: id))
		PasskeyErrorParagraph(id: id)
		PasskeyRuntimeScript()
	}
}
