import Foundation
import WebUIWire

// MARK: - page scopes

/// one page's class declaration: the design-system classes the page says it uses.
///
/// this is the build's half of the reachability contract. a page scope names a
/// page family (`showcase`, `blocks-dashboard`, …) and the class tokens that
/// page renders, so the asset tool can prune the sheet to exactly the rules the
/// page can reach. the page's half is
/// ``WebUIDesignSystem/DesignSystemAssets/stylesheetURL(declaring:)``, which
/// derives the same set from the page's own markup at render time.
public struct CSSPageScope: Sendable, Equatable {
    /// the scope's name — the shard key the manifest, the budget plugin and
    /// `DesignSystemAssets.stylesheetURL(for:)` all agree on.
    public let name: String
    /// the class tokens, sorted and deduplicated.
    public let classes: [String]

    public init(name: String, classes: [String]) {
        self.name = name
        self.classes = Array(Set(classes)).sorted()
    }
}

// MARK: - CSSShard

/// one pruned sheet as it ships: the page scope that selected it, the bytes, and
/// the build-time compressed variants.
///
/// `gzip`/`brotli` are `nil` when the build host lacked the compressor — the
/// server then serves the raw bytes rather than nothing.
public struct CSSShard: Sendable {
    public let name: String
    public let classes: [String]
    public let css: String
    public let gzip: Data?
    public let brotli: Data?

    public init(name: String, classes: [String], css: String, gzip: Data?, brotli: Data?) {
        self.name = name
        self.classes = classes
        self.css = css
        self.gzip = gzip
        self.brotli = brotli
    }
}

// MARK: - CSSScopeFile

/// the `designer/assets/page-scopes.txt` reader.
///
/// one scope per line: `name: token token token`, with continuation lines
/// indented (`  token token`). `#` starts a comment; blank lines are ignored.
/// the wrap keeps a 300-class scope reviewable: a one-class edit is a one-token
/// diff rather than a rewritten 4 KB line.
public enum CSSScopeFile {

    public enum Failure: Error, CustomStringConvertible {
        case malformedLine(Int, String)
        case emptyScope(String)
        case continuationWithoutScope(Int)

        public var description: String {
            switch self {
            case .malformedLine(let line, let text):
                return "page-scopes: line \(line) is not `name: class class …` — \(text)"
            case .emptyScope(let name):
                return "page-scopes: scope '\(name)' declares no classes"
            case .continuationWithoutScope(let line):
                return "page-scopes: line \(line) continues a scope that was never opened"
            }
        }
    }

