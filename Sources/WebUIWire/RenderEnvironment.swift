import Synchronization

// the render-environment seam.
//
// the markup leaf renders a page; it does not know what a render *pass* is. two
// couplings reach the pass and stay in `WebUICore`:
//
// - control wiring: a `ControlBinding` recorded on an arena node is resolved at
//   render time — an unnamed one mints a component id through the router and
//   registers its handler in the session, an explicit one ships its routing
//   pair as-is. minting and registering are the router's, not the leaf's.
// - the form-post warning: a `<form method="post">` rendered with no render
//   context has nothing to intercept its submit, and the host says so once.
//
// both are closures installed once per process by `WebUICore`. an island never
// installs them: it has no router and no pass, so nothing is minted, nothing is
// registered and nothing is reported. the one part of the wiring that is pure
// data — an explicit id's routing pair — the leaf still renders itself, because
// it needs no pass to be correct.

/// the host hooks a render pass installs; `nil` until it does.
public struct RenderEnvironment: Sendable {
	/// resolve `controls` against the pass in force, as the routing pairs they
	/// contribute — `data-component-id`/`data-event`, in binding order.
	///
	/// the installed implementation owns every rule: an explicit id ships on
	/// every render, inside a pass or not; an unnamed binding mints an id and
	/// registers its handler when a pass is in force, and contributes nothing
	/// (with one warning naming `element`) when none is; a second binding on one
	/// element warns once, because a tag carries one routing pair.
	///
	/// `element` is the tag the warning names — the raw-render arm passes the
	/// shape it wraps, since it has no tag of its own.
	public var controlAttributes: @Sendable ([ControlBinding], String) -> [ElementAttribute]

	/// resolve `controls` against the pass in force, as the walk's identity
	/// scope makes them.
	///
	/// `scope` is the scope the element renders under and `ordinal` is the
	/// number of unnamed bindings that scope has already minted — the walk
	/// threads both through the render path, so an element's identity is
	/// derived from where it sits in the tree and never from a second
	/// TaskLocal. the default implementation forwards to
	/// ``controlAttributes``, which is what a host that has no scope-aware rule
	/// wants: its ids are the ones its own counter mints, at the root.
	public var scopedControlAttributes: @Sendable ([ControlBinding], String, IDToken, UInt64) -> [ElementAttribute]

	/// report a post form rendered outside a render pass. the installed
	/// implementation decides whether a pass is in force and keeps the warning
	/// to one line; the leaf calls it for every post form it renders.
	public var formWithoutRenderPass: @Sendable () -> Void

	/// one render pass emitted `id` more than once (host-only caller).
	public var duplicateControlID: @Sendable (String) -> Void

	/// a non-harvesting raw-render site's bytes named a `w-…` class the walk
	/// had no manifest to harvest (host-only caller).
	public var lostStyledClassInRawRender: @Sendable (String) -> Void

	public init(
		controlAttributes: @escaping @Sendable ([ControlBinding], String) -> [ElementAttribute],
		scopedControlAttributes: (@Sendable ([ControlBinding], String, IDToken, UInt64) -> [ElementAttribute])? = nil,
		formWithoutRenderPass: @escaping @Sendable () -> Void,
		duplicateControlID: (@Sendable (String) -> Void)? = nil,
		lostStyledClassInRawRender: (@Sendable (String) -> Void)? = nil
	) {
		self.controlAttributes = controlAttributes
		self.scopedControlAttributes = scopedControlAttributes
			?? { controls, element, _, _ in controlAttributes(controls, element) }
		self.formWithoutRenderPass = formWithoutRenderPass
		self.duplicateControlID = duplicateControlID ?? { _ in }
		self.lostStyledClassInRawRender = lostStyledClassInRawRender ?? { _ in }
	}

	/// the environment in force, or `nil` when no host has installed one.
	///
	/// `nil` is the island's state — and a static renderer's, which never makes a
	/// router. the leaf treats the two the way the framework always has: an
	/// explicit id still ships (it is a property of the control, and a page
	/// rendered with no pass still carries the ids its author named), an unnamed
	/// binding contributes nothing, because there is no pass to mint it.
	public static var current: RenderEnvironment? {
		#if !hasFeature(Embedded)
		if let taskLocal { return taskLocal }
		#endif
		return installed.withLock { $0 }
	}

	#if !hasFeature(Embedded)
	/// a per-task environment that outranks the process-wide install.
	///
	/// tests swap a counting hook in through `$taskLocal.withValue(_:operation:)`
	/// so the hook is visible only to the task that installed it: a test running
	/// in parallel cannot clobber it, and its reports cannot leak into another
	/// test's counter. host-only: the embedded leaf keeps the plain install read.
	@TaskLocal package static var taskLocal: RenderEnvironment? = nil
	#endif

	/// install the host implementation. `WebUICore` calls this at its first
	/// render door (`EventRouter.init`); installing twice is idempotent.
	public static func install(_ environment: RenderEnvironment) {
		installed.withLock { $0 = environment }
	}
}

/// the process-wide slot. `Mutex` is embedded-clean (the arena's chunks use it
/// for the same reason), so the seam costs the leaf no runtime.
private let installed: Mutex<RenderEnvironment?> = Mutex(nil)
