# offline sync — the phase-3 contract

the durable-offline surface: one collaboration document, three tabs, one
leader socket, a service worker that answers a reload with zero server
requests, and an op log in IndexedDB that survives it. this file is the
architecture and the authoring contract; the numbers live in
`designer/phase3-multiplayer-offline-gate.mjs`.

since N3a the document is the **island's own state**: `CanvaWorkspace` is an
`InteractiveIsland`, its `State` is the interaction that owns the scene, and
every shape record carries the stamp of the pose that last won. there is no
separate collaboration document, no `LWWMap`, and no per-app browser shim.

## the pieces

| piece | where | what it is |
|---|---|---|
| `CanvaShape.poseStamp` | `Sources/WebUICanvas` | the last-writer-wins stamp, resident on the shape the canvas already owns (no separate pose map: the s5 spike priced one at 8,061 B) |
| `CanvaPose` / `CanvaSyncOp` / `CanvaSyncRecord` | `Sources/WebUICanvaWorkspace` | the pose, the op, and the 38-byte durable wire unit with its `HLC` |
| `CanvaPoseDocument` | same target | the *room's* per-shape register (sorted array, binary search) and the digest the server reports; the browser never instantiates it |
| `CanvaWorkspace.handle` / `render` | `Sources/WebUICanvaWorkspaceIsland` | the unified island doors: a `.linkFrame` is decoded and applied by stamp, a pointer gesture queues its pose writes, `render` flushes the display list and the accessibility digest |
| `webui-abi-link.js` | `designer/assets` | the domain-agnostic transport: `navigator.locks` election, WUI2 `/ws`, `BroadcastChannel` relay, the coalesced IndexedDB byte log |
| `webui-worker.js` | `designer/assets` | the one lazy worker: generic compute and the OPFS blob store the link shim relays to |
| `webui-shell.js` | `designer/assets` | service worker v2: content-hashed precache, offline route shell, marker header |
| `RoomHub` | `Sources/WebUIProbe/RoomHub.swift` | the probe's room transport: `RoomDirectory` + `PresenceBeacon` on a WUI2 ingress, and a `CanvaPoseDocument` |
| `WebUIServerConfig.binaryIngress` | `Sources/WebUIServer` | the host seam that hands decoded WUI2 frames to a room |

the capability island stays a leaf: it links the renderer, the wire and the
canvas — and no CRDT. the merge rule is one comparison on a stamp the shape
already carries, which is why the collaboration layer costs the artifact
almost nothing.

## the op

one durable op is a WUI2 frame (lane 0, `msgKind` 1) whose payload is 38 bytes,
big-endian:

```text
offset  size  field
0       1     kind (1 = setPose)
1       1     flags
2       4     shapeID      UInt32
6       4     x            Float bit pattern
10      4     y            Float bit pattern
14      4     rotation     Float bit pattern
18      4     scale        Float bit pattern
22      8     stamp.epochSeconds
30      4     stamp.counter
34      4     stamp.peerID
```

the stamp is a `WebUIWire.HLC`. a record applies exactly when its stamp is
strictly greater than the stamp resident on the shape — `max` under a total
order is commutative, associative and idempotent, so any order of the same op
set reaches the same document, and a reconnect that replays the log changes
nothing.

the digest both sides compute is fnv-1a 64 over the live entries by ascending
shape id, each entry `id | x | y | rotation | scale | stamp` (36 bytes),
rendered as 16 lowercase hex characters. `CanvaScene.poseDigest()` and
`CanvaPoseDocument.digest()` are the two halves; equality of that one string is
what "the tabs converged" means. fnv-1a rather than sha-256 on purpose: the
artifact's headroom is measured in hundreds of bytes and the digest is an
equality check, not a signature.

## the browser side

- **lazy.** the engine fetches `/ui/webui-abi-link.js` only when the runtime
  names `.sync`/`.storage`. a production page that names neither carries
  neither the request nor the bytes.
