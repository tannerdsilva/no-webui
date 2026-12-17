import Testing
import Foundation

// hardening red R03: the consumer skill teaches a hand-rolled NIO host instead
// of the declarative `WebApp` / `@WebSceneBuilder` door that already exists at
// base (`Sources/WebUIServer/WebApp.swift`). `skills/webui-design-system/SKILL.md`
// "Serve your page" tells authors to model a `NIOTypedWebSocketServerUpgrader`
// pipeline on `WebUIExample/main.swift` and never names `WebApp` or its scene
// builder. these checks pin the doc text; they go green when the serving
// section is rewritten around the real door.

@Suite("HardeningRedR03Tests")
struct HardeningRedR03Tests {
	private static let packageRoot = FrozenSurface.packageRoot()
	private static let skillPath = "skills/webui-design-system/SKILL.md"

	private static func skillSource() -> String? {
		let url = packageRoot.appendingPathComponent(skillPath)
		return try? String(contentsOf: url, encoding: .utf8)
	}

	// one `## ` section, from its heading line up to the next `## ` heading.
	private static func section(_ marker: String, in source: String) -> String? {
		let lines = source.components(separatedBy: "\n")
		guard let start = lines.firstIndex(where: { $0.hasPrefix("## ") && $0.contains(marker) }) else {
			return nil
		}
		var collected = [lines[start]]
		for line in lines[(start + 1)...] {
			if line.hasPrefix("## ") { break }
			collected.append(line)
		}
		return collected.joined(separator: "\n")
	}

	@Test("the serving section teaches WebApp and @WebSceneBuilder")
	func servingSectionTeachesWebApp() {
		guard let source = Self.skillSource() else {
			Issue.record("could not read \(Self.skillPath) under \(Self.packageRoot.path)")
			return
		}
		guard let serving = Self.section("Serve your page", in: source) else {
			Issue.record("the 'Serve your page' section is missing from \(Self.skillPath)")
			return
		}
		let namesWebApp = serving.contains("WebApp")
		#expect(namesWebApp,
			"the serving section never names WebApp; the declarative server door stays discoverable only in Sources/WebUIServer/WebApp.swift")
		let namesSceneBuilder = serving.contains("@WebSceneBuilder")
		#expect(namesSceneBuilder,
			"the serving section never names @WebSceneBuilder; the scene builder is the real route door")
	}

	@Test("the skill no longer routes consumers to a hand-rolled NIO pipeline")
	func skillDropsHandRolledNIORecipe() {
		guard let source = Self.skillSource() else {
			Issue.record("could not read \(Self.skillPath) under \(Self.packageRoot.path)")
			return
		}
		let mentionsRawUpgrader = source.contains("NIOTypedWebSocketServerUpgrader")
		#expect(!mentionsRawUpgrader,
			"the skill still tells authors to assemble a raw NIOTypedWebSocketServerUpgrader pipeline")
		let mentionsPipelineConfig = source.contains("NIOUpgradableHTTPServerPipelineConfiguration")
		#expect(!mentionsPipelineConfig,
			"the skill still tells authors to wire NIOUpgradableHTTPServerPipelineConfiguration by hand")
		let saysModelNIOServer = source.contains("Model your NIO server")
		#expect(!saysModelNIOServer,
			"the skill still points authors at a hand-rolled NIO server instead of the WebApp door")
	}
}
