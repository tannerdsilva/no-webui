import Testing
import WebUIWire

// MARK: - TypedIdentityAndFormTests
//
// the wire leaf's typed identity (DOMTarget / AnchorTarget), form fields,
// csp renderer and fragment patches. every assertion is pinned against a
// literal or an exact string: the mint and the canonical order are contracts,
// not implementation details.

/// a raw-value dom target the way a page declares one — the conditional
/// protocol extension must witness `idToken` with no extra member.
///
/// the declaration is deprecated on purpose: the case below pins the raw-value
/// mint (`i-n2rfb1bp` for the seed `main`), which stays a wire contract for as
/// long as the door exists, and a pin of a deprecated door reads as one.
@available(*, deprecated, message: "pins the raw-value enum door: its mint stays a wire contract until 12.0")
private enum FixtureRegion: String, DOMTarget {
	case main
	case sidebar
}

@Suite("TypedIdentityAndForm")
struct TypedIdentityAndFormTests {
	// MARK: - DOMTarget

	@Test("minting is deterministic and pins its literal")
	func mintingIsDeterministic() {
		let first = MintedDOMTarget("hero")
		let second = MintedDOMTarget("hero")
		#expect(first.idToken == second.idToken)
		#expect(first.idToken == "i-3u9q06ya")
		#expect(first.seed == "hero")
	}

	@Test("the minted token is i- plus eight base36 characters")
	func mintedTokenShape() {
		let token = MintedDOMTarget("hero").idToken
		#expect(token.hasPrefix("i-"))
		#expect(token.count == 10)
		let suffix = String(token.dropFirst(2))
		let alphabet = "0123456789abcdefghijklmnopqrstuvwxyz"
		#expect(suffix.count == 8)
		#expect(suffix.allSatisfy { alphabet.contains($0) })
	}

	@Test("two different seeds mint different tokens")
	func mintingSeparatesSeeds() {
		let seeds = ["hero", "footer", "sidebar", "main", "0", "1", ""]
		let tokens = Set(seeds.map { MintedDOMTarget($0).idToken })
		#expect(tokens.count == seeds.count)
		#expect(MintedDOMTarget("hero").idToken != MintedDOMTarget("main").idToken)
	}

	@Test("a string raw-value enum mints through the default extension")
	@available(*, deprecated, message: "pins the raw-value enum door's mint")
	func rawValueEnumMinting() {
		#expect(FixtureRegion.main.idToken == "i-n2rfb1bp")
		#expect(FixtureRegion.main.idToken == FixtureRegion.main.idToken)
		#expect(FixtureRegion.main.idToken != FixtureRegion.sidebar.idToken)
	}

	@Test("anchor targets pass the slug through unabridged")
	func anchorSlugPassthrough() {
		let anchor = AnchorTarget("typography")
		#expect(anchor.fragmentSlug == "typography")
		#expect(anchor.idToken == "typography")
		#expect(anchor == AnchorTarget("typography"))
		#expect(anchor != AnchorTarget("footer"))
	}

	// MARK: - FormField

	@Test("string form fields round-trip posted text")
	func stringFieldRoundTrip() {
		let field = FormField<String>("title")
		#expect(field.wireName == "title")
		#expect(field.inputKind == .text)
		#expect(field.decode("hello") == "hello")
		#expect(field.decode("") == "")
		#expect(field.decode("ünïcødé") == "ünïcødé")
	}

	@Test("int form fields decode and reject malformed text")
	func intFieldRoundTrip() {
		let field = FormField<Int>("count")
		#expect(field.inputKind == .number)
		#expect(field.decode("42") == 42)
		#expect(field.decode("-7") == -7)
		#expect(field.decode("abc") == nil)
		#expect(field.decode("4.2") == nil)
		#expect(field.decode("") == nil)
	}

	@Test("bool form fields take the browser spellings")
	func boolFieldDecode() {
		let field = FormField<Bool>("enabled")
		#expect(field.inputKind == .checkbox)
		for raw in ["true", "1", "on", "yes", "TRUE"] {
			#expect(field.decode(raw) == true)
		}
		for raw in ["false", "0", "off", "no"] {
			#expect(field.decode(raw) == false)
		}
		#expect(field.decode("maybe") == nil)
	}

	@Test("password fields round-trip and reject an empty entry")
	func passwordFieldRoundTrip() {
		let field = FormField<Password>("secret")
		#expect(field.inputKind == .password)
		#expect(field.decode("hunter2")?.secret == "hunter2")
		#expect(field.decode("") == nil)
		#expect(field.decode("a\nb") == nil)
		#expect(Password("hunter2")?.description == "Password(redacted)")
	}

