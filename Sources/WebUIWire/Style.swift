// the type-tagged css value vocabulary and the one declared-style value type.
//
// `StyleValue` is what makes a custom property typed: `StyleVar<Space>` can
// only be set from a `Space`, so a length written into a colour's slot does
// not compile. `Style` is the other half — a flat, depth-1 list of declarations
// plus its scoped branches, addressed by a hash of its own canonical css bytes.

// MARK: - StyleValue

/// a typed css value that can travel across dom inheritance through ``StyleVar``.
///
/// conformance is the claim that the type has exactly one canonical css spelling:
/// ``cssText``. a value with two spellings (`red` and `#f00`) would give one
/// property two names, and a `StyleVar` written under one and read under the
/// other would silently miss.
public protocol StyleValue: Sendable, Hashable {
	/// the canonical css text for this value.
	var cssText: String { get }
}

// MARK: - SheetClassToken

/// a class token a stylesheet actually declares. a raw string never conforms.
///
/// the wire leaf cannot see the design system's generated `SheetClass` (that
/// would be a plugin cycle) and cannot box an existential in a selector, so this
/// protocol is the seam: `ControlClass` here and the generated `SheetClass` there
/// both conform, and ``SelectorTarget`` stores the resolved `String` it hands over.
public protocol SheetClassToken: Sendable, Hashable {
	/// the class token exactly as the sheet spells it, without the leading dot.
	var cssClass: String { get }
}

/// a sheet class whose word a caller supplies rather than a catalog naming it.
///
/// this is the carrier for a type that lives BELOW the design system (core
/// `Menu`, core `Drawer`) and therefore cannot spell `SheetClass.…`: the design
/// system hands the word down as a value, and the emitting door stays
/// `.sheetClass(...)`. that distinction is load-bearing — `.sheetClass` marks
/// `DocumentManifest.usesDesignSystem` by construction, while `.class` only
/// marks a token the wire leaf's own `ControlClass` census knows, which no
/// sheet component name is.
public struct SheetClassText: SheetClassToken {
	public let cssClass: String

	public init(_ cssClass: String) {
		self.cssClass = cssClass
	}
}

// MARK: - StyleValue conformances

extension CSSLength: StyleValue {}

extension Space: StyleValue {}

extension ColorToken: StyleValue {
	/// `var(--color-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

extension RadiusToken: StyleValue {
	/// `var(--radius-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

/// the sheet's elevation scale: the four `--shadow-*` steps it defines.
public enum ShadowToken: String, Sendable, Hashable, CaseIterable {
	case sm = "shadow-sm"
	case md = "shadow-md"
	case lg = "shadow-lg"
	case xl = "shadow-xl"

	/// `--shadow-…`.
	public var cssVariable: String { "--\(rawValue)" }
}

extension ShadowToken: StyleValue {
	/// `var(--shadow-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

/// the sheet's type scale, as the `--font-size-*` steps it defines.
public enum FontSizeToken: String, Sendable, Hashable, CaseIterable {
	case xxs = "font-size-2xs"
	case xs = "font-size-xs"
	case sm = "font-size-sm"
	case md = "font-size-md"
	case base = "font-size-base"
	case lg = "font-size-lg"
	case xl = "font-size-xl"
	case xxl = "font-size-2xl"
	case xxxl = "font-size-3xl"
	case huge = "font-size-4xl"
	case display = "font-size-5xl"

	/// `--font-size-…`.
	public var cssVariable: String { "--\(rawValue)" }
}

extension FontSizeToken: StyleValue {
	/// `var(--font-size-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

/// the sheet's weight scale, as the `--font-weight-*` steps it defines.
public enum FontWeightToken: String, Sendable, Hashable, CaseIterable {
	case normal = "font-weight-normal"
	case medium = "font-weight-medium"
	case semibold = "font-weight-semibold"
	case bold = "font-weight-bold"

	/// `--font-weight-…`.
	public var cssVariable: String { "--\(rawValue)" }
}

extension FontWeightToken: StyleValue {
	/// `var(--font-weight-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

/// the sheet's font faces, as the `--font-*` families it defines.
public enum FontFamilyToken: String, Sendable, Hashable, CaseIterable {
	case sans = "font-sans"
	case mono = "font-mono"
	case display = "font-display"

