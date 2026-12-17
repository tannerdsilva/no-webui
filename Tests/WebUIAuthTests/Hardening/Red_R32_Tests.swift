import Testing
import WebUI
@testable import WebUIAuth

// red-first reproducer for opportunity `passkey-button-consumer-surface` at base `bb63333`.
// `PasskeyButton.body` emits four sibling roots (options script, button, error
// paragraph, runtime script), so the markup has no single wrapping root a host
// can class or attach a test hook to. the contract (C7 §1.9) pins one root:
// `<div class="webui-passkey">…</div>` wrapping all four parts in order.

private func registrationCeremony() -> RegistrationCeremony {
	RegistrationCeremony(
		options: RegistrationOptions(
			relyingPartyID: "example.com",
			relyingPartyName: "Example",
			userID: [0x01, 0x02],
			userName: "user@example.com",
			userDisplayName: "Ada Lovelace",
			challenge: [0xAA, 0xBB]
		)
	)
}

/// counts elements opened at depth zero, so a multi-root body reads as four and
/// the desired single-root body reads as one.
private func topLevelElementCount(_ html: String) -> Int {
	let characters = Array(html)
	var depth = 0
	var count = 0
	var i = 0
	while i < characters.count {
		guard characters[i] == "<" else {
			i += 1
			continue
		}
		var j = i + 1
		while j < characters.count && characters[j] != ">" { j += 1 }
		guard j < characters.count else { break }
		let tag = String(characters[(i + 1)..<j])
		if tag.hasPrefix("/") {
			depth = depth > 0 ? depth - 1 : 0
		} else if !tag.hasPrefix("!") && !tag.hasPrefix("?") {
			if depth == 0 { count += 1 }
			if !tag.hasSuffix("/") { depth += 1 }
		}
		i = j + 1
	}
	return count
}

@Suite("HardeningRedR32Tests")
struct HardeningRedR32Tests {

	@Test("PasskeyButton renders a single wrapping webui-passkey root")
	func rendersSingleWrappingRoot() {
		let rendered = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/me/passkeys/finish")
			.markup.html
		#expect(rendered.hasPrefix("<div class=\"webui-passkey\">"))
		#expect(rendered.hasSuffix("</div>"))
	}

	@Test("PasskeyButton markup has one top-level element")
	func markupHasOneTopLevelElement() {
		let rendered = PasskeyButton(ceremony: registrationCeremony(), endpoint: "/me/passkeys/finish")
			.markup.html
		#expect(topLevelElementCount(rendered) == 1)
	}
}
