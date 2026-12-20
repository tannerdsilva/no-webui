import Foundation
import Testing
import WebUI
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
//   4. `client-features.txt` equals `ScopeFile.render` of its parsed entries;
//   5. every one-feature shard and the union carry exactly the selected
//      fragments and installer lines;
//   6. rendering `UploadDestination` records `.upload` (plus `.core`) and
//      links its shard before the engine; a `.core`-only page links no shard;
//   7. a `Raw` body naming `data-anchor` resolves `.anchor` even when the
//      document declares `.upload`.
//
// measurements at this base (recorded in the slice reply): 12 scope rows, 131
// unique tokens, 47 `AttributeRepresentable` conformers (46 C2 §2.4 rows plus
// `DropPassthroughAttribute`, C1 §8 item 4), 11 feature modules, 9 core
// partials, 18 scope tokens whose only carrier was the legacy flat engine
// (`designer/assets/webui-engine*.js`, deleted by WA-05 / W3-C2-SERVE and
// asserted retired from every active source).

@Suite("ClientFeatureCensus")
struct ClientFeatureCensusTests {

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

	/// the core partials (`designer/assets/engine/core/*.js`), in lexicographic order.
	static func coreSources() throws -> [(file: String, source: String)] {
		let directory = packageRoot.appendingPathComponent("designer/assets/engine/core")
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		return try names.map { (file: $0, source: try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8)) }
	}

	/// every `BEHAVIORS['data-…'] =` registration in `source`, in order.
	static func binders(in source: String) -> [String] {
		source.matches(of: /BEHAVIORS\['(data-[a-z0-9-]+)'\]\s*=/).map { String($0.output.1) }
	}

	/// every `data-…` token a JS source spells, duplicates dropped.
	static func dataTokens(in source: String) -> Set<String> {
		Set(source.matches(of: /data-[a-z][a-z0-9-]*/).map { String($0.output) })
	}

	/// the scope tokens that no module in the modular tree declares: they are
	/// the virtual-list pool and the media open/save probe, carried only by the
	/// legacy flat engine bytes until W3-C2-SERVE (WA-05) deleted those files.
	/// they stay retired — the census asserts no active JS spells one again.
	static let legacyOnlyTokens: Set<String> = [
		"data-open-into", "data-open-state", "data-save-from", "data-save-name",
		"data-save-state", "data-virtual-count", "data-virtual-format",
		"data-virtual-index", "data-virtual-item-height", "data-virtual-label",
		"data-virtual-list", "data-virtual-overscan", "data-virtual-page-height",
		"data-virtual-row", "data-virtual-sizer", "data-virtual-window",
		"data-webui-open", "data-webui-save",
	]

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
		probe(FocusOnAppearAttribute.self, "data-focus-on-appear", .a11yExt),
		probe(DismissStackAttribute.self, "data-dismiss", .core),
		probe(DrawerToggleAttribute.self, "data-drawer-toggle", .forms),
		probe(ReorderAttribute.self, "data-reorder", .dnd),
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
		probe(SubmitOnEnterAttribute.self, "data-submit-on-enter", .forms),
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
		probe(DragSourceAttribute.self, "data-drag-source", .dnd),
		probe(DropTargetAttribute.self, "data-drop-target", .dnd),
		probe(DropOrderInputAttribute.self, "data-drop-input", .dnd),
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
		#expect(modules.count == 11)
		#expect(Set(modules.map(\.scopeName)) == Set(entries.map(\.name)).subtracting(["core"]),
			"the feature modules must answer exactly the eleven non-core scopes")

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

		// the core partials carry no `// attrs:` line (only the feature modules do);
		// every core binder is a core scope row.
		let cores = try Self.coreSources()
		#expect(cores.count == 9)
		let coreSource = cores.map(\.source).joined(separator: "\n")
		for core in cores {
			#expect(!core.source.contains("// attrs:"), "\(core.file) declares an // attrs: line — core is not a module")
		}
		let coreBinders = Set(Self.binders(in: coreSource))
		#expect(coreBinders.count == 11)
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
			#expect(!activeTokens.contains(token), "\(token) was retired with the flat engine (W3-C2-SERVE) and must not re-enter active JS")
		}

		// the core engine reads one forms-owned token; it is the single exception.
		let coreRead = Self.dataTokens(in: coreSource).intersection(scopeOf.keys)
		let coreReadMisclassified = coreRead.filter { scopeOf[$0] != "core" }
		#expect(coreReadMisclassified == ["data-drawer-toggle"],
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
		// row, except three carve-outs: `data-events` is a `.custom` event-spec
		// key the wire emits, `data-tone` is toast state the engine writes at
		// runtime, and `data-bind-` is the prefix `'data-bind-' + kind` builds
		// the four scope rows from.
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
		#expect(unresolved == ["data-bind-", "data-events", "data-tone"],
			"JS tokens with no scope row: \(unresolved.sorted())")
		let prefixes = unresolved.filter { $0.hasSuffix("-") }
		#expect(prefixes == ["data-bind-"])
		for prefix in prefixes {
			let expanded = scopeOf.keys.filter { $0.hasPrefix(prefix) }
			#expect(!expanded.isEmpty, "prefix \(prefix) names no scope row")
		}
		let payloadKeys = unresolved.subtracting(prefixes)
		#expect(payloadKeys == ["data-events", "data-tone"])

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

	@Test("client-features.txt equals ScopeFile.render of its parsed entries")
	func scopeFileIsCanonicalRender() throws {
		let url = Self.clientFeaturesURL
		let fileText = try String(contentsOf: url, encoding: .utf8)
		let entries = try ScopeFile.parse(fileText, label: "client-features")
		#expect(entries == (try Self.entries()))
		#expect(entries == (try ScopeFile.load(from: url.path, label: "client-features")))

		let header = Self.scopeFileHeader(of: fileText)
		let rendered = ScopeFile.render(entries, header: header)
		if ProcessInfo.processInfo.environment["WEBUI_FEATURES_EMIT"] == "1" {
			try rendered.write(to: url, atomically: true, encoding: .utf8)
			print("client-features: wrote \(url.path) (\(entries.count) scopes)")
		}
		let committed = try String(contentsOf: url, encoding: .utf8)
		#expect(committed == rendered, """
			designer/assets/client-features.txt is not ScopeFile.render output — \
			rerun with WEBUI_FEATURES_EMIT=1
			""")
		#expect(try ScopeFile.parse(rendered, label: "client-features") == entries,
			"the canonical render does not parse back to the same entries")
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

	@Test("every one-feature shard and the union carry exactly the selected fragments and installer lines")
	func shardCompositionForEverySingleFeatureAndUnion() throws {
		let fragments = WebUIClientModules.fragments
		#expect(fragments.count == 11)
		let fragmentKey: (String) -> String = { $0 == "a11yExt" ? "a11y-ext" : $0 }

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
			let keys = name == "core" ? [] : [fragmentKey(name)]
			let expectedJS: String
			if keys.isEmpty {
				expectedJS = ""
			} else {
				expectedJS = (try keys.map { try #require(fragments[$0]) } + [installer(keys: keys)])
					.joined(separator: "\n")
			}
			#expect(shard.features == feature.union(.core))
			#expect(shard.js == expectedJS, "the shard for .\(name) is not exactly its fragment plus installer")
			let listed = shard.js.matches(of: installerPattern).map { String($0.output.1) }
			#expect(listed == keys, "the installer for .\(name) lists \(listed), expected \(keys)")
			for other in nonCore where other != name {
				let otherKey = fragmentKey(other)
				let otherFragment = try #require(fragments[otherKey])
				#expect(!shard.js.contains(otherFragment), "the shard for .\(name) carries the \(other) fragment")
				#expect(!shard.js.contains("window.WebUIEngineExtModules[\"\(otherKey)\"]"),
					"the shard for .\(name) references the \(other) module")
			}
			#expect(shard.tag == String(SHA256.hex(Array(shard.js.utf8)).prefix(8)))
		}

		// the union carries every module fragment in bit order and lists them all.
		let union = ClientFeatures.all
		let unionShard = ClientAssets.shard(for: union)
		let unionKeys = nonCore.map(fragmentKey)
		let unionExpected = (try unionKeys.map { try #require(fragments[$0]) } + [installer(keys: unionKeys)])
			.joined(separator: "\n")
		#expect(unionShard.features == union)
		#expect(unionShard.tag == String(SHA256.hex(Array(unionShard.js.utf8)).prefix(8)))
		#expect(unionShard.js == unionExpected, "the union shard is not every fragment plus the union installer")
		#expect(unionShard.js.matches(of: installerPattern).map { String($0.output.1) } == unionKeys)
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

		let unionShard = ClientAssets.shard(for: unionFeatures)
		let declaredTag = ClientAssets.shard(for: .upload).tag
		let anchorTag = ClientAssets.shard(for: .anchor).tag
		#expect(unionShard.tag != declaredTag)
		#expect(unionShard.tag != anchorTag)
		#expect(unionShard.features == unionFeatures)

		// the union shard carries both fragments and lists both modules; upload
		// (bit 3) precedes anchor (bit 4).
		let upload = try #require(WebUIClientModules.fragments["upload"])
		let anchor = try #require(WebUIClientModules.fragments["anchor"])
		#expect(unionShard.js.contains(upload))
		#expect(unionShard.js.contains(anchor))
		#expect(unionShard.js.contains("window.WebUIEngineExtModules[\"upload\"](host)"))
		#expect(unionShard.js.contains("window.WebUIEngineExtModules[\"anchor\"](host)"))
		let uploadRange = try #require(unionShard.js.range(of: upload))
		let anchorRange = try #require(unionShard.js.range(of: anchor))
		#expect(uploadRange.lowerBound < anchorRange.lowerBound)

		// a document declaring .upload whose Raw body names data-anchor links the union shard.
		let html = HTMLDocument(
			title: "t",
			body: { Raw(.trusted(bodyMarkup)) },
			clientFeatures: .upload
		).markup.html
		let unionLine = "<script src=\"/__assets/client.\(unionShard.tag).js\" data-webui-client></script>"
		#expect(unionLine == ClientAssets.scriptTag(for: unionFeatures))
		let shardRange = try #require(html.range(of: unionLine), "the declared .upload + body .anchor union shard tag is missing")
		#expect(!html.contains("/__assets/client.\(declaredTag).js"), "the page linked the upload-only shard")
		let engineRange = try #require(html.range(of: "<script src=\"/ui/webui-engine.js\"></script>"))
		#expect(shardRange.lowerBound < engineRange.lowerBound)
	}
}