	/// `--font-…`.
	public var cssVariable: String { "--\(rawValue)" }
}

extension FontFamilyToken: StyleValue {
	/// `var(--font-…)`.
	public var cssText: String { "var(\(cssVariable))" }
}

// MARK: - the tokens' byte sinks

extension ShadowToken: CSSWritable {
	/// `var(--shadow-…)`.
	public func writeCSS(into buffer: inout [UInt8]) { writeTokenVariable(rawValue, into: &buffer) }
}

extension FontSizeToken: CSSWritable {
	/// `var(--font-size-…)`.
	public func writeCSS(into buffer: inout [UInt8]) { writeTokenVariable(rawValue, into: &buffer) }
}

extension FontWeightToken: CSSWritable {
	/// `var(--font-weight-…)`.
	public func writeCSS(into buffer: inout [UInt8]) { writeTokenVariable(rawValue, into: &buffer) }
}

extension FontFamilyToken: CSSWritable {
	/// `var(--font-…)`.
	public func writeCSS(into buffer: inout [UInt8]) { writeTokenVariable(rawValue, into: &buffer) }
}

// MARK: - StyleState

/// the pseudo-class a ``StyleRuleBranch/state(_:)`` branch rides.
///
/// closed on purpose: a selector the sheet never styles is a rule that ships
/// bytes and matches nothing.
public enum StyleState: String, Sendable, Hashable, CaseIterable {
	case hover
	case focus
	case focusWithin = "focus-within"
	case focusVisible = "focus-visible"
	case active
	case disabled
	case checked
	case invalid
	case placeholderShown = "placeholder-shown"
	case firstChild = "first-child"
	case lastChild = "last-child"
}

// MARK: - layout vocabularies

/// the css `appearance` values the framework emits.
public enum AppearanceValue: String, Sendable, Hashable, CaseIterable {
	/// `none` — strip the platform control chrome.
	case none
	/// `auto` — the platform default.
	case auto
	/// `textfield`.
	case textfield
	/// `menulist-button`.
	case menulistButton = "menulist-button"
}

/// the css `color-scheme` values the framework emits.
public enum ColorSchemeValue: String, Sendable, Hashable, CaseIterable {
	/// `normal` — the element follows the user agent's scheme.
	case normal
	/// `light`.
	case light
	/// `dark`.
	case dark
	/// `light dark` — both, chosen by the user agent.
	case lightDark = "light dark"
}

/// one css grid line placement: the value `grid-column` and `grid-row` take.
///
/// a line is an integer, a `span <n>`, the two-line `start / end` form
/// (`1 / -1` spans every track) or `auto`.
public enum GridLineValue: Sendable, Hashable {
	/// `auto`.
	case auto
	/// `<line>`.
	case line(Int)
	/// `span <n>`.
	case span(Int)
	/// `<start> / <end>`.
	case lines(start: Int, end: Int)
}

extension AppearanceValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension ColorSchemeValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) { buffer.append(contentsOf: rawValue.utf8) }
}

extension GridLineValue: CSSWritable {
	public func writeCSS(into buffer: inout [UInt8]) {
		switch self {
			case .auto:
				writeStatic("auto", into: &buffer)
			case .line(let value):
				writeCSSInt(value, into: &buffer)
			case .span(let value):
				writeStatic("span ", into: &buffer)
				writeCSSInt(value, into: &buffer)
			case .lines(let start, let end):
				writeCSSInt(start, into: &buffer)
				writeStatic(" / ", into: &buffer)
				writeCSSInt(end, into: &buffer)
		}
	}
}

// MARK: - AttributeSelector

/// one attribute selector, as the presence test or the operator and value.
///
/// the value is stored only for the operators that read one, so
/// `[disabled]` cannot be built with a value no browser would compare.
public struct AttributeSelector: Sendable, Hashable {
	/// how the attribute is compared.
	public enum Match: String, Sendable, Hashable, CaseIterable {
		/// `[attr]` — the attribute is present.
		case present = ""
		/// `[attr=value]`.
		case equals = "="
		/// `[attr~=value]` — one whitespace-separated word matches.
		case includes = "~="
		/// `[attr^=value]`.
		case prefix = "^="
		/// `[attr$=value]`.
		case suffix = "$="
		/// `[attr*=value]`.
		case substring = "*="
		/// `[attr|=value]` — the value or a `value-` prefix.
		case dashMatch = "|="
	}

