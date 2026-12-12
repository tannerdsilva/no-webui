// the persistence-key vocabulary: the names a client reads and writes its own
// local state under.
//
// a storage key is a value the browser owns, so it is the one identifier the
// server never sees. spelling it as a raw string let two components pick the
// same key and silently overwrite each other, and let a key drift between the
// host page and an island that shares its origin. the minted spelling below is
// deterministic across macOS, linux and wasm32 (it folds the same fnv-1a hash
// the style vocabulary uses), so both sides of that origin derive the same key
// from the same seed without a handshake.
//
// this file is Foundation-free on purpose: it is part of the wire leaf.

// MARK: - Base36Mint

/// the shared minting fold for the `sk-` / `dg-` identifier families.
///
/// one fold, two prefixes: a key and a drag group are both "eight base36 digits
/// of a deterministic hash", and keeping the arithmetic in one place is what
/// stops the two spellings from drifting apart.
enum Base36Mint {
	/// `prefix` followed by the low 41 bits of the seed's fnv-1a hash, as eight
	/// base36 digits.
	///
	/// an already-minted name is returned unchanged, so
	/// `name(seed: name(seed: "draft", prefix: p), prefix: p)` is idempotent —
	/// a key that round-trips through its own spelling does not mint twice.
	static func name(seed: String, prefix: String) -> String {
		if isMinted(seed, prefix: prefix) { return seed }
		var hash = StyleHash()
		hash.combine(seed)
		return hash.token(prefix: prefix)
	}

	/// whether `candidate` is `prefix` plus exactly eight base36 digits.
	static func isMinted(_ candidate: String, prefix: String) -> Bool {
		guard candidate.hasPrefix(prefix) else { return false }
		let digits = candidate.dropFirst(prefix.count)
		guard digits.count == 8 else { return false }
		for character in digits {
			switch character {
			case "0"..."9", "a"..."z":
				continue
			default:
				return false
			}
		}
		return true
	}
}

// MARK: - StorageKey

/// a name a client stores local state under, spelled `sk-<8 base36>`.
///
/// conformance is the declaration: an app names its own keys once (an enum whose
/// raw value is the seed), and every door that takes `some StorageKey` accepts
/// only that vocabulary. `WebUISplitView` and the scroll/draft behaviors take
/// one, so a component cannot be handed an arbitrary string where a storage key
/// belongs.
public protocol StorageKey: Sendable, Hashable {
	/// the client-facing key the value is stored under: `sk-<8 base36>`.
	var storageName: String { get }
}

extension StorageKey where Self: RawRepresentable, Self.RawValue == String {
	/// the raw value is the seed; the minted spelling is the key.
	public var storageName: String {
		Base36Mint.name(seed: rawValue, prefix: StorageKeyName.prefix)
	}
}

/// a storage key with no vocabulary behind it — the door an ad-hoc key spells,
/// and the concrete type a `some StorageKey` parameter is satisfied by.
public struct StorageKeyName: StorageKey, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
	/// the prefix every storage key carries.
	public static let prefix = "sk-"

	/// the seed the key is minted from, or an already-minted key.
	public let rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// a key seeded by `rawValue`.
	public init(_ rawValue: String) {
		self.rawValue = rawValue
	}

	public init(stringLiteral value: String) {
		self.rawValue = value
	}

	/// the minted key.
	public var description: String { storageName }

	/// the minted spelling of `seed` under the storage-key prefix.
	public static func mint(_ seed: String) -> String {
		Base36Mint.name(seed: seed, prefix: prefix)
	}
}
