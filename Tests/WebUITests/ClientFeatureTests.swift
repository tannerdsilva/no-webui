import Testing
import WebUIClientRuntime
import WebUIWire

// C4-F: the client feature protocol and its bundle wiring. a feature is a
// bundle member without a region, addressed by binary event channel instead
// of region: the builder registers it, `BundleRegistry` routes its channels
// before the island walk, its frame hook rides `renderHost`, and its grant
// feeds the bundle's union grant. the second half pins the `dom_apply`
// bridge: all eleven version-1 opcodes encode into a frame the JS decoder
// reads, and the frame travels through `HostSink.applyDOMOps` intact.

// MARK: - conformers

/// a feature that echoes its payload as reply bytes; an empty payload answers
/// `.handled` (0). two explicit channels, so the channel table is exercised on
/// both and the explicit list wins over the `.domOps` default.
private struct FeatureEcho: ClientFeature {
	static let name = "feature-echo"
	static let capabilities: ClientCapabilities = [.domOps]
	static let channels: [FeatureChannel] = [FeatureChannel(rawValue: 40), FeatureChannel(rawValue: 41)]

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		guard !event.payload.isEmpty else { return .handled }
		return .reply(event.payload)
	}
}

/// a feature that returns `.ops` and lets the runtime encode and apply the
/// frame, naming its event channel and payload in the op's text.
private struct FeatureOps: ClientFeature {
	static let name = "feature-ops"
	static var capabilities: ClientCapabilities { [.domOps] }
	static let channels: [FeatureChannel] = [FeatureChannel(rawValue: 42)]

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		return .ops([.text(id: "feature-\(event.channel)", text: event.text)])
	}
}

/// a feature that calls `sink.applyDOMOps` itself inside `handle`, the direct
/// sink path a dom_apply feature uses.
private struct FeatureDirectDom: ClientFeature {
	static let name = "feature-direct-dom"
	static var capabilities: ClientCapabilities { [.domOps] }
	static let channels: [FeatureChannel] = [FeatureChannel(rawValue: 43)]

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		let ops: [DOMApplyOp] = [.text(id: "direct-out", text: event.text)]
		guard let frame = try? DOMApply.encode(ops, version: .v1) else { return nil }
		let applied = frame.withUnsafeBytes { raw in
			sink.applyDOMOps(raw.baseAddress, length: raw.count)
		}
		return applied != 0 ? .reply([1]) : nil
	}
}

/// a `.domOps` feature that declares no `channels`: the builder binds it to
/// `FeatureChannel.domAction` (16), the engine-delivered action channel.
private struct FeatureDefaultChannel: ClientFeature {
	static let name = "feature-default-channel"
	static var capabilities: ClientCapabilities { [.domOps] }

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		.handled
	}
}

/// the `SmokeDomActionFeature` shape: parse the action request json from
/// `event.text` and set `data-feature-action` on the region element, and
/// stamp `data-feature-frame` on the boot frame tick.
private struct FeatureDomAction: ClientFeature {
	static let name = "feature-dom-action"
	static var capabilities: ClientCapabilities { [.domOps] }

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		guard let request = IslandDispatchRequest(json: event.text) else { return nil }
		return .ops([.setAttr(id: request.region, name: "data-feature-action", value: request.action)])
	}

	static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome? {
		.ops([.setAttr(id: "smoke-chart", name: "data-feature-frame", value: "1")])
	}
}

/// a feature whose frame tick replies one byte derived from the timestamp;
/// `capabilities` and `channels` take their defaults.
private struct FeatureFrame: ClientFeature {
	static let name = "feature-frame"

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		nil
	}

	static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome? {
		.reply([UInt8(truncatingIfNeeded: Int(nowMilliseconds))])
	}
}

/// a feature that declares nothing beyond its name: every optional member
/// takes its default.
private struct FeatureDefault: ClientFeature {
	static let name = "feature-default"

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		nil
	}
}

/// a second feature contesting channel 40; the earlier declaration must win
/// the channel on install.
private struct FeatureChannelShadow: ClientFeature {
	static let name = "feature-shadow"
	static let channels: [FeatureChannel] = [FeatureChannel(rawValue: 40)]

	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		.reply([0xFF])
	}
}

