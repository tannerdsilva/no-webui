import Foundation
import Testing
@testable import WebUI
import WebUIBuild
import WebUIWire

// MARK: - the G3 feature census
//
// `designer/assets/client-features.txt` is the wire: it names each client
// feature bit, owns every `data-*` attribute token a page can declare, and
// selects the client shard a page downloads. this suite is the census that
// holds the scope file, the generated tables, the typed conformers, the module
// sources and the shard assembly to one account:
//
//   1. scope parity — every token sits in one scope row and every module
//      binder sits in one scope;
//   2. every `AttributeRepresentable.name` constant and every token a JS
//      module reads resolves to a scope row (unknown lookups harvest `.core`
//      and pull no bytes);
//   3. every conformer's `clientFeature` equals `ClientFeatureTable.byAttribute`;
//   4. `client-features.txt` equals `ScopeFile.render` of its parsed entries
//      modulo the comment lines that annotate the retired rows;
//   5. every one-feature shard and the union carry exactly the present
//      fragments and installer lines (retired modules ship zero bytes);
//   6. rendering `UploadDestination` records `.upload` (plus `.core`) and
//      links its shard before the engine; a `.core`-only page links no shard;
//   7. a `Raw` body naming `data-anchor` resolves `.anchor` even when the
//      document declares `.upload`.
//
// measurements at this base (recorded in the slice reply): 12 scope rows, 140
// unique tokens, 47 `AttributeRepresentable` conformers (46 C2 §2.4 rows plus
// `DropPassthroughAttribute`, C1 §8 item 4), 7 live feature module files (3 active
// capability modules `islands`/`extensions`/`upload` plus the 4 deferred rows
// `dnd`/`split`/`selection`/`a11y-ext` that still ship their shard until WA-17/18
// lands) and 4 deleted-shard rows (`anchor` since WA-12, `filter`/`table` since
// WA-15, `forms` since WA-16 — their server behaviours in
// `Sources/WebUIServer/TableFilterBehaviour.swift` /
// `Sources/WebUIServer/FormsBehaviour.swift` own the consequences), 1 kernel source
// (WA-20), 16 core binders (`data-dismiss` retired with the WA-11 dismiss
// stack; `data-popover` is a core scope row since the native popover component
// migration), 26 scope tokens whose only carrier was the legacy flat engine
// (`designer/assets/webui-engine*.js`, deleted by WA-05 / W3-C2-SERVE and
// asserted retired from every active source), the deleted anchor shard
// (`data-overlay-open-class`, `data-submenu-for`, `data-active`), the deleted
// filter/table shards (`data-table-filter`, `data-filter-panel`,
// `data-highlight` — the server behaviour renders the highlight now), the
// deleted forms shard's server-rendered `data-editing` marker and the core-row
// `data-open` the frozen `webui-anchor-fallback.js` driver still reads/writes
// (no core JS reads it since forms.js's drawer flip retired).

@Suite("ClientFeatureCensus")
struct ClientFeatureCensusTests {

	/// the eight non-active feature rows: their bit and tokens stay and their client
	/// fragment retires (WA-12..WA-18). four shard files are deleted; four still ship
	/// their shard file (WA-17/18 pending) — `deletedShards` and `deferredShards` split
	/// the two so the census refuses a re-shipped deleted module (WA-HR3 L3).
	static let retiredFeatures: [String] = [
		"anchor", "dnd", "split", "filter", "selection", "table", "forms", "a11yExt",
	]

	/// the non-active rows whose shard file is deleted: the fragment is the empty literal.
	static let deletedShards: [String] = ["anchor", "filter", "table", "forms"]

	/// the non-active rows whose shard file still ships (WA-17/18 pending): the fragment
	/// is the live module envelope, not empty.
	static let deferredShards: [String] = ["dnd", "split", "selection", "a11yExt"]

	/// the three capability modules that stay active (plus `core`, the kernel).
	static let activeCapabilities: [String] = ["islands", "extensions", "upload"]

	/// the fragment-table key for a feature: `a11yExt` maps to `a11y-ext`.
	static func fragmentKey(_ feature: String) -> String {
		feature == "a11yExt" ? "a11y-ext" : feature
	}

	/// the selected modules that actually ship bytes: a retired module's
	/// fragment is empty (or absent) and contributes nothing to the shard.
	static func presentFragmentKeys(
		for features: ClientFeatures,
		fragments: [String: String]
	) -> [String] {
		ClientFeatures.orderedNames.filter { name in
			guard name != "core", let feature = ClientFeatures.named(name),
				features.contains(feature) else { return false }
			return !(fragments[fragmentKey(name)] ?? "").isEmpty
		}.map(fragmentKey)
	}

	// MARK: - repo access

	/// the package root, from this file's location.
	static let packageRoot = FrozenSurface.packageRoot()

	static var clientFeaturesURL: URL {
		packageRoot.appendingPathComponent("designer/assets/client-features.txt")
	}

	static func read(_ relative: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
	}

	/// the shipped scope file, through the shared reader.
	static func entries() throws -> [ScopeEntry] {
		try ScopeFile.load(from: clientFeaturesURL.path, label: "client-features")
	}

	/// token → the scope row that owns it.
	static func scopeMap(_ entries: [ScopeEntry]) -> [String: String] {
		var map: [String: String] = [:]
		for entry in entries {
			for token in entry.tokens { map[token] = entry.name }
		}
		return map
	}

	// MARK: - module source shapes

	/// one feature module (`designer/assets/engine/features/<name>.js`).
	struct FeatureModule {
		/// the file basename, e.g. `a11y-ext`.
		let name: String
		/// the scope row the module answers, e.g. `a11yExt`.
		let scopeName: String
		/// the tokens its single `// attrs:` line declares.
		let attrs: [String]
		/// the `BEHAVIORS['data-…']` keys it registers.
		let binders: [String]
	}

	/// the scope name a feature module answers: `a11y-ext` maps to `a11yExt`,
	/// every other module name is its own scope.
	static func scopeName(forModule name: String) -> String {
		name == "a11y-ext" ? "a11yExt" : name
	}

	static func featureModules() throws -> [FeatureModule] {
		let directory = packageRoot.appendingPathComponent("designer/assets/engine/features")
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		return try names.map { file in
			let name = String(file.dropLast(3))
			let source = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
			let first = source.components(separatedBy: "\n").first ?? ""
			let attrs: [String]
			if first.hasPrefix("// attrs:") {
				attrs = first.dropFirst("// attrs:".count)
					.split(whereSeparator: { $0 == " " || $0 == "\t" })
					.map(String.init)
			} else {
				attrs = []
			}
			return FeatureModule(
				name: name,
				scopeName: scopeName(forModule: name),
				attrs: attrs,
				binders: binders(in: source)
			)
		}
	}

