import Foundation
import Testing

@testable import WebUI

@Suite("ConstantTimeEquals")
struct ConstantTimeEqualsTests {

	@Test("equal byte sequences compare equal")
	func equal() {
		#expect(constantTimeEquals([1, 2, 3, 4], [1, 2, 3, 4]))
		#expect(constantTimeEquals(Array("token-secret".utf8), Array("token-secret".utf8)))
	}

	@Test("differing byte sequences compare unequal")
	func unequal() {
		#expect(constantTimeEquals([1, 2, 3], [1, 2, 4]) == false)
		#expect(constantTimeEquals([0x00], [0x01]) == false)
	}

	@Test("length mismatch short-circuits to false")
	func lengthMismatch() {
		#expect(constantTimeEquals([1, 2, 3], [1, 2]) == false)
		#expect(constantTimeEquals([], [1]) == false)
	}

	@Test("byte-sequence comparison matches expected results")
	func dataOverload() {
		#expect(constantTimeEquals([1, 2, 3], [1, 2, 3]))
		#expect(constantTimeEquals([1, 2, 3], [1, 2, 4]) == false)
		#expect(constantTimeEquals([], [1]) == false)
	}

	@Test("differing at the last byte still fails")
	func lastByteDiffers() {
		#expect(constantTimeEquals([0, 0, 0, 0xFF], [0, 0, 0, 0xFE]) == false)
	}
}

@Suite("CSRFRegression")
struct CSRFRegressionTests {

	/// the form names these regression cases pin, declared once each so the
	/// mint and the validate in a case cannot name different forms.
	private enum RegressionScope: String, CSRFScope {
		case login
		case loginForm = "login-form"
		case otherForm = "other-form"
	}

	@Test("valid tokens still validate end-to-end after the constant-time swap")
	func validToken() throws {
		let secret = try CSRFProtection.generateSecret()
		let token = try CSRFProtection.token(for: RegressionScope.loginForm, secret: secret)
		#expect(CSRFProtection.validate(token, for: RegressionScope.loginForm, secret: secret))
	}

	@Test("tampered signatures are rejected")
	func tampered() throws {
		let secret = try CSRFProtection.generateSecret()
		let token = try CSRFProtection.token(for: RegressionScope.loginForm, secret: secret)
		#expect(CSRFProtection.validate(token + "x", for: RegressionScope.loginForm, secret: secret) == false)
		#expect(CSRFProtection.validate(token, for: RegressionScope.otherForm, secret: secret) == false)
		#expect(CSRFProtection.validate(token, for: RegressionScope.loginForm, secret: "different") == false)
	}

	@Test("expiry(of:) reads the embedded timestamp of a valid token")
	func expiryAccessor() throws {
		let secret = try CSRFProtection.generateSecret()
		let before = Epoch(Date().timeIntervalSince1970)
		let token = try CSRFProtection.token(for: RegressionScope.login, secret: secret, maxAge: 1800)
		let expiry = CSRFProtection.expiry(of: token)
		#expect(expiry != nil)
		#expect(expiry! > before)
		#expect(expiry! <= before + 1800 + 1)
		// the expiry is in the future while the token is valid.
		#expect(CSRFProtection.validate(token, for: RegressionScope.login, secret: secret))
		#expect(CSRFProtection.expiry(of: "not-a-token") == nil)
		#expect(CSRFProtection.expiry(of: "!!!bad!!!") == nil)
	}

	@Test("tokens minted in the same wall-clock second are unique")
	func sameSecondUniqueness() throws {
		let secret = try CSRFProtection.generateSecret()
		// the expiry payload is second-truncated; without the per-token nonce
		// these would be byte-identical, which would break single-use stores.
		let first = try CSRFProtection.token(for: RegressionScope.login, secret: secret)
		let second = try CSRFProtection.token(for: RegressionScope.login, secret: secret)
		#expect(first != second)
		#expect(CSRFProtection.validate(first, for: RegressionScope.login, secret: secret))
		#expect(CSRFProtection.validate(second, for: RegressionScope.login, secret: secret))
	}

	@Test("empty-signature tokens never validate")
	func emptySignatureRejected() throws {
		let secret = try CSRFProtection.generateSecret()
		// `formID:<future-expiry>:<nonce>:` with an empty signature — the shape
		// the old `try?`/"" hmac fallback would have accepted if the hmac ever
		// threw (both sides compared equal as ""). it must always be rejected.
		let future = Int(Date().timeIntervalSince1970) + 600
		let forged = Base64.encode([UInt8]("login:\(future):deadbeef:".utf8))
		#expect(CSRFProtection.validate(forged, for: RegressionScope.login, secret: secret) == false)
	}
}
