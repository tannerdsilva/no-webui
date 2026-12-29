import Foundation
import Logging
import ServiceLifecycle
import Synchronization
import Testing
import WebUI
import WebUIServer
import WebUIAuth
import WebUIHost

// MARK: - fixtures

/// the KDF seam the ceremony runs through: the work runs inline.
private struct InlineWorkExecutor: PasswordWorkExecutor, Sendable {
	func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try work()
	}
}

/// the login view the ceremony renders in these tests: the csrf token as an
/// attribute a test reads off the html.
private struct LoginProbe: View {
	let error: String?
	let csrfToken: String

	func render(into buffer: inout HTMLBuffer) {
		buffer.beginElement("span")
		buffer.addAttributeValue("data-csrf", csrfToken)
		buffer.endOpenTag()
		buffer.endElement()
	}
}

private func csrfToken(in html: String) -> String? {
	let marker = "data-csrf=\""
	guard let start = html.range(of: marker) else { return nil }
	let rest = html[start.upperBound...]
	guard let end = rest.firstIndex(of: "\"") else { return nil }
	return String(rest[..<end])
}

/// one ceremony wired over a real store, a real resolver and the inline KDF.
private struct LogoutFixture: Sendable {
	let ceremony: PasswordLoginCeremony
	let store: InMemoryAuthSessionStore
	let router: Router

	static let username = "admin"
	static let password = "correct horse battery staple"

	init() async throws {
		let store = InMemoryAuthSessionStore()
		let resolver = CookieSessionResolver(store: store)
		let table = RouterTable()
		let pages = SessionPages(events: EventRouter(), routers: table)
		let host = AuthenticatedHost(
			resolver: resolver,
			catalog: StaticCatalog(pages: [:]),
			routers: table,
			revocation: SocketRevocationBus(),
			sessions: resolver,
			secureCookies: false,
			pages: pages
		)
		let verifier = BoundedPasswordVerifier(permits: 4, executor: InlineWorkExecutor())
		// a cheap record: the test is about the token, not argon2's cost.
		let parameters = Argon2Parameters(timeCost: 1, memoryCostKiB: 64, parallelism: 1)
		let salt = try PasswordVerifier.makeSalt()
		let hash = try PasswordVerifier.hash(
			password: [UInt8](Self.password.utf8),
			salt: salt,
			parameters: parameters
		)
		let record = PasswordRecord(salt: salt, hash: hash, parameters: parameters)
		let secret = try CSRFProtection.generateSecret()
		let ceremony = PasswordLoginCeremony(
			accounts: [
				PasswordLoginCeremony.Account(
					identityID: "alice",
					username: Self.username,
					roles: [Role.member],
					record: record
				),
			],
			verifier: verifier,
			store: store,
			resolver: resolver,
			host: host,
			csrfSecret: secret
		)
		self.store = store
		self.ceremony = ceremony
		self.router = Router(ceremony.routes { error, token in
			LoginProbe(error: error, csrfToken: token)
		})
	}

	/// sign in and return the session cookie the response set.
	func signIn() async throws -> String {
		let page = try await router.respond(to: HTTPRequest(method: .get, path: "/login"))
		#expect(page.status.code == 200)
		let token = try #require(csrfToken(in: bodyText(page)))
		let response = try await router.respond(to: HTTPRequest(
			method: .post,
			path: "/login",
			body: .form(FormValues([
				"username": [Self.username],
				"password": [Self.password],
				"_csrf": [token],
			]))
		))
		#expect(response.status.code == 303)
		return try #require(response.cookies.first).value
	}

	/// one logout POST carrying `csrf` and the session cookie.
	func logout(csrf: String, cookie: String) async throws -> HTTPResponse {
		try await router.respond(to: HTTPRequest(
			method: .post,
			path: "/logout",
			cookies: [CookieSessionResolver.defaultCookieName: cookie],
			body: .form(FormValues(["_csrf": [csrf]]))
		))
	}
}

/// the first key a reaper reports, and the door a test awaits it on.
private final class FirstReap: Sendable {
	private struct State: Sendable {
		var key: SessionKey?
		var waiter: CheckedContinuation<SessionKey, Never>?
	}

	private let state = Mutex(State())

	func record(_ key: SessionKey) {
		let waiter = state.withLock { state -> CheckedContinuation<SessionKey, Never>? in
			if let waiter = state.waiter {
				state.waiter = nil
				return waiter
			}
			if state.key == nil { state.key = key }
			return nil
		}
		waiter?.resume(returning: key)
	}

	func next() async -> SessionKey {
		await withCheckedContinuation { (continuation: CheckedContinuation<SessionKey, Never>) in
			let ready = state.withLock { state -> SessionKey? in
				guard let key = state.key else {
					state.waiter = continuation
					return nil
				}
				state.key = nil
				return key
			}
			if let ready { continuation.resume(returning: ready) }
		}
	}
}

