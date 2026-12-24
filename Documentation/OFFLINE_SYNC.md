# offline sync — the phase-3 contract

the durable-offline surface: one collaboration document, three tabs, one
leader socket, a service worker that answers a reload with zero server
requests, and an op log in IndexedDB that survives it. this file is the
architecture and the authoring contract; the numbers live in
`designer/phase3-multiplayer-offline-gate.mjs`.

three layers share the word "sync" here; keep them apart:

1. **the wasm-island link path** — the phase-3 proof and its browser half.
   `CanvaWorkspace` is an `InteractiveIsland`, its `State` (`CanvaInteraction`)
   owns the scene, and every shape carries `CanvaShape.poseStamp`, the stamp of
   the pose that last won. the browser pieces are the domain-agnostic link shim
   (`webui-abi-link.js`), the graphics/input bridge (`webui-abi-surface.js`),
   the worker and OPFS store (`webui-worker.js`), and the service worker
   (`webui-shell.js`). there is no separate collaboration document for canva,
   no `LWWMap` in the artifact, and no per-app sync shim — `webui-abi-sync.js`
   and `webui-abi-sync-opfs.js` were deleted in N3a, and `/ui/webui-abi-sync.js`
   is a 404.
2. **the `WebUISync` module** — `Sources/WebUISync/`, library product
   `WebUISync`: a pure-value CRDT leaf (`FractionalKey`, `LWWMap`,
   `FugueSequence`, `CycleFreeTree`, `StateVector`, `EditHistory` /
   `EditRecord` / `UndoableDocument`; the `HLC` stamp lives in `WebUIWire`). it
   compiles for the embedded wasm SDK and backs the `WebUIWorkspaces` document
   engine (`Schema.swift`, `Editing.swift`, `Transaction.swift`,
   `Selection.swift`, `CommentThread.swift`, `DocsSurface.swift`).
   `WebUICanvaWorkspace` and the canva artifact do not depend on it: the canva
   pose register is a stamp on the shape, not a map.
3. **the server-side room transport** — `Sources/WebUIServer/Rooms/`, mounted
   through `WebUIServerConfig.binaryIngress`. `RoomIngress` implements
   `BinaryFrameIngress` and owns bind, ACL, presence, catch-up, the canonical
   log and fan-out for one named room; `WebUIServer.RoomDirectory` owns the
   resident rooms and their WAL. `WebUIProbe --canva-sync` and
   `WebUIProbe --docs` mount that transport behind `RoomEcho`.

## the pieces

| piece | where | what it is |
|---|---|---|
| `CanvaShape.poseStamp` | `Sources/WebUICanvas/CanvaScene.swift` | the last-writer-wins stamp, resident on the shape the canvas already owns (`HLC.zero` = unstamped; no separate pose map — the s5 spike priced one at 8,061 B) |
| `CanvaPose` / `CanvaSyncOp` / `CanvaSyncRecord` | `Sources/WebUICanvaWorkspace/CanvaPose.swift` | the pose, the op, and the 38-byte durable wire unit with its `WebUIWire.HLC` |
| `CanvaPoseDocument` | same file | the *room's* per-shape register (sorted array, binary search) and the `digest()` the server reports; the browser never instantiates it |
| `CanvaWorkspace` / `CanvaInteraction` | `Sources/WebUICanvaWorkspace/CanvaWorkspace.swift` | the state machine (`region(_:width:)`, `applyRemote(_:)`, `poseDigest()`, `drainPoseRecords()`, `key(_:phase:modifiers:now:)`), `CanvaRoom` (`RoomScope`, room id `canva`) and `CanvaWorkspace.handle` (grant `.graphics`, `.input`, `.sync`, `.storage`) |
| `CanvaWorkspace: InteractiveIsland` | `Sources/WebUICanvaWorkspaceIsland/CanvaIsland.swift` | the wasm product's doors: `initialState`, `reduce`, `handle(_:state:host:)`, `render(_:host:)`, `syncRoom = CanvaRoom.main.roomID.rawValue` (`"canva"`); `Main.swift` calls `IslandEntry.run(CanvaWorkspace.self)` |
| `WebUISync` | `Sources/WebUISync/` | the CRDT leaf described above; imported by `WebUIWorkspaces`, not by `WebUICanvaWorkspace` |
| `webui-abi-link.js` | `designer/assets` | the domain-agnostic transport: `navigator.locks` election, WUI2 `/ws`, `BroadcastChannel` relay, the coalesced IndexedDB byte log |
| `webui-abi-surface.js` | `designer/assets` | the graphics executor (`webui_gfx`) and unified input bridge (`webui_input`): display-list replay, IME, clipboard, keymap chords, file pickers |
| `webui-worker.js` | `designer/assets` | the one lazy worker: generic compute (`webui_worker_exec`) and the OPFS blob store the link shim relays to |
| `webui-shell.js` | `designer/assets` | service worker v3: content-hashed precache, offline route shell, `webui-sw-v3` marker header |
| `RoomIngress` | `Sources/WebUIServer/Rooms/RoomIngress.swift` | the room transport actor: bind, ACL, presence, catch-up, durable commit, fan-out for one room; a `BinaryFrameIngress` |
| `RoomDirectory` / `PresenceBeacon` / `RoomAuthorizer` / `PeerRoomAuthorizer` | `Sources/WebUIServer/Rooms/` | the canonical log + WAL + backplane service, the presence slots, the ACL port and its `peer-<n>` probe/test conformer |
| `WebUIServerConfig.binaryIngress` | `Sources/WebUIServer/WebUIServerConfig.swift` | the host seam that hands decoded WUI2 frames to a room (`(any BinaryFrameIngress)?`, `nil` by default) |
| `RoomEcho` / `CanvaSyncProbe` | `Sources/WebUIProbe/RoomEcho.swift`, `Sources/WebUIProbe/CanvaSync.swift` | the probe's leader echo and the `--canva-sync` composition |

