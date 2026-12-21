import Testing
import Foundation
import WebUI
import WebUIDesignSystem

// the D2 input slice's gate: modifier clicks, the declarative keymap, the
// multi-mime clipboard and cross-container drag.
//
// the Swift half pins the wire shapes (KeyChord/Mod, EventData's key fields,
// the Kanban markup contract); the engine half pins the two behaviours that
// cannot be observed without a browser (the modifier bailout and the
// synchronous keymap claim). the browser gate itself is
// `designer/desktop-input-probe.mjs`, which drives the real assets.

@Suite("keymap and input")
struct KeymapAndInputTests {
	private static let packageRoot = FrozenSurface.packageRoot()

	private static func read(_ relative: String) throws -> String {
		try String(
			contentsOf: packageRoot.appendingPathComponent(relative),
			encoding: .utf8
		)
	}

	// MARK: - Keymap

	@Test("primary resolves to command on macOS and control elsewhere")
	func primaryNormalizesPerPlatform() {
		let chord = KeyChord(key: "s", mods: [.primary])
		#expect(chord.resolved(for: .macOS).mods == [.command])
		#expect(chord.resolved(for: .other).mods == [.control])
		#expect(KeymapPlatform(hint: "macos") == .macOS)
		#expect(KeymapPlatform(hint: "darwin") == .macOS)
		#expect(KeymapPlatform(hint: "windows") == .other)
		#expect(KeymapPlatform(hint: nil) == nil)
		#expect(Mod(wireNames: ["primary"]).normalized(for: .macOS) == [.command])
		#expect(Mod(wireNames: ["shift", "alt"]).wireNames == ["shift", "option"])
	}

	@Test("a chord matches an exact modifier set, key or code")
	func chordMatchingIsExact() {
		let save = KeyChord(key: "s", mods: [.primary])
		#expect(save.matches(key: "s", code: "KeyS", mods: [.command], platform: .macOS))
		#expect(save.matches(key: "S", code: "KeyS", mods: [.command], platform: .macOS))
		#expect(save.matches(key: "s", code: "KeyS", mods: [.control], platform: .other))
		#expect(!save.matches(key: "s", code: "KeyS", mods: [.command, .shift], platform: .macOS))
		#expect(!save.matches(key: "s", code: "KeyS", mods: [], platform: .macOS))
		#expect(!save.matches(key: "z", code: "KeyZ", mods: [.command], platform: .macOS))

		let physical = KeyChord(code: "KeyS", mods: [.shift])
		#expect(physical.matches(key: "S", code: "KeyS", mods: [.shift], platform: .macOS))
		#expect(!physical.matches(key: "s", code: "KeyS", mods: [], platform: .macOS))
	}

