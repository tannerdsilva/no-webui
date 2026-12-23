import Foundation
import Testing
import WebUI
import WebUIDesignSystem

// the WA-G1-fix source scan: the five retired overlay markers no longer ride on
// any shipped component, and the two fail-closed doors carry an unconditional
// warning (no `#if DEBUG`). the markup pins live beside their components
// (AnchorOverlayTests, WorkspaceShellTests, CoreMenuItemsTests,
// SwiftUISurfaceTests); this suite is the scan that keeps a retired emission
// from coming back.

@Suite("overlay door contract")
struct OverlayDoorContractTests {

	/// the component sources under `Sources/` (the shipped targets only: the
	/// wire leaf keeps the retired conformers as public vocabulary and is
	/// checked by NativePrimitiveContractTests).
	private func shippedSwiftSources() throws -> [(file: String, source: String)] {
		let root = FrozenSurface.packageRoot()
		let directories = [
			"Sources/WebUI",
			"Sources/WebUIDesignSystem",
			"Sources/WebUIBlocks",
			"Sources/WebUISmokeTest",
			"Sources/WebUIChart",
			"Sources/WebUIServer",
			"Sources/WebUIAuth",
		]
		var out: [(String, String)] = []
		for relative in directories {
			let directory = root.appendingPathComponent(relative)
			guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
			for name in names.sorted() where name.hasSuffix(".swift") {
				let source = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
				out.append(("\(relative)/\(name)", source))
			}
		}
		return out
	}

	@Test("no shipped component emits a retired overlay marker")
	func retiredOverlayMarkersAreGone() throws {
		let sources = try shippedSwiftSources()
		#expect(sources.count > 50, "the scan read \(sources.count) sources — it would pass vacuously")
		let retired: [(String, String)] = [
			("data-overlay-hover", "tooltip hover group (V1)"),
			("data-overlay-trigger", "dropdown local toggle (V2)"),
			("data-overlay-open-class", "dropdown open class (V2)"),
			("data-submenu-for", "menu submenu cascade (V3)"),
			("data-anchor-cursor", "menu cursor marker (N2)"),
		]
		for (file, source) in sources {
			for (token, why) in retired {
				#expect(!source.contains(token), "\(file) still spells `\(token)` — the retired \(why)")
			}
			// the short builder spellings the `.data(name: …)` door emits.
			for short in ["\"overlay-hover\"", "\"overlay-trigger\"", "\"overlay-open-class\"", "\"submenu-for\"", "\"anchor-cursor\""] {
				#expect(!source.contains(".data(name: \(short)"), "\(file) still emits .data(name: \(short))")
			}
		}
	}

	@Test("the fail-closed doors warn unconditionally (no #if DEBUG gate)")
	func failClosedWarningsAreUnconditional() throws {
		let root = FrozenSurface.packageRoot()
		let menu = try String(contentsOf: root.appendingPathComponent("Sources/WebUI/Menu.swift"), encoding: .utf8)
		#expect(menu.contains("Logger(label: \"webui.menu\").warning("), "Menu lost its submenu warning")
		#expect(menu.contains("nested submenu rows are not rendered"), "the menu warning does not name the dropped tree")
		#expect(!menu.contains("#if DEBUG"), "the menu warning is DEBUG-gated")
		let dialog = try String(contentsOf: root.appendingPathComponent("Sources/WebUI/Dialog.swift"), encoding: .utf8)
		#expect(dialog.contains("Logger(label: \"webui.dialog\").warning("), "Dialog lost its modal-overlay warning")
		#expect(dialog.contains("WebUILightbox(modal: true)"), "the dialog warning does not name the native door")
		#expect(!dialog.contains("#if DEBUG"), "the dialog warning is DEBUG-gated")
	}

	@Test("the sheet carries the placed dropdown's open state and the tooltip hover door")
	func sheetCarriesTheNativeDropdownRules() throws {
		let sheet = try String(
			contentsOf: FrozenSurface.packageRoot().appendingPathComponent("designer/assets/design-system.css"),
			encoding: .utf8
		)
		// whitespace runs collapsed to one space, so a rule asserted as one
		// string still reads as the sheet's own css.
		let compact = sheet.split(whereSeparator: \.isWhitespace).joined(separator: " ")
		#expect(compact.contains(".dropdown__panel:popover-open { display: block; }"),
			"the placed dropdown panel's open state is missing from the sheet")
		#expect(compact.contains(".tooltip-container:hover .tooltip, .tooltip-container:focus-within .tooltip { opacity: 1; }"),
			"the tooltip hover door is missing from the sheet")
		#expect(!compact.contains("[data-overlay-trigger]"), "the retired overlay-trigger selector is back in the sheet")
		#expect(!compact.contains(".tooltip[data-anchor]"), "a tooltip anchor-hide rule is back in the sheet")
	}
}
