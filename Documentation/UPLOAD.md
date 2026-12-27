# the upload contract

the framework owns the wire and the tray. it does not own storage, quotas, or a
filesystem layout — a route decides what a destination means and where a byte
lands (plan §22.3, risk 4). a page that drops a `WebUIDropZone` on itself
uploads with **zero consumer JavaScript**: the engine ships the transport, the
progress tray and the paste/directory inputs, and a host handler answers
`upload-complete` with a `HandlerOutcome` such as `.refresh`.

there are two zone components and a native form door:

- `WebUIDropZone` (`WebUIDesignSystem`) — the styled drop target; it renders an
  `UploadZone` with the `dropzone` classes, an icon, the title and an optional
  hint.
- `UploadZone` (`WebUI`) — the headless `div` the caller fills; zero css
  opinion, same wire attributes.
- `<form method="post" enctype="multipart/form-data">` — the browser encodes a
  multipart body natively and no engine transport runs.

the engine's upload transport is the `.upload` client feature module
(`designer/assets/engine/features/upload.js`); it is bundled into the page's
client shard (`/__assets/client.<tag>.js`) when the markup carries upload
attributes. a consumer writes no script tag and no `upload.js`.

## the zones

```swift,body
let zone = WebUIDropZone(
    "Drop a file here",
    destination: .folder(path: "docs"),
    id: "upload-a"
)
```

`WebUIDropZone.init(_:hint:hover:destination:route:id:nameTemplate:inputAttributes:onComplete:)`
takes the title positionally, then:

| parameter | default | meaning |
|---|---|---|
| `hint` | `""` | an optional second line inside the target |
| `hover` | `false` | add the `dropzone--hover` class |
| `destination` | `.attachments` | the typed destination, emitted as `data-upload-into` |
| `route` | `"/upload"` | the path the engine posts to, emitted as `data-upload-to` |
| `id` | `nil` | the component id for the declared `upload-complete` routing pair |
| `nameTemplate` | `nil` | the filename template; nothing is emitted when nil |
| `inputAttributes` | `[.custom(name: "style", value: "display:none")]` | the hidden file input's attribute bag, replaced outright: `[]` yields a bare `<input type="file">` |
| `onComplete` | `nil` | an `OutcomeHandler` for the `upload-complete` event |

`UploadZone` is the headless twin — the same attributes, no classes:

```swift,body
let headless = UploadZone(
    destination: .attachments,
    route: "/upload"
) {
    Text("drop here")
}
```

`UploadZone.init(id:class:destination:route:nameTemplate:declaredRouting:inputAttributes:onComplete:onCompleteOutcome:content:)`
renders a `role="button"` `div` with `tabindex="0"`, the caller's content, and
the hidden `<input type="file">` after it (the engine's picker looks up
`el.querySelector('input[type=file]')`). `id:` sets both the rendered element
id and the component id the zone routes under; the typed `root: some DOMTarget`
and `root: ElementID` doors settle both ids from one symbol. `inputAttributes`
defaults to `[.flag(.hidden)]` — the headless default differs from
`WebUIDropZone`'s `style="display:none"` bytes.

the handler doors:

- `UploadZone(onComplete:)` receives an `UploadedFile` (`name`, `path`,
  `bytes`, `sha256`) parsed from the `upload-complete` frame and answers
  `.refresh`; a frame missing `name` or `path` answers `.fragments([])` and never
  runs the handler. the frame's `bytes` is a string, parsed to `Int` (missing or
  unparseable answers `0`); `sha256` is the receipt's hex digest, `nil` when the
  frame carries none (or an empty string).
- `onCompleteOutcome:` (on `UploadZone`; on `WebUIDropZone` the same door is its
  `onComplete:`, which is already an `OutcomeHandler`) is an `OutcomeHandler`
  that reads the frame itself and returns its own `HandlerOutcome`. it is
  preferred when the handler needs something other than `.refresh`.

`.uploadZone(into:to:nameTemplate:)` is the fluent door on any `View`: it emits
`data-upload-into`, `data-upload-name-template` when present, and `data-upload-to`
in the dropzone's order. it emits attributes only — it does not attach an
`upload-complete` routing pair; use `UploadZone` or `WebUIDropZone` for that.