the capability island stays a leaf: `WebUICanvaWorkspaceIsland` links
`WebUIClientRuntime`, `WebUICanvas`, `WebUICanvaWorkspace` and `WebUIWire`, and
no CRDT library. the merge rule is one comparison on a stamp the shape already
carries, which is why the collaboration layer costs the artifact almost
nothing.

## the op

one durable op is a WUI2 frame on the durable lane (lane 0); the canva island's
live send sets `msgKind` 1 (`CanvaSyncOp.Kind.setPose`) and the room's ingress
treats `msgKind` as app vocabulary. the payload is 38 bytes, big-endian:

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
nothing. `CanvaInteraction.applyRemote(_:)` also pulls the local clock past the
remote stamp first, so a local edit made after receiving a record always wins.

the digest both sides compute is fnv-1a 64 (`CanvaPoseHash`, in
`Sources/WebUICanvas/CanvaPoseHash.swift`) over the live entries by ascending
shape id, each entry `id | x | y | rotation | scale | stamp` (36 bytes),
rendered as 16 lowercase hex characters. `CanvaScene.poseDigest()` and
`CanvaPoseDocument.digest()` are the two halves; equality of that one string is
what "the tabs converged" means. fnv-1a rather than sha-256 on purpose: the
artifact's headroom is measured in hundreds of bytes and the digest is an
equality check, not a signature.

## the browser side

- **lazy.** the engine fetches `/ui/webui-abi-link.js` only when the runtime
  names `sync`/`storage`. `/ui/webui-abi-surface.js` loads when the runtime
  names `input` or the page mounts a `canvas[data-webui-gfx]`. the worker is
  fetched lazily by the link shim on its first blob request. a production page
  that names none of these carries neither the request nor the bytes.
- **join once.** `IslandEntry.run` (`installLinkDoor`) calls
  `webui_link.link_join` once per artifact for the island's `syncRoom`, with
  the peer id from `InteractiveIsland.syncPeer` (fnv-1a 32 over the room name,
  folded to 16 bits, never zero), and asks for one `webui_link.log_replay` when
  `.storage` is granted. the hostcall lands on `WebUIABILink.join(room, peer,
  sink)`; a join that arrives before the shim's script has executed is parked
  on `window.__webuiLink` by the engine and drained when the shim installs —
  the wasm module and the script are two async fetches and either may land
  first.
- **framed payloads.** the shim frames every channel-9 payload as
  `u32 length + bytes`, which is the layout `HostEvent.linkFrame` decodes; the
  engine writes an allocated copy into the module's linear memory, calls
  `webui_event(9, ptr, len)`, then frees it. channel 10 carries
  `HostEvent.logReplay` as `request u32 | origin u32 | bytes`; channel 11
  carries blob replies.
