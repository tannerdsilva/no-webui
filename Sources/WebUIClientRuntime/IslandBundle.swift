// MARK: - the island bundle
//
// one executable artifact, one linear memory, one runtime floor, N capabilities:
// a bundle registers several islands behind the same five wire exports. the
// engine already sends `{name, args, region}` to `webui_render_region` and
// `{region, action, value}` to `webui_dispatch_event`, so a bundle multiplexes
// on data the wire already carries — no protocol change, one additive
// introspection export (`webui_bundle_info`, compiled only when the island
// plugin defines `WEBUI_BUNDLE` for a bundle product).
//
// the authoring surface is one type in one file: a conformer lists its islands
// with the result builder below and gets `main()` from the protocol extension,
// so
//
//     @main struct SpecAppBundle: IslandBundle {
//         static var islands: IslandList { CounterIsland.self }
//     }
//
// is the whole client side. `Island`/`InteractiveIsland` and `IslandBundle`
// are disjoint protocols, so `IslandEntry.run(MyIsland.self)` and
// `IslandEntry.run(MyBundle.self)` stay unambiguous.

import Synchronization
import WebUIWire

// MARK: - the bundle contract

/// one executable artifact that registers several islands behind the shared
/// wire exports.
///
/// the builder collects each member's name, resize flag, interactivity and
/// grant; ``capabilities`` is the union of every member's grant, and the
/// plugin's import audit and the exported ABI surface derive from it.
public protocol IslandBundle {
	/// the islands this bundle registers, collected by ``IslandBundleBuilder``.
	@IslandBundleBuilder
	static var islands: IslandList { get }

	/// the union of every member's grant. the plugin's import audit and the
	/// exported ABI surface derive from it.
	static var capabilities: ClientCapabilities { get }
}

public extension IslandBundle {
	/// the union of every member's declared grant.
	///
	/// derived from ``islands``, so a bundle that declares nothing explicit
	/// still reports exactly what its members asked for; a conformer whose
	/// artifact declares a wider grant may override it.
	static var capabilities: ClientCapabilities {
		islands.members.reduce(into: ClientCapabilities()) { union, member in
			union.formUnion(member.grant)
		}
	}

	/// the artifact's entry point: install every member as the capability table.
	///
	/// provided here so `@main struct SpecAppBundle: IslandBundle {}` needs no
	/// `main.swift` of its own — the same shape `ParsableCommand` gives its
	/// conformers. on a host build this is a no-op, exactly as the
	/// single-island `IslandEntry.run` overloads are.
	static func main() {
		IslandEntry.run(Self.self)
	}
}

// MARK: - the member list

/// the members a bundle registers, in declaration order.
public struct IslandList: Sendable {
	/// the registered members, in the order the builder collected them.
	public let members: [IslandMember]

	/// an empty list — the `nil` branch of an optional builder block.
	public static let empty = IslandList(members: [])

	init(members: [IslandMember]) {
		self.members = members
	}
}

/// type-erased registration: a member's name and metadata plus the closures
/// the wire exports route through the registry.
///
/// the builder is the one constructor; a consumer reads the metadata to
/// introspect a bundle and never builds a member by hand.
public struct IslandMember: Sendable {
	/// the island's declared name — the routing key a render envelope carries.
	public let name: String
	/// whether the engine re-renders the region at its measured container width.
	public let resizes: Bool
	/// whether the member holds per-region state and answers dispatch frames.
	public let isInteractive: Bool
	/// the member's declared capability grant.
	public let grant: ClientCapabilities

	/// the binary event channels a client feature owns; empty for an island.
	public let channels: [FeatureChannel]

	/// whether the member is a client feature — a bundle member without a
	/// region, addressed by channel — rather than an island.
	public let isFeature: Bool

	/// args payload (with the region folded in for an interactive member) → html.
	package let render: @Sendable (String) -> String
	/// region, action, value → html; `nil` for a static member.
	package let dispatch: (@Sendable (String, String, String?) -> String?)?
	/// one binary host event, handed to the member's own region table.
	package let handleEvent: (@Sendable (Int32, UnsafeRawPointer?, Int) -> Int32)?
	/// one frame tick, repainting the member's live regions.
	package let renderHost: (@Sendable (Double) -> Int32)?

