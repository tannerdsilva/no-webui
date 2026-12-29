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
	/// the beacon's tuning: the broadcast cadence and the peer-slot ttl.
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

	/// record one peer's position, naming the room by its 8-byte identity.
	public func update(
		roomID: RoomID,
		peerID: UInt32,
		x: Float,
		y: Float,
		selection: [UInt32] = [],
		stamp: UInt32 = 0
	) {
		update(
			roomID: roomID.rawValue, peerID: peerID, x: x, y: y,
			selection: selection, stamp: stamp
		)
	}

	/// record one peer's position, naming the room through its workspace scope.
	public func update(
		room: some RoomScope,
		peerID: UInt32,
		x: Float,
		y: Float,
		selection: [UInt32] = [],
		stamp: UInt32 = 0
	) {
		update(
			roomID: room.roomID, peerID: peerID, x: x, y: y,
			selection: selection, stamp: stamp
		)
	}

	/// drop a peer immediately (a clean disconnect, not a TTL expiry).
	public func removePeer(roomID: String, peerID: UInt32) {
		slots[roomID]?[peerID] = nil
		if slots[roomID]?.isEmpty == true {
			slots.removeValue(forKey: roomID)
		}
	}

	/// drop a peer immediately, naming the room by its 8-byte identity.
	public func removePeer(roomID: RoomID, peerID: UInt32) {
		removePeer(roomID: roomID.rawValue, peerID: peerID)
	}

	/// drop a peer immediately, naming the room through its workspace scope.
	public func removePeer(room: some RoomScope, peerID: UInt32) {
		removePeer(roomID: room.roomID, peerID: peerID)
	}

	// MARK: diagnostics

	public func slotCount(roomID: String) -> Int { slots[roomID]?.count ?? 0 }

	/// the live slot count for a typed room id.
	public func slotCount(roomID: RoomID) -> Int { slotCount(roomID: roomID.rawValue) }

	/// the live slot count for a workspace-scoped room.
	public func slotCount(room: some RoomScope) -> Int { slotCount(roomID: room.roomID) }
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
				// one pre-sized allocation for the coalesced payload. the
				// layout is `u32 peer | f32 x | f32 y | u32 count | u32 id… |
				// u32 stamp` per dirty peer, all big-endian.
				var capacity = 0
				for slot in dirty.values {
					capacity += 20 + 4 * slot.selection.count
				}
				var payload = ByteCursor(capacity: capacity)
				for peerID in dirty.keys.sorted() {
					guard let slot = dirty[peerID] else { continue }
					payload.writeUInt32(peerID)
					// the peer reads these with `DataView.getFloat32(offset,
					// false)` — littleEndian = false, i.e. big-endian — and
					// `RoomHub.readFloat` decodes the same order. the bits go
					// out unswapped: `bitPattern.bigEndian` here would swap
					// them a second time and put presence on the wire
					// little-endian, which is the bug this line pins.
					payload.writeFloat32(slot.x)
					payload.writeFloat32(slot.y)
					payload.writeUInt32(UInt32(slot.selection.count))
					for id in slot.selection {
						payload.writeUInt32(id)
					}
					payload.writeUInt32(slot.stamp)
				}
				let header = WSBinaryHeader(lane: .ephemeralPresence, msgKind: 1, seq: publishedFrames)
				let frame = WSBinaryFrame(header: header, payload: payload.bytes).encoded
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
}
