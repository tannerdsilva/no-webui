import Foundation
import Synchronization
import Testing
import WebUIWire

// MARK: - T08: the island style scope, the patch bridge, the unified mint
//
// three promises, pinned here:
//
// 1. `Island` and `InteractiveIsland` carry a `Styles` scope defaulted to
//    `EmptyStyleScope`, so "renders no styles" is a spelling, not an absence,
//    and a conformer that names no scope still compiles.
// 2. `FragmentUpdate(FragmentPatch)` bridges a handler's typed patch onto the
//    wire frame, rendering the patch's `ViewNode` exactly once — inside the
//    initializer — and spelling the same bytes a hand-written string frame
//    spells.
// 3. `DOMTarget` mints through `StyleHash`, and the tokens did not move.

// MARK: - scope fixtures

/// one concrete style, so a scope that declares something has something to
/// declare: `.display(.flex)`.
private let flexStyle = Style([.display(.flex)])

/// a component-scoped catalog: the shape a component, page or island uses.
private enum FlexScope: StyleScope {
	static var allStyles: [Style] { [flexStyle] }
}

/// a static island that names no scope at all: the default must apply.
private struct UnscopedIsland: Island {
	static let name = "unscoped"
	static func body(_ input: String, width: Int?) -> ViewNode { .empty }
}

/// a static island that declares its catalog.
private struct ScopedIsland: Island {
	typealias Styles = FlexScope
	static let name = "scoped"
	static func body(_ input: String, width: Int?) -> ViewNode { .empty }
}

/// an interactive island that names no scope: the default must apply here too.
private struct UnscopedInteractiveIsland: InteractiveIsland {
	static let name = "unscoped-interactive"
	static func initialState(from input: String) -> Int { 0 }
	static func body(_ state: Int, width: Int?) -> ViewNode { .empty }
}

/// an interactive island that declares its catalog.
private struct ScopedInteractiveIsland: InteractiveIsland {
	typealias Styles = FlexScope
	static let name = "scoped-interactive"
	static func initialState(from input: String) -> Int { 0 }
	static func body(_ state: Int, width: Int?) -> ViewNode { .empty }
}

/// compile-time proof that the default associated type resolved.
///
/// the same-type constraint is the assertion: this call only type-checks when
/// `I.Styles` is *exactly* `EmptyStyleScope`, not merely some empty scope.
private func isEmptyScopeDefault<I: Island>(_: I.Type) -> Bool where I.Styles == EmptyStyleScope {
	I.Styles.allStyles.isEmpty
}

/// the interactive twin of ``isEmptyScopeDefault(_:)``.
private func isEmptyScopeDefault<I: InteractiveIsland>(_: I.Type) -> Bool where I.Styles == EmptyStyleScope {
	I.Styles.allStyles.isEmpty
}

// MARK: - target fixtures

/// a raw-value enum target: the conditional conformance witnesses `idToken`.
///
/// the declaration is deprecated on purpose: two cases below pin the raw-value
/// mint (`i-n2rfb1bp` for the seed `main`), which stays a wire contract for as
/// long as the door exists, and a pin of a deprecated door reads as one.
@available(*, deprecated, message: "pins the raw-value enum door: its mint stays a wire contract until 12.0")
private enum PageRegion: String, DOMTarget {
	case main
}

// MARK: - the suite

@Suite("island scope and patch")
struct IslandScopeAndPatchTests {

	// MARK: the Styles default

	@Test("a static island that names no scope defaults to EmptyStyleScope")
	func staticIslandDefaultsToEmptyScope() {
		// the helper's where-clause is the proof the default applied; the
		// expectation then reads the resolved catalog.
		#expect(isEmptyScopeDefault(UnscopedIsland.self))
		#expect(UnscopedIsland.Styles.allStyles.isEmpty)
	}

	@Test("an interactive island that names no scope defaults to EmptyStyleScope")
	func interactiveIslandDefaultsToEmptyScope() {
		#expect(isEmptyScopeDefault(UnscopedInteractiveIsland.self))
		#expect(UnscopedInteractiveIsland.Styles.allStyles.isEmpty)
	}

	@Test("a static island that declares a scope exposes it")
	func staticIslandExposesDeclaredScope() {
		#expect(ScopedIsland.Styles.allStyles == [flexStyle])
		#expect(ScopedIsland.Styles.allStyles.count == 1)
		#expect(ScopedIsland.Styles.allStyles != UnscopedIsland.Styles.allStyles)
	}

	@Test("an interactive island that declares a scope exposes it")
	func interactiveIslandExposesDeclaredScope() {
		#expect(ScopedInteractiveIsland.Styles.allStyles == [flexStyle])
	}

	// MARK: the patch bridge

	/// the content every content-carrying case renders: one paragraph.
	private var content: ViewNode {
		ViewNode.element(tag: .p, attributes: [], children: .text("body"))
	}

	/// the markup ``content`` must render to — the literal, not "non-empty".
	private let renderedContent = "<p>body</p>"

