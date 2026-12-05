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
            name: "WebUICore",
            targets: ["WebUICore"]
        ),
        // the markup leaf: the flat arena and the same-Swift markup DSL, shared
        // by the host (through `WebUICore`) and by every island (through
        // `WebUIIslandWire`). one product so an island author can name it.
        .library(
            name: "WebUIMarkup",
            targets: ["WebUIMarkup"]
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
        // the passkey product: a leaf that carries the two webauthn ceremonies,
        // their stores, the browser bridge, and the views that emit it.
        .library(
            name: "WebUIPasskey",
            targets: ["WebUIPasskey"]
        ),
        .library(
            name: "WebUIDesignSystemCore",
            targets: ["WebUIDesignSystemCore"]
        ),
        .library(
            name: "WebUIServer",
            targets: ["WebUIServer"]
        ),
        // design B's application-state target and design A's multi-tenant host.
        // both are declared by the spine (stage 0) rather than by the agent that
        // fills them, so stage 1's three parallel agents never edit this file.
        .library(
            name: "WebUIState",
            targets: ["WebUIState"]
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
        .library(
            name: "WebUIIslandWire",
            targets: ["WebUIIslandWire"]
        ),
        .library(
            name: "WebUIIslandRuntime",
            targets: ["WebUIIslandRuntime"]
        ),
        // opt-in: rawdog-native fixed-layout payloads, linked only by islands
        // that ask for it (string islands stay rawdog-free).
        .library(
            name: "WebUIIslandWireRAW",
            targets: ["WebUIIslandWireRAW"]
        ),
        .executable(
            name: "WebUIExample",
            targets: ["WebUIExample"]
        ),
        .executable(
            name: "WebUIEventDeck",
            targets: ["WebUIEventDeck"]
        ),
        .executable(
            name: "WebUIAuthExample",
            targets: ["WebUIAuthExample"]
        ),
        .executable(
            name: "WebUIShowcase",
            targets: ["WebUIShowcase"]
        ),
        .executable(
            name: "WebUICascadeProbe",
            targets: ["WebUICascadeProbe"]
        ),
        .executable(
            name: "WebUISmokeTest",
            targets: ["WebUISmokeTest"]
        ),
        .executable(
            name: "WebUIShowcaseServer",
            targets: ["WebUIShowcaseServer"]
        ),
        // the repo's first benchmark target (plan §12 / task 0.7): render µs,
        // bytes per page, peak RSS, and the allocation column (libmalloc's
        // `malloc_logger` on macOS; `n/a (platform)` elsewhere).
        .executable(
            name: "WebUIBench",
            targets: ["WebUIBench"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-log.git", "1.0.0"..<"2.0.0"),
        .package(url: "https://github.com/apple/swift-nio.git", "2.0.0"..<"3.0.0"),
        // rawdog is pinned by URL, not by a `../rawdog` sibling checkout: a
        // standalone clone (a raspberry pi 5, ci, a fresh workstation) has no
        // sibling directories, so a local pin cannot resolve there. 22.2.0 is
        // the release that carries the `RAW_p256` product (secp256r1
        // verification) `WebUIPasskey` links against.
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
            name: "WebUISharedCore",
            linkerSettings: [
                .linkedLibrary("m", .when(platforms: [.linux])),
            ]
        ),
        .target(
            name: "WebUIMarkup",
            dependencies: [
                "WebUISharedCore",
            ]
        ),
        .target(
            name: "WebUICore",
            dependencies: [
                "WebUISharedCore",
                // the markup DSL and the flat arena: `@_exported`, so a
                // `WebUICore` consumer sees `View`/`Div`/`ViewNode` unchanged.
                "WebUIMarkup",
                // the typed island contract: host targets need the wire
                // (protocols + envelope), never the wasi runtime.
                "WebUIIslandWire",
                .product(name: "Logging", package: "swift-log"),
            ],
            plugins: [
                "WebUIIconPlugin",
            ]
        ),
        .target(
            name: "WebUI",
            dependencies: [
                "WebUICore",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_hex", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                .product(name: "RAW_hmac", package: "rawdog"),
            ],
            plugins: [
                "WebUIAssetPlugin",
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
            name: "WebUIIslandWire",
            dependencies: [
                "WebUISharedCore",
                // the same markup DSL the host renders with: an island's body
                // is a `ViewNode`, so the leaf is the wire's one render edge.
                "WebUIMarkup",
                // `@IslandPayload` is declared here — an island may import the
                // shared layer only, so the declaration cannot live in the host
                // design-system module. a macro target is compile-time only: it
                // contributes no symbol to an island artifact.
                "WebUIDesignSystemMacros",
            ]
        ),
        .target(
            name: "WebUIIslandRuntime",
            dependencies: [
                "WebUIIslandWire",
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
                .linkedLibrary("swiftUnicodeDataTables", .when(platforms: [.wasi])),
            ]
        ),
        // arc b's proof capability: a typed chart spec + its renderer.
        .target(
            name: "WebUIChartSpec",
            dependencies: [
                "WebUIIslandWire",
                // the renderer's figure/figcaption frame is the markup DSL;
                // the one `Raw` svg subtree takes its trust token from the
                // shared leaf.
                "WebUIMarkup",
                "WebUISharedCore",
            ]
        ),
        // the smoke-page capability implementations (validate, width probe,
        // counter). each one is an island body in the markup DSL, so the host
        // mount and the artifact run the same `body`.
        .target(
            name: "WebUIIslandFixtures",
            dependencies: [
                "WebUIIslandWire",
                "WebUIMarkup",
                "WebUISharedCore",
            ]
        ),
        // opt-in bridge: rawdog's encode/decode protocols to the island payload pair.
        // fixed-layout payloads only; see the file's doc comment.
        .target(
            name: "WebUIIslandWireRAW",
            dependencies: [
                "WebUIIslandWire",
                .product(name: "RAW", package: "rawdog"),
            ]
        ),
        .executableTarget(
            name: "WebUIProbeStyled",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
            ]
        ),

        .executableTarget(
            name: "WebUIValidateIsland",
            dependencies: [
                "WebUIIslandRuntime",
                "WebUIIslandFixtures",
            ]
        ),
        // the reference product for the resizable-island contract: its entry
        // is one `IslandEntry.run` call, and the harness decodes the mount
        // envelope's input and measured width.
        .executableTarget(
            name: "WebUIWidthProbeIsland",
            dependencies: [
                "WebUIIslandRuntime",
                "WebUIIslandFixtures",
            ]
        ),
        // the interactive proof product: its whole entry is one call to
        // `IslandEntry.run`, which installs both the renderer and the local
        // action dispatch.
        .executableTarget(
            name: "WebUICounterIsland",
            dependencies: [
                "WebUIIslandRuntime",
                "WebUIIslandFixtures",
            ]
        ),
        // arc b's proof product: a typed chart spec crosses the boundary as a
        // versioned binary frame and re-renders at the measured width.
        .executableTarget(
            name: "WebUIChartIsland",
            dependencies: [
                "WebUIIslandRuntime",
                "WebUIChartSpec",
            ]
        ),
        .target(
            name: "WebUISmokeShared",
            dependencies: [
                "WebUICore",
            ]
        ),
        // the full showcase page, shared between the static generator
        // (WebUIShowcase) and the always-on showcase server.
        .target(
            name: "WebUIShowcaseContent",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
            ]
        ),
        .target(
            name: "WebUIDesignSystemCore",
            dependencies: [
                "WebUICore",
                .product(name: "Logging", package: "swift-log"),
            ],
            plugins: [
                "WebUIAssetPlugin",
            ]
        ),
        .target(
            name: "WebUIDesignSystem",
            dependencies: [
                "WebUIDesignSystemCore",
                "WebUI",
                "WebUIDesignSystemMacros",
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        .target(
            name: "WebUIChart",
            dependencies: [
                "WebUICore",
                "WebUIChartSpec",
            ]
        ),
        .target(
            name: "WebUIServer",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                // the typed request/response model and the cookie types it
                // carries (`HTTPResponse.cookies`) live on the shared leaf.
                "WebUISharedCore",
                // design E's wire half: the server diffs a re-render by region
                // hash and ships only the regions that moved. the edge is one
                // way — WebUIState never imports the server — so the state
                // layer stays testable without a socket.
                "WebUIState",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]
        ),
        .target(
            name: "WebUIAuth",
            dependencies: [
                "WebUI",
                // the deprecated cookie re-export shims resolve here.
                "WebUISharedCore",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                .product(name: "RAW_argon2", package: "rawdog"),
            ]
        ),
        // passkeys: cbor -> cose -> authenticator data -> wire types -> stores
        // and ceremonies -> the p-256 verifier -> views and the js bridge. the
        // crypto is rawdog's; nothing here imports Foundation.
        .target(
            name: "WebUIPasskey",
            dependencies: [
                // the views render through the framework's `View` protocol (P6).
                "WebUI",
                "WebUICore",
                "WebUISharedCore",
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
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
        // design B: the store, the render-diff patch and the stateful page. depends
        // on the core only — it is consumed by the host and, from stage 2, by the
        // server's diff wiring.
        .target(
            name: "WebUIState",
            dependencies: [
                "WebUICore",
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
                "WebUIState",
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
        // of `WebUIAssetTool` so there is one implementation of gzip, emission and the
        // manifest. host-only by construction: it may import Foundation and links WebUI
        // (for `SHA256`) — the client never sees any of it.
        .target(
            name: "WebUIBuild",
            dependencies: [
                // sha-256 comes from rawdog directly, NOT through WebUI: WebUI's own asset
                // plugin invokes `WebUIAssetTool`, which depends on this library, so a WebUI
                // dependency here is a manifest cycle SwiftPM refuses. WebUICore — the other
                // candidate — must stay rawdog-free, because the client build reaches
                // `DesignToken` through it precisely to avoid rawdog. see `Hash.swift`.
                .product(name: "RAW", package: "rawdog"),
                .product(name: "RAW_sha256", package: "rawdog"),
                // the minifier and the prose guard live here (`ProseGuard` is package-level,
                // which is exactly why this library — not a plugin — is where a consumer's
                // tool meets them).
                .target(name: "WebUICore"),
            ]
        ),

        // ── Asset Tool ───────────────────────────────────────────
        .executableTarget(
            name: "WebUIAssetTool",
            dependencies: [
                // the minifier and the layout rules live in WebUICore, so the
                // minified sheet is produced at BUILD time (and therefore
                // compressible at build time — the runtime has no compressor).
                .target(name: "WebUICore"),
                // the gzip/emit internals live in WebUIBuild; the tool is a CLI over them.
                .target(name: "WebUIBuild"),
            ]
        ),

        // ── Icon Tool (svg iconography generator + linter) ───────
        .executableTarget(
            name: "WebUIIconTool"
        ),

        // ── Wasm Tool (validates + hashes the prebuilt client artifact) ──
        .executableTarget(
            name: "WebUIWasmTool",
            dependencies: [
                .product(name: "RAW_sha256", package: "rawdog"),
                // one gzip implementation for the whole build: the asset tool and
                // this tool both compress through `WebUIBuild.gzip`. host-only —
                // no island product links this executable, and nothing wasm-side
                // reaches the library through it.
                .target(name: "WebUIBuild"),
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
        .executableTarget(
            name: "WebUIExample",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIServer",
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),
        .executableTarget(
            name: "WebUIEventDeck",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIServer",
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),
        .executableTarget(
            name: "WebUIAuthExample",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIAuth",
                "WebUIState",
                "WebUIHost",
                // the reference host: enrolment + passkey sign-in (P7).
                "WebUIPasskey",
                .product(name: "RAW", package: "rawdog"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]
        ),

        // ── Showcase ─────────────────────────────────────────────
        .executableTarget(
            name: "WebUIShowcase",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
                "WebUIShowcaseContent",
                .product(name: "Logging", package: "swift-log"),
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
                "WebUISmokeShared",
                "WebUIBlocks",
                "WebUIServer",
                // the resizable probe's shared logic (host + wasm sides).
                "WebUIIslandFixtures",
                "WebUIChartSpec",
                // the typed island conformers escape their fallback markup
                // with the shared leaf's htmlEscape.
                "WebUISharedCore",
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
        .executableTarget(
            name: "WebUIShowcaseServer",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
                "WebUIShowcaseContent",
                "WebUIServer",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),

        // ── Benchmark (plan §12 / task 0.7) ──────────────────────────────────
        // the numbers D6's allocation gate reads: it renders the smoke view and
        // the full showcase and prints µs/render, bytes, allocs/render (macOS
        // only) and peak RSS. not a plugin: it binds nothing and writes nothing,
        // so `swift run WebUIBench` is the whole invocation.
        .executableTarget(
            name: "WebUIBench",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIShowcaseContent",
                "WebUISmokeShared",
            ]
        ),

        // ── Host-cascade probe (W5.3 browser gate) ──────────────────────────
        // renders two self-contained pages through the real emission path —
        // the framework sheet plus a host StyleSheet, and the same markup with
        // no host sheet — for the designer/cascade-probe.mjs browser gate.
        .executableTarget(
            name: "WebUICascadeProbe",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
            ]
        ),

        // ── Blocks: standalone page scaffolds, composed from the existing set ──
        .target(
            name: "WebUIBlocks",
            dependencies: [
                "WebUI",
                "WebUIDesignSystem",
                "WebUIChart",
            ]
        ),
        .executableTarget(
            name: "WebUIBlocksServer",
            dependencies: [
                "WebUI",
                "WebUIBlocks",
                "WebUIServer",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),

        // ── Plugins ──────────────────────────────────────────────
        .plugin(
            name: "WebUIAssetPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "WebUIAssetTool"),
            ]
        ),
        .plugin(
            name: "WebUIIconPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "WebUIIconTool"),
            ]
        ),
        // the file half of the asset toolkit: a target shipping `Assets/webui-assets.json`
        // attaches this; the plugin runs the framework's own tool over the manifest.
        .plugin(
            name: "WebUIEmbedPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "WebUIAssetTool"),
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
                .target(name: "WebUIWasmTool"),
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
        .plugin(
            name: "WebUIServePlugin",
            capability: .command(
                intent: .custom(
                    verb: "serve",
                    description: "Host the smoke/demo server on :9123 (requires --disable-sandbox)."
                )
            ),
            dependencies: [
                .target(name: "WebUISmokeTest"),
            ]
        ),
        .plugin(
            name: "WebUIShowcaseServePlugin",
            capability: .command(
                intent: .custom(
                    verb: "showcase-serve",
                    description: "Host the live swift-generated showcase server on :9092 (requires --disable-sandbox)."
                )
            ),
            dependencies: [
                .target(name: "WebUIShowcaseServer"),
            ]
        ),
        .plugin(
            name: "WebUISmokePlugin",
            capability: .command(
                intent: .custom(
                    verb: "smoke",
                    description: "Self-contained smoke gate: hosts the server, checks it, tears down."
                )
            ),
            dependencies: [
                .target(name: "WebUISmokeTest"),
            ]
        ),
        .plugin(
            name: "WebUIFullstackSmokePlugin",
            capability: .command(
                intent: .custom(
                    verb: "fullstack-smoke",
                    description: "Self-contained full-stack gate: hosts the server, drives live WS round-trips, tears down."
                )
            ),
            dependencies: [
                .target(name: "WebUISmokeTest"),
            ]
        ),
        .plugin(
            name: "WebUIProbePlugin",
            capability: .command(
                intent: .custom(
                    verb: "probe",
                    description: "Check whether a port is in use."
                ),
                permissions: [
                    .allowNetworkConnections(scope: .local(ports: [9123]),
                                              reason: "connect-probe port 9123"),
                ]
            ),
            dependencies: []
        ),

        // ── Tests ────────────────────────────────────────────────
        // stage 1's isolated test targets. declared by the spine, not by the agents
        // that fill them: two parallel tracks both needed a test bundle, and
        // `Package.swift` is the one file neither may share.
        .testTarget(
            name: "WebUIStateTests",
            dependencies: [
                "WebUIState",
                "WebUICore",
            ]
        ),
        .testTarget(
            name: "WebUIHostTests",
            dependencies: [
                "WebUIHost",
                "WebUIServer",
                "WebUIAuth",
                // the host's page layer is built from these, so a test that
                // constructs a host names them.
                "WebUIState",
            ]
        ),
        .testTarget(
            name: "WebUITests",
            dependencies: [
                "WebUI",
                "WebUISharedCore",
                "WebUIIslandWire",
                "WebUIIslandWireRAW",
                // the host build of the entry harness is a no-op, and the
                // unified-island tests call `IslandEntry.run` on exactly that
                // build to prove the call site needs no `#if os(WASI)`.
                "WebUIIslandRuntime",
                "WebUIChartSpec",
                "WebUIDesignSystem",
                .product(name: "RAW", package: "rawdog"),
                "WebUIChart",
                "WebUIAuth",
                "WebUIShowcaseContent",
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
        .testTarget(
            name: "WebUIWasmToolTests",
            dependencies: [
                .product(name: "RAW_sha256", package: "rawdog"),
            ]
        ),
        // the asset tool carries the token surface (T9 pruning), so its pruner is
        // unit-tested in-process and its CLI is exercised as a subprocess.
        .testTarget(
            name: "WebUIAssetToolTests",
            dependencies: [
                "WebUIAssetTool",
            ]
        ),
        .testTarget(
            name: "WebUIBuildTests",
            dependencies: [
                "WebUIBuild",
            ]
        ),
        .testTarget(
            name: "WebUIIslandFixturesTests",
            dependencies: [
                "WebUIIslandFixtures",
                // the fixtures' bodies are `ViewNode`s and the harness lives
                // in the core, so the suite names both.
                "WebUICore",
                "WebUIMarkup",
                "WebUIIslandWire",
                "WebUISharedCore",
            ]
        ),
        .testTarget(
            name: "WebUIAuthTests",
            dependencies: [
                "WebUIAuth",
                "WebUI",
                // proves the deprecated shims are the moved shared types.
                "WebUISharedCore",
            ]
        ),
        .testTarget(
            name: "WebUIPasskeyTests",
            dependencies: [
                "WebUIPasskey",
                // the tests construct `Epoch`-stamped fixtures and base64url
                // documents by hand, so they link the same leaves the target does.
                "WebUI",
                "WebUICore",
                "WebUISharedCore",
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
    ]
)
