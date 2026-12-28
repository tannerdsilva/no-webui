import Testing
import WebUI
@testable import WebUIAuth

// `PasskeyAutofill` renders one root `<div class="passkey-autofill">` around
// every sibling (options block, label/input/error, runtime script) — the same
// single-root contract `PasskeyButton` keeps with `webui-passkey` — the root
// carries the caller's class, and the opt-in `data-testid` hook lands on the
// `<input>` (the root is `display: contents`).

private enum RootHook: String, TestHook {
	case autofill = "passkey-autofill-root"
}

private struct HostileHook: TestHook {
	let testID: String
}

private func authenticationCeremony() -> AuthenticationCeremony {
	AuthenticationCeremony(
		options: AuthenticationOptions(challenge: [0xAA, 0xBB], rpID: "example.com")
	)
}

private func occurrences(of needle: String, in haystack: String) -> Int {
	haystack.components(separatedBy: needle).count - 1
}

/// the opening tag of the first element named `name`.
private func openingTag(_ name: String, in html: String) -> String? {
	guard let start = html.range(of: "<" + name + " ") else { return nil }
	let rest = html[start.lowerBound...]
	guard let end = rest.firstIndex(of: ">") else { return nil }
	return String(rest[...end])
}

private func attribute(_ name: String, in tag: String) -> String? {
	let needle = name + "=\""
	guard let start = tag.range(of: needle) else { return nil }
	let rest = tag[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

@Suite("PasskeyAutofill single root")
struct PasskeyAutofillRootTests {

	@Test("the bare door is one passkey-autofill root around every sibling")
	func bareDoorHasSingleRoot() {
		let ceremony = authenticationCeremony()
		let optionsID = PasskeyMarkup.optionsID(for: ceremony.optionsJSON, kind: "autofill")
		let errorID = PasskeyMarkup.errorToken(for: optionsID).domID
		let children = "<script type=\"application/json\" id=\"\(optionsID)\">\(ceremony.optionsJSON)</script>"
			// the bare door ships the placeholder as the input's accessible
			// name (M-F8b): an anonymous sign-in form never renders an unnamed
			// input, so the bare bytes carry `aria-label` after the placeholder.
			+ "<input type=\"text\" autocomplete=\"username webauthn\" placeholder=\"username\" aria-label=\"username\""
			+ " data-webui-passkey-autofill=\"signin\" data-endpoint=\"/login/passkey/finish\""
			+ " data-options=\"\(optionsID)\" aria-describedby=\"\(errorID)\">"
			+ "<p id=\"\(errorID)\" class=\"webui-passkey-error\" role=\"alert\" hidden></p>"
			+ PasskeyRuntime.scriptTag
		let rendered = PasskeyAutofill(ceremony: ceremony, endpoint: "/login/passkey/finish").markup.html

		#expect(rendered == "<div class=\"passkey-autofill\">" + children + "</div>", "got: \(rendered)")
		#expect(occurrences(of: "<div class=\"passkey-autofill\">", in: rendered) == 1)
		#expect(rendered.hasSuffix(PasskeyRuntime.scriptTag + "</div>"))
	}

	@Test("the labelled door puts the label, input, error and scripts inside the one root")
	func labelledDoorHasSingleRoot() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			label: "Username"
		).markup.html
		#expect(rendered.hasPrefix("<div class=\"passkey-autofill\">"), "got: \(rendered)")
		#expect(rendered.hasSuffix("</div>"))
		#expect(occurrences(of: "<div class=\"passkey-autofill\">", in: rendered) == 1)
		let label = try #require(openingTag("label", in: rendered))
		let input = try #require(openingTag("input", in: rendered))
		#expect(attribute("for", in: label) == attribute("id", in: input))
		#expect(attribute("name", in: input) == "username")
		#expect(rendered.contains("class=\"webui-passkey-error\""))
		#expect(occurrences(of: PasskeyRuntime.scriptTag, in: rendered) == 1)
		// the root closes last: every child sits between the root's open tag and it.
		#expect(rendered.contains(PasskeyRuntime.scriptTag + "</div>"))
	}

	@Test("a caller class merges after passkey-autofill on the root")
	func callerClassMerges() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			class: "host-auth"
		).markup.html
		let root = try #require(openingTag("div", in: rendered))
		#expect(attribute("class", in: root) == "passkey-autofill host-auth")
		#expect(rendered.hasPrefix("<div class=\"passkey-autofill host-auth\">"))
		// the class lands only on the root, never on a child.
		#expect(occurrences(of: "host-auth", in: rendered) == 1)
	}

	@Test("a testHook lands on the input as the one data-testid, never on the root")
	func testHookOnInput() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			testHook: RootHook.autofill
		).markup.html
		let root = try #require(openingTag("div", in: rendered))
		let input = try #require(openingTag("input", in: rendered))
		#expect(attribute("data-testid", in: root) == nil)
		#expect(root.hasPrefix("<div class=\"passkey-autofill\">"))
		#expect(attribute("data-testid", in: input) == RootHook.autofill.rawValue)
		#expect(occurrences(of: "data-testid", in: rendered) == 1)
		// the hook sits between the data attributes and aria-describedby.
		let optionsAt = try #require(input.range(of: "data-options=\"")).lowerBound
		let hookAt = try #require(input.range(of: "data-testid=\"")).lowerBound
		let describedAt = try #require(input.range(of: "aria-describedby=\"")).lowerBound
		#expect(optionsAt < hookAt)
		#expect(hookAt < describedAt)
	}

	@Test("the labelled door's testHook lands on the labelled input")
	func labelledTestHookOnInput() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			label: "Username",
			testHook: RootHook.autofill
		).markup.html
		let root = try #require(openingTag("div", in: rendered))
		let input = try #require(openingTag("input", in: rendered))
		#expect(attribute("data-testid", in: root) == nil)
		#expect(attribute("data-testid", in: input) == RootHook.autofill.rawValue)
		#expect(occurrences(of: "data-testid", in: rendered) == 1)
	}

	@Test("a hostile caller class and hook escape inside the root")
	func hostileClassAndHookEscape() throws {
		let rendered = PasskeyAutofill(
			ceremony: authenticationCeremony(),
			endpoint: "/x",
			class: "host\"<x>&'",
			testHook: HostileHook(testID: "hook\"<&'")
		).markup.html
		#expect(rendered.contains("class=\"passkey-autofill host&quot;&lt;x&gt;&amp;&#39;\""), "got: \(rendered)")
		#expect(rendered.contains("data-testid=\"hook&quot;&lt;&amp;&#39;\""), "got: \(rendered)")
		#expect(!rendered.contains("host\"<x>&'"))
	}

	@Test("PasskeyButton keeps its own webui-passkey root")
	func buttonRootUnchanged() {
		let ceremony = AuthenticationCeremony(
			options: AuthenticationOptions(challenge: [0xAA, 0xBB], rpID: "example.com")
		)
		let rendered = PasskeyButton(ceremony: ceremony, endpoint: "/x").markup.html
		#expect(rendered.hasPrefix("<div class=\"webui-passkey\">"))
		#expect(!rendered.contains("passkey-autofill"))
	}
}
