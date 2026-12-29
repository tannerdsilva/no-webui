import Foundation
import Testing
import WebUIWire

// hardening red R06 — style-literal-css-vocab
//
// at bb63333 the typed css vocabulary stops short of what a style author writes:
//
// - `StyleDecl.raw(_:_:)` returns `StyleDecl?` (`StyleDecl.swift:1007`), so one raw
//   row makes a style literal `[StyleDecl?]`; `Style.init(_:)` takes `[StyleDecl]`
//   (`Style.swift:421`) and every author pays a trailing `.compactMap { $0 }`.
// - `HTMLBuffer.finish()` is `package` (`HTMLBuffer.swift:600`): a consumer outside
//   the package can write into the public buffer and never read the html back out.
// - `CSSProperty` carries 21 cases (`CSSProperty.swift:10-31`), so properties the
//   framework's own factories already emit (`box-shadow`, `flex-wrap`, `min-width`,
//   `min-height`, `white-space`, `line-height`, `padding-top`, `margin-bottom`) and
//   the ones with no factory at all (`border-color`, `text-transform`,
//   `letter-spacing`, `box-sizing`, `grid-template-columns`) answer `.custom(...)`
//   and push authors to `.raw(.custom(...))`.
//
// the first two checks exercise the base API at run time; the declaration pins read
// the frozen sources because a door that does not exist yet cannot be called. they
// go green when `raw` is total and the vocabulary/factories land (Wave 1 I06) and
// `finish()` becomes public (Wave 1 I04).

@Suite("HardeningRedR06Tests")
struct HardeningRedR06Tests {

	// MARK: - source pins

	private static func source(_ relativePath: String) -> String? {
		let url = FrozenSurface.packageRoot().appendingPathComponent(relativePath)
		return try? String(contentsOf: url, encoding: .utf8)
	}

	/// the split `StyleDecl` source group concatenated in sorted order.
	private static func styleDeclSource() -> String? {
		let names = [
			"StyleDecl+Composites.swift",
			"StyleDecl+Embedded.swift",
			"StyleDecl+Factories.swift",
			"StyleDecl+Vocabularies.swift",
			"StyleDecl.swift",
		]
		var parts: [String] = []
		for name in names {
			guard let part = source("Sources/WebUIWire/\(name)") else { return nil }
			parts.append(part)
		}
		return parts.joined(separator: "\n")
	}

	// whitespace-free form, so a declaration matches however it is wrapped or indented.
	private static func unspaced(_ text: String) -> String {
		text.filter { !$0.isWhitespace }
	}

	private static func isCustom(_ property: CSSProperty) -> Bool {
		if case .custom = property { return true }
		return false
	}

	// MARK: - checks

	// the authored raw door is total: `StyleDecl.raw(_:_:)` hands back a declaration,
	// not an optional. observed at run time as the metatype of the returned value; the
	// call compiles against the base `StyleDecl?` signature too.
	@Test("StyleDecl.raw returns a declaration, not an optional")
	func rawIsTotal() {
		let declaration = StyleDecl.raw(.custom("letter-spacing"), "0.08em")
		#expect(
			type(of: declaration) == StyleDecl.self,
			"StyleDecl.raw returned \(type(of: declaration)); an optional raw row turns a Style literal into [StyleDecl?] and forces every author to write .compactMap { $0 } around it"
		)
	}

	// every declaration the base factory set already emits must answer a named
	// `CSSProperty` case that is truthful by emitted bytes. at base these fall through
	// to `.custom(property)` because the enum names 21 properties only.
	@Test("every typed declaration answers a named CSSProperty, not .custom")
	func cssPropertyNamesEveryEmittedProperty() {
		let declarations: [(property: String, declaration: StyleDecl)] = [
			("box-shadow", .shadow(.sm)),
			("flex-wrap", .flexWrap(.wrap)),
			("min-width", .minWidth(.px(10))),
			("min-height", .minHeight(.px(10))),
			("white-space", .whiteSpace(.nowrap)),
			("line-height", .lineHeight(1.4)),
			("padding-top", .padding(.top, Space(4))),
			("margin-bottom", .margin(.bottom, Space(4))),
		]
		var unnamed: [String] = []
		for entry in declarations {
			#expect(
				entry.declaration.names(entry.declaration.cssProperty),
				"the declaration for \(entry.property) answers .\(entry.declaration.cssProperty.rawValue), which is not the property it emits"
			)
			if Self.isCustom(entry.declaration.cssProperty) {
				unnamed.append(entry.property)
			}
		}
		#expect(
			unnamed.isEmpty,
			"CSSProperty cannot name these emitted properties, so they answer .custom(...) and authors spell them as .raw(.custom(...)): \(unnamed)"
		)
	}

	// a published render target whose string door is `package` cannot be used by a
	// consumer: the buffer is public, every write door is public, and the html never
	// comes back out. `finish()` is declared at `HTMLBuffer.swift:600`.
	@Test("HTMLBuffer.finish() is a public door")
	func htmlBufferFinishIsPublic() {
		guard let source = Self.source("Sources/WebUIWire/HTMLBuffer.swift") else {
			Issue.record("could not read Sources/WebUIWire/HTMLBuffer.swift")
			return
		}
		guard let line = source.components(separatedBy: "\n").first(where: { $0.contains("func finish()") }) else {
			Issue.record("HTMLBuffer.swift declares no finish() at all")
			return
		}
		let declaration = line.trimmingCharacters(in: CharacterSet.whitespaces)
		#expect(
			declaration.hasPrefix("public func finish()"),
			"HTMLBuffer.finish() is not public — found `\(declaration)`; a consumer outside the package can write into a public HTMLBuffer and never read the html back out"
		)
	}

	// the properties with no typed door at base keep authors in `.raw(.custom(...))`.
	// C5 adds the factories (`C5-ratified.md` §3.2.3) and the property cases (§3.2.1);
	// the pins read the sources because the new doors cannot be called before they exist.
	@Test("the vocabulary carries the missing typed factories and property cases")
	func vocabularyCarriesTheMissingDoors() {
		guard let styleDecl = Self.styleDeclSource() else {
			Issue.record("could not read the Sources/WebUIWire/StyleDecl*.swift group")
			return
		}
		guard let cssProperty = Self.source("Sources/WebUIWire/CSSProperty.swift") else {
			Issue.record("could not read Sources/WebUIWire/CSSProperty.swift")
			return
		}
		let factories = [
			"func borderColor(",
			"func textTransform(",
			"func letterSpacing(",
			"func boxSizing(",
			"func gridTemplateColumns(",
			"func margin(_ edge: Edge, _ length: CSSLength)",
			"func padding(_ edge: Edge, _ length: CSSLength)",
		]
		let styleDeclBytes = Self.unspaced(styleDecl)
		let missingFactories = factories.filter { !styleDeclBytes.contains(Self.unspaced($0)) }
		#expect(
			missingFactories.isEmpty,
			"StyleDecl carries no typed factory for: \(missingFactories); those properties can only be spelled .raw(.custom(...))"
		)

		let propertyCases = ["case borderColor", "case textTransform", "case letterSpacing", "case boxSizing"]
		let cssPropertyBytes = Self.unspaced(cssProperty)
		let missingCases = propertyCases.filter { !cssPropertyBytes.contains(Self.unspaced($0)) }
		#expect(
			missingCases.isEmpty,
			"CSSProperty carries no case for: \(missingCases); the closed enum falls back to .custom(...) for them"
		)
	}
}
