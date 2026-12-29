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
	public internal(set) var scene: CanvaScene
	/// the viewport camera.
	public internal(set) var camera: CanvasCamera
	/// the transient overlays.
	public internal(set) var chrome: CanvaChrome

	/// the peer id this replica authors pose writes under.
	public private(set) var peerID: UInt32
	/// the stamp clock behind every local write.
	public internal(set) var clock = CanvaStampClock()
	/// the pose writes waiting for the link and log doors.
	var pendingRecords: [CanvaSyncRecord] = []
	/// the pose each gesture started from, so its end can diff.
	var gestureStart: [CanvaPoseStep] = []
	/// the poses the last gesture replaced — the one undo step this replica keeps.
	var undoStep: [CanvaPoseStep] = []
	/// the poses the last undo replaced — the one redo step.
	var redoStep: [CanvaPoseStep] = []
	/// the armed export, when the host asked for one.
	public internal(set) var exportRequest: CanvaExportRequest?
	/// the export the host answered last, or `nil`.
	///
	/// one slot, not a table: the region carries the export the host most
	/// recently produced, which is what a person who just clicked PNG (or SVG)
	/// expects to find there — and one optional links no hashing and no array
	/// copy-on-write into the artifact.
	public internal(set) var export: CanvaExport?

	// MARK: - reusable paint state

	/// the frame's display list, kept across frames.
	///
	/// a paint of the ten-thousand-shape proof document encodes tens of
	/// kilobytes, and a fresh encoder grows its buffer by doubling from empty:
	/// this one is allocated once, at a capacity a viewport frame already fits,
	/// and every later frame resets it in place.
	var frameBuffer = DisplayListBuffer(initialCapacity: 16_384)

	/// the ids a frustum walk found, reused across frames.
	///
	/// ``CanvaRenderer`` replaces the contents and keeps the capacity, so a
	/// steady-state frame mints no array for the query. only ``renderFrame``
	/// can use it — the island paints through `encode(fullDocument:into:)`,
	/// whose state it holds by value.
	var visibleScratch: [UInt32] = []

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
	public internal(set) var cachedPoseDigest = ""

	/// the `scene.poseVersion` ``cachedPoseDigest`` was taken at.
	///
	/// the pair moves together: ``refreshPoseDigest()`` writes both after a
	/// mutation the scene stamped, and `init` takes both from the seeded
	/// document. a version the cache was not taken at is a cache the digest
	/// door refuses to answer from.
	var cachedPoseVersion: UInt64 = .max

	/// the gesture in progress.
	enum Gesture: Sendable, Equatable {
		case none
		case marquee(start: PointF)
		case move
		case resize(handle: CanvaGizmoHandle)
		case rotate
		case stroke
	}

	var gesture: Gesture = .none
	var dragOrigin: PointF = .zero
	var lastWorld: PointF = .zero
	/// the last pointer sample's view-space point, the focal point a wheel uses.
	var lastPointer: PointF = .zero
	var baseBounds: RectF = .zero
	var rotateCenter: PointF = .zero
	var rotateStartAngle: Float = 0
	/// whether the next render must paint the whole document.
	///
	/// set by a container measurement (the mount frame and every resize) and
	/// cleared by the next event: the first paint cannot cull — the camera has no
	/// viewport until the client measures the canvas — and a resize changes the
	/// frustum, so one full frame is the honest answer to both.
	public internal(set) var pendingFullPaint = true

	/// whether a shift modifier is held for the pointer stream.
	///
	/// the pointer channel carries buttons, not modifiers; the key channel is
	/// where a chord arrives, so the state machine remembers the last key's shift
	/// bit and a drag reads it here.
	var isShiftHeld = false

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
}