- **join once.** `IslandEntry.run` calls `webui_link.link_join` once per
  artifact for the island's `syncRoom`, with the peer id derived from the room
  name. a join that arrives before the shim's script has executed is parked on
  the window by the engine and drained when the shim installs — the wasm module
  and the script are two async fetches and either may land first.
- **framed payloads.** the shim frames every channel-9 payload as
  `u32 length + bytes`, which is the layout `HostEvent.linkFrame` decodes; the
  engine writes an allocated copy into the module's linear memory and calls
  `webui_event(9, ptr, len)`.
- **leader election.** `navigator.locks.request('webui-link:<room>')` is held
  for the tab's lifetime. the holder opens the room's WebSocket; the others
  mirror over `BroadcastChannel`. closing the tab releases the lock and the
  next waiter takes over — that is the phase-3 takeover proof.
- **bind on connect.** the shim's socket sends a control hello (lane 3,
  `msgKind` 4, the peer id) as soon as it opens; the room binds that connection
  as the leader and answers with the canonical log.
- **coalesced writes.** `logAppend` only queues; one `setTimeout` per 500 ms
  window writes the whole batch in a single IndexedDB transaction.
- **the log is the outbox.** on every (re)connect the shim walks the log cursor
  and re-sends each record on the durable lane, so a tab that edited with no
  socket drains into the room once one exists. the room de-duplicates by stamp,
  so a redundant replay costs nothing.
- **OPFS.** the shim posts blob requests to `webui-worker.js`, which holds one
  sync access handle at a time behind `navigator.locks` and evicts
  least-recently-used blobs until the 128 MiB budget holds.
- **no forced-offline switch.** the gate emulates the network with CDP and the
  shim reacts to its own socket lifecycle; there is no app-visible flag to set.

## service worker v2

`/ui/webui-shell.js` is a template with a `"__WEBUI_PRECACHE__"` marker. the
server replaces it with `[{"u":…,"h":…}]` computed from the bytes it actually
serves — engine, engine-ext, gfx, surface, link, editor, worker, the sheet, and
every `.wasm` asset in `WebUIServerConfig.assets`. install fetches each entry,
hashes it, and refuses to cache a mismatch. the page response is cached under
`/`; a navigation matches with `ignoreSearch: true`, which is what makes
`/?peer=3` resolve while offline. every served response carries
`X-WebUI-Served-By: webui-sw-v2`. the shell body is `no-cache` (a cached worker
never updates), and `Service-Worker-Allowed: /` is already on every response.

## running the proof

```bash
swift package --disable-sandbox plugin wasm-island --all
node designer/phase3-multiplayer-offline-gate.mjs
```

the gate prints the leader election, the room's bound peer, a drag on the
leader converging three tabs on the room's digest, a drag in a *follower*
reaching the room through the leader's socket, the leader takeover, the
offline edits, the zero-request reload, the log drain on reconnect, the fresh
tab's catch-up, the heap and wasm budgets, the ACL refusals and the CSP. it
never reuses a port with another gate: :9128 is the sync probe's.

## limits worth naming

- the cached page carries a render token minted when it was fetched. after an
  offline reload the page's ordinary event socket is stale by construction; the
  room lane is binary and token-free, so collaboration works while a
  token-bound event would be refused. a host that reloads online re-renders.
- the graphics shim still forwards **no keys** to an island: the shortcut table
  (`p`/`v`, delete, escape, meta-z/y) lives in `CanvaInteraction.key` and is
  proven through `HostTestRig`, and the browser door for it is
  `webui_input.keymap_register` — which the surface shim owns and which this
  shim does not implement yet. the shim's own size ceiling has no room for it.
- `webui-abi-gfx.js` carries two input vocabularies: the unified host events,
  for a canvas that sets `data-gfx-events="host"`, and the legacy 28-byte
  `CanvaInputFrame` every other product still decodes. the sheets product moves
  to the unified door in N3b; the legacy encoder retires with it.
- CDP network emulation is reset by a cross-document navigation in some
  chromium builds; the gate therefore asserts the *server's* request counter
  and the navigation's `transferSize`, not `navigator.onLine`, for the
  zero-request claim.
