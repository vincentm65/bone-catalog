# Canvas design contract

The agent calls the tool `canvas` with a spec: a tree of composable primitives, logic as
data (expressions, `each`, components), and events as action lists. Both apps draw the same spec:
the terminal through `lua/canvas/tui.lua`, the desktop app through `lua/canvas/gui.lua`.

Rules: Lua only, no Rust. No comments in code. Errors never crash: every Lua callback is
pcall-guarded, and a bad node renders as a one-line error in the canvas, not a traceback. Bound
everything (list sizes, output bytes, timers, recursion depth).

## Files (`plugins/canvas/`)

| File | Owner | What |
|---|---|---|
| `manifest.json`, `README.md`, `core.lua`, `tui.lua`, `gui.lua` | app | tool, checks, store, RPCs; one-line entry files |
| `lua/canvas/patch.lua` | app | copy of v1 `patch.lua` (get/set/copy/apply/is_patch) |
| `lua/canvas/init.lua` | engine | public API for plugins: `handler`, `component` |
| `lua/canvas/expr.lua` | engine | expression language |
| `lua/canvas/runtime.lua` | engine | per-canvas runtime: state, computed, scope, watch, change events |
| `lua/canvas/actions.lua` | engine | action steps, sources, timers, handlers, global stores |
| `lua/canvas/expand.lua` | engine | spec tree → resolved node tree (the contract below); component registry |
| `lua/canvas/style.lua` | engine | tones/colors, number formatting, padding normalisation shared by renderers |
| `lua/canvas/stdlib.lua` | stdlib | built-in components (Lua functions returning spec nodes) |
| `lua/canvas/demo.lua` | stdlib | demo specs for `/canvas demo [name]` |
| `lua/canvas/tui.lua` | tui | terminal renderer: layout in cells, draw → braille/blocks, focus, keys, mouse |
| `lua/canvas/gui.lua` | gui | desktop renderer: resolved nodes → `bone.gui` nodes |
| `lua/canvas/app.lua` | app | chat cards, sidebar, popup, `/canvas`, events, saved apps, sync |
| `tests/canvas_<part>_test.lua` (catalog root `tests/`) | each owner | luajit tests with a `bone` stub |

Modules are required as `require("canvas.expr")` etc.

## 1. The spec (what the agent sends)

```jsonc
{ "id": "prs", "title": "Pull requests", "place": "chat|panel|popup",
  "state":      { ... },                         // starting values
  "computed":   { "name": "expr", ... },         // derived values, readable as identifiers
  "sources":    { "name": SOURCE, ... },         // live data, run while the canvas is shown
  "watch":      { "expr": ACTIONS | { "debounce": ms, "do": ACTIONS } },
  "on":         { "load": ACTIONS, "<event>": ACTIONS },   // load = first show; others = emit
  "components": { "name": { "props": {"p": default} | ["p"], "main": "p", "view": NODE } },
  "view":       NODE | [NODE, ...],              // a list means a col
  "wait": bool, "timeout": seconds }
```
Patch (no `view`): `{ id, state: {"a.b": v}, append: {k: v|[v]}, keep, title }` as in v1.
Read: `{ id, read: true }`. Emit from the agent: `{ id, emit: "event", data: {...} }` runs `on[event]`.
Saved app: `{ app: "name" }` opens a saved app (see app section).

## 2. Nodes (input side)

A node is an object with one **kind key**; its value is the node's main content. Every other field
is a prop or style.

| Kind key | Value | Notes |
|---|---|---|
| `col`, `row`, `stack` | `[NODE...]` | flex column / row; `stack` overlays children (first at the back) |
| `text` | template string | `{...}` interpolation |
| `spans` | `[ "str" \| {text, tone, color, bold, italic, underline, strike, code, link} ]` | rich text, each `text` a template |
| `input` | state path to bind | `placeholder, multiline, password, format, required, on_change, on_submit` |
| `draw` | `[SHAPE...]` | needs `width`/`height` in cells; see shapes |
| `image` | path template | `alt` |
| `markdown` | template | drawn with bone's markdown |
| `code` | template | `lang` |
| `space` | number of cells (or true = grow) | a spacer |
| `each` | expression giving a list (or object → its entries `{key, value}` sorted by key) | `as` (default `item`), `index` (default `i`, 1-based), `do`: NODE or [NODE] per item, `key`: expr for identity, `empty`: NODE shown when the list is empty, `limit` (default 500) |
| `use` | component name | explicit component call; props are the other fields |
| `slot` | `true` | inside a component view: the caller's children |
| `<component>` | main prop value | any registered component name, e.g. `{"button": "Save", "on_click": ...}` → props `{label: "Save", on_click: ...}` via the component's `main` |
| `error` | message | a visible error line (also what expand emits for bad nodes) |

