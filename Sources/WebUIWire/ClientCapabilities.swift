// the client capability vocabulary (D5).
//
// a capability island declares which host doors its artifact may reach. the
// declaration is the *grant*: the plugin reads it out of the product's sources,
// compiles the client ABI only for a product that declares one, and then audits
// the built artifact's `webui_*` imports against it. an import the grant does
// not cover fails the build that produced it.
//
// the set is deliberately small and flat — an option set, not a hierarchy. the
// canonical spelling (``orderedNames`` / ``spelling``) is one vocabulary shared
// by three readers: a product's source declares it, the plugin's audit parses
// it, and a manifest or log prints it. one spelling, so a name cannot drift
// between the grant and the gate.
//
// six capabilities, one `UInt16` of bits: `domOps`, `graphics`, `sync`,
// `storage`, `input`, `worker`. `keymaps` and `editor` were folded into
// `.input` when the ABI moved to v2 — a keyboard chord and a text command are
// both the same door.

/// the hostcall capabilities a client artifact may declare.
///
/// `[]` is the default for every island: an artifact that declares nothing
/// reaches no host door and exports only the five-export island wire. declaring
/// a capability is what turns on the allocator/pump ABI and what the plugin's
/// import audit enforces.
public struct ClientCapabilities: OptionSet, Sendable, Hashable {
	/// the option bits. six capabilities fit one `UInt16`.
	public let rawValue: UInt16

	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// the DOM door — a kernel that patches, measures and focuses the host
	/// document (`webui_core`).
	public static let domOps = ClientCapabilities(rawValue: 1 << 0)
	/// the graphics door — a kernel that flushes a display list and decodes
	/// images (`webui_gfx`).
	public static let graphics = ClientCapabilities(rawValue: 1 << 1)
	/// the cooperative-executor door — timers, the async pump, the link relay
	/// (`webui_core`, `webui_link`).
	public static let sync = ClientCapabilities(rawValue: 1 << 2)
	/// the persistence door — the opaque byte log and the blob store
	/// (`webui_link`).
	public static let storage = ClientCapabilities(rawValue: 1 << 3)
	/// the input door — the IME, the clipboard, keymap chords and the file
	/// pickers (`webui_input`).
	public static let input = ClientCapabilities(rawValue: 1 << 4)
	/// the worker door — a request posted to the host's single worker
	/// (`webui_worker`).
	public static let worker = ClientCapabilities(rawValue: 1 << 5)

	/// every capability the vocabulary names.
	public static let all: ClientCapabilities = [.domOps, .graphics, .sync, .storage, .input, .worker]

	/// no grant required: the hostcalls every artifact may reach, including one
	/// that declares nothing. it is the empty set by construction — the name is
	/// the documentation, so a catalog entry reads `capability: .any` instead of
	/// a bare `[]` at the call site.
	public static let any = ClientCapabilities([])

	/// the canonical names, in bit order.
	///
	/// this array is the single spelling of the vocabulary: ``named(_:)``,
	/// ``names`` and ``spelling`` all derive from it, and the island plugin's
	/// audit parses this same literal out of the source. a name added here is
	/// therefore known to every reader at once — never edit one without the
	/// other two following from it.
	public static let orderedNames: [String] = [
		"domOps", "graphics", "sync", "storage", "input", "worker",
	]

	/// the capability a canonical name denotes, or `nil` when the name is not
	/// in the vocabulary.
	public static func named(_ name: String) -> ClientCapabilities? {
		guard let index = orderedNames.firstIndex(of: name) else { return nil }
		return ClientCapabilities(rawValue: UInt16(1 << index))
	}

	/// the capabilities this set holds, as canonical names in bit order.
	public var names: [String] {
		var result: [String] = []
		for (index, name) in Self.orderedNames.enumerated()
		where contains(ClientCapabilities(rawValue: UInt16(1 << index))) {
			result.append(name)
		}
		return result
	}

	/// the stable serialized spelling: canonical names in bit order, comma
	/// separated, no spaces. the empty grant is the empty string.
	public var spelling: String {
		var text = ""
		for name in names {
			if !text.isEmpty { text += "," }
			text += name
		}
		return text
	}

	/// decode a ``spelling``. `nil` when any token is not in the vocabulary —
	/// an audit that guessed would grant a door nobody declared.
	public init?(spelling: String) {
		var value: UInt16 = 0
		guard !spelling.isEmpty else {
			self.init(rawValue: 0)
			return
		}
		for token in spelling.split(separator: ",", omittingEmptySubsequences: false) {
			let name = Self.trimmed(token)
			guard let capability = ClientCapabilities.named(name) else { return nil }
			value |= capability.rawValue
		}
		self.init(rawValue: value)
	}

	/// a token's surrounding whitespace removed, without Foundation.
	private static func trimmed(_ token: Substring) -> String {
		var start = token.startIndex
		var end = token.endIndex
		while start < end, token[start] == " " || token[start] == "\t" { start = token.index(after: start) }
		while end > start {
			let before = token.index(before: end)
			guard token[before] == " " || token[before] == "\t" else { break }
			end = before
		}
		return String(token[start..<end])
	}
}