	init(
		name: String,
		resizes: Bool,
		isInteractive: Bool,
		grant: ClientCapabilities,
		channels: [FeatureChannel] = [],
		isFeature: Bool = false,
		render: @escaping @Sendable (String) -> String,
		dispatch: (@Sendable (String, String, String?) -> String?)? = nil,
		handleEvent: (@Sendable (Int32, UnsafeRawPointer?, Int) -> Int32)? = nil,
		renderHost: (@Sendable (Double) -> Int32)? = nil
	) {
		self.name = name
		self.resizes = resizes
		self.isInteractive = isInteractive
		self.grant = grant
		self.channels = channels
		self.isFeature = isFeature
		self.render = render
		self.dispatch = dispatch
		self.handleEvent = handleEvent
		self.renderHost = renderHost
	}
}

extension IslandMember {
	/// a static string island's member: the mount args' `{input, width}` decoded
	/// by the ascii known-key scanner, `body(input, width:)` rendered to html.
	///
	/// the same door `IslandEntry.run` installs for a single-island artifact;
	/// a malformed mount degrades to the empty input with no width. an island
	/// that declares ``Island/argsStyle`` as `.wholeArgs` takes the `runArgs`
	/// door instead: the args object is handed to `body` verbatim and the
	/// measured width is read out of the same object.
	init<I: Island>(island _: I.Type) where I.Input == String {
		self.init(
			name: I.name,
			resizes: I.resizes,
			isInteractive: false,
			grant: I.capabilities,
			render: { argsJSON in
				switch I.argsStyle {
				case .envelope:
					let mount = IslandEnvelopeScanner.stringMount(argsJSON)
					let width = I.resizes ? mount?.width : nil
					return I.body(mount?.input ?? "", width: width).markup.html
				case .wholeArgs:
					let width = I.resizes ? IslandEnvelopeScanner.width(argsJSON) : nil
					return I.body(argsJSON, width: width).markup.html
				}
			}
		)
	}

	/// a static typed island's member: the mount args' versioned `WUI1` frame
	/// (`IslandEnvelope.decodeMount`) is the whole input, `body(payload,
	/// width:)` rendered to html.
	///
	/// the same door `IslandEntry.run<I, P>` installs for a single-island
	/// artifact; a frame that does not decode returns the empty html, which
	/// the engine reads as "keep the server-rendered fallback".
	init<I: Island, P: IslandPayloadEncodable & IslandPayloadDecodable>(island _: I.Type) where I.Input == P {
		self.init(
			name: I.name,
			resizes: I.resizes,
			isInteractive: false,
			grant: I.capabilities,
			render: { argsJSON in
				guard let mount: (payload: P, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
					return ""
				}
				let width = I.resizes ? mount.width : nil
				return I.body(mount.payload, width: width).markup.html
			}
		)
	}

	/// an interactive string island's member: one region table per member, the
	/// renderer seeding a region from its mount input and the dispatch and
	/// binary host doors stepping that region's state.
	init<I: InteractiveIsland>(interactive _: I.Type) where I.Input == String {
		let regions = InteractiveRegionTable<I>()
		self.init(
			name: I.name,
			resizes: I.resizes,
			isInteractive: true,
			grant: I.capabilities,
			render: { argsJSON in
				let mount = IslandEnvelopeScanner.stringMount(argsJSON)
				let width = I.resizes ? mount?.width : nil
				return regions.render(
					region: mount?.region ?? "",
					input: mount?.input ?? "",
					width: width
				)
			},
			dispatch: { region, action, value in
				regions.dispatch(region: region, wireAction: action, value: value)
			},
			handleEvent: { channel, pointer, length in
				regions.handle(channel: channel, pointer: pointer, length: length)
			},
			renderHost: { nowMilliseconds in
				regions.renderHost(nowMilliseconds: nowMilliseconds)
			}
		)
	}

