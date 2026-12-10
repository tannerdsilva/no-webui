import Foundation
import Synchronization

/// dev-time guardrail for the string seam. the framework renders raw html
/// strings, so an undefined design-system class silently renders unstyled and
/// no test catches it. this validator answers "which classes on a rendered
/// document are not defined in the shipped sheet" so hosts can log or fail
/// while iterating.
public struct HTMLClassReport: Sendable {
	/// classes found on rendered elements but absent from the shared sheet,
	/// sorted and deduplicated. page-scoped classes passed via `extra` are
	/// treated as known and never appear here.
	public let undefined: [String]
}

/// the class-token validator: what the finished document emits versus what the
/// shipped sheet defines.
///
/// it stays a scan of the finished bytes, and that is a decision, not a
/// leftover. the typed-markup migration moved the island grant, the style
/// catalogs and the icon/design-system flags onto the render walk's
/// `DocumentManifest`, because those facts are known where they are written. a
/// class token is not one of them: what this reports on is exactly "what the
/// browser parsed", and a page reaches that through doors no arena sees — a raw
/// `UnsafeMarkup` body (the plain `body:` initializer, `Raw`), `HTMLDocument`
/// used directly, a `WebUIBlocks` page assembled from strings — plus the
/// classes the engine's own javascript writes at runtime (``engineClasses``),
/// which no swift render emits at all. `Raw` markup is one opaque
/// `trustedMarkup` node to the walk, so re-pointing this at the arena would
/// blind it to the typo'd class it exists to catch.
///
/// what consumes it, so it is not deleted as dead: `WebUIDocument.render`
/// calls ``report(html:extra:)`` when `checkClasses` is on;
/// ``orphanClasses(in:extra:defined:)`` is the inverse direction (sheet classes
/// no page emits) and cannot be answered by one walk; ``classes(in:)`` is the
/// public door a host builds its own reachability set from. the documented
/// surface is `Documentation/API.md`.
public enum HTMLClassValidator {
	/// called once per undefined class, in report order. nil (the default)
	/// silences validation entirely. hosts wire this to their logger or to a
	/// test assertion; the showcase hooks it in dev mode.
	public static var onUndefined: (@Sendable (String) -> Void)? {
		get { _hook.withLock { $0 } }
		set { _hook.withLock { $0 = newValue } }
	}

	private static let _hook = Mutex<(@Sendable (String) -> Void)?>(nil)
	private static let _defined = Mutex<Set<String>?>(nil)
	private static let _prefixes = Mutex<[String]>(["chart__"])

	/// class tokens only the client runtime writes (`className = …` in
	/// `webui-engine.js` and the lazy shims). no swift render can emit them, so:
	/// the orphan census must never call them orphans, and a page that prunes its
	/// sheet to its own markup must declare them anyway — the engine mounts its
	/// own DOM (the status chip, the upload tray, the drop indicator) and that DOM
	/// is styled by the same sheet.
	public static let engineClasses: Set<String> = [
		"engine-status",
		"engine-status--visible",
		"engine-status__dot",
		"engine-status__text",
		"upload-tray",
		"upload-tray__row",
		"upload-tray__name",
		"upload-tray__status",
		"upload-tray__cancel",
		"upload-tray__pause",
		"upload-tray__track",
		"upload-tray__bar",
		"webui-drop-line",
		"canva-collab__cursor",
		"canva-collab__cursor-label",
		"selected-text-reply-btn",
	]

	/// register a class-name prefix as framework-defined (the toolkit's own
	/// inline-styled families — e.g. `WebUIChart`'s `chart__*` marks, which
	/// carry their presentation in `style=` attributes rather than sheet
	/// rules). classes matching a registered prefix are never flagged. the
	/// chart prefix is pre-registered; hosts with other inline-styled
	/// families add their own once at startup.
	public static func registerKnownPrefix(_ prefix: String) {
		_prefixes.withLock { values in
			if !values.contains(prefix) { values.append(prefix) }
		}
	}

	/// every class selector the shipped sheet declares, parsed once and
	/// cached. a best-effort scan: class tokens in compound selectors
	/// (`div.card`) count; decimal-number dots (`1.5rem`) do not. passing an
	/// explicit `css` bypasses the cache (used by tests and page-scoped
	/// sheets) — only the default full-sheet parse is memoised.
	public static func definedClasses(css: String? = nil) -> Set<String> {
		let source = css ?? DesignSystemAssets.minifiedCss
		if css == nil, let cached = _defined.withLock({ $0 }) { return cached }
		let parsed = parseClasses(in: source)
		if css == nil { _defined.withLock { $0 = parsed } }
		return parsed
	}

	/// class tokens present on `class="..."` attributes in `html` that are
	/// neither in the shipped sheet, nor matching a registered prefix, nor in
	/// `extra` (page-scoped classes).
	public static func undefinedClasses(in html: String, extra: Set<String> = []) -> [String] {
		let known = definedClasses().union(extra)
		let prefixes = _prefixes.withLock { $0 }
		var unknown = Set<String>()
		for name in classTokens(in: html) {
			if known.contains(name) { continue }
			if prefixes.contains(where: { name.hasPrefix($0) }) { continue }
			unknown.insert(name)
		}
		return unknown.sorted()
	}

