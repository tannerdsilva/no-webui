// the browser handle (D5).
//
// a capability kernel does not own a DOM node, a drawing surface, an image
// bitmap or a worker: the host does. the kernel holds a *handle* — a kind and a
// slot number — and releasing it tells the host to drop the resource. the type
// is noncopyable on purpose: a handle that could be duplicated would let two
// owners release one host slot, and the second release would free something
// else's resource.
//
// `discard self` is the release statement, and it needs both halves S1 measured:
// the type must be `@frozen` (so the compiler knows its layout at the discard
// site) *and* carry a `deinit` (so discarding is a real lifetime end rather
// than a no-op the compiler rejects). either alone fails with a distinct
// diagnostic — `@frozen` without a deinit says "discard has no effect", and a
// deinit without `@frozen` says the type is not frozen. the empty `deinit` was
// the backstop; it is now the second door onto the host release, so a handle
// dropped without an explicit `release()` still drops its host slot.
//
// `released` is what keeps the two doors from releasing one slot twice:
// `release()` flips it and calls the host, then `discard self` runs `deinit`,
// which sees the flag and does nothing. on the host build the door is a no-op,
// so a test can construct, inspect and consume a handle without a wasm
// toolchain.

/// a handle to a host-owned browser resource.
///
/// the pair `(kind, id)` is the whole value: `kind` says which host table the
/// slot lives in, `id` is the slot number the host minted. it is stable across
/// calls, so a kernel can keep one in a struct field and use it as a key.
@frozen
public struct BrowserHandle: ~Copyable, Sendable {
	/// the host resource table a handle's `id` indexes.
	///
	/// the raw values are the wire numbers `webui_core.handle_release` carries,
	/// so they are pinned here rather than derived from declaration order.
	public enum Kind: UInt8, Sendable, CaseIterable {
		/// a host document node.
		case dom = 0
		/// a 2d/webgl drawing surface.
		case surface = 1
		/// a decoded image bitmap.
		case image = 2
		/// a host timer slot.
		case timer = 3
		/// a host worker.
		case worker = 4
		/// a host file (a picked handle or a saved blob).
		case file = 5
	}

	/// the host table this handle indexes.
	public let kind: Kind
	/// the slot number the host minted.
	public let id: UInt32
	/// whether the host slot has already been released.
	private var released = false

	/// mint a handle from a kind and a host slot number.
	public init(kind: Kind, id: UInt32) {
		self.kind = kind
		self.id = id
	}

	/// release the host resource this handle names.
	///
	/// consuming: the value is spent by the release, so the same slot cannot be
	/// released twice through one handle.
	public consuming func release() {
		// `discard self` below runs `deinit`, which is the same door: flipping
		// the flag first is what makes an explicit release exactly one host
		// call rather than two.
		if !released {
			released = true
			releaseHostSlot(kind: kind, id: id)
		}
		discard self
	}

	/// the lifetime backstop: a handle dropped without an explicit release still
	/// ends here, and `discard self` is only legal because this exists.
	deinit {
		if !released {
			releaseHostSlot(kind: kind, id: id)
		}
	}
}

/// tell the host to drop one slot through `webui_core.handle_release`.
///
/// the facade carries the `#if os(WASI)` split, so a host build compiles the
/// call away instead of linking a wasm import that has no host.
private func releaseHostSlot(kind: BrowserHandle.Kind, id: UInt32) {
	WebUICore.releaseHandle(Int32(kind.rawValue), id: Int32(bitPattern: id))
}
