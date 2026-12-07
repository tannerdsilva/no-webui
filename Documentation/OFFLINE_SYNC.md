# offline sync — the phase-3 contract

the durable-offline surface: one collaboration document, three tabs, one
leader socket, a service worker that answers a reload with zero server
requests, and an op log in IndexedDB that survives it. this file is the
architecture and the authoring contract; the numbers live in
`designer/phase3-multiplayer-offline-gate.mjs`.

## the pieces

| piece | where | what it is |
|---|---|---|
| `CanvaSyncDocument` | `Sources/WebUICanvaSync` | the replicated document: `LWWMap<UInt32, CanvaPose>` (`WebUISync`), the 38-byte op codec, `UndoableDocument` |
| `CanvaSyncWorkspace` | same target | the layer's markup: the region (`data-webui-sync`), twelve cards, the cursor layer, the status line |
| `webui-abi-sync.js` | `designer/assets` | the browser shim: IndexedDB op log + outbox, OPFS client, `navigator.locks` election, `BroadcastChannel` mirror |
| `webui-abi-sync-opfs.js` | `designer/assets` | the OPFS blob writer: a dedicated worker, because a sync access handle exists only off the window |
| `webui-shell.js` | `designer/assets` | service worker v2: content-hashed precache, offline route shell, marker header |
| `RoomHub` | `Sources/WebUIProbe/RoomHub.swift` | the probe's room transport: `RoomDirectory` + `PresenceBeacon` on a WUI2 ingress |
| `WebUIServerConfig.binaryIngress` | `Sources/WebUIServer` | the host seam that hands decoded WUI2 frames to a room |

the capability island (`WebUICanvaWorkspaceIsland`) stays a leaf: it links the
renderer and no CRDT. the collaboration document sits beside it in
`WebUICanvaSync`, which is also where a consumer composes it.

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

the stamp is a `WebUIWire.HLC`. the document keeps, per card, the entry with
the greatest stamp — `max` under a total order is commutative, associative and
idempotent, so any order of the same op set reaches the same document, and a
reconnect that replays an outbox changes nothing.

the canonical digest both sides compute is sha-256 over the live entries by
ascending shape id, each entry `id | x | y | rotation | scale | stamp` (36
bytes). `WebUIWire.SHA256Digest` is the Swift half (Foundation-free, so the
embedded build can reach it); the shim uses `crypto.subtle`. equality of that
one string is what "the tabs converged" means.

## presence

lane 1 carries one coalesced frame per tick (33 ms, `PresenceBeacon`):

```text
peer u32 | x f32 | y f32 | selectionCount u32 | ids u32… | sentAt u32
```

`sentAt` is the sender's `Date.now() & 0xFFFFFFFF`. the beacon echoes it, and a
receiver subtracts modulo 2^32 — one-way latency with no second channel. the
receiver measures *before* it paints, so a slow layout pass cannot be mistaken
for the lane's transit.

## the browser shim

- **lazy.** the engine fetches `/ui/webui-abi-sync.js` only when the runtime
  names `.sync`/`.storage` or the page carries a `[data-webui-sync]` region.
- **no per-op allocation.** durable op bytes are written into a preallocated
  512-slot ring (`38 × 512` bytes); the send path reuses one 54-byte frame
  buffer; IndexedDB and `postMessage` receive `subarray` views (both clone
  synchronously), so no `ArrayBuffer` is minted per op.
- **coalesced writes.** one `setTimeout` per window (750 ms) writes every
  unpersisted ring record in a single IndexedDB transaction. the outbox is the
  same table: `origin: 1` records are local, and `sent` flips when the server's
  echo carries the stamp back.
- **replay by sequence.** records persist with a local `seq`; a reload reads
  them all, sorts by `seq`, and re-applies. the ring is repopulated so an
  offline reload still has an outbox to drain.
- **leader election.** `navigator.locks.request('webui-sync-leader:<room>')`
  is held for the tab's lifetime. the holder opens the room's WebSocket; the
  others mirror over `BroadcastChannel` (`op`, `presence`, `frame`). the lock
  releases when the tab closes, when the network goes away, and when the socket
  fails — the next waiter takes over.
- **OPFS.** the shim posts to the worker; the worker holds one sync access
  handle at a time behind `navigator.locks`, writes, and evicts least-recently
  used blobs until the budget (128 MiB) holds.
- **offline mode.** `navigator.onLine` is the signal, with one correction: a
  headless page can report offline at mount before the network service settles,
  so the shim re-checks once at 300 ms. `WebUIABISync.setForcedOffline(flag)`
  is the explicit switch an app (and the gate) can use; it persists in
  `sessionStorage` so a reload keeps it.

## service worker v2

`/ui/webui-shell.js` is a template with a `"__WEBUI_PRECACHE__"` marker. the
server replaces it with `[{"u":…,"h":…}]` computed from the bytes it actually
serves — engine, engine-ext, gfx, sync, sync-opfs, the sheet, and every
`.wasm` asset in `WebUIServerConfig.assets`. install fetches each entry,
hashes it, and refuses to cache a mismatch. the page response is cached under
`/`; a navigation matches with `ignoreSearch: true`, which is what makes
`/?peer=3` resolve while offline. every served response carries
`X-WebUI-Served-By: webui-sw-v2`. the shell body is `no-cache` (a cached worker
never updates), and `Service-Worker-Allowed: /` is already on every response.

the shim owns the outbox drain; the worker only nudges it (`webui-drain` on
activate and on message). a drain on `online` is the shim's, because the
service worker has no network-state signal of its own.

## running the proof

```bash
swift package --disable-sandbox plugin wasm-island --all
node designer/phase3-multiplayer-offline-gate.mjs
```

the gate prints three tabs, the cursor distribution, the 50 offline edits and
5 undos, the zero-request reload, the converged sha-256, the heap and wasm
budgets, the ACL refusals and the leader takeover. it never reuses a port with
another gate: :9128 is the sync probe's.

## limits worth naming

- the cached page carries a render token minted when it was fetched. after an
  offline reload the page's ordinary event socket is stale by construction; the
  room lane is binary and token-free, so collaboration works while a
  token-bound event would be refused. a host that reloads online re-renders.
- the collaboration layer is the editing surface; the ten-thousand-shape
  artboard is the wasm renderer behind it. the island ABI has no sync door, so
  the artboard is not op-replicated.
- CDP network emulation is reset by a cross-document navigation in some
  chromium builds; the gate therefore asserts the *server's* request counter
  and the navigation's `transferSize`, not `navigator.onLine`, for the
  zero-request claim.