	/// class tokens the sheet defines that no supplied html emits — the inverse
	/// of `undefinedClasses(in:)`. the forward check catches "styled nothing";
	/// this one catches "styled but unreachable from any api". `extra` carries
	/// js-toggled and page-scoped names so they never read as orphans.
	///
	/// `defined` overrides the sheet the census measures. the default is the full
	/// shipped sheet; a caller auditing the pruned delivery passes
	/// ``WebUIDesignSystem/DesignSystemAssets/declaredCss`` and measures the
	/// reachable sheet instead.
	public static func orphanClasses(
		in htmls: [String], extra: Set<String> = [], defined: Set<String>? = nil
	) -> [String] {
		var emitted = Set<String>()
		for html in htmls { emitted.formUnion(classTokens(in: html)) }
		return (defined ?? definedClasses()).subtracting(emitted).subtracting(extra).sorted()
	}

	/// every class token on a `class="...` attribute in `html`. the public door
	/// onto the same scanner the validators use, so a page can declare its own
	/// reachability set without a second parser.
	public static func classes(in html: String) -> Set<String> {
		classTokens(in: html)
	}

	/// every class token appearing on a `class="..."` attribute in `html`.
	///
	/// a byte scanner, not `Swift Regex`: this runs over a whole rendered page
	/// (the showcase is ~166 KB), and the regex form cost ~42 ms per page — more
	/// than the page's own render. the scan below is a single pass with no
	/// backtracking and no per-match allocation beyond the token itself.
	private static func classTokens(in html: String) -> Set<String> {
		var tokens = Set<String>()
		let bytes = Array(html.utf8)
		let n = bytes.count
		// ascii codes
		let c: UInt8 = 0x63, l: UInt8 = 0x6C, a: UInt8 = 0x61, s: UInt8 = 0x73
		let eq: UInt8 = 0x3D, dq: UInt8 = 0x22, sq: UInt8 = 0x27
		var i = 0
		while i < n {
			guard bytes[i] == c else { i += 1; continue }
			// literal `class`
			guard i + 5 <= n, bytes[i + 1] == l, bytes[i + 2] == a,
				  bytes[i + 3] == s, bytes[i + 4] == s else { i += 1; continue }
			var j = i + 5
			while j < n, isASCIISpace(bytes[j]) { j += 1 }
			guard j < n, bytes[j] == eq else { i += 1; continue }
			j += 1
			while j < n, isASCIISpace(bytes[j]) { j += 1 }
			guard j < n, bytes[j] == dq || bytes[j] == sq else { i += 1; continue }
			let quote = bytes[j]
			j += 1
			let valueStart = j
			while j < n, bytes[j] != quote { j += 1 }
			// split the value on ascii whitespace
			var t = valueStart
			while t < j {
				while t < j, isASCIISpace(bytes[t]) { t += 1 }
				let tokenStart = t
				while t < j, !isASCIISpace(bytes[t]) { t += 1 }
				if t > tokenStart {
					tokens.insert(String(decoding: bytes[tokenStart..<t], as: UTF8.self))
				}
			}
			i = j
		}
		return tokens
	}

	private static func isASCIISpace(_ b: UInt8) -> Bool {
		b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C
	}

	/// run a report and route each undefined class through `onUndefined` once.
	/// returns the report for hosts that want to fail hard on it.
	@discardableResult
	public static func report(html: String, extra: Set<String> = []) -> HTMLClassReport {
		let report = HTMLClassReport(undefined: undefinedClasses(in: html, extra: extra))
		if let hook = onUndefined {
			for name in report.undefined { hook(name) }
		}
		return report
	}

	// a class token must not follow a digit (`1.5rem`) or another dot, and
	// must itself start with a letter or underscore — number literals can
	// never be classes. swift regex has no lookbehind, so check the preceding
	// byte on each `.token` candidate directly.
	private static func parseClasses(in css: String) -> Set<String> {
		let candidate = /\.([A-Za-z_][A-Za-z0-9_-]*)/
		let bytes = Array(css.utf8)
		var classes = Set<String>()
		for match in css.matches(of: candidate) {
			// the match range is a character index into `css`, so the utf8 view
			// index init does not fail for this input — but skip the candidate
			// rather than trap if a future pattern breaks that assumption.
			guard let lower = String.UTF8View.Index(match.range.lowerBound, within: css) else { continue }
			let pos = css.utf8.distance(from: css.utf8.startIndex, to: lower)
			if pos > 0 {
				let prev = bytes[pos - 1]
				if prev == 46 || (prev >= 48 && prev <= 57) { continue }
			}
			classes.insert(String(match.output.1))
		}
		return classes
	}
}
