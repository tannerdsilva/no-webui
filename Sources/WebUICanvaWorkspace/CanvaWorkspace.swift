import WebUICanvas
import WebUIWire

// the canvalite workspace (d8, n3a).
//
// this target is the shell half: the region's markup, the input state machine
// that turns host events into scene edits, the replicated pose bookkeeping and
// the region's two render doors. the document, the hit/marquee/gizmo/snap math
// and the display-list encoder live in `WebUICanvas`; the wasm entry lives in
// `WebUICanvaWorkspaceIsland`.
//
// n3a moved the island onto the unified `InteractiveIsland` door. the state is
// ``CanvaInteraction`` — the value that already owned the scene, the camera and
// the gesture — so the artifact's per-region state and its event machine are
// one type, and `CanvaWorkspace` is the stateless namespace the product's
// conformance and the probe's server fallback both call:
//
//   * `seed(_:peer:)`        the state a mount input starts in.
//   * `region(_:width:)`     the region's markup for a state.
//   * `CanvaAction`          the toolbar's wire vocabulary (reduced locally).
//   * `CanvaInteraction.handle(_:)`  the binary host events (pointer, wheel,
//                            key, resize, link) the artifact's event hook maps.
//
// the state machine is host-testable: every mutation is a pure function of the
// event and the current state, and `HostTestRig<CanvaWorkspace>` drives the
// same `handle`/`render` pair the artifact calls.

// MARK: - CanvaWorkspaceConfig

/// the mount input: how many shapes and which seed.
public struct CanvaWorkspaceConfig: Sendable, Equatable {
	/// the shape count; the proof document is 10,000.
	public var count: Int
	/// the deterministic seed.
	public var seed: UInt64

	public init(count: Int = 10_000, seed: UInt64 = 7) {
		self.count = max(count, 1)
		self.seed = seed
	}

	/// decode `{"count": 10000, "seed": 7}`; a malformed input keeps the proof
	/// document rather than rendering nothing.
	public static func decode(_ input: String) -> CanvaWorkspaceConfig {
		guard let root = try? JSONValue.parse(input), case .object(let object) = root else {
			return CanvaWorkspaceConfig()
		}
		var config = CanvaWorkspaceConfig()
		if case .number(let number)? = object["count"] { config.count = max(Int(number), 1) }
		if case .number(let number)? = object["seed"] { config.seed = UInt64(max(Int(number), 0)) }
		return config
	}
}

// MARK: - CanvaStyle

/// the region's closed class vocabulary and the style catalog that dresses it.
///
/// the ``CanvaStyle/Class`` cases are the region's DOM hook: a readable name a
/// person or a gate addresses a part by (`canva__surface`, `canva__stage`). they
/// are not what styles the chrome — since the `.styled(…)` adoption each element
/// also carries its own `Style` token (`.w-…`), and the declarations ride that
/// token's rule in `@layer host`. the two hook classes with no rule
/// (``CanvaStyle/Class/hint``, ``CanvaStyle/Class/export``) stay unstyled, as
/// they always were.
///
/// every rule the region's markup needs is a `Style` here, in the order the
/// deleted page-scoped table carried them, so the document's walk compiles the
/// same declarations into `@layer host` wherever the region paints: the server
/// fallback renders them inline and the mounted artifact ships them because this
/// type is the island's `Styles` witness. the catalog is a compile-time
/// `@StyleScope` fold: every member is a closed `Style([...])` literal, so the
/// synthesized `writeStyles(into:)` appends the sheet's bytes without walking
/// the declarations or re-folding the class tokens at run time.
@StyleScope
public enum CanvaStyle {
	/// one class token the region writes, exactly as the page spells it.
	public enum Class: String, Sendable, Hashable, CSSClass {
		/// the region root: the column the toolbar, stage and status stack in.
		case canva
		/// the toolbar strip above the stage.
		case toolbar = "canva__toolbar"
		/// the workspace title inside the toolbar.
		case title = "canva__title"
		/// the canvas's positioning context.
		case stage = "canva__stage"
		/// the canvas surface the display list paints into.
		case surface = "canva__surface"
		/// the status line under the stage.
		case status = "canva__status"
		/// the measured shape count in the status line.
		case count = "canva__count"
		/// the interaction hint beside the count. no stylesheet in this tree
		/// declares it — unstyled debt, kept rather than deleted: removing it
		/// would move the region's served bytes and buy no rule.
		case hint = "canva__hint"
		/// the block an answered export rides in. likewise undeclared — the
		/// probe reads it by `data-canva-export`, not by class.
		case export = "canva__export"
	}

	/// the region root: a column that fills its mount.
	public static let root = Style([
		.display(.flex),
		.flexDirection(.column),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.minWidth(.zero),
	])

	/// the toolbar strip above the stage.
	public static let toolbar = Style([
		.display(.flex),
		.alignItems(.center),
		.gap(2),
		.padding(vertical: 2, horizontal: 3),
		.borderBottom(.hairline, color: .border),
		.background(.backgroundRaised),
		.flexWrap(.wrap),
	])

	/// the workspace title inside the toolbar.
	public static let title = Style([
		.fontSize(.xs),
		.fontWeight(.semibold),
		.marginInlineEnd(2),
	])

	/// the canvas's positioning context.
	public static let stage = Style([
		.position(.relative),
		.flex(FlexShorthand(grow: 1, shrink: 1, basis: .auto)),
		.minHeight(.zero),
		.minWidth(.zero),
	])

	/// the display-list surface: it owns the pointer, so it owns the gestures.
	public static let surface = Style([
		.display(.block),
		.width(.percent(100)),
		.height(.percent(100)),
		.touchAction(.none),
		.cursor(.crosshair),
		.outline(.none),
	])

	/// the status line under the stage.
	public static let status = Style([
		.display(.flex),
		.alignItems(.center),
		.justifyContent(.spaceBetween),
		.gap(3),
		.padding(vertical: 1, horizontal: 3),
		.borderTop(.hairline, color: .border),
		.color(.textMuted),
		.fontSize(.xs),
		.background(.backgroundRaised),
	])

	/// the measured shape count in the status line.
	public static let count = Style([
		.fontFamily(.mono),
		.color(.text),
	])
}

