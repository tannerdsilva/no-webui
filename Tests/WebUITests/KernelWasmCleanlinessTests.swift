import Foundation
import Testing

// MARK: - kernel wasm cleanliness
//
// the nine kernel targets ride the embedded wasm build, so they must stay
// foundation-free, dispatch-free, and free of the objc runtime bridge. a stray
// `import Foundation` in one of them does not surface until a wasm cross-build,
// so this suite is the static alarm: it scans every `.swift` file under the nine
// kernel directories, strips comments and string literals, and fails naming
// `relative/path.swift:line: matched text` for each forbidden token.
//
// forbidden tokens and the regexes that match them. each rule wraps its token in
// a word-ish boundary `(?:^|[^A-Za-z0-9_]) ... (?![A-Za-z0-9_])` — the leading
// alternative consumes one boundary scalar, the trailing lookahead consumes
// nothing, and `tokenText` drops the consumed scalar from the reported text.
// (the native regex engine has no lookbehind, and a trailing `\b` fails to match
// before `.` in `import Foundation.Date`, so neither is used.)
//   - `(?:^|[^A-Za-z0-9_])import[ \t]+(?:Foundation|Dispatch)(?![A-Za-z0-9_])`
//     — an exact import statement (`@_exported import Foundation` is caught too)
//   - `(?:^|[^A-Za-z0-9_])import[ \t]+(?:typealias|struct|class|enum|protocol|let|var|func|actor|macro)[ \t]+(?:Foundation|Dispatch)(?![A-Za-z0-9_])`
//     — a qualified import of the same modules (`import struct Foundation.Date`),
//     which is the same wasm hazard
//   - `(?:^|[^A-Za-z0-9_])(?:NSObject|NSString)(?![A-Za-z0-9_])`
//     — objc runtime bridge types, whole words only
//   - `(?:^|[^A-Za-z0-9_])#selector(?![A-Za-z0-9_])`
//     — objc selector expression
//
// stripping runs first so prose ("this file is Foundation-free on purpose") and
// string fixtures do not false-positive. the stripper is a scalar state machine:
//   - `//` line comments and `///` doc comments, to end of line
//   - `/* ... */` block comments, nested depth counted
//   - `"..."` single-line strings, backslash escapes consumed
//   - `"""..."""` multiline strings
//   - raw `#"..."#` / `##"..."##` and `#"""..."""#` strings, `\#` escapes
// stripped scalars become spaces while newlines are preserved, so line numbers
// in a finding are the original source lines.

private struct KernelWasmScanner {

	struct Rule {
		let name: String
		let regex: Regex<Substring>
	}

	/// the rules, recomputed per call so the scanner carries no shared storage.
	static var rules: [Rule] {
		[
			Rule(
				name: "foundation/dispatch import",
				regex: /(?:^|[^A-Za-z0-9_])import[ \t]+(?:Foundation|Dispatch)(?![A-Za-z0-9_])/
			),
			Rule(
				name: "qualified foundation/dispatch import",
				regex: /(?:^|[^A-Za-z0-9_])import[ \t]+(?:typealias|struct|class|enum|protocol|let|var|func|actor|macro)[ \t]+(?:Foundation|Dispatch)(?![A-Za-z0-9_])/
			),
			Rule(
				name: "objc bridge type",
				regex: /(?:^|[^A-Za-z0-9_])(?:NSObject|NSString)(?![A-Za-z0-9_])/
			),
			Rule(
				name: "objc selector",
				regex: /(?:^|[^A-Za-z0-9_])#selector(?![A-Za-z0-9_])/
			),
		]
	}

	/// the nine kernel target source directories, relative to the package root.
	static var kernelDirectories: [String] {
		[
			"Sources/WebUIWire",
			"Sources/WebUICanvas",
			"Sources/WebUIChartSpec",
			"Sources/WebUIWorkspaces",
			"Sources/WebUISync",
			"Sources/WebUICanvaWorkspace",
			"Sources/WebUISignaturePad",
			"Sources/WebUIClientRuntime",
			"Sources/WebUIIslandFixtures",
		]
	}

	// MARK: stripping

