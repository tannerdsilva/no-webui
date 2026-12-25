import Foundation
import Testing
import WebUI
import WebUIBuild

// the sanitizer's shared policy, pinned at the source level; the behavioural
// half is `designer/sanitizer-probe.mjs` (chromium + webkit), which drives the
// same hostile corpus through the real kernel in a browser. this suite pins the
// payload list the probe must carry (so the two cannot drift) plus the policy
// helpers every door routes through: the fragment sanitizer, the surgical
// `setAttr`/`setStyle` ops, the binary `dom_apply` applier and the state
// `applyBinding 'attr'` path.
//
// prove-it-fails: dropping `tagRefused` from `sanitizeFragment`, or the
// `attrNameRefused` call from `applyBinding`, turns the matching pin red.

@Suite("sanitizer policy")
struct SanitizerPolicyTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(contentsOf: packageRoot.appendingPathComponent(relative), encoding: .utf8)
	}

	/// the content-addressed same-origin stylesheet href the shard guard emits.
	private static let shardHex = String(repeating: "a", count: 64)
	private static let shardHref = "/__assets/css.\(shardHex)"

	/// the hostile payload list, verbatim from `designer/sanitizer-probe.mjs`.
	/// each entry must appear in the probe source (the browser gate) and the
	/// policy pins below name the shape it exercises.
	static let hostilePayloads: [(name: String, payload: String)] = [
		("html script", #"<script>window.__xss="html-script"</script>"#),
		("svg-namespace script", #"<svg><script>window.__xss="svg-clone"</script></svg>"#),
		("mathml-namespace script", #"<math><script>window.__xss="mathml"</script></math>"#),
		("template script", #"<template><script>window.__xss="template"</script></template>"#),
		("iframe srcdoc", #"<iframe srcdoc="<script>parent.__xss='srcdoc'</script>"></iframe>"#),
		("object data", #"<object data="data:text/html,<script>parent.__xss='object-data'</script>"></object>"#),
		("embed", #"<embed src="data:text/html,<script>parent.__xss='embed'</script>">"#),
		("base href", #"<base href="https://evil.example/">"#),
		("meta refresh", #"<meta http-equiv="refresh" content="0;url=https://evil.example/">"#),
		("link stylesheet", #"<link rel="stylesheet" href="https://evil.example/x.css">"#),
		("on* attributes", #"<div onclick="window.__xss='onclick'" onmouseover="window.__xss='over'">x</div>"#),
		("javascript href", #"<a href="javascript:void(window.__xss='href')">x</a>"#),
		("data img src", #"<img src="data:text/html,<script>parent.__xss='img'</script>">"#),
		("vbscript href", #"<a href="vbscript:msgbox(1)">x</a>"#),
		("svg xlink:href", #"<svg><a xlink:href="javascript:void(window.__xss='xlink')"><text>x</text></a></svg>"#),
		("style url javascript", #"<div style="background:url(javascript:alert(1))">x</div>"#),
		("style element", #"<style>#styled{background-color:rgb(255,0,0)}</style>"#),
		("svg-namespace style", #"<svg><style>#styled{background-color:rgb(0,255,0)}</style></svg>"#),
		("style element import", #"<style>@import url(https://evil.example/x.css);</style>"#),
		("img srcset javascript", #"<img src="x" srcset="javascript:window.__xss='srcset'">"#),
		("img srcset candidate list javascript", #"<img src="x" srcset="x.png 1x, javascript:window.__xss='srcset' 2x">"#),
		("img srcset tab-prefixed javascript", #"<img src="x" srcset="\tjavascript:window.__xss='srcset-tab' 1x">"#),
		("img srcset lf-prefixed javascript", #"<img src="x" srcset="\njavascript:window.__xss='srcset-lf' 1x">"#),
		("img srcset cr-prefixed javascript", #"<img src="x" srcset="\rjavascript:window.__xss='srcset-cr' 1x">"#),
		("img srcset ff-prefixed javascript", #"<img src="x" srcset="\fjavascript:window.__xss='srcset-ff' 1x">"#),
		("img srcset tab-prefixed candidate list javascript", #"<img src="x" srcset="x.png 1x,\tjavascript:window.__xss='srcset-list' 2x">"#),
		("img srcset tab-prefixed data candidate", #"<img src="x" srcset="\tdata:text/html,<b>srcset-data</b> 1x">"#),
		("video poster javascript", #"<video poster="javascript:window.__xss='poster'"></video>"#),
		("a ping beacon", #"<a href="/ok" ping="https://evil.example/track">x</a>"#),
		// every <link> that is not the shard guard's exact stylesheet link is refused.
		("link preload stylesheet path", "<link rel=\"preload\" href=\"\(Self.shardHref)\">"),
		("link icon stylesheet path", "<link rel=\"icon\" href=\"\(Self.shardHref)\">"),
		("link preconnect", "<link rel=\"preconnect\" href=\"https://evil.example/\">"),
		("link prefetch stylesheet path", "<link rel=\"prefetch\" href=\"\(Self.shardHref)\">"),
		("link alternate stylesheet path", "<link rel=\"alternate\" href=\"\(Self.shardHref)\">"),
		("link import stylesheet path", "<link rel=\"import\" href=\"\(Self.shardHref)\">"),
		("link stylesheet multi-token rel", "<link rel=\"stylesheet preload\" href=\"\(Self.shardHref)\">"),
		("link stylesheet protocol-relative", "<link rel=\"stylesheet\" href=\"//evil.example\(Self.shardHref)\">"),
		("link stylesheet https", "<link rel=\"stylesheet\" href=\"https://evil.example\(Self.shardHref)\">"),
		("link stylesheet http", "<link rel=\"stylesheet\" href=\"http://evil.example\(Self.shardHref)\">"),
		("link stylesheet data url", "<link rel=\"stylesheet\" href=\"data:text/css,body{color:red}\">"),
		("link stylesheet javascript url", "<link rel=\"stylesheet\" href=\"javascript:window.__xss='link'\">"),
		("link stylesheet other path", "<link rel=\"stylesheet\" href=\"/__assets/other.css.\(Self.shardHex)\">"),
		("link stylesheet query suffix", "<link rel=\"stylesheet\" href=\"\(Self.shardHref)?v=1\">"),
		("link stylesheet fragment suffix", "<link rel=\"stylesheet\" href=\"\(Self.shardHref)#x\">"),
		("link stylesheet uppercase hex", "<link rel=\"stylesheet\" href=\"/__assets/css.\(String(repeating: "A", count: 64))\">"),
		("link stylesheet short hex", "<link rel=\"stylesheet\" href=\"/__assets/css.\(String(repeating: "a", count: 63))\">"),
		("link stylesheet long hex", "<link rel=\"stylesheet\" href=\"/__assets/css.\(String(repeating: "a", count: 65))\">"),
		("link stylesheet missing rel", "<link href=\"\(Self.shardHref)\">"),
		("link stylesheet missing href", "<link rel=\"stylesheet\">"),
	]

	// MARK: - the probe carries the pinned corpus

	@Test("the browser probe carries every pinned hostile payload")
	func probeCarriesHostileCorpus() throws {
		let probe = try Self.read("designer/sanitizer-probe.mjs")
		#expect(probe.contains("chromium") && probe.contains("webkit"), "the probe must run both engines")
		for entry in Self.hostilePayloads {
			#expect(probe.contains(entry.payload), "designer/sanitizer-probe.mjs lost the `\(entry.name)` payload")
		}
		// the probe also drives the binary applier, the morph path, the binding
		// doors and the document-wide stylesheet assertion the `<style>` payloads need
		for needle in ["fragmentPatcher.binary", "morphInto", "__pushState", "window.__xss", "data-bind-style", "styleSheets", "data-webui-shard-fallback", "shard-fallback-target"] {
			#expect(probe.contains(needle), "designer/sanitizer-probe.mjs lost `\(needle)`")
		}
	}

	// MARK: - the shared element/attribute policy

	@Test("the shared element denylist covers every script-bearing and document-changing tag, style included")
	func elementDenylist() throws {
		let kernel = WebUIAssets.kernel
		let denylist = try JSMinify.minify(
			"var HTML_BLOCKED_TAGS = { script: 1, style: 1, iframe: 1, object: 1, embed: 1, base: 1, meta: 1, link: 1 };")
		#expect(kernel.contains(denylist), "the shared element denylist lost a tag")
		#expect(denylist.contains("style:1"), "the denylist must refuse the style element (document-wide CSS): \(denylist)")
		// case-insensitive, every namespace: tagRefused reads localName first
		let guardBody = try Self.functionBody(named: "tagRefused", in: kernel)
		#expect(guardBody.contains("localName"), "the element guard must read localName (svg/mathml script is lowercase): \(guardBody)")
		#expect(guardBody.contains("toLowerCase"), "the element guard must be case-insensitive: \(guardBody)")
		#expect(guardBody.contains("Object.prototype.hasOwnProperty.call(HTML_BLOCKED_TAGS"),
		        "the element guard must consult the denylist's own keys, never the prototype chain: \(guardBody)")
		// the old case-sensitive tagName === 'SCRIPT' check is gone
		#expect(!kernel.contains("==='SCRIPT'") && !kernel.contains("===\"SCRIPT\""),
		        "the case-sensitive SCRIPT check must not survive in the served kernel")
	}

	@Test("the kernel admits only the content-addressed same-origin stylesheet fallback link")
	func shardFallbackLinkAllowance() throws {
		// the denylist keeps `link` (every other <link> is refused); the allowance
		// lives in tagRefused and is the one content-addressed stylesheet shape.
		let kernel = WebUIAssets.kernel
		let denylist = try JSMinify.minify(
			"var HTML_BLOCKED_TAGS = { script: 1, style: 1, iframe: 1, object: 1, embed: 1, base: 1, meta: 1, link: 1 };")
		#expect(kernel.contains(denylist), "the shared element denylist must keep link:1")
		let pattern = #"/^\/__assets\/css\.[0-9a-f]{64}$/"#
		#expect(kernel.contains(#"SHARD_LINK="# + pattern), "the stylesheet href pattern must be pinned: \(pattern)")
		#expect(kernel.contains("SHARD_LINK.test(href)"), "the stylesheet href must be tested against the pinned pattern")

		let guardBody = try Self.functionBody(named: "tagRefused", in: kernel)
		#expect(guardBody.contains("tag==='link'&&shardLinkAllowed(node)"),
		        "tagRefused must admit only the stylesheet fallback link: \(guardBody)")
		#expect(guardBody.contains("Object.prototype.hasOwnProperty.call(HTML_BLOCKED_TAGS"),
		        "tagRefused must keep consulting the denylist's own keys: \(guardBody)")

		let allowance = try Self.functionBody(named: "shardLinkAllowed", in: kernel)
		#expect(allowance.contains("getAttribute('rel')") && allowance.contains("getAttribute('href')"),
		        "the allowance must read rel and href: \(allowance)")
		#expect(allowance.contains("rel===null||href===null"),
		        "a missing rel or href must be refused: \(allowance)")
		#expect(allowance.contains(#"replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g,'')"#),
		        "rel must be trimmed on html ascii whitespace: \(allowance)")
		#expect(allowance.contains(".toLowerCase()!=='stylesheet'"),
		        "rel must be lowercased and be the single token stylesheet: \(allowance)")
		#expect(!allowance.contains("shard-fallback"),
		        "the allowance must be the rel+href shape, not the marker attribute: \(allowance)")
		let nameGuard = try Self.functionBody(named: "attrNameRefused", in: kernel)
		#expect(!nameGuard.contains("shard-fallback"),
		        "attrNameRefused must permit data-webui-shard-fallback: \(nameGuard)")

		// mirror the predicate's shape table: the href pattern and the rel rule.
		let regex = try NSRegularExpression(pattern: #"^/__assets/css\.[0-9a-f]{64}$"#)
		func hrefAllowed(_ value: String) -> Bool {
			regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
		}
		func relAllowed(_ value: String) -> Bool {
			let asciiSpace = CharacterSet(charactersIn: "\t\n\u{0C}\r ")
			let trimmed = value.trimmingCharacters(in: asciiSpace)
			return trimmed.lowercased() == "stylesheet"
		}
		func linkAllowed(rel: String?, href: String?) -> Bool {
			guard let rel, let href else { return false }
			return relAllowed(rel) && hrefAllowed(href)
		}
		#expect(hrefAllowed(Self.shardHref))
		#expect(linkAllowed(rel: "stylesheet", href: Self.shardHref))
		#expect(linkAllowed(rel: " StyleSheet ", href: Self.shardHref))
		#expect(linkAllowed(rel: "\tstyleSheet\n", href: Self.shardHref))
		#expect(!linkAllowed(rel: nil, href: Self.shardHref))
		#expect(!linkAllowed(rel: "stylesheet", href: nil))
		#expect(!linkAllowed(rel: "stylesheet preload", href: Self.shardHref))
		#expect(!linkAllowed(rel: "stylesheet,import", href: Self.shardHref))
		for rel in ["preload", "icon", "preconnect", "prefetch", "alternate", "import", "", "style"] {
			#expect(!linkAllowed(rel: rel, href: Self.shardHref), "link rel=\(rel) must be refused")
		}
		for href in [
			"/__assets/css." + String(repeating: "A", count: 64),
			"/__assets/css." + String(repeating: "a", count: 63),
			"/__assets/css." + String(repeating: "a", count: 65),
			"/__assets/css." + String(repeating: "g", count: 64),
			Self.shardHref + "?v=1",
			Self.shardHref + "#x",
			"https://evil.example" + Self.shardHref,
			"//evil.example" + Self.shardHref,
			"http://evil.example" + Self.shardHref,
			"data:text/css,body{color:red}",
			"javascript:void(0)",
			"/__assets/other.css." + Self.shardHex,
			" " + Self.shardHref,
			Self.shardHref + " ",
		] {
			#expect(!linkAllowed(rel: "stylesheet", href: href), "stylesheet href \(href) must be refused")
		}
	}

	@Test("the shared attribute policy refuses srcdoc, on*, ping and object data by name and unsafe values by value")
	func attributePolicy() throws {
		let kernel = WebUIAssets.kernel
		let nameGuard = try Self.functionBody(named: "attrNameRefused", in: kernel)
		#expect(nameGuard.contains("/^on/i"), "the name guard must refuse on* handlers: \(nameGuard)")
		#expect(nameGuard.contains("srcdoc"), "the name guard must refuse srcdoc: \(nameGuard)")
		#expect(nameGuard.contains("ping"), "the name guard must refuse the ping beacon attribute: \(nameGuard)")
		#expect(nameGuard.contains("OBJECT"), "the name guard must refuse the object data attribute: \(nameGuard)")
		let valueGuard = try Self.functionBody(named: "attrValueRefused", in: kernel)
		#expect(valueGuard.contains("isSafeUrl("), "the value guard must refuse unsafe urls: \(valueGuard)")
		#expect(valueGuard.contains("STYLE_URL"), "the value guard must refuse a style url(): \(valueGuard)")
		#expect(valueGuard.contains("srcsetSafe("), "the value guard must route srcset through the candidate-list check: \(valueGuard)")
		let srcsetGuard = try Self.functionBody(named: "srcsetSafe", in: kernel)
		#expect(srcsetGuard.contains("isSafeUrl("), "every srcset candidate must pass the shared url check: \(srcsetGuard)")
		#expect(srcsetGuard.contains(#"replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g,'')"#),
		        "the candidate trim must cover every html ascii whitespace char, not only spaces: \(srcsetGuard)")
		#expect(srcsetGuard.contains(#"split(/[\t\n\f\r ]+/)"#),
		        "the candidate split must use html ascii whitespace: \(srcsetGuard)")
		#expect(srcsetGuard.contains("!parts[0]||!isSafeUrl(parts[0])"),
		        "an empty url token must fail closed instead of skipping the url check: \(srcsetGuard)")
		#expect(!srcsetGuard.contains("replace(/^ +| +$/g"),
		        "the space-only trim must not survive (a tab/LF/CR/FF-prefixed candidate would bypass it): \(srcsetGuard)")
		#expect(kernel.contains(try JSMinify.minify(
			"var URL_ATTRS = ['href', 'src', 'action', 'formaction', 'xlink:href', 'srcset', 'poster', 'background', 'dynsrc'];")),
		        "the url-attribute list must cover href/src/action/formaction/xlink:href plus srcset/poster/background/dynsrc")
		#expect(kernel.contains(try JSMinify.minify(
			"var STYLE_URL = /url\\s*\\(\\s*['\"]?\\s*(javascript|vbscript):/i;")),
		        "the style url check must cover javascript: and vbscript:")
	}

	@Test("every door routes through the shared helpers")
	func everyDoorUsesSharedHelpers() throws {
		let kernel = WebUIAssets.kernel
		let sanitize = try Self.functionBody(named: "sanitizeFragment", in: kernel)
		#expect(sanitize.contains("tagRefused(node)"), "sanitizeFragment must strip the denylisted elements: \(sanitize)")
		#expect(sanitize.contains("attrNameRefused(node,name)"), "sanitizeFragment must strip refused attribute names: \(sanitize)")
		#expect(sanitize.contains("attrValueRefused(name,"), "sanitizeFragment must check attribute values: \(sanitize)")

		let setAttr = try Self.functionBody(named: "setAttrOp", in: kernel)
		#expect(setAttr.contains("attrNameRefused(") && setAttr.contains("attrValueRefused("),
		        "setAttr must reuse the shared guards: \(setAttr)")
		let setStyle = try Self.functionBody(named: "setStyleOp", in: kernel)
		#expect(setStyle.contains("STYLE_URL"), "setStyle must reuse the shared style url check: \(setStyle)")

		// applyBinding 'attr' (data-bind-attr) is the state-binding door: it must
		// refuse on*/srcdoc/unsafe urls before setAttribute.
		let applyBinding = try Self.functionBody(named: "applyBinding", in: kernel)
		#expect(applyBinding.contains("attrNameRefused(el,name)"), "applyBinding attr must reuse the name guard: \(applyBinding)")
		#expect(applyBinding.contains("attrValueRefused(name,attribute)"), "applyBinding attr must reuse the value guard: \(applyBinding)")
		let guardCall = try #require(applyBinding.range(of: "attrNameRefused(el,name)"))
		let writeCall = try #require(applyBinding.range(of: "el.setAttribute(name,attribute)"))
		#expect(guardCall.lowerBound < writeCall.lowerBound, "the guard must run before the attribute write")

		// applyBinding 'style' (data-bind-style) is the style door: a state value
		// carrying url(javascript:) must be refused the way setStyle refuses it.
		#expect(applyBinding.contains("STYLE_URL.test(css)"), "applyBinding style must reuse the shared style url check: \(applyBinding)")
		let styleGuardCall = try #require(applyBinding.range(of: "STYLE_URL.test(css)"))
		let styleWriteCall = try #require(applyBinding.range(of: "el.style.setProperty(name,css)"))
		#expect(styleGuardCall.lowerBound < styleWriteCall.lowerBound, "the style guard must run before the style write")
	}

	// MARK: - the binary applier is sanitized and its decoder mirrors the Swift codec

	@Test("the JS dom_apply decoder mirrors the Swift caps")
	func decoderParityPins() throws {
		let kernel = WebUIAssets.kernel
		let decode = try Self.functionBody(named: "decodeBinaryOps", in: kernel)
		#expect(decode.contains("bytes.length>1048576"), "the 1 MiB cap must live inside applyBinaryOps' decode: \(decode)")
		#expect(decode.contains("fatal:true"), "utf-8 decode must be fatal (no U+FFFD replacement): \(decode)")
		#expect(decode.contains("force>2"), "toggleClass force above 2 must be refused: \(decode)")
		#expect(decode.contains("function id16("), "ids must decode through their own byte-length reader: \(decode)")
		let idReader = try Self.functionBody(named: "id16", in: kernel)
		#expect(idReader.contains("length>256"), "the id limit is 256 utf-8 bytes: \(idReader)")
		#expect(idReader.contains("length<=0"), "an empty id must be refused: \(idReader)")
		#expect(!decode.contains("id.length>256"), "the id limit must not be measured in UTF-16 chars: \(decode)")
	}

	// MARK: - the islands driver has no raw innerHTML write

	@Test("the islands driver never writes raw innerHTML and refuses without the morph host")
	func islandsDriverHasNoInnerHTMLWrite() throws {
		let islands = try Self.read("designer/assets/engine/features/islands.js")
		#expect(!islands.contains("innerHTML"), "islands.js must not touch innerHTML (it writes no raw html): \(islands.contains("innerHTML"))")
		let applyHTML = try Self.functionBody(named: "islandApplyHTML", in: islands)
		#expect(applyHTML.contains("if (!_islandMorph) { islandState(el, 'unmapped'); return false; }"),
		        "islandApplyHTML must refuse (unmapped) when the morph host is absent: \(applyHTML)")
		#expect(applyHTML.contains("_islandMorph.morphInto(el, html)"), "the morph host must be the only write path: \(applyHTML)")
		guard let guardRange = applyHTML.range(of: "if (!_islandMorph)"),
		      let morphRange = applyHTML.range(of: "_islandMorph.morphInto(") else {
			Issue.record("islandApplyHTML lost its guard or morph call: \(applyHTML)")
			return
		}
		#expect(guardRange.lowerBound < morphRange.lowerBound, "the guard must run before the morph")
	}

	// MARK: - the shard guard's fallback link is hoisted to head at every apply path (D-C9-H1)

	@Test("the fallback link is hoisted out of the fragment into document.head at every apply path")
	func shardFallbackLinkHoistsToHead() throws {
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("isShardFallbackLink") && kernel.contains("'webuiShardFallback'"),
			"the hoist must select the guard's marker only (via the link's dataset)")
		let marker = try Self.functionBody(named: "isShardFallbackLink", in: kernel)
		#expect(marker.contains("'LINK'"), "only a link is a fallback link: \(marker)")
		#expect(marker.contains("dataset"), "the marker is read through dataset: \(marker)")
		let hoist = try Self.functionBody(named: "hoistShardFallback", in: kernel)
		#expect(hoist.contains("document.head"), "the fallback link must land in document.head: \(hoist)")
		#expect(hoist.contains("querySelectorAll"), "the hoist must find the link inside the fragment: \(hoist)")
		#expect(hoist.contains("isShardFallbackLink"), "the hoist must select the guard's link only: \(hoist)")
		#expect(hoist.contains("removeChild"), "the hoist must remove the link from the fragment: \(hoist)")
		#expect(hoist.contains("appendChild"), "the hoist must append the link to head: \(hoist)")
		#expect(hoist.contains("headHasHref"), "the hoist must not duplicate a same-href head link: \(hoist)")
		// every fragment apply path hoists after sanitizing; dom_apply ops 1/2/4
		// route through replaceElement / appendChildFragment / morphElement.
		for name in ["replaceElement", "appendChildFragment", "morphElement", "islandMorphInto"] {
			let body = try Self.functionBody(named: name, in: kernel)
			let sanitize = try #require(body.range(of: "sanitizeFragment(html,"), "\(name) must sanitize its fragment")
			let call = try #require(body.range(of: "hoistShardFallback(fragment)"), "\(name) must hoist the fallback link")
			#expect(sanitize.lowerBound < call.lowerBound, "\(name) must hoist after sanitizing")
		}
		#expect(kernel.components(separatedBy: "hoistShardFallback(fragment);").count - 1 == 4,
			"the hoist must run at exactly the four apply paths (replace, append, morph, island morph)")
		let sanitize = try Self.functionBody(named: "sanitizeFragment", in: kernel)
		#expect(!sanitize.contains("hoistShardFallback"), "the hoist is the apply path's, not the sanitizer's")
	}

	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw PinError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw PinError.missing("the body of `\(name)`")
		}
		var depth = 0
		var quote: Character?
		var index = open
		while index < source.endIndex {
			let character = source[index]
			if let active = quote {
				if character == "\\" {
					index = source.index(after: index)
					if index < source.endIndex { index = source.index(after: index) }
					continue
				}
				if character == active { quote = nil }
			} else if character == "\"" || character == "'" || character == "`" {
				quote = character
			} else if character == "{" {
				depth += 1
			} else if character == "}" {
				depth -= 1
				if depth == 0 { return String(source[source.index(after: declaration.upperBound)...index]) }
			}
			index = source.index(after: index)
		}
		throw PinError.missing("the closing brace of `\(name)`")
	}

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
			case .missing(let what): return "the source is missing \(what)"
			}
		}
	}
}
