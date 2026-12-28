import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Synchronization
import Testing

// the harness's own invariants: the port allocator hands out distinct numbers
// under concurrency, and a bounded frame read fails instead of hanging.

@Suite("test harness")
struct TestHarnessTests {

	@Test("64 concurrent freePort claims are all distinct")
	func concurrentPortClaimsAreDistinct() async throws {
		let ports = try await withThrowingTaskGroup(of: Int.self) { group in
			for _ in 0..<64 {
				group.addTask { try await freePort() }
			}
			var claimed: [Int] = []
			for try await port in group { claimed.append(port) }
			return claimed
		}
		#expect(ports.count == 64, "got \(ports.count) claims")
		#expect(Set(ports).count == 64, "the allocator handed out a duplicate: \(ports.sorted())")
	}

	#if !os(Linux)
	@Test("bounded receiveText times out on a server that never answers")
	func receiveTextTimesOutOnSilentServer() async throws {
		let port = try await freePort()
		let listener = try SilentListener(port: port)
		defer { listener.shutdown() }
		let socket = openTestSocket(port: port)
		defer { socket.cancel(with: .normalClosure, reason: nil) }

		let clock = ContinuousClock()
		let start = clock.now
		do {
			_ = try await receiveText(socket, timeout: .milliseconds(500))
			Issue.record("receiveText returned on a socket to a server that never sends")
		} catch SeamTestError.timedOut {
			// the typed `timedOut` is the assertion that matters: a URLSession
			// handshake error on the silent listener would surface as a
			// URLError and skip this catch entirely. the wall upper bound is
			// loose on purpose — under a saturated full-suite run the task's
			// own resumption can wait seconds behind CPU-bound tests on the
			// cooperative pool, so 5 s was a scheduler-latency flake, while
			// the URLSession handshake timeout is 15 s.
			let elapsed = clock.now - start
			#expect(elapsed >= .milliseconds(300), "timed out earlier than asked: \(elapsed)")
			#expect(elapsed < .seconds(15), "timed out far past the bound: \(elapsed)")
		}
	}
	#endif
}

#if !os(Linux)
/// a TCP listener that accepts connections and never writes a byte: enough for
/// `URLSessionWebSocketTask` to hang its handshake, which is the shape the
/// bounded read exists to survive.
private final class QuietConnection: Sendable {
	let stopped = Mutex(false)
	let descriptor = Mutex<Int32?>(nil)
}

private final class SilentListener: Sendable {
	private let listenFD: Int32
	private let connection = QuietConnection()
	let port: Int

	init(port: Int) throws {
		#if os(Linux)
		// glibc imports `SOCK_STREAM` as the `__socket_type` enum (rawValue UInt32)
		let descriptor = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
		#else
		let descriptor = socket(AF_INET, SOCK_STREAM, 0)
		#endif
		guard descriptor >= 0 else { throw SeamTestError.notReady }
		var reuse: Int32 = 1
		_ = setsockopt(
			descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse,
			socklen_t(MemoryLayout<Int32>.size)
		)
		var address = sockaddr_in()
		#if canImport(Darwin)
		address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
		#endif
		address.sin_family = sa_family_t(AF_INET)
		address.sin_port = in_port_t(UInt16(port).bigEndian)
		address.sin_addr.s_addr = inet_addr("127.0.0.1")
		let bound = withUnsafePointer(to: &address) { pointer in
			pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
				bind(descriptor, raw, socklen_t(MemoryLayout<sockaddr_in>.size))
			}
		}
		guard bound == 0, listen(descriptor, 8) == 0 else {
			_ = close(descriptor)
			throw SeamTestError.notReady
		}
		self.listenFD = descriptor
		self.port = port
		let listenerFD = descriptor
		let quiet = connection
		// blocking accept lives on a private queue with a poll timeout, never
		// on a cooperative thread, and exits promptly on shutdown.
		DispatchQueue(label: "webui.test.silent-listener").async {
			while !quiet.stopped.withLock({ $0 }) {
				var event = pollfd(fd: listenerFD, events: Int16(POLLIN), revents: 0)
				let ready = poll(&event, 1, 100)
				if quiet.stopped.withLock({ $0 }) { break }
				guard ready > 0 else { continue }
				let accepted = accept(listenerFD, nil, nil)
				if accepted < 0 { break }
				quiet.descriptor.withLock { previous in
					if let previous { _ = close(previous) }
					previous = accepted
				}
			}
		}
	}

	func shutdown() {
		connection.stopped.withLock { $0 = true }
		_ = close(listenFD)
		connection.descriptor.withLock { held in
			if let held { _ = close(held) }
			held = nil
		}
	}
}
#endif
