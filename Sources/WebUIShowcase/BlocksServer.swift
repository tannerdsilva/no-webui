import Logging
import ServiceLifecycle
import WebUI
import WebUIBlocks
import WebUIServer

// MARK: - Standalone blocks server
//
// one block per process: `WebUIShowcase --block <name>` (default `index`, which
// lists every block). the page is a `Router` — one `Route.page` for "/" and one
// for the historic "/index.html" alias — handed to the server beside the
// `EventRouter` the process's handlers register on, so the page and its events
// share one socket. serving one block per process keeps every block genuinely
// standalone, which is the property the p6 exit gate asks for, and the index
// links them all.

struct WebUIBlocksServer {
	static func run(port: Int, blockName: String) async throws {
		let logger = Logger(label: "webui.blocks")
		let name = blockName
		let dir = stringFlag(named: "--dir", default: "")
		let block = Block(rawValue: name)

		guard name == "index" || block != nil else {
			let known = (["index"] + Block.allCases.map { $0.rawValue }).joined(separator: ", ")
			logger.error("unknown block '\(name)'; known blocks: \(known)")
			return
		}

		// one router for the process: a block that grows handlers registers them
		// here and the server routes its events over the same socket.
		let router = EventRouter()
		// the page router answers the block at "/" plus the historic
		// "/index.html" alias the render-closure init served.
		let page: @Sendable (HTTPRequest) -> Raw = { _ in
			if let block {
				return Raw(.trusted(WebUIBlocks.page(for: block, dir: dir.isEmpty ? nil : dir)))
			}
			return Raw(.trusted(WebUIBlocks.indexPage(dir: dir.isEmpty ? nil : dir)))
		}
		let pageRouter = Router {
			Route.page("/", content: page)
			Route.page("/index.html", content: page)
		}
		let server = WebUIServer(
			router: pageRouter,
			eventRouter: router,
			config: WebUIServerConfig(host: "0.0.0.0", port: port)
		)
		logger.info("serving block '\(name)' on http://0.0.0.0:\(port)")
		// a long-lived process is launched by the group, not awaited in main.
		// the group traps nothing unless the signals are named (both lists default
		// to empty), and these are graceful: the group runs the service's
		// `withGracefulShutdownHandler`, which closes the listener, so `run()` returns.
		let group = ServiceGroup(
			services: [WebUIServerService(server: server)],
			gracefulShutdownSignals: [.sigterm, .sigint],
			logger: logger
		)
		do {
			try await group.run()
		} catch is CancellationError {
			// the signal asked for exactly this: the listener is already down.
		}
	}
}
