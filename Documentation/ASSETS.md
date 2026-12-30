# shipping assets from a consumer package

a host's own css, js, fonts and wasm should reach a browser the way the framework's own
do: content-addressed, pre-compressed at build time, immutable-cached, and served by the
same server that serves the page. this article documents the toolkit that makes that true
for a *consumer* package, and the constraints — measured, not assumed — that fix its shape.

the toolkit is three products and one protocol:

| piece | what it is | who calls it |
|---|---|---|
| `WebUIShippedAsset` (`WebUI`) | the protocol generated code conforms to: bytes, address, content type, compressed variant | generated types; `WebUIAsset` |
| `WebUIBuild` (library product) | the host-side build library: deterministic `gzip`/`brotli`, the emitter, the manifest, the island table | a consumer's own tool; `WebUITool` |
| `WebUIEmbedPlugin` (plugin product) | the build-tool plugin: embeds a target's `Assets/webui-assets.json` on every build, and `.build/wasm-islands/IslandsManifest.json` into `WebUIIslandAssets` when the target depends on `WebUIServer` | a consumer's `Package.swift` |
| `WebUIAsset` (`WebUIWire`; `init(_:path:)` in `WebUIServer`) | the runtime value: bytes + url + registration + cache policy from one source | a consumer's server |

## the constraints (why the api has this shape)

five swiftpm facts, measured in a two-package spike (`vendor` shipping a plugin product;
`consumer` attaching it) against 6.4.0, not read from documentation:

| probe | result |
|---|---|
| the plugin sees which package? | `context.package.directory` is the **consumer**; `target.directory` is its source dir; it can enumerate `Sources/` |
| can a plugin resolve an executable the consumer defines? | **no** — `Plugin does not have access to a tool named '…'` |
| can a plugin declare a consumer file as an input of its command? | **yes** |
| can a plugin target import a library, even its own package's? | **no** — that dependency is unsupported |
| can the vendored plugin's *tool* read a consumer's file? | **yes** |

two more facts of the same kind surfaced while implementing the toolkit:

- **the build library cannot link `WebUI`.** the framework's own asset build plugin
  (`WebUIBuildPlugin`) invokes `WebUITool`, which depends on `WebUIBuild`; a `WebUI`
  dependency there is a manifest cycle swiftpm refuses outright:
  `WebUI → WebUIBuildPlugin → WebUITool → WebUIBuild → WebUI`. the hash therefore comes
  from rawdog directly (see `Hash.swift` in `WebUIBuild`), and the css minifier and prose
  guard live in the shared wire leaf (`WebUIWire`), which both `WebUI` and `WebUIBuild`
  depend on.
- **a build plugin compiles against the manifest's tools version, not the toolchain's.**
  this package is `swift-tools-version: 6.0`, so `Target.directoryURL` (6.1+) is
  unavailable; the plugin uses `target.directory`. when a plugin fails to compile, the
  build exits non-zero with *no* message — `swift build --verbose` is the instrument.

what follows, and nothing else does:

- **(a)+(b)** ⇒ the **file half is portable**: the framework's plugin can discover a
  consumer's assets, declare them as inputs and run the framework's own tool over them.
- **(b)+(d)** ⇒ the **render half is not**: no framework plugin can run a consumer's
  renderer, and no plugin can import a consumer's theme types. every consumer keeps exactly
  one executable tool — the framework's job is to make its body ~10 lines and its output a
  type the server already understands.
- **(e)** ⇒ a consumer with nothing to render (vendored css/js/fonts/wasm) needs no tool
  at all.

## the runtime value

`WebUIAsset` is one value carrying the bare `path`, the payload `bytes`, an optional
`gzip` variant, `contentType`, `cacheSeconds`, `immutable`, and the `stamp` (the first 12
hex of the sha256 of `bytes`, computed at init). two derived properties keep the two
addresses from disagreeing:

- `url` — `path` plus `?v=<stamp>`: what a document links;
- `registration` — the bare `path` with a year-long immutable cache and the variant
  attached: what `WebUIServerConfig.assets` answers.

```swift,body
let asset = WebUIAsset(
    path: "/ui/app.css",
    text: "body{color:black}",
    contentType: "text/css; charset=utf-8",
    cacheSeconds: 31_536_000,
    immutable: true
)
let link = asset.url
let server = WebUIServerConfig(port: 9090, assets: [asset.registration])
```

