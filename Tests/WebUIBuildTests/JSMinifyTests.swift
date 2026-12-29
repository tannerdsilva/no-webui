import Foundation
import RAW_sha256
import Testing
import WebUIBuild
import WebUIWire

// MARK: - js minifier contract
//
// `JSMinify` is a token-preserving whitespace/comment remover: token text is
// copied byte-for-byte, and the only bytes added are the single space or newline
// tokenization and ASI need. the contract is therefore testable without a browser
// or a js runtime: `tokens(source) == tokens(minify(source))` (the token door
// never yields comments or whitespace), plus idempotence, no `\r` outside literal
// content, ProseGuard-clean output, and deterministic sha256 bytes.
//
// the hazard corpus is the normative list from wave-a journal §3.2. every case
// asserts exact bytes where the output is stable and always checks token
// equivalence, idempotence, CR absence, ProseGuard and determinism. failure cases
// pin the 1-based line:column diagnostics. the shipped-payload case reads the 18
// payloads from the repo root through `#filePath` and checks every invariant.

@Suite("JS minifier")
struct JSMinifyTests {

	// MARK: - case model

	/// one hazard case: source text, exact minified bytes when the contract pins
	/// them (`nil` asserts invariants only), and whether the source itself must be
	/// ProseGuard-clean (comment cases deliberately are not — the source guard
	/// reports them before minify strips them).
	struct Hazard: Sendable {
		let name: String
		let source: String
		let exact: String?
		let proseCleanSource: Bool

		init(_ name: String, _ source: String, exact: String? = nil, proseCleanSource: Bool = true) {
			self.name = name
			self.source = source
			self.exact = exact
			self.proseCleanSource = proseCleanSource
		}
	}

	// MARK: - hazard corpus (wave-a journal §3.2)

	/// regex vs division: `a / b`, `return /a\/b/gi`, `if (x) /[/]/.test(y)`,
	/// `x / /re/.test(y)`, `/=/.test(s)`, `a++/b`, and a regex body containing
	/// `//` (including the `/[/]/` + `/` adjacency that would fuse into a comment).
	static let regexDivisionHazards: [Hazard] = [
		Hazard("a / b division", "a / b", exact: "a/b"),
		Hazard("return regex with escaped slash and flags", "return /a\\/b/gi", exact: "return/a\\/b/gi"),
		Hazard("regex statement after if paren", "if (x) /[/]/.test(y)", exact: "if(x)/[/]/.test(y)"),
		Hazard("division then regex argument", "x / /re/.test(y)", exact: "x/ /re/.test(y)"),
		Hazard("regex starting with equals", "/=/.test(s)", exact: "/=/.test(s)"),
		Hazard("postfix increment then division", "a++/b", exact: "a++/b"),
		Hazard("regex class containing double slash body", "var r = /[//]/;", exact: "var r=/[//]/;"),
		Hazard("regex body with escaped double slash", "var r = /a\\/\\/b/g;", exact: "var r=/a\\/\\/b/g;"),
		Hazard("regex close then division before flag-like identifier", "var r = /[/]//g;", exact: "var r=/[/]/ /g;"),
		Hazard("regex close then division before semicolon", "var r = /[/]//;", exact: "var r=/[/]/ /;"),
		Hazard("parenthesized expression division chain", "x = (a) / size / y;", exact: "x=(a)/size/y;"),
		Hazard("function expression then division", "x = function () {} / 2;", exact: "x=function(){}/2;"),
		Hazard("block close then regex statement", "if (x) {}\n/re/.test(y);", exact: "if(x){}\n/re/.test(y);"),
		Hazard("identifier newline regex", "a\n/re/;", exact: "a\n/re/;"),
		// R2/R4: a keyword-named property is a member access, so the `/` after it
		// is division (ProseGuard and JSMinify agree); an object-key keyword is
		// not a preceder either.
		Hazard("member-access return property division", "var z = obj.return / 2;", exact: "var z=obj.return/2;"),
		Hazard("member-access return property division before line comment",
		        "var z = obj.return / 2; // prose", exact: "var z=obj.return/2;", proseCleanSource: false),
		Hazard("member-access return property with optional chain",
		        "var z = obj?.return / 2; // prose", exact: "var z=obj?.return/2;", proseCleanSource: false),
		Hazard("member-access return property with spaced dot",
		        "var z = obj . return / 2; // prose", exact: "var z=obj.return/2;", proseCleanSource: false),
		Hazard("keyword object key then member division",
		        "var o = { return: 1 }; var q = o.return / 2; // prose",
		        exact: "var o={return:1};var q=o.return/2;", proseCleanSource: false),
		Hazard("member-access delete property division chain",
		        "map.delete/2/3; // prose", exact: "map.delete/2/3;", proseCleanSource: false),
		Hazard("member-access return property before annex b open comment",
		        "var a = obj.return/<!--/;", exact: "var a=obj.return/", proseCleanSource: false),
		Hazard("member-access in property before annex b open comment",
		        "var a = obj.in/<!--/;", exact: "var a=obj.in/", proseCleanSource: false),
		Hazard("for-of head division before annex b open comment",
		        "for (x of /<!--/) {}", exact: "for(x of/", proseCleanSource: false),
		Hazard("for-of head regex stays parseable", "for (x of /ab/) {}", exact: "for(x of/ab/){}"),
	]

