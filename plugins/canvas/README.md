# Canvas

The agent builds small live or interactive apps from a JSON spec: stats, tables,
charts, forms, dashboards, flows, custom components. They show in the chat, the
sidebar or a popup, in the terminal and the desktop app.

One plugin with these parts:

- `core.lua`: the `canvas` tool. It checks the spec (ids, size, node count and
  depth, expression and template syntax, action and source shapes), waits for a
  form when `wait` is set, keeps state per chat, and serves the `canvas.*` RPCs
  (submit, sync, load, global stores, saved apps).
- `tui.lua` / `gui.lua`: one line each, starting the app for that frontend.
- `lua/canvas/`: `init.lua` (public API: `handler`, `component`, `lines`, `node`), `expr.lua`
  (expressions), `runtime.lua` (state, computed, watch, sources), `actions.lua`,
  `expand.lua` (spec to resolved tree), `stdlib.lua` (built-in components),
  `demo.lua`, `tui.lua` and `gui.lua` (renderers), `app.lua` (chat cards, sidebar,
  popup, `/canvas`), `patch.lua` (in-place updates).

## Upgrading

Version 2 replaces the original Canvas. If you installed the separate `canvas2`
preview, remove that plugin and restart Bone after installing `canvas`. Use
`/canvas` for commands and `require("canvas")` for Lua extensions.

Canvas reads earlier chat cards from both versions. It renders classic `blocks`
as a `view`. Legacy `refresh` commands are not replayed. The preview kept
its own state file, `state/core/canvas2.json`. Back it up along with
`state/core/canvas.json` before upgrading. Preview state is not imported
automatically.

## Using it

Ask for a visual ("chart my disk use", "a dashboard of the test run in the sidebar",
"a form to pick the release options"). The agent calls `canvas`.

| Command | Does |
|---|---|
| `/canvas` | open the latest canvas in this chat |
| `/canvas <id> [inline\|popup\|panel]` | move that canvas there |
| `/canvas list` | the canvases in this chat and where they are |
| `/canvas close` | close the canvas popup and sidebar |
| `/canvas stop` | stop every live source |
| `/canvas demo [name] [panel\|popup]` | a sample; names: `gallery` (default), `dashboard`, `todo`, ... |
| `/canvas save <name>` | save the latest canvas as an app |
| `/canvas open <name> [panel\|popup]` | open a saved app as a local canvas |
| `/canvas apps` | list saved apps |
| `/canvas delete <name>` | delete a saved app |

Keys in the terminal: Tab, arrows, j and k move focus; Enter or Space press;
← → adjust sliders, steppers and choices; Enter edits an input, Enter or Esc
finishes; Page Up/Down scroll a popup, Home/End jump to either end;
Esc closes the popup; q closes a focused sidebar. The mouse works
in the chat card, the sidebar and the popup.

In the desktop app the controls are native widgets; hover a chart for its values.
The sidebar and the popup have a close button and buttons that move the canvas.

## The spec

See the `canvas` tool description: nodes (`col`, `row`, `text`, `input`, `draw`,
`each`, components), layout and look fields, expressions with functions, actions,
sources, built-in components.

For a responsive layout, set `min_item_width` on a `row` (in cells). Items
share the available space and wrap when there is no longer room. `stats` does
this by default with a minimum of 14 cells. For example, these charts stack
in a sidebar and sit side by side in a wider popup:

```json
{"row":[{"chart":"line","values":[12,18,14]},{"chart":"column","values":[3,8,5]}],"gap":2,"min_item_width":26}
```

An update in place keeps what the user set: `{id, state: {"a.b": v}, append: {...}}`.
Read a canvas with `{id, read: true}`. Run its `on[event]` with `{id, emit, data}`.
Open a saved app with `{app: "name", state: {...}}`.

## Embedding

Other plugins draw a view without a canvas around it, for display only (no
sources, events or actions):

```lua
local ok, canvas = pcall(require, "canvas")
local rows = canvas.lines({ chart = "bar", items = { 3, 5 } }, 40)
local node = canvas.node({ view = {...}, state = {...} }, 360)
```

`lines(spec, width)` returns terminal rows of `{text, group}` spans and
`node(spec, width_px)` a desktop node. `spec` is a view node, a list of nodes,
or `{view, state, computed, components}`. Both return `nil, error` for a bad spec.

## Limits

- 512 KB per spec, 2000 nodes, nesting 24 deep. Up to 300 canvases and 100 saved
  apps; the global store is 64 KB.
- Terminal charts are drawn in characters and do not animate. In a `draw` (and
  `flow`), straight lines and box outlines use box-drawing characters, which
  join where they meet; curves and diagonals use braille dots.
- Tooltips are desktop only; the terminal shows values on click.

## Testing

`luajit tests/canvas_app_test.lua` from the catalog root, and
`python3 tests/canvas_tmux_test.py` for the terminal app.
