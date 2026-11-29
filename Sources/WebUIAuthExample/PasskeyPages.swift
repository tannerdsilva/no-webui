import WebUI
import WebUIDesignSystem
import WebUIPasskey

// MARK: - the passkey blocks
//
// two screens carry passkey controls: the public login card and the
// authenticated enrollment page. both are pure functions of a ceremony and a
// csrf token, like every other page here — the browser half is the bridge's.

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
		Div(class: "login__passkey") {
			PasskeyButton(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrfToken)
			PasskeyAutofill(ceremony: ceremony, endpoint: "/auth/passkey/finish", csrfToken: csrfToken)
		}.render(into: &buffer)
	}
}

/// the authenticated enrollment page: one explanation, one button, and a way
/// back. deliberately plain — the demo's point is the ceremony, not a sheet.
func passkeySettingsScreen(
	identityID: String,
	ceremony: RegistrationCeremony,
	csrfToken: String
) -> String {
	let body = Div(class: "login") {
		Div(class: "login__card") {
			Heading("Passkeys", level: .h1)
			Paragraph("signed in as \(identityID).")
			Paragraph("a passkey signs this browser in without the password: the private key stays in the authenticator, and the server only ever sees a public key.")
			PasskeyButton(ceremony: ceremony, endpoint: "/me/passkeys/finish", csrfToken: csrfToken)
			Div(class: "login__back") {
				Link("back to the dashboard", href: "/")
			}
		}
	}
	return WebUIDocument(
		title: "Passkeys",
		body: body.markup,
		includeRuntime: false,
		// same policy as the login card: the bridge is a same-origin external
		// script, so `'self'` is the whole grant it needs.
		contentSecurityPolicy: "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; form-action 'self'; base-uri 'self'",
		rawStyles: [loginLayoutStyles]
	).markup.html
}