a `WebUIShippedAsset` conformance becomes a `WebUIAsset` through
`WebUIAsset(SomeType.self, path: "/ui/…")` (a `WebUIServer` extension; the stamp is
recomputed from `body`, never copied from the conformance's literal). `cacheSeconds: nil`
serves `no-store`, and `immutable` has no effect without a `cacheSeconds`.

## what the server serves

the framework's asset table is ordered, first claim wins; host assets are the final
catch-all, so a host file can never shadow the sheet, the engine or the shell.

| route | bytes | cache policy |
|---|---|---|
| `/__assets/css` | the full minified design-system sheet (legacy stable path) | `public, max-age=<assetCacheSeconds>` |
| `/__assets/css.<tag>` | a content-addressed sheet: the full sheet, a build-time page shard (`designer/assets/page-scopes.txt`) or a render-time declared shard registered by a `.styleSharding(.automatic)` document; an unknown tag serves the full sheet | `public, max-age=31536000, immutable` |
| `/__assets/theme.<sha256>` | the host's `ThemeSheet` (`WebUIServerConfig.themeSheet`), built from `ThemeSheet(css:gzip:)`, `ThemeSheet(catalog:)` or `ThemeSheet(theme:mode:)` | `public, max-age=31536000, immutable` |
| `/ui/webui-engine.js` | the engine runtime (the single kernel source `designer/assets/webui-kernel.js`) | short cache (`assetCacheSeconds`, default 3600) |
| `/ui/webui-kernel.js` | the frozen kernel (the same cached bytes the `/ui/webui-engine.js` alias answers) | short cache |
| `/ui/webui-anchor-fallback.js` | the frozen anchor fallback driver (`designer/assets/webui-anchor-fallback.js`), lazy-loaded only when the browser lacks css anchor positioning (`data-webui-anchor-mode="js"`) | short cache |
| `/ui/webui-abi-surface.js` | the graphics/input surface shim | short cache |
| `/ui/webui-abi-link.js` | the leader-elected collaboration transport | short cache |
| `/ui/webui-worker.js` | the one lazy compute/OPFS worker | short cache |
| `/ui/webui-dev-hud.js` | the development hud (fetched only when `RuntimeConfig.devHUD` is on) | `no-cache` |
| `/ui/webui-shell.js` | the service worker body, with its precache manifest minted from the bytes this server serves | `no-cache` |
| `/__assets/client.<tag>.js` | a content-addressed client shard for a page's feature set; tag is the first 8 hex of the sha256 of the shard bytes; an unknown tag is a 404 | `public, max-age=31536000, immutable` |
| `/__assets/webui-<name>.<sha8>.wasm`, `/__assets/webui-<name>.wasm` | host-registered island assets from `WebUIIslandAssets.all` (hashed immutable, alias `no-store`) | per registration |
| any other path | a host asset registered on `WebUIServerConfig.assets` | from `cacheSeconds` / `immutable` (`no-store` when nil) |

the served files under `designer/assets/` are the kernel `webui-kernel.js` (the
single engine source, also served at `/ui/webui-engine.js`), the frozen anchor
fallback `webui-anchor-fallback.js`, `webui-abi-surface.js`,
`webui-abi-link.js`, `webui-worker.js`, `webui-dev-hud.js`, `webui-shell.js` and
`design-system.css` (served minified on the css routes); the flat
`webui-engine.js` and `webui-engine-ext.js` assets are deleted and their
former `/ui/webui-engine-ext.js` route answers 404.
`client-features.txt` (the `data-*` token → `ClientFeatures` map that generates
`ClientFeatureTable.byAttribute` and the `ClientAttribute` vocabulary; a token the file
omits answers `core`) and `page-scopes.txt` (the per-page class lists that drive the
pruned css shards) are build inputs, never served. `designer/assets/engine/features/*.js`
are the seven live client feature modules (`islands`, `extensions`, `upload` plus the
four deferred live shards `a11y-ext`, `dnd`, `selection`, `split`) that `ClientAssets`
assembles into per-page shards; the deleted rows — `anchor` (WA-12), `filter` and
`table` (WA-15), `forms` (WA-16) — keep their bits and ship zero bytes (the frozen
`webui-anchor-fallback.js` is the anchor asset, pinned by the budget
`anchorFallback` ceiling; the filter/table/forms work is the server behaviour); a
shard with no module selected is empty and is never registered or linked.

host assets are matched after the request query is stripped, so `/ui/app.css?v=123`
resolves a host asset registered at `/ui/app.css`; the same rule means registering a
stamped path (`/x.css?v=…`) answers 404 for the whole asset — the failure is pinned as a
test, not a comment.

the framework sheet behind `/__assets/css*` is built in three steps: the working file
is authored with one dark pass (the explicit `[data-theme="dark"]` rules plus a token
stub `@media (prefers-color-scheme: dark)` block the build fills with the derived
token rule — see below), `expandDarkThemeRules` derives that media block, and `minifyCSS`
collapses it. a page links the full sheet by default (`StyleSharding.full`); a document
with `.styleSharding(.automatic)` prunes the sheet to its rendered body's classes and
links that render-time shard alone (`DesignSystemAssets.stylesheetURL(declaringClassesIn:)`,
memoised per class set), with `DesignSystemAssets.Sheet` carrying `tag`, `name`, `css`,
`gzip`, `brotli`, `url`, `classes: Set<String>` and `fallbackURL`, and
`DesignSystemAssets.sheet(tag:)` answering `/__assets/css.<tag>`. a sharded session is
guarded server-side: when a fragment names a class the shard cannot style that the full
sheet can, the server puts one `<link rel="stylesheet" href="<fallbackURL>"
data-webui-shard-fallback>` inside the fragment's root, once per session. the kernel
admits that link: its fragment sanitizer allows a `<link>` only when it carries
`rel="stylesheet"` and a content-addressed `/__assets/css.<sha256>` href, and refuses
every other `<link>`.

## recipe 1 — files: attach the plugin, write a manifest

for vendored css/js/fonts/wasm — anything that exists as files:

```swift,illustrative="Package.swift manifest excerpt — the consumer manifest"
// Package.swift (the consumer)
.executableTarget(
    name: "MyApp",
    dependencies: [
        .product(name: "WebUI", package: "no-webui"),
        .product(name: "WebUIServer", package: "no-webui"),
    ],
    // the manifest and its assets are inputs to the plugin, not files for the compiler.
    exclude: ["Assets"],
    plugins: [
        .plugin(name: "WebUIEmbedPlugin", package: "no-webui"),
    ]
),
```

```
Sources/MyApp/Assets/webui-assets.json
Sources/MyApp/Assets/vendor/katex/katex.min.css
Sources/MyApp/Assets/vendor/katex/katex.min.js
Sources/MyApp/Assets/vendor/katex/fonts/*.woff2
```

```json
{
  "types": [
    { "name": "KaTeXCSS", "kind": "file", "path": "vendor/katex/katex.min.css",
      "contentType": "text/css; charset=utf-8", "minify": true, "prose": "check" },
    { "name": "KaTeXJS", "kind": "file", "path": "vendor/katex/katex.min.js",
      "contentType": "text/javascript" },
    { "name": "KaTeXFonts", "kind": "directory", "path": "vendor/katex/fonts",
      "extensions": [".woff2"], "contentType": "font/woff2",
      "ceilingBytes": 200000 }
  ]
}
```

every build runs `WebUITool` over the manifest and compiles the result into the target, so
`KaTeXCSS`, `KaTeXJS` and `KaTeXFonts` exist as Swift types with no code written by hand.
editing a referenced file re-runs the command; the generated file is a build product and
is never committed. a target with no manifest is untouched.

server side, one `WebUIAsset` per asset:

```swift,illustrative="generated consumer asset types are declared in the consumer target"
let katexCSS = WebUIAsset(KaTeXCSS.self, path: "/ui/vendor/katex/katex.min.css")
let katexJS  = WebUIAsset(KaTeXJS.self,  path: "/ui/vendor/katex/katex.min.js")
let fonts = KaTeXFonts.filesBase64.map { name, base64 in
    WebUIAsset(
        path: "/ui/vendor/katex/fonts/" + name,
        bytes: Base64.decode(base64) ?? [],
        contentType: KaTeXFonts.contentType,
        cacheSeconds: 31_536_000,
        immutable: true
    )
}

let config = WebUIServerConfig(
    port: 9090,
    assets: [katexCSS.registration, katexJS.registration] + fonts
)
// …and the page links `katexCSS.url` / `katexJS.url`, never a hand-written path.
```

`WebUIShippedAsset` conformances are `enum`s (the generated `KaTeXCSS` has `contentType`,
`stamp`, `body`, `gzip`, plus a `text` accessor for text-shaped content types); a
`directory` entry emits only `filesBase64: [String: String]` and `contentType`, which is
why each font is decoded and registered individually. `Base64` lives in `WebUIWire`,
re-exported by `WebUIServer`.

## recipe 2 — rendered Swift: a ten-line tool

for assets only the consumer can *render* (a theme sheet built from the consumer's own
types), SwiftPM forbids the framework from helping at build time — the consumer keeps one
executable, and it is a CLI over `WebUIBuild`:

```swift,illustrative="consumer tool target imports its own theme module"
import Foundation
import WebUIBuild
import MyTheme        // the consumer's own target — only this tool can import it

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let sheet = MyTheme.stylesheet()      // the render is the consumer's
let receipt = try WebUIAssetBuilder.emit(
    shipped: sheet,
    typeName: "MySheet",
    options: .init(minify: true, prose: .check, contentType: "text/css; charset=utf-8"),
    to: output
)
print("emitted \(receipt.typeName): \(receipt.bytes) bytes, \(receipt.gzipBytes ?? 0) gz, sha \(receipt.stamp)")
```

…wired from a small plugin of the consumer's own (its declared tool dependency is what
lets it run), or run by hand as a gate check. the emitted type is served exactly like a manifest
type: `WebUIAsset(MySheet.self, path: "/ui/style.css")`. `WebUIBuild` also exports
`gzip(_:)` and `brotli(_:)` so a consumer's tool can produce compressed twins the same way
the framework's own tool does.

