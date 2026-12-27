# Deploying on a 2 GB Raspberry Pi 5

a practical guide to running a `WebUIServer`-hosted app on a **2 GB raspberry pi 5**
(`BCM2712`: 4× Cortex-A76, VideoCore VII, 2,048 MiB unified LPDDR4X, usually a
microSD root) behind a tls-terminating proxy.

the 2 GB board is the deployment floor for both halves of the stack: the server
process and the Chromium tab that reads it. everything below is mechanism and
budget — the knobs the framework ships, the values the floor sets, and one
honest boundary: **the repository records no physical Pi 5 run.** every timing
in this repo is arm64 macOS; see **measured vs projected** before you quote one.

the reference shape is still one process on the board:

```
browser ──tls──▶ caddy / nginx ──plaintext http──▶ WebUIServer (127.0.0.1:9090)
                   │                                   │
                   └ gzip/brotli                       └ websocket upgrade on the same port
```

## build on a build host, not on the pi

the package's build closure includes `swift-syntax`, the macro host `WebUI`
compiles through. that is the peak-memory item in the graph, and a 2 GB pi that
is also running a desktop, a browser, or the service you are replacing has no
headroom for it. the failure is an OOM kill that arrives as a compiler crash or
a linker signal, which reads like a toolchain bug the first time.

cross-compile where the ram is, then copy one binary:

```bash
# once, on the build host: install the swift sdk matching your toolchain
swift sdk list
swift sdk install <swift-sdk-artifact-bundle-url> --checksum <checksum>

# every build: one product, release, the sdk id printed by `swift sdk list`
swift build -c release --swift-sdk <swift-sdk-id> --product YourServer
```

the binary lands under `.build/<target-triple>/release/`, which swiftpm prints
as the build finishes. `scp` it to the pi; nothing else from `.build` is needed
at run time.

a static-linux sdk removes the glibc-version question: a binary built against a
newer glibc than the board runs fails at start with a loader error, and the
mismatch is invisible until you try it on the target. if the pi is the only
machine available, the native route is the one that OOMs; `--jobs 1` plus
zram/usb-ssd swap lowers the chance of a kill but does not remove the peak.

## the server preset: `pi5_2GB`

`WebUIServerConfig.pi5_2GB` pins the documented 2 GB server budgets in one row
and leaves identity (host, port, page path, theme, assets, auth seams) to the
caller:

```swift
var config = WebUIServerConfig.pi5_2GB(
    host: "127.0.0.1",              // the proxy is the only client
    port: 9090,
    pagePath: "/",
    authorizer: authorizer,         // optional; see AUTH_SESSIONS.md
    socketObserver: observer
)
config.requireRenderToken = true    // bind each socket to the render that minted it
config.crossOriginIsolation = true  // only when the page needs COOP/COEP
```

| knob | `pi5_2GB` value | why |
|---|---:|---|
| `maxConnections` | `64` | one accepted socket is one open tab or websocket; each holds read/write buffers |
| `maxSessions` | `128` | one render session per live page; `EventRouter` evicts LRU past the cap, so the ceiling turns memory into a re-render |
| `maxHandlers` | `10_000` | per session, not global |
| `readIdleSeconds` | `120` | keep the proxy's read timeout above it |
| `maxFrameSize` / `maxBinaryFrameSize` | `128 KiB` each | text and WUI2 binary share the same frame budget on this tier |
| `maxOutboundBytesPerSocket` / `maxOutboundFramesPerSocket` | `256 KiB` / `64` | presence coalescing (one slot per peer) plus slow-consumer eviction keep the steady buffer under 16 KiB |
| `maxRoomCacheBytes` | `64 MiB` | the ceiling `RoomDirectory` enforces when it evicts idle rooms to disk |
| `maxBodyBytes` | `256 KiB` | 262,144 B — below the 1 MiB default; a larger file rides the chunked-upload route, which has its own per-chunk limit |

the preset does **not** turn on cross-origin isolation. it pins
`requireRenderToken: true` — the same value `WebUIServerConfig()` defaults to — so
a socket whose render token is absent or unknown answers a `token` error frame
and closes; a host that must accept pre-token pages opts out explicitly with
`requireRenderToken: false`. a new deployment should set cross-origin isolation
deliberately: it is a page-wide subresource constraint.

