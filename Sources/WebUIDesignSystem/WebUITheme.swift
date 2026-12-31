import WebUI

// MARK: - ThemeMode

/// The mode a theme renders in.
///
/// `.automatic` follows the system preference through a `prefers-color-scheme` media
/// pass rather than being a third palette — a theme declares at most two palettes and
/// `.automatic` decides which one the browser starts with.
///
/// Renamed from `ColorScheme` (2026-09, breaking per d15). Consumers name their own
/// scheme type `ColorScheme` in practice — arc's 27-scheme enum is called exactly that —
/// and the collision forced consumer code to avoid ever *naming* this type, relying on
/// inference (`WebUITheme(scheme: .dark)`). `ThemeMode` frees the name `ColorScheme` for
/// the thing every app actually calls that.
public enum ThemeMode: String, Sendable, Equatable, CaseIterable, Codable {
	case automatic
	case light
	case dark

	/// the css `color-scheme` value to emit, or `nil` for `.automatic` (nothing is
	/// declared and the browser follows the system).
	public var cssValue: String? {
		switch self {
		case .automatic: return nil
		case .light: return "light"
		case .dark: return "dark"
		}
	}
}

// MARK: - ThemeSheetCompression

/// How a theme sheet is compressed when rendered.
///
/// `.none` is the authored sheet, byte for byte — the 15.0.0 spelling, pinned by
/// `ThemeByteParityTests`. `.minified` is that same sheet through ``minifyCSS(_:)``.
/// `.lightDark` folds every light/dark token pair into one `:root` block with
/// `color-scheme: light dark` and `light-dark(<light>, <dark>)` values, then minifies;
/// a pair whose value carries a comma cannot sit inside a `light-dark()` argument, so
/// that pair falls back to an ordinary light declaration plus the dark media pass.
public enum ThemeSheetCompression: String, Sendable, Equatable, CaseIterable, Codable {
	/// the authored sheet, byte for byte.
	case none
	/// the authored sheet through ``minifyCSS(_:)``.
	case minified
	/// light/dark token pairs folded into `light-dark()` values, minified.
	case lightDark
}

// MARK: - ThemePalette

/// One mode's worth of theme values: overrides for the framework's `DesignToken`
/// vocabulary, plus custom properties the app invents for itself.
///
/// Both live here rather than on the theme because they are *per mode* — an app's
/// `--chat-bubble-bg` differs between light and dark exactly as `colorBg` does.
public struct ThemePalette: Sendable, Equatable, Codable {
	/// overrides for the framework's `:root` tokens (the `DesignToken` vocabulary
	/// generated from `design-system.css`). a value restyles every component that
	/// references that token.
	public var tokens: [DesignToken: String]
	/// overrides for custom properties the app invented (arbitrary `--name` keys).
	public var customTokens: [String: String]

	public init(tokens: [DesignToken: String] = [:], customTokens: [String: String] = [:]) {
		self.tokens = tokens
		self.customTokens = customTokens
	}

	/// no overrides. a palette that is `.empty` contributes no css.
	public static let empty = ThemePalette()

	public var isEmpty: Bool {
		tokens.isEmpty && customTokens.isEmpty
	}

	/// Layers `overrides` on top of `self`: the override wins, per key.
	public func overlaying(_ overrides: ThemePalette) -> ThemePalette {
		var mergedTokens = tokens
		for (key, value) in overrides.tokens { mergedTokens[key] = value }
		var mergedCustom = customTokens
		for (key, value) in overrides.customTokens { mergedCustom[key] = value }
		return ThemePalette(tokens: mergedTokens, customTokens: mergedCustom)
	}