A component call's children: the `children` field (a list of NODEs), passed to `slot`.

Fields every node takes:
- `if`: expression; the node (and its subtree) is skipped when falsy. `else`: NODE shown instead.
- Layout, in **cells** (one terminal character cell; the desktop app maps 1 cell = `style.CELL_W`
  px wide (8) and `style.CELL_H` px tall (18)): `width`, `height`, `min_width`, `max_width`,
  `min_height`, `max_height` (number, `"50%"`), `grow` (number), `shrink`, `gap`,
  `padding`, `margin` (n | [v, h] | [t, r, b, l]), `align` (`start|center|end|stretch`, cross axis),
  `justify` (`start|center|end|between`), `wrap` (a row wraps its children), `scroll` (true: a col
  that scrolls inside `max_height`).
- Look: `tone` (text colour: `normal|dim|accent|success|warning|error|series1..series6`, a `#hex`, or
  a highlight group), `bg`, `border` (`true|"round"|"single"|"heavy"|"double"|"dashed"`),
  `border_color`, `title` (drawn in the top border), `bold`, `italic`, `underline`, `strike`,
  `size` (`small|body|lead|title`), `text_align` (`left|center|right`), `truncate` (one line, ends
  in …; with `wrap: false` it clips instead), `hover` (`{bg, tone, border_color}`), `tooltip` (template), `cursor`, `opacity` (GUI).
- Events (values are ACTIONS): `on_click`, `on_change` (inputs), `on_submit` (inputs),
  `on_hover` (gets `event.hover` true/false), `on_drag` (GUI; the TUI maps arrow keys via on_key),
  `on_key`: `{ "left": ACTIONS, "ctrl+s": ACTIONS, ... }` (keys named as `bone.keymap` names them).
  A node with `on_click` or `on_key` is focusable. `focusable` overrides.
- `key`: stable identity (for focus and animations across rebuilds); `id`: a name for `focus` actions.
- `animate`: ms; the desktop app eases colour/opacity changes (`transition`), and `draw` shapes
  ease to new values. The terminal ignores it.

Any string field of any node is a **template**. `"{= expr}"` as the whole string gives the raw
value (number, list, …); `{= expr}` or `{path}` inside a string interpolates. `{path}` is a dotted
path shorthand (`{user.name}`, `{rows.1.title}`) kept from v1. `\{` escapes a brace. Action lists
(`on_*`, `do` of watch/sources) are NOT templated at expand time; they are evaluated when they run.

### Shapes (`draw`)

Coordinates in cells from the node's top left; fractions allowed (the terminal draws braille at 2×4
dots per cell, and blocks for filled rects). Every field is a template.

`{rect: true, x, y, w, h, fill, stroke, radius}`, `{line: true, x1, y1, x2, y2, color, width}`,
`{circle: true, x, y, r, fill, stroke}`, `{poly: [[x, y], ...], color, fill, closed}`,
`{text: "str", x, y, color, align: left|center|right}`, `{arc: true, x, y, r, from, to, width, color}`
(degrees, 0 = up, clockwise; the desktop draws it as a polyline, the terminal as braille).
A shape list item may be `{each: expr, as, index, do: SHAPE | [SHAPE]}` or have an `if`. A shape
with `on_click` makes its bounding box clickable; `tooltip` shows on hover (desktop) / click
(terminal, shown under the drawing).

## 3. Expressions (`expr.lua`)