the server-only rss ceiling is **≤ 350 MiB** (`≤ 128 MiB` steady). that is a
budget, not a measurement; the enforcement is the preset plus the room cache,
the streaming upload path, and a bounded password verifier.

## passwords: one argon2id verify on a 2 GB floor

`Argon2Parameters.interactive` is the owasp interactive profile: `m=19,456 KiB`
(19 MiB), `t=2`, `p=1`. the memory cost is **per concurrent verify**, so the
concurrency cap is a memory decision as much as a cpu one.

the 2 GB row is one permit, not two:

```swift
let passwordService = PasswordThreadPoolService(numberOfThreads: 1)
let verifier = BoundedPasswordVerifier(permits: 1, executor: passwordService.executor)

let hash = try await verifier.hash(password: passwordBytes, salt: salt)
let record = PasswordRecord(salt: salt, hash: hash, parameters: .interactive)
let ok = try await verifier.verify(password: passwordBytes, record: record)
```

two threads are fine on a 4 GB board and leave two of four cores for http and
websocket work; on 2 GB the extra 19 MiB transient allocation is the thing you
cannot spend. `Argon2Parameters.recommended` (`m=65,536`, `t=3`, `p=4`) is for
privileged credentials or batch enrollment, never a 2 GB login path.

## uploads, Range, and disk

buffered POSTs are bounded by `maxBodyBytes` (256 KiB in the preset). a file that
needs more rides the chunked route, which never buffers the whole body:

```swift
let uploads = ChunkedUploadStore(
    config: .pi5_2GB(directory: URL(fileURLWithPath: "/srv/webui/uploads"))
)
let routes = ChunkedUploadRoutes.routes(uploads)          // /__upload/init, /:id, /:id/complete
let group = ServiceGroup(services: [
    ChunkedUploadReaper(store: uploads),
    WebUIServerService(server: server)
])
```

`ChunkedUploadConfig.pi5_2GB` pins 64 KiB chunks, 256 MiB per file, 4 live
sessions and a 900 s idle sweep. the `PATCH` route's body limit is the chunk
size, so an over-sized chunk is refused before it is read; completed files are
published once, and a spent session id answers `404` on a second `complete`.
mount the routes behind the host's own authorization — the unguessable session
id is not an ACL.

static assets can answer `Range` requests (`206 Partial Content`, `416` for an
unsatisfiable range) with `Accept-Ranges: bytes`; the same response negotiates
`br` before `gzip` before identity. range answers are computed against the
compressed variant actually selected, so an `If-Range` naming a different
variant falls back to the full representation rather than mixing bytes.

**WAL and the SD card.** rooms persist through `DiskWALStore`: appends are
coalesced for **500 ms** and one `fsync` covers the batch, not one per frame.
that window is the microSD longevity decision — a drag or keystroke burst writes
one batch, not hundreds. snapshots replace atomically through a temp-file rename,
and the snapshot header carries `throughSeq`, so a crash between the snapshot and
the WAL truncation is safe. a 2 GB board that hosts real documents should still
put `/srv/webui` on a usb ssd: the coalescing lowers write amplification, it
does not make microSD a database disk.

client-side storage has the same rule: IndexedDB/OPFS writes coalesce over
500 ms–1 s, never per pointermove, and OPFS keeps a 128 MiB LRU. see
`Documentation/OFFLINE_SYNC.md`.

## the constrained client tier

`WebUIServer` does not choose the client tier; the engine does, at boot. when
`navigator.deviceMemory <= 2` **or** `navigator.hardwareConcurrency <= 4`, the
page root gets `data-perf-tier="constrained"`. the constrained stylesheet zeroes
the elevation tokens, disables `backdrop-filter`, and removes multi-pass shadows;
the engine prefers Canvas 2D over software WebGL, caps decoded bitmaps at
32 MiB, offscreen tiles at 16 × 512², and runs at most one lazy worker, terminated
after 30 s idle. a page that never sets the attribute is byte-identical to the
unconstrained tier.

the tier is a **client** budget. the 2 GB client ceilings are: tab ≤ 192 MiB
(≤ 96 MiB steady), wasm linear memory ≤ 64 MiB hard (≤ 24–32 MiB steady),
decoded bitmap cache ≤ 32 MiB, ≤ 1 lazy worker, live DOM ≤ 1,500 nodes, frame
p99 ≤ 16.6 ms at 1080p. a co-hosted client + server on one board is budgeted at
≤ 1,450 MiB total, leaving ≥ 600 MiB for the kernel, page cache and transient
spikes.