	/// The declarations this palette contributes, streamed as css lines at
	/// `indent` two-space steps.
	///
	/// Sorted by css name so the emitted sheet is deterministic — an unsorted
	/// dictionary iteration is exactly how the same build produces different bytes on
	/// two runs, which defeats content-addressed caching and makes diffs useless.
	func writeDeclarations(indent: Int, into buffer: inout [UInt8]) {
		for token in tokens.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
			guard let value = tokens[token] else { continue }
			CSSLine.newline(indent: indent, into: &buffer)
			writeStatic("--", into: &buffer)
			buffer.append(contentsOf: token.rawValue.utf8)
			CSSLine.value(value, into: &buffer)
		}
		for key in customTokens.keys.sorted() {
			guard let value = customTokens[key] else { continue }
			CSSLine.newline(indent: indent, into: &buffer)
			buffer.append(contentsOf: key.utf8)
			CSSLine.value(value, into: &buffer)
		}
	}
}

// MARK: - ThemeScope

/// Where a theme's css lands.
///
/// `.root` is a single-theme page: the palette on `:root`, a media pass for the dark
/// override. `.attribute` is one theme inside a catalog: the same declarations, scoped to
/// `:root[data-scheme="<id>"][data-theme="…"]` so a page can ship every scheme at once and
/// let the client switch without a round trip.
///
/// `data-theme` keeps its **existing** meaning of *mode* (`light` / `dark` / `system`) —
/// the engine already flips exactly that attribute — and `data-scheme` names the theme. The
/// two axes are orthogonal, which is what lets one stylesheet carry 27 schemes × 2 modes.
public enum ThemeScope: Sendable, Equatable {
	case root
	case attribute(id: String)
}

// MARK: - TokenAlias

/// An app's own custom property, declared against the framework's token vocabulary.
///
/// An app that carries its own names — `--bg`, `--surface`, `--sidebar` — previously had to
/// hand-write a table mapping them onto tokens. That table is untyped on both sides, so a
/// mistyped token name survives to runtime and renders as a missing colour. Declaring the
/// mapping here makes the token a compile-time name (a typo is a missing enum case) and leaves
/// only the app's own property name as a string, which is the side the app owns.
///
/// It emits an **indirection**, not a value: `--bg: var(--color-bg)`. So a theme that overrides
/// the token updates every alias for free — including across modes, where the token resolves to
/// a different value, and including when the theme does not set the token at all (the var
/// resolves against the base sheet's `:root`).
public struct TokenAlias: Sendable, Equatable, Codable {
	/// the app's property name, e.g. `--bg`. kept verbatim, like a custom token.
	public let property: String
	/// the framework token it means.
	public let token: DesignToken

	public init(_ property: String, _ token: DesignToken) {
		self.property = property
		self.token = token
	}
}

// MARK: - WebUITheme

/// A theme: up to two palettes, a mode, and app-specific rules that layer on top of the
/// shipped design-system sheet.
///
/// Rendering appends the theme's css after the base sheet, so a later `:root`
/// declaration wins the cascade for every token the components resolve through `var(--…)`.
///
/// There is one theme type, not two. Identity (`themeID`/`themeLabel`/swatch) belongs to
/// the *provider* — see ``WebUIThemeProvider`` and ``ThemeCatalog`` — so a named theme is
/// still a `WebUITheme`, and an unnamed one is too.
public struct WebUITheme: Sendable, Equatable, Codable {
	/// What the theme looks like: the palette on `:root`.
	///
	/// Named for its role rather than its mode on purpose. A one-palette theme is the
	/// common case, and it has no "light" or "dark" identity — a dark-only theme puts its
	/// colours here and declares `defaultMode: .dark`. Calling this `light` would invite
	/// exactly the misreading that a dark theme's own colours are the light ones.
	public var palette: ThemePalette
	/// The override applied inside the `prefers-color-scheme: dark` pass. Empty means the
	/// theme renders the same in both modes.
	public var dark: ThemePalette
	/// the mode the document declares up front. `.automatic` (the default) emits nothing
	/// and lets the browser decide; the engine may still override it per client.
	public var defaultMode: ThemeMode
	/// app-specific component css, appended after all token overrides so it can both
	/// reference `var(--…)` tokens and set scoped ones.
	public var rules: [CSSRule]
	/// The app's own custom-property vocabulary, declared against the framework's tokens.
	///
	/// Theme-level rather than per-palette: the *mapping* is the same in every mode, and the
	/// indirection means the value follows the token. Emitted into every rule the theme
	/// contributes, so an alias exists in light, dark and scoped modes alike.
	public var aliases: [TokenAlias]

