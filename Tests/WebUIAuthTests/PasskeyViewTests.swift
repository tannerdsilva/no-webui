import RAW_sha256
import Testing
import WebUI
@testable import WebUIAuth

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

/// the deterministic error-paragraph token for one options block, recomputed
/// from the seed rather than read back from `PasskeyMarkup`.
private func errorTokenID(_ optionsID: String) -> String {
	IDToken(seed: "passkey-error:" + optionsID).domID
}

/// a typed test hook, so the `data-testid` golden uses the real door.
private enum TestPasskeyHook: String, TestHook {
	case submit = "passkey-submit"
}

/// a hostile test hook: its id carries the characters an attribute must escape.
private struct HostilePasskeyHook: TestHook {
	let testID: String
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

/// the first character offset of `needle` in `haystack`, stdlib only.
private func position(of needle: String, in haystack: String) -> Int? {
	let text = Array(haystack)
	let pattern = Array(needle)
	guard !pattern.isEmpty, text.count >= pattern.count else { return nil }
	var i = 0
	while i <= text.count - pattern.count {
		if Array(text[i..<(i + pattern.count)]) == pattern { return i }
		i += 1
	}
	return nil
}

/// the opening tag named `name`, or nil when the document has none.
private func openingTag(_ name: String, in html: String) -> String? {
	let characters = Array(html)
	let needle = Array("<" + name + " ")
	var i = 0
	while i + needle.count <= characters.count {
		if Array(characters[i..<(i + needle.count)]) == needle {
			var j = i
			while j < characters.count && characters[j] != ">" { j += 1 }
			guard j < characters.count else { return nil }
			return String(characters[i...j])
		}
		i += 1
	}
	return nil
}

/// one attribute's raw value inside one opening tag.
private func attribute(_ name: String, in tag: String) -> String? {
	let characters = Array(tag)
	let needle = Array(name + "=\"")
	var i = 0
	while i + needle.count <= characters.count {
		if Array(characters[i..<(i + needle.count)]) == needle {
			var value = ""
			var j = i + needle.count
			while j < characters.count && characters[j] != "\"" {
				value.append(characters[j])
				j += 1
			}
			return j < characters.count ? value : nil
		}
		i += 1
	}
	return nil
}

/// a compile-time class literal as a `String`, for pinning `staticClassBytes`.
private func literal(_ bytes: StaticString?) -> String? {
	bytes.map { $0.withUTF8Buffer { String(decoding: $0, as: UTF8.self) } }
}

// MARK: - PasskeyButton / PasskeyAutofill

@Suite struct PasskeyViewTests {

	// MARK: goldens

	@Test func registrationButtonPinsTheMarkupContract() {
		let ceremony = registrationCeremony()
		let options = ceremony.optionsJSON
		let id = controlID(options, "button")
		let errorID = errorTokenID(id)
		let expected = "<div class=\"webui-passkey\">"
			+ "<script type=\"application/json\" id=\"\(id)\">\(options)</script>"
			+ "<button type=\"button\" data-webui-passkey=\"register\" data-endpoint=\"/me/passkeys/finish\""
			+ " data-options=\"\(id)\" class=\"button button--primary\" aria-describedby=\"\(errorID)\">Add a passkey</button>"
			+ "<p id=\"\(errorID)\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
			+ "</div>"
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/me/passkeys/finish").markup.html
		#expect(rendered == expected)
	}

	@Test func authenticationButtonPinsTheMarkupContract() {
		let ceremony = authenticationCeremony()
		let options = ceremony.optionsJSON
		let id = controlID(options, "button")
		let errorID = errorTokenID(id)
		let expected = "<div class=\"webui-passkey\">"
			+ "<script type=\"application/json\" id=\"\(id)\">\(options)</script>"
			+ "<button type=\"button\" data-webui-passkey=\"signin\" data-endpoint=\"/login/passkey/finish\""
			+ " data-options=\"\(id)\" class=\"button button--primary\" aria-describedby=\"\(errorID)\">Sign in with a passkey</button>"
			+ "<p id=\"\(errorID)\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
			+ "</div>"
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/login/passkey/finish").markup.html
		#expect(rendered == expected)
	}

	// MARK: root shape

	@Test func buttonHasASingleWebuiPasskeyRoot() {
		let rendered = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/x").markup.html
		#expect(rendered.hasPrefix("<div class=\"webui-passkey\">"))
		#expect(rendered.hasSuffix("</div>"))
		#expect(occurrences(of: "<div class=\"webui-passkey\">", in: rendered) == 1)
		#expect(occurrences(of: "</div>", in: rendered) == 1)
		// the runtime script is the last child, inside the root.
		#expect(rendered.hasSuffix(PasskeyRuntime.scriptTag + "</div>"))
	}

