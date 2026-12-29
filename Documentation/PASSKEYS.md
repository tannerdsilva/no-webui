# WebUIAuth passkeys — webauthn ceremonies for the swiftui-for-web stack

the passkey half of the auth stack lives in **`WebUIAuth`**: cbor + cose parsing, the
two webauthn ceremonies, a strict p-256 verifier, the two stores those ceremonies need,
and the views + browser bridge that run a ceremony in the page. a host composes the
two routes; no passkey type mints a session or a cookie itself. the same module also
ships identities, sessions, cookies and password verification — `Documentation/AUTH_SESSIONS.md`
is that half.

the passkey files are foundation-free. every time value is `Epoch` (`UInt64` seconds,
from `WebUIWire`) and the host injects the clock, so a test moves time instead of
sleeping and the files compile for the same platforms as the rest of the core.
crypto is rawdog's (`RAW`, `RAW_sha256`, `RAW_p256`); `RawP256Verifier.swift` is the
only file that names the p-256 symbols, and `PasskeyHash` is the module's one sha-256
door. the data-free base64 codec the wire and the options encoder use is `Base64` in
`WebUIWire` (`encode`, `encodeURL`, `decode`, `decodeURL` over `[UInt8]`).

```swift,illustrative="Package.swift manifest — WebUIAuth target"
// Package.swift, as shipped
.target(
	name: "WebUIAuth",
	dependencies: [
		"WebUI",
		"WebUIWire",
		.product(name: "Logging", package: "swift-log"),
		.product(name: "RAW", package: "rawdog"),
		.product(name: "RAW_sha256", package: "rawdog"),
		.product(name: "RAW_argon2", package: "rawdog"),
		.product(name: "RAW_p256", package: "rawdog"),
	],
	exclude: ["Assets"],          // the js bridge, embedded by WebUIEmbedPlugin
	plugins: ["WebUIEmbedPlugin"]
)
```

`Assets/passkeys.js` is embedded by `WebUIEmbedPlugin` from
`Sources/WebUIAuth/Assets/webui-assets.json` as `PasskeysJS`.

## 1. the pipeline

each stage is a separate file with one job, and each stage refuses anything the next
stage could not read:

```
attestationObject (cbor)      PasskeyAttestation      fmt recorded, attStmt discarded
  └─ authData bytes           AuthenticatorData       rpIdHash, flags, signCount, attested key
       └─ cose key            COSEPublicKey           {1:2, 3:-7, -1:1, -2:x, -3:y}
wire json  (browser)          PasskeyWire             options out, responses in
stores                        PasskeyStores           credentials (+CAS), challenges (single-use)
ceremonies                    PasskeyRelyingParty     the only accepting door
signature                     RawP256Verifier         es256 over authData ‖ sha256(clientDataJSON)
views + js                    PasskeyViews            button/autofill + the bridge that runs them
```

### 1.1 cbor — `CBORValue`

a strict subset of rfc 8949: unsigned and negative integers, definite byte and text
strings, arrays, maps, booleans and null. tags, floats, indefinite lengths, simple
values, non-minimal integer encodings and duplicate map keys are refused at parse
time, so a permissive decoder cannot hide a parser bug. parsing is bounded at three
points because the wire is attacker-controlled:

| bound | `CBORValue.Limits` | value |
|---|---|---|
| nesting depth (root = 1) | `maxDepth` | 16 |
| total input bytes, and the largest declared byte/text string | `maxBytes` | 65,536 |
| entries in one array or map | `maxItems` | 256 |

`parse(_:)` consumes one whole document and rejects trailing bytes. `parsePrefix(_:at:)`
parses one item mid-buffer and reports how many bytes it consumed — authenticator data
embeds a cose key and an extensions map that way. `serialize()` is the ctap2 canonical
encoding (shortest-form integers, definite lengths, map entries ordered by encoded-key
length then bytewise); the ceremony path never re-serializes what it verified. map keys
are `CBORKey` (integer or text only).

### 1.2 cose — `COSEPublicKey`

one shape only, es256 on p-256: `{1: 2, 3: -7, -1: 1, -2: x, -3: y}`, both coordinates
exactly 32 bytes big-endian. a missing label, a wrong type, `kty` other than `ec2`,
`alg` other than `-7`, `crv` other than `p256`, or a coordinate of the wrong length is
refused (`COSEKeyError`). unknown labels are ignored — a real authenticator may add
members. `Codable` is hand-written so `algorithm` round-trips as `-7` and a decoded key
is validated against the same 32-byte rule.

### 1.3 authenticator data — `AuthenticatorData`

```
rpIdHash(32) ‖ flags(1) ‖ signCount(4, big-endian) ‖ attestedCredentialData? ‖ extensions?
```

`flags` is an `OptionSet` over the rfc 8809 bits (`userPresent 0x01`,
`userVerified 0x04`, `backupEligible 0x08`, `backedUp 0x10`,
`attestedCredentialData 0x40`, `extensionData 0x80`). attested credential data is
`aaguid(16) ‖ credentialIDLength(2) ‖ credentialID ‖ one cbor item`; the credential id
is bounded to 1…1023 bytes. no trailing bytes are accepted.

