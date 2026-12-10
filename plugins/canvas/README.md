# Canvas

The agent shows stats, tables, charts and small interactive apps in the chat,
the sidebar or a popup. The terminal and the desktop app draw the same spec.

One plugin with three parts:

- `core.lua`: the `canvas` tool. It checks the spec, waits for a form when
  `wait` is set, and handles `canvas.submit`.
- `tui.lua` / `gui.lua`: each one line, `require("canvas.app").start(...)`.
- `lua/canvas/`
  - `model.lua`: state, bindings, actions, live refresh. Shared by both apps.
  - `lines.lua`: the terminal renderer (spans, braille and block charts,
    keys and mouse).
  - `nodes.lua`: the desktop renderer (native widgets, canvas-drawn charts
    that ease to new values).
  - `app.lua`: chat cards, the sidebar panel, the popup and `/canvas`.
  - `demo.lua`: the demo used by `/canvas demo`.

## Using it

Ask the agent for a visual ("chart my disk use", "show a dashboard of the
test run in the sidebar", "give me a form to pick the release options").
The agent calls `canvas`.

| Command | Does |
|---|---|
| `/canvas` | open the latest canvas in this chat (popup, or the sidebar if it was placed there) |
| `/canvas <id> [panel\|popup]` | open that canvas there |
| `/canvas panel` / `/canvas popup` | the latest canvas, in the sidebar or a popup |
| `/canvas list` | the canvases in this chat and where they are open |
| `/canvas close` | close the canvas popup and sidebar |
| `/canvas stop` | stop every live refresh |
| `/canvas demo [panel\|popup]` | a sample with every block type |

Keys in the terminal:
- ↑↓ / Tab move between controls.
- Enter or Space presses.
- ←→ adjust a slider or choice, or switch tabs.
- Enter on an input edits it; Enter, Esc or Tab finishes.
- Esc closes the popup.
- The mouse works everywhere: chat card, sidebar and popup.

In the desktop app, controls are native widgets. Esc in an input leaves the
input; a second Esc closes the popup.

## The spec (what the agent sends)

`{ id, title, place = "chat"|"panel"|"popup", blocks, state, refresh, wait }`

- **Content:**
  - `text {text, tone}`, `heading`, `markdown`, `code`, `list {items}`, `divider`
  - `stats {items: [{label, value, unit, delta, good: "up"|"down", tone}]}`
  - `table {columns, rows}`, `progress {label, value, max}`
  - `chart {chart: bar|column|line|spark|pie, labels, series: [{name, values}], items, unit, height}`
- **Layout:** `row {blocks}`, `column {blocks}`, `tabs {key, tabs: [{label, blocks}]}`.
- **Controls:**
  - `button {label, action, primary}`
  - `input {key, label, placeholder}`
  - `toggle {key, label}`
  - `choice {key, options, multiple}`
  - `slider {key, min, max, step}`
- **Any block:**
  - `when: "key" | "!key" | {key: value}` shows it only then.
  - `bind: "key"` reads its data from state.
  - `{key}` inside a string shows a state value.
- **Actions:** `{set: {k: v}, toggle: "k", add: {k: n}, send: "message", close: true}`.
  - `send` posts `[canvas <id>] message` plus the state as JSON to the agent.
  - With `wait = true`, the tool call itself returns the state on the first send.
- **refresh:** `{command, every = 5, for = 600}` reruns a shell command while
  the canvas is shown. The JSON object it prints is merged into state.
  - It stops on `/canvas stop`, the Stop button, or when its popup or sidebar
    closes.
  - Opening the canvas again restarts it.

Calling `canvas` again with the same `id` replaces that canvas, and the older
chat card says "updated below". State lives in memory for the session.

## Limits

- Terminal charts are drawn in characters: blocks, eighths and braille.
  Nothing animates in the terminal.
- In a terminal chat card, an input opens a small popup to edit.
- Pie charts are a stacked bar with a legend in the terminal and a donut in the
  desktop app.
- State is not saved with the session. After a restart, canvases show the
  spec's starting state.
- Size limits: 256 KB per spec, 400 blocks, nesting 8 deep.

## Testing

- `tests/canvas_test.lua` in bone-catalog checks the tool's input checks,
  state paths, text, actions and the terminal renderer.
  Run it with `luajit tests/canvas_test.lua` from the catalog root.
- By hand: run `/canvas demo` and `/canvas demo panel` in both apps, then
  `/health`.
