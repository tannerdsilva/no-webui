// the cascade layers a document can carry, in document order.
//
// this is the wire-leaf copy: the host `WebUI` module declares the same enum
// today, and the typed-style migration moves the vocabulary down to the leaf so a
// wasm island can name a layer without linking the host. the cases and the order
// statement match the host copy exactly, so re-exporting this one cannot move a
// served byte.

// MARK: - CascadeLayer

/// the cascade layers a document can carry, in document order.
///
/// the framework sheet ships in `webui` (component rules) and `webui.utilities`
/// (the layout primitives the asset tool prepends); a host's own stylesheet rides
/// `host` by default. the cascade fixes a layer's position from the *first*
/// statement that names it — a layer introduced later outranks earlier ones — so
/// ``orderStatement`` places `host` last no matter where its bytes land relative
/// to the framework sheet.
public enum CascadeLayer: String, Sendable, CaseIterable, Equatable {
	/// the framework's own component layer.
	case webui
	/// the layout-primitive layer, a named sub-layer of ``webui``.
	case utilities = "webui.utilities"
	/// the layer a host's custom components ride. declared last, so it wins the
	/// cascade by origin — equal or lower specificity, zero `!important`.
	case host

	/// the canonical document-wide layer order, as an `@layer` statement:
	/// framework first, utilities second, host last.
	///
	/// re-stating a name is a no-op (first mention fixes the position), so a host
	/// sheet can carry this statement safely beside the framework's own
	/// `@layer webui, webui.utilities;` — and a browser that sees only this
	/// statement still orders the layers correctly.
	public static var orderStatement: String {
		// a closure, not `map(\.rawValue)`: embedded swift forbids key-path
		// literals, and this leaf is the reference for what compiles there.
		"@layer \(allCases.map { $0.rawValue }.joined(separator: ", "));"
	}
}