the exact input bytes are retained (`rawBytes`) and `signedMessage(clientDataHash:)`
appends the digest to them — never to a re-serialization, which would reorder extension
map keys and change what the authenticator signed.

### 1.4 client data — `ClientData`

`clientDataJSON` is capped at 8 KiB and must be one json object with `type`, `challenge`
(unpadded base64url) and `origin`; `crossOrigin` is optional, defaults to `false`, and
must be a json boolean when present. whether `type` matches the ceremony is the
ceremony's decision, not this type's.

### 1.5 wire — `PasskeyWire`

the option types are *built by a ceremony and read-only to a host*, because the
challenge inside them must stay the one that was minted:

```swift
public struct RegistrationOptions: Sendable { public let json: String }
public struct AuthenticationOptions: Sendable { public let json: String }
```

their initializers are internal: `beginRegistration` / `beginAuthentication` are the
only producers. the json is the *inner* options object — no `publicKey` wrapper — because
the bridge calls `navigator.credentials.create({ publicKey: options })`. it is byte-stable
across renders: `excludeCredentials` / `allowCredentials` are omitted entirely when empty,
and transports are sorted by name (a `Set` has no iteration order).

`RegistrationOptions` emits `rp{id,name}`, `user{id,name,displayName}` (id as base64url),
`challenge`, `pubKeyCredParams: [{type:"public-key", alg:-7}]`, `timeout` (60,000 ms),
`authenticatorSelection{residentKey, userVerification}` and `attestation`.
`AuthenticationOptions` emits `challenge`, `rpId`, `timeout`, `userVerification` and
`allowCredentials` when non-empty — an absent list is what makes a ceremony discoverable.

the response types parse the `PublicKeyCredential.toJSON()` shape the bridge produces:
credential members (`id`, `rawId`, `type`) at the top level, the authenticator's output
under `response`.

```swift,illustrative="type-signature excerpt — response structs with declaration-only initializers"
public struct RegistrationResponse: Sendable {
	public let credentialID: [UInt8]      // from rawId, after proving id == rawId
	public let clientDataJSON: [UInt8]
	public let attestationObject: [UInt8] // cbor {fmt, attStmt, authData}
	public let transports: Set<AuthenticatorTransport>
	public init(json: [UInt8]) throws
}

public struct AssertionResponse: Sendable {
	public let credentialID: [UInt8]
	public let clientDataJSON: [UInt8]
	public let authenticatorData: [UInt8]
	public let signature: [UInt8]         // asn.1 der (r,s)
	public let userHandle: [UInt8]?       // absent and null are both nil
	public init(json: [UInt8]) throws
}
```

the parse is hostile-input shaped: the document is capped at 64 KiB, must be utf-8 and a
single json object; `type` must be `public-key`; `id` and `rawId` must decode to the same
bytes (`PasskeyWireError.idMismatch` otherwise — the browser's redundancy is made a
check). unknown members are ignored, and so are unknown transport names, so a newer
client does not break an older host. `transports` is advisory: absent and `null` both
decode as the empty set.

### 1.6 stores — `PasskeyStores`

the values are plain `Codable` structs, so a host store round-trips them unchanged:

- `PasskeyUser` — the `PublicKeyCredentialUserEntity`. `id` is the opaque handle the
  authenticator stores with a discoverable credential (1…64 bytes), never the host's
  identity string; `name` and `displayName` are capped at 64 utf-8 bytes. construction
  refuses an out-of-bounds value rather than truncating it (`PasskeyUserError`), because
  a shortened id would no longer match what the authenticator stored.
  `PasskeyUser.handle(for:)` derives a stable 16-byte handle as
  `sha256("webui.passkey.user:" + identityID).prefix(16)` — the prefix keeps that digest
  from colliding with a bare hash of the identity id, and a host cannot accidentally
  leak the identity string into an authenticator.
- `PasskeyCredential` — the stored row: `credentialID`, `identityID`, `userHandle`,
  `publicKey` (the cose key every later assertion is checked against), `signCount`,
  `transports`, `aaguid`, `backupEligible`, `backedUp`, `createdAt`, `lastUsedAt`.
- `PasskeyChallenge` — one issued challenge (`value`, `ceremony`, `binding`, `expiresAt`,
  `pendingUser`), and `PendingRegistration { identityID, user }` — the user a registration
  is creating a credential for.

two protocols, six and two doors:

```swift
public protocol PasskeyCredentialStore: Sendable {
	func save(_ credential: PasskeyCredential) async throws
	func credential(id: [UInt8]) async throws -> PasskeyCredential?
	func credentials(forUserHandle: [UInt8]) async throws -> [PasskeyCredential]
	func credentials(forIdentity: String) async throws -> [PasskeyCredential]
	// compare-and-set: false when the stored count moved (a concurrent assertion)
	func recordAssertion(credentialID: [UInt8], expected: UInt32, new: UInt32, at: Epoch) async throws -> Bool
	func delete(id: [UInt8]) async throws
}

public protocol PasskeyChallengeStore: Sendable {
	func issue(_ challenge: PasskeyChallenge, key: String) async throws
	func consume(_ value: [UInt8], as ceremony: PasskeyCeremony,
	             binding: ChallengeBinding) async throws -> PasskeyChallenge?
}
```