// MARK: - CanvaWorkspace

/// the region's markup and mount input, as free functions over the state.
public enum CanvaWorkspace: Sendable {
	/// the capability name the engine mounts (`data-webui-island`).
	public static let islandName = "canva-workspace"

	/// the workspace's identity as a value: the grant, the artifact url the
	/// engine fetches, the four hostcall doors and the resize flag.
	///
	/// the pages mount from this handle (`RuntimeConfig(islands:)` and
	/// `IslandMount`), and the product's `InteractiveIsland` conformance reads
	/// `name`/`capabilities`/`resizes` from it, so the name, the url and the
	/// grant are one declaration rather than four spellings.
	public static let handle = IslandHandle(
		name: islandName,
		capabilities: [.graphics, .input, .sync, .storage],
		resizes: true
	)

	/// the toolbar's verbs in draw order: the label and the action the same
	/// click writes.
	///
	/// one table rather than six nested builder closures — the button carries
	/// the action's own `data-gfx-action` verb and its `data-island-action`
	/// frame, both read off the same case, so the markup, the shim and the
	/// reducer cannot disagree.
	///
	/// a control carries both ids: `data-gfx-action` keeps the shim's own
	/// capture path (its `export-png` arm is what sizes the surface), and
	/// `data-island-action` is what makes the click reach swift at all — the
	/// shim's binary action frame names a bare verb, which no `ActionKey` can
	/// resolve to a family, so a gfx-only control would reduce nothing.
	static let tools: [(label: String, verb: CanvaAction)] = [
		("Select", .toolSelect),
		("Pen", .toolPen),
		("Fit", .fit),
		("Delete", .delete),
		("PNG", .exportPNG),
		("SVG", .exportSVG),
	]

	/// the export size the toolbar's PNG/SVG buttons produce.
	///
	/// it matches the surface shim's own export canvas, so the display list the
	/// island flushes and the canvas the host replays it into agree 1:1.
	public static let exportWidth: Float = 1600
	public static let exportHeight: Float = 1000

	/// the request id an export arms for `kind`: the host's kind numbering plus
	/// one.
	///
	/// the reply carries the same number back, so the door that answers derives
	/// the kind from the id instead of keeping a table of armed requests — the
	/// render door takes the state immutably, so there is nowhere honest to keep
	/// one.
	public static func exportRequestID(kind: UInt8) -> UInt32 {
		UInt32(kind) + 1
	}

	/// the kind a reply's request id names, or `nil` for an id nobody armed.
	public static func exportKind(forRequest request: UInt32) -> UInt8? {
		guard request > 0, request <= 3 else { return nil }
		return UInt8(request - 1)
	}

	/// the most export bytes one region carries inline.
	///
	/// the region's html travels through the island's frame buffer, which is
	/// 256 KiB, and base64 costs 4/3 of the bytes it carries — so a
	/// full-document export (166 kb of png, ~1.2 MB of svg on the
	/// ten-thousand-shape document) cannot ride one attribute whole. the prefix
	/// is what a probe decodes: a png's signature and IHDR and an svg's
	/// prologue and rects are all at the front. `data-bytes-total` names the
	/// length the host actually returned, which is what says the whole document
	/// was exported rather than the viewport.
	public static let exportAttributeBytes = 48_000

	/// the state a region starts in, seeded from its mount input.
	public static func seed(_ input: String, peer: UInt32 = 0) -> CanvaInteraction {
		CanvaInteraction(config: CanvaWorkspaceConfig.decode(input), peerID: peer)
	}

	/// the region: a toolbar, the canvas surface, and a status line carrying the
	/// document's measured shape count.
	///
	/// each part carries its hook class (`CanvaStyle.Class`) and declares its own
	/// ``CanvaStyle`` token, so the chrome is dressed by the region's catalog
	/// rather than by a rule the hosting page wrote: the same code renders the
	/// server fallback and the mounted artifact, and neither has to know a
	/// selector the other spells.
	public static func region(_ state: CanvaInteraction, width: Int?) -> ViewNode {
		let count = state.scene.count
		return Div(class: ClassName(CanvaStyle.Class.canva)) {
			Div(class: ClassName(CanvaStyle.Class.toolbar)) {
				Element(.span, [.class(ClassName(CanvaStyle.Class.title))]) { Text("CanvaLite") }.styled(CanvaStyle.title)
				for tool in tools {
					Element(.button, [
						.sheetClass(ControlClass.button),
						.sheetClass(ControlClass.buttonGhost),
						.sheetClass(ControlClass.buttonSmall),
						.custom(name: tool.verb.attributeName, value: tool.verb.wireVerb),
						// `family~verb` is exactly `key.wireID` for this table:
						// every canva verb is `[a-z0-9-]+`, so its `ActionPart`
						// encodes literally and the two spellings are one string.
						// building it from the two type-checked halves keeps the
						// key machinery out of the artifact.
						.custom(name: "data-island-action", value: CanvaAction.family + "~" + tool.verb.verb),
						.type("button"),
					]) { Text(tool.label) }
				}
			}.styled(CanvaStyle.toolbar)
			Div(class: ClassName(CanvaStyle.Class.stage)) {
				Element(.canvas, [
					.class(ClassName(CanvaStyle.Class.surface)),
					.data(name: "webui-gfx", value: GfxSurfaceKind.canva.rawValue),
					.custom(name: "data-gfx-island", value: handle.name),
					// the unified host events: this island reads the client ABI's
					// channels, not the 28-byte legacy frame the sheets product
					// still decodes until N3b migrates it.
					.custom(name: "data-gfx-events", value: "host"),
					.tabindex(0),
					.role(.img),
					.aria([.label("CanvaLite workspace")]),
				]).styled(CanvaStyle.surface)
			}.styled(CanvaStyle.stage)
			Div(class: ClassName(CanvaStyle.Class.status)) {
				Element(.span, [
					.class(ClassName(CanvaStyle.Class.count)),
					.data(name: "canva-shapes", value: String(count)),
				]) { Text(String(count) + " shapes") }.styled(CanvaStyle.count)
				Element(.span, [.class(ClassName(CanvaStyle.Class.hint))]) { Text("drag to pan · ctrl+wheel to zoom · marquee to select") }
			}.styled(CanvaStyle.status)
			// the exports the host answered, as base64 in the region — the probe
			// reads them from the DOM with no javascript. `data-bytes-total` is
			// the length the host returned (the proof the whole document was
			// exported); `data-bytes` is that payload, or its prefix when the
			// whole image cannot ride one frame (see `exportAttributeBytes`).
			if let export = state.export {
				Element(.div, [
					.class(ClassName(CanvaStyle.Class.export)),
					.custom(name: "data-canva-export", value: export.name),
					.custom(name: "data-bytes", value: Base64.encode(export.bytes)),
					.custom(name: "data-bytes-total", value: String(export.total)),
					.custom(name: "data-truncated", value: export.truncated ? "true" : "false"),
				])
			}
		}.styled(CanvaStyle.root)
	}
}

