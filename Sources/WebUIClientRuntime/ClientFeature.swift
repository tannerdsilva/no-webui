// MARK: - the client feature contract
//
// a bundle member without a region. where an island owns a rendered region
// and answers `webui_render_region` / `webui_dispatch_event`, a feature owns
// one or more binary event channels and answers `webui_event(channel, ptr,
// len)` and `webui_frame(now)`. it never renders markup: the builder registers
// it as a member whose `render` is the empty string and whose grant feeds the
// bundle's union grant.
//
// the authoring surface is one type:
//
//     struct TableSortFeature: ClientFeature {
//         static let name = "table-sort"
//         static var capabilities: ClientCapabilities { [.domOps] }
//
//         static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
//             // encode dom_apply ops and hand them to the host through the sink
//         }
//     }
//
// the common case declares no `channels`: the builder binds a `.domOps`
// feature with no channels to `FeatureChannel.domAction` (16), the channel the
// engine delivers every `data-island-action` dispatch on after the island
// dispatch. a feature that overrides `channels` gets exactly those channels.
//
// a conformer declares `static let name = "literal"` so the bundle name audit
// (the plugin's source scan) reads the same literal the runtime reports.

import WebUIWire

// MARK: - the event

/// one binary host event delivered to a client feature: the `webui_event`
/// channel and a copy of its payload bytes.
///
/// the payload is copied into a `[UInt8]` before the feature sees it, so the
/// value is `Sendable`, owns its lifetime, and never points into the module's
/// linear memory past the call that delivered it.
public struct FeatureEvent: Sendable, Equatable {
	/// the `webui_event` channel the host delivered the payload on.
	public let channel: Int32
	/// the event payload bytes, copied out of the host's buffer.
	public let payload: [UInt8]

	/// an event with an owned payload.
	public init(channel: Int32, payload: [UInt8] = []) {
		self.channel = channel
		self.payload = payload
	}

	/// an event copied from one `(pointer, length)` host buffer.
	///
	/// a nil pointer or non-positive length produces the empty payload; bytes
	/// past `length` are never read.
	public init(channel: Int32, pointer: UnsafeRawPointer?, length: Int) {
		self.channel = channel
		if let pointer, length > 0 {
			self.payload = Array(UnsafeRawBufferPointer(start: pointer, count: length))
		} else {
			self.payload = []
		}
	}

	/// whether the event carried no payload bytes.
	public var isEmpty: Bool { payload.isEmpty }

	/// the channel as a ``FeatureChannel`` — the typed spelling of ``channel``.
	public var featureChannel: FeatureChannel {
		FeatureChannel(rawValue: channel)
	}

	/// the payload decoded as utf-8, invalid sequences replaced with U+FFFD.
	///
	/// the lenient decode goes through `IslandUTF8` (the island core's one
	/// utf-8 scanner, which never touches the unicode normalization tables the
	/// embedded runtime omits), so a feature author writes `event.text`
	/// instead of spelling `String(decoding:as:)` at every call site.
	public var text: String {
		payload.withUnsafeBytes { raw in
			IslandUTF8.decodeReplacingInvalid(raw)
		}
	}
}

// MARK: - the outcome

/// what a client feature answers one host event or frame tick with.
///
/// `nil` and ``handled`` both answer `0`; the other two cases are the two
/// ways a feature produces a host-visible effect.
public enum FeatureOutcome: Sendable, Equatable {
	/// the feature handled the event and produced nothing further.
	case handled
	/// binary `dom_apply` operations: the runtime encodes them as a version-1
	/// frame and hands them to the sink's `applyDOMOps`, answering the host's
	/// applied count.
	///
	/// the engine's binary decoder reads version 1 only, so a v2 opcode
	/// (`focus`/`scroll`/`dispatch`) is refused by the encoder: an op list
	/// carrying one answers `0` (nothing applies, the sink is never called).
	/// v1 opcodes 1–11 apply normally. this is the documented v2 deferral: the
	/// v2 opcodes exist in the Swift codec but the frozen kernel host applies
	/// v1 frames only (a v2 frame handed to the engine is refused as malformed).
	case ops([DOMApplyOp])
	/// reply bytes placed in the module frame buffer; the door answers the
	/// frame pointer (and the byte count on a host build, which has no frame
	/// buffer and drops the bytes).
	case reply([UInt8])