/// an `inc` verb for the mixed bundle's interactive island.
private struct MixedIncrementAction: DecodableAction {
	static let family = "mixed"

	init?(parts: [ActionPart]) {
		guard parts.first?.decoded == "inc" else { return nil }
	}
}

/// an interactive island sharing a bundle with features: region render,
/// region dispatch, and a timer event that steps its state through the
/// binary fallback walk.
private struct MixedCounterIsland: InteractiveIsland {
	static let name = "mixed-counter"
	typealias State = Int

	static func initialState(from input: String) -> Int {
		Int(input) ?? 0
	}

	static func reduce(_ state: inout Int, action: MixedIncrementAction) {
		state += 1
	}

	static func body(_ state: Int, width: Int?) -> ViewNode {
		Raw(UnsafeMarkup.trusted("<u data-count=\"\(state)\">\(state)</u>")).viewNode
	}

	static func handle(_ event: HostEvent, state: inout Int, host: inout some HostSink) {
		if case .timer = event { state += 1 }
	}
}

// MARK: - bundles

private struct FeatureOnlyBundle: IslandBundle {
	static var islands: IslandList {
		FeatureEcho.self
		FeatureOps.self
		FeatureDirectDom.self
		FeatureFrame.self
		FeatureDefault.self
	}
}

private struct MixedBundle: IslandBundle {
	static var islands: IslandList {
		MixedCounterIsland.self
		FeatureEcho.self
		FeatureFrame.self
	}
}

private struct ContestedChannelBundle: IslandBundle {
	static var islands: IslandList {
		FeatureEcho.self
		FeatureChannelShadow.self
	}
}

private struct FrameOnlyBundle: IslandBundle {
	static var islands: IslandList {
		FeatureFrame.self
	}
}

private struct DefaultFrameBundle: IslandBundle {
	static var islands: IslandList {
		FeatureDefault.self
	}
}

/// a bundle hosting only a `.domOps` feature with no channel declaration.
private struct DefaultChannelBundle: IslandBundle {
	static var islands: IslandList {
		FeatureDefaultChannel.self
	}
}

// MARK: - the recording sink

/// a host sink that captures the `dom_apply` payload and answers a fixed
/// applied count.
private struct RecordingHostSink: HostSink {
	var applied: Int32 = 1
	var captured: [UInt8] = []
	var applyCalls = 0

	mutating func applyDOMOps(_ pointer: UnsafeRawPointer?, length: Int) -> Int32 {
		applyCalls += 1
		if let pointer, length > 0 {
			captured = Array(UnsafeRawBufferPointer(start: pointer, count: length))
		} else {
			captured = []
		}
		return applied
	}
}

/// deliver `bytes` as a `(pointer, length)` pair, the shape `webui_event`
/// hands the module.
private func withEventBytes<T>(_ bytes: [UInt8], _ body: (UnsafeRawPointer?, Int) -> T) -> T {
	bytes.withUnsafeBytes { raw in
		body(raw.baseAddress, raw.count)
	}
}

// MARK: - the suite

@Suite("client feature", .serialized)
struct ClientFeatureTests {
	// MARK: the protocol and the builder

