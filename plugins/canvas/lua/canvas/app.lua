local model = require("canvas.model")

local A = {}

local PANEL = "canvas"
local frontend = "tui"
local panel_key
local popup = { id = nil, key = nil, top = 0, rows = 1 }
local chat_off = {}
local handled = {}
local timers = {}

local function gui() return frontend == "gui" end
local function L() return require("canvas.lines") end
local function N() return require("canvas.nodes") end

local function invalidate()
  if gui() and bone.gui and bone.gui.invalidate then pcall(bone.gui.invalidate) end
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

function A.toggle_live(c)
  if c.live then
    model.stop_live(c)
    model.changed(c)
  else
    model.start_live(c, cwd())
  end
end

local function settle(c, anim)
  if not anim or timers[c.key] then return end
  timers[c.key] = true
  bone.defer(math.ceil(anim) + 40, function()
    timers[c.key] = nil
    if c.index and not c.ephemeral then pcall(bone.chat.redraw, c.index) end
    invalidate()
  end)
end

local function render_nodes(c, width, container)
  local body, anim = N().render(c, width, { container = container, toggle_live = A.toggle_live })
  settle(c, anim)
  return body
end

local function render_lines(c, width, container, focused)
  return L().render(c, width, {
    container = container, focused = focused, toggle_live = A.toggle_live,
    open = function(cv, key)
      cv.ui.popup = cv.ui.popup or {}
      cv.ui.popup.editing = key
      A.show_popup(cv)
    end,
  })
end

local function unseen(key)
  local c = key and model.canvases[key]
  if c and c.live and c.place ~= "chat" and panel_key ~= key and popup.key ~= key then
    model.stop_live(c)
  end
end

function A.close_panel()
  local key = panel_key
  local p = bone.ui.panel.get(PANEL)
  if p then p:close() end
  panel_key = nil
  unseen(key)
end

function A.close_popup()
  local key = popup.key
  if popup.id and bone.ui.is_open(popup.id) then bone.ui.close(popup.id) end
  popup.id, popup.key = nil, nil
  unseen(key)
end

local function panel_key_fn(k)
  local c = model.canvases[panel_key or ""]
  if not c then return false end
  return L().key(c, "panel", k)
end

function A.show_panel(c)
  panel_key = c.key
  local spec = {
    id = PANEL, dock = "right", size = 0.4, title = c.title, focusable = true,
    on_close = function()
      local key = panel_key
      panel_key = nil
      unseen(key)
    end,
  }
  if gui() then
    spec.node = function(ctx)
      local cv = model.canvases[panel_key or ""]
      if not cv then return { text = "no canvas", hl = "Dim" } end
      return { id = "canvas:panel", direction = "column", grow = 1, overflow = "scroll", padding = { 4, 6 },
        render_nodes(cv, (ctx and ctx.width or 400) - 12, "panel") }
    end
  else
    spec.render = function(ctx)
      local cv = model.canvases[panel_key or ""]
      if not cv then return { { { "no canvas", "Dim" } } } end
      local out = render_lines(cv, math.max(ctx.width - 1, 10), "panel", ctx.focused)
      return out
    end
    spec.on_key = panel_key_fn
  end
  local p = bone.ui.panel.get(PANEL)
  if p and p:is_open() then
    p:update(spec)
    if p:info().hidden then p:show() end
  else
    bone.ui.panel.open(spec)
  end
  invalidate()
end