## how to read the budgets

`Documentation/PI5_2GB_BUDGETS.md` is the row-by-row table: ceiling, steady
target, enforcement mechanism, and whether a gate measures it. run:

```bash
swift package plugin budget
```

the first column (`raw`) is shipped bytes, then `gzip` and `brotli` variants,
then the pinned ceiling. `kernel`, `anchorFallback`, `sheet`, `shell`,
`surface`, `link`, `worker` and `devHUD` are the served assets; the `js total`
row is the whole-js aggregate (7 surfaces + 7 client modules + passkeys +
installer = 15 members), the client-module rows are the per-shard ceilings, and
the
island rows are stripped `.wasm` artifacts. the second table is the **per-page
shard**: the design-system sheet pruned to the classes that page's markup
declares, plus the shared kernel and feature shards, i.e. what a first load
transfers before compression. a shard is pinned to its own measured ceiling. a document can also prune at render time with `.styleSharding(.automatic)` or
`.styleSharding(.automatic, declaring:)`
(representative blocks dashboard: 39,376 raw against the 253,515 full sheet,
84.5% pruned), and a sharded session is guarded server-side: a fragment naming a
class the shard cannot style that the full sheet can carries one
`<link rel="stylesheet" href="<Sheet.fallbackURL>" data-webui-shard-fallback>`
inside its root, once per session.
`--build-root <dir>` (or `WEBUI_BUDGET_BUILD_ROOT`) names the scratch the build
used and `--strict` (or `WEBUI_BUDGET_STRICT=1`) breaches on a missing or stale
manifest; `gate release` passes both for its scratch root.

a PASS means every shipped surface is under its pin. it does **not** mean the
numbers were measured on a Pi 5 — the pins were taken on the build host and are
ceilings, not board readings. the orphan ratchet is separate:
`Tests/WebUITests/orphan-class-baseline.txt` currently records **226** classes
that no shipped page reaches (down from 813 before rule-level pruning).

## cross-origin isolation (COOP/COEP)

`crossOriginIsolation: true` adds:

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

plus `Cross-Origin-Resource-Policy: same-origin` on the framework's own asset
responses. it is opt-in because `require-corp` is page-wide: every subresource
must be same-origin or carry its own CORP/CORS grant, so a page that embeds a
third-party image, font or frame must opt in deliberately. the same switch exists
per document (`HTMLDocument.crossOriginIsolation`) for a page that renders its
own response.

do not let the proxy strip or rewrite these headers, and do not add a second
`Cross-Origin-Embedder-Policy` at the proxy: two values make the browser treat
the policy as invalid. the sandboxed extension host has its own CSP door
(`frame-src` naming exactly the manifest origin); see `Documentation/ISLANDS.md`
and `BEHAVIOUR.md`.

## one service group, sigterm included

`ServiceLifecycle` owns both lifetimes. the pool service sits beside the host
service, the room directory and the upload reaper, and the group's shutdown
cascade stops them in order:

```swift
import ServiceLifecycle
import WebUIAuth
import WebUIHost

let passwordService = PasswordThreadPoolService(numberOfThreads: 1)
let verifier = BoundedPasswordVerifier(permits: 1, executor: passwordService.executor)

let resolver = CookieSessionResolver(store: sessions)
let service = AuthenticatedHostService(
    resolver: resolver,
    routers: RouterTable(),
    revocation: SocketRevocationBus(),
    sessions: resolver,
    config: config
) { pages in
    [pages.page(Dashboard(), at: "/", title: "Dashboard")]
}

try await ServiceGroup(
    services: [passwordService, service],
    gracefulShutdownSignals: [.sigterm, .sigint]
).run()
```

shutdown is the whole story: `SIGTERM` makes the group run each service's
graceful handler, the server closes its listener and unwinds its accept loop,
the room directory flushes WAL snapshots, and the pool drains. nothing calls
`shutdown()` from outside, and nothing registers `atexit`.

a systemd unit that speaks that contract:

