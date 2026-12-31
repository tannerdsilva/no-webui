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
		// when this package vendors the framework island (`designer/assets/islands/`),
		// a fresh `WebUIChartIsland` build refreshes the checked-in copy. a package
		// that does not vendor it is left untouched.
		Self.syncVendedIslands(builtIslands: builtIslands, packageDir: packageDir)
		let builtCount = builtIslands.count + builtBundles.count
		let tally = (
			builtIslands.map { "\($0.name)=\($0.bytes)B/\($0.gzipBytes)B gz" }
				+ builtBundles.map { "\($0.name)=\($0.bytes)B/\($0.gzipBytes)B gz (\($0.members.count) members)" }
		).joined(separator: ", ")
		print("WebUIIsland: \(builtCount)/\(products.count) product(s) ready with \(sdk) [\(tally)] — manifest \(Self.packageRelative(manifest, packageDir: packageDir))")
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