local function popup_lines(ctx)
  local c = model.canvases[popup.key or ""]
  if not c then return { "no canvas" } end
  local w = math.min(ctx.width or 80, 100)
  local all = render_lines(c, math.max(w - 4, 10), "popup", true)
  local ui = c.ui.popup
  local hint = ui.editing and "enter done · esc stop editing" or "↑↓ move · enter press · ←→ adjust · esc close"
  local rows = math.max(1, math.min(#all, (ctx.height or (#all + 4)) - 4))
  popup.rows = rows
  if ui.moved and ui.cursor and ui.targets and ui.targets[ui.cursor] then
    local line = ui.targets[ui.cursor].line
    if line <= popup.top then popup.top = line - 1 elseif line > popup.top + rows then popup.top = line - rows end
  end
  ui.moved = nil
  popup.top = math.max(0, math.min(popup.top, #all - rows))
  local shown = {}
  for i = popup.top + 1, math.min(#all, popup.top + rows) do shown[#shown + 1] = all[i] end
  shown[#shown + 1] = {}
  shown[#shown + 1] = { { hint, "Dim" } }
  return bone.ui.box(shown, { title = " " .. c.title .. " ", width = w })
end

local function popup_key(k)
  local c = model.canvases[popup.key or ""]
  if not c then
    A.close_popup()
    return true
  end
  if not gui() then
    if L().key(c, "popup", k) then return true end
    if k == "pageup" or k == "wheelup" then popup.top = math.max(0, popup.top - (k == "pageup" and popup.rows or 3)) return true end
    if k == "pagedown" or k == "wheeldown" then popup.top = popup.top + (k == "pagedown" and popup.rows or 3) return true end
  end
  if k == "esc" and gui() then
    local ok, f = pcall(bone.gui.focused)
    if ok and type(f) == "string" and f:find("^canvas:") then
      bone.gui.focus(nil)
      return true
    end
  end
  if k == "esc" or (k == "q" and not gui()) then
    A.close_popup()
    return true
  end
  return false
end

function A.show_popup(c)
  if popup.id and bone.ui.is_open(popup.id) and popup.key == c.key then return end
  A.close_popup()
  popup.key, popup.top = c.key, 0
  c.ui.popup = c.ui.popup or {}
  local spec = { on_key = popup_key }
  if gui() then
    local W = N().W
    spec.node = function(ctx)
      local cv = model.canvases[popup.key or ""]
      if not cv then return { text = "no canvas", hl = "Dim" } end
      local width = math.min(ctx and ctx.width or 720, 760)
      return {
        direction = "column", gap = 10, width = width, grow = 1,
        {
          direction = "row", align = "center", gap = 8,
          { text = "◆", hl = "CanvasTitle" },
          { text = cv.title, bold = true, size = 15, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
          W.icon_button and W.icon_button("close", "Close (esc)", A.close_popup) or W.button("×", A.close_popup),
        },
        { id = "canvas:popup", direction = "column", grow = 1, overflow = "scroll", render_nodes(cv, width - 8, "popup") },
      }
    end
  else
    spec.lines = popup_lines
  end
  popup.id = bone.ui.popup(spec)
  invalidate()
end

function A.show(c, place)
  place = place or c.place
  if place == "panel" then A.show_panel(c) else A.show_popup(c) end
  if c.refresh and not c.live and not c.stopped then model.start_live(c, cwd()) end
end

model.close = function(c)
  if popup.key == c.key then A.close_popup() end
  if panel_key == c.key then A.close_panel() end
end

model.on_change(function(c)
  if c.index and not c.ephemeral then pcall(bone.chat.redraw, c.index) end
  invalidate()
end)

local function title_spans(c, extra)
  local spans = { { "◆ ", "CanvasTitle" }, { c.title or c.id, "CanvasTitle" } }
  if extra then spans[#spans + 1] = { "  " .. extra, "Dim" } end
  return spans
end

local function tui_view(item, ctx, c, latest)
  local width = math.max((ctx.width or 80) - 6, 10)
  chat_off[item.key] = (ctx.prev and 1 or 0) + 1
  if not latest then
    return { title = { title_spans(c, "· updated below") }, lines = {}, fold = false }
  end
  if c.place ~= "chat" then
    return { title = { title_spans(c, "· in the " .. where(c.place) .. " · click to open") }, lines = {}, fold = false }
  end
  local lines = render_lines(c, width, "chat", false)
  return { title = { title_spans(c) }, lines = lines, fold = false }
end

local function gui_view(item, ctx, c, latest)
  local N_ = N()
  local S, W = N_.S, N_.W
  local function header(extra, buttons)
    local row = { direction = "row", align = "center", gap = 8,
      { text = "◆", hl = "CanvasTitle", size = S.size.body },
      { text = c.title or c.id, bold = true, hl = "Normal", size = S.size.body, wrap = false, text_overflow = "ellipsis",
        shrink = 1 },
      extra and N_.small(extra, "Dim", { grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }) or { grow = 1 },
    }
    for _, b in ipairs(buttons or {}) do row[#row + 1] = b end
    return row
  end
  local function link(label, fn)
    return W.press({ text = label, hl = "Dim", size = S.size.small, padding = { 2, 6 }, radius = 6 }, fn, "button")
  end
  local frame = { direction = "column", gap = 12, padding = { 12, 14 }, margin = { 4, 0 }, radius = S.radius.xl,
    border = 1, border_color = "PromptBorder", bg = "Panel" }
  if not latest then
    frame[#frame + 1] = header("updated below")
    frame.padding = { 6, 14 }
    return { node = frame, fold = false }
  end
  if c.place ~= "chat" then
    frame[#frame + 1] = header("in the " .. where(c.place), { link("Open", function() A.show(c) end) })
    frame.padding = { 6, 14 }
    return { node = frame, fold = false }
  end
  frame[#frame + 1] = header(nil, {
    link("Sidebar", function() A.show(c, "panel") end),
    link("Pop out", function() A.show(c, "popup") end),
  })
  frame[#frame + 1] = render_nodes(c, math.max((ctx.width or 600) - 30, 200), "chat")
  return { node = frame, fold = false }
end

local function view(item, ctx)
  ctx = ctx or {}
  if ctx.summary then return { summary = "showed a canvas", fold = false } end
  if item.is_error then return nil end
  local c, latest = model.observe(item)
  if not c then
    if gui() then return nil end
    return { title = { { { "◆ canvas …", "CanvasTitle" } } }, lines = {}, fold = false }
  end
  if gui() then return gui_view(item, ctx, c, latest) end
  return tui_view(item, ctx, c, latest)
end

local function on_mouse(ev)
  if gui() or ev.button ~= "left" or ev.action ~= "down" then return end
  if ev.popup and popup.id and ev.popup == popup.id then
    local c = model.canvases[popup.key or ""]
    if not c or not ev.popup_row then return true end
    local row = ev.popup_row - 1
    if row >= 1 and row <= popup.rows then
      if L().hit(c, "popup", row + popup.top, (ev.popup_col or 1) - 2) then return true end
    end
    return true
  end
  if ev.panel == PANEL then
    local c = model.canvases[panel_key or ""]
    local p = bone.ui.panel.get(PANEL)
    local info = p and p:info()
    if not (c and info and ev.panel_line and ev.panel_line > 0 and info.col and ev.x) then return end
    if L().hit(c, "panel", ev.panel_line, ev.x - info.col + 1) then
      bone.ui.panel.focus(PANEL)
      return true
    end
    return
  end
  if ev.index and ev.line then
    local item = bone.chat.item(ev.index)
    if not item or item.kind ~= "tool" or item.name ~= "canvas" then return end
    local c, latest = model.observe(item)
    if not c or not latest then return end
    if c.place ~= "chat" then
      A.show(c)
      return true
    end
    local off = chat_off[item.key]
    if not off then return end
    if L().hit(c, "chat", ev.line - off, (ev.col or 1) - A.chat_indent) then
      bone.chat.redraw(ev.index)
      return true
    end
  end
end

A.chat_indent = 4

local function find_item(call_id)
  local ok, items = pcall(bone.chat.items, { kind = "tool", name = "canvas", last = 30 })
  if not ok then return nil end
  for _, it in ipairs(items or {}) do
    if it.id == call_id then return it end
  end
end

local function on_call(call_id, finished)
  if not call_id then return end
  bone.defer(0, function()
    local item = find_item(call_id)
    if not item then return end
    local c, latest = model.observe(item)
    if not c or not latest then return end
    if finished and item.is_error then
      model.stop_live(c)
      if handled[call_id] then model.close(c) end
      return
    end
    if not finished and not c.wait then return end
    if handled[call_id] then return end
    handled[call_id] = true
    c.stopped = nil
    if c.place ~= "chat" then
      A.show(c)
    elseif c.refresh then
      model.start_live(c, cwd())
    end
    if not c.refresh then model.stop_live(c) end
  end)
end

local function latest_canvas()
  local best
  local session = model.session_id()
  for _, c in pairs(model.canvases) do
    if c.session == session and (not best or (c.order or 0) > (best.order or 0)) then best = c end
  end
  return best
end

local function scan()
  local ok, items = pcall(bone.chat.items, { kind = "tool", name = "canvas" })
  if not ok then return end
  for _, it in ipairs(items or {}) do
    if not it.is_error then model.observe(it) end
  end
end

local function command(cmd)
  local arg = ((cmd and cmd.args) or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local word, rest = arg:match("^(%S*)%s*(.*)$")
  if word == "demo" then
    local spec = require("canvas.demo")
    local c = model.local_canvas(spec)
    c.stopped = nil
    A.show(c, rest ~= "" and rest or "popup")
    return
  end
  if word == "close" then
    A.close_popup()
    A.close_panel()
    return
  end
  if word == "stop" then
    for _, c in pairs(model.canvases) do
      if c.live then c.stopped = true end
    end
    model.stop_all()
    invalidate()
    bone.notify("canvas: live updates stopped")
    return
  end
  scan()
  if word == "list" then
    local names = {}
    local session = model.session_id()
    for _, c in pairs(model.canvases) do
      if c.session == session then
        local at = panel_key == c.key and "sidebar"
          or (popup.key == c.key and popup.id and bone.ui.is_open(popup.id) and "popup")
          or (c.place == "chat" and "chat" or "closed")
        names[#names + 1] = c.id .. " (" .. at .. (c.live and ", live" or "") .. ")"
      end
    end
    table.sort(names)
    bone.notify(#names > 0 and ("canvases: " .. table.concat(names, ", ")) or "no canvases in this chat")
    return
  end
  local c
  if word ~= "" and word ~= "panel" and word ~= "popup" then
    c = model.canvases[model.session_id() .. "|" .. word]
    if not c then
      bone.notify("canvas: no canvas named " .. word .. " in this chat", "error")
      return
    end
  else
    c = latest_canvas()
  end
  if not c then
    bone.notify("canvas: no canvas in this chat yet (try /canvas demo)")
    return
  end
  local place = (word == "panel" or word == "popup") and word or (rest ~= "" and rest) or nil
  if not place then place = c.place == "panel" and "panel" or "popup" end
  A.show(c, place)
end

function A.start(which)
  frontend = which
  bone.ui.tool_views = bone.ui.tool_views or {}
  bone.ui.tool_views.canvas = view
  bone.on("mouse", on_mouse)
  bone.on("tool/started", function(ev)
    local call = ev and ev.call
    if type(call) == "table" and call.name == "canvas" then on_call(call.id, false) end
  end)
  bone.on("tool/finished", function(ev)
    if ev then on_call(ev.call_id or (type(ev.call) == "table" and ev.call.id), true) end
  end)
  bone.on("chat/shown", function()
    local session = model.session_id()
    for _, c in pairs(model.canvases) do
      if c.live and not c.ephemeral and c.session ~= session then model.stop_live(c) end
    end
  end)
  bone.cmd.create("canvas", command, {
    desc = "show the agent's canvases: [id|panel|popup], list, close, stop, demo [panel|popup]",
    complete = function()
      return {
        { value = "list", desc = "the canvases in this chat" },
        { value = "panel", desc = "the latest canvas in the sidebar" },
        { value = "popup", desc = "the latest canvas in a popup" },
        { value = "close", desc = "close the canvas sidebar and popup" },
        { value = "stop", desc = "stop every live update" },
        { value = "demo", desc = "a sample canvas with every block" },
      }
    end,
  })
  bone.plugin.on_shutdown(function()
    model.stop_all()
    pcall(A.close_popup)
  end)
end

return A
