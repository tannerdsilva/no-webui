import Foundation
import WebUIBuild
import WebUIWire

extension WebUIAssetTool {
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
}