	@Test func rootChildrenAppearInPinnedOrder() {
		let rendered = PasskeyButton(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		guard let optionsAt = position(of: "<script type=\"application/json\"", in: rendered),
			let buttonAt = position(of: "<button ", in: rendered),
			let errorAt = position(of: "<p ", in: rendered),
			let runtimeAt = position(of: PasskeyRuntime.scriptTag, in: rendered)
		else {
			Issue.record("missing one of the four root children in \(rendered)")
			return
		}
		#expect(optionsAt < buttonAt)
		#expect(buttonAt < errorAt)
		#expect(errorAt < runtimeAt)
	}

	// MARK: variants and class

	@Test func variantsEmitTheirSheetClasses() {
		let cases: [(PasskeyButtonVariant, String)] = [
			(.primary, "button button--primary"),
			(.secondary, "button button--secondary"),
			(.outline, "button button--outline"),
			(.ghost, "button button--ghost"),
			(.danger, "button button--danger"),
		]
		for (variant, expected) in cases {
			let rendered = PasskeyButton(
				ceremony: registrationCeremony(), endpoint: "/x", variant: variant
			).markup.html
			#expect(rendered.contains("class=\"\(expected)\""))
			#expect(variant.controlClasses.map { $0.cssClass }.joined(separator: " ") == expected)
			#expect(literal(variant.staticClassBytes) == expected)
		}
	}

	@Test func ghostVariantReplacesTheDefaultClass() throws {
		let rendered = PasskeyButton(
			ceremony: registrationCeremony(), endpoint: "/x", variant: .ghost
		).markup.html
		let button = try #require(openingTag("button", in: rendered))
		#expect(attribute("class", in: button) == "button button--ghost")
		#expect(!rendered.contains("button--primary"))
	}

	@Test func hostClassMergesAfterTheVariantClasses() throws {
		let rendered = PasskeyButton(
			ceremony: registrationCeremony(),
			endpoint: "/x",
			class: "host-btn",
			variant: .outline
		).markup.html
		let button = try #require(openingTag("button", in: rendered))
		#expect(attribute("class", in: button) == "button button--outline host-btn")
		let classAt = try #require(position(of: "class=\"", in: button))
		let describedAt = try #require(position(of: "aria-describedby=\"", in: button))
		#expect(classAt < describedAt)
	}

	@Test func testHookEmitsDataTestidOnTheButton() throws {
		let rendered = PasskeyButton(
			ceremony: registrationCeremony(), endpoint: "/x", testHook: TestPasskeyHook.submit
		).markup.html
		let button = try #require(openingTag("button", in: rendered))
		#expect(attribute("data-testid", in: button) == "passkey-submit")
		// the hook lives only on the button, never on the options script.
		#expect(occurrences(of: "data-testid", in: rendered) == 1)
		let classAt = try #require(position(of: "class=\"", in: button))
		let hookAt = try #require(position(of: "data-testid=\"", in: button))
		let describedAt = try #require(position(of: "aria-describedby=\"", in: button))
		#expect(classAt < hookAt)
		#expect(hookAt < describedAt)
	}

	@Test func hostileClassAndTestHookAreEscaped() {
		let rendered = PasskeyButton(
			ceremony: registrationCeremony(),
			endpoint: "/x",
			class: "host\"<x>&'",
			testHook: HostilePasskeyHook(testID: "hook\"<&'")
		).markup.html
		#expect(rendered.contains("class=\"button button--primary host&quot;&lt;x&gt;&amp;&#39;\""))
		#expect(rendered.contains("data-testid=\"hook&quot;&lt;&amp;&#39;\""))
		#expect(!rendered.contains("host\"<x>&'"))
		#expect(!rendered.contains("hook\"<&'"))
	}

	// MARK: error paragraph

	@Test func errorParagraphIDMatchesTheControlsDescribedby() throws {
		let ceremony = authenticationCeremony()
		let optionsID = controlID(ceremony.optionsJSON, "button")
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/x").markup.html
		let button = try #require(openingTag("button", in: rendered))
		let paragraph = try #require(openingTag("p", in: rendered))
		let errorID = try #require(attribute("id", in: paragraph))
		#expect(attribute("aria-describedby", in: button) == errorID)
		#expect(errorID == errorTokenID(optionsID))
		#expect(errorID.hasPrefix("i-"))
		#expect(errorID.count == 10)
		#expect(!errorID.hasSuffix("-error"))
		#expect(!errorID.contains(optionsID))
		#expect(attribute("class", in: paragraph) == "webui-passkey-error")
		#expect(attribute("role", in: paragraph) == "alert")
		#expect(paragraph.hasSuffix(" hidden>"))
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
		// the error paragraphs are distinct tokens too, one per options kind.
		let buttonErrorID = errorTokenID(buttonID)
		let autofillErrorID = errorTokenID(autofillID)
		#expect(buttonErrorID != autofillErrorID)
		#expect(button.contains("id=\"\(buttonErrorID)\""))
		#expect(autofill.contains("id=\"\(autofillErrorID)\""))
		#expect(!autofill.contains("id=\"\(buttonErrorID)\""))
		#expect(!button.contains("id=\"\(autofillErrorID)\""))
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
		let errorID = errorTokenID(id)
		let expected = "<div class=\"passkey-autofill\">"
			+ "<script type=\"application/json\" id=\"\(id)\">\(ceremony.optionsJSON)</script>"
			// an unnamed input is never shipped without an accessible name
			// (M-F8b): the bare door names it from the placeholder.
			+ "<input type=\"text\" autocomplete=\"username webauthn\" placeholder=\"username\" aria-label=\"username\""
			+ " data-webui-passkey-autofill=\"signin\" data-endpoint=\"/login/passkey/finish\""
			+ " data-options=\"\(id)\" aria-describedby=\"\(errorID)\">"
			+ "<p id=\"\(errorID)\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
			+ "</div>"
		let rendered = PasskeyAutofill(ceremony: ceremony, endpoint: "/login/passkey/finish").markup.html
		#expect(rendered == expected)
	}

	@Test func autofillBareDoorMintsItsErrorTokenFromTheOptionsID() throws {
		let ceremony = authenticationCeremony()
		let optionsID = controlID(ceremony.optionsJSON, "autofill")
		let rendered = PasskeyAutofill(ceremony: ceremony, endpoint: "/x").markup.html
		// the autofill control is rooted once in `passkey-autofill`; the options
		// script is that root's first child.
		#expect(rendered.hasPrefix("<div class=\"passkey-autofill\"><script type=\"application/json\""))
		#expect(!rendered.contains("<div class=\"webui-passkey\">"))
		let input = try #require(openingTag("input", in: rendered))
		let paragraph = try #require(openingTag("p", in: rendered))
		let errorID = try #require(attribute("id", in: paragraph))
		#expect(errorID == errorTokenID(optionsID))
		#expect(errorID.hasPrefix("i-"))
		#expect(attribute("aria-describedby", in: input) == errorID)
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

	@Test func autofillTestHookEmitsDataTestidOnTheInput() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/login/passkey/finish",
			testHook: TestPasskeyHook.submit
		).markup.html
		let root = try #require(openingTag("div", in: rendered))
		let input = try #require(openingTag("input", in: rendered))
		let script = try #require(openingTag("script", in: rendered))
		#expect(attribute("data-testid", in: root) == nil)
		#expect(attribute("data-testid", in: script) == nil)
		#expect(attribute("data-testid", in: input) == "passkey-submit")
		#expect(occurrences(of: "data-testid", in: rendered) == 1)
		let classAt = try #require(position(of: "data-webui-passkey-autofill=\"", in: input))
		let hookAt = try #require(position(of: "data-testid=\"", in: input))
		let describedAt = try #require(position(of: "aria-describedby=\"", in: input))
		#expect(classAt < hookAt)
		#expect(hookAt < describedAt)
	}

	// MARK: runtime

	@Test func scriptTagIsTheRuntimeScript() {
		#expect(PasskeyRuntime.scriptPath == "/ui/passkeys.js")
		#expect(PasskeyRuntime.scriptTag == #"<script src="/ui/passkeys.js" defer></script>"#)
		let button = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/x").markup.html
		let autofill = PasskeyAutofill(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		// the button carries the runtime script inside its root; the autofill's
		// root closes after its runtime script.
		#expect(button.hasSuffix(PasskeyRuntime.scriptTag + "</div>"))
		#expect(autofill.hasSuffix(PasskeyRuntime.scriptTag + "</div>"))
		for rendered in [button, autofill] {
			#expect(occurrences(of: PasskeyRuntime.scriptTag, in: rendered) == 1)
		}
	}
}
