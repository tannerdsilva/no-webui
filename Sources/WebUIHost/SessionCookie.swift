import WebUIServer

// MARK: - SessionCookie

/// the http cookie type, spelled once for this module.
///
/// `WebUIServer` re-exports the shared leaf's `HTTPCookie` (`@_exported import
/// WebUIWire`), and the host files that name a cookie import `WebUIServer`
/// beside `WebUIAuth`; this alias is the one spelling the host's surface
/// uses. it is not a new type: `SessionCookie` and `WebUIWire.HTTPCookie` are
/// one type, so `HTTPResponse.cookies` takes one without a conversion.
public typealias SessionCookie = HTTPCookie