// MARK: - CanvaAction

/// the toolbar's wire vocabulary.
///
/// the same `ActionKey` spelling a page-routed control uses: the shim reads the
/// button's `data-gfx-action`, prefixes the canvas's action family and hands the
/// frame to the artifact's action door, which decodes it here and reduces it
/// against the region's state. no command table lives in javascript.
public enum CanvaAction: DecodableAction {
	/// the family every toolbar verb belongs to.
	public static let family = "canva"

	/// the select tool.
	case toolSelect
	/// the freehand pen.
	case toolPen
	/// fit the whole document into the viewport.
	case fit
	/// delete the selection.
	case delete
	/// render the full document as a PNG.
	case exportPNG
	/// render the full document as an SVG.
	case exportSVG
	/// disarm the export request the host just captured.
	case exportDone

	/// the verb, as the one slot the wire id carries.
	public var verb: String {
		switch self {
		case .toolSelect: return "tool-select"
		case .toolPen: return "tool-pen"
		case .fit: return "fit"
		case .delete: return "delete"
		case .exportPNG: return "export-png"
		case .exportSVG: return "export-svg"
		case .exportDone: return "export-done"
		}
	}

	/// the encoder half: what a `data-island-action` would write.
	public var parts: [ActionPart] { [ActionPart(verb)] }

	/// the decoder half: any other frame in this family is not modelled.
	///
	/// the comparison is on the segment's *encoded* text, not its decoded
	/// value: every verb here is `[a-z0-9-]+`, so the two are the same string and
	/// the base64 door — a whole decoder — never enters the artifact.
	public init?(parts: [ActionPart]) {
		guard parts.count == 1 else { return nil }
		switch parts[0].encoded {
		case "tool-select": self = .toolSelect
		case "tool-pen": self = .toolPen
		case "fit": self = .fit
		case "delete": self = .delete
		case "export-png": self = .exportPNG
		case "export-svg": self = .exportSVG
		case "export-done": self = .exportDone
		default: return nil
		}
	}
}

// MARK: - CanvaAction + GfxAction

extension CanvaAction: GfxAction {
	/// the verb the surface shim reads out of `data-gfx-action`.
	///
	/// the canva shim's verbs are bare (`tool-select`, `export-png`); the action
	/// family is carried by `data-island-action` instead, so the two spellings
	/// stay independent values on one case.
	public var wireVerb: String { verb }
}

// MARK: - CanvaRoom

/// the workspace's room vocabulary: one room, named once.
///
/// the link shim hashes this id into every WUI2 frame header and the host's
/// `RoomIngress` hashes the same string, so a room id is a wire contract rather
/// than a label. the workspace has kept the bare `canva` id since d8 and every
/// open tab's link still speaks it, so ``roomID`` is the namespace itself rather
/// than the derived `<namespace>:<name>` spelling a multi-room workspace would
/// use; ``roomName`` is the name a second room would take.
public enum CanvaRoom: RoomScope {
	/// the workspace's one room.
	case main

	/// the namespace the workspace owns.
	public static let namespace = "canva"

	/// the room's name inside the namespace.
	public var roomName: String { "main" }

	/// the room's identity on the wire: `canva`.
	public var roomID: RoomID { RoomID(CanvaRoom.namespace) }
}

// MARK: - CanvaExportRequest

/// one armed export: the surface size and the image kind the host will capture.
public struct CanvaExportRequest: Sendable, Equatable {
	/// the export surface's width in device pixels.
	public var width: Float
	/// the export surface's height in device pixels.
	public var height: Float
	/// `0` png, `1` webp, `2` svg — the host shim's kind numbering.
	public var kind: UInt8

	public init(width: Float, height: Float, kind: UInt8 = 0) {
		self.width = width
		self.height = height
		self.kind = kind
	}
}

// MARK: - CanvaExport

/// one export the host answered: the kind it encoded and the bytes it returned.
///
/// the payload is the host's own encoding — a png/webp raster or the svg
/// source — and this layer never inspects it, which is what lets the export
/// codec move without touching the island.
public struct CanvaExport: Sendable, Equatable {
	/// the host's kind numbering: `0` png, `1` webp, `2` svg.
	public var kind: UInt8
	/// the bytes the region carries, capped at
	/// ``CanvaWorkspace/exportAttributeBytes``.
	public var bytes: [UInt8]
	/// the length the host returned, before the cap.
	public var total: Int

	public init(kind: UInt8, bytes: [UInt8]) {
		self.kind = kind
		self.bytes = bytes.count > CanvaWorkspace.exportAttributeBytes
			? Array(bytes.prefix(CanvaWorkspace.exportAttributeBytes))
			: bytes
		self.total = bytes.count
	}

	/// whether the region carries a prefix rather than the whole payload.
	public var truncated: Bool { bytes.count < total }

	/// the attribute value the region carries: `png`, `webp` or `svg`.
	public var name: String {
		switch kind {
		case 1: return "webp"
		case 2: return "svg"
		default: return "png"
		}
	}
}

// MARK: - CanvaStampClock

/// the hybrid logical clock one replica stamps its pose writes with.
///
/// wall time plus a same-instant counter: two edits in one millisecond still
/// get a total order, and a remote stamp ahead of the local clock pulls it
/// forward (`observe`), so an edit made after receiving a record always wins.
public struct CanvaStampClock: Sendable, Equatable {
	/// the last stamp this clock issued or observed.
	public private(set) var last: HLC = .zero