- **leader election.** `navigator.locks.request('webui-link:<room>')` is held
  for the tab's lifetime. the holder opens the room's WebSocket `/ws` (binary
  WUI2 frames); the others mirror over `BroadcastChannel('webui-link:<room>')`.
  closing the tab releases the lock and the next waiter takes over — that is
  the phase-3 takeover proof. the leader's socket reconnect uses its own
  exponential backoff: `BACKOFF_MIN` 250 ms, doubling per attempt with ±25%
  jitter, capped at `BACKOFF_MAX` 5 s.
- **bind on connect.** the shim's socket sends a control hello (lane 3,
  `msgKind` 4, the 4-byte peer id) as soon as it opens; `RoomIngress` binds
  that connection to the peer (`peer-<n>` session), answers control `msgKind`
  5 with the peer id, and follows with one `syncCatchup` frame (lane 2,
  `msgKind` 1) per record in the room's canonical log.
- **coalesced writes.** `logAppend` only queues; one `setTimeout` per 500 ms
  window writes the whole batch in a single IndexedDB transaction (database
  `webui-link`, store `log`, auto-increment keys). a failed or unavailable
  transaction requeues the batch (the retry backs off from 500 ms, doubling, to
  a 5 s cap)
  instead of dropping it, and the queue itself is capped at 512 rows /
  4 MiB with oldest eviction.
- **the log is the outbox.** on every (re)connect the shim walks the log cursor
  and re-sends each record on the durable lane (lane 0), so a tab that edited
  with no socket drains into the room once one exists. a row is deleted once
  the drain hands it to an open socket (`row.delete()` after `writeSocket`
  returns 1); a failed send stops the drain and leaves the remaining rows for
  the next connect. the store is additionally capped at 512 rows / 4 MiB and
  prunes oldest rows past either cap after each committed batch. the room
  appends every accepted frame to its canonical log, and the app's pose step is
  idempotent by stamp (`CanvaPoseDocument.apply(_:)` ignores a stale or
  duplicate stamp), so a redundant replay changes nothing in the room's
  document.
