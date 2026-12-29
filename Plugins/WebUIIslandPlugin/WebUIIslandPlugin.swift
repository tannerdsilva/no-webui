import Foundation
import PackagePlugin

/// `swift package --disable-sandbox plugin wasm-island [--all] [--product <Product>[=<name>]] [--bundle | --no-bundles] [--sdk <id>] [--output <path>] [--no-strip] [--shared-module <Module>]... [--unicode-free <Product>]... [--no-unicode-free]`
///
/// cross-builds capability island and bundle products with the official wasm sdk's
/// **embedded** variant, strips custom sections, pre-gzips each artifact, audits symbols
/// and exports, and records every product in `.build/wasm-islands/IslandsManifest.json` —
/// the file `WebUIEmbedPlugin` reads, so a normal host build needs no cross-build at all.
///
/// `--all` is the default: every target whose name ends in `Island` or `Bundle` is
/// discovered and built in sorted order. `--product X` narrows the run to one product (the
/// pre-`--all` invocation shape, unchanged). `--bundle` builds only the bundle products;
/// `--no-bundles` skips them (the island-only run). `--product <Product>=<name>` also
/// overrides the manifest `name`: the plugin cannot read `Island.name` out of a binary
/// and the wire is a fixed 5-export contract, so the name is derived from the product
/// name — `WebUI` prefix and `Island`/`Bundle` suffix stripped, camelCase → kebab-case
/// (`WebUIWidthProbeIsland` → `width-probe`, `WebUISmokeBundle` → `smoke`).
///
/// ## the per-island name check (C5-A)
///
/// a non-bundle product's **effective manifest name** — the `--product X=<name>`
/// override when given, else `derivedName(product, "Island")` — must equal an
/// `Island.name` declared in the product's dependency closure: the manifest route name
/// and the page's granted capability name must agree, or the region names a capability
/// nobody fetches. the scan is source-only (the bundle name audit's conformer scan), so
/// it runs **before** the cross-build. a closure may declare several conformers (the
/// counter/validate/width-probe products share `WebUIIslandFixtures`), so the rule is
/// "some `Island`/`InteractiveIsland` conformer in the closure declares the effective
/// name". a mismatch fails naming the product, the effective name and its source
/// (derived, or the `--product` override), the declared `Island.name` literal(s) with
/// `type (path:line)`, and the remedy (rename the product, rename the island's
/// `static let name`, or pass `--product <Product>=<declared name>`).
///
/// the declared name is read from a `static let name = "…"` literal, or — for the
/// `IslandHandle` single-declaration shape the four interactive islands use — from
/// `static var name: String { X.handle.name }` through `static let handle =
/// IslandHandle(name: islandName, …)` to `static let islandName = "…"`; any other
/// computed or missing name is refused the same way as the bundle name audit (naming
/// `type (path:line)`), never guessed.
///
/// a **bundle** product (`*Bundle`) has **no** agreement rule: its members are the
/// types its `IslandBundle` conformer's `static var islands: IslandList { … }` list
/// declares (`auditIslandNames`, literal + uniqueness only), each resolved through its
/// `static let name` literal (or the `IslandHandle` indirection) in the closure, and
/// the bundle's own manifest name is the product-derived route name (`WebUISmokeBundle`
/// → `smoke`, which matches no member name). a closure conformer the islands list
/// omits is not a member and is never reported.
///
/// the sdk is auto-detected from `swift sdk list` (the highest `*_wasm-embedded` id), and
/// every sdk builds in its own scratch root, `.build/wasm-island-scratch/<sdk>`, so two
/// sdks never share an incremental build. `--sdk` overrides the detection; when no
/// embedded sdk is listed the verb warns and falls back to the id below rather than
/// silently building against something that is not installed.
///
/// manifest schema, version 2:
///
/// ```json
/// {
///   "schema": 2,
///   "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
///   "islands": [
///     {
///       "name": "chart",
///       "product": "WebUIChartIsland",
///       "artifact": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm",
///       "bytes": 167818,
///       "sha256": "<64 lowercase hex>",
///       "gzip": ".build/out/Products/Release-webassembly-wasm32/WebUIChartIsland.wasm.gz",
///       "gzipBytes": 41234,
///       "gzipSha256": "<64 lowercase hex>",
///       "exports": ["_start", "memory", "webui_dispatch_event", "webui_frame_len",
///                   "webui_frame_ptr", "webui_input_ptr", "webui_render_region"],
///       "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
///       "stripped": true
///     }
///   ],
///   "bundles": [
///     {
///       "name": "smoke",
///       "product": "WebUISmokeBundle",
///       "artifact": ".build/out/Products/Release-webassembly-wasm32/WebUISmokeBundle.wasm",
///       "bytes": 418203,
///       "sha256": "<64 lowercase hex>",
///       "gzip": ".build/out/Products/Release-webassembly-wasm32/WebUISmokeBundle.wasm.gz",
///       "gzipBytes": 101234,
///       "gzipSha256": "<64 lowercase hex>",
///       "exports": ["_start", "memory", "webui_alloc", "webui_alloc_table",
///                   "webui_boot", "webui_bundle_info", "webui_dispatch_event",
///                   "webui_event", "webui_frame", "webui_frame_len",
///                   "webui_frame_ptr", "webui_free", "webui_input_ptr",
///                   "webui_pump", "webui_render_region"],
///       "sdk": "swift-6.4.4-RELEASE_wasm-embedded",
///       "stripped": true,
///       "members": ["counter", "smoke-dom-action", "validate", "width-probe"]
///     }
///   ]
/// }
/// ```
///
/// `islands` and `bundles` are each sorted by `name`, then `product`; `artifact`/`gzip`
/// are package-relative; there are no timestamps and no absolute paths — the artifact is
/// content-addressed, so two runs over unchanged sources produce byte-identical json.
/// `bundles` is always written (empty when the package has no `*Bundle` target) so the
/// reader's schema-2 root key set is stable.
///
/// **the shadow rule.** a repo can host a bundle beside the standalone islands whose
/// names it owns: the manifest *writer* omits a standalone `islands[]` entry whose
/// `name` any bundle member owns (the bundle member wins the name and the route). the
/// filter runs after the merge on `--all` runs and on single-product runs alike, so a
/// `--product <Island>` rebuild cannot re-add a shadowed name while the bundle entry
/// exists; every island product is still built and audited (the per-island regression
/// surface). the *reader* stays strict — a hand-written manifest carrying both is
/// refused (one name → one route across `islands ∪ every bundle's members`).
/// `WebUISmokeBundle` shadows `counter`, `width-probe` and `validate` beside the
/// `smoke-dom-action` feature member (which owns no standalone route), so this repo's
/// manifest is 5 islands + 1 bundle.
///
/// ## the unicode-free opt-in (C1-C)
///
/// a product may opt into the **unicode-free contract**: it compiles with
/// `-Xswiftc -DWEBUI_UNICODE_FREE` and its artifact must link zero unicode-data-table
/// symbols. the opt-in is build config only — no island declaration is added:
///
/// - `webui-islands.json` (package root, schema 1 additive): `"unicodeFree":
///   ["<Product>", …]` names products that opt in; an absent key opts none in, and a
///   wrong shape (not an array of non-empty strings) or a name that is not an island
///   or bundle product is a usage error naming the key/entry;
/// - `--unicode-free <Product>` (repeatable) opts a named product in for this run; a
///   bare `--unicode-free` (no value, or followed by another flag) opts in the products
///   the invocation selects (`--product` selections, or every discovered product on
///   `--all`); `--no-unicode-free` drops the `webui-islands.json` entries for this run.
///   precedence: effective = (json entries unless `--no-unicode-free`) ∪ every
///   `--unicode-free` flag/selection; an explicit flag still opts its product in beside
///   `--no-unicode-free`.
///
/// the artifact is audited on its unstripped name section (`llvm-nm`, beside the
/// foreign and lean-symbol audits, before stripping): the lean-symbol audit's table
/// is 26 rows — 25 host-only mangled-type rows plus the conditional `unicode-table`
/// row (C1-D, the 26th and last) — and it applies the conditional row only when
/// `unicodeFree` is true: every
/// `_swift_stdlib_*` symbol, `$es32_swift_stdlib_*`, `stringCompareSlow`, `normalizedHash`
/// and `hasNormalizationBoundary` is forbidden (`IslandUnicodeAudit` in `WebUIBuild` is the
/// canonical table the rule row carries; this plugin mirrors it and the tests pin the two
/// in sync). any match fails the build: `lean-symbol violation: <symbol> (rule
/// unicode-table) in <Product>` plus the summary line, a `lean-symbol audit FAILED`
/// line and the remedy; a missing `llvm-nm` or an empty listing fails closed naming the
/// product too. a non-opted-in product skips the unicode-table rule (its summary line says
/// `unicode-free skipped`) and carries the tables as before.
/// the plugin also mirrors the 25 host-only rows (`leanHostOnlyRules`) as a fail-closed
/// cross-check, so a `WebUITool` built before a rule existed cannot let a symbol through;
/// the summary line states the arithmetic (`(26 rules: 25 host-only + 1 unicode-free
/// skipped|enforced)`).
/// the `swiftUnicodeDataTables` linked-library setting stays on `WebUIWire` (the linker
/// only extracts referenced archive members, so it is inert when unreferenced), and an
/// opted-in product builds in its own scratch shape (`plain-unicode-free`,
/// `abi-unicode-free`, `abi-worker-unicode-free`, `bundle-unicode-free`).
///
/// ## the bundle product
///
/// a `*Bundle` executable target hosts one artifact for several capability members
/// (`IslandBundle` in `WebUIClientRuntime`). it builds with `-DWEBUI_BUNDLE`, plus
/// `-DWEBUI_CLIENT_ABI` when its **union grant** is non-empty and `-DWEBUI_CLIENT_WORKER`
/// when any member grants `.worker`; the union grant is every capability declared by any
/// module in the bundle's dependency closure (minus the shared layer), each module's
/// `static var capabilities: ClientCapabilities { [...] }` literal. its scratch root is
/// `.build/wasm-island-scratch/<sdk>/bundle` — a shape of its own, so a bundle define can
/// never invalidate an island's incremental state.
///
/// bundle audits (per-island audits are unchanged):
///
/// - graph r1/r2′/r3: a bundle owns exactly the capability modules of its closure, each
///   must declare at least one `Island`/`InteractiveIsland`/`ClientFeature`; a closure
///   module with no island declaration must be declared shared (`webui-islands.json` /
///   `--shared-module`) or the build fails naming it;
/// - symbol audit: defined symbols must belong to the shared layer or the bundle's
///   closure; foreign is any other island/bundle product's closure;
/// - export audit: `wire ∪ abiSurface(union grant) ∪ {webui_bundle_info}` exactly — no
///   per-app `@_expose`;
/// - import audit: every `webui_*` import covered by the union grant;
/// - name audit: the bundle's `members` are the types its `IslandBundle` conformer's
///   `static var islands: IslandList { … }` list declares (`Type.self` expressions, read
///   from the product target's source); each declared type must resolve to an
///   `Island`/`InteractiveIsland`/`ClientFeature` conformer in the bundle's closure and
///   carry a unique readable `static let name = "…"` literal (or the `IslandHandle`
///   indirection); the manifest records those names as `members` (the runtime
///   `webui_bundle_info` is emitted from the same list, so it equals them). a closure
///   conformer the islands list omits is **not** a member (no over-report); a body that
///   is not a simple type list (an `if`, a helper call) falls back to the closure scan
///   and says so. the audit is literal + uniqueness only — the bundle's own manifest
///   name is the product-derived route name and must agree with **no** `Island.name`.
///
/// ## the capability grant and its audit (D5)
///
/// a product declares the host doors its artifact may reach with
/// `static var capabilities: ClientCapabilities { [.domOps, .graphics] }` in its own
/// target's sources (an island type living in a shared fixtures target declares it
/// through an `extension` in the product). the verb parses that option-set literal,
/// then:
///
/// 1. compiles the seven-export client ABI only for a product whose grant is non-empty
///    (`-DWEBUI_CLIENT_ABI`), so an ordinary island keeps the five-export surface;
/// 2. reads the built artifact's import section and fails when a `webui_*` import is not
///    covered by the grant, or is not declared in `Sources/WebUIWire/HostCalls.swift`;
/// 3. requires the ABI exports when the grant is non-empty, and rejects them when it is
///    empty — the export surface must equal the declared one exactly.
///
/// both directions are gates: a product that imports `webui_gfx.canvas_flush` while
/// declaring only `.domOps` fails, and a product that declares `.graphics` without the
/// ABI exports fails. capability products build in their own scratch root
/// (`.build/wasm-island-scratch/<sdk>/abi`) so the flag does not invalidate the ordinary
/// islands' incremental state.
///
/// same constraints as the other cross-build verbs: `--disable-sandbox` (the nested swift
/// build re-enters its own sandbox), an isolated scratch root per sdk (the plugin
/// invocation holds the package `.build` lock, so it must never build into the package's
/// own `.build` root), and the swiftly shim (the Xcode frontend cannot read the wasm sdk's
/// modules). the embedded variant is what keeps an island kb-scale — the full-sdk link of
/// the same sources is ~40× larger — and the leaf the island builds against is
/// deliberately scalar-clean for that stdlib.
@main
struct WebUIIslandPlugin: CommandPlugin {
	func performCommand(
		context: PluginContext,
		arguments: [String]
	) throws {
		var explicitAll = false
		var selections: [(product: String, name: String?)] = []
		var sdkOverride: String?
		var outputOverride: String?
		var noStrip = false
		var sharedModuleFlags: [String] = []
		var unicodeFreeFlags: [String] = []
		var unicodeFreeSelected = false
		var noUnicodeFree = false
		var onlyBundles = false
		var skipBundles = false
		var iterator = arguments.makeIterator()
		var pushedBackFlag: String? = nil
		while true {
			let flag: String
			if let pushed = pushedBackFlag {
				pushedBackFlag = nil
				flag = pushed
			} else if let next = iterator.next() {
				flag = next
			} else {
				break
			}
			switch flag {
			case "--all":
				explicitAll = true
			case "--bundle":
				onlyBundles = true
			case "--no-bundles":
				skipBundles = true
			case "--product":
				guard let value = iterator.next(), !value.isEmpty else {
					throw WebUIIslandError.usage("--product needs a product name")
				}
				let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
				guard !parts[0].isEmpty else {
					throw WebUIIslandError.usage("--product needs a product name, not just '=<name>'")
				}
				selections.append((String(parts[0]), parts.count == 2 ? String(parts[1]) : nil))
			case "--sdk":
				sdkOverride = iterator.next()
			case "--output":
				outputOverride = iterator.next()
			case "--no-strip":
				noStrip = true
			case "--shared-module":
				guard let value = iterator.next(), !value.isEmpty else {
					throw WebUIIslandError.usage("--shared-module needs a module name")
				}
				sharedModuleFlags.append(value)
			case "--unicode-free":
				// `--unicode-free <Product>` opts one product in (repeatable); a
				// bare `--unicode-free` (no next token, or the next token is another
				// flag) opts in the products this invocation selects — the
				// `--product` selection, or every discovered product on `--all`.
				if let next = iterator.next() {
					if next.isEmpty {
						throw WebUIIslandError.usage("--unicode-free needs a product name")
					}
					if next.hasPrefix("-") {
						pushedBackFlag = next
						unicodeFreeSelected = true
					} else {
						unicodeFreeFlags.append(next)
					}
				} else {
					unicodeFreeSelected = true
				}
			case "--no-unicode-free":
				noUnicodeFree = true
			default:
				break
			}
		}
		guard !(onlyBundles && skipBundles) else {
			throw WebUIIslandError.usage("--bundle and --no-bundles are mutually exclusive")
		}

		// artifact contract, part 0 — the graph shape the artifact audits rely on.
		// a deny-list derived from the manifest is worthless if an accidental
		// dependency edge can legitimise the leak, so pin the shape first: shared
		// modules depend only on each other, capability modules are leaves, and a
		// product owns at most one capability. fail before spending a cross-build.
		let declaredShared = try Self.readSharedModuleDeclaration(packageRoot: context.package.directoryURL.path)
		let declaredUnicodeFree = try Self.readUnicodeFreeDeclaration(packageRoot: context.package.directoryURL.path)
		let shared = try Self.effectiveSharedModules(
			package: context.package, declared: declaredShared, flags: sharedModuleFlags
		)
		try auditDependencyGraph(package: context.package, shared: shared)

		let env = ProcessInfo.processInfo.environment
		let swiftBin = Self.swiftBinary(environment: env)
		let sdk = try Self.resolveSDK(sdkOverride, swiftBin: swiftBin)
		let packageDir = context.package.directoryURL.path
		// one scratch root per sdk *and per configuration*: `buildOne` appends
		// `/plain` or `/abi`, because the client-ABI flag flips per product and
		// a shared root would rebuild every island on every alternating run.
		let scratchBase = packageDir + "/.build/wasm-island-scratch/" + Self.pathComponent(sdk)

		let islands = Self.islandProducts(in: context.package)
		let bundles = Self.bundleProducts(in: context.package)
		let discovered: [String]
		if onlyBundles {
			discovered = bundles
		} else if skipBundles {
			discovered = islands
		} else {
			discovered = islands + bundles
		}
		// the same selection path for both kinds: `--product` names an island or a bundle.
		let known = islands + bundles
		// the unicode-free opt-in is validated against the product set before any
		// build: a json entry or flag naming a non-product is a typo, not a no-op.
		let unicodeFreeNominated = try Self.effectiveUnicodeFreeProducts(
			declared: declaredUnicodeFree,
			flags: unicodeFreeFlags,
			noUnicodeFree: noUnicodeFree,
			known: known
		)
		let runAll = explicitAll || selections.isEmpty
		let products: [String]
		var overrides: [String: String] = [:]
		func reject(_ selection: (product: String, name: String?)) throws -> Never {
			if known.contains(selection.product) {
				let kind = islands.contains(selection.product) ? "island" : "bundle"
				throw WebUIIslandError.usage(
					"--product \(selection.product) is a \(kind) target, excluded by the --bundle/--no-bundles filter"
				)
			}
			throw WebUIIslandError.usage(
				"--product \(selection.product) is not an island or bundle target (islands: \(islands.isEmpty ? "none" : islands.joined(separator: ", ")); bundles: \(bundles.isEmpty ? "none" : bundles.joined(separator: ", ")))"
			)
		}
		if runAll {
			products = discovered
			for selection in selections {
				guard discovered.contains(selection.product) else { try reject(selection) }
				if let name = selection.name { overrides[selection.product] = name }
			}
		} else {
			guard selections.count == 1, let selection = selections.first else {
				throw WebUIIslandError.usage("--product takes exactly one product; pass --all (or no --product) to build every island and bundle")
			}
			guard discovered.contains(selection.product) else { try reject(selection) }
			products = [selection.product]
			if let name = selection.name { overrides[selection.product] = name }
		}
		guard !(products.count > 1 && outputOverride != nil) else {
			throw WebUIIslandError.usage("--output names a single artifact; drop it (or pass one --product) to build several products")
		}

		guard !products.isEmpty else {
			if onlyBundles {
				print("WebUIIsland: no target ends in 'Bundle' — nothing to build")
			} else if skipBundles {
				print("WebUIIsland: no target ends in 'Island' — nothing to build")
			} else {
				print("WebUIIsland: no target ends in 'Island' or 'Bundle' — nothing to build")
			}
			return
		}

		let bundleProducts = Set(bundles)
		// WA-HR3 L2: the effective name (a `--product X=name` override or the derived
		// name) must be a route segment — every name owns one `/__assets/webui-<name>`
		// route, and the reader refuses a non-segment name at load. validate before the
		// cross-build so a bad override never burns a wasm build on a manifest the
		// embed could never load.
		for product in products {
			let isBundle = bundleProducts.contains(product)
			let name = overrides[product]
				?? (isBundle ? Self.bundleName(for: product) : Self.capabilityName(for: product))
			guard Self.isRouteSegment(name) else {
				throw WebUIIslandError.usage(
					"--product \(product)\(overrides[product].map { "=\($0)" } ?? "") names '\(name)', which is not a route segment ([a-z0-9-]+) — every name owns one /__assets/webui-<name> route"
				)
			}
		}
		// a bare `--unicode-free` opts in whatever this invocation selected.
		var unicodeFreeProducts = unicodeFreeNominated
		if unicodeFreeSelected {
			unicodeFreeProducts.formUnion(products)
		}
		if !unicodeFreeProducts.isEmpty {
			print("WebUIIsland: unicode-free opt-in: \(unicodeFreeProducts.sorted().joined(separator: ", "))\(noUnicodeFree ? " (--no-unicode-free: package entries ignored)" : "")")
		}
		var builtIslands: [ManifestEntry] = []
		var builtBundles: [BundleEntry] = []
		var failed: [String] = []
		for (index, product) in products.enumerated() {
			let isBundle = bundleProducts.contains(product)
			let name = overrides[product]
				?? (isBundle ? Self.bundleName(for: product) : Self.capabilityName(for: product))
			print("WebUIIsland: [\(index + 1)/\(products.count)] \(product)\(isBundle ? " [bundle]" : "") (name '\(name)')")
			do {
				let entry = try buildOne(
					product: product,
					name: name,
					nameOverride: overrides[product],
					isBundle: isBundle,
					sdk: sdk,
					swiftBin: swiftBin,
					packageDir: packageDir,
					scratchBase: scratchBase,
					context: context,
					noStrip: noStrip,
					destinationOverride: outputOverride,
					shared: shared,
					unicodeFree: unicodeFreeProducts.contains(product)
				)
				switch entry {
				case .island(let island): builtIslands.append(island)
				case .bundle(let bundle): builtBundles.append(bundle)
				}
			} catch {
				print("WebUIIsland: \(product) FAILED — \(error)")
				failed.append(product)
			}
		}

		guard failed.isEmpty else {
			print("WebUIIsland: \(failed.count)/\(products.count) product(s) failed (\(failed.sorted().joined(separator: ", "))) — manifest not written")
			throw WebUIIslandError.productsFailed(failed.sorted())
		}

		// an `--all` run is authoritative: it replaces the manifest. a single-product
		// run patches its own entry, so a dev loop on one product never erases the rest.
		guard outputOverride == nil else {
			print("WebUIIsland: --output given — manifest not written (it tracks the canonical .build/out/… artifacts)")
			return
		}
		let manifest = try Self.writeManifest(
			builtIslands,
			bundles: builtBundles,
			merge: !runAll,
			packageDir: packageDir,
			sdk: sdk
		)
		let builtCount = builtIslands.count + builtBundles.count
		let tally = (
			builtIslands.map { "\($0.name)=\($0.bytes)B/\($0.gzipBytes)B gz" }
				+ builtBundles.map { "\($0.name)=\($0.bytes)B/\($0.gzipBytes)B gz (\($0.members.count) members)" }
		).joined(separator: ", ")
		print("WebUIIsland: \(builtCount)/\(products.count) product(s) ready with \(sdk) [\(tally)] — manifest \(Self.packageRelative(manifest, packageDir: packageDir))")
	}

