# workspaces — the island family (grid, canvas, document)

a **workspace** in this stack is a capability island that owns an editing surface: a
grid, a canvas, a document. each one is three things — a pure Swift library that holds
the model and the region markup, a thin product target that declares the capability
(the `InteractiveIsland` conformance and the wasm entry), and a host page that mounts
the region through `IslandView<I>` or `IslandMount`. the same `body` runs on the server
as the region's first paint and inside the wasm artifact, so a page is never broken
when the artifact is absent.

this guide is the authoring guide for that family. the base island contract (the
protocols, the mount view, typed payloads, the artifact wire, embedded Swift) lives in
`Documentation/ISLANDS.md`; the offline transport and the room protocol in
`Documentation/OFFLINE_SYNC.md`; the module-by-module API rows in
`Documentation/API.md`. read those for the general contract — this file is what is
specific to a workspace: the three products, the bundle and client-feature form, the
`dom_apply` op vocabulary, the `data-island-action` door and its channel limits, the
server side, the offline path, and what is still deferred.

---

## 1. the family at a glance

| product | library | capability name (`data-webui-island`) | grant (`ClientCapabilities`) | region styles | proof server |
|---|---|---|---|---|---|
| `WebUIWorkspacesIsland` | `WebUIWorkspaces` (grid) — `SheetsLite` | `workspaces` | `.graphics`, `.input`, `.worker` | `SheetsStyle` | `WebUIProbe --sheets` |
| `WebUICanvaWorkspaceIsland` | `WebUICanvaWorkspace` (links `WebUICanvas`, `WebUIWire`) — `CanvaWorkspace` | `canva-workspace` | `.graphics`, `.input`, `.sync`, `.storage` | `CanvaStyle` | `WebUIProbe --canva`, `WebUIProbe --canva-sync` |
| `WebUIEditorIsland` | `WebUIWorkspaces` (document) — `DocsLite` | `editor` | `.graphics`, `.input`, `.sync`, `.storage` | `DocsStyle` | `WebUIProbe --docs` |

- **the library is host-safe and embedded-clean; the product is the capability.** the
  state machines (`SheetSession`/`SheetState`, `CanvaInteraction`, `DocsEditor`/
  `DocsLite`) and the region markup (`SheetsLite.body`/`SheetsLite.region`,
  `CanvaWorkspace.region`, `DocsLite.body`) live in the libraries. the
  `InteractiveIsland` conformance lives in the product targets —
  `Sources/WebUIWorkspacesIsland/SheetsIsland.swift`,
  `Sources/WebUICanvaWorkspaceIsland/CanvaIsland.swift`,
  `Sources/WebUIEditorIsland/Main.swift` — because the island plugin parses the grant
  out of the product's own sources. a host page that depends on the library sees the
  `handle` and the `body`/`region` doors, so it mounts through `IslandMount` from the
  handle (§2).
- **each handle is one declaration.** `SheetsLite.handle`, `CanvaWorkspace.handle` and
  `DocsLite.handle` are `IslandHandle(name:capabilities:resizes: true)` values; the
  product conformance reads `name`/`capabilities`/`resizes` off the same handle, so
  the name the plugin audits, the artifact url the engine fetches and the grant the page
  emits cannot disagree.
