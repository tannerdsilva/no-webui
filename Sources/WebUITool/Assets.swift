import Foundation
import WebUIBuild
import WebUIWire

enum WebUIAssetTool {

    /// the `assets` subcommand's entry point: the arguments after the subcommand
    /// word, parsed exactly as the standalone `WebUIAssetTool` binary parsed its
    /// own argv.
    static func run(_ args: [String]) throws {

        var cssInput: String?
        var jsInput: String?
        var engineInput: String?
        var shellInput: String?
        var extInput: String?
        var gfxInput: String?
        var syncInput: String?
        var syncOPFSInput: String?
        var editorInput: String?
        var workerInput: String?
        var outputPath: String?
        var tokensOutputPath: String?
        var manifestOutputPath: String?
        var usedTokensPath: String?
        var guardCSSPaths: [String] = []
        var embedManifestPath: String?
        var islandsManifestPath: String?
        var islandsOutputPath: String?

        var iterator = args.makeIterator()
        while let flag = iterator.next() {
            switch flag {
            case "--css-input":
                cssInput = iterator.next()
            case "--js-input":
                jsInput = iterator.next()
            case "--engine-input":
                engineInput = iterator.next()
            case "--shell-input":
                shellInput = iterator.next()
            case "--ext-input":
                extInput = iterator.next()
            case "--gfx-input":
                gfxInput = iterator.next()
            case "--sync-input":
                syncInput = iterator.next()
            case "--sync-opfs-input":
                syncOPFSInput = iterator.next()
            case "--editor-input":
                editorInput = iterator.next()
            case "--worker-input":
                workerInput = iterator.next()
            case "--output":
                outputPath = iterator.next()
            case "--tokens-output":
                tokensOutputPath = iterator.next()
            case "--manifest-output":
                manifestOutputPath = iterator.next()
            case "--used-tokens":
                usedTokensPath = iterator.next()
            case "--guard-css":
                if let path = iterator.next() { guardCSSPaths.append(path) }
            case "--embed-manifest":
                embedManifestPath = iterator.next()
            case "--islands-manifest":
                islandsManifestPath = iterator.next()
            case "--islands-output":
                islandsOutputPath = iterator.next()
            default:
                break
            }
        }

        guard outputPath != nil || tokensOutputPath != nil || islandsOutputPath != nil else {
            print("usage: WebUIAssetTool --css-input <path> --js-input <path> --engine-input <path> --shell-input <path> --ext-input <path> --output <path> [--tokens-output <path>] [--manifest-output <path>] [--used-tokens <path>] [--guard-css <path>]… [--editor-input <path>] | --embed-manifest <json> --output <path> [--manifest-output <path>] | --islands-manifest <json> --islands-output <path>")
            exit(1)
        }

        // the islands mode: consume what `plugin wasm-island` already cross-built — no
        // cross-build, no framework inputs, and nothing that runs at host-build time but a
        // file read. a missing manifest emits the *empty* table rather than failing: a
        // fresh clone has not built an island yet and must still compile its host. the
        // release gate is `WEBUI_REQUIRE_ISLANDS=1`, which the embed plugin enforces where
        // it can fail the build. a *present* manifest is held to its own record — a digest
        // or size that disagrees fails here, naming the island and the command.
        if let islandsManifestPath {
            guard let islandsOutputPath else {
                print("usage: --islands-manifest requires --islands-output <path>")
                exit(1)
            }
            let manifestURL = URL(fileURLWithPath: islandsManifestPath)
            let outputURL = URL(fileURLWithPath: islandsOutputPath)
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {
                do {
                    try WebUIIslandAssetsBuilder.embedNone(to: outputURL)
                    print("islands: no manifest at \(islandsManifestPath) — embedded 0 islands (run `swift package --disable-sandbox plugin wasm-island --all` to embed the prebuilt ones)")
                } catch {
                    print("error: \(error)")
                    exit(1)
                }
                exit(0)
            }
            do {
                let manifest = try IslandsManifest.load(from: manifestURL)
                let receipts = try WebUIIslandAssetsBuilder.embed(
                    manifest: manifest,
                    packageRoot: packageRoot(forManifest: manifestURL),
                    to: outputURL
                )
                let sdk = manifest.sdk.isEmpty ? "" : " [\(manifest.sdk)]"
                print("islands: embedded \(receipts.count) island(s) into \(islandsOutputPath)\(sdk)")
                for receipt in receipts {
                    print("  \(receipt.name): \(receipt.bytes) bytes, \(receipt.gzipBytes) gz, sha8 \(receipt.sha8) → \(receipt.path)")
                }
            } catch {
                print("error: \(error)")
                exit(1)
            }
            exit(0)
        }

        // the consumer-manifest mode: one command, no framework inputs — this is what a
        // consumer's build plugin invokes over an `Assets/webui-assets.json`.
        if let embedManifestPath {
            guard let outputPath else {
                print("usage: --embed-manifest requires --output <path>")
                exit(1)
            }
            do {
                let manifest = try WebUIAssetManifest.load(from: URL(fileURLWithPath: embedManifestPath))
                let receipts = try WebUIAssetBuilder.embed(
                    manifest: manifest, to: URL(fileURLWithPath: outputPath)
                )
                let total = receipts.reduce(0) { $0 + $1.bytes }
                print("embedded \(receipts.count) asset(s) into \(outputPath) (\(total) bytes)")
                for receipt in receipts {
                    let gz = receipt.gzipBytes.map { ", \($0) gz" } ?? ""
                    print("  \(receipt.typeName): \(receipt.bytes) bytes\(gz), sha \(receipt.stamp)")
                }
                // an optional entry whose file is absent ships nothing on purpose — say
                // so, so a cold build's quiet skip is a named condition, not a mystery.
                let receiptNames = Set(receipts.map(\.typeName))
                for entry in manifest.entries
                where entry.optional && entry.kind == .file && !receiptNames.contains(entry.name) {
                    print("  \(entry.name): skipped (optional, \(entry.path ?? "?") not built yet)")
                }
                // the receipt a budget gate reads: what shipped, per type, plus the
                // manifest's own pins — the gate never has to re-parse the manifest.
                if let manifestOutputPath {
                    let embedded: [[String: Any]] = zip(manifest.entries, receipts).map { pair -> [String: Any] in
                        let (entry, receipt) = pair
                        var row: [String: Any] = [
                            "type": receipt.typeName,
                            "raw": receipt.bytes,
                            "gz": receipt.gzipBytes ?? 0,
                        ]
                        if let ceiling = entry.ceilingBytes { row["ceilingBytes"] = ceiling }
                        if let ceiling = entry.ceilingGzipBytes { row["ceilingGzipBytes"] = ceiling }
                        return row
                    }
                    let payload: [String: Any] = [
                        "manifest": embedManifestPath,
                        "embedded": embedded,
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                        try? data.write(to: URL(fileURLWithPath: manifestOutputPath))
                    }
                }
            } catch {
                print("error: \(error)")
                exit(1)
            }
            exit(0)
        }

        var cssContent = ""
        if let cssInput {
            cssContent = try String(contentsOfFile: cssInput, encoding: .utf8)
        }

        var jsContent = ""
        if let jsInput {
            jsContent = try String(contentsOfFile: jsInput, encoding: .utf8)
        }

        var engineContent = ""
        if let engineInput {
            engineContent = try String(contentsOfFile: engineInput, encoding: .utf8)
        }

        var shellContent = ""
        if let shellInput {
            shellContent = try String(contentsOfFile: shellInput, encoding: .utf8)
        }

        var extContent = ""
        if let extInput {
            extContent = try String(contentsOfFile: extInput, encoding: .utf8)
        }

        var gfxContent = ""
        if let gfxInput {
            gfxContent = try String(contentsOfFile: gfxInput, encoding: .utf8)
        }

        var syncContent = ""
        if let syncInput {
            syncContent = try String(contentsOfFile: syncInput, encoding: .utf8)
        }

        var syncOPFSContent = ""
        if let syncOPFSInput {
            syncOPFSContent = try String(contentsOfFile: syncOPFSInput, encoding: .utf8)
        }

        var editorContent = ""
        if let editorInput {
            editorContent = try String(contentsOfFile: editorInput, encoding: .utf8)
        }

        var workerContent = ""
        if let workerInput {
            workerContent = try String(contentsOfFile: workerInput, encoding: .utf8)
        }

        // the token vocabulary is written to its own output so the wasm-clean
        // design-system core can embed it without the server-bound WebUI target
        // (p5-t7: `DesignToken` is a client-reachable core surface).
        if let tokensOutputPath {
            guard cssInput != nil else {
                print("usage: --tokens-output requires --css-input")
                exit(1)
            }
            let tokenCount = try rootTokens(in: cssContent).count
            let tokensSource = try designTokenSource(from: cssContent)
            try tokensSource.write(toFile: tokensOutputPath, atomically: true, encoding: .utf8)
            print("generated \(tokensOutputPath) (\(tokenCount) tokens)")
        }

        if let outputPath {
            // T9: prune the `:root` token surface to the reachable set *before* anything is
            // minified, compressed or embedded — see TokenPruning. With no `--used-tokens`
            // there is no oracle to prune against and the sheet ships whole, byte-identical
            // to every build before this step existed.
            var pruning: TokenPruning.Outcome?
            if let usedTokensPath {
                guard cssInput != nil else {
                    print("usage: --used-tokens requires --css-input")
                    exit(1)
                }
                do {
                    let outcome = try TokenPruning.performing(
                        css: cssContent,
                        usedTokensPath: usedTokensPath,
                        guardPaths: guardCSSPaths
                    )
                    cssContent = outcome.css
                    pruning = outcome
                    print("pruned \(outcome.dropped.count) of \(outcome.dropped.count + outcome.kept.count) distinct tokens (\(outcome.emittedTokens) kept, \(outcome.declarations) :root declarations)")
                } catch {
                    print("error: \(error)")
                    exit(1)
                }
            }

            // the layout primitives are the framework's utility layer: above the
            // sheet's component rules, below anything unlayered. the order
            // statement is repeated here because layer order is set by first
            // mention and this block is prepended to the sheet (which declares the
            // same order — a repeat is a no-op).
            let cssMinified = minifyCSS(
                "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
                    + CSSStylesheet(LayoutStyles.complete).markup.html
                    + "\n}\n\n" + cssContent
            )
            // the compression helpers live in WebUIBuild now: the tool is a CLI over the
            // same library a consumer's tool calls, so the bytes come from one implementation.
            let cssGz = WebUIBuild.gzip(cssMinified)
            let jsGz = jsInput.flatMap { _ in WebUIBuild.gzip(jsContent) }
            let engineGz = engineInput.flatMap { _ in WebUIBuild.gzip(engineContent) }
            let shellGz = shellInput.flatMap { _ in WebUIBuild.gzip(shellContent) }
            let extGz = extInput.flatMap { _ in WebUIBuild.gzip(extContent) }
            let gfxGz = gfxInput.flatMap { _ in WebUIBuild.gzip(gfxContent) }
            let syncGz = syncInput.flatMap { _ in WebUIBuild.gzip(syncContent) }
            let syncOPFSGz = syncOPFSInput.flatMap { _ in WebUIBuild.gzip(syncOPFSContent) }
            let editorGz = editorInput.flatMap { _ in WebUIBuild.gzip(editorContent) }
            let workerGz = workerInput.flatMap { _ in WebUIBuild.gzip(workerContent) }

            // the first law, enforced where the payloads are fixed: prose never
            // reaches a client. the working sheet may carry designer notes —
            // `minifyCSS` strips them before embedding — but the js assets have no
            // strip step, so their source must be clean. a comment in any payload
            // below fails the build here, naming file, line and text, rather than
            // shipping (a prose-filled release is exactly what nobody notices).
            var payloads: [(label: String, text: String, language: ProseGuard.Language)] = []
            if let jsInput {
                payloads.append((jsInput, jsContent, .javaScript))
            }
            payloads.append((engineInput ?? "webui-engine.js", engineContent, .javaScript))
            payloads.append((shellInput ?? "webui-shell.js", shellContent, .javaScript))
            payloads.append((extInput ?? "webui-engine-ext.js", extContent, .javaScript))
            payloads.append((gfxInput ?? "webui-abi-gfx.js", gfxContent, .javaScript))
            payloads.append((syncInput ?? "webui-abi-sync.js", syncContent, .javaScript))
            payloads.append((syncOPFSInput ?? "webui-abi-sync-opfs.js", syncOPFSContent, .javaScript))
            payloads.append((editorInput ?? "webui-abi-editor.js", editorContent, .javaScript))
            payloads.append((workerInput ?? "webui-worker.js", workerContent, .javaScript))
            payloads.append(("design-system.css (minified)", cssMinified, .css))
            var proseFound = false
            for payload in payloads {
                let findings = ProseGuard.findings(in: payload.text, language: payload.language)
                guard !findings.isEmpty else { continue }
                proseFound = true
                print("error: \(payload.label) would ship \(findings.count) comment(s) to clients:")
                for finding in findings.prefix(12) {
                    print("  \(payload.label):\(finding.line): \(finding.text)")
                }
            }
            if proseFound {
                print("  the shipped bytes are the client's — keep the note in Documentation/*.md, or in the css working file, which is minified before embedding.")
                exit(1)
            }

            let generated = try generateAssetsSource(
                css: cssContent, js: jsContent, engine: engineContent, shell: shellContent,
                ext: extContent, gfx: gfxContent, sync: syncContent, syncOPFS: syncOPFSContent,
                editor: editorContent, worker: workerContent,
                cssMinified: cssMinified,
                cssGzip: cssGz?.base64EncodedString() ?? "",
                jsGzip: jsGz?.base64EncodedString() ?? "",
                engineGzip: engineGz?.base64EncodedString() ?? "",
                shellGzip: shellGz?.base64EncodedString() ?? "",
                extGzip: extGz?.base64EncodedString() ?? "",
                gfxGzip: gfxGz?.base64EncodedString() ?? "",
                syncGzip: syncGz?.base64EncodedString() ?? "",
                syncOPFSGzip: syncOPFSGz?.base64EncodedString() ?? "",
                editorGzip: editorGz?.base64EncodedString() ?? "",
                workerGzip: workerGz?.base64EncodedString() ?? ""
            )

            try generated.write(toFile: outputPath, atomically: true, encoding: .utf8)

            let cssBytes = cssContent.utf8.count
            let jsBytes = jsContent.utf8.count
            let engineBytes = engineContent.utf8.count
            let shellBytes = shellContent.utf8.count
            let extBytes = extContent.utf8.count
            let gfxBytes = gfxContent.utf8.count
            let syncBytes = syncContent.utf8.count
            let syncOPFSBytes = syncOPFSContent.utf8.count
            let editorBytes = editorContent.utf8.count
            let workerBytes = workerContent.utf8.count
            print("generated \(outputPath) (\(cssBytes) bytes CSS, \(jsBytes) bytes JS, \(engineBytes) bytes engine, \(shellBytes) bytes shell, \(extBytes) bytes engine-ext, \(gfxBytes) bytes gfx, \(syncBytes) bytes sync, \(syncOPFSBytes) bytes sync-opfs, \(editorBytes) bytes editor, \(workerBytes) bytes worker)")

            // the SERVED numbers, for the budget gate. `plugin budget` otherwise has to
            // measure the working files, and the sheet differs from what ships by ~15%
            // (it is minified) — a budget on the wrong number is a false sense of safety.
            if let manifestOutputPath {
                var served: [String: Any] = [
                    "sheet": ["raw": cssMinified.utf8.count, "gz": cssGz?.count ?? 0,
                              "workingRaw": cssBytes],
                    "engine": ["raw": engineBytes, "gz": engineGz?.count ?? 0],
                    "engineExt": ["raw": extBytes, "gz": extGz?.count ?? 0],
                    "shell": ["raw": shellBytes, "gz": shellGz?.count ?? 0],
                    "gfx": ["raw": gfxBytes, "gz": gfxGz?.count ?? 0],
                    "sync": ["raw": syncBytes, "gz": syncGz?.count ?? 0],
                    "syncOPFS": ["raw": syncOPFSBytes, "gz": syncOPFSGz?.count ?? 0],
                    "editor": ["raw": editorBytes, "gz": editorGz?.count ?? 0],
                    "worker": ["raw": workerBytes, "gz": workerGz?.count ?? 0],
                ]
                // the js asset is optional: a target that ships no separate js
                // (the framework itself, since the engine replaced the runtime)
                // records no entry rather than a zero.
                if jsInput != nil {
                    served["js"] = ["raw": jsBytes, "gz": jsGz?.count ?? 0]
                }
                // pruning is a build-time decision, so its effect belongs in the build-time
                // record: a sheet that quietly stopped declaring 134 tokens should be
                // visible in the manifest a budget gate reads, not inferred from byte counts.
                if let pruning {
                    served["tokens"] = [
                        "emitted": pruning.emittedTokens,
                        "pruned": pruning.dropped.count,
                        "declarations": pruning.declarations,
                    ]
                }
                let payload: [String: Any] = ["served": served]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: manifestOutputPath))
                }
            }
        }
    }

    /// the package root a manifest's package-relative paths resolve against: the working
    /// directory when it holds a `Package.swift` (how swiftpm runs a build command), else
    /// the nearest ancestor of the manifest that does. the islands manifest lives at
    /// `<root>/.build/wasm-islands/`, so the walk is two levels — the search is there
    /// because a consumer's tool may place the manifest anywhere.
    static func packageRoot(forManifest manifest: URL) -> URL {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: cwd.appendingPathComponent("Package.swift").path) {
            return cwd
        }
        var directory = manifest.deletingLastPathComponent()
        for _ in 0..<8 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
                return directory
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return cwd
    }

    static func generateAssetsSource(
        css: String, js: String, engine: String, shell: String, ext: String, gfx: String,
        sync: String, syncOPFS: String, editor: String, worker: String,
        cssMinified: String,
        cssGzip: String, jsGzip: String, engineGzip: String, shellGzip: String, extGzip: String,
        gfxGzip: String, syncGzip: String, syncOPFSGzip: String, editorGzip: String, workerGzip: String
    ) throws -> String {
        let escapedCSS = css.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedJS = js.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedEngine = engine.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedShell = shell.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedExt = ext.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedGfx = gfx.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedSync = sync.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedSyncOPFS = syncOPFS.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedEditor = editor.replacingOccurrences(of: "\\", with: "\\\\")
        let escapedWorker = worker.replacingOccurrences(of: "\\", with: "\\\\")

        let indentedCSS = escapedCSS
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedJS = escapedJS
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedEngine = escapedEngine
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedShell = escapedShell
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedExt = escapedExt
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedGfx = escapedGfx
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedSync = escapedSync
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedSyncOPFS = escapedSyncOPFS
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedEditor = escapedEditor
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let indentedWorker = escapedWorker
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        let escapedMinified = cssMinified.replacingOccurrences(of: "\\", with: "\\\\")
        let indentedMinified = escapedMinified
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    \($0)" }
            .joined(separator: "\n")

        // the js asset is optional: the framework ships none now that the engine
        // replaced the legacy runtime, so when no `--js-input` is supplied the
        // generated enum declares no `js`/`jsGzip` at all. emitting an empty
        // string instead would read as a live (but blank) asset.
        let jsProperty = js.isEmpty
            ? ""
            : "    public static let js: String = \"\"\"\n\(indentedJS)\n    \"\"\"\n"
        let jsGzipDeclaration = js.isEmpty
            ? ""
            : "    private static let jsGzipBase64 = \"\(jsGzip)\"\n"
        let jsGzipProperty = js.isEmpty
            ? ""
            : "    public static let jsGzip: [UInt8]? = decodeGzip(jsGzipBase64)\n"

        let assets = """
        import Foundation
        import WebUIWire
        public enum WebUIAssets {
            public static let css: String = \"\"\"
        \(indentedCSS)
            \"\"\"
        \(jsProperty)    public static let engine: String = \"\"\"
        \(indentedEngine)
            \"\"\"
            public static let shell: String = \"\"\"
        \(indentedShell)
            \"\"\"
            /// the interaction consequences the engine fetches once at boot: same
            /// vocabulary, same dispatch table, a second asset so the patch-survival
            /// core stays small enough to apply before the first paint.
            public static let engineExt: String = \"\"\"
        \(indentedExt)
            \"\"\"
            /// the canvas 2d interpreter (D8): lazy-loaded by the engine only for a
            /// page that carries a `canvas[data-webui-gfx]` surface.
            public static let gfx: String = \"\"\"
        \(indentedGfx)
            \"\"\"
            /// the collaboration shim (D12): lazy-loaded by the engine only for a
            /// page whose runtime names `.sync` or `.storage`.
            public static let sync: String = \"\"\"
        \(indentedSync)
            \"\"\"
            /// the OPFS blob writer (D12): a dedicated worker because a sync access
            /// handle exists only off the window.
            public static let syncOPFS: String = \"\"\"
        \(indentedSyncOPFS)
            \"\"\"
            /// the editor shim (D16): lazy-loaded by the engine only for a page
            /// that carries a `[data-webui-editor]` surface. the textarea proxy,
            /// the composition lifecycle, the caret overlay and the batched
            /// durable lane all live here — never in the engine.
            public static let editor: String = \"\"\"
        \(indentedEditor)
            \"\"\"
            /// the compute worker (D14): the one lazy worker a `.worker` island
            /// posts a job to; a static same-origin script so the worker-src CSP
            /// stays 'self'.
            public static let worker: String = \"\"\"
        \(indentedWorker)
            \"\"\"
            /// the sheet exactly as it ships: minified at BUILD time, so the served
            /// bytes are build-time-known and therefore compressible at build time.
            public static let cssMinified: String = \"\"\"
        \(indentedMinified)
            \"\"\"
            /// pre-compressed variants, base64 (a 52k-element `[UInt8]` literal is
            /// slow to type-check). `nil` means the build host had no `gzip`; the
            /// server then falls back to the raw bytes rather than serving nothing.
            private static let cssGzipBase64 = "\(cssGzip)"
        \(jsGzipDeclaration)    private static let engineGzipBase64 = "\(engineGzip)"
            private static let shellGzipBase64 = "\(shellGzip)"
            private static let engineExtGzipBase64 = "\(extGzip)"
            private static let gfxGzipBase64 = "\(gfxGzip)"
            private static let syncGzipBase64 = "\(syncGzip)"
            private static let syncOPFSGzipBase64 = "\(syncOPFSGzip)"
            private static let editorGzipBase64 = "\(editorGzip)"
            private static let workerGzipBase64 = "\(workerGzip)"
            public static let cssGzip: [UInt8]? = decodeGzip(cssGzipBase64)
        \(jsGzipProperty)    public static let engineGzip: [UInt8]? = decodeGzip(engineGzipBase64)
            public static let shellGzip: [UInt8]? = decodeGzip(shellGzipBase64)
            public static let engineExtGzip: [UInt8]? = decodeGzip(engineExtGzipBase64)
            public static let gfxGzip: [UInt8]? = decodeGzip(gfxGzipBase64)
            public static let syncGzip: [UInt8]? = decodeGzip(syncGzipBase64)
            public static let syncOPFSGzip: [UInt8]? = decodeGzip(syncOPFSGzipBase64)
            public static let editorGzip: [UInt8]? = decodeGzip(editorGzipBase64)
            public static let workerGzip: [UInt8]? = decodeGzip(workerGzipBase64)
            private static func decodeGzip(_ text: String) -> [UInt8]? {
                guard !text.isEmpty, let bytes = Base64.decode(text), !bytes.isEmpty else { return nil }
                return bytes
            }
        }
        """

        return assets
    }

    // MARK: - DesignToken generation
    //
    // enumerates the custom properties that appear inside a `:root` block
    // (at any nesting, so `@media (prefers-color-scheme: dark) { :root { ... } }`
    // counts too). only `:root`-scoped tokens respond to a later `:root`
    // override, so component-scoped custom properties (`.btn { --btn-bg: ... }`)
    // are deliberately excluded — they are restyled through theme rules, not
    // token overrides.

    /// custom properties declared inside any `:root` block, first-declaration
    /// order, deduplicated.
    static func rootTokens(in css: String) throws -> [String] {
        let clean = stripCSSComments(css)
        var stack: [String] = []
        var names: [String] = []
        var seen = Set<String>()
        var pending = ""
        var i = clean.startIndex
        while i < clean.endIndex {
            let c = clean[i]
            if c == "{" {
                stack.append(pending.trimmingCharacters(in: .whitespacesAndNewlines))
                pending = ""
                i = clean.index(after: i)
            } else if c == "}" {
                if !stack.isEmpty { stack.removeLast() }
                pending = ""
                i = clean.index(after: i)
            } else if c == ";", !stack.isEmpty {
                pending = ""
                i = clean.index(after: i)
            } else if c == "-", isStartOfTokenDecl(clean, at: i) {
                guard let (name, end) = parseTokenName(clean, from: i) else {
                    pending.append(c)
                    i = clean.index(after: i)
                    continue
                }
                if stack.contains(":root"), !seen.contains(name) {
                    seen.insert(name)
                    names.append(name)
                }
                i = end
            } else {
                pending.append(c)
                i = clean.index(after: i)
            }
        }
        return names
    }

    static func stripCSSComments(_ css: String) -> String {
        var out = ""
        out.reserveCapacity(css.utf8.count)
        var i = css.startIndex
        while i < css.endIndex {
            let c = css[i]
            if c == "/", css.index(after: i) != css.endIndex, css[css.index(after: i)] == "*" {
                var j = css.index(after: i)
                j = css.index(after: j)
                var closed = false
                while j != css.endIndex {
                    if css[j] == "*", css.index(after: j) != css.endIndex, css[css.index(after: j)] == "/" {
                        closed = true
                        j = css.index(after: j)
                        j = css.index(after: j)
                        break
                    }
                    j = css.index(after: j)
                }
                i = j
                if closed { continue }
            }
            out.append(c)
            i = css.index(after: i)
        }
        return out
    }

    /// true when `css[i]` begins a custom property declaration (`--name:`) as
    /// opposed to a `var(--name)` reference.
    static func isStartOfTokenDecl(_ css: String, at i: String.Index) -> Bool {
        // the char before must not be a letter/digit/hyphen (a `var(--x)`
        // reference has `(` before; `--x` inside a value's `var(...)` is not a
        // declaration). a declaration appears right after `{`, `;`, or `}` +
        // whitespace.
        guard i != css.startIndex else { return true }
        let prev = css[css.index(before: i)]
        return !(prev.isLetter || prev.isNumber || prev == "-")
    }

    /// parses `--name` and the following optional whitespace + `:`. returns
    /// the name and the index just past the colon when a `:` follows; returns
    /// nil when the `--` is a `var(--name)` reference or other non-declaration
    /// (so the caller falls back to character-by-character scanning).
    static func parseTokenName(_ css: String, from i: String.Index) -> (name: String, end: String.Index)? {
        var j = css.index(after: i) // skip first '-'
        j = css.index(after: j)     // skip second '-'
        var name = ""
        while j != css.endIndex, isNameChar(css[j]) {
            name.append(css[j])
            j = css.index(after: j)
        }
        guard !name.isEmpty else { return nil }
        var k = j
        while k != css.endIndex, css[k] == " " || css[k] == "\t" {
            k = css.index(after: k)
        }
        guard k != css.endIndex, css[k] == ":" else { return nil }
        return (name, css.index(after: k))
    }

    static func isNameChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-" || c == "_"
    }

    /// maps `color-primary-solid` → `colorPrimarySolid`. deterministic and
    /// collision-checked; Swift keywords are backticked; a leading digit gets
    /// a `token` prefix so every case name is a legal identifier.
    static func camelCase(_ name: String) -> String {
        let parts = name.split(separator: "-", omittingEmptySubsequences: true)
        guard let first = parts.first else { return name }
        var result = String(first)
        for part in parts.dropFirst() {
            result += part.prefix(1).uppercased() + part.dropFirst()
        }
        if let digit = result.first, digit.isNumber {
            result = "token" + result
        }
        if swiftKeywords.contains(result) {
            return "`\(result)`"
        }
        return result
    }

    static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
        "func", "import", "init", "inout", "internal", "let", "open", "operator",
        "private", "protocol", "public", "rethrows", "static", "struct",
        "subscript", "typealias", "var", "break", "case", "continue", "default",
        "defer", "do", "else", "fallthrough", "for", "guard", "if", "in",
        "repeat", "return", "switch", "where", "while", "as", "any", "catch",
        "false", "is", "nil", "super", "self", "Self", "throw", "throws", "true",
        "try", "await", "actor", "async", "borrowing", "consuming", "distributed",
        "each", "macro", "nonisolated", "package", "some", "sending", "then",
        "isolated",
    ]

    static func designTokenSource(from css: String) throws -> String {
        let names = try rootTokens(in: css)
        var caseLines: [String] = []
        var seenCaseNames = Set<String>()
        for name in names {
            let caseName = camelCase(name)
            guard seenCaseNames.insert(caseName).inserted else {
                throw TokenGenerationError.camelCaseCollision(name)
            }
            caseLines.append("\tcase \(caseName) = \"\(name)\"")
        }
        let cases = caseLines.joined(separator: "\n")
        let count = names.count
        // the (a) side of the completeness check, emitted verbatim: the exact
        // names `rootTokens(in:)` found, so the two-way check's generated half
        // and the test's independent read of the same file must agree.
        let namesArray = names.map { name in "\t\t\"\(name)\"," }.joined(separator: "\n")
        return """
        /// design tokens declared on `:root` in `design-system.css`, generated
        /// by `WebUIAssetPlugin`. exactly the custom properties that respond to
        /// a later `:root` override — the theme surface. component-scoped custom
        /// properties are excluded by construction.
        public enum DesignToken: String, CaseIterable, Hashable, Sendable {
        \(cases)

        \t/// the css custom property name, including the leading `--`.
        \tpublic var cssVariable: String { "--\\(rawValue)" }
        \t/// number of tokens enumerated from the shipped stylesheet.
        \tpublic static let tokenCount = \(count)
        }

        // MARK: - MissingToken

        /// a token the completeness check could not reconcile.
        ///
        /// a ``MissingToken`` names exactly one thing — the token — and says
        /// how it is missing. the generated ``DesignToken.verify(_:)`` and the
        /// token-completeness test suite both report these, so a hole in
        /// either direction is a named failure, not a muddle.
        public struct MissingToken: Sendable, Equatable {
        \t/// how the token is missing.
        \tpublic enum Kind: String, Sendable, Equatable {
        \t\t/// the stylesheet declares `--<name>` but no ``DesignToken`` reader exists.
        \t\tcase notInVocabulary
        \t\t/// a ``DesignToken`` reader names `--<name>` but the stylesheet does not declare it.
        \t\tcase notInStylesheet
        \t\t/// a theme reads the token on an axis its name does not allow.
        \t\tcase misplacedAxis
        \t}
        \t/// the css custom-property name, without the leading `--`.
        \tpublic let name: String
        \t/// the failure mode.
        \tpublic let kind: Kind

        \tpublic init(name: String, kind: Kind) {
        \t\tself.name = name
        \t\tself.kind = kind
        \t}
        }

        // MARK: - completeness (generated with the vocabulary)

        extension DesignToken {
        \t/// the names declared on `:root` in the shipped stylesheet, in
        \t/// first-declaration order. this is the (a) side of the completeness
        \t/// check: the vocabulary must read exactly these names.
        \tpublic static let stylesheetTokenNames: [String] = [
        \(namesArray)
        \t]

        \t/// the theme audit: every token a theme reads on one of its five
        \t/// axes must be a real stylesheet token, read on the axis its name
        \t/// declares (``MissingToken/Kind/notInStylesheet`` and
        \t/// ``MissingToken/Kind/misplacedAxis``).
        \t///
        \t/// returns one ``MissingToken`` per violation, sorted by token name.
        \t/// a token a theme places on the wrong axis is read as a value the
        \t/// author never wrote (the later axis wins on a duplicate), so a
        \t/// hand-written ``DesignTheme`` conformance that routes `space4`
        \t/// through `motion` is exactly the kind of silent precedence
        \t/// surprise this catches.
        \tpublic static func verify(_ theme: any DesignTheme.Type) -> [MissingToken] {
        \t\tlet declared = Set(stylesheetTokenNames)
        \t\tvar findings: [MissingToken] = []
        \t\tfunc audit(_ axis: DesignTokenAxis, _ tokens: [DesignToken]) {
        \t\t\tfor token in tokens {
        \t\t\t\tif !declared.contains(token.rawValue) {
        \t\t\t\t\tfindings.append(MissingToken(name: token.rawValue, kind: .notInStylesheet))
        \t\t\t\t} else if token.axis != axis {
        \t\t\t\t\tfindings.append(MissingToken(name: token.rawValue, kind: .misplacedAxis))
        \t\t\t\t}
        \t\t\t}
        \t\t}
        \t\taudit(.palette, Array(theme.palette.tokens.keys))
        \t\taudit(.spacing, Array(theme.spacing.tokens.keys))
        \t\taudit(.radii, Array(theme.radii.tokens.keys))
        \t\taudit(.typography, Array(theme.typography.tokens.keys))
        \t\taudit(.motion, Array(theme.motion.tokens.keys))
        \t\treturn findings.sorted { $0.name < $1.name }
        \t}
        }
        """
    }
}

enum TokenGenerationError: Error, CustomStringConvertible {
    case camelCaseCollision(String)

    var description: String {
        switch self {
        case .camelCaseCollision(let name):
            return "camelCased token name collides for '\(name)' — two css custom properties map to the same swift identifier"
        }
    }
}
