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
	///
	/// the two kinds of pruned shard therefore ship compressed differently, both
	/// by design: a build-time `PageScope` shard (``shards``, from
	/// `WebUIAssets.cssShards`) carries `gzip`/`brotli` baked at build time and
	/// ships pre-compressed; a dynamic `.automatic` shard a page declares at
	/// render time keeps `gzip: nil, brotli: nil` — the zero-runtime-compressor
	/// invariant pinned by `ContentEncodingTests` — and production Pi 5
	/// deployments compress those dynamic shards at Caddy on the way out.
	/// nothing here compresses on the request path.
	public struct Sheet: Sendable, Equatable {
		/// the content address that rides the url.
		public let tag: String
		/// the page scope that selected it, or `full` for the fallback sheet.
		public let name: String
		public let css: String
		public let gzip: [UInt8]?
		public let brotli: [UInt8]?
		/// the class vocabulary this sheet's rules style — for a pruned shard its
		/// selector classes, for the full sheet the whole one. derived once at
		/// construction from `css` by the pruner's selector extractor, so the
		/// set and the bytes can never drift. the server-side shard guard tests
		/// a fragment's classes against this set and prepends ``fallbackURL``
		/// once on a miss.
		public let classes: Set<String>
		/// the content-addressed url of the FULL sheet — the fallback a guard
		/// links when a fragment names a class this sheet cannot style.
		public let fallbackURL: String

		public init(name: String, css: String, gzip: [UInt8]?, brotli: [UInt8]?) {
			self.name = name
			self.css = css
			self.gzip = gzip
			self.brotli = brotli
			self.tag = SHA256.hex(Array(css.utf8))
			self.classes = CSSRulePruner.classNames(in: css)
			self.fallbackURL = DesignSystemAssets.stylesheetURL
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
	/// and the declared sheets live in the bounded memo. keyed by content
	/// address. a declared shard that ages out of the memo leaves this table
	/// too, so the registry is bounded alongside the memo it serves; the
	/// built-in ``fullSheet`` and ``shards`` are pinned here and never evicted.
	private static let registry = Mutex<[String: Sheet]?>(nil)

	/// one memoised declaration: the pruned sheet and the recency tick that
	/// orders it for LRU eviction (the smallest tick is the oldest).
	private struct DeclaredEntry: Sendable {
		let sheet: Sheet
		var tick: UInt64
	}

	/// the bounded declared-sheet memo: declaration key -> entry plus the
	/// monotonic tick that orders entries by last use. one lock moves the
	/// entries, the tick and the bound together.
	private struct DeclaredMemo: Sendable {
		var entries: [String: DeclaredEntry] = [:]
		var lastTick: UInt64 = 0

		mutating func touch() -> UInt64 {
			lastTick &+= 1
			return lastTick
		}

		/// the memoised sheet for `key`, marking it most recently used.
		mutating func lookup(_ key: String) -> Sheet? {
			guard var entry = entries[key] else { return nil }
			entry.tick = touch()
			entries[key] = entry
			return entry.sheet
		}
	}

	/// render-time declarations, memoised by the declared class set: a page that
	/// declares the same classes on every request (the common case) pays one
	/// prune for the life of the process, not one per render.
	private static let declaredSheets = Mutex<DeclaredMemo>(DeclaredMemo())

	/// the default bound on ``declaredSheets``: the memo keeps at most this many
	/// declared shards.
	static let defaultMaxDeclaredSheets = 64

	/// the live bound on the declared-sheet memo. a process that renders many
	/// distinct declarations must not grow without limit — every entry pins a
	/// pruned sheet and a registry entry — so admitting a declaration past this
	/// bound evicts the least-recently-used declared entry from the memo, the
	/// registry and ``prunes``. `fullSheet` and the build ``shards`` are pinned
	/// and never evicted; an evicted tag answers nil from ``sheet(tag:)`` and
	/// the server falls back to the full sheet.
	private static let declaredSheetLimit = Mutex<Int>(defaultMaxDeclaredSheets)

	/// the live declared-sheet memo bound (``defaultMaxDeclaredSheets`` unless a
	/// test overrode it).
	static func maxDeclaredSheets() -> Int { declaredSheetLimit.withLock { $0 } }

	/// override the declared-sheet memo bound for a test; the eviction pass runs
	/// on the next admission, so lowering the bound takes effect there. always
	/// restore ``defaultMaxDeclaredSheets`` when the test ends.
	static func setMaxDeclaredSheetsForTesting(_ limit: Int) {
		declaredSheetLimit.withLock { $0 = max(1, limit) }
	}

	/// how many declared shards are live in the bounded memo — an observation
	/// door for the bound, internal so tests can read it without a public door.
	static func declaredSheetCount() -> Int { declaredSheets.withLock { $0.entries.count } }

	/// how many sheets the registry holds right now, pinned and declared — the
	/// observation door for the registry side of the bound.
	static func registeredSheetCount() -> Int { registry.withLock { $0?.count ?? 0 } }

	/// how many prunes the declared-sheet memo has performed, per declaration
	/// key. a diagnostic for the memoisation contract: a steady page pays one
	/// prune, not one per render. internal so tests can observe it without a
	/// public door.
	private static let prunes = Mutex<[String: Int]>([:])

	/// the framework's literal-emitted classes with no first-paint witness: a
	/// table row's selected/expanded state, the zero-row and pushed
	/// `empty-state` family (its icon slot, title and message children), its
	/// `fill-slot` icon slot, the `icon` element class, the typing indicator,
	/// the validation message, the accordion's conditional appearances and the
	/// whole `inline-edit` cycle (it mounts in a fragment branch). a first paint
	/// cannot declare them, so the
	/// declared-sheet prune unions this set into every used set — a page that
	/// links a shard can style every state the framework mounts later and the
	/// shard guard ships no full-sheet fallback when the state appears.
	///
	/// internal, not a public door; the canonical table lives in the wire leaf
	/// (``CSSRulePruner/runtimeFlatClasses``) so the build-time page shards use
	/// the same derivation. every name resolves in ``fullSheet``'s class
	/// vocabulary (pinned by `StyleShardingTests`), or the union would carry a
	/// class no shard can ever style.
	///
	/// the families that DO have a first-paint witness are keyed instead:
	/// ``runtimeFamilyClasses`` pays only when the page declared the component.
	static let runtimeStateClasses: Set<String> = CSSRulePruner.runtimeFlatClasses

	/// runtime-state families keyed on the component class the page declares: a
	/// page pays only for the component it renders.
	///
	/// the key is a witness class the component renders on its first paint, so
	/// the family is added only when the declaration carries that witness:
	/// - `table` (or `table__row`): the table's row state, detail and empty-row
	///   classes — `.table tbody tr.tr--selected`, `.table__detail`,
	///   `.table__empty` — which a row-select/expand/re-render applies after the
	///   first paint. the sibling tokens the table's state/row selectors name
	///   (`table__expand-icon`, `table__expand`, `table__expand-btn`,
	///   `table__expand-col`, `table__select`, `table__select-col`,
	///   `table__detail-row`, `table__detail-label`, `table__empty-icon`,
	///   `table__empty-title`, `table__empty-message`) ride the family too: a rule
	///   like `.tr--expanded .table__expand-icon` is kept only when every class
	///   its selector names is reachable, so without them the `tr--expanded` rule
	///   would be pruned away, and a table's zero-row or detail branch rendered in
	///   a fragment would miss.
	/// - `avatar-stack`: the overlapping avatar roster `WebUIAvatarStack` renders
	///   (an initially empty stack fills later), including the presence dots.
	/// - every other resting stem (`button`, `badge`, `chart`, `stat`, `wizard`,
	///   `card`, `ring`, `tree`, …): the literal-emitted variant/state classes
	///   of that stem a later prop or fragment can apply, so a page declaring the
	///   component's resting class gets 0 miss for the state class. a class the
	///   framework never emits (`.card__title`) is never pulled, so the family
	///   pull is not the old BEM stem closure.
	///
	/// the canonical table lives in the wire leaf
	/// (``CSSRulePruner/runtimeFamilies``); every token resolves in ``fullSheet``'s
	/// class vocabulary (pinned by
	/// `StyleShardingTests.runtimeFamilyClassesAreFullSheetClasses`).
	static let runtimeFamilyClasses: [String: Set<String>] = CSSRulePruner.runtimeFamilies

	/// the keyed runtime families whose witness class the declaration carries.
	static func runtimeFamilyClasses(for classes: Set<String>) -> Set<String> {
		CSSRulePruner.runtimeFamilyClasses(for: classes)
	}

	/// the one derivation every declared-sheet path uses: the declared classes,
	/// the engine's vocabulary, the flat ``runtimeStateClasses`` and the keyed
	/// ``runtimeFamilyClasses`` whose witness is declared.
	///
	/// `declarationKey(forUsed:)`, `stylesheetURL(declaring:)` and the
	/// `WebUIDocument.styleSharding(_:declaring:)` door all reach the used set
	/// through this function, so the memo key and the pruned bytes can never
	/// disagree about what a declaration means.
	static func usedClasses(declaring classes: Set<String>) -> Set<String> {
		CSSRulePruner.runtimeUsedClasses(declaring: classes)
			.union(HTMLClassValidator.engineClasses)
	}

	/// the typed `declaring:` overload: a sequence of generated ``SheetClass``
	/// tokens resolves to the same used set as the string form.
	static func usedClasses<C: Sequence>(declaring classes: C) -> Set<String> where C.Element: SheetClassToken {
		usedClasses(declaring: Set(classes.map(\.cssClass)))
	}

	/// the memo key for a used class set (the engine's vocabulary,
	/// ``runtimeStateClasses`` and any keyed ``runtimeFamilyClasses`` included):
	/// sorted and hashed, so two pages that declare the same classes share one
	/// prune regardless of declaration order. takes the used set the caller
	/// already derived, so a declaration pays one ``usedClasses(declaring:)``
	/// pass and one set union, not two.
	private static func declarationKey(forUsed used: Set<String>) -> String? {
		guard !used.isEmpty else { return nil }
		return SHA256.hex(Array(used.sorted().joined(separator: " ").utf8))
	}

	/// how many prunes the memo performed for `classes`. a test door onto the
	/// memoisation contract — never increments.
	static func declaredPruneCount(for classes: Set<String>) -> Int {
		guard let key = declarationKey(forUsed: usedClasses(declaring: classes)) else { return 0 }
		return prunes.withLock { $0[key] ?? 0 }
	}

	/// seed the registry with the pinned sheets (the full sheet and the
	/// build-time shards) on first touch. call with the registry lock held.
	private static func seedRegistry(_ table: inout [String: Sheet]?) {
		guard table == nil else { return }
		var seed: [String: Sheet] = [fullSheet.tag: fullSheet]
		for shard in shards { seed[shard.tag] = shard }
		table = seed
	}

	/// the sheet a `/__assets/css.<tag>` request names, or nil when the tag was
	/// never declared here or has aged out of the bounded declared-sheet memo
	/// (the server then falls back to the full sheet, so an old url keeps
	/// working). the lookup runs under the registry lock — no copy of the sheet
	/// table rides out of it on every request.
	public static func sheet(tag: String) -> Sheet? {
		registry.withLock { table in
			seedRegistry(&table)
			return table?[tag]
		}
	}

	/// the shard lookup the typed `stylesheetURL(for:)` door forwards into: the
	/// scope name is already resolved.
	private static func shardURL(for scope: String) -> String {
		guard let shard = shards.first(where: { $0.name == scope }) else { return stylesheetURL }
		return shard.url
	}

	/// the url of the build-time shard a typed page scope names, or the full
	/// sheet's url when the build did not produce that scope — never nil: a page
	/// that names a scope the build did not produce must still render, styled.
	///
	/// this is the typed door: a page names ``PageScope`` instead of spelling its
	/// name, so a scope the build does not know is a compile error rather than a
	/// silent fallback to the full sheet.
	public static func stylesheetURL(for scope: PageScope) -> String {
		shardURL(for: scope.name)
	}

	/// declare the classes a page uses with the generated ``SheetClass``
	/// vocabulary (`[SheetClass.modal, SheetClass.modalHeader]`,
	/// `Set<SheetClass>`, …): the typed `declaring:` door. forwards to the string
	/// form — same used classes, same memo key, same pruned bytes.
	public static func stylesheetURL<C: Sequence>(declaring classes: C) -> String where C.Element: SheetClassToken {
		stylesheetURL(declaring: Set(classes.map(\.cssClass)))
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
	/// the memo is bounded (``defaultMaxDeclaredSheets``, 64 by default): a
	/// declaration admitted past the bound evicts the least-recently-used
	/// declared shard from the memo and the registry, and its tag then answers
	/// nil from ``sheet(tag:)`` — a stale link falls back to the full sheet
	/// rather than the process growing without limit.
	///
	/// an empty declaration still prunes: the used set is the declared classes
	/// plus the engine's vocabulary plus ``runtimeStateClasses``, so the sheet
	/// keeps the structural rules (layers, tokens, element selectors), the
	/// engine's own classes and the framework's runtime-state classes — the
	/// honest answer for a page with no classes of its own, not a reason to
	/// ship the whole sheet. a declaration that names a resting witness (`table`,
	/// `avatar-stack`, `button`, `badge`, `chart`, …) also carries that family's
	/// state and variant classes.
	public static func stylesheetURL(declaring classes: Set<String>) -> String {
		// the engine's own DOM is styled by the same sheet, so its class
		// vocabulary is part of every declaration — a pruned sheet that dropped
		// `.engine-status` would unstyle the status chip the runtime mounts.
		// the framework's runtime-state classes join for the same reason: a
		// table row's `tr--selected`, a typing indicator or a validation message
		// is applied after the first render, so the first paint's declaration
		// cannot carry it. the keyed families join only when their witness is
		// declared. one derivation function feeds the memo key and the prune,
		// and it runs once per declaration.
		let used = usedClasses(declaring: classes)
		guard let key = declarationKey(forUsed: used) else { return stylesheetURL }
		if let cached = declaredSheets.withLock({ $0.lookup(key) }) { return cached.url }
		let outcome = CSSRulePruner.pruning(minifiedCss, usedClasses: used)
		prunes.withLock { $0[key, default: 0] += 1 }
		let sheet = Sheet(name: "declared", css: outcome.css, gzip: nil, brotli: nil)
		storeDeclaredSheet(sheet, forKey: key)
		return sheet.url
	}

	/// memoise `sheet` under its declaration key and register its content
	/// address. admitting a declaration past ``declaredSheetLimit`` evicts the
	/// least-recently-used declared entry: it leaves the memo, its tag leaves
	/// the registry (unless another live declaration holds the same tag) and its
	/// ``prunes`` counter is dropped. a tag that falls out of the registry
	/// answers nil from ``sheet(tag:)``, so the server falls back to the full
	/// sheet instead of 404ing a stale link.
	///
	/// lock order: the memo lock is the outer one — memo -> registry and
	/// memo -> prunes are the only nested lock orders this file takes.
	private static func storeDeclaredSheet(_ sheet: Sheet, forKey key: String) {
		declaredSheets.withLock { memo in
			if var existing = memo.entries[key] {
				// a concurrent render of the same declaration landed first:
				// refresh its recency and keep it (same key, same bytes, same
				// tag, already registered).
				existing.tick = memo.touch()
				memo.entries[key] = existing
				return
			}
			memo.entries[key] = DeclaredEntry(sheet: sheet, tick: memo.touch())
			let limit = declaredSheetLimit.withLock { $0 }
			var evicted: [(key: String, sheet: Sheet)] = []
			while memo.entries.count > limit,
				let oldest = memo.entries.min(by: { $0.value.tick < $1.value.tick }) {
				memo.entries.removeValue(forKey: oldest.key)
				evicted.append((oldest.key, oldest.value.sheet))
			}
			var liveTags = Set(memo.entries.values.map { $0.sheet.tag })
			liveTags.insert(sheet.tag)
			let orphanedTags = Set(evicted.map { $0.sheet.tag }).subtracting(liveTags)
			registry.withLock { table in
				seedRegistry(&table)
				table?[sheet.tag] = sheet
				for tag in orphanedTags {
					_ = table?.removeValue(forKey: tag)
				}
			}
			for entry in evicted {
				_ = prunes.withLock { $0.removeValue(forKey: entry.key) }
			}
		}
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
		registry.withLock { table in seedRegistry(&table) }
	}
}
