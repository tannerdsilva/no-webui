# Top-bar runtime controls: live provider + thinking-effort selection

An app can expose session-scoped runtime choices — here an LLM **provider
dropdown** and a **Low/Medium/High thinking-effort** segmented control in a top
bar over the shell. A selection takes effect on the next request. Durable
pieces:

## `Select` — native `<select>` with change routing

`Select` (from `WebUI`) is a native `<select>` over a fixed option list:
`Select(id:name:options:selected:class:noRestore:onChange:)` with
`SelectOption(value:label:)` rows. Pass
`class: ClassName(SheetClass.select.css)` (or the string `"select"`) to pick up
the sheet's `.select` styling — the same class `WebUIPagination`'s rows-per-page
select carries.

`noRestore: Bool = false` (or the fluent `.noRestore()` / `.noRestore(_ active: Bool)`)
emits `data-no-restore` on the select — the clean-morph form-restore opt-out.
it is an **opt-out, not a requirement:** under the clean-morph decision table an
unfocused control already adopts a changed server value and a focused control
keeps its live value, so a server-owned field needs no marker; use it only for
a field the server must not touch (a value the page wants left out of the
restore pass entirely). `<input type="file">` is already skipped. When the
select belongs to a typed `FormField`,
`Select(field:options:selected:)` takes the field's minted id and wire name in
one call (the mirror of `Input(field:)` and the partner of
`LabeledField(_:field:)`).

Two handler doors, one binding:

- `onChange: (@Sendable (String) -> Void)?` — the control's own closure; it
  settles one `change` binding, receives the current value
  (`event.value ?? ""`) and answers `.refresh`.
- `.onChange(id:outcome:)` (or `.on(.change, id:outcome:)`) — the outcome-first
  modifier door for a `HandlerOutcome` answer. Leave the init's `onChange` nil
  when you use it.

One element carries one `data-component-id`/`data-event` pair, so attach one
handler, not both.

```swift,illustrative="usage excerpt — host state and provider list supplied above"
Select(
    id: "provider-select",
    options: [SelectOption(value: "default", label: "Default")]
        + providers.map { SelectOption(value: $0, label: $0) },
    selected: currentProvider,
    class: ClassName(SheetClass.select.css)
)
.onChange(id: "provider-select") { event in
    let value = event.value ?? "default"
    await settings.overrideProvider(name: value, baseURL: baseURLs[value])
    return .fragments([])          // no re-render needed
}
```

Use `Select` for many-option selects; use `WebUISegmentedControl` for a few
mutually-exclusive choices (like low/medium/high). The segmented control takes
`WebUISegmentedItem(id:label:count:)` rows, `selectedID`, `id`, `size`
(`WebUISegmentedControlSize?`: `.sm`/`.md`/`.lg`) and an
`onSelect: OutcomeHandler?`, and can also be wired with
`.on(.click, id:outcome:)`.

## `RuntimeSettings` actor + `applyRuntimeSettings()`

Live selections are not write-through config (they reset on restart). Hold them
in a shared actor; the app re-reads and re-applies at the top of every turn.

```swift
public actor RuntimeSettings {
    public static let shared = RuntimeSettings()
    private(set) var reasoningEffort = "medium"     // low|medium|high
    private(set) var providerName: String?
    private(set) var providerBaseURL: String?
    func setEffort(_ e: String) { reasoningEffort = e }
    func overrideProvider(name: String, baseURL: String?) { providerName = name; providerBaseURL = baseURL }
    func clearProvider() { providerName = nil; providerBaseURL = nil }
}
```

In the host app, `applyRuntimeSettings()` reads the snapshot and rebuilds the
client only when it changed (track `lastAppliedProvider/BaseURL/Effort` to avoid
rebuilding every turn). The client is built with the chosen `baseURL` and the
chosen reasoning effort, which an OpenAI-compatible client serializes as the
`reasoning_effort` request field (reasoning models honor it).

**Call it at the start of the turn, before you capture the client** — the turn
loop uses the *passed* client, so a rebuild inside the loop wouldn't be picked
up. In the turn handler: `await applyRuntimeSettings()`
then `guard let client = self.llmClient …`. Gate it on the change so it's a no-op
when nothing changed.

## Wiring the controls

- Options: `"default"` (the configured provider) + each available provider
  name; `selected` = the current config provider.
- Handlers update the actor: `.onChange(id:outcome:)` for the provider select
  and `.on(.click, id:outcome:)` (or the segmented control's `onSelect:`) for
  the effort control. Return `.fragments([])` when no re-render is needed.
  `"default"` → `clearProvider()`.
- Both controls register through the render pass under their ids and emit the
  routing pair (`data-component-id`, `data-event`) like any other wired control.
- Provider switch keeps the current **model** and changes only the **endpoint**
  (so pick the provider that serves the model). Making the model switch too (or
  a second model dropdown) is the natural follow-up.

## Verification

- Top bar renders: provider `<select>` (`data-component-id="provider-select"`,
  `data-event="change"`) + effort segmented (`data-component-id`,
  `data-event="click"`); the provider select's options list the providers and
  the initial `selected` value is the config provider.
- Select `default` in the provider select → `clearProvider` fires, no errors.
  Click an effort option → `setEffort` fires.
- A turn after changing provider/effort uses the new endpoint / sends
  `reasoning_effort` (verify via the model's behavior or a request capture).