	@Test("email fields validate and reject malformed input")
	func emailFieldValidation() {
		let field = FormField<EmailAddress>("email")
		#expect(field.inputKind == .email)
		#expect(EmailAddress("nope") == nil)
		#expect(field.decode("nope") == nil)
		#expect(field.decode("person@example") == nil)
		#expect(field.decode("person@example.com")?.rawValue == "person@example.com")
	}

	@Test("form vocabulary carries its wire spellings")
	func formVocabulary() {
		#expect(FormEncoding.urlencoded.rawValue == "application/x-www-form-urlencoded")
		#expect(FormEncoding.multipart.rawValue == "multipart/form-data")
		#expect(FormEncoding.plainText.rawValue == "text/plain")
		#expect(MIMEType.png.rawValue == "image/png")
		#expect(MIMEType.pdf.rawValue == "application/pdf")
		#expect(InputKind.text.rawValue == "text")
		#expect(InputKind.textarea.rawValue == "textarea")
	}

	@Test("a field decodes out of a parsed form by its wire name")
	func formFieldDecodesOutOfFormValues() {
		let values = FormValues(["count": ["7"]])
		#expect(FormField<Int>("count").decode(values) == 7)
		#expect(FormField<Int>("missing").decode(values) == nil)
		#expect(FormField<String>("count").decode(values) == "7")
	}

	// MARK: - ContentSecurityPolicy

	@Test("csp renders directives in canonical order regardless of insertion order")
	func cspCanonicalOrder() {
		var policy = ContentSecurityPolicy()
		policy[.formAction] = [.selfSource]
		policy[.scriptSrc] = [.selfSource]
		policy[.defaultSrc] = [.selfSource]
		policy[.imgSrc] = [.selfSource, .scheme("data:")]
		#expect(
			policy.render()
				== "default-src 'self'; script-src 'self'; img-src 'self' data:; form-action 'self'"
		)
	}

	@Test("csp injects the nonce into script-src, creating it when absent")
	func cspNonceInjection() {
		let full = ContentSecurityPolicy([.defaultSrc: [.selfSource], .scriptSrc: [.selfSource]])
		#expect(
			full.render(nonce: "abc123")
				== "default-src 'self'; script-src 'self' 'nonce-abc123'"
		)
		let bare = ContentSecurityPolicy([.defaultSrc: [.selfSource]])
		#expect(bare.render(nonce: "abc123") == "default-src 'self'; script-src 'nonce-abc123'")
		#expect(bare.render() == "default-src 'self'")
	}

	@Test("csp keeps a valueless upgrade-insecure-requests and drops empty fetch directives")
	func cspValuelessDirective() {
		let policy = ContentSecurityPolicy([
			.defaultSrc: [.selfSource],
			.upgradeInsecureRequests: [],
			.objectSrc: [],
		])
		#expect(policy.render() == "default-src 'self'; upgrade-insecure-requests")
		#expect(policy.isEmpty == false)
		#expect(ContentSecurityPolicy().isEmpty)
	}

	// MARK: - FragmentPatch

	@Test("every fragment patch case constructs and carries its target")
	func fragmentPatchConstructors() {
		let target = AnchorTarget("panel")
		let empty = ViewNode.empty

		let replace = FragmentPatch.replace(targetToken: target.idToken, content: empty)
		let morph = FragmentPatch.morph(targetToken: target.idToken, content: empty, transition: true)
		let append = FragmentPatch.append(targetToken: target.idToken, content: empty, before: "row-2")
		let text = FragmentPatch.text(targetToken: target.idToken, value: "done")
		let remove = FragmentPatch.remove(targetToken: target.idToken)

		for patch in [replace, morph, append, text, remove] {
			#expect(patch.targetToken == "panel")
		}

		if case .replace(let carried, let content, let transition) = replace {
			#expect(carried == target.idToken)
			#expect(content.isEmpty)
			#expect(transition == nil)
		} else {
			Issue.record("replace did not carry its target and content")
		}

		if case .append(let carried, let content, let before, _) = append {
			#expect(carried == target.idToken)
			#expect(content.isEmpty)
			#expect(before == "row-2")
		} else {
			Issue.record("append did not carry its target and content")
		}

		if case .text(let carried, let value, _) = text {
			#expect(carried == target.idToken)
			#expect(value == "done")
		} else {
			Issue.record("text did not carry its target and value")
		}
	}

	@Test("fragment patch content comes from a view-builder block")
	func fragmentPatchBuilder() {
		let patch = FragmentPatch.replace(AnchorTarget("panel")) {
			ViewNode.empty
		}
		if case .replace(let target, let content, _) = patch {
			#expect(target == "panel")
			#expect(content.isEmpty)
		} else {
			Issue.record("the builder did not make a replace patch")
		}
	}
}