	/// strings: escapes, `\"`, `\'`, line continuation, unicode/emoji, and `//`
	/// / `/*` inside strings.
	static let stringHazards: [Hazard] = [
		Hazard("string escapes", "var s = \"a\\tb\\nc\\\\d\";", exact: "var s=\"a\\tb\\nc\\\\d\";"),
		Hazard("escaped double quote", "var s = \"a \\\"b\\\" c\";", exact: "var s=\"a \\\"b\\\" c\";"),
		Hazard("escaped single quote", "var s = 'it\\'s';", exact: "var s='it\\'s';"),
		Hazard("line continuation", "var s = \"line\\\ncontinued\";", exact: "var s=\"line\\\ncontinued\";"),
		Hazard("unicode and emoji in string", "var s = \"emoji 😀 unicode é\";", exact: "var s=\"emoji 😀 unicode é\";"),
		Hazard("comment markers inside double-quoted string",
		        "var s = \"a // not a comment /* nor this */\";",
		        exact: "var s=\"a // not a comment /* nor this */\";"),
		Hazard("comment markers inside single-quoted string",
		        "var s = 'it\\'s // not a comment /* either */';",
		        exact: "var s='it\\'s // not a comment /* either */';"),
	]

	/// templates: nested interpolation, braces/strings/regex inside holes,
	/// escaped backticks, and multiline template newlines.
	static let templateHazards: [Hazard] = [
		Hazard("nested template in hole", "var t = `a ${b + `${c}`} d`;", exact: "var t=`a ${b + `${c}`} d`;"),
		Hazard("braces inside hole", "var t = `x ${ {a: 1}.a } y`;", exact: "var t=`x ${ {a: 1}.a } y`;"),
		Hazard("string brace inside hole", "var t = `${'}'}`;", exact: "var t=`${'}'}`;"),
		Hazard("regex brace inside hole", "var t = `${/}/.test(s)}`;", exact: "var t=`${/}/.test(s)}`;"),
		Hazard("escaped backtick", "var t = `a\\`b`;", exact: "var t=`a\\`b`;"),
		Hazard("multiline template newline", "var t = `a\nb`;", exact: "var t=`a\nb`;"),
	]

	/// ASI: restricted productions and expression-continuation newlines.
	static let asiHazards: [Hazard] = [
		Hazard("return newline expression", "return\nx", exact: "return\nx"),
		Hazard("throw newline expression", "throw\nx", exact: "throw\nx"),
		Hazard("newline before prefix increment", "a\n++b", exact: "a\n++b"),
		Hazard("newline before call parens", "x\n(y)", exact: "x\n(y)"),
		Hazard("newline before index bracket", "a\n[b]", exact: "a\n[b]"),
		Hazard("newline after function declaration", "function f() {}\n(x)", exact: "function f(){}\n(x)"),
		Hazard("newline after do while", "do {} while (x)\ny", exact: "do{}while(x)\ny"),
		Hazard("newline between async and function", "async\nfunction f() {}", exact: "async\nfunction f(){}"),
		Hazard("newline after yield", "yield\nx", exact: "yield\nx"),
	]

	/// token adjacency: doubled operators, html-comment hazards, decimal dot,
	/// optional chain vs ternary, and keyword operands.
	static let tokenAdjacencyHazards: [Hazard] = [
		Hazard("plus and unary plus", "a + +b", exact: "a+ +b"),
		Hazard("minus and unary minus", "a - -b", exact: "a- -b"),
		Hazard("html comment open hazard", "a < !--b", exact: "a< !--b"),
		Hazard("number then method dot", "1 .toString()", exact: "1 .toString()"),
		Hazard("optional chain vs ternary decimal", "a?.5:b", exact: "a? .5:b"),
		Hazard("typeof operand", "typeof x", exact: "typeof x"),
		Hazard("in keyword", "a in b", exact: "a in b"),
		Hazard("instanceof keyword", "a instanceof B", exact: "a instanceof B"),
		Hazard("new constructor", "new Foo", exact: "new Foo"),
		Hazard("decrement then greater-than html close", "a-- > b;", exact: "a-- >b;"),
	]

	/// comments: line comment at EOF, block comment containing a newline, and a
	/// comment between `return` and its value (the source guard fails separately).
	static let commentHazards: [Hazard] = [
		Hazard("line comment at eof", "x = 1 // trailing", exact: "x=1", proseCleanSource: false),
		Hazard("block comment containing newline",
		        "x = 1 /* block\ncomment */ + 2;", exact: "x=1\n+2;", proseCleanSource: false),
		Hazard("inline block comment", "x = 1 /* inline */ + 2;", exact: "x=1+2;", proseCleanSource: false),
		Hazard("comment between return and value",
		        "function f() { return /* c */ x; }",
		        exact: "function f(){return x;}", proseCleanSource: false),
		Hazard("line comment between return and value",
		        "function f() { return // c\nx; }",
		        exact: "function f(){return\nx;}", proseCleanSource: false),
	]