## the typed destination

`UploadDestination` (`WebUIWire`) is a value, not a string convention:

| case | `data-upload-into` | `X-Upload-Path` (for `note.txt`) |
|---|---|---|
| `.attachments` | `attachments` | `attachments/note.txt` |
| `.folder(path: "docs/x")` | `docs/x` | `docs/x/note.txt` |

`.folder(path:)` serializes as a **relative directory**, never a scheme: there
is no `folder:` prefix. the value is normalized at emission — split on `/`,
drop empty, `.` and `..` segments, rejoin with `/` — so `docs/`, `/docs` and
`./docs` are all `docs`, and `a//b` is `a/b`. `..` is **dropped, not resolved**:
`../etc` is `etc` and `a/../b` is `a/b`. the value is a behavior, so it never
traps; an empty result (`.folder(path: "..")`) means "no directory" and the
engine sends the bare filename.

the case distinction is Swift-side intent only. the wire carries a relative
directory, and the route decides where it lands.

the engine never parses a destination out of a url, a class name or a header it
invented: `WebUIDropZone`/`UploadZone` serialize the value to
`data-upload-into`, the transport composes `<directory>/<name>` and sends that
as `X-Upload-Path`. the attributes are declared in `Documentation/BEHAVIOUR.md`
like every other behavior name.

the zone also carries:

- `data-upload-to` — the route it posts to (`route:`, default `/upload`);
- `data-upload-name-template` — optional; see "the name template" below;
- `data-upload-chunk` — optional; presence switches to the resumable transport
  described under "chunked uploads";
- `data-component-id` + `data-event="upload-complete"` — the declared routing
  pair. `WebUIDropZone(id:)` emits it when `id:` is set and no `onComplete` is
  attached; `UploadZone(declaredRouting:)` emits the pair the caller names when
  no handler is attached. the declared event is the one the component accepts,
  so a DOM click on the zone is never routed as an event of its own. an outcome
  handler's control binding owns the routing pair instead (and registers the
  handler) under the same `id:` — `WebUIDropZone(id:onComplete:)` passes its id
  through to the zone unconditionally, so the handler binding's component id is
  the caller's id; with no `id:` the render pass mints one.

### drop passthrough

when a drop lands on a nested component that does not declare the event, the
event delegator walks its ancestor components for the first one carrying
`data-drop-passthrough` that declares it, and routes there instead. mark that
container with `.dropPassthrough()` (the `DropPassthrough` behavior, or the
bare `data-drop-passthrough` attribute) so a drop container inside a table row
still receives drops its inner controls leave unclaimed.

## the wire

one `POST` per file, over `XMLHttpRequest` (progress requires it — `fetch` has
no upload progress event):

| header | value |
|---|---|
| `X-Upload-Name` | the file's name, verbatim (or the name the template resolved) |
| `X-Upload-Path` | the composed relative file path: `<directory>/<name>`, or the bare name when the destination is empty |
| `X-Render-Token` | `RuntimeConfig.renderToken`, sent when the page has one — the render the page was minted for |

