import Foundation
import Testing

// hardening red R24 — wasm-island-consumer-audit
//
// at bb63333 `WebUIIslandPlugin.auditExports` classifies an artifact's shape
// from a name-keyed closure over `context.package.targets` that follows only
// `.target` edges (`WebUIIslandPlugin.swift:844-847`, `closure(of:in:)` at
// `:1236-1246`). a consumer package's island reaches `WebUIClientRuntime`
// through a `.product(name: "WebUIClientRuntime", package: "no-webui")` edge
// in another package, so that closure contains no `WebUIClientRuntime`, the
// artifact is called a kernel artifact, and the audit throws "links no island
// runtime and declares no capabilities" on every outside-package island.
//
// C6-ratified §1.6.2/§1.6.4 freezes the repair: the shape classification is
// `Self.rootTarget(named: product, in: context.package).map {
// Self.moduleClosure(of: $0).contains("WebUIClientRuntime") } ?? false`, where
// `moduleClosure(of:)` walks `.target` AND `.product` dependency edges, and
// `dependencyNames(_:)` resolves a product edge to the targets it provides.
//
// the plugin's module is not importable from a test target, so these checks
// read the plugin source text the way `ClientABITests` and `DevWatchAndReleaseGateTests`
// pin it: on the audit code itself, not on the file at large. they fail at
// base because the audit still classifies through `context.package.targets`
// and the `.target`-only closure, and has no product-edge walker at all.

@Suite("HardeningRedR24Tests")
struct HardeningRedR24Tests {
	private static let pluginPath = "Plugins/WebUIIslandPlugin/WebUIIslandPlugin.swift"

	/// the plugin's source: `WebUIIslandPlugin.swift` is now a group of tab-indented
	/// `WebUIIslandPlugin*.swift` files read in sorted filename order, joined with a
	/// newline, so the audit code the pins look for stays in one text.
	private static func pluginSource() throws -> String {
		let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
			.appendingPathComponent(pluginPath)
		let dir = url.deletingLastPathComponent()
		let base = url.deletingPathExtension().lastPathComponent
		let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
		let group = names.filter { $0 == base + ".swift" || $0.hasPrefix(base + "+") }.sorted()
		if group.count > 1 {
			return try group
				.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
				.joined(separator: "\n")
		}
		return try String(contentsOf: url, encoding: .utf8)
	}

	// one method's declaration plus body, from the line naming it through the
	// brace that closes it. the signature may span lines (auditExports does),
	// so the end is the brace depth returning to zero, not the first line back
	// at the declaration's indentation.
	private static func functionBody(declaring marker: String, in source: String) -> String? {
		let lines = source.components(separatedBy: "\n")
		guard let start = lines.firstIndex(where: { $0.contains(marker) }) else {
			return nil
		}
		var body: [String] = []
		var depth = 0
		var opened = false
		for line in lines[start...] {
			body.append(line)
			for character in line {
				if character == "{" {
					depth += 1
					opened = true
				} else if character == "}" {
					depth -= 1
				}
			}
			if opened, depth <= 0 { break }
		}
		return opened ? body.joined(separator: "\n") : nil
	}

	@Test("the export audit classifies an island artifact through product dependency edges")
	func auditExportsClassifiesThroughProductEdges() throws {
		let source = try Self.pluginSource()
		let body = try #require(
			Self.functionBody(declaring: "func auditExports(", in: source),
			"auditExports is missing from the plugin"
		)
		#expect(
			!body.contains("context.package.targets { byName"),
			"""
			at bb63333 the export audit still builds its shape from \
			context.package.targets through the .target-only closure: a consumer \
			island that reaches WebUIClientRuntime via a .product(name:package:) \
			edge is classified as a kernel artifact and fails the audit with \
			"links no island runtime and declares no capabilities"
			"""
		)
		#expect(
			body.contains("moduleClosure(of:"),
			"the export audit must classify through moduleClosure(of:), which follows .product edges"
		)
		#expect(
			body.contains("rootTarget(named:"),
			"the export audit must resolve the product's target through rootTarget(named:in:)"
		)
		#expect(
			!body.contains("Self.closure(of:"),
			"the .target-only closure must not classify an artifact"
		)
	}

	@Test("the dependency closure follows `.target` and `.product` edges")
	func closureFollowsProductEdges() throws {
		let source = try Self.pluginSource()
		#expect(
			!source.contains("func closure(of name:"),
			"the name-keyed .target-only closure must be deleted; it cannot see a consumer's .product edge"
		)
		let closure = try #require(
			Self.functionBody(declaring: "func moduleClosure(of ", in: source),
			"moduleClosure(of:) is missing — no product-edge walk exists to classify a consumer island"
		)
		#expect(
			closure.contains("case .product(let product):"),
			"moduleClosure(of:) must switch on the .product dependency edge"
		)
		#expect(
			closure.contains("product.targets"),
			"a .product edge must push the targets the depended-on product provides"
		)
	}

	@Test("the graph audit resolves a product dependency to its target names")
	func dependencyNamesResolvesProducts() throws {
		let source = try Self.pluginSource()
		#expect(
			source.contains("private static func dependencyNames("),
			"dependencyNames(_:) is missing — a .product edge is never resolved to the modules it names"
		)
		let body = try #require(
			Self.functionBody(declaring: "func dependencyNames(", in: source),
			"dependencyNames(_:) is missing from the plugin"
		)
		#expect(
			body.contains("case .product(let product):"),
			"dependencyNames(_:) must switch on the .product dependency edge"
		)
		#expect(
			body.contains("product.targets.map(\\.name)"),
			"a .product edge names every target the product provides"
		)
		#expect(
			source.contains("Self.dependencyNames(dependency)"),
			"auditDependencyGraph must read dependency edges through dependencyNames(_:), not .target only"
		)
	}
}