	/// the full form: a base palette plus an optional dark override.
	public init(
		palette: ThemePalette = .empty,
		dark: ThemePalette = .empty,
		defaultMode: ThemeMode = .automatic,
		rules: [CSSRule] = [],
		aliases: [TokenAlias] = []
	) {
		self.palette = palette
		self.dark = dark
		self.defaultMode = defaultMode
		self.rules = rules
		self.aliases = aliases
	}

	/// the one-palette form, which is the common case: `tokens`/`customTokens` become
	/// the base palette and the theme renders the same in both modes unless `dark` is
	/// also supplied.
	public init(
		tokens: [DesignToken: String] = [:],
		customTokens: [String: String] = [:],
		dark: ThemePalette = .empty,
		defaultMode: ThemeMode = .automatic,
		rules: [CSSRule] = [],
		aliases: [TokenAlias] = []
	) {
		self.init(
			palette: ThemePalette(tokens: tokens, customTokens: customTokens),
			dark: dark,
			defaultMode: defaultMode,
			rules: rules,
			aliases: aliases
		)
	}

	/// a theme from a ``DesignTheme`` type: the five axes folded into the base
	/// palette (``DesignTheme.resolvedPalette``), at the given mode.
	///
	/// a `.standard`-equivalent — no overrides on ``DefaultDesignTheme`` — keeps
	/// the emitted bytes identical to the unthemed document.
	public init(mode: ThemeMode = .automatic, theme: any DesignTheme.Type) {
		self.init(palette: theme.resolvedPalette, defaultMode: mode)
	}

	/// The default theme: no overrides, no mode, no rules. A document rendered with
	/// `.standard` is byte-identical to one rendered without a theme.
	public static let standard = WebUITheme()

	/// True when this theme contributes no css at all.
	public var isEmpty: Bool {
		palette.isEmpty && dark.isEmpty && rules.isEmpty && aliases.isEmpty
	}

	/// The alias declarations, in declaration order: `--bg: var(--color-bg)`.
	///
	/// Order matters only for duplicate properties; a later alias wins, which matches how the
	/// palettes sort and merge.
	private func writeAliasDeclarations(indent: Int, into buffer: inout [UInt8]) {
		for alias in aliases {
			CSSLine.newline(indent: indent, into: &buffer)
			buffer.append(contentsOf: alias.property.utf8)
			writeStatic(": var(--", into: &buffer)
			buffer.append(contentsOf: alias.token.rawValue.utf8)
			writeStatic(");", into: &buffer)
		}
	}

	/// Layers `overrides` on top of `self`: each palette merges (the override wins), a
	/// non-`.automatic` mode replaces, and rules append.
	///
	/// Used to apply a dynamic accent or a user preference over a static `@Theme`-declared
	/// theme.
	public func overlaying(_ overrides: WebUITheme) -> WebUITheme {
		// aliases merge by property name, the override winning — the same rule the palettes use.
		var mergedAliases = aliases
		for alias in overrides.aliases {
			if let index = mergedAliases.firstIndex(where: { $0.property == alias.property }) {
				mergedAliases[index] = alias
			} else {
				mergedAliases.append(alias)
			}
		}
		return WebUITheme(
			palette: palette.overlaying(overrides.palette),
			dark: dark.overlaying(overrides.dark),
			defaultMode: overrides.defaultMode == .automatic ? defaultMode : overrides.defaultMode,
			rules: rules + overrides.rules,
			aliases: mergedAliases
		)
	}

	/// True when the base palette contributes a `:root` block: a declared mode,
	/// a palette override, or an alias.
	private var hasBaseDeclarations: Bool {
		defaultMode.cssValue != nil || !palette.isEmpty || !aliases.isEmpty
	}

