import Foundation

// MARK: - Entry
//
// one build-time executable, three subcommands. the first argument selects the
// tool; every argument after it is that tool's own command line, byte for byte
// what its standalone binary took:
//
//   assets   embed the shipped css/js assets (and the token vocabulary, the
//            prebuilt island table, or a consumer's asset manifest)
//   icons    generate, lint, list, stat or preview the svg icon catalog
//   wasm     validate + hash a prebuilt wasm artifact, strip its custom
//            sections, or gzip it
//
// a missing or unknown subcommand prints the usage below and exits non-zero.

@main
enum WebUITool {

	static func main() throws {
		let argv = Array(CommandLine.arguments.dropFirst())
		guard let subcommand = argv.first else {
			printUsage()
			// a usage error is 2, distinct from a subcommand's own failure (1) —
			// the convention `wasm` already used for a bad invocation.
			exit(2)
		}
		let rest = Array(argv.dropFirst())
		switch subcommand {
		case "assets":
			try WebUIAssetTool.run(rest)
		case "icons":
			WebUIIconTool.run(rest)
		case "wasm":
			try WebUIWasmTool.run(rest)
		case "help", "-h", "--help":
			printUsage()
		default:
			writeError("unknown subcommand '\(subcommand)'")
			printUsage()
			exit(2)
		}
	}

	static func printUsage() {
		print("""
		webui-tool -- the build-time toolset for swiftui-for-web

		usage: webui-tool <subcommand> [options]

		subcommands:
		  assets   embed the shipped css/js assets, the token vocabulary, the
		           prebuilt island table, or a consumer's asset manifest (the
		           framework build plugins' path)
		           --css-input <path> --js-input <path> --engine-input <path>
		           --anchor-fallback-input <path> --shell-input <path>
		           --surface-input <path> --link-input <path> --worker-input <path>
		           --devhud-input <path> --output <path>
		           [--engine-features-dir <dir> --features-input <path>]
		           [--tokens-output <path>] [--sheet-class-output <path>]
		           [--page-scope-output <path>] [--features-output <path>]
		           [--client-attributes-output <path>] [--feature-names-output <path>]
		           [--client-assets-output <path>] [--manifest-output <path>]
		           [--write-kernel-manifest <path>] [--used-tokens <path>]
		           [--css-scopes <path>] [--guard-css <path>]…
		           | --embed-manifest <json> --output <path>
		           | --islands-manifest <json> --islands-output <path>
		  icons    generate / lint / list / stats / render-preview the svg icon
		           catalog from designer/icons/icon-manifest.json
		           <verb> --manifest <path> [options]
		  wasm     validate + hash a prebuilt wasm artifact, strip its custom
		           sections, gzip it, or report its anatomy (the `wasm-island`
		           verb's path + the island anatomy tool)
		           --wasm-input <path> --output <path> [--missing] [--sdk <id>]
		           [--product <name>] | --strip-input <wasm> --strip-output <wasm>
		           | --gzip-input <wasm> --gzip-output <wasm.gz>
		           | --anatomy <wasm> [--json] [--name-pairing wave-c|function-index]
		             [--capability-module <name>]
		           | --lean-audit --symbols <nm-output-file|-> --product <name>
		             [--unicode-free] [--json]

		each subcommand keeps its own flags and messages; run `webui-tool
		<subcommand>` with no arguments for that tool's full usage line.
		""")
	}

	private static func writeError(_ message: String) {
		FileHandle.standardError.write(Data("webui-tool: \(message)\n".utf8))
	}
}
