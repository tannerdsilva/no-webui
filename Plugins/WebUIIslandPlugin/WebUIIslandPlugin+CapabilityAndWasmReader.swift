import Foundation
import PackagePlugin

extension WebUIIslandPlugin {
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
	func declaredCapabilities(product: String, package: Package) throws -> Set<String> {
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
	func bundleUnionGrant(product: String, package: Package, shared: Set<String>) throws -> Set<String> {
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
	static func capabilityName(from token: String) -> String? {
		let trimmed = token.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty else { return nil }
		let name = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
		guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
		return name
	}

	/// the canonical capability names, parsed out of `ClientCapabilities.swift`'s
	/// `orderedNames` literal — the one vocabulary the Swift source, the plugin
	/// audit and a manifest all speak.
	static func capabilityVocabulary(in package: Package) -> [String] {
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
	static func hostCallCatalog(in package: Package) -> [String: String] {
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
	static func hostNamespaces(in package: Package) -> [String] {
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
	func auditImports(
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
	static func importEntries(_ bytes: [UInt8]) throws -> [(module: String, name: String)] {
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
	static let builtInSharedModules: Set<String> = [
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
	static let sharedModuleDeclarationFile = "webui-islands.json"

	/// the parsed contents of `webui-islands.json`.
	private struct SharedModuleDeclaration: Decodable {
		let schema: Int
		let sharedModules: [String]?
	}

	/// read `<packageRoot>/webui-islands.json`. an absent file yields `[]`; an
	/// unreadable file, a decode failure or an unknown schema is a usage error
	/// naming the file.
	static func readSharedModuleDeclaration(packageRoot: String) throws -> [String] {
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
	static func readUnicodeFreeDeclaration(packageRoot: String) throws -> [String] {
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
	static func effectiveUnicodeFreeProducts(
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
	static func effectiveSharedModules(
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
	func auditDependencyGraph(package: Package, shared: Set<String>) throws {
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
	static func rootTarget(named name: String, in package: Package) -> Target? {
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
	static func moduleClosure(of root: Target) -> Set<String> {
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
	static func foreignCapabilityModules(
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
	static func exposedNames(in package: Package, target name: String) -> [String] {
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
	static func sourceTarget(named name: String, in package: Package) -> SwiftSourceModuleTarget? {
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
	static func moduleName(of symbol: String) -> String? {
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
	static func exportNames(_ bytes: [UInt8]) throws -> [String] {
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

	static func llvmNM(swiftBin: String) -> String? {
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

	static func run(_ executable: String, _ arguments: [String]) throws -> String {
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


	static func copyFile(from: String, to: String) throws {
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
