// the client's feature vocabulary: one bit per js module cluster.
//
// the leaf owns the bits. the names, the spelling and the attribute table live
// above it or behind `#if !hasFeature(Embedded)` so an island artifact links
// code constants and no string table.
public struct ClientFeatures: OptionSet, Sendable, Hashable {
	public let rawValue: UInt16

	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}
}

/// the generated attribute-name -> feature table's host-only half.
///
/// the table is a string map, so it is compiled only for the host (the same
/// door `DocumentManifest.compileStyles` uses at `DocumentManifest.swift:194-200`).
/// the embedded build gets the stub below, so the harvest call site compiles in
/// both configurations and an island links zero bytes of table.
public enum ClientFeatureTable {
	#if hasFeature(Embedded)
	/// wasm-clean stub: an island render passes no manifest, so harvest never runs.
	public static func feature(forAttributeName name: String) -> ClientFeatures {
		[]
	}
	#endif
}
