import Testing
import WebUI

// MARK: - ProseGuard
//
// the first law, as a scanner: prose never reaches a client. these cases pin the
// places a naive `grep -c '//'` gate gets wrong — a url in a string, a template
// literal, a regex — and then assert the four payloads a client can receive.

@Suite("prose guard")
struct ProseGuardTests {

	@Test("a line comment is found, with the line it opens on")
	func lineComment() {
		let js = "var a = 1;\n// the note\nvar b = 2;\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 2)
		#expect(findings.first?.text.contains("the note") == true)
	}

	@Test("a block comment is found, and its body is not scanned for more")
	func blockComment() {
		let js = "/* one // two\n   three */\nvar a = 1;"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 1)
	}

	@Test("`//` inside a string is not a comment — the engine carries a ws url")
	func urlInString() {
		let js = #"var wsUrl = url || config.wsUrl || 'ws://' + location.host + '/ws';"#
		#expect(ProseGuard.findings(in: js, language: .javaScript).isEmpty)
	}

	@Test("`//` and `/*` inside a template literal are not comments")
	func proseInTemplate() {
		let js = "var u = `ws://${host}/ws`;\nvar note = `a // b /* c`;\n"
		#expect(ProseGuard.findings(in: js, language: .javaScript).isEmpty)
	}

	@Test("a comment inside a template's `${ … }` hole is still found")
	func commentInTemplateHole() {
		let js = "var v = `x${a // note\n}b`;\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 1)
	}

	// MARK: Annex B html-like comments

	@Test("an Annex B `<!--` comment is found anywhere a token can start")
	func annexBOpenComment() {
		let js = "var a = 1;\nvar d = a<!-- legacy comment\nvar b = 2;\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 2)
		#expect(findings.first?.text.hasPrefix("<!--") == true)
		#expect(findings.first?.text.contains("legacy comment") == true)
	}

	@Test("an Annex B `-->` comment is found only at line start")
	func annexBCloseComment() {
		let js = "var a = 1;\n  --> legacy close\nvar b = 2;\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 2)
		#expect(findings.first?.text.hasPrefix("-->") == true)
		// mid-line `-->` is two operators, not a comment
		#expect(ProseGuard.findings(in: "var x = 1;-->y;\n", language: .javaScript).isEmpty)
	}

	@Test("html-like comment markers inside strings and templates are not comments")
	func annexBMarkersInLiterals() {
		#expect(ProseGuard.findings(in: "var s = \"<!-- x -->\";\n", language: .javaScript).isEmpty)
		#expect(ProseGuard.findings(in: "var t = `a <!-- b --> c`;\n", language: .javaScript).isEmpty)
	}

	@Test("an Annex B comment does not shift the line number of the next finding")
	func annexBLineNumbers() {
		let js = "<!-- one\nvar a = 1;\n// two\nvar b = 2;\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 2)
		#expect(findings.first?.line == 1)
		#expect(findings.last?.line == 3)
	}

	@Test("a regex literal's slashes are not a comment")
	func regexLiteral() {
		let js = "var re = /a\\/b/;\nvar x = 1;\n"
		#expect(ProseGuard.findings(in: js, language: .javaScript).isEmpty)
	}

	@Test("a regex after a keyword-preceder is a literal, so `return /<!--/` is not prose")
	func regexAfterKeyword() {
		// `return`, `typeof`, `case`, `throw`, … cannot end an expression, so the
		// `/` after one opens a regex literal and its body is not scanned for
		// comments — an html-like `<!--` inside the pattern is not prose.
		for js in [
			"function f(){ return /<!--/; }",
			"x = typeof /<!--/;",
			"x = /<!--/;",
			"switch (x) { case /<!--/: break; }",
			"throw /a\\/\\//;",
			"delete /<!--/;",
			"x = /<!--/ in y;",
		] {
			#expect(ProseGuard.findings(in: js, language: .javaScript).isEmpty,
			        "\(js) is a regex literal, not prose")
		}
		// a regex after a token that can end an expression is still the documented
		// false positive: `foo()/a\/\//` reads as division and the `//` is reported.
		#expect(ProseGuard.findings(in: "foo()/a\\/\\//;\n", language: .javaScript).count == 1)
	}

	@Test("a keyword-named property is not a preceder, and contextual `of` agrees with the minifier")
	func memberAccessKeywordAndOf() {
		// a member access ends an expression: `obj.return/<!--/` is division, so
		// the `<!--` is an annex B comment and must be reported (as before N3).
		for js in [
			"var a = obj.return/<!--/;",
			"var a = obj.in/<!--/;",
			"var a = obj.delete/<!--/;",
			"var a = obj?.return/<!--/;",
			"var a = obj . return/<!--/;",
		] {
			let findings = ProseGuard.findings(in: js, language: .javaScript)
			#expect(findings.count == 1, "\(js): the member-access slash is division, so `<!--` is prose: \(findings.map(\.description))")
			#expect(findings.first?.line == 1)
		}
		// contextual `of` is lexed as an identifier by JSMinify (division after it),
		// so the pair agrees: `for (x of /<!--/)` is prose here, not a silent pass.
		let ofHead = ProseGuard.findings(in: "for (x of /<!--/) {}", language: .javaScript)
		#expect(ofHead.count == 1)
		#expect(ofHead.first?.line == 1)
		// no over-correction: a keyword-named property divided by a number has no prose
		#expect(ProseGuard.findings(in: "var z = obj.return / 2;", language: .javaScript).isEmpty)
		#expect(ProseGuard.findings(in: "for (x of /ab/) {}", language: .javaScript).isEmpty)
	}

	@Test("a string or template line continuation keeps later findings on their real line")
	func lineContinuationKeepsLineNumbers() {
		// `\` + a line terminator inside a string or template spans a line; the
		// counter must advance so later findings keep their real line number.
		let cases: [(name: String, text: String, expected: Int)] = [
			("string lf", "var s = \"a\\\nb\";\n// prose at line 3\n", 3),
			("string crlf", "var s = \"a\\\r\nb\";\r\n// prose at line 3\r\n", 3),
			("string cr", "var s = \"a\\\rb\";\r// prose at line 3\r", 3),
			("single quote lf", "var s = 'a\\\nb';\n// prose at line 3\n", 3),
			("template lf", "var t = `a\\\nb`;\n// prose at line 3\n", 3),
			("template crlf", "var t = `a\\\r\nb`;\r\n// prose at line 3\r\n", 3),
		]
		for entry in cases {
			let findings = ProseGuard.findings(in: entry.text, language: .javaScript)
			#expect(findings.count == 1, "\(entry.name): \(findings.map(\.description))")
			#expect(findings.first?.line == entry.expected, "\(entry.name): line \(String(describing: findings.first?.line)) should be \(entry.expected)")
		}
		// an annex B close comment after the continuation is reported on its real line
		let close = ProseGuard.findings(in: "var s = \"a\\\nb\";\n--> close at line 3\n", language: .javaScript)
		#expect(close.count == 1)
		#expect(close.first?.line == 3)
		#expect(close.first?.text.hasPrefix("-->") == true)
		// two continuations shift by two lines
		let twice = ProseGuard.findings(in: "var s = \"a\\\nb\\\nc\";\n// prose at line 4\n", language: .javaScript)
		#expect(twice.count == 1)
		#expect(twice.first?.line == 4)
	}

	// MARK: line terminators

	@Test("every javascript line terminator ends a line: LF, CRLF, CR, U+2028, U+2029")
	func lineTerminatorsOpenAnnexBCloseComment() {
		let terminators: [(name: String, text: String)] = [
			("LF", "\n"),
			("CRLF", "\r\n"),
			("CR", "\r"),
			("LS", "\u{2028}"),
			("PS", "\u{2029}"),
		]
		for (name, terminator) in terminators {
			let topLevel = "var a = 1;\(terminator)--> secret prose\(terminator)var b = 2;\(terminator)"
			let topFindings = ProseGuard.findings(in: topLevel, language: .javaScript)
			#expect(topFindings.count == 1, "\(name): the annex B close comment at line start must be reported")
			#expect(topFindings.first?.line == 2, "\(name): the finding is on line 2, got \(String(describing: topFindings.first?.line))")
			#expect(topFindings.first?.text.hasPrefix("-->") == true, "\(name): the finding keeps the --> label")
			#expect(topFindings.first?.text.contains("secret prose") == true, "\(name): the finding quotes the prose")

			// the same comment inside a template `${ … }` hole rides the template
			// token verbatim through the minifier; both sides must report it.
			let hole = "var v = `x${a\(terminator)--> prose in hole\(terminator) + 1}y`;\(terminator)var z = 2;\(terminator)"
			let holeFindings = ProseGuard.findings(in: hole, language: .javaScript)
			#expect(holeFindings.count == 1, "\(name): a hole comment must be reported")
			#expect(holeFindings.first?.line == 2, "\(name): the hole finding is on line 2")
			#expect(holeFindings.first?.text.hasPrefix("-->") == true, "\(name): the hole finding keeps the --> label")
		}
		// CRLF folds to one grapheme: the counter must advance once per line
		let drift = "var a = 1;\r\n// one\r\nvar b = 2;\r\n--> two\r\nvar c = 3;\r\n// three\r\n"
		let findings = ProseGuard.findings(in: drift, language: .javaScript)
		#expect(findings.map(\.line) == [2, 4, 6], "CRLF line numbers: \(findings.map(\.line))")
	}

	@Test("a css block comment is found; `//` is not a css comment")
	func cssComments() {
		let css = ":root { --a: 1; }\n/* designer note */\n.a { color: red; }\n.b { outline: 1px solid // not a comment; }\n"
		let findings = ProseGuard.findings(in: css, language: .css)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 2)
	}

	@Test("`/*` inside a css string is not a comment")
	func cssStringIsNotAComment() {
		let css = ".a::before { content: \"/*\"; }\n"
		#expect(ProseGuard.findings(in: css, language: .css).isEmpty)
	}

	// MARK: the payloads

	@Test("every payload a client can receive is prose-free")
	func shippedPayloadsAreProseFree() {
		let payloads: [(String, String, ProseGuard.Language)] = [
			("WebUIAssets.kernel", WebUIAssets.kernel, .javaScript),
			("WebUIAssets.anchorFallback", WebUIAssets.anchorFallback, .javaScript),
			("WebUIAssets.surface", WebUIAssets.surface, .javaScript),
			("WebUIAssets.link", WebUIAssets.link, .javaScript),
			("WebUIAssets.worker", WebUIAssets.worker, .javaScript),
			("WebUIAssets.devHUD", WebUIAssets.devHUD, .javaScript),
			("WebUIAssets.shell", WebUIAssets.shell, .javaScript),
			("WebUIAssets.cssMinified", WebUIAssets.cssMinified, .css),
		]
		for (label, text, language) in payloads {
			let findings = ProseGuard.findings(in: text, language: language)
			#expect(findings.isEmpty, "\(label) carries prose: \(findings.prefix(3).map(\.description))")
		}
	}

	@Test("every client module fragment and the assembled shard installer are prose-free")
	func clientModulesAreProseFree() {
		let fragments = WebUIClientModules.fragments
		#expect(fragments.count == 11, "the generated client modules read as \(fragments.count) fragments")
		for name in fragments.keys.sorted() {
			guard let text = fragments[name] else { continue }
			let findings = ProseGuard.findings(in: text, language: .javaScript)
			#expect(findings.isEmpty, "client module \(name) carries prose: \(findings.prefix(3).map(\.description))")
		}
		// the installer ClientAssets mints alongside the selected fragments ships
		// to the client too: it must be prose-free like the modules it boots.
		let shard = ClientAssets.shard(for: .all)
		#expect(!shard.js.isEmpty, "the all-features shard is empty — the installer pin would pass vacuously")
		#expect(shard.js.contains("window.WebUIEngineExt={install:function()"), "the shard is missing the generated installer")
		let findings = ProseGuard.findings(in: shard.js, language: .javaScript)
		#expect(findings.isEmpty, "the assembled client shard carries prose: \(findings.prefix(3).map(\.description))")
	}

	@Test("the guard would have caught the shipped prose it was written for")
	func guardCatchesRegression() {
		// the runtime shipped a seven-line "Host extension points" block verbatim
		// until the guard existed; this is that exact shape, asserted to be found.
		let js = "  var instance = null;\n\n  // Host extension points.\n  var hooks = [];\n"
		let findings = ProseGuard.findings(in: js, language: .javaScript)
		#expect(findings.count == 1)
		#expect(findings.first?.line == 3)
	}
}