## the manifest

`<target.directory>/Assets/webui-assets.json`. one file per target — SwiftPM cannot
parameterize a plugin, so the manifest *is* the lever; a target that needs a second one
splits those assets into another target or lists them in the one manifest. the islands
manifest (`.build/wasm-islands/IslandsManifest.json`) is a separate build record, not a
target asset manifest.

| key | applies to | meaning |
|---|---|---|
| `name` | all | the generated Swift type's name (validated as an identifier) |
| `kind` | all | `file`, `text` (inline payload) or `directory` |
| `path` | `file`, `directory` | relative to the manifest's own directory |
| `text` | `text` | the inline payload |
| `extensions` | `directory` | which file names to include, e.g. `[".woff2"]` |
| `contentType` | all | the served `Content-Type`; also decides the prose grammar |
| `minify` | all | run the framework's css minifier before embedding |
| `prose` | all | `off` (default) or `check` — refuse comments that would ship |
| `ceilingBytes` / `ceilingGzipBytes` | all | pinned ceilings, enforced at embed time |
| `optional` | `file` | `true` tolerates the file being absent: the entry ships nothing (no conformance, no receipt) and the build continues — for a payload a cold checkout has not produced yet (a cross-built island artifact). a *present* optional file embeds exactly like a required one |

unknown keys, unknown kinds, missing required fields, non-utf-8 text payloads and missing
paths are all build failures that name the entry — a typo must not ship a page that links an
asset nobody embedded. `optional` is rejected on `text` and `directory` entries.