```ini
[Unit]
Description=webui app
After=network-online.target
Wants=network-online.target

[Service]
User=webui
WorkingDirectory=/srv/webui
ExecStart=/srv/webui/YourServer
Restart=on-failure
RestartSec=2
# the signal ServiceGroup's gracefulShutdownSignals listens for
KillSignal=SIGTERM
TimeoutStopSec=30
# optional cgroup guard; the framework's own ceiling is 350 MiB
MemoryMax=384M

[Install]
WantedBy=multi-user.target
```

a service that binds inside `run()` fails startup rather than reporting ready,
so `Restart=on-failure` plus a bind on `127.0.0.1` is enough. `MemoryMax` is a
backstop, not the budget: an OOM kill is a failed deployment, not graceful
pressure handling.

## front it with caddy or nginx

the in-tree server binds plaintext http; there is no tls listener. terminate tls
at a proxy and keep the app on loopback.

three things the proxy must get right:

1. **websocket upgrade** — the page's runtime opens one websocket on the page
   path. http/1.1 with `Upgrade`/`Connection` forwarded, or the socket never
   opens; caddy does this by default, nginx needs the two headers explicitly.
2. **compression of the dynamic html** — the page is rendered per request, so no
   asset pipeline compresses it. compress at the proxy: `encode zstd gzip` on
   caddy, `gzip on` on nginx. the framework's own assets are pre-compressed with
   gzip **and** brotli; forward `Accept-Encoding` untouched so the server can
   pick `br` before `gzip`.
3. **forwarded headers** — send `X-Forwarded-For`, `X-Forwarded-Proto` and
   `Host` so logs and the app agree on the original request. the framework does
   not read them: `HTTPRequest.isSecure` describes the transport the server
   accepted, so behind a proxy it stays `false`. a host that marks its session
   cookie `secure` must decide that from its own config.

the server sets `X-Content-Type-Options: nosniff` and each page carries its own
`Content-Security-Policy`. forward both untouched. if you enable cross-origin
isolation, forward the COOP/COEP/CORP headers too.

### caddy

```caddyfile
example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:9090
}
```

### nginx

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 443 ssl;
    http2 on;              # nginx >= 1.25.1; older builds: `listen 443 ssl http2;`
    server_name example.com;

    ssl_certificate     /etc/letsencrypt/live/example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/example.com/privkey.pem;

    gzip on;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types text/html text/css application/javascript application/json image/svg+xml;

    # keep in step with WebUIServerConfig.maxBodyBytes (256 KiB in the preset)
    client_max_body_size 256k;

    location / {
        proxy_pass http://127.0.0.1:9090;
        proxy_http_version 1.1;                 # 1.0 cannot upgrade
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        # must stay above WebUIServerConfig.readIdleSeconds (120)
        proxy_read_timeout 3600s;
    }
}
```

chunked uploads use `PATCH` against `/__upload/…`; nginx forwards it like any
other method, but a proxy that caps request bodies below 64 KiB will refuse
every chunk. keep `client_max_body_size` at least the chunk size.

## measured vs projected

**no physical Raspberry Pi 5 reading is recorded in this repository.** the
numbers that exist were measured on an arm64 macOS workstation (Apple silicon),
mostly under Chromium `Emulation.setCPUThrottlingRate {rate: 4}`:

- `perf-gate.mjs` — DOM 564, idle rAF 0, js heap 1.78 MiB; a proxy for the 2 GB
  client, not the board.
- `phase1`–`phase5` gates, `webgl2-probe`, `media-pipeline-probe`,
  `extension-rpc-probe`, `a11y-desktop-audit` — all arm64 macOS. `webgl2-probe`
  reports the local renderer (`ANGLE Metal Renderer: Apple M4`) and separately
  exercises the SwiftShader fallback path.
- `plugin budget` — host-built (and cross-built) artifact sizes, byte counts,
  not run-time memory.

the Pi 5 rows that remain **projected** are: server rss at the 64-socket /
128-session ceiling; argon2id verify latency and login throughput at one permit;
the connection count at which the board degrades; TLS throughput of the proxy on
the same board; whole-tab memory (js heap + wasm + GPU + workers); frame p99 on
Cortex-A76 + VideoCore VII; and the co-hosted total. `PI5_2GB_BUDGETS.md` marks
each one `enforced by <slice>` or names the gate that measures it; none of those
gates ran on a Pi.

so treat every number above as a **ceiling derived from defaults and declared
costs**, not a measured limit. watch rss and `connectedPages` under real traffic,
record what you measure on the board, and tighten the preset only against a
recorded reading.
