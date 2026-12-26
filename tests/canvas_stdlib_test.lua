package.path = "plugins/canvas/lua/?.lua;" .. package.path

local hl = {}

local function cp_of(ch)
  local b = { ch:byte(1, -1) }
  if #b == 1 then return b[1] end
  if #b == 2 then return (b[1] - 192) * 64 + (b[2] - 128) end
  if #b == 3 then return (b[1] - 224) * 4096 + (b[2] - 128) * 64 + (b[3] - 128) end
  return (b[1] - 240) * 262144 + (b[2] - 128) * 4096 + (b[3] - 128) * 64 + (b[4] - 128)
end

local function each_char(s)
  return tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*")
end

local function cell_width(cp)
  if (cp >= 0x1100 and cp <= 0x115F) or (cp >= 0x2E80 and cp <= 0xA4CF) or (cp >= 0xAC00 and cp <= 0xD7A3)
    or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0xFF00 and cp <= 0xFF60) then
    return 2
  end
  return 1
end

local clock = 1760000000000
local defers = {}

bone = {
  json = {
    null = {},
    encode = function(v)
      if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
      local parts = {}
      for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(x) end
      table.sort(parts)
      return "{" .. table.concat(parts, ",") .. "}"
    end,
    decode = function() return nil end,
  },
  ui = {},
  defer = function(ms, fn) defers[#defers + 1] = { at = clock + ms, fn = fn } end,
  now = function() return clock end,
  notify = function() end,
  system = function() end,
  job = { start = function() return { cancel = function() end } end },
  hl = {
    set = function(name, spec) hl[name] = spec end,
    get = function(name) return hl[name] end,
  },
  text = {
    width = function(s)
      local w = 0
      for ch in each_char(s or "") do w = w + cell_width(cp_of(ch)) end
      return w
    end,
    wrap = function(spans, width)
      local lines, line, w = {}, {}, 0
      for _, s in ipairs(spans) do
        for ch in each_char(s[1]) do
          if w + 1 > width then
            lines[#lines + 1] = line
            line, w = {}, 0
          end
          line[#line + 1] = { ch, s[2] }
          w = w + 1
        end
      end
      lines[#lines + 1] = line
      return lines
    end,
    clip = function(spans, width)
      local out, w = {}, 0
      for _, s in ipairs(spans) do
        for ch in each_char(s[1]) do
          if w + 1 > width then return out end
          out[#out + 1] = { ch, s[2] }
          w = w + 1
        end
      end
      return out
    end,
    truncate = function(s, width)
      local out, w = {}, 0
      for ch in each_char(s) do
        if w + 1 > width then break end
        out[#out + 1] = ch
        w = w + 1
      end
      return table.concat(out)
    end,
    edit = function(s, key)
      if key == "backspace" then return s:match("^(.*)[%z\1-\127\194-\244][\128-\191]*$") or "" end
      if key == "space" then return s .. " " end
      if #key == 1 then return s .. key end
      return nil
    end,
  },
}

local R = require("canvas.runtime")
local X = require("canvas.expand")
local T = require("canvas.tui")
local demos = require("canvas.demo")

local total, failures = 0, 0
local verbose = os.getenv("C2_DUMP")

local function check(name, cond, detail)
  total = total + 1
  if cond then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. (detail and ("  " .. tostring(detail)) or ""))
  end
end

local function host()
  local h = { globals = {}, sent = {}, notes = {}, copied = {}, opened = {} }
  h.changed = function() end
  h.cwd = function() return "/tmp" end
  h.global_get = function() return h.globals end
  h.global_set = function(k, v) h.globals[k] = v end
  h.send = function(_, text) h.sent[#h.sent + 1] = text end
  h.submit = function(_, label, text) h.sent[#h.sent + 1] = text end
  h.open = function(p) h.opened[#h.opened + 1] = p end
  h.copy = function(t) h.copied[#h.copied + 1] = t end
  h.notify = function(t, l) h.notes[#h.notes + 1] = { t, l } end
  for _, name in ipairs({ "close", "move", "focus", "emit" }) do h[name] = function() end end
  return h
end

local function errors_in(node, out, count)
  out = out or {}
  count = count or { n = 0 }
  count.n = count.n + 1
  if node.kind == "error" then out[#out + 1] = tostring(node.key) .. ": " .. tostring(node.text) end
  for _, c in ipairs(node.children or {}) do errors_in(c, out, count) end
  return out, count.n
end

local function line_text(line)
  local parts = {}
  for _, s in ipairs(line) do parts[#parts + 1] = s[1] end
  return table.concat(parts)
end

local function new(spec, state)
  local h = host()
  return R.new(spec, h, { state = state }), h
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

local function node_text(n)
  local parts = { n.text or "" }
  for _, s in ipairs(n.spans or {}) do parts[#parts + 1] = s.text or "" end
  return table.concat(parts)
end

local function find_all(node, pred, out)
  out = out or {}
  if pred(node) then out[#out + 1] = node end
  for _, c in ipairs(node.children or {}) do find_all(c, pred, out) end
  return out
end

local function with_text(root, text, clickable)
  return find_all(root, function(n)
    return node_text(n):match("^%s*(.-)%s*$") == text and (not clickable or n.on_click ~= nil)
  end)
end

local function tree(rt, width)
  return X.tree(rt, { width = width or 100 })
end

local function expand_ok(name, spec, widths)
  local rt = new(spec)
  for _, width in ipairs(widths or { 100, 50 }) do
    local okp, root = pcall(X.tree, rt, { width = width })
    check(name .. " expands at " .. width, okp, okp and nil or root)
    if okp then
      local errs, n = errors_in(root)
      check(name .. " has no error nodes at " .. width, #errs == 0, errs[1])
      check(name .. " has nodes at " .. width, n > 1)
      local lines = T.render(rt, root, width, {})
      local bad
      for i, l in ipairs(lines) do
        local t = line_text(l)
        if t:find("unknown node", 1, true) or t:find("stack traceback", 1, true) then bad = bad or (i .. ": " .. t) end
        if bone.text.width(t) > width then bad = bad or ("line " .. i .. " wider than " .. width .. ": " .. t) end
      end
      check(name .. " renders at " .. width .. " without error lines", #lines > 0 and bad == nil, bad)
      if verbose and (verbose == name or verbose == "all") then
        print(("---- %s @ %d"):format(name, width))
        for _, l in ipairs(lines) do print(line_text(l)) end
      end
    end
  end
  return rt
end

do
  local rt = new({ id = "resize", view = { card = "Weekly", children = {
    { row = { { each = "[1, 2]", ["do"] = { chart = "line", values = { 1, 2 }, title = "Chart {i}" } } },
      min_item_width = 22, gap = 2 },
  } } })
  for _, w in ipairs({ 80, 36, 50, 49, 80 }) do
    local root = tree(rt, w)
    T.render(rt, root, w, {})
    local plots = find_all(root, function(n) return n.kind == "draw" end)
    local a, b = plots[1], plots[2]
    check("cards reflow at " .. w, a and b and (a._y == b._y) == (w >= 50))
    check("both plots fit the card at " .. w, a and b and a._x + a.width <= w - 2 and b._x + b.width <= w - 2)
  end
  rt = new({ id = "capped", view = { row = { { col = { "Left" } }, { col = { "Right" } } },
    max_width = "50%", min_item_width = 16, gap = 2 } })
  for _, w in ipairs({ 80, 60, 80 }) do
    local root = tree(rt, w)
    T.render(rt, root, w, {})
    local cards = root.children[1].children
    check("capped row reflows at " .. w, (cards[1]._y == cards[2]._y) == (w == 80))
  end
  rt = new(demos.dashboard)
  local root = tree(rt, 47)
  local lines = T.render(rt, root, 47, {})
  check("three stats share one sidebar row", line_text(lines[3]):match("CPU.*Memory.*Requests"))
  local plot = find_all(root, function(n) return n.native and n.native.kind == "line" end)[1]
  check("grid stays clear of axis labels", not line_text(lines[plot._y + plot.height]):find("[\128-\255]"))
end

do
  local rt = new({ id = "signed", view = { chart = "area", stacked = true, min = -10, max = 10, height = 10,
    series = { { values = { 6, 6 } }, { values = { -4, -4 } }, { values = { 2, 2 } } } } })
  local plot = find_all(tree(rt), function(n) return n.kind == "draw" end)[1]
  local bands = {}
  for _, s in ipairs(plot.shapes) do
    if s.shape == "poly" then bands[#bands + 1] = s.points end
  end
  check("negative area starts at zero and extends below it", bands[2][4][2] == 5 and bands[2][1][2] > 5)
  check("positive area resumes above the earlier gain", bands[3][4][2] == bands[1][1][2] and bands[3][1][2] < bands[1][1][2])
end

local names = {}
for k in pairs(demos) do names[#names + 1] = k end
table.sort(names)

for _, name in ipairs(names) do
  local spec = demos[name]
  check("demo " .. name .. " has id and title", type(spec.id) == "string" and type(spec.title) == "string")
  expand_ok("demo:" .. name, spec)
end

for _, want in ipairs({ "gallery", "dashboard", "todo", "search", "clock", "form", "composer", "v1" }) do
  check("demo " .. want .. " exists", demos[want] ~= nil)
end

check("stdlib load has no error", X.stdlib_error == nil, X.stdlib_error)

local comps = {}
for k in pairs(X.components) do comps[#comps + 1] = k end
table.sort(comps)

local samples = {
  text = { text = "hi" },
  heading = { heading = "Title" },
  markdown = { markdown = "**b** `c`" },
  code = { code = "x = 1", lang = "lua" },
  image = { image = "/tmp/none.png", alt = "pic" },
  divider = { divider = true },
  badge = { badge = "new" },
  kbd = { kbd = "Ctrl+S" },
  tags = { tags = { "a", "b" } },
  card = { card = "T", children = { { text = "x" } } },
  row = { row = { { text = "a" }, { text = "b" } } },
  column = { type = "column", blocks = { { text = "a" }, { text = "b" } } },
  link = { link = "docs", href = "https://x.y" },
  button = { button = "Go", primary = true },
  alert = { alert = "careful", tone = "warning" },
  empty = { empty = "none" },
  spinner = { spinner = "wait" },
  list = { list = { "a", "b" } },
  kv = { kv = { { label = "a", value = 1 } } },
  sparkline = { sparkline = { 1, 3, 2, 5 } },
  stat = { stat = "Users", value = 10, delta = 2, trend = { 1, 2, 3 } },
  stats = { stats = { { label = "a", value = 1 }, { label = "b", value = 2 } } },
  timeline = { timeline = { { time = "1", title = "a" } } },
  steps = { steps = { "a", "b" }, current = 1 },
  progress = { progress = 40, label = "p" },
  gauge = { gauge = 40, label = "g" },
  chart = { chart = "bar", series = { { name = "s", values = { 1, 2, 3 } } } },
  heatmap = { heatmap = { { 1, 2 }, { 3, 4 } } },
  toggle = { use = "toggle", bind = "t", label = "t" },
  checkbox = { use = "checkbox", bind = "c", label = "c" },
  choice = { use = "choice", bind = "p", options = { "a", "b" } },
  slider = { use = "slider", bind = "v" },
  number = { use = "number", bind = "n" },
  input = { input = "s" },
  date = { use = "date", bind = "d" },
  table = { table = { { 1, 2 }, { 3, 4 } }, columns = { "a", "b" } },
  tabs = { tabs = { { label = "a", blocks = { { text = "x" } } }, { label = "b" } } },
  tree = { tree = { { label = "a", items = { { label = "b" } } } } },
  log = { log = { "l1", "l2" } },
  flow = { use = "flow", nodes = { { id = "a", label = "A" }, { id = "b", label = "B" } }, edges = { { from = "a", to = "b" } } },
}

for _, name in ipairs(comps) do
  local node = samples[name]
  check("component " .. name .. " has a sample", node ~= nil)
  if node then
    expand_ok("component:" .. name, { id = "c_" .. name, state = { t = true, c = false, p = "a", v = 5, n = 1, s = "", d = "2026-12-16" }, view = { node } })
  end
end

do
  local rt = new({ id = "own", view = { { chart = "line", title = "L", height = 9, width = 40, series = { { name = "a", values = { 1, 2 } } } } } })
  local root = tree(rt)
  local outer = root.children and root.children[1] or root
  check("chart height and width stay on its drawing, not its column", outer.height == nil and outer.width == nil, outer)
  local draws = find_all(root, function(n) return n.kind == "draw" end)
  check("chart drawing keeps its size", draws[1] and draws[1].height == 10 and draws[1].width == 40, draws[1])
end

do
  local rt = new(copy(demos.todo))
  rt:set("draft", "buy milk")
  local add = with_text(tree(rt), "Add", true)[1]
  check("todo add button is clickable", add ~= nil)
  if not add then add = { on_click = function() end } end
  add.on_click({})
  check("todo add pushes the draft", #rt:get("items") == 4 and rt:get("items")[4].text == "buy milk")
  check("todo add clears the draft", rt:get("draft") == "")
  check("todo open count updates", rt:computed("open") == 2)
  local box = with_text(tree(rt), "\u{2610}", true)
  check("todo has open checkboxes", #box == 2)
  if box[1] then box[1].on_click({}) end
  check("todo checkbox toggles the item", rt:get("items")[3].done == true and rt:computed("open") == 1)
  rt:set("mode", "Open")
  check("todo filter Open shows 1", #rt:computed("shown") == 1)
  rt:set("mode", "Done")
  check("todo filter Done shows 3", #rt:computed("shown") == 3)
  local xs = with_text(tree(rt), "\u{2715}", true)
  if xs[1] then xs[1].on_click({}) end
  check("todo remove drops the first item", #rt:get("items") == 3 and rt:get("items")[1].text == "Write the stdlib")
  rt:set("mode", "All")
  rt:set("items", {})
  local errs = errors_in(tree(rt))
  check("todo empty list shows the empty state", #errs == 0 and #with_text(tree(rt), "Nothing to show") > 0)
end

do
  local rt = new(copy(demos.dashboard))
  for _ = 1, 30 do rt:run(demos.dashboard.sources.tick["do"], {}) end
  check("dashboard timer keeps 24 cpu samples", #rt:get("cpu") == 24)
  check("dashboard timer keeps 12 request samples", #rt:get("req") == 12)
  check("dashboard timer counts ticks", rt:get("ticks") == 30)
  local ok = true
  for _, v in ipairs(rt:get("cpu")) do ok = ok and type(v) == "number" and v >= 5 and v <= 95 end
  check("dashboard cpu stays within 5..95", ok)
  check("dashboard still expands after ticks", #errors_in(tree(rt)) == 0)
end

do
  local rt = new(copy(demos.clock))
  rt:set("t", 1760000000000 + 5 * 3600000 + 17 * 60000 + 42000)
  local draws = find_all(tree(rt), function(n) return n.kind == "draw" end)
  check("clock has a draw node", #draws == 1)
  local good = #draws == 1
  for _, s in ipairs(draws[1] and draws[1].shapes or {}) do
    if s.shape == "line" then good = good and type(s.x2) == "number" and type(s.y2) == "number" end
  end
  check("clock hands resolve to numbers", good)
  local a = rt:computed("ss")
  rt:set("t", rt:get("t") + 1000)
  check("clock second hand advances", rt:computed("ss") == (a + 1) % 60)
end

do
  local rt = new(copy(demos.search))
  check("search parses ls rows", #rt:computed("rows") == 4)
  check("search row has perms, size and name", rt:computed("rows")[3][3] == "notes.txt" and rt:computed("rows")[3][2] == 120)
  check("search keeps names with spaces", rt:computed("rows")[4][3] == "run me.sh")
end

do
  local rt, h = new(copy(demos.form))
  local submit = with_text(tree(rt), "Submit", true)[1]
  check("form has a submit button", submit ~= nil)
  if submit then submit.on_click({}) end
  check("form blocks send when invalid", #h.sent == 0 and rt:get("sent") ~= true)
  rt:set("name", "Ada")
  rt:set("email", "ada@example.com")
  submit = with_text(tree(rt), "Submit", true)[1]
  if submit then submit.on_click({}) end
  check("form sends when valid", #h.sent == 1 and h.sent[1]:find("Ada", 1, true) ~= nil)
  check("form shows the thanks alert", #with_text(tree(rt), "\u{2714} Thanks Ada, we will write to ada@example.com.") == 1)
end

do
  local rt = new(copy(demos.composer))
  local add = with_text(tree(rt), "Add person", true)[1]
  if add then add.on_click({}) end
  check("composer add person grows the list", #rt:get("people") == 4)
  check("composer shows the new person", #with_text(tree(rt), "P4") == 1)
  check("composer shows the avatar letter", #with_text(tree(rt), "A") >= 1)
  rt:set("compact", true)
  check("composer compact hides roles", #with_text(tree(rt), "engineer") == 0)
end

do
  local rt = new(copy(demos.v1))
  check("v1 tab key reaches the tabs", rt:get("tab") == 1 and #with_text(tree(rt), "Overview") >= 1)
  rt:set("tab", 5)
  local root = tree(rt)
  local names = find_all(root, function(n) return n.kind == "input" end)
  check("v1 form tab has two inputs bound to key", #names == 2 and names[1].bind == "name")
  check("v1 when hides text without name", #with_text(root, "Hello, !") == 0)
  rt:set("name", "Ann")
  check("v1 when shows text with name", #with_text(tree(rt), "Hello, Ann!") == 1)
  local plus = with_text(tree(rt), "+", true)
  local btn = plus[#plus]
  if btn then btn.on_click({}) end
  check("v1 button action runs", rt:get("count") == 1)
  local tog = find_all(tree(rt), function(n) return n.on_click ~= nil and node_text(n):find("Email me", 1, true) ~= nil end)
  if tog[1] then tog[1].on_click({}) end
  check("v1 toggle key flips state", rt:get("notify") == false)
end

local function press_in(rt, text)
  local list = find_all(tree(rt), function(n)
    return n.on_click ~= nil and node_text(n):find(text, 1, true) ~= nil
  end)
  local n = list[#list]
  if n then n.on_click({ x = 0, y = 0, w = 1, h = 1, fx = 0.5, fy = 0.5 }) end
  return n ~= nil
end

local function press(rt, text, which)
  local list = with_text(tree(rt), text, true)
  local n = list[which or 1]
  if n then n.on_click({ x = 0, y = 0, w = 1, h = 1, fx = 0.5, fy = 0.5 }) end
  return n ~= nil
end

do
  local state = { t = true, c = false, p = "a", v = 50, n = 1, d = "2026-12-16", multi = { "a" } }
  local function fresh(node) return new({ id = "i", state = copy(state), view = { node } }) end

  local disabled = fresh({ button = "Buy", disabled = true, on_click = { add = { n = 1 } } })
  check("a disabled button cannot be activated", not press(disabled, "Buy") and disabled:get("n") == 1)

  local rt = fresh({ use = "toggle", bind = "t", label = "Tog" })
  local node = find_all(tree(rt), function(n) return n.on_click ~= nil end)[1]
  check("toggle is clickable", node ~= nil)
  if node then node.on_click({}) end
  check("toggle flips its bind", rt:get("t") == false)

  rt = fresh({ use = "checkbox", bind = "c", label = "Chk" })
  node = find_all(tree(rt), function(n) return n.on_click ~= nil end)[1]
  if node then node.on_click({}) end
  check("checkbox flips its bind", rt:get("c") == true)

  local changed = 0
  rt = fresh({ use = "choice", bind = "p", options = { "a", "b", "c" }, on_change = { add = { n = 10 } } })
  check("choice option is clickable", press_in(rt, "b"))
  check("choice sets its bind", rt:get("p") == "b")
  check("choice runs the caller on_change", rt:get("n") == 11)

  rt = fresh({ use = "choice", bind = "multi", options = { "a", "b" }, multiple = true })
  press_in(rt, "b")
  local multi = rt:get("multi")
  check("multi choice adds an option", type(multi) == "table" and #multi == 2)
  press_in(rt, "a")
  check("multi choice removes an option", #rt:get("multi") == 1 and rt:get("multi")[1] == "b")

  rt = fresh({ use = "number", bind = "n", min = 0, max = 3 })
  press(rt, "+")
  press(rt, "+")
  press(rt, "+")
  check("number stepper clamps to max", rt:get("n") == 3)
  press(rt, "\u{2212}")
  check("number stepper decrements", rt:get("n") == 2)

  rt = fresh({ use = "slider", bind = "v", min = 0, max = 100, step = 5 })
  local sl = find_all(tree(rt), function(n) return n.on_key ~= nil end)[1]
  check("slider has keys", sl ~= nil and sl.on_key.left ~= nil and sl.on_key.right ~= nil)
  if sl then sl.on_key.right({}) end
  check("slider right increases by step", rt:get("v") == 55)
  sl = find_all(tree(rt), function(n) return n.on_key ~= nil end)[1]
  if sl then sl.on_key.left({}) sl = find_all(tree(rt), function(n) return n.on_key ~= nil end)[1] sl.on_key.left({}) end
  check("slider left decreases by step", rt:get("v") == 45)
  local clickable = find_all(tree(rt), function(n) return n.on_click ~= nil end)[1]
  if clickable then clickable.on_click({ x = 5, y = 0, w = 10, h = 1, fx = 1, fy = 0.5 }) end
  check("slider click at the right edge gives max", rt:get("v") == 100)

  rt = fresh({ use = "date", bind = "d" })
  check("date day is clickable", press(rt, "20"))
  check("date click sets the iso day", rt:get("d") == "2026-12-20")

  rt = fresh({ table = { { "b", 2 }, { "a", 9 }, { "c", 5 } }, columns = { "name", "n" } })
  local function first_cell(root)
    local rows = find_all(root, function(n) return node_text(n) == "a" or node_text(n) == "b" or node_text(n) == "c" end)
    return rows[1] and node_text(rows[1])
  end
  local before = first_cell(tree(rt))
  local headers = find_all(tree(rt), function(n) return n.on_click ~= nil and node_text(n):find("name", 1, true) ~= nil end)
  check("table header is clickable", #headers >= 1)
  if headers[1] then headers[1].on_click({}) end
  local after_asc = first_cell(tree(rt))
  headers = find_all(tree(rt), function(n) return n.on_click ~= nil and node_text(n):find("name", 1, true) ~= nil end)
  if headers[1] then headers[1].on_click({}) end
  local after_desc = first_cell(tree(rt))
  check("table sorts ascending then descending", after_asc == "a" and after_desc == "c", tostring(before) .. "," .. tostring(after_asc) .. "," .. tostring(after_desc))

  rt = fresh({ table = { { 2, "a" }, { 10, "b" }, { "15ms", "c" } }, columns = { "score", "name" } })
  press_in(rt, "score")
  check("mixed scores sort numbers before text", first_cell(tree(rt)) == "a")
  press_in(rt, "score")
  check("descending mixed scores put text first", first_cell(tree(rt)) == "c")

  rt = fresh({ table = true, rows = { { "a", 1 }, { "b", 2 } }, columns = { "name", "n" } })
  check("table = true shows the rows prop", first_cell(tree(rt)) == "a" and #with_text(tree(rt), "No rows") == 0)

  rt = fresh({ tabs = { { label = "One", blocks = { { text = "first body" } } }, { label = "Two", blocks = { { text = "second body" } } } } })
  check("tabs show the first body", #with_text(tree(rt), "first body") == 1 and #with_text(tree(rt), "second body") == 0)
  press(rt, "Two")
  check("tabs switch bodies on click", #with_text(tree(rt), "second body") == 1 and #with_text(tree(rt), "first body") == 0)

  rt = fresh({ tree = { { label = "root", items = { { label = "leaf" } } } } })
  local had = #find_all(tree(rt), function(n) return node_text(n):find("leaf", 1, true) ~= nil end)
  local toggled = find_all(tree(rt), function(n) return n.on_click ~= nil and node_text(n):find("root", 1, true) ~= nil end)[1]
  if toggled then toggled.on_click({}) end
  local now = #find_all(tree(rt), function(n) return node_text(n):find("leaf", 1, true) ~= nil end)
  check("tree toggles its children on click", had ~= now, had .. " vs " .. now)
end

print(("%d checks, %d failed"):format(total, failures))
if failures > 0 then os.exit(1) end
