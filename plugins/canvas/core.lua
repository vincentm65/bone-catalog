local P = require("canvas.patch")

local MAX_BYTES = 256 * 1024
local MAX_BLOCKS = 400
local MAX_DEPTH = 8
local MAX_SAVED = 300
local MAX_IDS = 2000
local MAX_OPS = 100
local PLACES = { chat = true, panel = true, popup = true }

local KINDS = {
  text = true, heading = true, markdown = true, code = true, list = true, divider = true,
  stats = true, table = true, chart = true, progress = true, row = true, column = true,
  button = true, input = true, toggle = true, choice = true, slider = true, tabs = true,
  number = true, date = true, image = true, kv = true, tags = true, gauge = true,
  timeline = true, heatmap = true, flow = true,
}
local CHARTS = { bar = true, column = true, line = true, area = true, spark = true, pie = true }
local KEYED = { input = true, toggle = true, choice = true, slider = true, number = true, date = true }
local FORMATS = { email = true, url = true, number = true, integer = true }

local submitted = {}
local waiting = {}

local DESCRIPTION = [[
Show the user a visual in the chat, the sidebar or a popup: stats, tables, charts, and small interactive apps (forms, pickers, dashboards, wizards). Drawn in the terminal and the desktop app alike.

Arguments: id (stable name; calling again with the same id replaces that canvas), title, place ("chat" default, "panel" = sidebar, "popup"), blocks (the content), state (starting values controls read and write), refresh, wait.

Blocks are objects with a "type":
- text {text, tone}, heading {text}, markdown {text}, code {text}, list {items}, divider
- stats {items: [{label, value, prefix, unit, delta, tone, good:"up"|"down", trend: [numbers]}]} (prefix "$", unit "%" or " ms"; trend draws a small line in the tile)
- table {columns, rows, sort (default true: click a header), page (rows per page, default 10; 0 = all), select: "key" (a click puts that row in state; add action to act on it)}; a cell may be {text or value, tone}
- chart {chart: bar|column|line|area|spark|pie, labels: [..], series: [{name, values: [..]}], stacked, unit, height, min, max}; for bar/pie also items: [{label, value}]. Negative values work. Hovering (desktop) or clicking (terminal) shows a point's values.
- progress {label, value, max}, gauge {label, value, min, max, unit, prefix, tone}
- kv {items: [{label, value, tone}]}, tags {items: [text or {text, tone}]}, timeline {items: [{time, title, text, tone}]}
- heatmap: {values: {"YYYY-MM-DD": n}, weeks} (a calendar) or {values: [[n, ..], ..], rows, columns} (a grid); max sets the top of the colour scale
- flow {nodes: [{id, label, tone, action}], edges: [{from, to, label, tone}], key}: a flowchart, laid out top to bottom, with loops drawn back up. key names the state value holding the current node's id (drawn highlighted). A node with an action is clickable. tone may be "{key}" to follow state; an edge from a success node into a success or the current node is drawn in success.
- image {path, alt, width, height}: a local PNG, JPEG or WebP (the terminal shows a link that opens it)
- row {blocks: [..]} side by side; column {blocks: [..]}; tabs {key, tabs: [{label, blocks}]}
- button {label, action, primary, tone}
- input {key, label, placeholder, action, required, format: email|url|number|integer, min_length, max_length, message}
- toggle {key, label}, choice {key, label, options: [..], multiple}, slider {key, label, min, max, step, unit}
- number {key, label, min, max, step, unit} (a −/+ stepper), date {key, label, min, max} (value "YYYY-MM-DD", with a calendar)
Any control: required = true. A sending button checks every visible control first and marks the ones to fix.
Any block: when ("key", "!key" or {key: value}) shows it only then; bind ("key") reads its data (value, items, rows, series) from state. Strings may hold {key} to show a state value.
tone: normal, dim, accent, success, warning, error.

An action is {set: {key: value}, toggle: "key", add: {key: n}, send: "message", open: "path or URL", copy: "text", close: true}; a button with no action sends. "send" gives you the message as a user message starting [canvas <id>], with the state as JSON. With wait = true the call instead waits until the user presses a sending control and returns the state; use it for forms whose answer you need now.

Update in place (no redraw, keeps what the user changed): call with id and no blocks, giving state {key or "a.b": value} and/or append {key: value or [values]} (keep: max list length, default 200), optionally title. Good for live numbers and growing charts.
Read what the user has set without waiting for a send: {id, read: true} returns the canvas's current state.
State is saved, so a canvas keeps its values after bone restarts.

refresh {command, every (seconds, default 5), for (seconds, default 600)} reruns a shell command while the canvas is shown and merges the JSON object it prints into state, so bound blocks update live.

Keep it small and glanceable. Prefer the chat for a one-off result, the panel for something to keep watching, a popup for a form. Sidebars and popups have their own close control, and the user can move any canvas between the chat, a popup and the sidebar, so don't add Close or move buttons.]]

local function sorted_names(set)
  local names = {}
  for k in pairs(set) do names[#names + 1] = k end
  table.sort(names)
  return table.concat(names, ", ")
end

local function check_block(b, path, depth, count)
  if type(b) ~= "table" then return path .. " must be an object" end
  count.n = count.n + 1
  if count.n > MAX_BLOCKS then return "too many blocks (at most " .. MAX_BLOCKS .. ")" end
  if depth > MAX_DEPTH then return path .. " is nested too deeply" end
  local t = b.type
  if type(t) ~= "string" or not KINDS[t] then
    return path .. ".type must be one of: " .. sorted_names(KINDS)
  end
  if t == "chart" and b.chart ~= nil and not CHARTS[b.chart] then
    return path .. ".chart must be bar, column, line, area, spark or pie"
  end
  if KEYED[t] and (type(b.key) ~= "string" or b.key == "") then
    return path .. " needs a key (the state value it edits)"
  end
  if t == "choice" and type(b.options) ~= "table" then return path .. " needs options" end
  if t == "flow" and (type(b.nodes) ~= "table" or #b.nodes == 0) then return path .. " needs nodes" end
  if t == "flow" and b.edges ~= nil and type(b.edges) ~= "table" then return path .. ".edges must be a list" end
  if t == "input" and b.format ~= nil and not FORMATS[b.format] then
    return path .. ".format must be email, url, number or integer"
  end
  if t == "image" and (type(b.path) ~= "string" or b.path == "") then
    return path .. " needs a path (a local image file)"
  end
  if t == "table" and b.select ~= nil and type(b.select) ~= "string" then
    return path .. ".select must be a state key"
  end
  if t == "row" or t == "column" then
    if type(b.blocks) ~= "table" then return path .. " needs blocks" end
    for i, c in ipairs(b.blocks) do
      local err = check_block(c, path .. ".blocks[" .. i .. "]", depth + 1, count)
      if err then return err end
    end
  end
  if t == "tabs" then
    if type(b.tabs) ~= "table" or #b.tabs == 0 then return path .. " needs tabs" end
    for i, tab in ipairs(b.tabs) do
      if type(tab) ~= "table" or type(tab.blocks) ~= "table" then
        return path .. ".tabs[" .. i .. "] needs label and blocks"
      end
      for j, c in ipairs(tab.blocks) do
        local err = check_block(c, path .. ".tabs[" .. i .. "].blocks[" .. j .. "]", depth + 1, count)
        if err then return err end
      end
    end
  end
end

local function check_id(args)
  if type(args.id) ~= "string" or not args.id:match("^[%w_.%-]+$") or #args.id > 64 then
    return "id must be 1-64 letters, digits, _ . or -"
  end
end

local function check_size(args)
  local ok, encoded = pcall(bone.json.encode, args)
  if not ok then return "the canvas could not be encoded" end
  if #encoded > MAX_BYTES then return "the canvas is too large (over 256 KB); show less data" end
end

local function check_patch(args)
  if args.state ~= nil and type(args.state) ~= "table" then return "state must be an object" end
  if args.append ~= nil and type(args.append) ~= "table" then return "append must be an object" end
  return check_size(args)
end

local function check(args)
  local err = check_id(args)
  if err then return err end
  if args.read then return nil end
  if P.is_patch(args) then return check_patch(args) end
  if args.place ~= nil and not PLACES[args.place] then return "place must be chat, panel or popup" end
  if type(args.blocks) ~= "table" or #args.blocks == 0 then
    return "blocks must be a non-empty list (or leave blocks out and give state or append to update the canvas)"
  end
  if args.state ~= nil and type(args.state) ~= "table" then return "state must be an object" end
  err = check_size(args)
  if err then return err end
  local count = { n = 0 }
  for i, b in ipairs(args.blocks) do
    err = check_block(b, "blocks[" .. i .. "]", 1, count)
    if err then return err end
  end
  local r = args.refresh
  if r ~= nil and (type(r) ~= "table" or type(r.command) ~= "string" or r.command == "") then
    return "refresh needs a command"
  end
end

local function where(place)
  if place == "panel" then return "in the sidebar" end
  if place == "popup" then return "in a popup" end
  return "in the chat"
end

local loaded, store = pcall(function() return bone.state.load("canvas") end)
if not loaded or type(store) ~= "table" then store = {} end
if type(store.canvases) ~= "table" then store.canvases = {} end

local function save()
  pcall(bone.state.save, "canvas", store)
end

local function trim()
  local keys = {}
  for k, e in pairs(store.canvases) do keys[#keys + 1] = { k, tonumber(e.at) or 0 } end
  if #keys <= MAX_SAVED then return end
  table.sort(keys, function(a, b) return a[2] > b[2] end)
  for i = MAX_SAVED + 1, #keys do store.canvases[keys[i][1]] = nil end
end

local function entry(key)
  local e = store.canvases[key]
  if type(e) ~= "table" then
    e = { state = {}, ids = {}, ops = {} }
    store.canvases[key] = e
    trim()
  end
  e.state = type(e.state) == "table" and e.state or {}
  e.ids = type(e.ids) == "table" and e.ids or {}
  e.ops = type(e.ops) == "table" and e.ops or {}
  e.at = os.time()
  return e
end

local function push(list, item, cap)
  list[#list + 1] = item
  while #list > cap do table.remove(list, 1) end
end

local function remember_call(key, call_id, args)
  local e = entry(key)
  e.base, e.ids, e.ops = call_id, { call_id }, {}
  for k, v in pairs(type(args.state) == "table" and args.state or {}) do e.state[k] = P.copy(v) end
  save()
end

local function remember_patch(key, call_id, args)
  local e = entry(key)
  local op = { state = args.state, append = args.append, keep = args.keep }
  P.apply(e.state, op)
  push(e.ids, call_id, MAX_IDS)
  push(e.ops, { id = call_id, op = op }, MAX_OPS)
  save()
end

local function changed_keys(args)
  local names = {}
  for k in pairs(type(args.state) == "table" and args.state or {}) do names[#names + 1] = tostring(k) end
  for k in pairs(type(args.append) == "table" and args.append or {}) do names[#names + 1] = tostring(k) .. " (appended)" end
  table.sort(names)
  return #names > 0 and table.concat(names, ", ") or "the title"
end

local function read(args, ctx)
  local e = store.canvases[(ctx.session_id or "") .. "|" .. args.id]
  if type(e) ~= "table" then
    return nil, ("no canvas named %q in this chat yet; show one first"):format(args.id)
  end
  return bone.json.encode({ canvas = args.id, state = e.state or {}, updated = os.date("%Y-%m-%d %H:%M:%S", e.at or os.time()) })
end

bone.tool.register({
  name = "canvas",
  description = DESCRIPTION,
  parameters = {
    type = "object",
    properties = {
      id = { type = "string", description = "Stable name; reuse it to update this canvas." },
      title = { type = "string" },
      place = { type = "string", enum = { "chat", "panel", "popup" } },
      blocks = { type = "array", items = { type = "object" }, description = "The content, top to bottom. Leave out to update state in place." },
      state = { type = "object", description = "Starting values for controls and bindings; without blocks, values to change in place." },
      append = { type = "object", description = "Without blocks: values to add to the end of state lists." },
      keep = { type = "number", description = "With append: the longest a list may grow (default 200)." },
      read = { type = "boolean", description = "Return the canvas's current state instead of showing it." },
      refresh = {
        type = "object",
        properties = {
          command = { type = "string" },
          every = { type = "number" },
          ["for"] = { type = "number" },
        },
      },
      wait = { type = "boolean", description = "Wait for the user to submit and return the state." },
      timeout = { type = "number", description = "Seconds to wait with wait = true (default 1800)." },
    },
    required = { "id" },
  },
  display = { title = "title", summary = "showed a canvas", running = "showing a canvas" },
  run = function(args, ctx)
    local err = check(args)
    if err then return nil, err end
    local key = (ctx.session_id or "") .. "|" .. args.id
    if args.read then return read(args, ctx) end
    if P.is_patch(args) then
      if type(store.canvases[key]) ~= "table" then
        return nil, ("no canvas named %q in this chat yet; show one first"):format(args.id)
      end
      remember_patch(key, ctx.call_id, args)
      return ("Updated canvas %q in place: %s."):format(args.id, changed_keys(args))
    end
    remember_call(key, ctx.call_id, args)
    local shown = ("Showed canvas %q %s."):format(args.id, where(args.place))
    if not args.wait then
      return shown .. " Controls that send reach you as a user message starting [canvas " .. args.id .. "]."
    end
    local call = ctx.call_id
    waiting[call] = key
    local limit = math.max(10, math.min(tonumber(args.timeout) or 1800, 86400))
    local deadline = os.time() + limit
    while not submitted[call] do
      if os.time() > deadline then
        waiting[call], submitted[call] = nil, nil
        return shown .. " The user did not submit it within " .. limit .. " seconds."
      end
      if bone.sleep(250) == nil then
        waiting[call], submitted[call] = nil, nil
        return nil, "cancelled before the user submitted the canvas"
      end
    end
    local got = submitted[call]
    waiting[call], submitted[call] = nil, nil
    return bone.json.encode({ canvas = args.id, action = got.action, message = got.message, state = got.state })
  end,
})

bone.rpc.register("canvas.submit", function(args)
  if type(args) ~= "table" or type(args.call_id) ~= "string" then error("call_id is required") end
  local state = type(args.state) == "table" and args.state or {}
  local key = waiting[args.call_id] or (type(args.key) == "string" and args.key or nil)
  if key and type(store.canvases[key]) == "table" then
    local e = store.canvases[key]
    e.state = P.copy(state)
    e.at = os.time()
    save()
  end
  if waiting[args.call_id] then
    submitted[args.call_id] = { action = args.action, message = args.message, state = state }
  end
  return { ok = true }
end)

bone.rpc.register("canvas.sync", function(args)
  if type(args) ~= "table" or type(args.key) ~= "string" or type(args.state) ~= "table" then
    error("key and state are required")
  end
  local e = entry(args.key)
  e.state = P.copy(args.state)
  local after
  if args.call == e.base then after = 0 end
  for i, o in ipairs(e.ops) do
    if o.id == args.call then after = i end
  end
  if after then
    for i = after + 1, #e.ops do P.apply(e.state, e.ops[i].op) end
  end
  save()
  return { ok = true }
end)

bone.rpc.register("canvas.load", function(args)
  local prefix = type(args) == "table" and type(args.session) == "string" and (args.session .. "|") or nil
  local out = {}
  for key, e in pairs(store.canvases) do
    if type(e) == "table" and (not prefix or key:sub(1, #prefix) == prefix) then
      out[key] = { state = e.state, calls = e.ids }
    end
  end
  return { canvases = out }
end)
