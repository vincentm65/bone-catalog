local MAX_BYTES = 256 * 1024
local MAX_BLOCKS = 400
local MAX_DEPTH = 8
local PLACES = { chat = true, panel = true, popup = true }

local KINDS = {
  text = true, heading = true, markdown = true, code = true, list = true, divider = true,
  stats = true, table = true, chart = true, progress = true, row = true, column = true,
  button = true, input = true, toggle = true, choice = true, slider = true, tabs = true,
}
local CHARTS = { bar = true, column = true, line = true, spark = true, pie = true }

local submitted = {}

local DESCRIPTION = [[
Show the user a visual in the chat, the sidebar or a popup: stats, tables, charts, and small interactive apps (forms, pickers, dashboards, wizards). Drawn in the terminal and the desktop app alike.

Arguments: id (stable name; calling again with the same id replaces that canvas), title, place ("chat" default, "panel" = sidebar, "popup"), blocks (the content), state (starting values controls read and write), refresh, wait.

Blocks are objects with a "type":
- text {text, tone}, heading {text}, markdown {text}, code {text}, list {items}, divider
- stats {items: [{label, value, unit, delta, tone, good:"up"|"down"}]}
- table {columns: [..], rows: [[..], ..]}
- chart {chart: bar|column|line|spark|pie, labels: [..], series: [{name, values: [..]}], unit, height}; for bar/pie also items: [{label, value}]
- progress {label, value, max}
- row {blocks: [..]} side by side; column {blocks: [..]}
- button {label, action, primary}
- input {key, label, placeholder, action}, toggle {key, label}, choice {key, label, options: [..], multiple}, slider {key, label, min, max, step}
- tabs {key, tabs: [{label, blocks}]}
Any block: when ("key", "!key" or {key: value}) shows it only then; bind ("key") reads its data (value, items, rows, series) from state. Strings may hold {key} to show a state value.
tone: normal, dim, accent, success, warning, error.

An action is {set: {key: value}, toggle: "key", add: {key: n}, send: "message", close: true}; a button with no action sends. "send" gives you the message as a user message starting [canvas <id>], with the state as JSON. With wait = true the call instead waits until the user presses a sending control and returns the state; use it for forms whose answer you need now.

refresh {command, every (seconds, default 5), for (seconds, default 600)} reruns a shell command while the canvas is shown and merges the JSON object it prints into state, so bound blocks update live.

Keep it small and glanceable. Prefer the chat for a one-off result, the panel for something to keep watching, a popup for a form.]]

local function check_block(b, path, depth, count)
  if type(b) ~= "table" then return path .. " must be an object" end
  count.n = count.n + 1
  if count.n > MAX_BLOCKS then return "too many blocks (at most " .. MAX_BLOCKS .. ")" end
  if depth > MAX_DEPTH then return path .. " is nested too deeply" end
  local t = b.type
  if type(t) ~= "string" or not KINDS[t] then
    return path .. ".type must be one of: " .. table.concat((function()
      local names = {}
      for k in pairs(KINDS) do names[#names + 1] = k end
      table.sort(names)
      return names
    end)(), ", ")
  end
  if t == "chart" and b.chart ~= nil and not CHARTS[b.chart] then
    return path .. ".chart must be bar, column, line, spark or pie"
  end
  if (t == "input" or t == "toggle" or t == "choice" or t == "slider") and type(b.key) ~= "string" then
    return path .. " needs a key (the state value it edits)"
  end
  if t == "choice" and type(b.options) ~= "table" then return path .. " needs options" end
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

local function check(args)
  if type(args.id) ~= "string" or not args.id:match("^[%w_.%-]+$") or #args.id > 64 then
    return "id must be 1-64 letters, digits, _ . or -"
  end
  if args.place ~= nil and not PLACES[args.place] then return "place must be chat, panel or popup" end
  if type(args.blocks) ~= "table" or #args.blocks == 0 then return "blocks must be a non-empty list" end
  if args.state ~= nil and type(args.state) ~= "table" then return "state must be an object" end
  local ok, encoded = pcall(bone.json.encode, args)
  if not ok then return "the canvas could not be encoded" end
  if #encoded > MAX_BYTES then return "the canvas is too large (over 256 KB); show less data" end
  local count = { n = 0 }
  for i, b in ipairs(args.blocks) do
    local err = check_block(b, "blocks[" .. i .. "]", 1, count)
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

bone.tool.register({
  name = "canvas",
  description = DESCRIPTION,
  parameters = {
    type = "object",
    properties = {
      id = { type = "string", description = "Stable name; reuse it to update this canvas." },
      title = { type = "string" },
      place = { type = "string", enum = { "chat", "panel", "popup" } },
      blocks = { type = "array", items = { type = "object" }, description = "The content, top to bottom." },
      state = { type = "object", description = "Starting values for controls and bindings." },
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
    required = { "id", "blocks" },
  },
  display = { title = "title", summary = "showed a canvas", running = "showing a canvas" },
  run = function(args, ctx)
    local err = check(args)
    if err then return nil, err end
    local shown = ("Showed canvas %q %s."):format(args.id, where(args.place))
    if not args.wait then
      return shown .. " Controls that send reach you as a user message starting [canvas " .. args.id .. "]."
    end
    local call = ctx.call_id
    local limit = math.max(10, math.min(tonumber(args.timeout) or 1800, 86400))
    local deadline = os.time() + limit
    while not submitted[call] do
      if os.time() > deadline then
        return shown .. " The user did not submit it within " .. limit .. " seconds."
      end
      if bone.sleep(250) == nil then
        submitted[call] = nil
        return nil, "cancelled before the user submitted the canvas"
      end
    end
    local got = submitted[call]
    submitted[call] = nil
    return bone.json.encode({ canvas = args.id, action = got.action, message = got.message, state = got.state })
  end,
})

bone.rpc.register("canvas.submit", function(args)
  if type(args) ~= "table" or type(args.call_id) ~= "string" then error("call_id is required") end
  submitted[args.call_id] = {
    action = args.action, message = args.message,
    state = type(args.state) == "table" and args.state or {},
  }
  return { ok = true }
end)