	public init() {}

	/// mint the next stamp for `peer` at `nowMilliseconds`.
	///
	/// the first stamp is at least counter `1`, so it is strictly greater than
	/// the `.zero` a shape carries before it has ever been posed.
	public mutating func mint(nowMilliseconds: Double, peer: UInt32) -> HLC {
		let seconds = UInt64(max(nowMilliseconds, 0) / 1000)
		if seconds > last.epochSeconds {
			last = HLC(epochSeconds: seconds, counter: 0, peerID: peer)
		} else {
			last = HLC(epochSeconds: last.epochSeconds, counter: last.counter + 1, peerID: peer)
		}
		return last
	}

	/// pull the clock forward past a remote stamp.
	public mutating func observe(_ stamp: HLC) {
		if stamp > last { last = stamp }
	}
}

// MARK: - CanvaPoseStep

/// one shape's pose at a point in time — the unit the undo stack stores.
public struct CanvaPoseStep: Sendable, Equatable {
	/// the shape.
	public var shapeID: UInt32
	/// the pose it had.
	public var pose: CanvaPose

	public init(shapeID: UInt32, pose: CanvaPose) {
		self.shapeID = shapeID
		self.pose = pose
	}
}

// MARK: - CanvaInteraction

/// the workspace's state: the scene, the camera, the chrome and the gesture,
/// plus the replicated-pose bookkeeping the client keeps for them.
///
/// one instance owns the document; `handle(_:)` returns whether the frame
/// changed anything the client should paint, so an idle pointer event never
/// costs a draw.
public struct CanvaInteraction: Sendable {

	/// the document.
	public private(set) var scene: CanvaScene
	/// the viewport camera.
	public private(set) var camera: CanvasCamera
	/// the transient overlays.
	public private(set) var chrome: CanvaChrome

	/// the peer id this replica authors pose writes under.
	public private(set) var peerID: UInt32
	/// the stamp clock behind every local write.
	public private(set) var clock = CanvaStampClock()
	/// the pose writes waiting for the link and log doors.
	private var pendingRecords: [CanvaSyncRecord] = []
	/// the pose each gesture started from, so its end can diff.
	private var gestureStart: [CanvaPoseStep] = []
	/// the poses the last gesture replaced — the one undo step this replica keeps.
	private var undoStep: [CanvaPoseStep] = []
	/// the poses the last undo replaced — the one redo step.
	private var redoStep: [CanvaPoseStep] = []
	/// the armed export, when the host asked for one.
	public private(set) var exportRequest: CanvaExportRequest?
	/// the export the host answered last, or `nil`.
	///
	/// one slot, not a table: the region carries the export the host most
	/// recently produced, which is what a person who just clicked PNG (or SVG)
	/// expects to find there — and one optional links no hashing and no array
	/// copy-on-write into the artifact.
	public private(set) var export: CanvaExport?

	// MARK: - reusable paint state

	/// the frame's display list, kept across frames.
	///
	/// a paint of the ten-thousand-shape proof document encodes tens of
	/// kilobytes, and a fresh encoder grows its buffer by doubling from empty:
	/// this one is allocated once, at a capacity a viewport frame already fits,
	/// and every later frame resets it in place.
	private var frameBuffer = DisplayListBuffer(initialCapacity: 16_384)

	/// the ids a frustum walk found, reused across frames.
	///
	/// ``CanvaRenderer`` replaces the contents and keeps the capacity, so a
	/// steady-state frame mints no array for the query. only ``renderFrame``
	/// can use it — the island paints through `encode(fullDocument:into:)`,
	/// whose state it holds by value.
	private var visibleScratch: [UInt32] = []

	// MARK: - cached pose digest

	/// the digest this replica last published, and the `poseVersion` it was
	/// taken at.
	///
	/// the pair is the value-type half of the accessibility optimisation: the
	/// digest is an equality check between replicas, so it is only correct for
	/// the document it was taken from. `poseDigest()` answers from it while the
	/// version still matches — a frame that changed no pose (pan, zoom, marquee,
	/// hover) then costs one comparison instead of the ten-thousand-shape scan
	/// and the 360 kb of bytes that scan used to build. it lives on the state,
	/// never in a static, so two rigs on one host cannot read each other's
	/// document.
	public private(set) var cachedPoseDigest = ""

	/// the `scene.poseVersion` ``cachedPoseDigest`` was taken at.
	///
	/// the pair moves together: ``refreshPoseDigest()`` writes both after a
	/// mutation the scene stamped, and `init` takes both from the seeded
	/// document. a version the cache was not taken at is a cache the digest
	/// door refuses to answer from.
	private(set) var cachedPoseVersion: UInt64 = .max

	/// the gesture in progress.
	private enum Gesture: Sendable, Equatable {
		case none
		case marquee(start: PointF)
		case move
		case resize(handle: CanvaGizmoHandle)
		case rotate
		case stroke
	}

	private var gesture: Gesture = .none
	private var dragOrigin: PointF = .zero
	private var lastWorld: PointF = .zero
	/// the last pointer sample's view-space point, the focal point a wheel uses.
	private var lastPointer: PointF = .zero
	private var baseBounds: RectF = .zero
	private var rotateCenter: PointF = .zero
	private var rotateStartAngle: Float = 0
	/// whether the next render must paint the whole document.
	///
	/// set by a container measurement (the mount frame and every resize) and
	/// cleared by the next event: the first paint cannot cull — the camera has no
	/// viewport until the client measures the canvas — and a resize changes the
	/// frustum, so one full frame is the honest answer to both.
	public private(set) var pendingFullPaint = true

	/// build an interaction over a seeded document.
	public init(config: CanvaWorkspaceConfig = CanvaWorkspaceConfig(), peerID: UInt32 = 0) {
		scene = CanvaScene(count: config.count, seed: config.seed)
		camera = CanvasCamera()
		chrome = CanvaChrome()
		self.peerID = peerID
		// the seeded document's digest, taken once at mount: a replica that has
		// never posed a shape — every frame of a document nobody has dragged
		// yet — then answers the a11y door from the cache instead of walking the
		// document on each frame.
		cachedPoseDigest = scene.poseDigest()
		cachedPoseVersion = scene.poseVersion
	}

