// the document-level facts one render walk harvests.
//
// a page's document assembly needs three things the body only knows while it
// renders: the styles the body might address, the islands it mounts, and
// whether it emitted framework markup that needs the design-system sheet.
// every one of those used to be recovered by scanning the finished html
// (`body.contains("class=\"icon\")`, a `data-webui-island="…"` regex), which is
// a second pass over bytes the renderer had just written.
//
// the manifest is filled by the fused walk (`ViewNode.render(into:harvesting:)`)
// instead: the walk that writes the bytes records what it wrote.
//
// the whole manifest vocabulary is host-only: an embedded render walk renders
// bytes with no manifest parameter, no harvest branches and no descriptor, so
// the types compile only under `#if !hasFeature(Embedded)`.
//
// this file is Foundation-free on purpose: it is part of the wire leaf, and an
// island artifact links the wire.

#if !hasFeature(Embedded)

// MARK: - IslandDescriptor

/// one capability island a rendered arena mounts.
///
/// the descriptor is what a document needs to boot a region: the grant name the
/// engine matches `data-webui-island="…"` against, the artifact url it fetches
/// lazily, and the hostcall capabilities the mount declares. it is a value, so
/// the arena carries it — and a document reads it — without parsing rendered
/// html for an attribute.
public struct IslandDescriptor: Sendable, Hashable {
	/// the capability grant: the engine fetches the artifact only for a name
	/// the page's config carries.
	public let name: String
	/// the artifact url the engine fetches on first mount.
	public let entryURL: String
	/// the hostcall capabilities this mount declares.
	public let capabilities: ClientCapabilities
	/// whether the engine re-renders the region at its measured container
	/// width (on mount and on every resize).
	public let resizes: Bool

	/// one island mount.
	///
	/// `entryURL` defaults to the engine's own lazy-fetch path
	/// (`/__assets/webui-<name>.wasm`), which is the one spelling a product
	/// almost always means.
	public init(
		name: String,
		entryURL: String? = nil,
		capabilities: ClientCapabilities = [],
		resizes: Bool = false
	) {
		self.name = name
		self.entryURL = entryURL ?? IslandDescriptor.assetURL(for: name)
		self.capabilities = capabilities
		self.resizes = resizes
	}

	/// the engine's lazy-fetch path for an island artifact: `/__assets/webui-<name>.wasm`.
	public static func assetURL(for name: String) -> String {
		"/__assets/webui-" + name + ".wasm"
	}
}

// MARK: - DocumentManifest

/// what a render walk recorded about the document it rendered.
///
/// a default-constructed manifest is empty: no rules, no islands, neither
/// markup flag set. the walk fills it in render order, so `styles` reads in
/// first-seen cascade order and `islands` in first-seen mount order.
public struct DocumentManifest: Sendable {
	/// every style the walk harvested, deduplicated by ``Style/token``.
	///
	/// the order is first-seen render order, which is the cascade order the
	/// compiled sheet emits.
	public private(set) var styles: [Style] = []

	/// ``styles`` compiled into one sheet in the host layer.
	///
	/// it is compiled once, at the end of the walk that harvested the styles
	/// (not per style and not per element), so a body that stacks the same six
	/// styles on 50,000 rows compiles six rules once. the manifest holds the
	/// sheet's *bytes*; this is the text projection of them, for the readers that
	/// still name a sheet as a `String`.
	public var compiledStyles: CompiledStyleSheet {
		CompiledStyleSheet(
			css: String(decoding: compiledStyleBytes, as: UTF8.self),
			ruleCount: compiledStyleRuleCount
		)
	}

	/// the compiled sheet's bytes.
	private var compiledStyleBytes: [UInt8] = []

	/// how many `.<token>` class rules the compiled sheet declares.
	private var compiledStyleRuleCount = 0

	/// append the compiled sheet, byte for byte.
	///
	/// the byte door ``compiledStyles`` projects: a document assembly that writes
	/// into one buffer reads the sheet here and never materialises its text.
	public func writeCompiledStyles(into buffer: inout [UInt8]) {
		buffer.append(contentsOf: compiledStyleBytes)
	}

	/// every island the walk mounted, deduplicated by name, in first-seen order.
	public private(set) var islands: [IslandDescriptor] = []

	/// whether the walk emitted an icon element — a `class="icon"` marker.
	///
	/// this is the fact `HTMLDocument.diagnostics` used to recover with
	/// `body.contains("class=\"icon\")`.
	public private(set) var usesIcons: Bool = false

	/// whether the walk emitted a design-system component class.
	///
	/// the wire leaf cannot see the design system's generated class catalog
	/// (`SheetClass` lives above it), so this reads the closed vocabulary the
	/// leaf does own: the measured ``ControlClass`` tokens, plus the `icon`
	/// marker, which is the framework's own component class.
	public private(set) var usesDesignSystem: Bool = false

	/// the style tokens already recorded — the dedupe, by 8-byte token.
	private var seenStyleTokens: Set<StyleToken> = []

	/// every client feature the walk asked for.
	/// 2 bytes; the struct stays a value.
	public private(set) var features: ClientFeatures = []

