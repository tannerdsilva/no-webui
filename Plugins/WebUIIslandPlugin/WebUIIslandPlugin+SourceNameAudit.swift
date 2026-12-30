import Foundation
import PackagePlugin

extension WebUIIslandPlugin {
	// MARK: - the name audit (bundle members)

	/// one `Island`/`InteractiveIsland`/`ClientFeature` conformance the source scan
	/// found. `name` is nil when the declaration carries no readable
	/// `static let name = "…"` literal (a computed `static var name`, or a name
	/// declared outside the body) — the audit refuses it rather than guessing.
	struct IslandConformer {
		let typeName: String
		let path: String
		let line: Int
		let name: String?
		/// the tokens of a computed `static var name { … }` expression (e.g.
		/// `CanvaWorkspace.handle.name`); nil for a literal or a missing name. the
		/// per-island name check resolves only the `IslandHandle` indirection.
		let computedName: [String]?
		/// every protocol the declaration's conformance list names. the bundle
		/// name audit spans all three protocols; the per-island name check reads
		/// only `Island`/`InteractiveIsland` (a `ClientFeature` member has no
		/// manifest route).
		let protocols: Set<String>

		/// whether this conformer is an island declaration — the shape the
		/// per-island name check compares against the manifest name.
		var isIslandDeclaration: Bool {
			protocols.contains("Island") || protocols.contains("InteractiveIsland")
		}
	}

	/// one lexical token of a masked source file.
	struct SourceToken {
		let text: String
		let start: Int
		let line: Int
		let depth: Int
		let isString: Bool
	}

	/// the layout whitespace the header scanner skips: space, tab, carriage return,
	/// newline. spelled through `asciiValue` so the source holds no literal tab.
	static func isLayoutSpace(_ character: Character) -> Bool {
		character == " " || character == "\n" || character.asciiValue == 0x09 || character.asciiValue == 0x0D
	}

	/// blank comments and string interiors in a source file, preserving every
	/// character offset and newline. braces, colons and commas left in the masked
	/// text are real code, so the declaration and body scans below never trip on a
	/// comment or a string literal. quotes stay so a literal's extent is readable.
	static func maskedStructure(_ characters: [Character]) -> [Character] {
		var out = characters
		let count = characters.count
		func mask(_ from: Int, _ to: Int) {
			var k = from
			while k < to && k < count {
				if out[k] != "\n" { out[k] = " " }
				k += 1
			}
		}
		// the index just past the closing delimiter of the string that opens at
		// `start`; a `\( … )` interpolation may nest further strings.
		func skipString(_ start: Int) -> Int {
			var i = start + 1
			if i + 2 < count, characters[i] == "\"", characters[i + 1] == "\"", characters[i + 2] == "\"" {
				i += 3
				while i + 2 < count {
					if characters[i] == "\"", characters[i + 1] == "\"", characters[i + 2] == "\"" { return i + 3 }
					i += 1
				}
				return count
			}
			while i < count {
				let c = characters[i]
				if c == "\\" {
					if i + 1 < count, characters[i + 1] == "(" {
						var depth = 1
						var j = i + 2
						while j < count, depth > 0 {
							let d = characters[j]
							if d == "(" { depth += 1 }
							else if d == ")" { depth -= 1 }
							else if d == "\"" { j = skipString(j) - 1 }
							j += 1
						}
						i = j
						continue
					}
					i += 2
					continue
				}
				if c == "\"" { return i + 1 }
				i += 1
			}
			return count
		}
		var index = 0
		while index < count {
			let c = characters[index]
			if c == "/", index + 1 < count, characters[index + 1] == "/" {
				var j = index
				while j < count, characters[j] != "\n" { j += 1 }
				mask(index, j)
				index = j
				continue
			}
			if c == "/", index + 1 < count, characters[index + 1] == "*" {
				var depth = 1
				var j = index + 2
				while j < count, depth > 0 {
					if j + 1 < count, characters[j] == "/", characters[j + 1] == "*" { depth += 1; j += 2; continue }
					if j + 1 < count, characters[j] == "*", characters[j + 1] == "/" { depth -= 1; j += 2; continue }
					j += 1
				}
				mask(index, j)
				index = j
				continue
			}
			if c == "\"" {
				let end = skipString(index)
				if end > index + 2 { mask(index + 1, end - 1) }
				index = end
				continue
			}
			index += 1
		}
		return out
	}