Syntax (JS-like, small):
- Literals: numbers, `'str'` / `"str"`, `true`, `false`, `null`, lists `[a, b]`, objects `{a: 1, 'b c': 2}`.
- Names: identifiers resolve through the **scope** (innermost first): locals (`each` vars, component
  props, `event`), computed values, state, then globals: `global` (shared stores), `canvas` (`{id,
  title, place, width}`), `now` (ms since epoch).
- Member `a.b`, index `a[1]`. **Indices are 1-based**, `a[1]` is the first item; `len(a)`.
- Operators: `+ - * / %` (`+` concatenates when either side is a string), `== != < <= > >=`,
  `&& || !` (truthiness: `null/false/0/''` falsy; empty list truthy), `??`, `a ? b : c`,
  unary `-`, `in` (`x in list`, `'k' in obj`).
- Lambdas: `x => expr`, `(x, i) => expr` for higher-order functions.
- Calls: only the built-in functions below. Unknown names are `null`, unknown functions an error.

Functions: `len count sum avg min max round(x, n) floor ceil abs clamp(x, lo, hi) pct(a, b)
num str json(v) parse(s) upper lower trim contains(s|list, x) starts(s, p) ends(s, p) replace(s,
a, b) split(s, sep) join(list, sep) pad(s, n) slice(list|s, from, to) first last keys values
entries map filter find findi some every sort(list, key?) sortdesc(list, key?) reverse unique
group(list, key) pluck(list, key) range(n | a, b, step?) concat(a, b) push(list, x) remove(list,
i) set(obj, key, v) merge(a, b) fmt(x) (compact number: 12.3k) fixed(x, n) bytes(n)
dur(ms) ago(ms_epoch) date(ms_epoch, 'YYYY-MM-DD HH:mm') if(c, a, b) lerp(a, b, t) sin(deg) cos(deg)
atan2(y, x) sqrt pow random(a?, b?)
scale(v, lo, hi, a, b) ticks(lo, hi, n) type(v) match(s, pattern)` (Lua pattern, the first
capture or match). Higher-order functions take a lambda or a key string. Pure: no IO. All return
new values (no mutation of state).

API: `expr.compile(src) -> fn | nil, err` (cached by source); `fn(scope) -> value, err`;
`expr.eval(src, scope) -> value, err`; `expr.template(str, scope, opts) -> value, err` (opts.quote:
function applied to each interpolated value, used by `run` to shell-quote); `expr.check(src) ->
err|nil` (syntax only, used by core.lua); `expr.truthy(v)`. Evaluation is bounded (steps, list
sizes, string sizes) and errors are returned, never thrown to the caller.

A scope is a table `{ get = function(name) -> value }` built by `runtime`.

## 4. Runtime (`runtime.lua`)

`runtime.new(spec, host, opts) -> rt`. `host` is supplied by app.lua (tests use a stub):
`{ send(rt, text, with_state), submit(rt, label, text), open(path), copy(text), notify(text, level),
close(rt), move(rt, place), focus(rt, id), changed(rt), cwd(), emit(rt, event, data),
global_get(), global_set(path, value) }`.

- `rt.id, rt.key, rt.title, rt.place, rt.spec, rt.state` (plain table, saved), `rt.version` (bumps on
  every change), `rt.flash` (`{text, tone, until}`), `rt.busy` (map name → true while a run is going),
  `rt.errors` (last error per source/action, renderers show them in the status line), `rt.live`.
- `rt:get(path)`, `rt:set(path, value)` (path may be `global.x` → shared store), `rt:patch(op)`
  (`{state, append, keep}`), `rt:scope(locals) -> scope`, `rt:eval(src, locals)`,
  `rt:template(str, locals, opts)`, `rt:computed(name)` (cached per version, cycle-safe),
  `rt:run(actions, locals, event)`.
- `rt:changed()`: bump version, run watches (each watch expression compared by encoded value; a
  debounced one waits), notify `host.changed(rt)` (coalesced through `bone.defer(0)`).
- `rt:start()` (shown: run `on.load` once per runtime, start sources), `rt:stop()` (hidden/closed:
  stop sources, timers, streams), `rt:dispose()`.

## 5. Actions (`actions.lua`)

ACTIONS is one step object or a list of steps, run in order. String values in a step are templates
evaluated against the scope of the node that fired it (its `each` locals, component props) plus
`event`. A step that fails sets `rt.errors.action` and stops the list (unless `try: true`).
Async steps (`run`, `call` with done, `after`) continue the rest of the list when they finish.

