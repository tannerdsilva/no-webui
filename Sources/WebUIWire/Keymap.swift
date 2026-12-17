// the declarative keymap: a page's shortcuts as typed values, resolved to the
// platform's accelerator vocabulary and matched synchronously.
//
// this leaf is embedded-clean by construction — no Foundation, no reflection —
// because `RuntimeConfig` carries a keymap into a page's boot meta and an
// island build may link the same file. the engine mirrors `KeyChord.matches`:
// it resolves `primary` against the page's platform hint and calls
// `preventDefault()` in the keydown task itself, never after a round trip.

// MARK: - KeymapPlatform

/// the platform whose accelerator convention a chord resolves against.
///
/// the server cannot know the client's platform, so a page publishes a hint
/// (`RuntimeConfig.platform`) or the engine reads the browser's; the hint only
/// changes what `Mod.primary` means, never which chord is declared.
public enum KeymapPlatform: String, Sendable, Hashable, CaseIterable {
	/// command is the primary accelerator; control is a plain modifier.
	case macOS
	/// control is the primary accelerator; command is a plain modifier.
	case other

	/// the platform this process builds for. a wasi island resolves to `.other`;
	/// the value only matters to host-side matching and tests, because the page
	/// resolves the engine-side table from its own hint.
	public static var host: KeymapPlatform {
		#if os(macOS)
		return .macOS
		#else
		return .other
		#endif
	}

	/// parse a page hint: `macos`/`mac`/`darwin` mean macOS, anything else is
	/// the other convention. `nil` is the engine's own detection, not this type's.
	public init?(hint: String?) {
		guard let hint, !hint.isEmpty else { return nil }
		switch hint.lowercased() {
			case "macos", "mac", "darwin", "macintel": self = .macOS
			default: self = .other
		}
	}

	public var isMac: Bool { self == .macOS }
}

// MARK: - Mod

/// a keyboard modifier set, with `primary` as the one platform-relative bit.
///
/// `primary` is the accelerator a page means when it writes "the platform's
/// command key": command on macOS, control elsewhere. it is resolved before a
/// chord is compared or serialized, so the wire never carries an ambiguous
/// bit — the page's table carries `primary` and the engine resolves it from
/// the page hint.
public struct Mod: OptionSet, Sendable, Hashable {
	public let rawValue: Int

	public init(rawValue: Int) {
		self.rawValue = rawValue
	}

	public static let shift = Mod(rawValue: 1 << 0)
	public static let control = Mod(rawValue: 1 << 1)
	public static let option = Mod(rawValue: 1 << 2)
	public static let command = Mod(rawValue: 1 << 3)
	/// the platform's primary accelerator: command on macOS, control elsewhere.
	public static let primary = Mod(rawValue: 1 << 4)

	public static let none: Mod = []

	/// this set with `primary` replaced by the platform's concrete key.
	public func normalized(for platform: KeymapPlatform) -> Mod {
		guard contains(.primary) else { return self }
		var resolved = subtracting(.primary)
		resolved.insert(platform.isMac ? .command : .control)
		return resolved
	}

	/// the wire names in a fixed order, so a table's bytes are deterministic.
	public var wireNames: [String] {
		var names: [String] = []
		if contains(.shift) { names.append("shift") }
		if contains(.control) { names.append("control") }
		if contains(.option) { names.append("option") }
		if contains(.command) { names.append("command") }
		if contains(.primary) { names.append("primary") }
		return names
	}

	/// parse wire names; an unknown name is ignored rather than failing the
	/// whole chord, because a newer page may name a modifier an older build
	/// does not know and the remaining set is still meaningful.
	public init(wireNames: [String]) {
		var set: Mod = []
		for name in wireNames {
			switch name {
				case "shift": set.insert(.shift)
				case "control", "ctrl": set.insert(.control)
				case "option", "alt": set.insert(.option)
				case "command", "meta", "cmd": set.insert(.command)
				case "primary", "mod": set.insert(.primary)
				default: continue
			}
		}
		self = set
	}
}

// MARK: - KeyChord

