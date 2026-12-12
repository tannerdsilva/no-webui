import Foundation
import Testing
import WebUI
@testable import WebUIAuth

// the typed identity doors u18 adds to the passkey views are one slice, so one
// file pins them: `ElementID` pairs a label with its input and the error
// paragraph, `FormField` names the wire the control posts, and `PasskeyCSRF`
// keeps a token beside the `CSRFScope` that minted it.
//
// every case reads the rendered markup instead of re-deriving the implementation
// — the ids are minted tokens, so the proof is that both ends of a pair spell
// the same token and that the legacy doors did not move.

// MARK: - fixtures

/// the two scopes a passkey page actually mints tokens for.
private enum AuthAction: String, CSRFScope {
	case login
	case register
}

private let pinnedNow: Epoch = 1_700_000_000
private let secret = "pinned-passkey-typed-secret"

private func authenticationCeremony(challenge: [UInt8] = [0xAA, 0xBB]) -> AuthenticationCeremony {
	AuthenticationCeremony(
		options: AuthenticationOptions(challenge: challenge, rpID: "example.com")
	)
}

private func registrationCeremony() -> RegistrationCeremony {
	RegistrationCeremony(
		options: RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01, 0x02],
			userName: "user@example.com",
			userDisplayName: "Ada Lovelace",
			challenge: [0xAA]
		)
	)
}

/// the opening tag named `name`, or nil when the document has none.
private func openingTag(_ name: String, in html: String) -> String? {
	guard let start = html.range(of: "<" + name + " ") else { return nil }
	let rest = html[start.lowerBound...]
	guard let end = rest.firstIndex(of: ">") else { return nil }
	return String(rest[...end])
}

