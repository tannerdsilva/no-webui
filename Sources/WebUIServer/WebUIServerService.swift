import Logging
import ServiceLifecycle

// MARK: - WebUIServerService

/// hosts a ``WebUIServer`` as a `Service`, so a long-lived page server starts
/// and stops inside a `ServiceGroup` rather than owning its own process
/// lifecycle.
///
/// the lifecycle work is the server's own: `WebUIServer` conforms to `Service`,
/// and this wrapper is the named seat a host already declares in its service
/// list. `run()` delegates straight to ``WebUIServer/run()`` — there is no
/// shutdown wiring here to keep in step with the server's.
///
/// ```swift
/// let server = WebUIServer(render: page, router: router, config: config)
/// let group = ServiceGroup(
///     services: [WebUIServerService(server: server)],
///     logger: logger
/// )
/// try await group.run()
/// ```
public struct WebUIServerService: Service {
	/// the server this service drives, exposed so a host can reach past the
	/// service (readiness probes, tests that stop directly).
	public let server: WebUIServer

	private let logger: Logger

	public init(server: WebUIServer, logger: Logger = Logger(label: "webui.service")) {
		self.server = server
		self.logger = logger
	}

	/// serve until the group shuts down.
	///
	/// a bind failure propagates out of `run()`: a service that cannot listen
	/// fails startup instead of reporting itself ready.
	///
	/// the group's graceful path and its cancellation path are both the server's
	/// own (see ``WebUIServer/run()``): the graceful handler fires the server's
	/// shutdown signal synchronously, and the accept loop unwinds structurally —
	/// no fire-and-forget `Task { await server.stop() }` on either path.
	public func run() async throws {
		logger.info("webui service: starting")
		try await server.run()
		logger.info("webui service: stopped")
	}
}