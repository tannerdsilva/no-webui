import Testing
import Foundation
import WebUI

// MARK: - Engine boot contract (next-architecture p0)
//
// this file also covered the wasm flavor; that flavor was deleted with the
// monolith client (see NEXT_ARCHITECTURE.md) — the engine is the framework's
// client runtime, and `ClientBoot` now describes only that path.

@Test("the engine head contract is the config meta plus the engine script")
func engineHeadMarkup() {
	let boot = ClientBoot(config: RuntimeConfig(wsUrl: "ws://example.com/ws"))
	let head = boot.headMarkup()
	#expect(head.contains("<meta name=\"webui-config\""))
	#expect(head.contains("ws://example.com/ws"))
	#expect(head.contains("<script src=\"/ui/webui-engine.js\"></script>"))
	#expect(!head.contains("webui-wasm"))
	#expect(!head.contains("webui-client.js"))
}

@Test("the head markup always carries a config meta so the meta-driven auto-boot fires")
func engineEmptyConfigMeta() {
	let head = ClientBoot().headMarkup()
	#expect(head.contains("content=\"{}\""))
}

@Test("WebUIAssets.kernel embeds the engine, comment-free")
func engineAssetEmbedded() {
	#expect(WebUIAssets.kernel.contains("WebUIEngine"))
	#expect(WebUIAssets.kernel.contains("createFragmentPatcher"))
	#expect(!WebUIAssets.kernel.contains("/*"))
	#expect(!WebUIAssets.kernel.contains("WebUIRuntime"))
}

@Test("WebUIAssets.shell embeds the offline shell, comment-free")
func shellAssetEmbedded() {
	#expect(WebUIAssets.shell.contains("webui-shell-v3-"))
	#expect(WebUIAssets.shell.contains("webui-sw-v3"))
	#expect(!WebUIAssets.shell.contains("webui-shell-v2-"))
	#expect(!WebUIAssets.shell.contains("webui-engine-ext.js"))
	#expect(WebUIAssets.shell.contains("indexOf('webui-shell-')"))
	#expect(WebUIAssets.shell.contains("clients.claim"))
	#expect(WebUIAssets.shell.contains("__WEBUI_PRECACHE__"))
	#expect(WebUIAssets.shell.contains("X-WebUI-Served-By"))
	#expect(!WebUIAssets.shell.contains("/*"))
}
// MARK: - D21: the development HUD

@Test("devHUD is absent by default and emits one json key when set")
func devHUDConfig() {
	#expect(RuntimeConfig().encodedJSON() == "{}")
	#expect(RuntimeConfig().isEmpty)
	#expect(RuntimeConfig(devHUD: true).encodedJSON() == "{\"devHUD\":true}")
	#expect(RuntimeConfig(devHUD: false).encodedJSON() == "{\"devHUD\":false}")
	#expect(!RuntimeConfig(devHUD: false).isEmpty)
}

@Test("the dev HUD asset is embedded comment-free and fetched only behind the flag")
func devHUDAssetEmbedded() {
	#expect(WebUIAssets.devHUD.contains("WebUIEngineDevHUD"))
	#expect(WebUIAssets.devHUD.contains("WEBUI DEV HUD"))
	#expect(!WebUIAssets.devHUD.contains("/*"))
	#expect(!WebUIAssets.devHUD.contains("//"))
	#expect(WebUIAssets.kernel.contains("config.devHUD===true"))
	#expect(WebUIAssets.kernel.contains("/ui/webui-dev-hud.js"))
}