	@Test("a ClientFeature builds a member without a region")
	func builderCollectsFeatureMember() {
		BundleRegistryTestLock.withLock {
			let list = FeatureOnlyBundle.islands
			#expect(list.members.map(\.name) == [
				"feature-echo",
				"feature-ops",
				"feature-direct-dom",
				"feature-frame",
				"feature-default",
			])
			let echo = list.members[0]
			#expect(echo.isFeature)
			#expect(echo.resizes == false)
			#expect(echo.isInteractive == false)
			#expect(echo.grant == .domOps)
			#expect(echo.channels == [FeatureChannel(rawValue: 40), FeatureChannel(rawValue: 41)])
			#expect(echo.render("{\"input\":\"hi\"}") == "")
			#expect(echo.dispatch == nil)
			#expect(echo.renderHost != nil, "a feature's frame door is always wired")
			#expect(echo.handleEvent != nil)
		}
	}

	@Test("feature defaults: empty grant, no channels, no frame work")
	func featureDefaults() {
		BundleRegistryTestLock.withLock {
			#expect(FeatureDefault.capabilities.isEmpty)
			#expect(FeatureDefault.channels.isEmpty)

			var sink = RecordingHostSink()
			#expect(FeatureDefault.frame(1000, sink: &sink) == nil)

			let member = DefaultFrameBundle.islands.members[0]
			#expect(member.name == "feature-default")
			#expect(member.isFeature)
			#expect(member.grant.isEmpty)
			#expect(member.channels.isEmpty)
			#expect(member.resizes == false)
			#expect(member.isInteractive == false)
			#expect(member.render("anything") == "")
			#expect(member.dispatch == nil)

			BundleRegistry.install(DefaultFrameBundle.islands)
			#expect(BundleRegistry.renderHost(nowMilliseconds: 16) == 0)
		}
	}

	@Test("the bundle's union grant includes a feature's grant")
	func unionGrantIncludesFeatures() {
		BundleRegistryTestLock.withLock {
			#expect(MixedBundle.capabilities == [.domOps])
			#expect(FeatureOnlyBundle.capabilities == [.domOps])
			#expect(FrameOnlyBundle.capabilities.isEmpty)
		}
	}

	@Test("a mixed bundle collects islands and features in declaration order")
	func mixedBundleMembers() {
		BundleRegistryTestLock.withLock {
			let members = MixedBundle.islands.members
			#expect(members.map(\.name) == ["mixed-counter", "feature-echo", "feature-frame"])
			#expect(members.map(\.isFeature) == [false, true, true])
			#expect(members.map(\.channels) == [
				[],
				[FeatureChannel(rawValue: 40), FeatureChannel(rawValue: 41)],
				[],
			])
		}
	}

	// MARK: the channel table

	@Test("install fills the Int32 channel table from each feature's channels")
	func installFillsChannelTable() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(FeatureOnlyBundle.islands)
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-echo")
			#expect(BundleRegistry.member(forChannel: 41)?.name == "feature-echo")
			#expect(BundleRegistry.member(forChannel: 42)?.name == "feature-ops")
			#expect(BundleRegistry.member(forChannel: 43)?.name == "feature-direct-dom")
			#expect(BundleRegistry.member(forChannel: 44) == nil)
			#expect(BundleRegistry.member(forChannel: 0) == nil)

			// the string seam is independent and still empty
			#expect(BundleRegistry.member(forChannel: "dom") == nil)

			// a fresh install clears the old bindings
			BundleRegistry.install(MixedBundle.islands)
			#expect(BundleRegistry.member(forChannel: 42) == nil)
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-echo")
			BundleRegistry.install(IslandList.empty)
			#expect(BundleRegistry.member(forChannel: 40) == nil)
		}
	}

	@Test("a contested channel keeps the first declaration")
	func contestedChannelKeepsFirst() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(ContestedChannelBundle.islands)
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-echo")
			#expect(BundleRegistry.member(named: "feature-shadow") != nil)
			#expect(BundleRegistry.member(named: "feature-shadow")?.channels == [FeatureChannel(rawValue: 40)])

			// the manual door rebinds and refuses an unknown member name
			BundleRegistry.register(channel: 40, member: "feature-shadow")
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-shadow")
			BundleRegistry.register(channel: 40, member: "nope")
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-shadow")
		}
	}

	// MARK: the channel default and the typed seam

	@Test("a .domOps feature with no channels defaults to .domAction (16)")
	func defaultChannelBindsDomAction() {
		BundleRegistryTestLock.withLock {
			#expect(FeatureDefaultChannel.channels.isEmpty, "the feature declares no channels")
			let member = DefaultChannelBundle.islands.members[0]
			#expect(member.name == "feature-default-channel")
			#expect(member.isFeature)
			#expect(member.grant == .domOps)
			#expect(member.channels == [.domAction])
			#expect(member.channels.first?.rawValue == 16)

			BundleRegistry.install(DefaultChannelBundle.islands)
			#expect(BundleRegistry.member(forChannel: 16)?.name == "feature-default-channel")
			#expect(BundleRegistry.member(forChannel: FeatureChannel.domAction)?.name == "feature-default-channel")
			#expect(BundleRegistry.handleEvent(channel: 16, pointer: nil, length: 0) == 0,
				"the channel routes to the feature's handle; .handled answers 0")

			// a feature with no `.domOps` grant and no channels stays unbound
			BundleRegistry.install(FrameOnlyBundle.islands)
			#expect(BundleRegistry.member(forChannel: 16) == nil)
			#expect(BundleRegistry.member(named: "feature-frame")?.channels.isEmpty == true)
		}
	}

	@Test("explicit channels win over the .domOps default")
	func explicitChannelsWinOverDefault() {
		BundleRegistryTestLock.withLock {
			#expect(FeatureEcho.channels == [FeatureChannel(rawValue: 40), FeatureChannel(rawValue: 41)])
			let echo = FeatureOnlyBundle.islands.members[0]
			#expect(echo.grant == .domOps)
			#expect(echo.channels == [FeatureChannel(rawValue: 40), FeatureChannel(rawValue: 41)])
			#expect(!echo.channels.contains(.domAction), "an explicit list is never widened by the default")

			BundleRegistry.install(FeatureOnlyBundle.islands)
			#expect(BundleRegistry.member(forChannel: 40)?.name == "feature-echo")
			#expect(BundleRegistry.member(forChannel: FeatureChannel.domAction) == nil)
			#expect(BundleRegistry.member(forChannel: FeatureChannel.custom(41))?.name == "feature-echo")
			#expect(BundleRegistry.member(forChannel: FeatureChannel.custom(42))?.name == "feature-ops")

			// the typed register overload rebinds and refuses an unknown member name
			BundleRegistry.register(channel: .custom(44), member: "feature-echo")
			#expect(BundleRegistry.member(forChannel: FeatureChannel(rawValue: 44))?.name == "feature-echo")
			BundleRegistry.register(channel: .custom(44), member: "nope")
			#expect(BundleRegistry.member(forChannel: FeatureChannel(rawValue: 44))?.name == "feature-echo")
		}
	}

	@Test("FeatureChannel pins .domAction at 16 and custom keeps the raw number")
	func featureChannelVocabulary() {
		#expect(FeatureChannel.domAction.rawValue == 16)
		#expect(FeatureChannel(rawValue: 16) == .domAction)
		#expect(FeatureChannel.custom(40) == FeatureChannel(rawValue: 40))
		#expect(FeatureChannel.custom(40).rawValue == 40)
		#expect(FeatureChannel.custom(40) != FeatureChannel.domAction)
		// the engine's EventChannel keeps 1...15; the feature vocabulary starts at 16
		#expect(!EventChannel.allCases.map(\.rawValue).contains(FeatureChannel.domAction.rawValue))
	}

	// MARK: the event routing

	@Test("handleEvent routes a feature's channel to its handle, not an island")
	func handleEventRoutesByChannel() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)

			// channel 40 reaches FeatureEcho: the reply is the payload's byte count
			let echoed = withEventBytes([0x68, 0x69, 0x21]) { pointer, length in
				BundleRegistry.handleEvent(channel: 40, pointer: pointer, length: length)
			}
			#expect(echoed == 3)

			// an empty payload answers `.handled` -> 0
			#expect(BundleRegistry.handleEvent(channel: 41, pointer: nil, length: 0) == 0)

			// an unknown channel answers 0
			#expect(BundleRegistry.handleEvent(channel: 99, pointer: nil, length: 0) == 0)
			#expect(BundleRegistry.handleEvent(channel: 40, pointer: nil, length: 0) == 0)
		}
	}

	@Test("a feature returning .ops runs its frame through the production sink")
	func handleEventRoutesOpsFeature() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(FeatureOnlyBundle.islands)
			let payload = Array("hello".utf8)
			let result = withEventBytes(payload) { pointer, length in
				BundleRegistry.handleEvent(channel: 42, pointer: pointer, length: length)
			}
			// the production sink is the host stub here: applyDOMOperation answers -1
			#expect(result == -1, "the .ops frame reached WebUICore.applyDOMOperation")
		}
	}

	@Test("a feature calling sink.applyDOMOps is exercised on its channel")
	func handleEventDirectDomFeature() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(FeatureOnlyBundle.islands)
			let payload = Array("body".utf8)
			let result = withEventBytes(payload) { pointer, length in
				BundleRegistry.handleEvent(channel: 43, pointer: pointer, length: length)
			}
			#expect(result != 0, "the direct sink call applied the dom_apply frame")
		}
	}

	@Test("the island fallback is unchanged beside features")
	func islandFallbackUnchanged() throws {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)

			// render the island's region
			let envelope = "{\"name\":\"mixed-counter\",\"args\":{\"input\":\"4\"},\"region\":\"r1\"}"
			#expect(BundleRegistry.render(envelope: envelope) == "<u data-count=\"4\">4</u>")
			#expect(BundleRegistry.member(forRegion: "r1")?.name == "mixed-counter")

			// a feature channel never records a region
			let echoed = withEventBytes([0x01, 0x02]) { pointer, length in
				BundleRegistry.handleEvent(channel: 40, pointer: pointer, length: length)
			}
			#expect(echoed == 2)
			#expect(BundleRegistry.member(forRegion: "r1")?.name == "mixed-counter")

			// channel 13 (timer) is not a feature channel: it walks the island
			let timer = HostEvent.timer(slot: 3).encode()
			let consumed = withEventBytes(timer) { pointer, length in
				BundleRegistry.handleEvent(channel: 13, pointer: pointer, length: length)
			}
			#expect(consumed == 1, "the interactive island consumed the timer event")

			// channel 9 (link frame) is likewise the island's
			let link = HostEvent.linkFrame(bytes: [0xAA, 0xBB]).encode()
			let linked = withEventBytes(link) { pointer, length in
				BundleRegistry.handleEvent(channel: 9, pointer: pointer, length: length)
			}
			#expect(linked == 1)

			// the region's action dispatch still steps the island's state
			#expect(BundleRegistry.dispatch(region: "r1", action: "mixed~inc", value: nil)
				== "<u data-count=\"6\">6</u>")
			#expect(BundleRegistry.member(forRegion: "r1")?.name == "mixed-counter")
		}
	}

	@Test("a channel with no feature and no island owner answers 0")
	func unknownChannelIsZero() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)
			#expect(BundleRegistry.handleEvent(channel: 13, pointer: nil, length: 0) == 0,
				"a malformed island payload decodes to nothing and answers 0")
			#expect(BundleRegistry.handleEvent(channel: 0, pointer: nil, length: 0) == 0)
			#expect(BundleRegistry.handleEvent(channel: 100, pointer: nil, length: 0) == 0)
		}
	}

	@Test("a feature has no region: envelopes and regions never route to it")
	func featureHasNoRegion() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)
			#expect(BundleRegistry.render(envelope: "{\"name\":\"feature-echo\",\"args\":{},\"region\":\"r1\"}") == nil)
			#expect(BundleRegistry.render(envelope: "{\"name\":\"feature-frame\",\"args\":{}}") == nil)
			#expect(BundleRegistry.member(named: "feature-echo")?.render("{\"input\":\"x\"}") == "")
			#expect(BundleRegistry.member(forRegion: "r1") == nil)
			#expect(BundleRegistry.dispatch(region: "r1", action: "mixed~inc", value: nil) == nil)
		}
	}

	// MARK: the frame tick

	@Test("renderHost calls a feature's frame hook")
	func renderHostCallsFeatureFrame() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(FrameOnlyBundle.islands)
			#expect(BundleRegistry.member(named: "feature-frame")?.channels.isEmpty == true)
			#expect(BundleRegistry.renderHost(nowMilliseconds: 7) == 1)

			var sink = RecordingHostSink()
			#expect(FeatureFrame.frame(12, sink: &sink) == FeatureOutcome.reply([12]))

			// a feature with the default frame hook renders nothing
			BundleRegistry.install(DefaultFrameBundle.islands)
			#expect(BundleRegistry.renderHost(nowMilliseconds: 7) == 0)
		}
	}

	@Test("renderHost walks every member: an island's region table and a feature's frame")
	func renderHostMixedBundle() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)
			#expect(BundleRegistry.renderHost(nowMilliseconds: 5) == 1)
		}
	}

	// MARK: FeatureEvent / FeatureOutcome

	@Test("FeatureEvent copies its payload into an owned Sendable value")
	func featureEventCopiesPayload() {
		BundleRegistryTestLock.withLock {
			let bytes: [UInt8] = [0x01, 0x02, 0x03, 0x04]
			let event = withEventBytes(bytes) { pointer, length in
				FeatureEvent(channel: 40, pointer: pointer, length: length)
			}
			#expect(event.channel == 40)
			#expect(event.payload == bytes)
			#expect(!event.isEmpty)

			let emptyPointer = FeatureEvent(channel: 41, pointer: nil, length: 4)
			#expect(emptyPointer.payload.isEmpty)
			#expect(emptyPointer.isEmpty)
			let zeroLength = withEventBytes(bytes) { pointer, _ in
				FeatureEvent(channel: 42, pointer: pointer, length: 0)
			}
			#expect(zeroLength.payload.isEmpty)
		}
	}

	@Test("FeatureEvent.text decodes utf-8 leniently and featureChannel types the channel")
	func featureEventTextAndChannel() {
		let request = #"{"region":"r1","action":"counter~increment"}"#
		let event = FeatureEvent(channel: FeatureChannel.domAction.rawValue, payload: Array(request.utf8))
		#expect(event.featureChannel == .domAction)
		#expect(event.channel == 16)
		#expect(event.text == request)

		let custom = FeatureEvent(channel: 40, payload: Array("hi".utf8))
		#expect(custom.featureChannel == FeatureChannel(rawValue: 40))
		#expect(custom.text == "hi")
		#expect(FeatureEvent(channel: 16, payload: []).text.isEmpty)

		// invalid utf-8 bytes become U+FFFD through IslandUTF8 (never a crash)
		let torn = FeatureEvent(channel: 16, payload: [0xFF, 0x41])
		#expect(torn.text == "\u{FFFD}A")
	}

	@Test("an action-request feature parses event.text into a dom_apply setAttr")
	func featureActionRequestOps() throws {
		try BundleRegistryTestLock.withLock {
			let request = #"{"region":"r1","action":"counter~increment"}"#
			let event = FeatureEvent(channel: FeatureChannel.domAction.rawValue, payload: Array(request.utf8))
			var sink = RecordingHostSink(applied: 1)
			let outcome = FeatureDomAction.handle(event, sink: &sink)
			#expect(outcome == FeatureOutcome.ops([.setAttr(id: "r1", name: "data-feature-action", value: "counter~increment")]))
			#expect(FeatureRuntime.apply(outcome, sink: &sink) == 1)
			let decoded = try DOMApply.decode(sink.captured)
			#expect(decoded == [.setAttr(id: "r1", name: "data-feature-action", value: "counter~increment")])

			// a malformed request answers nil (nothing applies)
			let bad = FeatureEvent(channel: 16, payload: Array("not json".utf8))
			#expect(FeatureDomAction.handle(bad, sink: &sink) == nil)

			// the frame tick emits the boot marker op
			#expect(FeatureDomAction.frame(0, sink: &sink)
				== FeatureOutcome.ops([.setAttr(id: "smoke-chart", name: "data-feature-frame", value: "1")]))

			// the builder binds the channel-less .domOps feature to .domAction
			struct DomActionBundle: IslandBundle {
				static var islands: IslandList { FeatureDomAction.self }
			}
			#expect(DomActionBundle.islands.members[0].channels == [.domAction])
			#expect(DomActionBundle.capabilities == [.domOps])
		}
	}

	@Test("FeatureOutcome applies handled, ops and reply as documented")
	func featureOutcomeBehavior() throws {
		try BundleRegistryTestLock.withLock {
			var sink = RecordingHostSink(applied: 4)
			#expect(FeatureRuntime.apply(nil, sink: &sink) == 0)
			#expect(FeatureRuntime.apply(.handled, sink: &sink) == 0)
			#expect(sink.applyCalls == 0)

			// reply bytes: the host build has no frame buffer, so the count answers
			#expect(FeatureRuntime.apply(.reply([1, 2, 3]), sink: &sink) == 3)
			#expect(sink.applyCalls == 0)

			// ops: encoded as version 1 and handed to the sink's applyDOMOps
			let ops: [DOMApplyOp] = [.text(id: "out", text: "ok")]
			let outcome = FeatureOutcome.ops(ops)
			#expect(outcome.encodedOps == (try? DOMApply.encode(ops, version: .v1)))
			#expect(FeatureOutcome.handled.encodedOps == nil)
			#expect(FeatureOutcome.reply([1]).encodedOps == nil)
			#expect(FeatureRuntime.apply(outcome, sink: &sink) == 4)
			#expect(sink.applyCalls == 1)
			let decoded = try DOMApply.decode(sink.captured)
			#expect(decoded == ops)

			// an op list the codec refuses applies nothing and touches no sink
			#expect(FeatureRuntime.apply(.ops([]), sink: &sink) == 0)
			#expect(sink.applyCalls == 1)

			// the documented v2 deferral: an op list carrying a v2 opcode
			// (focus/scroll/dispatch) has no v1 encoding, so `.ops` answers 0 and
			// the sink is never called. v2 stays reachable only through the
			// explicit `DOMApply.encode(_:version: .v2)` door.
			let v2Ops: [DOMApplyOp] = [
				.focus(id: "out", start: 0, end: 1, flags: .select),
				.dispatch(id: "out", event: "go", detail: ""),
			]
			#expect(FeatureOutcome.ops(v2Ops).encodedOps == nil, "a v2 op list must not encode as v1")
			#expect(FeatureRuntime.apply(.ops(v2Ops), sink: &sink) == 0)
			#expect(sink.applyCalls == 1, "a refused v2 op list must not reach the sink")
			// the same ops encode when the caller asks for version 2 explicitly
			let v2Frame = try DOMApply.encode(v2Ops, version: .v2)
			#expect(v2Frame.first == 2)
			#expect(try DOMApply.decode(v2Frame) == v2Ops)
		}
	}

	@Test("a v2 opcode through .ops is refused per opcode and leaves the sink untouched")
	func opsV2RefusalPerOpcode() {
		BundleRegistryTestLock.withLock {
			let v2Ops: [(String, DOMApplyOp)] = [
				("focus", .focus(id: "out", start: 0, end: 1, flags: .select)),
				("scroll", .scroll(id: "out", top: 0, left: 0, smooth: false)),
				("dispatch", .dispatch(id: "out", event: "go", detail: "")),
			]
			for (name, op) in v2Ops {
				var sink = RecordingHostSink(applied: 5)
				let outcome = FeatureOutcome.ops([op])
				#expect(outcome.encodedOps == nil, "\(name): a v2 op must not encode as v1")
				#expect(FeatureRuntime.apply(outcome, sink: &sink) == 0, "\(name): must answer 0")
				#expect(sink.applyCalls == 0, "\(name): a refused v2 op must not reach the sink")
			}
		}
	}

	@Test("a feature's sink.applyDOMOps receives the encoded frame")
	func featureSinkReceivesEncodedFrame() throws {
		try BundleRegistryTestLock.withLock {
			var sink = RecordingHostSink(applied: 2)
			let event = FeatureEvent(channel: 43, payload: Array("payload".utf8))
			let outcome = FeatureDirectDom.handle(event, sink: &sink)
			#expect(outcome == FeatureOutcome.reply([1]))
			#expect(sink.applyCalls == 1)
			#expect(sink.captured.first == 1, "the frame is a version-1 frame")
			let decoded = try DOMApply.decode(sink.captured)
			#expect(decoded == [.text(id: "direct-out", text: "payload")])

			// a zero applied count answers nil (not consumed)
			var refusing = RecordingHostSink(applied: 0)
			#expect(FeatureDirectDom.handle(event, sink: &refusing) == nil)
			#expect(refusing.applyCalls == 1)
		}
	}

	@Test("a feature returning .ops encodes into a frame the sink receives")
	func featureOpsThroughSink() throws {
		try BundleRegistryTestLock.withLock {
			var sink = RecordingHostSink(applied: 1)
			let event = FeatureEvent(channel: 42, payload: Array("hi".utf8))
			let outcome = FeatureOps.handle(event, sink: &sink)
			let ops: [DOMApplyOp] = [.text(id: "feature-42", text: "hi")]
			#expect(outcome == FeatureOutcome.ops(ops))
			#expect(sink.applyCalls == 0, "handle returned the outcome; the runtime applies it")

			#expect(FeatureRuntime.apply(outcome, sink: &sink) == 1)
			#expect(sink.applyCalls == 1)
			let decoded = try DOMApply.decode(sink.captured)
			#expect(decoded == ops)
		}
	}

	// MARK: the dom_apply 11-opcode bridge

	@Test("all eleven version-1 dom_apply opcodes encode through the sink and decode back")
	func domApplyElevenOpcodeBridge() throws {
		try BundleRegistryTestLock.withLock {
			let ops: [DOMApplyOp] = [
				.replace(id: "n1", html: "<p>hi</p>"),
				.append(id: "n2", html: "<li>x</li>", before: "row-3"),
				.text(id: "n3", text: "hello"),
				.morph(id: "n4", html: "<i>m</i>"),
				.setAttr(id: "n5", name: "aria-label", value: "open"),
				.removeAttr(id: "n6", name: "disabled"),
				.setStyle(id: "n7", name: "transform", value: "translateX(2px)"),
				.toggleClass(id: "n8", name: "is-open", force: .add),
				.setProp(id: "n9", name: "hidden", value: "true"),
				.reorder(id: "n10", childIDs: ["a", "b"]),
				.remove(id: "n11"),
			]
			#expect(ops.map(\.opcode) == (1 ... 11).map { UInt8($0) })

			let frame = try DOMApply.encode(ops, version: .v1)
			#expect(frame[0] == 1, "the version byte is 1")
			#expect(frame[1] == 11 && frame[2] == 0, "the u16 little-endian op count is 11")

			// encode -> HostSink.applyDOMOps -> decode
			var sink = RecordingHostSink(applied: 11)
			let applied = FeatureRuntime.apply(.ops(ops), sink: &sink)
			#expect(applied == 11)
			#expect(sink.captured == frame)
			let decoded = try DOMApply.decode(sink.captured)
			#expect(decoded == ops)
			let decodedOps = try DOMApply.decode(sink.captured)
			#expect(decodedOps.map(\.opcode) == (1 ... 11).map { UInt8($0) })
		}
	}

	// MARK: infoJSON

	@Test("infoJSON includes a feature member with resizes false, its grant and channels")
	func infoJSONIncludesFeature() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(MixedBundle.islands)
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"feature-echo\",\"resizes\":false,\"grants\":[\"domOps\"],\"channels\":[40,41]},{\"name\":\"feature-frame\",\"resizes\":false,\"grants\":[],\"channels\":[]},{\"name\":\"mixed-counter\",\"resizes\":false,\"grants\":[],\"channels\":[]}]}")

			// a .domOps feature with no declaration serializes its default channel 16
			BundleRegistry.install(DefaultChannelBundle.islands)
			#expect(BundleRegistry.infoJSON
				== "{\"schema\":1,\"islands\":[{\"name\":\"feature-default-channel\",\"resizes\":false,\"grants\":[\"domOps\"],\"channels\":[16]}]}")
		}
	}

	// MARK: the entry point

	@Test("Island and IslandBundle run overloads stay unambiguous with a feature member present")
	func entryPointOverloadsResolve() {
		BundleRegistryTestLock.withLock {
			BundleRegistry.install(IslandList.empty)
			IslandEntry.run(MixedCounterIsland.self)
			IslandEntry.run(MixedBundle.self)
			MixedBundle.main()
			// on a host build the bundle entry point is a no-op
			#expect(BundleRegistry.member(named: "feature-echo") == nil)
			#expect(BundleRegistry.member(forChannel: 40) == nil)
		}
	}
}
