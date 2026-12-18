import WebUI
import WebUIWire

// MARK: - the capacity refusal a page render answers with

/// the http answer for a render-time `WebUIFailure`: a saturated session table
/// is a 503 naming the limit; anything else is a 500 naming the failure.
func capacityResponse(_ failure: WebUIFailure) -> HTTPResponse {
	switch failure {
	case .atCapacity(kind: .sessions, let limit):
		return HTTPResponse(status: 503, body: .text("503 — too many live pages (session limit \(limit))"))
	default:
		return HTTPResponse(status: 500, body: .text("500 — the page failed to render: \(failure)"))
	}
}
