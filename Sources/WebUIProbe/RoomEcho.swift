import ServiceLifecycle
import WebUIServer
import WebUIWire

// MARK: - the room's leader echo
//
// `RoomIngress` fans an accepted frame out through the publisher a host
// attaches — `WebUIServer.send(binary:to:)` — because a room has no socket of
// its own. a `WebApp` owns its server and never hands it back, so the two room
// probes wrap the ingress instead: the frame the room would have published to
// the leader is returned to the connection that sent it.
//
// that is the same write, not a second one. `RoomIngress` refuses a durable
// frame from any connection but the leader's, and a presence frame only ever
// arrives on the one socket a page opens (the leader's — followers reach the
// room through the link shim's BroadcastChannel). so "the leader's connection"
// and "the sender's connection" are the same connection, and the reply path
// writes on the socket `attach` would have written on.
//
// the echo is limited to the two lanes the room fans out, and to frames the
// room accepted: a refusal already answers its own control frame.

/// the ingress, with the leader echo the publisher would otherwise carry.
struct RoomEcho: BinaryFrameIngress {
	let inner: RoomIngress

	func receive(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame] {
		let replies = await inner.receive(frame, connection: connection)
		// a refusal (or a bind's own answers) is the whole reply: nothing the
		// room would have fanned out happened.
		guard replies.isEmpty else { return replies }
		switch frame.header.laneKind {
		case .durableOp, .ephemeralPresence:
			return [frame]
		default:
			return replies
		}
	}

	func disconnected(connection: Int) async {
		await inner.disconnected(connection: connection)
	}
}
