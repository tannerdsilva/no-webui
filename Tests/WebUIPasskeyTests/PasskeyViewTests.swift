import RAW_sha256
import Testing
import WebUICore
@testable import WebUIPasskey

// MARK: - fixtures
//
// the view's options id is `sha256(optionsJSON).prefix(8 hex)`, so the
// expectation is recomputed here with rawdog directly — never with
// `PasskeyHash`, so a wrong facade cannot make its own golden pass.

private func testSHA256(_ bytes: [UInt8]) -> [UInt8] {
	var hasher = RAW_sha256.Hasher()
	bytes.withUnsafeBytes { buffer in
		hasher.update(buffer)
	}
	var digest = [UInt8](repeating: 0, count: 32)
	let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
		guard let base = buffer.baseAddress else { return false }
		do {
			try hasher.finish(into: base)
			return true
		} catch {
			return false
		}
	}
	precondition(finished, "fixture sha-256 failed on a 32-byte buffer")
	return digest
}

private func hexPrefix(_ json: String) -> String {
	let digits: [Character] = Array("0123456789abcdef")
	var out = ""
	for byte in testSHA256(Array(json.utf8)).prefix(4) {
		out.append(digits[Int(byte >> 4)])
		out.append(digits[Int(byte & 0x0F)])
	}
	return out
}

/// the full options-block id: the hash prefix plus the control kind, which is
/// what keeps a button and an autofill field over one ceremony from emitting a
/// duplicate `id`.
private func controlID(_ json: String, _ kind: String) -> String {
	"webui-passkey-" + hexPrefix(json) + "-" + kind
}

private func registrationCeremony(
	userDisplayName: String = "Ada Lovelace",
	userID: [UInt8] = [0x01, 0x02],
	challenge: [UInt8] = [0xAA, 0xBB]
) -> RegistrationCeremony {
	RegistrationCeremony(
		options: RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: userID,
			userName: "user@example.com",
			userDisplayName: userDisplayName,
			challenge: challenge
		)
	)
}

private func authenticationCeremony(challenge: [UInt8] = [0xAA, 0xBB]) -> AuthenticationCeremony {
	AuthenticationCeremony(
		options: AuthenticationOptions(challenge: challenge, rpID: "example.com")
	)
}

/// the json's `<` is escaped as six characters, so a display name can never
/// close the options block. spelled out once here rather than repeated.
private let escapedLessThan = #"\u003c"#

/// a stdlib-only substring count: `components(separatedBy:)` and
/// `range(of:)` are Foundation, and this target renders without it.
private func occurrences(of needle: String, in haystack: String) -> Int {
	let text = Array(haystack)
	let pattern = Array(needle)
	guard !pattern.isEmpty, text.count >= pattern.count else { return 0 }
	var count = 0
	var i = 0
	while i <= text.count - pattern.count {
		if Array(text[i..<(i + pattern.count)]) == pattern {
			count += 1
			i += pattern.count
		} else {
			i += 1
		}
	}
	return count
}

// MARK: - PasskeyButton / PasskeyAutofill

@Suite struct PasskeyViewTests {

	// MARK: goldens

