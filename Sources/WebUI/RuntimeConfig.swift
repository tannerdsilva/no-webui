// MARK: - RuntimeConfig

/// the per-page client settings a document embeds — socket endpoints and timings, debounce windows, the render token — serialized into the `webui-config` meta.
public struct RuntimeConfig: Sendable, Encodable {
	public var wsUrl: String?
	public var wsReconnect: Bool?
	public var wsMaxReconnectDelayMs: Int?
	public var wsPingIntervalMs: Int?
	public var wsPongTimeoutMs: Int?
	public var maxQueueSize: Int?
	public var debounceInputMs: Int?
	public var debounceMaxWaitMs: Int?
	public var optimisticSettleMs: Int?
	public var logLevel: String?
	/// a per-render token minted by the server and echoed back with every
	/// `event`/`ping` over the websocket. the server routes only messages
	/// carrying a token it minted for the current session — a stale page whose
	/// socket reconnects after a different user logs in cannot replay queued
	/// events into that user's router (cross-session replay).
	public var renderToken: String?
	/// the applet-harness capability grants (harness v2+; no effect on the
	/// js-runtime path). the chamber wires the corresponding env imports only
	/// when granted — a page that never asks for `clipboard` cannot use it.
	public var capabilities: [String]?
	/// the client-state persistence backend (harness v4): `"localstorage"`
	/// (default) or `"indexeddb"` (durable beyond the ~5 mb limit, async
	/// writes). the chamber picks the backing; the module-side store contract
	/// is unchanged.
	public var persistence: String?
	/// the largest websocket frame the server accepts, in bytes — the number
	/// `WebUIServerConfig.maxFrameSize` enforces, published so the engine can
	/// refuse an over-budget frame locally: refusing it before `ws.send` keeps
	/// the socket open, where the server's answer to an over-budget frame is a
	/// 1009 close.
	///
	/// `nil` — the default, and every page a host that does not set it renders
	/// — leaves the engine's check off, so an older page's bytes are unchanged
	/// and it behaves exactly as it did before the budget existed.
	public var maxFrameBytes: Int?
	/// the wasm capability islands this page may mount: island name → the
	/// content-addressed path the host serves it at
	/// (`/__assets/webui-<name>.<sha8>.wasm`). the engine fetches the hashed
	/// url when it is here and falls back to the stable alias
	/// (`/__assets/webui-<name>.wasm`) when it is not — so a page from an
	/// older build still resolves, and a page that publishes the table never
	/// pays for a revalidation.
	///
	/// `nil` — the default, and every page a host that does not set it
	/// renders — leaves the engine's fallback as the only path, so an older
	/// page's bytes are unchanged.
	public var islandURLs: [String: String]?
	/// the platform whose accelerator convention the page's keymap resolves
	/// against (`"macos"`, `"other"`). a host may pin it for a kiosk or a test;
	/// `nil` lets the engine read the browser's own platform. it changes only
	/// what `Mod.primary` means — never which chord is declared.
	public var platform: String?
	/// the page's declarative shortcut table. the engine matches a keydown
	/// synchronously (calling `preventDefault()` in the same task, before any
	/// round trip), skips matching during an IME composition, and answers a
	/// match with a `keymap` event frame carrying the action to the binding's
	/// component.
	public var keymap: Keymap?
	/// whether this page mounts the development HUD (D21).
	///
	/// `true` is a development-only flag: the engine lazily fetches
	/// `/ui/webui-dev-hud.js` and mounts one overlay with frame timings, wasm
	/// memory, island/worker state and the last wasm trap's (symbolized) stack.
	/// `nil`/`false` — the default, and every production page — ships no HUD
	/// element, no timer and no request for the asset: the engine's only cost
	/// is one comparison at boot.
	public var devHUD: Bool?
	/// the build this page's bytes came from: 12 lowercase hex characters a
	/// `WebApp` mints once per process from the client assets it serves.
	///
	/// the engine echoes it in the socket's hello frame, and the server answers
	/// a tab whose stamp no longer matches the running build with
	/// `{"type":"upgrade","buildStamp":"…"}` — so a rolling deploy tells stale
	/// open tabs to reload onto the new frontend instead of letting them drive a
	/// router that has moved on.
	///
	/// `nil` — the default, and every page a host that does not serve a
	/// `WebApp` renders — sends no stamp at all: the hello frame is omitted, the
	/// server never answers an upgrade, and the emitted bytes are exactly the
	/// bytes the meta carried before this knob existed.
	public var buildStamp: String?

	public init(
		wsUrl: String? = nil,
		wsReconnect: Bool? = nil,
		wsMaxReconnectDelayMs: Int? = nil,
		wsPingIntervalMs: Int? = nil,
		wsPongTimeoutMs: Int? = nil,
		maxQueueSize: Int? = nil,
		debounceInputMs: Int? = nil,
		debounceMaxWaitMs: Int? = nil,
		optimisticSettleMs: Int? = nil,
		logLevel: String? = nil,
		renderToken: String? = nil,
		capabilities: [String]? = nil,
		persistence: String? = nil,
		maxFrameBytes: Int? = nil,
		islandURLs: [String: String]? = nil,
		platform: String? = nil,
		keymap: Keymap? = nil,
		devHUD: Bool? = nil,
		buildStamp: String? = nil
	) {
		self.wsUrl = wsUrl
		self.wsReconnect = wsReconnect
		self.wsMaxReconnectDelayMs = wsMaxReconnectDelayMs
		self.wsPingIntervalMs = wsPingIntervalMs
		self.wsPongTimeoutMs = wsPongTimeoutMs
		self.maxQueueSize = maxQueueSize
		self.debounceInputMs = debounceInputMs
		self.debounceMaxWaitMs = debounceMaxWaitMs
		self.optimisticSettleMs = optimisticSettleMs
		self.logLevel = logLevel
		self.renderToken = renderToken
		self.capabilities = capabilities
		self.persistence = persistence
		self.maxFrameBytes = maxFrameBytes
		self.islandURLs = islandURLs
		self.platform = platform
		self.keymap = keymap
		self.devHUD = devHUD
		self.buildStamp = buildStamp
	}