	/// The base block's declarations: `color-scheme`, the palette overrides, then
	/// the aliases.
	private func writeBaseDeclarations(indent: Int, into buffer: inout [UInt8]) {
		if let schemeValue = defaultMode.cssValue {
			CSSLine.newline(indent: indent, into: &buffer)
			writeStatic("color-scheme", into: &buffer)
			CSSLine.value(schemeValue, into: &buffer)
		}
		palette.writeDeclarations(indent: indent, into: &buffer)
		writeAliasDeclarations(indent: indent, into: &buffer)
	}

	/// The dark block's declarations: `color-scheme: dark`, the dark palette, then
	/// the aliases.
	private func writeDarkDeclarations(indent: Int, into buffer: inout [UInt8]) {
		CSSLine.newline(indent: indent, into: &buffer)
		writeStatic("color-scheme", into: &buffer)
		CSSLine.value("dark", into: &buffer)
		dark.writeDeclarations(indent: indent, into: &buffer)
		writeAliasDeclarations(indent: indent, into: &buffer)
	}

	/// Start a part of the sheet: a blank line separates it from the part before,
	/// and the first part starts at byte zero.
	private static func openPart(_ wrotePart: inout Bool, into buffer: inout [UInt8]) {
		if wrotePart { CSSLine.separator(into: &buffer) }
		wrotePart = true
	}