- **OPFS.** the shim posts blob requests to `webui-worker.js` (a same-origin
  `/ui/webui-worker.js` worker, so `worker-src 'self'` holds). every OPFS
  request answers: an `answer()` rejection (quota, denied, lock failure) posts
  `{t:'error', error}` so the island's pending request completes instead of
  hanging. `put` writes a temp file (`<name>.bin.tmp`) then renames it into
  place (a failed write reports `written:-1` and leaves the prior blob intact).
  the rename is cross-engine: a handle whose `move` takes the two-argument form
  (`move(destinationDirectory, newName)`, WebKit 26.5's only signature) is moved
  with it, and a one-argument `move(name)` refusal (`TypeError` /
  `NotSupportedError`) retries the two-argument form; a host without `move`
  falls back to rewriting the target through a sync access handle.
  the worker holds one sync access handle at a time per blob behind
  `navigator.locks.request('webui-opfs:<id>')`. the index is rebuilt from
  `rootDir.values()` on first use, so a new worker instance (page reload)
  sees the blobs already in OPFS; each entry's `at` comes from its
  `file.lastModified` (the touch clock is seeded past the newest of them), so
  the oldest-touched eviction order survives a reload regardless of directory
  order, and an orphan `*.bin.tmp` (a crash between the temp write and the
  rename, or a put whose access handle rejects) is deleted during the rebuild.
  the budget is 128 MiB (`134_217_728` bytes);
  when `used` exceeds it, `trim()` sorts the tracked entries oldest-touched
  first and removes them one at a time until `used <= BUDGET`, keeping the
  entry just written as the lone oversized one and reporting `over: true`; a
  failed remove leaves `used` unchanged and continues to the next candidate.
- **no forced-offline switch.** the gate emulates the network with CDP and the
  shim reacts to its own socket lifecycle; there is no app-visible flag to set.

## the server side

`WebUIServerConfig.binaryIngress` is the door between `WebUIServer`'s WUI2
decoder and a host's room transport. `nil` — the default — keeps the pre-room
behaviour: a binary frame is decoded, bounded (1009 on an oversized frame, 1002
on a malformed header), counted, and a control ping is answered with a pong.
when an ingress is supplied, every frame except a control ping is handed to
`BinaryFrameIngress.receive(_:connection:)`, its returned frames are written
back to that one socket in order, and `disconnected(connection:)` runs when
the socket closes. the server never broadcasts a reply: fan-out is the room's
decision.

```swift
/// one named room, mounted on the server's binary lane.
struct RoomHost {
	let rooms: RoomDirectory
	let presence: PresenceBeacon
	let ingress: RoomIngress

	init(roomID: RoomID) {
		let backplane = InMemoryPubSubBackplane()
		let authorizer = PeerRoomAuthorizer()
		let rooms = RoomDirectory(
			authorizer: authorizer,
			persistence: InMemoryDocumentStore(),
			backplane: backplane
		)
		let presence = PresenceBeacon(backplane: backplane)
		self.rooms = rooms
		self.presence = presence
		self.ingress = RoomIngress(
			roomID: roomID,
			rooms: rooms,
			presence: presence,
			authorizer: authorizer
		) { frame, _ in
			// decode the app's durable op from `frame.payload` and apply it to
			// the room's document; an empty reply fans the frame out unchanged.
			_ = frame.payload.count
			return [WSBinaryFrame]()
		}
	}

	/// the configuration a `WebApp` hands its `WebUIServer`.
	var configuration: WebUIServerConfig {
		WebUIServerConfig(binaryIngress: ingress)
	}
}
```

- **`RoomIngress`** (`Sources/WebUIServer/Rooms/RoomIngress.swift`) is an actor
  conforming to `BinaryFrameIngress`. it hashes the room name with fnv-1a 32
  (`roomHash(_:)`) so client and server agree on the WUI2 header's `roomID`
  without a handshake, and it refuses a frame for another room. its lanes:
  control lane 3 (`msgKind` 4 bind, `msgKind` 5 bind ack, `msgKind` 6 refusal
  byte), durable lane 0 (must be a bound leader connection and an authorized
  role with `canCommitDurableOps`; commits to the room's log/WAL, runs the
  host's `commit` closure, then fans the frame out to the leader socket),
  ephemeral presence lane 1 (`PresenceBeacon` update, relayed to the leader),
  and sync catch-up lane 2 (one frame per canonical log record). `Refusal` raw
  values are `notBound = 1`, `notAuthorized = 2`, `malformed = 3`,
  `wrongRoom = 4`. `runACLSelfCheck()` is a door the host calls once, not a
  constructor side effect. `stats()` reports commits, refusals, `aclRefusals`,
  `aclSelfCheck`, presence counts, `boundPeers`, `leaderBound`,
  `leaderConnection`, `logCount`, `lastSequence` and (when attached) the
  server's request count.
- **`RoomDirectory`** (`Sources/WebUIServer/Rooms/RoomDirectory.swift`) is the
  `Service` actor that owns the resident rooms: the `RoomAuthorizer` is
  consulted at join and again before every durable commit
  (`RoomRole.viewer` never commits; `commenter`/`editor` do), the frame enters
  the canonical log and the `DocumentPersistence` WAL (`DiskWALStore` with
  coalesced fsync for a deployment, `InMemoryDocumentStore` for tests and the
  probe), the backplane publishes it, and idle rooms are flushed and evicted
  under the 64 MiB default cache budget.
- **`PresenceBeacon`** (`Sources/WebUIServer/Rooms/PresenceBeacon.swift`) keeps
  one slot per `(roomID, peerID)` and coalesces cursor/selection updates on a
  33 ms (30 Hz) cadence with a 10 s TTL, publishing through the
  `PubSubBackplane` (`InMemoryPubSubBackplane` is the single-node conformer).
- **`RoomAuthorizer`** (`Sources/WebUIServer/Rooms/RoomAuthorizer.swift`)
  resolves a session string to a `RoomRole`. `PeerRoomAuthorizer` is the
  probe/test door that admits any `peer-<n>` session as `.editor`;
  `RoomIngress` spells a bound peer as `"peer-" + String(peer)`.
- **the probe.** `WebUIProbe --canva-sync [port]` (`CanvaSyncProbe`, default
  port 9128) builds `InMemoryPubSubBackplane`, `PresenceBeacon`,
  `PeerRoomAuthorizer`, `RoomDirectory(authorizer:persistence:backplane:)` with
  `InMemoryDocumentStore`, an actor `CanvaRoomState` holding a
  `CanvaPoseDocument`, and a `RoomIngress(room: CanvaRoom.main, ...)` whose
  `commit` closure decodes `CanvaSyncRecord(payload: frame.payload)` and
  applies it to the room's document. it runs `runACLSelfCheck()`, mounts a
  `RoomEcho(inner: ingress)` as `configuration.binaryIngress` (the `WebApp`
  owns its server and never hands it back, so the echo returns the leader-bound
  frame to the sending connection), runs `rooms` and `presence` as
  `extraServices`, serves `/` and `/sync/stats` as responders, and points the
  ingress's request counter at `server.servedRequestCount`. the workspace
  artifact is served at `/__assets/webui-canva-workspace.wasm` with
  `cacheSeconds: 0`. `WebUIProbe --docs` mounts the same transport for
  `DocsRoom.main` with a `DocsRoomState` commit step.

## asset routes and lazy loading

`Sources/WebUIServer/AssetRoutes.swift` serves the real client pieces. the
browser-facing assets in `designer/assets` are `webui-kernel.js`,
`webui-anchor-fallback.js`, `webui-abi-surface.js`, `webui-abi-link.js`,
`webui-worker.js`, `webui-dev-hud.js` and `webui-shell.js` (plus
`design-system.css`, `client-features.txt`, `page-scopes.txt` and the `engine/`
feature shards the client shards are built from). the routes are:

- `/ui/webui-kernel.js` and the `/ui/webui-engine.js` alias — the engine (one
  kernel source, the same cached bytes on both routes), short cache policy; the
  flat `webui-engine-ext.js` is deleted and its route answers 404.
- `/ui/webui-abi-surface.js` — the surface shim (`WebUIABISurface` /
  `WebUIEngineGfx`), lazy when the runtime names `input` or a
  `canvas[data-webui-gfx]` is present.
- `/ui/webui-abi-link.js` — the link shim (`WebUIABILink`), lazy when the
  runtime names `sync`/`storage`.
- `/ui/webui-worker.js` — the one lazy worker; a same-origin static script so
  the CSP's `worker-src 'self'` holds.
- `/ui/webui-dev-hud.js` — fetched only when the runtime sets `devHUD`;
  `no-cache`.
- `/ui/webui-shell.js` — the service worker template (dynamic body,
  `no-cache`).
- `/__assets/client.<tag>.js` — content-addressed client feature shards
  (`ClientAssets`), immutable for a year.

the retired shims are gone from `designer/assets` (the 7-file allowlist in
`Tests/WebUITests/ClientABITests.swift` pins the exact set), and the routes
answer 404: `/ui/webui-abi-gfx.js` and `/ui/webui-abi-editor.js` asserted by
`designer/phase5-editor-gate.mjs`, and `/ui/webui-abi-sync.js` asserted by
`designer/phase3-multiplayer-offline-gate.mjs` (N3a;
`webui-abi-sync-opfs.js` is retired with no route probe).

## service worker v3

`/ui/webui-shell.js` is a template with a `"__WEBUI_PRECACHE__"` marker. the
server replaces it with `[{"u":…,"h":…}]` computed from the bytes it actually
serves — `/ui/webui-kernel.js`, the `/ui/webui-engine.js` compatibility alias
(same kernel bytes), `/ui/webui-anchor-fallback.js`, `/ui/webui-abi-surface.js`,
`/ui/webui-abi-link.js`, `/ui/webui-worker.js`, `/__assets/css` (the minified
design-system sheet), and every non-empty `application/wasm` asset in
`WebUIServerConfig.assets` (duplicates dropped by url). install fetches each
entry (`cache: 'no-store'`), hashes it with SHA-256, and refuses to cache a
mismatch (the install fails); it then fetches `/` and caches the page under `/`.
the cache name is `webui-shell-v3-<first 12 hex of the first entry's hash>` (or
`webui-shell-v3-dev` when the manifest is empty). a navigation matches with
`ignoreSearch: true` and falls back to `/`, which is what makes `/?peer=3`
resolve while offline; a non-navigation GET matches `ignoreSearch` and caches
successful responses. `/ws`, non-GET requests and cross-origin requests bypass
the worker. every response the worker answers or precaches carries
`X-WebUI-Served-By: webui-sw-v3`; activate deletes older `webui-shell-*`
caches and claims the open clients. the shell body is served `no-cache` (a
cached worker never updates), the server sends `Service-Worker-Allowed: /`,
and the engine registers the worker with scope `/` only when the runtime config
names the `offline` capability.

## bounded memory

- **inbound binary frames.** the engine's `/ws` transport refuses an inbound
  binary frame over `Math.max(1048576, maxFrameBytes)` and the link shim
  refuses a frame over `MAX_INBOUND_BYTES` (1 MiB) before copying it; the
  islands driver refuses an over-cap frame before the kernel walk as well. the
  server's inbound cap stays 128 KiB (`maxBinaryFrameSize`); the client cap is
  the 1 MiB hard floor for a relayed frame.
- **island memory ceiling.** `ISLAND_MEMORY_CEILING` is 64 MiB
  (`67_108_864` bytes). `islandLinkSink` caps channel 9 (network frames) at the
  1 MiB inbound cap and the local channels 10 (log replay) / 11 (blob reply) /
  12 (worker reply) at `ISLAND_MEMORY_CEILING`, so a local reply above 1 MiB is
  still delivered. `islandLinkSink` and `deliverBinaryToKernels` check the
  payload against the ceiling and `islandOverCeiling` BEFORE calling
  `webui_alloc` and again after the event, calling `islandBudgetExceeded`
  (module dead, regions `unmapped`) when crossed.
- **allocator cap.** `MemoryAllocator.allocate` refuses a length that would
  take the live total past `MemoryAllocator.maxBytes` (64 MiB) before linear
  memory grows.
- **wasm memory maximum.** every island artifact is linked with wasm-ld
  `--max-memory=67108864` (1024 pages, carried on a target-platform `--toolset`
  so host macro links never see it), so `memory.grow` fails cleanly at the
  ceiling instead of growing unbounded. the memory section max is 1024 pages in
  all nine artifacts and is pinned by `IslandAnatomyPinsTests`.
- **dom_apply region scope.** the `webui_core.dom_apply` host door resolves an
  op target only inside a mounted `[data-webui-island]` region owned by the
  calling module (only regions whose `data-webui-island-state` is `mounted`
  enter the scope); ids outside (the page wrapper, another region, `body`,
  `documentElement`) are refused, a nested `[data-webui-island]` region that
  is not in the scope — its root and every descendant, whichever module it
  names — is refused, and remove/replace/morph of the region root
  itself is refused. attribute and style names are validated by the Swift and
  JS codecs (empty/whitespace/invalid names are refused as malformed) and each
  op applies under a per-op try/catch so one refused op never aborts the batch.

## running the proof

```bash
swift package --disable-sandbox plugin wasm-island --all
node designer/phase3-multiplayer-offline-gate.mjs
```

the gate spawns `WebUIProbe --canva-sync 9128` and drives real chromium tabs.
it prints the one-leader election across three tabs and the single lazy link
shim include, the room's one bound peer and one leader socket, the service
worker controller, a drag on the leader converging three tabs and the room's
digest, a drag in a *follower* reaching the room through the leader, the leader
takeover after the leader tab closes (a new connection id), the offline edits
landing in the IndexedDB log with no room socket, the zero-request reload
(`transferSize` 0 and zero server requests beyond the gate's own `/sync/stats`
poll), the log drain on reconnect, the fresh fourth tab's catch-up to the
room's digest, the heap (≤ 192 MiB) and wasm-memory (≤ 64 MiB) budgets, the
ACL self-check and refusal counts, an unbound socket's durable frame refused
with a control lane `msgKind` 6 reply, and the CSP unchanged. it never reuses
a port with another gate: :9128 is the sync probe's.

## limits worth naming

- the cached page carries a render token minted when it was fetched. after an
  offline reload the page's ordinary event socket is stale by construction: a
  token-bound text event would be refused, while the room lane is binary (WUI2
  frames carry no render token) and authorizes through the bind's `peer-<n>`
  session in `RoomDirectory`, so collaboration works while a token-bound event
  would not. a host that reloads online re-renders.
- the canva shortcut table (`p`/`v`, delete, escape, meta-z/y) lives in
  `CanvaInteraction.key` and is proven through `HostTestRig`. the browser door
  is `webui_input.keymap_register`, which `webui-abi-surface.js` implements
  (`keymapRegister` binds the chords and forwards a matching keydown on channel
  3), but the canva island registers no chord table and arms no IME, so
  unregistered keys do not reach it in the browser. the docs and sheets islands
  register their chord tables through `host.registerKeymap` and do receive
  them.
- `webui-abi-gfx.js` and `webui-abi-editor.js` are retired; `webui-abi-surface.js`
  is the one graphics executor and input bridge and sends the unified
  `HostEvent` channel frames (pointer 1, wheel 2, key 3, IME 4, clipboard 5,
  resize 6, action 8). `CanvaInputFrame` survives only as the state machine's
  internal pointer/wheel encoding (`CanvaInteraction.handle(_ frame:now:)`),
  not as a second browser vocabulary.
- CDP network emulation is reset by a cross-document navigation in some
  chromium builds; the gate therefore asserts the *server's* request counter
  and the navigation's `transferSize`, not `navigator.onLine`, for the
  zero-request claim.
