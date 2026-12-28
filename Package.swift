// swift-tools-version: 6.0
import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "no-webui",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "WebUI",
            targets: ["WebUI"]
        ),
        .library(
            name: "WebUIDesignSystem",
            targets: ["WebUIDesignSystem"]
        ),
        .library(
            name: "WebUIChart",
            targets: ["WebUIChart"]
        ),
        .library(
            name: "WebUIAuth",
            targets: ["WebUIAuth"]
        ),
        .library(
            name: "WebUIServer",
            targets: ["WebUIServer"]
        ),
        .library(
            name: "WebUIHost",
            targets: ["WebUIHost"]
        ),
        // the host-side build library: gzip, generated-source emission and the asset
        // manifest, shared by the framework's own tool and a consumer's tool (a plugin
        // cannot import a library, so the plugin ships this and invokes a tool).
        .library(
            name: "WebUIBuild",
            targets: ["WebUIBuild"]
        ),
        .library(
            name: "WebUIBlocks",
            targets: ["WebUIBlocks"]
        ),
        .plugin(
            name: "WebUIIslandPlugin",
            targets: ["WebUIIslandPlugin"]
        ),
        // a consumer attaches this plugin and ships an `Assets/webui-assets.json`; the
        // plugin runs the framework's tool over it on every build.
        .plugin(
            name: "WebUIEmbedPlugin",
            targets: ["WebUIEmbedPlugin"]
        ),
        // the wire leaf: the foundation-free shared core (json, escaping, the
        // attribute model, the http model), the markup DSL, the island
        // contract and the opt-in rawdog payload bridge — one target, because
        // they are one layering (shared → markup → wire → raw) and a product
        // boundary between them only re-exported each layer upward.
        .library(
            name: "WebUIWire",
            targets: ["WebUIWire"]
        ),
        // the 2d canvas leaf (D7): the batched display-list encoders, the
        // camera, the spatial index's consumer side and the two pi-5 resource
        // ceilings (32 MiB decoded bitmaps, 16 dirty tiles). depends on the
        // wire leaf only and stays foundation-free: it builds for the embedded
        // wasm sdk.
        .library(
            name: "WebUICanvas",
            targets: ["WebUICanvas"]
        ),
        // the canvalite workspace (D8): the scene, its input state machine and
        // the display-list renderer. the island product is the executable below;
        // this library is what the probe renders its server fallback from, so the
        // first paint and the mounted artifact cannot drift.
        .library(
            name: "WebUICanvaWorkspace",
            targets: ["WebUICanvaWorkspace"]
        ),
        // the phase-4 workspace grid (D14): the sparse 64x16 cell store, the
        // lazy formula dag, the canvas grid renderer and the Excel-compatible
        // clipboard. the island product below is the browser half; this library
        // is the server fallback, the probe's seed and the test surface.
        .library(
            name: "WebUIWorkspaces",
            targets: ["WebUIWorkspaces"]
        ),
        // the sync leaf (D10): the pure-swift crdt engine and the collaborative
        // undo manager. foundation-free and embedded-swift-clean, so the server
        // and the browser wasm run the same convergence code. depends on the
        // wire leaf only (the `HLC` stamp is wire vocabulary).
        .library(
            name: "WebUISync",
            targets: ["WebUISync"]
        ),
        .library(
            name: "WebUIClientRuntime",
            targets: ["WebUIClientRuntime"]
        ),
        .library(
            name: "WebUIChartSpec",
            targets: ["WebUIChartSpec"]
        ),
        // the wave-3 acceptance demo (`--basic`, the default) and the auth demo
        // (`--auth`) in one binary.
        .executable(
            name: "WebUIExample",
            targets: ["WebUIExample"]
        ),
        // the probes and the benchmark: `--styled`, `--cascade`, `--event-deck`
        // and `bench` (render µs, bytes per page, allocs/render, peak RSS).
        .executable(
            name: "WebUIProbe",
            targets: ["WebUIProbe"]
        ),
        // the static generator (default, or `--generate <path>`), the live
        // showcase (`--serve`) and one standalone block (`--block <name>`).
        .executable(
            name: "WebUIShowcase",
            targets: ["WebUIShowcase"]
        ),
        .executable(
            name: "WebUISmokeTest",
            targets: ["WebUISmokeTest"]
        ),
        // the signature pad's island artifact (n3c-fix): a capability product
        // the phase-2 page mounts, so its wasm is cross-built by
        // `plugin wasm-island` like every other island's.
        .executable(
            name: "WebUISignatureIsland",
            targets: ["WebUISignatureIsland"]
        ),
        // the smoke bundle (C4-G): one artifact hosting the counter, width-probe
        // and validate members — the multi-capability proof the smoke page and
        // `gate smoke` exercise beside the eight standalone islands.
        .executable(
            name: "WebUISmokeBundle",
            targets: ["WebUISmokeBundle"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-log.git", "1.0.0"..<"2.0.0"),
        .package(url: "https://github.com/apple/swift-nio.git", "2.0.0"..<"3.0.0"),
        // rawdog is pinned by URL, not by a `../rawdog` sibling checkout: a
        // standalone clone (a raspberry pi 5, ci, a fresh workstation) has no
        // sibling directories, so a local pin cannot resolve there. 22.2.0 is
        // the release that carries the `RAW_p256` product (secp256r1
        // verification) `WebUIAuth` links against.
        .package(url: "https://github.com/tannerdsilva/rawdog.git", from: "22.2.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "603.0.0"..<"604.0.0"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", "2.6.0"..<"3.0.0"),
    ],
    targets: [

        // ── Web UI Framework ─────────────────────────────────────
        // the zero-dep leaf. it still needs libm on linux: `Double.rounded()`
        // lowers to a plain `round` call, and an island product pulls in no
        // other target that would bring libm along. apple platforms get their
        // math from libSystem, so the setting is linux-only.
        .target(
            name: "WebUIWire",
            dependencies: [
                // `@IslandPayload` is declared here — an island may import the
                // shared layer only, so the declaration cannot live in the host
                // design-system module. a macro target is compile-time only: it
                // contributes no symbol to an island artifact.
                "WebUIDesignSystemMacros",
                // opt-in: rawdog-native fixed-layout payloads. the bridge lives
                // in this target; nothing on the string-island path instantiates
                // it, so a string island still links no rawdog code.
                .product(name: "RAW", package: "rawdog"),
            ],
            // `HostCalls.swift` declares the hostcall ABI with
            // `@_extern(wasm, module:name:)`. the syntax is behind the `Extern`
            // experimental feature: without this setting the compiler reports
            // "expected '{' in body of function declaration" at each
            // declaration (S1 measured it). the declarations themselves are
            // `#if os(WASI)`, so a host build never parses them.
            swiftSettings: [
                .enableExperimentalFeature("Extern"),
            ],
            linkerSettings: [
                // `Double.rounded()` lowers to a plain `round` call, and an
                // island product pulls in no other target that would bring libm
                // along. apple platforms get their math from libSystem, so the
                // setting is linux-only.
                .linkedLibrary("m", .when(platforms: [.linux])),
                // the embedded `_Concurrency` archive carries the donate entry
                // point (`swift_task_donateThreadToGlobalExecutorUntil`) but
                // leaves its `...Impl` undefined; the cooperative executor and
                // its `RunLoopExecutor` conformance live in this archive, which
                // SwiftPM does not add on its own (S1). declared here — not on
                // the island runtime — because a leaf-only workspace kernel
                // links this target without the runtime and still exports
                // `webui_pump`. scoped to wasi: a global `-Xlinker` flag also
                // lands on the host link of the macro targets in the graph,
                // where ld rejects a wasm archive. the archive is referenced
                // only by the `WEBUI_CLIENT_ABI` code path, so an ordinary
                // island's link does not pull its members in.
                .linkedLibrary("swift_ConcurrencyDefaultExecutor", .when(platforms: [.wasi])),
            ]
        ),
        // the 2d canvas leaf (D7). geometry and the spatial index live in the
        // wire leaf (an island that draws links the wire only); this target is
        // the sink side — the display-list/webgl2/recording contexts, the
        // camera, and the two resource ceilings. no foundation, no logging,
        // no nio: it must compile for the embedded wasm sdk.
        .target(
            name: "WebUICanvas",
            dependencies: [
                "WebUIWire",
            ]
        ),
        // the canvalite scene and its shell (D8). pure value types: the document,
        // the camera, the gizmo/snap math, the binary pointer-frame decoder and
        // the display-list renderer. foundation-free, so it builds for wasm32.
        .target(
            name: "WebUICanvaWorkspace",
            dependencies: [
                "WebUICanvas",
                "WebUIWire",
            ]
        ),
        // the phase-4 grid engine (D14) and the phase-5 document model (D15).
        // pure value types: the sparse store, the lexer/parser/evaluator, the
        // dirty dag, the frame resolver, the display-list renderer, the
        // clipboard codec, and the document schema/steps/paste normalizer.
        // foundation-free, no async and no i/o, so the embedded wasm sdk builds
        // it — and the same code runs on the server, in the worker and in the
        // tests. the document side is backed by the sync leaf's crdts.
        .target(
            name: "WebUIWorkspaces",
            dependencies: [
                "WebUICanvas",
                "WebUISync",
                "WebUIWire",
            ]
        ),
        // the sync engine (D10). value types only: the ordering key, the lww
        // map, the fugue sequence, the cycle-free tree, the state vector and
        // the bounded edit history. no foundation, no logging, no async and no
        // i/o — it must compile for the embedded wasm sdk, because the browser
        // runs this same code against the server's ops.
        .target(
            name: "WebUISync",
            dependencies: [
                "WebUIWire",
            ]
        ),
        .target(
            name: "WebUI",
            dependencies: [
                // the wire leaf: the shared core, the markup DSL and the flat
                // arena (`@_exported`, so a `WebUI` consumer sees
                // `View`/`Div`/`ViewNode` unchanged), and the typed island
                // contract (protocols + envelope) — never the wasi runtime.
                "WebUIWire",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_hex", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                .product(name: "RAW_hmac", package: "rawdog"),
            ],
            plugins: [
                "WebUIBuildPlugin",
            ]
        ),
        // ── capability islands ───────────────────────────────────
        // four narrow targets instead of one grab-bag:
        //   wire      the contract both sides implement (envelope, payload
        //             pair, base64 armor, the one utf-8 scanner)
        //   runtime   the wasi harness + entry installers (wasm-only code)
        //   capability logic, one target per capability
        //   fixtures  the smoke/test capability implementations
        // an island product depends on wire + runtime + ITS OWN logic, so its
        // dependency set (and its build invalidation) is its capability set.
        // everything here must stay foundation-free: it builds for wasm32-wasi.
        .target(
            name: "WebUIClientRuntime",
            dependencies: [
                "WebUIWire",
            ],
            linkerSettings: [
                // embedded swift on wasm leaves the stdlib's unicode
                // normalization tables out of the link (the `_swift_stdlib_*`
                // symbols jsonvalue and string comparison reference); the sdk
                // ships them as a static archive. declared here, scoped to wasi,
                // so every island product inherits it — and so a host link (a
                // macro dylib, say) never sees a wasm archive. this used to ride
                // the plugin as a global -Xswiftc flag, which broke exactly that
                // host link once an island depended on a macro-bearing package.
                //
                // the concurrency archive is NOT here: it belongs to
                // `WebUIWire`, because a leaf-only workspace kernel links the
                // wire without this runtime and still exports `webui_pump`.
                .linkedLibrary("swiftUnicodeDataTables", .when(platforms: [.wasi])),
            ]
        ),
        // arc b's proof capability: a typed chart spec + its renderer.
        .target(
            name: "WebUIChartSpec",
            dependencies: [
                // the renderer's figure/figcaption frame is the markup DSL, its
                // svg subtree takes its trust token from the shared leaf, and
                // the island contract is the wire — all one target now.
                "WebUIWire",
            ]
        ),
        // the smoke-page capability implementations (validate, width probe,
        // counter). each one is an island body in the markup DSL, so the host
        // mount and the artifact run the same `body`.
        .target(
            name: "WebUIIslandFixtures",
            dependencies: [
                "WebUIWire",
            ]
        ),
        // the smoke bundle's client feature (C4-K-fix): a `.domOps` feature
        // that declares no channel (bound to `FeatureChannel.domAction`), so
        // the smoke bundle's union grant grants `.domOps` and the bundle
        // proves the engine's action delivery and boot frame tick. a
        // dependency of `WebUISmokeBundle` only — no product of its own.
        .target(
            name: "WebUISmokeFeatures",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIWire",
            ]
        ),
        // the probes and the benchmark in one binary: `--styled` (the
        // styled-element comparisons), `--cascade` (the W5.3 host-cascade pair),
        // `--event-deck` (the wave-4 deck) and `bench` (the render bench — µs,
        // bytes, allocs/render, peak RSS). the union of the four dependency sets.
        .executableTarget(
            name: "WebUIProbe",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                // the bench renders the hydration smoke view and the full
                // showcase, both of which live in WebUIBlocks.
                "WebUIBlocks",
                // the canva probe renders the workspace's server fallback from
                // the same body the island artifact runs.
                "WebUICanvaWorkspace",
                // the phase-2 page mounts the signature pad as a capability
                // island beside the workspace, so the probe renders its region
                // from the same library the artifact links.
                "WebUISignaturePad",
                // the D17 fixture mode encodes the real webgl2 stream the
                // browser probe renders.
                "WebUICanvas",
                // the phase-4 sheets probe renders the same seed the grid
                // island mounts.
                "WebUIWorkspaces",
                // the event deck is a hosted page: the server + its lifecycle.
                "WebUIServer",
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),

        .executableTarget(
            name: "WebUIValidateIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIIslandFixtures",
                // `Main.swift` names `JSONValue` directly; the import was
                // reaching the leaf transitively before the merge.
                "WebUIWire",
            ]
        ),
        // the reference product for the resizable-island contract: its entry
        // is one `IslandEntry.run` call, and the harness decodes the mount
        // envelope's input and measured width.
        .executableTarget(
            name: "WebUIWidthProbeIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIIslandFixtures",
            ]
        ),
        // the interactive proof product: its whole entry is one call to
        // `IslandEntry.run`, which installs both the renderer and the local
        // action dispatch.
        .executableTarget(
            name: "WebUICounterIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIIslandFixtures",
            ]
        ),
        // the in-repo bundle fixture (C4-G): one `IslandBundle` artifact over the
        // three smoke fixtures plus the smoke DOM-action feature (C4-K-fix). the
        // `@main` type is the whole entry — the `IslandBundle` extension owns
        // `main()`, so the target has no `main.swift`.
        .executableTarget(
            name: "WebUISmokeBundle",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIIslandFixtures",
                "WebUISmokeFeatures",
            ]
        ),
        // arc b's proof product: a typed chart spec crosses the boundary as a
        // versioned binary frame and re-renders at the measured width.
        .executableTarget(
            name: "WebUIChartIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUIChartSpec",
            ]
        ),
        // d8's phase-2 proof product: the ten-thousand-shape editing workspace.
        // its grant is `.graphics` only, so the artifact imports
        // `webui_gfx.canvas_flush` and the plugin's import audit pins that.
        .executableTarget(
            name: "WebUICanvaWorkspaceIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUICanvas",
                "WebUICanvaWorkspace",
                "WebUIWire",
            ]
        ),
        // the signature pad's capability library (n3c-fix): the state machine,
        // the stroke display list and the region markup. it sits beside
        // `WebUICanvas` in the shared layer — foundation-free, no host door — so
        // the product below can link it into an embedded wasm build.
        .target(
            name: "WebUISignaturePad",
            dependencies: [
                "WebUICanvas",
                "WebUIWire",
            ]
        ),
        // the signature pad's proof product (n3c-fix): the pad as a real
        // capability island, mounted beside the canva workspace on the phase-2
        // page. its grant is `.graphics` + `.input`.
        .executableTarget(
            name: "WebUISignatureIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUISignaturePad",
                "WebUIWire",
            ]
        ),
        // d14's phase-4 proof product: the million-row canvas grid. it grants
        // `.graphics` (the sheet's display list) and `.worker` (the cascade a
        // host worker evaluates), and exports one product door for the page's
        // clipboard/scroll/stats calls and one for the worker's result.
        .executableTarget(
            name: "WebUIWorkspacesIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUICanvas",
                "WebUIWorkspaces",
                "WebUIWire",
            ]
        ),
        // d16's phase-5 proof product: the document editor. the document model
        // lives in the artifact; the shim drives it through one json door and
        // paints the caret on its own canvas from the geometry the door
        // returns. the grant is `.graphics` only — presence and the durable
        // document ride the shim's own websocket, not a host import.
        .executableTarget(
            name: "WebUIEditorIsland",
            dependencies: [
                "WebUIClientRuntime",
                "WebUICanvas",
                "WebUIWorkspaces",
                "WebUIWire",
            ]
        ),
        .target(
            name: "WebUIDesignSystem",
            dependencies: [
                "WebUI",
                "WebUIDesignSystemMacros",
                // the data sheet renders from the real grid engine (D14)
                // rather than a static cell list.
                "WebUIWorkspaces",
                .product(name: "Logging", package: "swift-log"),
            ],
            plugins: [
                "WebUIBuildPlugin",
            ]
        ),
        .target(
            name: "WebUIChart",
            dependencies: [
                "WebUI",
                "WebUIChartSpec",
            ]
        ),
        .target(
            name: "WebUIServer",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                // the typed request/response model and the cookie types it
                // carries (`HTTPResponse.cookies`) live on the wire leaf.
                "WebUIWire",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]
        ),
        // passkeys: cbor -> cose -> authenticator data -> wire types -> stores
        // and ceremonies -> the p-256 verifier -> views and the js bridge. the
        // crypto is rawdog's; nothing here imports Foundation.
        .target(
            name: "WebUIAuth",
            dependencies: [
                "WebUI",
                // the deprecated cookie re-export shims resolve here.
                "WebUIWire",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                .product(name: "RAW_argon2", package: "rawdog"),
                .product(name: "RAW_p256", package: "rawdog"),
            ],
            // `Assets/` is consumed by `WebUIEmbedPlugin`, not compiled: excluding it keeps
            // swiftpm from warning about files it does not know how to handle (the plugin
            // reads them through its own context, which exclusion does not affect).
            exclude: ["Assets"],
            plugins: [
                "WebUIEmbedPlugin",
            ]
        ),
        // design A: the composition point. the only target that imports both the
        // server and auth, which is what keeps `WebUIServer` free of auth.
        .target(
            name: "WebUIHost",
            dependencies: [
                "WebUI",
                "WebUIServer",
                "WebUIAuth",
                // `SessionPages.plainDocument` builds its default document through
                // `WebUIDocument(rendered:)`, so the host target names the design
                // system product directly (previously reached through `WebUIServer`).
                "WebUIDesignSystem",
                // the lifecycle half: the host's services (the idle-session
                // reaper, and the hosting service beside it) run inside a
                // `ServiceGroup`, so this target links the framework directly
                // rather than making every consumer re-export it.
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                // the off-pool half: `PasswordThreadPoolService` owns a
                // `NIOThreadPool`, so argon2 work never occupies a cooperative
                // thread. `WebUIAuth` itself stays NIO-free.
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        ),

        // ── Asset Build Library (host-side) ──────────────────────
        // the logic the framework's asset tool and a consumer's tool share, promoted out
        // of the asset tool so there is one implementation of gzip, emission and the
        // manifest. host-only by construction: it may import Foundation and links the
        // wire leaf (for the minifier and the prose guard) — the client never sees any of it.
        .target(
            name: "WebUIBuild",
            dependencies: [
                // sha-256 comes from rawdog directly, NOT through WebUI: WebUI's own asset
                // plugin invokes `WebUITool`, which depends on this library, so a WebUI
                // dependency here is a manifest cycle SwiftPM refuses. the minifier and the
                // prose guard moved to the wire leaf, which WebUI itself depends on. see
                // `Hash.swift`.
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                // the minifier and the prose guard live in the shared wire leaf, which
                // WebUI itself depends on: `minifyCSS` is called by the renderer
                // (`HTMLDocument`), and `ProseGuard` is `package`-level, so a consumer's
                // tool meets both there without a WebUI dependency (which would cycle
                // through WebUI's own asset plugin -> `WebUITool` -> this library).
                .target(name: "WebUIWire"),
            ]
        ),

        // ── Tool (assets / icons / wasm) ─────────────────────────
        // one executable, three subcommands: the asset embedder, the svg icon
        // generator/linter, and the island-artifact validator/stripper/gzipper.
        // each subcommand is its former binary's entry, unchanged; the union of
        // the three dependency sets is declared here.
        .executableTarget(
            name: "WebUITool",
            dependencies: [
                // the minifier and the layout rules live in the wire leaf, so the
                // minified sheet is produced at BUILD time (and therefore
                // compressible at build time — the runtime has no compressor).
                .target(name: "WebUIWire"),
                // the gzip/emit internals live in WebUIBuild; the tool is a CLI over them.
                .target(name: "WebUIBuild"),
                .product(name: "RAW_sha256", package: "rawdog"),
            ]
        ),

        // ── @Theme Macro ────────────────────────────────────────
        .macro(
            name: "WebUIDesignSystemMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),

        // ── Example ──────────────────────────────────────────────
        // `--basic` (the default) is the wave-3 acceptance demo; `--auth` is the
        // password + passkey demo. the union of the two former targets' deps.
        .executableTarget(
            name: "WebUIExample",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIServer",
                "WebUIAuth",
                "WebUIHost",
                .product(name: "RAW", package: "rawdog"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]
        ),

        // ── Showcase ─────────────────────────────────────────────
        // no selector (or `--generate <path>`) renders the static artifact,
        // `--serve` hosts the live showcase, `--block <name>` hosts one
        // standalone block. the union of the three former targets' deps.
        .executableTarget(
            name: "WebUIShowcase",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
                "WebUIBlocks",
                "WebUIServer",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
            ]
        ),

        // ── Smoke/demo server (hosted by the serve/gate plugins) ──
        .executableTarget(
            name: "WebUISmokeTest",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
                "WebUIBlocks",
                "WebUIServer",
                // the resizable probe's shared logic (host + wasm sides).
                "WebUIIslandFixtures",
                "WebUIChartSpec",
                // the typed island conformers escape their fallback markup
                // with the wire leaf's htmlEscape.
                "WebUIWire",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ],
            // `Assets/` is consumed by `WebUIEmbedPlugin`, not compiled: excluding it keeps
            // swiftpm from warning about files it does not know how to handle (the plugin
            // reads them through its own context, which exclusion does not affect).
            exclude: ["Assets"],
            plugins: [
                "WebUIEmbedPlugin",
            ]
        ),

        // ── Live showcase server (serves the full showcase, swift-generated) ──
        // the `--serve` mode now lives in the merged WebUIShowcase target above.

        // ── Host-cascade probe (W5.3 browser gate) ──────────────────────────
        // the `--cascade` mode now lives in the merged WebUIProbe target above.

        // ── Blocks: standalone page scaffolds, composed from the existing set ──
        .target(
            name: "WebUIBlocks",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
            ]
        ),
        // the `--block` mode now lives in the merged WebUIShowcase target above.

        // ── Plugins ──────────────────────────────────────────────
        .plugin(
            name: "WebUIBuildPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "WebUITool"),
            ]
        ),
        // the file half of the asset toolkit: a target shipping `Assets/webui-assets.json`
        // attaches this; the plugin runs the framework's own tool over the manifest.
        .plugin(
            name: "WebUIEmbedPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "WebUITool"),
            ]
        ),
        .plugin(
            name: "WebUIBudgetPlugin",
            capability: .command(
                intent: .custom(
                    verb: "budget",
                    description: "Fail when any shipped surface (engine, design-system sheet, shell, island artifact) exceeds its pinned size ceiling. Read-only; no sandbox flag needed."
                )
            )
        ),
        .plugin(
            name: "WebUIIslandPlugin",
            capability: .command(
                intent: .custom(
                    verb: "wasm-island",
                    description: "Cross-build a capability island product (e.g. WebUIValidateIsland) with the wasm SDK into .build/wasm-island-scratch, then copies the stripped artifact to .build/out/Products/… (requires --disable-sandbox)."
                )
            ),
            dependencies: [
                .target(name: "WebUITool"),
            ]
        ),
        .plugin(
            name: "WebUIShowcasePlugin",
            capability: .command(
                intent: .custom(
                    verb: "showcase",
                    description: "Generate the WebUI Showcase HTML page into designer/previews/."
                ),
                permissions: [
                    .writeToPackageDirectory(reason: "write designer/previews/showcase.html"),
                ]
            ),
            dependencies: [
                .target(name: "WebUIShowcase"),
            ]
        ),
        // `dev`: serve / showcase-serve / probe. SwiftPM's command capability
        // carries exactly one custom verb, and `performCommand` never receives
        // the invoking verb — so the subcommand is dispatched from the first
        // argument inside the plugin.
        .plugin(
            name: "WebUIDevPlugin",
            capability: .command(
                intent: .custom(
                    verb: "dev",
                    description: "serve / showcase-serve / probe (serve and showcase-serve require --disable-sandbox)."
                ),
                permissions: [
                    .allowNetworkConnections(scope: .local(ports: [9123]),
                                              reason: "connect-probe port 9123"),
                ]
            ),
            dependencies: [
                .target(name: "WebUISmokeTest"),
                .target(name: "WebUIShowcase"),
            ]
        ),
        // `gate`: smoke / fullstack-smoke. each gate hosts its own server,
        // checks it, and tears it down (bind requires --disable-sandbox).
        .plugin(
            name: "WebUIGatePlugin",
            capability: .command(
                intent: .custom(
                    verb: "gate",
                    description: "smoke / fullstack-smoke — self-contained gates: hosts the server, checks it, tears down (requires --disable-sandbox)."
                )
            ),
            dependencies: [
                .target(name: "WebUISmokeTest"),
            ]
        ),

        // ── Tests ────────────────────────────────────────────────
        // six aligned suites: the framework core, the server surface, auth,
        // the build toolchain, the design-system macros, and the canvas /
        // workspace leaf.
        .testTarget(
            name: "WebUIServerTests",
            dependencies: [
                "WebUIHost",
                "WebUIServer",
                "WebUIAuth",
                // the auth-demo magnet drives the example target's own `AuthDemo`
                // composition (config seams, redirect policy, hosted document).
                "WebUIExample",
            ]
        ),
        .testTarget(
            name: "WebUITests",
            dependencies: [
                "WebUI",
                "WebUIWire",
                // the host build of the entry harness is a no-op, and the
                // unified-island tests call `IslandEntry.run` on exactly that
                // build to prove the call site needs no `#if os(WASI)`.
                "WebUIClientRuntime",
                "WebUIChartSpec",
                // the island fixtures' bodies are `ViewNode`s and the harness
                // lives in the merged framework module, so the suite names both.
                "WebUIIslandFixtures",
                // the canva product's `InteractiveIsland` conformance lives in
                // the product target (the island plugin parses its grant), so
                // `CanvaIslandTests` drives the shipped conformance rather than
                // a test-local copy of it.
                "WebUICanvaWorkspaceIsland",
                // d14's product conformance (N3b): SheetsLite's `InteractiveIsland`
                // + `WorkerCompute` declaration lives in the product target for the
                // same reason, and `SheetIslandTests` drives it with a HostTestRig.
                "WebUIWorkspacesIsland",
                // the signature pad (N3c-fix): its grant lives in the product
                // target and its state machine in the capability library, so the
                // suite names both — the shipped conformance is what it drives.
                "WebUISignatureIsland",
                "WebUISignaturePad",
                "WebUIDesignSystem",
                .product(name: "RAW", package: "rawdog"),
                "WebUIChart",
                "WebUIAuth",
                "WebUIServer",
                "WebUIBlocks",
                // the typed http model's header collection is nio's own
                // `HTTPHeaders` (case-insensitive by construction), so the
                // model tests link NIOHTTP1 directly.
                .product(name: "NIOHTTP1", package: "swift-nio"),
                // the admission seam answers a refused channel that carries no
                // codec, so its responder is driven over a raw embedded channel.
                .product(name: "NIOEmbedded", package: "swift-nio"),
                // the surface pins reference the toolkit's public types (STABILITY.md
                // change discipline).
                "WebUIBuild",
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "Logging", package: "swift-log"),
                // the crypto suite pins the rawdog primitives the framework
                // facade now points callers at.
                .product(name: "RAW_hex", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                .product(name: "RAW_hmac", package: "rawdog"),
            ],
            resources: [.copy("orphan-class-baseline.txt"), .copy("Fixtures")]
        ),
        // the build toolchain: the asset tool carries the token surface (T9
        // pruning), so its pruner is unit-tested in-process and its CLI is
        // exercised as a subprocess; the wasm suite runs the merged tool as a
        // subprocess, so a build that never produced the binary must not turn
        // the run into a silent skip.
        .testTarget(
            name: "WebUIBuildTests",
            dependencies: [
                "WebUIBuild",
                "WebUIWire",
                "WebUITool",
                // the devx suite (N4b) drives the server's dev reload door on a
                // real socket: a command plugin's module is not importable from a
                // test target (SwiftPM refuses plugin → library edges), so the
                // door the `gate release`/`dev watch` verbs use is proven where
                // it is implemented — the server — rather than through the plugin.
                "WebUIServer",
                .product(name: "RAW_sha256", package: "rawdog"),
            ]
        ),
        .testTarget(
            name: "WebUIAuthTests",
            dependencies: [
                "WebUIAuth",
                "WebUI",
                // proves the deprecated shims are the moved shared types, and
                // the passkey tests construct `Epoch`-stamped fixtures and
                // base64url documents by hand, so they link the same leaves
                // the target does.
                "WebUIWire",
                .product(name: "RAW_sha256", package: "rawdog"),
            ],
            // the browser-generated webauthn fixtures P5 pins the real es256
            // verifier against.
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "WebUIDesignSystemMacroTests",
            dependencies: [
                "WebUIDesignSystem",
                "WebUIDesignSystemMacros",
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            ]
        ),
        // the canvas leaf's suite (D7): geometry layout, the quadtree marquee
        // on 10k nodes, the display-list byte layout, the camera's focal zoom,
        // and the two resource ceilings' exact byte accounting.
        .testTarget(
            name: "WebUIWorkspaceTests",
            dependencies: [
                "WebUICanvas",
                "WebUICanvaWorkspace",
                "WebUIWire",
                // D14's grid engine: the store, the formula dag, the renderer
                // and the clipboard are value types the suite drives directly.
                "WebUIWorkspaces",
                // D10's convergence gate: the fuzz suite drives WebUISync's
                // CRDTs and its edit history.
                "WebUISync",
            ]
        ),
    ]
)
