// MARK: - the pub/sub seam
//
// D11's horizontal-scaling port. a room op or a coalesced presence frame is
// handed here and reaches every subscriber of that room, whether the
// subscriber lives in this process or another node. a single Pi 5 pays no
// broker overhead: the default conformer is one actor with a dictionary of
// continuations.
//
// the rule: `RoomDirectory` and `PresenceBeacon` never assume single-process
// topology. they publish through this port, and a multi-node deployment swaps
// the conformer without touching a room.

import WebUIWire

/// fan out binary room frames by room id.
public protocol PubSubBackplane: Sendable {
	/// publish one frame to every current subscriber of `roomID`.
	///
	/// delivery is best-effort and ordered per publisher: a subscriber that
	/// cannot keep up drops its oldest buffered frame rather than growing
	/// without bound. the durable copy of a room op is the WAL, never this
	/// stream — losing a fan-out frame costs a peer a redraw, not an edit.
	func publish(roomID: String, frame: [UInt8]) async

	/// one subscriber's stream of frames for `roomID`.
	///
	/// the stream terminates when the subscriber's task ends or the stream is
	/// dropped; the backplane removes the continuation then, so a closed page
	/// cannot leak a slot.
	func subscribe(roomID: String) async -> AsyncStream<[UInt8]>
}

extension PubSubBackplane {
	/// publish one frame, naming the room by its 8-byte identity.
	public func publish(roomID: RoomID, frame: [UInt8]) async {
		await publish(roomID: roomID.rawValue, frame: frame)
	}

	/// publish one frame, naming the room through its workspace scope.
	public func publish(room: some RoomScope, frame: [UInt8]) async {
		await publish(roomID: room.roomID, frame: frame)
	}

	/// subscribe to a room named by its 8-byte identity.
	public func subscribe(roomID: RoomID) async -> AsyncStream<[UInt8]> {
		await subscribe(roomID: roomID.rawValue)
	}

	/// subscribe to a room named through its workspace scope.
	public func subscribe(room: some RoomScope) async -> AsyncStream<[UInt8]> {
		await subscribe(roomID: room.roomID)
	}
}

// MARK: - InMemoryPubSubBackplane

/// the single-node conformer: continuations in a dictionary.
///
/// an actor because subscriber registration races publish fan-out across
/// tasks, and an `AsyncStream` continuation is not safe to yield from two
/// isolations at once. the stream buffers the newest 1 024 frames: presence is
/// already coalesced one-slot-per-peer upstream, and a durable burst that
/// outruns a subscriber is recoverable from the WAL.
public actor InMemoryPubSubBackplane: PubSubBackplane {
	private var subscribers: [String: [UInt64: AsyncStream<[UInt8]>.Continuation]] = [:]
	private var nextID: UInt64 = 0

	public init() {}

	public func publish(roomID: String, frame: [UInt8]) async {
		guard let room = subscribers[roomID], !room.isEmpty else { return }
		for continuation in room.values {
			continuation.yield(frame)
		}
	}

	public func subscribe(roomID: String) async -> AsyncStream<[UInt8]> {
		let id = nextID
		nextID &+= 1
		let (stream, continuation) = AsyncStream.makeStream(
			of: [UInt8].self,
			bufferingPolicy: .bufferingNewest(1_024)
		)
		subscribers[roomID, default: [:]][id] = continuation
		continuation.onTermination = { @Sendable _ in
			Task { await self.remove(roomID: roomID, id: id) }
		}
		return stream
	}

	/// how many live subscribers `roomID` has right now (diagnostics and tests).
	public func subscriberCount(roomID: String) -> Int {
		subscribers[roomID]?.count ?? 0
	}

	/// how many live subscribers a typed room id has right now.
	public func subscriberCount(roomID: RoomID) -> Int {
		subscriberCount(roomID: roomID.rawValue)
	}

	private func remove(roomID: String, id: UInt64) {
		guard var room = subscribers[roomID] else { return }
		room.removeValue(forKey: id)
		if room.isEmpty {
			subscribers.removeValue(forKey: roomID)
		} else {
			subscribers[roomID] = room
		}
	}
}

// MARK: - LoopbackClusterBackplane

/// a multi-node double: two independent buses, every publish mirrored into
/// both, so a subscriber attached through either node sees a frame published
/// by the other.
///
/// this is the integration-test shape of a cluster without a network: it
/// proves a room producer never has to know which node a peer is attached to.
/// a production Redis/NATS adapter implements the same port externally.
public actor LoopbackClusterBackplane: PubSubBackplane {
	private let nodes: [InMemoryPubSubBackplane]

	/// build `nodeCount` independent buses (at least one).
	public init(nodeCount: Int = 2) {
		let count = max(1, nodeCount)
		self.nodes = (0..<count).map { _ in InMemoryPubSubBackplane() }
	}

	public var nodeCount: Int {
		nodes.count
	}

	public func publish(roomID: String, frame: [UInt8]) async {
		for node in nodes {
			await node.publish(roomID: roomID, frame: frame)
		}
	}

	public func subscribe(roomID: String) async -> AsyncStream<[UInt8]> {
		await subscribe(roomID: roomID, onNode: 0)
	}

	/// subscribe through a named node — the seam a cluster test uses to prove
	/// node 1 hears what node 0 published.
	public func subscribe(roomID: String, onNode index: Int) async -> AsyncStream<[UInt8]> {
		guard nodes.indices.contains(index) else {
			return AsyncStream { $0.finish() }
		}
		return await nodes[index].subscribe(roomID: roomID)
	}
}