	// MARK: - frames

	/// apply one pointer frame; `true` when the client should paint.
	///
	/// the coalesced samples are applied in order, so a 240 Hz pen's whole move
	/// lands in one wasm call and one display list. every op leaves the state
	/// consistent: a malformed sample is ignored, a resize never inverts a
	/// shape, and a wheel's focal point stays under the cursor.
	public mutating func handle(_ frame: CanvaInputFrame, now: Double = 0) -> Bool {
		pendingFullPaint = false
		switch frame.op {
		case .attach, .resize:
			let dpr = min(max(frame.pressure, 1), 4)
			camera.setDPR(dpr)
			camera.setViewport(SizeF(width: frame.x * dpr, height: frame.y * dpr))
			pendingFullPaint = true
			return true
		case .down:
			return pointerDown(frame)
		case .move:
			return pointerMove(frame)
		case .up:
			finishGesture(now: now)
			return true
		case .cancel:
			gesture = .none
			gestureStart = []
			chrome.marquee = nil
			chrome.activeStroke = nil
			chrome.guides = []
			return true
		case .wheel:
			return legacyWheel(frame)
		case .action:
			// the binary frame's toolbar verb. the mounted client sends the
			// island's `CanvaAction` frames instead (the action door), but the
			// frame path stays: the renderer's tests drive it directly.
			guard let name = Self.actionName(frame.actionBytes) else { return false }
			switch name {
			case "tool-select": return reduce(.toolSelect)
			case "tool-pen": return reduce(.toolPen)
			case "delete": return reduce(.delete, now: now)
			case "fit": return reduce(.fit)
			default: return false
			}
		case .export:
			exportRequest = CanvaExportRequest(width: frame.x, height: frame.y)
			return true
		case .trap:
			// the gate's fault-injection door: read outside linear memory so the
			// engine's recovery path runs against a real trap, not a simulated one.
			let pointer = UnsafeRawPointer(bitPattern: Int(frame.pointerID)) ?? UnsafeRawPointer(bitPattern: 1)!
			_ = pointer.load(as: UInt32.self)
			return false
		}
	}

	/// apply one standard pointer sample; `true` when the client should paint.
	///
	/// this is the unified door's shape of the same gesture: a `PointerSample`
	/// becomes the `CanvaInputFrame` op the state machine already speaks, so the
	/// pointer pipeline has one implementation and the host's channel layout has
	/// nothing to do with it.
	@discardableResult
	public mutating func pointer(_ sample: PointerSample, now: Double = 0) -> Bool {
		lastPointer = viewPoint(sample.x, sample.y)
		let op: CanvaInputOp
		switch sample.phase {
		case .down: op = .down
		case .move: op = .move
		case .up: op = .up
		case .cancel: op = .cancel
		}
		let flags: UInt8 = (sample.kind == .pen ? 0x01 : 0) | (isShiftHeld ? 0x04 : 0)
		let frame = CanvaInputFrame(
			op: op,
			flags: flags,
			pointerID: sample.pointerID,
			x: sample.x,
			y: sample.y,
			pressure: sample.pressure
		)
		return handle(frame, now: now)
	}

	/// whether a shift modifier is held for the pointer stream.
	///
	/// the pointer channel carries buttons, not modifiers; the key channel is
	/// where a chord arrives, so the state machine remembers the last key's shift
	/// bit and a drag reads it here.
	private var isShiftHeld = false

	// MARK: - wheel

	/// apply one `CanvaInputFrame` wheel op: `pressure` is the zoom scale,
	/// `tiltX`/`tiltY` the pan delta.
	///
	/// the binary frame's own vocabulary, kept for the frame door the renderer's
	/// tests drive. the mounted client sends the unified wheel event instead,
	/// whose raw deltas `wheel(dx:dy:modifiers:)` interprets.
	private mutating func legacyWheel(_ frame: CanvaInputFrame) -> Bool {
		pendingFullPaint = false
		let focal = viewPoint(frame.x, frame.y)
		let scale = frame.pressure
		if scale > 0, abs(scale - 1) > 0.0001 {
			camera.setZoom(camera.zoom * scale, focalPoint: focal)
		} else {
			camera.pan(byView: PointF(x: frame.tiltX * camera.dpr, y: frame.tiltY * camera.dpr))
		}
		return true
	}

	/// apply one wheel delta; `true` when the client should paint.
	///
	/// `ctrl` (the trackpad pinch's modifier) zooms about the last pointer
	/// position with the same `exp(-dy/100)` curve the shim used to compute in
	/// javascript; a bare wheel pans. the curve and the clamp live here now — the
	/// shim forwards raw deltas.
	@discardableResult
	public mutating func wheel(dx: Float, dy: Float, modifiers: UInt8) -> Bool {
		pendingFullPaint = false
		let focal = lastPointer
		if modifiers & 0x02 != 0 {
			var scale = 1 - dy * 0.01
			if scale < 0.2 { scale = 0.2 }
			if scale > 5 { scale = 5 }
			camera.setZoom(camera.zoom * scale, focalPoint: focal)
		} else {
			camera.pan(byView: PointF(x: -dx * camera.dpr, y: -dy * camera.dpr))
		}
		return true
	}

	/// apply one container measurement: css pixels and the device ratio.
	@discardableResult
	public mutating func resize(width: Int32, height: Int32, dpr: Float) -> Bool {
		let ratio = min(max(dpr, 1), 4)
		camera.setDPR(ratio)
		camera.setViewport(SizeF(width: Float(width) * ratio, height: Float(height) * ratio))
		pendingFullPaint = true
		return true
	}

	// MARK: - keys

