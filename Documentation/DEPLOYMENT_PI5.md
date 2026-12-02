# Deploying on a Raspberry Pi 5

a practical guide to running a `WebUIServer`-hosted app on a raspberry pi 5
(aarch64 linux, 4 GB) behind a tls-terminating proxy. everything below is
mechanism and budget — the knobs the framework ships, the values a small host
should set, and one honest gap: this document carries **no measured
cortex-a76 timings** (see **what is not measured yet**).

the reference deployment shape is one process:

```
browser ──tls──▶ caddy / nginx ──plaintext http──▶ WebUIServer (127.0.0.1:9090)
                   │                                   │
                   └ gzip/brotli                       └ websocket upgrade on the same port
```

## build on a build host, not on the pi

the package's build closure includes `swift-syntax` — the macro host `WebUI`
compiles through. that target is the peak-memory item in the dependency graph,
and a 4 GB pi that is also running a desktop, a browser, or the service you are
replacing has no headroom for it. an out-of-memory kill arrives as a compiler
crash or a linker signal, not as a clean diagnostic, so the failure looks like a
toolchain bug the first time.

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

why a static-linux swift sdk rather than a container built on the host: the
static sdk removes the glibc-version question entirely. a binary
built against a newer glibc than the pi runs (bookworm ships an older one) fails
at start with a loader error, and the mismatch is invisible until you try it on
the target. a static binary has no such coupling.

if the pi is the only machine available, the native route is the one that OOMs;
it can still be made to work, less reliably:

```bash
# build one job at a time, with swap backing it (zram or a usb-ssd swapfile)
swift build -c release --product YourServer --jobs 1
```

swap lowers the chance of a kill; it does not remove the peak. if the native
build keeps dying, that is the cross-compile argument restating itself.

## server bounds on four cores

the defaults are sized for a server, not a 4 GB arm board. `WebUIServerConfig`'s
initializer carries all of these, so a pi deployment sets them in one place:

| knob | default | on a pi 5 | why |
|---|---|---|---|
| `host` | `"0.0.0.0"` | `"127.0.0.1"` | the proxy is the only client; a plaintext port must not be reachable from the lan |
| `maxConnections` | `256` | `64`–`128` | one accepted socket is one open tab or one websocket, and each holds read/write buffers; four cores multiplex them, but the cap is the memory bound |
| `maxSessions` | `1_024` | `256` | one render session per live page; the router evicts least-recently-used past the cap, so a lower cap turns memory into a re-render, not a failure |
| `maxHandlers` | `10_000` | leave | per session, not global — a page with 10,000 controls is the actual problem |
| `maxBodyBytes` | `1 MiB` | the largest upload you accept | this is the request-body dos bound; tighten it to the app's real ceiling and keep the proxy's `client_max_body_size` in step |
| `readIdleSeconds` | `120` | leave, and keep the proxy's read timeout above it | an idle websocket is closed at this bound; a shorter proxy timeout would close it first, silently |

```swift
var config = WebUIServerConfig(
    host: "127.0.0.1",
    port: 9090,
    maxConnections: 96,
    maxSessions: 256
)
config.requireRenderToken = true
```

`requireRenderToken` binds every websocket `event`/`ping` to the render that
minted it. it defaults to `false` for 1.x source compatibility; a new
deployment should turn it on.

## passwords: argon2id off the pool, two at a time

`Argon2Parameters.interactive` is already the owasp interactive-work profile:
`m=19,456 KiB` (19 MiB), `t=2`, `p=1`. the memory cost is **per concurrent
verify**, which is what makes the concurrency cap a memory decision as much as a
cpu one.

two framework pieces split the job:

- `PasswordThreadPoolService(numberOfThreads: 2)` owns a `NIOThreadPool` and
  starts/stops it inside `run()`. two threads matches the admission ceiling and
  keeps the kdfs off both the event loops and the swift-concurrency cooperative
  pool, so two of the pi's four cores stay available for http and websocket work
  while argon2 runs.
- `BoundedPasswordVerifier(permits: 2, executor: passwordService.executor)` is the
  unbypassable gate: every hash and verify holds one permit for the whole KDF,
  so a burst of logins cannot start an unbounded number of 19 MiB allocations.
  two permits is ~38 MiB of transient kdf memory at the ceiling.

```swift
let passwordService = PasswordThreadPoolService(numberOfThreads: 2)
let verifier = BoundedPasswordVerifier(permits: 2, executor: passwordService.executor)

let hash = try await verifier.hash(password: passwordBytes, salt: salt)
let record = PasswordRecord(salt: salt, hash: hash, parameters: .interactive)
let ok = try await verifier.verify(password: passwordBytes, record: record)
```

