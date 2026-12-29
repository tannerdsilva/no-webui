#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - scope entries

/// one named scope in a scope file: the name and the tokens it declares.
package struct ScopeEntry: Sendable, Equatable {
	/// the scope name exactly as the file spells it.
	package let name: String
	/// the tokens the scope declares, in file order.
	package let tokens: [String]

	package init(name: String, tokens: [String]) {
		self.name = name
		self.tokens = tokens
	}
}

// MARK: - ScopeFile

/// the shared `name: token token …` scope-file reader and writer.
///
/// one declaration per line with an indented continuation appending tokens to
/// the entry above it. `#` starts a comment; blank lines are ignored. the same
/// grammar backs both `designer/assets/page-scopes.txt` (classes) and
/// `designer/assets/client-features.txt` (attributes).
package enum ScopeFile {

	package enum Failure: Error, CustomStringConvertible {
		case malformedLine(label: String, line: Int, text: String)
		case emptyScope(label: String, name: String)
		case continuationWithoutScope(label: String, line: Int)

		package var description: String {
			switch self {
			case .malformedLine(let label, let line, let text):
				let noun = ScopeFile.noun(for: label)
				return "\(label): line \(line) is not `name: \(noun) \(noun) …` — \(text)"
			case .emptyScope(let label, let name):
				return "\(label): scope '\(name)' declares no \(ScopeFile.noun(for: label))s"
			case .continuationWithoutScope(let label, let line):
				return "\(label): line \(line) continues a scope that was never opened"
			}
		}
	}

	/// the noun a failure description uses: page scopes declare classes,
	/// client features declare tokens.
	private static func noun(for label: String) -> String {
		label == "page-scopes" ? "class" : "token"
	}

	/// parse the file's text.
	package static func parse(_ text: String, label: String = "scope") throws -> [ScopeEntry] {
		var order: [String] = []
		var tokens: [String: [String]] = [:]
		for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
			let line = trimmed(rawLine)
			if line.isEmpty || line.hasPrefix("#") { continue }
			// a line that was indented in the source is a continuation.
			let indented = rawLine.first == " " || rawLine.first == "\t"
			if !indented, let colon = line.firstIndex(of: ":") {
				let name = String(trimmed(line[line.startIndex..<colon]))
				guard !name.isEmpty else {
					throw Failure.malformedLine(label: label, line: index + 1, text: "empty scope name")
				}
				guard tokens[name] == nil else {
					throw Failure.malformedLine(label: label, line: index + 1, text: "duplicate scope '\(name)'")
				}
				order.append(name)
				tokens[name] = line[line.index(after: colon)...]
					.split(whereSeparator: { $0 == " " || $0 == "\t" })
					.map(String.init)
			} else if !indented {
				throw Failure.malformedLine(label: label, line: index + 1, text: String(line))
			} else {
				guard let current = order.last else {
					throw Failure.continuationWithoutScope(label: label, line: index + 1)
				}
				tokens[current, default: []].append(contentsOf: line
					.split(whereSeparator: { $0 == " " || $0 == "\t" })
					.map(String.init))
			}
		}
		var entries: [ScopeEntry] = []
		for name in order {
			let list = tokens[name] ?? []
			guard !list.isEmpty else { throw Failure.emptyScope(label: label, name: name) }
			entries.append(ScopeEntry(name: name, tokens: list))
		}
		return entries
	}

	/// load a scope file from disk.
	package static func load(from path: String, label: String = "scope") throws -> [ScopeEntry] {
		try parse(readText(at: path, label: label), label: label)
	}

	/// render a scope file in its canonical form: the header verbatim, then one
	/// declaration per entry with tokens wrapped at ~96 columns and an indent
	/// that marks a continuation line. the output parses back to `entries`.
	package static func render(_ entries: [ScopeEntry], header: String) -> String {
		var lines: [String] = header.isEmpty ? [] : [header]
		for entry in entries {
			var line = "\(entry.name):"
			for token in entry.tokens {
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

	/// a line's surrounding spaces, tabs and carriage returns removed.
	private static func trimmed(_ text: Substring) -> Substring {
		var start = text.startIndex
		var end = text.endIndex
		while start < end, isWhitespace(text[start]) { start = text.index(after: start) }
		while end > start {
			let before = text.index(before: end)
			guard isWhitespace(text[before]) else { break }
			end = before
		}
		return text[start..<end]
	}

	private static func isWhitespace(_ character: Character) -> Bool {
		character == " " || character == "\t" || character == "\r"
	}

	/// read a file's bytes as UTF-8 without Foundation.
	private static func readText(at path: String, label: String) throws -> String {
		guard let handle = path.withCString({ fopen($0, "rb") }) else {
			throw LoadFailure(label: label, path: path)
		}
		defer { fclose(handle) }
		var bytes: [UInt8] = []
		var buffer = [UInt8](repeating: 0, count: 16 * 1024)
		while true {
			let count = fread(&buffer, 1, buffer.count, handle)
			if count > 0 { bytes.append(contentsOf: buffer[0..<count]) }
			if count < buffer.count { break }
		}
		return String(decoding: bytes, as: UTF8.self)
	}

	private struct LoadFailure: Error, CustomStringConvertible {
		let label: String
		let path: String

		var description: String { "\(label): cannot read \(path)" }
	}
}