	@Test("the matcher skips an IME composition")
	func matcherSkipsComposition() {
		let keymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
		])
		#expect(keymap.match(key: "s", code: "KeyS", mods: [.command], platform: .macOS)?.action == "save")
		#expect(keymap.match(key: "s", code: "KeyS", mods: [.command], isComposing: true, platform: .macOS) == nil)
	}

	@Test("resolution keeps the first binding for a duplicate chord")
	func resolutionDropsDuplicates() {
		let keymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
			KeyBinding(KeyChord(key: "s", mods: [.command]), action: "shadow", component: ComponentID(seed: "other")),
		])
		let resolved = keymap.resolved(for: .macOS)
		#expect(resolved.count == 1)
		#expect(resolved.first?.action == "save")
		#expect(keymap.match(key: "s", code: "KeyS", mods: [.command], platform: .macOS)?.action == "save")
	}

	@Test("the boot table is compact and keeps primary unresolved")
	func keymapJSONShape() {
		let keymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
			KeyBinding(KeyChord(key: "Tab"), action: "next", component: ComponentID(seed: "nav")),
			KeyBinding(KeyChord(code: "KeyZ", mods: [.primary]), action: "undo", component: ComponentID(seed: "editor")),
		])
		let editor = ComponentID(seed: "editor").value
		let nav = ComponentID(seed: "nav").value
		#expect(
			keymap.encodedJSON()
				== "[{\"key\":\"s\",\"mods\":[\"primary\"],\"action\":\"save\",\"component\":\"\(editor)\"},"
				+ "{\"key\":\"Tab\",\"action\":\"next\",\"component\":\"\(nav)\"},"
				+ "{\"code\":\"KeyZ\",\"mods\":[\"primary\"],\"action\":\"undo\",\"component\":\"\(editor)\"}]"
		)
	}

	// MARK: - KeyBinding.ignoresEditable

	@Test("a key binding defaults to declining while editable and carries the flag through resolution")
	func keyBindingIgnoresEditable() {
		let chord = KeyChord(key: "s", mods: [.primary])
		let declining = KeyBinding(chord, action: "save", component: ComponentID(seed: "editor"))
		#expect(declining.ignoresEditable == false)
		#expect(!declining.resolved(for: .macOS).ignoresEditable)

		let optIn = KeyBinding(chord, action: "send", component: ComponentID(seed: "editor"), ignoresEditable: true)
		#expect(optIn.ignoresEditable == true)
		let resolved = optIn.resolved(for: .macOS)
		#expect(resolved.ignoresEditable == true)
		#expect(resolved.chord.mods == [.command])
	}

	@Test("the matcher honors the editable context: declining bindings skip, opted-in fire")
	func matchRespectsEditable() {
		let keymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
			KeyBinding(KeyChord(key: "Enter", mods: [.primary]), action: "send", component: ComponentID(seed: "editor"), ignoresEditable: true),
		])
		// outside an editable target both match
		#expect(keymap.match(key: "s", code: "KeyS", mods: [.command], platform: .macOS)?.action == "save")
		#expect(keymap.match(key: "Enter", code: "Enter", mods: [.command], platform: .macOS)?.action == "send")
		// inside an editable target the default binding declines, the opted-in one still fires
		#expect(keymap.match(key: "s", code: "KeyS", mods: [.command], platform: .macOS, editable: true) == nil)
		#expect(keymap.match(key: "Enter", code: "Enter", mods: [.command], platform: .macOS, editable: true)?.action == "send")
	}

	@Test("the wire table emits ignoresEditable only for opt-in bindings")
	func encodedJSONIgnoresEditable() {
		let editor = ComponentID(seed: "editor").value
		let defaultKeymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
		])
		#expect(
			defaultKeymap.encodedJSON()
				== "[{\"key\":\"s\",\"mods\":[\"primary\"],\"action\":\"save\",\"component\":\"\(editor)\"}]"
		)
		#expect(!defaultKeymap.encodedJSON().contains("ignoresEditable"))

		let optIn = Keymap([
			KeyBinding(KeyChord(key: "Enter", mods: [.primary]), action: "send", component: ComponentID(seed: "editor"), ignoresEditable: true),
		])
		#expect(
			optIn.encodedJSON()
				== "[{\"key\":\"Enter\",\"mods\":[\"primary\"],\"action\":\"send\",\"component\":\"\(editor)\",\"ignoresEditable\":true}]"
		)
	}

	@Test("Codable round-trips ignoresEditable and decodes legacy rows as false")
	func codableRoundTripsIgnoresEditable() throws {
		let optIn = KeyBinding(
			KeyChord(key: "Enter", mods: [.primary]),
			action: "send",
			component: ComponentID(seed: "editor"),
			ignoresEditable: true
		)
		let encoded = try JSONEncoder().encode(optIn)
		// the CodingKeys spelling is part of the wire contract: an encoder that
		// omits the key (or renames it) silently drops the stored bit, yet a
		// symmetric round-trip alone would not notice a renamed key.
		let encodedJSON = String(decoding: encoded, as: UTF8.self)
		#expect(encodedJSON.contains("\"ignoresEditable\":true"), "got \(encodedJSON)")
		let decoded = try JSONDecoder().decode(KeyBinding.self, from: encoded)
		#expect(decoded == optIn)
		#expect(decoded.ignoresEditable == true)

		let declining = KeyBinding(
			KeyChord(key: "s", mods: [.primary]),
			action: "save",
			component: ComponentID(seed: "editor")
		)
		// equality must see the bit, or `decoded == optIn` above is toothless:
		// these two differ only in ignoresEditable.
		let optInTwin = KeyBinding(
			KeyChord(key: "s", mods: [.primary]),
			action: "save",
			component: ComponentID(seed: "editor"),
			ignoresEditable: true
		)
		#expect(optInTwin != declining)
		let defaultDecoded = try JSONDecoder().decode(KeyBinding.self, from: try JSONEncoder().encode(declining))
		#expect(defaultDecoded.ignoresEditable == false)

		// legacy encoded JSON without the key decodes as false.
		let editor = ComponentID(seed: "editor").value
		let legacy = "{\"chord\":{\"key\":\"s\",\"mods\":[\"primary\"]},\"action\":\"save\",\"component\":\"\(editor)\"}"
		let legacyDecoded = try JSONDecoder().decode(KeyBinding.self, from: Data(legacy.utf8))
		#expect(legacyDecoded.ignoresEditable == false)
		#expect(legacyDecoded.action == "save")
	}

	// MARK: - RuntimeConfig

	@Test("RuntimeConfig carries the platform hint and the keymap")
	func runtimeConfigCarriesKeymap() {
		let keymap = Keymap([
			KeyBinding(KeyChord(key: "s", mods: [.primary]), action: "save", component: ComponentID(seed: "editor")),
		])
		let config = RuntimeConfig(platform: "macos", keymap: keymap)
		let json = config.encodedJSON()
		#expect(json.contains("\"platform\":\"macos\""))
		#expect(json.contains("\"keymap\":[{\"key\":\"s\",\"mods\":[\"primary\"]"))
		#expect(!config.isEmpty)
		#expect(RuntimeConfig().isEmpty)
		#expect(!RuntimeConfig().encodedJSON().contains("\"platform\""))
		#expect(!RuntimeConfig().encodedJSON().contains("\"keymap\""))
	}

	// MARK: - EventData

	@Test("EventData reads code, repeat, composition and both flag spellings")
	func eventDataReadsKeyboardFields() {
		let event = EventData(component: ComponentID(seed: "c"), event: .keydown, data: [
			"key": .string("s"),
			"code": .string("KeyS"),
			"repeat": .bool(true),
			"isComposing": .bool(false),
			"metaKey": .bool(true),
			"shiftKey": .string("false"),
			"ctrlKey": .string("true"),
		])
		#expect(event.code == "KeyS")
		#expect(event.isRepeat == true)
		#expect(event.isComposing == false)
		#expect(event.modifiers.contains(.command))
		#expect(event.modifiers.contains(.control))
		#expect(!event.modifiers.contains(.shift))

		let payload = event.keyboard()
		#expect(payload.key == "s")
		#expect(payload.code == "KeyS")
		#expect(payload.isRepeat)
		#expect(!payload.isComposing)
		#expect(payload.modifiers == [.command, .control])
	}

	@Test("a click payload's boolean modifier flags decode through the same reader")
	func clickModifiersDecode() {
		let event = EventData(component: ComponentID(seed: "c"), event: .click, data: [
			"targetId": .string("row-3"),
			"shiftKey": .bool(true),
			"metaKey": .bool(true),
		])
		#expect(event.targetID == "row-3")
		#expect(event.modifiers == [.shift, .command])
	}

	@Test("a paste payload carries every text mime the clipboard exposed")
	func pastePayloadIsMultiMime() {
		let event = EventData(component: ComponentID(seed: "c"), event: .paste, data: [
			"text": .string("hi"),
			"html": .string("<b>hi</b>"),
			"data": .object([
				"text/plain": .string("hi"),
				"text/html": .string("<b>hi</b>"),
			]),
		])
		let payload = event.paste()
		#expect(payload.text == "hi")
		#expect(payload.html == "<b>hi</b>")
		#expect(payload.data["text/plain"] == "hi")
		#expect(payload.data["text/html"] == "<b>hi</b>")
	}

	// MARK: - Clipboard

	@Test("ClipboardRich serializes a mime and its payload")
	func clipboardRichShape() {
		#expect(ClipboardRich(payload: "<b>hi</b>").attribute().value == "text/html|<b>hi</b>")
		#expect(ClipboardRich(payload: "# hi", mime: "text/markdown").attribute().value == "text/markdown|# hi")
		#expect(ClipboardRich(payload: "x", mime: "image/png").attribute().value == "text/html|x")
	}

	@Test("the clipboard modifier emits both representations")
	func clipboardModifierEmitsRichAttribute() {
		let html = Text("copy")
			.clipboard("hi", rich: "<b>hi</b>")
			.markup
			.html
		#expect(html.contains("data-copy=\"hi\""))
		#expect(html.contains("data-copy-rich=\"text/html|&lt;b&gt;hi&lt;/b&gt;\""))
	}

	// MARK: - Kanban

	@Test("WebUIKanban arms cross-column drag when it has an id")
	func kanbanArmsCrossColumnDrag() {
		let board = WebUIKanban(columns: [
			.init("Todo", cards: [.init("A"), .init("B", wip: true)]),
			.init("Done", cards: [.init("C")]),
		], id: "board")
		let html = board.markup.html
		// 11.0: the drag pair is a minted group, and every column, body and card
		// is addressed structurally off the board's own token. the readable board
		// id names the root only; a child id is never a spelled suffix.
		let token = MintedDOMTarget("board").token
		#expect(html.contains("data-drag-source=\"dg-"))
		#expect(html.contains("data-drop-target=\"dg-"))
		#expect(html.contains("draggable=\"true\""))
		#expect(html.contains("id=\"\(token.child("kanban.column").child(0).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.column").child(1).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.body").child(0).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.body").child(1).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.card").child(0).child(0).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.card").child(0).child(1).domID)\""))
		#expect(html.contains("id=\"\(token.child("kanban.card").child(1).child(0).domID)\""))
		// each hidden input is named by the attribute that posts it, so the
		// reorder and drop payloads cannot drift from the element they address.
		let dropInput = Self.attributeValue("data-drop-input", in: html)
		#expect(!dropInput.isEmpty)
		#expect(html.contains("<input id=\"\(dropInput)\" type=\"hidden\" name=\"cards\" value=\"\">"))
		let reorder = Self.attributeValue("data-reorder", in: html)
		#expect(!reorder.isEmpty)
		#expect(html.contains("<input id=\"\(reorder)\" type=\"hidden\" name=\"order\" value=\"\">"))
	}

	/// the value of one rendered attribute (first occurrence), for a test that
	/// must prove two attributes name the same element without spelling either.
	private static func attributeValue(_ name: String, in html: String) -> String {
		guard let start = html.range(of: "\(name)=\"") else { return "" }
		return String(html[start.upperBound...].prefix(while: { $0 != "\"" }))
	}

	@Test("an id-less Kanban promises no drag")
	func kanbanWithoutIDIsInert() {
		let board = WebUIKanban(columns: [.init("Todo", cards: [.init("A")])])
		let html = board.markup.html
		#expect(!html.contains("data-drag-source"))
		#expect(!html.contains("data-drop-target"))
		#expect(!html.contains("draggable"))
		#expect(!html.contains("board-card"))
	}

	// MARK: - the engine's half

	@Test("the engine delivers modified clicks and bails only on a native link")
	func engineDeliversModifiedClicks() throws {
		let engine = WebUIAssets.kernel
		#expect(!engine.contains("if(event.metaKey||event.ctrlKey||event.shiftKey)return;"),
			"the early modifier bailout is back — it swallows every modified click")
		#expect(engine.contains("if((event.metaKey||event.ctrlKey||event.shiftKey)&&href)return;"),
			"the link-only bailout is missing — a modified click on a real link would navigate")
		#expect(engine.contains("clickData.shiftKey=true"))
		#expect(engine.contains("clickData.metaKey=true"))
	}

	@Test("the engine claims a keymap chord in the keydown task, before any frame")
	func engineClaimsKeymapSynchronously() throws {
		let engine = WebUIAssets.kernel
		#expect(engine.contains("event.isComposing||event.keyCode===229"),
			"the IME guard is missing")
		#expect(engine.contains("event.code||''"))
		#expect(engine.contains("repeat:! !event.repeat"))
		#expect(engine.contains("isComposing:! !(event.isComposing||event.keyCode===229)"))
		guard let call = engine.range(of: "keyBinding=keymapMatch(event,config)") else {
			Issue.record("the keymap matcher call is missing from handleEvent")
			return
		}
		let tail = String(engine[call.upperBound...].prefix(400))
		guard let prevent = tail.range(of: "event.preventDefault();"),
			let send = tail.range(of: "sendFrame(keyBinding.component") else {
			Issue.record("the keymap path does not both prevent and send")
			return
		}
		#expect(prevent.lowerBound < send.lowerBound,
			"preventDefault must run before the frame is queued")
	}

	@Test("the extension ships multi-mime clipboard and cross-container drag")
	func extensionShipsTheBehaviors() throws {
		let ext = WebUIClientModules.fragments["dnd"] ?? ""
		#expect(!ext.isEmpty, "the dnd client module is not generated")
		#expect(ext.contains("new ClipboardItem(payload)"))
		#expect(ext.contains("ClipboardItem.supports"))
		#expect(ext.contains("payload['text/plain']"))
		// S-B09 ported the kanban-reorder subset (`data-reorder` +
		// `data-drag-source`/`data-drop-target`/`data-drop-input`) to the core
		// kernel; the retired dnd shard keeps the clipboard binder only.
		#expect(!ext.contains("BEHAVIORS['data-drag-source']"), "the drag subset moved to the core kernel")
		#expect(!ext.contains("BEHAVIORS['data-drop-target']"), "the no-op drop-target stub is back")
		let kernel = WebUIAssets.kernel
		#expect(kernel.contains("BEHAVIORS['data-drag-source']"))
		#expect(kernel.contains("BEHAVIORS['data-reorder']"))
		#expect(kernel.contains("closest('[data-drop-target]')"))
		#expect(kernel.contains("getAttribute('data-drop-target')"))
		#expect(kernel.contains("webui-drop-line"))
		#expect(kernel.contains("application/x-webui-drag"))
		#expect(kernel.contains("sendEvent(spec.component,spec.event,{order:orderIDs,cards:cardsMap})"))
	}
}