the body is the file itself. `Content-Type` is the file's own type, set by the
browser from the `File` — the engine does not override it. the engine does
**not** set `Origin`: that header is browser-owned, and a browser sends it on a
same-origin POST by itself. a route that wants the check can compare it to
`Host` when it is present (the smoke host's `/upload/contract` does).

`X-Render-Token` is available to the route on `UploadHead.headers` (and on
`HTTPRequest.headers` for a buffered responder); the server itself does not
refuse an upload route on that header — authorization is the host's. the
`upload-complete` event frame the engine sends back carries the same token, so
the server binds that frame to its session under `requireRenderToken`.

the route answers json, verbatim:

```json
{"ok":true,"path":"docs/note.txt","name":"note.txt","bytes":12}
```

`bytes` is a json number. `path` is authoritative. the tray shows `answer.path`,
and the `upload-complete` frame carries it — the engine never re-derives the
path from its own request, so a route that renames, dedupes or relocates a file
is described accurately by the same contract.

or, for a refusal the route itself decided:

```json
{"ok":false,"error":"missing X-Upload-Name header"}
```

two limits sit under this contract:

- **a streaming upload route** — `Route.upload(method:_:limit:handler:)` (default
  method `.post`) hands the handler an `UploadHead` and a `consuming UploadBody`
  and enforces `limit:` itself. a head whose declared `Content-Length` exceeds
  `limit` is refused before the body is touched and the handler never runs; a
  body that crosses the limit while the handler pulls is cut at exactly `limit`
  bytes and the next pull throws; a handler that swallows the cut is still
  refused after it returns. the refused request answers status `413` with the
  framework's own text body:
  `413 — request body too large: Route.upload(limit:) is N bytes; received M`.
- **a buffered route** — an ordinary responder sees a finished `HTTPRequest`,
  whose body the server buffered under `WebUIServerConfig.maxBodyBytes` (default
  1 MiB). a body over it answers `413 — request body too large:
  WebUIServerConfig.maxBodyBytes is N bytes; received M` before the route runs.
  multipart parts are capped by `WebUIServerConfig.maxMultipartParts` (default
  64), refused with `422 — multipart body has too many parts:
  WebUIServerConfig.maxMultipartParts is N; received M parts`.

the smoke host's `/upload/contract` is a responder with its own 64 KiB budget
(`uploadContractLimit = 65_536`): over it, it answers status `413` with json
`{"ok":false,"error":"413 — request body too large: /upload/contract is 65536
bytes; received N"}`. a route's own cap is always the server's error, not a
second policy: the engine renders whatever text came back.

on success the engine dispatches a typed frame:

```json
{"type":"event","component":"<the zone's data-component-id>","event":"upload-complete","data":{"name":"note.txt","path":"docs/note.txt","bytes":"12"},"token":"<render token>"}
```

`data.bytes` is a **string** here (the engine stringifies `answer.bytes`).
`token` is present when the page has a `renderToken`. a host handler
registered for that component answers an `OutcomeHandler` — `.refresh`
re-renders the session's page and the server patches what moved — and nothing
client-side synthesises a click or decides what the page now shows.

## the name template

```swift,body
let templated = WebUIDropZone(
    "Drop a file here",
    destination: .folder(path: "docs"),
    nameTemplate: UploadNameTemplate(template: "{name}-{seq}.{ext}")
)
```

`UploadNameTemplate` (`WebUIWire`) serializes to `data-upload-name-template`,
and is emitted only when a zone sets one — a zone without a template renders
byte-identically. the engine resolves the template **before** it composes the
path, so two uploads through one templated zone cannot collide:

| token | resolves to |
|---|---|
| `{name}` | the file's name with the final extension stripped |
| `{ext}` | the final extension without the dot (empty when there is none) |
| `{ts}` | `Date.now()` in milliseconds |
| `{seq}` | a per-page counter starting at 1, incremented once per upload whose template names it |

two rules keep a bad template harmless:

- an unknown token stays literal — `{slug}` is sent as the text `{slug}`;
- if the whole template resolves to the empty string, the engine falls back to
  the file's original name.

with `.folder(path: "docs")` and the template above, `note.txt` is composed as
`docs/note-1.txt`; the next file through the same zone is `docs/<stem>-2.<ext>`.

## the inputs

all three feed the one route, with the same headers:

1. **file picker** — a click (or Enter/Space) on the zone opens its hidden
   `input[type=file]`; `change` uploads every selected file and resets the
   input. a click that lands on a control inside the zone (`button`, `a`,
   `input`, `textarea`, `select`, `[role=button]`, `[contenteditable]`, or
   `[data-no-upload-pick]`) does not open the picker, so a container can carry
   `data-upload-into` for drop and paste without hijacking the controls it
   holds.
2. **paste** — a `paste` on the zone uploads every `image/*` file the clipboard
   carries. the zone is focusable (`tabindex="0"`), so click-then-paste targets
   the destination the reader chose. when the clipboard carries `text/plain`
   **and** an image, the image uploads and the browser still inserts the text
   (the engine calls `preventDefault` only when no text is present); a
   files-only clipboard is consumed. the native clipboard path is a manual pass
   per browser.
3. **directory drop** — `drop` reads `DataTransferItem.webkitGetAsEntry()`;
   a directory is walked recursively (`createReader().readEntries()` until an
   empty batch), and every file it yields uploads into the same destination.
   a browser without the entry api falls back to `dataTransfer.files`.

while a drag is over the zone the engine sets `data-upload-active` (cleared on a
true `dragleave`, on `drop`, and on a document-level `dragend`); crossing the
zone's own children does not flicker the mark.

## the tray

the transport mounts one tray on `document.body` and appends one row per file.
the DOM is the contract:

```html
<div class="upload-tray" data-webui-upload-tray role="status" aria-live="polite">
  <div class="upload-tray__row" data-webui-upload-state="uploading|done|error|cancelled">
    <span class="upload-tray__name">note.txt</span>
    <span class="upload-tray__status">uploading…</span>
    <button class="upload-tray__cancel" type="button">Cancel</button>
    <div class="upload-tray__track"><div class="upload-tray__bar" style="width:42%"></div></div>
  </div>
</div>
```

- `data-webui-upload-tray` and `data-webui-upload-state` are engine-written; both
  are named in `Documentation/BEHAVIOUR.md`.
- the bar's `width` is the only inline style — a progress value, never a colour.
  every colour, radius, space and font size comes from the sheet's tokens, so the
  tray follows the active theme.
- the cancel button aborts the request (`XMLHttpRequest.abort()`); the row then
  reads `cancelled` and its bar resets to `0%`.
- an error row carries the route's own `error` text, or the server's non-2xx body
  verbatim. the transport never invents a message it did not receive, except
  `HTTP <status>` when the body is empty and `network error` when no answer
  arrived at all.
- the row's cancel control is removed once the row settles (`done`, `error` or
  `cancelled`).