`recordAssertion` is the concurrency point: a store must implement it as a compare-and-set
on `signCount`, so two assertions racing on one credential cannot both move the counter.
a persistent store rebuilds the stored value through `PasskeyCredential.updating(signCount:lastUsedAt:)`,
which carries every other member over verbatim.
`save` is an upsert keyed by credential id: the *ceremony* owns the duplicate refusal
(`PasskeyError.credentialAlreadyRegistered`), because it is the only place that can tell a
re-registration from a re-save of the same value.

the shipped in-memory pair is the reference implementation, not a production store:
`InMemoryPasskeyCredentialStore` is a dictionary behind an actor (sorted by credential id
so lookups are byte-stable), and `InMemoryPasskeyChallengeStore(now:maxEntries:maxOutstandingPerKey:ttlSeconds:)`
mirrors `SingleUseTokenStore`'s discipline — ttl prune on every call, one consume,
per-key outstanding budget (default 5), fail-closed capacity (default 10,000), ttl
default 300 s; refusals are `PasskeyStoreError.outstandingBudgetExceeded` and
`PasskeyStoreError.capacityExceeded`. consuming removes the entry *before* it compares: a
wrong ceremony, a wrong binding or an expired value is still spent, so a captured
challenge cannot be replayed against a later ceremony.

a `PasskeyChallenge` carries `value` (32 csprng bytes), `ceremony`, `binding`
(`.session([UInt8])` for enrollment, `.anonymous` for assertions) and `expiresAt`, plus
`pendingUser: PendingRegistration?` — registration only, because `finishRegistration` has
no user parameter and the challenge is what tells it who the credential is for.

### 1.7 ceremonies — `PasskeyRelyingParty`

`PasskeyCeremony` is the two-case challenge kind (`registration` / `authentication`);
`PasskeyRelyingParty` is the value that mints challenges and accepts responses.

```swift,illustrative="type-signature excerpt — PasskeyRelyingParty API"
public init(rpID: String, rpName: String, origin: String,
            credentials: any PasskeyCredentialStore,
            challenges: any PasskeyChallengeStore,
            verifier: any PasskeySignatureVerifier,
            userVerification: UserVerificationRequirement = .required,
            now: @escaping @Sendable () -> Epoch) throws

public func beginRegistration(for user: PasskeyUser, identityID: String,
                              budgetKey: String, binding: ChallengeBinding) async throws -> RegistrationCeremony
public func finishRegistration(_ response: RegistrationResponse,
                               binding: ChallengeBinding) async throws -> PasskeyRegistration
public func beginAuthentication(budgetKey: String) async throws -> AuthenticationCeremony
public func beginAuthentication(for userHandle: [UInt8],
                                budgetKey: String) async throws -> AuthenticationCeremony
public func finishAuthentication(_ response: AssertionResponse) async throws -> PasskeyAssertion
```

`init` refuses a misconfiguration at construction, never at the first browser that tries
to enroll: the rp id must be a bare host (no scheme, port, path, query, fragment or
whitespace; `PasskeyConfigurationError.rpIDMustBeAHost`) and the origin must parse as
`scheme://host[:port]` whose host is that rp id (`PasskeyConfigurationError.invalidOrigin`
/ `.originHostMismatch`). `http` is accepted — a loopback origin is a secure context in
every browser — so no tls-only rule is imposed.

`finishRegistration` runs a fixed order, and the challenge is consumed before any
cryptographic check: a refusal after that point cannot be retried with the same
challenge.

1. the response parsed before it reached this door
2. `ClientData` (8 KiB cap)
3. **consume** the challenge (it dies here, whatever happens next)
4. `clientData.type == "webauthn.create"`
5. origin exact, `crossOrigin` false
6. attestation object: `fmt` read, `attStmt` must be a map and is otherwise discarded
7. authenticator data parse
8. `rpIdHash == sha256(rpID)`
9. user present; user verified when the policy is `.required`
10. attested credential data present
11. the attested credential id equals the browser's `rawId`
12. the pending registration the challenge carried
13. no credential already stored under that id
14. save

`finishAuthentication` consumes an `.anonymous` challenge, checks the type
(`webauthn.get`), origin, looks the credential up, checks `rpIdHash`, user flags, then
verifies the signature against the **stored** key over
`authData ‖ sha256(clientDataJSON)`; a present `userHandle` must equal the stored one;
then the counter rule and the compare-and-set.

the sign-count rule: strictly increasing, **unless** the stored credential is
backup-eligible or backed up (a synced counter is not comparable across authenticators),
or both counts are 0 (a counter-less authenticator). and after the rule passes, the store
must win the CAS — a concurrent assertion that moved the counter first wins, and this one
is refused (`PasskeyError.signCountRegression`) rather than silently overwriting it.

