import Synchronization
import WebUI

/// design-system assets derived from the embedded working files.
public enum DesignSystemAssets {
	/// `design-system.css` + the layout rules, minified once — the exact bytes
	/// a page inlines today, now served on `/__assets/css` so browsers (and
	/// the offline shell) can cache them. the reference servers serve this on
	/// their `/__assets/css` endpoint instead of the raw working file, which
	/// carries designer comments (the first law: shipped web assets are
	/// comment-free) and roughly 6% more bytes on a constrained link.
	///
	/// this is the FULL sheet — the fallback. a page that declares its classes
	/// links a pruned shard instead (see ``stylesheetURL(declaring:)``) and never
	/// transfers a rule it cannot reach.
	public static let minifiedCss: String = WebUIAssets.cssMinified

	/// sha-256 (lowercase hex) of the minified sheet — the content address for
	/// the immutable css route. hashed with the framework's own `SHA256` (not
	/// `CryptoKit`, which does not exist on linux).
	public static let cssSHA256: String = SHA256.hex(Array(minifiedCss.utf8))

	/// the content-addressed stylesheet url of the FULL sheet:
	/// `/__assets/css.<sha256>`. this is what a page that declares nothing links.
	public static let stylesheetURL: String = "/__assets/css.\(cssSHA256)"

	// MARK: - sheets

	/// one servable stylesheet: the pruned bytes for a page scope, or the full
	/// sheet. `gzip`/`brotli` are the build-time variants — `nil` for a sheet a
	/// page declared at render time, because the runtime compresses nothing (the
	/// framework's compression is a build step by design).
	public struct Sheet: Sendable, Equatable {
		/// the content address that rides the url.
		public let tag: String
		/// the page scope that selected it, or `full` for the fallback sheet.
		public let name: String
		public let css: String
		public let gzip: [UInt8]?
		public let brotli: [UInt8]?

		public init(name: String, css: String, gzip: [UInt8]?, brotli: [UInt8]?) {
			self.name = name
			self.css = css
			self.gzip = gzip
			self.brotli = brotli
			self.tag = SHA256.hex(Array(css.utf8))
		}

		public var url: String { "/__assets/css.\(tag)" }
	}

	/// the full sheet as a servable variant.
	public static let fullSheet = Sheet(
		name: "full",
		css: minifiedCss,
		gzip: WebUIAssets.cssGzip,
		brotli: WebUIAssets.cssBrotli
	)

	/// the build-time page shards (`designer/assets/page-scopes.txt`), one per
	/// shipped page scope, each compressed at build time.
	public static let shards: [Sheet] = WebUIAssets.cssShards.map { shard in
		Sheet(name: shard.name, css: shard.css, gzip: shard.gzip, brotli: shard.brotli)
	}

	/// every sheet a server can answer with: the full sheet, the build shards,
	/// and any sheet a page declared at render time. keyed by content address.
	private static let registry = Mutex<[String: Sheet]?>(nil)

	/// render-time declarations, memoised by the declared class set: a page that
	/// declares the same classes on every request (the common case) pays one
	/// prune for the life of the process, not one per render.
	private static let declaredSheets = Mutex<[String: Sheet]>([:])

	private static func registered() -> [String: Sheet] {
		registry.withLock { table in
			if table == nil {
				var seed: [String: Sheet] = [fullSheet.tag: fullSheet]
				for shard in shards { seed[shard.tag] = shard }
				table = seed
			}
			return table ?? [:]
		}
	}

	/// the sheet a `/__assets/css.<tag>` request names, or nil when the tag was
	/// never declared here (the server then falls back to the full sheet, so an
	/// old url keeps working).
	public static func sheet(tag: String) -> Sheet? {
		registered()[tag]
	}

	/// the url of the build-time shard named `scope`, or the full sheet's url when
	/// no such scope was declared — never nil: a page that names a scope the build
	/// did not produce must still render, styled.
	@available(*, deprecated, message: "name the page scope by its `PageScope` case — a raw scope name falls back to the full sheet instead of failing the build")
	public static func stylesheetURL(for scope: String) -> String {
		shardURL(for: scope)
	}

	/// the shard lookup both `stylesheetURL(for:)` doors forward into: the scope
	/// name is already resolved.
	private static func shardURL(for scope: String) -> String {
		guard let shard = shards.first(where: { $0.name == scope }) else { return stylesheetURL }
		return shard.url
	}

	/// the url of the build-time shard a typed page scope names, or the full
	/// sheet's url when the build did not produce that scope — never nil, for the
	/// same reason the string door never returns nil.
	///
	/// this is the typed door: a page names ``PageScope`` instead of spelling its
	/// name, so a scope the build does not know is a compile error rather than a
	/// silent fallback to the full sheet.
	public static func stylesheetURL(for scope: PageScope) -> String {
		shardURL(for: scope.name)
	}

	/// declare the classes a page uses and get the pruned sheet's url.
	///
	/// this is the page's half of the reachability contract: the document says
	/// what it renders, the pruner keeps exactly the rules that can match, and
	/// the sheet is registered under its own content address so the server can
	/// answer it without compressing or pruning per request. the first page with
	/// a given class set pays one prune (~10 ms for the full sheet); every later
	/// one is a dictionary hit.
	///
	/// an empty declaration prunes to the structural rules only (layers, tokens,
	/// element selectors) — that is the honest answer for a page with no classes,
	/// not a reason to ship the whole sheet.
	public static func stylesheetURL(declaring classes: Set<String>) -> String {
		// the engine's own DOM is styled by the same sheet, so its class
		// vocabulary is part of every declaration — a pruned sheet that dropped
		// `.engine-status` would unstyle the status chip the runtime mounts.
		let used = classes.union(HTMLClassValidator.engineClasses)
		guard !used.isEmpty else { return stylesheetURL }
		let key = SHA256.hex(Array(used.sorted().joined(separator: " ").utf8))
		if let cached = declaredSheets.withLock({ $0[key] }) { return cached.url }
		let outcome = CSSRulePruner.pruning(minifiedCss, usedClasses: used)
		let sheet = Sheet(name: "declared", css: outcome.css, gzip: nil, brotli: nil)
		declaredSheets.withLock { $0[key] = sheet }
		// seed first: a page may declare before any route has been served, and the
		// build's own shards must already be in the table when it does.
		_ = registered()
		registry.withLock { table in
			table?[sheet.tag] = sheet
		}
		return sheet.url
	}

	/// declare from a rendered page: every class the markup carries is used.
	public static func stylesheetURL(declaringClassesIn markup: String) -> String {
		stylesheetURL(declaring: HTMLClassValidator.classes(in: markup))
	}

	// MARK: - the declared sheet (what pruned pages actually ship)

	/// the union of every declared scope, pruned once: the sheet whose rules a
	/// declared page can reach. this is the census the orphan ratchet measures —
	/// a class this sheet defines but no page emits is a class shipped for
	/// nothing, which is exactly what the ratchet is for.
	public static let declaredCss: String = {
		var union = Set<String>()
		for shard in WebUIAssets.cssShards { union.formUnion(shard.classes) }
		guard !union.isEmpty else { return minifiedCss }
		return CSSRulePruner.pruning(minifiedCss, usedClasses: union).css
	}()

	/// eagerly initialise the hoisted sheets so the one-time minify cost
	/// (~10 ms) never lands inside a request handler. servers call this once
	/// at startup.
	public static func prewarm() {
		_ = minifiedCss
		_ = cssSHA256
		_ = WebUIDocument.minifiedDesignStyles
		_ = declaredCss
		_ = registered()
	}
}