| Step | Does |
|---|---|
| `{set: {"path": value}}` | each key is a template path; value is a template (so `"{= x + 1}"` gives a number) |
| `{toggle: "path"}`, `{add: {"path": n}}` | |
| `{push: {"path": value}}`, `{remove: {"path": index}}`, `{unset: "path"}` | lists |
| `{run: "cmd", into: "path"?, as: "json|text|lines", busy: "name", then: ACTIONS, catch: ACTIONS, timeout: ms}` | `bone.system` in the chat's cwd; every interpolated value is **shell-quoted**. `as=json` (default): an object result is merged into state, unless `into`. `event.result` / `event.error` in then/catch |
| `{stream: "cmd", name, into: "path", append: "path", keep, as: "json|lines|text", on_line: ACTIONS}` | `bone.job.start` with lines; json lines that are objects merge (or append), `on_line` sees `event.line`/`event.data` |
| `{stop: "name"}` | stop a stream or source |
| `{refresh: "source"}` | rerun a source now |
| `{after: ms, do: ACTIONS}` | `bone.defer`, cancelled when the canvas stops |
| `{if: expr, then: ACTIONS, else: ACTIONS}` | |
| `{call: "handler", args: {...}, into: "path"}` | a Lua handler registered by a plugin or the user's `ui.lua`: `require("canvas").handler(name, fn(args, ctx))`; ctx = `{rt, state, set, get, event, done(result)}`; returns a value or calls `done` later |
| `{emit: "event", data}` | runs `on[event]` in every open canvas that has it (with `event.data`) |
| `{send: "message", state: bool}` | to the agent: `[canvas <id>] message` + state JSON (or submits when `wait`) |
| `{open: "path or url"}`, `{copy: "text"}`, `{notify: "text", level}` | |
| `{close: true}`, `{place: "chat|panel|popup"}`, `{focus: "id"}` | |
| `{flash: "text", tone}` | a short message in the canvas header |
| `{validate: true}` | checks required/format inputs; stops the list and marks them if any fail |

### Sources

`{ run: "cmd", every: s (default 5, min 1), for: s (default 600), into, as }` polled;
`{ stream: "cmd", into | append, keep, as }` a long job, restarted on show;
`{ every: ms (min 100), do: ACTIONS }` a timer (clocks, animations, countdowns);
`{ when: expr, ... }` only active while expr is truthy. Sources start on `rt:start()` and stop on
`rt:stop()`. `rt.live` true while any source runs; renderers show a live dot + stop button.

### Global stores

State paths under `global.` are shared by every canvas in this app instance and persisted through
the core (`canvas.global` RPC: get/set). A change in one canvas redraws the others.

## 6. Expand (`expand.lua`): the renderer contract

`expand.tree(rt, opts) -> root` builds a resolved tree (fresh each render; cheap). Opts:
`{ width = cells available }` (exposed as `canvas.width` in expressions).

Resolved node:
```lua
{ kind = "col"|"row"|"stack"|"text"|"input"|"draw"|"image"|"markdown"|"code"|"space"|"error",
  key = "stable string",          -- path in the tree or the node's own key
  children = {...},               -- containers
  spans = {{text=, tone=, bold=, italic=, underline=, strike=, code=, link=}}, -- text
  text = "...", lang = "...",     -- markdown, code, error
  value = "...", placeholder=, multiline=, password=, problem = "msg"|nil, bind = "path", -- input
  shapes = {{shape="rect"|"line"|"circle"|"poly"|"text"|"arc", ...numbers resolved, color/fill/stroke as tone strings, on_click=fn, tooltip=}}, -- draw
  src = "...", alt = "...",       -- image
  space = n|true,                 -- space
  -- style, all resolved: numbers are cells; "50%" strings kept for renderers
  width, height, min_width, max_width, min_height, max_height, grow, shrink, gap,
  padding = {t, r, b, l}, margin = {t, r, b, l}, align, justify, wrap, scroll,
  tone, bg, border, border_color, title, bold, italic, underline, strike, size, text_align, truncate,
  hover = {bg=, tone=, border_color=}, tooltip, cursor, animate, id, opacity,
  -- interaction: closures already bound to the node's scope; renderers call them with an event
  on_click = fn(event), on_change = fn(text), on_submit = fn(text), on_hover = fn(bool),
  on_drag = fn(event), on_key = { [keyname] = fn(event) }, focusable = bool }
```
`event` = `{ x, y, w, h, fx, fy, key, value, hover }` (x/y cells from the node's top left, fx/fy
the 0–1 fraction across it). Handlers run actions and call `rt:changed()`; renderers just call
them (pcall-guarded). Tones are resolved by `style.group(tone)` to a highlight group name or `#hex`
(renderers call it; expand leaves tone strings as given).