	@Test func registrationButtonPinsTheMarkupContract() {
		let ceremony = registrationCeremony()
		let options = ceremony.optionsJSON
		let id = controlID(options, "button")
		let expected = "<script type=\"application/json\" id=\"\(id)\">\(options)</script>"
			+ "<button type=\"button\" data-webui-passkey=\"register\" data-endpoint=\"/me/passkeys/finish\""
			+ " data-options=\"\(id)\" aria-describedby=\"\(id)-error\">Add a passkey</button>"
			+ "<p id=\"\(id)-error\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/me/passkeys/finish").markup.html
		#expect(rendered == expected)
	}

	@Test func authenticationButtonPinsTheMarkupContract() {
		let ceremony = authenticationCeremony()
		let options = ceremony.optionsJSON
		let id = controlID(options, "button")
		let expected = "<script type=\"application/json\" id=\"\(id)\">\(options)</script>"
			+ "<button type=\"button\" data-webui-passkey=\"signin\" data-endpoint=\"/login/passkey/finish\""
			+ " data-options=\"\(id)\" aria-describedby=\"\(id)-error\">Sign in with a passkey</button>"
			+ "<p id=\"\(id)-error\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/login/passkey/finish").markup.html
		#expect(rendered == expected)
	}

	// MARK: ceremony facts

	@Test func defaultLabelsAreTheCeremonyLabels() {
		#expect(RegistrationCeremony.defaultLabel == "Add a passkey")
		#expect(AuthenticationCeremony.defaultLabel == "Sign in with a passkey")
		let register = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/x").markup.html
		#expect(register.contains(">Add a passkey</button>"))
		let signin = PasskeyButton(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		#expect(signin.contains(">Sign in with a passkey</button>"))
	}

	@Test func explicitLabelReplacesTheDefault() {
		let rendered = PasskeyButton("Use this device", ceremony: registrationCeremony(), endpoint: "/x")
			.markup.html
		#expect(rendered.contains(">Use this device</button>"))
		#expect(!rendered.contains("Add a passkey"))
	}

	@Test func modesMatchTheCeremony() {
		#expect(RegistrationCeremony.mode == .register)
		#expect(AuthenticationCeremony.mode == .signin)
		#expect(RegistrationCeremony.mode.rawValue == "register")
		#expect(AuthenticationCeremony.mode.rawValue == "signin")
	}

	@Test func optionsJSONIsTheCeremonyJSON() {
		let register = registrationCeremony()
		let signin = authenticationCeremony()
		#expect(register.optionsJSON == register.options.json)
		#expect(signin.optionsJSON == signin.options.json)
	}

	@Test func optionsIDEqalsTheSHA256Prefix() {
		let register = registrationCeremony()
		let signin = authenticationCeremony()
		let registerHTML = PasskeyButton(ceremony: register, endpoint: "/x").markup.html
		let signinHTML = PasskeyButton(ceremony: signin, endpoint: "/x").markup.html
		#expect(registerHTML.contains("id=\"\(controlID(register.optionsJSON, "button"))\""))
		#expect(signinHTML.contains("data-options=\"\(controlID(signin.optionsJSON, "button"))\""))
		// the id is the first eight characters of the hex digest and nothing more.
		#expect(hexPrefix(register.optionsJSON).count == 8)
		let hexAlphabet = "0123456789abcdef"
		#expect(hexPrefix(register.optionsJSON).allSatisfy { hexAlphabet.contains($0) })
	}

	@Test func twoControlsGetDistinctIDs() {
		let first = registrationCeremony(challenge: [0x01])
		let second = registrationCeremony(challenge: [0x02])
		let firstHTML = PasskeyButton(ceremony: first, endpoint: "/x").markup.html
		let secondHTML = PasskeyButton(ceremony: second, endpoint: "/x").markup.html
		let firstID = controlID(first.optionsJSON, "button")
		let secondID = controlID(second.optionsJSON, "button")
		#expect(firstID != secondID)
		#expect(firstHTML.contains("id=\"\(firstID)\""))
		#expect(!secondHTML.contains("id=\"\(firstID)\""))
		// a register control and a signin control never share an id either.
		let signinHTML = PasskeyButton(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		#expect(!signinHTML.contains("id=\"\(firstID)\""))
	}

	/// the bug P7's live smoke exposed: a button and an autofill field over one
	/// ceremony emitted the same `id` twice on the login page.
	@Test func buttonAndAutofillOverOneCeremonyGetDistinctIDs() {
		let ceremony = authenticationCeremony()
		let button = PasskeyButton(ceremony: ceremony, endpoint: "/x").markup.html
		let autofill = PasskeyAutofill(ceremony: ceremony, endpoint: "/x").markup.html
		let buttonID = controlID(ceremony.optionsJSON, "button")
		let autofillID = controlID(ceremony.optionsJSON, "autofill")
		#expect(buttonID != autofillID)
		#expect(button.contains("id=\"\(buttonID)\""))
		#expect(autofill.contains("id=\"\(autofillID)\""))
		#expect(!autofill.contains("id=\"\(buttonID)\""))
		#expect(!button.contains("id=\"\(autofillID)\""))
	}

	// MARK: inert options

	@Test func displayNameWithAClosingScriptTagStaysInert() {
		let hostile = "</script><script>alert(1)</script>"
		let ceremony = registrationCeremony(userDisplayName: hostile)
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/x").markup.html
		// the escaped form is what ships …
		#expect(rendered.contains(escapedLessThan + "/script>" + escapedLessThan + "script>alert(1)"))
		// … and the block cannot be terminated early: only the options block and
		// the runtime script close a script element.
		#expect(occurrences(of: "</script>", in: rendered) == 2)
		#expect(!rendered.contains(hostile))
		// exactly the three `<` characters the display name carried are escaped.
		#expect(occurrences(of: escapedLessThan, in: rendered) == 3)
	}

	@Test func optionsJSONCarriesNoRawLessThan() {
		let ceremony = registrationCeremony(userDisplayName: "a < b")
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/x").markup.html
		#expect(rendered.contains("a " + escapedLessThan + " b"))
		#expect(!rendered.contains("\"a < b\""))
		#expect(occurrences(of: "</script>", in: rendered) == 2)
	}

	// MARK: escaping

	@Test func labelIsEscaped() {
		let label = "<b>\"hi\" & 'x'</b>"
		let rendered = PasskeyButton(label, ceremony: registrationCeremony(), endpoint: "/x").markup.html
		#expect(rendered.contains(">&lt;b&gt;&quot;hi&quot; &amp; &#39;x&#39;&lt;/b&gt;</button>"))
		#expect(!rendered.contains(label))
	}

	@Test func endpointIsEscaped() {
		let endpoint = "/finish?a=1&b=\"2\"<x>"
		let rendered = PasskeyButton(ceremony: registrationCeremony(), endpoint: endpoint).markup.html
		#expect(rendered.contains("data-endpoint=\"/finish?a=1&amp;b=&quot;2&quot;&lt;x&gt;\""))
		#expect(!rendered.contains(endpoint))
	}

	@Test func csrfTokenIsEscapedAndSent() {
		let token = "tok\"en&<1>"
		let rendered = PasskeyButton(
			ceremony: registrationCeremony(), endpoint: "/x", csrfToken: token
		).markup.html
		#expect(rendered.contains("data-csrf=\"tok&quot;en&amp;&lt;1&gt;\""))
		#expect(!rendered.contains(token))
	}

	@Test func csrfIsOmittedWhenNil() {
		let rendered = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/x").markup.html
		#expect(!rendered.contains("data-csrf"))
	}

	// MARK: PasskeyAutofill

	@Test func autofillRendersTheInputAttributes() {
		let ceremony = authenticationCeremony()
		let id = controlID(ceremony.optionsJSON, "autofill")
		let expected = "<script type=\"application/json\" id=\"\(id)\">\(ceremony.optionsJSON)</script>"
			+ "<input type=\"text\" autocomplete=\"username webauthn\" placeholder=\"username\""
			+ " data-webui-passkey-autofill=\"signin\" data-endpoint=\"/login/passkey/finish\""
			+ " data-options=\"\(id)\" aria-describedby=\"\(id)-error\">"
			+ "<p id=\"\(id)-error\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
		let rendered = PasskeyAutofill(ceremony: ceremony, endpoint: "/login/passkey/finish").markup.html
		#expect(rendered == expected)
	}

	@Test func autofillPlaceholderDefaultsAndEscapes() {
		let plain = PasskeyAutofill(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		#expect(plain.contains("placeholder=\"username\""))
		let custom = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", placeholder: "e-mail \"or\" <login>"
		).markup.html
		#expect(custom.contains("placeholder=\"e-mail &quot;or&quot; &lt;login&gt;\""))
	}

	@Test func autofillCarriesTheCSRFTokenOnlyWhenGiven() {
		let withToken = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", csrfToken: "abc"
		).markup.html
		#expect(withToken.contains("data-csrf=\"abc\""))
		let without = PasskeyAutofill(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		#expect(!without.contains("data-csrf"))
	}

	// MARK: runtime

	@Test func scriptTagIsTheRuntimeScript() {
		#expect(PasskeyRuntime.scriptPath == "/ui/passkeys.js")
		#expect(PasskeyRuntime.scriptTag == #"<script src="/ui/passkeys.js" defer></script>"#)
		let button = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/x").markup.html
		let autofill = PasskeyAutofill(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		for rendered in [button, autofill] {
			#expect(rendered.hasSuffix(PasskeyRuntime.scriptTag))
			#expect(occurrences(of: PasskeyRuntime.scriptTag, in: rendered) == 1)
		}
	}
}
