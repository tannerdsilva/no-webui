import Testing
import WebUIServer

// MARK: - WebUIServerConfig defaults
//
// the 2.0 flip: render tokens are required by default (`requireRenderToken ==
// true`), the accept-time session gate is off by default
// (`requireSessionAtUpgrade == false`), the pi5 preset requires tokens too,
// and `refreshPolicy` stays the policy's own `.default`.

@Suite("WebUIServerConfig defaults")
struct ConfigDefaultsTests {

	@Test("a default config requires a render token and leaves the upgrade gate off")
	func defaultConfigValues() {
		let config = WebUIServerConfig()
		#expect(config.requireRenderToken == true)
		#expect(config.requireSessionAtUpgrade == false)
		#expect(config.refreshPolicy == .default)
	}

	@Test("the pi5 2 GB preset requires a render token and leaves the upgrade gate off")
	func pi5PresetValues() {
		let config = WebUIServerConfig.pi5_2GB()
		#expect(config.requireRenderToken == true)
		#expect(config.requireSessionAtUpgrade == false)
		#expect(config.refreshPolicy == .default)
	}

	@Test("a 1.x host can opt out of render tokens explicitly")
	func explicitOptOut() {
		let config = WebUIServerConfig(requireRenderToken: false)
		#expect(config.requireRenderToken == false)
		#expect(config.requireSessionAtUpgrade == false)
		#expect(config.refreshPolicy == .default)
	}

	@Test("the accept-time session gate is settable at init")
	func explicitSessionGate() {
		let config = WebUIServerConfig(requireSessionAtUpgrade: true)
		#expect(config.requireSessionAtUpgrade == true)
		#expect(config.requireRenderToken == true)
	}

	@Test("both token knobs are mutable after init")
	func knobsAreMutable() {
		var config = WebUIServerConfig()
		config.requireRenderToken = false
		config.requireSessionAtUpgrade = true
		#expect(config.requireRenderToken == false)
		#expect(config.requireSessionAtUpgrade == true)
	}
}