/// a clock that never parks: every sleep returns at once, so the loop ticks
/// until the task is cancelled. no wall time is waited on.
private struct ImmediateClock: LifecycleClock {
	func sleep(for interval: Duration) async throws {
		await Task.yield()
	}
}

/// a clock whose sleep is the shutdown door.
private struct CancelledClock: LifecycleClock {
	func sleep(for interval: Duration) async throws {
		throw CancellationError()
	}
}

/// a clock that dies with a non-cancellation error on its first sleep.
private struct DeadClock: LifecycleClock {
	struct Failure: Error, Equatable {}

	func sleep(for interval: Duration) async throws {
		throw Failure()
	}
}

private let quiet = Logger(label: "test.host-hardening") { _ in SwiftLogNoOpLogHandler() }

@Suite("host hardening blitz")
struct HostHardeningBlitzTests {

	// MARK: - logout csrf is single-use

	@Test("a logout form token is single-use: the replay is refused with 403")
	func logoutTokenIsSingleUse() async throws {
		let fixture = try await LogoutFixture()
		let cookie = try await fixture.signIn()
		let token = fixture.ceremony.logoutToken()
		#expect(!token.isEmpty)

		let first = try await fixture.logout(csrf: token, cookie: cookie)
		#expect(first.status.code == 303)
		#expect(location(of: first) == "/login")
		#expect(try await fixture.store.listSessions(for: "alice").isEmpty)

		let replay = try await fixture.logout(csrf: token, cookie: cookie)
		#expect(replay.status.code == 403)
	}

	// MARK: - the reaper ticks on the injected clock

	private let idleKey = SessionKey(hash: [1, 1, 1, 1])

	@Test("the reaper ticks on an injected clock and reaps the idle store")
	func reaperTicksOnInjectedClock() async throws {
		let stores = SessionStores(idleGraceTicks: 0)
		_ = stores.resolve(for: idleKey, initial: { 0 })
		let reaped = FirstReap()
		let service = IdleSessionReaper(
			stores: stores,
			interval: .seconds(60),
			clock: ImmediateClock(),
			logger: quiet,
			onReap: { key in reaped.record(key) }
		)
		let task = Task { try await service.run() }
		let key = await reaped.next()
		#expect(key == idleKey)
		#expect(stores.count == 0)

		task.cancel()
		try await task.value
	}

	@Test("stopping the reaper sweeps what is idle, and a dead clock ends the loop cleanly")
	func shutdownSweepsIdle() async throws {
		// the clock is the shutdown door: the loop returns without a tick, and
		// the cleanup at the end of run() reaps.
		let stores = SessionStores(idleGraceTicks: 0)
		_ = stores.resolve(for: idleKey, initial: { 0 })
		let service = IdleSessionReaper(
			stores: stores,
			interval: .seconds(60),
			clock: CancelledClock(),
			logger: quiet
		)
		try await service.run()
		#expect(stores.count == 0)

		// a clock that dies with a non-cancellation error: logged and ended,
		// not thrown, and the same final sweep runs.
		let other = SessionStores(idleGraceTicks: 0)
		_ = other.resolve(for: idleKey, initial: { 0 })
		let broken = IdleSessionReaper(
			stores: other,
			interval: .seconds(60),
			clock: DeadClock(),
			logger: quiet
		)
		try await broken.run()
		#expect(other.count == 0)
	}

	// MARK: - the shared thread-pool lifecycle

	@Test("both thread-pool services start and stop on a gracefully shut-down group")
	func threadPoolServicesStopOnGracefulShutdown() async throws {
		let group = ServiceGroup(
			services: [
				PasswordThreadPoolService(numberOfThreads: 1),
				WALThreadPoolService(numberOfThreads: 1),
			],
			logger: hostedTestLogger
		)
		let running = Task { try await group.run() }
		await group.triggerGracefulShutdown()
		try await hostRun(bounded: .seconds(15), "the thread-pool group to stop") {
			try await running.value
		}
	}

	@Test("both thread-pool services stop cleanly when their group's task is cancelled")
	func threadPoolServicesStopOnCancellation() async throws {
		let group = ServiceGroup(
			services: [
				PasswordThreadPoolService(numberOfThreads: 1),
				WALThreadPoolService(numberOfThreads: 1),
			],
			logger: hostedTestLogger
		)
		let running = Task { try await group.run() }
		running.cancel()
		try await hostRun(bounded: .seconds(15), "the cancelled thread-pool group to stop") {
			do {
				try await running.value
			} catch is CancellationError {
				// the cancelled group reporting its own cancellation is expected.
			}
		}
	}
}