	@Test("a replace patch bridges to an op-less frame carrying the rendered content")
	func replacePatch() {
		let target = MintedDOMTarget("hero")
		let update = FragmentUpdate(FragmentPatch.replace(targetToken: target.idToken, content: content))
		#expect(update.id == "i-3u9q06ya")
		#expect(update.op == nil)
		#expect(update.html == renderedContent)
		#expect(update.text == nil)
		#expect(update.before == nil)
		// byte-identical to the string spelling of the same frame
		#expect(update == FragmentUpdate(id: target.idToken, html: renderedContent))
	}

	@Test("a morph patch bridges to a morph frame carrying the rendered content")
	func morphPatch() {
		let target = MintedDOMTarget("hero")
		let update = FragmentUpdate(FragmentPatch.morph(targetToken: target.idToken, content: content, transition: false))
		#expect(update.id == "i-3u9q06ya")
		#expect(update.op == .morph)
		#expect(update.html == renderedContent)
		#expect(update.transition == false)
		#expect(update == FragmentUpdate.morph(id: target.idToken, html: renderedContent, transition: false))
	}

	@Test("an append patch bridges to an append frame with its before anchor")
	func appendPatch() {
		let target = MintedDOMTarget("hero")
		let update = FragmentUpdate(
			FragmentPatch.append(targetToken: target.idToken, content: content, before: "row-2", transition: true)
		)
		#expect(update.id == "i-3u9q06ya")
		#expect(update.op == .append)
		#expect(update.html == renderedContent)
		#expect(update.before == "row-2")
		#expect(update.transition == true)
		#expect(
			update == FragmentUpdate.append(
				id: target.idToken,
				html: renderedContent,
				before: "row-2",
				transition: true
			)
		)
	}

	@Test("a text patch bridges to a text frame with no markup")
	func textPatch() {
		let target = MintedDOMTarget("hero")
		let update = FragmentUpdate(FragmentPatch.text(targetToken: target.idToken, value: "42"))
		#expect(update.id == "i-3u9q06ya")
		#expect(update.op == .text)
		#expect(update.text == "42")
		#expect(update.html.isEmpty)
		#expect(update == FragmentUpdate.text(id: target.idToken, value: "42"))
	}

	@Test("a remove patch bridges to a remove frame and renders nothing")
	@available(*, deprecated, message: "pins the raw-value enum door's mint")
	func removePatch() {
		let target = PageRegion.main
		let update = FragmentUpdate(FragmentPatch.remove(targetToken: target.idToken))
		#expect(update.id == "i-n2rfb1bp")
		#expect(update.op == .remove)
		#expect(update.html.isEmpty)
		#expect(update.text == nil)
		#expect(update == FragmentUpdate.remove(id: target.idToken))
	}

	// MARK: render-once

	@Test("the bridge renders a patch's content exactly once, inside the initializer")
	func rendersContentOnce() {
		let renders = Mutex(0)
		let counted = ViewNode.rawRender { buffer in
			renders.withLock { $0 += 1 }
			buffer.append("[counted]")
		}
		let target = MintedDOMTarget("hero")

		for patch in [
			FragmentPatch.replace(targetToken: target.idToken, content: counted),
			FragmentPatch.morph(targetToken: target.idToken, content: counted),
			FragmentPatch.append(targetToken: target.idToken, content: counted),
		] {
			renders.withLock { $0 = 0 }
			let update = FragmentUpdate(patch)
			#expect(update.html == "[counted]")
			#expect(renders.withLock { $0 } == 1)
		}

		// the non-content cases never walk the arena at all
		renders.withLock { $0 = 0 }
		_ = FragmentUpdate(FragmentPatch.text(targetToken: target.idToken, value: "x"))
		_ = FragmentUpdate(FragmentPatch.remove(targetToken: target.idToken))
		#expect(renders.withLock { $0 } == 0)
	}

	// MARK: the DOMTarget overloads

	@Test("a DOMTarget factory and its string twin produce byte-identical frames")
	func domTargetOverloadsMatchStringFactories() throws {
		let target = MintedDOMTarget("hero")
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]

		let pairs: [(FragmentUpdate, FragmentUpdate)] = [
			(
				.append(target, html: "<i>x</i>", before: "row-1", transition: false),
				.append(id: target.idToken, html: "<i>x</i>", before: "row-1", transition: false)
			),
			(
				.text(target, value: "7", transition: true),
				.text(id: target.idToken, value: "7", transition: true)
			),
			(
				.morph(target, html: "<b>y</b>"),
				.morph(id: target.idToken, html: "<b>y</b>")
			),
			(
				.remove(target),
				.remove(id: target.idToken)
			),
		]

		for (typed, texted) in pairs {
			#expect(typed == texted)
			let typedBytes = try encoder.encode(typed)
			let textedBytes = try encoder.encode(texted)
			#expect(typedBytes == textedBytes)
		}
	}

	@Test("the raw-value enum door still mints through the unified hash")
	@available(*, deprecated, message: "pins the raw-value enum door's mint")
	func rawValueEnumMinting() {
		#expect(PageRegion.main.idToken == "i-n2rfb1bp")
		#expect(MintedDOMTarget("hero").idToken == "i-3u9q06ya")
	}
}