	/// the single kernel source (`designer/assets/webui-kernel.js`), read from disk.
	static func coreSources() throws -> [(file: String, source: String)] {
		[("webui-kernel.js", try String(
			contentsOf: packageRoot.appendingPathComponent("designer/assets/webui-kernel.js"),
			encoding: .utf8
		))]
	}

	/// every `BEHAVIORS['data-…'] =` registration in `source`, in order.
	static func binders(in source: String) -> [String] {
		source.matches(of: /BEHAVIORS\['(data-[a-z0-9-]+)'\]\s*=/).map { String($0.output.1) }
	}

	/// every `data-…` token a JS source spells, duplicates dropped.
	static func dataTokens(in source: String) -> Set<String> {
		Set(source.matches(of: /data-[a-z][a-z0-9-]*/).map { String($0.output) })
	}

	/// the scope tokens that no module in the modular tree declares: the
	/// virtual-list pool and the media open/save probe, carried only by the
	/// legacy flat engine bytes until W3-C2-SERVE (WA-05) deleted those files,
	/// the anchor-row tokens the deleted anchor shard owned
	/// (`data-overlay-open-class` on the dropdown placement panel,
	/// `data-submenu-for` on a cascade panel, and the core-row `data-active`
	/// the menu walk wrote — WA-12 deleted the shard; the components still emit
	/// the anchor markers, no client JS reads them), the filter/table
	/// shard's own tokens (`data-table-filter`, `data-filter-panel`, and the
	/// core-row `data-highlight` the token palette's highlight walk wrote —
	/// WA-15 deleted the two shards; the server behaviour renders the
	/// highlight and the palette rows, no client JS reads them), and the forms
	/// row's two core-row tokens (WA-16 deleted the forms shard: `data-editing`
	/// is the server-rendered inline-edit phase marker in
	/// `Sources/WebUIServer/FormsBehaviour.swift`, and `data-open` is read and
	/// written only by the frozen `webui-anchor-fallback.js` driver). they stay
	/// retired — the census asserts no active JS spells one again (the frozen
	/// anchor fallback is the one documented carrier, see `fallbackDrivenTokens`).
	static let legacyOnlyTokens: Set<String> = [
		"data-open-into", "data-open-state", "data-save-from", "data-save-name",
		"data-save-state", "data-virtual-count", "data-virtual-format",
		"data-virtual-index", "data-virtual-item-height", "data-virtual-label",
		"data-virtual-list", "data-virtual-overscan", "data-virtual-page-height",
		"data-virtual-row", "data-virtual-sizer", "data-virtual-window",
		"data-webui-open", "data-webui-save",
		"data-overlay-open-class", "data-submenu-for", "data-active",
		"data-table-filter", "data-filter-panel", "data-highlight",
		"data-editing", "data-open",
	]

	/// the retired core-row tokens a shipped driver still spells: the frozen
	/// anchor fallback reads and writes `data-open` for a non-popover anchored
	/// layer (WA-16 retired the forms shard's drawer flip, the last core reader).
	static let fallbackDrivenTokens: Set<String> = ["data-open"]

	// MARK: - conformer scan

	/// one `AttributeRepresentable` conformer as the leaf sources spell it.
	struct SourceConformer: Hashable {
		let type: String
		let name: String
		let feature: String
	}