	/// a copy of this config with `names` folded into ``capabilities``
	/// (the caller's order first, then new names in first-seen order;
	/// duplicates dropped). `WebUIDocument` calls this for every capability a
	/// page's body declares, so declaring an island replaces the
	/// hand-maintained list.
	public func addingCapabilities(_ names: [String]) -> RuntimeConfig {
		var merged = capabilities ?? []
		for name in names where !merged.contains(name) {
			merged.append(name)
		}
		var copy = self
		copy.capabilities = merged
		return copy
	}

	public var isEmpty: Bool {
		wsUrl == nil && wsReconnect == nil && wsMaxReconnectDelayMs == nil
			&& wsPingIntervalMs == nil && wsPongTimeoutMs == nil && maxQueueSize == nil
			&& debounceInputMs == nil && debounceMaxWaitMs == nil
			&& optimisticSettleMs == nil && logLevel == nil && renderToken == nil
			&& capabilities == nil && persistence == nil && maxFrameBytes == nil
			&& islandURLs == nil && platform == nil && keymap == nil
			&& devHUD == nil && buildStamp == nil
			}

	public func encodedJSON() -> String {
		var entries: [String] = []
		if let v = wsUrl { entries.append("\"wsUrl\":\(jsonStringLiteral(v))") }
		if let v = wsReconnect { entries.append("\"wsReconnect\":\(v)") }
		if let v = wsMaxReconnectDelayMs { entries.append("\"wsMaxReconnectDelay\":\(v)") }
		if let v = wsPingIntervalMs { entries.append("\"wsPingInterval\":\(v)") }
		if let v = wsPongTimeoutMs { entries.append("\"wsPongTimeout\":\(v)") }
		if let v = maxQueueSize { entries.append("\"maxQueueSize\":\(v)") }
		if let v = debounceInputMs { entries.append("\"debounceInputMs\":\(v)") }
		if let v = debounceMaxWaitMs { entries.append("\"debounceMaxWaitMs\":\(v)") }
		if let v = optimisticSettleMs { entries.append("\"optimisticSettleMs\":\(v)") }
		if let v = logLevel { entries.append("\"logLevel\":\(jsonStringLiteral(v))") }
		if let v = renderToken { entries.append("\"renderToken\":\(jsonStringLiteral(v))") }
		if let v = capabilities {
			let escaped = v.map(jsonStringLiteral).joined(separator: ",")
			entries.append("\"capabilities\":[\(escaped)]")
		}
		if let v = persistence { entries.append("\"persistence\":\(jsonStringLiteral(v))") }
		// after `persistence`, so a config that sets both keeps its byte order
		// and a config that sets neither emits the same bytes it always did.
		if let v = maxFrameBytes { entries.append("\"maxFrameBytes\":\(v)") }
		// the island table last, for the same reason: a config that never sets it emits
		// exactly the bytes it always did. keys are sorted so the meta is deterministic —
		// the page bytes are a test surface.
		if let v = islandURLs {
			let pairs = v.sorted { $0.key < $1.key }.map { entry in
				"\(jsonStringLiteral(entry.key)):\(jsonStringLiteral(entry.value))"
			}
			entries.append("\"islandURLs\":{\(pairs.joined(separator: ","))}")
		}
		// the platform hint and the keymap last, for the same reason: a config
		// that never sets them emits exactly the bytes it always did. the keymap
		// keeps `primary` unresolved — the engine resolves it from the hint, so
		// one page serves both accelerator conventions.
		if let v = platform { entries.append("\"platform\":\(jsonStringLiteral(v))") }
		if let v = keymap { entries.append("\"keymap\":\(v.encodedJSON())") }
		// the dev hud flag last, for the same reason: a page that never sets it
		// emits exactly the bytes it always did, and a production page carries
		// not one byte of development surface.
		if let v = devHUD { entries.append("\"devHUD\":\(v)") }
		// the build stamp last, for the same reason: a config that never sets it
		// emits exactly the bytes it always did, and the meta is byte-identical.
		if let v = buildStamp { entries.append("\"buildStamp\":\(jsonStringLiteral(v))") }
		return "{" + entries.joined(separator: ",") + "}"
	}

	private func jsonStringLiteral(_ string: String) -> String {
		var result = "\""
		for scalar in string.unicodeScalars {
			switch scalar {
			case "\\": result += "\\\\"
			case "\"": result += "\\\""
			case "\n": result += "\\n"
			case "\r": result += "\\r"
			case "\t": result += "\\t"
			case "\0": result += "\\u0000"
			default:
				if scalar.value < 0x20 {
					// Foundation-free stand-in for `String(format: "\\u%04x", …)`:
					// backslash + 4 lowercase zero-padded hex digits.
					result += "\\u" + Self.hex4LowerCase(scalar.value)
				} else {
					result.unicodeScalars.append(scalar)
				}
			}
		}
		result += "\""
		return result
	}

	/// 4 lowercase zero-padded hex digits of a unicode scalar value
	/// (the `%04x` half of the replaced `String(format:)` call).
	private static func hex4LowerCase(_ value: UInt32) -> String {
		let digits = Array("0123456789abcdef")
		func d(_ shift: UInt32) -> Character { digits[Int((value >> shift) & 0xf)] }
		return String([d(12), d(8), d(4), d(0)])
	}
}
