local P = require("canvas.patch")

local A = {}
local PANEL = "canvas"
local HISTORY_NAMES = { "canvas2", "canvas" }
local MOVES = {
  { place = "chat", label = "[inline]", text = "Inline" },
  { place = "popup", label = "[popup]", text = "Pop out" },
  { place = "panel", label = "[sidebar]", text = "Sidebar" },
}
local WORDS = { chat = "chat", inline = "chat", popup = "popup", panel = "panel", sidebar = "panel" }

local frontend = "tui"
local panel_key
local popup = { id = nil, key = nil, top = 0, rows = 1 }
local canvases = {}
local saved = {}
local chat_off = {}
local global_cache
local syncing = {}
local resolved = {}
local fetching = {}
local checks = {}
local HOST = {}

bone.hl.set("CanvasTitle", { link = "Accent", bold = true, default = true })

local function gui() return frontend == "gui" end
local function tui_mod() return require("canvas.tui") end
local function gui_mod() return require("canvas.gui") end
local function spec_mod() return require("canvas.spec") end
local function expand_mod() return require("canvas.expand") end
local function runtime_mod() return require("canvas.runtime") end
local function style_mod() return require("canvas.style") end

local function cell_w()
  local ok, w = pcall(function() return style_mod().CELL_W end)
  return ok and tonumber(w) or 8
end

local function tone_group(tone)
  local ok, g = pcall(function() return style_mod().group(tone or "dim") end)
  return ok and g or "Dim"
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function invalidate()
  if gui() and bone.gui and bone.gui.invalidate then pcall(bone.gui.invalidate) end
end

local function session_id()
  local s = bone.chat.session()
  return s and s.session_id or ""
end

local function cwd()
  local s = bone.chat.session()
  return s and s.cwd or nil
end

local function where(place)
  if place == "panel" then return "sidebar" end
  if place == "popup" then return "popup" end
  return "chat"
end

local function new_cv(key, session, id)
  return {
    key = key, session = session, id = id, title = id, place = "chat", order = 0,
    ui = { chat = {}, panel = {}, popup = {} }, frames = {}, applied = {},
  }
end

local function inline_ok(cv)
  return cv.index ~= nil and not cv.ephemeral
end

local function waiting(cv)
  return cv.wait and cv.call_id ~= nil and not cv.submitted and not cv.ephemeral
end