	/// the attribute name, without brackets.
	public let name: String
	/// the comparison operator.
	public let match: Match
	/// the compared value; empty for ``Match/present``.
	public let value: String

	private init(name: String, match: Match, value: String) {
		self.name = name
		self.match = match
		self.value = value
	}

	/// `[name]` — the attribute is present.
	public static func present(_ name: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .present, value: "")
	}

	/// `[name=value]`.
	public static func equals(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .equals, value: value)
	}

	/// `[name~=value]`.
	public static func includes(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .includes, value: value)
	}

	/// `[name^=value]`.
	public static func prefix(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .prefix, value: value)
	}

	/// `[name$=value]`.
	public static func suffix(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .suffix, value: value)
	}

	/// `[name*=value]`.
	public static func substring(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .substring, value: value)
	}

	/// `[name|=value]`.
	public static func dashMatch(_ name: String, _ value: String) -> AttributeSelector {
		AttributeSelector(name: name, match: .dashMatch, value: value)
	}

	/// the selector text, brackets included.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeSelector(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the selector text, brackets included.
	func writeSelector(into buffer: inout [UInt8]) {
		buffer.append(UInt8(ascii: "["))
		buffer.append(contentsOf: name.utf8)
		// the presence test carries no operator and no value: `[disabled]`.
		if match != .present {
			buffer.append(contentsOf: match.rawValue.utf8)
			buffer.append(contentsOf: value.utf8)
		}
		buffer.append(UInt8(ascii: "]"))
	}
}

// MARK: - SelectorTarget

/// what a ``StyleRuleBranch`` selects, as a value rather than a string.
///
/// `some SheetClassToken` appears only as a factory parameter: the case stores
/// the resolved token, so a selector in an array (or on an arena root) is a plain
/// value with no existential box, no witness table and no heap box beyond its
/// payload's own storage.
public enum SelectorTarget: Sendable, Hashable {
	/// `*`.
	case any
	/// an element name.
	case tag(Tag)
	/// another declared style, selected by its token: `.w-<8 base36>`.
	case style(Style)
	/// a class token a sheet declares: `.<token>`.
	case sheet(String)
	/// an attribute selector.
	case attribute(AttributeSelector)

	/// a class token a sheet declares, resolved to its stored spelling.
	public static func sheet(_ token: some SheetClassToken) -> SelectorTarget {
		.sheet(token.cssClass)
	}

	/// the selector text this target renders.
	public var cssText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(32)
		writeSelector(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the selector text this target renders.
	public func writeSelector(into buffer: inout [UInt8]) {
		switch self {
		case .any:
			buffer.append(UInt8(ascii: "*"))
		case .tag(let tag):
			buffer.append(contentsOf: tag.rawValue.utf8)
		case .style(let style):
			buffer.append(UInt8(ascii: "."))
			style.token.writeBytes(into: &buffer)
		case .sheet(let token):
			buffer.append(UInt8(ascii: "."))
			buffer.append(contentsOf: token.utf8)
		case .attribute(let selector):
			selector.writeSelector(into: &buffer)
		}
	}
}

// MARK: - MediaQuery

/// one media query, as a typed value.
///
/// the branch's string door cannot check a breakpoint: `"(max-width: 48rem)"`
/// written by hand is a string no compiler reads, and `(max-width 48rem)` — a
/// query the browser silently drops — is one typo away. the factories below
/// render the one spelling each condition has, so a breakpoint is a
/// ``CSSLength`` and a query typed by hand still produces the same bytes.
public struct MediaQuery: Sendable, Hashable {
	/// the canonical query text, without the `@media` marker.
	public let cssText: String

	private init(text: String) { self.cssText = text }

	/// `(max-width: <length>)` — a viewport at most this wide.
	public static func maxWidth(_ length: CSSLength) -> MediaQuery {
		MediaQuery(text: "(max-width: \(length.cssText))")
	}

	/// `(min-width: <length>)` — a viewport at least this wide.
	public static func minWidth(_ length: CSSLength) -> MediaQuery {
		MediaQuery(text: "(min-width: \(length.cssText))")
	}

	/// `(prefers-color-scheme: dark)`.
	public static let prefersColorSchemeDark = MediaQuery(text: "(prefers-color-scheme: dark)")

