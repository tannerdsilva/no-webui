import WebUIWire

// MARK: - binary ingress
//
// the seam a room transport mounts through. `WebUIServer` already decodes and
// bounds every WUI2 frame (the 16-byte header, the per-frame budget, the
// close codes); what it deliberately does not own is what a durable op or a
// presence slot *means*. a host that mounts rooms supplies this port and the
// server hands it the decoded frame plus the connection it arrived on.
//
// the server keeps the two laws that matter:
//
// - the frame is decoded once and bounded before it reaches the ingress, so a
//   conformer never sees a short header or an oversized payload;
// - a reply is written to the *same* socket, never broadcast. fan-out is the
//   host's decision (a room publishes through its backplane), so a catch-up
//   answer cannot accidentally reach every page.
//
// `connection` is the server's stable per-socket id: the same value a host
// reads from a later frame, so a peer binding survives as long as the socket.

/// a host's room transport, mounted on `WebUIServerConfig/binaryIngress`.
public protocol BinaryFrameIngress: Sendable {
	/// handle one decoded WUI2 frame from `connection`.
	///
	/// the returned frames are written back to that socket in order. an empty
	/// array is the common case: a durable op is fanned out by the room, not
	/// answered to its author.
	func receive(_ frame: WSBinaryFrame, connection: Int) async -> [WSBinaryFrame]

	/// the socket is gone; release anything keyed by `connection`.
	func disconnected(connection: Int) async
}

extension BinaryFrameIngress {
	/// the default: a conformer with no per-connection state has nothing to
	/// release.
	public func disconnected(connection: Int) async {}
}