	/// Stream this theme's css into `buffer` — the door ``stylesheet(scope:)``
	/// projects, and the one a document assembly writes through.
	///
	/// the layout is the sheet builders' own, written byte by byte: a
	/// `selector {\n  property: value;\n}` block per rule, rules and parts
	/// separated by a blank line, and a media pass whose inner lines are
	/// indented one step. ``stylesheet(scope:)`` decodes this buffer once, so
	/// the two doors cannot drift.
	public func writeStylesheet(scope: ThemeScope = .root, into buffer: inout [UInt8]) {
		var wrotePart = false

		switch scope {
		case .root:
			if hasBaseDeclarations {
				Self.openPart(&wrotePart, into: &buffer)
				CSSLine.blockOpen(":root", into: &buffer)
				writeBaseDeclarations(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
			}
			if !dark.isEmpty {
				// the dark pass carries the palette override alone: the browser is already
				// in dark mode, so a `color-scheme` declaration here would restate what the
				// media query just said, and an alias already resolves on the base `:root`.
				Self.openPart(&wrotePart, into: &buffer)
				CSSLine.darkBlockOpen(into: &buffer)
				dark.writeDeclarations(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
				Self.openPart(&wrotePart, into: &buffer)
				CSSLine.mediaOpen("prefers-color-scheme: dark", into: &buffer)
				CSSLine.mediaDarkBlockOpen(into: &buffer)
				dark.writeDeclarations(indent: 2, into: &buffer)
				CSSLine.blockClose(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
			}

		case .attribute(let id):
			// the light and `system` selectors share the base palette: `system` is the
			// "follow the OS" choice, and the media pass below overrides it.
			if hasBaseDeclarations {
				Self.openPart(&wrotePart, into: &buffer)
				CSSLine.scopedBlockOpen(id, "light", into: &buffer)
				writeBaseDeclarations(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
				CSSLine.separator(into: &buffer)
				CSSLine.scopedBlockOpen(id, "system", into: &buffer)
				writeBaseDeclarations(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
			}
			if !dark.isEmpty {
				// a client that explicitly chose dark, and a client on `system` whose OS is
				// dark. both declare `color-scheme: dark` so the browser's own chrome follows.
				Self.openPart(&wrotePart, into: &buffer)
				CSSLine.scopedBlockOpen(id, "dark", into: &buffer)
				writeDarkDeclarations(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
				CSSLine.separator(into: &buffer)
				CSSLine.mediaOpen("prefers-color-scheme: dark", into: &buffer)
				CSSLine.newline(indent: 1, into: &buffer)
				CSSLine.scopedBlockOpen(id, "system", into: &buffer)
				writeDarkDeclarations(indent: 2, into: &buffer)
				CSSLine.blockClose(indent: 1, into: &buffer)
				CSSLine.blockClose(indent: 0, into: &buffer)
			}
		}

		// the app's own rules, read off their existing accessors: appended after
		// every token override, so a rule can reference and set the tokens alike.
		if !rules.isEmpty {
			Self.openPart(&wrotePart, into: &buffer)
			for (index, rule) in rules.enumerated() {
				if index > 0 { CSSLine.separator(into: &buffer) }
				CSSLine.blockOpen(rule.selector, into: &buffer)
				for declaration in rule.declarations {
					CSSLine.newline(indent: 1, into: &buffer)
					buffer.append(contentsOf: declaration.property.utf8)
					CSSLine.value(declaration.value, into: &buffer)
				}
				CSSLine.blockClose(indent: 0, into: &buffer)
			}
		}
	}

	/// The css this theme contributes.
	///
	/// Empty when the theme is `.standard`, so an unthemed document stays byte-identical.
	/// Declarations are sorted by css name, so the output is byte-stable across runs — which
	/// is what makes it safe to serve from a content-addressed url.
	///
	/// `compression` defaults to ``ThemeSheetCompression/none``, which is the authored
	/// sheet unchanged; see ``ThemeSheetCompression`` for the folded and minified forms.
	public func stylesheet(scope: ThemeScope = .root, compression: ThemeSheetCompression = .none) -> String {
		switch compression {
		case .none:
			var bytes: [UInt8] = []
			bytes.reserveCapacity(256)
			writeStylesheet(scope: scope, into: &bytes)
			return String(decoding: bytes, as: UTF8.self)
		case .minified:
			return minifyCSS(stylesheet(scope: scope, compression: .none))
		case .lightDark:
			return minifyCSS(lightDarkSheet(scope: scope))
		}
	}

	// MARK: light-dark folding

	/// whether a value can sit inside a `light-dark(<light>, <dark>)` argument: a
	/// top-level comma would split the function into more than two arguments.
	private static func canFoldInLightDark(_ value: String) -> Bool {
		!value.contains(",")
	}

	/// the base and dark-fallback declarations of the light/dark fold.
	///
	/// a token present in both palettes with comma-free values on both sides folds to
	/// `light-dark(light, dark)`; a one-sided token keeps its ordinary declaration; a
	/// pair one side of which carries a comma falls back to a light declaration in the
	/// base block and a dark declaration in the dark pass.
	private func foldedDeclarations() -> (base: [(name: String, value: String)], dark: [(name: String, value: String)]) {
		var base: [(name: String, value: String)] = []
		var darkFallback: [(name: String, value: String)] = []
		for token in Set(palette.tokens.keys).union(dark.tokens.keys).sorted(by: { $0.rawValue < $1.rawValue }) {
			let name = "--" + token.rawValue
			let lightValue = palette.tokens[token]
			let darkValue = dark.tokens[token]
			if let lightValue, let darkValue,
			   Self.canFoldInLightDark(lightValue), Self.canFoldInLightDark(darkValue) {
				base.append((name, "light-dark(\(lightValue),\(darkValue))"))
				continue
			}
			if let lightValue { base.append((name, lightValue)) }
			if let darkValue { darkFallback.append((name, darkValue)) }
		}
		for name in Set(palette.customTokens.keys).union(dark.customTokens.keys).sorted() {
			let lightValue = palette.customTokens[name]
			let darkValue = dark.customTokens[name]
			if let lightValue, let darkValue,
			   Self.canFoldInLightDark(lightValue), Self.canFoldInLightDark(darkValue) {
				base.append((name, "light-dark(\(lightValue),\(darkValue))"))
				continue
			}
			if let lightValue { base.append((name, lightValue)) }
			if let darkValue { darkFallback.append((name, darkValue)) }
		}
		for alias in aliases {
			base.append((alias.property, "var(--\(alias.token.rawValue))"))
		}
		return (base, darkFallback)
	}

	/// `property:value;` for one declaration inside a hand-built block.
	private static func declarationText(_ name: String, _ value: String) -> String {
		name + ":" + value + ";"
	}

	/// the rules part of a light-dark sheet, minified by the caller.
	private func lightDarkRulesText() -> String {
		var text = ""
		for rule in rules {
			text += rule.selector + "{"
			for declaration in rule.declarations {
				text += Self.declarationText(declaration.property, declaration.value)
			}
			text += "}"
		}
		return text
	}

	/// the `.lightDark` sheet: token pairs folded into `light-dark()` values, then
	/// minified — the caller's `minifyCSS` pass strips the whitespace and comments.
	private func lightDarkSheet(scope: ThemeScope) -> String {
		let folded = foldedDeclarations()
		let baseText = folded.base.map { Self.declarationText($0.name, $0.value) }.joined()
		let darkText = folded.dark.map { Self.declarationText($0.name, $0.value) }.joined()
		var text = ""

		switch scope {
		case .root:
			let hasBase = !baseText.isEmpty || defaultMode.cssValue != nil || !dark.isEmpty
			if hasBase {
				text += ":root{color-scheme:light dark;\(baseText)}"
			}
			if !folded.dark.isEmpty {
				text += "@media (prefers-color-scheme: dark){:root:not([data-theme=\"light\"]){\(darkText)}}"
			}
		case .attribute(let id):
			let selectorPrefix = ":root[data-scheme=\"\(id)\"]"
			let hasBase = !baseText.isEmpty || defaultMode.cssValue != nil || !dark.isEmpty
			if hasBase {
				text += "\(selectorPrefix)[data-theme=\"light\"]{color-scheme:light;\(baseText)}"
				text += "\(selectorPrefix)[data-theme=\"system\"]{color-scheme:light dark;\(baseText)}"
			}
			if !dark.isEmpty {
				text += "\(selectorPrefix)[data-theme=\"dark\"]{color-scheme:dark;\(baseText)\(darkText)}"
				text += "@media (prefers-color-scheme: dark){\(selectorPrefix)[data-theme=\"system\"]{color-scheme:dark;\(baseText)\(darkText)}}"
			}
		}

		if !rules.isEmpty {
			text += lightDarkRulesText()
		}
		return text
	}
}

// MARK: - WebUIThemeProvider

/// A type that provides a `WebUITheme`.
///
/// `@Theme` generates the conformance from the type's `static let` members; hand-written
/// conformers can add conformance directly, and the default yields `.standard` so an
/// unthemed type conforms for free.
public protocol WebUIThemeProvider {
	/// stable identity for a named theme.
	///
	/// the engine persists this string, a picker keys on it, and a serialized catalog
	/// uses it as the lookup key — so it must be stable across builds and unique within
	/// a catalog. defaults to the type's own name, which is unique by construction.
	///
	/// Declare it explicitly only when the type name is a poor identifier (a nested or
	/// generated type, or a name chosen before the theme was).
	static var themeID: String { get }
	/// what a picker shows next to the swatch. defaults to `themeID`.
	static var themeLabel: String { get }
	/// the picker's swatch: an accent first, then up to two companion dots — the same
	/// shape a colour-scheme grid uses. empty means "no swatch, show the label only".
	static var themeSwatch: [String] { get }
	/// the theme this provider contributes.
	static var theme: WebUITheme { get }
}

extension WebUIThemeProvider {
	/// the identity default: the type's own name. unique by construction, and stable as
	/// long as the type is not renamed.
	public static var themeID: String { String(describing: Self.self) }
	public static var themeLabel: String { themeID }
	public static var themeSwatch: [String] { [] }
	/// the lifeline default: an empty theme. a type that conforms without providing its
	/// own `theme` renders exactly like the unthemed document.
	public static var theme: WebUITheme { .standard }
}

// MARK: - ThemeCatalog

/// An ordered set of themes a page offers.
///
/// The catalog is the *data* a picker renders from — id, label and swatch per entry — so
/// no consumer hand-writes the list, and `ThemeCatalogTests` can assert its integrity
/// (unique ids, a default that is actually a member) instead of trusting it.
///
/// `all` is ordered: it is the order a picker shows, and the first entry is what a page
/// falls back to when nothing is persisted.
public protocol ThemeCatalog {
	/// every theme this catalog offers, in picker order.
	static var all: [any WebUIThemeProvider.Type] { get }
	/// the theme used when no choice is stored. must be a member of ``all``.
	static var defaultTheme: any WebUIThemeProvider.Type { get }
}

/// One catalog entry as **data**: what a picker shows and what the engine ships.
///
/// The catalog is expressed as providers (types), but everything downstream wants values —
/// a picker wants (id, label, swatch), the engine wants to serialize a list, and a page
/// wants the resolved `WebUITheme`. Metatypes are the wrong currency for all three: a
/// *stored* `static let` of `[any WebUIThemeProvider.Type]` is not `Sendable`, which Swift 6
/// rejects as global mutable state. Converting once, here, keeps conformers writing the
/// ergonomic `[Foo.self, Bar.self]` list while everything else handles `Sendable` data.
public struct ThemeEntry: Sendable, Equatable, Codable {
	/// the stable id a client persists and `theme(for:)` resolves.
	public let id: String
	/// what a picker shows.
	public let label: String
	/// the swatch: an accent first, then up to two companion dots. empty = label only.
	public let swatch: [String]
	/// the resolved theme.
	public let theme: WebUITheme

	public init(id: String, label: String, swatch: [String] = [], theme: WebUITheme) {
		self.id = id
		self.label = label
		self.swatch = swatch
		self.theme = theme
	}

	/// the entry for a provider.
	public init(_ provider: any WebUIThemeProvider.Type) {
		self.init(
			id: provider.themeID,
			label: provider.themeLabel,
			swatch: provider.themeSwatch,
			theme: provider.theme
		)
	}
}

extension ThemeCatalog {
	/// The catalog as `Sendable` data, in picker order.
	///
	/// Conformers expose `all` as a **computed** property (`static var all: [...] { [...] }`)
	/// — a stored one trips Swift 6's global-mutable-state check, because an existential
	/// metatype is not `Sendable`. Computing it costs an array literal per access and keeps
	/// the declaration ergonomic.
	public static var entries: [ThemeEntry] {
		all.map(ThemeEntry.init)
	}

	/// The whole catalog as one scoped stylesheet, in catalog order.
	///
	/// This is the artefact a host serves (content-addressed — it only changes when a theme
	/// does) so a page ships every scheme once and switching costs no round trip and no
	/// re-render.
	///
	/// the entries stream into one buffer and it is decoded once; a theme that
	/// contributes nothing adds neither bytes nor a separator, which is the
	/// `filter { !$0.isEmpty }` this door has always applied.
	public static func stylesheet() -> String {
		var bytes: [UInt8] = []
		for entry in entries {
			let start = bytes.count
			entry.theme.writeStylesheet(scope: .attribute(id: entry.id), into: &bytes)
			guard bytes.count > start else { continue }
			if start > 0 { bytes.insert(contentsOf: [0x0A, 0x0A], at: start) }
		}
		return String(decoding: bytes, as: UTF8.self)
	}

	/// The theme for a stored id, or the default's.
	///
	/// The engine resolves a persisted choice through this, so an id from a previous build
	/// — a scheme since renamed or deleted — degrades to the default rather than to a
	/// broken page.
	public static func theme(for id: String) -> WebUITheme {
		all.first { $0.themeID == id }?.theme ?? defaultTheme.theme
	}
}

// MARK: - CSSWritable

extension WebUITheme: CSSWritable {
	/// the theme as a css value: the `.root` scope, which is the sheet a page
	/// renders inline. the scoped door is ``writeStylesheet(scope:into:)``.
	public func writeCSS(into buffer: inout [UInt8]) {
		writeStylesheet(scope: .root, into: &buffer)
	}

	/// the fold is over the canonical (`.root`) sheet's bytes, so two themes
	/// that write the same css hash the same. `CSSRule` carries string
	/// declarations rather than a hashable value, so the rendered sheet is the
	/// only spelling both sides can read.
	public func hash(into hasher: inout Hasher) {
		hasher.combine(stylesheet(scope: .root))
	}
}

// MARK: - CSSLine

/// The byte layout every stylesheet in the framework renders, written directly:
///
/// - a new line is `\n` + `indent` two-space steps;
/// - a block opener writes its own line but no leading newline, because the
///   first block of a sheet starts at byte zero — the caller separates parts;
/// - a block closer owns its leading newline, because it always follows a
///   declaration line that ended in `;`.
///
/// ``WebUITheme/writeStylesheet(scope:into:)`` emits through these, so the
/// streamed bytes and the string door are one implementation rather than two
/// that agree by inspection.
private enum CSSLine {
	/// `\n` + `indent` two-space steps: the start of a new line.
	@inline(__always)
	static func newline(indent: Int, into buffer: inout [UInt8]) {
		buffer.append(0x0A)
		for _ in 0..<indent { writeStatic("  ", into: &buffer) }
	}

	/// `: value;` — the rest of a declaration line.
	@inline(__always)
	static func value(_ value: String, into buffer: inout [UInt8]) {
		writeStatic(": ", into: &buffer)
		buffer.append(contentsOf: value.utf8)
		writeStatic(";", into: &buffer)
	}

	/// a blank line between two parts (or two rules) of a sheet.
	@inline(__always)
	static func separator(into buffer: inout [UInt8]) {
		writeStatic("\n\n", into: &buffer)
	}

	/// `selector {` — the caller has just started the line, so this owns no
	/// indentation and no leading newline.
	@inline(__always)
	static func blockOpen(_ selector: String, into buffer: inout [UInt8]) {
		buffer.append(contentsOf: selector.utf8)
		writeStatic(" {", into: &buffer)
	}

	/// `:root[data-theme="dark"] {`, no leading newline (the caller opened the line).
	@inline(__always)
	static func darkBlockOpen(into buffer: inout [UInt8]) {
		writeStatic(":root[data-theme=\"dark\"] {", into: &buffer)
	}

	/// `:root:not([data-theme="light"]) {` on its own line at indent 1.
	@inline(__always)
	static func mediaDarkBlockOpen(into buffer: inout [UInt8]) {
		newline(indent: 1, into: &buffer)
		writeStatic(":root:not([data-theme=\"light\"]) {", into: &buffer)
	}

	/// `:root[data-scheme="…"][data-theme="…"] {`, on the caller's new line.
	@inline(__always)
	static func scopedBlockOpen(_ id: String, _ mode: StaticString, into buffer: inout [UInt8]) {
		writeStatic(":root[data-scheme=\"", into: &buffer)
		buffer.append(contentsOf: id.utf8)
		writeStatic("\"][data-theme=\"", into: &buffer)
		writeStatic(mode, into: &buffer)
		writeStatic("\"] {", into: &buffer)
	}

	/// `@media (condition) {`, with the condition parenthesised exactly once.
	@inline(__always)
	static func mediaOpen(_ condition: StaticString, into buffer: inout [UInt8]) {
		writeStatic("@media (", into: &buffer)
		writeStatic(condition, into: &buffer)
		writeStatic(") {", into: &buffer)
	}

	/// `}` on its own line, at `indent` — a block's or a media pass's close.
	@inline(__always)
	static func blockClose(indent: Int, into buffer: inout [UInt8]) {
		newline(indent: indent, into: &buffer)
		writeStatic("}", into: &buffer)
	}
}
