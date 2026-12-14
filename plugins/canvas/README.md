# Canvas

The agent shows stats, tables, charts and small interactive apps in the chat,
the sidebar or a popup. The terminal and the desktop app draw the same spec.

One plugin with three parts:

- `core.lua`: the `canvas` tool. It checks the spec, waits for a form when
  `wait` is set, and handles `canvas.submit`.
- `tui.lua` / `gui.lua`: each one line, `require("canvas.app").start(...)`.
- `lua/canvas/`
  - `model.lua`: state, bindings, actions, field checks, live refresh. Shared
    by both apps.
  - `patch.lua`: in-place updates (`state` paths and `append`), shared by the
    core and both apps.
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
| `/canvas <id> [inline\|popup\|panel]` | move that canvas there |
| `/canvas inline` / `popup` / `panel` | move the latest canvas inline in the chat, to a popup or to the sidebar |
| `/canvas list` | the canvases in this chat and where they are open |
| `/canvas close` | close the canvas popup and sidebar |
| `/canvas stop` | stop every live refresh |
| `/canvas demo [panel\|popup]` | a sample with every block type |

Keys in the terminal:
- ↑↓ / Tab / j k move between controls; Home and End jump to the ends.
- Enter or Space presses.
- ←→ adjust a slider, stepper, date or choice, switch tabs or table pages.
- A focused sidebar shows a key hint at the bottom.
- Enter on an input edits it; Enter, Esc or Tab finishes.
- Esc closes the popup.
- The sidebar ends with a `✕ close` button; q closes a focused sidebar.
- Every canvas ends with `show inline / popup / sidebar` buttons that move
  it to the other two places. A canvas the user moved stays there until
  the agent sends it again.
- The mouse works everywhere: chat card, sidebar and popup.

In the desktop app, controls are native widgets. Hover a chart, heatmap
cell, pie slice or trend line for its values. Esc in an input leaves the
input; a second Esc closes the popup. The sidebar and the popup each have
a × button in their header, next to buttons that move the canvas inline
into the chat, to a popup or to the sidebar; a chat card has Sidebar and
Pop out links. In the terminal, click a chart column
or heatmap cell to show its values under it.

## The spec (what the agent sends)

`{ id, title, place = "chat"|"panel"|"popup", blocks, state, refresh, wait }`

- **Content:**
  - `text {text, tone}`, `heading`, `markdown`, `code`, `list {items}`, `divider`
  - `stats {items: [{label, value, prefix, unit, delta, good: "up"|"down", tone, trend}]}`
  - `table {columns, rows, sort, page, select}` (a cell may be `{text, tone}`).
    Headers sort on click (`sort = false` turns it off), `page` rows per page
    (default 10, 0 = all), `select = "key"` puts the clicked row in state.
  - `progress {label, value, max}`, `gauge {label, value, min, max, unit, prefix, tone}`
  - `chart {chart: bar|column|line|area|spark|pie, labels, series: [{name, values}], items, stacked, unit, height, min, max}`.
    Negative values draw below (or left of) zero.
  - `kv {items: [{label, value, tone}]}`, `tags {items}`, `timeline {items: [{time, title, text, tone}]}`
  - `heatmap {values: {"YYYY-MM-DD": n}, weeks}` (a calendar) or
    `{values: [[n]], rows, columns}` (a grid); `max` fixes the top of the
    colour scale (default: the largest value)
  - `flow {nodes: [{id, label, tone, action}], edges: [{from, to, label, tone}], key}`:
    a flowchart laid out top to bottom; edges that loop back are drawn
    back up. `key` names the state value holding the current node's id,
    drawn with a heavy border and ▶. A node with an `action` is clickable
    (and focusable in the terminal). `tone` may be `"{key}"` to follow
    state; an edge from a `success` node into a `success` or the current
    node is drawn in `success`. The desktop app draws vector boxes and
    arrows; the terminal draws the same layout with box characters.
  - `image {path, alt, width, height}`: drawn in the desktop app; the terminal
    shows its name and an open button.
- **Layout:** `row {blocks}`, `column {blocks}`, `tabs {key, tabs: [{label, blocks}]}`.
- **Controls:**
  - `button {label, action, primary, tone}`
  - `input {key, label, placeholder, required, format: email|url|number|integer, min_length, max_length, message}`
  - `toggle {key, label}`
  - `choice {key, options, multiple}`
  - `slider {key, min, max, step}`
  - `number {key, min, max, step, unit}`: a −/+ stepper
  - `date {key, min, max}`: a `YYYY-MM-DD` value with a month calendar
  - Any control takes `required`. A sending button checks every visible
    control first, marks the ones to fix in red, and switches to their tab.
- **Any block:**
  - `when: "key" | "!key" | {key: value}` shows it only then.
  - `bind: "key"` reads its data from state.
  - `{key}` inside a string shows a state value.
- **Actions:** `{set: {k: v}, toggle: "k", add: {k: n}, send: "message", open: "path or URL", copy: "text", close: true}`.
  - `open` opens a file or link with the system's opener; `copy` puts the
    text on the clipboard. Both may hold `{key}`.
  - `send` posts `[canvas <id>] message` plus the state as JSON to the agent.
  - With `wait = true`, the tool call itself returns the state on the first send.
- **refresh:** `{command, every = 5, for = 600}` reruns a shell command while
  the canvas is shown. The JSON object it prints is merged into state.
  - It stops on `/canvas stop`, the Stop button, or when its popup or sidebar
    closes.
  - Opening the canvas again restarts it.

Calling `canvas` again with the same `id` replaces that canvas, and the older
chat card says "updated below".

**Updates in place:** `{id, state: {"a.b": v}, append: {key: v or [v]}, keep, title}`
with no `blocks` changes values without drawing a new card. What the user
set stays. The chat shows a one-line "↻ updated" note. `append` keeps the
last `keep` items (default 200).

**Reading:** `{id, read: true}` returns the canvas's current state without
waiting for a send.

**Saved state:** the values the user sets are saved per chat (through
`bone.state`) and come back after a restart or when you switch chats.

## Limits

- Terminal charts are drawn in characters: blocks, eighths and braille.
  Nothing animates in the terminal.
- In a terminal chat card, an input opens a small popup to edit.
- Pie charts are a stacked bar with a legend in the terminal and a donut in the
  desktop app.
- The terminal shows an image as a link, not the picture.
- Tooltips are desktop only; the terminal shows values on click.
- Size limits: 256 KB per spec, 400 blocks, nesting 8 deep. Up to 300
  canvases are saved.

## Testing

- `tests/canvas_test.lua` in bone-catalog checks the tool's input checks,
  state paths, text, actions and the terminal renderer.
  Run it with `luajit tests/canvas_test.lua` from the catalog root.
- By hand: run `/canvas demo` and `/canvas demo panel` in both apps, then
  `/health`.