## chunked uploads

adding `data-upload-chunk` (a slice size in bytes: below `1024` — or
unparseable — falls back to `65536`, above `1048576` clamps to `1048576`;
default `65536`) to an element carrying `data-upload-into`
switches its transport from one `POST` to the resumable session protocol
against `data-upload-to`. the engine uses `data-upload-to` (default `/__upload`
only when the attribute is absent), so point `route:` at the prefix the host
mounts — the zones' default `/upload` is a single-shot route.

```
POST   /__upload/init               X-Upload-Name, X-Upload-Total-Bytes -> 201 {upload, chunk, offset, received, total}
PATCH  /__upload/{id}               X-Upload-Offset, body <= chunk       -> 200 {upload, offset, received, total, complete}
POST   /__upload/{id}/complete      X-Upload-SHA256                      -> 200 {ok, name, bytes, sha256, path}
GET    /__upload/{id}               status                               -> 200 {upload, name, offset, received, total}
DELETE /__upload/{id}               explicit cancel                      -> 200 {ok:true}
```

- `init` with the same name, total and digest answers the existing session and
  its `received` offset (`201` on create, `200` on resume). a slice whose offset
  is already below `received` is verified against what is on disk and skipped —
  re-sending is idempotent, never a second append.
- the tray row gains `data-webui-upload-id` (the session id), a Pause/Resume
  control that flips `data-webui-upload-paused` and stops the next slice, and
  `data-webui-upload-sha256` on completion. Cancel sends `DELETE`.
- before `complete` the engine hashes the file locally and sends the digest as
  `X-Upload-SHA256`; a mismatch answers `409` with the actual `sha256` and the
  session is discarded. a completed id is spent: a second `complete` answers
  `404`.
- the `upload-complete` frame for a chunked upload carries
  `{"name","path","bytes","sha256"}`. the store sanitizes the filename to its
  last path component and places the file in its own `directory`; the chunked
  protocol does **not** carry `data-upload-into`, so a host that needs a
  destination chooses it in its own route.

