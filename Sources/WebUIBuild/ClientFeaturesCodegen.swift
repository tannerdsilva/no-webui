// MARK: - ClientFeaturesCodegen

/// the client-feature partition generators: the scope file's tokens become the
/// leaf feature bits, the typed attributes, the host feature-name table and the
/// assembled client fragments.
///
/// every emitter is deterministic: entries are read in file order and tokens in
/// declaration order, so two runs over the same scope file are byte-identical.
package enum ClientFeaturesCodegen {

	/// one attribute token and the swift member it becomes.
	package struct Member: Sendable, Equatable {
		/// the attribute token exactly as the scope file spells it.
		package let token: String
		/// the swift member name: a legal identifier, never backticked.
		package let identifier: String
		/// the feature bit that owns the token.
		package let feature: String

		package init(token: String, identifier: String, feature: String) {
			self.token = token
			self.identifier = identifier
			self.feature = feature
		}
	}

	/// the fragment key a feature's module ships under: `a11yExt` maps to the
	/// hyphenated module name `a11y-ext`, every other feature is its own key.
	/// the key is the module's `WebUIEngineExtModules["…"]` registration name.
	static func fragmentKey(for feature: String) -> String {
		feature == "a11yExt" ? "a11y-ext" : feature
	}

	/// maps an attribute token to its swift member name: strip the `data-`
	/// prefix, then apply `PageScopeCodegen.identifier(for:)`.
	package static func identifier(forToken token: String) -> String {
		let stripped = token.hasPrefix("data-") ? String(token.dropFirst("data-".count)) : token
		return PageScopeCodegen.identifier(for: stripped)
	}

	/// (token, identifier, feature) triples in file order. a residual collision
	/// — two token spellings that flatten to one identifier — resolves with the
	/// same stable numeric suffix `PageScopeCodegen.members` assigns.
	package static func members(for entries: [ScopeEntry]) -> [Member] {
		var used = Set<String>()
		var members: [Member] = []
		for entry in entries {
			for token in entry.tokens {
				var identifier = identifier(forToken: token)
				if !used.insert(identifier).inserted {
					var ordinal = 2
					while !used.insert(identifier + String(ordinal)).inserted {
						ordinal += 1
					}
					identifier += String(ordinal)
				}
				members.append(Member(token: token, identifier: identifier, feature: entry.name))
			}
		}
		return members
	}

	/// emit `ClientFeatures+Generated.swift`: one bit per feature in file
	/// order, `all` as the union of the declared bits, and the host-only
	/// attribute-name table.
	package static func bitsSource(for entries: [ScopeEntry]) -> String {
		var lines: [String] = []
		func emit(_ line: String = "") { lines.append(line) }

		emit("// generated from designer/assets/client-features.txt — do not edit.")
		emit("//")
		emit("// one bit per feature, in file order. the bit assignment is the wire: a page's")
		emit("// bit set selects its client shard, so the order is stable across builds and a")
		emit("// feature is never removed — a retired feature keeps its bit and its module")
		emit("// becomes empty.")
		emit("extension ClientFeatures {")
		for (index, entry) in entries.enumerated() {
			emit("\t/// the `\(escaped(entry.name))` feature.")
			emit("\t@inlinable public static var \(entry.name): ClientFeatures { ClientFeatures(rawValue: 1 << \(index)) }")
		}
		emit("")
		emit("\t/// every bit this vocabulary declares (not `UInt16.max`; unused bits stay unset).")
		emit("\t@inlinable public static var all: ClientFeatures {")
		emit("\t\t[\(entries.map { "." + $0.name }.joined(separator: ", "))]")
		emit("\t}")
		emit("}")
		emit("")
		emit("#if !hasFeature(Embedded)")
		emit("extension ClientFeatureTable {")
		emit("\t/// every attribute token the scope file assigns, to the feature that owns it.")
		emit("\tpackage static let byAttribute: [String: ClientFeatures] = [")
		for entry in entries {
			for token in entry.tokens {
				emit("\t\t\"\(escaped(token))\": .\(entry.name),")
			}
		}
		emit("\t]")
		emit("")
		emit("\t/// the feature that owns `name`. an unknown name answers `.core` — unknown")
		emit("\t/// names are what `ClientFeatureCensusTests` hunts, never a runtime trap, and")
		emit("\t/// because `.core` is always unioned an unknown attribute never pulls bytes.")
		emit("\tpackage static func feature(forAttributeName name: String) -> ClientFeatures {")
		emit("\t\tbyAttribute[name] ?? .core")
		emit("\t}")
		emit("}")
		emit("#endif")
		return lines.joined(separator: "\n") + "\n"
	}

	/// emit `ClientAttribute+Generated.swift`: one typed static per attribute
	/// token in file order.
	package static func attributeSource(for entries: [ScopeEntry]) -> String {
		var lines: [String] = []
		func emit(_ line: String = "") { lines.append(line) }

		emit("// generated from designer/assets/client-features.txt — do not edit.")
		emit("extension ClientAttribute {")
		for member in members(for: entries) {
			emit("\t/// the `\(escaped(member.token))` token.")
			emit("\t@inlinable public static var \(member.identifier): ClientAttribute {")
			emit("\t\tClientAttribute(name: \"\(escaped(member.token))\", feature: .\(member.feature))")
			emit("\t}")
		}
		emit("}")
		return lines.joined(separator: "\n") + "\n"
	}

	/// emit `ClientFeatureNames+Generated.swift` — the host-only canonical-name
	/// vocabulary, in the `ClientCapabilities` shape.
	package static func namesSource(for entries: [ScopeEntry]) -> String {
		var lines: [String] = []
		func emit(_ line: String = "") { lines.append(line) }

		emit("// generated from designer/assets/client-features.txt — do not edit.")
		emit("extension ClientFeatures {")
		emit("\t/// the canonical names, in bit order.")
		emit("\tpublic static let orderedNames: [String] = [")
		let names = entries.map { "\"\(escaped($0.name))\"" }.joined(separator: ", ")
		if !names.isEmpty { emit("\t\t\(names),") }
		emit("\t]")
		emit("")
		emit("\t/// the feature a canonical name denotes, or `nil` when the name is not")
		emit("\t/// in the vocabulary.")
		emit("\tpublic static func named(_ name: String) -> ClientFeatures? {")
		emit("\t\tguard let index = orderedNames.firstIndex(of: name) else { return nil }")
		emit("\t\treturn ClientFeatures(rawValue: UInt16(1 << index))")
		emit("\t}")
		emit("")
		emit("\t/// the features this set holds, as canonical names in bit order.")
		emit("\tpublic var names: [String] {")
		emit("\t\tvar result: [String] = []")
		emit("\t\tfor (index, name) in Self.orderedNames.enumerated()")
		emit("\t\twhere contains(ClientFeatures(rawValue: UInt16(1 << index))) {")
		emit("\t\t\tresult.append(name)")
		emit("\t\t}")
		emit("\t\treturn result")
		emit("\t}")
		emit("")
		emit("\t/// the stable serialized spelling: canonical names in bit order, comma")
		emit("\t/// separated, no spaces. the empty set is the empty string.")
		emit("\tpublic var spelling: String {")
		emit("\t\tvar text = \"\"")
		emit("\t\tfor name in names {")
		emit("\t\t\tif !text.isEmpty { text += \",\" }")
		emit("\t\t\ttext += name")
		emit("\t\t}")
		emit("\t\treturn text")
		emit("\t}")
		emit("")
		emit("\t/// decode a ``spelling``. `nil` when any token is not in the vocabulary.")
		emit("\tpublic init?(spelling: String) {")
		emit("\t\tvar value: UInt16 = 0")
		emit("\t\tguard !spelling.isEmpty else {")
		emit("\t\t\tself.init(rawValue: 0)")
		emit("\t\t\treturn")
		emit("\t\t}")
		emit("\t\tfor token in spelling.split(separator: \",\", omittingEmptySubsequences: false) {")
		emit("\t\t\tlet name = Self.trimmed(token)")
		emit("\t\t\tguard let feature = ClientFeatures.named(name) else { return nil }")
		emit("\t\t\tvalue |= feature.rawValue")
		emit("\t\t}")
		emit("\t\tself.init(rawValue: value)")
		emit("\t}")
		emit("")
		emit("\t/// a token's surrounding whitespace removed, without Foundation.")
		emit("\tprivate static func trimmed(_ token: Substring) -> String {")
		emit("\t\tvar start = token.startIndex")
		emit("\t\tvar end = token.endIndex")
		emit("\t\twhile start < end, token[start] == \" \" || token[start] == \"\\t\" { start = token.index(after: start) }")
		emit("\t\twhile end > start {")
		emit("\t\t\tlet before = token.index(before: end)")
		emit("\t\t\tguard token[before] == \" \" || token[before] == \"\\t\" else { break }")
		emit("\t\t\tend = before")
		emit("\t\t}")
		emit("\t\treturn String(token[start..<end])")
		emit("\t}")
		emit("}")
		return lines.joined(separator: "\n") + "\n"
	}

	/// emit `ClientAssets+Generated.swift`: the assembled client fragments keyed
	/// by feature name, in feature file order.
	///
	/// every non-core scope entry keeps a row even when its fragment file is
	/// gone: a retired feature emits the empty literal, zero bytes, so the bit
	/// and the attribute table stay complete (a page's attribute set still
	/// selects the bit) and `ClientAssets.assemble` consumes only present
	/// fragments. `core` is the kernel, never a fragment row.
	package static func clientAssetsSource(fragments: [String: String], entries: [ScopeEntry]) -> String {
		var lines: [String] = []
		func emit(_ line: String = "") { lines.append(line) }

		emit("// generated from designer/assets/client-features.txt — do not edit.")
		emit("public enum WebUIClientModules {")
		emit("\t/// the assembled client fragments, keyed by feature name. a retired")
		emit("\t/// feature keeps its row as the empty literal: it ships zero bytes.")
		emit("\tpublic static let fragments: [String: String] = [")
		var emitted = Set<String>()
		for entry in entries where entry.name != "core" {
			let key = fragmentKey(for: entry.name)
			guard emitted.insert(key).inserted else { continue }
			emit("\t\t\"\(escaped(key))\": \(literal(fragments[key] ?? "")),")
		}
		for name in fragments.keys.sorted() where !emitted.contains(name) {
			guard let fragment = fragments[name] else { continue }
			emitted.insert(name)
			emit("\t\t\"\(escaped(name))\": \(literal(fragment)),")
		}
		emit("\t]")
		emit("}")
		return lines.joined(separator: "\n") + "\n"
	}

	/// a string escaped inside a swift string literal.
	private static func escaped(_ text: String) -> String {
		var out = ""
		out.reserveCapacity(text.count)
		for character in text {
			switch character {
			case "\\": out += "\\\\"
			case "\"": out += "\\\""
			default: out.append(character)
			}
		}
		return out
	}

	/// a complete swift string literal for `text`, with control characters
	/// escaped so the generated line stays on one line.
	private static func literal(_ text: String) -> String {
		var out = "\""
		out.reserveCapacity(text.count + 2)
		for character in text {
			switch character {
			case "\\": out += "\\\\"
			case "\"": out += "\\\""
			case "\n": out += "\\n"
			case "\r": out += "\\r"
			case "\t": out += "\\t"
			default: out.append(character)
			}
		}
		out += "\""
		return out
	}
}