	/// Annex B html-like line comments: `<!--` anywhere a token can start and
	/// `-->` at the start of a line (after a line terminator). a classic script
	/// treats both as line comments, so the minifier must strip them instead of
	/// re-emitting them as code tokens (`a<!--b` means `a` + comment, not
	/// `a < !--b`).
	static let annexBCommentHazards: [Hazard] = [
		Hazard("annex b close comment at line start",
		        "var a = 1;\n--> legacy close\nvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b open comment at line start",
		        "<!-- legacy open\nvar a = 1;",
		        exact: "var a=1;", proseCleanSource: false),
		Hazard("annex b open comment after code on the line",
		        "var d = a<!--b;",
		        exact: "var d=a", proseCleanSource: false),
		Hazard("reviewer corpus: both html-like comments and the trailing open",
		        "var a = 1;\n--> this is a legacy HTML close comment\nvar b = 2;\n<!-- another legacy comment\nvar c = 3;\nvar d = a<!--b;",
		        exact: "var a=1;var b=2;var c=3;var d=a", proseCleanSource: false),
		Hazard("annex b close comment with leading whitespace",
		        "var a = 1;\n   --> spaced close\nvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b close comment after a block comment newline",
		        "var a = 1; /*\n*/ --> close\nvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("html-like close mid-line is two operators, not a comment",
		        "var x = 1;-->y;",
		        exact: "var x=1;-- >y;"),
		Hazard("html-like close at input start is a line comment",
		        "-->x;",
		        exact: "", proseCleanSource: false),
		Hazard("html-like markers inside a string are literal text",
		        "var s = \"<!-- x -->\";",
		        exact: "var s=\"<!-- x -->\";"),
		Hazard("html-like markers inside a template are literal text",
		        "var t = `a <!-- b --> c`;",
		        exact: "var t=`a <!-- b --> c`;"),
		Hazard("annex b close comment with crlf line endings",
		        "var a = 1;\r\n--> legacy close\r\nvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b close comment with cr line endings",
		        "var a = 1;\r--> legacy close\rvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b close comment with line separator endings",
		        "var a = 1;\u{2028}--> legacy close\u{2028}var b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b close comment with paragraph separator endings",
		        "var a = 1;\u{2029}--> legacy close\u{2029}var b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
		Hazard("annex b open comment with crlf line endings",
		        "var a = 1;\r\n<!-- legacy open\r\nvar b = 2;",
		        exact: "var a=1;var b=2;", proseCleanSource: false),
	]

	/// unicode identifiers/numbers, CRLF, empty input, and comment-only input.
	static let miscHazards: [Hazard] = [
		Hazard("unicode identifiers", "const café = 1; let 😀x = 2;", exact: "const café=1;let 😀x=2;"),
		Hazard("numeric literal forms",
		        "var x = 0x1F_FF + 0b1010 + 0o77 + 1e+5 + 1_000n + .5;",
		        exact: "var x=0x1F_FF+0b1010+0o77+1e+5+1_000n+.5;"),
		Hazard("crlf line endings", "var a = 1;\r\nvar b = 2;\r\n", exact: "var a=1;var b=2;"),
		Hazard("crlf before prefix increment", "a\r\n++b;", exact: "a\n++b;"),
		Hazard("empty input", "", exact: ""),
		Hazard("line comment only", "// only a comment", exact: "", proseCleanSource: false),
		Hazard("line and block comment only", "// a\n/* b */", exact: "", proseCleanSource: false),
		Hazard("leading hashbang line is skipped", "#!/usr/bin/env node\nvar a = 1;\n", exact: "var a=1;"),
		Hazard("leading hashbang with crlf is skipped", "#!/usr/bin/env node\r\nvar a = 1;", exact: "var a=1;"),
	]

	static var allHazards: [Hazard] {
		regexDivisionHazards + stringHazards + templateHazards + asiHazards
			+ tokenAdjacencyHazards + commentHazards + annexBCommentHazards + miscHazards
	}

	// MARK: - invariants

	static func sha256Hex(_ bytes: [UInt8]) -> String {
		var hasher = RAW_sha256.Hasher()
		bytes.withUnsafeBytes { hasher.update($0) }
		var digest = [UInt8](repeating: 0, count: 32)
		let finished = digest.withUnsafeMutableBytes { buffer -> Bool in
			guard let base = buffer.baseAddress else { return false }
			do {
				try hasher.finish(into: base)
				return true
			} catch {
				return false
			}
		}
		guard finished else { return "" }
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	/// the first token difference, or `nil` when the streams are equal.
	static func tokenMismatch(_ source: [JSMinify.JSToken], _ minified: [JSMinify.JSToken]) -> String? {
		if source == minified { return nil }
		let shared = min(source.count, minified.count)
		for index in 0..<shared where source[index] != minified[index] {
			return "index \(index): source=\(source[index]) minified=\(minified[index]) (counts \(source.count) vs \(minified.count))"
		}
		return "counts \(source.count) vs \(minified.count), common prefix equal"
	}

	/// every invariant the minifier contract promises for a clean source.
	static func check(_ hazard: Hazard) throws {
		let minified = try JSMinify.minify(hazard.source)

		if let exact = hazard.exact {
			#expect(minified == exact,
			        "\(hazard.name): minify(\(String(reflecting: hazard.source))) = \(String(reflecting: minified)), expected \(String(reflecting: exact))")
		}

		// token equivalence: the token door emits no comment/whitespace tokens, so
		// `tokens(source)` is the source-without-comments stream.
		let sourceTokens = try JSMinify.tokens(hazard.source)
		let minifiedTokens = try JSMinify.tokens(minified)
		let mismatch = tokenMismatch(sourceTokens, minifiedTokens)
		#expect(mismatch == nil, "\(hazard.name): token stream changed — \(mismatch ?? "")")

		// idempotence: minify(minify(x)) == minify(x)
		let twice = try JSMinify.minify(minified)
		#expect(twice == minified,
		        "\(hazard.name): not idempotent: first=\(String(reflecting: minified)) second=\(String(reflecting: twice))")

		// no CR in output; no added trailing newline. scalar checks, not
		// `contains("\r")`: CRLF is one grapheme cluster, so the character check
		// would miss a CR paired with LF.
		#expect(!minified.unicodeScalars.contains("\r"),
		        "\(hazard.name): CR survived: \(String(reflecting: minified))")
		#expect(minified.unicodeScalars.last != "\n",
		        "\(hazard.name): trailing newline: \(String(reflecting: minified))")

		// ProseGuard: the bytes a client receives are clean
		let outputFindings = ProseGuard.findings(in: minified, language: .javaScript)
		#expect(outputFindings.isEmpty,
		        "\(hazard.name): ProseGuard findings in output: \(outputFindings.map(\.description))")

		// the source guard catches prose before minify strips it
		let sourceFindings = ProseGuard.findings(in: hazard.source, language: .javaScript)
		if hazard.proseCleanSource {
			#expect(sourceFindings.isEmpty,
			        "\(hazard.name): clean source reported prose: \(sourceFindings.map(\.description))")
		} else {
			#expect(!sourceFindings.isEmpty,
			        "\(hazard.name): comment source must fail ProseGuard before minify")
		}

		// deterministic sha256 across repeated runs (call twice, same bytes)
		let repeated = try JSMinify.minify(hazard.source)
		#expect(repeated == minified, "\(hazard.name): repeated run differs")
		#expect(sha256Hex(Array(minified.utf8)) == sha256Hex(Array(repeated.utf8)),
		        "\(hazard.name): sha256 differs across repeated runs")
	}

	// MARK: - hazard groups

	@Test("regex vs division")
	func regexVsDivision() throws {
		for hazard in Self.regexDivisionHazards { try Self.check(hazard) }
	}

	@Test("string literals")
	func stringLiterals() throws {
		for hazard in Self.stringHazards { try Self.check(hazard) }
	}

	@Test("template literals")
	func templateLiterals() throws {
		for hazard in Self.templateHazards { try Self.check(hazard) }
	}

	@Test("automatic semicolon insertion")
	func automaticSemicolonInsertion() throws {
		for hazard in Self.asiHazards { try Self.check(hazard) }
	}

	@Test("token adjacency")
	func tokenAdjacency() throws {
		for hazard in Self.tokenAdjacencyHazards { try Self.check(hazard) }
	}

	@Test("comments")
	func comments() throws {
		for hazard in Self.commentHazards { try Self.check(hazard) }
	}

	@Test("annex b html-like comments")
	func annexBComments() throws {
		for hazard in Self.annexBCommentHazards { try Self.check(hazard) }
	}

	@Test("a comment inside a template hole is copied verbatim; the prose guard rejects it on both sides")
	func templateHoleCommentSurvives() throws {
		let source = "var v = `x${a /* c */}y`;"
		let minified = try JSMinify.minify(source)
		#expect(minified == "var v=`x${a /* c */}y`;", "the hole bytes are copied verbatim: \(String(reflecting: minified))")
		#expect(!ProseGuard.findings(in: source, language: .javaScript).isEmpty,
		        "the source guard must report a hole comment before minify")
		#expect(!ProseGuard.findings(in: minified, language: .javaScript).isEmpty,
		        "the output guard must report a hole comment so it cannot ship")
		#expect(try JSMinify.tokens(source) == JSMinify.tokens(minified),
		        "the hole stays one template token on both sides")

		// an Annex B comment inside a hole is skipped by the scanner (so the hole
		// closes at the right brace) and its bytes ride the template token
		// verbatim; the output guard reports them.
		let annexBSource = "var t = `a${x<!--c\n} b`;"
		let annexBMinified = try JSMinify.minify(annexBSource)
		#expect(annexBMinified == "var t=`a${x<!--c\n} b`;", "hole bytes are verbatim: \(String(reflecting: annexBMinified))")
		#expect(!ProseGuard.findings(in: annexBSource, language: .javaScript).isEmpty)
		#expect(!ProseGuard.findings(in: annexBMinified, language: .javaScript).isEmpty)

		// the same hole comment behind every javascript line terminator: the
		// hole bytes are copied verbatim, so the comment ships unless both the
		// source and the output guard report it.
		let terminators: [(name: String, text: String)] = [
			("LF", "\n"), ("CRLF", "\r\n"), ("CR", "\r"), ("LS", "\u{2028}"), ("PS", "\u{2029}"),
		]
		for (name, terminator) in terminators {
			let holeSource = "var v = `x${a\(terminator)--> prose in hole\(terminator) + 1}y`;\(terminator)var z = 2;"
			let holeMinified = try JSMinify.minify(holeSource)
			#expect(holeMinified.contains("--> prose in hole"),
			        "\(name): the hole comment bytes are copied verbatim: \(String(reflecting: holeMinified))")
			let sourceFindings = ProseGuard.findings(in: holeSource, language: .javaScript)
			let outputFindings = ProseGuard.findings(in: holeMinified, language: .javaScript)
			#expect(sourceFindings.count == 1,
			        "\(name): the source guard must report the hole comment: \(sourceFindings.map(\.description))")
			#expect(outputFindings.count == 1,
			        "\(name): the output guard must report the hole comment: \(outputFindings.map(\.description))")
			#expect(outputFindings.first?.line == 2, "\(name): the hole comment sits on line 2 of the output")
			#expect(try JSMinify.tokens(holeSource) == JSMinify.tokens(holeMinified),
			        "\(name): the hole stays one template token on both sides")
		}
	}

	@Test("unicode identifiers and numbers, CRLF, empty and comment-only input")
	func unicodeCRLFAndEmpty() throws {
		for hazard in Self.miscHazards { try Self.check(hazard) }
	}

	@Test("output invariants hold over the whole hazard corpus")
	func corpusInvariants() throws {
		let hazards = Self.allHazards
		let firstPass = try hazards.map { try JSMinify.minify($0.source) }
		let secondPass = try hazards.map { try JSMinify.minify($0.source) }
		#expect(firstPass == secondPass, "two full passes must be byte-identical")
		let firstDigest = Self.sha256Hex(Array(firstPass.joined(separator: "\n").utf8))
		let secondDigest = Self.sha256Hex(Array(secondPass.joined(separator: "\n").utf8))
		#expect(firstDigest == secondDigest, "deterministic sha256 across repeated runs")

		for (hazard, minified) in zip(hazards, firstPass) {
			#expect(minified.unicodeScalars.last != "\n", "\(hazard.name): trailing newline")
			#expect(!minified.unicodeScalars.contains("\r"), "\(hazard.name): CR survived")
			let mismatch = Self.tokenMismatch(try JSMinify.tokens(hazard.source), try JSMinify.tokens(minified))
			#expect(mismatch == nil, "\(hazard.name): token stream changed — \(mismatch ?? "")")
			#expect(try JSMinify.minify(minified) == minified, "\(hazard.name): not idempotent")
			#expect(ProseGuard.findings(in: minified, language: .javaScript).isEmpty,
			        "\(hazard.name): ProseGuard findings in output")
		}
	}

	// MARK: - independent output check

	/// the `node` binary on PATH, when present: an independent parser judges the
	/// emitted bytes, so a shared lexer bug (the token-equivalence check runs the
	/// same lexer on both sides) cannot hide. `.enabled(if:)` keeps a minimal CI
	/// image without node green.
	static let nodePath: String? = {
		let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin"
		for dir in path.split(separator: ":") {
			let candidate = "\(dir)/node"
			if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
		}
		return nil
	}()

	static var nodeAvailable: Bool { strictTestGuard(nodePath != nil) }
	static let nodeUnavailable: Comment = strictGuardNote("node is not on PATH — the independent parser check is skipped")

	/// parseable classic-script inputs: the Annex B corpus plus every shipped
	/// payload (valid scripts only: `return /re/` at top level is not a valid
	/// script, so not every hazard is parseable).
	static func parseableScripts() throws -> [(name: String, source: String)] {
		var out: [(name: String, source: String)] = [
			("annex-b corpus",
			 "var a = 1;\n--> this is a legacy HTML close comment\nvar b = 2;\n<!-- another legacy comment\nvar c = 3;\nvar d = a<!--b;\n"),
			("annex-b crlf corpus",
			 "var a = 1;\r\n--> this is a legacy HTML close comment\r\nvar b = 2;\r\n"),
			("template hole", "var t = `a${b /* c */ + 1} d`;\n"),
			("hashbang", "#!/usr/bin/env node\nvar a = 1;\n"),
			("member keyword division", "var z = obj.return / 2; // prose\n"),
			("member keyword division then annex b open", "var a = obj.return / 2;\n<!-- prose here\n"),
			("keyword object key division", "var o = { return: 1 }; var q = o.return / 2; // prose\n"),
			("delete property division", "map.delete/2/3; // prose\n"),
			("for of regex head", "for (const x of /ab/g) {}\n"),
		]
		for payload in try shippedPayloads() { out.append((payload.name, payload.source)) }
		return out
	}

	@Test("node --check accepts every minified parseable script (independent parser)",
	      .enabled(if: nodeAvailable, nodeUnavailable))
	func nodeAcceptsMinifiedOutput() throws {
		let node = try #require(Self.nodePath)
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("jsmin-node-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }
		for (name, source) in try Self.parseableScripts() {
			let minified = try JSMinify.minify(source)
			let file = dir.appendingPathComponent(
				name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: " ", with: "_") + ".js")
			try minified.write(to: file, atomically: true, encoding: .utf8)
			let process = Process()
			process.executableURL = URL(fileURLWithPath: node)
			process.arguments = ["--check", file.path]
			let pipe = Pipe()
			process.standardError = pipe
			process.standardOutput = pipe
			try process.run()
			let data = pipe.fileHandleForReading.readDataToEndOfFile()
			process.waitUntilExit()
			let message = String(decoding: data, as: UTF8.self)
			#expect(process.terminationStatus == 0,
			        "\(name): node --check rejected the minified output: \(message)")
		}
	}

	// MARK: - failure diagnostics

	/// unterminated inputs throw the right `JSMinify.Failure` case with 1-based
	/// line:column positioned at the opening delimiter in the *source*.
	static let failureCases: [(source: String, expected: JSMinify.Failure)] = [
		("var s = 'abc", .unterminatedLiteral(kind: "string", line: 1, column: 9)),
		("var s = \"abc", .unterminatedLiteral(kind: "string", line: 1, column: 9)),
		("var s = \"abc\ndef\"", .unterminatedLiteral(kind: "string", line: 1, column: 9)),
		("var s = \"abc\\", .unterminatedLiteral(kind: "string", line: 1, column: 9)),
		("var a = 1;\nvar s = 'abc", .unterminatedLiteral(kind: "string", line: 2, column: 9)),
		("var a = 1;\r\nvar s = \"abc", .unterminatedLiteral(kind: "string", line: 2, column: 9)),
		("var t = `abc", .unterminatedTemplate(line: 1, column: 9)),
		("var t = `line\nline2", .unterminatedTemplate(line: 1, column: 9)),
		("var t = `a ${b + `c` }", .unterminatedTemplate(line: 1, column: 9)),
		("var t = `a ${b + {", .unterminatedTemplate(line: 1, column: 9)),
		("var a = 1;\nvar t = `abc", .unterminatedTemplate(line: 2, column: 9)),
		("var t = `a ${ \"x }", .unterminatedLiteral(kind: "string", line: 1, column: 15)),
		("x = /abc", .unterminatedRegex(line: 1, column: 5)),
		("x = /abc\n", .unterminatedRegex(line: 1, column: 5)),
		("x = /abc\\", .unterminatedRegex(line: 1, column: 5)),
		("var a = 1;\nx = /abc", .unterminatedRegex(line: 2, column: 5)),
		("x = 1; /* abc", .unterminatedComment(line: 1, column: 8)),
		("var a = 1;\n/* abc", .unterminatedComment(line: 2, column: 1)),
		("var a = 1;\r\n/* abc", .unterminatedComment(line: 2, column: 1)),
		("var t = `a ${ /* x`;", .unterminatedComment(line: 1, column: 15)),
	]

	@Test("unterminated inputs throw positioned failures with 1-based line:column")
	func failureDiagnostics() throws {
		for (source, expected) in Self.failureCases {
			do {
				_ = try JSMinify.minify(source)
				Issue.record("\(String(reflecting: source)): expected \(expected), but minify returned")
			} catch let failure as JSMinify.Failure {
				#expect(failure == expected,
				        "\(String(reflecting: source)): got \(failure), expected \(expected)")
				#expect(!failure.description.isEmpty, "failure description must not be empty")
			} catch {
				Issue.record("\(String(reflecting: source)): threw non-Failure \(error)")
			}
		}
	}

	@Test("malformed input never traps; the byte door rejects invalid utf-8")
	func malformedInputNeverTraps() throws {
		// every failure case above must surface as a positioned `Failure` — reaching
		// this point proves none of them trapped the process.
		for (source, _) in Self.failureCases {
			do {
				_ = try JSMinify.minify(source)
				Issue.record("\(String(reflecting: source)): expected a Failure")
			} catch is JSMinify.Failure {
				// expected
			} catch {
				Issue.record("\(String(reflecting: source)): non-Failure error \(error)")
			}
		}

		let invalidUTF8: [[UInt8]] = [
			[0x61, 0xFF],
			[0x80],
			[0xC2],
			[0xE0, 0x80, 0x80],
			[0xED, 0xA0, 0x80],
			[0xF4, 0x90, 0x80, 0x80],
		]
		for bytes in invalidUTF8 {
			#expect(throws: JSMinify.Failure.invalidUTF8) {
				_ = try JSMinify.minify(utf8: bytes)
			}
		}

		// a valid byte door agrees with the string door.
		let text = "var s = \"😀\";\r\nvar x = 1;"
		let viaBytes = try JSMinify.minify(utf8: Array(text.utf8))
		#expect(viaBytes == (try JSMinify.minify(text)))
	}

	@Test("proseFindings reports source comments as line N strings before minify strips them")
	func proseFindingsHelper() throws {
		let source = "// a note\nvar x = 1;"
		let findings = JSMinify.proseFindings(in: source)
		#expect(findings.count == 1)
		#expect(findings.first?.hasPrefix("line 1:") == true)
		#expect(try JSMinify.minify(source) == "var x=1;")
		#expect(JSMinify.proseFindings(in: "var x = 1; // note").count == 1)
	}

	// MARK: - shipped payloads

	struct Payload: Sendable {
		let name: String
		let source: String
	}

	struct PayloadAssemblyError: Error, CustomStringConvertible {
		let description: String
	}

	/// the package root, from this file's location.
	static var repoRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()   // JSMinifyTests.swift
			.deletingLastPathComponent()   // WebUIBuildTests
			.deletingLastPathComponent()   // Tests
	}

	static func read(_ relativePath: String) throws -> String {
		let url = repoRoot.appendingPathComponent(relativePath)
		return try String(contentsOf: url, encoding: .utf8)
	}

	static func jsFiles(in relativeDirectory: String) throws -> [String] {
		let url = repoRoot.appendingPathComponent(relativeDirectory)
		let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
		return names.filter { $0.hasSuffix(".js") }.sorted()
	}

	/// the 15 shipped payloads: the kernel is the single source file
	/// (`designer/assets/webui-kernel.js`, WA-20); each feature is its body after
	/// the leading `// attrs:` line wrapped in the frozen module envelope; the
	/// root drivers and passkeys are read verbatim.
	static func shippedPayloads() throws -> [Payload] {
		var payloads: [Payload] = []

		let kernel = try read("designer/assets/webui-kernel.js")
		payloads.append(Payload(name: "kernel", source: kernel))

		let featureDirectory = "designer/assets/engine/features"
		let featureFiles = try jsFiles(in: featureDirectory)
		for file in featureFiles {
			let name = String(file.dropLast(3))
			let source = try read(featureDirectory + "/" + file)
			guard let newline = source.firstIndex(of: "\n") else {
				throw PayloadAssemblyError(description: "feature \(file) has no leading attrs line")
			}
			let body = String(source[source.index(after: newline)...])
			let fragment = "window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\n"
				+ "window.WebUIEngineExtModules[\"\(name)\"]=function(host){\n"
				+ body
				+ "\n};\n"
			payloads.append(Payload(name: "feature \(name)", source: fragment))
		}

		for driver in ["webui-shell.js", "webui-abi-surface.js", "webui-abi-link.js",
		               "webui-worker.js", "webui-dev-hud.js", "webui-anchor-fallback.js"] {
			payloads.append(Payload(name: "driver \(driver)",
			                        source: try read("designer/assets/" + driver)))
		}
		payloads.append(Payload(name: "passkeys",
		                        source: try read("Sources/WebUIAuth/Assets/passkeys.js")))
		return payloads
	}

	@Test("15 shipped js payloads minify token-equivalently and prose-clean")
	func shippedPayloadsMinify() throws {
		let payloads = try Self.shippedPayloads()
		#expect(payloads.count == 15,
		        "wave-a §3.3 counts 18 shipped payloads minus the three retired shards (filter/table WA-15, forms WA-16); measured \(payloads.count): \(payloads.map(\.name))")

		var rawTotal = 0
		var minifiedTotal = 0
		var shippedTotal = 0
		for payload in payloads {
			let source = payload.source
			let minified = try JSMinify.minify(source)
			rawTotal += source.utf8.count
			minifiedTotal += minified.utf8.count
			// WA-HR3 M4: the passkeys embed manifest carries no `minify` flag, so its
			// served bytes ARE its source bytes; every other payload ships minified.
			shippedTotal += payload.name == "passkeys" ? source.utf8.count : minified.utf8.count
			#expect(!minified.isEmpty, "\(payload.name): minified payload is empty")
			#expect(minified.utf8.count <= source.utf8.count,
			        "\(payload.name): minifier grew the payload (\(source.utf8.count) -> \(minified.utf8.count))")

			let mismatch = Self.tokenMismatch(try JSMinify.tokens(source), try JSMinify.tokens(minified))
			#expect(mismatch == nil, "\(payload.name): token stream changed — \(mismatch ?? "")")

			let twice = try JSMinify.minify(minified)
			#expect(twice == minified, "\(payload.name): not idempotent")

			#expect(!minified.unicodeScalars.contains("\r"), "\(payload.name): CR survived")
			#expect(minified.unicodeScalars.last != "\n", "\(payload.name): trailing newline")

			let sourceFindings = ProseGuard.findings(in: source, language: .javaScript)
			#expect(sourceFindings.isEmpty,
			        "\(payload.name): source ProseGuard findings: \(sourceFindings.map(\.description))")
			let outputFindings = ProseGuard.findings(in: minified, language: .javaScript)
			#expect(outputFindings.isEmpty,
			        "\(payload.name): output ProseGuard findings: \(outputFindings.map(\.description))")

			let repeated = try JSMinify.minify(source)
			#expect(repeated == minified, "\(payload.name): repeated run differs")
			#expect(Self.sha256Hex(Array(minified.utf8)) == Self.sha256Hex(Array(repeated.utf8)),
			        "\(payload.name): sha256 differs across repeated runs")
		}

		// measured at head, plus WA-19 worker trim, WA-13 clean morph, the
		// S-B07 data-dialog kernel hook, the S-B08 kernel hooks
		// (key-activate, submit-on-enter, toast-expire, focus-on-appear),
		// the S-B09 kernel dnd port (data-reorder + data-drag-source moved off
		// the retired dnd shard), the C4-D bundle loader in the islands
		// driver (url-keyed cache + webui_bundle_info validation), the
		// C4-K-fix islands driver (member `channels` → mod.featureChannels,
		// channel-16 action delivery, boot webui_frame tick), the WA-10
		// native <dialog> retirement (the 70-a11y-core modal trap deleted, the
		// dialog bridge moved into 00-boot-config.js), the WA-11 native
		// popover retirement (the 70-a11y-core layer stack + the 80 dismiss
		// registry/data-open observer deleted, the popover boot sync added in
		// 00-boot-config.js), and the WA-12 anchor slice (the anchor feature
		// shard deleted — 17 → 18 payloads: ten live feature modules plus the
		// frozen webui-anchor-fallback.js driver, and the kernel gained the
		// anchor capability check + bridge), the WA-15 table/filter slice
		// (the two retired shards are deleted — 18 → 16 payloads), and the
		// WA-16 forms slice (the forms shard is deleted — 16 → 15 payloads:
		// the kernel, seven live feature modules, the six frozen drivers and
		// passkeys; the kernel gained the native drawer invoker and the
		// popover focus-on-appear pass).
		// the totals only prove the assembled bytes are the live set;
		// individual invariants above are the contract.
		// re-measured 2026-12-23 (WA-HR2-fix): the kernel gained the inbound
		// binary frame cap, the dom_apply region scope + per-op try/catch +
		// attribute/style name grammar; the islands driver gained the region
		// scope, the ceiling checks before/after webui_alloc and the pointer
		// guard; the link shim gained the inbound cap, byte-log pruning/requeue
		// and blob reply checks; the worker gained the answer() catch, the
		// atomic put and the index rebuild:
		// payloads 15, raw 372,687 -> 385,036, minified 286,919 -> 296,278.
		// re-measured 2026-12-23 (WA-HR1-r-fix): the kernel gained the shared
		// sanitizer policy's `<style>` element denial, srcset candidate-list +
		// poster/background/dynsrc url checks, ping refusal, an own-key tag
		// lookup and the applyBinding 'style' STYLE_URL guard:
		// payloads 15, raw 385,036 -> 385,607, minified 296,278 -> 296,737.
		// re-measured 2026-12-23 (WA-HR2-r-fix): the kernel's scopeAllows refuses
		// a nested [data-webui-island] region not in scope; the islands driver
		// caps channel 9 at 1 MiB and local 10/11/12 at the ceiling and scopes
		// only mounted regions; the worker rebuild stamps file.lastModified and
		// deletes orphan *.bin.tmp files:
		// payloads 15, raw 385,607 -> 386,503, minified 296,737 -> 297,423.
		// re-measured 2026-12-23 (WA-HR1-r2-fix): srcsetSafe trims and splits on
		// html ascii whitespace ([tab LF FF CR space]) and fails closed on an
		// empty url token (the tab/LF/CR/FF-prefixed srcset bypass):
		// payloads 15, raw 386,503 -> 386,533, minified 297,423 -> 297,453.
		// WA-20 (single kernel source): the kernel payload is read from
		// designer/assets/webui-kernel.js, whose bytes are the joined core
		// partials verbatim — payloads 15 and both totals are unchanged.
		// WA-21 (WA-HR3 M4): passkeys ships as its source bytes (the embed manifest
		// carries no minify flag), so the shipped total is the 14 minified payloads
		// plus the 5,583 B passkeys source — 298,294 B, the whole-js fold minus the
		// 508 B installer overhead. the minifier total stays 297,453 (all 15 minified).
		// re-measured 2026-12-23 (WA-23-fix): the worker gained `renameTemp`, the
		// cross-engine temp→target move (WebKit 26.5's FileSystemFileHandle.move only
		// takes the two-argument form); source 9,471 → 10,074 B, minified 7,758 →
		// 8,245 B. payloads 15, raw 386,533 -> 387,136, minified 297,453 -> 297,940,
		// shipped 298,294 -> 298,781.
		// re-measured 2026-12-24 (round 2, D-C5-fix): the kernel sanitizer admits the
		// shard guard's fallback stylesheet link (rel=stylesheet + content-addressed
		// same-origin href; every other <link> refused); source 152,995 -> 153,497 B,
		// minified 112,520 -> 112,939 B. payloads 15, raw 387,136 -> 387,638,
		// minified 297,940 -> 298,359, shipped 298,781 -> 299,200.
		// re-measured 2026-12-24 (round 2, D-C9-fix, the kernel's fallback-link hoist
		// to document.head): source 153,497 -> 154,726 B, minified 112,939 -> 113,885 B;
		// raw 387,638 -> 388,867, minified 298,359 -> 299,305, shipped 299,200 -> 300,146.
		// re-measured 2026-12-26 (post-r2 remediation, R4-K): the kernel gained the
		// constrained-tier view-transition guard, the warnUnwiredControl exemptions and
		// the multi-event focus normalisation; upload.js forwards sha256. kernel source
		// 154,726 -> 155,116 B, minified 113,885 -> 114,222 B; raw 388,867 -> 389,321,
		// minified 299,305 -> 299,688, shipped 300,146 -> 300,529.
		// re-measured 2026-12-27 (14.1.0, G1-UPLOAD): the upload shard forwards custom
		// headers; raw 389,321 -> 389,699, minified 299,688 -> 299,991, shipped
		// 300,529 -> 300,832.
		// re-measured 2026-12-28 (14.1.1 ws scheme fix): the kernel's default socket
		// derives wss:// on https and guards new WebSocket; source 155,116 -> 155,298 B,
		// minified 114,222 -> 114,343 B; raw 389,699 -> 389,881, minified 299,991 ->
		// 300,112, shipped 300,832 -> 300,953.
		// re-measured 2026-12-29 (14.2.0 ios resume): the kernel gains
		// visibilitychange/pageshow fast reconnect and reloadWhenServerReachable;
		// source 155,298 -> 158,209 B; raw 389,881 -> 392,792, minified
		// 300,112 -> 302,274, shipped 300,953 -> 303,115.
		#expect(rawTotal == 392_792, "assembled raw payload bytes: \(rawTotal)")
		#expect(minifiedTotal == 302_274, "assembled minified payload bytes: \(minifiedTotal)")
		#expect(shippedTotal == 303_115, "shipped payload bytes (passkeys served == source): \(shippedTotal)")
	}
}