	/// the shortcut table, in swift.
	///
	/// the same verbs the toolbar's buttons carry: `p`/`v` switch tools, delete
	/// removes the selection, `escape` fits the document, and the meta chords are
	/// undo/redo. `true` when the key changed the document. the table lives here
	/// — never in javascript — so the shim forwards keys and knows no commands.
	@discardableResult
	public mutating func key(_ key: String, phase: UInt8, modifiers: UInt8, now: Double = 0) -> Bool {
		isShiftHeld = modifiers & 0x01 != 0
		guard phase == 0 else { return false }
		pendingFullPaint = false
		let meta = modifiers & 0x08 != 0
		let shift = modifiers & 0x01 != 0
		if meta {
			switch key {
			case "z", "Z":
				return shift ? redo(now: now) : undo(now: now)
			case "y", "Y":
				return redo(now: now)
			default:
				return false
			}
		}
		switch key {
		case "p", "P":
			chrome.tool = .pen
			return true
		case "v", "V":
			chrome.tool = .select
			return true
		case "Delete", "Backspace":
			scene.deleteSelection()
			finishGesture(now: now)
			return true
		case "Escape":
			fitToDocument()
			return true
		default:
			return false
		}
	}

	// MARK: - actions

	/// reduce one toolbar verb; `true` when the document changed.
	///
	/// the action door (`IslandEntry`'s reducer) calls this; a verb that only
	/// arms a host capture — the export pair — reports `false` because the
	/// document itself did not move.
	@discardableResult
	public mutating func reduce(_ action: CanvaAction, now: Double = 0) -> Bool {
		pendingFullPaint = false
		switch action {
		case .toolSelect:
			chrome.tool = .select
			return false
		case .toolPen:
			chrome.tool = .pen
			return false
		case .fit:
			fitToDocument()
			return true
		case .delete:
			scene.deleteSelection()
			finishGesture(now: now)
			return true
		case .exportPNG:
			exportRequest = CanvaExportRequest(width: CanvaWorkspace.exportWidth, height: CanvaWorkspace.exportHeight, kind: 0)
			return false
		case .exportSVG:
			exportRequest = CanvaExportRequest(width: CanvaWorkspace.exportWidth, height: CanvaWorkspace.exportHeight, kind: 2)
			return false
		case .exportDone:
			exportRequest = nil
			return false
		}
	}

	// MARK: - the export reply

	/// store one host-captured export; `true` when it answered the armed request.
	///
	/// the reply carries its request id, and the id is the kind plus one, so the
	/// kind needs no table kept between the render that armed the capture and the
	/// event that answers it. a reply that does not answer the request this
	/// replica currently holds armed — a stale frame, another island's export on
	/// the same page, a second kind armed before the first answered — is dropped,
	/// which is what keeps the two islands on the phase-2 page from trading
	/// captures.
	///
	/// a stored capture is a repaint, and the armed request is spent: the export
	/// must not re-fire on the next frame.
	@discardableResult
	public mutating func captureExport(request: UInt32, ok: Bool, bytes: [UInt8]) -> Bool {
		guard ok, !bytes.isEmpty,
		      let kind = CanvaWorkspace.exportKind(forRequest: request),
		      exportRequest?.kind == kind
		else { return false }
		export = CanvaExport(kind: kind, bytes: bytes)
		reduce(.exportDone)
		pendingFullPaint = true
		return true
	}

	// MARK: - replicated poses

	/// the pose writes this replica owes the link and the log.
	///
	/// draining is the send: the artifact's event hook hands each record to
	/// `link_send` (and `log_append` when `.storage` is granted) right after the
	/// handler returns, so the state stays the single source of truth.
	public mutating func drainPoseRecords() -> [CanvaSyncRecord] {
		guard !pendingRecords.isEmpty else { return [] }
		let drained = pendingRecords
		pendingRecords = []
		return drained
	}

	/// apply one remote record under the per-shape last-writer-wins rule.
	///
	/// the stamp is resident on the shape, so the merge is one comparison. the
	/// local clock is pulled past the remote stamp first: a local edit made after
	/// receiving this record always wins, whatever the two wall clocks say.
	@discardableResult
	public mutating func applyRemote(_ record: CanvaSyncRecord) -> Bool {
		guard record.op.kind == .setPose else { return false }
		pendingFullPaint = false
		clock.observe(record.stamp)
		let pose = record.op.pose
		let applied = scene.applyPose(
			shapeID: record.op.shapeID,
			x: pose.x,
			y: pose.y,
			rotation: pose.rotation,
			scale: pose.scale,
			stamp: record.stamp
		)
		if applied { refreshPoseDigest() }
		return applied
	}

	/// the digest of every shape with a winning pose.
	///
	/// the cache is trusted only while it was taken at the scene's current
	/// version, so a frame that follows a pan, a zoom, a marquee or a hover —
	/// none of which touch a pose — answers in O(1) with no allocation, while a
	/// stale cache can never be observed: a version the cache was not taken at
	/// falls back to the scene's own streaming digest.
	public func poseDigest() -> String {
		scene.poseVersion == cachedPoseVersion ? cachedPoseDigest : scene.poseDigest()
	}

	/// re-take the cached digest at the scene's current version.
	private mutating func refreshPoseDigest() {
		cachedPoseDigest = scene.poseDigest()
		cachedPoseVersion = scene.poseVersion
	}

	/// undo the last gesture; `true` when anything moved.
	///
	/// the restore is a new write, not a rewind: it mints a fresh stamp per
	/// shape, so an undo beats a concurrent remote write the way any other local
	/// edit does, and it reaches the room like one. one gesture is one step — the
	/// same granularity the phase-3 proof's undo counted.
	@discardableResult
	public mutating func undo(now: Double = 0) -> Bool {
		guard !undoStep.isEmpty else { return false }
		redoStep = restore(undoStep, now: now)
		undoStep = []
		refreshPoseDigest()
		return true
	}

	/// redo the gesture the last undo took back.
	@discardableResult
	public mutating func redo(now: Double = 0) -> Bool {
		guard !redoStep.isEmpty else { return false }
		undoStep = restore(redoStep, now: now)
		redoStep = []
		refreshPoseDigest()
		return true
	}

	/// apply `steps` under fresh stamps and answer the poses they replaced.
	private mutating func restore(_ steps: [CanvaPoseStep], now: Double) -> [CanvaPoseStep] {
		var replaced: [CanvaPoseStep] = []
		replaced.reserveCapacity(steps.count)
		for entry in steps {
			if let current = scene.poseFields(of: entry.shapeID) {
				replaced.append(CanvaPoseStep(
					shapeID: entry.shapeID,
					pose: CanvaPose(x: current.x, y: current.y, rotation: current.rotation, scale: current.scale)
				))
			}
			let stamp = clock.mint(nowMilliseconds: now, peer: peerID)
			scene.applyPose(
				shapeID: entry.shapeID,
				x: entry.pose.x,
				y: entry.pose.y,
				rotation: entry.pose.rotation,
				scale: entry.pose.scale,
				stamp: stamp
			)
			enqueuePose(entry.shapeID, stamp: stamp)
		}
		return replaced
	}

