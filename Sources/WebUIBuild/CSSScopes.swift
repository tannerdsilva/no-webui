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
