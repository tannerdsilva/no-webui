import WebUICore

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

	/// `name="value"`, leading space included, both halves escaped.
	static func attribute(_ name: String, _ value: String) -> String {
		" " + htmlEscape(name) + "=\"" + htmlEscape(value) + "\""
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

	/// the inert options block the bridge reads by id.
	static func writeOptionsScript(_ optionsJSON: String, id: String, into buffer: inout HTMLBuffer) {
		buffer.append("<script type=\"application/json\" id=\"")
		buffer.append(htmlEscape(id))
		buffer.append("\">")
		buffer.append(escapedJSON(optionsJSON))
		buffer.append("</script>")
	}

	/// the `role="alert"` paragraph the bridge fills in and reveals.
	static func writeErrorParagraph(id: String, into buffer: inout HTMLBuffer) {
		buffer.append("<p id=\"" + htmlEscape(id) + "-error\" class=\"webui-passkey-error\"")
		buffer.append(" role=\"alert\" hidden></p>")
	}

	/// the data attributes both controls share — endpoint, options id, and the
	/// csrf token only when a host passed one.
	static func controlAttributes(endpoint: String, optionsID: String, csrfToken: String?) -> String {
		var text = attribute("data-endpoint", endpoint) + attribute("data-options", optionsID)
		if let csrfToken {
			text += attribute("data-csrf", csrfToken)
		}
		return text + attribute("aria-describedby", optionsID + "-error")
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

	public func render(into buffer: inout HTMLBuffer) {
		let id = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "button")
		PasskeyMarkup.writeOptionsScript(ceremony.optionsJSON, id: id, into: &buffer)
		buffer.append("<button type=\"button\"")
		buffer.append(PasskeyMarkup.attribute("data-webui-passkey", C.mode.rawValue))
		buffer.append(PasskeyMarkup.controlAttributes(endpoint: endpoint, optionsID: id, csrfToken: csrfToken))
		buffer.append(">")
		buffer.appendEscaped(label ?? C.defaultLabel)
		buffer.append("</button>")
		PasskeyMarkup.writeErrorParagraph(id: id, into: &buffer)
		buffer.append(PasskeyRuntime.scriptTag)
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

	public func render(into buffer: inout HTMLBuffer) {
		let id = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "autofill")
		PasskeyMarkup.writeOptionsScript(ceremony.optionsJSON, id: id, into: &buffer)
		buffer.append("<input type=\"text\" autocomplete=\"username webauthn\"")
		buffer.append(PasskeyMarkup.attribute("placeholder", placeholder))
		buffer.append(PasskeyMarkup.attribute("data-webui-passkey-autofill", C.mode.rawValue))
		buffer.append(PasskeyMarkup.controlAttributes(endpoint: endpoint, optionsID: id, csrfToken: csrfToken))
		buffer.append(">")
		PasskeyMarkup.writeErrorParagraph(id: id, into: &buffer)
		buffer.append(PasskeyRuntime.scriptTag)
	}
}
