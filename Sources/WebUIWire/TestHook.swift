// the opt-in test hook: the one readable name a gate may depend on.
//
// a dom id is obfuscated (`i-<8 base36>`) so it cannot drift into a selector.
// a hook is the deliberate exception: an element a smoke gate must address
// carries `data-testid="…"` beside its opaque id, so the selector stays stable
// while the id stays opaque.

// MARK: - TestHook

/// a typed `data-testid` name.
public protocol TestHook: Sendable, Hashable {
	/// the exact `data-testid` value the element ships.
	var testID: String { get }
}

extension TestHook where Self: RawRepresentable, RawValue == String {
	/// a string raw-value enum is its own hook: its raw value is the test id.
	public var testID: String { rawValue }
}