	/// replace every comment and string-literal scalar with a space, keeping
	/// newlines (and carriage returns) in place so line numbers survive.
	static func stripCommentsAndStrings(_ source: String) -> String {
		let scalars = Array(source.unicodeScalars)
		let n = scalars.count
		var out: [Unicode.Scalar] = []
		out.reserveCapacity(n)

		func blank(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
			(scalar == "\n" || scalar == "\r") ? scalar : " "
		}

		// consume a string literal whose opening quote is at `quote`, with
		// `hashes` raw-string delimiters around it; returns the index after the
		// closing delimiter. the opening hashes are blanked by the caller.
		func consumeString(quote: Int, hashes: Int) -> Int {
			let multiline = quote + 2 < n
				&& scalars[quote + 1] == "\""
				&& scalars[quote + 2] == "\""
			let quoteCount = multiline ? 3 : 1
			for _ in 0..<quoteCount { out.append(" ") }
			var i = quote + quoteCount
			while i < n {
				let c = scalars[i]
				if c == "\\" {
					if hashes == 0 {
						// normal escape: backslash plus the next scalar
						out.append(" ")
						i += 1
						if i < n {
							out.append(blank(scalars[i]))
							i += 1
						}
						continue
					}
					// raw escape: backslash, `hashes` `#`, then one scalar
					var j = i + 1
					var seen = 0
					while seen < hashes, j < n, scalars[j] == "#" {
						seen += 1
						j += 1
					}
					if seen == hashes, j < n {
						for p in i...j { out.append(blank(scalars[p])) }
						i = j + 1
						continue
					}
					out.append(" ")
					i += 1
					continue
				}
				if c == "\"" {
					let closeCount = quoteCount + hashes
					if i + closeCount <= n {
						var isClose = true
						for k in 0..<quoteCount where scalars[i + k] != "\"" { isClose = false }
						for k in 0..<hashes where scalars[i + quoteCount + k] != "#" { isClose = false }
						if isClose {
							for _ in i..<(i + closeCount) { out.append(" ") }
							return i + closeCount
						}
					}
				}
				if !multiline, c == "\n" || c == "\r" {
					// a single-line literal cannot legally cross a newline; bail
					// at it so one malformed literal cannot swallow the file
					out.append(c)
					return i + 1
				}
				out.append(blank(c))
				i += 1
			}
			return n
		}

		var i = 0
		while i < n {
			let c = scalars[i]
			if c == "/", i + 1 < n, scalars[i + 1] == "/" {
				out.append(" ")
				out.append(" ")
				i += 2
				while i < n, scalars[i] != "\n", scalars[i] != "\r" {
					out.append(" ")
					i += 1
				}
				continue
			}
			if c == "/", i + 1 < n, scalars[i + 1] == "*" {
				out.append(" ")
				out.append(" ")
				i += 2
				var depth = 1
				while i < n, depth > 0 {
					let d = scalars[i]
					if d == "/", i + 1 < n, scalars[i + 1] == "*" {
						depth += 1
						out.append(" ")
						out.append(" ")
						i += 2
					} else if d == "*", i + 1 < n, scalars[i + 1] == "/" {
						depth -= 1
						out.append(" ")
						out.append(" ")
						i += 2
					} else {
						out.append(blank(d))
						i += 1
					}
				}
				continue
			}
			if c == "#" {
				var hashes = 0
				var j = i
				while j < n, scalars[j] == "#" {
					hashes += 1
					j += 1
				}
				if j < n, scalars[j] == "\"" {
					for _ in 0..<hashes { out.append(" ") }
					i = consumeString(quote: j, hashes: hashes)
					continue
				}
				out.append(c)
				i += 1
				continue
			}
			if c == "\"" {
				i = consumeString(quote: i, hashes: 0)
				continue
			}
			out.append(c)
			i += 1
		}
		var result = String()
		result.unicodeScalars.append(contentsOf: out)
		return result
	}

	// MARK: matching

	/// the matched token with the leading boundary scalar (consumed by the
	/// lookbehind-free boundary alternative) removed.
	static func tokenText(_ raw: Substring) -> String {
		var text = String(raw)
		if let first = text.unicodeScalars.first {
			let isTokenStart = CharacterSet.alphanumerics.contains(first) || first == "_" || first == "#"
			if !isTokenStart { text.removeFirst() }
		}
		return text
	}