`PasskeyError` cases carry no attacker-controlled string: `challengeRejected`,
`originMismatch(expected:actual:)`, `ceremonyTypeMismatch(expected:actual:)`,
`relyingPartyMismatch`, `userNotPresent`, `userVerificationRequired`,
`malformedAuthenticatorData(String)` (a fixed label, never wire content),
`unsupportedAlgorithm`, `credentialNotFound`, `userHandleMismatch`,
`signCountRegression(stored:received:)`, `credentialAlreadyRegistered`.

results: `PasskeyRegistration { credential, attestationFormat }` and
`PasskeyAssertion { credentialID, identityID, userHandle, userVerified, backedUp, signCount }`.

### 1.8 verifier — `RawP256Verifier`

```swift
public protocol PasskeySignatureVerifier: Sendable {
	func verifyES256(signature: [UInt8], message: [UInt8], key: COSEPublicKey) throws
}
```

the ceremony decides *what* is signed; this protocol only decides whether the signature
holds, so a host can swap in a hardware-backed verifier. the shipped adapter decodes
asn.1 der `SEQUENCE { INTEGER r, INTEGER s }` strictly — two spellings of one signature
would make a replay decision disagree with the verifier, so an indefinite length, a
non-minimal length, a negative scalar, a 33-byte scalar or trailing bytes are refused
rather than repaired — then hashes the message and calls rawdog's prehashed door.

## 2. the security invariants

| # | invariant | check | named test |
|---|---|---|---|
| 1 | challenge freshness | 32 csprng bytes; single consume; ttl 300 s; ceremony kind and binding must match | `beginRegistrationMintsA32ByteChallenge`, `aSecondConsumeReturnsNil`, `anExpiredChallengeConsumesToNil`, `aWrongCeremonyConsumesToNilAndBurnsTheValue`, `aWrongBindingConsumesToNilAndBurnsTheValue`, `finishRegistrationRefusesAReplayedChallenge` |
| 2 | ceremony type | `clientData.type` exactly `webauthn.create` / `webauthn.get` | `finishRegistrationRefusesAWrongCeremonyType`, `finishAuthenticationRefusesAWrongCeremonyType` |
| 3 | origin | exact string match against the configured origin, and `crossOrigin != true` | `finishRegistrationRefusesAWrongOrigin`, `finishRegistrationRefusesACrossOriginClientData`, `finishAuthenticationRefusesAWrongOrigin`, `finishAuthenticationRefusesAWrapperOrigin` |
| 4 | relying party | `rpIdHash == sha256(rpID)` | `finishRegistrationRefusesAWrongRelyingPartyHash`, `finishAuthenticationRefusesAWrongRelyingPartyHash` |
| 5 | presence / verification | `userPresent`; `userVerified` when the policy is `.required` | `finishRegistrationRefusesAMissingUserPresence`, `finishRegistrationRefusesAMissingUserVerification`, `finishAuthenticationRefusesAMissingUserPresence`, `finishAuthenticationRefusesAMissingUserVerification` |
| 6 | signature | verified against the **stored** cose key over `authData ‖ sha256(clientDataJSON)` — the wire never supplies a key | `finishAuthenticationVerifiesTheStoredKeyOverTheSignedMessage`, `verifiesTheNistP256Sha256Vector`, `refusesASignatureWithOneFlippedByte`, `aTamperedAssertionSignatureIsRefused` |
| 7 | credential binding | an assertion `userHandle`, when present, equals the stored credential's | `finishAuthenticationRefusesAUserHandleMismatch`, `finishAuthenticationAcceptsAnAbsentUserHandle` |
| 8 | sign count | strictly increasing unless backup-eligible/backed-up or both 0; then the store CAS must win | `finishAuthenticationRefusesASignCountRegression`, `finishAuthenticationAllowsAZeroCountBackupEligibleCredential`, `finishAuthenticationAllowsAZeroCountPairWithoutBackup`, `finishAuthenticationRefusesWhenTheRecordAssertionLosesTheRace`, `recordAssertionRefusesAStaleExpectedCount` |
| 9 | enrollment binding | a registration challenge issued to session x is refused elsewhere | `finishRegistrationRefusesASessionBindingMismatch`, `anAnonymousRegistrationIsRefusedASessionBoundChallenge` |
| 10 | duplicate credential | a second registration with the same credential id is refused | `finishRegistrationRefusesADuplicateCredential` |
| 11 | bounded parsing | 64 KiB document cap, cbor depth 16, 256 items/container, 8 KiB `clientDataJSON` | `rejectsA64KiBOverflow`, `finishRegistrationRefusesAnOversizedDocument`, `rejectsInputOverEightKiB`, `finishRegistrationRefusesAnOversizedClientDataDocument`, `depthLimit`, `itemsLimit`, `bytesLimit` |
| 12 | inert options | embedded json escapes `<`, so no `</script>` can escape the block | `displayNameWithAClosingScriptTagStaysInert`, `optionsJSONCarriesNoRawLessThan` |
| 13 | no trust in attestation | `fmt` recorded, `attStmt` never verified (see §8) | `finishRegistrationRecordsTheAttestationFormatAndIgnoresItsStatement`, `finishRegistrationRefusesANonMapAttestationStatement` |

