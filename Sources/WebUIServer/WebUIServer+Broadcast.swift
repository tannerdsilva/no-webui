import WebUI
import WebUIWire

// MARK: - session patch sink
//
// the server's doors for a producer that has no inbound event to answer: a
// scene observation pushes a fragment update to one session's sockets, and a
// host broadcasts a typed patch to every connected page. every door no-ops on
// empty input, before `start()` and when no socket is bound to the session;
// none ever reaches a socket bound to another session.

extension WebUIServer: SessionPatchSink {
	/// push one or more fragment updates to the sockets bound to `session`.
	///
	/// an empty list is a no-op. no-op before `start()` and when no socket is
	/// bound to `session`; never reaches a socket bound to another session.
	public func push(_ updates: [FragmentUpdate], to session: RenderSessionID) async {
		guard !updates.isEmpty else { return }
		await pushFrame(.update(fragments: updates), to: session)
	}

	/// materialize typed fragment patches into one update frame and push it to
	/// the sockets bound to `session`.
	///
	/// each patch renders through ``FragmentUpdate/init(_:)`` once, in this
	/// call. an empty list is a no-op. no-op before `start()` and when no
	/// socket is bound to `session`; never reaches a socket bound to another
	/// session.
	public func push(_ patches: [FragmentPatch], to session: RenderSessionID) async {
		guard !patches.isEmpty else { return }
		await pushFrame(.update(fragments: patches.map { FragmentUpdate($0) }), to: session)
	}

	/// push one typed-patch update frame to every connected page.
	///
	/// reuses the existing hub `broadcast(_ updates:)`; an empty list is a
	/// no-op. no-op before `start()`; still reaches every connected page.
	public func broadcast(_ patches: [FragmentPatch]) async {
		guard !patches.isEmpty else { return }
		await broadcast(patches.map { FragmentUpdate($0) })
	}

	/// push one typed-patch update frame to every connected page, labelled.
	///
	/// the labelled spelling beside the unlabelled `broadcast(_ patches:)`:
	/// an array literal at a call site no longer needs a
	/// `let patches: [FragmentPatch]` binding to pick this door over
	/// `broadcast(_ updates:)`. reuses the existing hub
	/// `broadcast(_ updates:)`; an empty list is a no-op. no-op before
	/// `start()`; still reaches every connected page.
	public func broadcast(patches: [FragmentPatch]) async {
		guard !patches.isEmpty else { return }
		await broadcast(patches.map { FragmentUpdate($0) })
	}

	/// push one wire frame to the sockets bound to `session`.
	///
	/// no-op before `start()` and when no socket is bound to `session`; never
	/// reaches a socket bound to another session.
	public func send(_ frame: WSOutgoing, to session: RenderSessionID) async {
		await pushFrame(frame, to: session)
	}
}