	// MARK: - build

	/// what one built product contributes to the manifest: a standalone island entry
	/// or a bundle entry.
	private enum BuiltEntry {
		case island(ManifestEntry)
		case bundle(BundleEntry)
	}

	/// one product: cross-build → symbol audit (unstripped) → strip → export audit → gzip.
	/// returns the manifest entry for the artifact that actually ships.
	private func buildOne(
		product: String,
		name: String,
		nameOverride: String?,
		isBundle: Bool,
		sdk: String,
		swiftBin: String,
		packageDir: String,
		scratchBase: String,
		context: PluginContext,
		noStrip: Bool,
		destinationOverride: String?,
		shared: Set<String>,
		unicodeFree: Bool
	) throws -> BuiltEntry {
		let env = ProcessInfo.processInfo.environment

		// the grant first: it decides both the build flags and the audit. an island
		// declares its own; a bundle gets the union over its closure's declarations.
		let capabilities: Set<String>
		if isBundle {
			capabilities = try bundleUnionGrant(product: product, package: context.package, shared: shared)
		} else {
			capabilities = try declaredCapabilities(product: product, package: context.package)
		}
		// the name audit runs before the cross-build: the manifest's member list is
		// the bundle's declared islands list (`auditIslandNames`), so an unreadable
		// name or a duplicate fails here instead of after minutes of compilation.
		let members = isBundle
			? try auditIslandNames(product: product, package: context.package)
			: []
		// the per-island name check (C5-A) runs beside the bundle name audit and
		// before the cross-build: the effective manifest name — the
		// `--product X=<name>` override when given, else the derived capability
		// name — must equal an `Island.name` declared in the product's closure. a
		// bundle keeps NO agreement rule: its members are auditIslandNames'
		// literals and its manifest name is the product-derived route name.
		if !isBundle {
			try auditIslandManifestName(
				product: product,
				manifestName: name,
				nameOverride: nameOverride,
				package: context.package
			)
		}
		// a capability product compiles the client ABI, so it builds in its own
		// scratch root — a `-D` flag that flips per product would otherwise
		// invalidate every other island's incremental state on each run. a
		// `.worker` grant adds a second define, hence a third root; a bundle
		// always builds in `bundle` (its `-DWEBUI_BUNDLE` define is its own shape).
		let shape: String
		if isBundle {
			shape = "bundle"
		} else {
			shape = capabilities.isEmpty ? "plain" : (capabilities.contains("worker") ? "abi-worker" : "abi")
		}
		// an opted-in product compiles `-DWEBUI_UNICODE_FREE`, so it builds in a
		// shape of its own (`plain-unicode-free`, `bundle-unicode-free`, …): a `-D`
		// define that flips per product would otherwise invalidate every other
		// product's incremental state on each alternating run.
		//
		// `--no-strip` compiles `-DWEBUI_FAULT_INJECTION` (the `.trap` doors the
		// a11y audit symbolizes), so it takes a shape of its own too: a stripped
		// release build and an unstripped one must never share incremental state.
		let shapeSuffix = (unicodeFree ? "-unicode-free" : "") + (noStrip ? "-fault-injection" : "")
		let scratch = scratchBase + "/" + shape + shapeSuffix

		// the embedded unicode tables are declared as a wasi-scoped linker
		// setting on `WebUIClientRuntime` (see Package.swift), not passed here:
		// a global `-Xswiftc -lswiftUnicodeDataTables` also lands on the host
		// link of any macro target in the graph (rawdog's RAW_macros), where ld
		// rejects the wasm archive ("not a mach-o file"). the same is true of
		// `swift_ConcurrencyDefaultExecutor`, which is why both are target
		// settings rather than flags here.
		//
		// the 64 MiB wasm linear-memory maximum takes the same target-scoped
		// route: a global `-Xlinker --max-memory=67108864` reaches the host
		// macro/tool links in the graph too (ld64: "unknown options"), so the
		// flag rides a `--toolset` JSON, which SwiftPM merges into the target
		// platform's toolset only (the wasm link). wasm-ld then records the
		// memory section maximum as 1024 pages (67,108,864 B), matching the
		// host's ISLAND_MEMORY_CEILING and MemoryAllocator.maxBytes.
		let toolsetPath = scratchBase + "/memory-toolset.json"
		let toolsetJSON = "{\"schemaVersion\":\"1.0\",\"swiftCompiler\":{\"extraCLIOptions\":[\"-Xlinker\",\"--max-memory=67108864\"]}}\n"
		try FileManager.default.createDirectory(atPath: scratchBase, withIntermediateDirectories: true)
		try toolsetJSON.write(toFile: toolsetPath, atomically: true, encoding: .utf8)

		let grantLabel = capabilities.isEmpty ? "" : " [capabilities: \(capabilities.sorted().joined(separator: ","))]"
		print("WebUIIsland: cross-building '\(product)' with \(sdk) (via \(swiftBin))\(isBundle ? " [bundle]" : "")\(unicodeFree ? " [unicode-free]" : "")\(grantLabel)")
		let build = Process()
		build.executableURL = URL(fileURLWithPath: swiftBin)
		// the codegen flags ride on `-Xswiftc` so they reach every swiftc job of
		// the wasm cross-build (the same mechanism as `-Osize`; the host macro/tool
		// links in the graph also see them, which is harmless for a SIL/codegen
		// heuristic and costs one host rebuild per fresh scratch root).
		// `-sil-inline-caller-benefit-reduction-factor` is the SIL inliner's
		// caller-benefit divisor: the default is 2, and 4 means less aggressive
		// inlining under `-Osize` (more calls, fewer inlined callee bodies).
		// measured on swift 6.4.4 (run C3-A, separate-arg spelling only): WidthProbe
		// 312,721 -> 310,522 B, Chart 656,804 -> 649,167 B, exports/imports and
		// the lean-symbol audit unchanged; CMO and the wasm-ld linker knobs
		// measured 0 B. the optimum is toolchain-version-specific — re-measure the
		// shootout on a toolchain bump.
		var buildArguments = [
			"build",
			"-c", "release",
			"--swift-sdk", sdk,
			"--build-path", scratch,
			"--package-path", packageDir,
			"--product", product,
			"-Xswiftc", "-Osize",
			"-Xswiftc", "-Xfrontend",
			"-Xswiftc", "-sil-inline-caller-benefit-reduction-factor",
			"-Xswiftc", "-Xfrontend",
			"-Xswiftc", "4",
			// the wasm linear-memory maximum (64 MiB = 1024 pages): the
			// target-platform toolset carries `-Xlinker --max-memory=67108864`
			// to the wasm link only, never to the host macro/tool links.
			"--toolset", toolsetPath,
		]
		// a bundle compiles its raw-envelope render door and `webui_bundle_info`
		// behind WEBUI_BUNDLE, and its member code behind the union grant's ABI
		// flags — the same two gates a capability island uses.
		if isBundle {
			buildArguments += ["-Xswiftc", "-DWEBUI_BUNDLE"]
		}
		// the client ABI is compiled only for a product that declares a
		// capability: `IslandEntry` guards its exports on this flag, and an
		// ordinary island must not carry the allocator/pump code. the generic
		// worker entry is a second gate — only a `.worker` grant compiles
		// `webui_worker_exec`.
		if !capabilities.isEmpty {
			buildArguments += ["-Xswiftc", "-DWEBUI_CLIENT_ABI"]
		}
		if capabilities.contains("worker") {
			buildArguments += ["-Xswiftc", "-DWEBUI_CLIENT_WORKER"]
		}
		// the unicode-free contract's define (C1-C): a hook for future `#if`
		// fences; no source keys on it today. the audit below is the enforcement.
		if unicodeFree {
			buildArguments += ["-Xswiftc", "-DWEBUI_UNICODE_FREE"]
		}
		// `--no-strip` keeps the fault-injection `.trap` doors compiled in: the
		// a11y audit symbolizes a real trap instruction from the artifact's name
		// section, and a stripped release build ships no trap door at all.
		if noStrip {
			buildArguments += ["-Xswiftc", "-DWEBUI_FAULT_INJECTION"]
		}
		build.arguments = buildArguments
		let pipe = Pipe()
		build.standardOutput = pipe
		build.standardError = pipe
		build.environment = env
		try build.run()
		// drain before waiting: a cold cross-build prints far more than a pipe
		// buffer holds, and `waitUntilExit()` first deadlocks the moment the
		// buffer fills (the child blocks writing, the parent blocks waiting).
		let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
		build.waitUntilExit()
		guard build.terminationStatus == 0 else {
			print(out)
			print("WebUIIsland: cross-build failed (\(build.terminationStatus))")
			Self.printEmbeddedHints(in: out)
			throw WebUIIslandError.buildFailed(build.terminationStatus)
		}

		let builtArtifact = scratch + "/out/Products/Release-webassembly-wasm32/" + product + ".wasm"
		guard FileManager.default.fileExists(atPath: builtArtifact) else {
			print(out)
			print("WebUIIsland: artifact not found at \(builtArtifact)")
			throw WebUIIslandError.artifactMissing(builtArtifact)
		}
		// artifact contract, part 1 — the unstripped artifact still carries its
		// name section, so this is the only moment foreign capability symbols are
		// visible. an island that carries another capability's code is not an
		// island; fail the build rather than ship it.
		try auditSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, shared: shared)
		// artifact contract, part 1b — no host-only wire symbol may appear in an
		// island, and an opted-in product (C1-C) must link zero unicode-table
		// symbols: the lean-symbol audit applies the conditional
		// `unicode-table` rule when `unicodeFree` is true (C1-D). also reads
		// the unstripped artifact's name section: an enforced prefix hit fails
		// this product, a deferred hit prints pending.
		try auditLeanSymbols(artifact: builtArtifact, product: product, swiftBin: swiftBin, context: context, unicodeFree: unicodeFree)

		let destination = destinationOverride
			?? packageDir + "/.build/out/Products/Release-webassembly-wasm32/" + product + ".wasm"