Components: `expand.components` registry; spec `components` override built-ins per canvas. A JSON
component's `view` is expanded with its props as locals (defaults applied; `children` = slot).
A Lua component `render(props, ctx)` returns a spec NODE (input side) which is expanded again with
the component's props as locals; `ctx = { rt, key, width, children, scope, eval(src), state }`.
Props that are action lists are passed through untouched so the component can attach them to its
primitives (`on_click = props.on_click`). Recursion depth ≤ 24; ≤ 4000 resolved nodes (then an
`error` node "too many nodes").

## 7. Built-in components (`stdlib.lua`)

All built on the primitives (no renderer special cases). Each is `{main, props, render}`.
`heading, label, badge, tags, divider, card (bordered col with title), button (label, on_click,
primary, tone, disabled), link, toggle (bind), checkbox (bind), choice (bind, options, multiple),
slider (bind, min, max, step; click fx, ←→), number (bind, stepper), date (bind, month calendar),
progress (value, max), gauge (arc), stat (label, value, unit, prefix, delta, good, trend), stats
(items), kv (items), list (items), table (columns, rows, sort, page, select, on_select), tabs (bind,
tabs: [{label, view}]), chart (chart: bar|column|line|area|spark|pie|scatter, labels, series,
items, stacked, min, max, unit, height), sparkline, heatmap (values, rows, columns | calendar),
timeline (items), tree (nested items, collapsible), log (lines, follow), spinner, kbd, empty, alert
(tone, text), steps (wizard indicator), flow (nodes, edges, bind: current node id)`. Every v1 block type has a component of the same name and
the same fields, so a v1 block `{type: "stats", items: ...}` works: expand treats a node with a
`type` field as `{use: type, ...}`, and `blocks` (v1 containers) as children.

Components that keep UI-only state (table sort/page, tabs without bind, tree open/closed) keep it
in `rt.state._ui[ctx.key]` (saved with the canvas).

## 8. Renderers

Both renderers take `(rt, root, width, ui)` and keep per-place UI state in `ui` (focus cursor,
scroll, editing input, hover, tooltips). Neither evaluates expressions; they only lay out and paint
resolved nodes and call handlers.

**TUI (`tui.lua`)**: `render(rt, root, width, ui) -> lines` (bone line format: lists of `{text,
group}` spans), records `ui.targets` (hit boxes: line, col1, col2, handler) and
`ui.focusables`. A real flex layout in cells: measure (natural width/height; text wraps), then
place (fixed, %, grow shares, justify/align, gap, padding, margin, border with title, wrap rows,
stack overlays). Backgrounds via generated highlight groups (`bone.hl.set("CanvasBg_<hex>", ...)`)
or a group's bg. `draw` rasterises into braille (lines, circles, arcs, polys) and blocks/eighths
(filled rects), per-cell colour. `key(rt, ui, key) -> handled` (tab/↑↓ focus, enter/space click,
node `on_key`, editing a focused input with `bone.text.edit`), `hit(rt, ui, line, col) -> handled`.

**GUI (`gui.lua`)**: `render(rt, root, width_px, ui) -> bone.gui node`. Containers → boxes with
direction/gap/padding/… scaled by CELL_W/CELL_H; text → spans; input → `text_input` (id from
`rt.key .. ":" .. node.key`); draw → `canvas = { draw = fn }` with shapes scaled, easing when
`animate`; hover/tooltip/transition native; on_click/on_key/on_drag wired with event fractions.
