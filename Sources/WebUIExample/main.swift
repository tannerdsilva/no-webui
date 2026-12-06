import Foundation

// MARK: - dispatcher
//
// one binary, two doors:
//
//   WebUIExample [port]              the wave-3 acceptance demo (W3.7): click,
//                                    form POST, multipart upload, SSE, plus the
//                                    W5.4 theming routes. this is the default,
//                                    so `--basic` is accepted and optional.
//   WebUIExample --auth [port]       the auth demo: password + passkey login,
//                                    a session cookie, the member dashboard.
//
// the port rides the selector positionally (`--auth 9094`) because that is how
// the designer scripts call it; `--port N` is still honored. each mode's own
// flags (`--argon2-workers`, `--passkey-rp-id`, `--max-connections`) are
// unchanged.

let exampleArguments = CommandLine.arguments

if exampleArguments.contains("--auth") {
	try await WebUIAuthExample.run(port: selectorPort("--auth", default: 9091))
} else {
	try await WebUIExample.run(port: selectorPort("--basic", default: 9090))
}