tests live in `Tests/WebUIAuthTests/` (`CBORTests`, `COSETests`, `AuthenticatorDataTests`,
`ClientDataTests`, `PasskeyWireTests`, `PasskeyStoreTests`, `PasskeyCeremonyTests`,
`PasskeyViewTests`, `PasskeyTypedIdentityTests`, `P256VectorTests`).

## 3. views and the browser bridge

```swift,illustrative="type-signature excerpt — passkey view and CSRF declarations"
public enum PasskeyRuntime {
	public static let scriptPath = "/ui/passkeys.js"
	public static let scriptTag  = "<script src=\"/ui/passkeys.js\" defer></script>"
}

public enum PasskeyCeremonyMode: String, Sendable { case register, signin }

public enum PasskeyButtonVariant: Sendable, ButtonStyle {
	case primary, secondary, outline, ghost, danger
	public var controlClasses: [ControlClass]   // [.button, .buttonPrimary] etc.
	public var staticClassBytes: StaticString?  // "button button--primary" etc.
}

public struct PasskeyButton<C: PasskeyCeremonyKind>: View {
	public init(
		_ label: String? = nil,
		ceremony: C,
		endpoint: String,
		csrfToken: String? = nil,
		class className: ClassName? = nil,
		variant: PasskeyButtonVariant = .primary,
		testHook: (any TestHook)? = nil
	)

	public init(
		_ label: String? = nil,
		ceremony: C,
		endpoint: String,
		csrf: PasskeyCSRF,
		class className: ClassName? = nil,
		variant: PasskeyButtonVariant = .primary,
		testHook: (any TestHook)? = nil
	)
}

public struct PasskeyAutofill<C: PasskeyCeremonyKind>: View {
	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		csrfToken: String? = nil,
		class className: ClassName? = nil,
		testHook: (any TestHook)? = nil
	)

	public init(
		ceremony: C,
		endpoint: String,
		placeholder: String = "username",
		label: String,
		csrf: PasskeyCSRF? = nil,
		class className: ClassName? = nil,
		testHook: (any TestHook)? = nil
	)
}

public struct PasskeyCSRF: Sendable, Hashable {
	public let scopeName: String
	public let token: String
	public init(token: String, scope: some CSRFScope)
	public static func mint(
		for scope: some CSRFScope,
		secret: String,
		maxAge: Epoch = CSRFProtection.defaultMaxAge,
		now instant: Epoch? = nil
	) throws -> PasskeyCSRF
	public func validate(secret: String, now instant: Epoch? = nil) -> Bool
}

public enum PasskeyField {
	public static let username = FormField<String>("username")
}
```

`RegistrationCeremony` and `AuthenticationCeremony` are the two
`PasskeyCeremonyKind` conformances; the generic parameter selects the webauthn call
(`webauthn.create` / `webauthn.get`), the `data-webui-passkey` value
(`register` / `signin`) and the default label ("Add a passkey" / "Sign in with a passkey").
the attribute value is a typed `mode` property rather than a stringly derivation from
`webauthnType`, so the two cannot drift.

`PasskeyButton` is **single-root**: one wrapping `<div class="webui-passkey">` holds the
options script, the `<button>`, the error paragraph, and the bridge's script tag, in
that order. `PasskeyButtonVariant` is a `ButtonStyle` over the sheet's control tokens:
its `controlClasses` yield `button` plus the variant class (`button--primary`,
`button--secondary`, `button--outline`, `button--ghost`, `button--danger`). the host
`class:` argument is merged after the variant tokens, space-joined into one class token;
`testHook:` emits its `data-testid` on the button. the `csrf:` door takes a scope-paired
`PasskeyCSRF` (and emits `csrf.token`) so the scope travels with the declaration; the
string `csrfToken:` door remains the bare-token door. `PasskeyCSRF.mint(for:secret:maxAge:now:)`
mints the token and pairs it with its scope in one step, and `validate(secret:now:)`
checks the pair with `CSRFProtection`'s constant-time compare.

`PasskeyAutofill` has two doors, both **single-root**: one wrapping `<div class="passkey-autofill">`
root (styled `display: contents`, so the wrapper is layout-neutral) holds the inert options
script, the control, the error paragraph, and the bridge's script tag, in that order. the caller
`class:` merges after `passkey-autofill`, and `testHook:` lands on the root as `data-testid`.
the bare door is the input-only control: no label, no `name`, a bare `csrfToken:` string. the
labelled door pairs a visible `<label for>` and the input through one declaration-site
`ElementID`, posts the typed `PasskeyField.username` wire name (`username`), and takes a csrf
token only as a scope-paired `PasskeyCSRF?`. the labelled error paragraph's token is
`fieldID.token.child("error")`; the bare door mints its error token from the options id.

