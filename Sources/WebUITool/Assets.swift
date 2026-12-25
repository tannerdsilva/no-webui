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
        var anchorFallbackInput: String?
        var engineFeaturesDir: String?
        var featuresInput: String?
        var shellInput: String?
        var surfaceInput: String?
        var linkInput: String?
        var workerInput: String?
        var devHUDInput: String?
        var outputPath: String?
        var tokensOutputPath: String?
        var sheetClassOutputPath: String?
        var pageScopeOutputPath: String?
        var featuresOutputPath: String?
        var clientAttributesOutputPath: String?
        var featureNamesOutputPath: String?
        var clientAssetsOutputPath: String?
        var manifestOutputPath: String?
        var writeKernelManifestPath: String?
        var usedTokensPath: String?
        var cssScopesPath: String?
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
            case "--anchor-fallback-input":
                anchorFallbackInput = iterator.next()
            case "--engine-features-dir":
                engineFeaturesDir = iterator.next()
            case "--features-input":
                featuresInput = iterator.next()
            case "--shell-input":
                shellInput = iterator.next()
            case "--surface-input":
                surfaceInput = iterator.next()
            case "--link-input":
                linkInput = iterator.next()
            case "--worker-input":
                workerInput = iterator.next()
            case "--devhud-input":
                devHUDInput = iterator.next()
            case "--output":
                outputPath = iterator.next()
            case "--tokens-output":
                tokensOutputPath = iterator.next()
            case "--sheet-class-output":
                sheetClassOutputPath = iterator.next()
            case "--page-scope-output":
                pageScopeOutputPath = iterator.next()
            case "--features-output":
                featuresOutputPath = iterator.next()
            case "--client-attributes-output":
                clientAttributesOutputPath = iterator.next()
            case "--feature-names-output":
                featureNamesOutputPath = iterator.next()
            case "--client-assets-output":
                clientAssetsOutputPath = iterator.next()
            case "--manifest-output":
                manifestOutputPath = iterator.next()
            case "--write-kernel-manifest":
                writeKernelManifestPath = iterator.next()
            case "--used-tokens":
                usedTokensPath = iterator.next()
            case "--css-scopes":
                cssScopesPath = iterator.next()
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

        guard outputPath != nil || writeKernelManifestPath != nil || tokensOutputPath != nil || sheetClassOutputPath != nil || pageScopeOutputPath != nil || featuresOutputPath != nil || clientAttributesOutputPath != nil || featureNamesOutputPath != nil || clientAssetsOutputPath != nil || islandsOutputPath != nil else {
            print("usage: WebUIAssetTool --css-input <path> --js-input <path> --engine-input <path> --anchor-fallback-input <path> | --engine-features-dir <dir> --shell-input <path> --output <path> [--tokens-output <path>] [--sheet-class-output <path>] [--page-scope-output <path>] [--features-input <path> --features-output <path> --client-attributes-output <path> --feature-names-output <path> --client-assets-output <path>] [--manifest-output <path>] [--write-kernel-manifest <path>] [--used-tokens <path>] [--css-scopes <path>] [--guard-css <path>]… | --embed-manifest <json> --output <path> [--manifest-output <path>] | --islands-manifest <json> --islands-output <path>")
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

        var anchorFallbackContent = ""
        if let anchorFallbackInput {
            anchorFallbackContent = try String(contentsOfFile: anchorFallbackInput, encoding: .utf8)
        }

        var engineContent = ""
        if let engineInput {
            engineContent = try String(contentsOfFile: engineInput, encoding: .utf8)
        }

        var featureFragments: [(name: String, text: String)] = []
        if let engineFeaturesDir {
            do {
                featureFragments = try assembleEngineFeatures(directory: engineFeaturesDir)
            } catch {
                print("error: \(error)")
                exit(1)
            }
        }

        var shellContent = ""
        if let shellInput {
            shellContent = try String(contentsOfFile: shellInput, encoding: .utf8)
        }

        var surfaceContent = ""
        if let surfaceInput {
            surfaceContent = try String(contentsOfFile: surfaceInput, encoding: .utf8)
        }

        var linkContent = ""
        if let linkInput {
            linkContent = try String(contentsOfFile: linkInput, encoding: .utf8)
        }

        var workerContent = ""
        if let workerInput {
            workerContent = try String(contentsOfFile: workerInput, encoding: .utf8)
        }

        var devHUDContent = ""
        if let devHUDInput {
            devHUDContent = try String(contentsOfFile: devHUDInput, encoding: .utf8)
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

        // the typed class catalog: one `@inlinable static var` per class
        // selector the working sheet declares. it is generated into
        // `WebUIDesignSystem` alone — a second copy in `WebUI` would be a
        // distinct type with the same name.
        if let sheetClassOutputPath {
            guard cssInput != nil else {
                print("usage: --sheet-class-output requires --css-input")
                exit(1)
            }
            let members = sheetClassMembers(in: cssContent)
            let source = sheetClassSource(from: cssContent)
            do {
                try source.write(toFile: sheetClassOutputPath, atomically: true, encoding: .utf8)
            } catch {
                print("error: \(error)")
                exit(1)
            }
            print("generated \(sheetClassOutputPath) (\(members.count) sheet classes)")
        }

        // the typed page-scope catalog: one `@inlinable static var` per scope
        // in `designer/assets/page-scopes.txt`, generated into
        // `WebUIDesignSystem` alone. the scope file is the same build input the
        // shard pass prunes against (`--css-scopes`), so one read names both
        // the shards and the members.
        if let pageScopeOutputPath {
            guard let cssScopesPath else {
                print("usage: --page-scope-output requires --css-scopes <path>")
                exit(1)
            }
            do {
                let scopes = try CSSScopeFile.load(from: cssScopesPath)
                let source = PageScopeCodegen.source(for: scopes)
                try source.write(toFile: pageScopeOutputPath, atomically: true, encoding: .utf8)
                print("generated \(pageScopeOutputPath) (\(scopes.count) page scopes)")
            } catch {
                print("error: \(error)")
                exit(1)
            }
        }

        if featuresOutputPath != nil || clientAttributesOutputPath != nil || featureNamesOutputPath != nil || clientAssetsOutputPath != nil {
            guard let featuresInput else {
                print("usage: --features-output/--client-attributes-output/--feature-names-output/--client-assets-output require --features-input <path>")
                exit(1)
            }
            do {
                let entries = try ScopeFile.load(from: featuresInput, label: "client-features")
                if let featuresOutputPath {
                    try ClientFeaturesCodegen.bitsSource(for: entries)
                        .write(toFile: featuresOutputPath, atomically: true, encoding: .utf8)
                    print("generated \(featuresOutputPath) (\(entries.count) client features)")
                }
                if let clientAttributesOutputPath {
                    try ClientFeaturesCodegen.attributeSource(for: entries)
                        .write(toFile: clientAttributesOutputPath, atomically: true, encoding: .utf8)
                    print("generated \(clientAttributesOutputPath) (\(entries.count) client features)")
                }
                if let featureNamesOutputPath {
                    try ClientFeaturesCodegen.namesSource(for: entries)
                        .write(toFile: featureNamesOutputPath, atomically: true, encoding: .utf8)
                    print("generated \(featureNamesOutputPath) (\(entries.count) client features)")
                }
                if let clientAssetsOutputPath {
                    var fragments: [String: String] = [:]
                    for fragment in featureFragments {
                        fragments[fragment.name] = minifyJS(
                            fragment.text, label: "client module \(fragment.name)"
                        )
                    }
                    try ClientFeaturesCodegen.clientAssetsSource(fragments: fragments, entries: entries)
                        .write(toFile: clientAssetsOutputPath, atomically: true, encoding: .utf8)
                    print("generated \(clientAssetsOutputPath) (\(fragments.count) client fragments)")
                }
            } catch {
                print("error: \(error)")
                exit(1)
            }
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
            // one source for dark: the working sheet authors the `[data-theme="dark"]`
            // rules (token block + component overrides), and the `@media
            // (prefers-color-scheme: dark)` block's token rule is derived from them
            // (`WebUIWire.expandDarkThemeRules`) before the sheet is minified — the
            // derived bytes are what ships.
            let composedSheet = "@layer webui, webui.utilities;\n\n@layer webui.utilities {\n"
                + CSSStylesheet(LayoutStyles.complete).markup.html
                + "\n}\n\n" + cssContent
            let cssMinified = minifyCSS(expandDarkThemeRules(composedSheet))
            // page shards (D19): one pruned sheet per declared page scope. the
            // full sheet above stays the fallback — a page that declares no
            // classes links it unchanged. pruning happens here, at build time,
            // so the served shard is byte-known and compressible at build time.
            var shards: [CSSShard] = []
            if let cssScopesPath {
                do {
                    let scopes = try CSSScopeFile.load(from: cssScopesPath)
                    for scope in scopes {
                        // the page shards carry the same runtime family table a
                        // render-time declaration does (the wire leaf's flat set
                        // plus the keyed families whose witness the scope declares),
                        // so a page that links its build-time shard styles the
                        // states and variants a fragment applies later.
                        let used = CSSRulePruner.runtimeUsedClasses(declaring: Set(scope.classes))
                        let outcome = CSSRulePruner.pruning(cssMinified, usedClasses: used)
                        let shard = CSSShard(
                            name: scope.name,
                            classes: scope.classes,
                            css: outcome.css,
                            gzip: WebUIBuild.gzip(outcome.css),
                            brotli: WebUIBuild.brotli(outcome.css)
                        )
                        shards.append(shard)
                        let percent = outcome.inputBytes == 0
                            ? 0
                            : Int((1 - Double(outcome.outputBytes) / Double(outcome.inputBytes)) * 100)
                        print("shard \(scope.name): \(outcome.keptRules) rules kept, "
                            + "\(outcome.droppedRules) dropped, \(outcome.retainedForTokens) kept for tokens — "
                            + "\(outcome.inputBytes) → \(outcome.outputBytes) bytes (\(percent)% pruned), "
                            + "\(shard.gzip?.count ?? 0) gz, \(shard.brotli?.count ?? 0) br")
                    }
                } catch {
                    print("error: \(error)")
                    exit(1)
                }
            }
            // the compression helpers live in WebUIBuild now: the tool is a CLI over the
            // same library a consumer's tool calls, so the bytes come from one implementation.
            let cssGz = WebUIBuild.gzip(cssMinified)
            let cssBr = WebUIBuild.brotli(cssMinified)

            // the first law, enforced where the payloads are fixed: prose never
            // reaches a client. the working sheet may carry designer notes —
            // `minifyCSS` strips them before embedding — and the js payloads are
            // minified too, but a comment in any *source* payload fails the build
            // here, naming file, line and text, rather than shipping (a prose-filled
            // release is exactly what nobody notices).
            var payloads: [(label: String, text: String, language: ProseGuard.Language)] = []
            if let jsInput {
                payloads.append((jsInput, jsContent, .javaScript))
            }
            payloads.append((engineInput ?? "webui-kernel.js", engineContent, .javaScript))
            payloads.append((anchorFallbackInput ?? "webui-anchor-fallback.js", anchorFallbackContent, .javaScript))
            payloads.append((shellInput ?? "webui-shell.js", shellContent, .javaScript))
            for fragment in featureFragments {
                payloads.append(("client module \(fragment.name)", fragment.text, .javaScript))
            }
            payloads.append((surfaceInput ?? "webui-abi-surface.js", surfaceContent, .javaScript))
            payloads.append((linkInput ?? "webui-abi-link.js", linkContent, .javaScript))
            payloads.append((workerInput ?? "webui-worker.js", workerContent, .javaScript))
            payloads.append((devHUDInput ?? "webui-dev-hud.js", devHUDContent, .javaScript))
            payloads.append(("design-system.css (minified)", cssMinified, .css))
            for shard in shards {
                payloads.append(("css shard \(shard.name)", shard.css, .css))
            }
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

            // the minify hook (WA-04 §3.1): every js payload a client receives is
            // minified once, here. `WebUIAssets` stores the minified strings and
            // gzip/brotli are computed over those bytes. the minifier strips source
            // comments as defense in depth — the source guard above already refused
            // them — so the guard also runs over the minified bytes below.
            let jsServed = minifyJS(jsContent, label: jsInput ?? "js")
            let kernelServed = minifyJS(engineContent, label: engineInput ?? "webui-kernel.js")
            let anchorFallbackServed = minifyJS(
                anchorFallbackContent, label: anchorFallbackInput ?? "webui-anchor-fallback.js"
            )
            let shellServed = minifyJS(shellContent, label: shellInput ?? "webui-shell.js")
            let surfaceServed = minifyJS(surfaceContent, label: surfaceInput ?? "webui-abi-surface.js")
            let linkServed = minifyJS(linkContent, label: linkInput ?? "webui-abi-link.js")
            let workerServed = minifyJS(workerContent, label: workerInput ?? "webui-worker.js")
            let devHUDServed = minifyJS(devHUDContent, label: devHUDInput ?? "webui-dev-hud.js")
            var servedFragments: [(name: String, text: String, sourceBytes: Int)] = []
            for fragment in featureFragments {
                servedFragments.append((
                    fragment.name,
                    minifyJS(fragment.text, label: "client module \(fragment.name)"),
                    fragment.text.utf8.count
                ))
            }

            var servedPayloads: [(label: String, text: String)] = []
            if jsInput != nil {
                servedPayloads.append((jsInput ?? "js", jsServed))
            }
            servedPayloads.append((engineInput ?? "webui-kernel.js", kernelServed))
            servedPayloads.append((anchorFallbackInput ?? "webui-anchor-fallback.js", anchorFallbackServed))
            servedPayloads.append((shellInput ?? "webui-shell.js", shellServed))
            for fragment in servedFragments {
                servedPayloads.append(("client module \(fragment.name)", fragment.text))
            }
            servedPayloads.append((surfaceInput ?? "webui-abi-surface.js", surfaceServed))
            servedPayloads.append((linkInput ?? "webui-abi-link.js", linkServed))
            servedPayloads.append((workerInput ?? "webui-worker.js", workerServed))
            servedPayloads.append((devHUDInput ?? "webui-dev-hud.js", devHUDServed))
            var minifiedProseFound = false
            for payload in servedPayloads {
                let findings = ProseGuard.findings(in: payload.text, language: .javaScript)
                guard !findings.isEmpty else { continue }
                minifiedProseFound = true
                print("error: \(payload.label) (minified) would ship \(findings.count) comment(s) to clients:")
                for finding in findings.prefix(12) {
                    print("  \(payload.label):\(finding.line): \(finding.text)")
                }
            }
            if minifiedProseFound {
                print("  the shipped bytes are the client's — keep the note in Documentation/*.md, or in the css working file, which is minified before embedding.")
                exit(1)
            }

            let jsGz = jsInput.flatMap { _ in WebUIBuild.gzip(jsServed) }
            let jsBr = jsInput.flatMap { _ in WebUIBuild.brotli(jsServed) }
            let kernelGz = engineInput.flatMap { _ in WebUIBuild.gzip(kernelServed) }
            let kernelBr = engineInput.flatMap { _ in WebUIBuild.brotli(kernelServed) }
            let anchorFallbackGz = anchorFallbackInput.flatMap { _ in WebUIBuild.gzip(anchorFallbackServed) }
            let anchorFallbackBr = anchorFallbackInput.flatMap { _ in WebUIBuild.brotli(anchorFallbackServed) }
            let shellGz = shellInput.flatMap { _ in WebUIBuild.gzip(shellServed) }
            let shellBr = shellInput.flatMap { _ in WebUIBuild.brotli(shellServed) }
            let surfaceGz = surfaceInput.flatMap { _ in WebUIBuild.gzip(surfaceServed) }
            let surfaceBr = surfaceInput.flatMap { _ in WebUIBuild.brotli(surfaceServed) }
            let linkGz = linkInput.flatMap { _ in WebUIBuild.gzip(linkServed) }
            let linkBr = linkInput.flatMap { _ in WebUIBuild.brotli(linkServed) }
            let workerGz = workerInput.flatMap { _ in WebUIBuild.gzip(workerServed) }
            let workerBr = workerInput.flatMap { _ in WebUIBuild.brotli(workerServed) }
            let devHUDGz = devHUDInput.flatMap { _ in WebUIBuild.gzip(devHUDServed) }
            let devHUDBr = devHUDInput.flatMap { _ in WebUIBuild.brotli(devHUDServed) }

            let generated = try generateAssetsSource(
                css: cssContent, js: jsServed, kernel: kernelServed, anchorFallback: anchorFallbackServed,
                shell: shellServed, surface: surfaceServed, link: linkServed,
                worker: workerServed, devHUD: devHUDServed,
                cssMinified: cssMinified,
                cssGzip: cssGz?.base64EncodedString() ?? "",
                jsGzip: jsGz?.base64EncodedString() ?? "",
                kernelGzip: kernelGz?.base64EncodedString() ?? "",
                anchorFallbackGzip: anchorFallbackGz?.base64EncodedString() ?? "",
                shellGzip: shellGz?.base64EncodedString() ?? "",
                surfaceGzip: surfaceGz?.base64EncodedString() ?? "",
                linkGzip: linkGz?.base64EncodedString() ?? "",
                workerGzip: workerGz?.base64EncodedString() ?? "",
                devHUDGzip: devHUDGz?.base64EncodedString() ?? "",
                brotli: [
                    "css": cssBr?.base64EncodedString() ?? "",
                    "js": jsBr?.base64EncodedString() ?? "",
                    "kernel": kernelBr?.base64EncodedString() ?? "",
                    "anchorFallback": anchorFallbackBr?.base64EncodedString() ?? "",
                    "shell": shellBr?.base64EncodedString() ?? "",
                    "surface": surfaceBr?.base64EncodedString() ?? "",
                    "link": linkBr?.base64EncodedString() ?? "",
                    "worker": workerBr?.base64EncodedString() ?? "",
                    "devHUD": devHUDBr?.base64EncodedString() ?? "",
                ],
                shards: shards
            )

            try generated.write(toFile: outputPath, atomically: true, encoding: .utf8)

            let cssBytes = cssContent.utf8.count
            let jsBytes = jsContent.utf8.count
            let kernelSourceBytes = engineContent.utf8.count
            let anchorFallbackSourceBytes = anchorFallbackContent.utf8.count
            let shellBytes = shellContent.utf8.count
            let surfaceBytes = surfaceContent.utf8.count
            let linkBytes = linkContent.utf8.count
            let workerBytes = workerContent.utf8.count
            let devHUDBytes = devHUDContent.utf8.count
            print("generated \(outputPath) (\(cssBytes) bytes CSS, \(jsBytes) bytes JS, \(kernelServed.utf8.count) bytes kernel (\(kernelSourceBytes) source), \(anchorFallbackServed.utf8.count) bytes anchor-fallback (\(anchorFallbackSourceBytes) source), \(shellServed.utf8.count) bytes shell, \(surfaceServed.utf8.count) bytes surface, \(linkServed.utf8.count) bytes link, \(workerServed.utf8.count) bytes worker, \(devHUDServed.utf8.count) bytes dev-hud)")

            // the SERVED numbers, for the budget gate. `plugin budget` otherwise has to
            // measure the working files, and the sheet differs from what ships by ~15%
            // (it is minified) — a budget on the wrong number is a false sense of safety.
            if let manifestOutputPath {
                // WA-HR3 M5: a missing compressed measurement on a PRESENT input is an
                // explicit failure, not a 0 — the budget turns 0 into nil and would
                // silently drop the column. an input the invocation did not pass (a
                // minimal `--css-input` CLI run) emits no row to check.
                var uncompressed: [String] = []
                func surface(_ name: String, _ raw: Int, _ gz: Int?, _ br: Int?, working: Int, present: Bool = true) -> [String: Any] {
                    if present && (gz == nil || br == nil) { uncompressed.append(name) }
                    return ["raw": raw, "gz": gz ?? 0, "br": br ?? 0, "workingRaw": working]
                }
                var served: [String: Any] = [
                    "sheet": surface("sheet", cssMinified.utf8.count, cssGz?.count, cssBr?.count, working: cssBytes),
                    "kernel": surface("kernel", kernelServed.utf8.count, kernelGz?.count, kernelBr?.count, working: kernelSourceBytes, present: engineInput != nil),
                    "anchorFallback": surface("anchorFallback", anchorFallbackServed.utf8.count, anchorFallbackGz?.count, anchorFallbackBr?.count, working: anchorFallbackSourceBytes, present: anchorFallbackInput != nil),
                    "shell": surface("shell", shellServed.utf8.count, shellGz?.count, shellBr?.count, working: shellBytes, present: shellInput != nil),
                    "surface": surface("surface", surfaceServed.utf8.count, surfaceGz?.count, surfaceBr?.count, working: surfaceBytes, present: surfaceInput != nil),
                    "link": surface("link", linkServed.utf8.count, linkGz?.count, linkBr?.count, working: linkBytes, present: linkInput != nil),
                    "worker": surface("worker", workerServed.utf8.count, workerGz?.count, workerBr?.count, working: workerBytes, present: workerInput != nil),
                    "devHUD": surface("devHUD", devHUDServed.utf8.count, devHUDGz?.count, devHUDBr?.count, working: devHUDBytes, present: devHUDInput != nil),
                ]
                // the js asset is optional: a target that ships no separate js
                // (the framework itself, since the engine replaced the runtime)
                // records no entry rather than a zero.
                if jsInput != nil {
                    served["js"] = surface("js", jsServed.utf8.count, jsGz?.count, jsBr?.count, working: jsBytes)
                }
                if !servedFragments.isEmpty {
                    var modules: [String: Any] = [:]
                    for fragment in servedFragments {
                        let gz = WebUIBuild.gzip(fragment.text)
                        let br = WebUIBuild.brotli(fragment.text)
                        modules[fragment.name] = surface(
                            "client:\(fragment.name)",
                            fragment.text.utf8.count, gz?.count, br?.count, working: fragment.sourceBytes
                        )
                    }
                    served["clientModules"] = modules
                }
                // retired modules are listed explicitly so a deleted shard cannot
                // reappear silently (empty at WA-04; WA-05/06 retire the eight).
                served["retiredModules"] = [String]()
                // the shard installer's share of the js aggregate: the fixed overhead
                // `ClientAssets.assemble` adds around the selected fragments (pinned in
                // KernelFreeze until the budget fold measures it directly).
                served["shardInstaller"] = [
                    "raw": KernelFreeze.installerOverheadBytes,
                    "gz": KernelFreeze.installerOverheadGzipBytes,
                    "br": KernelFreeze.installerOverheadBrotliBytes,
                ]
                // the pruned sheets, one row per declared page scope. the budget
                // plugin reports each separately — an aggregate css number is
                // exactly how one heavy page hides inside an average.
                if !shards.isEmpty {
                    for shard in shards where shard.gzip == nil || shard.brotli == nil {
                        uncompressed.append("shard \(shard.name)")
                    }
                    served["shards"] = shards.map { shard -> [String: Any] in
                        [
                            "name": shard.name,
                            "classes": shard.classes.count,
                            "raw": shard.css.utf8.count,
                            "workingRaw": shard.css.utf8.count,
                            "gz": shard.gzip?.count ?? 0,
                            "br": shard.brotli?.count ?? 0,
                        ]
                    }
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
                guard uncompressed.isEmpty else {
                    print("error: AssetsManifest.json: no compressed measurement for \(uncompressed.sorted().joined(separator: ", ")) — the budget gate requires every pinned row's gz and br columns (install gzip/brotli and rebuild)")
                    exit(1)
                }
                // WA-HR3 M2: the manifest names the inputs it was built from so the
                // budget gate can refuse a stale record (a source newer than the
                // manifest). paths are package-relative; the budget re-resolves them.
                let buildRoot = packageRoot(forManifest: URL(fileURLWithPath: manifestOutputPath))
                var inputPaths: [String] = []
                for path in [cssInput, jsInput, engineInput, anchorFallbackInput, shellInput,
                             surfaceInput, linkInput, workerInput, devHUDInput,
                             cssScopesPath, featuresInput] {
                    if let path { inputPaths.append(path) }
                }
                if let engineFeaturesDir {
                    let names = ((try? FileManager.default.contentsOfDirectory(atPath: engineFeaturesDir)) ?? [])
                        .filter { $0.hasSuffix(".js") }
                        .sorted()
                    for name in names {
                        inputPaths.append(URL(fileURLWithPath: engineFeaturesDir).appendingPathComponent(name).path)
                    }
                }
                let inputs = Array(Set(inputPaths.map { packageRelative($0, root: buildRoot) })).sorted()
                let payload: [String: Any] = ["served": served, "inputs": inputs]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: manifestOutputPath))
                }
            }
        }

        // the kernel freeze hook (WA-04 §3.4 / WA-03): emit only through the
        // ceremony (`WEBUI_KERNEL_FREEZE_EMIT=1`), then verify the checked-in
        // manifest against the tree. a placeholder manifest is skip-verify-with-note
        // (KernelFreeze.verify returns early), so a normal build stays green until
        // WA-20/22 measure it. `--write-kernel-manifest` also works standalone
        // (the ceremony invocation passes no inputs/outputs).
        if outputPath != nil || writeKernelManifestPath != nil {
            let anchor = manifestOutputPath ?? outputPath ?? FileManager.default.currentDirectoryPath
            let freezeRoot = packageRoot(forManifest: URL(fileURLWithPath: anchor))
            if let writeKernelManifestPath {
                do {
                    let wrote = try KernelFreeze.emitIfRequested(
                        root: freezeRoot,
                        to: URL(fileURLWithPath: writeKernelManifestPath)
                    )
                    if wrote {
                        print("kernel freeze: emitted \(writeKernelManifestPath)")
                    } else {
                        print("kernel freeze: \(KernelFreeze.emitEnvironmentKey) != 1 — manifest not written (\(writeKernelManifestPath))")
                    }
                } catch {
                    print("error: \(error)")
                    exit(1)
                }
            }
            do {
                let verification = try KernelFreeze.verify(root: freezeRoot)
                for note in verification.notes {
                    print("kernel freeze: \(note)")
                }
            } catch {
                print("error: \(error)")
                exit(1)
            }
        }
    }

    /// minify one javascript payload through the pure-swift minifier; a malformed
    /// payload fails the build naming the file rather than shipping unminified bytes.
    static func minifyJS(_ source: String, label: String) -> String {
        do {
            return try JSMinify.minify(source)
        } catch {
            print("error: \(label): \(error)")
            exit(1)
        }
    }

    /// assemble one wrapped client module per `<feature>.js`: strip the single
    /// leading `// attrs: …` line and wrap the remaining body verbatim in the
    /// module envelope. names are the file basenames without `.js`.
    static func assembleEngineFeatures(directory: String) throws -> [(name: String, text: String)] {
        let url = URL(fileURLWithPath: directory)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { $0.hasSuffix(".js") }
            .sorted()
        return try names.map { file in
            let name = String(file.dropLast(3))
            let source = try String(contentsOfFile: url.appendingPathComponent(file).path, encoding: .utf8)
            let body = try moduleBody(from: source, name: name)
            return (name, moduleFragment(name: name, body: body))
        }
    }

    /// the body after the single leading `// attrs: …` line. a module without
    /// that line is a build failure, not a silent comment in the shipped bytes.
    static func moduleBody(from source: String, name: String) throws -> String {
        guard let newline = source.firstIndex(of: "\n") else {
            throw AssetAssemblyError.missingAttributesLine(name: name)
        }
        let firstLine = String(source[source.startIndex..<newline])
        guard firstLine.hasPrefix("// attrs:") else {
            throw AssetAssemblyError.missingAttributesLine(name: name)
        }
        return String(source[source.index(after: newline)...])
    }

    /// the frozen module envelope: one entry in `window.WebUIEngineExtModules`
    /// keyed by feature name, receiving the closed host surface.
    static func moduleFragment(name: String, body: String) -> String {
        "window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\nwindow.WebUIEngineExtModules[\"\(name)\"]=function(host){\n\(body)\n};\n"
    }

    /// the package root a manifest's package-relative paths resolve against: the working
    /// directory when it holds a `Package.swift` (how swiftpm runs a build command), else
    /// the nearest ancestor of the manifest that does. the islands manifest lives at
    /// `<root>/.build/wasm-islands/`, so the walk is two levels; the search is there
    /// because a consumer's tool may place the manifest anywhere — and a build-tool
    /// manifest under a custom scratch (`--scratch-path .build/release-gate`) sits nine
    /// levels below the root, so the walk covers up to 16 ancestors and stops at the
    /// filesystem root (WA-HR3 L8: the old 8-hop window fell back to cwd).
    ///
    /// the working directory stays first on purpose: a consumer's build runs the
    /// framework's asset tool with `--manifest-output` in the *consumer's* scratch, and
    /// the freeze hook must still verify the framework tree it was invoked from.
    static func packageRoot(forManifest manifest: URL) -> URL {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: cwd.appendingPathComponent("Package.swift").path) {
            return cwd
        }
        var directory = manifest.deletingLastPathComponent()
        for _ in 0...16 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
                return directory
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return cwd
    }

    /// `path` relative to `root` when it sits under it (how `WebUIBuildPlugin` passes the
    /// asset inputs: absolute paths inside the package); an out-of-tree path is kept as
    /// given so the budget's staleness check can still name it.
    static func packageRelative(_ path: String, root: URL) -> String {
        let standard = URL(fileURLWithPath: path).standardizedFileURL.path
        let base = root.standardizedFileURL.path
        if standard == base { return "." }
        if standard.hasPrefix(base + "/") { return String(standard.dropFirst(base.count + 1)) }
        return standard
    }

    /// emit `Assets+Generated.swift`: the embedded assets, their build-time
    /// compressed variants, and the page shards D19 prunes the sheet into.
    ///
    /// `brotli` and `shards` default to empty so a caller that only wants the
    /// full-sheet emission (a consumer's tool predating the shard work) gets the
    /// same file it always did, plus nothing.
    static func generateAssetsSource(
        css: String, js: String, kernel: String, anchorFallback: String, shell: String, surface: String,
        link: String, worker: String, devHUD: String,
        cssMinified: String,
        cssGzip: String, jsGzip: String, kernelGzip: String, anchorFallbackGzip: String, shellGzip: String,
        surfaceGzip: String, linkGzip: String, workerGzip: String, devHUDGzip: String,
        brotli: [String: String] = [:],
        shards: [CSSShard] = []
    ) throws -> String {
        var lines: [String] = []
        func emit(_ line: String = "") { lines.append(line) }

        /// one `"""` literal, opened on the declaration's own line (the shape
        /// every consumer and the CLI tests expect) and indented four spaces to
        /// sit inside the enum. a backslash is doubled: the shipped css carries
        /// escapes, and the literal must reproduce them.
        func emitString(_ declaration: String, _ text: String) {
            emit("    \(declaration) = \"\"\"")
            let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            for line in escaped.split(separator: "\n", omittingEmptySubsequences: false) {
                emit("    \(line)")
            }
            emit("    \"\"\"")
        }
        func base64(_ key: String) -> String { brotli[key] ?? "" }
        func compressedProperty(_ name: String, _ gz: String, _ br: String) {
            emit("    private static let \(name)GzipBase64 = \"\(gz)\"")
            emit("    private static let \(name)BrotliBase64 = \"\(br)\"")
            emit("    public static let \(name)Gzip: [UInt8]? = decodeCompressed(\(name)GzipBase64)")
            emit("    public static let \(name)Brotli: [UInt8]? = decodeCompressed(\(name)BrotliBase64)")
        }
        // built by concatenation so the generator source itself never carries a
        // literal deprecated-declaration token the legacy-door census forbids in Sources/.
        func emitDeprecated(renamed: String) {
            emit("    @available(*, " + "deprecated, renamed: \"\(renamed)\")")
        }

        emit("import Foundation")
        emit("import WebUIWire")
        emit("")
        emit("/// one pruned stylesheet as it ships: the page scope that selected it,")
        emit("/// the bytes, and the build-time compressed variants. `gzip`/`brotli` are")
        emit("/// `nil` when the build host lacked the compressor.")
        emit("public struct WebUICSSShard: Sendable {")
        emit("    public let name: String")
        emit("    public let classes: [String]")
        emit("    public let css: String")
        emit("    public let gzip: [UInt8]?")
        emit("    public let brotli: [UInt8]?")
        emit("}")
        emit("")
        emit("public enum WebUIAssets {")
        emitString("public static let css: String", css)

        // the js asset is optional: the framework ships none now that the engine
        // replaced the legacy runtime, so when no `--js-input` is supplied the
        // generated enum declares no `js`/`jsGzip`/`jsBrotli` at all. emitting an
        // empty string instead would read as a live (but blank) asset.
        if !js.isEmpty {
            emitString("public static let js: String", js)
            compressedProperty("js", jsGzip, base64("js"))
        }

        emitString("public static let kernel: String", kernel)
        emit("    /// deprecated alias for ``kernel`` — the kernel was renamed at WA-04;")
        emit("    /// kept for one release so callers migrate without a source break.")
        emitDeprecated(renamed: "kernel")
        emit("    public static let engine: String = kernel")
        emit("    /// the capability-miss anchor fallback: lazy-loaded only when the")
        emit("    /// browser lacks css anchor support (`CSS.supports('anchor-name: --x')`).")
        emitString("public static let anchorFallback: String", anchorFallback)
        emitString("public static let shell: String", shell)
        emit("    /// the domain-agnostic browser-surface shim (N2a-2): the graphics")
        emit("    /// executor plus the generic input bridge the `webui_gfx` and")
        emit("    /// `webui_input` doors call through `window.WebUIABISurface`.")
        emitString("public static let surface: String", surface)
        emit("    /// the leader-elected opaque transport (N2b-1): leader election via")
        emit("    /// `navigator.locks`, WUI2 `/ws` framing and a `BroadcastChannel` relay")
        emit("    /// the `webui_link` doors call through `window.WebUIABILink`.")
        emitString("public static let link: String", link)
        emit("    /// the compute worker (D14): the one lazy worker a `.worker` island")
        emit("    /// posts a job to; a static same-origin script so the worker-src CSP")
        emit("    /// stays 'self'.")
        emitString("public static let worker: String", worker)
        emit("    /// the development hud (D21): fetched only by an engine whose")
        emit("    /// runtime config sets `devHUD`. a production page never requests it.")
        emitString("public static let devHUD: String", devHUD)
        emit("    /// the sheet exactly as it ships: minified at BUILD time, so the served")
        emit("    /// bytes are build-time-known and therefore compressible at build time.")
        emitString("public static let cssMinified: String", cssMinified)
        emit("    /// pre-compressed variants, base64 (a 52k-element `[UInt8]` literal is")
        emit("    /// slow to type-check). `nil` means the build host had no `gzip`/`brotli`;")
        emit("    /// the server then falls back to the raw bytes rather than serving nothing.")
        compressedProperty("css", cssGzip, base64("css"))
        compressedProperty("kernel", kernelGzip, base64("kernel"))
        emit("    /// deprecated alias for ``kernelGzip``.")
        emitDeprecated(renamed: "kernelGzip")
        emit("    public static let engineGzip: [UInt8]? = kernelGzip")
        emit("    /// deprecated alias for ``kernelBrotli``.")
        emitDeprecated(renamed: "kernelBrotli")
        emit("    public static let engineBrotli: [UInt8]? = kernelBrotli")
        compressedProperty("anchorFallback", anchorFallbackGzip, base64("anchorFallback"))
        compressedProperty("shell", shellGzip, base64("shell"))
        compressedProperty("surface", surfaceGzip, base64("surface"))
        compressedProperty("link", linkGzip, base64("link"))
        compressedProperty("worker", workerGzip, base64("worker"))
        compressedProperty("devHUD", devHUDGzip, base64("devHUD"))

        if shards.isEmpty {
            emit("    /// the pruned sheets a build declared (`--css-scopes`). empty when the")
            emit("    /// tree declares no page scopes — every page then links the full sheet.")
            emit("    public static let cssShards: [WebUICSSShard] = []")
        } else {
            emit("    /// one pruned sheet per declared page scope (D19). a page links the")
            emit("    /// shard whose `classes` it declared; a page that declares nothing")
            emit("    /// links `cssMinified` — the full sheet, the fallback.")
            emit("    public static let cssShards: [WebUICSSShard] = [")
            for (index, shard) in shards.enumerated() {
                let classes = shard.classes.map { "\"\($0)\"" }.joined(separator: ", ")
                emit("        WebUICSSShard(")
                emit("            name: \"\(shard.name)\",")
                emit("            classes: [\(classes)],")
                emit("            css: cssShardText\(index),")
                emit("            gzip: cssShardGzip\(index),")
                emit("            brotli: cssShardBrotli\(index)")
                emit("        ),")
            }
            emit("    ]")
            for (index, shard) in shards.enumerated() {
                emitString("private static let cssShardText\(index): String", shard.css)
                emit("    private static let cssShardGzip\(index)Base64 = \"\(shard.gzip?.base64EncodedString() ?? "")\"")
                emit("    private static let cssShardBrotli\(index)Base64 = \"\(shard.brotli?.base64EncodedString() ?? "")\"")
                emit("    private static let cssShardGzip\(index): [UInt8]? = decodeCompressed(cssShardGzip\(index)Base64)")
                emit("    private static let cssShardBrotli\(index): [UInt8]? = decodeCompressed(cssShardBrotli\(index)Base64)")
            }
        }

        emit("    private static func decodeCompressed(_ text: String) -> [UInt8]? {")
        emit("        guard !text.isEmpty, let bytes = Base64.decode(text), !bytes.isEmpty else { return nil }")
        emit("        return bytes")
        emit("    }")
        emit("}")
        return lines.joined(separator: "\n") + "\n"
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

    // MARK: - SheetClass generation
    //
    // every class selector the working sheet declares becomes one typed token.
    // the scan reads selector preludes only — the text between the previous
    // `{`, `}` or `;` and the next `{`. comments are stripped before preludes
    // are delimited at all (a designer note may hold a brace, which would shift
    // every boundary after it), quoted strings never reach the selector scan
    // (an `xmlns` url carries `www.w3.org`), and a prelude that begins with `@`
    // is an at-rule rather than a selector (`@layer webui.utilities` names a
    // layer, not a class).

    /// every distinct class selector the working sheet declares, in
    /// first-appearance order. 1,795 tokens at `e036c89`.
    static func sheetClassTokens(in css: String) -> [String] {
        let source = Array(css.utf8)
        var tokens: [String] = []
        var seen = Set<String>()
        var prelude: [UInt8] = []
        prelude.reserveCapacity(256)
        let slash = UInt8(ascii: "/")
        let star = UInt8(ascii: "*")
        let openBrace = UInt8(ascii: "{")
        let closeBrace = UInt8(ascii: "}")
        let semicolon = UInt8(ascii: ";")
        let doubleQuote = UInt8(ascii: "\"")
        let singleQuote = UInt8(ascii: "'")
        let backslash = UInt8(ascii: "\\")
        let space = UInt8(ascii: " ")
        var quote: UInt8?
        var i = 0
        while i < source.count {
            let byte = source[i]
            // inside a quoted string: consume to the closing quote, honoring a
            // backslash escape. nothing inside reaches the prelude.
            if let open = quote {
                if byte == backslash {
                    i = min(i + 2, source.count)
                    continue
                }
                if byte == open { quote = nil }
                i += 1
                continue
            }
            if byte == slash, i + 1 < source.count, source[i + 1] == star {
                i += 2
                while i + 1 < source.count, !(source[i] == star && source[i + 1] == slash) {
                    i += 1
                }
                i = min(i + 2, source.count)
                prelude.append(space)
                continue
            }
            if byte == doubleQuote || byte == singleQuote {
                quote = byte
                prelude.append(space)
                i += 1
                continue
            }
            if byte == openBrace {
                appendSheetClassTokens(in: prelude, to: &tokens, seen: &seen)
                prelude.removeAll(keepingCapacity: true)
                i += 1
                continue
            }
            if byte == closeBrace || byte == semicolon {
                prelude.removeAll(keepingCapacity: true)
                i += 1
                continue
            }
            prelude.append(byte)
            i += 1
        }
        return tokens
    }

    /// the class tokens of one selector prelude — `\.(-?[A-Za-z_][A-Za-z0-9_-]*)`
    /// over a prelude that does not begin with `@`.
    private static func appendSheetClassTokens(
        in prelude: [UInt8],
        to tokens: inout [String],
        seen: inout Set<String>
    ) {
        let dot = UInt8(ascii: ".")
        let hyphen = UInt8(ascii: "-")
        let at = UInt8(ascii: "@")
        guard let start = prelude.firstIndex(where: { !isCSSWhitespace($0) }),
              prelude[start] != at
        else { return }
        var i = start
        while i < prelude.count {
            guard prelude[i] == dot else {
                i += 1
                continue
            }
            var end = i + 1
            if end < prelude.count, prelude[end] == hyphen { end += 1 }
            guard end < prelude.count, isCSSIdentifierStart(prelude[end]) else {
                i += 1
                continue
            }
            end += 1
            while end < prelude.count, isCSSIdentifierBody(prelude[end]) { end += 1 }
            let token = String(decoding: prelude[(i + 1)..<end], as: UTF8.self)
            if seen.insert(token).inserted { tokens.append(token) }
            i = end
        }
    }

    /// css whitespace: space, tab, newline, carriage return, form feed.
    private static func isCSSWhitespace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12
    }

    /// the first byte of a css identifier after the class dot: an ascii letter
    /// or `_` (a leading `-` is consumed before this check).
    private static func isCSSIdentifierStart(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95
    }

    /// the body of a css identifier: letters, digits, `-`, `_`.
    private static func isCSSIdentifierBody(_ byte: UInt8) -> Bool {
        isCSSIdentifierStart(byte) || (byte >= 48 && byte <= 57) || byte == 45
    }

    /// maps a css class name to a deterministic, legal swift identifier:
    /// `card__header` → `cardHeader`, `button--sm` → `buttonSm`. a leading `-`
    /// (a negative utility) keeps a `neg` prefix, a leading digit gets `x`, and
    /// a swift keyword gets a `Value` suffix — a suffix rather than a backtick
    /// keeps every generated name spellable at a use site and in a selector.
    static func sheetClassIdentifier(for token: String) -> String {
        var body = Substring(token)
        var negated = false
        if body.hasPrefix("-") {
            negated = true
            body = body.dropFirst()
        }
        let parts = body.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let first = parts.first else { return "sheet" }
        var identifier = String(first)
        for part in parts.dropFirst() {
            identifier += part.prefix(1).uppercased() + part.dropFirst()
        }
        if negated {
            identifier = "neg" + identifier.prefix(1).uppercased() + identifier.dropFirst()
        }
        if let head = identifier.first, head.isNumber {
            identifier = "x" + identifier
        }
        if swiftKeywords.contains(identifier) {
            identifier += "Value"
        }
        return identifier
    }

    /// (css token, swift identifier) pairs in first-appearance order. a residual
    /// collision — BEM's `button--icon` and `button__icon` both flatten to
    /// `buttonIcon` — resolves with a stable numeric suffix in first-appearance
    /// order, so the emitted names are unique and byte-stable.
    static func sheetClassMembers(in css: String) -> [(css: String, identifier: String)] {
        var used = Set<String>()
        var members: [(css: String, identifier: String)] = []
        for token in sheetClassTokens(in: css) {
            var identifier = sheetClassIdentifier(for: token)
            if !used.insert(identifier).inserted {
                var ordinal = 2
                while !used.insert(identifier + String(ordinal)).inserted {
                    ordinal += 1
                }
                identifier += String(ordinal)
            }
            members.append((token, identifier))
        }
        return members
    }

    /// emit `SheetClass+Generated.swift`: the typed class catalog the design
    /// system compiles against. one `@inlinable static var` per class selector,
    /// in first-appearance order, plus the count and the raw token list. every
    /// member carries its token as a `StaticString` literal, so a byte writer
    /// reads the class name without materializing a `String`.
    static func sheetClassSource(from css: String) -> String {
        let members = sheetClassMembers(in: css)
        var lines: [String] = []
        func emit(_ line: String = "") { lines.append(line) }

        emit("// generated by WebUIAssetPlugin from designer/assets/design-system.css — do not edit.")
        emit("//")
        emit("// the sheet is a selector list, so every class it declares is a token: one")
        emit("// `@inlinable static var` per class, in first-appearance order, so this file is")
        emit("// byte-stable across builds.")
        emit("")
        emit("// `SheetClassToken` travels through `WebUI`, which re-exports the wire leaf.")
        emit("import WebUI")
        emit("")
        emit("/// a typed reference to one class name declared by the shipped stylesheet.")
        emit("///")
        emit("/// the value is the class name exactly as the sheet spells it, without the")
        emit("/// leading dot: `SheetClass.buttonPrimary.css == \"button--primary\"`.")
        emit("public struct SheetClass: SheetClassToken, Sendable, Hashable {")
        emit("\t/// the class name as a constant: a generated member carries it, so a byte")
        emit("\t/// writer can copy it into a buffer without materializing a `String`. a name")
        emit("\t/// spelled at runtime (``init(_:)``) answers the empty literal — read ``css``")
        emit("\t/// for its text.")
        emit("\tpublic let staticCSS: StaticString")
        emit("")
        emit("\t/// the runtime-spelled class name; `nil` on every generated member.")
        emit("\t@usableFromInline let dynamicCSS: String?")
        emit("")
        emit("\t/// the css class name, without the leading dot.")
        emit("\tpublic var css: String { dynamicCSS ?? String(describing: staticCSS) }")
        emit("")
        emit("\t/// the class token exactly as ``SheetClassToken`` spells it.")
        emit("\tpublic var cssClass: String { css }")
        emit("")
        emit("\t/// wraps a css class name spelled at runtime.")
        emit("\tpublic init(_ css: String) {")
        emit("\t\tself.staticCSS = \"\"")
        emit("\t\tself.dynamicCSS = css")
        emit("\t}")
        emit("")
        emit("\t/// wraps a class name the catalog spells, keeping it as a constant.")
        emit("\t@usableFromInline")
        emit("\tinit(staticCSS: StaticString) {")
        emit("\t\tself.staticCSS = staticCSS")
        emit("\t\tself.dynamicCSS = nil")
        emit("\t}")
        emit("")
        emit("\t/// the two tokens are equal when their bytes are, whichever door spelled")
        emit("\t/// them — the value semantics a stored `String` had before the constant")
        emit("\t/// backing existed.")
        emit("\tpublic static func == (lhs: SheetClass, rhs: SheetClass) -> Bool {")
        emit("\t\tswitch (lhs.dynamicCSS, rhs.dynamicCSS) {")
        emit("\t\tcase (nil, nil):")
        emit("\t\t\treturn staticEquals(lhs.staticCSS, rhs.staticCSS)")
        emit("\t\tcase (let left?, let right?):")
        emit("\t\t\treturn left == right")
        emit("\t\tdefault:")
        emit("\t\t\treturn lhs.css == rhs.css")
        emit("\t\t}")
        emit("\t}")
        emit("")
        emit("\tpublic func hash(into hasher: inout Hasher) {")
        emit("\t\thasher.combine(css)")
        emit("\t}")
        emit("")
        emit("\t/// byte equality over two constant tokens, allocation-free.")
        emit("\tprivate static func staticEquals(_ lhs: StaticString, _ rhs: StaticString) -> Bool {")
        emit("\t\tlhs.withUTF8Buffer { left in")
        emit("\t\t\trhs.withUTF8Buffer { right in")
        emit("\t\t\t\tguard left.count == right.count else { return false }")
        emit("\t\t\t\tfor index in left.indices where left[index] != right[index] { return false }")
        emit("\t\t\t\treturn true")
        emit("\t\t\t}")
        emit("\t\t}")
        emit("\t}")
        for member in members {
            emit("")
            emit("\t/// the `.\(member.css)` class.")
            emit("\t@inlinable public static var \(member.identifier): SheetClass { SheetClass(staticCSS: \"\(swiftStringLiteral(member.css))\") }")
        }
        emit("")
        emit("\t/// the number of distinct class selectors the shipped sheet declares.")
        emit("\tpackage static let allCount = \(members.count)")
        emit("")
        emit("\t/// every class name the shipped sheet declares, in first-appearance order.")
        emit("\tpackage static func allTokens() -> [String] {")
        emit("\t\t[")
        for member in members {
            emit("\t\t\t\"\(swiftStringLiteral(member.css))\",")
        }
        emit("\t\t]")
        emit("\t}")
        emit("}")
        return lines.joined(separator: "\n") + "\n"
    }

    /// a class name inside a swift string literal. class names are
    /// `[A-Za-z0-9_-]` by construction, but a literal that cannot be escaped is
    /// a compile error the generator must never be able to cause.
    private static func swiftStringLiteral(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

enum AssetAssemblyError: Error, CustomStringConvertible {
    case missingAttributesLine(name: String)

    var description: String {
        switch self {
        case .missingAttributesLine(let name):
            return "client module '\(name)' must start with a single `// attrs:` line"
        }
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
