import WebUICanvas
import WebUIWire
import WebUIWorkspaces

// the sheetslite product's island declaration (d14, n3b).
//
// the state machine, the seed and the region markup live in the
// `WebUIWorkspaces` library, so the server-rendered fallback and the mounted
// artifact run the same code. this extension is the product's half: the one
// conformance the island plugin parses (name, grant, resizes flag, schema)
// and the doors the unified `InteractiveIsland` contract asks for —
// `initialState`, `handle`, `render` — plus `WorkerCompute`, the generic
// `webui_worker_exec` answer.
//
// the grant is `.graphics` (the display list and its accessibility mirror),
// `.input` (the keymap, the clipboard and the IME a spreadsheet's readers
// use) and `.worker` (the single lazy worker the formula cascade runs in).
// the plugin compiles the client ABI for this product and audits the
// artifact's imports against exactly these three, so a stray hostcall fails
// the cross-build that produced it.
//
// the state is a `SheetState` — one reference to the session, not the session
// by value: the region table copies a state on every dispatch, and an
// embedded build pays for that copy's instantiation. the value semantics live
// behind the reference, exactly as the session's own `Mutex` documents.
//
// the keymap is the sheet's chord table in Swift: arrows move, shift+arrows
// select, meta/ctrl+c/v copy and paste, meta/ctrl+z undoes, and
// meta/ctrl+arrows jump to the first/last row. the shim only reports the
// chords registered here — it carries no key-to-command table of its own.

extension SheetsLite: InteractiveIsland, WorkerCompute, @unchecked Sendable {
	/// the per-region state: one reference to the session.
	public typealias State = SheetState

	/// the region's rule catalog: the chrome's rules, co-located with the markup
	/// they dress in ``SheetsStyle``. the mount view compiles them into
	/// `@layer host`, so a page that mounts the island carries the sheet's own
	/// declarations instead of a second copy of the css.
	public typealias Styles = SheetsStyle

	/// the capability name the engine mounts (`data-webui-island`).
	public static var name: String { SheetsLite.handle.name }

	/// the engine re-renders the region at the measured container width; the
	/// sheet's window is a function of that measurement.
	public static var resizes: Bool { SheetsLite.handle.resizes }

	/// the three doors this artifact reaches.
	///
	/// the literal is the declaration the island plugin parses out of this
	/// target's own sources and audits the artifact's imports against; a grant
	/// that drifted from ``SheetsLite/handle`` fails the cross-build.
	public static var capabilities: ClientCapabilities { [.graphics, .input, .worker] }

	/// the mount frame's payload schema.
	public static var schemaVersion: UInt16 { 1 }

	/// the region starts from its mount input: the demo table seeded over the
	/// requested address space.
	public static func initialState(from input: String) -> State {
		let config = SheetsLiteConfig.decode(input)
		var session = SheetSession(rows: config.rows, columns: config.columns)
		session.accessibilityLabel = "SheetsLite spreadsheet"
		SheetsLite.seed(&session.model)
		session.stats.seedRuns += 1
		return SheetState(session)
	}

	/// the region's markup for a state — the same chrome the server fallback
	/// renders.
	public static func body(_ state: State, width: Int?) -> ViewNode {
		state.withSession { session in
			SheetsLite.region(
				rows: session.model.geometry.rows,
				columns: session.model.geometry.columns,
				width: width
			)
		}
	}

	// MARK: - the binary host events

