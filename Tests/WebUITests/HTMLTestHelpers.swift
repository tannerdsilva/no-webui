import Foundation
import Testing

// MARK: - strict-mode availability guards
//
// `WEBUI_STRICT_TESTS=1` turns every availability guard into "run the test": a missing
// artifact or manifest then fails the guarded test loudly (the body's `#require` or throwing
// `IslandsManifest.load` names what is absent) instead of silently skipping the suite. the
// WebUIBuildTests target declares the same three helpers in `AssetToolHarness.swift` — the
// two test targets are separate modules, so the small surface is duplicated here.

/// whether this run forbids availability skips.
var strictTestsEnabled: Bool { ProcessInfo.processInfo.environment["WEBUI_STRICT_TESTS"] == "1" }

/// strict mode runs the guarded test unconditionally; otherwise the availability predicate decides.
func strictTestGuard(_ available: @autoclosure () -> Bool) -> Bool {
	strictTestsEnabled || available()
}

/// the note a guard reports when its subject is absent; strict mode names the mode that forbade the skip.
func strictGuardNote(_ note: String) -> Comment {
	if strictTestsEnabled {
		return "\(note) — WEBUI_STRICT_TESTS=1 forbids skipping this test"
	}
	return "\(note)"
}

// MARK: - HTML Structural Validation Helpers

/// count occurrences of a substring
func count(_ str: String, _ substr: String) -> Int {
	str.components(separatedBy: substr).count - 1
}

/// extract all tags from HTML
func extractTags(_ html: String) -> [String] {
	var tags: [String] = []
	var i = html.startIndex
	let rawTextTags: Set<String> = ["script", "style"]

	while i < html.endIndex {
		if html[i] == "<" {
			let rest = html[i...]
			guard let close = rest.firstIndex(of: ">") else { break }
			let tagContent = String(rest[..<close].dropFirst())

			// skip comments, doctype, processing instructions
			if tagContent.hasPrefix("!") || tagContent.hasPrefix("?") {
				i = html.index(after: close)
				continue
			}

			// determine if this is a closing tag
			let isClosing = tagContent.hasPrefix("/")
			// self-closing tags (<path/>, <polygon/>, <img/>, …) are
			// balanced by construction — never push them onto the stack.
			let isSelfClosing = tagContent.hasSuffix("/")
			let nameStart = isClosing ? tagContent.index(after: tagContent.startIndex) : tagContent.startIndex
			let tagName = String(tagContent[nameStart...]
				.prefix(while: { !$0.isWhitespace && $0 != "/" && $0 != ">" }))

			if !tagName.isEmpty, !isSelfClosing {
				tags.append(isClosing ? "/\(tagName)" : String(tagName))

				// if this is an opening raw-text tag (script, style),
				// skip ahead to the closing tag to avoid parsing
				// < and > characters inside the content
				if !isClosing && rawTextTags.contains(tagName.lowercased()) {
					let afterOpen = html.index(after: close)
					if let closeTagStart = html[afterOpen...].firstRange(of: "</\(tagName)") {
						if let closeTagEnd = html[closeTagStart.upperBound...].firstIndex(of: ">") {
							i = html.index(after: closeTagEnd)
							tags.append("/\(tagName.lowercased())")
							continue
						}
					}
				}
			}

			i = html.index(after: close)
			continue
		}
		i = html.index(after: i)
	}
	return tags
}

/// validate tag balance — every opening tag has a matching closing tag
func validateTagBalance(_ html: String, sourceLocation: SourceLocation = #_sourceLocation) -> Bool {
	let tags = extractTags(html)
	var stack: [String] = []
	var history: [String] = []
	let voidElements: Set<String> = ["br", "hr", "img", "input", "meta", "link", "area", "base", "col", "embed", "source", "track", "wbr"]

	for tag in tags {
		history.append(tag)
		if history.count > 12 {
			history.removeFirst()
		}
		if tag.hasPrefix("/") {
			let closeTag = String(tag.dropFirst())
			if stack.last == closeTag {
				stack.removeLast()
			} else {
				print("validateTagBalance: closing </\(closeTag)> does not match <\(stack.last ?? "nothing")> — recent tags: \(history)")
				return false
			}
		} else if !voidElements.contains(tag) {
			stack.append(tag)
		}
	}
	if !stack.isEmpty {
		print("validateTagBalance: unclosed at end: \(stack) — recent tags: \(history)")
	}
	return stack.isEmpty
}