	/// an interactive typed island's member: the same region table and the
	/// same render/dispatch/event/frame doors as the string member, with the
	/// versioned frame as the whole input (mirrors `IslandEntry.installTypedDoors`).
	///
	/// a frame that does not decode returns the empty html, as the single-island
	/// typed door does; the region is not seeded, so a later dispatch for it is
	/// a no-op and the engine keeps the server-rendered fallback.
	init<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(interactive _: I.Type) where I.Input == P {
		let regions = InteractiveRegionTable<I>()
		self.init(
			name: I.name,
			resizes: I.resizes,
			isInteractive: true,
			grant: I.capabilities,
			render: { argsJSON in
				guard let mount: (payload: P, width: Int?) = IslandEnvelope.decodeMount(argsJSON) else {
					return ""
				}
				let width = I.resizes ? mount.width : nil
				return regions.render(
					region: IslandEnvelopeScanner.region(argsJSON),
					input: mount.payload,
					width: width
				)
			},
			dispatch: { region, action, value in
				regions.dispatch(region: region, wireAction: action, value: value)
			},
			handleEvent: { channel, pointer, length in
				regions.handle(channel: channel, pointer: pointer, length: length)
			},
			renderHost: { nowMilliseconds in
				regions.renderHost(nowMilliseconds: nowMilliseconds)
			}
		)
	}

	/// a client feature's member: a bundle member without a region, named and
	/// addressed by channel instead of region.
	///
	/// `render` answers the empty string and is never called for a feature;
	/// its binary event door decodes the channel payload into a
	/// ``FeatureEvent`` and runs `F.handle` through a production
	/// ``WasmHostSink``, and its frame door runs `F.frame` the same way. both
	/// outcomes go through ``FeatureRuntime/apply(_:sink:)`` so an `.ops`
	/// outcome is encoded and applied exactly as a feature that calls
	/// `sink.applyDOMOps` directly.
	///
	/// the channel default is the law: a `.domOps` feature that declares no
	/// ``ClientFeature/channels`` is bound to `FeatureChannel.domAction` (16),
	/// the channel the engine delivers every `data-island-action` dispatch on.
	/// a feature with explicit channels gets exactly those.
	init<F: ClientFeature>(feature _: F.Type) {
		let channels = F.channels.isEmpty && F.capabilities.contains(.domOps)
			? [FeatureChannel.domAction]
			: F.channels
		self.init(
			name: F.name,
			resizes: false,
			isInteractive: false,
			grant: F.capabilities,
			channels: channels,
			isFeature: true,
			render: { _ in "" },
			handleEvent: { channel, pointer, length in
				var sink = WasmHostSink()
				let event = FeatureEvent(channel: channel, pointer: pointer, length: length)
				let outcome = F.handle(event, sink: &sink)
				return FeatureRuntime.apply(outcome, sink: &sink)
			},
			renderHost: { nowMilliseconds in
				var sink = WasmHostSink()
				let outcome = F.frame(nowMilliseconds, sink: &sink)
				return FeatureRuntime.apply(outcome, sink: &sink)
			}
		)
	}
}

// MARK: - the result builder

/// the result builder that collects a bundle's islands.
///
/// each expression is an island or feature *type* — `CounterIsland.self`,
/// `TableSortFeature.self` — and builds one member. `Island` and
/// `InteractiveIsland` are disjoint protocols, so the two
/// `buildExpression` arms never compete for a conformer; a type conforming to
/// both is refused at compile time. `ClientFeature` is a third disjoint
/// protocol: a feature is a bundle member without a region, addressed by
/// channel.
///
/// each island door has a string arm (`Input == String`: the engine's
/// `{input, width}` mount envelope) and a typed arm (`Input` a
/// `IslandPayloadEncodable & IslandPayloadDecodable` payload: the versioned
/// `WUI1` frame is the whole input). `String` satisfies the payload bound, so
/// the string arm is the more constrained (`I.Input == String`) match and
/// wins for a string island; a typed island only matches the typed arm.
@resultBuilder
public enum IslandBundleBuilder {
	/// a static string island.
	public static func buildExpression<I: Island>(_ type: I.Type) -> IslandList where I.Input == String {
		IslandList(members: [IslandMember(island: I.self)])
	}