	/// tokenize a file over its masked structure: identifiers, single punctuation
	/// characters, `{`/`}` (with depth), and each string literal as one token. a
	/// blanked comment contributes no token at all.
	static func sourceTokens(_ characters: [Character], structure: [Character]) -> [SourceToken] {
		var tokens: [SourceToken] = []
		var index = 0
		var depth = 0
		var line = 1
		let count = characters.count
		while index < count {
			let c = characters[index]
			if c == "\n" { line += 1; index += 1; continue }
			if Self.isLayoutSpace(c) { index += 1; continue }
			if c == "{" {
				tokens.append(SourceToken(text: "{", start: index, line: line, depth: depth, isString: false))
				depth += 1
				index += 1
				continue
			}
			if c == "}" {
				depth -= 1
				tokens.append(SourceToken(text: "}", start: index, line: line, depth: depth, isString: false))
				index += 1
				continue
			}
			if c == "\"", structure[index] == "\"" {
				var end = index + 1
				while end < count, structure[end] != "\"" { end += 1 }
				let close = min(end + 1, count)
				tokens.append(SourceToken(text: String(characters[index..<close]), start: index, line: line, depth: depth, isString: true))
				for k in index..<close where characters[k] == "\n" { line += 1 }
				index = close
				continue
			}
			if c.isLetter || c == "_" {
				var end = index + 1
				while end < count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" { end += 1 }
				tokens.append(SourceToken(text: String(characters[index..<end]), start: index, line: line, depth: depth, isString: false))
				index = end
				continue
			}
			tokens.append(SourceToken(text: String(c), start: index, line: line, depth: depth, isString: false))
			index += 1
		}
		return tokens
	}