the options block id is `webui-passkey-` + the first eight hex digits of
`sha256(optionsJSON)` + the control kind (`button` / `autofill`): stable across renders
(the bytes are the ceremony's) and unique per ceremony (the challenge inside them is), so
a re-render patches by id instead of duplicating the block, and a page that renders a
button *and* an autofill field over one ceremony emits two distinct ids. the options
block is an inert `<script type="application/json" id="…">` whose json has every `<`
written as `\u003c`, so a display name containing a closing script tag cannot terminate
it. the error paragraph is `<p id="<error token>" class="webui-passkey-error" role="alert" hidden>`
and both controls point at it with `aria-describedby`. the bridge's script tag is emitted
per control (the bridge no-ops on a second include); for the button it sits inside the
root, and for the autofill it is the root's last child (inside the same wrapper).

both controls share the same data attributes, in the pinned order: `data-endpoint`,
`data-options`, `data-csrf` (only when given), then the button's `class` and
`data-testid` where present, then `aria-describedby`. the button leads with `type="button"`
and `data-webui-passkey="<mode>"`; the autofill leads with `type="text"`,
`autocomplete="username webauthn"`, `placeholder`, and
`data-webui-passkey-autofill="<mode>"`, and the labelled door prepends `id="<fieldID>"`
and `name="username"`. the passkey classes (`webui-passkey`, `webui-passkey-error`) are
internal host styling hooks, not design-system sheet selectors.

### the bridge contract — `Sources/WebUIAuth/Assets/passkeys.js`

one external same-origin script, no nonce: it boots once (`window.__webuiPasskeyBridge`)
and is a no-op on a second include, which is why the tag can be emitted per control.
the framework's default content security policy names `'self'` (`Sources/WebUI/ClientBoot.swift`),
which an external same-origin script satisfies; a host that restates the policy must
keep `'self'`.

| selector | attribute carrying the options id | action |
|---|---|---|
| `[data-webui-passkey]` | `data-options` | click → `navigator.credentials.create` (`register`) or `.get` (`signin`) |
| `[data-webui-passkey-autofill]` | `data-options` | `focusin` → `navigator.credentials.get({ …, mediation: 'conditional' })` (a per-field busy flag re-arms once the previous request settles) |

both carry `data-endpoint`, an optional `data-csrf` and `aria-describedby="<id>"`.
on success the bridge serializes the credential to the `toJSON()` shape and POSTs it:

- `content-type: application/json`, `credentials: 'same-origin'`
- `x-csrf-token: <data-csrf>` when the attribute is present
- the answer is `{ "ok": true, "redirect": "/…" }` → `location.assign`, or a non-2xx /
  `{ "ok": false, "error": "…" }` → the `role="alert"` paragraph next to the control is
  filled and revealed

degrade path: when `window.PublicKeyCredential` is undefined every control is hidden and
the script returns — the password form is untouched. a conditional-mediation
`NotAllowedError` / `AbortError` is silent (that is the browser's own "no match", not a
failure to report); every other `DOMException` name maps to one fixed sentence
(`describe(name)`), never to the browser's text.

there is no cbor or signature work in the page: the bridge converts base64url to
`ArrayBuffer`, calls the browser api, base64urls the answer back, and POSTs it.

## 4. host integration

four things, once and twice: construct the relying party, register the asset, serve one
`GET` that mints a ceremony and one `POST` that finishes it.

```swift,illustrative="host setup excerpt — server config and clock supplied by the host"
import WebUIAuth

// once, at construction: a mismatch here is a startup error, not a surprise the
// first browser discovers. the origin is derived from the host and port this
// process serves on, so the two cannot disagree by accident.
let passkeyCredentials = InMemoryPasskeyCredentialStore()
let passkeyChallenges  = InMemoryPasskeyChallengeStore(now: { Epoch(Date().timeIntervalSince1970) })
let passkeys = try PasskeyRelyingParty(
	rpID: "localhost",                            // a registrable domain — never an ip (§5)
	rpName: "WebUI Auth Demo",
	origin: "http://localhost:9091",              // the exact string the browser serializes
	credentials: passkeyCredentials,
	challenges: passkeyChallenges,
	verifier: RawP256Verifier(),
	userVerification: .required,
	now: { Epoch(Date().timeIntervalSince1970) }
)

// once, at server config: the views emit the tag; this is where the bytes are served.
config.assets.append(WebUIAsset(PasskeysJS.self, path: PasskeyRuntime.scriptPath).registration)
```

csrf tokens are scoped: the demo declares `enum AuthCSRF: String, CSRFScope` with
`.passkeyLogin = "passkey-login"` and `.passkeyEnroll = "passkey-enroll"`, mints with
`CSRFProtection.token(for: AuthCSRF.passkeyEnroll, secret: secret)`, and validates with
the typed door `CSRFProtection.validate(csrf, for: AuthCSRF.passkeyEnroll, secret: secret)`
(or with `PasskeyCSRF`'s paired `validate(secret:)`). enrollment (`GET` mints, `POST`
finishes; the session is both the binding and the budget key, so a challenge minted for
one session cannot be finished from another). the handlers below are the demo's, trimmed
— `passkeyRefused`, `json`, `passkeyUnavailable`, `tooMany` and `passkeySettingsScreen`
are host-side helpers (`Sources/WebUIExample/AuthDemo.swift`, `PasskeyPages.swift`):

```swift,illustrative="route-handler excerpt — host resolver and helpers omitted"
Route.get("/settings/passkeys") { request in
	guard let auth = try? await resolver.principal(for: request) else {
		return HTTPResponse(status: .redirect, body: .redirect(to: "/login"))
	}
	let identityID = auth.identity?.subjectID ?? SubjectID(auth.session.identityID)
	guard let user = try? PasskeyUser(id: PasskeyUser.handle(for: identityID.rawValue),
	                                  name: identityID.rawValue, displayName: identityID.rawValue),
	      let csrf = try? CSRFProtection.token(for: AuthCSRF.passkeyEnroll, secret: secret)
	else { return passkeyUnavailable }
	let ceremony = try await passkeys.beginRegistration(
		for: user, identityID: identityID.rawValue,
		budgetKey: Base64.encodeURL(auth.session.id),
		binding: .session(auth.session.id)
	)
	return HTTPResponse(.trusted(passkeySettingsScreen(
		identityID: identityID, ceremony: ceremony, csrfToken: csrf
	)))
}

Route.post("/me/passkeys/finish") { request in
	guard let auth = try? await resolver.principal(for: request) else {
		return HTTPResponse(status: .redirect, body: .redirect(to: "/login"))
	}
	guard case .bytes(let body) = request.body else { return passkeyRefused(400) }
	guard let csrf = request.header("x-csrf-token"),
	      CSRFProtection.validate(csrf, for: AuthCSRF.passkeyEnroll, secret: secret)
	else { return passkeyRefused(403) }
	guard let response = try? RegistrationResponse(json: body) else { return passkeyRefused(400) }
	do {
		_ = try await passkeys.finishRegistration(response, binding: .session(auth.session.id))
	} catch {
		return passkeyRefused(400)             // one body for every refusal
	}
	return json(["ok": .bool(true), "redirect": .string("/settings/passkeys")])
}
```

sign-in has no principal yet, so its csrf token is the login page's (`.passkeyLogin`), and
the session is minted by the same helper the password path uses — no passkey type ever
mints a cookie:

```swift,illustrative="route-handler excerpt — host helpers omitted"
Route.post("/auth/passkey/finish") { request in
	guard let csrf = request.header("x-csrf-token"),
	      CSRFProtection.validate(csrf, for: AuthCSRF.passkeyLogin, secret: secret)
	else { return passkeyRefused(403) }
	guard case .bytes(let body) = request.body,
	      let response = try? AssertionResponse(json: body)
	else { return passkeyRefused(400) }
	let assertion: PasskeyAssertion
	do { assertion = try await passkeys.finishAuthentication(response) }
	catch { return passkeyRefused(400) }
	guard let cookie = await mintSession(identityID: SubjectID(assertion.identityID)) else {
		return passkeyRefused(400)
	}
	return json(["ok": .bool(true), "redirect": .string("/")], cookies: [cookie])
}
```

the two controls, over an authentication ceremony:

```swift,illustrative="usage excerpt — ceremony and csrf minted above"
PasskeyButton(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrf)
PasskeyAutofill(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrf)
```

and the styled, typed-csrf doors:

```swift,illustrative="usage excerpt — ceremony and secret minted above"
let csrf = try PasskeyCSRF.mint(for: AuthCSRF.passkeyEnroll, secret: secret)
PasskeyButton(ceremony: ceremony, endpoint: "/me/passkeys/finish",
              csrf: csrf, class: ClassName(PasskeyClass.loginPasskey),
              variant: .secondary, testHook: PasskeyHook.loginBlock)
PasskeyAutofill(ceremony: ceremony, endpoint: "/auth/passkey/finish",
                label: "username", csrf: csrf)
```

policy that stays in the host, deliberately: the csrf token's scope and lifetime, the
challenge budget key (session id for enrollment, an ip or render key for sign-in), the
throttle in front of the mint route, and the redirect the bridge follows. the demo is the
reference (`Sources/WebUIExample/PasskeyPages.swift` + `AuthDemo.swift` + `main.swift`).

a `PasskeyStoreError.outstandingBudgetExceeded` at the mint is a normal refusal — the
demo answers 429 and leaves the password form usable. an entropy failure while minting a
csrf token should drop the controls, not the page (`passkeyLogin()` returns nil).

## 5. the rp id rule (measured at P5 and P7)

**an rp id is a registrable domain, never an ip literal.** chromium refuses `127.0.0.1`
as `rp.id` and as an origin host — `SecurityError: This is an invalid domain.` — and a
page reached at `http://127.0.0.1:<port>` cannot run a ceremony at all. loopback is
still a secure context, so serve the demo from **`http://localhost:<port>` and use rpID
`localhost`**; `origin` must name the same host and the real port, because the ceremony
compares it byte for byte against what the browser serializes.

```
works:               serve http://localhost:9091   rpID "localhost"   origin "http://localhost:9091"
refused at init:     serve http://127.0.0.1:9091   rpID "localhost"   origin "http://127.0.0.1:9091"
                     (PasskeyConfigurationError.originHostMismatch: the origin host is not the rp id)
refused by browser:  rpID "127.0.0.1" — even when the origin names the same ip,
                     `SecurityError: This is an invalid domain.` / "not a registrable domain suffix"
```

`PasskeyRelyingParty` refuses the second shape at construction; the browser refuses an ip
literal even when the origin and the rp id agree, which is why no configuration makes an
ip rp id work. `swift run WebUIExample --auth` takes `--passkey-rp-id` (default `localhost`)
and derives the origin from the host it serves on, so the two cannot disagree by accident.

## 6. verification gates

```bash
swift build                                                       # the module compiles into every product
swift test --filter P256VectorTests                               # real es256 over RAW_p256 + the committed fixtures
node designer/passkey-fixtures.mjs --check                        # re-runs chromium, verifies the committed bytes
node designer/passkey-smoke.mjs                                   # 19 checks, headless chromium + a virtual authenticator
```

- `P256VectorTests` (14 tests) checks the nist p-256/sha-256 vector, one flipped byte, a
  swapped key, der edge shapes, and the two committed fixtures end to end
  (`registrationFixtureVerifiesAndStoresTheCredential`,
  `assertionFixtureVerifiesAgainstTheStoredCredential`).
- `passkey-fixtures.mjs --check` serves one page from `http://localhost:9096`, adds a CDP
  virtual authenticator, runs `create` then `get`, and verifies the committed assertion
  signature against the jwk node derives from the authenticator's pkcs#8 key — never from
  the attestation object. no fixtures are written in `--check`.
- `passkey-smoke.mjs` builds, boots `WebUIExample --auth` on :9094, adds a virtual
  authenticator, enrolls, then signs in twice (proving the challenge is replay-free and
  the counter advanced), and asserts the password path still works, both login controls
  render, the page had no uncaught errors, no console errors and no 429. it prints
  `PASSKEY SMOKE PASS (19 checks)` and exits non-zero on any failure.
- `swift test` also runs the frozen-surface gate, which pins `WebUIAuth`'s public surface
  in `Documentation/frozen-surface.symbols` like every other product.

## 7. the demo

`swift run WebUIExample --auth` (login-gated demo on :9091, `admin` / `password`) enrolls a
passkey at `/settings/passkeys` and signs in with one from `/login`. its stores are
in-memory: a restart forgets every credential. visit it at `http://localhost:9091`, not
`http://127.0.0.1:9091`.

## 8. what is deliberately not shipped

- **attestation trust.** the ceremony requests `attestation: "none"`, records `fmt` and
  `aaguid` as diagnostics, and never verifies or trusts `attStmt`. passkeys are synced
  credentials; for consumer login, attestation adds a large verification surface with no
  useful trust signal, and platform formats differ per vendor. flipping this to "reject
  any `fmt != "none"`" is a one-guard change plus a test, not a redesign.
- **rs256 and legacy security keys.** `pubKeyCredParams` is `[-7]` and `COSEAlgorithm`
  has one case. the enum and the verifier seam leave room; the ceremony does not pretend
  to support more.
- **persistent credential storage.** lmdb (or any database) is not a dependency of this
  module. the two store protocols are the seam; a persistent store is a later, separately
  gated target.
- **route-level sugar.** there is no `Route.passkey(...)`. a host composes the mint and
  the finish route, so capacity, csrf, throttling and redirect policy stay visible in the
  host — the same philosophy as the admission seam.
- **a client-side ceremony.** the bridge does not parse cbor, verify signatures, or hold
  a key: the browser api does the ceremony, the server decides. `PasskeyViews` ships no
  inline script, so the default `script-src 'self'` policy is enough.
- **`AuthContext` wiring in the server.** `AuthContext.current` is a task-local a host may
  bind; the server does not bind it around authenticated renders — the framework passes
  the principal as a value (`PageRequest.principal`, `AuthenticatedHost`'s render). see
  `Sources/WebUIAuth/AuthContext.swift`.

## 9. related reading

- `Documentation/ARCHITECTURE.md` — the security table, one row for passkeys.
- `Documentation/AUTH_SESSIONS.md` — the cookie/session half a passkey sign-in mints into.
- `Sources/WebUIAuth/PasskeyViews.swift` — the views, markup helpers, `PasskeyCSRF`, and
  `PasskeyButtonVariant`.
- `Tests/WebUIAuthTests/Fixtures/README.md` — how the committed webauthn fixtures were
  generated and how to regenerate them.