	/// `(prefers-reduced-motion: reduce)`.
	public static let prefersReducedMotion = MediaQuery(text: "(prefers-reduced-motion: reduce)")

	/// two conditions joined with `and`: `(min-width: 30rem) and (max-width: 48rem)`.
	public static func and(_ lhs: MediaQuery, _ rhs: MediaQuery) -> MediaQuery {
		MediaQuery(text: lhs.cssText + " and " + rhs.cssText)
	}
}

// MARK: - StyleRuleBranch

/// one scoped branch a style's declarations ride, beyond the bare class rule.
///
/// the branch is a value, not a rendered string: this slice stores and hashes it,
/// and the compiler that turns it into css is a later slice. ``canonicalText`` is
/// the one spelling the hash folds, so two branches that render the same selector
/// cannot hash differently.
public enum StyleRuleBranch: Sendable, Hashable {
	/// the style's own element in a pseudo-class: `&:hover`.
	case state(StyleState)
	/// a direct child: `& > <target>`.
	case child(SelectorTarget)
	/// a descendant: `& <target>`.
	case descendant(SelectorTarget)
	/// a media query: `@media <query>`. the string door, for a query the typed
	/// ``MediaQuery`` factories do not name.
	case media(String)
	/// a container query: `@container <query>`.
	case container(String)
	/// a branch carrying its OWN declarations: the media-only override.
	///
	/// every other branch re-emits the style's own declaration list under its
	/// selector, so `@media` could only restate what already applies at every
	/// width and a responsive override that changes one value was not
	/// expressible. this case scopes a declaration list instead: the base rule
	/// ships the style's declarations and the branch ships only the delta, so
	/// one `Style` carries the desktop frame and its phone gutter.
	indirect case scoped(_ scope: StyleRuleBranch, declarations: [StyleDecl])

	/// the branch's canonical text, marker included.
	///
	/// the marker is part of the bytes so a `.child(x)` branch and a
	/// `.descendant(x)` branch cannot collide in a style token.
	public var canonicalText: String {
		var bytes: [UInt8] = []
		bytes.reserveCapacity(48)
		writeSelector(into: &bytes)
		return String(decoding: bytes, as: UTF8.self)
	}

	/// append the branch's canonical text, marker included.
	///
	/// one emitter: ``canonicalText`` is this byte pass decoded, so the folded
	/// text and the emitted text cannot drift.
	func writeSelector(into buffer: inout [UInt8]) {
		switch self {
		case .state(let state):
			buffer.append(UInt8(ascii: ":"))
			buffer.append(contentsOf: state.rawValue.utf8)
		case .child(let target):
			buffer.append(UInt8(ascii: ">"))
			target.writeSelector(into: &buffer)
		case .descendant(let target):
			buffer.append(UInt8(ascii: " "))
			target.writeSelector(into: &buffer)
		case .media(let query):
			writeStatic("@media ", into: &buffer)
			buffer.append(contentsOf: query.utf8)
		case .container(let query):
			writeStatic("@container ", into: &buffer)
			buffer.append(contentsOf: query.utf8)
		case .scoped(let scope, let declarations):
			// the declarations fold into the hash: two overrides that differ
			// only in a value would otherwise mint one token, and the compiler
			// would dedupe the second rule away.
			scope.writeSelector(into: &buffer)
			buffer.append(UInt8(ascii: "{"))
			for declaration in declarations {
				declaration.writeProperty(into: &buffer)
				buffer.append(UInt8(ascii: ":"))
				declaration.writeValue(into: &buffer)
				buffer.append(UInt8(ascii: ";"))
			}
			buffer.append(UInt8(ascii: "}"))
		}
	}
}

extension StyleRuleBranch {
	/// a typed media query: `@media <query>`.
	///
	/// forwards to the string case with the query's canonical text, so a branch
	/// built from a ``MediaQuery`` and one built from the same text are the same
	/// value and fold to the same style token.
	public static func media(_ query: MediaQuery) -> StyleRuleBranch {
		.media(query.cssText)
	}
}

// MARK: - Style

/// one declared style: its declarations, its scoped branches, and the opaque
/// class token derived from both.
///
/// the token folds the canonical css bytes of the content — `property`, `:`,
/// `value`, `;` per declaration, then each branch's marker and selector text — so
/// two `Style` values built from the same content in a different order of *call*
/// sites still agree, and two different contents do not.
public struct Style: Sendable, Hashable {
	/// the class token this style's rule is addressed by.
	public let token: StyleToken
	/// the declarations, in emit order.
	public let declarations: [StyleDecl]
	/// the scoped branches, in emit order.
	public let branches: [StyleRuleBranch]