/// one shortcut: a key (the layout-dependent `event.key`) or a code (the
/// layout-independent `event.code`), plus the exact modifier set.
public struct KeyChord: Sendable, Hashable {
	/// which identity the chord matches on.
	public enum Identity: Sendable, Hashable {
		/// `event.key` — layout-dependent, case-insensitive for a single character.
		case key(String)
		/// `event.code` — physical key, exact.
		case code(String)
	}

	public let identity: Identity
	public let mods: Mod

	/// a chord on the typed character (`s`, `Tab`, `Enter`).
	public init(key: String, mods: Mod = []) {
		self.identity = .key(key)
		self.mods = mods
	}

	/// a chord on the physical key (`KeyS`, `Tab`).
	public init(code: String, mods: Mod = []) {
		self.identity = .code(code)
		self.mods = mods
	}

	public var key: String? {
		if case .key(let value) = identity { return value }
		return nil
	}

	public var code: String? {
		if case .code(let value) = identity { return value }
		return nil
	}

	/// the chord with `primary` resolved for `platform`.
	public func resolved(for platform: KeymapPlatform) -> KeyChord {
		KeyChord(identity: identity, mods: mods.normalized(for: platform))
	}

	/// exact-set match: a chord with shift does not match a press without it,
	/// and a chord with no modifier does not match a press that carries one.
	public func matches(key pressedKey: String?, code pressedCode: String?, mods pressed: Mod, platform: KeymapPlatform) -> Bool {
		guard mods.normalized(for: platform) == pressed.normalized(for: platform) else { return false }
		switch identity {
			case .key(let expected):
				guard let pressedKey else { return false }
				return Self.keyEquals(pressedKey, expected)
			case .code(let expected):
				guard let pressedCode else { return false }
				return pressedCode == expected
		}
	}

	/// a single character compares case-insensitively (`Shift+S` reports `S`);
	/// a named key (`Tab`, `Enter`, `ArrowUp`) compares exactly.
	static func keyEquals(_ lhs: String, _ rhs: String) -> Bool {
		if lhs.count == 1, rhs.count == 1 { return lhs.lowercased() == rhs.lowercased() }
		return lhs == rhs
	}

	private init(identity: Identity, mods: Mod) {
		self.identity = identity
		self.mods = mods
	}
}

// MARK: - KeyBinding

/// one row of a keymap: the chord, the action it names, and the component the
/// engine sends the action to.
///
/// the component is required because a shortcut is a server consequence: the
/// engine answers a match with an `event` frame named `keymap` whose payload
/// carries `action`, so a handler registered with `.on(.custom("keymap"), id:)`
/// on that component receives it.
public struct KeyBinding: Sendable, Hashable {
	public let chord: KeyChord
	public let action: String
	public let component: ComponentID
	/// whether the chord fires while the focused element is editable.
	/// default `false` (declines in inputs); a "send" chord opts in with `true`.
	public let ignoresEditable: Bool

	public init(
		_ chord: KeyChord,
		action: String,
		component: ComponentID,
		ignoresEditable: Bool = false
	) {
		self.chord = chord
		self.action = action
		self.component = component
		self.ignoresEditable = ignoresEditable
	}

	/// the same binding with its chord resolved for `platform`; `ignoresEditable` carried.
	public func resolved(for platform: KeymapPlatform) -> KeyBinding {
		KeyBinding(chord.resolved(for: platform), action: action, component: component, ignoresEditable: ignoresEditable)
	}
}

// MARK: - Keymap

/// a page's shortcut table.
///
/// resolution is deterministic: the first binding for a chord wins, the input
/// order is preserved, and a duplicate chord is dropped rather than emitted
/// twice (the engine's matcher would otherwise answer the first row, making the
/// second a dead declaration).
public struct Keymap: Sendable, Hashable {
	public let bindings: [KeyBinding]

	public init(_ bindings: [KeyBinding]) {
		self.bindings = bindings
	}