	/// the view-space point of a css-pixel sample.
	private func viewPoint(_ x: Float, _ y: Float) -> PointF {
		PointF(x: x * camera.dpr, y: y * camera.dpr)
	}

	private func worldPoint(_ x: Float, _ y: Float) -> PointF {
		camera.worldPoint(fromView: viewPoint(x, y))
	}

	// MARK: - pointer

	private mutating func pointerDown(_ frame: CanvaInputFrame) -> Bool {
		let world = worldPoint(frame.x, frame.y)
		lastPointer = viewPoint(frame.x, frame.y)
		lastWorld = world
		dragOrigin = world
		chrome.guides = []
		chrome.marquee = nil
		gestureStart = []
		let scale = max(camera.scale, 0.0001)

		if chrome.tool == .pen {
			var stroke = CanvaStroke(baseWidth: 4 / scale, color: CanvaRenderer.ink)
			stroke.append(CanvaStroke.Sample(x: world.x, y: world.y, pressure: frame.pressure))
			chrome.activeStroke = stroke
			gesture = .stroke
			return true
		}

		if let handle = scene.gizmoHandle(at: world, radius: 9 / scale) {
			baseBounds = scene.selectionBounds
			switch handle {
			case .move:
				gesture = .move
			case .rotate:
				rotateCenter = PointF(x: baseBounds.minX + baseBounds.width / 2,
									  y: baseBounds.minY + baseBounds.height / 2)
				rotateStartAngle = geometryAtan2(world.y - rotateCenter.y, world.x - rotateCenter.x)
				gesture = .rotate
			default:
				gesture = .resize(handle: handle)
			}
			gestureStart = poses(of: scene.selection)
			return true
		}

		if let id = scene.hitTest(world) {
			if frame.isShift {
				scene.addToSelection(id)
			} else {
				scene.select([id])
			}
			baseBounds = scene.selectionBounds
			gesture = .move
			gestureStart = poses(of: scene.selection)
			return true
		}

		scene.clearSelection()
		gesture = .marquee(start: world)
		chrome.marquee = RectF(x: world.x, y: world.y, width: 0, height: 0)
		return true
	}

	private mutating func pointerMove(_ frame: CanvaInputFrame) -> Bool {
		var changed = false
		for sample in frame.samples {
			changed = applyMove(worldPoint(sample.x, sample.y), pressure: sample.pressure) || changed
		}
		changed = applyMove(worldPoint(frame.x, frame.y), pressure: frame.pressure) || changed
		lastPointer = viewPoint(frame.x, frame.y)
		return changed
	}

	private mutating func applyMove(_ world: PointF, pressure: Float) -> Bool {
		let scale = max(camera.scale, 0.0001)
		switch gesture {
		case .none:
			return false
		case .marquee(let start):
			let rect = RectF(
				x: min(start.x, world.x), y: min(start.y, world.y),
				width: abs(world.x - start.x), height: abs(world.y - start.y)
			)
			chrome.marquee = rect
			scene.select(scene.marquee(rect, mode: .contains))
			return true
		case .move:
			let delta = PointF(x: world.x - lastWorld.x, y: world.y - lastWorld.y)
			let snapped = scene.snapMove(delta: delta, threshold: 6 / scale)
			scene.moveSelection(by: snapped.delta)
			chrome.guides = snapped.guides
			lastWorld = world
			return true
		case .resize(let handle):
			scene.resizeSelection(handle: handle, to: world)
			chrome.guides = []
			lastWorld = world
			return true
		case .rotate:
			let angle = geometryAtan2(world.y - rotateCenter.y, world.x - rotateCenter.x)
			var delta = angle - rotateStartAngle
			if abs(delta) > .pi * 2 { delta = delta.truncatingRemainder(dividingBy: .pi * 2) }
			rotateStartAngle = angle
			scene.rotateSelection(by: delta)
			lastWorld = world
			return true
		case .stroke:
			guard var stroke = chrome.activeStroke else { return false }
			stroke.append(CanvaStroke.Sample(x: world.x, y: world.y, pressure: pressure))
			chrome.activeStroke = stroke
			lastWorld = world
			return true
		}
	}

	/// close the gesture: publish the pose writes it produced, and close it.
	///
	/// one gesture is one undo step and one batch of records: every shape whose
	/// pose actually moved is stamped, marked and queued, so a drag of a
	/// twelve-shape selection is twelve writes in one frame, not twelve frames.
	private mutating func finishGesture(now: Double = 0) {
		if case .stroke = gesture, let stroke = chrome.activeStroke {
			scene.addStroke(stroke)
		}
		gesture = .none
		chrome.activeStroke = nil
		chrome.marquee = nil
		chrome.guides = []
		publishGesturePoses(now: now)
		refreshPoseDigest()
	}

	/// diff the gesture's start snapshot against the scene and queue the writes.
	private mutating func publishGesturePoses(now: Double) {
		guard !gestureStart.isEmpty else { return }
		var before: [CanvaPoseStep] = []
		for entry in gestureStart {
			guard let current = scene.poseFields(of: entry.shapeID) else { continue }
			let pose = CanvaPose(x: current.x, y: current.y, rotation: current.rotation, scale: poseScale(of: entry.shapeID))
			guard pose != entry.pose else { continue }
			before.append(entry)
			let stamp = clock.mint(nowMilliseconds: now, peer: peerID)
			scene.markPose(shapeID: entry.shapeID, scale: pose.scale, stamp: stamp)
			enqueuePose(entry.shapeID, stamp: stamp)
		}
		gestureStart = []
		guard !before.isEmpty else { return }
		undoStep = before
		redoStep = []
	}

	/// the uniform scale a shape's live size represents over its seeded size.
	private func poseScale(of id: UInt32) -> Float {
		guard let shape = scene.shape(id: id), shape.baseSize.width > 0 else { return 1 }
		return shape.size.width / shape.baseSize.width
	}

