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
		#expect(config.includeFrameworkIslands == true)
	}

	@Test("the pi5 2 GB preset requires a render token and leaves the upgrade gate off")
	func pi5PresetValues() {
		let config = WebUIServerConfig.pi5_2GB()
		#expect(config.requireRenderToken == true)
		#expect(config.requireSessionAtUpgrade == false)
		#expect(config.refreshPolicy == .default)
		#expect(config.includeFrameworkIslands == true)
	}

	@Test("the pi5 2 GB preset pins every documented §0.2 budget, including the 256 KiB POST ceiling")
	func pi5_2GBPresetMatchesDocumentedBudgets() {
		// `documentation/pi5_2gb_budgets.md:61` — "256 KiB buffered / 64 KiB
		// stream chunk". the buffered POST ceiling is `maxBodyBytes`.
		let config = WebUIServerConfig.pi5_2GB()
		#expect(config.maxBodyBytes == 262_144, "the buffered POST ceiling is 256 KiB")
		#expect(config.maxConnections == 64, "64 concurrent sockets")
		#expect(config.maxSessions == 128, "128 render sessions")
		#expect(config.maxFrameSize == 131_072, "128 KiB websocket frame cap")
		#expect(config.maxBinaryFrameSize == 131_072, "128 KiB binary (WUI2) frame cap")
		#expect(config.maxOutboundBytesPerSocket == 262_144, "256 KiB per-socket outbound ring")
		#expect(config.maxOutboundFramesPerSocket == 64, "64 frames in the outbound ring")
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
