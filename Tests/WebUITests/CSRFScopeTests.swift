import Testing
import Foundation
import WebUI
import WebUIAuth

// the typed identity doors of u04 live in one file because they are one slice:
// `CSRFScope` names a csrf action, `SubjectID` names an authenticated subject.
// both doors sit beside the string implementation they forward to, so the cases
// below pin the interop in both directions rather than only the new spelling.

@Suite("CSRFScope")
struct CSRFScopeTests {

	/// a raw-string scope: the constrained default witness is what makes the
	/// conformance one line.
	private enum Action: String, CSRFScope {
		case login
		case logout = "sign-out"
	}

	/// a scope whose wire name is not a raw value — the witness a conforming
	/// type writes itself.
	private struct ContactScope: CSRFScope {
		let scopeName: String
	}

	private static let pinnedNow: Epoch = 1_700_000_000
	private static let secret = "pinned-typed-scope-secret"

	@Test("the default witness is the raw value")
	func defaultWitnessUsesRawValue() {
		#expect(Action.login.scopeName == "login")
		#expect(Action.logout.scopeName == "sign-out")
		#expect(ContactScope(scopeName: "contact").scopeName == "contact")
	}

	@Test("a typed token validates through both doors")
	@available(*, deprecated, message: "string-door interop probe: both doors accept each other's token")
	func typedTokenCrossesDoors() throws {
		let t = Self.pinnedNow
		let token = try CSRFProtection.token(for: Action.login, secret: Self.secret, maxAge: 60, now: t)
		#expect(CSRFProtection.validate(token, for: Action.login, secret: Self.secret, now: t))
		// the string door minted the same payload shape, so each door accepts
		// the other's token — the adoption path is the migration path.
		#expect(CSRFProtection.validate(token, for: "login", secret: Self.secret, now: t))
		let legacy = try CSRFProtection.token(for: "login", secret: Self.secret, maxAge: 60, now: t)
		#expect(CSRFProtection.validate(legacy, for: Action.login, secret: Self.secret, now: t))
	}

	@Test("the typed token's payload is the scope name")
	func typedTokenPayloadCarriesScopeName() throws {
		let token = try CSRFProtection.token(
			for: Action.logout,
			secret: Self.secret,
			maxAge: 60,
			now: Self.pinnedNow
		)
		let decoded = try #require(Base64.decode(token))
		let parts = String(decoding: decoded, as: UTF8.self)
			.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
		#expect(parts.count == 4)
		#expect(String(parts[0]) == "sign-out")
		#expect(CSRFProtection.expiry(of: token) == Self.pinnedNow + 60)
	}

	@Test("a token is accepted only by the scope that minted it")
	func scopeBindingRejectsOtherScopes() throws {
		let t = Self.pinnedNow
		let token = try CSRFProtection.token(for: Action.login, secret: Self.secret, maxAge: 60, now: t)
		#expect(!CSRFProtection.validate(token, for: Action.logout, secret: Self.secret, now: t))
		#expect(!CSRFProtection.validate(token, for: ContactScope(scopeName: "contact"), secret: Self.secret, now: t))
		#expect(!CSRFProtection.validate(token, for: "sign-out", secret: Self.secret, now: t))
	}

	@Test("the wire name is the identity, not the scope's type")
	func wireNameIsTheIdentity() throws {
		// two distinct types naming the same wire scope are the same scope: the
		// payload carries the name only. deliberate — a page may spell its scope
		// as an enum while a host spells it as a value — and it is why a raw
		// `String` must not conform: nothing would be left typed.
		let t = Self.pinnedNow
		let typed = try CSRFProtection.token(for: Action.login, secret: Self.secret, maxAge: 60, now: t)
		#expect(CSRFProtection.validate(typed, for: ContactScope(scopeName: "login"), secret: Self.secret, now: t))
		let custom = try CSRFProtection.token(
			for: ContactScope(scopeName: "login"),
			secret: Self.secret,
			maxAge: 60,
			now: t
		)
		#expect(CSRFProtection.validate(custom, for: Action.login, secret: Self.secret, now: t))
	}

