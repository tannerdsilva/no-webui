import Testing
import Foundation
import Synchronization
import WebUI
import WebUIDesignSystem

// MARK: - Escaping And Markdown Hardening
//
// invariant #5 — every value interpolated into markup is escaped — on the three
// doors that still bypassed it (`<html lang>`, `attrIf`, `inlineSVG`'s viewBox),
// the markdown link href that escaped its URL twice, and the `@TaskLocal` scope
// for the undefined-class hook.

@Suite("Escaping And Markdown Hardening")
struct EscapingAndMarkdownHardeningTests {

	// MARK: - HTMLDocument lang

	@Test("HTMLDocument escapes a lang attribute breakout")
	func htmlDocumentLangEscaped() {
		let payload = "en\"><script>alert(1)</script>"
		let html = HTMLDocument(
			title: "T",
			body: { EmptyView() },
			lang: payload,
			includeRuntime: false
		).markup.html
		#expect(html.contains("<html lang=\"en&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;\""))
		#expect(!html.contains("<html lang=\"en\">"))
		#expect(!html.contains("<script>alert(1)</script>"))
	}

	@Test("HTMLDocument keeps a clean lang byte-identical")
	func htmlDocumentLangClean() {
		let html = HTMLDocument(
			title: "T",
			body: { EmptyView() },
			includeRuntime: false
		).markup.html
		#expect(html.contains("<html lang=\"en\">"))
		let french = HTMLDocument(
			title: "T",
			body: { EmptyView() },
			lang: "fr-CA",
			includeRuntime: false
		).markup.html
		#expect(french.contains("<html lang=\"fr-CA\">"))
	}

	// MARK: - markdown link hrefs

	@Test("markdown link query ampersand escapes exactly once")
	func markdownHrefAmpersandOnce() {
		let html = markdownToHTML("[x](https://e.com/?a=1&b=2)")
		#expect(html == "<p><a href=\"https://e.com/?a=1&amp;b=2\">x</a></p>")
		#expect(!html.contains("&amp;amp;"))
	}

	@Test("markdown links reject unsafe schemes, including entity-obfuscated ones")
	func markdownUnsafeSchemes() {
		for source in [
			"[x](javascript:alert(1))",
			"[x](JaVaScRiPt:alert(1))",
			"[x](data:text/html,hi)",
			"[x](vbscript:msgbox)",
			"[x](java&#115;cript:alert(1))",
		] {
			let html = markdownToHTML(source)
			#expect(!html.contains("<a href"), "unsafe scheme rendered a link: \(source) -> \(html)")
			#expect(html.hasPrefix("<p>[x]("), "unsafe scheme did not fall back to literal text: \(source) -> \(html)")
		}
		let obfuscated = markdownToHTML("[x](java&#115;cript:alert(1))")
		#expect(obfuscated == "<p>[x](java&amp;#115;cript:alert(1))</p>")
	}

	@Test("markdown link href escapes a quote and cannot break out of the attribute")
	func markdownHrefQuote() {
		let html = markdownToHTML("[x](https://e.com/\"onmouseover=1)")
		#expect(html == "<p><a href=\"https://e.com/&quot;onmouseover=1\">x</a></p>")
		#expect(!html.contains("&amp;quot;"))
		#expect(!html.contains("\" onmouseover="))
	}

	// MARK: - attrIf / inlineSVG

	@Test("attrIf escapes both the attribute name and the value")
	func attrIfEscapes() {
		#expect(attrIf("disabled", "true", true) == " disabled=\"true\"")
		#expect(attrIf("disabled", "true", false) == "")
		#expect(attrIf("data-x", "a\" onclick=\"alert(1)", true) == " data-x=\"a&quot; onclick=&quot;alert(1)\"")
		#expect(!attrIf("data-x", "a\" onclick=\"alert(1)", true).contains("\" onclick=\""))
		#expect(attrIf("x\"y", "v", true) == " x&quot;y=\"v\"")
		#expect(attrIf("xlink:href", "/a", true) == " xlink:href=\"/a\"")
		#expect(attrIf("aria-label", "a<b>c&d", true) == " aria-label=\"a&lt;b&gt;c&amp;d\"")
	}

	@Test("inlineSVG escapes the viewBox attribute")
	func inlineSVGEscapesViewBox() {
		let plain = inlineSVG(viewBox: "0 0 24 24", "<path/>")
		#expect(plain.contains("viewBox=\"0 0 24 24\""))
		let payload = "0 0 24 24\"><script>alert(1)</script><svg viewBox=\""
		let injected = inlineSVG(viewBox: payload, "<path/>")
		#expect(injected.contains("viewBox=\"0 0 24 24&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;&lt;svg viewBox=&quot;\""))
		#expect(!injected.contains("<script>alert(1)</script>"))
	}

	// MARK: - HTMLClassValidator scoped handler

	@Test("a scoped undefined-class handler wins over the process-global hook")
	func scopedHandlerWins() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let global = EscapeTestBox()
			let scoped = EscapeTestBox()
			HTMLClassValidator.onUndefined = { global.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let report = HTMLClassValidator.withUndefinedHandler({ scoped.append($0) }) {
				HTMLClassValidator.report(html: #"<div class="card nope-a nope-b"></div>"#)
			}
			#expect(report.undefined == ["nope-a", "nope-b"])
			#expect(scoped.value == ["nope-a", "nope-b"])
			#expect(global.value.isEmpty)

			// the scope ends with the call: the next report reaches the global hook again
			HTMLClassValidator.report(html: #"<div class="nope-c"></div>"#)
			#expect(global.value == ["nope-c"])
		}
	}

	@Test("a nil scoped handler falls back to the process-global hook")
	func scopedNilFallsBack() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let global = EscapeTestBox()
			HTMLClassValidator.onUndefined = { global.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			HTMLClassValidator.withUndefinedHandler(nil) {
				HTMLClassValidator.report(html: #"<div class="nope-d"></div>"#)
			}
			#expect(global.value == ["nope-d"])
		}
	}

	@Test("the async scoped handler reaches report across an await")
	func asyncScopedHandler() async throws {
		try await ClassValidatorHookGate.serial.withPermit {
			let global = EscapeTestBox()
			let scoped = EscapeTestBox()
			HTMLClassValidator.onUndefined = { global.append($0) }
			defer { HTMLClassValidator.onUndefined = nil }

			let report = try await HTMLClassValidator.withUndefinedHandler({ scoped.append($0) }) {
				try await Task.sleep(for: .milliseconds(1))
				return HTMLClassValidator.report(html: #"<div class="nope-e"></div>"#)
			}
			#expect(report.undefined == ["nope-e"])
			#expect(scoped.value == ["nope-e"])
			#expect(global.value.isEmpty)
		}
	}

	@Test("withUndefinedHandler propagates a thrown error")
	func scopedHandlerRethrows() {
		struct Boom: Error {}
		#expect(throws: Boom.self) {
			try HTMLClassValidator.withUndefinedHandler({ _ in }) {
				throw Boom()
			}
		}
	}
}

/// a `Sendable` string log the handler closures write into.
private final class EscapeTestBox: Sendable {
	private let storage = Mutex<[String]>([])

	func append(_ name: String) {
		storage.withLock { $0.append(name) }
	}

	var value: [String] {
		storage.withLock { $0 }
	}
}