- **one artifact per capability.** the products cross-build to
  `.build/out/Products/Release-webassembly-wasm32/WebUIWorkspacesIsland.wasm`,
  `WebUICanvaWorkspaceIsland.wasm` and `WebUIEditorIsland.wasm`. the editor product
  links the workspaces capability module (`WebUIEditorIsland` = `WebUIWorkspaces` +
  the editor's own doors), so its bytes are mostly the shared grid/document module.
- **the workspace libraries.** `WebUIWorkspaces` is the grid engine (`SparseCellStore`,
  `FormulaEngine`/`FormulaGraph`, `SheetModel`, `GridGeometry`, `GridRenderer`,
  `GridClipboard`, `GridA11yMirror`) and the document engine (`RichTextDocument`,
  `DocStep`/`DocTransaction`, `DocRange`/`DocSelection`/`AnchorPos`, `DocsEditor`,
  `DocLayout`, `PasteNormalizer`, `CommentStore`, `DocA11yMirror`), plus the two
  region scaffolds (`SheetsLite`, `DocsLite`). `WebUICanvaWorkspace` is the canvas
  interaction (`CanvaInteraction`), the pose codec (`CanvaPose`, `CanvaSyncRecord`),
  the toolbar vocabulary (`CanvaAction`) and the region (`CanvaWorkspace.region`).
  `WebUICanvas` is the shared canvas leaf (scene, camera, display list, a11y mirror);
  `WebUISync` is the CRDT leaf the document engine links. `Documentation/API.md` carries
  the per-module tables.
- **a workspace is a capability island, not an app.** the server stays authoritative
  for anything that needs a database, a session, or another visitor; the island owns
  the client-local editing surface and reduces it locally. when a workspace needs
  collaboration or persistence, it declares `.sync`/`.storage` and the link shim and
  room transport (§8, §9) carry it.

---

## 2. mounting a workspace region

### `IslandView<I>` — the typed mount

`IslandView<I>` is the one mount view for every island (`Sources/WebUI/Island.swift`).
declaring it is the whole wiring: `WebUIDocument` harvests the mounted region from the
render walk and folds the capability name into the emitted `RuntimeConfig`, so the
engine grants, fetches and mounts the region with no second step. a string island uses
the engine's `{"input": …}` envelope; a typed island rides the versioned binary frame.

```swift
import WebUIWire

// the smallest interactive workspace island: a zoom level a click or an input
// steps, reduced inside the artifact with no websocket frame.
public enum WorkspaceBoardIsland: InteractiveIsland {
	public typealias Input = String
	public typealias State = Int
	public typealias Action = WorkspaceZoomAction

	/// the capability name the engine mounts (`data-webui-island`).
	public static let name = "workspace-board"

	/// the region starts at the input's zoom percentage, or 100.
	public static func initialState(from input: String) -> Int {
		Int(input) ?? 100
	}

	/// the one transition.
	public static func reduce(_ state: inout Int, action: WorkspaceZoomAction) {
		switch action {
			case .zoomIn: state = min(state + 10, 400)
			case .zoomOut: state = max(state - 10, 20)
		}
	}

	/// the region. each control carries `data-island-action` and nothing else.
	public static func body(_ state: Int, width: Int?) -> ViewNode {
		Div {
			Span { Text("zoom \(state)%") }
			Button("Zoom in", class: "button", type: .button)
				.islandAction(WorkspaceZoomAction.zoomIn)
			Button("Zoom out", class: "button", type: .button)
				.islandAction(WorkspaceZoomAction.zoomOut)
		}.viewNode
	}
}

/// the board's action vocabulary: a `family~verb` wire id, the same `ActionKey`
/// spelling a server-routed control uses.
public enum WorkspaceZoomAction: DecodableAction {
	public static let family = "workspace-board"

	case zoomIn
	case zoomOut

	public var parts: [ActionPart] { [ActionPart(verb)] }

	var verb: String { self == .zoomIn ? "zoom-in" : "zoom-out" }

	public init?(parts: [ActionPart]) {
		guard parts.count == 1 else { return nil }
		switch parts[0].decoded {
			case "zoom-in": self = .zoomIn
			case "zoom-out": self = .zoomOut
			default: return nil
		}
	}
}
```

the page mounts it with one line:

```swift,body
IslandView(WorkspaceBoardIsland.self, input: "100")
```

`IslandView` picks the interactive initializer from the conformance
(`init(_ type: I.Type, input: String) where I: InteractiveIsland, I.Input == String`)
and renders `body(initialState(from: input), width: nil)` server side as the region's
first paint — the same bytes the artifact produces before anyone clicks.

### `IslandMount` — the handle mount

the three shipped workspaces conform to `InteractiveIsland` in their product targets,
not in the libraries, so a host page that imports `WebUIWorkspaces` (or
`WebUICanvaWorkspace`) mounts the region from the handle instead of naming the type.
`IslandMount` emits the byte-identical region markup and the same harvested descriptor:

```swift
// a host page mounting a workspace library's region from its handle. the
// args envelope is the engine's {"input": …} spelling; the fallback is the
// library's own body, so the region serves the same paint the artifact does.
struct WorkspaceSheetsRegion: View {
	var body: some View {
		let input = "{\"rows\":1000000,\"columns\":100}"
		return IslandMount(
			SheetsLite.handle,
			argsJSON: "{\"input\":" + JSONString.quote(input) + "}",
			fallback: SheetsLite.body(input, width: nil)
		)
	}
}
```

- `SheetsLite.region(rows:columns:width:)` is the other server render for the grid —
  the chrome alone, with no config decode; the artifact's `body(_:width:)` calls it
  with the session's geometry. `CanvaWorkspace.seed(input, peer:)` +
  `CanvaWorkspace.region(state, width:)` are the canva pair; `DocsLite.body(input)` /
  `DocsLite.body(config)` are the document pair.
- a handle-mounted region loses one thing the typed door supplies: the island's style
  *catalog* (`I.Styles.allStyles`) is a witness only the type knows, so `IslandMount`
  cannot compile it. the server-rendered fallback's own `.styled(…)` elements still
  record their rules in the render walk, but the catalog rules for the hydrated
  branches — the classes the artifact addresses after mount — are what the page adds
  with `.styleScope(SheetsStyle.self)` (or declares beside the mount), exactly as a
  handle-mounting page must (`Documentation/ISLANDS.md` §1).
- a page that publishes the artifact url itself passes the handle in
  `RuntimeConfig(islands: [SheetsLite.handle])` (the `WebUIProbe --sheets` page does);
  an app that embeds the artifacts through the embed plugin passes
  `runtimeConfig: RuntimeConfig(islandURLs: WebUIIslandAssets.urls)` and needs no
  handle list — the mount folds the capability name into the emitted config.

### the emitted region

```html
<div data-webui-island="workspaces"
     data-webui-island-resize="true"
     data-webui-args='{"input":"{\"rows\":1000000,\"columns\":100}"}'>…fallback markup…</div>
```

`data-webui-island-state` is engine-owned: absent until mount, then `mounted` or
`unmapped`. an absent or failed artifact leaves `unmapped` and the server-rendered
fallback in place — the degrade path, and the reason a fresh clone runs
`plugin wasm-island` before the proof servers mean anything.

---

## 3. the contract a workspace product implements

the three products all conform to `InteractiveIsland`; the sheet also conforms to
`WorkerCompute` for the lazy formula cascade:

```swift,illustrative="type-signature excerpt — InteractiveIsland protocol requirements (Documentation/ISLANDS.md §1)"
public protocol InteractiveIsland: Sendable {
	associatedtype Input: IslandPayloadEncodable & IslandPayloadDecodable = String
	associatedtype Styles: StyleScope = EmptyStyleScope
	associatedtype State: Sendable
	associatedtype Action: DecodableAction = Never
	static var name: String { get }
	static var resizes: Bool { get }
	static var capabilities: ClientCapabilities { get }
	static var schemaVersion: UInt16 { get }
	static var handle: IslandHandle { get }
	static var syncRoom: String? { get }
	static var syncPeer: UInt32 { get }
	static func initialState(from input: Input) -> State
	static func reduce(_ state: inout State, action: Action)
	static func body(_ state: State, width: Int?) -> ViewNode
	static func handle(_ event: HostEvent, state: inout State, host: inout some HostSink)
	static func render(_ state: State, host: inout some HostSink)
}
```

| product conformance | `State` | `Action` | `syncRoom` | doors the product fills |
|---|---|---|---|---|
| `SheetsLite` (`SheetsIsland.swift`) | `SheetState` (a reference to one `SheetSession`) | — (`Never`) | `nil` | `initialState`, `body`, `handle` (pointer/wheel/key/clipboard/workerReply/resize/action), `render` (display list + ARIA grid mirror + keymap registration), `compute` (`WorkerCompute` → `SheetCompute.compute`) |
| `CanvaWorkspace` (`CanvaIsland.swift`) | `CanvaInteraction` | `CanvaAction` | `CanvaRoom.main.roomID.rawValue` (`canva`) | `initialState` (`CanvaWorkspace.seed(input, peer: syncPeer)`), `reduce`, `body`, `handle` (pointer/wheel/key/resize/fileReply/linkFrame/logReplay), `render` (display list, a11y digest, optional export) |
| `DocsLite` (`WebUIEditorIsland/Main.swift`) | `DocsState` (a reference to one `DocsSession`) | — | `DocsRoom.main.roomID.rawValue` (`docs`) | `initialState`, `body`, `handle`/`render` forwarded to `DocsSurface` |

- **`render(_:host:)` is the canvas door.** the grid, canva and editor products each
  paint through `host.flushSurface` / `host.flushAccessibility` (the canva export adds
  `host.exportSurface`), never a direct graphics call — that is what makes the same
  pair drive a recording host in `swift test`.
- **the grant is what the plugin audits.** `capabilities` is spelled as a literal on
  the product conformance (`[.graphics, .input, .worker]`,
  `[.graphics, .input, .sync, .storage]`) and the island plugin audits the artifact's
  imports against exactly that set. `SheetsLite.handle` carries the same three doors;
  `CanvaWorkspace.handle` and `DocsLite.handle` carry `.sync` + `.storage` because
  both join a WUI2 room and keep a durable log.
- **`syncRoom` is only useful with `.sync`.** an island that declares a room but no
  `.sync` grant joins nothing, so a room name alone ships no connection
  (`Documentation/ISLANDS.md` §1).
- **the product entry is one line.** `IslandEntry.run(Type.self)` owns the wasi
  plumbing and picks the interactive overload from the conformance; the sheet's
  `IslandEntry.run(SheetsLite.self)` resolves the `InteractiveIsland & WorkerCompute`
  overload because `SheetsLite` conforms to both.

```swift,illustrative="product entry imports the consumer capability and runtime modules; not host library-compilable"
// Sources/WebUIWorkspacesIsland/Main.swift
import WebUIClientRuntime
import WebUIWorkspaces

@main
struct WebUIWorkspacesIsland {
	static func main() {
		IslandEntry.run(SheetsLite.self)
	}
}
```

---

## 4. app bundles and client features

a workspace product is one capability per artifact. an **app bundle** hosts several
islands — and client features — behind one artifact: one `.wasm`, one fetch, one
instantiation, one linear memory, one runtime floor. `Documentation/ISLANDS.md` §12 is
the full bundle chapter; this section is the workspace-facing shape.

### `IslandBundle` — one `@main` type listing members

```swift,illustrative="bundle product imports WebUIClientRuntime and capability modules; the doc-gate canary target does not depend on WebUIClientRuntime, so this compiles on a consumer host and stays illustrative here"
import WebUIClientRuntime
import SpecCapabilities

// one artifact: the chart island (an exported library capability) plus the
// grid feature below.
@main
struct WorkspaceAppBundle: IslandBundle {
	static var islands: IslandList {
		ChartIsland.self
		WorkspaceGridSortFeature.self
	}
}
```

| type | shape |
|---|---|
| `IslandBundle` | `@IslandBundleBuilder static var islands: IslandList { get }`, `static var capabilities: ClientCapabilities { get }`; the extension provides `capabilities` as the union of every member's grant and `static func main()` as `IslandEntry.run(Self.self)`, so `@main struct …: IslandBundle { … }` needs no `main.swift` |
| `IslandList` | `members: [IslandMember]`, `static let empty`; the built-in builder is its only constructor |
| `IslandMember` | public metadata `name`, `resizes`, `isInteractive`, `grant`, `channels: [FeatureChannel]`, `isFeature: Bool`; the render/dispatch/event closures are `package` |
| `IslandBundleBuilder` | `@resultBuilder` with a string arm and a typed arm per island protocol plus `buildExpression<F: ClientFeature>(_)` |
| `BundleRegistry` | `install(_:)`, `member(named:)`, `register(region:member:)` / `member(forRegion:)`, `register(channel:member:)` / `member(forChannel:)` (typed `FeatureChannel`, `Int32` and `String` seams), `infoJSON` |
| `IslandEntry.run<B: IslandBundle>(_:)` | installs every member as the artifact's capability table; when the union grant is non-empty it installs the client ABI once with event/frame hooks walking the registry |

- `Island`, `InteractiveIsland` and `ClientFeature` are disjoint protocols, so a
  member's `Type.self` expression matches exactly one builder arm and
  `IslandEntry.run(MyIsland.self)` / `IslandEntry.run(MyBundle.self)` stay unambiguous.
- **the three shipped workspaces keep their conformance in their product targets.**
  `SheetsLite`, `CanvaWorkspace` and `DocsLite` become `InteractiveIsland`s in the
  product targets (above), so a bundle cannot list them by type: a workspace bundle
  lists capability-module island types and `ClientFeature` types — the exported
  `ChartIsland` is the library-declared island the repo ships — while the three
  workspaces keep shipping as their own products. moving a workspace conformance into
  a library capability module is what would make it bundle-eligible.
- **the name audit reads the declared list.** each `Type.self` in `islands` must
  resolve to exactly one conformer and carry a top-level `static let name = "…"`
  literal (or the `static var name: String { X.handle.name }` indirection the product
  conformances use); duplicate names fail the build. `webui_bundle_info` is emitted
  from the same builder list, so the runtime introspection equals the manifest.
- **a bundle whose members are all features is never fetched.** the engine fetches a
  bundle by a region member's name, so give a workspace bundle at least one island
  member; the `wasm-island` plugin prints a `WARNING <product>: all N member(s) are
  ClientFeature` line for the feature-only shape.
- `WorkerCompute` and the sync-room join are not wired for bundle members yet — a
  feature or island that needs the worker or the room ships as its own product (the
  three workspaces do).

### `ClientFeature` — a member without a region

a feature owns binary event channels instead of a rendered region: it answers
`webui_event(channel, ptr, len)` and `webui_frame(now)`, never renders markup, and
patches the page with `dom_apply` ops. the protocol lives in
`Sources/WebUIClientRuntime/ClientFeature.swift`.

```swift,illustrative="compiles on the host as a consumer module (imports WebUIClientRuntime + WebUIWire); the doc-gate canary target does not depend on WebUIClientRuntime, so this fence stays illustrative"
import WebUIClientRuntime
import WebUIWire

/// the grid feature: a `data-island-action` dispatch on the sheet region sets
/// the sorted column's marker attribute and toggles its header class.
public enum WorkspaceGridSortFeature: ClientFeature {
	public static let name = "workspace-grid-sort"
	public static var capabilities: ClientCapabilities { [.domOps] }
	// no `channels` declaration: a .domOps feature defaults to FeatureChannel.domAction (16)

	public static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome? {
		guard let request = IslandDispatchRequest(json: event.text) else { return nil }
		guard let key = ActionKey(wireID: request.action), key.family == "workspace-board" else { return nil }
		return .ops([
			.setAttr(id: request.region, name: "data-sort-action", value: key.wireID),
			.toggleClass(id: request.region, name: "sheet__bar--sorted", force: .toggle),
		])
	}
}
```

| type | shape |
|---|---|
| `ClientFeature` | `static var name: String`, `static var capabilities: ClientCapabilities` (default `[]`), `static var channels: [FeatureChannel]` (default `[]`), `static func handle(_ event: FeatureEvent, sink: inout some HostSink) -> FeatureOutcome?`, `static func frame(_ nowMilliseconds: Double, sink: inout some HostSink) -> FeatureOutcome?` (default `nil`) |
| `FeatureChannel` | (`WebUIWire`) `RawRepresentable` over `Int32`, `Hashable`, `Sendable`: `rawValue`, `init(rawValue:)`, `static let domAction` (16), `static func custom(_ rawValue: Int32)` |
| `FeatureEvent` | `channel: Int32`, `featureChannel: FeatureChannel`, `payload: [UInt8]` (an owned copy — no pointer escapes the call), `text: String` (lenient utf-8), `isEmpty` |
| `FeatureOutcome` | `.handled`, `.ops([DOMApplyOp])`, `.reply([UInt8])`, `encodedOps: [UInt8]?` |
| `IslandDispatchRequest` | the `{region, action, value}` request json the engine delivers on channel 16: `region: String`, `action: String`, `value: String?`, `init?(json:)`, `json` |

- **outcomes**: `nil` and `.handled` both answer `0`. `.ops` is encoded as a
  **version-1** `dom_apply` frame and applied through `sink.applyDOMOps` (§5).
  `.reply` writes raw bytes into the module frame buffer on wasm. a feature may also
  call `sink.applyDOMOps` directly.
- **the frame tick**: `frame(_:sink:)` runs on `webui_frame(now)`; the loader fires one
  tick at mount for a bundle with feature channels and further ticks come from
  `request_frame` (`HostSink.requestFrame()`). a feature that only reacts to events
  leaves the default and pays nothing.
- **the import audit** covers a feature like any member: `webui_core.dom_apply` needs
  `.domOps` in the bundle's union grant, spelled in the canonical
  `static var capabilities: ClientCapabilities { [.domOps] }` form beside the
  `static let name` literal.

---

## 5. `dom_apply` — the op vocabulary (version 1)

`dom_apply` is the binary frame a wasm member hands the host through
`webui_core.dom_apply`: a `u8 version` (1 or 2), a `u16` little-endian op count, then
each op as a `u8` opcode, a `u16`-length-prefixed target element id (≤ 256 bytes) and
the op's payload. the codec is `DOMApply` in `Sources/WebUIWire/DOMApply.swift`, and
`FeatureOutcome.ops([DOMApplyOp])` is the feature door that encodes it.

| opcode | `DOMApplyOp` case | effect |
|---|---|---|
| 1 | `.replace(id:html:)` | replace the target's markup; the id is re-stamped |
| 2 | `.append(id:html:before:)` | append before the child named `before` (`nil` = end); idempotent |
| 3 | `.text(id:text:)` | set the target's text content |
| 4 | `.morph(id:html:)` | keyed morph the target into `html` |
| 5 | `.setAttr(id:name:value:)` | set one attribute |
| 6 | `.removeAttr(id:name:)` | remove one attribute |
| 7 | `.setStyle(id:name:value:)` | set one inline style declaration |
| 8 | `.toggleClass(id:name:force:)` | toggle a class token under `.remove` / `.add` / `.toggle` |
| 9 | `.setProp(id:name:value:)` | set one dom property from the allow-list |
| 10 | `.reorder(id:childIDs:)` | reorder the target's children to `childIDs` |
| 11 | `.remove(id:)` | remove the target node |
| 12 | `.focus(id:start:end:flags:)` | **version 2** — deferred (§ below) |
| 13 | `.scroll(id:top:left:smooth:)` | **version 2** — deferred |
| 14 | `.dispatch(id:event:detail:)` | **version 2** — deferred |

```swift,body
let ops: [DOMApplyOp] = [
	.setAttr(id: "row-2", name: "data-state", value: "sorted"),
	.toggleClass(id: "row-2", name: "sheet__row--active", force: .add),
	.text(id: "sheet-status", text: "sorted by region"),
]
let frame = try DOMApply.encode(ops, version: .v1)
let decoded = try DOMApply.decode(frame)
```

- **`.ops` is version 1 only.** `FeatureRuntime.apply` encodes every `.ops` outcome as
  `DOMApply.encode(ops, version: .v1)`, matching the frozen kernel host's binary
  decoder, which reads version 1 only. a version-2 opcode (12–14) is refused by the
  encoder, so an op list carrying one answers `0` through `.ops` — nothing applies and
  the sink is never called. **v2 ops are a documented deferral**: `focus`, `scroll` and
  `dispatch` exist in the Swift codec (`DOMApply.encode(_:version:)` defaults to
  `.v1`; a caller asking for `.v2` gets the bytes) but a v2 frame handed to the engine
  is refused as malformed. write v1 ops only.
- **the caps are enforced on both sides**: 1 MiB payload, 1024 ops, 256-byte target
  id, 4096 `reorder` children, 65,534-byte `append` `before` string, plus the
  attribute-name (`[-A-Za-z_:][A-Za-z0-9_.:-]*`), style-name
  (`[A-Za-z_-][A-Za-z0-9_-]*`, at least one letter or `_`) and event-name
  (`[a-zA-Z0-9_-]+`) grammars. a frame that encodes always decodes; a bad frame throws
  a typed `DOMApplyError` anchored at the failing byte offset.
- **the engine scopes ops to the calling module's mounted regions.** a feature's
  `dom_apply` resolves target ids only inside the regions its module mounted: the page
  wrapper, an outer element, another island's region and a foreign nested region are
  refused, and the region root itself refuses `remove`/`replace`/`morph` while
  accepting non-destructive ops (the smoke feature's `setAttr` on its own region).
  `designer/dom-apply-scope-probe.mjs` is the gate that pins it.

---

## 6. the `data-island-action` control door

`.islandAction(_:)` (`Sources/WebUIWire/Action.swift`) tags a control with the local
action it fires. the emitted attribute is the action's wire identity — `family~slot~slot`,
the same frame a server-routed `data-action` carries — so one `ActionKey` spelling
serves both doors and the control cannot disagree with the reducer about what it
means:

```swift,body
// what `WorkspaceZoomAction.zoomIn` writes into the attribute: "workspace-board~zoom-in"
let wireID = WorkspaceZoomAction.zoomIn.key.wireID
let decoded = ActionKey(wireID: wireID)?.family
```

- **the click path.** the engine wires a capture-phase `click` listener and an `input`
  listener; each resolves `event.target.closest('[data-island-action]')`, then
  `el.closest('[data-webui-island]')`. the region must be **mounted**
  (`data-webui-island-state="mounted"`) and its module must export
  `webui_dispatch_event`; the engine writes `{region, action}` (plus `value` for an
  input) into the module's input buffer and calls `webui_dispatch_event`, reads the
  frame, sanitizes the fragment and swaps it into **that one region**. no websocket
  frame, no server handler. a click that patched the region also calls
  `preventDefault()`.
- **a control outside a mounted island region dispatches nothing.** a
  `data-island-action` on a page-level control, or inside a region that is still
  `unmapped` (absent artifact, or a capability the page's config does not grant), is
  inert — the listener returns false and the browser's default behaviour stands.
  `data-island-action` is the island's own door and the one exception to
  "island markup is behavior-free": the engine's behaviour dispatch never runs inside
  a mounted region (`Documentation/BEHAVIOUR.md`).
- **a gfx control carries both ids.** the canva toolbar's buttons write
  `data-gfx-action` (the surface shim's verb, its `export-png` arm sizes the surface)
  and `data-island-action="canva~<verb>"` (what makes the click reach Swift at all —
  the shim's binary action frame names a bare verb, which no `ActionKey` can resolve to
  a family). the sheet's toolbar uses `SheetsAction` (`GfxAction`, `data-gfx-action`)
  and its actions arrive through the host `.action` event.
- **the sibling input door.** `data-island-input="<region id>"` on a page input makes
  an `input` event write `args.value` onto that region's `data-webui-args` and
  re-mount the region — the page-owned door for a control the region markup does not
  own.

---

## 7. channel 16 — `.domAction` and its limits

`FeatureChannel.domAction` is wire number **16** — the first value past the engine's
own `EventChannel` 1…15. it is the channel the engine delivers every
`data-island-action` dispatch on to the region's bundle module.

- **binding.** a `.domOps` feature that declares **no** `channels` is bound to
  `[.domAction]` by the builder (`IslandMember(feature:)`); a feature that declares an
  explicit `static let channels: [FeatureChannel] = [.custom(40)]` gets exactly that
  list (an explicit list is never widened). `FeatureChannel.custom(_:)` is the escape
  hatch for a channel the engine does not produce — the feature is then driven only
  through the client ABI.
- **delivery.** `webui_bundle_info` carries each member's `channels`, the loader reads
  them into `mod.featureChannels`, and `dispatchIslandAction` delivers the request on
  channel 16 to the region's module **after** the island's own dispatch and patch:
  the same `{region, action, value}` payload is written into the shared input buffer
  and handed to `webui_event(16, ptr, len)`. the feature decodes it with
  `IslandDispatchRequest(json: event.text)` and reads the action's family and slots
  with `ActionKey(wireID: request.action)`.
- **`region` is the region element's DOM id.** the engine stamps its minted `rN` onto
  a region that carries no id, so a feature addresses the region with a `dom_apply`
  op by the payload's `region` (see the illustrative feature in §4).
- **routing by channel, not region.** the registry fills an `Int32` feature-channel
  table on install from every member's `channels` (first declaration wins), and
  `handleEvent` resolves that table first, then walks the non-feature members so the
  island channels keep reaching islands; an unknown channel answers `0`. region
  dispatch (`webui_dispatch_event`) never consults channels.
- **the limits worth naming:**
  - **click and input only, inside a mounted island region.** the engine has no
    `data-island-action` listener for any other event, and the control must sit inside
    a region whose artifact is mounted (above).
  - **v2 ops are deferred.** a `.ops` outcome is v1-only (§5); a feature that wants
    `focus`/`scroll`/`dispatch` has no client path yet.
  - **a feature rides a sibling island member's mount.** a bundle whose members are
    all features is never fetched on its own.
  - **the frame tick is explicit.** a feature gets one boot tick and further ticks
    only by requesting a frame; it runs on every `webui_frame(now)`, so a feature with
    no per-frame work should leave `frame` at its default.
  - **the dispatch channel is fixed at 16.** a consumer cannot make the engine deliver
    `data-island-action` on another number; a feature that overrides `channels` gets
    those channels and no longer receives channel-16 dispatches.

---

## 8. the server side — state, events, and the room transport

what a workspace needs from the server falls into three pieces: the first paint, the
server-rendered grid table, and (when the product declares `.sync`/`.storage`) the room
transport.

- **the first paint.** `IslandView` / `IslandMount` render `body(…, width: nil)` into
  the region, so a request with no artifact — or a failed mount — is still a complete
  page. the same `body` is what the artifact's `webui_render_region` produces.
- **the sheet table is a `WebUIWorkspaces` session on the server.** `SheetSession` is
  the grid model/geometry/engine/selection; `WebUISheetTable` renders a window of it as
  an interactive `role="grid"` table, rooted at one region id with one
  `ControlBinding` (`Documentation/DESIGN_SYSTEM.md` has the full component row):

```swift
// a server-rendered grid over a SheetSession: a 12 × 6 window of a larger sheet,
// with one region-scoped selection handler.
enum WorkspacesSheetRecipe {
	static func sheet() -> some View {
		let session = SheetSession(rows: 12, columns: 6)
		return WebUISheetTable(
			id: "ledger",
			session: session,
			rows: 0..<12,
			columns: 0..<6,
			label: "Ledger grid"
		)
	}
}
```

  a `WebUISheetTable` selection move patches the two moved cells; a handler that
  returns `.refresh` re-renders the page. `WebUIDataSheet` is the presentational
  preview beside it.
- **the room transport is a `RoomScope` per workspace.** the canva and editor products
  name their room through a `RoomScope` value — `CanvaRoom.main.roomID` (`canva`) and
  `DocsRoom.main.roomID` (`docs`) — and both `syncRoom` spellings are that room id, so
  the link shim's frame hash and the server's `RoomIngress` hash agree without a
  handshake:

```swift,body
let room = DocsRoom.main.roomID.rawValue      // "docs"
```

  the server mounts a room on `WebUIServerConfig.binaryIngress` (a
  `BinaryFrameIngress`): `RoomIngress` owns bind, ACL, presence, catch-up, the
  canonical log and fan-out for one room; `RoomDirectory` is the `Service` that owns
  the resident rooms and their WAL; `PresenceBeacon` keeps one slot per
  `(roomID, peerID)`; `RoomAuthorizer` resolves a session string to a `RoomRole`
  (`PeerRoomAuthorizer` for the probes, `HostRoomAuthorizer` in `WebUIHost` for an
  authenticated host). the composition and the commit closures are in
  `Documentation/OFFLINE_SYNC.md` → *the server side*; the probe compositions are
  `WebUIProbe --docs` (`DocsRoomState`) and `WebUIProbe --canva-sync`
  (`CanvaRoomState`).
- **the artifact route.** a host serves the `.wasm` as an asset —
  `WebUIAsset(path: "/__assets/webui-workspaces.wasm", bytes: …, contentType: "application/wasm", cacheSeconds: 0)`
  on a proof server; a shipped host embeds through the embed plugin and serves
  `WebUIIslandAssets.all` / `.urls`. `Documentation/ISLANDS.md` §3/§12.4 is the
  embedding contract.
- **`WebUIHost` owns identity, `WebUIServer` owns the transport.** `WebUIServer` has no
  edge to `WebUIAuth`; a hosted workspace that gates rooms by session passes a
  `HostRoomAuthorizer` (a policy `(sessionID, roomID) -> RoomRole?`) into the room
  composition. a workspace's own state stays client-side unless the product declares
  `.sync`/`.storage` and the page mounts the room.

---

## 9. offline — the worker, OPFS, and the IndexedDB log

a workspace that declares `.sync`/`.storage` gets the domain-agnostic offline path for
free; the workspace code never names the worker, the log or the shim. the full
contract is `Documentation/OFFLINE_SYNC.md`; the parts a workspace author meets:

- **lazy.** the engine fetches `/ui/webui-abi-link.js` only when the runtime names
  `sync`/`storage`, and `/ui/webui-abi-surface.js` only when it names `input` or the
  page mounts a `canvas[data-webui-gfx]`. the worker is fetched lazily by the link shim
  on its first blob request. a page that names none of these carries neither the
  request nor the bytes.
- **one join per artifact.** `IslandEntry.run` calls `webui_link.link_join` once for
  the island's `syncRoom` with the peer id from `InteractiveIsland.syncPeer`, and asks
  for one `webui_link.log_replay` when `.storage` is granted.
- **the IndexedDB byte log is the outbox.** the link shim batches `log_append` writes
  into one IndexedDB transaction per 500 ms window (database `webui-link`, store
  `log`, auto-increment keys), capped at 512 rows / 4 MiB with oldest eviction; a
  failed transaction requeues the batch (backoff up to 5 s) instead of dropping it. on
  every (re)connect the shim walks the log cursor and re-sends each record on the
  durable lane, deleting a row once the drain hands it to an open socket. the room's
  pose step is idempotent by stamp, so a redundant replay changes nothing.
- **leader election.** `navigator.locks.request('webui-link:<room>')` is held for the
  tab's lifetime; the holder opens the room's WebSocket `/ws` (binary WUI2 frames) and
  the other tabs mirror over `BroadcastChannel('webui-link:<room>')`. closing the tab
  releases the lock and the next waiter takes over.
- **`webui-worker.js` is the one lazy worker** (served at `/ui/webui-worker.js`, a
  same-origin static script so the CSP's `worker-src 'self'` holds). it answers both
  the generic compute door (`webui_worker_exec`, the sheet's formula cascade) and the
  OPFS blob store the link shim relays to.
- **OPFS bytes, trimmed oldest-first.** the worker's blob budget is 128 MiB
  (`134_217_728` bytes). a `put` writes `<name>.bin.tmp` then renames it into place (a
  failed write reports `written: -1` and leaves the prior blob intact); the index is
  rebuilt from `rootDir.values()` on first use, each entry's touch clock seeded from its
  `file.lastModified`, and an orphan `*.bin.tmp` is deleted during the rebuild. when
  `used` exceeds the budget, `trim()` removes entries oldest-touched first until
  `used <= BUDGET`, keeping the entry just written as the lone oversized one and
  reporting `over: true`. a rejected access handle answers `{t:'error'}` so the
  island's pending request completes instead of hanging.
- **the service worker** `webui-shell.js` (v3, a `webui-sw-v3` marker header)
  answers an offline reload; there is no app-visible forced-offline switch — the proof
  emulates the network with CDP and the shim reacts to its own socket lifecycle.
- **trimming the sheet's work.** the grid evaluates at most
  `SheetSession.inlineEvaluationLimit` (512) dirty cells inline and defers a larger
  cascade to the worker; `SheetCompute.maximumCount` is 30,000. the editor's
  `DocsState`/`SheetState` wrap the session behind a reference so a per-region state
  copy is pointer-sized, not session-sized.

---

## 10. deferred — the four shards that still own their behaviour

four engine feature shards are **not** islands yet: `feature-a11y-ext`, `feature-dnd`,
`feature-selection` and `feature-split` (`designer/assets/engine/features/a11y-ext.js`,
`dnd.js`, `selection.js`, `split.js`). their wasm migration was deferred, and they
**still own their behaviour** — the extended a11y wiring (focus-into/on-appear, skip-to,
relative time, roving, scroll-spy), drag-and-drop / reorder / copy, the text-selection
quote affordance and the split-pane grip all run in the kernel's feature shards exactly
as before, and a workspace that relies on them keeps using them.

- their files are live and shipped, so they are ratcheted rows in
  `designer/assets/engine/kernel-freeze.json` with empty export lists and no route of
  their own; when the migration lands the files are deleted and the rows become retired
  zero rows (`Documentation/KERNEL.md` → *deferred and open items*).
- nothing in this guide depends on them being islands: a workspace region's controls
  use `data-island-action` and its own artifact; a page-level drag, selection or split
  affordance is the shard's behaviour, not an island capability. the `WebUISplitView`
  component and the split shard are distinct doors — the component is a design-system
  view, the shard is the engine's drag-to-resize behaviour.
- **other deferrals worth knowing.** the `dom_apply` version-2 ops (`focus`, `scroll`,
  `dispatch`) exist in the Swift codec only (§5); `WorkerCompute` and the sync-room
  join are not wired for bundle members (§4); a bundle whose members are all features
  is never fetched (§4).

---

## 11. authoring walkthrough — a workspace island end to end

the reference implementations are the three products
(`Sources/WebUIWorkspacesIsland/`, `Sources/WebUICanvaWorkspaceIsland/`,
`Sources/WebUIEditorIsland/`) and the libraries they link. the steps below build a
minimal board island; swap in `SheetsLite`, `CanvaWorkspace` or `DocsLite` for a
shipped workspace.

### step 1 — the capability module (a leaf)

put the model and the markup in its own target so both sides reach it and nothing else
does. it must stay Foundation-free (it builds for wasm32-wasi) and may import only the
shared layer. the snippet in §2 (`WorkspaceBoardIsland`) is that module: the
`InteractiveIsland` conformance, the reducer, the `.islandAction` controls.

### step 2 — the product entry (one line)

```swift,illustrative="product entry imports the capability and runtime modules; not host library-compilable"
// Sources/WorkspaceBoardIsland/Main.swift
import WebUIClientRuntime
import WorkspaceBoard

@main
struct WorkspaceBoardIslandProduct {
	static func main() {
		IslandEntry.run(WorkspaceBoardIsland.self)
	}
}
```

`IslandEntry` (in `WebUIClientRuntime`) owns the wasi plumbing — the input and frame
buffers, utf-8 decode, the five standard exports, the mount-envelope decode, and the
sync/storage join for an island that declares them — so `main` is one unconditional
line with no `#if os(WASI)` at the call site.

### step 3 — the manifest

```swift,illustrative="Package.swift target manifest fragment"
.target(name: "WorkspaceBoard", dependencies: ["WebUIWire"]),
.executableTarget(
	name: "WorkspaceBoardIslandProduct",
	dependencies: ["WebUIClientRuntime", "WorkspaceBoard"]
),
```

the target's name is what the plugin discovers (every executable target whose name ends
in `Island`) and what it derives the capability name from. a shipped workspace keeps a
`…Island` product name and a `Main.swift` that is exactly the §3 entry.

### step 4 — the page

```swift,body
IslandView(WorkspaceBoardIsland.self, input: "100")
```

one expression emits the mount point, the escaped args envelope and the
server-rendered fallback, and grants the capability in the emitted config. for a
library workspace, mount from the handle instead (§2, `IslandMount`).

### step 5 — the bundle and the feature (optional)

fold the island into a bundle with a `ClientFeature` (§4): the feature receives
`data-island-action` dispatches on channel 16 and patches the region with a v1
`dom_apply` frame. a bundle is only worth it when a second capability or a feature
shares the artifact — one fetch, one memory.

### step 6 — build, embed, serve

```bash
swift package --disable-sandbox plugin wasm-island --all
# -> .build/out/Products/Release-webassembly-wasm32/<Product>.wasm
# -> .build/wasm-islands/IslandsManifest.json
swift build                          # regenerates WebUIIslandAssets from the manifest
```

serving is `WebUIIslandAssets.urls` (or `WebUIIslandAssets.all`) on the document; the
proof servers serve the `.wasm` by hand and are listed in §12.

### step 7 — verify

a `swift test` suite over the model target (`initialState`, each `reduce` case, the
`body` markup), `node designer/bundle-probe.mjs` for the mounted path, and the page's
own `WebUIProbe` selector (§12).

---

## 12. verifying the family

| gate | command | asserts |
|---|---|---|
| model tests | `swift test --disable-sandbox --filter "CanvaPoseMergeTests\|FormulaEngineTests\|IslandBundleTests\|ClientFeatureTests"` | the pose merge (stamps, idempotent replay, digest), the formula engine, the bundle builder/registry and the client-feature runtime |
| doc gate | `swift test --disable-sandbox --filter "DocSnippetContractTests\|DocTruthTests"` | this document's fences, links and retired-symbol truth (always on); the compile arm with `WEBUI_DOC_SNIPPET_GATE=1 WEBUI_EXTERNAL_CANARY=<canary>` |
| artifact build + audit | `swift package --disable-sandbox plugin wasm-island --all` | every island and bundle graph/export/import/name audit; the three workspaces cross-build |
| size pins | `swift package plugin budget` | each shipped artifact within its floor + allowance ceiling (`Documentation/ISLANDS.md` §12.7) |
| smoke | `swift package --disable-sandbox plugin gate smoke` | the artifacts serve as `application/wasm`, the page's interactive count, the bundle-backed regions |
| bundle probe | `node designer/bundle-probe.mjs` | one fetch / one instance, memory ceiling, local dispatch, missing-capability unmapped, trap recovery/quarantine, the feature's channel-16 action |
| dom_apply scope probe | `node designer/dom-apply-scope-probe.mjs` | ops apply only inside the calling module's mounted regions; foreign/nested regions refused; malformed names refused |
| OPFS trim probe | `node designer/opfs-trim-probe.mjs` | trim oldest-first, `used <= BUDGET`, `*.bin.tmp` cleanup, rejected access handle → `{t:'error'}`, IDB cap/prune |
| shell offline probe | `node designer/shell-offline-probe.mjs` | the service-worker offline reload path on both engines |
| proof servers | `WebUIProbe --sheets [port]`, `--canva [port]`, `--canva-sync [port]`, `--docs [port]` | the phase 4 sheet (:9128), phase 2 canva (:9127), phase 3 canva-sync (:9128), phase 5 editor (:9129) pages; give an explicit port when running `--sheets` and `--canva-sync` together |

- `--canva-sync` and `--docs` mount a room behind `RoomEcho` (see
  `Documentation/OFFLINE_SYNC.md` §running the proof); `--sheets` and `--canva` serve
  the artifact from `.build/out/…` and degrade to the server-rendered fallback when it
  is absent, so run `plugin wasm-island --all` before any of them.
- the counts each gate checks (how many checks, how many bytes) live in
  `Documentation/ARCHITECTURE.md` and `Documentation/KERNEL.md`; re-measure rather than
  copy a number from a document.

---

## 13. sibling documents

| document | what it covers |
|---|---|
| `Documentation/ISLANDS.md` | the capability-island contract: `Island`/`InteractiveIsland`, `IslandView`, typed payloads, the artifact wire, embedded Swift, the bundle chapter (§12) |
| `Documentation/API.md` | the public types by module — `WebUIWorkspaces`, `WebUICanvas`, `WebUISync`, `WebUIDesignSystem` (sheet table), `WebUIServer`/`WebUIHost` rooms and state |
| `Documentation/OFFLINE_SYNC.md` | the offline contract: the 38-byte pose record, the link shim, the IndexedDB byte log, the worker/OPFS store, the room transport |
| `Documentation/DESIGN_SYSTEM.md` | the design system, including the `WebUISheetTable` / `WebUIDataSheet` rows and the class vocabulary |
| `Documentation/CHARTS.md` | the single-area doc model this guide follows, and the chart island that shares the `data-island-action` door |
| `Documentation/KERNEL.md` | the frozen kernel, the shard roles and the deferred-shard rows (§deferred and open items) |
| `Documentation/BEHAVIOUR.md` | the engine behaviour vocabulary — and why island markup is behaviour-free |
| `Documentation/MIGRATION_NEXT.md` | the rename and retirement index for the current major (including the bundle migration notes) |
| `Documentation/STABILITY.md` | the frozen surface and the measured counts; prefer pointing here over quoting a number |
| `Documentation/ARCHITECTURE.md` | the gate table with each probe's measured check counts |