	/// an empty manifest: nothing rendered yet.
	public init() {}

	/// a copy of this manifest with the harvested styles and their compiled
	/// `@layer host` bytes cleared: `styles`, the compiled sheet and its rule
	/// count, and the dedupe set are empty. every other fact — `islands`,
	/// `features`, `usesIcons`, `usesDesignSystem`, in their recorded order —
	/// is preserved, so a page whose external stylesheet already ships the
	/// app's `@StyleScope` catalog can omit the inline harvest without losing
	/// its island grants or client features. the receiver is a value and is
	/// left untouched.
	public func withoutStyles() -> DocumentManifest {
		var copy = self
		copy.styles = []
		copy.compiledStyleBytes = []
		copy.compiledStyleRuleCount = 0
		copy.seenStyleTokens = []
		return copy
	}

	// MARK: harvest doors
	//
	// package-scoped: the fused walk is the only producer. a caller reads the
	// manifest, it does not build one.

	/// record a style catalog the walk passed through.
	package mutating func record(styles newStyles: [Style]) {
		guard !newStyles.isEmpty else { return }
		for style in newStyles where seenStyleTokens.insert(style.token).inserted {
			styles.append(style)
		}
	}

	/// record one style — the single-attribute door.
	///
	/// ``record(styles:)`` takes a list, and a caller holding one style spelled
	/// `[style]`, which allocates an array per styled attribute: the harvest
	/// walk runs on every element, so that literal was one allocation per
	/// styled element on every render. this door appends without it.
	@inline(__always)
	package mutating func record(style: Style) {
		guard seenStyleTokens.insert(style.token).inserted else { return }
		styles.append(style)
	}

	/// record one island mount.
	///
	/// a repeat mount of the same name merges into the entry already recorded:
	/// the capabilities union (a second mount can only grant more) and the
	/// resize flag is the first mount that asked for it. this is the dedupe
	/// `WebUIDocument.declaredIslandNames` performed with a `Set<String>`.
	package mutating func record(island descriptor: IslandDescriptor, resizes: Bool) {
		guard !descriptor.name.isEmpty else { return }
		let entry = IslandDescriptor(
			name: descriptor.name,
			entryURL: descriptor.entryURL,
			capabilities: descriptor.capabilities,
			resizes: descriptor.resizes || resizes
		)
		guard let index = islands.firstIndex(where: { $0.name == entry.name }) else {
			islands.append(entry)
			return
		}
		let existing = islands[index]
		islands[index] = IslandDescriptor(
			name: existing.name,
			entryURL: existing.entryURL,
			capabilities: existing.capabilities.union(entry.capabilities),
			resizes: existing.resizes || entry.resizes
		)
	}

	/// record one feature the walk passed through.
	package mutating func record(feature: ClientFeatures) {
		guard !feature.isEmpty else { return }
		features.formUnion(feature)
	}

	/// record the icon marker.
	package mutating func markUsesIcons() {
		usesIcons = true
	}

	/// record a design-system component class.
	package mutating func markUsesDesignSystem() {
		usesDesignSystem = true
	}

	/// compile the harvested styles into ``compiledStyles``.
	///
	/// called once, at the end of a walk: compiling per style would rebuild the
	/// sheet on every `styleScope` node, which is the O(U²) this door exists to
	/// avoid.
	package mutating func compileStyles() {
		#if !hasFeature(Embedded)
		guard !styles.isEmpty else { return }
		compiledStyleBytes.removeAll(keepingCapacity: true)
		compiledStyleRuleCount = StyleCompiler.write(styles, into: &compiledStyleBytes)
		#endif
	}
}

#endif

// MARK: - RenderedBody

#if !hasFeature(Embedded)
/// one rendered body, with the document facts the same walk harvested.
///
/// the typed door a render pass hands its document: the bytes and the
/// ``DocumentManifest`` they were written with, so a document folds the
/// styles, islands and framework markup without re-walking (or scanning) the
/// markup it was given. `UnsafeMarkup.trusted` is public, so this is a typed
/// wrapper — the manifest travels with the bytes — not a capability.
///
/// deliberately **not** a `View`: `WebUIDocument(rendered:)` reads the manifest
/// this value carries, while a `@ViewBuilder` body would drop it silently. the
/// rendered door is therefore the one document spelling for a pre-rendered
/// body; a body that needs the page-region wrapper is wrapped as a
/// `RenderedBody` (`WebUIServer`'s `RenderedBody.inPageRegion()`), not in a
/// `ViewBuilder`.
///
/// host-only beside the manifest it carries: the wire leaf shares
/// `DocumentManifest`, but only a host render pass produces a body.
public struct RenderedBody: Sendable {
	/// the rendered bytes; the framework vouches for them.
	public let markup: UnsafeMarkup
	/// the styles, islands and framework markup the render walk recorded.
	public let manifest: DocumentManifest

	/// one rendered body and what its walk harvested.
	public init(markup: UnsafeMarkup, manifest: DocumentManifest = DocumentManifest()) {
		self.markup = markup
		self.manifest = manifest
	}
}
#endif