	/// a static typed island: the mount args' versioned frame is the whole
	/// input (`IslandEnvelope.decodeMount`).
	public static func buildExpression<I: Island, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) -> IslandList where I.Input == P {
		IslandList(members: [IslandMember(island: I.self)])
	}

	/// an interactive string island.
	public static func buildExpression<I: InteractiveIsland>(_ type: I.Type) -> IslandList where I.Input == String {
		IslandList(members: [IslandMember(interactive: I.self)])
	}

	/// an interactive typed island: the mount args' versioned frame is the
	/// whole input, and the member's region table seeds from the decoded
	/// payload.
	public static func buildExpression<I: InteractiveIsland, P: IslandPayloadEncodable & IslandPayloadDecodable>(_ type: I.Type) -> IslandList where I.Input == P {
		IslandList(members: [IslandMember(interactive: I.self)])
	}

	/// a client feature: a member without a region, addressed by channel.
	public static func buildExpression<F: ClientFeature>(_ type: F.Type) -> IslandList {
		IslandList(members: [IslandMember(feature: F.self)])
	}

	/// every expression in a block, in declaration order.
	public static func buildBlock(_ parts: IslandList...) -> IslandList {
		// an explicit closure, not `flatMap(\.members)`: embedded swift refuses
		// key-path literals
		IslandList(members: parts.flatMap { $0.members })
	}

	/// an `if` without an `else`: the false branch contributes nothing.
	public static func buildOptional(_ part: IslandList?) -> IslandList {
		part ?? .empty
	}

	/// the taken branch of an `if`/`else`.
	public static func buildEither(first part: IslandList) -> IslandList {
		part
	}

	/// the other branch of an `if`/`else`.
	public static func buildEither(second part: IslandList) -> IslandList {
		part
	}

	/// an `if #available` block.
	public static func buildLimitedAvailability(_ part: IslandList) -> IslandList {
		part
	}
}

// MARK: - the routing tables

/// the bundle's routing tables: member name → member, region → member name,
/// and the event-channel tables a feature registers on.
///
/// one table per artifact, installed once by the bundle `IslandEntry.run`
/// overload. a render envelope resolves its `name` through it and
/// records the region it rendered; a dispatch frame resolves its region back
/// to the member that last rendered it; a binary host event resolves its
/// channel through the `Int32` feature table first, then falls back to the
/// islands' own member walk. unknown names, regions and channels resolve to
/// `nil`, which every export answers as `0` — the same degrade an unmapped
/// region gets.
public enum BundleRegistry {
	/// the tables, behind one lock. wasm execution is single-threaded, but a
	/// host test may drive them concurrently.
	private struct Tables: Sendable {
		var members: [String: IslandMember] = [:]
		var regions: [String: String] = [:]
		var channels: [String: String] = [:]
		var featureChannels: [Int32: String] = [:]

		mutating func install(_ list: IslandList) {
			members = [:]
			regions = [:]
			channels = [:]
			featureChannels = [:]
			// an empty name is never granted, and a duplicate keeps the first
			// declaration (the plugin's name audit rejects duplicates at build
			// time, so the runtime refuses to let a later one hijack a route)
			for member in list.members where !member.name.isEmpty && members[member.name] == nil {
				members[member.name] = member
				// a feature's channels bind on install; first declaration wins a
				// contested channel, exactly as it wins a contested name
				for channel in member.channels where featureChannels[channel.rawValue] == nil {
					featureChannels[channel.rawValue] = member.name
				}
			}
		}

		func member(named name: String) -> IslandMember? {
			members[name]
		}

		mutating func register(region: String, member name: String) {
			guard !region.isEmpty, members[name] != nil else { return }
			regions[region] = name
		}

		func member(forRegion region: String) -> IslandMember? {
			regions[region].flatMap { members[$0] }
		}

		mutating func register(channel: String, member name: String) {
			guard !channel.isEmpty, members[name] != nil else { return }
			channels[channel] = name
		}

		func member(forChannel channel: String) -> IslandMember? {
			channels[channel].flatMap { members[$0] }
		}

		mutating func register(channel: Int32, member name: String) {
			guard members[name] != nil else { return }
			featureChannels[channel] = name
		}

		func member(forChannel channel: Int32) -> IslandMember? {
			featureChannels[channel].flatMap { members[$0] }
		}

		/// the members in name order — the deterministic order `infoJSON` and
		/// the binary-door walk use, independent of declaration order.
		var orderedMembers: [IslandMember] {
			members.values.sorted { $0.name < $1.name }
		}