local function moves(cv, here)
  local out = {}
  for _, m in ipairs(MOVES) do
    if m.place ~= here and (m.place ~= "chat" or inline_ok(cv)) then out[#out + 1] = m end
  end
  return out
end

local function visible(cv)
  if cv.stopped or not cv.rt then return false end
  if panel_key == cv.key or popup.key == cv.key then return true end
  return cv.place == "chat" and not cv.ephemeral and cv.index ~= nil and cv.session == session_id()
end

local function sync_running()
  for _, cv in pairs(canvases) do
    if cv.rt then
      local want = visible(cv)
      if want and not cv.rt_running then
        cv.rt_running = true
        pcall(function() cv.rt:start() end)
      elseif not want and cv.rt_running then
        cv.rt_running = nil
        pcall(function() cv.rt:stop() end)
      end
    end
  end
end

local function changed(cv)
  if cv.index and cv.session == session_id() and not cv.ephemeral then pcall(bone.chat.redraw, cv.index) end
  invalidate()
end

local function flash(cv, text, tone)
  if not cv.rt then return end
  cv.rt:say(text, tone or "success")
  changed(cv)
end

local function of(rt)
  local cv = rt.key and canvases[rt.key]
  if cv and cv.rt == rt then return cv end
  for _, c in pairs(canvases) do
    if c.rt == rt then return c end
  end
end

local function schedule_sync(cv)
  if cv.ephemeral or not cv.call_id or syncing[cv.key] then return end
  syncing[cv.key] = true
  bone.defer(300, function()
    syncing[cv.key] = nil
    if not cv.rt or not cv.call_id then return end
    local encoded = bone.json.encode(cv.rt.state)
    if encoded == cv.synced then return end
    cv.synced = encoded
    bone.rpc.call("canvas.sync", { key = cv.key, call = cv.last_call or cv.call_id, state = cv.rt.state }, function() end)
  end)
end

function HOST.changed(rt)
  local cv = of(rt)
  if not cv then return end
  changed(cv)
  schedule_sync(cv)
end

function HOST.send(rt, text, with_state)
  local cv = of(rt)
  if not cv then return end
  if waiting(cv) then return HOST.submit(rt, text, text) end
  if cv.ephemeral then return flash(cv, "✓ " .. text) end
  local body = ("[canvas %s] %s"):format(cv.id, text)
  if with_state ~= false and next(cv.rt.state) ~= nil then
    body = body .. "\nstate: " .. bone.json.encode(cv.rt.state)
  end
  flash(cv, "✓ sent to bone")
  bone.request("queue/add", { session_id = cv.session, text = body }, function(_, err)
    if err then
      flash(cv, "could not send", "error")
      bone.notify("canvas: could not send (" .. tostring(err) .. ")", "error")
    end
  end)
end

function HOST.submit(rt, label, text)
  local cv = of(rt)
  if not cv then return end
  if not waiting(cv) then return HOST.send(rt, text, true) end
  cv.submitted = true
  bone.rpc.call("canvas.submit", { call_id = cv.call_id, key = cv.key, action = label, message = text, state = cv.rt.state }, function(_, err)
    if err then
      cv.submitted = nil
      bone.notify("canvas: could not submit (" .. tostring(err) .. ")", "error")
    end
    changed(cv)
  end)
  flash(cv, "✓ sent")
end

local function os_name()
  local ok, info = pcall(bone.api_info)
  return ok and type(info) == "table" and info.os or "linux"
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

function HOST.open(path)
  local target = tostring(path or "")
  if target == "" then return end
  if target:sub(1, 2) == "~/" then
    target = (os.getenv("HOME") or "~") .. target:sub(2)
  end
  local system = os_name()
  local cmd
  if system == "windows" then
    cmd = "Start-Process '" .. target:gsub("'", "''") .. "'"
  elseif system == "macos" then
    cmd = "open " .. shell_quote(target)
  else
    cmd = "command -v xdg-open >/dev/null && (setsid xdg-open " .. shell_quote(target) .. " >/dev/null 2>&1 &)"
  end
  local name = target:match("[^/\\]+/?$") or target
  bone.system(cmd, { timeout = 10000 }, function(res, err)
    if err or not res or (res.code and res.code ~= 0) then bone.notify("canvas: could not open " .. name, "error") end
  end)
end

function HOST.copy(text)
  if pcall(bone.clipboard.copy, tostring(text or "")) then
    bone.notify("copied")
  else
    bone.notify("canvas: could not copy", "error")
  end
end

function HOST.notify(text, level)
  bone.notify(tostring(text), level)
end

function HOST.close(rt)
  local cv = of(rt)
  if not cv then return end
  if popup.key == cv.key then A.close_popup() end
  if panel_key == cv.key then A.close_panel() end
end

function HOST.move(rt, place)
  local cv = of(rt)
  if cv then A.move(cv, place) end
end

function HOST.focus(rt, id)
  rt.focus_request = tostring(id)
  rt:changed()
end

function HOST.cwd()
  return cwd()
end

function HOST.emit(rt, event, data)
  for _, cv in pairs(canvases) do
    local acts = cv.rt and cv.rt_running and cv.rt.spec and cv.rt.spec.on and cv.rt.spec.on[event]
    if acts then pcall(function() cv.rt:run(acts, nil, { data = data }) end) end
  end
end

function HOST.global_get()
  return global_cache or {}
end

function HOST.global_set(path, value)
  path = (tostring(path):gsub("^global%.", ""))
  global_cache = global_cache or {}
  P.set(global_cache, path, P.copy(value))
  bone.rpc.call("canvas.global", { op = "set", path = path, value = value }, function(_, err)
    if err then bone.notify("canvas: could not save global " .. path .. " (" .. tostring(err) .. ")", "error") end
  end)
  for _, cv in pairs(canvases) do changed(cv) end
end

local function start_runtime(cv, spec, state)
  if cv.rt then
    local old = cv.rt
    if cv.rt_running then pcall(function() old:stop() end) end
    pcall(function() old:dispose() end)
  end
  cv.rt, cv.rt_running, cv.error, cv.synced = nil, nil, nil, nil
  local copy = P.copy(spec)
  copy.state = state
  local ok, rt = pcall(function()
    return runtime_mod().new(copy, HOST, { key = cv.key, id = cv.id, title = cv.title, place = cv.place, state = state })
  end)
  if ok then cv.rt = rt else cv.error = tostring(rt) end
end

local function emit_item(item, key, a)
  local cv = canvases[key]
  if not cv or not item.done or cv.applied[item.id] then return cv end
  cv.applied[item.id] = true
  local acts = cv.rt and cv.rt.spec and cv.rt.spec.on and cv.rt.spec.on[a.emit]
  if acts then pcall(function() cv.rt:run(acts, nil, { data = a.data }) end) end
  return cv
end

local function patch_item(item, key, a)
  local cv = canvases[key]
  if not cv or not item.done or cv.applied[item.id] or (item.index or 0) < cv.order then return cv end
  cv.applied[item.id] = true
  cv.last_call = item.id
  if type(a.title) == "string" then
    cv.title = a.title
    if cv.rt then cv.rt.title = a.title end
  end
  if cv.rt then
    pcall(function() cv.rt:patch({ state = a.state, append = a.append, keep = a.keep }) end)
  end
  return cv
end

local function show_item(item, key, session, a)
  local cv = canvases[key]
  local n = item.index or 0
  if cv and cv.call_id == item.id then
    cv.index = item.index or cv.index
    return cv, true
  end
  if cv and n < cv.order then return cv, false end
  cv = cv or new_cv(key, session, a.id)
  canvases[key] = cv
  cv.id, cv.session = a.id, session
  cv.call_id, cv.order, cv.index, cv.last_call = item.id, n, item.index, item.id
  cv.wait = a.wait == true
  cv.place = a.place or "chat"
  cv.title = type(a.title) == "string" and a.title or a.id
  cv.applied = { [item.id] = true }
  cv.shown, cv.submitted, cv.stopped, cv.synced = nil, nil, nil, nil
  local state = P.copy(type(a.state) == "table" and a.state or {})
  local s = saved[key]
  if s and s.known[item.id] then
    state = P.copy(s.state)
    for id in pairs(s.known) do cv.applied[id] = true end
    cv.last_call = s.last or item.id
  end
  start_runtime(cv, a, state)
  return cv, true
end

local on_call

local function open_item(item, key, session, a)
  local spec = resolved[item.id]
  if spec then return show_item(item, key, session, spec) end
  if not fetching[item.id] then
    fetching[item.id] = true
    bone.rpc.call("canvas.apps", { op = "get", name = a.app }, function(res, err)
      fetching[item.id] = nil
      if err or type(res) ~= "table" or type(res.spec) ~= "table" then return end
      local opened = spec_mod().open(res.spec, a)
      if spec_mod().check(opened) then return end
      resolved[item.id] = opened
      on_call(item.id)
    end)
  end
  return nil, false
end

local function observe(item, session)
  local a = item.arguments
  if type(a) ~= "table" or item.is_error then return nil, false end
  local id = a.id or a.app
  if type(id) ~= "string" then return nil, false end
  session = session or session_id()
  local key = session .. "|" .. id
  if a.emit ~= nil then return emit_item(item, key, a), false end
  if a.read then return canvases[key], false end
  if P.is_patch(a) then return patch_item(item, key, a), false end
  if type(a.app) == "string" then return open_item(item, key, session, a) end
  if a.view == nil and type(a.blocks) == "table" then
    a = { id = a.id, title = a.title, place = a.place, state = a.state, view = a.blocks }
  end
  if type(a.view) ~= "table" or spec_mod().check(a) then return nil, false end
  return show_item(item, key, session, a)
end

local function apply_saved(entries)
  for key, e in pairs(type(entries) == "table" and entries or {}) do
    if type(e) == "table" then
      local known, calls = {}, type(e.calls) == "table" and e.calls or {}
      for _, id in ipairs(calls) do known[id] = true end
      saved[key] = { state = type(e.state) == "table" and e.state or {}, known = known, last = calls[#calls] }
      local cv = canvases[key]
      if cv and cv.rt and cv.call_id and known[cv.call_id] and not cv.restored then
        cv.restored = true
        for id in pairs(known) do cv.applied[id] = true end
        cv.last_call = calls[#calls] or cv.last_call
        for k, v in pairs(saved[key].state) do cv.rt:set(k, P.copy(v)) end
      end
    end
  end
end

local function load_saved()
  local session = session_id()
  if session == "" or not (bone.rpc and bone.rpc.call) then return end
  pcall(bone.rpc.call, "canvas.load", { session = session }, function(res)
    if type(res) == "table" then apply_saved(res.canvases) end
  end)
end

local function load_global()
  if not (bone.rpc and bone.rpc.call) then return end
  pcall(bone.rpc.call, "canvas.global", { op = "get" }, function(res)
    if type(res) == "table" then
      global_cache = res
      for _, cv in pairs(canvases) do changed(cv) end
    end
  end)
end

local function scan()
  local session = session_id()
  for _, name in ipairs(HISTORY_NAMES) do
    local ok, items = pcall(bone.chat.items, { kind = "tool", name = name })
    if ok then
      for _, it in ipairs(items or {}) do observe(it, session) end
    end
  end
end

local function find_item(call_id)
  local ok, items = pcall(bone.chat.items, { kind = "tool", name = "canvas", last = 50 })
  if not ok then return nil end
  for _, it in ipairs(items or {}) do
    if it.id == call_id then return it end
  end
end

local function latest_canvas()
  local best
  local session = session_id()
  for _, cv in pairs(canvases) do
    if cv.session == session and cv.call_id and (not best or cv.order > best.order) then best = cv end
  end
  return best
end

local function stop_canvas(cv)
  cv.stopped = true
  sync_running()
  changed(cv)
end

local function link(label, fn)
  return { text = label, hl = "Dim", size = 12, padding = { 2, 6 }, radius = 6, on_click = fn, cursor = "pointer" }
end

local function message(cv, width)
  if not cv.rt then return bone.text.truncate("! canvas: " .. tostring(cv.error or "no runtime"), width), "ErrorMsg" end
  local rt = cv.rt
  if rt.flash and bone.now() < (rt.flash["until"] or 0) then
    return bone.text.truncate(tostring(rt.flash.text or ""), width), tone_group(rt.flash.tone)
  end
  for _, e in pairs(rt.errors or {}) do
    local msg = type(e) == "table" and (e.message or e.text) or e
    return bone.text.truncate("! " .. tostring(msg), width), "ErrorMsg"
  end
end

local function message_node(cv)
  local text, group = message(cv, 200)
  if not text then return nil end
  return { text = text, hl = group, wrap = true }
end

local function body_gui(cv, px, place)
  if not cv.rt then return { text = "canvas: " .. tostring(cv.error or "no runtime"), hl = "ErrorMsg" } end
  local ok, node = pcall(function()
    local cells = math.max(1, math.floor(px / cell_w()))
    local root = expand_mod().tree(cv.rt, { width = cells })
    return gui_mod().render(cv.rt, root, px, cv.ui[place])
  end)
  if ok then return node end
  return { text = "canvas: " .. tostring(node), hl = "ErrorMsg" }
end

local function controls_node(cv, place)
  local row = { direction = "row", align = "center", gap = 8, padding = { 2, 4 } }
  row[#row + 1] = { text = "◆", hl = "CanvasTitle", size = 13 }
  row[#row + 1] = { text = cv.title, bold = true, size = 13, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }
  if cv.rt and cv.rt.live then
    row[#row + 1] = { text = "● live", hl = "Success" }
    row[#row + 1] = link("stop", function() stop_canvas(cv) end)
  end
  for _, m in ipairs(moves(cv, place)) do
    row[#row + 1] = link(m.text, function() A.move(cv, m.place) end)
  end
  if place == "panel" then row[#row + 1] = link("×", A.close_panel) end
  if place == "popup" then row[#row + 1] = link("×", A.close_popup) end
  return row
end

local function card_px(id)
  local ok, r = pcall(bone.gui.rect, id)
  local w = ok and type(r) == "table" and tonumber(r.w)
  return w and w > 0 and w or nil
end

local function recheck(cv, id, used)
  if checks[id] then return end
  checks[id] = true
  bone.defer(80, function()
    checks[id] = nil
    local now = card_px(id)
    if now and math.abs(now - used) > 8 and cv.index then pcall(bone.chat.redraw, cv.index) end
  end)
end

local function gui_card(item, ctx, cv, latest)
  local node = { direction = "column", gap = 12, padding = { 12, 14 }, margin = { 4, 0 }, radius = 14, border = 1,
    border_color = "PromptBorder", bg = "Panel" }
  if not latest then
    node[#node + 1] = { direction = "row", align = "center", gap = 8,
      { text = "◆", hl = "CanvasTitle" }, { text = cv.title, bold = true }, { text = "updated below", hl = "Dim" } }
    node.padding = { 6, 14 }
    return { node = node, fold = false }
  end
  if cv.place ~= "chat" then
    node[#node + 1] = { direction = "row", align = "center", gap = 8,
      { text = "◆", hl = "CanvasTitle" },
      { text = cv.title, bold = true, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
      { text = "in the " .. where(cv.place), hl = "Dim" },
      link("Open", function() A.show(cv) end),
      link("Inline", function() A.move(cv, "chat") end) }
    node.padding = { 6, 14 }
    return { node = node, fold = false }
  end
  node[#node + 1] = controls_node(cv, "chat")
  local msg = message_node(cv)
  if msg then node[#node + 1] = msg end
  local id = "canvas-card:" .. tostring(item.key or cv.key)
  node.id = id
  node.transition = { duration = 220, easing = "ease-out", enter = { dx = 0, dy = 6 } }
  local px = card_px(id) or math.max((ctx.width or 80) * 7.5, 260)
  node[#node + 1] = body_gui(cv, px - 30, "chat")
  recheck(cv, id, px)
  return { node = node, fold = false }
end

local function builder()
  return { spans = {}, col = 0, buttons = {} }
end

local function add(b, text, group)
  b.spans[#b.spans + 1] = { text, group }
  b.col = b.col + bone.text.width(text)
end

local function button(b, text, group, press)
  local from = b.col + 1
  add(b, text, group)
  b.buttons[#b.buttons + 1] = { from = from, to = b.col, press = press }
end

local function controls(cv, place)
  local b = builder()
  if cv.rt and cv.rt.live then
    add(b, "● live ", "Success")
    button(b, "[stop] ", "Dim", function() stop_canvas(cv) end)
  end
  if cv.rt and cv.rt.busy and next(cv.rt.busy) ~= nil then add(b, "working ", "Dim") end
  for _, m in ipairs(moves(cv, place)) do
    button(b, m.label .. " ", "Dim", function() A.move(cv, m.place) end)
  end
  if place == "panel" then button(b, "[close]", "Dim", A.close_panel) end
  return b
end

local function body_rows(cv, width, place, focused)
  if not cv.rt then return { { { "canvas: " .. tostring(cv.error or "no runtime"), "ErrorMsg" } } } end
  local ui = cv.ui[place]
  ui.focused = focused
  local ok, lines = pcall(function()
    local root = expand_mod().tree(cv.rt, { width = width })
    return tui_mod().render(cv.rt, root, width, ui)
  end)
  if ok then return lines or {} end
  return { { { "canvas: " .. tostring(lines), "ErrorMsg" } } }
end

local function frame(cv, place, width, focused)
  local rows, buttons = {}, {}
  local function row(spans, bs)
    rows[#rows + 1] = spans
    for _, b in ipairs(bs or {}) do
      b.line = #rows
      buttons[#buttons + 1] = b
    end
  end
  local c = controls(cv, place)
  row(c.spans, c.buttons)
  local text, group = message(cv, width)
  if text then row({ { text, group } }) end
  local body_at = #rows
  for _, line in ipairs(body_rows(cv, width, place, focused)) do rows[#rows + 1] = line end
  cv.frames[place] = { buttons = buttons, body = body_at }
  return rows
end

local function hit_frame(cv, place, line, col)
  local f = cv.frames[place]
  if not f or not cv.rt then return false end
  for _, b in ipairs(f.buttons) do
    if b.line == line and col >= b.from and col <= b.to then
      b.press()
      return true
    end
  end
  if line > f.body then
    local ok, handled = pcall(function() return tui_mod().hit(cv.rt, cv.ui[place], line - f.body, col) end)
    return ok and handled or false
  end
  return false
end

local function title_spans(cv, extra)
  local spans = { { "◆ ", "CanvasTitle" }, { cv.title or cv.id, "CanvasTitle" } }
  if extra then spans[#spans + 1] = { "  " .. extra, "Dim" } end
  return spans
end

local function chat_width(ctx)
  local w = ctx.width or 80
  local ok, g = pcall(bone.ui.geometry)
  if ok and type(g) == "table" then
    for _, leaf in ipairs(g.leaves or {}) do
      if leaf.name == "chat" and tonumber(leaf.width) and leaf.width > 0 then w = math.min(w, leaf.width) end
    end
  end
  return math.max(w - 8, 10)
end

local function tui_card(item, ctx, cv, latest)
  local head = ctx.prev and 1 or 0
  if not latest then
    chat_off[item.key] = head + 1
    return { title = { title_spans(cv, "· updated below") }, lines = {}, fold = false }
  end
  if cv.place ~= "chat" then
    chat_off[item.key] = head + 1
    return { title = { title_spans(cv, "· in the " .. where(cv.place) .. " · click to open") }, lines = {}, fold = false }
  end
  local wrapped = bone.text.wrap(title_spans(cv), math.max(ctx.width or 80, 1), {
    first = { { "    ", "Normal" } }, rest = { { "    ", "Normal" } },
  })
  chat_off[item.key] = head + math.max(#wrapped, 1)
  return { title = { title_spans(cv) }, lines = frame(cv, "chat", chat_width(ctx), false), fold = false }
end

local function updated_text(item)
  local a = item.arguments or {}
  local names = {}
  for k in pairs(type(a.state) == "table" and a.state or {}) do names[#names + 1] = tostring(k) end
  for k in pairs(type(a.append) == "table" and a.append or {}) do names[#names + 1] = tostring(k) end
  table.sort(names)
  local list = table.concat(names, ", ")
  if #list > 60 then list = list:sub(1, 57) .. "…" end
  return list ~= "" and ("updated " .. list) or "updated"
end

local function note(icon, title, text)
  if gui() then
    return { node = { direction = "row", gap = 6, align = "center", padding = { 2, 4 },
      { text = icon, hl = "CanvasTitle" }, { text = title, bold = true, wrap = false },
      { text = text, hl = "Dim", grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" } }, fold = false }
  end
  return { title = { { { icon .. " ", "CanvasTitle" }, { title, "CanvasTitle" }, { "  " .. text, "Dim" } } }, lines = {}, fold = false }
end

local function view(item, ctx)
  ctx = ctx or {}
  if ctx.summary then return { summary = "showed a canvas", fold = false } end
  if item.is_error then return nil end
  local a = item.arguments
  if type(a) ~= "table" then return nil end
  local cv, latest = observe(item)
  if a.read then return note("◆", tostring(a.id), "read its values") end
  if a.emit ~= nil then return note("▶", tostring(a.id), "ran " .. tostring(a.emit)) end
  if P.is_patch(a) then return note("↻", cv and cv.title or tostring(a.id), updated_text(item)) end
  if not cv then return nil end
  if gui() then return gui_card(item, ctx, cv, latest) end
  return tui_card(item, ctx, cv, latest)
end

local function panel_render(ctx)
  local cv = canvases[panel_key or ""]
  if not cv then return { { { "no canvas", "Dim" } } } end
  local w = math.max((ctx.width or 40) - 1, 10)
  local out = frame(cv, "panel", w, ctx.focused)
  if ctx.focused then
    out[#out + 1] = {}
    out[#out + 1] = { { bone.text.truncate("↑↓ move · enter press · ←→ adjust · q close · esc back", w), "Dim" } }
  end
  return out
end

local function panel_key_fn(k)
  local cv = canvases[panel_key or ""]
  if not cv or not cv.rt then return false end
  if tui_mod().key(cv.rt, cv.ui.panel, k) then return true end
  if k == "q" then
    A.close_panel()
    return true
  end
  return false
end

local function panel_node(ctx)
  local cv = canvases[panel_key or ""]
  if not cv then return { text = "no canvas", hl = "Dim" } end
  local width = ctx and ctx.width or 400
  local node = { direction = "column", grow = 1, gap = 10, controls_node(cv, "panel") }
  local msg = message_node(cv)
  if msg then node[#node + 1] = msg end
  node[#node + 1] = { id = "canvas:panel", direction = "column", grow = 1, height = 0, min_height = 0,
    overflow = "scroll", padding = { 4, 6 }, body_gui(cv, width - 12, "panel") }
  return node
end

local function show_panel(cv)
  local switched = panel_key ~= cv.key
  panel_key = cv.key
  local spec = {
    id = PANEL, dock = "right", size = 0.4, title = not gui() and cv.title or nil, focusable = true,
    on_close = function()
      panel_key = nil
      sync_running()
    end,
  }
  if gui() then
    spec.node = panel_node
  else
    spec.render = panel_render
    spec.on_key = panel_key_fn
  end
  local p = bone.ui.panel.get(PANEL)
  if p and p:is_open() then
    if gui() then spec.title = false end
    p:update(spec)
    if switched then p:scroll("top") end
    if p:info().hidden then p:show() end
  else
    bone.ui.panel.open(spec)
  end
  sync_running()
  invalidate()
end

local function popup_lines(ctx)
  local cv = canvases[popup.key or ""]
  if not cv then return { "no canvas" } end
  local w = math.min(ctx.width or 80, 100)
  local inner = math.max(w - 4, 10)
  local all = frame(cv, "popup", inner, true)
  local rows = math.max(1, math.min(#all, (ctx.height or (#all + 4)) - 4))
  popup.rows = rows
  local ui = cv.ui.popup
  local focus = ui.focusables and ui.focusables[ui.cursor]
  if focus and focus.key ~= popup.focus then
    local first = cv.frames.popup.body + focus.line
    local last = first + math.min(focus.node._h, rows - 1) - 1
    popup.top = math.max(last - rows, math.min(popup.top, first - 2))
  end
  popup.focus = ui.focus_key
  popup.top = math.max(0, math.min(popup.top, #all - rows))
  local shown = { all[1] }
  for i = 2, rows do shown[i] = all[popup.top + i] end
  local hint = "↑↓ move · enter press · esc close"
  if rows < #all then
    hint = ("%d–%d/%d · pgup/pgdn · esc close"):format(popup.top + 1, popup.top + rows - 1, #all - 1)
  end
  if bone.text.width(hint) > inner then hint = inner >= 20 and "↑↓ move · esc close" or "esc close" end
  shown[#shown + 1] = {}
  shown[#shown + 1] = { { bone.text.truncate(hint, inner), "Dim" } }
  return bone.ui.box(shown, { title = cv.title, width = w })
end

local function popup_node(ctx)
  local cv = canvases[popup.key or ""]
  if not cv then return { text = "no canvas", hl = "Dim" } end
  local width = ctx and ctx.width or 720
  local node = { direction = "column", gap = 12, width = width, grow = 1, controls_node(cv, "popup") }
  local msg = message_node(cv)
  if msg then node[#node + 1] = msg end
  node[#node + 1] = { id = "canvas:popup", direction = "column", grow = 1, height = 0, min_height = 0,
    overflow = "scroll", padding = { 0, 6, 4, 0 }, body_gui(cv, width - 14, "popup") }
  return node
end

local function popup_key(k)
  local cv = canvases[popup.key or ""]
  if not cv then
    A.close_popup()
    return true
  end
  if not gui() then
    if tui_mod().key(cv.rt, cv.ui.popup, k) then return true end
    if k == "home" then popup.top = 0 return true end
    if k == "end" then popup.top = math.huge return true end
    local page = math.max(1, popup.rows - 1)
    if k == "pageup" or k == "wheelup" then popup.top = math.max(0, popup.top - (k == "pageup" and page or 3)) return true end
    if k == "pagedown" or k == "wheeldown" then popup.top = popup.top + (k == "pagedown" and page or 3) return true end
  end
  if k == "esc" or (k == "q" and not gui()) then
    A.close_popup()
    return true
  end
  return false
end

local function show_popup(cv)
  if popup.id and bone.ui.is_open(popup.id) and popup.key == cv.key then return end
  A.close_popup()
  popup.key, popup.top, popup.focus = cv.key, 0, nil
  local spec = {
    on_key = popup_key,
    on_close = function()
      popup.id, popup.key = nil, nil
      sync_running()
    end,
  }
  if gui() then spec.node = popup_node else spec.lines = popup_lines end
  popup.id = bone.ui.popup(spec)
  invalidate()
end

function A.close_popup()
  if popup.id and bone.ui.is_open(popup.id) then bone.ui.close(popup.id) end
  popup.id, popup.key = nil, nil
  sync_running()
end

function A.close_panel()
  panel_key = nil
  local p = bone.ui.panel.get(PANEL)
  if p then p:close() end
  sync_running()
end

function A.show(cv, place)
  place = place or cv.place
  cv.stopped = nil
  if place == "panel" then
    show_panel(cv)
  elseif place == "popup" then
    show_popup(cv)
  end
  sync_running()
  invalidate()
end

function A.move(cv, place)
  if place == "chat" and not inline_ok(cv) then return false end
  cv.place = place
  cv.stopped = nil
  if cv.rt then cv.rt.place = place end
  if place == "chat" then
    if popup.key == cv.key then A.close_popup() end
    if panel_key == cv.key then A.close_panel() end
  else
    if place == "panel" and popup.key == cv.key then A.close_popup() end
    if place == "popup" and panel_key == cv.key then A.close_panel() end
    A.show(cv, place)
  end
  changed(cv)
  sync_running()
  return true
end

local function on_mouse(ev)
  if gui() or ev.button ~= "left" or ev.action ~= "down" then return end
  if ev.popup and popup.id and ev.popup == popup.id then
    local cv = canvases[popup.key or ""]
    if not cv or not ev.popup_row then return true end
    local row = ev.popup_row - 1
    if row >= 1 and row <= popup.rows then hit_frame(cv, "popup", row == 1 and 1 or row + popup.top, (ev.popup_col or 1) - 2) end
    return true
  end
  if ev.panel == PANEL then
    local cv = canvases[panel_key or ""]
    local p = bone.ui.panel.get(PANEL)
    local info = p and p:info()
    if not (cv and info and ev.panel_line and ev.panel_line > 0 and info.col and ev.x) then return end
    if hit_frame(cv, "panel", ev.panel_line, ev.x - info.col + 1) then
      pcall(bone.ui.panel.focus, PANEL)
      return true
    end
    return
  end
  if ev.index and ev.line then
    local item = bone.chat.item(ev.index)
    if not item or item.kind ~= "tool" or (item.name ~= "canvas" and item.name ~= "canvas2") then return end
    local cv, latest = observe(item)
    if not cv or not latest then return end
    if cv.place ~= "chat" then
      A.show(cv)
      return true
    end
    local off = chat_off[item.key]
    if not off then return end
    if hit_frame(cv, "chat", ev.line - off, (ev.col or 1) - A.chat_indent) then
      changed(cv)
      return true
    end
  end
end

function on_call(call_id)
  if not call_id then return end
  bone.defer(0, function()
    local item = find_item(call_id)
    if not item then return end
    local cv, latest = observe(item)
    if cv and latest and cv.shown ~= item.id then
      cv.shown = item.id
      if cv.place ~= "chat" then A.show(cv) else changed(cv) end
    end
    sync_running()
    invalidate()
  end)
end

local function redraw_cards()
  bone.defer(60, function()
    for _, cv in pairs(canvases) do
      if cv.index and not cv.ephemeral then pcall(bone.chat.redraw, cv.index) end
    end
  end)
end

local function local_canvas(spec, name)
  local id = type(spec.id) == "string" and spec.id or name or "demo"
  local key = "local|" .. id
  local cv = canvases[key]
  if not cv then
    cv = new_cv(key, "", id)
    canvases[key] = cv
  end
  cv.ephemeral = true
  cv.id, cv.title, cv.index, cv.call_id, cv.wait = id, spec.title or id, nil, nil, false
  cv.stopped, cv.shown, cv.place = nil, nil, "popup"
  start_runtime(cv, spec, P.copy(spec.state or {}))
  return cv
end

local function list_apps()
  bone.rpc.call("canvas.apps", { op = "list" }, function(res, err)
    if err or type(res) ~= "table" then return bone.notify("canvas: could not list apps", "error") end
    local names = {}
    for _, a in ipairs(res.apps or {}) do names[#names + 1] = a.name end
    bone.notify(#names > 0 and ("canvas apps: " .. table.concat(names, ", ")) or "no saved canvas apps")
  end)
end

local function save_app(name)
  if not name then return bone.notify("canvas: name it: /canvas save <name>", "error") end
  local cv = latest_canvas()
  if not cv or not cv.rt then return bone.notify("canvas: no canvas in this chat to save", "error") end
  local spec = P.copy(cv.rt.spec)
  spec.state = P.copy(cv.rt.state)
  spec.wait = nil
  bone.rpc.call("canvas.apps", { op = "save", name = name, spec = spec }, function(_, err)
    if err then bone.notify("canvas: could not save " .. name .. " (" .. tostring(err) .. ")", "error")
    else bone.notify("canvas: saved " .. name) end
  end)
end

local function open_saved(name, place)
  if not name then return bone.notify("canvas: name the app: /canvas open <name>", "error") end
  bone.rpc.call("canvas.apps", { op = "get", name = name }, function(res, err)
    if err or type(res) ~= "table" or type(res.spec) ~= "table" then
      return bone.notify("canvas: no saved app named " .. name, "error")
    end
    A.move(local_canvas(res.spec, name), place == "panel" and "panel" or "popup")
  end)
end

local function delete_app(name)
  if not name then return bone.notify("canvas: name the app: /canvas delete <name>", "error") end
  bone.rpc.call("canvas.apps", { op = "delete", name = name }, function(_, err)
    if err then bone.notify("canvas: could not delete " .. name, "error")
    else bone.notify("canvas: deleted " .. name) end
  end)
end

local function list_canvases()
  local names = {}
  local session = session_id()
  for _, cv in pairs(canvases) do
    if cv.session == session and cv.rt then
      local at = panel_key == cv.key and "sidebar" or (popup.key == cv.key and "popup") or (cv.place == "chat" and "chat") or "closed"
      names[#names + 1] = cv.id .. " (" .. at .. (cv.rt.live and ", live" or "") .. ")"
    end
  end
  table.sort(names)
  bone.notify(#names > 0 and ("canvases: " .. table.concat(names, ", ")) or "no canvases in this chat")
end

local function command(cmd)
  local words = {}
  for w in trim(cmd and cmd.args or ""):gmatch("%S+") do words[#words + 1] = w end
  local word = words[1] or ""
  scan()
  if word == "demo" then
    local name, place = "gallery", "popup"
    for i = 2, #words do
      if WORDS[words[i]] then place = WORDS[words[i]] else name = words[i] end
    end
    local ok, demos = pcall(require, "canvas.demo")
    local spec = ok and type(demos) == "table" and demos[name]
    if not spec then return bone.notify("canvas: no demo named " .. name, "error") end
    A.move(local_canvas(spec, name), place == "panel" and "panel" or "popup")
    return
  end
  if word == "save" then return save_app(words[2]) end
  if word == "open" then return open_saved(words[2], WORDS[words[3] or ""]) end
  if word == "apps" then return list_apps() end
  if word == "delete" then return delete_app(words[2]) end
  if word == "list" then return list_canvases() end
  if word == "close" then
    A.close_popup()
    A.close_panel()
    return
  end
  if word == "stop" then
    for _, cv in pairs(canvases) do cv.stopped = true end
    sync_running()
    invalidate()
    return bone.notify("canvas: live updates stopped")
  end
  local cv, place
  if word == "" or WORDS[word] then
    cv = latest_canvas()
    place = WORDS[word]
  else
    cv = canvases[session_id() .. "|" .. word]
    if not cv or not cv.rt then return bone.notify("canvas: no canvas named " .. word .. " in this chat", "error") end
    place = WORDS[words[2] or ""]
  end
  if not cv then return bone.notify("canvas: no canvas in this chat yet (try /canvas demo)") end
  cv.stopped = nil
  if place then
    if not A.move(cv, place) then bone.notify("canvas: " .. cv.id .. " can't be shown inline", "error") end
  else
    A.show(cv, cv.place == "panel" and "panel" or "popup")
  end
end

A.chat_indent = 4

function A.start(which)
  frontend = which
  bone.ui.tool_views = bone.ui.tool_views or {}
  for _, name in ipairs(HISTORY_NAMES) do bone.ui.tool_views[name] = view end
  bone.on("mouse", on_mouse)
  if which ~= "gui" then bone.on("resize", redraw_cards) end
  bone.on("tool/started", function(ev)
    local call = ev and ev.call
    if type(call) == "table" and call.name == "canvas" then on_call(call.id) end
  end)
  bone.on("tool/finished", function(ev)
    if ev then on_call(ev.call_id or (type(ev.call) == "table" and ev.call.id)) end
  end)
  bone.on("chat/shown", function()
    local session = session_id()
    for _, cv in pairs(canvases) do
      if cv.session ~= session and not cv.ephemeral then cv.stopped = nil end
    end
    scan()
    load_saved()
    sync_running()
  end)
  bone.defer(0, function()
    load_global()
    scan()
    load_saved()
    sync_running()
  end)
  bone.cmd.create("canvas", command, {
    desc = "show the agent's canvases: [id] [inline|popup|panel], list, close, stop, demo [name] [panel|popup], save <name>, open <name>, apps, delete <name>",
    complete = function()
      return {
        { value = "list", desc = "the canvases in this chat" },
        { value = "panel", desc = "the latest canvas in the sidebar" },
        { value = "popup", desc = "the latest canvas in a popup" },
        { value = "inline", desc = "the latest canvas inline in the chat" },
        { value = "close", desc = "close the sidebar and popup" },
        { value = "stop", desc = "stop every live source" },
        { value = "demo", desc = "a sample canvas" },
        { value = "save", desc = "save the latest canvas as an app" },
        { value = "open", desc = "open a saved app" },
        { value = "apps", desc = "list saved apps" },
        { value = "delete", desc = "delete a saved app" },
      }
    end,
  })
  bone.plugin.on_shutdown(function()
    for _, cv in pairs(canvases) do
      if cv.rt_running then pcall(function() cv.rt:stop() end) end
      cv.rt_running = nil
    end
    pcall(A.close_popup)
    pcall(A.close_panel)
    if bone.ui and bone.ui.tool_views then
      for _, name in ipairs(HISTORY_NAMES) do
        if bone.ui.tool_views[name] == view then bone.ui.tool_views[name] = nil end
      end
    end
  end)
end

return A
