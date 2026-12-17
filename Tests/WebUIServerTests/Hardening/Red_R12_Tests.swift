#if !os(Linux)
import NIOHTTP1
import Synchronization
import Testing
import WebUI
import WebUIServer

// hardening red R12 — websocket-upgrade-request-identity
//
// at bb63333 the `/ws` upgrade request handed to `RequestAuthorizer` carries the
// raw `headers` but leaves `cookies` empty: `Runner.upgradeRequest` never parses
// the `cookie` header (`WebUIServer.swift:1837-1847`), so a host authorizer that
// reads `request.cookies` sees no session at the socket even though the browser
// sent one. `HTTPRequest.header(_:)` and `cookieValue(named:)` do not exist yet.
//
// this file pins the repaired upgrade identity: the authorizer consulted for the
// `GET /ws` upgrade receives the cookie the socket presented, parsed into
// `cookies` the same way the page route's request carries it, so a cookie
// presented on the upgrade resolves the socket's session.

/// what the authorizer was handed for each call, recorded at the seam.
private final class UpgradeLog: Sendable {
	struct Seen: Sendable {
		let path: String
		let cookies: [String: String]
		let cookieHeader: String?
	}

	private let entries = Mutex<[Seen]>([])

	func record(_ seen: Seen) { entries.withLock { $0.append(seen) } }

	var all: [Seen] { entries.withLock { $0 } }

	/// the upgrade calls only (`/ws`); the page route probe `hostWaitForListening`
	/// sends is excluded.
	var upgrades: [Seen] { all.filter { $0.path == "/ws" } }

	/// block until an upgrade call has been recorded, or the timeout passes.
	func waitForUpgrade(timeout: Duration = .seconds(5)) async -> Seen? {
		let deadline = ContinuousClock.now + timeout
		while ContinuousClock.now < deadline {
			if let seen = upgrades.first { return seen }
			try? await Task.sleep(for: .milliseconds(20))
		}
		return upgrades.first
	}
}

/// a host authorizer that writes down the request it was handed for every path,
/// then answers one fixed session.
private struct RecordingAuthorizer: RequestAuthorizer {
	let log: UpgradeLog
	let key: SessionKey

	func authorize(_ request: HTTPRequest) async -> SessionKey? {
		log.record(
			UpgradeLog.Seen(
				path: request.path,
				cookies: request.cookies,
				cookieHeader: request.headers.first(name: "cookie")
			)
		)
		return key
	}
}

/// an observer that holds nothing; present because the base upgrader only builds
/// the upgrade request when both seams are configured.
private struct QuietObserver: SocketLifecycleObserver {
	func socketOpened(session: SessionKey, connection: UInt64, close: @escaping @Sendable () -> Void) async {}
	func socketClosed(session: SessionKey, connection: UInt64) async {}
}

@Suite("hardening red R12 — websocket upgrade request identity", .serialized)
struct HardeningRedR12Tests {

	@Test("the /ws upgrade request handed to the authorizer carries the cookie the socket presented")
	func upgradeRequestCarriesCookies() async throws {
		let log = UpgradeLog()
		let key = SessionKey(hash: [0x12, 0x34, 0x56])
		let port = try await hostFreePort(base: 58_000)
		let pages = Router {
			Route.get("/") { _ in HTTPResponse(body: .text("ok")) }
		}
		let config = WebUIServerConfig(
			host: "127.0.0.1",
			port: port,
			authorizer: RecordingAuthorizer(log: log, key: key),
			socketObserver: QuietObserver()
		)
		let server = WebUIServer(router: pages, config: config)
		let task = Task { try await server.start() }

		do {
			try await hostWaitForListening(port: port)

			// a browser upgrade: the cookie the page was rendered under rides
			// the `Cookie` header of the `GET /ws` request.
			let socket = try HostSocket(port: port, cookie: "s3cret")
			defer { socket.cancel() }

			let seen = try #require(
				await log.waitForUpgrade(),
				"the authorizer was never consulted for the /ws upgrade; saw paths \(log.all.map(\.path))"
			)

			// positive control: the wire cookie did reach the upgrade request's
			// headers, so the gap below is the missing parse and not a client
			// that sent nothing.
			#expect(
				seen.cookieHeader == "auth=s3cret",
				"the upgrade request's raw headers must carry the Cookie header; got \(seen.cookieHeader ?? "nil")"
			)

			// the defect: `cookies` is empty on the upgrade request because
			// `upgradeRequest` never parses the header into the map.
			#expect(
				seen.cookies["auth"] == "s3cret",
				"the /ws upgrade HTTPRequest must carry the presented cookie in `cookies`; base handed the authorizer cookies == \(seen.cookies) with header \(seen.cookieHeader ?? "nil")"
			)
		} catch {
			await server.stop()
			task.cancel()
			throw error
		}

		await server.stop()
		task.cancel()
		_ = try? await hostRun(bounded: .seconds(10), "the server to stop") { try await task.value }
		try await hostAssertClosed(port: port)
	}
}
#endif