	/// every forbidden-token match in `source`, reported as
	/// `path:line: matched text`.
	static func violations(in source: String, path: String) -> [String] {
		let stripped = stripCommentsAndStrings(source)
		var found: [String] = []
		let lines = stripped.split(separator: "\n", omittingEmptySubsequences: false)
		for (index, line) in lines.enumerated() {
			let text = String(line)
			for rule in rules {
				for match in text.matches(of: rule.regex) {
					found.append("\(path):\(index + 1): \(tokenText(match.output))")
				}
			}
		}
		return found
	}

	// MARK: the tree

	/// package root, derived from this file's own path so the scan follows the
	/// checkout: `<root>/Tests/WebUITests/KernelWasmCleanlinessTests.swift`
	static func packageRoot(from file: String = #filePath) -> URL {
		var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
		while dir.path != "/" {
			if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) {
				return dir
			}
			dir = dir.deletingLastPathComponent()
		}
		return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
	}

	/// every `.swift` file recursively under `directory`, path-sorted.
	static func swiftFiles(under directory: URL) -> [URL] {
		guard let enumerator = FileManager.default.enumerator(
			at: directory,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: []
		) else { return [] }
		var files: [URL] = []
		for case let url as URL in enumerator where url.pathExtension == "swift" {
			files.append(url)
		}
		return files.sorted { $0.path < $1.path }
	}

	struct Scan {
		var counts: [String: Int]
		var files: Int
		var violations: [String]
	}

	/// one scan shared by the two real-tree tests.
	static let cachedScan: Scan = scan(root: packageRoot())

	static func scan(root: URL) -> Scan {
		var counts: [String: Int] = [:]
		var total = 0
		var found: [String] = []
		for relative in kernelDirectories {
			let dir = root.appendingPathComponent(relative)
			let files = swiftFiles(under: dir)
			counts[relative] = files.count
			total += files.count
			for file in files {
				let relativePath: String
				if file.path.hasPrefix(dir.path + "/") {
					relativePath = relative + "/" + String(file.path.dropFirst(dir.path.count + 1))
				} else {
					relativePath = relative + "/" + file.lastPathComponent
				}
				guard let text = try? String(contentsOf: file, encoding: .utf8) else {
					found.append("\(relativePath):0: unreadable file")
					continue
				}
				found.append(contentsOf: violations(in: text, path: relativePath))
			}
		}
		return Scan(counts: counts, files: total, violations: found)
	}
}

// MARK: - the real tree

@Suite("kernel wasm cleanliness")
struct KernelWasmCleanlinessTests {