the server side is `ChunkedUploadStore` (`WebUIServer`): an actor with
`open(name:total:digest:)`, `status(id:)`, `append(id:offset:chunk:)`,
`complete(id:digest:)`, `discard(id:)`, `sweep()` and `stats()`. it keeps part
files under `<directory>/parts/<id>.part` and bounds every upload itself: one
chunk is at most `chunkBytes` (the `PATCH` route's `limit`), a session's bytes
never exceed its declared total, the total never exceeds `maxUploadBytes`, at
most `maxSessions` sessions live at once (`503` when full), and a session idle
for `idleSeconds` is swept by the next state access. `ChunkedUploadConfig`
defaults to 64 KiB chunks, 512 MiB per file, 8 sessions and 900 s;
`ChunkedUploadConfig.pi5_2GB(directory:)` pins 256 MiB per file, 4 sessions and
900 s. `ChunkedUploadRoutes.routes(store, prefix: "/__upload")` mounts the five
routes; `ChunkedUploadReaper(store:interval:)` is the `Service` that sweeps
vanished clients (declare it before `WebUIServerService` in a `ServiceGroup` so
the listener stops first). errors map to status `404` (unknown session), `413`
(too large / bad total / bad digest / chunk too large / over total), `409` (bad
offset / incomplete / digest mismatch), `503` (too many sessions) and `500`
(io). **authorization is the host's**: the session id is 16 random bytes as
hex (unguessable, not an ACL), so mount these routes behind whatever check the
host applies to pages.

## the native form path

a file input inside a real `POST` form is the browser's own multipart encoder,
with no engine transport involved. the engine's submit guard lets a form with a
real action, `method="post"` and a file input submit natively:

```swift,body
let form = Form(action: "/upload", method: .post, enctype: "multipart/form-data") {
    Input(name: "file", type: .file, accept: "application/octet-stream")
    Input(type: .submit, value: "Upload")
}
```

`Form(action:method:enctype:)` and `Input` (with `type: .file`) live in
`WebUIWire`. the server parses the body into `RequestBody.multipart`
(`MultipartForm`): `form.file("file")` and `form.files("file")` answer
`MultipartPart` values (`field`, `filename`, `contentType`, `bytes`, `size`),
and the typed twin accepts a `FormField<UploadedFile>` — `UploadedFile`
conforms to `FormFieldValue` with `.file` as its default input kind and decodes
the posted text as the chosen file's name (the empty string is no file, so it
decodes to `nil`; `path` stays empty and `bytes` stays `0` until the zone's own
handler supplies the receipt). text fields land in `form.values` (`FormValues`).
the body is bounded by `maxBodyBytes` (default 1 MiB) and `maxMultipartParts`
(default 64).

the smoke host's `/upload` (`UploadResponder`) is this path's fixture: it reads
`form.file("file")` and echoes the exact bytes back with `X-Upload-Field`,
`X-Upload-Name`, `X-Upload-Type`, `X-Upload-Bytes` and `X-Upload-Sha256`.

## what a host must do

1. serve a route that answers the json shape above. use
   `Route.upload(method:_:limit:handler:)` for a streamed single-shot body, or
   an ordinary responder for a buffered body or multipart form. take
   `X-Upload-Path` as the composed relative file path and validate it
   fail-closed (non-empty, no `folder:` prefix, and equal to `X-Upload-Name` or
   ending in `/<name>`); do not re-compose it from the destination, or a broken
   client looks healthy.
2. register one handler for the zone's component id that stores what it needs
   and returns `.refresh` (or pass `onCompleteOutcome:` / `onComplete:` on the
   zone so the zone owns the binding).
3. link the design-system sheet (the default `WebUIDocument` does) so the tray
   inherits the theme.
4. for resumable uploads, mount `ChunkedUploadRoutes.routes(store)` and run
   `ChunkedUploadReaper` beside the server; for the native form path, parse
   `RequestBody.multipart` and respect the server's `maxBodyBytes` /
   `maxMultipartParts` caps.
5. authorize the route yourself: `X-Render-Token` is available to check, the
   contract route compares `Origin` to `Host` when `Origin` is present, and the
   chunked session id is not an ACL. `CSRFProtection` (`token(for:secret:)` /
   `validate(_:for:secret:)`) is the form-token door for state-changing form
   posts; it is not wired into upload routes automatically.

no consumer script tag and no hand-written upload script: the transport is a
client feature module the engine bundles and loads, and
`RuntimeConfig.renderToken` is the one token source.