	/// step the state by one binary host event.
	///
	/// the mapping is the whole contract between the client ABI's channels and
	/// the sheet:
	///
	///   * `.pointer`  down selects, move extends (a drag), up/cancel ends.
	///   * `.wheel`    raw css-pixel deltas scroll the sheet.
	///   * `.key`      the chord table: arrows, shift+arrows, meta/ctrl+c/v/z,
	///                 meta/ctrl+arrows.
	///   * `.clipboard` one clipboard payload — a paste when it is text.
	///   * `.workerReply` the worker's answer: ok installs the run, an error
	///                 marks the cascade unavailable.
	///   * `.resize`   a new container measurement: attach, register the
	///                 keymap once, post the demo cascade once.
	///   * `.action`   the toolbar's verbs (`scroll-top`, `scroll-bottom`),
	///                 the a11y mirror's cell choice, and the audit's trap.
	public static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink) {
		state.withSession { session in
			session.stats.events += 1
			switch event {
				case .pointer(let sample):
					switch sample.phase {
						case .down:
							_ = session.select(atX: sample.x, y: sample.y)
						case .move:
							_ = session.extendSelection(toX: sample.x, y: sample.y)
						case .up, .cancel:
							break
					}
				case .wheel(let dx, let dy, _, _):
					// the shim reports the wheel delta inverted (a positive
					// event delta means the browser scrolls down); the sheet
					// scrolls with the page, so it negates once.
					session.scroll(dx: -dx, dy: -dy)
				case .key(let key, _, let phase, let modifiers, let isRepeat):
					guard phase == 0, !isRepeat else { break }
					press(key: key, modifiers: modifiers, session: &session, host: &host)
				case .clipboard(let mime, let bytes):
					guard mime.hasPrefix("text/") else { break }
					let text = bytes.withUnsafeBytes { raw in
						IslandUTF8.decodeReplacingInvalid(raw)
					}
					_ = session.pasteTSV(text)
				case .workerReply(_, let ok, let bytes):
					if ok {
						_ = session.receiveWorkerResult(bytes)
					} else {
						session.stats.cascadeState = "unavailable"
					}
				case .resize(let width, let height, let dpr):
					session.attach(width: Float(width), height: Float(height), scale: dpr)
					if !session.cascadeRequested {
						session.cascadeRequested = true
						postCascade(&session, host: &host)
					}
				case .action(_, let action, let value):
					perform(action: action, value: value, session: &session)
				default:
					break
			}
		}
	}

	// MARK: - the render door

	/// paint the host's side of the region: the display list the surface shim
	/// replays and the ARIA grid mirror beside it.
	///
	/// no direct `WebUIGraphics` call remains: the bytes go through
	/// `host.flushSurface` / `host.flushAccessibility`, which is what makes the
	/// same render assertable on the host through `RecordingHost`.
	public static func render(_ state: State, host: inout some HostSink) {
		state.withSession { session in
			let frame = session.frameBytes
			frame.withUnsafeBufferPointer { buffer in
				guard let base = buffer.baseAddress, buffer.count > 0 else { return }
				_ = host.flushSurface(base, length: buffer.count)
			}
			if let mirror = session.mirrorJSON {
				let bytes = Array(mirror.utf8)
				bytes.withUnsafeBufferPointer { buffer in
					guard let base = buffer.baseAddress, buffer.count > 0 else { return }
					_ = host.flushAccessibility(base, length: buffer.count)
				}
			}
			// the chord table is registered after the first flush: the surface
			// shim reads the island's memory through the module that flushed,
			// so `keymap_register` before any frame would answer 0.
			if !session.keymapRegistered {
				session.keymapRegistered = registerChords(host: &host)
			}
		}
	}

	// MARK: - the compute door

	/// answer one `webui_worker_exec` request: the formula cascade, off the
	/// main thread, in the same `SheetCompute` encoding both sides speak.
	public static func compute(_ request: [UInt8]) -> [UInt8] {
		SheetCompute.compute(request)
	}

	// MARK: - the chord table

	/// one key transition, resolved to the sheet's verb.
	private static func press(key: String, modifiers: UInt8, session: inout SheetSession, host: inout some HostSink) {
		let shift = modifiers & 0x01 != 0
		let control = modifiers & 0x02 != 0
		let command = control || modifiers & 0x08 != 0
		switch key {
			case "ArrowUp":
				if command { session.jump(toRow: 0) } else { session.moveSelection(dRow: -1, dColumn: 0, extend: shift) }
			case "ArrowDown":
				if command {
					session.jump(toRow: session.model.geometry.rows - 1)
				} else {
					session.moveSelection(dRow: 1, dColumn: 0, extend: shift)
				}
			case "ArrowLeft":
				session.moveSelection(dRow: 0, dColumn: -1, extend: shift)
			case "ArrowRight":
				session.moveSelection(dRow: 0, dColumn: 1, extend: shift)
			case "c", "C":
				guard command else { break }
				copySelection(session.copySelectionTSV(), host: &host)
			case "v", "V":
				guard command else { break }
				requestPaste(host: &host)
			case "z", "Z":
				guard command else { break }
				_ = session.undo()
			default:
				break
		}
	}

	/// write the selection's TSV block through the clipboard door.
	private static func copySelection(_ text: String, host: inout some HostSink) {
		let mime = Array("text/plain".utf8)
		let payload = Array(text.utf8)
		mime.withUnsafeBufferPointer { mimeBuffer in
			payload.withUnsafeBufferPointer { payloadBuffer in
				_ = host.writeClipboard(
					mime: mimeBuffer.baseAddress,
					mimeLength: mimeBuffer.count,
					payloadBuffer.baseAddress,
					length: payloadBuffer.count
				)
			}
		}
	}

	/// ask the host for a text clipboard payload; the answer arrives as a
	/// `.clipboard` event and is pasted at the selection's anchor.
	private static func requestPaste(host: inout some HostSink) {
		let mime = Array("text/plain".utf8)
		mime.withUnsafeBufferPointer { mimeBuffer in
			_ = host.readClipboard(request: 1, mime: mimeBuffer.baseAddress, mimeLength: mimeBuffer.count)
		}
	}

	/// register the chords the shim should report: arrows (plain and shifted),
	/// the meta/ctrl copy/paste/undo trio and the two jump chords. `false` when
	/// the host has no surface shim yet — the next render retries.
	@discardableResult
	private static func registerChords(host: inout some HostSink) -> Bool {
		let spec = "{\"chords\":["
			+ "{\"key\":\"ArrowUp\"},{\"key\":\"ArrowUp\",\"shift\":true},"
			+ "{\"key\":\"ArrowDown\"},{\"key\":\"ArrowDown\",\"shift\":true},"
			+ "{\"key\":\"ArrowLeft\"},{\"key\":\"ArrowLeft\",\"shift\":true},"
			+ "{\"key\":\"ArrowRight\"},{\"key\":\"ArrowRight\",\"shift\":true},"
			+ "{\"key\":\"c\",\"meta\":true},{\"key\":\"c\",\"ctrl\":true},"
			+ "{\"key\":\"v\",\"meta\":true},{\"key\":\"v\",\"ctrl\":true},"
			+ "{\"key\":\"z\",\"meta\":true},{\"key\":\"z\",\"ctrl\":true},"
			+ "{\"key\":\"ArrowUp\",\"meta\":true},{\"key\":\"ArrowUp\",\"ctrl\":true},"
			+ "{\"key\":\"ArrowDown\",\"meta\":true},{\"key\":\"ArrowDown\",\"ctrl\":true}"
			+ "]}"
		let bytes = Array(spec.utf8)
		return bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return false }
			return host.registerKeymap(base, length: buffer.count) > 0
		}
	}

	/// hand the demo cascade to the one worker.
	private static func postCascade(_ session: inout SheetSession, host: inout some HostSink) {
		let request = session.requestCascade(count: 10_000, seed: 1000)
		let bytes = SheetCompute.encode(request)
		bytes.withUnsafeBufferPointer { buffer in
			guard let base = buffer.baseAddress, buffer.count > 0 else { return }
			_ = host.callWorker(request: 1, base, length: buffer.count)
		}
	}

	/// the toolbar's verbs, the mirror's cell choice and the audit's trap.
	private static func perform(action: String, value: String?, session: inout SheetSession) {
		switch action {
			case "scroll-top":
				session.scrollToTop()
			case "scroll-bottom":
				session.scrollToBottom()
			case "a11y-active":
				if let value { _ = session.select(a11yKey: value) }
			case "trap":
				#if DEBUG || WEBUI_FAULT_INJECTION
				session.trap()
				#endif
			default:
				break
		}
	}
}