	/// the table with `primary` resolved and duplicate chords dropped.
	public func resolved(for platform: KeymapPlatform) -> [KeyBinding] {
		var seen: Set<KeyChord> = []
		var rows: [KeyBinding] = []
		for binding in bindings {
			let resolved = binding.resolved(for: platform)
			guard seen.insert(resolved.chord).inserted else { continue }
			rows.append(resolved)
		}
		return rows
	}

	/// the synchronous matcher: the first chord that matches the pressed key,
	/// code and modifier set. an IME composition never matches — a keydown
	/// carrying `isComposing` (or the legacy `keyCode === 229`) is composition
	/// input, not a shortcut.
	public func match(
		key: String? = nil,
		code: String? = nil,
		mods: Mod = [],
		isComposing: Bool = false,
		platform: KeymapPlatform = .host,
		editable: Bool = false
	) -> KeyBinding? {
		guard !isComposing else { return nil }
		for binding in resolved(for: platform)
		where !(editable && !binding.ignoresEditable)
			&& binding.chord.matches(key: key, code: code, mods: mods, platform: platform) {
			return binding
		}
		return nil
	}

	/// the boot-meta table: one compact array of objects, `key`/`code`, `mods`
	/// (omitted when empty), `action`, `component`. `primary` stays unresolved
	/// on the wire so one page serves both conventions; the engine resolves it
	/// from the page's platform hint.
	public func encodedJSON() -> String {
		let rows = bindings.map { binding -> String in
			var fields: [String] = []
			switch binding.chord.identity {
				case .key(let value): fields.append("\"key\":\"\(JSONValue.escapeString(value))\"")
				case .code(let value): fields.append("\"code\":\"\(JSONValue.escapeString(value))\"")
			}
			let mods = binding.chord.mods.wireNames
			if !mods.isEmpty {
				let names = mods.map { "\"\($0)\"" }.joined(separator: ",")
				fields.append("\"mods\":[\(names)]")
			}
			fields.append("\"action\":\"\(JSONValue.escapeString(binding.action))\"")
			fields.append("\"component\":\"\(JSONValue.escapeString(binding.component.value))\"")
			if binding.ignoresEditable {
				fields.append("\"ignoresEditable\":true")
			}
			return "{" + fields.joined(separator: ",") + "}"
		}
		return "[" + rows.joined(separator: ",") + "]"
	}
}

#if !hasFeature(Embedded)
// the host-side coding door: `RuntimeConfig` synthesizes `Encodable`, so its
// keymap member must be encodable. the page path is `encodedJSON()`, never this
// conformance; this one keeps the values structured rather than flattened.
extension Mod: Codable {
	public init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		self.init(wireNames: try container.decode([String].self))
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(wireNames)
	}
}

extension KeyChord: Codable {
	private enum CodingKeys: String, CodingKey {
		case key, code, mods
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let mods = try container.decodeIfPresent(Mod.self, forKey: .mods) ?? []
		if let key = try container.decodeIfPresent(String.self, forKey: .key) {
			self.init(key: key, mods: mods)
		} else {
			self.init(code: try container.decode(String.self, forKey: .code), mods: mods)
		}
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		switch identity {
			case .key(let value): try container.encode(value, forKey: .key)
			case .code(let value): try container.encode(value, forKey: .code)
		}
		if !mods.wireNames.isEmpty { try container.encode(mods, forKey: .mods) }
	}
}

extension KeyBinding: Codable {
	private enum CodingKeys: String, CodingKey {
		case chord, action, component, ignoresEditable
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.init(
			try container.decode(KeyChord.self, forKey: .chord),
			action: try container.decode(String.self, forKey: .action),
			component: try container.decode(ComponentID.self, forKey: .component),
			ignoresEditable: try container.decodeIfPresent(Bool.self, forKey: .ignoresEditable) ?? false
		)
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(chord, forKey: .chord)
		try container.encode(action, forKey: .action)
		try container.encode(component, forKey: .component)
		if ignoresEditable { try container.encode(true, forKey: .ignoresEditable) }
	}
}

extension Keymap: Codable {
	public init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		self.init(try container.decode([KeyBinding].self))
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(bindings)
	}
}
#endif