`Argon2Parameters.recommended` (`m=65,536`, `t=3`, `p=4`) is for privileged
credentials or batch enrollment. on a 4 GB board two concurrent `recommended`
hashes would spend ~128 MiB on the KDF alone — a deliberate choice, not a
default to reach for.

## one service group, sigterm included

`ServiceLifecycle` owns both lifetimes. the pool service sits beside the host
service, and the group's shutdown cascade stops them in order:

```swift
import ServiceLifecycle
import WebUIAuth
import WebUIHost

let passwordService = PasswordThreadPoolService(numberOfThreads: 2)
let verifier = BoundedPasswordVerifier(permits: 2, executor: passwordService.executor)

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

the initializer wires the pieces a deployment would otherwise forget: the
server's authorizer and its socket-liveness observer are built from `resolver`
and `revocation`, so the page request and the websocket upgrade resolve the same
session. `secureCookies` defaults to `true`, marking the session cookie
`Secure` — correct behind the tls proxy, and the reason a plaintext deployment
loses its login on the first hop.

shutdown is the whole story: `SIGTERM` makes the group run each service's
graceful handler, the server closes its listener and unwinds its accept loop,
then the pool drains and stops. nothing calls `shutdown()` from outside, and nothing
registers `atexit`.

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

[Install]
WantedBy=multi-user.target
```

a service that binds inside `run()` fails startup rather than reporting ready,
so `Restart=on-failure` plus a bind on `127.0.0.1` is enough — there is no
separate readiness gate to script.

## front it with caddy or nginx

the in-tree server binds plaintext http; there is no tls listener. terminate tls
at a proxy and keep the app on loopback.

three things the proxy must get right:

1. **websocket upgrade** — the page's runtime opens one websocket on the page
   path. http/1.1 with `Upgrade`/`Connection` forwarded, or the socket never
   opens; caddy does this by default, nginx needs the two headers explicitly.
2. **compression of the dynamic html** — the page is rendered per request, so no
   asset pipeline compresses it. compress at the proxy: `encode zstd gzip` on
   caddy, `gzip on` on nginx. brotli is not stock in either — caddy needs the
   `caddy-brotli` plugin and nginx needs `ngx_brotli`; skip it unless you are
   already building the proxy from source.
3. **forwarded headers** — send `X-Forwarded-For`, `X-Forwarded-Proto` and
   `Host` so logs and the app agree on the original request. the framework does
   not read them: `HTTPRequest.isSecure` describes the transport the server
   itself accepted, so behind a proxy it stays `false`. a host that marks its
   session cookie `secure` must decide that from its own config, not from
   `isSecure`.

the server sets `X-Content-Type-Options: nosniff` on its responses and each page
carries its own `Content-Security-Policy`. forward both untouched — a proxy rule
that rewrites or strips them breaks the page's own guarantees.

### caddy

```caddyfile
example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:9090
}
```

caddy obtains and renews the certificate, proxies the upgrade, and appends the
forwarded headers without further configuration.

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

    # keep in step with WebUIServerConfig.maxBodyBytes
    client_max_body_size 1m;

    location / {
        proxy_pass http://127.0.0.1:9090;
        proxy_http_version 1.1;                 # 1.0 cannot upgrade
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        # must stay above WebUIServerConfig.readIdleSeconds (default 120)
        proxy_read_timeout 3600s;
    }
}
```

nginx's `proxy_read_timeout` defaults to 60 s, which is shorter than the
server's 120 s idle read bound: without the override an idle page's socket is
cut by the proxy first and the runtime reconnects on a schedule the app never
sees.

## what is not measured yet

the repository's benchmark numbers (`WebUIBench`: µs per render, allocations per
render, peak rss) are apple-silicon measurements. they exist to gate **relative
deltas** — the same machine before and after a change — and must not be read as
predictions for a cortex-a76.

not measured on a pi 5, at the time of writing:

- absolute render latency and allocations per render;
- argon2id verify latency at `interactive` (and therefore the login throughput
  two permits allow);
- the connection or session ceiling at which the board actually degrades;
- tls throughput of the proxy on the same board.

so the bounds in this document are budgets derived from the defaults and the
kdf's declared memory cost — not measured limits. treat them as a starting
point, watch rss and the server's `connectedPages` count under real traffic, and
record what you measure before tightening them.
