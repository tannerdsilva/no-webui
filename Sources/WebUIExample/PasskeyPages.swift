import WebUI
import WebUIDesignSystem
import WebUIAuth

// MARK: - the passkey blocks
//
// two screens carry passkey controls: the public login card and the
// authenticated enrollment page. both are pure functions of a ceremony and a
// csrf token, like every other page here — the browser half is the bridge's.

// MARK: - PasskeyClass

/// the passkey screens' own class tokens.
///
/// the design sheet declares neither and ``LoginLayout`` styles neither: they
/// are markup hooks — so they stay named strings instead of rules, and no css
/// nobody wrote ships with them.
enum PasskeyClass: String, Sendable, CSSClass {
	/// the login card's passkey block.
	case loginPasskey = "login__passkey"
	/// the enrollment page's way back to the dashboard.
	case loginBack = "login__back"
}

/// the readable `data-testid` names the passkey gate addresses.
///
/// the login card's passkey block and the enrollment page's back link are both
/// selected by a gate, so each carries a hook beside its opaque class.
enum PasskeyHook: String, TestHook {
	/// the login card's passkey block.
	case loginBlock = "login-passkey"
	/// the enrollment page's way back to the dashboard.
	case back = "passkey-back"
}

/// the login card's passkey block: the button and the conditional-ui field,
/// both posting an assertion to the same finish route.
///
/// the two controls share one ceremony, so they embed the same options block
/// and a browser that fills either one answers with the same assertion.
struct PasskeyLoginControls: View {
	let ceremony: AuthenticationCeremony
	/// the token the bridge echoes back as `x-csrf-token`.
	let csrfToken: String

	func render(into buffer: inout HTMLBuffer) {
		Div(class: ClassName(PasskeyClass.loginPasskey)) {
			PasskeyButton(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrfToken)
			PasskeyAutofill(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrfToken)
		}.render(into: &buffer)
	}
}

/// the authenticated enrollment page: one explanation, one button, and a way
/// back. deliberately plain — the demo's point is the ceremony, not a sheet.
func passkeySettingsScreen(
	identityID: SubjectID,
	ceremony: RegistrationCeremony,
	csrfToken: String
) -> String {
	let body = Div {
		Div {
			Heading("Passkeys", level: .h1)
				.styled(LoginLayout.cardHeading)
			Paragraph("signed in as \(identityID).")
			Paragraph("a passkey signs this browser in without the password: the private key stays in the authenticator, and the server only ever sees a public key.")
			PasskeyButton(ceremony: ceremony, endpoint: "/me/passkeys/finish", csrfToken: csrfToken)
			Div(class: ClassName(PasskeyClass.loginBack)) {
				Link("back to the dashboard", href: "/")
			}
			.testHook(PasskeyHook.back)
		}
		.styled(LoginLayout.card)
	}
	.styled(LoginLayout.page)
	.styleScope(LoginLayout.self)
	return WebUIDocument(
		body: body,
		title: "Passkeys",
		contentSecurityPolicy: AuthPagePolicy.form,
		includeRuntime: false
	).markup.html
}