	/// every `Island`/`InteractiveIsland`/`ClientFeature` conformance the source scan
	/// finds in one file: a `struct`/`enum`/`class`/`extension`/`actor` declaration at
	/// top level whose conformance list names one of the three protocols. the scan is
	/// lexical — masked comments/strings, brace depth — and reads the first
	/// top-level `static let name = "…"` in the declaration's body as its name.
	static func conformers(in text: String, path: String) -> [IslandConformer] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var found: [IslandConformer] = []
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      )
			else {
				index += 1
				continue
			}
			if let conformer = parsed.conformer { found.append(conformer) }
			index = parsed.bodyCloseIndex + 1
		}
		return found
	}

	/// a declaration keyword is a head only when everything before it on its line
	/// is a modifier (or the line opens with an attribute `@…`).
	static func isDeclarationHead(_ tokens: [SourceToken], at index: Int, modifiers: Set<String>) -> Bool {
		let line = tokens[index].line
		var head = index
		while head > 0, tokens[head - 1].line == line { head -= 1 }
		if tokens[head].text == "@" { return true }
		for k in head..<index where !modifiers.contains(tokens[k].text) { return false }
		return true
	}

	struct ParsedDeclaration {
		let conformer: IslandConformer?
		/// the declared type's identifier and its body's token bounds — the
		/// per-island name-source scan reads the body's `static let` declarations.
		let typeName: String
		let bodyOpenIndex: Int
		let bodyCloseIndex: Int
		/// every protocol the declaration's conformance list names — the bundle
		/// declared-list scan reads `IslandBundle` and the conformer scan the
		/// island/feature protocols.
		let conformances: [String]
	}

	/// parse one declaration header (`keyword Type <generics> : conformances where … {`)
	/// out of the masked text, pair its body braces, and read the first top-level
	/// `static let name` literal inside. returns nil when the header does not open a
	/// body or cannot be read as a declaration.
	static func parseDeclaration(
		tokens: [SourceToken],
		keywordIndex: Int,
		characters: [Character],
		structure: [Character],
		path: String
	) -> ParsedDeclaration? {
		let count = structure.count
		var cursor = tokens[keywordIndex].start + tokens[keywordIndex].text.count
		func skipSpace() {
			while cursor < count, Self.isLayoutSpace(structure[cursor]) { cursor += 1 }
		}
		func identifier() -> String? {
			skipSpace()
			guard cursor < count, structure[cursor].isLetter || structure[cursor] == "_" else { return nil }
			let start = cursor
			while cursor < count, structure[cursor].isLetter || structure[cursor].isNumber || structure[cursor] == "_" { cursor += 1 }
			return String(structure[start..<cursor])
		}
		func matches(_ keyword: String) -> Bool {
			let chars = Array(keyword)
			guard cursor + chars.count <= count else { return false }
			for offset in 0..<chars.count where structure[cursor + offset] != chars[offset] { return false }
			let after = cursor + chars.count
			if after < count, structure[after].isLetter || structure[after].isNumber || structure[after] == "_" { return false }
			return true
		}
		guard let typeName = identifier() else { return nil }
		skipSpace()
		if cursor < count, structure[cursor] == "<" {
			var depth = 0
			while cursor < count {
				if structure[cursor] == "<" { depth += 1 }
				else if structure[cursor] == ">" {
					depth -= 1
					cursor += 1
					if depth == 0 { break }
					continue
				}
				cursor += 1
			}
		}
		skipSpace()
		var conformances: [String] = []
		if cursor < count, structure[cursor] == ":" {
			cursor += 1
			let start = cursor
			var depth = 0
			while cursor < count {
				let c = structure[cursor]
				if c == "<" || c == "(" { depth += 1 }
				else if c == ">" || c == ")" { depth -= 1 }
				else if depth == 0, c == "{" || c == "\n" { break }
				else if depth == 0, c == "w", matches("where") { break }
				cursor += 1
			}
			conformances = protocolNames(in: String(structure[start..<cursor]))
			skipSpace()
		}
		// the body opens at the first `{` after the header.
		while cursor < count, structure[cursor] != "{" {
			if structure[cursor] == ";" { return nil }
			cursor += 1
		}
		guard cursor < count, structure[cursor] == "{" else { return nil }
		let bodyOpen = cursor
		var braceDepth = 0
		var close = bodyOpen
		while close < count {
			if structure[close] == "{" { braceDepth += 1 }
			else if structure[close] == "}" {
				braceDepth -= 1
				if braceDepth == 0 { break }
			}
			close += 1
		}
		guard close < count else { return nil }
		// token indices for the body: the open token is the first token at/after the
		// keyword whose start is the opening brace; the close token is the first `}`
		// at the opener's depth after it.
		var openToken = keywordIndex
		while openToken < tokens.count, tokens[openToken].start < bodyOpen { openToken += 1 }
		guard openToken < tokens.count, tokens[openToken].start == bodyOpen, tokens[openToken].text == "{" else { return nil }
		var closeToken = openToken + 1
		while closeToken < tokens.count {
			if tokens[closeToken].text == "}", tokens[closeToken].depth == tokens[openToken].depth { break }
			closeToken += 1
		}
		guard closeToken < tokens.count else { return nil }
		// the first top-level `static let name = "…"` in the body, or the
		// expression of a computed `static var name: String { … }`.
		var name: String? = nil
		var computedName: [String]? = nil
		var j = openToken + 1
		while j < closeToken {
			let t = tokens[j]
			guard t.depth == tokens[openToken].depth + 1, !t.isString, t.text == "static",
			      j + 2 < closeToken,
			      !tokens[j + 1].isString, tokens[j + 1].text == "let" || tokens[j + 1].text == "var",
			      !tokens[j + 2].isString, tokens[j + 2].text == "name"
			else {
				j += 1
				continue
			}
			if tokens[j + 1].text == "let" {
				var k = j + 3
				if k < closeToken, tokens[k].text == ":" {
					k += 1
					if k < closeToken, tokens[k].text == "String" { k += 1 }
				}
				if k < closeToken, tokens[k].text == "=" {
					k += 1
					if k < closeToken, tokens[k].isString {
						let literal = tokens[k].text
						let next = k + 1 < closeToken ? tokens[k + 1] : nil
						let endsStatement = next == nil || next!.line > tokens[k].line
							|| next!.text == "}" || next!.text == ";"
						if endsStatement, literal.count >= 2, literal.hasPrefix("\""), literal.hasSuffix("\"") {
							let interior = String(literal.dropFirst().dropLast())
							if !interior.contains("\\") { name = interior }
						}
					}
				}
			} else {
				// `static var name: String { X.handle.name }` — capture the
				// expression tokens so the per-island name check can resolve the
				// `IslandHandle` indirection; any other computed expression is
				// refused (nil).
				var k = j + 3
				if k < closeToken, tokens[k].text == ":" {
					k += 1
					if k < closeToken, tokens[k].text == "String" { k += 1 }
				}
				if k < closeToken, tokens[k].text == "{" {
					let propertyDepth = tokens[k].depth
					var m = k + 1
					var parts: [String] = []
					while m < closeToken {
						if tokens[m].text == "}", tokens[m].depth == propertyDepth { break }
						if tokens[m].depth == propertyDepth + 1 { parts.append(tokens[m].text) }
						m += 1
					}
					if !parts.isEmpty { computedName = parts }
				}
			}
			break
		}
		let protocols: Set<String> = ["Island", "InteractiveIsland", "ClientFeature"]
		let conformer = conformances.contains(where: { protocols.contains($0) })
			? IslandConformer(
				typeName: typeName,
				path: path,
				line: tokens[keywordIndex].line,
				name: name,
				computedName: computedName,
				protocols: Set(conformances)
			)
			: nil
		return ParsedDeclaration(
			conformer: conformer,
			typeName: typeName,
			bodyOpenIndex: openToken,
			bodyCloseIndex: closeToken,
			conformances: conformances
		)
	}

	/// the protocol names in one conformance clause (`A, B<T>, @unchecked Sendable`).
	private static func protocolNames(in clause: String) -> [String] {
		var names: [String] = []
		var current = ""
		var depth = 0
		for character in clause {
			if character == "<" || character == "(" { depth += 1 }
			else if character == ">" || character == ")" { depth -= 1 }
			if character == ",", depth == 0 {
				if let name = protocolName(in: current) { names.append(name) }
				current = ""
				continue
			}
			current.append(character)
		}
		if let name = protocolName(in: current) { names.append(name) }
		return names
	}

	/// the protocol one conformance entry names: leading attributes are dropped
	/// (`@unchecked Sendable` → `Sendable`) and the identifier is read.
	private static func protocolName(in entry: String) -> String? {
		let characters = Array(entry)
		var i = 0
		func skipSpace() {
			while i < characters.count, Self.isLayoutSpace(characters[i]) { i += 1 }
		}
		while true {
			skipSpace()
			guard i < characters.count, characters[i] == "@" else { break }
			i += 1
			while i < characters.count, characters[i].isLetter || characters[i].isNumber || characters[i] == "_" { i += 1 }
			if i < characters.count, characters[i] == "(" {
				var depth = 0
				while i < characters.count {
					if characters[i] == "(" { depth += 1 }
					else if characters[i] == ")" {
						depth -= 1
						i += 1
						if depth == 0 { break }
						continue
					}
					i += 1
				}
			}
		}
		skipSpace()
		let start = i
		while i < characters.count, characters[i].isLetter || characters[i].isNumber || characters[i] == "_" { i += 1 }
		guard i > start else { return nil }
		return String(characters[start..<i])
	}

	static func conformers(in target: SwiftSourceModuleTarget) -> [IslandConformer] {
		var found: [IslandConformer] = []
		for file in target.sourceFiles where file.url.path.hasSuffix(".swift") {
			guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
			found.append(contentsOf: conformers(in: text, path: file.url.path))
		}
		return found
	}

	/// one `IslandBundle` conformer's declared member list, read from its
	/// `static var islands: IslandList { … }` body. `types` is nil when the
	/// body is not a simple list of `[Module.]Type.self` expressions (an `if`,
	/// a helper call, a computed member) — the name audit then falls back to
	/// the closure scan and says so.
	struct DeclaredBundleIslands {
		let bundleType: String
		let path: String
		let line: Int
		let types: [String]?
	}

	/// every `IslandBundle` conformer's declared islands list found in one file.
	///
	/// reuses the conformer scan's declaration walker (masked comments/strings,
	/// brace depth), so a nested, commented or string-embedded declaration is
	/// never read. the list is the `Type.self` expressions directly in the
	/// `static var islands` body; anything else in the body (an `if`, a call, a
	/// member reference) reads as nil — the not-a-simple-list fallback.
	static func declaredBundleIslands(in text: String, path: String) -> [DeclaredBundleIslands] {
		let characters = Array(text)
		let structure = maskedStructure(characters)
		let tokens = sourceTokens(characters, structure: structure)
		let keywords: Set<String> = ["struct", "enum", "class", "extension", "actor"]
		let modifiers: Set<String> = [
			"public", "internal", "fileprivate", "private", "package", "open",
			"final", "indirect", "nonisolated", "distributed",
		]
		var found: [DeclaredBundleIslands] = []
		var index = 0
		while index < tokens.count {
			let token = tokens[index]
			guard token.depth == 0, !token.isString, keywords.contains(token.text),
			      isDeclarationHead(tokens, at: index, modifiers: modifiers),
			      let parsed = parseDeclaration(
					tokens: tokens,
					keywordIndex: index,
					characters: characters,
					structure: structure,
					path: path
			      ),
			      parsed.conformances.contains("IslandBundle")
			else {
				index += 1
				continue
			}
			found.append(DeclaredBundleIslands(
				bundleType: parsed.typeName,
				path: path,
				line: tokens[index].line,
				types: islandsTypeList(
					tokens: tokens,
					bodyOpenIndex: parsed.bodyOpenIndex,
					bodyCloseIndex: parsed.bodyCloseIndex
				)
			))
			index = parsed.bodyCloseIndex + 1
		}
		return found
	}

	/// whether a token is an identifier spelling (`Foo`, `_Foo2`).
	static func isIdentifier(_ token: SourceToken) -> Bool {
		guard !token.isString, let first = token.text.first, first.isLetter || first == "_" else { return false }
		return token.text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
	}

	/// the `Type.self` names a `static var islands: IslandList { … }` body lists,
	/// or nil when the body is not a flat list of type expressions (an `if`, a
	/// helper call, a computed member, no `islands` property at all).
	static func islandsTypeList(tokens: [SourceToken], bodyOpenIndex: Int, bodyCloseIndex: Int) -> [String]? {
		let bodyDepth = tokens[bodyOpenIndex].depth + 1
		var j = bodyOpenIndex + 1
		while j < bodyCloseIndex {
			let t = tokens[j]
			guard t.depth == bodyDepth, !t.isString, t.text == "static",
			      j + 2 < bodyCloseIndex,
			      !tokens[j + 1].isString, tokens[j + 1].text == "var",
			      !tokens[j + 2].isString, tokens[j + 2].text == "islands"
			else {
				j += 1
				continue
			}
			// the property body opens at the next `{` on the declaration.
			var k = j + 3
			while k < bodyCloseIndex, tokens[k].text != "{", tokens[k].depth == bodyDepth { k += 1 }
			guard k < bodyCloseIndex, tokens[k].text == "{" else { return nil }
			let propertyDepth = tokens[k].depth + 1
			var types: [String] = []
			var cursor = k + 1
			while cursor < bodyCloseIndex {
				let cursorToken = tokens[cursor]
				if cursorToken.text == "}", cursorToken.depth == propertyDepth - 1 { break }
				guard cursorToken.depth == propertyDepth, isIdentifier(cursorToken) else { return nil }
				var typeName = cursorToken.text
				var probe = cursor + 1
				var closed = false
				while probe + 1 < bodyCloseIndex, tokens[probe].depth == propertyDepth, tokens[probe].text == "." {
					let next = tokens[probe + 1]
					guard next.depth == propertyDepth, !next.isString else { return nil }
					if next.text == "self" {
						closed = true
						probe += 2
						break
					}
					guard isIdentifier(next) else { return nil }
					typeName = next.text
					probe += 2
				}
				guard closed else { return nil }
				types.append(typeName)
				cursor = probe
			}
			return types
		}
		return nil
	}

	/// the name audit: a bundle's manifest `members` are the member types the
	/// bundle declares — the `Type.self` expressions in its `IslandBundle`
	/// conformer's `static var islands: IslandList { … }` body — not every
	/// conformer in the module closure. each declared type resolves to its
	/// `Island`/`InteractiveIsland`/`ClientFeature` conformer in the bundle's
	/// dependency closure (the scan also reads dependency-target modules, so a
	/// framework-declared island such as `WebUIChartSpec`'s `ChartIsland`
	/// resolves) and must carry a readable `static let name = "…"` literal or
	/// the `IslandHandle` indirection; duplicate names fail naming both
	/// declarations. a closure conformer the islands list omits is NOT a member
	/// (no over-report): the runtime `webui_bundle_info` is emitted from the
	/// same builder list, so the manifest `members` equal it by construction.
	///
	/// a bundle whose `islands` body is not a flat list of type expressions (an
	/// `if`, a helper call, no `islands` property) falls back to the closure
	/// scan — every conformer in the closure is a member — and the audit says so.
	func auditIslandNames(product: String, package: Package) throws -> [String] {
		guard let target = Self.rootTarget(named: product, in: package) else { return [] }
		// the declared member list, from the product target's own sources.
		var declaredTypes: [String] = []
		var declaredSites: [String] = []
		var complexList = false
		var bundleConformers = 0
		if let bundleTarget = Self.sourceTarget(named: target.name, in: package) {
			for file in bundleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				for declaration in Self.declaredBundleIslands(in: text, path: file.url.path) {
					bundleConformers += 1
					declaredSites.append("\(declaration.bundleType) (\(declaration.path):\(declaration.line))")
					if let types = declaration.types {
						declaredTypes.append(contentsOf: types)
					} else {
						complexList = true
					}
				}
			}
		}
		// the conformers of the bundle's dependency closure, and the name scopes
		// the `IslandHandle` indirection resolves through.
		var found: [IslandConformer] = []
		var scopes: [String: IslandNameScope] = [:]
		for module in Self.moduleClosure(of: target).sorted() {
			guard let moduleTarget = Self.sourceTarget(named: module, in: package) else { continue }
			for file in moduleTarget.sourceFiles where file.url.path.hasSuffix(".swift") {
				guard let text = try? String(contentsOfFile: file.url.path, encoding: .utf8) else { continue }
				found.append(contentsOf: Self.conformers(in: text, path: file.url.path))
				Self.mergeNameScopes(Self.nameScopes(in: text, path: file.url.path), into: &scopes)
			}
		}

		var byName: [String: [String]] = [:]
		// how many members are region-bearing (Island/InteractiveIsland): a bundle with
		// none is never fetched by the engine (ISLANDS.md §12.6) — warn, naming the
		// bundle (WA-G3 N4).
		var regionMembers = 0
		let useDeclared = bundleConformers > 0 && !complexList
		if useDeclared {
			var byType: [String: [IslandConformer]] = [:]
			for conformer in found { byType[conformer.typeName, default: []].append(conformer) }
			for typeName in declaredTypes {
				guard let matches = byType[typeName], !matches.isEmpty else {
					print("  name audit: declared member \(typeName) is not an Island/InteractiveIsland/ClientFeature conformer in \(product)'s closure")
					throw WebUIIslandError.artifactViolation(
						"\(product): the bundle's declared islands list names \(typeName), which is not an Island, InteractiveIsland or ClientFeature conformer in its dependency closure — list a conformer type or drop it from `static var islands`"
					)
				}
				guard matches.count == 1 else {
					let sites = matches.map { "\($0.path):\($0.line)" }.joined(separator: ", ")
					print("  name audit: declared member \(typeName) matches \(matches.count) conformers in the closure: \(sites)")
					throw WebUIIslandError.artifactViolation(
						"\(product): the bundle's declared member \(typeName) matches more than one conformer in its dependency closure (\(sites)) — a declared member must name one type"
					)
				}
				let conformer = matches[0]
				if conformer.isIslandDeclaration { regionMembers += 1 }
				let name: String
				if let literal = conformer.name, !literal.isEmpty {
					name = literal
				} else if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
					name = computed.value
				} else {
					print("  name audit: \(conformer.path):\(conformer.line) \(conformer.typeName) has no readable static let name literal")
					throw WebUIIslandError.artifactViolation(
						"\(product): declared member \(conformer.typeName) (\(conformer.path):\(conformer.line)) does not declare a readable `static let name = \"…\"` literal — the bundle's manifest members are derived from the declared islands list"
					)
				}
				byName[name, default: []].append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
			}
		} else {
			print("WebUIIsland: name audit: \(product) has no simple declared islands list (\(bundleConformers == 0 ? "no IslandBundle conformer in the product target" : "the islands body is not a flat type list")) — falling back to the closure scan")
			for conformer in found {
				if conformer.isIslandDeclaration { regionMembers += 1 }
				let name: String
				if let literal = conformer.name, !literal.isEmpty {
					name = literal
				} else if let computed = Self.resolveComputedIslandName(conformer, scopes: scopes) {
					name = computed.value
				} else {
					print("  name audit: \(conformer.path):\(conformer.line) \(conformer.typeName) has no readable static let name literal")
					throw WebUIIslandError.artifactViolation(
						"\(product): island \(conformer.typeName) (\(conformer.path):\(conformer.line)) does not declare a readable `static let name = \"…\"` literal — the bundle's manifest members are derived from the closure's name literals"
					)
				}
				byName[name, default: []].append("\(conformer.typeName) (\(conformer.path):\(conformer.line))")
			}
		}
		let duplicates = byName.filter { $0.value.count > 1 }
		guard duplicates.isEmpty else {
			for (name, entries) in duplicates.sorted(by: { $0.key < $1.key }) {
				print("  name audit: duplicate island name '\(name)': \(entries.joined(separator: ", "))")
			}
			throw WebUIIslandError.artifactViolation(
				"\(product): duplicate Island.name among the bundle's declared members: \(duplicates.keys.sorted()) — one name owns one route"
			)
		}
		let members = byName.keys.sorted()
		if !members.isEmpty, regionMembers == 0 {
			print("WebUIIsland: WARNING \(product): all \(members.count) member(s) are ClientFeature — a feature-only bundle has no [data-webui-island] region to mount it, so the engine never fetches it (ISLANDS.md §12.6); give the bundle at least one Island/InteractiveIsland member")
		}
		if useDeclared {
			print("WebUIIsland: name audit: \(members.count) member(s) [\(members.joined(separator: ", "))] (declared islands list: \(declaredSites.joined(separator: ", ")))")
		} else {
			print("WebUIIsland: name audit: \(members.count) member(s) [\(members.joined(separator: ", "))]")
		}
		return members
	}
}