    /// parse the file's text.
    public static func parse(_ text: String) throws -> [CSSPageScope] {
        var order: [String] = []
        var tokens: [String: [String]] = [:]
        for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            // a line that was indented in the source is a continuation.
            let indented = rawLine.first == " " || rawLine.first == "\t"
            let isDeclaration = line.contains(":") && !indented
            if isDeclaration, let colon = line.firstIndex(of: ":") {
                let name = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
                guard tokens[name] == nil else {
                    throw Failure.malformedLine(index + 1, "duplicate scope '\(name)'")
                }
                order.append(name)
                tokens[name] = line[line.index(after: colon)...]
                    .split(whereSeparator: { $0 == " " || $0 == "\t" })
                    .map(String.init)
            } else {
                guard let current = order.last else {
                    throw Failure.continuationWithoutScope(index + 1)
                }
                tokens[current, default: []].append(contentsOf: line
                    .split(whereSeparator: { $0 == " " || $0 == "\t" })
                    .map(String.init))
            }
        }
        var scopes: [CSSPageScope] = []
        for name in order {
            let list = tokens[name] ?? []
            guard !list.isEmpty else { throw Failure.emptyScope(name) }
            scopes.append(CSSPageScope(name: name, classes: list))
        }
        return scopes
    }

    /// load a scope file from disk.
    public static func load(from path: String) throws -> [CSSPageScope] {
        try parse(String(contentsOfFile: path, encoding: .utf8))
    }

    /// render a scope file — the canonical form the census test writes, so the
    /// committed file and a regenerated one are byte-identical. tokens are
    /// wrapped at ~96 columns with an indent that marks a continuation line.
    public static func render(_ scopes: [CSSPageScope]) -> String {
        let header = """
        # page scopes — which design-system classes each shipped page renders.
        #
        # the asset tool prunes the sheet to these sets (one shard per scope), so
        # a page never downloads a rule it cannot reach. the list is generated,
        # not hand-maintained: `WEBUI_SCOPES_EMIT=1 swift test --filter
        # PageScopeCensusTests` rewrites it from the pages themselves, and the
        # same test fails when a rendered page names a class this file omits.
        #
        # format: `name: class class …` (`#` starts a comment); a wrapped line is
        # indented and continues the scope above it.
        """
        var lines = [header]
        for scope in scopes {
            var line = "\(scope.name):"
            for token in scope.classes {
                if line.count + token.count + 1 > 96 {
                    lines.append(line)
                    line = "  " + token
                } else {
                    line += " " + token
                }
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - PageScope codegen

/// the compile-time `PageScope` catalog, emitted from
/// `designer/assets/page-scopes.txt` into `WebUIDesignSystem` by
/// `WebUIBuildPlugin`.
///
/// the scope file is the build's half of the reachability contract — the same
/// names the shard pass prunes the sheet against. this generator turns those
/// names into typed members, so a page writes `PageScope.blocksIndex` instead
/// of the string `"blocks-index"`: a drifted scope name is then a compile
/// error rather than a silent fallback to the full sheet.
public enum PageScopeCodegen {

    /// one scope name and the swift member it becomes.
    public struct Member: Sendable, Equatable {
        /// the scope name exactly as the scope file spells it.
        public let name: String
        /// the swift member name: a legal identifier, never backticked.
        public let identifier: String

        public init(name: String, identifier: String) {
            self.name = name
            self.identifier = identifier
        }
    }

    /// maps a kebab-case scope name to its swift member name.
    ///
    /// the rule: split on `-` and `_` (and on any character outside
    /// `[A-Za-z0-9]`), keep the first part as written, capitalize the first
    /// character of every later part, and join — `blocks-index` becomes
    /// `blocksIndex`, `blocks-sidebar-default` becomes `blocksSidebarDefault`.
    /// a name that starts with a digit takes a `page` prefix (`2fa` becomes
    /// `page2fa`), a swift keyword takes a `Value` suffix (`class` becomes
    /// `classValue`), and a name with no identifier characters becomes
    /// `scope`. the emitted names are never backticked, so every member is
    /// spellable at a use site.
    public static func identifier(for name: String) -> String {
        var parts: [String] = []
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            parts.append(current)
            current = ""
        }
        for character in name {
            if character.isASCII, character.isLetter || character.isNumber {
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        guard let first = parts.first else { return "scope" }
        var identifier = first
        for part in parts.dropFirst() {
            identifier += part.prefix(1).uppercased() + part.dropFirst()
        }
        if let head = identifier.first, head.isNumber {
            identifier = "page" + identifier
        }
        if swiftKeywords.contains(identifier) {
            identifier += "Value"
        }
        return identifier
    }

    /// (scope, swift member) pairs in file order. a residual collision — two
    /// scope spellings that flatten to one identifier — resolves with a stable
    /// numeric suffix in file order, so the emitted names are unique and
    /// byte-stable.
    public static func members(for scopes: [CSSPageScope]) -> [Member] {
        var used = Set<String>()
        var members: [Member] = []
        for scope in scopes {
            var identifier = identifier(for: scope.name)
            if !used.insert(identifier).inserted {
                var ordinal = 2
                while !used.insert(identifier + String(ordinal)).inserted {
                    ordinal += 1
                }
                identifier += String(ordinal)
            }
            members.append(Member(name: scope.name, identifier: identifier))
        }
        return members
    }

    /// emit `PageScope+Generated.swift`: one `@inlinable static var` per scope
    /// in `scopes`, plus the count a census test can pin against the parsed
    /// file.
    public static func source(for scopes: [CSSPageScope]) -> String {
        let members = members(for: scopes)
        var lines: [String] = []
        func emit(_ line: String = "") { lines.append(line) }

        emit("// generated by WebUIBuildPlugin from designer/assets/page-scopes.txt — do not edit.")
        emit("//")
        emit("// one `@inlinable static var` per page scope the build declares, in file order, so")
        emit("// this file is byte-stable across builds.")
        emit("")
        emit("/// a typed reference to one page scope declared by `designer/assets/page-scopes.txt`.")
        emit("///")
        emit("/// the value is the scope name exactly as the file spells it:")
        emit("/// `PageScope.blocksIndex.name == \"blocks-index\"`. a kebab-case scope name maps")
        emit("/// to a camel-case member (`blocks-index` -> `blocksIndex`); a digit-leading name")
        emit("/// takes a `page` prefix and a swift keyword takes a `Value` suffix, so every")
        emit("/// member is spellable at a use site without backticks.")
        emit("public struct PageScope: Sendable, Hashable {")
        emit("\t/// the scope name exactly as the scope file spells it.")
        emit("\tpublic let name: String")
        emit("")
        emit("\t/// the scope name as a constant: a generated member carries its spelling, so a")
        emit("\t/// byte writer can copy it without materializing a `String`. a name spelled at")
        emit("\t/// runtime resolves through the same table; an unknown name answers the empty")
        emit("\t/// literal — read ``name`` for its text.")
        emit("\t@inlinable public var staticName: StaticString {")
        emit("\t\tswitch name {")
        for member in members {
            emit("\t\tcase \"\(swiftStringLiteral(member.name))\": return \"\(swiftStringLiteral(member.name))\"")
        }
        emit("\t\tdefault: return \"\"")
        emit("\t\t}")
        emit("\t}")
        emit("")
        emit("\t/// wraps a scope name.")
        emit("\tpublic init(_ name: String) {")
        emit("\t\tself.name = name")
        emit("\t}")
        for member in members {
            emit("")
            emit("\t/// the `\(member.name)` scope.")
            emit("\t@inlinable public static var \(member.identifier): PageScope { PageScope(\"\(swiftStringLiteral(member.name))\") }")
        }
        emit("")
        emit("\t/// the number of page scopes the build declares.")
        emit("\tpackage static let allCount = \(members.count)")
        emit("}")
        return lines.joined(separator: "\n") + "\n"
    }

    /// the swift keywords a generated member must not be. a keyword gets a
    /// `Value` suffix rather than a backtick, so every emitted name is
    /// spellable at a use site and in a selector.
    private static let swiftKeywords: Set<String> = [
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

    /// a scope name inside a swift string literal. scope names are
    /// kebab-case by construction, but a literal that cannot be escaped is a
    /// compile error the generator must never be able to cause.
    private static func swiftStringLiteral(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