	/// every `public struct`/`public enum` conforming to `AttributeRepresentable`
	/// in `Sources/WebUIWire/*.swift`, read as its declaration spells it:
	/// the type name, `static let name = "data-…"` and
	/// `static let clientFeature: ClientFeatures = .<bit>`.
	static func sourceConformers() throws -> [SourceConformer] {
		let directory = packageRoot.appendingPathComponent("Sources/WebUIWire")
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasSuffix(".swift") }
			.sorted()
		var conformers: [SourceConformer] = []
		for file in names {
			let source = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
			let lines = source.components(separatedBy: "\n")
			var index = 0
			while index < lines.count {
				let line = lines[index]
				let typeName: String?
				if line.hasPrefix("public struct "), line.contains("AttributeRepresentable") {
					typeName = String(line.dropFirst("public struct ".count).prefix { $0 != ":" && $0 != " " && $0 != "{" })
				} else if line.hasPrefix("public enum "), line.contains("AttributeRepresentable") {
					typeName = String(line.dropFirst("public enum ".count).prefix { $0 != ":" && $0 != " " && $0 != "{" })
				} else {
					typeName = nil
				}
				guard let typeName else {
					index += 1
					continue
				}
				var name = ""
				var feature = ""
				var cursor = index + 1
				while cursor < lines.count {
					let body = lines[cursor]
					if body.hasPrefix("public struct ") || body.hasPrefix("public enum ")
						|| body.hasPrefix("extension ") || body.hasPrefix("public extension ")
						|| body.hasPrefix("private extension ") {
						break
					}
					if name.isEmpty, let match = body.firstMatch(of: /static let name\s*=\s*"([^"]+)"/) {
						name = String(match.output.1)
					}
					if feature.isEmpty, let match = body.firstMatch(of: /static let clientFeature:\s*ClientFeatures\s*=\s*\.([A-Za-z0-9_]+)/) {
						feature = String(match.output.1)
					}
					cursor += 1
				}
				conformers.append(SourceConformer(type: typeName, name: name, feature: feature))
				index = cursor
			}
		}
		return conformers
	}

	// MARK: - compiled conformer probes

	/// one compiled conformer: the runtime `name`/`clientFeature` the type
	/// answers, against the name/bit the census table expects.
	struct ConformerProbe {
		let type: String
		let runtimeName: String
		let runtimeFeature: ClientFeatures
		let expectedName: String
		let expectedFeature: ClientFeatures
	}

	static func probe<T: AttributeRepresentable>(
		_ type: T.Type,
		_ expectedName: String,
		_ expectedFeature: ClientFeatures
	) -> ConformerProbe {
		ConformerProbe(
			type: String(describing: T.self),
			runtimeName: T.name,
			runtimeFeature: T.clientFeature,
			expectedName: expectedName,
			expectedFeature: expectedFeature
		)
	}

	/// the 47 conformers: the 46 C2 §2.4 rows plus `DropPassthroughAttribute`
	/// (C1 §8 item 4). every value is read off the compiled type by `probe`.
	static let conformers: [ConformerProbe] = [
		probe(ScrollFollowAttribute.self, "data-follow", .core),
		probe(ScrollKeyAttribute.self, "data-scroll-key", .core),
		probe(ScrollToAttribute.self, "data-scroll-to", .core),
		probe(DraftIdentityAttribute.self, "data-draft-id", .core),
		probe(DraftSeedAttribute.self, "data-draft-value", .core),
		probe(FocusReturnAttribute.self, "data-focus-return", .core),
		probe(FocusIntoAttribute.self, "data-focus-into", .a11yExt),
		probe(FocusOnAppearAttribute.self, "data-focus-on-appear", .core),
		probe(DismissStackAttribute.self, "data-dismiss", .core),
		probe(DrawerToggleAttribute.self, "data-drawer-toggle", .forms),
		probe(ReorderAttribute.self, "data-reorder", .core),
		probe(ClipboardAttribute.self, "data-copy", .dnd),
		probe(ClipboardRichAttribute.self, "data-copy-rich", .dnd),
		probe(TableEnhanceAttribute.self, "data-table-enhance", .table),
		probe(SkipTargetAttribute.self, "data-skip-to", .a11yExt),
		probe(TickingLabelAttribute.self, "data-reltime", .a11yExt),
		probe(ElapsedClockAttribute.self, "data-started", .a11yExt),
		probe(DisclosureAttribute.self, "data-preserve-open", .core),
		probe(InlineEditAttribute.self, "data-inline-edit", .forms),
		probe(RovingAttribute.self, "data-roving", .a11yExt),
		probe(ScrollspyAttribute.self, "data-scrollspy", .a11yExt),
		probe(ThemeChoiceAttribute.self, "data-theme-choice", .core),
		probe(AutogrowAttribute.self, "data-autogrow", .forms),
		probe(SubmitOnEnterAttribute.self, "data-submit-on-enter", .core),
		probe(ClearOnSubmitAttribute.self, "data-clear-on-submit", .forms),
		probe(NoRestoreAttribute.self, "data-no-restore", .core),
		probe(NumberClampAttribute.self, "data-clamp", .selection),
		probe(FilterListAttribute.self, "data-filter-list", .filter),
		probe(FilterInsertAttribute.self, "data-filter-insert", .filter),
		probe(FilterTemplateAttribute.self, "data-filter-template", .filter),
		probe(FilterClearAttribute.self, "data-filter-clear", .filter),
		probe(UploadDestination.self, "data-upload-into", .upload),
		probe(UploadNameTemplate.self, "data-upload-name-template", .upload),
		probe(ReadingKeysAttribute.self, "data-reading-keys", .core),
		probe(SelectionQuoteAttribute.self, "data-selection-quote", .selection),
		probe(BindTextAttribute.self, "data-bind-text", .core),
		probe(BindAttrAttribute.self, "data-bind-attr", .core),
		probe(BindStyleAttribute.self, "data-bind-style", .core),
		probe(BindClassAttribute.self, "data-bind-class", .core),
		probe(DragSourceAttribute.self, "data-drag-source", .core),
		probe(DropTargetAttribute.self, "data-drop-target", .core),
		probe(DropOrderInputAttribute.self, "data-drop-input", .core),
		probe(AnchorPlacementAttribute.self, "data-anchor", .anchor),
		probe(OverlayTriggerAttribute.self, "data-overlay-trigger", .anchor),
		probe(OverlayHoverAttribute.self, "data-overlay-hover", .anchor),
		probe(OverlayContextAttribute.self, "data-overlay-context", .anchor),
		probe(DropPassthroughAttribute.self, "data-drop-passthrough", .core),
	]

	/// the canonical feature name of a single-bit feature set.
	static func featureName(of feature: ClientFeatures) -> String? {
		ClientFeatures.orderedNames.first { ClientFeatures.named($0) == feature }
	}

	// MARK: - 1. scope parity

	@Test("every scope token sits in one scope row and every module binder sits in one scope")
	func scopeFileParity() throws {
		let entries = try Self.entries()
		let scopeOf = Self.scopeMap(entries)

		// the twelve bits, in the frozen C2 bit order.
		#expect(entries.count == 12)
		#expect(entries.map(\.name) == [
			"core", "islands", "extensions", "upload", "anchor", "dnd",
			"split", "filter", "selection", "table", "forms", "a11yExt",
		])
		#expect(ClientFeatures.orderedNames == entries.map(\.name))
		for (index, entry) in entries.enumerated() {
			#expect(ClientFeatures.named(entry.name)?.rawValue == UInt16(1) << UInt16(index),
				"the bit for .\(entry.name) is not 1 << \(index)")
		}

		// no token is owned by two scope rows.
		let allTokens = entries.flatMap(\.tokens)
		#expect(allTokens.count == Set(allTokens).count, "a scope token is declared twice")
		#expect(scopeOf.count == allTokens.count)

		let modules = try Self.featureModules()
		#expect(modules.count == 7)
		#expect(Set(modules.map(\.scopeName)) == Set(entries.map(\.name)).subtracting(["core", "anchor", "filter", "table", "forms"]),
			"the feature modules must answer exactly the seven live non-core scopes (the anchor, filter, table and forms shards are deleted)")

		for module in modules {
			#expect(!module.attrs.isEmpty, "\(module.name) declares no // attrs: tokens")
			let attrs = Set(module.attrs)
			let binders = Set(module.binders)
			#expect(binders.isSubset(of: attrs), "\(module.name) registers binders its // attrs: line omits: \(binders.subtracting(attrs).sorted())")
			for token in attrs {
				#expect(scopeOf[token] != nil, "\(module.name) declares \(token) in // attrs:, which no scope row owns")
				// a module's own attribute tokens classify into its own scope;
				// shared runtime/state tokens classify into core.
				let scope = scopeOf[token]
				#expect(scope == module.scopeName || scope == "core",
					"\(module.name) declares \(token), classified into \(scope ?? "nothing")")
			}
			for binder in binders {
				#expect(scopeOf[binder] == module.scopeName,
					"\(module.name) binds \(binder), classified into \(scopeOf[binder] ?? "nothing"), not .\(module.scopeName)")
			}
		}

		// the kernel is one source file (WA-20) and carries no `// attrs:` line
		// (only the feature modules do); every core binder is a core scope row.
		let cores = try Self.coreSources()
		#expect(cores.count == 1, "the kernel is one source file: \(cores.map(\.file))")
		let coreSource = cores.map(\.source).joined(separator: "\n")
		for core in cores {
			#expect(!core.source.contains("// attrs:"), "\(core.file) declares an // attrs: line — core is not a module")
		}
		let coreBinders = Set(Self.binders(in: coreSource))
		#expect(coreBinders.count == 16)
		for binder in coreBinders {
			#expect(scopeOf[binder] == "core", "core binds \(binder), classified into \(scopeOf[binder] ?? "nothing")")
		}

		// every scope token is claimed by the modular tree — a feature module's
		// attrs or binder, a core binder or read, or a typed conformer — except
		// the retired rows whose only carrier (the flat engine) was deleted by
		// W3-C2-SERVE.
		var claimed = Set<String>()
		for module in modules {
			claimed.formUnion(module.attrs)
			claimed.formUnion(module.binders)
		}
		claimed.formUnion(coreBinders)
		claimed.formUnion(Self.dataTokens(in: coreSource).intersection(scopeOf.keys))
		claimed.formUnion(try Self.sourceConformers().map(\.name))
		let unclaimed = Set(scopeOf.keys).subtracting(claimed)
		#expect(unclaimed == Self.legacyOnlyTokens, """
			scope tokens no module claims drifted from the legacy-only set — \
			missing: \(Self.legacyOnlyTokens.subtracting(unclaimed).sorted().joined(separator: ", ")); \
			extra: \(unclaimed.subtracting(Self.legacyOnlyTokens).sorted().joined(separator: ", "))
			""")
		// the legacy flat engine that carried those 18 tokens was deleted by
		// W3-C2-SERVE (WA-05): the tokens are retired with it, so no active
		// source may spell one again without a scope claim. read every active
		// client js (the top-level assets + the modular tree) and require zero.
		var activeJS = ""
		let assetsDir = Self.packageRoot.appendingPathComponent("designer/assets")
		if let enumerator = FileManager.default.enumerator(at: assetsDir, includingPropertiesForKeys: nil) {
			for case let url as URL in enumerator where url.pathExtension == "js" {
				activeJS += "\n" + ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
			}
		}
		let activeTokens = Self.dataTokens(in: activeJS)
		for token in unclaimed {
			if Self.fallbackDrivenTokens.contains(token) {
				let fallback = (try? Self.read("designer/assets/webui-anchor-fallback.js")) ?? ""
				#expect(fallback.contains(token), "\(token) is retired from core JS but the frozen anchor fallback must still carry it")
				continue
			}
			#expect(!activeTokens.contains(token), "\(token) was retired with the flat engine (W3-C2-SERVE) and must not re-enter active JS")
		}

		// the core engine reads three shard-owned tokens: the a11yExt-owned
		// `data-focus-into` (the focus-on-appear precedence — it wins when both
		// sit on the same element) and the two anchor-row hooks the native
		// anchor bridge reads (`data-anchor`, `data-anchor-to` — WA-12 retired
		// the anchor shard and moved the placement vocabulary to the kernel
		// bridge + the frozen fallback). WA-11 removed the forms-owned
		// `data-drawer-toggle` read (the outside-click drawer guard retired with
		// the dismiss stack).
		let coreRead = Self.dataTokens(in: coreSource).intersection(scopeOf.keys)
		let coreReadMisclassified = coreRead.filter { scopeOf[$0] != "core" }
		#expect(coreReadMisclassified == ["data-anchor", "data-anchor-to", "data-focus-into"],
			"scope tokens the core source reads but the scope file does not classify core: \(coreReadMisclassified.sorted())")
	}

	// MARK: - 2. conformer names and JS-read tokens resolve

	@Test("every conformer name and every JS-read token resolves to a scope row; unknown lookups harvest core only")
	func conformersAndModuleTokensResolveToScopeRows() throws {
		let entries = try Self.entries()
		let scopeOf = Self.scopeMap(entries)

		// the generated attribute table is the scope file, row for row.
		#expect(ClientFeatureTable.byAttribute.count == scopeOf.count)
		#expect(Set(ClientFeatureTable.byAttribute.keys) == Set(scopeOf.keys))

		let conformers = try Self.sourceConformers()
		#expect(conformers.count == 47, "expected 47 AttributeRepresentable conformers, scanned \(conformers.count)")
		#expect(Set(conformers.map(\.name)).count == 47, "two conformers claim one attribute name")
		for conformer in conformers {
			#expect(scopeOf[conformer.name] != nil, "\(conformer.type).name = \(conformer.name) has no scope row")
			#expect(ClientFeatureTable.byAttribute[conformer.name] != nil,
				"ClientFeatureTable.byAttribute has no row for \(conformer.type).name = \(conformer.name)")
		}

		// every data-token a JS module reads or registers resolves to a scope
		// row, except one carve-out: `data-bind-` is the prefix
		// `'data-bind-' + kind` builds the four scope rows from. `data-popover`
		// (the native popover boot-sync marker the WA-11 kernel driver reads)
		// is a core scope row now, so the components that emit it stay in the
		// wire vocabulary.
		var jsTokens = Set<String>()
		for module in try Self.featureModules() {
			jsTokens.formUnion(module.attrs)
			jsTokens.formUnion(module.binders)
			jsTokens.formUnion(Self.dataTokens(in: try Self.read("designer/assets/engine/features/\(module.name).js")))
		}
		for core in try Self.coreSources() {
			jsTokens.formUnion(Self.dataTokens(in: core.source))
		}
		let unresolved = jsTokens.subtracting(scopeOf.keys)
		#expect(unresolved == ["data-bind-"],
			"JS tokens with no scope row: \(unresolved.sorted())")
		let prefixes = unresolved.filter { $0.hasSuffix("-") }
		#expect(prefixes == ["data-bind-"])
		for prefix in prefixes {
			let expanded = scopeOf.keys.filter { $0.hasPrefix(prefix) }
			#expect(!expanded.isEmpty, "prefix \(prefix) names no scope row")
		}
		let payloadKeys = unresolved.subtracting(prefixes)
		#expect(payloadKeys.isEmpty,
			"every JS-read payload token resolves to a scope row: \(payloadKeys.sorted())")
		#expect(scopeOf["data-popover"] == "core", "the native popover boot-sync marker is not a core scope token")

		// unknown lookups answer `.core` and never pull bytes.
		let unknown = "data-census-unknown"
		#expect(ClientFeatureTable.byAttribute[unknown] == nil)
		#expect(ClientFeatureTable.feature(forAttributeName: unknown) == .core)
		let markup = "<div \(unknown)=\"1\"></div>"
		#expect(ClientAssets.features(declaring: markup).isEmpty,
			"an unknown token selected a feature bit")
		let resolved = ClientAssets.resolved(manifest: nil, declared: nil, bodyMarkup: markup)
		#expect(resolved == .core)
		let shard = ClientAssets.shard(for: resolved)
		#expect(shard.js.isEmpty)
		#expect(ClientAssets.scriptTag(for: resolved) == "")
	}

	// MARK: - 3. conformer clientFeature equals the generated table

	@Test("every conformer's clientFeature equals ClientFeatureTable.byAttribute[name]")
	func conformerFeatureMatchesTable() throws {
		#expect(Self.conformers.count == 47, "the census hand list must hold all 47 conformers")
		for item in Self.conformers {
			#expect(item.runtimeName == item.expectedName,
				"\(item.type).name is \(item.runtimeName), expected \(item.expectedName)")
			#expect(item.runtimeFeature == item.expectedFeature,
				"\(item.type).clientFeature drifted from .\(Self.featureName(of: item.expectedFeature) ?? "?")")
			#expect(ClientFeatureTable.byAttribute[item.runtimeName] == item.runtimeFeature, """
				\(item.type): ClientFeatureTable.byAttribute[\(item.runtimeName)] does not equal \
				\(item.type).clientFeature
				""")
			#expect(Self.featureName(of: item.runtimeFeature) != nil,
				"\(item.type).clientFeature is not a single declared bit")
		}

		// the hand list agrees with what the leaf sources declare, one row per conformer.
		let sourceTriples = Set(try Self.sourceConformers().map { "\($0.type)|\($0.name)|\($0.feature)" })
		let runtimeTriples = Set(Self.conformers.map { item in
			"\(item.type)|\(item.runtimeName)|\(Self.featureName(of: item.runtimeFeature) ?? "?")"
		})
		#expect(runtimeTriples == sourceTriples, """
			the compiled conformers drifted from Sources/WebUIWire — \
			only in source: \(sourceTriples.subtracting(runtimeTriples).sorted().joined(separator: ", ")); \
			only in runtime: \(runtimeTriples.subtracting(sourceTriples).sorted().joined(separator: ", "))
			""")
	}

	// MARK: - 4. the scope file is the canonical render

	@Test("client-features.txt equals ScopeFile.render of its parsed entries modulo retired-row annotations")
	func scopeFileIsCanonicalRender() throws {
		let url = Self.clientFeaturesURL
		let fileText = try String(contentsOf: url, encoding: .utf8)
		let entries = try ScopeFile.parse(fileText, label: "client-features")
		#expect(entries == (try Self.entries()))
		#expect(entries == (try ScopeFile.load(from: url.path, label: "client-features")))

		// the parser ignores comments: the annotations add no scope and no token.
		let header = Self.scopeFileHeader(of: fileText)
		let rendered = ScopeFile.render(entries, header: header)
		#expect(try ScopeFile.parse(rendered, label: "client-features") == entries)

		// the committed file is the canonical render plus whole-line comments
		// annotating the retired rows: every non-comment line matches exactly.
		let codeLines: (String) -> [String] = { text in
			text.components(separatedBy: "\n").filter { line in
				let trimmed = line.trimmingCharacters(in: .whitespaces)
				return !trimmed.isEmpty && !trimmed.hasPrefix("#")
			}
		}
		#expect(codeLines(fileText) == codeLines(rendered), """
			designer/assets/client-features.txt drifted from ScopeFile.render output — \
			the rows (and their wrapping) must be the render; only `#` comment lines may differ
			""")

		// every deleted-shard row carries `# retired:`, every deferred row `# deferred:`
		// (its shard still ships until WA-17/18), and no active row is annotated.
		for name in Self.deletedShards {
			#expect(fileText.contains("# retired: \(name)"), "missing retired annotation for \(name)")
		}
		for name in Self.deferredShards {
			#expect(fileText.contains("# deferred: \(name)"), "missing deferred annotation for \(name)")
			#expect(!fileText.contains("# retired: \(name)"), "\(name) still ships its shard and must not be marked retired")
		}
		for name in ["core"] + Self.activeCapabilities {
			#expect(!fileText.contains("# retired: \(name)"), "\(name) is active and must not be marked retired")
			#expect(!fileText.contains("# deferred: \(name)"), "\(name) is active and must not be marked deferred")
		}
	}

	/// the scope file's leading comment block plus the blank separator line that
	/// follows it: the exact header `ScopeFile.render` reproduces.
	static func scopeFileHeader(of text: String) -> String {
		let lines = text.components(separatedBy: "\n")
		var block: [String] = []
		var index = 0
		while index < lines.count, lines[index].hasPrefix("#") {
			block.append(lines[index])
			index += 1
		}
		if index < lines.count, lines[index].isEmpty { block.append("") }
		return block.joined(separator: "\n")
	}

	// MARK: - 5. shard composition

	@Test("every one-feature shard and the union carry exactly the present fragments and installer lines")
	func shardCompositionForEverySingleFeatureAndUnion() throws {
		let fragments = WebUIClientModules.fragments
		#expect(fragments.count == 11, "one fragment row per non-core feature bit")
		#expect(
			Set(fragments.keys) == Set(ClientFeatures.orderedNames.filter { $0 != "core" }.map(Self.fragmentKey)),
			"every non-core bit keeps a fragment row (the empty literal when retired)"
		)

		func installer(keys: [String]) -> String {
			let lines = keys.map {
				"if(window.WebUIEngineExtModules[\"\($0)\"]){stops.push(window.WebUIEngineExtModules[\"\($0)\"](host));}"
			}
			return "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
				+ lines.joined(separator: "\n")
				+ "\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		}

		let nonCore = ClientFeatures.orderedNames.filter { $0 != "core" }
		let installerPattern = /window\.WebUIEngineExtModules\["([a-z0-9-]+)"\]\(host\)/

		for name in ClientFeatures.orderedNames {
			let feature = try #require(ClientFeatures.named(name))
			let shard = ClientAssets.shard(for: feature)
			let keys = name == "core" ? [] : Self.presentFragmentKeys(for: feature, fragments: fragments)
			let expectedJS: String
			if keys.isEmpty {
				expectedJS = ""
			} else {
				expectedJS = (keys.map { fragments[$0] ?? "" } + [installer(keys: keys)])
					.joined(separator: "\n")
			}
			#expect(shard.features == feature.union(.core))
			#expect(shard.js == expectedJS, "the shard for .\(name) is not exactly its present fragments plus installer")
			let listed = shard.js.matches(of: installerPattern).map { String($0.output.1) }
			#expect(listed == keys, "the installer for .\(name) lists \(listed), expected \(keys)")
			// the byte math: present fragments + one newline join each + installer.
			let fragmentBytes = keys.reduce(0) { $0 + (fragments[$1] ?? "").utf8.count }
			let expectedBytes = keys.isEmpty ? 0 : fragmentBytes + keys.count + installer(keys: keys).utf8.count
			#expect(shard.js.utf8.count == expectedBytes,
				"the shard for .\(name) is not fragment bytes + newline joins + installer")
			for other in nonCore where other != name {
				let otherKey = Self.fragmentKey(other)
				if let otherFragment = fragments[otherKey], !otherFragment.isEmpty {
					#expect(!shard.js.contains(otherFragment), "the shard for .\(name) carries the \(other) fragment")
				}
				#expect(!shard.js.contains("window.WebUIEngineExtModules[\"\(otherKey)\"]"),
					"the shard for .\(name) references the \(other) module")
			}
			#expect(shard.tag == String(SHA256.hex(Array(shard.js.utf8)).prefix(8)))
		}

		// the union carries every present module fragment in bit order and lists them all.
		let union = ClientFeatures.all
		let unionShard = ClientAssets.shard(for: union)
		let unionKeys = Self.presentFragmentKeys(for: union, fragments: fragments)
		let unionExpected = (unionKeys.map { fragments[$0] ?? "" } + [installer(keys: unionKeys)])
			.joined(separator: "\n")
		#expect(unionShard.features == union)
		#expect(unionShard.tag == String(SHA256.hex(Array(unionShard.js.utf8)).prefix(8)))
		#expect(unionShard.js == unionExpected, "the union shard is not every present fragment plus the union installer")
		#expect(unionShard.js.matches(of: installerPattern).map { String($0.output.1) } == unionKeys)
		// the union lists present modules in bit order.
		#expect(
			unionKeys == nonCore.filter { unionKeys.contains(Self.fragmentKey($0)) }.map(Self.fragmentKey),
			"the union installer is not in bit order"
		)
		// every active capability module is in the union's installer and bytes.
		for active in Self.activeCapabilities {
			#expect(unionKeys.contains(active), "the union dropped active module \(active)")
			let fragment = try #require(fragments[active])
			#expect(!fragment.isEmpty, "active capability module \(active) ships no bytes")
			#expect(unionShard.js.contains(fragment))
		}
	}

	// MARK: - 6. UploadDestination records .upload

	@Test("rendering UploadDestination records .upload plus .core and links its shard before the engine")
	func uploadDestinationRecordsUploadAndRendersShardBeforeEngine() throws {
		let zone = UploadZone(destination: .attachments, route: "/upload") { Text("drop") }
		var manifest: DocumentManifest? = DocumentManifest()
		var buffer = HTMLBuffer()
		zone.viewNode.render(into: &buffer, harvesting: &manifest)
		let harvested = try #require(manifest)
		#expect(harvested.features == .upload,
			"UploadDestination must record exactly .upload, harvested \(harvested.features)")
		#expect(harvested.features.contains(.upload))
		#expect(harvested.features.contains(.core) == false)
		let bodyMarkup = buffer.finish()
		#expect(bodyMarkup.contains("data-upload-into=\"attachments\""))
		let resolved = ClientAssets.resolved(manifest: harvested, declared: nil, bodyMarkup: bodyMarkup)
		#expect(resolved == [.core, .upload])
		#expect(resolved.contains(.core))
		#expect(resolved.contains(.upload))

		// the folder destination records .upload too.
		let folder = UploadDestination.folder(path: "docs/x")
		#expect(folder.value == "docs/x")
		#expect(UploadDestination.clientFeature == .upload)

		// the rendered document links the upload shard before the config meta and
		// the engine script.
		let html = HTMLDocument(title: "t", body: {
			UploadZone(destination: .attachments, route: "/upload") { Text("drop") }
		}).markup.html
		let tag = ClientAssets.shard(for: .upload).tag
		let shardLine = "<script src=\"/__assets/client.\(tag).js\" data-webui-client></script>"
		#expect(shardLine == ClientAssets.scriptTag(for: .upload))
		let shardRange = try #require(html.range(of: shardLine), "the upload shard tag is missing from the rendered page")
		let metaRange = try #require(html.range(of: "<meta name=\"webui-config\""))
		let engineRange = try #require(html.range(of: "<script src=\"/ui/webui-engine.js\"></script>"))
		#expect(shardRange.lowerBound < metaRange.lowerBound)
		#expect(metaRange.lowerBound < engineRange.lowerBound)

		// a .core-only document emits no client shard tag at all.
		let coreOnly = HTMLDocument(title: "t", body: { Raw(.trusted("<p>x</p>")) }).markup.html
		#expect(!coreOnly.contains("data-webui-client"))
		#expect(!coreOnly.contains("/__assets/client."))
		#expect(coreOnly.contains("<script src=\"/ui/webui-engine.js\"></script>"))
	}

	// MARK: - 7. a Raw body resolves its own feature bits

	@Test("a Raw body with data-anchor resolves .anchor even when the document declares .upload")
	func rawBodyAnchorResolvesAnchorOverDeclaredUpload() throws {
		let bodyMarkup = "<div data-anchor=\"#target\">anchor</div>"
		let unionFeatures: ClientFeatures = [.core, .upload, .anchor]
		#expect(ClientAssets.resolved(manifest: nil, declared: .upload, bodyMarkup: bodyMarkup) == unionFeatures)

		// the retired anchor bit is still a bit in the wire: the attribute row
		// survives, so the body resolves .anchor whether or not its module ships.
		#expect(ClientFeatureTable.byAttribute["data-anchor"] == .anchor)

		let fragments = WebUIClientModules.fragments
		let keys = Self.presentFragmentKeys(for: unionFeatures, fragments: fragments)
		let unionShard = ClientAssets.shard(for: unionFeatures)
		let declaredShard = ClientAssets.shard(for: .upload)
		let anchorShard = ClientAssets.shard(for: .anchor)
		#expect(unionShard.features == unionFeatures)
		#expect(unionShard.tag == String(SHA256.hex(Array(unionShard.js.utf8)).prefix(8)))

		// the anchor shard is deleted (WA-12): the retired row is zero bytes, so
		// the union resolves the anchor bit but ships exactly the upload shard's
		// bytes (the frozen webui-anchor-fallback.js is the asset that replaced it).
		#expect(keys == ["upload"])
		#expect((fragments["anchor"] ?? "missing") == "")
		#expect(anchorShard.js.isEmpty)
		#expect(unionShard.tag == declaredShard.tag)
		#expect(unionShard.js == declaredShard.js)

		// a document declaring .upload whose Raw body names data-anchor links the union shard.
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted(bodyMarkup)) },
			clientFeatures: .upload
		).markup.html
		let unionLine = "<script src=\"/__assets/client.\(unionShard.tag).js\" data-webui-client></script>"
		#expect(unionLine == ClientAssets.scriptTag(for: unionFeatures))
		let shardRange = try #require(html.range(of: unionLine), "the declared .upload + body .anchor union shard tag is missing")
		let engineRange = try #require(html.range(of: "<script src=\"/ui/webui-engine.js\"></script>"))
		#expect(shardRange.lowerBound < engineRange.lowerBound)
	}

	@Test("a Raw body with data-ext-id unions extensions and upload, ordering fragments by bit")
	func rawBodyExtensionsUnionsWithUploadInBitOrder() throws {
		let bodyMarkup = "<div data-ext-id=\"demo\">x</div>"
		let unionFeatures: ClientFeatures = [.core, .extensions, .upload]
		#expect(ClientAssets.resolved(manifest: nil, declared: .upload, bodyMarkup: bodyMarkup) == unionFeatures)

		let fragments = WebUIClientModules.fragments
		let extensions = try #require(fragments["extensions"])
		let upload = try #require(fragments["upload"])
		#expect(!extensions.isEmpty && !upload.isEmpty)

		let shard = ClientAssets.shard(for: unionFeatures)
		let keys = Self.presentFragmentKeys(for: unionFeatures, fragments: fragments)
		#expect(keys == ["extensions", "upload"])
		let installerPattern = /window\.WebUIEngineExtModules\["([a-z0-9-]+)"\]\(host\)/
		#expect(shard.js.matches(of: installerPattern).map { String($0.output.1) } == ["extensions", "upload"])
		let extensionsRange = try #require(shard.js.range(of: extensions))
		let uploadRange = try #require(shard.js.range(of: upload))
		#expect(extensionsRange.lowerBound < uploadRange.lowerBound)
	}

	// MARK: - per-row token membership pin (WA-HR3 L5)

	/// the full `ClientFeatureTable.byAttribute` map, token → the feature bit that owns
	/// it, as `designer/assets/client-features.txt` declares it. the count and the
	/// per-row membership are pinned here: moving one token between rows (e.g.
	/// `data-table-filter` from `table:` to `core:`) changes the bit a page selects and
	/// fails this census, not only a brand-new token (WA-HR3 L5).
	static let byAttributeCensus: [String: ClientFeatures] = [
		"data-action": .core,
		"data-active": .core,
		"data-anchor": .anchor,
		"data-anchor-to": .anchor,
		"data-autogrow": .forms,
		"data-bind-attr": .core,
		"data-bind-class": .core,
		"data-bind-style": .core,
		"data-bind-text": .core,
		"data-clamp": .selection,
		"data-clear-on-submit": .forms,
		"data-component-id": .core,
		"data-copy": .dnd,
		"data-copy-rich": .dnd,
		"data-dialog": .core,
		"data-dialog-close": .core,
		"data-dismiss": .core,
		"data-draft-id": .core,
		"data-draft-value": .core,
		"data-drag-source": .core,
		"data-dragging": .core,
		"data-drawer-toggle": .forms,
		"data-drop-active": .core,
		"data-drop-input": .core,
		"data-drop-passthrough": .core,
		"data-drop-target": .core,
		"data-editing": .core,
		"data-elapsed": .core,
		"data-event": .core,
		"data-events": .core,
		"data-ext-capabilities": .extensions,
		"data-ext-denied": .core,
		"data-ext-id": .extensions,
		"data-ext-refused": .core,
		"data-ext-state": .core,
		"data-filter-clear": .filter,
		"data-filter-insert": .filter,
		"data-filter-list": .filter,
		"data-filter-panel": .filter,
		"data-filter-template": .filter,
		"data-focus-into": .a11yExt,
		"data-focus-on-appear": .core,
		"data-focus-return": .core,
		"data-follow": .core,
		"data-follow-state": .core,
		"data-highlight": .core,
		"data-inline-edit": .forms,
		"data-island-action": .islands,
		"data-island-input": .islands,
		"data-key-activate": .core,
		"data-no-restore": .core,
		"data-no-upload-pick": .upload,
		"data-open": .core,
		"data-open-into": .upload,
		"data-open-state": .core,
		"data-optimistic": .core,
		"data-overlay-context": .anchor,
		"data-overlay-hover": .anchor,
		"data-overlay-open-class": .anchor,
		"data-overlay-trigger": .anchor,
		"data-perf-tier": .core,
		"data-popover": .core,
		"data-preserve-open": .core,
		"data-prevent-enter": .core,
		"data-reading-keys": .core,
		"data-reltime": .a11yExt,
		"data-reorder": .core,
		"data-roving": .a11yExt,
		"data-save-from": .upload,
		"data-save-name": .upload,
		"data-save-state": .core,
		"data-scheme": .core,
		"data-scheme-choice": .core,
		"data-scroll-flash": .core,
		"data-scroll-key": .core,
		"data-scroll-to": .core,
		"data-scrollspy": .a11yExt,
		"data-selection-quote": .selection,
		"data-skip-to": .a11yExt,
		"data-split-collapse": .split,
		"data-split-collapsed": .core,
		"data-split-default": .split,
		"data-split-dragging": .core,
		"data-split-grip": .split,
		"data-split-max": .split,
		"data-split-min": .split,
		"data-split-orientation": .split,
		"data-split-pane": .split,
		"data-split-ratio": .core,
		"data-split-storage": .split,
		"data-started": .a11yExt,
		"data-submenu-for": .anchor,
		"data-submit-on-enter": .core,
		"data-table-enhance": .table,
		"data-table-filter": .table,
		"data-theme": .core,
		"data-theme-choice": .core,
		"data-theme-mode": .core,
		"data-toast-expire": .core,
		"data-tone": .core,
		"data-upload-active": .core,
		"data-upload-chunk": .upload,
		"data-upload-headers": .upload,
		"data-upload-into": .upload,
		"data-upload-name-template": .upload,
		"data-upload-to": .upload,
		"data-virtual-count": .a11yExt,
		"data-virtual-format": .a11yExt,
		"data-virtual-index": .core,
		"data-virtual-item-height": .a11yExt,
		"data-virtual-label": .a11yExt,
		"data-virtual-list": .a11yExt,
		"data-virtual-overscan": .a11yExt,
		"data-virtual-page-height": .a11yExt,
		"data-virtual-row": .core,
		"data-virtual-sizer": .a11yExt,
		"data-virtual-window": .a11yExt,
		"data-webui-anchor-mode": .core,
		"data-webui-args": .core,
		"data-webui-extension": .extensions,
		"data-webui-extension-output": .extensions,
		"data-webui-extension-status": .extensions,
		"data-webui-gfx": .core,
		"data-webui-island": .core,
		"data-webui-island-memory": .core,
		"data-webui-island-resize": .islands,
		"data-webui-island-state": .core,
		"data-webui-key": .core,
		"data-webui-layer": .core,
		"data-webui-open": .upload,
		"data-webui-pump-drained": .core,
		"data-webui-save": .upload,
		"data-webui-state": .core,
		"data-webui-status": .core,
		"data-webui-toast": .core,
		"data-webui-transition": .core,
		"data-webui-upload-id": .core,
		"data-webui-upload-paused": .core,
		"data-webui-upload-sha256": .core,
		"data-webui-upload-state": .core,
		"data-webui-upload-tray": .core,
	]

	@Test("the generated byAttribute table equals the pinned token → feature census (membership, not just count)")
	func byAttributeTableMatchesThePinnedCensus() throws {
		let table = ClientFeatureTable.byAttribute
		#expect(table.count == 141, "unique token count: \(table.count)")
		#expect(Self.byAttributeCensus.count == 141, "pinned census count: \(Self.byAttributeCensus.count)")
		for (token, feature) in Self.byAttributeCensus {
			#expect(table[token] == feature,
				"token \(token) selects \(table[token].flatMap(Self.featureName(of:)) ?? "nil"), pinned \(Self.featureName(of: feature) ?? "?")")
		}
		for token in table.keys.sorted() where Self.byAttributeCensus[token] == nil {
			Issue.record("token \(token) is in byAttribute with no pinned census row")
		}
		// per-row membership: the census's own rows equal the scope file, row for row.
		let entries = try Self.entries()
		for entry in entries {
			for token in entry.tokens {
				#expect(Self.byAttributeCensus[token] == ClientFeatures.named(entry.name),
					"scope row \(entry.name) owns \(token) but the pinned census disagrees")
			}
		}
	}

	// MARK: - 8. retired features keep their bits and rows

	@Test("retired features keep their bits and attribute rows; the three capability modules stay active")
	func retiredFeaturesKeepBitsAndRows() throws {
		let entries = try Self.entries()
		#expect(entries.map(\.name) == ["core"] + Self.activeCapabilities + Self.retiredFeatures)
		for (index, entry) in entries.enumerated() {
			#expect(ClientFeatures.named(entry.name)?.rawValue == UInt16(1) << UInt16(index),
				"the bit for .\(entry.name) is not 1 << \(index)")
			#expect(!entry.tokens.isEmpty, "scope '\(entry.name)' declares no tokens")
		}

		// a retired token still resolves to its bit, so a page's attribute set
		// selects the (zero-byte) feature instead of falling through to core.
		let retiredTokens: [String: ClientFeatures] = [
			"data-anchor": .anchor,
			"data-copy": .dnd,
			"data-split-pane": .split,
			"data-filter-list": .filter,
			"data-selection-quote": .selection,
			"data-table-enhance": .table,
			"data-autogrow": .forms,
			"data-roving": .a11yExt,
		]
		for (token, feature) in retiredTokens {
			#expect(ClientFeatureTable.byAttribute[token] == feature,
				"retired token \(token) no longer selects .\(Self.featureName(of: feature) ?? "?")")
			#expect(ClientAssets.features(declaring: "<div \(token)=\"1\">").contains(feature))
		}
		let retiredOnly = ClientAssets.resolved(manifest: nil, declared: [.anchor], bodyMarkup: "")
		#expect(retiredOnly == [.core, .anchor])

		// every non-core feature keeps a fragment row; each active capability
		// module ships non-empty bytes, a deleted-shard row is the empty literal (a
		// re-shipped retired module is refused, WA-HR3 L3), and a deferred row (its
		// shard still ships, WA-17/18 pending) keeps the live module envelope.
		let fragments = WebUIClientModules.fragments
		#expect(fragments.count == 11)
		#expect(Set(fragments.keys) == Set(entries.map(\.name).filter { $0 != "core" }.map(Self.fragmentKey)))
		for name in Self.activeCapabilities {
			#expect(!(fragments[name] ?? "").isEmpty, "active capability module \(name) ships no bytes")
		}
		for name in Self.deletedShards {
			let key = Self.fragmentKey(name)
			let fragment = try #require(fragments[key], "retired feature \(name) has no fragment row")
			#expect(fragment.isEmpty,
				"retired feature \(name) ships bytes — its shard file is deleted and its fragment must be the empty literal")
		}
		for name in Self.deferredShards {
			let key = Self.fragmentKey(name)
			let fragment = try #require(fragments[key], "deferred feature \(name) has no fragment row")
			#expect(fragment.hasPrefix("window.WebUIEngineExtModules="),
				"deferred feature \(name) still ships its shard and must carry the module envelope")
			#expect(!fragment.isEmpty, "deferred feature \(name) ships no bytes")
		}
	}

	@Test("fixture: a fragment map without a retired key emits empty fragments and assembles zero bytes")
	func fixtureMissingRetiredFragmentEmitsEmptyAndAssemblesZeroBytes() throws {
		// the eight retired modules have no fragment file (WA-12..WA-18 delete
		// them): the codegen emits the empty literal for each, and the assembly
		// consumes only the present fragments with the installer math intact.
		let fragments = [
			"islands": "window.islands=1;",
			"extensions": "window.ext=1;",
			"upload": "window.up=1;",
		]
		let entries = try Self.entries()
		let source = ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries)
		for name in Self.retiredFeatures {
			#expect(source.contains("\t\t\"\(Self.fragmentKey(name))\": \"\","),
				"missing empty fragment row for retired \(name)")
		}
		for active in Self.activeCapabilities {
			#expect(source.contains("\t\t\"\(active)\": \"\(fragments[active]!)\","),
				"active fragment \(active) was not emitted")
		}
		#expect(!source.contains("\t\t\"core\":"), "core must not be a fragment row")

		// assembling a set that selects retired modules over the same map: only
		// present fragments contribute bytes and installer lines.
		let features: ClientFeatures = [.core, .upload, .anchor, .table]
		let js = ClientAssets.shardJS(features: features, fragments: fragments)
		let keys = Self.presentFragmentKeys(for: features, fragments: fragments)
		#expect(keys == ["upload"])
		let installer = "window.WebUIEngineExt={install:function(){var host=window.WebUIEngineHost;var stops=[];\n"
			+ "if(window.WebUIEngineExtModules[\"upload\"]){stops.push(window.WebUIEngineExtModules[\"upload\"](host));}"
			+ "\nreturn function(){for(var i=0;i<stops.length;i++){if(typeof stops[i]===\"function\"){stops[i]();}}};}};"
		#expect(js == fragments["upload"]! + "\n" + installer)
		#expect(js.utf8.count == fragments["upload"]!.utf8.count + installer.utf8.count + 1)

		// empty-string rows (the generated form of a retired feature) behave
		// exactly like absent keys: zero bytes, no installer line.
		let withEmptyRows = [
			"islands": "", "extensions": "", "upload": fragments["upload"]!,
			"anchor": "", "dnd": "", "split": "", "filter": "", "selection": "",
			"table": "", "forms": "", "a11y-ext": "",
		]
		#expect(ClientAssets.shardJS(features: features, fragments: withEmptyRows) == js)

		// a retired-only selection ships zero bytes.
		#expect(ClientAssets.shardJS(features: [.core, .anchor, .table], fragments: fragments).isEmpty)
		#expect(ClientAssets.shardJS(features: [.core, .anchor, .table], fragments: withEmptyRows).isEmpty)
		#expect(ClientAssets.shardJS(features: .core, fragments: fragments).isEmpty)
	}
}