	/// the current poses of `ids`, as undo steps.
	private func poses(of ids: [UInt32]) -> [CanvaPoseStep] {
		var steps: [CanvaPoseStep] = []
		steps.reserveCapacity(ids.count)
		for id in ids {
			guard let fields = scene.poseFields(of: id) else { continue }
			steps.append(CanvaPoseStep(
				shapeID: id,
				pose: CanvaPose(x: fields.x, y: fields.y, rotation: fields.rotation, scale: fields.scale)
			))
		}
		return steps
	}

	/// queue one record for the shape's current pose at `stamp`.
	private mutating func enqueuePose(_ id: UInt32, stamp: HLC) {
		guard let fields = scene.poseFields(of: id) else { return }
		pendingRecords.append(CanvaSyncRecord(
			op: CanvaSyncOp(shapeID: id, pose: CanvaPose(
				x: fields.x,
				y: fields.y,
				rotation: fields.rotation,
				scale: fields.scale
			)),
			stamp: stamp
		))
	}

	// MARK: - actions (legacy frame path)

	/// match an action payload against the toolbar's ascii names.
	///
	/// the island's action door decodes ``CanvaAction``; this stays for the
	/// binary `CanvaInputFrame` path the renderer's tests drive.
	public static func actionName(_ bytes: [UInt8]) -> String? {
		for name in ["tool-select", "tool-pen", "delete", "fit"] {
			if bytes == Array(name.utf8) { return name }
		}
		return nil
	}

	/// centre and zoom the camera so the whole document is visible.
	public mutating func fitToDocument() {
		let bounds = scene.worldBounds
		guard !bounds.isEmpty else { return }
		let width = max(bounds.width, 1)
		let height = max(bounds.height, 1)
		let zoom = min(camera.viewport.width / width, camera.viewport.height / height) * 0.92
		camera.setZoom(zoom)
		camera.center(on: PointF(x: bounds.minX + bounds.width / 2,
								 y: bounds.minY + bounds.height / 2))
	}

	// MARK: - rendering

	/// encode the current frame into the state's own buffer and flush it through
	/// the graphics hostcall.
	///
	/// `fullDocument` paints every shape (the first paint and the export path);
	/// otherwise the renderer culls against the frustum. on a host build the
	/// flush is the documented no-op, so a test can still assert the encoder's
	/// bytes before they are dropped.
	///
	/// the buffer and the visible-id scratch are the state's own, so a
	/// steady-state frame neither allocates nor grows either: this is the door a
	/// caller that owns the interaction mutably drives per frame.
	@discardableResult
	public mutating func renderFrame(fullDocument: Bool = false) -> Int {
		// the renderer reads these three by value: capturing them keeps the
		// closure's only access to `self` the scratch's own storage, which the
		// frame buffer's exclusive borrow does not overlap.
		let scene = self.scene
		let camera = self.camera
		let chrome = self.chrome
		frameBuffer.encode { encoder in
			Self.paint(
				scene: scene,
				camera: camera,
				chrome: chrome,
				fullDocument: fullDocument,
				visibleScratch: &self.visibleScratch,
				into: &encoder
			)
		}
		frameBuffer.withSealedBytes { buffer in
			WebUIGraphics.flushCanvas(buffer.baseAddress.map { UnsafeRawPointer($0) }, length: buffer.count)
		}
		return frameBuffer.byteCount
	}

	/// encode the whole document at `width` × `height` device pixels and flush.
	@discardableResult
	public mutating func renderExport(width: Float, height: Float) -> Int {
		var encoder = DisplayListEncoder()
		CanvaRenderer.renderExport(scene: scene, size: SizeF(width: width, height: height), into: &encoder)
		encoder.finish()
		encoder.flush()
		return encoder.byteCount
	}

	/// encode one frame into `encoder` without flushing it.
	///
	/// the island's `render(_:host:)` uses this: it hands the finished bytes to
	/// `host.flushSurface` instead of reaching for the graphics import itself.
	/// the state arrives there by value, so the visible-id scratch cannot be the
	/// state's own; the frame buffer can still be reused, which is what the
	/// island's local ``DisplayListBuffer`` is.
	public func encode(fullDocument: Bool, into encoder: inout DisplayListEncoder) {
		var scratch: [UInt32] = []
		Self.paint(
			scene: scene,
			camera: camera,
			chrome: chrome,
			fullDocument: fullDocument,
			visibleScratch: &scratch,
			into: &encoder
		)
	}

	/// run one renderer call and seal the frame it produced.
	///
	/// static because both encode doors call it — the state's own (with its
	/// reused scratch) and the island's (with its local one) — and a static
	/// call inside a buffer's closure touches no stored property of `self`.
	private static func paint(
		scene: CanvaScene,
		camera: CanvasCamera,
		chrome: CanvaChrome,
		fullDocument: Bool,
		visibleScratch: inout [UInt32],
		into encoder: inout DisplayListEncoder
	) {
		if fullDocument {
			CanvaRenderer.renderExport(scene: scene, size: camera.viewport, into: &encoder)
		} else {
			CanvaRenderer.render(scene: scene, camera: camera, chrome: chrome, visibleScratch: &visibleScratch, into: &encoder)
		}
		encoder.finish()
	}
}

// MARK: - geometry trig

/// `atan2` without libm: the wire leaf's series, good enough for a rotate handle.
func geometryAtan2(_ y: Float, _ x: Float) -> Float {
	if x == 0 && y == 0 { return 0 }
	let absX = abs(x)
	let absY = abs(y)
	let maximum = max(absX, absY)
	let minimum = min(absX, absY)
	let ratio = minimum / maximum
	// atan(ratio) for 0...1 by its series, then fold into the quadrant.
	let r2 = ratio * ratio
	var angle = ratio * (1 - r2 / 3 + r2 * r2 / 5 - r2 * r2 * r2 / 7 + r2 * r2 * r2 * r2 / 9)
	if absY > absX { angle = Float.pi / 2 - angle }
	if x < 0 { angle = Float.pi - angle }
	if y < 0 { angle = -angle }
	return angle
}