a `directory` entry emits a name-keyed `filesBase64: [String: String]` bag, deliberately
*not* a `WebUIShippedAsset` conformance: a bag is not one servable asset, so it has no single
address, and pretending otherwise would make the stamp a lie.

a `text` entry is the inline arm of the same emitter (e.g. a small generated catalogue file
carried in the manifest rather than read from disk).

## prose, minify and ceilings

- **`minify`** runs `minifyCSS` (in `WebUIWire`) — the same minifier the framework's own
  sheet goes through. it strips `/* … */` comments, collapses whitespace runs to one
  space, drops the whitespace around `{ } ; , > + ~` and around a declaration's `:` (never
  a selector's — `.a :hover` stays), and strips the `;` a block ends with. strings,
  `url(…)`, `calc(…)`'s `+`/`-` operands, custom-property values and the `@layer` order
  statement keep their bytes.
- **the framework's own sheet goes through one more step before the minify:**
  `expandDarkThemeRules` (also in `WebUIWire`, and on the inline `<style>` path) fills a
  `@media (prefers-color-scheme: dark)` stub from the sheet's authored
  `[data-theme="dark"]` rules — the token rule is derived from the
  `:root[data-theme="dark"]` rule plus `color-scheme: dark`, and the media block carries
  that token rule only (the component overrides ship once, under the explicit
  `[data-theme="dark"]` attribute). a sheet whose media block is not a stub (a complete
  pass, a host theme sheet) is returned unchanged.
