// the browser handle (D5).
//
// a capability kernel does not own a DOM node, a canvas, an image bitmap or a
// worker: the host does. the kernel holds a *handle* — a kind and a slot number
// — and releasing it tells the host to drop the resource. the type is
// noncopyable on purpose: a handle that could be duplicated would let two
// owners release one host slot, and the second release would free something
// else's resource.
//
// `discard self` is the release statement, and it needs both halves S1 measured:
// the type must be `@frozen` (so the compiler knows its layout at the discard
// site) *and* carry a `deinit` (so discarding is a real lifetime end rather
// than a no-op the compiler rejects). either alone fails with a distinct
// diagnostic — `@frozen` without a deinit says "discard has no effect", and a
// deinit without `@frozen` says the type is not frozen. the empty `deinit` is
// the backstop: a handle dropped without an explicit `release()` still ends its
// lifetime, which is the property a test can rely on.
//
// the host stub is the same type on every platform: a host build has no host
// slots to release, so `release()` is the same discard and a test can construct,
// inspect and consume one without a wasm toolchain.

/// a handle to a host-owned browser resource.
///
/// the pair `(kind, id)` is the whole value: `kind` says which host table the
/// slot lives in, `id` is the slot number the host minted. it is stable across
/// calls, so a kernel can keep one in a struct field and use it as a key.
@frozen
public struct BrowserHandle: ~Copyable, Sendable {
	/// the host resource table a handle's `id` indexes.
	///
	/// the raw values are the wire numbers the host switches on, so they are
	/// pinned here rather than derived from declaration order.
	public enum Kind: UInt8, Sendable, CaseIterable {
		/// a host document node.
		case dom = 0
		/// a canvas 2d drawing surface.
		case canvas = 1
		/// a decoded image bitmap.
		case image = 2
		/// a host timer slot.
		case timer = 3
		/// a host worker.
		case worker = 4
		/// a text editor surface.
		case editor = 5
	}

	/// the host table this handle indexes.
	public let kind: Kind
	/// the slot number the host minted.
	public let id: UInt32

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
		discard self
	}

	/// the lifetime backstop: a handle dropped without an explicit release still
	/// ends here, and `discard self` is only legal because this exists.
	deinit {}
}
