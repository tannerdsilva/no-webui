import Foundation

// MARK: - AuthContext

/// the ambient authentication state for a request or an event dispatch.
///
/// a `@TaskLocal` a **host** may bind — `AuthContext.$current.withValue(...)`
/// around a render or a dispatch — and read back from anything inside that
/// scope. the server does not bind it: the framework passes the principal as a
/// value (`PageRequest.principal`, `AuthenticatedHost`'s render), precisely so
/// a page body cannot read the *wrong* identity after an `await`. a host that
/// binds this gets the convenience for its own code; nothing in the framework
/// depends on it being bound.
public struct AuthContext: Sendable, Equatable {
	public let session: AuthenticatedSession
	public let identity: Identity?

	public init(session: AuthenticatedSession, identity: Identity? = nil) {
		self.session = session
		self.identity = identity
	}

	public func hasRole(_ role: String) -> Bool {
		identity?.roles.contains(role) ?? false
	}

	@TaskLocal public static var current: AuthContext?
}
