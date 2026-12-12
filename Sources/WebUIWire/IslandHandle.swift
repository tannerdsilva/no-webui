// the compile-time seam descriptors a capability island, a gfx surface, and a
// collaboration room are named through.
//
// every one of these used to be an untyped `String` a caller could misspell:
// the island name the engine grants, the asset url it fetches, the verb a
// surface shim dispatches, and the room a document commit lands in. the types
// here are the door — a call site that takes `IslandHandle` cannot be handed a
// button label, and a `RoomID` cannot be handed a page title.
//
// this file is Foundation-free on purpose: it is part of the wire leaf, and an
// island artifact links the wire.

// MARK: - IslandHandle

/// one capability island's identity: the grant name, the artifact url, the
/// hostcall capabilities its mount declares, and whether it re-renders at the
/// measured container width.
///
/// the handle is a value, so a page, a document manifest and a wasm entry point
/// can each carry the same island identity without parsing rendered html.
public struct IslandHandle: Sendable, Hashable {
	/// the capability grant. the engine mounts a `data-webui-island="<name>"`
	/// region only for a name the page's emitted config carries.
	public let name: String
	/// the artifact url the engine fetches lazily on first mount.
	public let assetURL: String
	/// the hostcall capabilities this mount declares.
	public let capabilities: ClientCapabilities
	/// whether the engine re-renders the region at its measured container width
	/// (on mount and on every resize).
	public let resizes: Bool

	/// one island identity.
	///
	/// `assetURL` defaults to the engine's own lazy-fetch path
	/// (`/__assets/webui-<name>.wasm`, the one spelling the engine asks for), so
	/// the common case names the island and nothing else. a host that serves the
	/// artifact from a different path passes one explicitly.
	public init(
		name: String,
		assetURL: String? = nil,
		capabilities: ClientCapabilities = [],
		resizes: Bool = false
	) {
		self.name = name
		self.assetURL = assetURL ?? IslandHandle.assetURL(for: name)
		self.capabilities = capabilities
		self.resizes = resizes
	}

	/// the engine's lazy-fetch path for an island artifact: `/__assets/webui-<name>.wasm`.
	///
	/// this spelling is a wire contract — the engine builds the same url from the
	/// grant name, so changing it here without changing the client breaks the
	/// first mount.
	public static func assetURL(for name: String) -> String {
		"/__assets/webui-" + name + ".wasm"
	}

	/// whether the engine would grant this island. an empty name is never granted,
	/// so a handle built from a default-initialized name mounts nothing.
	public var isGrantable: Bool {
		!name.isEmpty
	}
}

// MARK: - GfxSurfaceKind

/// the five families of gfx surface the framework draws: the canva workspace,
/// the sheets grid, the document surface, a raw webgl2 canvas, and the
/// signature pad.
///
/// the raw value is the wire spelling — the token a surface tags its mount with
/// and the token a `GfxAction`'s verb is scoped to.
public enum GfxSurfaceKind: String, CaseIterable, Sendable, Hashable {
	/// the infinite-canvas workspace.
	case canva
	/// the sheets grid.
	case sheet
	/// the document editing surface.
	case doc
	/// a raw webgl2 canvas.
	case webgl2
	/// the signature pad.
	case signature
}

// MARK: - GfxAction

/// one verb a gfx surface dispatches, spelled the way the surface shim reads it
/// out of `data-gfx-action`.
///
/// a conformer is a closed enum of the verbs one surface owns (the canva
/// toolbar, the sheets scroll controls, the signature pad's export), so the
/// verb a button carries and the verb a shim handles are the same declaration.
/// the protocol never stores an existential: every door that takes one uses
/// `some GfxAction`, and the surface writes ``wireVerb`` into the attribute.
public protocol GfxAction: Sendable, Hashable {
	/// the verb string the shim matches, e.g. `signature-export`.
	var wireVerb: String { get }
}

extension GfxAction {
	/// the attribute a surface shim dispatches on: `data-gfx-action`.
	public var attributeName: String { "data-gfx-action" }
}

/// a gfx verb with no enum behind it — the door a call site still holding a
/// plain string can pass while its typed vocabulary is being adopted.
public struct GfxVerb: GfxAction, ExpressibleByStringLiteral {
	/// the verb string the shim matches.
	public let wireVerb: String

	public init(_ wireVerb: String) {
		self.wireVerb = wireVerb
	}

	public init(stringLiteral value: String) {
		self.wireVerb = value
	}
}

// MARK: - RoomID

/// the identity of one collaboration room: the scope a live document's canonical
/// op log, its subscribers and its idle clock are keyed by.
///
/// a room id is opaque on the wire. ``RoomID(_:)`` is the bare spelling the
/// server's own rooms use today (`canva`, `docs`); ``RoomID(namespace:name:)``
/// is the scoped spelling a workspace uses when two surfaces both keep a room
/// called `main`.
public struct RoomID: Sendable, Hashable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
	/// the wire spelling.
	public let rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// a room id from its bare wire spelling.
	public init(_ rawValue: String) {
		self.rawValue = rawValue
	}

	public init(stringLiteral value: String) {
		self.rawValue = value
	}

	/// a room id inside `namespace`, spelled `<namespace>:<name>`.
	public init(namespace: String, name: String) {
		self.rawValue = namespace + ":" + name
	}

	/// the wire spelling.
	public var description: String { rawValue }

	/// whether the id names no room; an empty id is never resident.
	public var isEmpty: Bool { rawValue.isEmpty }
}

// MARK: - RoomScope

/// the compile-time door a workspace's room vocabulary conforms to.
///
/// a conformer is an enum (or a value) that names one room inside a namespace,
/// so a room id is derived rather than typed: two workspaces that both keep a
/// `main` room cannot collide, and a call site cannot spell a room the scope
/// does not declare.
public protocol RoomScope: Sendable {
	/// the namespace every room in this scope shares, e.g. `canva`.
	static var namespace: String { get }
	/// this room's name inside the namespace, e.g. `main`.
	var roomName: String { get }
	/// the room's identity on the wire.
	///
	/// a **requirement**, not only an extension property: `RoomIngress(room: some
	/// RoomScope)` calls it generically, and a generic call reads the protocol
	/// witness — so a conformer that must keep a legacy wire spelling overrides
	/// this, and the override is what the generic door sees. leaving it as an
	/// extension-only member silently substituted `<namespace>:<name>` for the
	/// conformer's own spelling (the `DOMTarget.idToken` trap again).
	var roomID: RoomID { get }
}

extension RoomScope {
	/// the scoped room id: `<namespace>:<roomName>`.
	public var roomID: RoomID {
		RoomID(namespace: Self.namespace, name: roomName)
	}
}