	@Test("the expiry window and the secret keep their string-door meaning")
	func windowAndSecretUnchanged() throws {
		let t = Self.pinnedNow
		let token = try CSRFProtection.token(for: Action.login, secret: Self.secret, maxAge: 60, now: t)
		// `now < expires` is strict, so the expiry instant itself is dead.
		#expect(CSRFProtection.validate(token, for: Action.login, secret: Self.secret, now: t + 59))
		#expect(!CSRFProtection.validate(token, for: Action.login, secret: Self.secret, now: t + 60))
		#expect(!CSRFProtection.validate(token, for: Action.login, secret: "another-secret", now: t))
	}

	@Test("the default max age forwards unchanged")
	func defaultMaxAgeForwards() throws {
		let t = Self.pinnedNow
		let token = try CSRFProtection.token(for: Action.login, secret: Self.secret, now: t)
		#expect(CSRFProtection.validate(
			token, for: Action.login, secret: Self.secret,
			now: t + CSRFProtection.defaultMaxAge - 1
		))
		#expect(!CSRFProtection.validate(
			token, for: Action.login, secret: Self.secret,
			now: t + CSRFProtection.defaultMaxAge
		))
	}

	@Test("a scope is hashable and sendable, so it can key typed collections")
	func scopeIsHashableAndSendable() {
		func requireSendable<T: Sendable>(_: T) {}
		requireSendable(Action.login)
		requireSendable(ContactScope(scopeName: "login"))
		let byAction: [Action: String] = [.login: "sign in"]
		#expect(byAction[.login] == "sign in")
		let scopes: Set<Action> = [.login, .logout]
		#expect(scopes.count == 2)
	}

	@Test("a raw string is not a typed scope")
	func stringIsNotAScope() {
		// `String` deliberately does not conform: the string doors exist beside
		// the typed ones, but a raw string cannot be passed where a scope is
		// required, which is the whole point of the door.
		let raw: Any = "login"
		#expect(!(raw is any CSRFScope))
	}
}

@Suite("SubjectID")
struct SubjectIDTests {

	@Test("the typed door carries the same id string")
	func typedDoorCarriesSameID() {
		let typed = Identity(subject: SubjectID(rawValue: "member-42"), roles: [Role.member])
		let string = Identity(id: "member-42", roles: [Role.member])
		#expect(typed == string)
		#expect(typed.id == "member-42")
		#expect(typed.subjectID == SubjectID(rawValue: "member-42"))
		#expect(typed.subjectID.description == "member-42")
	}

	@Test("the string door still reads back as a typed subject")
	func stringDoorReadsAsTypedSubject() {
		let identity = Identity(id: "tanner@example.test")
		#expect(identity.subjectID.rawValue == identity.id)
		#expect(identity.roles.isEmpty)
	}

	@Test("coding does not grow a second subject field")
	func codingKeepsTheExistingShape() throws {
		// `subjectID` is derived, never stored: a second encoded subject field
		// would be a wire change and a copy that can drift from `id`.
		let identity = Identity(subject: SubjectID(rawValue: "member-7"), roles: [Role.admin])
		let data = try JSONEncoder().encode(identity)
		let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(Set(object.keys) == ["id", "roles"])
		let decoded = try JSONDecoder().decode(Identity.self, from: data)
		#expect(decoded == identity)
		#expect(decoded.subjectID == SubjectID(rawValue: "member-7"))
	}

	@Test("a typed subject keeps the raw value it was built with")
	func rawValueRoundTrips() {
		let id = SubjectID(rawValue: "urn:example:member:9")
		#expect(id.rawValue == "urn:example:member:9")
		// the unlabelled spelling is the same identity
		#expect(SubjectID("urn:example:member:9") == id)
		#expect(Set([id]) == Set([SubjectID(rawValue: "urn:example:member:9")]))
		func requireSendable<T: Sendable>(_: T) {}
		requireSendable(id)
	}

	@Test("a subject codes as its raw value key")
	func codesAsRawValue() throws {
		// the conformance the spec names, exercised directly: one key, the
		// backend's string, so a subject stored as json reads back unchanged.
		let id = SubjectID(rawValue: "member-11")
		let data = try JSONEncoder().encode(id)
		let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(Set(object.keys) == ["rawValue"])
		#expect(object["rawValue"] as? String == "member-11")
		let decoded = try JSONDecoder().decode(SubjectID.self, from: data)
		#expect(decoded == id)
	}
}