	/// the version-1 `dom_apply` frame for an ``ops(_:)`` outcome, or `nil`
	/// for any other case (or an op list the codec refuses).
	public var encodedOps: [UInt8]? {
		guard case .ops(let ops) = self else { return nil }
		return try? DOMApply.encode(ops, version: .v1)
	}
}

// MARK: - the feature contract

/// a bundle member addressed by event channel rather than region.
///
/// a conformer declares its name, grant and owned channels and implements
/// ``handle(_:sink:)``; ``frame(_:sink:)`` defaults to `nil` for a feature
/// that needs no per-frame tick. `channels`, `capabilities` and `frame` all
/// have defaults, so a feature that only reacts to events writes `name` and
/// `handle` alone.
public protocol ClientFeature: Sendable {
	/// the feature's declared name — its routing key in the bundle and the
	/// literal the plugin's name audit reads.
	static var name: String { get }

	/// the hostcall capabilities this feature's code needs. the bundle's union
	/// grant includes it, and the plugin's import audit checks the feature's
	/// imports against that union.
	static var capabilities: ClientCapabilities { get }

	/// the binary event channels this feature owns. the registry binds each
	/// channel to this member on install, so `webui_event(channel, …)` routes
	/// here before the island walk.
	///
	/// the common case declares **no** channels: a `.domOps` feature with an
	/// empty `channels` list is bound to `FeatureChannel.domAction` (16) by
	/// the builder — the channel the engine delivers every `data-island-action`
	/// dispatch on. a feature with an explicit list gets exactly those.
	static var channels: [FeatureChannel] { get }

	/// handle one binary host event on a channel this feature owns.
	///
	/// `sink` is the production host door inside an artifact; the feature
	/// hands it DOM patches with `sink.applyDOMOps(_:length:)` or returns a
	/// ``FeatureOutcome`` the runtime applies.
	static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome?

	/// one frame tick: `webui_frame(now_ms)`.
	///
	/// `nil` by default — a feature with no per-frame work pays nothing.
	static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome?
}

public extension ClientFeature {
	/// no host door by default, as ``Island/capabilities`` is.
	static var capabilities: ClientCapabilities { [] }

	/// no declared channels by default: the builder binds a `.domOps` feature
	/// to `FeatureChannel.domAction` (16); a feature that only acts on frame
	/// ticks owns none.
	static var channels: [FeatureChannel] { [] }

	/// no per-frame work by default.
	static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome? { nil }
}

// MARK: - the runtime seam

/// turns a feature outcome into the host door's `Int32` reply.
///
/// package, not public: the builder's member closures and the host tests drive
/// the same conversion, so the `.ops` encoder bridge cannot drift between the
/// two.
package enum FeatureRuntime {
	/// apply `outcome` through `sink` and answer what the host door reports.
	package static func apply(_ outcome: FeatureOutcome?, sink: inout some HostSink) -> Int32 {
		guard let outcome else { return 0 }
		switch outcome {
		case .handled:
			return 0
		case .ops(let ops):
			// the engine's binary decoder reads version 1 only
			guard let frame = try? DOMApply.encode(ops, version: .v1) else { return 0 }
			return frame.withUnsafeBytes { raw in
				sink.applyDOMOps(raw.baseAddress, length: raw.count)
			}
		case .reply(let bytes):
			return writeReplyFrame(bytes)
		}
	}

	/// place reply bytes in the module frame buffer on wasm; a host build has
	/// no frame buffer, so the count stands in for the frame pointer.
	private static func writeReplyFrame(_ bytes: [UInt8]) -> Int32 {
		#if os(WASI)
		return Int32(truncatingIfNeeded: IslandEntry.writeFrame(bytes: bytes))
		#else
		return Int32(truncatingIfNeeded: bytes.count)
		#endif
	}
}
