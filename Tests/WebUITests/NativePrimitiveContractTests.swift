import Foundation
import Testing
import WebUIWire

// the native primitive attribute contract, pinned.
//
// the suite holds three agreements in one place:
//
//   1. names — every `NativePrimitiveHook` case spells the exact attribute
//      token the engine reads, and the existing swift behavior types agree;
//   2. values — the typed builders serialize the exact `name="value"` bytes
//      (bare `name` for presence), escape through the framework's one
//      attribute escaping, and the byte door, render-buffer door and typed
//      attribute bag all agree with the string spelling;
//   3. js parity — every selector the engine tree reads is the swift constant,
//      pinned against the live js sources so a rename on either side fails
//      here. a hook the plan names for a later kernel slice is recorded as a
//      forward contract (its exact token must not drift once wired).
//
// prove-it-fails: renaming a `NativePrimitiveHook` case value turns the raw
// table red; dropping the escaping call from `serialized` turns the hostile
// payload test red; renaming a selector in the engine tree turns the parity
// test red.

@Suite("native primitive attribute contract")
struct NativePrimitiveContractTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	/// the frozen name table: every hook case and the exact wire spelling.
	private static let hookTable: [(NativePrimitiveHook, String)] = [
		(.dialog, "data-dialog"),
		(.dialogOpen, "open"),
		(.dialogEvent, "data-event"),
		(.popover, "popover"),
		(.popoverTarget, "popovertarget"),
		(.popoverTargetAction, "popovertargetaction"),
		(.popoverSync, "data-popover"),
		(.anchor, "data-anchor"),
		(.anchorTo, "data-anchor-to"),
		(.anchorMode, "data-webui-anchor-mode"),
		(.layer, "data-webui-layer"),
		(.keyActivate, "data-key-activate"),
		(.toastExpire, "data-toast-expire"),
		(.submitOnEnter, "data-submit-on-enter"),
		(.reorder, "data-reorder"),
		(.noRestore, "data-no-restore"),
		(.webuiKey, "data-webui-key"),
		(.scrollKey, "data-scroll-key"),
		(.focusReturn, "data-focus-return"),
		(.layerOpen, "data-open"),
		(.layerDismiss, "data-dismiss"),
	]

	/// one swift constant ↔ js selector pair.
	private struct SelectorPair {
		let hook: NativePrimitiveHook
		/// the exact substring the engine tree must contain once wired.
		let selector: String
		/// the file that owns the hook today (or the kernel driver that will).
		let jsFile: String
		/// true when the plan names the hook for a later kernel slice, so the
		/// engine tree does not read it yet.
		let forward: Bool
	}

	private static let selectorPairs: [SelectorPair] = [
		// native <dialog>: the kernel bridge landed in the S-B07 slice.
		SelectorPair(hook: .dialog, selector: "data-dialog", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		// native popover boot sync + kernel hooks: WA-11/WA-13.
		SelectorPair(hook: .popoverTarget, selector: "popovertarget", jsFile: "designer/assets/webui-kernel.js", forward: true),
		SelectorPair(hook: .popoverTargetAction, selector: "popovertargetaction", jsFile: "designer/assets/webui-kernel.js", forward: true),
		SelectorPair(hook: .popoverSync, selector: "data-popover", jsFile: "designer/assets/webui-kernel.js", forward: true),
		// morph-frozen kernel hooks: the S-B08 slice wired both to the core
		// kernel (`80-core-behaviors.js`).
		SelectorPair(hook: .keyActivate, selector: "data-key-activate", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .toastExpire, selector: "data-toast-expire", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		// hooks the engine tree reads today.
		SelectorPair(hook: .dialogEvent, selector: "data-event", jsFile: "designer/assets/engine/core/30-event-delegator.js", forward: false),
		SelectorPair(hook: .popover, selector: "'popover'", jsFile: "designer/assets/engine/core/00-boot-config.js", forward: false),
		// css anchor hooks: WA-12 deleted the anchor shard; the kernel's anchor
		// bridge names the anchor and the frozen fallback resolves a placement.
		SelectorPair(hook: .anchor, selector: "data-anchor", jsFile: "designer/assets/webui-anchor-fallback.js", forward: false),
		SelectorPair(hook: .anchorTo, selector: "data-anchor-to", jsFile: "designer/assets/webui-anchor-fallback.js", forward: false),
		SelectorPair(hook: .anchorMode, selector: "data-webui-anchor-mode", jsFile: "designer/assets/webui-anchor-fallback.js", forward: false),
		SelectorPair(hook: .layer, selector: "data-webui-layer", jsFile: "designer/assets/webui-anchor-fallback.js", forward: false),
		SelectorPair(hook: .submitOnEnter, selector: "data-submit-on-enter", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .reorder, selector: "data-reorder", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .layerOpen, selector: "data-open", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .layerDismiss, selector: "data-dismiss", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .focusReturn, selector: "data-focus-return", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
		SelectorPair(hook: .noRestore, selector: "data-no-restore", jsFile: "designer/assets/engine/core/50-state-restore.js", forward: false),
		SelectorPair(hook: .webuiKey, selector: "data-webui-key", jsFile: "designer/assets/engine/core/40-fragment-patcher.js", forward: false),
		SelectorPair(hook: .scrollKey, selector: "data-scroll-key", jsFile: "designer/assets/engine/core/80-core-behaviors.js", forward: false),
	]

	// MARK: - repo access

	/// every js source the runtime tree carries today: the assembled engine
	/// tree (core blocks + feature shards) plus the single kernel and anchor
	/// fallback when the pipeline has produced them. scanning the tree rather
	/// than one fixed file keeps a hook pinned across the slice that moves it.
	private static func engineSources() throws -> [(path: String, source: String)] {
		var sources: [(path: String, source: String)] = []
		let engineDir = packageRoot.appendingPathComponent("designer/assets/engine")
		if let enumerator = FileManager.default.enumerator(at: engineDir, includingPropertiesForKeys: nil) {
			for case let url as URL in enumerator where url.pathExtension == "js" {
				let source = try String(contentsOf: url, encoding: .utf8)
				sources.append((url.path, source))
			}
		}
		for relative in ["designer/assets/webui-kernel.js", "designer/assets/webui-anchor-fallback.js"] {
			let url = packageRoot.appendingPathComponent(relative)
			if FileManager.default.fileExists(atPath: url.path) {
				sources.append((relative, try String(contentsOf: url, encoding: .utf8)))
			}
		}
		return sources
	}

	private static func engineText() throws -> String {
		try engineSources().map(\.source).joined(separator: "\n")
	}

	private static func dataTokens(in text: String) -> Set<String> {
		Set(text.matches(of: /data-[a-z][a-z0-9-]*/).map { String($0.output) })
	}

	// MARK: - names

	@Test("every hook case carries the exact frozen attribute spelling")
	func hookNamesAreFrozen() {
		let table = Self.hookTable
		#expect(table.count == 21)
		#expect(Set(table.map(\.1)).count == table.count, "two hooks claim one attribute spelling")
		for (hook, expected) in table {
			#expect(hook.rawValue == expected, "NativePrimitiveHook.\(hook) is \(hook.rawValue), expected \(expected)")
		}
		#expect(NativePrimitiveHook.allCases.count == table.count, "a hook case is missing from the frozen table")
		#expect(Set(NativePrimitiveHook.allCases) == Set(table.map(\.0)))
	}

	@Test("the contract agrees with the existing swift attribute constants")
	func hookNamesMatchExistingSwiftConstants() {
		#expect(NativePrimitiveHook.submitOnEnter.rawValue == SubmitOnEnterAttribute.name)
		#expect(NativePrimitiveHook.reorder.rawValue == ReorderAttribute.name)
		#expect(NativePrimitiveHook.anchor.rawValue == AnchorPlacementAttribute.name)
		#expect(NativePrimitiveHook.focusReturn.rawValue == FocusReturnAttribute.name)
		#expect(NativePrimitiveHook.noRestore.rawValue == NoRestoreAttribute.name)
		#expect(NativePrimitiveHook.scrollKey.rawValue == ScrollKeyAttribute.name)
		#expect(NativePrimitiveHook.layerDismiss.rawValue == DismissStackAttribute.name)
	}

	// MARK: - dialog builders

	@Test("native dialog builders emit the exact hooks")
	func dialogBuildersEmitExactBytes() {
		#expect(NativePrimitiveAttributes.dialog().serialized == " data-dialog")
		#expect(NativePrimitiveAttributes.dialog().isPresence)
		#expect(NativePrimitiveAttributes.dialog(closeTarget: "lightbox").serialized == #" data-dialog="lightbox""#)
		#expect(NativePrimitiveAttributes.dialog(closeTarget: "lightbox").name == "data-dialog")
		#expect(NativePrimitiveAttributes.dialogOpen.serialized == " open")
		#expect(NativePrimitiveAttributes.dialogOpen.isPresence)
		#expect(NativePrimitiveAttributes.dialogCloseEvent.serialized == #" data-event="close""#)
		#expect(NativePrimitiveAttributes.dataEvent("click").serialized == #" data-event="click""#)
		#expect(NativePrimitiveAttributes.focusReturn().serialized == " data-focus-return")
		#expect(NativePrimitiveAttributes.focusReturn(id: "trigger").serialized == #" data-focus-return="trigger""#)
		#expect(NativeDialogEvent.allCases.map(\.rawValue) == ["cancel", "close"])
	}

	// MARK: - popover builders

	@Test("native popover builders emit the exact hooks")
	func popoverBuildersEmitExactBytes() {
		#expect(NativePrimitiveAttributes.popover().serialized == " popover")
		#expect(NativePrimitiveAttributes.popover(.auto).serialized == " popover")
		#expect(NativePrimitiveAttributes.popover(.manual).serialized == #" popover="manual""#)
		#expect(NativePrimitiveAttributes.popoverTarget("menu").serialized == #" popovertarget="menu""#)
		#expect(NativePrimitiveAttributes.popoverTargetAction(.toggle).serialized == #" popovertargetaction="toggle""#)
		#expect(NativePrimitiveAttributes.popoverTargetAction(.show).serialized == #" popovertargetaction="show""#)
		#expect(NativePrimitiveAttributes.popoverTargetAction(.hide).serialized == #" popovertargetaction="hide""#)
		#expect(NativePrimitiveAttributes.popoverSync().serialized == " data-popover")
		#expect(NativePrimitiveAttributes.popoverSync(target: "menu").serialized == #" data-popover="menu""#)
		#expect(NativePopoverKind.allCases.map(\.rawValue) == ["auto", "manual"])
		#expect(NativePopoverTargetAction.allCases.map(\.rawValue) == ["toggle", "show", "hide"])
	}

	// MARK: - anchor builders

	@Test("css anchor builders emit the exact hooks")
	func anchorBuildersEmitExactBytes() {
		let placement = AnchorPlacement(side: .trailing, align: .end, offset: 4, flip: true, collisionPadding: 8)
		#expect(NativePrimitiveAttributes.anchor(placement).serialized == #" data-anchor="trailing end 4 flip 8""#)
		#expect(NativePrimitiveAttributes.anchorTo("trigger").serialized == #" data-anchor-to="trigger""#)
		let target = MintedDOMTarget("trigger")
		#expect(NativePrimitiveAttributes.anchorTo(target).serialized == " data-anchor-to=\"\(target.idToken)\"")
		#expect(NativePrimitiveAttributes.anchorMode(.css).serialized == #" data-webui-anchor-mode="css""#)
		#expect(NativePrimitiveAttributes.anchorMode(.js).serialized == #" data-webui-anchor-mode="js""#)
		#expect(NativePrimitiveAttributes.anchorMode(.cursor).serialized == #" data-webui-anchor-mode="cursor""#)
		#expect(NativePrimitiveAttributes.layer(.popover).serialized == #" data-webui-layer="popover""#)
		#expect(NativePrimitiveAttributes.layer(.positioned).serialized == #" data-webui-layer="positioned""#)
		#expect(NativeAnchorMode.allCases.map(\.rawValue) == ["css", "js", "cursor"])
		#expect(NativeLayerKind.allCases.map(\.rawValue) == ["popover", "positioned"])
	}

	@Test("css anchor hook names and area values match the css path")
	func anchorCSSHooksAreFrozen() {
		#expect(NativeAnchorCSS.anchorNameProbe == "--webui-anchor")
		#expect(NativeAnchorCSS.anchorNamePrefix == "--webui-a")
		#expect(NativeAnchorCSS.mintedAnchorName(3) == "--webui-a3")
		#expect(NativeAnchorCSS.anchorNameProperty == "anchor-name")
		#expect(NativeAnchorCSS.positionAnchorProperty == "position-anchor")
		#expect(NativeAnchorCSS.positionAreaProperty == "position-area")
		#expect(NativeAnchorCSS.positionTryFallbacksProperty == "position-try-fallbacks")
		#expect(NativeAnchorCSS.tryFallbacksValue == "flip-block, flip-inline, flip-block flip-inline")

		#expect(NativeAnchorCSS.positionAreaValue(side: .bottom, align: .start) == "bottom span-right")
		#expect(NativeAnchorCSS.positionAreaValue(side: .bottom, align: .end) == "bottom span-left")
		#expect(NativeAnchorCSS.positionAreaValue(side: .bottom, align: .center) == "bottom")
		#expect(NativeAnchorCSS.positionAreaValue(side: .top, align: .end) == "top span-left")
		#expect(NativeAnchorCSS.positionAreaValue(side: .left, align: .start) == "left span-bottom")
		#expect(NativeAnchorCSS.positionAreaValue(side: .left, align: .end) == "left span-top")
		#expect(NativeAnchorCSS.positionAreaValue(side: .right, align: .center) == "right")
		#expect(NativeAnchorCSS.positionAreaValue(side: .leading, align: .start, direction: .rtl) == "right span-bottom")
		#expect(NativeAnchorCSS.positionAreaValue(side: .trailing, align: .start, direction: .rtl) == "left span-bottom")
		#expect(NativeAnchorCSS.positionAreaValue(side: .leading, align: .start, direction: .ltr) == "left span-bottom")
	}

	// MARK: - morph-frozen builders

	@Test("morph-frozen hook builders emit the exact hooks")
	func morphHookBuildersEmitExactBytes() {
		#expect(NativePrimitiveAttributes.keyActivate.serialized == " data-key-activate")
		#expect(NativePrimitiveAttributes.keyActivate.isPresence)
		#expect(NativePrimitiveAttributes.toastExpire(milliseconds: 5000).serialized == #" data-toast-expire="5000""#)
		#expect(NativePrimitiveAttributes.toastExpire(milliseconds: -10).serialized == #" data-toast-expire="0""#)
		#expect(NativePrimitiveAttributes.submitOnEnter().serialized == " data-submit-on-enter")
		#expect(NativePrimitiveAttributes.submitOnEnter(.legacy).serialized == " data-submit-on-enter")
		#expect(NativePrimitiveAttributes.submitOnEnter(.plain).serialized == #" data-submit-on-enter="plain""#)
		#expect(NativePrimitiveAttributes.submitOnEnter(.meta).serialized == #" data-submit-on-enter="meta""#)
		#expect(NativePrimitiveAttributes.reorder(inputID: "order").serialized == #" data-reorder="order""#)
		let target = MintedDOMTarget("order")
		#expect(NativePrimitiveAttributes.reorder(target: target).serialized == " data-reorder=\"\(target.idToken)\"")
		#expect(NativePrimitiveAttributes.noRestore.serialized == " data-no-restore")
		#expect(NativePrimitiveAttributes.webuiKey("row-1").serialized == #" data-webui-key="row-1""#)
		#expect(NativePrimitiveAttributes.scrollKey("cell").serialized == #" data-scroll-key="cell""#)
		#expect(NativePrimitiveAttributes.layerOpen.serialized == " data-open")
		#expect(NativePrimitiveAttributes.layerOpen(serial: 3).serialized == #" data-open="3""#)
		#expect(NativePrimitiveAttributes.layerDismiss.serialized == " data-dismiss")
		#expect(NativePrimitiveAttributes.layerDismiss(layer: "menu").serialized == #" data-dismiss="menu""#)
	}

	// MARK: - escaping and the emit doors

	@Test("values escape through the framework's attribute escaping, exactly once")
	func valuesEscapeExactlyOnce() {
		let hostile = "a\"b<c>&d'e"
		#expect(htmlEscape(hostile) == "a&quot;b&lt;c&gt;&amp;d&#39;e")
		let dialog = NativePrimitiveAttributes.dialog(closeTarget: hostile)
		#expect(dialog.serialized == #" data-dialog="a&quot;b&lt;c&gt;&amp;d&#39;e""#)
		#expect(!dialog.serialized.contains("a\"b"), "a raw quote survived escaping: \(dialog.serialized)")
		#expect(NativePrimitiveAttributes.reorder(inputID: hostile).serialized == #" data-reorder="a&quot;b&lt;c&gt;&amp;d&#39;e""#)
		#expect(NativePrimitiveAttributes.webuiKey(hostile).serialized == #" data-webui-key="a&quot;b&lt;c&gt;&amp;d&#39;e""#)

		// unicode is not escaped; the byte set is only the five structural bytes.
		let unicode = "café ✓ 中文"
		#expect(htmlEscape(unicode) == unicode)
		#expect(NativePrimitiveAttributes.reorder(inputID: unicode).serialized == " data-reorder=\"\(unicode)\"")
	}

	@Test("the byte door, the render buffer and the typed bag agree with the string spelling")
	func everyEmitDoorMatchesTheStringSpelling() {
		let attributes: [NativePrimitiveAttribute] = [
			NativePrimitiveAttributes.dialog(),
			NativePrimitiveAttributes.dialog(closeTarget: "a\"b&<c>"),
			NativePrimitiveAttributes.keyActivate,
			NativePrimitiveAttributes.toastExpire(milliseconds: 250),
			NativePrimitiveAttributes.anchor(AnchorPlacement(side: .top, align: .center, offset: 2, flip: false, collisionPadding: 0)),
			NativePrimitiveAttributes.popover(.manual),
			NativePrimitiveAttributes.anchorTo("café ✓"),
		]
		for attribute in attributes {
			var bytes: [UInt8] = []
			attribute.writeAttribute(into: &bytes)
			#expect(String(decoding: bytes, as: UTF8.self) == attribute.serialized, "byte door drifted for \(attribute.name)")

			let bagHTML = Element(.div, [attribute.elementAttribute]).markup.html
			#expect(bagHTML == "<div\(attribute.serialized)></div>", "typed bag drifted for \(attribute.name): \(bagHTML)")

			var buffer = HTMLBuffer()
			buffer.beginElement("div")
			attribute.write(into: &buffer)
			buffer.endOpenTag()
			buffer.endElement()
			#expect(buffer.finish() == "<div\(attribute.serialized)></div>", "buffer door drifted for \(attribute.name)")
		}
	}

	// MARK: - js parity

	@Test("the engine tree reads every present hook under the swift constant's spelling")
	func jsSelectorsAgreeWithSwiftConstants() throws {
		let sources = try Self.engineSources()
		#expect(sources.count >= 8, "engine tree read as \(sources.count) js sources — the gate would pass vacuously")
		let all = try Self.engineText()
		let tokens = Self.dataTokens(in: all)

		for pair in Self.selectorPairs {
			let expected = pair.hook.rawValue
			if pair.forward {
				// a forward hook is not wired yet; it must not appear under a
				// drifted near-miss spelling in the engine tree.
				if expected.hasPrefix("data-") {
					let variants = tokens.filter { $0.hasPrefix(expected) && $0 != expected }
					#expect(
						variants.isEmpty,
						"forward hook \(expected) has a near-miss spelling in the engine tree: \(variants.sorted())"
					)
				}
			} else {
				#expect(pair.selector.contains(expected) || expected == "popover", "selector table drifted for \(expected)")
				#expect(
					all.contains(pair.selector),
					"\(expected) is not read by the engine tree (\(pair.jsFile) should contain `\(pair.selector)`)"
				)
			}
		}
	}

	@Test("the forward hooks are the documented pending kernel contract")
	func forwardHooksAreTheExpectedSet() {
		let forward = Set(Self.selectorPairs.filter(\.forward).map(\.hook))
		#expect(forward == [.popoverTarget, .popoverTargetAction, .popoverSync])
	}

	@Test("the engine tree and the sheet carry the css anchor hook names and fallback chain")
	func cssAnchorHooksAgreeWithTheSheetAndEngine() throws {
		let all = try Self.engineText()
		// the engine tree names an anchor (the bridge mints --webui-a<n> and sets
		// anchor-name / position-anchor; the fallback parses the declaration).
		for hook in [
			NativeAnchorCSS.anchorNameProbe,
			NativeAnchorCSS.anchorNamePrefix,
			NativeAnchorCSS.anchorNameProperty,
			NativeAnchorCSS.positionAnchorProperty,
		] {
			#expect(all.contains(hook), "engine tree does not reference css anchor hook `\(hook)`")
		}
		// the placement vocabulary (position-area per side/align, the
		// try-fallbacks chain and the four spans) lives in the sheet's
		// @supports (anchor-name) block since WA-12.
		let sheet = try String(
			contentsOf: Self.packageRoot.appendingPathComponent("designer/assets/design-system.css"),
			encoding: .utf8
		)
		for hook in [
			NativeAnchorCSS.anchorNameProperty,
			NativeAnchorCSS.positionAnchorProperty,
			NativeAnchorCSS.positionAreaProperty,
			NativeAnchorCSS.positionTryFallbacksProperty,
			NativeAnchorCSS.tryFallbacksValue,
			"@supports (anchor-name: --webui-anchor)",
			"anchor-scope: --webui-anchor",
		] {
			#expect(sheet.contains(hook), "design-system.css does not carry css anchor hook `\(hook)`")
		}
		for span in ["span-right", "span-left", "span-bottom", "span-top"] {
			#expect(sheet.contains(span), "design-system.css does not reference the position-area span `\(span)`")
		}
	}

	@Test("the native primitive contract file stays wasm-clean (no imports, Foundation-free)")
	func contractFileStaysWasmClean() throws {
		let url = Self.packageRoot.appendingPathComponent("Sources/WebUIWire/NativePrimitiveAttributes.swift")
		let source = try String(contentsOf: url, encoding: .utf8)
		let imports = source.matches(of: /(?m)^\s*import\s+[A-Za-z0-9_]+/)
		#expect(imports.isEmpty, "NativePrimitiveAttributes.swift imports a module: \(imports.map { String($0.output) })")
		#expect(!source.contains("NSObject") && !source.contains("NSString"), "objc bridge types entered the wire leaf")
		#expect(!source.contains("#selector"), "an objc selector entered the wire leaf")
	}
}
