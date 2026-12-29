// MARK: - the shared thread-pool lifecycle
//
// the package owns two `NIOThreadPool` services — the WAL store's
// ``WALThreadPoolService`` and the KDF's `PasswordThreadPoolService` — and
// their jobs are the same: `run()` starts the pool, waits for the group's
// shutdown signal, then stops it. the sequence lives once here so neither
// service can drift from the other, and neither has a second start or stop
// door: a caller that wants the pool stopped stops the group.

import Logging
import NIOPosix
import ServiceLifecycle

/// run one `NIOThreadPool`'s lifetime inside a `Service`'s `run()`: start the
/// pool, log `started`, await the group's graceful shutdown (a cancelled task
/// is the same exit), then shut the pool down and log `stopped`.
package func runThreadPoolLifecycle(
	_ pool: NIOThreadPool,
	logger: Logger,
	started: Logger.Message,
	stopped: Logger.Message
) async throws {
	pool.start()
	logger.info(started)
	do {
		try await gracefulShutdown()
	} catch is CancellationError {
		// a cancelled group: the pool still stops below.
	}
	try await pool.shutdownGracefully()
	logger.info(stopped)
}
