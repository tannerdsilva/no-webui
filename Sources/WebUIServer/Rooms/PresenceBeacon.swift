// MARK: - the presence beacon
//
// ephemeral peer state: where a cursor is, what a peer has selected, which
// viewport it is looking at. none of it is durable, all of it is high
// frequency, and the Pi 5 budget forbids a frame per pointer move.
//
// the shape: one slot per `(roomID, peerID)`, overwritten in place, and one
// coalesced broadcast per room per tick (30 Hz). a peer that stops updating is
// reaped by TTL, so a closed tab cannot leave a ghost cursor behind. nothing
// here touches the WAL — presence is published through the backplane and
// forgotten.
//
// second law: a `Service`; the 30 Hz loop is inside `run()`, and the tick door
// is public so a test can drive one coalesced broadcast without sleeping.

import Logging
import ServiceLifecycle
import WebUIWire

/// coalesces peer cursor/selection/viewport state and broadcasts it at 30 Hz.
public actor PresenceBeacon: Service {
	public struct Configuration: Sendable {
		/// the broadcast cadence: 33 ms is 30 Hz, the journal's figure.
		public var interval: Duration
		/// how long a peer slot survives without an update.
		public var ttlMilliseconds: UInt64

		public init(interval: Duration = .milliseconds(33), ttlMilliseconds: UInt64 = 10_000) {
			self.interval = interval
			self.ttlMilliseconds = ttlMilliseconds
		}
	}

	private struct Slot: Sendable {
		var x: Float
		var y: Float
		var selection: [UInt32]
		/// the client's send stamp, in milliseconds, echoed so a receiver can
		/// measure one-way latency without a second channel. 32 bits wrap; the
		/// receiver does the subtraction modulo 2^32.
		var stamp: UInt32
		var updated: UInt64
		var dirty: Bool
	}

	private let configuration: Configuration
	private let backplane: any PubSubBackplane
	private let clock: any RoomClock
	private let logger: Logger

	/// roomID → peerID → slot. one slot per peer, always.
	private var slots: [String: [UInt32: Slot]] = [:]
	private var publishedFrames: UInt64 = 0

	public init(
		configuration: Configuration = Configuration(),
		backplane: any PubSubBackplane,
		clock: any RoomClock = ContinuousRoomClock(),
		logger: Logger = Logger(label: "webui.rooms.presence")
	) {
		self.configuration = configuration
		self.backplane = backplane
		self.clock = clock
		self.logger = logger
	}

	// MARK: ingress

	/// record one peer's latest position. called from the binary presence
	/// lane as often as the client sends; it overwrites, never queues.
	public func update(
		roomID: String,
		peerID: UInt32,
		x: Float,
		y: Float,
		selection: [UInt32] = [],
		stamp: UInt32 = 0
	) {
		slots[roomID, default: [:]][peerID] = Slot(
			x: x,
			y: y,
			selection: selection,
			stamp: stamp,
			updated: clock.now(),
			dirty: true
		)
	}

	/// drop a peer immediately (a clean disconnect, not a TTL expiry).
	public func removePeer(roomID: String, peerID: UInt32) {
		slots[roomID]?[peerID] = nil
		if slots[roomID]?.isEmpty == true {
			slots.removeValue(forKey: roomID)
		}
	}

	// MARK: diagnostics

	public func slotCount(roomID: String) -> Int { slots[roomID]?.count ?? 0 }
	public var publishedFrameCount: UInt64 { publishedFrames }

	// MARK: the coalesced tick

	/// one broadcast pass: reap expired peers, then publish at most ONE frame
	/// per room carrying every dirty peer slot.
	public func broadcastTick() async {
		let now = clock.now()
		for roomID in Array(slots.keys) {
			guard var room = slots[roomID] else { continue }

			room = room.filter { peer, slot in
				guard now >= slot.updated else { return true }
				return now - slot.updated <= configuration.ttlMilliseconds
			}

			let dirty = room.filter { $0.value.dirty }
			if !dirty.isEmpty {
				var payload: [UInt8] = []
				for peerID in dirty.keys.sorted() {
					guard let slot = dirty[peerID] else { continue }
					Self.appendUInt32(peerID, into: &payload)
					Self.appendFloat(slot.x, into: &payload)
					Self.appendFloat(slot.y, into: &payload)
					Self.appendUInt32(UInt32(slot.selection.count), into: &payload)
					for id in slot.selection {
						Self.appendUInt32(id, into: &payload)
					}
					Self.appendUInt32(slot.stamp, into: &payload)
				}
				let header = WSBinaryHeader(lane: .ephemeralPresence, msgKind: 1, seq: publishedFrames)
				let frame = WSBinaryFrame(header: header, payload: payload).encoded
				await backplane.publish(roomID: roomID, frame: frame)
				publishedFrames &+= 1
				for peerID in dirty.keys {
					room[peerID]?.dirty = false
				}
			}

			if room.isEmpty {
				slots.removeValue(forKey: roomID)
			} else {
				slots[roomID] = room
			}
		}
	}

	// MARK: Service

	public func run() async throws {
		logger.info("webui rooms: presence beacon started at \(configuration.interval)")
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask { await self.tickLoop() }
			group.addTask { try await gracefulShutdown() }
			do {
				try await group.next()
			} catch is CancellationError {
				// the group asked for exactly this.
			}
			group.cancelAll()
			while let _ = try? await group.next() {}
		}
		// cleanup: presence is ephemeral, so the only thing to do is let the
		// slots go with the service.
		slots.removeAll()
		logger.info("webui rooms: presence beacon stopped")
	}

	private func tickLoop() async {
		while !Task.isCancelled {
			do {
				try await clock.sleep(for: configuration.interval)
			} catch {
				break
			}
			await broadcastTick()
		}
	}

	// MARK: big-endian payload primitives

	private static func appendUInt32(_ value: UInt32, into bytes: inout [UInt8]) {
		bytes.append(UInt8((value >> 24) & 0xff))
		bytes.append(UInt8((value >> 16) & 0xff))
		bytes.append(UInt8((value >> 8) & 0xff))
		bytes.append(UInt8(value & 0xff))
	}

	private static func appendFloat(_ value: Float, into bytes: inout [UInt8]) {
		appendUInt32(value.bitPattern.bigEndian, into: &bytes)
	}
}