		// the strip path below hands `WebUITool wasm` an output beside `destination`, and the
		// tool does not create directories — on a checkout where
		// `.build/out/Products/Release-webassembly-wasm32/` does not exist yet (no artifact
		// has been produced), the write fails and the plugin reports "custom-section strip …
		// failed". `copyFile` creates the directory for the no-strip path; create it here for
		// both, before anything writes.
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: destination).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)

		let tool = try context.tool(named: "WebUITool")
		if noStrip {
			try Self.copyFile(from: builtArtifact, to: destination)
		} else {
			let stripped = destination + ".stripped"
			let strip = Process()
			strip.executableURL = tool.url
			strip.arguments = ["wasm", "--strip-input", builtArtifact, "--strip-output", stripped]
			let spipe = Pipe()
			strip.standardOutput = spipe
			strip.standardError = spipe
			try strip.run()
			// drain before waiting — same reason as the cross-build above.
			let sout = String(data: spipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
			strip.waitUntilExit()
			guard strip.terminationStatus == 0, FileManager.default.fileExists(atPath: stripped) else {
				print(sout)
				throw WebUIIslandError.stripFailed
			}
			try Self.copyFile(from: stripped, to: destination)
			if let _ = try? FileManager.default.removeItem(atPath: stripped) {}
		}

		// artifact contract, part 2 — every `webui_*` import must be covered by
		// the product's declared capabilities, and declared in the catalog. the
		// import section survives stripping, so this reads the shipped bytes.
		let hostImports = try auditImports(
			artifact: destination,
			product: product,
			capabilities: capabilities,
			context: context
		)

		// artifact contract, part 3 — the export surface is the wire contract,
		// checked on the artifact that actually ships (stripping removes the name
		// section, never the export section).
		let exports = try auditExports(
			artifact: destination,
			product: product,
			capabilities: capabilities,
			isBundle: isBundle,
			context: context,
			shared: shared
		)

		// pre-gzip: the serving seam (and the embed plugin after it) ships the
		// compressed bytes, so the manifest pins both forms and the digests the
		// content-addressed routes use. one implementation (`WebUIBuild.gzip`),
		// reached through the tool the plugin already runs.
		let gzipPath = destination + ".gz"
		let digest = try Self.gzip(tool: tool.url, source: destination, destination: gzipPath)
		print("WebUIIsland: ready \(product)\(isBundle ? " [bundle]" : "") (name '\(name)') — \(digest.bytes) B\(noStrip ? "" : " stripped") → \(digest.gzipBytes) B gz, sha \(digest.sha256.prefix(12))…, \(exports.count) exports, \(hostImports.count) host imports")

		if isBundle {
			return .bundle(BundleEntry(
				name: name,
				product: product,
				artifact: Self.packageRelative(destination, packageDir: packageDir),
				bytes: digest.bytes,
				sha256: digest.sha256,
				gzip: Self.packageRelative(gzipPath, packageDir: packageDir),
				gzipBytes: digest.gzipBytes,
				gzipSha256: digest.gzipSha256,
				exports: exports,
				sdk: sdk,
				stripped: !noStrip,
				members: members
			))
		}
		return .island(ManifestEntry(
			name: name,
			product: product,
			artifact: Self.packageRelative(destination, packageDir: packageDir),
			bytes: digest.bytes,
			sha256: digest.sha256,
			gzip: Self.packageRelative(gzipPath, packageDir: packageDir),
			gzipBytes: digest.gzipBytes,
			gzipSha256: digest.gzipSha256,
			exports: exports,
			sdk: sdk,
			stripped: !noStrip
		))
	}

	// MARK: - sdk

	/// the id used when `swift sdk list` reports no embedded sdk. never trusted
	/// blindly: the caller warns, and refuses when the list is readable but lacks it.
	private static let fallbackSDK = "swift-6.4.0-RELEASE_wasm-embedded"

	/// `SWIFT_BIN`, then the swiftly shim, then whatever `swift` resolves to. the same
	/// binary runs the build *and* `sdk list`, so both see one toolchain.
	private static func swiftBinary(environment: [String: String]) -> String {
		if let override = environment["SWIFT_BIN"], !override.isEmpty {
			return override
		}
		let shim = NSString(string: "~/.swiftly/bin/swift").expandingTildeInPath
		if FileManager.default.fileExists(atPath: shim) { return shim }
		return "swift"
	}

	/// highest `*_wasm-embedded` id listed by `swift sdk list`, or the fallback id with a
	/// visible warning. `--sdk` overrides detection entirely (a product may deliberately
	/// build against the full sdk).
	private static func resolveSDK(_ override: String?, swiftBin: String) throws -> String {
		if let override, !override.isEmpty { return override }
		let listed = installedSDKs(swiftBin: swiftBin)
		if let newest = listed.filter({ $0.hasSuffix("_wasm-embedded") }).max(by: { isNewer($1, than: $0) }) {
			return newest
		}
		// a readable list without the fallback is a hard stop: building against an id
		// the toolchain does not have produces a confusing frontend error instead of
		// naming the missing sdk.
		guard listed.isEmpty || listed.contains(fallbackSDK) else {
			throw WebUIIslandError.usage(
				"'\(swiftBin) sdk list' lists no '*_wasm-embedded' sdk (listed: \(listed.joined(separator: ", "))) — install one with 'swift sdk install <artifactbundle>', or pass --sdk <id>"
			)
		}
		print("WebUIIsland: WARNING: no '*_wasm-embedded' sdk in '\(swiftBin) sdk list' (or the listing failed) — falling back to \(fallbackSDK)")
		print("WebUIIsland: WARNING: install the embedded sdk ('swift sdk install <artifact>.artifactbundle') or pass --sdk <id>")
		return fallbackSDK
	}

	/// every id `swift sdk list` printed. a failing invocation yields none, which the
	/// caller treats as "cannot tell" rather than "nothing installed".
	private static func installedSDKs(swiftBin: String) -> [String] {
		guard let listing = try? run(swiftBin, ["sdk", "list"]) else { return [] }
		return listing
			.split(whereSeparator: { $0.isNewline })
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty && !$0.contains(" ") }
	}

	/// version-aware comparison of sdk ids (`swift-6.10…` beats `swift-6.4…`).
	private static func isNewer(_ lhs: String, than rhs: String) -> Bool {
		let left = versionComponents(of: lhs)
		let right = versionComponents(of: rhs)
		for index in 0..<max(left.count, right.count) {
			let l = index < left.count ? left[index] : 0
			let r = index < right.count ? right[index] : 0
			if l != r { return l > r }
		}
		return lhs > rhs
	}

	private static func versionComponents(of sdkID: String) -> [Int] {
		var components: [Int] = []
		var current = ""
		for character in sdkID {
			if character.isNumber {
				current.append(character)
			} else if !current.isEmpty {
				components.append(Int(current) ?? 0)
				current = ""
			}
		}
		if !current.isEmpty { components.append(Int(current) ?? 0) }
		return components
	}

	private static func pathComponent(_ sdk: String) -> String {
		sdk.map { $0 == "/" || $0 == " " ? "_" : String($0) }.joined()
	}

	// MARK: - manifest

	private static let manifestSchema = 2

	private struct ManifestEntry {
		let name: String
		let product: String
		let artifact: String
		let bytes: Int
		let sha256: String
		let gzip: String
		let gzipBytes: Int
		let gzipSha256: String
		let exports: [String]
		let sdk: String
		let stripped: Bool

		var json: [String: Any] {
			[
				"name": name,
				"product": product,
				"artifact": artifact,
				"bytes": bytes,
				"sha256": sha256,
				"gzip": gzip,
				"gzipBytes": gzipBytes,
				"gzipSha256": gzipSha256,
				"exports": exports,
				"sdk": sdk,
				"stripped": stripped,
			]
		}
	}

	/// one bundle product's record: the island entry's fields plus the member names
	/// the bundle's declared islands list names (the runtime `webui_bundle_info` is
	/// emitted from the same list, so it equals them).
	private struct BundleEntry {
		let name: String
		let product: String
		let artifact: String
		let bytes: Int
		let sha256: String
		let gzip: String
		let gzipBytes: Int
		let gzipSha256: String
		let exports: [String]
		let sdk: String
		let stripped: Bool
		let members: [String]

		var json: [String: Any] {
			[
				"name": name,
				"product": product,
				"artifact": artifact,
				"bytes": bytes,
				"sha256": sha256,
				"gzip": gzip,
				"gzipBytes": gzipBytes,
				"gzipSha256": gzipSha256,
				"exports": exports,
				"sdk": sdk,
				"stripped": stripped,
				"members": members,
			]
		}
	}

	/// `.build/wasm-islands/IslandsManifest.json`. `merge` keeps the entries of products
	/// this run did not build (a single-product dev loop); an `--all` run replaces the
	/// set, so a removed island or bundle leaves no stale entry. both kinds sort by
	/// `name`, then `product`, so the same inputs produce the same bytes.
	private static func writeManifest(
		_ builtIslands: [ManifestEntry],
		bundles builtBundles: [BundleEntry],
		merge: Bool,
		packageDir: String,
		sdk: String
	) throws -> String {
		let path = packageDir + "/.build/wasm-islands/IslandsManifest.json"
		var islands: [[String: Any]] = []
		var bundles: [[String: Any]] = []
		if merge, let data = FileManager.default.contents(atPath: path) {
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
			let existingIslands = root?["islands"] as? [[String: Any]] ?? []
			let existingBundles = root?["bundles"] as? [[String: Any]] ?? []
			let replacedIslands = Set(builtIslands.map(\.product))
			let replacedBundles = Set(builtBundles.map(\.product))
			islands = existingIslands.filter { entry in
				guard let product = entry["product"] as? String else { return false }
				return !replacedIslands.contains(product)
			}
			bundles = existingBundles.filter { entry in
				guard let product = entry["product"] as? String else { return false }
				return !replacedBundles.contains(product)
			}
		}
		islands.append(contentsOf: builtIslands.map(\.json))
		bundles.append(contentsOf: builtBundles.map(\.json))
		// the shadow filter (C4-G): a standalone `islands[]` entry whose `name` a
		// bundle member owns is dropped — the bundle member wins the name and the
		// route. the reader enforces one name → one route across
		// `islands ∪ bundles[].members`, so a bundle whose members reuse an
		// island's name (the smoke bundle's counter/width-probe/validate) shadows
		// those standalone rows. the filter runs on the assembled arrays — after a
		// single-product merge as well — so `--product WebUICounterIsland` cannot
		// re-add a shadowed name while the bundle entry exists. `--all` still
		// builds and audits every island product (the artifact stays on disk and
		// the anatomy pins hold); only the manifest row is omitted. the reader
		// stays strict: a hand-written manifest carrying both still refuses.
		islands = Self.shadowedIslands(islands, bundles: bundles)
		// WA-HR3 L2: refuse an island/bundle name collision at write time rather than
		// writing a manifest the reader's one-name-one-route rule refuses at load (a
		// single-product merge can reintroduce a colliding name).
		try Self.rejectNameCollisions(islands: islands, bundles: bundles, path: path)
		func sortKey(_ entry: [String: Any]) -> (String, String) {
			(entry["name"] as? String ?? "", entry["product"] as? String ?? "")
		}
		islands.sort { sortKey($0) < sortKey($1) }
		bundles.sort { sortKey($0) < sortKey($1) }
		let root: [String: Any] = [
			"schema": manifestSchema,
			"sdk": sdk,
			"islands": islands,
			"bundles": bundles,
		]
		guard JSONSerialization.isValidJSONObject(root),
		      let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
		      var text = String(data: data, encoding: .utf8)
		else {
			throw WebUIIslandError.manifestFailed("could not encode \(path)")
		}
		// Foundation escapes `/` as `\/`; every path here is package-relative, and
		// the escaping only makes the file harder to read. no string value in the
		// manifest can contain a literal backslash, so the rewrite is lossless.
		text = text.replacingOccurrences(of: "\\/", with: "/")
		// json has no trailing newline; a file that ends with one diffs cleanly.
		if !text.hasSuffix("\n") { text.append("\n") }
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: path).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		try text.write(toFile: path, atomically: true, encoding: .utf8)
		return path
	}

	/// the shadow resolution's writer half (C4-G): drop every standalone `islands[]`
	/// entry whose `name` is a member name of any `bundles[]` entry. the bundle member
	/// owns the name and the route; the reader `IslandsManifest.load` stays strict (a
	/// hand-written manifest carrying both still refuses). an entry with no readable
	/// `name` is kept — it cannot shadow and the reader refuses it by its own rules.
	private static func shadowedIslands(
		_ islands: [[String: Any]],
		bundles: [[String: Any]]
	) -> [[String: Any]] {
		var memberNames: Set<String> = []
		for bundle in bundles {
			for member in bundle["members"] as? [String] ?? [] {
				memberNames.insert(member)
			}
		}
		guard !memberNames.isEmpty else { return islands }
		return islands.filter { entry in
			guard let name = entry["name"] as? String else { return true }
			return !memberNames.contains(name)
		}
	}

	/// the reader's owner map (`IslandsManifest.load`) applied on the write side: a
	/// repeated island name, a bundle name repeating an island or another bundle, and a
	/// member name repeating another owner's name (a member may equal its own bundle's
	/// name) are all refused before the manifest is written (WA-HR3 L2).
	private static func rejectNameCollisions(
		islands: [[String: Any]],
		bundles: [[String: Any]],
		path: String
	) throws {
		var owner: [String: String] = [:]
		for entry in islands {
			guard let name = entry["name"] as? String, !name.isEmpty else { continue }
			if let previous = owner[name] {
				throw WebUIIslandError.manifestFailed(
					"island name '\(name)' repeats — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
				)
			}
			owner[name] = "island \(name)"
		}
		var bundleNames: Set<String> = []
		for entry in bundles {
			guard let name = entry["name"] as? String, !name.isEmpty else { continue }
			let bundleOwner = "bundle \(name)"
			guard bundleNames.insert(name).inserted else {
				throw WebUIIslandError.manifestFailed(
					"bundle name '\(name)' repeats — every name owns one route — manifest not written to \(path)"
				)
			}
			if let previous = owner[name], previous != bundleOwner {
				throw WebUIIslandError.manifestFailed(
					"bundle name '\(name)' repeats an island name — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
				)
			}
			owner[name] = bundleOwner
			for member in entry["members"] as? [String] ?? [] {
				if let previous = owner[member], previous != bundleOwner {
					throw WebUIIslandError.manifestFailed(
						"bundle member '\(member)' in bundle \(name) repeats a name — every name owns one route (already declared by \(previous)) — manifest not written to \(path)"
					)
				}
				owner[member] = bundleOwner
			}
		}
	}

	private static func packageRelative(_ path: String, packageDir: String) -> String {
		let root = packageDir.hasSuffix("/") ? packageDir : packageDir + "/"
		return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
	}

	/// `WebUIWidthProbeIsland` → `width-probe`, `WebUISmokeBundle` → `smoke`. the wire
	/// is locked at 5 exports, so the plugin cannot read `Island.name` out of a binary;
	/// the product name is the only stable input. `--product X=name` overrides it.
	private static func derivedName(for product: String, suffix: String) -> String {
		var base = product
		if base.hasPrefix("WebUI") { base.removeFirst("WebUI".count) }
		if base.hasSuffix(suffix) { base.removeLast(suffix.count) }
		guard !base.isEmpty else { return product.lowercased() }
		let characters = Array(base)
		var output = ""
		for (index, character) in characters.enumerated() {
			if character.isUppercase, index > 0 {
				let previous = characters[index - 1]
				let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
				if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
					output.append("-")
				}
			}
			output.append(character.lowercased())
		}
		return output
	}

	private static func capabilityName(for product: String) -> String {
		derivedName(for: product, suffix: "Island")
	}

	private static func bundleName(for product: String) -> String {
		derivedName(for: product, suffix: "Bundle")
	}

	/// a name the embedded table can address as one route segment — the reader's
	/// `WebUIIslandAssetsBuilder.isRouteSegment` rule (`[a-z0-9-]+`, non-empty). the
	/// writer refuses an override the reader would refuse at load (WA-HR3 L2).
	private static func isRouteSegment(_ name: String) -> Bool {
		guard !name.isEmpty else { return false }
		return name.allSatisfy { character in
			character.isLowercase || character.isNumber || character == "-"
		}
	}

	// MARK: - gzip

	/// run the tool's gzip mode and read back the digests it printed. the tool owns the
	/// hasher (`RAW_sha256`) and the compressor (`WebUIBuild.gzip`), so the plugin never
	/// grows a second implementation of either.
	private static func gzip(
		tool: URL,
		source: String,
		destination: String
	) throws -> (bytes: Int, sha256: String, gzipBytes: Int, gzipSha256: String) {
		let process = Process()
		process.executableURL = tool
		process.arguments = ["wasm", "--gzip-input", source, "--gzip-output", destination]
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		// drain before waiting: the same inverted-pipe pattern as the
		// cross-build and the symbol audit — reading first is correct for any
		// child output size, and is what keeps a large one from deadlocking.
		let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
		process.waitUntilExit()
		guard process.terminationStatus == 0 else {
			print(output)
			throw WebUIIslandError.gzipFailed(destination)
		}
		var fields: [String: String] = [:]
		for token in output.split(whereSeparator: { $0.isWhitespace }) {
			guard let separator = token.firstIndex(of: "=") else { continue }
			fields[String(token[token.startIndex..<separator])] = String(token[token.index(after: separator)...])
		}
		guard let bytes = fields["bytes"].flatMap(Int.init),
		      let gzipBytes = fields["gzipBytes"].flatMap(Int.init),
		      let sha256 = fields["sha256"], sha256.count == 64,
		      let gzipSha256 = fields["gzipSha256"], gzipSha256.count == 64
		else {
			print(output)
			throw WebUIIslandError.gzipFailed(destination)
		}
		return (bytes, sha256, gzipBytes, gzipSha256)
	}

	// MARK: - embedded diagnostics
	//
	// a failed cross-build prints the compiler's own errors, then a hint for every
	// embedded-sdk signature that actually matched — never a generic "not
	// embedded-clean" line. the patterns are the compiler's diagnostic text
	// (`swift-frontend`'s own strings for the semantic ones, measured output for the
	// stdlib ones), so a hint fires only when its cause is present.

	private struct EmbeddedHint {
		let needs: [String]
		let fix: String
	}

	private static let embeddedHints: [EmbeddedHint] = [
		EmbeddedHint(
			needs: ["dynamic cast"],
			fix: "`as?`/`as!` needs runtime casting metadata embedded Swift does not ship — dispatch statically (a protocol requirement, or a `#if hasFeature(Embedded)` fallback) instead of casting."
		),
		EmbeddedHint(
			needs: ["key path"],
			fix: "key path literals are unavailable — write the closure: `map(\\.field)` → `map { $0.field }`, `sorted(by: \\.x)` → `sorted { $0.x < $1.x }`."
		),
		EmbeddedHint(
			needs: ["cannot use generic", "Embedded Swift"],
			fix: "a generic cannot be specialized through an existential here — take the concrete type, or keep the `[any …]` overload host-only behind `#if !hasFeature(Embedded)`."
		),
		EmbeddedHint(
			needs: ["has no member 'firstRange'"],
			fix: "embedded `String` has no `firstRange(of:)` — scan `utf8` (or compare scalars) instead; the island leaf is scalar-clean on purpose."
		),
		EmbeddedHint(
			needs: ["has no member 'contains'"],
			fix: "embedded `String` has no `contains(_:)` taking a string — search `utf8` for the byte sequence, or use `contains(where:)` over elements."
		),
		EmbeddedHint(
			needs: ["expected argument type 'String.Element'"],
			fix: "`String.contains(_:)` only takes a `Character` here, not a `String` — pass `\"x\"` as a `Character` or scan `utf8` for a multi-byte needle."
		),
		EmbeddedHint(
			needs: ["unavailable in embedded Swift"],
			fix: "that stdlib symbol is marked `@_unavailableInEmbedded` (`Codable`/`Decodable`/`Encodable`, `String(describing:)`, reflection) — use `@IslandPayload` with `IslandWriter`/`IslandReader` for payloads, hand-written formatting for strings, and `#if !hasFeature(Embedded)` around host-only conformances."
		),
		EmbeddedHint(
			needs: ["untyped throws performs heap allocation"],
			fix: "untyped `throws` boxes `any Error` on every throw — use typed throws (`throws(MyError)`) or return a result value across the island boundary."
		),
	]

	/// print one hint per matched signature, quoting the compiler's own `file:line:col`
	/// line so the fix points at the code the compiler named.
	private static func printEmbeddedHints(in output: String) {
		let lines = output.split(whereSeparator: { $0.isNewline }).map(String.init)
		let errors = lines.filter { $0.contains("error:") }
		var printed = 0
		for hint in embeddedHints {
			guard let line = errors.first(where: { candidate in
				hint.needs.allSatisfy { candidate.contains($0) }
			}) else { continue }
			print("WebUIIsland: hint — \(line.trimmingCharacters(in: .whitespaces))")
			print("WebUIIsland:   fix: \(hint.fix)")
			printed += 1
		}
		if printed > 0 {
			print("WebUIIsland: \(printed) embedded-swift hint(s); the island leaf (`WebUIWire`) is the reference for what compiles there")
		}
	}

	// MARK: - artifact contract
	//
	// "island" is a build property, not a naming convention. the artifact may
	// define only its own capability's code plus the shared wire/runtime/leaf,
	// and it may export only the wire's entry points plus what its own sources
	// declare. both expectations are derived from the manifest and the sources —
	// no per-product allowlist to maintain — so a new capability is covered the
	// moment it exists, and a leaked one fails the build that produced it.

	/// every target whose name ends in `Island` and that builds an executable —
	/// the same filter the graph audit uses, plus the kind a buildable product needs.
	private static func islandProducts(in package: Package) -> [String] {
		package.targets
			.filter { $0.name.hasSuffix("Island") }
			.filter { target in
				guard let source = target as? SwiftSourceModuleTarget else { return false }
				return source.kind == .executable
			}
			.map(\.name)
			.sorted()
	}

	/// every target whose name ends in `Bundle` and that builds an executable — the
	/// bundle pass, parallel to ``islandProducts(in:)``.
	private static func bundleProducts(in package: Package) -> [String] {
		package.targets
			.filter { $0.name.hasSuffix("Bundle") }
			.filter { target in
				guard let source = target as? SwiftSourceModuleTarget else { return false }
				return source.kind == .executable
			}
			.map(\.name)
			.sorted()
	}

	/// a product target is either an island or a bundle: the set the graph and symbol
	/// audits treat as an owner (and never as a capability module).
	private static func isProductTargetName(_ name: String) -> Bool {
		name.hasSuffix("Island") || name.hasSuffix("Bundle")
	}

	private func auditSymbols(
		artifact: String,
		product: String,
		swiftBin: String,
		context: PluginContext,
		shared: Set<String>
	) throws {
		let forbidden = Self.foreignCapabilityModules(product: product, package: context.package, shared: shared)
		guard !forbidden.isEmpty else {
			print("WebUIIsland: symbol audit: no other island or bundle product, nothing foreign to check")
			return
		}
		guard let nm = Self.llvmNM(swiftBin: swiftBin) else {
			print("WebUIIsland: symbol audit SKIPPED (no llvm-nm; set WEBUI_LLVM_NM)")
			return
		}
		let listing = try Self.run(nm, ["--defined-only", artifact])
		var defined = 0
		var foreign: [(module: String, symbol: String)] = []
		for line in listing.split(separator: "\n") {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			defined += 1
			let symbol = String(parts[2])
			guard let module = Self.moduleName(of: symbol), forbidden.contains(module) else { continue }
			foreign.append((module, symbol))
		}
		guard foreign.isEmpty else {
			for entry in foreign.prefix(8) {
				print("  foreign: \(entry.module)  \(entry.symbol)")
			}
			let modules = Set(foreign.map(\.module)).sorted()
			print("WebUIIsland: symbol audit FAILED — '\(product)' carries \(foreign.count) symbol(s) from \(modules)")
			throw WebUIIslandError.artifactViolation("\(product) carries foreign capability symbols: \(modules)")
		}
		print("WebUIIsland: symbol audit: \(defined) defined, 0 foreign (forbidden: \(forbidden.sorted()))")
	}

	/// the lean-symbol audit (C0-B, C1-D): the rule table lives in
	/// `WebUIBuild/LeanSymbolAudit.swift` and is applied by
	/// `WebUITool wasm --lean-audit`. runs on the unstripped artifact in the
	/// same window as ``auditSymbols`` because only the name section carries
	/// symbol names. an enforced hit prints `lean-symbol violation: <symbol>
	/// (module <module>) in <product>` — or `(rule unicode-table)` for the
	/// conditional unicode-table row — and fails this product's build; a
	/// deferred hit prints `lean-symbol pending (<owner>): <symbol> in
	/// <product>` and does not fail yet.
	///
	/// the unicode-free opt-in (C1-C) is one gate with this audit (C1-D):
	/// `unicodeFree` passes `--unicode-free` to the tool so the conditional
	/// `unicode-table` row runs for an opted-in product only. the fail-closed
	/// guarantees of the old separate step stay — a product opted in with a
	/// missing `llvm-nm` or an empty name listing fails naming the product
	/// instead of taking the SKIPPED path, which is reserved for products
	/// that did not opt in.
	///
	/// the table is 26 rows (25 host-only + the conditional `unicode-table`
	/// row). the plugin mirrors both halves — ``leanHostOnlyRules`` for the
	/// host-only rows and ``unicodeFreeForbiddenPrefixes``/``Substrings`` for the
	/// conditional one — so a symbol either mirror forbids fails closed naming the
	/// product even when the invoked `WebUITool` skipped the row (C6-B).
	private func auditLeanSymbols(
		artifact: String,
		product: String,
		swiftBin: String,
		context: PluginContext,
		unicodeFree: Bool
	) throws {
		guard let nm = Self.llvmNM(swiftBin: swiftBin) else {
			guard unicodeFree else {
				print("WebUIIsland: lean-symbol audit SKIPPED (no llvm-nm; set WEBUI_LLVM_NM)")
				return
			}
			print("WebUIIsland: lean-symbol audit FAILED for \(product): no llvm-nm to read the name section (set WEBUI_LLVM_NM)")
			throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): no llvm-nm (set WEBUI_LLVM_NM)")
		}
		let listing = try Self.run(nm, ["--defined-only", artifact])
		if unicodeFree {
			// fail closed: an opted-in product whose name section reads empty has
			// nothing to audit, so it fails rather than passing on zero symbols.
			let listed = listing.split(whereSeparator: { $0.isNewline }).filter {
				$0.split(separator: " ", omittingEmptySubsequences: true).count == 3
			}
			guard !listed.isEmpty else {
				print("WebUIIsland: lean-symbol audit FAILED for \(product): llvm-nm reported no symbols")
				throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): llvm-nm reported no symbols")
			}
		}
		let tool = try context.tool(named: "WebUITool")
		let audit = Process()
		audit.executableURL = tool.url
		audit.arguments = ["wasm", "--lean-audit", "--symbols", "-", "--product", product]
		if unicodeFree {
			audit.arguments?.append("--unicode-free")
		}
		let inPipe = Pipe()
		let outPipe = Pipe()
		audit.standardInput = inPipe
		audit.standardOutput = outPipe
		audit.standardError = outPipe
		try audit.run()
		// feed the nm listing on stdin (`--symbols -`), then drain the output
		// before waiting so neither pipe buffer can deadlock the audit.
		if let payload = listing.data(using: .utf8) {
			try? inPipe.fileHandleForWriting.write(contentsOf: payload)
		}
		try? inPipe.fileHandleForWriting.close()
		let data = outPipe.fileHandleForReading.readDataToEndOfFile()
		audit.waitUntilExit()
		let output = String(data: data, encoding: .utf8) ?? ""
		if !output.isEmpty {
			print(output.hasSuffix("\n") ? String(output.dropLast()) : output)
		}
		guard audit.terminationStatus == 0 else {
			if unicodeFree {
				if output.contains("(rule unicode-table)") {
					print("WebUIIsland: remedy — the island-reachable closure still references String ==/hash/switch, Dictionary<String, _>, Character/scalar properties, or String.count; make the graph byte-clean per ISLANDS §9 (the unicode-free opt-in subsection).")
				}
				print("WebUIIsland: lean-symbol audit FAILED — '\(product)' carries host-only or unicode-table symbols (see violations above)")
				throw WebUIIslandError.artifactViolation("\(product) carries host-only or unicode-table lean symbols")
			}
			print("WebUIIsland: lean-symbol audit FAILED — '\(product)' carries host-only symbols (see violations above)")
			throw WebUIIslandError.artifactViolation("\(product) carries host-only lean symbols")
		}
		// a `WebUITool` built before the `--unicode-free` door existed ignores the
		// flag and passes an opted-in product unaudited. the pinned mirror is the
		// plugin-side cross-check: a symbol the mirror forbids fails closed naming
		// the product and the symbol instead of shipping.
		if unicodeFree {
			let missed = Self.unicodeTableViolations(in: listing)
			guard missed.isEmpty else {
				print("WebUIIsland: lean-symbol audit FAILED for \(product): \(missed.count) unicode-table symbol(s) (the audit tool skipped the unicode-table rule)")
				for symbol in missed.prefix(8) {
					print("  unicode-table: \(symbol)")
				}
				throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): \(missed.count) unicode-table symbol(s)")
			}
		}
		// the 25 host-only rows are mirrored too (C6-B): a `WebUITool` built before
		// a row existed would skip it, so the pinned mirror fails a host-only symbol
		// the tool let through instead of shipping it. measured zero in every
		// unstripped artifact at HEAD d63cb23.
		let missedHostOnly = Self.leanHostOnlyViolations(in: listing)
		guard missedHostOnly.isEmpty else {
			print("WebUIIsland: lean-symbol audit FAILED for \(product): \(missedHostOnly.count) host-only symbol(s) (the audit tool skipped a host-only rule)")
			for symbol in missedHostOnly.prefix(8) {
				print("  host-only: \(symbol)")
			}
			throw WebUIIslandError.artifactViolation("lean-symbol audit FAILED for \(product): \(missedHostOnly.count) host-only symbol(s)")
		}
	}

	/// the unicode-table symbol families (C1-C). a command plugin cannot import
	/// the `WebUIBuild` library: `IslandUnicodeAudit` is the single oracle and
	/// the `unicode-table` rule row carries its arrays, applied by
	/// `WebUITool wasm --lean-audit --unicode-free`. this mirror stays pinned
	/// byte-for-byte against the helper by `IslandUnicodeOptInTests` and is the
	/// plugin-side cross-check that fails an opted-in product when the tool
	/// skipped the conditional row.
	private static let unicodeFreeForbiddenPrefixes: [String] = [
		"_swift_stdlib_",
		"$es32_swift_stdlib_",
	]

	private static let unicodeFreeForbiddenSubstrings: [String] = [
		"stringCompareSlow",
		"normalizedHash",
		"hasNormalizationBoundary",
	]

	/// whether one `llvm-nm` symbol names a unicode table: the same predicate as
	/// `IslandUnicodeAudit.isViolation`. a defined GOT stub is printed as
	/// `GOT.data.internal.<symbol>`; the wrapper is stripped before matching.
	private static func isUnicodeTableSymbol(_ symbol: String) -> Bool {
		var name = symbol
		let wrapper = "GOT.data.internal."
		if name.hasPrefix(wrapper) { name.removeFirst(wrapper.count) }
		if unicodeFreeForbiddenPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
		return unicodeFreeForbiddenSubstrings.contains(where: { name.contains($0) })
	}

	/// the unicode-table symbols in one `llvm-nm --defined-only` listing,
	/// deduplicated and sorted (the plugin-side mirror of the tool's rule).
	private static func unicodeTableViolations(in listing: String) -> [String] {
		var hits: Set<String> = []
		for line in listing.split(whereSeparator: { $0.isNewline }) {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			let symbol = String(parts[2])
			if Self.isUnicodeTableSymbol(symbol) { hits.insert(symbol) }
		}
		return hits.sorted()
	}

	// MARK: the host-only lean-rule mirror (C6-B)

	/// one host-only lean-symbol row mirrored from `WebUIBuild/LeanSymbolAudit.swift`:
	/// the rule name (for the same-module abbreviation) and its mangled nominal-type
	/// prefix.
	private struct LeanHostOnlyRule {
		let name: String
		let prefix: String
	}

	/// the 25 host-only rows of the lean-symbol table (C6-B closed the C2-F table
	/// gaps: `CascadeLayer` and `ClassNameAudit`, both measured zero in every
	/// unstripped artifact at HEAD d63cb23). a command plugin cannot import
	/// `WebUIBuild`, so the table is mirrored here and pinned byte-for-byte against
	/// `LeanSymbolAuditReport.rules` by `IslandUnicodeOptInTests`; it is the
	/// plugin-side cross-check that fails a symbol the invoked `WebUITool` skipped.
	/// the module is not carried — the match runs on the token below the `$e` head,
	/// so the WebUIServer row (`DocumentAttributes`) matches like the WebUIWire rows.
	private static let leanHostOnlyRules: [LeanHostOnlyRule] = [
		LeanHostOnlyRule(name: "DiffExclusion", prefix: "$e9WebUIWire13DiffExclusion"),
		LeanHostOnlyRule(name: "StyleCompiler", prefix: "$e9WebUIWire13StyleCompiler"),
		LeanHostOnlyRule(name: "ProseGuard", prefix: "$e9WebUIWire10ProseGuard"),
		LeanHostOnlyRule(name: "DocumentAttributes", prefix: "$e11WebUIServer18DocumentAttributes"),
		LeanHostOnlyRule(name: "FragmentOp", prefix: "$e9WebUIWire10FragmentOp"),
		LeanHostOnlyRule(name: "FragmentUpdate", prefix: "$e9WebUIWire14FragmentUpdate"),
		LeanHostOnlyRule(name: "WSIncoming", prefix: "$e9WebUIWire10WSIncoming"),
		LeanHostOnlyRule(name: "WSOutgoing", prefix: "$e9WebUIWire10WSOutgoing"),
		LeanHostOnlyRule(name: "WSMessageError", prefix: "$e9WebUIWire14WSMessageError"),
		LeanHostOnlyRule(name: "Keymap", prefix: "$e9WebUIWire6Keymap"),
		LeanHostOnlyRule(name: "RawRenderSite", prefix: "$e9WebUIWire13RawRenderSite"),
		LeanHostOnlyRule(name: "CSSRule", prefix: "$e9WebUIWire7CSSRule"),
		LeanHostOnlyRule(name: "CSSRuleBuilder", prefix: "$e9WebUIWire14CSSRuleBuilder"),
		LeanHostOnlyRule(name: "StyleDecl", prefix: "$e9WebUIWire9StyleDecl"),
		LeanHostOnlyRule(name: "CSSProperty", prefix: "$e9WebUIWire11CSSProperty"),
		LeanHostOnlyRule(name: "DocumentManifest", prefix: "$e9WebUIWire16DocumentManifest"),
		LeanHostOnlyRule(name: "IslandDescriptor", prefix: "$e9WebUIWire16IslandDescriptor"),
		LeanHostOnlyRule(name: "parseOpeningTag", prefix: "$e9WebUIWire15parseOpeningTag"),
		LeanHostOnlyRule(name: "parseAttributeString", prefix: "$e9WebUIWire20parseAttributeString"),
		LeanHostOnlyRule(name: "serializeAttr", prefix: "$e9WebUIWire13serializeAttr"),
		LeanHostOnlyRule(name: "mergedAttributeText", prefix: "$e9WebUIWire19mergedAttributeText"),
		LeanHostOnlyRule(name: "trimmingHTMLWhitespace", prefix: "$e9WebUIWire22trimmingHTMLWhitespace"),
		LeanHostOnlyRule(name: "writeMergedAttributes", prefix: "$e9WebUIWire10HTMLBufferV21writeMergedAttributes"),
		LeanHostOnlyRule(name: "CascadeLayer", prefix: "$e9WebUIWire12CascadeLayer"),
		LeanHostOnlyRule(name: "ClassNameAudit", prefix: "$e9WebUIWire14ClassNameAudit"),
	]

	/// whether one `llvm-nm` symbol names a host-only lean type: the same
	/// predicate as `LeanSymbolRule.matches` for a mangled-type row — the
	/// module-qualified token anywhere in the symbol (a merged or specialized name
	/// spells it mid-symbol, the C1-B ProseGuard lesson), or the same-module
	/// abbreviation `AA<len><name>` a wire function's signature spells.
	private static func isLeanHostOnlySymbol(_ symbol: String) -> Bool {
		for rule in leanHostOnlyRules {
			let token = rule.prefix.hasPrefix("$e") ? String(rule.prefix.dropFirst(2)) : rule.prefix
			if symbol.contains(token) { return true }
			if symbol.contains("AA\(rule.name.count)\(rule.name)") { return true }
		}
		return false
	}

	/// the host-only lean symbols in one `llvm-nm --defined-only` listing,
	/// deduplicated and sorted (the plugin-side mirror of the enforced host-only
	/// rows).
	private static func leanHostOnlyViolations(in listing: String) -> [String] {
		var hits: Set<String> = []
		for line in listing.split(whereSeparator: { $0.isNewline }) {
			let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
			guard parts.count == 3 else { continue }
			let symbol = String(parts[2])
			if Self.isLeanHostOnlySymbol(symbol) { hits.insert(symbol) }
		}
		return hits.sorted()
	}

	/// the wire's canonical entry points. the gate ships with the framework, so it
	/// carries them; in-package it also cross-checks the runtime's `@_expose` set
	/// against this list, so the two can never drift apart silently.
	///
	/// five symbols, one set, no per-product branching: `webui_dispatch_event`
	/// is exported by every artifact and returns `0` on a static island (no
	/// reducer installed), which the engine treats exactly like a missing
	/// export. the alternative — a per-product export surface — would put a
	/// static artifact one symbol away from an interactive one for no benefit.
	private static let wireExports: Set<String> = [
		"webui_input_ptr", "webui_frame_ptr", "webui_frame_len", "webui_render_region",
		"webui_dispatch_event",
	]

	/// the bundle-only export: a `WEBUI_BUNDLE` artifact (`IslandEntry.run(Bundle)`)
	/// compiles `webui_bundle_info` beside the wire set; a plain island never does
	/// (the artifact check below still refuses it on an island). the source scan is
	/// `#if`-blind, so the runtime cross-check expects `wireExports ∪ bundleExports`.
	private static let bundleExports: Set<String> = [
		"webui_bundle_info",
	]

	/// the client ABI's entry points (`D5`): exported only by an artifact whose
	/// product declares capabilities, because `IslandEntry` compiles them behind
	/// `WEBUI_CLIENT_ABI` — which this verb defines exactly for that product.
	///
	/// `webui_alloc_table` is the audit door beside the six: its address is the
	/// `(u32 count, u32 offset, u32 length)` table a host reads to see what the
	/// module still holds. `webui_worker_exec` is the generic compute entry, and
	/// it is gated a second time on `WEBUI_CLIENT_WORKER` — only a `.worker`
	/// grant compiles it, so ``abiSurface(for:)`` is what an artifact must match.
	private static let abiExports: Set<String> = [
		"webui_alloc", "webui_free", "webui_boot", "webui_frame", "webui_event",
		"webui_pump", "webui_alloc_table", "webui_worker_exec",
	]

	/// the ABI doors an artifact with `capabilities` must export:
	/// ``abiExports``, minus `webui_worker_exec` unless the grant names
	/// `.worker`. the source scan sees all eight declarations regardless of
	/// their `#if`, so the artifact check is the one that has to be conditional.
	private static func abiSurface(for capabilities: Set<String>) -> Set<String> {
		capabilities.contains("worker")
			? Self.abiExports
			: Self.abiExports.subtracting(["webui_worker_exec"])
	}

	/// the `@_expose` names a *capability* island declares on top of the
	/// canonical set: exactly none.
	///
	/// the expected export surface is the wire set (5) or the wire ∪ ABI set
	/// (7, plus `webui_worker_exec` when `.worker` is granted). a product that
	/// adds its own name — `webui_editor_call`, `webui_sheet_call`, the
	/// `webui_worker_pump`/`webui_worker_result` pair — is a per-app door the
	/// grant cannot audit, so it fails the cross-build naming the extra
	/// symbol. `memory` and `_start` are the wasm/wasi baseline, not
	/// declarations.
	///
	/// a static island (an empty grant) is not covered: it names no host door,
	/// so the reference product's own export survives.
	private static func customExports(productExposed: Set<String>, canonical: Set<String>) -> [String] {
		productExposed.subtracting(canonical).subtracting(["memory", "_start"]).sorted()
	}

	/// returns the artifact's full export surface, sorted — the manifest's `exports`.
	///
	/// three artifact shapes are legal, and each has its own required surface:
	///
	/// - an *island* artifact (its closure links `WebUIClientRuntime`) exports the
	///   five-export wire, plus the seven-export ABI only when the product
	///   declares a capability;
	/// - a *bundle* artifact is island-shaped and exports the wire, the ABI when its
	///   union grant is non-empty, and `webui_bundle_info` — exactly;
	/// - a *kernel* artifact (leaf-only, no island runtime) exports the seven
	///   ABI doors and nothing else, so it must declare at least one capability.
	///
	/// the split is what lets a workspace kernel stay under the size ceiling: the
	/// island runtime's five exports are roots that keep the json envelope, the
	/// utf-8 scanner and the action vocabulary alive.
	private func auditExports(
		artifact: String,
		product: String,
		capabilities: Set<String>,
		isBundle: Bool,
		context: PluginContext,
		shared: Set<String>
	) throws -> [String] {
		let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: artifact)))
		let exported = Set(try Self.exportNames(bytes))
		// the runtime declares the wire set; the leaf declares the ABI set. each
		// is cross-checked against its target's `@_expose` names, so the two
		// cannot drift apart silently.
		let runtimeExposed = Set(Self.exposedNames(in: context.package, target: "WebUIClientRuntime"))
		let declaredRuntime = Self.wireExports.union(Self.bundleExports)
		if !runtimeExposed.isEmpty, runtimeExposed != declaredRuntime {
			let drift = runtimeExposed.symmetricDifference(declaredRuntime).sorted()
			print("WebUIIsland: export audit: wire contract drifted \(drift)")
			throw WebUIIslandError.artifactViolation("WebUIClientRuntime exports \(drift) beyond the canonical wire set")
		}
		let leafExposed = Set(Self.exposedNames(in: context.package, target: "WebUIWire"))
		if !leafExposed.isEmpty, leafExposed != Self.abiExports {
			let drift = leafExposed.symmetricDifference(Self.abiExports).sorted()
			print("WebUIIsland: export audit: client ABI drifted \(drift)")
			throw WebUIIslandError.artifactViolation("WebUIWire exports \(drift) beyond the canonical ABI set")
		}
		// the product's own `@_expose` names. a *capability* island may add
		// none: its export surface is exactly the canonical wire ∪ ABI set, so
		// no product can smuggle a per-app door (`webui_editor_call`,
		// `webui_sheet_call`, …) past the grant audit. a static island (an empty
		// grant) keeps the reference product's extra export — the validate
		// island's `webui_validate` — because it names no host door at all.
		let productExposed = Set(Self.exposedNames(in: context.package, target: product))

		// was: byName from context.package.targets; closure(of: product, in: byName); shape.contains("WebUIClientRuntime")
		let isIslandArtifact = Self.rootTarget(named: product, in: context.package)
			.map { Self.moduleClosure(of: $0).contains("WebUIClientRuntime") } ?? false

		let required: Set<String>
		if isBundle {
			// a bundle is always island-shaped (it links the runtime) and always
			// carries `webui_bundle_info`: wire ∪ abiSurface(union grant) ∪ the
			// bundle export, exactly. no per-app `@_expose` is allowed even when
			// the union grant is empty.
			guard isIslandArtifact else {
				throw WebUIIslandError.artifactViolation(
					"\(product) links no island runtime — a bundle product must link WebUIClientRuntime"
				)
			}
			required = Self.wireExports
				.union(capabilities.isEmpty ? [] : Self.abiSurface(for: capabilities))
				.union(Self.bundleExports)
		} else if isIslandArtifact {
			required = capabilities.isEmpty
				? Self.wireExports
				: Self.wireExports.union(Self.abiSurface(for: capabilities))
		} else {
			guard !capabilities.isEmpty else {
				throw WebUIIslandError.artifactViolation(
					"\(product) links no island runtime and declares no capabilities — a kernel artifact must declare at least one host door"
				)
			}
			required = Self.abiSurface(for: capabilities)
		}
		let declared = isBundle ? required : required.union(productExposed)
		if isBundle || !capabilities.isEmpty {
			let custom = Self.customExports(productExposed: productExposed, canonical: required)
			guard custom.isEmpty else {
				print("WebUIIsland: export audit: \(product) adds \(custom)")
				if isBundle {
					throw WebUIIslandError.artifactViolation(
						"\(product) exports \(custom.joined(separator: ", ")) beyond the canonical wire ∪ ABI ∪ bundle set — a bundle may not add a per-app @_expose"
					)
				}
				throw WebUIIslandError.artifactViolation(
					"\(product) exports \(custom.joined(separator: ", ")) beyond the canonical wire ∪ ABI set — a capability island may not add a per-app @_expose"
				)
			}
		}
		// wasm always exports memory, and a wasi command module exports _start;
		// everything else must be declared in source.
		let baseline: Set<String> = ["memory", "_start"]
		let missing = declared.subtracting(exported).sorted()
		let undeclared = exported.subtracting(declared).subtracting(baseline).sorted()
		guard missing.isEmpty, undeclared.isEmpty else {
			if !missing.isEmpty { print("WebUIIsland: export audit: missing \(missing)") }
			if !undeclared.isEmpty { print("WebUIIsland: export audit: undeclared \(undeclared)") }
			let abiDrift = Set(missing).union(undeclared).intersection(Self.abiExports)
			if !abiDrift.isEmpty {
				print("WebUIIsland: export audit: the client ABI surface drifted \(abiDrift.sorted()) — the grant is \(capabilities.isEmpty ? "[]" : capabilities.sorted().joined(separator: ","))")
			}
			throw WebUIIslandError.artifactViolation("export surface of \(product) does not match its declarations")
		}
		print("WebUIIsland: export audit: \(exported.count) exports (\(exported.sorted().joined(separator: ", "))) [\(isBundle ? "bundle" : (isIslandArtifact ? "island" : "kernel")) shape]")
		return exported.sorted()
	}

	// MARK: - the name audit (bundle members)

	/// one `Island`/`InteractiveIsland`/`ClientFeature` conformance the source scan
	/// found. `name` is nil when the declaration carries no readable
	/// `static let name = "…"` literal (a computed `static var name`, or a name
	/// declared outside the body) — the audit refuses it rather than guessing.
	private struct IslandConformer {
		let typeName: String
		let path: String
		let line: Int
		let name: String?
		/// the tokens of a computed `static var name { … }` expression (e.g.
		/// `CanvaWorkspace.handle.name`); nil for a literal or a missing name. the
		/// per-island name check resolves only the `IslandHandle` indirection.
		let computedName: [String]?
		/// every protocol the declaration's conformance list names. the bundle
		/// name audit spans all three protocols; the per-island name check reads
		/// only `Island`/`InteractiveIsland` (a `ClientFeature` member has no
		/// manifest route).
		let protocols: Set<String>

		/// whether this conformer is an island declaration — the shape the
		/// per-island name check compares against the manifest name.
		var isIslandDeclaration: Bool {
			protocols.contains("Island") || protocols.contains("InteractiveIsland")
		}
	}

	/// one lexical token of a masked source file.
	private struct SourceToken {
		let text: String
		let start: Int
		let line: Int
		let depth: Int
		let isString: Bool
	}

	/// the layout whitespace the header scanner skips: space, tab, carriage return,
	/// newline. spelled through `asciiValue` so the source holds no literal tab.
	private static func isLayoutSpace(_ character: Character) -> Bool {
		character == " " || character == "\n" || character.asciiValue == 0x09 || character.asciiValue == 0x0D
	}

	/// blank comments and string interiors in a source file, preserving every
	/// character offset and newline. braces, colons and commas left in the masked
	/// text are real code, so the declaration and body scans below never trip on a
	/// comment or a string literal. quotes stay so a literal's extent is readable.
	private static func maskedStructure(_ characters: [Character]) -> [Character] {
		var out = characters
		let count = characters.count
		func mask(_ from: Int, _ to: Int) {
			var k = from
			while k < to && k < count {
				if out[k] != "\n" { out[k] = " " }
				k += 1
			}
		}
		// the index just past the closing delimiter of the string that opens at
		// `start`; a `\( … )` interpolation may nest further strings.
		func skipString(_ start: Int) -> Int {
			var i = start + 1
			if i + 2 < count, characters[i] == "\"", characters[i + 1] == "\"", characters[i + 2] == "\"" {
				i += 3
				while i + 2 < count {
					if characters[i] == "\"", characters[i + 1] == "\"", characters[i + 2] == "\"" { return i + 3 }
					i += 1
				}
				return count
			}
			while i < count {
				let c = characters[i]
				if c == "\\" {
					if i + 1 < count, characters[i + 1] == "(" {
						var depth = 1
						var j = i + 2
						while j < count, depth > 0 {
							let d = characters[j]
							if d == "(" { depth += 1 }
							else if d == ")" { depth -= 1 }
							else if d == "\"" { j = skipString(j) - 1 }
							j += 1
						}
						i = j
						continue
					}
					i += 2
					continue
				}
				if c == "\"" { return i + 1 }
				i += 1
			}
			return count
		}
		var index = 0
		while index < count {
			let c = characters[index]
			if c == "/", index + 1 < count, characters[index + 1] == "/" {
				var j = index
				while j < count, characters[j] != "\n" { j += 1 }
				mask(index, j)
				index = j
				continue
			}
			if c == "/", index + 1 < count, characters[index + 1] == "*" {
				var depth = 1
				var j = index + 2
				while j < count, depth > 0 {
					if j + 1 < count, characters[j] == "/", characters[j + 1] == "*" { depth += 1; j += 2; continue }
					if j + 1 < count, characters[j] == "*", characters[j + 1] == "/" { depth -= 1; j += 2; continue }
					j += 1
				}
				mask(index, j)
				index = j
				continue
			}
			if c == "\"" {
				let end = skipString(index)
				if end > index + 2 { mask(index + 1, end - 1) }
				index = end
				continue
			}
			index += 1
		}
		return out
	}

	/// tokenize a file over its masked structure: identifiers, single punctuation
	/// characters, `{`/`}` (with depth), and each string literal as one token. a
	/// blanked comment contributes no token at all.
	private static func sourceTokens(_ characters: [Character], structure: [Character]) -> [SourceToken] {
		var tokens: [SourceToken] = []
		var index = 0
		var depth = 0
		var line = 1
		let count = characters.count
		while index < count {
			let c = characters[index]
			if c == "\n" { line += 1; index += 1; continue }
			if Self.isLayoutSpace(c) { index += 1; continue }
			if c == "{" {
				tokens.append(SourceToken(text: "{", start: index, line: line, depth: depth, isString: false))
				depth += 1
				index += 1
				continue
			}
			if c == "}" {
				depth -= 1
				tokens.append(SourceToken(text: "}", start: index, line: line, depth: depth, isString: false))
				index += 1
				continue
			}
			if c == "\"", structure[index] == "\"" {
				var end = index + 1
				while end < count, structure[end] != "\"" { end += 1 }
				let close = min(end + 1, count)
				tokens.append(SourceToken(text: String(characters[index..<close]), start: index, line: line, depth: depth, isString: true))
				for k in index..<close where characters[k] == "\n" { line += 1 }
				index = close
				continue
			}
			if c.isLetter || c == "_" {
				var end = index + 1
				while end < count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" { end += 1 }
				tokens.append(SourceToken(text: String(characters[index..<end]), start: index, line: line, depth: depth, isString: false))
				index = end
				continue
			}
			tokens.append(SourceToken(text: String(c), start: index, line: line, depth: depth, isString: false))
			index += 1
		}
		return tokens
	}

	/// every `Island`/`InteractiveIsland`/`ClientFeature` conformance the source scan
	/// finds in one file: a `struct`/`enum`/`class`/`extension`/`actor` declaration at
	/// top level whose conformance list names one of the three protocols. the scan is
	/// lexical — masked comments/strings, brace depth — and reads the first
	/// top-level `static let name = "…"` in the declaration's body as its name.
	private static func conformers(in text: String, path: String) -> [IslandConformer] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var found: [IslandConformer] = []
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      )
			else {
				index += 1
				continue
			}
			if let conformer = parsed.conformer { found.append(conformer) }
			index = parsed.bodyCloseIndex + 1
		}
		return found
	}

	/// a declaration keyword is a head only when everything before it on its line
	/// is a modifier (or the line opens with an attribute `@…`).
	private static func isDeclarationHead(_ tokens: [SourceToken], at index: Int, modifiers: Set<String>) -> Bool {
		let line = tokens[index].line
		var head = index
		while head > 0, tokens[head - 1].line == line { head -= 1 }
		if tokens[head].text == "@" { return true }
		for k in head..<index where !modifiers.contains(tokens[k].text) { return false }
		return true
	}

	private struct ParsedDeclaration {
		let conformer: IslandConformer?
		/// the declared type's identifier and its body's token bounds — the
		/// per-island name-source scan reads the body's `static let` declarations.
		let typeName: String
		let bodyOpenIndex: Int
		let bodyCloseIndex: Int
		/// every protocol the declaration's conformance list names — the bundle
		/// declared-list scan reads `IslandBundle` and the conformer scan the
		/// island/feature protocols.
		let conformances: [String]
	}

	/// parse one declaration header (`keyword Type <generics> : conformances where … {`)
	/// out of the masked text, pair its body braces, and read the first top-level
	/// `static let name` literal inside. returns nil when the header does not open a
	/// body or cannot be read as a declaration.
	private static func parseDeclaration(
		tokens: [SourceToken],
		keywordIndex: Int,
		characters: [Character],
		structure: [Character],
		path: String
	) -> ParsedDeclaration? {
		let count = structure.count
		var cursor = tokens[keywordIndex].start + tokens[keywordIndex].text.count
		func skipSpace() {
			while cursor < count, Self.isLayoutSpace(structure[cursor]) { cursor += 1 }
		}
		func identifier() -> String? {
			skipSpace()
			guard cursor < count, structure[cursor].isLetter || structure[cursor] == "_" else { return nil }
			let start = cursor
			while cursor < count, structure[cursor].isLetter || structure[cursor].isNumber || structure[cursor] == "_" { cursor += 1 }
			return String(structure[start..<cursor])
		}
		func matches(_ keyword: String) -> Bool {
			let chars = Array(keyword)
			guard cursor + chars.count <= count else { return false }
			for offset in 0..<chars.count where structure[cursor + offset] != chars[offset] { return false }
			let after = cursor + chars.count
			if after < count, structure[after].isLetter || structure[after].isNumber || structure[after] == "_" { return false }
			return true
		}
		guard let typeName = identifier() else { return nil }
		skipSpace()
		if cursor < count, structure[cursor] == "<" {
			var depth = 0
			while cursor < count {
				if structure[cursor] == "<" { depth += 1 }
				else if structure[cursor] == ">" {
					depth -= 1
					cursor += 1
					if depth == 0 { break }
					continue
				}
				cursor += 1
			}
		}
		skipSpace()
		var conformances: [String] = []
		if cursor < count, structure[cursor] == ":" {
			cursor += 1
			let start = cursor
			var depth = 0
			while cursor < count {
				let c = structure[cursor]
				if c == "<" || c == "(" { depth += 1 }
				else if c == ">" || c == ")" { depth -= 1 }
				else if depth == 0, c == "{" || c == "\n" { break }
				else if depth == 0, c == "w", matches("where") { break }
				cursor += 1
			}
			conformances = protocolNames(in: String(structure[start..<cursor]))
			skipSpace()
		}
		// the body opens at the first `{` after the header.
		while cursor < count, structure[cursor] != "{" {
			if structure[cursor] == ";" { return nil }
			cursor += 1
		}
		guard cursor < count, structure[cursor] == "{" else { return nil }
		let bodyOpen = cursor
		var braceDepth = 0
		var close = bodyOpen
		while close < count {
			if structure[close] == "{" { braceDepth += 1 }
			else if structure[close] == "}" {
				braceDepth -= 1
				if braceDepth == 0 { break }
			}
			close += 1
		}
		guard close < count else { return nil }
		// token indices for the body: the open token is the first token at/after the
		// keyword whose start is the opening brace; the close token is the first `}`
		// at the opener's depth after it.
		var openToken = keywordIndex
		while openToken < tokens.count, tokens[openToken].start < bodyOpen { openToken += 1 }
		guard openToken < tokens.count, tokens[openToken].start == bodyOpen, tokens[openToken].text == "{" else { return nil }
		var closeToken = openToken + 1
		while closeToken < tokens.count {
			if tokens[closeToken].text == "}", tokens[closeToken].depth == tokens[openToken].depth { break }
			closeToken += 1
		}
		guard closeToken < tokens.count else { return nil }
		// the first top-level `static let name = "…"` in the body, or the
		// expression of a computed `static var name: String { … }`.
		var name: String? = nil
		var computedName: [String]? = nil
		var j = openToken + 1
		while j < closeToken {
			let t = tokens[j]
			guard t.depth == tokens[openToken].depth + 1, !t.isString, t.text == "static",
			      j + 2 < closeToken,
			      !tokens[j + 1].isString, tokens[j + 1].text == "let" || tokens[j + 1].text == "var",
			      !tokens[j + 2].isString, tokens[j + 2].text == "name"
			else {
				j += 1
				continue
			}
			if tokens[j + 1].text == "let" {
				var k = j + 3
				if k < closeToken, tokens[k].text == ":" {
					k += 1
					if k < closeToken, tokens[k].text == "String" { k += 1 }
				}
				if k < closeToken, tokens[k].text == "=" {
					k += 1
					if k < closeToken, tokens[k].isString {
						let literal = tokens[k].text
						let next = k + 1 < closeToken ? tokens[k + 1] : nil
						let endsStatement = next == nil || next!.line > tokens[k].line
							|| next!.text == "}" || next!.text == ";"
						if endsStatement, literal.count >= 2, literal.hasPrefix("\""), literal.hasSuffix("\"") {
							let interior = String(literal.dropFirst().dropLast())
							if !interior.contains("\\") { name = interior }
						}
					}
				}
			} else {
				// `static var name: String { X.handle.name }` — capture the
				// expression tokens so the per-island name check can resolve the
				// `IslandHandle` indirection; any other computed expression is
				// refused (nil).
				var k = j + 3
				if k < closeToken, tokens[k].text == ":" {
					k += 1
					if k < closeToken, tokens[k].text == "String" { k += 1 }
				}
				if k < closeToken, tokens[k].text == "{" {
					let propertyDepth = tokens[k].depth
					var m = k + 1
					var parts: [String] = []
					while m < closeToken {
						if tokens[m].text == "}", tokens[m].depth == propertyDepth { break }
						if tokens[m].depth == propertyDepth + 1 { parts.append(tokens[m].text) }
						m += 1
					}
					if !parts.isEmpty { computedName = parts }
				}
			}
			break
		}
		let protocols: Set<String> = ["Island", "InteractiveIsland", "ClientFeature"]
		let conformer = conformances.contains(where: { protocols.contains($0) })
			? IslandConformer(
				typeName: typeName,
				path: path,
				line: tokens[keywordIndex].line,
				name: name,
				computedName: computedName,
				protocols: Set(conformances)
			)
			: nil
		return ParsedDeclaration(
			conformer: conformer,
			typeName: typeName,
			bodyOpenIndex: openToken,
			bodyCloseIndex: closeToken,
			conformances: conformances
		)
	}

	/// the protocol names in one conformance clause (`A, B<T>, @unchecked Sendable`).
	private static func protocolNames(in clause: String) -> [String] {
		var names: [String] = []
		var current = ""
		var depth = 0
		for character in clause {
			if character == "<" || character == "(" { depth += 1 }
			else if character == ">" || character == ")" { depth -= 1 }
			if character == ",", depth == 0 {
				if let name = protocolName(in: current) { names.append(name) }
				current = ""
				continue
			}
			current.append(character)
		}
		if let name = protocolName(in: current) { names.append(name) }
		return names
	}

	/// the protocol one conformance entry names: leading attributes are dropped
	/// (`@unchecked Sendable` → `Sendable`) and the identifier is read.
	private static func protocolName(in entry: String) -> String? {
		let characters = Array(entry)
		var i = 0
		func skipSpace() {
			while i < characters.count, Self.isLayoutSpace(characters[i]) { i += 1 }
		}
		while true {
			skipSpace()
			guard i < characters.count, characters[i] == "@" else { break }
			i += 1
			while i < characters.count, characters[i].isLetter || characters[i].isNumber || characters[i] == "_" { i += 1 }
			if i < characters.count, characters[i] == "(" {
				var depth = 0
				while i < characters.count {
					if characters[i] == "(" { depth += 1 }
					else if characters[i] == ")" {
						depth -= 1
						i += 1
						if depth == 0 { break }
						continue
					}
					i += 1
				}
			}
		}
		skipSpace()
		let start = i
		while i < characters.count, characters[i].isLetter || characters[i].isNumber || characters[i] == "_" { i += 1 }
		guard i > start else { return nil }
		return String(characters[start..<i])
	}

	private static func conformers(in target: SwiftSourceModuleTarget) -> [IslandConformer] {
		var found: [IslandConformer] = []
		for file in target.sourceFiles where file.url.path.hasSuffix(".swift") {
			guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
			found.append(contentsOf: conformers(in: text, path: file.url.path))
		}
		return found
	}

	/// one `IslandBundle` conformer's declared member list, read from its
	/// `static var islands: IslandList { … }` body. `types` is nil when the
	/// body is not a simple list of `[Module.]Type.self` expressions (an `if`,
	/// a helper call, a computed member) — the name audit then falls back to
	/// the closure scan and says so.
	private struct DeclaredBundleIslands {
		let bundleType: String
		let path: String
		let line: Int
		let types: [String]?
	}

	/// every `IslandBundle` conformer's declared islands list found in one file.
	///
	/// reuses the conformer scan's declaration walker (masked comments/strings,
	/// brace depth), so a nested, commented or string-embedded declaration is
	/// never read. the list is the `Type.self` expressions directly in the
	/// `static var islands` body; anything else in the body (an `if`, a call, a
	/// member reference) reads as nil — the not-a-simple-list fallback.
	private static func declaredBundleIslands(in text: String, path: String) -> [DeclaredBundleIslands] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var found: [DeclaredBundleIslands] = []
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      ),
			      parsed.conformances.contains("IslandBundle")
			else {
				index += 1
				continue
			}
			found.append(DeclaredBundleIslands(
				bundleType: parsed.typeName,
				path: path,
				line: tokens[index].line,
				types: islandsTypeList(
					tokens: tokens,
					bodyOpenIndex: parsed.bodyOpenIndex,
					bodyCloseIndex: parsed.bodyCloseIndex
				)
			))
			index = parsed.bodyCloseIndex + 1
		}
		return found
	}

	/// whether a token is an identifier spelling (`Foo`, `_Foo2`).
	private static func isIdentifier(_ token: SourceToken) -> Bool {
		guard !token.isString, let first = token.text.first, first.isLetter || first == "_" else { return false }
		return token.text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
	}

	/// the `Type.self` names a `static var islands: IslandList { … }` body lists,
	/// or nil when the body is not a flat list of type expressions (an `if`, a
	/// helper call, a computed member, no `islands` property at all).
	private static func islandsTypeList(tokens: [SourceToken], bodyOpenIndex: Int, bodyCloseIndex: Int) -> [String]? {
		let bodyDepth = tokens[bodyOpenIndex].depth + 1
		var j = bodyOpenIndex + 1
		while j < bodyCloseIndex {
			let t = tokens[j]
			guard t.depth == bodyDepth, !t.isString, t.text == "static",
			      j + 2 < bodyCloseIndex,
			      !tokens[j + 1].isString, tokens[j + 1].text == "var",
			      !tokens[j + 2].isString, tokens[j + 2].text == "islands"
			else {
				j += 1
				continue
			}
			// the property body opens at the next `{` on the declaration.
			var k = j + 3
			while k < bodyCloseIndex, tokens[k].text != "{", tokens[k].depth == bodyDepth { k += 1 }
			guard k < bodyCloseIndex, tokens[k].text == "{" else { return nil }
			let propertyDepth = tokens[k].depth + 1
			var types: [String] = []
			var cursor = k + 1
			while cursor < bodyCloseIndex {
				let cursorToken = tokens[cursor]
				if cursorToken.text == "}", cursorToken.depth == propertyDepth - 1 { break }
				guard cursorToken.depth == propertyDepth, isIdentifier(cursorToken) else { return nil }
				var typeName = cursorToken.text
				var probe = cursor + 1
				var closed = false
				while probe + 1 < bodyCloseIndex, tokens[probe].depth == propertyDepth, tokens[probe].text == "." {
					let next = tokens[probe + 1]
					guard next.depth == propertyDepth, !next.isString else { return nil }
					if next.text == "self" {
						closed = true
						probe += 2
						break
					}
					guard isIdentifier(next) else { return nil }
					typeName = next.text
					probe += 2
				}
				guard closed else { return nil }
				types.append(typeName)
				cursor = probe
			}
			return types
		}
		return nil
	}

	/// the name audit: a bundle's manifest `members` are the member types the
	/// bundle declares — the `Type.self` expressions in its `IslandBundle`
	/// conformer's `static var islands: IslandList { … }` body — not every
	/// conformer in the module closure. each declared type resolves to its
	/// `Island`/`InteractiveIsland`/`ClientFeature` conformer in the bundle's
	/// dependency closure (the scan also reads dependency-target modules, so a
	/// framework-declared island such as `WebUIChartSpec`'s `ChartIsland`
	/// resolves) and must carry a readable `static let name = "…"` literal or
	/// the `IslandHandle` indirection; duplicate names fail naming both
	/// declarations. a closure conformer the islands list omits is NOT a member
	/// (no over-report): the runtime `webui_bundle_info` is emitted from the
	/// same builder list, so the manifest `members` equal it by construction.
	///
	/// a bundle whose `islands` body is not a flat list of type expressions (an
	/// `if`, a helper call, no `islands` property) falls back to the closure
	/// scan — every conformer in the closure is a member — and the audit says so.
	private func auditIslandNames(product: String, package: Package) throws -> [String] {
		guard let target = Self.rootTarget(named: product, in: package) else { return [] }
		// the declared member list, from the product target's own sources.
		var declaredTypes: [String] = []
		var declaredSites: [String] = []
		var complexList = false
		var bundleConformers = 0
		if let bundleTarget = Self.sourceTarget(named: target.name, in: package) {
			for file in bundleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				for declaration in Self.declaredBundleIslands(in: text, path: file.url.path) {
					bundleConformers += 1
					declaredSites.append("\(declaration.bundleType) (\(declaration.path):\(declaration.line))")
					if let types = declaration.types {
						declaredTypes.append(contentsOf: types)
					} else {
						complexList = true
					}
				}
			}
		}
		// the conformers of the bundle's dependency closure, and the name scopes
		// the `IslandHandle` indirection resolves through.
		var found: [IslandConformer] = []
		var scopes: [String: IslandNameScope] = [:]
		for module in Self.moduleClosure(of: target).sorted() {
			guard let moduleTarget = Self.sourceTarget(named: module, in: package) else { continue }
			for file in moduleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				found.append(contentsOf: Self.conformers(in: text, path: file.url.path))
				Self.mergeNameScopes(Self.nameScopes(in: text, path: file.url.path), into: &scopes)
			}
		}

		var byName: [String: [String]] = [:]
		// how many members are region-bearing (Island/InteractiveIsland): a bundle with
		// none is never fetched by the engine (ISLANDS.md §12.6) — warn, naming the
		// bundle (WA-G3 N4).
		var regionMembers = 0
		let useDeclared = bundleConformers > 0 && !complexList
		if useDeclared {
			var byType: [String: [IslandConformer]] = [:]
			for conformer in found { byType[conformer.typeName, default: []].append(conformer) }
			for typeName in declaredTypes {
				guard let matches = byType[typeName], !matches.isEmpty else {
					print("  name audit: declared member \(typeName) is not an Island/InteractiveIsland/ClientFeature conformer in \(product)'s closure")
					throw WebUIIslandError.artifactViolation(
						"\(product): the bundle's declared islands list names \(typeName), which is not an Island, InteractiveIsland or ClientFeature conformer in its dependency closure — list a conformer type or drop it from `static var islands`"
					)
				}
				guard matches.count == 1 else {
					let sites = matches.map { "\($0.path):\($0.line)" }.joined(separator: ", ")
					print("  name audit: declared member \(typeName) matches \(matches.count) conformers in the closure: \(sites)")
					throw WebUIIslandError.artifactViolation(
						"\(product): the bundle's declared member \(typeName) matches more than one conformer in its dependency closure (\(sites)) — a declared member must name one type"
					)
				}
				let conformer = matches[0]
				if conformer.isIslandDeclaration { regionMembers += 1 }
				let name: String
				if let literal = conformer.name, !literal.isEmpty {
					name = literal
				} else if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
					name = computed.value
				} else {
					print("  name audit: \(conformer.path):\(conformer.line) \(conformer.typeName) has no readable static let name literal")
					throw WebUIIslandError.artifactViolation(
						"\(product): declared member \(conformer.typeName) (\(conformer.path):\(conformer.line)) does not declare a readable `static let name = \"…\"` literal — the bundle's manifest members are derived from the declared islands list"
					)
				}
				byName[name, default: []].append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
			}
		} else {
			print("WebUIIsland: name audit: \(product) has no simple declared islands list (\(bundleConformers == 0 ? "no IslandBundle conformer in the product target" : "the islands body is not a flat type list")) — falling back to the closure scan")
			for conformer in found {
				if conformer.isIslandDeclaration { regionMembers += 1 }
				let name: String
				if let literal = conformer.name, !literal.isEmpty {
					name = literal
				} else if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
					name = computed.value
				} else {
					print("  name audit: \(conformer.path):\(conformer.line) \(conformer.typeName) has no readable static let name literal")
					throw WebUIIslandError.artifactViolation(
						"\(product): island \(conformer.typeName) (\(conformer.path):\(conformer.line)) does not declare a readable `static let name = \"…\"` literal — the bundle's manifest members are derived from the closure's name literals"
					)
				}
				byName[name, default: []].append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
			}
		}
		let duplicates = byName.filter { $0.value.count > 1 }
		guard duplicates.isEmpty else {
			for (name, entries) in duplicates.sorted(by: { $0.key < $1.key }) {
				print("  name audit: duplicate island name '\(name)': \(entries.joined(separator: ", "))")
			}
			throw WebUIIslandError.artifactViolation(
				"\(product): duplicate Island.name among the bundle's declared members: \(duplicates.keys.sorted()) — one name owns one route"
			)
		}
		let members = byName.keys.sorted()
		if !members.isEmpty, regionMembers == 0 {
			print("WebUIIsland: WARNING \(product): all \(members.count) member(s) are ClientFeature — a feature-only bundle has no [data-webui-island] region to mount it, so the engine never fetches it (ISLANDS.md §12.6); give the bundle at least one Island/InteractiveIsland member")
		}
		if useDeclared {
			print("WebUIIsland: name audit: \(members.count) member(s) [\(members.joined(separator: ", "))] (declared islands list: \(declaredSites.joined(separator: ", ")))")
		} else {
			print("WebUIIsland: name audit: \(members.count) member(s) [\(members.joined(separator: ", "))]")
		}
		return members
	}

	// MARK: - the per-island name check (C5-A)

	/// one top-level type body's name-bearing `static let` declarations. the four
	/// interactive islands declare `static var name: String { X.handle.name }`; the
	/// `X` type declares `static let handle = IslandHandle(name: islandName, …)`
	/// and `static let islandName = "…"`. this table lets the per-island name check
	/// read the declared literal through that one indirection instead of guessing
	/// at a computed property.
	private struct IslandNameScope {
		/// `static let <ident> = "…"` — the literal and where it is spelled.
		var constants: [String: (value: String, path: String, line: Int)] = [:]
		/// `static let handle = IslandHandle(name: <arg>` — the `name:` argument
		/// token (a string literal or an identifier naming a constant above).
		var handle: (argument: String, path: String, line: Int)? = nil
	}

	/// the resolved literal behind a computed `static var name`.
	private struct ComputedIslandName {
		let value: String
		let expression: String
		let owner: String
		let constant: String
		let path: String
		let line: Int
	}

	/// the interior of a simple `"…"` literal (no escapes), or nil for a string
	/// the scan cannot read verbatim.
	private static func unquotedName(_ literal: String) -> String? {
		guard literal.count >= 2, literal.hasPrefix("\""), literal.hasSuffix("\"") else { return nil }
		let interior = String(literal.dropFirst().dropLast())
		guard !interior.contains("\\") else { return nil }
		return interior
	}

	/// every top-level type body's `static let` string constants and
	/// `IslandHandle(name: …)` argument in one file, keyed by type name. reuses the
	/// conformer scan's declaration walker (masked comments/strings, brace depth),
	/// so a nested, commented or string-embedded declaration is never read.
	private static func nameScopes(in text: String, path: String) -> [String: IslandNameScope] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var scopes: [String: IslandNameScope] = [:]
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      )
			else {
				index += 1
				continue
			}
			var scope = scopes[parsed.typeName] ?? IslandNameScope()
			let bodyDepth = tokens[parsed.bodyOpenIndex].depth + 1
			var j = parsed.bodyOpenIndex + 1
			while j < parsed.bodyCloseIndex {
				let t = tokens[j]
				guard t.depth == bodyDepth, !t.isString, t.text == "static",
				      j + 4 < parsed.bodyCloseIndex,
				      !tokens[j + 1].isString, tokens[j + 1].text == "let",
				      !tokens[j + 2].isString,
				      !tokens[j + 3].isString, tokens[j + 3].text == "="
				else {
					j += 1
					continue
				}
				let identifier = tokens[j + 2].text
				let value = tokens[j + 4]
				if value.isString {
					if let literal = unquotedName(value.text) {
						scope.constants[identifier] = (literal, path, value.line)
					}
				} else if value.text == "IslandHandle",
				          j + 8 < parsed.bodyCloseIndex,
				          tokens[j + 5].text == "(",
				          tokens[j + 6].text == "name",
				          tokens[j + 7].text == ":"
				{
					let argument = tokens[j + 8]
					scope.handle = (argument.text, path, argument.line)
				}
				j += 1
			}
			scopes[parsed.typeName] = scope
			index = parsed.bodyCloseIndex + 1
		}
		return scopes
	}

	private static func mergeNameScopes(
		_ scopes: [String: IslandNameScope],
		into merged: inout [String: IslandNameScope]
	) {
		for type in scopes.keys.sorted() {
			guard let scope = scopes[type] else { continue }
			var existing = merged[type] ?? IslandNameScope()
			for constant in scope.constants.keys.sorted() where existing.constants[constant] == nil {
				existing.constants[constant] = scope.constants[constant]
			}
			if existing.handle == nil { existing.handle = scope.handle }
			merged[type] = existing
		}
	}

	/// the declared name of a conformer whose `static var name` is the documented
	/// `IslandHandle` indirection: `static var name: String { X.handle.name }`
	/// resolves through `X.handle = IslandHandle(name: <constant or literal>)` to
	/// the `static let` literal in the same type's body. nil for any other
	/// computed expression (refused, never guessed).
	private static func resolveComputedIslandName(
		_ conformer: IslandConformer,
		scopes: [String: IslandNameScope]
	) -> ComputedIslandName? {
		guard let expression = conformer.computedName, expression.count >= 5 else { return nil }
		let count = expression.count
		guard expression[count - 4] == ".", expression[count - 3] == "handle",
		      expression[count - 2] == ".", expression[count - 1] == "name"
		else { return nil }
		let owner = expression[count - 5]
		guard !owner.isEmpty, owner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
		      let scope = scopes[owner], let handle = scope.handle
		else { return nil }
		if handle.argument.hasPrefix("\"") {
			guard let literal = unquotedName(handle.argument) else { return nil }
			return ComputedIslandName(
				value: literal,
				expression: expression.joined(),
				owner: owner,
				constant: "handle.name",
				path: handle.path,
				line: handle.line
			)
		}
		guard let constant = scope.constants[handle.argument] else { return nil }
		return ComputedIslandName(
			value: constant.value,
			expression: expression.joined(),
			owner: owner,
			constant: handle.argument,
			path: constant.path,
			line: constant.line
		)
	}

	/// the per-island name check (C5-A): a non-bundle product's effective manifest
	/// name — the `--product X=<name>` override when given, else the name derived
	/// from the product — must equal an `Island.name` declared in the product's
	/// dependency closure. source-only, so it runs before the cross-build. the
	/// closure may declare several conformers (counter/validate/width-probe share
	/// `WebUIIslandFixtures`), so the rule is "some `Island`/`InteractiveIsland`
	/// conformer in the closure declares the effective name". a computed or missing
	/// name is refused the same way the bundle name audit refuses it, except the
	/// readable `IslandHandle` indirection (``resolveComputedIslandName``). a bundle
	/// product is never passed here: a bundle has no agreement rule.
	private func auditIslandManifestName(
		product: String,
		manifestName: String,
		nameOverride: String?,
		package: Package
	) throws {
		let nameSource = nameOverride == nil
			? "derived from the product name"
			: "--product \(product)=\(manifestName) override"
		guard let target = Self.rootTarget(named: product, in: package) else { return }
		var conformers: [IslandConformer] = []
		var scopes: [String: IslandNameScope] = [:]
		for module in Self.moduleClosure(of: target).sorted() {
			guard let moduleTarget = Self.sourceTarget(named: module, in: package) else { continue }
			for file in moduleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				conformers.append(contentsOf: Self.conformers(in: text, path: file.url.path).filter { $0.isIslandDeclaration })
				Self.mergeNameScopes(Self.nameScopes(in: text, path: file.url.path), into: &scopes)
			}
		}
		var declared: [(value: String, description: String)] = []
		var unreadable: [String] = []
		for conformer in conformers {
			if let name = conformer.name, !name.isEmpty {
				declared.append((name, "\(conformer.typeName) = \"\(name)\" (\(conformer.path):\(conformer.line))"))
				continue
			}
			if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
				let description = "\(conformer.typeName) = \"\(computed.value)\" (\(conformer.path):\(conformer.line); computed name \(computed.expression) → \(computed.owner).\(computed.constant) = \"\(computed.value)\" (\(computed.path):\(computed.line)))"
				declared.append((computed.value, description))
				continue
			}
			unreadable.append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
		}
		let listed = declared.map { $0.description }.joined(separator: ", ")
		if !unreadable.isEmpty || declared.isEmpty {
			let found = unreadable.isEmpty
				? "no readable `static let name = \"…\"` literal in the closure"
				: "no readable `static let name = \"…\"` literal in the closure: \(unreadable.joined(separator: ", "))\(declared.isEmpty ? "" : " (declared: \(listed))")"
			print("  name check: \(product): manifest name '\(manifestName)' (\(nameSource)) does not match a readable Island.name in the closure")
			throw WebUIIslandError.artifactViolation(
				"\(product): the manifest name '\(manifestName)' (\(nameSource)) cannot be checked — \(found) — declare `static let name = \"\(manifestName)\"` on the island type, rename the product, or pass --product \(product)=<declared name> — the manifest route name and the page's granted capability name must agree"
			)
		}
		if let match = declared.first(where: { $0.value == manifestName }) {
			print("WebUIIsland: name check: \(product) manifest name '\(manifestName)' == \(match.description)")
			return
		}
		print("  name check: \(product): manifest name '\(manifestName)' (\(nameSource)) does not equal a declared Island.name: \(listed)")
		throw WebUIIslandError.artifactViolation(
			"\(product): the manifest name '\(manifestName)' (\(nameSource)) does not equal any declared Island.name in the product's closure — declared: \(listed) — rename the product, rename the island's `static let name`, or pass --product \(product)=<declared name> — the manifest route name and the page's granted capability name must agree"
		)
	}

	// MARK: - the capability grant (D5)

	/// the product's declared `Island.capabilities`, parsed from the product
	/// target's own sources.
	///
	/// the grant is the *product's* declaration, never a dependency's: an island
	/// type that lives in a shared fixtures target declares its grant through an
	/// `extension` in the product target, so a fixture used by three products
	/// cannot hand one of them a capability the others did not ask for.
	///
	/// the canonical spelling is one option-set literal on the declaration's
	/// line:
	///
	/// ```swift
	/// static var capabilities: ClientCapabilities { [.domOps, .graphics] }
	/// ```
	///
	/// a computed grant (`.all`, a union, a conditional) is refused rather than
	/// guessed — an audit that guessed would grant a door nobody declared. no
	/// declaration at all is the empty grant.
	///
	/// the target is resolved through this package *and* its dependencies: a
	/// bundle's union grant scans modules that live in the framework package.
	private func declaredCapabilities(product: String, package: Package) throws -> Set<String> {
		guard let target = Self.sourceTarget(named: product, in: package) else {
			return []
		}
		let vocabulary = Self.capabilityVocabulary(in: package)
		var capabilities: Set<String> = []
		for file in target.sourceFiles where file.url.path.hasSuffix(".swift") {
			guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
			guard let tokens = try Self.capabilityTokens(in: text) else { continue }
			for token in tokens {
				guard let capability = Self.capabilityName(from: token), vocabulary.contains(capability) else {
					throw WebUIIslandError.artifactViolation(
						"\(product): '\(token)' is not a ClientCapabilities name (\(file.url.path)) — the vocabulary is [\(vocabulary.joined(separator: ", "))]"
					)
				}
				capabilities.insert(capability)
			}
		}
		return capabilities
	}

	/// the union grant of a bundle: every capability declared by any module in the
	/// bundle target's dependency closure, minus the shared layer. each module's
	/// `static var capabilities: ClientCapabilities { [...] }` literal is parsed by
	/// ``declaredCapabilities(product:package:)``; modules resolve across this
	/// package's targets and its dependencies' targets. it decides both the ABI
	/// compile flags and the import audit's coverage.
	private func bundleUnionGrant(product: String, package: Package, shared: Set<String>) throws -> Set<String> {
		guard let target = Self.rootTarget(named: product, in: package) else { return [] }
		var capabilities: Set<String> = []
		for module in Self.moduleClosure(of: target).subtracting(shared).sorted() {
			capabilities.formUnion(try declaredCapabilities(product: module, package: package))
		}
		return capabilities
	}

	/// every declared option-set literal in `text`, one token per capability.
	///
	/// a line that mentions `capabilities` without `ClientCapabilities` is not a
	/// declaration (a doc comment, a variable of another type) and is ignored;
	/// a line that names both must carry a `[...]` literal on that line, or the
	/// audit refuses it rather than guessing.
	private static func capabilityTokens(in text: String) throws -> [String]? {
		var tokens: [String]? = nil
		for (offset, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
			guard line.contains("capabilities"), line.contains("ClientCapabilities") else { continue }
			// the protocol requirement (`{ get }`) is not a declaration.
			guard !line.contains("{ get }") else { continue }
			guard let open = line.firstIndex(of: "["), let close = line.lastIndex(of: "]"), open < close else {
				throw WebUIIslandError.artifactViolation(
					"a capabilities declaration has no option-set literal (line \(offset + 1)): '\(line.trimmingCharacters(in: .whitespaces))' — write it as `static var capabilities: ClientCapabilities { [.domOps, .graphics] }`"
				)
			}
			let interior = line[line.index(after: open)..<close]
			let names = interior
				.split(separator: ",", omittingEmptySubsequences: false)
				.map { $0.trimmingCharacters(in: .whitespaces) }
				.filter { !$0.isEmpty }
			tokens = (tokens ?? []) + names
		}
		return tokens
	}

	/// `.domOps` / `ClientCapabilities.domOps` / `domOps` → `domOps`.
	private static func capabilityName(from token: String) -> String? {
		let trimmed = token.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty else { return nil }
		let name = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
		guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
		return name
	}

	/// the canonical capability names, parsed out of `ClientCapabilities.swift`'s
	/// `orderedNames` literal — the one vocabulary the Swift source, the plugin
	/// audit and a manifest all speak.
	private static func capabilityVocabulary(in package: Package) -> [String] {
		for path in wireSourceFiles(in: package) {
			guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
			guard let marker = text.range(of: "orderedNames: [String] = [") else { continue }
			let remainder = text[marker.upperBound...]
			guard let close = remainder.firstIndex(of: "]") else { continue }
			var names: [String] = []
			var cursor = remainder.startIndex
			while cursor < close {
				guard let open = remainder[cursor..<close].firstIndex(of: "\"") else { break }
				guard let end = remainder[remainder.index(after: open)..<close].firstIndex(of: "\"") else { break }
				names.append(String(remainder[remainder.index(after: open)..<end]))
				cursor = remainder.index(after: end)
			}
			return names
		}
		return []
	}

	/// the hostcall catalog: `webui_core.now_ms -> sync`, parsed out of
	/// `HostCalls.swift`'s `HostCallDescriptor(...)` table.
	private static func hostCallCatalog(in package: Package) -> [String: String] {
		var catalog: [String: String] = [:]
		for path in wireSourceFiles(in: package) {
			guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
			guard text.contains("HostCallDescriptor(module:") else { continue }
			for line in text.split(separator: "\n") {
				guard let range = line.range(of: "HostCallDescriptor(module:") else { continue }
				let rest = line[range.upperBound...]
				guard let moduleStart = rest.firstIndex(of: "\""),
				      let moduleEnd = rest[rest.index(after: moduleStart)...].firstIndex(of: "\""),
				      let nameMarker = rest.range(of: "name: \""),
				      let nameEnd = rest[nameMarker.upperBound...].firstIndex(of: "\""),
				      let capabilityMarker = rest.range(of: "capability: ."),
				      let capabilityEnd = rest[capabilityMarker.upperBound...].firstIndex(where: { $0 == ")" || $0 == "," })
				else { continue }
				let module = String(rest[rest.index(after: moduleStart)..<moduleEnd])
				let name = String(rest[nameMarker.upperBound..<nameEnd])
				let capability = String(rest[capabilityMarker.upperBound..<capabilityEnd])
					.trimmingCharacters(in: .whitespaces)
				catalog[module + "." + name] = capability
			}
		}
		return catalog
	}

	/// the ABI's import namespaces, parsed out of `HostCalls.swift`'s
	/// `namespaces` literal.
	private static func hostNamespaces(in package: Package) -> [String] {
		for path in wireSourceFiles(in: package) {
			guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
			guard let marker = text.range(of: "namespaces: [String] = [") else { continue }
			let remainder = text[marker.upperBound...]
			guard let close = remainder.firstIndex(of: "]") else { continue }
			var names: [String] = []
			var cursor = remainder.startIndex
			while cursor < close {
				guard let open = remainder[cursor..<close].firstIndex(of: "\"") else { break }
				guard let end = remainder[remainder.index(after: open)..<close].firstIndex(of: "\"") else { break }
				names.append(String(remainder[remainder.index(after: open)..<end]))
				cursor = remainder.index(after: end)
			}
			return names
		}
		return []
	}

	/// every `.swift` source file of the `WebUIWire` target, in this package or
	/// in a path dependency of it — a consumer invokes this verb through the
	/// dependency graph, and the catalog lives with the target, not with the
	/// consumer.
	private static func wireSourceFiles(in package: Package) -> [String] {
		guard let target = sourceTarget(named: "WebUIWire", in: package) else { return [] }
		return target.sourceFiles.filter { $0.url.path.hasSuffix(".swift") }.map { $0.url.path }
	}

	/// the artifact's `webui_*` imports, audited against the product's grant.
	///
	/// every import from a `webui_*` module must be (1) in a declared namespace,
	/// (2) declared in the hostcall catalog, and (3) covered by a capability the
	/// product declares. any one missing fails the build that produced the
	/// artifact — a kernel that reaches a door its grant does not name is the
	/// exact thing the grant exists to prevent.
	private func auditImports(
		artifact: String,
		product: String,
		capabilities: Set<String>,
		context: PluginContext
	) throws -> [String] {
		let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: artifact)))
		let imports = try Self.importEntries(bytes)
		let namespaces = Self.hostNamespaces(in: context.package)
		let catalog = Self.hostCallCatalog(in: context.package)
		var hostImports: [String] = []
		var violations: [String] = []
		for entry in imports where namespaces.contains(entry.module) || entry.module.hasPrefix("webui_") {
			let qualified = entry.module + "." + entry.name
			hostImports.append(qualified)
			guard namespaces.contains(entry.module) else {
				violations.append("\(qualified) is not in a declared hostcall namespace [\(namespaces.joined(separator: ", "))]")
				continue
			}
			guard let capability = catalog[qualified] else {
				violations.append("\(qualified) is not declared in HostCalls.swift")
				continue
			}
			// `.any` is the empty grant: the door is covered by any grant,
			// including one that declares nothing.
			if capability != "any", !capabilities.contains(capability) {
				violations.append("\(qualified) needs '.\(capability)' but the product declares [\(capabilities.sorted().joined(separator: ","))]")
			}
		}
		guard violations.isEmpty else {
			for violation in violations.prefix(8) {
				print("  import violation: \(violation)")
			}
			print("WebUIIsland: import audit FAILED — '\(product)' imports \(hostImports.count) hostcall(s), grant [\(capabilities.sorted().joined(separator: ","))]")
			throw WebUIIslandError.artifactViolation(
				"\(product) imports hostcalls its capabilities do not cover: \(violations.joined(separator: "; "))"
			)
		}
		if catalog.isEmpty, !hostImports.isEmpty {
			print("WebUIIsland: import audit SKIPPED (no HostCalls.swift in this package graph) — \(hostImports.count) hostcall import(s) unverified")
			return hostImports
		}
		print("WebUIIsland: import audit: \(hostImports.count) hostcall import(s)\(hostImports.isEmpty ? "" : " (\(hostImports.sorted().joined(separator: ", ")))") covered by [\(capabilities.sorted().joined(separator: ","))]")
		return hostImports
	}

	/// wasm import section (id 2): count, then (module, name, descriptor).
	private static func importEntries(_ bytes: [UInt8]) throws -> [(module: String, name: String)] {
		guard bytes.count > 8, bytes[0] == 0x00, bytes[1] == 0x61, bytes[2] == 0x73, bytes[3] == 0x6d else {
			throw WebUIIslandError.artifactViolation("not a wasm binary")
		}
		var cursor = 8
		func byte() -> UInt8 { defer { cursor += 1 }; return bytes[cursor] }
		func leb() -> Int {
			var result = 0
			var shift = 0
			while true {
				let chunk = byte()
				result |= Int(chunk & 0x7f) << shift
				if chunk & 0x80 == 0 { return result }
				shift += 7
			}
		}
		func limits() {
			let flags = leb()
			_ = leb()
			if flags & 1 != 0 { _ = leb() }
		}
		var entries: [(module: String, name: String)] = []
		while cursor < bytes.count {
			let section = byte()
			let size = leb()
			let end = cursor + size
			guard section == 2 else {
				cursor = end
				continue
			}
			for _ in 0..<leb() {
				let moduleLength = leb()
				let module = String(decoding: bytes[cursor..<(cursor + moduleLength)], as: UTF8.self)
				cursor += moduleLength
				let nameLength = leb()
				let name = String(decoding: bytes[cursor..<(cursor + nameLength)], as: UTF8.self)
				cursor += nameLength
				switch byte() {
				case 0: _ = leb()      // function: type index
				case 1: _ = byte(); limits()   // table: reference type + limits
				case 2: limits()               // memory
				case 3: _ = byte(); _ = byte() // global: value type + mutability
				default: break
				}
				entries.append((module, name))
			}
			cursor = end
		}
		return entries
	}

	/// the built-in shared layer every island links. nothing here may depend on a capability.
	private static let builtInSharedModules: Set<String> = [
		"WebUIWire", "WebUIClientRuntime",
		// the 2d canvas leaf (D7): the display-list/webgl2/recording contexts,
		// the camera and the two resource ceilings. it is foundation-free and
		// reaches no host door, so a graphics capability module (the canvalite
		// workspace) may depend on it without the graph rule reading that edge
		// as one capability module linking another.
		"WebUICanvas",
		// the sync leaf (D10): the crdts (hlc, fugue, lww, fractional key,
		// state vector, edit history) every collaborative surface is built on.
		// foundation-free, no host door, no async — the same argument as the
		// canvas leaf: the document capability module (D15) may depend on it
		// without the edge reading as capability-to-capability.
		"WebUISync",
		// `@IslandPayload`'s implementation target: a compile-time plugin, not a
		// capability. it contributes no symbol to any artifact, and without this
		// entry the graph rule below reads `WebUIWire` as depending on a
		// capability module.
		"WebUIDesignSystemMacros",
	]

	/// the package-root declaration file a consumer package may add.
	private static let sharedModuleDeclarationFile = "webui-islands.json"

	/// the parsed contents of `webui-islands.json`.
	private struct SharedModuleDeclaration: Decodable {
		let schema: Int
		let sharedModules: [String]?
	}

	/// read `<packageRoot>/webui-islands.json`. an absent file yields `[]`; an
	/// unreadable file, a decode failure or an unknown schema is a usage error
	/// naming the file.
	private static func readSharedModuleDeclaration(packageRoot: String) throws -> [String] {
		let url = URL(fileURLWithPath: packageRoot).appendingPathComponent(sharedModuleDeclarationFile)
		guard FileManager.default.fileExists(atPath: url.path) else { return [] }
		guard let data = try? Data(contentsOf: url) else {
			throw WebUIIslandError.usage("cannot read \(sharedModuleDeclarationFile) at \(url.path)")
		}
		guard let declaration = try? JSONDecoder().decode(SharedModuleDeclaration.self, from: data) else {
			throw WebUIIslandError.usage("\(sharedModuleDeclarationFile) is not a valid declaration (expected {\"schema\": 1, \"sharedModules\": [\"Module\"]})")
		}
		guard declaration.schema == 1 else {
			throw WebUIIslandError.usage("\(sharedModuleDeclarationFile) schema \(declaration.schema) is not supported (this plugin reads schema 1)")
		}
		return declaration.sharedModules ?? []
	}

	/// read the `unicodeFree` array from `<packageRoot>/webui-islands.json`. an
	/// absent file or an absent key yields `[]`; a wrong shape (not an array of
	/// non-empty strings) is a usage error naming the key and the entry.
	private static func readUnicodeFreeDeclaration(packageRoot: String) throws -> [String] {
		let url = URL(fileURLWithPath: packageRoot).appendingPathComponent(sharedModuleDeclarationFile)
		guard FileManager.default.fileExists(atPath: url.path) else { return [] }
		guard let data = try? Data(contentsOf: url) else {
			throw WebUIIslandError.usage("cannot read \(sharedModuleDeclarationFile) at \(url.path)")
		}
		guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
			throw WebUIIslandError.usage("\(sharedModuleDeclarationFile) is not a valid declaration (expected {\"schema\": 1, \"sharedModules\": [\"Module\"], \"unicodeFree\": [\"Product\"]})")
		}
		guard let raw = root["unicodeFree"] else { return [] }
		guard let entries = raw as? [Any] else {
			throw WebUIIslandError.usage("\(sharedModuleDeclarationFile) key \"unicodeFree\" must be an array of product names")
		}
		var names: [String] = []
		for (index, entry) in entries.enumerated() {
			guard let name = entry as? String, !name.isEmpty else {
				throw WebUIIslandError.usage("\(sharedModuleDeclarationFile) key \"unicodeFree\" entry \(index) must be a non-empty product name")
			}
			names.append(name)
		}
		return names
	}

	/// the effective unicode-free opt-in set (C1-C): the `webui-islands.json`
	/// `unicodeFree` entries unless `--no-unicode-free` drops them, unioned with
	/// every `--unicode-free <Product>` flag (repeatable). CLI overrides the json:
	/// `--no-unicode-free` ignores the package entries, and an explicit
	/// `--unicode-free` still opts its product in beside it. every declared and
	/// flagged name must be an island or bundle product of this package.
	private static func effectiveUnicodeFreeProducts(
		declared: [String],
		flags: [String],
		noUnicodeFree: Bool,
		known: [String]
	) throws -> Set<String> {
		let knownSet = Set(known)
		let catalog = known.sorted().joined(separator: ", ")
		for (index, name) in declared.enumerated() {
			guard knownSet.contains(name) else {
				throw WebUIIslandError.usage(
					"\(sharedModuleDeclarationFile) key \"unicodeFree\" entry '\(name)' (index \(index)) is not an island or bundle product (products: \(catalog))"
				)
			}
		}
		var effective: Set<String> = []
		if !noUnicodeFree {
			effective.formUnion(declared)
		}
		for name in flags {
			guard knownSet.contains(name) else {
				throw WebUIIslandError.usage(
					"--unicode-free names '\(name)', which is not an island or bundle product (products: \(catalog))"
				)
			}
			effective.insert(name)
		}
		return effective
	}

	/// the effective shared set: the built-in layer ∪ the declaration file ∪
	/// `--shared-module` flags. a built-in named again is a no-op (the built-in
	/// layer is shared in every package). every other *declared* name must be a
	/// target of this package and must not be an island product; a typo must not
	/// silently re-enable the rule it was declared to satisfy.
	private static func effectiveSharedModules(
		package: Package,
		declared: [String],
		flags: [String]
	) throws -> Set<String> {
		let rootNames = Set(package.targets.map(\.name))
		var shared = builtInSharedModules
		for (name, origin) in declared.map({ ($0, sharedModuleDeclarationFile) })
			+ flags.map({ ($0, "--shared-module") }) {
			guard !name.isEmpty else {
				throw WebUIIslandError.usage("\(origin) names an empty shared module")
			}
			if builtInSharedModules.contains(name) { continue }
			guard !name.hasSuffix("Island") else {
				throw WebUIIslandError.usage("\(origin) names '\(name)' — an island product, not a shared module")
			}
			guard !name.hasSuffix("Bundle") else {
				throw WebUIIslandError.usage("\(origin) names '\(name)' — a bundle product, not a shared module")
			}
			guard rootNames.contains(name) else {
				throw WebUIIslandError.usage(
					"\(origin) names shared module '\(name)', which is not a target of this package (targets: \(rootNames.sorted().joined(separator: ", ")))"
				)
			}
			shared.insert(name)
		}
		return shared
	}

	/// graph rules, checked before any build:
	///   r1  a capability module is a leaf — it depends only on the shared layer
	///   r2  an island product owns at most one capability module (or its grant count)
	///   r2′ a bundle owns exactly the capability modules of its closure, and each of
	///       them declares at least one `Island`/`InteractiveIsland`/`ClientFeature`
	///   r3  a shared module never depends on a capability module
	/// without these, the symbol audit's "foreign" set is self-referential: an
	/// accidental edge would move the leaked module into the product's own closure
	/// and the gate would call the leak legitimate.
	private func auditDependencyGraph(package: Package, shared: Set<String>) throws {
		let byName = Dictionary(uniqueKeysWithValues: package.targets.map { ($0.name, $0) })
		let rootNames = Set(byName.keys)
		let products = package.targets.filter { Self.isProductTargetName($0.name) }
		guard !products.isEmpty else { return }
		let islandProducts = products.filter { $0.name.hasSuffix("Island") }
		let bundleProducts = products.filter { $0.name.hasSuffix("Bundle") }

		var capability: Set<String> = []
		for product in products {
			capability.formUnion(
				Self.moduleClosure(of: product).intersection(rootNames).subtracting(shared)
			)
		}
		capability.subtract(Set(products.map(\.name)))

		// r3: a shared module never depends on a capability module — built-in and
		// consumer-declared alike.
		for sharedName in shared.sorted() {
			guard let target = byName[sharedName] else { continue }
			for dependency in target.dependencies {
				for name in Self.dependencyNames(dependency) where capability.contains(name) {
					throw WebUIIslandError.artifactViolation(
						"shared module \(sharedName) depends on capability module \(name) — the shared layer is capability-free"
					)
				}
			}
		}

		// r1: a capability module is a leaf.
		for name in capability.sorted() {
			guard let target = byName[name] else { continue }
			for dependency in target.dependencies {
				for dependencyName in Self.dependencyNames(dependency)
				where capability.contains(dependencyName) && dependencyName != name {
					throw WebUIIslandError.artifactViolation(
						"capability module \(name) depends on capability module \(dependencyName) — capability modules are leaves"
					)
				}
			}
		}

		// r2: a product owns at most as many capability modules as it grants.
		for product in islandProducts {
			let owned = product.dependencies.compactMap { dependency -> String? in
				Self.dependencyNames(dependency).first { capability.contains($0) }
			}
			// a single-feature island owns at most one capability module. an
			// app-scoped workspace product is multi-feature by design: it may
			// own several, but never more than it declares — linking capability
			// code its grant does not cover is what the import audit would
			// otherwise have to catch one symbol at a time. nothing here forces
			// the markup DSL: `WebUIWire` is the shared leaf every island
			// already links, and `--gc-sections` drops what a kernel does not
			// reference.
			let grant = try declaredCapabilities(product: product.name, package: package)
			guard owned.count <= 1 || owned.count <= grant.count else {
				throw WebUIIslandError.artifactViolation(
					"\(product.name) owns \(owned.count) capability modules (\(owned.sorted())) but declares \(grant.count) capabilities (\(grant.sorted())) — a workspace product links only what it grants"
				)
			}
		}

		// r2′: a bundle owns exactly the capability modules of its closure. every one
		// of them must carry at least one island declaration — a closure module with
		// no island is support code and belongs to the shared layer (declared in
		// `webui-islands.json` or with `--shared-module`), not to a bundle's private
		// capability set.
		let productNames = Set(products.map(\.name))
		for bundle in bundleProducts {
			let owned = Self.moduleClosure(of: bundle)
				.intersection(rootNames)
				.subtracting(shared)
				.subtracting(productNames)
			for module in owned.sorted() {
				guard let target = byName[module] as? SwiftSourceModuleTarget else { continue }
				guard !Self.conformers(in: target).isEmpty else {
					throw WebUIIslandError.artifactViolation(
						"\(bundle.name) links capability module \(module), which declares no Island, InteractiveIsland or ClientFeature — declare it shared (webui-islands.json / --shared-module) or move an island declaration into it"
					)
				}
			}
			print("WebUIIsland: graph audit: bundle \(bundle.name) owns capability modules [\(owned.sorted().joined(separator: ", "))]")
		}
	}

	/// the target a product name names in this package.
	private static func rootTarget(named name: String, in package: Package) -> Target? {
		package.targets.first { $0.name == name }
	}

	/// every module name reachable from `root` through `.target` AND `.product`
	/// dependency edges.
	///
	/// a consumer's island depends on `WebUIClientRuntime` through a
	/// `.product(name:package:)` edge, which the old name-keyed walk (which read
	/// `context.package.targets` only and followed `.target` edges only) could not
	/// see — so every outside-package island was classified as a kernel artifact.
	/// `.product(p)` resolves through `p.targets`, which are live target objects
	/// in their own package with their own dependency lists.
	private static func moduleClosure(of root: Target) -> Set<String> {
		var seen: Set<String> = []
		var stack: [Target] = [root]
		while let current = stack.popLast() {
			guard seen.insert(current.name).inserted else { continue }
			for dependency in current.dependencies {
				switch dependency {
				case .target(let target):
					stack.append(target)
				case .product(let product):
					stack.append(contentsOf: product.targets)
				@unknown default:
					break
				}
			}
		}
		return seen
	}

	/// capability modules another island or bundle product reaches but `product`
	/// does not. both closures are restricted to this package's targets; `shared`
	/// is subtracted from both. a bundle's owner set is the same shape: its own
	/// closure is what it may carry, every other product's closure is foreign.
	private static func foreignCapabilityModules(
		product: String,
		package: Package,
		shared: Set<String>
	) -> Set<String> {
		let rootNames = Set(package.targets.map(\.name))
		guard let own = package.targets.first(where: { $0.name == product }) else { return [] }
		let ownClosure = moduleClosure(of: own)
		var foreign: Set<String> = []
		for target in package.targets
		where isProductTargetName(target.name) && target.name != product {
			foreign.formUnion(
				moduleClosure(of: target).intersection(rootNames).subtracting(shared).subtracting(ownClosure)
			)
		}
		return foreign
	}

	/// the module names one dependency edge names: the target itself, or every
	/// target a depended-on product provides.
	private static func dependencyNames(_ dependency: TargetDependency) -> [String] {
		switch dependency {
		case .target(let target):
			return [target.name]
		case .product(let product):
			return product.targets.map(\.name)
		@unknown default:
			return []
		}
	}

	/// every `@_expose(wasm, "...")` name in a target's sources.
	///
	/// the target is looked up in this package *and* in its dependencies: a
	/// consumer invokes this verb through the dependency graph, and the runtime
	/// and leaf targets live with the framework, not with the consumer.
	private static func exposedNames(in package: Package, target name: String) -> [String] {
		guard let target = sourceTarget(named: name, in: package) else { return [] }
		var names: [String] = []
		for file in target.sourceFiles where file.url.path.hasSuffix(".swift") {
			guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
			var remainder = Substring(text)
			while let marker = remainder.range(of: "@_expose(wasm,") {
				remainder = remainder[marker.upperBound...]
				guard let open = remainder.firstIndex(of: "\""),
				      let close = remainder[remainder.index(after: open)...].firstIndex(of: "\"")
				else { break }
				names.append(String(remainder[remainder.index(after: open)..<close]))
				remainder = remainder[close...]
			}
		}
		return names
	}

	/// a source-module target by name, in this package or a dependency of it.
	private static func sourceTarget(named name: String, in package: Package) -> SwiftSourceModuleTarget? {
		var candidates: [Package] = [package]
		candidates.append(contentsOf: package.dependencies.map { $0.package })
		for candidate in candidates {
			if let target = candidate.targets.first(where: { $0.name == name }) as? SwiftSourceModuleTarget {
				return target
			}
		}
		return nil
	}

	/// module name out of a swift symbol ($e9WebUIWire… / $s9WebUIWire…):
	/// skip the mangling prefix letters, read the length, take that many characters.
	private static func moduleName(of symbol: String) -> String? {
		guard let dollar = symbol.firstIndex(of: "$") else { return nil }
		var rest = symbol[symbol.index(after: dollar)...]
		while let character = rest.first, character.isLetter { rest = rest.dropFirst() }
		var digits = ""
		while let character = rest.first, character.isNumber {
			digits.append(character)
			rest = rest.dropFirst()
		}
		guard let length = Int(digits), length > 0,
		      let end = rest.index(rest.startIndex, offsetBy: length, limitedBy: rest.endIndex)
		else { return nil }
		return String(rest[rest.startIndex..<end])
	}

	/// wasm export section (id 7): count, then (name, kind, index) triples.
	private static func exportNames(_ bytes: [UInt8]) throws -> [String] {
		guard bytes.count > 8, bytes[0] == 0x00, bytes[1] == 0x61, bytes[2] == 0x73, bytes[3] == 0x6d else {
			throw WebUIIslandError.artifactViolation("not a wasm binary")
		}
		var cursor = 8
		func byte() -> UInt8 { defer { cursor += 1 }; return bytes[cursor] }
		func leb() -> Int {
			var result = 0
			var shift = 0
			while true {
				let chunk = byte()
				result |= Int(chunk & 0x7f) << shift
				if chunk & 0x80 == 0 { return result }
				shift += 7
			}
		}
		while cursor < bytes.count {
			let section = byte()
			let size = leb()
			let end = cursor + size
			guard section == 7 else {
				cursor = end
				continue
			}
			var names: [String] = []
			for _ in 0..<leb() {
				let length = leb()
				names.append(String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self))
				cursor += length
				_ = byte()  // kind
				_ = leb()   // index
			}
			return names
		}
		return []
	}

	private static func llvmNM(swiftBin: String) -> String? {
		let environment = ProcessInfo.processInfo.environment
		var candidates: [String] = []
		if let override = environment["WEBUI_LLVM_NM"], !override.isEmpty { candidates.append(override) }
		candidates.append((swiftBin as NSString).deletingLastPathComponent + "/llvm-nm")
		for probe in [
			(executable: "/usr/bin/which", arguments: ["llvm-nm"]),
			(executable: "/usr/bin/xcrun", arguments: ["--find", "llvm-nm"]),
		] {
			guard let found = try? run(probe.executable, probe.arguments) else { continue }
			let trimmed = found.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { candidates.append(trimmed) }
		}
		let toolchains = (environment["HOME"] ?? "") + "/Library/Developer/Toolchains"
		for entry in (try? FileManager.default.contentsOfDirectory(atPath: toolchains)) ?? [] {
			candidates.append(toolchains + "/" + entry + "/usr/bin/llvm-nm")
		}
		return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
	}

	private static func run(_ executable: String, _ arguments: [String]) throws -> String {
		guard FileManager.default.isExecutableFile(atPath: executable) else { return "" }
		let process = Process()
		process.executableURL = URL(fileURLWithPath: executable)
		process.arguments = arguments
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		try process.run()
		// drain before waiting — `llvm-nm --defined-only` on the counter island
		// prints 70,296 bytes, past the 64 KiB pipe buffer, so waiting first
		// deadlocks the audit (the child blocks writing, this process blocks on
		// `waitUntilExit`).
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return String(data: data, encoding: .utf8) ?? ""
	}


	private static func copyFile(from: String, to: String) throws {
		try FileManager.default.createDirectory(
			at: URL(fileURLWithPath: to).deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		if FileManager.default.fileExists(atPath: to) {
			try FileManager.default.removeItem(atPath: to)
		}
		try FileManager.default.copyItem(atPath: from, toPath: to)
	}
}

enum WebUIIslandError: Error, CustomStringConvertible {
	case usage(String)
	case buildFailed(Int32)
	case artifactMissing(String)
	case stripFailed
	case gzipFailed(String)
	case manifestFailed(String)
	case productsFailed([String])
	case artifactViolation(String)
	var description: String {
		switch self {
		case .usage(let reason): return "wasm-island: \(reason)"
		case .buildFailed(let code): return "wasm island cross-build failed with exit \(code)"
		case .artifactMissing(let path): return "built island artifact missing at \(path)"
		case .stripFailed: return "custom-section strip of the island artifact failed"
		case .gzipFailed(let path): return "gzip of the island artifact failed at \(path)"
		case .manifestFailed(let reason): return "islands manifest: \(reason)"
		case .productsFailed(let products): return "island build failed for \(products.joined(separator: ", "))"
		case .artifactViolation(let reason): return "island artifact contract violated: \(reason)"
		}
	}
}