		/// resolve one outer render envelope: the member its `name` names and
		/// the args payload that member renders. an interactive member's
		/// region is recorded so a dispatch frame routes back to it; a static
		/// member has no dispatch and records none.
		mutating func route(envelope: String) -> (member: IslandMember, argsJSON: String)? {
			let name = IslandEnvelopeScanner.envelopeName(envelope)
			// a feature has no region: an envelope naming one is unmapped
			guard !name.isEmpty, let member = members[name], !member.isFeature else { return nil }
			let argsJSON = IslandEnvelopeScanner.renderArgs(envelope, interactive: member.isInteractive)
			if member.isInteractive {
				let region = IslandEnvelopeScanner.region(envelope)
				if !region.isEmpty { regions[region] = name }
			}
			return (member, argsJSON)
		}

		/// the `webui_bundle_info` payload: `schema`, then each member's name,
		/// resize flag, grant names in canonical bit order and feature channel
		/// wire numbers (empty for an island or a feature with no channels).
		var infoJSON: String {
			var out = "{\"schema\":1,\"islands\":["
			for (index, member) in orderedMembers.enumerated() {
				if index > 0 { out += "," }
				out += "{\"name\":"
				out += JSONString.quote(member.name)
				out += ",\"resizes\":"
				out += member.resizes ? "true" : "false"
				out += ",\"grants\":["
				for (grantIndex, grant) in member.grant.names.enumerated() {
					if grantIndex > 0 { out += "," }
					out += JSONString.quote(grant)
				}
				out += "],\"channels\":["
				for (channelIndex, channel) in member.channels.enumerated() {
					if channelIndex > 0 { out += "," }
					out += String(channel.rawValue)
				}
				out += "]}"
			}
			out += "]}"
			return out
		}
	}

	private static let tables = Mutex(Tables())

	/// install `list` as this artifact's capability table, replacing what was there.
	///
	/// a duplicate member name keeps the first declaration; an empty name is
	/// never registered.
	public static func install(_ list: IslandList) {
		tables.withLock { $0.install(list) }
	}

	/// the member registered under `name`, or `nil`.
	public static func member(named name: String) -> IslandMember? {
		tables.withLock { $0.member(named: name) }
	}

	/// record that `region` was last rendered by the member named `name`.
	///
	/// an empty region, or a name no member answers to, is refused.
	package static func register(region: String, member name: String) {
		tables.withLock { $0.register(region: region, member: name) }
	}

	/// the member that last rendered `region`, or `nil`.
	public static func member(forRegion region: String) -> IslandMember? {
		tables.withLock { $0.member(forRegion: region) }
	}

	/// bind an event-channel key to the member named `name` (the string seam).
	///
	/// an empty channel or an unknown member name is refused.
	package static func register(channel: String, member name: String) {
		tables.withLock { $0.register(channel: channel, member: name) }
	}

	/// the member bound to `channel` (the string seam), or `nil`.
	package static func member(forChannel channel: String) -> IslandMember? {
		tables.withLock { $0.member(forChannel: channel) }
	}

	/// bind a feature's binary event `channel` to the member named `name`.
	///
	/// ``install(_:)`` fills this table from every member's declared
	/// ``IslandMember/channels``; this door rebinds a channel by hand. an
	/// unknown member name is refused.
	public static func register(channel: Int32, member name: String) {
		tables.withLock { $0.register(channel: channel, member: name) }
	}

	/// the member bound to the binary event `channel`, or `nil`.
	public static func member(forChannel channel: Int32) -> IslandMember? {
		tables.withLock { $0.member(forChannel: channel) }
	}

	/// bind a feature's typed `channel` to the member named `name`.
	///
	/// the typed spelling over ``register(channel: Int32, member:)``; an
	/// unknown member name is refused.
	public static func register(channel: FeatureChannel, member name: String) {
		tables.withLock { $0.register(channel: channel.rawValue, member: name) }
	}

	/// the member bound to the typed `channel`, or `nil`.
	public static func member(forChannel channel: FeatureChannel) -> IslandMember? {
		tables.withLock { $0.member(forChannel: channel.rawValue) }
	}

	/// the `webui_bundle_info` payload, compact ascii json:
	/// `{"schema":1,"islands":[{"name":…,"resizes":…,"grants":[…],"channels":[…]},…]}`.
	/// `channels` carries each member's feature-channel wire numbers (empty
	/// for an island); the engine loader reads it into `mod.featureChannels`.
	public static var infoJSON: String {
		tables.withLock { $0.infoJSON }
	}