- **`prose: "check"`** runs `ProseGuard` over the payload *as it will ship* (after minify),
  and fails the build naming line and text. the guard is a comment grammar: css block
  comments and javascript `//`/`/* */`, with string/regex/template-literal awareness. its
  documented limit travels with it: a javascript regex literal whose body contains `//`
  (e.g. `/a\/\//`) is read as a comment and reported — build the pattern from a string when
  that comes up. a payload with no comment grammar (a font, an image, a wasm module) is
  not scanned.
- **ceilings** are enforced by the embed step itself, so a payload that outgrows its pin
  fails the build that would ship it. `swift package plugin budget` (unsandboxed
  since R1-D1; `--disable-sandbox` is still accepted) also reports one row per consumer entry (labelled `<manifest basename>/<Type>` from the
  `EmbedReceipt.json` the plugin writes, with the manifest's own pins) next to the
  framework's pinned surfaces.

## what the framework does not do

- **no runtime compression.** the framework links no compressor; every compressed variant is
  a build product. a build host without `gzip` produces `nil` variants and the server serves
  the raw bytes rather than nothing.
- **no cache invalidation.** the url carries the 12-hex stamp, so a rebuilt asset is a
  different url and a year-long `immutable` cache is safe by construction.
- **no second address.** `WebUIAsset.url` (what a document links) and
  `WebUIAsset.registration` (what the server answers) derive from the same bytes; the
  server matches host assets after stripping the query, so registering a *stamped* path
  answers 404 for the whole asset.

## recipe 3 — serving a capability island

an island artifact (a stripped, deterministic `.wasm` the engine lazy-fetches) is not a
hand-declared asset entry any more: `plugin wasm-island --all` writes
`.build/wasm-islands/IslandsManifest.json`, and attaching the `WebUIEmbedPlugin` build
tool to a host target that depends on `WebUIServer` turns that record into
`WebUIIslandAssets` on every build — no manifest entry, no path to keep in agreement with
the engine. a target that does not depend on `WebUIServer` gets no island table.

```swift,illustrative="Package.swift manifest excerpt — the host target"
// Package.swift — the host target
.executableTarget(
	name: "MyApp",
	dependencies: ["WebUIServer", "WebUI"],
	plugins: [.plugin(name: "WebUIEmbedPlugin")],
),
```

```swift,illustrative="WebUIIslandAssets is generated into the consumer host target"
let config = WebUIServerConfig(port: 9090, assets: WebUIIslandAssets.all)
let page = WebUIDocument(
	…,
	runtimeConfig: RuntimeConfig(islandURLs: WebUIIslandAssets.urls),
	…
)
```

`WebUIIslandAssets.all` carries **both** routes per island: the content-addressed
`/__assets/webui-<name>.<sha8>.wasm` (immutable, one year — what `WebUIIslandAssets.urls`
publishes to the page as `RuntimeConfig.islandURLs`) and the `/__assets/webui-<name>.wasm`
alias (`no-store`, for a page rendered by an older build). the manifest is verified
against every artifact's size and sha-256 — and its gzip twin's size and sha-256 — before
a byte is emitted, so an embed cannot ship a module at a url that lies about it. a cold
checkout has no manifest: the table is empty, nothing is registered, and the request is
the router's 404 — the engine's documented degrade path; `WEBUI_REQUIRE_ISLANDS=1` turns
that into a build failure instead.

a host that cannot attach the build tool (or serves one artifact from outside the
package graph) can still declare the file by hand — the same two routes, spelled
literally:

```json
{ "name": "WebUIValidateIslandAsset", "kind": "file", "path": "islands/webui-validate.wasm",
  "contentType": "application/wasm", "optional": true }
```

```swift,illustrative="WebUIValidateIslandAsset is a generated consumer asset type"
let alias = WebUIAsset(WebUIValidateIslandAsset.self, path: "/__assets/webui-validate.wasm")
let hashed = WebUIAsset(
    path: "/__assets/webui-validate.\(alias.stamp.prefix(8)).wasm",
    bytes: alias.bytes,
    gzip: alias.gzip,
    contentType: "application/wasm"
)
let config = WebUIServerConfig(port: 9090, assets: [hashed.registration, alias])
```

`optional: true` is what makes that shape build on a cold checkout — the artifact does
not exist until `swift package --disable-sandbox plugin wasm-island --all` produces it.
the entry's *name* in the fetch path (`webui-validate`) must equal the island's
`Island.name`, and a manifest island name must be a route segment (lowercase letters,
digits and hyphens). see `Documentation/ISLANDS.md` §6 (the artifact contract) for
the manifest, the routes and the capability-name derivation.
