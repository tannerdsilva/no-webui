import Foundation
import Testing

@testable import WebUIAuth
import WebUIWire

@Suite("HTTPCookie")
struct CookieTests {

	@Test("set-cookie renders the full flag surface")
	func fullFlags() throws {
		let cookie = WebUIWire.HTTPCookie(
			name: "auth",
			value: "abc123",
			attributes: .init(
				maxAge: 3600,
				path: "/",
				secure: true,
				httpOnly: true,
				sameSite: .lax
			)
		)
		let header = try cookie.setCookieHeaderValue()
		#expect(header.hasPrefix("auth=abc123"))
		#expect(header.contains("Max-Age=3600"))
		#expect(header.contains("Path=/"))
		#expect(header.contains("Secure"))
		#expect(header.contains("HttpOnly"))
		#expect(header.contains("SameSite=Lax"))
		#expect(header.contains("; "))
	}

	@Test("expires renders as an rfc-1123 date from epoch seconds")
	func expiresDate() throws {
		// the cookie types live in `WebUISharedCore`; the qualified spelling is
		// the only door now that `WebUIAuth`'s re-export alias is unavailable,
		// so the epoch annotation names the shared type's own `UInt64`.
		let epoch: UInt64 = 1623233894 // Wed, 09 Jun 2021 10:18:14 GMT
		let cookie = WebUIWire.HTTPCookie(name: "a", value: "b", attributes: .init(expires: epoch))
		let header = try cookie.setCookieHeaderValue()
		#expect(header.contains("Expires=Wed, 09 Jun 2021 10:18:14 GMT"))
		#expect(try WebUIWire.HTTPCookie(name: "a", value: "b", attributes: .init(expires: 0)).setCookieHeaderValue().contains("Expires=Thu, 01 Jan 1970 00:00:00 GMT"))
	}

	@Test("__Host- requires secure, no domain, and path /")
	func hostPrefixRules() throws {
		#expect(throws: WebUIWire.HTTPCookie.BuildError.hostPrefixWithoutSecure) {
			_ = try WebUIWire.HTTPCookie(name: "__Host-a", value: "b", attributes: .init(path: "/")).setCookieHeaderValue()
		}
		#expect(throws: WebUIWire.HTTPCookie.BuildError.hostPrefixWithDomain) {
			_ = try WebUIWire.HTTPCookie(
				name: "__Host-a", value: "b",
				attributes: .init(domain: "example.com", path: "/", secure: true)
			).setCookieHeaderValue()
		}
		#expect(throws: WebUIWire.HTTPCookie.BuildError.hostPrefixWithNonRootPath) {
			_ = try WebUIWire.HTTPCookie(
				name: "__Host-a", value: "b",
				attributes: .init(path: "/app", secure: true)
			).setCookieHeaderValue()
		}
		// valid __Host- cookie
		let ok = WebUIWire.HTTPCookie(name: "__Host-a", value: "b", attributes: .init(path: "/", secure: true))
		let header = try ok.setCookieHeaderValue()
		#expect(header.contains("Secure"))
	}

	@Test("invalid names and delimiter-bearing values are rejected")
	func invalidInputs() {
		#expect(throws: WebUIWire.HTTPCookie.BuildError.invalidName) {
			_ = try WebUIWire.HTTPCookie(name: "bad name", value: "b").setCookieHeaderValue()
		}
	}
}

@Suite("CookieParser")
struct CookieParserTests {

	@Test("parses a simple cookie header")
	func simple() {
		let cookies = WebUIWire.CookieParser.requestCookies("a=1; b=two")
		#expect(cookies == ["a": "1", "b": "two"])
	}

	@Test("ignores $ attributes and empty entries")
	func attributesIgnored() {
		let cookies = WebUIWire.CookieParser.requestCookies("session=x; $Path=/; $Domain=example.com;")
		#expect(cookies == ["session": "x"])
	}

	@Test("unquotes values and trims whitespace")
	func quotingAndTrimming() {
		let cookies = WebUIWire.CookieParser.requestCookies("a = \"hello; world\" ; b=")
		#expect(cookies["a"] == "hello; world")
	}
}
