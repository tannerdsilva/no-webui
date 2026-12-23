import Testing
import Foundation
import WebUI

// the clean morph contract, pinned against the shipped kernel.
//
// the decision table lives in `40-fragment-patcher.js` (the kernel is the
// single minified input `designer/assets/webui-kernel.js`): stable control
// identity, per-control server values and dirty state, a focused/dirty/server
// change decision table, replace-vs-morph restore through the same table,
// atomic subtrees, the `replaceElement` id re-stamp, the retired
// `50-state-restore.js` + draft cleanup, and the resolved theme hooks.
//
// the behavioural half (focused/dirty/server-change matrix with IME, file,
// checkbox, radio, select-multiple, contenteditable, optimistic rollback,
// data-no-restore, slot 11 keyed rows) is `designer/fragment-restore-probe.mjs`
// on chromium + webkit; a Swift suite cannot drive a DOM.

@Suite("clean morph")
struct CleanMorphTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	enum PinError: Error, CustomStringConvertible {
		case missing(String)

		var description: String {
			switch self {
				case .missing(let what): return "the source is missing \(what)"
			}
		}
	}

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	private static func coreSources() throws -> [(name: String, source: String)] {
		let directory = packageRoot.appendingPathComponent("designer/assets/engine/core")
		let files = try FileManager.default
			.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "js" }
			.sorted { $0.lastPathComponent < $1.lastPathComponent }
		return try files.map {
			(name: $0.lastPathComponent, source: try String(contentsOf: $0, encoding: .utf8))
		}
	}

	/// the body of a top-level `function <name>(…)`, by brace counting. quotes
	/// are skipped so a `{` or `}` inside a string literal cannot move the depth.
	private static func functionBody(named name: String, in source: String) throws -> String {
		guard let declaration = source.range(of: "function \(name)(") else {
			throw PinError.missing("`function \(name)`")
		}
		guard let open = source[declaration.upperBound...].firstIndex(of: "{") else {
			throw PinError.missing("the body of `\(name)`")
		}
		var depth = 0
		var quote: Character? = nil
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
				if depth == 0 { return String(source[source.index(after: open)..<index]) }
			}
			index = source.index(after: index)
		}
		throw PinError.missing("the closing brace of `\(name)`")
	}

	// MARK: - stable identity

	@Test("controlKey follows the id -> form|name -> key -> ancestor key+name ladder with no index fallback")
	func controlKeyLadder() throws {
		let sources = try Self.coreSources().map(\.source).joined(separator: "\n")
		let body = try Self.functionBody(named: "controlKey", in: sources)
		guard let idAt = body.range(of: "el.id"),
		      let formAt = body.range(of: "formScope("),
		      let keyAt = body.range(of: "getAttribute('data-webui-key')"),
		      let ancestorAt = body.range(of: "closest('[data-webui-key]')") else {
			Issue.record("controlKey ladder is missing a rung: \(body)")
			return
		}
		#expect(idAt.lowerBound < formAt.lowerBound, "id must win over form id/name: \(body)")
		#expect(formAt.lowerBound < keyAt.lowerBound, "form id/name + name must win over data-webui-key: \(body)")
		#expect(keyAt.lowerBound < ancestorAt.lowerBound, "a control's own data-webui-key must win over a keyed ancestor: \(body)")
		#expect(!body.contains("String(i)"), "controlKey must never fall back to an array index: \(body)")
		#expect(body.contains("|' + name"), "the form route keys form scope + '|' + name: \(body)")
		#expect(body.contains("ancestorKey") && body.contains("|' + name"), "the ancestor route keys ancestor data-webui-key + '|' + name: \(body)")
		#expect(body.contains("return null"), "a control with no stable key must return none: \(body)")
		#expect(!body.contains("return 'i:'"), "no index-keyed fallback may remain: \(body)")
	}

	// MARK: - server value / dirty / decision table

	@Test("serverValue, serverValueBefore, dirty and pendingServerValue are per control kind")
	func serverValueAndDirtyPerKind() throws {
		let kernel = WebUIAssets.kernel
		let serverBody = try Self.functionBody(named: "serverValue", in: kernel)
		for kind in ["'text'", "'textarea'", "'checkbox'", "'radio'", "'select'", "'contenteditable'", "'details'"] {
			#expect(serverBody.contains(kind), "serverValue does not handle \(kind): \(serverBody)")
		}
		let planBody = try Self.functionBody(named: "makePlan", in: kernel)
		#expect(planBody.contains("serverValueBefore"), "the plan must record serverValueBefore: \(planBody)")
		#expect(planBody.contains("dirty"), "the plan must record dirty: \(planBody)")
		#expect(planBody.contains("pendingServerValue"), "a focused control must record pendingServerValue: \(planBody)")
		let beforeBody = try Self.functionBody(named: "readBefore", in: kernel)
		#expect(beforeBody.contains("defaultValue"), "text baseline reads defaultValue: \(beforeBody)")
		#expect(beforeBody.contains("defaultChecked"), "checkbox/radio baseline reads defaultChecked: \(beforeBody)")
		#expect(beforeBody.contains("defaultSelectValues"), "select baseline reads selected options: \(beforeBody)")
	}

	@Test("the decision table keeps focused, keeps dirty+unchanged, and lets the server win on dirty+changed")
	func decisionTable() throws {
		let kernel = WebUIAssets.kernel
		let planBody = try Self.functionBody(named: "makePlan", in: kernel)
		#expect(planBody.firstMatch(of: /if\(focused\)\{decision='keep'/) != nil,
			"focused must keep the live value: \(planBody)")
		#expect(planBody.contains("decision='adopt'") || planBody.contains("decision = 'adopt'"))
		#expect(planBody.contains("dirty&&!equalValue(incoming,before,kind)") || planBody.contains("dirty && !equalValue(incoming, before, kind)"),
			"dirty + server changed must adopt the server: \(planBody)")
		#expect(planBody.contains("dirty") && planBody.contains("decision='keep'") || planBody.contains("decision = 'keep'"),
			"dirty + server unchanged must keep the user value: \(planBody)")
		let restoreBody = try Self.functionBody(named: "restoreInputStateIn", in: kernel)
		#expect(restoreBody.contains("saved.focused"), "replace restore must consult the focused flag: \(restoreBody)")
		#expect(restoreBody.contains("saved.dirty"), "replace restore must consult dirty: \(restoreBody)")
		#expect(restoreBody.contains("saved.before"), "replace restore compares against serverValueBefore: \(restoreBody)")
		let beginBody = try Self.functionBody(named: "beginMorph", in: kernel)
		#expect(beginBody.contains("anyFocused") && beginBody.contains("anyDirty"), "radio groups track focused/dirty state: \(beginBody)")
		#expect(beginBody.contains("'keep':'adopt'") || beginBody.contains("'keep' : 'adopt'"),
			"the radio group decision is group-level keep vs adopt: \(beginBody)")
	}

	@Test("IME composition is never interrupted and focused controls store a pending server value")
	func imeComposition() throws {
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("compositionstart") && kernel.contains("compositionend"),
			"composition events must be observed so IME is never interrupted")
		let pendingBody = try Self.functionBody(named: "schedulePending", in: kernel)
		#expect(pendingBody.contains("blur"), "pending server values are adopted on blur: \(pendingBody)")
		#expect(pendingBody.contains("__webuiComposing"), "composition state must gate blur adoption: \(pendingBody)")
		#expect(pendingBody.contains("liveValue"), "blur adopts only when the live value is unchanged: \(pendingBody)")
	}

	@Test("data-no-restore and file inputs are skipped by read/write, and file never throws")
	func skipsAndFiles() throws {
		let kernel = WebUIAssets.kernel
		let skipBody = try Self.functionBody(named: "skipsRestore", in: kernel)
		#expect(skipBody.contains("data-no-restore"), "data-no-restore must be read: \(skipBody)")
		let saveBody = try Self.functionBody(named: "saveInputState", in: kernel)
		let restoreBody = try Self.functionBody(named: "restoreInputStateIn", in: kernel)
		for body in [saveBody, restoreBody] {
			#expect(body.firstMatch(of: /type\s*===\s*'file'/) != nil, "file inputs must be skipped: \(body)")
		}
		#expect(restoreBody.firstMatch(of: /try\s*\{.*?\.value\s*=\s*saved\.value/) != nil,
			"the value restore assignment must stay inside try/catch: \(restoreBody)")
		let skipBranch = try Self.functionBody(named: "applyServerDirect", in: kernel)
		#expect(skipBranch.contains("kind==='file'") || skipBranch.contains("kind === 'file'"),
			"applyServerDirect must never write a file input: \(skipBranch)")
	}

	// MARK: - replace vs morph

	@Test("morphElement falls back to replace on tag change and replaceElement keeps its id re-stamp")
	func replaceRestamp() throws {
		let kernel = WebUIAssets.kernel
		let morph = try Self.functionBody(named: "morphElement", in: kernel)
		#expect(morph.contains("sanitizeFragment(html,el)"), "morph must sanitize with the target as context: \(morph)")
		#expect(morph.contains("replaceElement(id,html,scope)"), "a tag change must fall back to replace with the scope: \(morph)")
		#expect(morph.contains("beginMorph(") && morph.contains("endMorph("), "morph must open/close the clean-morph plan: \(morph)")
		let replace = try Self.functionBody(named: "replaceElement", in: kernel)
		#expect(replace.contains("REPLACEMENT_ID_WARNED"), "the id re-stamp must warn once: \(replace)")
		#expect(replace.firstMatch(of: /root\.setAttribute\('id',\s*id\)/) != nil, "the root id must be re-stamped: \(replace)")
		#expect(replace.contains("lacked id="), "the re-stamp warning text must stay: \(replace)")
		#expect(replace.contains("saveInputState(el)") && replace.contains("restoreInputState(id,savedState)"),
			"replace must snapshot and restore through the clean morph table: \(replace)")
		let atomic = try Self.functionBody(named: "morphChildren", in: kernel)
		#expect(atomic.contains("ATOMIC_TAGS"), "atomic subtrees must not be reconciled: \(atomic)")
		for tag in ["CANVAS:1", "VIDEO:1", "AUDIO:1", "IFRAME:1", "OBJECT:1", "EMBED:1"] {
			#expect(kernel.contains(tag), "the atomic tag set lost \(tag)")
		}
	}

	@Test("morphInto routes every control kind through the clean morph plan")
	func morphIntoUsesCleanMorph() throws {
		let kernel = WebUIAssets.kernel
		let body = try Self.functionBody(named: "morphInto", in: kernel)
		#expect(body.contains("controlKind("), "morphInto must classify the control kind: \(body)")
		#expect(body.contains("planFor("), "morphInto must consult the decision plan: \(body)")
		#expect(body.contains("applyControl("), "morphInto must apply the plan: \(body)")
		#expect(body.contains("contenteditable"), "contenteditable needs the text/caret branch: \(body)")
		#expect(body.contains("'file'"), "file inputs need the skip branch: \(body)")
		#expect(body.contains("skipsRestore("), "data-no-restore must route to server direct: \(body)")
		#expect(body.contains("applyServerDirect("), "data-no-restore must apply the server value directly: \(body)")
	}

	// MARK: - retired state restore and drafts

	@Test("50-state-restore.js is gone and the kernel carries no createStateRestore")
	func stateRestoreRetired() throws {
		let core = try Self.coreSources()
		#expect(!core.contains { $0.name == "50-state-restore.js" }, "50-state-restore.js must be deleted")
		#expect(core.count == 8, "the core tree must hold the eight surviving partials: \(core.map(\.name))")
		let kernelFile = try Self.read("designer/assets/webui-kernel.js")
		let joined = core.map(\.source).joined(separator: "\n")
		#expect(kernelFile == joined, "webui-kernel.js must be the sorted core partials joined with `\\n`")
		let kernel = WebUIAssets.kernel
		#expect(!kernel.contains("createStateRestore"), "the retired restore module must not be in the kernel")
		#expect(!kernel.contains("restoreInputStateIn(root,state,fragmentId)") || kernel.contains("createCleanMorph"),
			"the surviving restore path must belong to the clean morph helper")
		#expect(kernel.contains("createCleanMorph"), "the clean morph helper must be embedded")
		#expect(kernel.contains("serverValueBefore") && kernel.contains("controlKey"), "clean morph symbols must be present")
	}

	@Test("draft cleanup is retired from 80-core-behaviors and no webui-draft store is read")
	func draftCleanupRetired() throws {
		let behaviors = try Self.read("designer/assets/engine/core/80-core-behaviors.js")
		#expect(!behaviors.contains("data-draft-id"), "the data-draft-id behavior must be retired")
		#expect(!behaviors.contains("data-draft-value"), "data-draft-value must not be read for morph")
		#expect(!behaviors.contains("webui-draft:"), "no webui-draft store may be read or written")
		#expect(!behaviors.contains("draftMemo"), "draftMemo must be gone")
		#expect(!behaviors.contains("syncDrafts"), "syncDrafts must be gone")
		let kernel = WebUIAssets.kernel
		#expect(!kernel.contains("webui-draft:"), "the kernel must not touch the draft store")
		let features = try Self.read("designer/assets/client-features.txt")
		#expect(features.contains("data-draft-id") && features.contains("data-draft-value"),
			"the core token list stays untouched")
	}

	@Test("the document lang/dir listener survives the state-restore deletion")
	func documentListenerKept() throws {
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("addEventListener('document'"), "the tiny document lang/dir listener must stay in the kernel")
		#expect(kernel.contains("root.lang") && kernel.contains("root.dir"), "lang and dir must still apply")
	}

	// MARK: - theme hooks

	@Test("10-theme resolves data-theme and records data-theme-mode preference")
	func themeResolvedHooks() throws {
		let theme = try Self.read("designer/assets/engine/core/10-theme.js")
		#expect(theme.contains("data-theme-mode"), "the preference attribute must be written")
		#expect(theme.contains("data-theme-choice"), "the choice buttons still drive the preference")
		#expect(theme.contains("function resolved()"), "the resolved theme helper must exist")
		#expect(theme.contains("root.setAttribute('data-theme', resolved())"), "data-theme must carry the resolved theme")
		#expect(theme.contains("root.setAttribute('data-theme-mode', mode)"), "data-theme-mode must carry the preference")
		#expect(!theme.contains("root.setAttribute('data-theme', mode)"), "raw unresolved mode must not be written to data-theme")
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("data-theme-mode") && kernel.contains("resolved()"))
		#expect(kernel.firstMatch(of: /setAttribute\('data-theme',resolved\(\)\)/) != nil, "the minified kernel must keep the resolved write")
	}

	// MARK: - frozen hooks

	@Test("frozen native-primitive hook names are mirrored and pinned")
	func frozenHooksMirrored() throws {
		let native = try Self.read("Sources/WebUIWire/NativePrimitiveAttributes.swift")
		for hook in ["data-dialog", "data-key-activate", "data-toast-expire", "data-submit-on-enter", "data-reorder", "data-no-restore"] {
			#expect(native.contains(hook), "NativePrimitiveAttributes no longer names \(hook)")
		}
		let forms = WebUIClientModules.fragments["forms"] ?? ""
		#expect(forms.isEmpty, "the retired forms shard must be zero bytes (WA-16 deleted forms.js)")
		#expect(!forms.contains("BEHAVIORS['data-submit-on-enter']"),
			"the retired forms shard must not register a second submit-on-enter binder")
		let dnd = try Self.read("designer/assets/engine/features/dnd.js")
		#expect(dnd.contains("data-reorder"), "dnd.js must keep the reorder hook")
		let kernel = WebUIAssets.kernel
		for hook in ["data-no-restore", "data-webui-key", "data-scroll-key", "data-focus-return", "data-theme-choice", "data-theme-mode"] {
			#expect(kernel.contains(hook), "the kernel lost frozen hook \(hook)")
		}
	}

	@Test("the restore probe fixtures carry no DraftIdentity")
	func probeFixturesFreeOfDraftIdentity() throws {
		let probe = try Self.read("designer/fragment-restore-probe.mjs")
		#expect(!probe.contains("DraftIdentity"), "the probe fixture source must not name DraftIdentity")
		#expect(!probe.contains("data-draft-id"), "the probe fixture source must not use data-draft-id")
		#expect(probe.contains("webkit") && probe.contains("chromium"), "the probe must run both engines")
	}
}