/// one attribute's unescaped-enough value inside one opening tag.
///
/// the fixtures below carry no entity in the attributes they read, so the raw
/// slice is the value the door wrote.
private func attribute(_ name: String, in tag: String) -> String? {
	let needle = name + "=\""
	guard let start = tag.range(of: needle) else { return nil }
	let rest = tag[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

// MARK: - PasskeyCSRF

@Suite struct PasskeyCSRFTests {

	@Test("a token and the scope it was minted for travel together")
	func pairCarriesTheScopeName() throws {
		let pair = try PasskeyCSRF.mint(
			for: AuthAction.login, secret: secret, maxAge: 60, now: pinnedNow
		)
		#expect(pair.scopeName == "login")
		#expect(pair.validate(secret: secret, now: pinnedNow))
		#expect(!pair.validate(secret: secret, now: pinnedNow + 60))
		#expect(!pair.validate(secret: "another-secret", now: pinnedNow))
	}

	@Test("the pair validates through the string door and back")
	@available(*, deprecated, message: "string-door interop probe: the typed pair and the raw form id agree")
	func pairCrossesTheStringDoor() throws {
		let pair = try PasskeyCSRF.mint(
			for: AuthAction.login, secret: secret, maxAge: 60, now: pinnedNow
		)
		// the pair stores the scope's wire name, so a token minted through the
		// typed door is exactly the token the string door accepts.
		#expect(CSRFProtection.validate(pair.token, for: "login", secret: secret, now: pinnedNow))
		let legacy = try CSRFProtection.token(for: "login", secret: secret, maxAge: 60, now: pinnedNow)
		#expect(PasskeyCSRF(token: legacy, scope: AuthAction.login).validate(secret: secret, now: pinnedNow))
	}

	@Test("a token is accepted only by the scope it was minted for")
	func pairRejectsAnotherScope() throws {
		let login = try PasskeyCSRF.mint(
			for: AuthAction.login, secret: secret, maxAge: 60, now: pinnedNow
		)
		#expect(!CSRFProtection.validate(login.token, for: AuthAction.register, secret: secret, now: pinnedNow))
		#expect(!CSRFProtection.validate(login.token, for: "register", secret: secret, now: pinnedNow))
		let register = try PasskeyCSRF.mint(
			for: AuthAction.register, secret: secret, maxAge: 60, now: pinnedNow
		)
		#expect(register.scopeName == "register")
		#expect(register.validate(secret: secret, now: pinnedNow + 1))
	}
}

// MARK: - PasskeyField

@Suite struct PasskeyFieldTests {

	@Test("the username field names the wire the password manager reads")
	func namesTheUsernameWire() {
		#expect(PasskeyField.username.wireName == "username")
		#expect(PasskeyField.username.inputKind == .text)
		#expect(PasskeyField.username.decode("ada") == "ada")
	}

	@Test("the field carries a minted dom identity, not its readable name")
	func carriesAMintedIdentity() {
		#expect(PasskeyField.username.idToken.hasPrefix("i-"))
		#expect(PasskeyField.username.idToken != PasskeyField.username.wireName)
	}
}

// MARK: - the labelled autofill

@Suite struct PasskeyTypedAutofillTests {

	@Test("the label and the input spell one declaration-site id")
	func labelAndInputPair() throws {
		let html = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/login/passkey/finish",
			label: "Username"
		).markup.html
		let label = try #require(openingTag("label", in: html), "no label rendered: \(html)")
		let input = try #require(openingTag("input", in: html), "no input rendered: \(html)")
		let labelFor = try #require(attribute("for", in: label))
		let inputID = try #require(attribute("id", in: input))
		#expect(labelFor == inputID)
		#expect(inputID.hasPrefix("i-"))
		#expect(inputID != "username")
		#expect(html.contains(">Username</label>"))
	}

	@Test("the input posts the typed username field")
	func inputPostsTheTypedField() throws {
		let html = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", label: "Username"
		).markup.html
		let input = try #require(openingTag("input", in: html))
		#expect(attribute("name", in: input) == PasskeyField.username.wireName)
		#expect(attribute("autocomplete", in: input) == "username webauthn")
	}

	@Test("the describedby reference names the error paragraph")
	func describedbyPairsTheErrorParagraph() throws {
		let html = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", label: "Username"
		).markup.html
		let input = try #require(openingTag("input", in: html))
		let error = try #require(openingTag("p", in: html))
		let inputID = try #require(attribute("id", in: input))
		let errorID = try #require(attribute("id", in: error))
		#expect(attribute("aria-describedby", in: input) == errorID)
		// the paragraph is a child token of the control, not a suffix of a
		// string: a distinct minted id that cannot collide with the input's.
		#expect(errorID != inputID)
		#expect(errorID.hasPrefix("i-"))
	}

	@Test("the same declaration renders the same ids twice")
	func idsAreStableAcrossRenders() {
		let first = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", label: "Username"
		).markup.html
		let second = PasskeyAutofill(
			ceremony: authenticationCeremony(), endpoint: "/x", label: "Username"
		).markup.html
		#expect(first == second)
	}

	@Test("the labelled door emits the scoped csrf token it was given")
	func emitsTheScopedToken() throws {
		let pair = try PasskeyCSRF.mint(
			for: AuthAction.login, secret: secret, maxAge: 60, now: pinnedNow
		)
		let html = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			label: "Username",
			csrf: pair
		).markup.html
		let input = try #require(openingTag("input", in: html))
		#expect(attribute("data-csrf", in: input) == pair.token)
		#expect(pair.validate(secret: secret, now: pinnedNow))
	}

	@Test("the bare door keeps its bytes: no label, no name, no csrf")
	func bareDoorIsUnchanged() {
		let html = PasskeyAutofill(ceremony: authenticationCeremony(), endpoint: "/x").markup.html
		#expect(openingTag("label", in: html) == nil)
		#expect(!html.contains("name=\"username\""))
		#expect(!html.contains("data-csrf"))
		#expect(html.contains("data-webui-passkey-autofill=\"signin\""))
	}
}

// MARK: - the typed csrf door on the button

@Suite struct PasskeyTypedButtonTests {

	@Test("the typed csrf door emits the pair's token")
	func emitsTheScopedToken() throws {
		let pair = try PasskeyCSRF.mint(
			for: AuthAction.register, secret: secret, maxAge: 60, now: pinnedNow
		)
		let html = PasskeyButton(
			ceremony: registrationCeremony(), endpoint: "/me/passkeys/finish", csrf: pair
		).markup.html
		let button = try #require(openingTag("button", in: html))
		#expect(attribute("data-csrf", in: button) == pair.token)
		#expect(attribute("data-webui-passkey", in: button) == "register")
	}

	@Test("the string door still owns the bare token")
	func stringDoorIsUnchanged() throws {
		let html = PasskeyButton(
			ceremony: registrationCeremony(), endpoint: "/x", csrfToken: "tok\"en&<1>"
		).markup.html
		#expect(html.contains("data-csrf=\"tok&quot;en&amp;&lt;1&gt;\""))
		// the error paragraph's id is still the options suffix on this door.
		let error = try #require(openingTag("p", in: html))
		let errorID = try #require(attribute("id", in: error))
		#expect(errorID.hasSuffix("-error"))
	}
}