	/// one style from its declarations and branches.
	public init(_ declarations: [StyleDecl], branches: [StyleRuleBranch] = []) {
		self.declarations = declarations
		self.branches = branches
		var hash = StyleHash()
		// the token is the content hash: four terminated segments per declaration,
		// then one per branch, folded from the declaration's own bytes. no `String`
		// is built on the way, and the stream is the one the string fold produced.
		var scratch: [UInt8] = []
		scratch.reserveCapacity(48)
		for declaration in declarations {
			declaration.writeHash(into: &hash)
		}
		for branch in branches {
			scratch.removeAll(keepingCapacity: true)
			branch.writeSelector(into: &scratch)
			hash.combine(scratch, terminator: 0xff)
		}
		self.token = StyleToken(hash: hash.state)
	}

	// MARK: overriding

	/// this style with `declaration` replacing the declaration that names the
	/// same property, **in place**.
	///
	/// in place is the point: a declaration's position is part of the cascade a
	/// reader reasons about (`display` before `flex-direction`, a shorthand before
	/// the longhand that overrides it), so an override keeps the slot the original
	/// held instead of moving to the end. a property the style does not declare
	/// yet is appended — which is where css would have put it.
	public func overriding(_ declaration: StyleDecl) -> Style {
		var updated = declarations
		if let index = updated.firstIndex(where: { $0.namesSameProperty(as: declaration) }) {
			updated[index] = declaration
		} else {
			updated.append(declaration)
		}
		return Style(updated, branches: branches)
	}

	/// the declaration that names `property`, or `nil` when this style sets none.
	///
	/// the key is the css property, so a reader asks for the property it means and
	/// gets the typed declaration back without scanning projections.
	public subscript(property property: CSSProperty) -> StyleDecl? {
		declarations.first { $0.names(property) }
	}

	// MARK: merging and shrinking

	/// this style merged with `other`: every declaration of `other` replaces the
	/// same-property declaration of this style **in place** (the slot rule
	/// ``overriding(_:)`` uses) and a property this style does not declare is
	/// appended; branches append in order, a repeated branch once.
	///
	/// the result is built through the ordinary initializer, so its token is the
	/// content hash of the merged bytes — merging the same two styles always
	/// folds to the same token, and two merges with the same content agree.
	public func merged(with other: Style) -> Style {
		var mergedDeclarations = declarations
		for declaration in other.declarations {
			if let index = mergedDeclarations.firstIndex(where: { $0.namesSameProperty(as: declaration) }) {
				mergedDeclarations[index] = declaration
			} else {
				mergedDeclarations.append(declaration)
			}
		}
		var mergedBranches = branches
		for branch in other.branches where !mergedBranches.contains(branch) {
			mergedBranches.append(branch)
		}
		return Style(mergedDeclarations, branches: mergedBranches)
	}

	/// the shrink-safe form of this style: every declaration shadowed by a later
	/// declaration of the **same property** is dropped, because css never applies
	/// an earlier declaration once a later one names the same property — removing
	/// the loser changes no element's computed style. the surviving declarations
	/// keep their authored order and the branches are untouched.
	///
	/// a shorthand/longhand pair (`padding` then `padding-left`) names different
	/// properties and is left alone, so the shrink never changes the cascade.
	/// the result is a plain ``Style``, so its token is the deterministic content
	/// hash of the surviving declarations.
	public var shrinkSafe: Style {
		var lastIndexByProperty: [[UInt8]: Int] = [:]
		for (index, declaration) in declarations.enumerated() {
			var key: [UInt8] = []
			key.reserveCapacity(24)
			declaration.writeProperty(into: &key)
			lastIndexByProperty[key] = index
		}
		var kept: [StyleDecl] = []
		kept.reserveCapacity(declarations.count)
		for (index, declaration) in declarations.enumerated() {
			var key: [UInt8] = []
			key.reserveCapacity(24)
			declaration.writeProperty(into: &key)
			if lastIndexByProperty[key] == index { kept.append(declaration) }
		}
		return Style(kept, branches: branches)
	}
}
