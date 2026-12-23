import Foundation
import Testing
import WebUI
@testable import WebUIBuild
@testable import WebUITool
@testable import WebUIWire

// MARK: - modular engine assembly
//
// the assembled kernel and client fragments are the bytes a page downloads.
// these cases pin the WA-04 pipeline contract: `designer/assets/webui-kernel.js`
// is the eight `engine/core/*.js` partials joined with `\n` in frozen order (that
// source file is the single kernel input), `WebUIAssets.kernel` is that source
// minified through `JSMinify` (the deprecated `engine` alias is pinned by
// `Documentation/frozen-surface.symbols` and initialised from `kernel`), the
// frozen anchor fallback driver is minified too, the ten `engine/features/*.js`
// modules are wrapped in the frozen envelope and minified into
// `WebUIClientModules.fragments` in feature order (the retired `anchor` row is
// the empty literal), and no assembled byte carries a prose comment.

@Suite("Modular engine assembly")
struct ModularEngineAssemblyTests {

	/// the package root, from this file's location.
	static var packageRoot: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()   // ModularEngineAssemblyTests.swift
			.deletingLastPathComponent()   // WebUIBuildTests
			.deletingLastPathComponent()   // Tests
	}

	/// the shipped core partials, in the frozen lexicographic order.
	static let coreFiles = [
		"00-boot-config.js",
		"10-theme.js",
		"20-ws-transport.js",
		"30-event-delegator.js",
		"40-fragment-patcher.js",
		"60-router-state.js",
		"70-a11y-core.js",
		"80-core-behaviors.js",
	]

	/// the shipped feature modules, in the frozen client-features order. the
	/// retired `anchor` row (WA-12), the retired `filter`/`table` rows (WA-15)
	/// and the retired `forms` row (WA-16) keep their bits and their empty
	/// fragment rows; their shard files are deleted and the server behaviours
	/// replace them.
	static let featureModules = [
		"islands",
		"extensions",
		"upload",
		"dnd",
		"split",
		"selection",
		"a11y-ext",
	]

	/// the retired feature rows the fragment table still carries as zero bytes.
	static let retiredRows = ["anchor", "filter", "table", "forms"]

	/// the retired feature rows whose shard files are deleted from disk.
	static let deletedShards = ["anchor", "filter", "table", "forms"]

	static var coreDirectory: URL {
		packageRoot.appendingPathComponent("designer/assets/engine/core")
	}

	static var kernelFile: URL {
		packageRoot.appendingPathComponent("designer/assets/webui-kernel.js")
	}

	static var anchorFallbackFile: URL {
		packageRoot.appendingPathComponent("designer/assets/webui-anchor-fallback.js")
	}

	static var featuresDirectory: URL {
		packageRoot.appendingPathComponent("designer/assets/engine/features")
	}

	static var clientFeaturesURL: URL {
		packageRoot.appendingPathComponent("designer/assets/client-features.txt")
	}

	/// the core partial bytes concatenated in frozen order, read from disk.
	static func diskJoinedCore() throws -> String {
		try Self.coreFiles.map { name in
			try String(
				contentsOf: coreDirectory.appendingPathComponent(name),
				encoding: .utf8
			)
		}.joined(separator: "\n")
	}

	/// one feature module's body: everything after its single leading
	/// `// attrs:` line, verbatim.
	static func moduleBody(named name: String) throws -> String {
		let source = try String(
			contentsOf: featuresDirectory.appendingPathComponent("\(name).js"),
			encoding: .utf8
		)
		let newline = try #require(source.firstIndex(of: "\n"), "\(name): missing newline after attrs line")
		let firstLine = String(source[source.startIndex..<newline])
		#expect(firstLine.hasPrefix("// attrs:"), "\(name): first line must be the `// attrs:` declaration")
		return String(source[source.index(after: newline)...])
	}

	/// the frozen module envelope wrapping a feature body.
	static func envelope(name: String, body: String) -> String {
		"window.WebUIEngineExtModules=window.WebUIEngineExtModules||{};\n"
			+ "window.WebUIEngineExtModules[\"\(name)\"]=function(host){\n"
			+ body + "\n};\n"
	}

	// MARK: - kernel

	@Test("kernel input equals the core partials joined in frozen order and WebUIAssets.kernel is minified")
	func kernelAssemblyMatchesPartialsAndShippedKernel() throws {
		let onDisk = try FileManager.default.contentsOfDirectory(atPath: Self.coreDirectory.path)
			.filter { $0.hasSuffix(".js") }
			.sorted()
		#expect(onDisk == Self.coreFiles, "the engine/core tree must hold exactly the eight frozen partials")
		#expect(onDisk.count == 8)

		let joined = try Self.diskJoinedCore()
		#expect(joined.utf8.count == 149_596, "the eight frozen partials join to 149,596 bytes")
		let kernelSource = try String(contentsOf: Self.kernelFile, encoding: .utf8)
		#expect(kernelSource == joined, "webui-kernel.js must be the partials joined with `\\n` in lexicographic order")
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		#expect(assembled == joined, "assembleEngineCore must join the partials with `\\n` in lexicographic order")
		#expect(WebUIAssets.kernel == (try JSMinify.minify(joined)), "WebUIAssets.kernel must be the minified kernel source")
		#expect(!WebUIAssets.kernel.isEmpty)
	}

	@Test("the anchor fallback is the frozen flip/shift/scroll driver, minified, under 3.4 KB")
	func anchorFallbackIsTheFrozenDriver() throws {
		let source = try String(contentsOf: Self.anchorFallbackFile, encoding: .utf8)
		#expect(source.contains("window.WebUIAnchorFallback"))
		for member in ["attach", "place", "open", "close", "refresh"] {
			#expect(source.contains("\(member):"), "anchor fallback missing the \(member) member")
		}
		// the placement vocabulary: side/align/offset/flip/padding, the flip and
		// shift clamp, and the scroll/resize refresh the fallback owns.
		for token in ["data-anchor", "data-anchor-to", "popover", "popovertarget",
		              "data-webui-anchor-mode", "data-webui-layer", "leading", "trailing",
		              "requestAnimationFrame", "getBoundingClientRect"] {
			#expect(source.contains(token), "anchor fallback lost the \(token) contract")
		}
		#expect(!source.contains("innerHTML"), "the anchor fallback must be plain DOM geometry")
		#expect(!source.contains("eval("), "the anchor fallback must not eval")
		#expect(WebUIAssets.anchorFallback == (try JSMinify.minify(source)),
			"WebUIAssets.anchorFallback must be the minified fallback source")
		#expect(WebUIAssets.anchorFallback.utf8.count <= 3_400,
			"the minified anchor fallback exceeds the 3.4 KB ceiling: \(WebUIAssets.anchorFallback.utf8.count)")
	}

	// MARK: - features

	@Test("assembled feature fragments cover the 7 modules in feature order and are minified")
	func featureAssemblyCoversEveryModuleInOrder() throws {
		let assembled = try WebUIAssetTool.assembleEngineFeatures(directory: Self.featuresDirectory.path)
		#expect(assembled.count == 7)
		#expect(Set(assembled.map(\.name)) == Set(Self.featureModules), "the features tree must hold exactly the seven live frozen modules")
		#expect(Set(WebUIClientModules.fragments.keys) == Set(Self.featureModules + Self.retiredRows),
			"WebUIClientModules.fragments must carry every live module plus the retired rows")
		for row in Self.retiredRows {
			#expect(WebUIClientModules.fragments[row] == "",
				"the retired \(row) fragment row must be the empty literal (zero bytes)")
		}

		let byName = Dictionary(uniqueKeysWithValues: assembled.map { ($0.name, $0.text) })
		for name in Self.featureModules {
			let fragment = try #require(byName[name], "missing assembled fragment for \(name)")
			let body = try Self.moduleBody(named: name)
			let expected = Self.envelope(name: name, body: body)
			#expect(fragment == expected, "\(name): fragment must be the frozen envelope around the verbatim body")
			#expect(fragment.contains("window.WebUIEngineExtModules[\"\(name)\"]=function(host){\n"),
				"\(name): envelope must key the module by its feature name")
			#expect(WebUIClientModules.fragments[name] == (try JSMinify.minify(fragment)),
				"\(name): WebUIClientModules.fragments must carry the minified assembled fragment")
		}

		// the generator emits the fragments in feature order, not hash or filename order.
		let entries = try ScopeFile.load(from: Self.clientFeaturesURL.path, label: "client-features")
		let source = ClientFeaturesCodegen.clientAssetsSource(fragments: byName, entries: entries)
		let positions = try Self.featureModules.map { name in
			try #require(source.range(of: "\"\(name)\":")?.lowerBound, "missing generated fragment row for \(name)")
		}
		#expect(positions == positions.sorted(), "generated fragments must appear in frozen feature order")
	}

	// MARK: - the retired modal trap

	@Test("the retired modal focus trap is gone from the served kernel bytes")
	func retiredModalTrapIsGoneFromTheServedKernel() throws {
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let served = WebUIAssets.kernel
		// the hand-rolled .modal-overlay trap (WA-10): state, focusables scan,
		// declared-return lookup, Escape fallback. the native <dialog> bridge
		// replaces it; none of these tokens may survive in the served bytes.
		for token in ["modal-overlay", "modalFocus", "modalDeclared", "restoreModalFocus",
		              "focusablesIn", "declaredReturnIn"] {
			#expect(!assembled.contains(token), "assembled kernel carries the retired modal trap token `\(token)`")
			#expect(!served.contains(token), "WebUIAssets.kernel carries the retired modal trap token `\(token)`")
		}
		#expect(assembled.contains("showModal"), "the assembled kernel lost the native showModal promotion")
		#expect(served.contains("showModal"), "the served kernel lost the native showModal promotion")
		#expect(assembled.contains("data-dialog"), "the assembled kernel lost the data-dialog bridge")
		#expect(!served.contains("querySelectorAll('.modal-overlay')"), "the served kernel still scans .modal-overlay")
	}

	// MARK: - the retired popover machinery

	@Test("the retired popover machinery is gone from the served kernel bytes")
	func retiredPopoverMachineryIsGoneFromTheServedKernel() throws {
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let served = WebUIAssets.kernel
		// the hand-rolled popover machinery (WA-11): the layer stack, the dismiss
		// registry/gate/watch, the Escape/outside-click close, the data-open scan
		// and its MutationObserver, the opener-pending toggle. the native popover
		// attribute + the boot sync replace it; none of these tokens may survive
		// in the served bytes. `data-dismiss` stays (the toast expiry fallback
		// fires the toast's own close control by that selector).
		for token in ["popoverWatch", "onPopoverMutation", "scanOpened", "openPopoverLayers",
		              "openerPending", "OPENER_TTL", "onDocClick", "onPopoverClick",
		              "sameOpener", "clickControl", "topLayer", "closeLayer",
		              "dismissGate", "dismissEls", "dismissWatch", "addLayer", "dropLayer",
		              "layerIndex", "openHolder", "drawerHolder", "syncDismiss", "watchDismiss",
		              "data-open"] {
			#expect(!assembled.contains(token), "assembled kernel carries the retired popover token `\(token)`")
			#expect(!served.contains(token), "WebUIAssets.kernel carries the retired popover token `\(token)`")
		}
		#expect(!assembled.contains("MutationObserver"), "the assembled kernel still builds a MutationObserver")
		for token in ["data-popover", "showPopover", "hidePopover"] {
			#expect(assembled.contains(token), "the assembled kernel lost the native popover boot sync token `\(token)`")
			#expect(served.contains(token), "the served kernel lost the native popover boot sync token `\(token)`")
		}
		for token in ["openerMemo", "focusMemo", "restoreRemovedOpener"] {
			#expect(assembled.contains(token), "the assembled kernel lost the kept focus-return token `\(token)`")
			#expect(served.contains(token), "the served kernel lost the kept focus-return token `\(token)`")
		}
	}

	// MARK: - the retired anchor shard

	@Test("the retired anchor shard is gone from disk and the served bytes; the kernel bridge + fallback replaced it")
	func retiredAnchorShardIsGoneFromTheServedBytes() throws {
		let shard = Self.featuresDirectory.appendingPathComponent("anchor.js")
		#expect(!FileManager.default.fileExists(atPath: shard.path),
			"designer/assets/engine/features/anchor.js must be deleted (WA-12)")
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let served = WebUIAssets.kernel
		let fallback = WebUIAssets.anchorFallback
		// the deleted shard's behavior tokens: the overlay triggers, the hover
		// group, the cascade and the menu keyboard contract. none of them may
		// survive in the kernel, a client fragment, or the fallback driver.
		for token in ["data-overlay-trigger", "data-overlay-hover", "data-overlay-context",
		              "data-submenu-for", "prepareMenu",
		              "openSubmenu", "watchLayers", "menuKey", "overlayKey"] {
			#expect(!assembled.contains(token), "the assembled kernel carries the retired anchor shard token `\(token)`")
			#expect(!served.contains(token), "WebUIAssets.kernel carries the retired anchor shard token `\(token)`")
			#expect(!fallback.contains(token), "the anchor fallback carries the retired shard token `\(token)`")
			for (name, fragment) in WebUIClientModules.fragments where !fragment.isEmpty {
				#expect(!fragment.contains(token), "client fragment \(name) carries the retired anchor shard token `\(token)`")
			}
		}
		// the capability check + the anchor bridge are the kernel's replacement.
		for token in ["anchor-name: --webui-anchor", "data-webui-anchor-mode", "--webui-a",
		              "/ui/webui-anchor-fallback.js", "data-webui-layer", "anchor-name", "position-anchor"] {
			#expect(assembled.contains(token), "the assembled kernel lost the anchor bridge token `\(token)`")
			#expect(served.contains(token), "WebUIAssets.kernel lost the anchor bridge token `\(token)`")
		}
	}

	// MARK: - the retired table/filter shards

	@Test("the retired table/filter shards are gone from disk and the served bytes; the server behaviour replaced them")
	func retiredTableFilterShardsAreGoneFromTheServedBytes() throws {
		for name in ["table", "filter"] {
			let shard = Self.featuresDirectory.appendingPathComponent("\(name).js")
			#expect(!FileManager.default.fileExists(atPath: shard.path),
				"designer/assets/engine/features/\(name).js must be deleted (WA-15)")
			#expect(WebUIClientModules.fragments[name] == "",
				"the retired \(name) fragment row must be the empty literal (zero bytes)")
		}
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let served = WebUIAssets.kernel
		let fallback = WebUIAssets.anchorFallback
		// the deleted shards' behavior tokens and machinery: the table enhance
		// binder and its filter, the filter-list binder and its write-back /
		// panel / template / clear readers, the combo panel's `data-open` flip
		// and the shard-local highlight walk. none of them may survive in the
		// kernel, a client fragment, or the fallback driver.
		for token in ["data-table-enhance", "data-table-filter", "data-filter-list",
		              "data-filter-insert", "data-filter-panel", "data-filter-template",
		              "data-filter-clear", "sortBy", "filterRows", "combo__panel",
		              "stepLight", "lightFirst", "filterStops", "gated("] {
			#expect(!assembled.contains(token), "assembled kernel carries the retired table/filter token `\(token)`")
			#expect(!served.contains(token), "WebUIAssets.kernel carries the retired table/filter token `\(token)`")
			#expect(!fallback.contains(token), "the anchor fallback carries the retired table/filter token `\(token)`")
			for (name, fragment) in WebUIClientModules.fragments where !fragment.isEmpty {
				#expect(!fragment.contains(token), "client fragment \(name) carries the retired table/filter token `\(token)`")
				#expect(!fragment.contains("window.WebUIEngineExtModules[\"table\"]"))
				#expect(!fragment.contains("window.WebUIEngineExtModules[\"filter\"]"))
			}
		}
		// the replacement is server-side: the table sort/filter and the filter
		// panel live in the server behaviour file, typed and public (the WA-15
		// consumer door).
		let server = try String(
			contentsOf: Self.packageRoot.appendingPathComponent("Sources/WebUIServer/TableFilterBehaviour.swift"),
			encoding: .utf8
		)
		for token in ["public struct TableBehaviour", "public struct FilterPanel",
		              "public enum TableSort", "public enum TableFilter",
		              "public enum TableSortDirection", "public struct TableSortState",
		              "public enum BehaviourPatch",
		              "openMarker", "data-popover"] {
			#expect(server.contains(token), "the server table/filter behaviour lost `\(token)`")
		}
	}

	// MARK: - the retired forms shard

	@Test("the retired forms shard is gone from disk and the served bytes; the server forms behaviour replaced it")
	func retiredFormsShardIsGoneFromTheServedBytes() throws {
		let shard = Self.featuresDirectory.appendingPathComponent("forms.js")
		#expect(!FileManager.default.fileExists(atPath: shard.path),
			"designer/assets/engine/features/forms.js must be deleted (WA-16)")
		#expect(WebUIClientModules.fragments["forms"] == "",
			"the retired forms fragment row must be the empty literal (zero bytes)")
		let assembled = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let served = WebUIAssets.kernel
		let fallback = WebUIAssets.anchorFallback
		// the deleted shard's behavior tokens and machinery: the drawer toggle's
		// data-open flip and its MutationObserver, the inline-edit entry toggle
		// and save capture, the autogrow height write, the document submit
		// clear listener and the draft residual. none of them may survive in the
		// kernel, a client fragment, or the fallback driver.
		for token in ["data-drawer-toggle", "data-inline-edit", "data-autogrow",
		              "data-clear-on-submit", "data-editing", "inline-edit__check",
		              "webuiDrawer", "__webuiDrawerWatch", "onDocSubmit",
		              "webui-draft:", "drawer__panel"] {
			#expect(!assembled.contains(token), "assembled kernel carries the retired forms token `\(token)`")
			#expect(!served.contains(token), "WebUIAssets.kernel carries the retired forms token `\(token)`")
			#expect(!fallback.contains(token), "the anchor fallback carries the retired forms token `\(token)`")
			for (name, fragment) in WebUIClientModules.fragments where !fragment.isEmpty {
				#expect(!fragment.contains(token), "client fragment \(name) carries the retired forms token `\(token)`")
				#expect(!fragment.contains("window.WebUIEngineExtModules[\"forms\"]"))
			}
		}
		// the replacement is server/native: the forms behaviour file owns the
		// clear, inline-edit, autogrow, drawer-invoker and submit-gate contracts;
		// the kernel keeps the submit-on-enter hook and adds the native drawer
		// invoker + the popover focus pass.
		let server = try String(
			contentsOf: Self.packageRoot.appendingPathComponent("Sources/WebUIServer/FormsBehaviour.swift"),
			encoding: .utf8
		)
		for token in ["public struct FormSubmission", "public struct InlineEditBehaviour",
		              "public enum AutogrowContract", "public enum DrawerToggleInvoker",
		              "public struct DrawerBehaviour", "public struct SubmitGate",
		              "data-focus-on-appear", "commandfor", "show-modal"] {
			#expect(server.contains(token), "the server forms behaviour lost `\(token)`")
		}
		for token in ["data-submit-on-enter", "commandfor", "showModal", "data-focus-on-appear", "showPopover"] {
			#expect(assembled.contains(token), "the assembled kernel lost the native replacement `\(token)`")
			#expect(served.contains(token), "the served kernel lost the native replacement `\(token)`")
		}
	}

	// MARK: - prose guard on assembled bytes

	@Test("assembled kernel and feature fragments carry no prose comments")
	func assembledBytesAreProseFree() throws {
		let assembledCore = try WebUIAssetTool.assembleEngineCore(directory: Self.coreDirectory.path)
		let coreFindings = ProseGuard.findings(in: assembledCore, language: .javaScript)
		#expect(coreFindings.isEmpty, "assembled kernel source carries comments: \(coreFindings)")

		let shippedFindings = ProseGuard.findings(in: WebUIAssets.kernel, language: .javaScript)
		#expect(shippedFindings.isEmpty, "WebUIAssets.kernel carries comments: \(shippedFindings)")

		let fallbackFindings = ProseGuard.findings(in: WebUIAssets.anchorFallback, language: .javaScript)
		#expect(fallbackFindings.isEmpty, "WebUIAssets.anchorFallback carries comments: \(fallbackFindings)")

		let assembledFeatures = try WebUIAssetTool.assembleEngineFeatures(directory: Self.featuresDirectory.path)
		var allFragments = ""
		for fragment in assembledFeatures {
			let findings = ProseGuard.findings(in: fragment.text, language: .javaScript)
			#expect(findings.isEmpty, "assembled fragment \(fragment.name) carries comments: \(findings)")
			allFragments += fragment.text
		}
		let combinedFindings = ProseGuard.findings(in: allFragments, language: .javaScript)
		#expect(combinedFindings.isEmpty, "assembled feature shards carry comments: \(combinedFindings)")
	}
}