	// MARK: - the host-testable routing doors

	/// resolve a render envelope through the table: records an interactive
	/// member's region and returns the member with the args payload it renders.
	package static func route(envelope: String) -> (member: IslandMember, argsJSON: String)? {
		tables.withLock { $0.route(envelope: envelope) }
	}

	/// render one outer envelope (`{name, args, region}`) through the table;
	/// `nil` for an unknown member name (the export answers `0`).
	package static func render(envelope: String) -> String? {
		guard let routed = route(envelope: envelope) else { return nil }
		return routed.member.render(routed.argsJSON)
	}

	/// dispatch one local action frame to the member that last rendered its
	/// region; `nil` for an unknown region (the export answers `0`).
	package static func dispatch(region: String, action: String, value: String?) -> String? {
		guard let member = member(forRegion: region) else { return nil }
		return member.dispatch?(region, action, value)
	}

	/// deliver one binary host event: a feature bound to `channel` receives it,
	/// otherwise the islands' own region tables walk it (region events, link
	/// frames); `1` when any member consumed it, `0` for an unknown channel.
	///
	/// the channel table is consulted before the island walk, so a feature's
	/// channels are its own; features are excluded from the fallback walk so
	/// they never see an island's region channel.
	package static func handleEvent(channel: Int32, pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		if let feature = tables.withLock({ $0.member(forChannel: channel) }) {
			guard let handle = feature.handleEvent else { return 0 }
			return handle(channel, pointer, length)
		}
		var consumed: Int32 = 0
		for member in orderedIslandMembers {
			guard let handle = member.handleEvent else { continue }
			if handle(channel, pointer, length) != 0 { consumed = 1 }
		}
		return consumed
	}

	/// repaint for one frame tick: every member's `renderHost`, so an island's
	/// live regions repaint and a client feature's ``ClientFeature/frame(_:sink:)``
	/// runs; `1` when any member rendered.
	package static func renderHost(nowMilliseconds: Double) -> Int32 {
		var rendered: Int32 = 0
		for member in orderedMembers {
			guard let renderHost = member.renderHost else { continue }
			if renderHost(nowMilliseconds) != 0 { rendered = 1 }
		}
		return rendered
	}

	/// a snapshot of the members in name order, taken under the lock so the
	/// binary doors walk it without holding the lock across a member's render.
	private static var orderedMembers: [IslandMember] {
		tables.withLock { $0.orderedMembers }
	}

	/// the island members in name order — the set the binary event fallback
	/// walks; features are addressed only by their own channels.
	private static var orderedIslandMembers: [IslandMember] {
		tables.withLock { $0.orderedMembers.filter { !$0.isFeature } }
	}
}

// MARK: - the bundle entry point

public extension IslandEntry {
	/// install every member of `bundle` as this artifact's capability table.
	///
	/// the bundle's union grant drives the client ABI: when it is non-empty the
	/// ABI installs once and its event/frame hooks walk the registry (features
	/// by channel first, then the members' region tables — each member's table
	/// only answers for the regions it rendered; feature frame hooks ride the
	/// same frame tick).
	/// the render and dispatch exports route through ``BundleRegistry`` by
	/// member name and region. on a host build this is a no-op, exactly as the
	/// single-island overloads are.
	static func run<B: IslandBundle>(_ bundle: B.Type) {
		#if os(WASI)
		let list = B.islands
		BundleRegistry.install(list)
		#if WEBUI_CLIENT_ABI
		if !B.capabilities.isEmpty {
			ClientABI.install()
			ClientABI.eventHook = { channel, pointer, length in
				BundleRegistry.handleEvent(channel: channel, pointer: pointer, length: length)
			}
			ClientABI.frameHook = { nowMilliseconds in
				BundleRegistry.renderHost(nowMilliseconds: nowMilliseconds)
			}
		}
		#endif
		#if WEBUI_BUNDLE
		bundleRender = { envelope in
			BundleRegistry.render(envelope: envelope)
		}
		#endif
		dispatch = { region, action, value in
			BundleRegistry.dispatch(region: region, action: action, value: value)
		}
		#else
		_ = bundle
		#endif
	}
}
