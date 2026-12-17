import Foundation
import Testing

// hard red reproducer for `island-consumer-doc-path`.
//
// at `bb63333` `Documentation/ISLANDS.md` is written from inside this repo and
// never describes the consumer path for a package outside `no-webui`:
//
// - `ISLANDS.md:235-237` says the embed plugin generates `WebUIIslandAssets`
//   "into every target that depends on `WebUIServer`" and `:556-559` repeats
//   "for every target in the package graph", with no external-package
//   attachment path anywhere in the file; the words `outside`, `external` and
//   `consumer` do not appear at all.
// - `ISLANDS.md:435` names `WebUIChartSpec.ChartIsland` and `:454` its source
//   file, but never says the target is exported as a library product or how a
//   consumer package depends on it, so the documented chart island cannot be
//   built outside `no-webui`.
// - the `wasm-island` verb's flags are listed at `:507-521` (`--all`,
//   `--product`, `--no-strip`, `--sdk`) and `--shared-module` appears nowhere,
//   so a consumer with its own shared module has no documented way to declare
//   it.
//
// the wave 4 `ISLANDS.md` rewrite (D09: tested outside-package consumer flow,
// exported `WebUIChartSpec`, unified `WebUIAsset`, `--shared-module`) turns
// these green.

@Suite("HardeningRedR38Tests")
struct HardeningRedR38Tests {

	private static let islandsDoc = "Documentation/ISLANDS.md"

	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	/// collapse soft line wraps so a phrase split across two lines still matches.
	private static func collapsed(_ text: String) -> String {
		text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
	}

	/// phrases that would document an outside-package consumer flow; none of
	/// them occurs in `ISLANDS.md` at base.
	private static let consumerPathPhrases: [String] = [
		"outside the package",
		"outside this package",
		"outside no-webui",
		"outside-package",
		"outside package",
		"external package",
		"external consumer",
		"consumer package",
		"downstream package",
		"another package",
		"separate package",
	]

	@Test("ISLANDS.md documents the outside-package consumer path")
	func islandsDocDocumentsOutsidePackageConsumerPath() throws {
		let text = Self.collapsed(try Self.read(Self.islandsDoc)).lowercased()
		let hits = Self.consumerPathPhrases.filter { text.contains($0) }
		#expect(
			!hits.isEmpty,
			"Documentation/ISLANDS.md never describes building or consuming an island from a package outside no-webui (none of \(Self.consumerPathPhrases) occurs)"
		)
	}

	@Test("ISLANDS.md documents the exported WebUIChartSpec product")
	func islandsDocDocumentsExportedChartSpec() throws {
		let text = try Self.read(Self.islandsDoc)
		let flat = Self.collapsed(text)
		let lower = flat.lowercased()
		let importDoor = flat.contains("import WebUIChartSpec")
		let productDoor = flat.contains(".product(name: \"WebUIChartSpec\"")
		let libraryDoor = flat.contains("WebUIChartSpec")
			&& (lower.contains("library product") || lower.contains("exported product"))
		let manifestDoor = flat.contains(".library(name: \"WebUIChartSpec\"")
		#expect(
			importDoor || productDoor || libraryDoor || manifestDoor,
			"Documentation/ISLANDS.md names `WebUIChartSpec` only as an in-package path (`:435`, `:454`) and never as an exported library product or a consumer's package dependency"
		)
	}

	@Test("ISLANDS.md documents the wasm-island --shared-module flag")
	func islandsDocDocumentsSharedModuleFlag() throws {
		let text = try Self.read(Self.islandsDoc)
		#expect(
			text.contains("--shared-module"),
			"Documentation/ISLANDS.md lists the wasm-island flags at `:507-521` and never mentions `--shared-module`"
		)
	}
}