	@Test("the nine kernel source directories exist and each holds swift files")
	func kernelDirectoriesArePresent() {
		let root = KernelWasmScanner.packageRoot()
		let scan = KernelWasmScanner.cachedScan
		#expect(KernelWasmScanner.kernelDirectories.count == 9)
		for relative in KernelWasmScanner.kernelDirectories {
			let dir = root.appendingPathComponent(relative)
			let count = scan.counts[relative] ?? 0
			#expect(
				FileManager.default.fileExists(atPath: dir.path),
				"\(relative) is missing — renamed target or wrong path, the scan would cover nothing"
			)
			#expect(count > 0, "\(relative) holds zero .swift files — renamed target or wrong path")
		}
		#expect(scan.files > 0)
	}

	@Test("no kernel source imports Foundation or Dispatch, bridges objc, or uses #selector")
	func kernelSourcesAreClean() {
		let scan = KernelWasmScanner.cachedScan
		#expect(scan.files > 0, "scanned zero .swift files under the nine kernel directories")
		#expect(
			scan.violations.isEmpty,
			"wasm kernel sources must stay Foundation/Dispatch/objc-free:\n\(scan.violations.joined(separator: "\n"))"
		)
	}

	// MARK: self-tests: the scanner has teeth

	@Test("every forbidden token in code is flagged on line 1")
	func flagsEachForbiddenTokenInCode() {
		let cases: [(token: String, snippet: String)] = [
			("import Foundation", "import Foundation"),
			("import Dispatch", "import Dispatch"),
			("NSObject", "final class Box: NSObject {}"),
			("NSString", "let name: NSString = \"x\""),
			("#selector", "let sel = #selector(Box.run)"),
		]
		for entry in cases {
			let found = KernelWasmScanner.violations(in: entry.snippet, path: "snippet.swift")
			let line = found.joined(separator: " | ")
			#expect(found.count == 1, "expected one match for \(entry.token), got: \(line)")
			#expect(found.first?.contains(entry.token) == true, "matched text should name \(entry.token): \(line)")
			#expect(found.first?.hasPrefix("snippet.swift:1: ") == true, "expected line 1: \(line)")
		}
	}

	@Test("the exact import rule matches qualified and attributed imports too")
	func flagsQualifiedImports() {
		#expect(KernelWasmScanner.violations(in: "import struct Foundation.Date", path: "s.swift").count == 1)
		#expect(KernelWasmScanner.violations(in: "@_exported import Foundation", path: "s.swift").count == 1)
		#expect(KernelWasmScanner.violations(in: "public import Dispatch", path: "s.swift").count == 1)
	}

	@Test("tokens inside line and doc comments are not flagged")
	func ignoresLineComments() {
		let snippet = """
		// import Foundation import Dispatch NSObject NSString #selector
		/// import Foundation NSObject NSString #selector
		let n = 1
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(found.isEmpty, "comment prose false-positived: \(found)")
	}

	@Test("tokens inside block comments, including nested ones, are not flagged")
	func ignoresBlockComments() {
		let snippet = """
		/* import Foundation NSObject NSString #selector */
		/* outer /* nested import Dispatch NSString */ still NSObject */
		let n = 1
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(found.isEmpty, "block-comment prose false-positived: \(found)")
	}

	@Test("tokens inside string literals are not flagged")
	func ignoresStringLiterals() {
		let snippet = ##"""
		let a = "import Foundation NSString NSObject #selector import Dispatch"
		let b = "escaped \" quote then import Foundation"
		let c = """
		import Foundation
		NSString NSObject #selector
		"""
		let d = #"raw import Foundation NSString #selector"#
		let e = ##"raw ## import Dispatch NSObject"##
		let f = #"""
		raw multiline import Foundation
		NSString #selector
		"""#
		let n = 1
		"""##
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(found.isEmpty, "string-literal content false-positived: \(found)")
	}

	@Test("a clean snippet produces no findings")
	func cleanSnippetIsClean() {
		let snippet = """
		import struct WebUIWire.JSONValue

		public struct Token: Sendable, Equatable {
			public let selector: String
			public let dispatchCount: Int
		}
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(found.isEmpty, "clean code false-positived: \(found)")
	}

	@Test("a positive control reports the exact file, line, and matched text")
	func reportsExactFileAndLine() {
		let snippet = """
		let a = 1
		// a comment that mentions import Foundation and NSString
		let b: NSString = "ok"
		let c = 2
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "Sources/WebUIChartSpec/Synthetic.swift")
		#expect(
			found == ["Sources/WebUIChartSpec/Synthetic.swift:3: NSString"],
			"expected a single finding on line 3, got: \(found)"
		)
	}

	@Test("a string containing // does not start a comment and hide the next line's violation")
	func stringWithSlashesDoesNotDesync() {
		let snippet = """
		let url = "https://example.com/import Foundation"
		import Dispatch
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(
			found == ["s.swift:2: import Dispatch"],
			"string content desynchronised the stripper: \(found)"
		)
	}

	@Test("a comment containing a quote does not start a string and hide the next line's violation")
	func commentWithQuoteDoesNotDesync() {
		let snippet = """
		// don't "open a string here
		let b: NSObject = .init()
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(
			found == ["s.swift:2: NSObject"],
			"comment quote desynchronised the stripper: \(found)"
		)
	}

	@Test("an escaped quote inside a string does not desynchronise the stripper")
	func escapedQuoteDoesNotDesync() {
		let snippet = """
		let s = "a \\" then import Foundation"
		let t = #selector(Foo.bar)
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(
			found == ["s.swift:2: #selector"],
			"escaped quote desynchronised the stripper: \(found)"
		)
	}

	@Test("a nested block comment containing a quote does not hide a following violation")
	func nestedBlockCommentWithQuoteDoesNotDesync() {
		let snippet = """
		/* outer /* " quote */ import Foundation in a comment */
		let x: NSString = "y"
		"""
		let found = KernelWasmScanner.violations(in: snippet, path: "s.swift")
		#expect(
			found == ["s.swift:2: NSString"],
			"nested block comment desynchronised the stripper: \(found)"
		)
	}
}
