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
    c.stopped = nil
    model.start_live(c, cwd())
    model.changed(c)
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

local function render_nodes(c, width, container, header)
  local body, anim = N().render(c, width, { container = container, toggle_live = A.toggle_live, header = header })
  settle(c, anim)
  return body
end

local function clear_edit(c, container)
  local ui = c and c.ui and c.ui[container]
  if ui then ui.editing, ui.edit_action, ui.edit_label, ui.focus_input = nil, nil, nil, nil end
end

local PLACES = {
  { "chat", "inline", "chat", "Show inline in the chat" },
  { "popup", "popup", "layers", "Pop out" },
  { "panel", "sidebar", "sidebar", "Move to the sidebar" },
}

local function inline_ok(c)
  return c.index ~= nil and not c.ephemeral
end

function A.moves(c, here)
  local out = {}
  for _, p in ipairs(PLACES) do
    if p[1] ~= here and (p[1] ~= "chat" or inline_ok(c)) then
      out[#out + 1] = { place = p[1], label = p[2], icon = p[3], tip = p[4], press = function() A.move(c, p[1]) end }
    end
  end
  return out
end

local function move_buttons(c, here)
  local W = N().W
  local out = {}
  for _, m in ipairs(A.moves(c, here)) do
    out[#out + 1] = W.icon_button and W.icon_button(m.icon, m.tip, m.press) or W.button(m.label, m.press)
  end
  return out
end

local function render_lines(c, width, container, focused)
  return L().render(c, width, {
    container = container, focused = focused, toggle_live = A.toggle_live,
    close = container == "panel" and A.close_panel or nil,
    places = A.moves(c, container),
    open = function(cv, key, action, label)
      A.show_popup(cv)
      cv.ui.popup = cv.ui.popup or {}
      cv.ui.popup.editing = key
      cv.ui.popup.edit_action = action
      cv.ui.popup.edit_label = label
      cv.ui.popup.focus_input = key
      model.changed(cv)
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
  clear_edit(key and model.canvases[key], "panel")
  local p = bone.ui.panel.get(PANEL)
  if p then p:close() end
  panel_key = nil
  unseen(key)
end

function A.close_popup()
  local key = popup.key
  clear_edit(key and model.canvases[key], "popup")
  if popup.id and bone.ui.is_open(popup.id) then bone.ui.close(popup.id) end
  popup.id, popup.key = nil, nil
  unseen(key)
end

local function panel_key_fn(k)
  local c = model.canvases[panel_key or ""]
  if not c then return false end
  if L().key(c, "panel", k) then return true end
  if k == "q" then
    A.close_panel()
    return true
  end
  return false
end

function A.show_panel(c)
  local switched = panel_key ~= c.key
  if switched then clear_edit(panel_key and model.canvases[panel_key], "panel") end
  panel_key = c.key
  local spec = {
    id = PANEL, dock = "right", size = 0.4, title = not gui() and c.title or nil, focusable = true,
    on_close = function()
      local key = panel_key
      clear_edit(key and model.canvases[key], "panel")
      panel_key = nil
      unseen(key)
    end,
  }
  if gui() then
    spec.node = function(ctx)
      local cv = model.canvases[panel_key or ""]
      if not cv then return { text = "no canvas", hl = "Dim" } end
      local N_ = N()
      local W = N_.W
      local head = {
        direction = "row", align = "center", gap = 8, shrink = 0, padding = { 0, 2, 0, 4 },
        { text = "◆", hl = "CanvasTitle", size = N_.S.size.body },
        { text = cv.title or cv.id, bold = true, size = N_.S.size.body, grow = 1, width = 0, wrap = false,
          text_overflow = "ellipsis" },
      }
      head[#head + 1] = N_.flash(cv)
      head[#head + 1] = N_.live(cv, A.toggle_live)
      for _, b in ipairs(move_buttons(cv, "panel")) do head[#head + 1] = b end
      head[#head + 1] = W.icon_button and W.icon_button("close", "Close", A.close_panel) or W.button("×", A.close_panel)
      return {
        direction = "column", grow = 1, gap = 10,
        head,
        { id = "canvas:panel", direction = "column", grow = 1, height = 0, min_height = 0, overflow = "scroll",
          padding = { 4, 6 }, render_nodes(cv, (ctx and ctx.width or 400) - 12, "panel", true) },
      }
    end
  else
    spec.render = function(ctx)
      local cv = model.canvases[panel_key or ""]
      if not cv then return { { { "no canvas", "Dim" } } } end
      local w = math.max(ctx.width - 1, 10)
      local out = render_lines(cv, w, "panel", ctx.focused)
      local ui = cv.ui.panel
      if ctx.focused and ui and ui.moved and ui.cursor and ui.targets and ui.targets[ui.cursor] then
        ui.moved = nil
        local line = ui.targets[ui.cursor].line
        local top = ctx.top or 0
        local h = ctx.height or #out
        local p = bone.ui.panel.get(PANEL)
        if p then
          if line <= top then
            p:scroll(math.max(0, line - 1) - top)
          elseif line > top + h then
            p:scroll((line - h) - top)
          end
        end
      end
      if ctx.focused and #(ui and ui.targets or {}) > 0 then
        local hint = ui.editing and "enter done · esc stop editing" or "↑↓ move · enter press · ←→ adjust · q close · esc back"
        out[#out + 1] = {}
        out[#out + 1] = { { bone.text.truncate(hint, w), "Dim" } }
      end
      return out
    end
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
  invalidate()
end

local function popup_lines(ctx)
  local c = model.canvases[popup.key or ""]
  if not c then return { "no canvas" } end
  local w = math.min(ctx.width or 80, 100)
  local inner = math.max(w - 4, 10)
  local all = render_lines(c, inner, "popup", true)
  local ui = c.ui.popup
  if ui.focus_input and ui.targets then
    for i, t in ipairs(ui.targets) do
      if t.input_key == ui.focus_input then
        ui.cursor, ui.moved = i, true
        break
      end
    end
    ui.focus_input = nil
  end
  local hint = ui.editing and "enter done · esc stop editing"
    or (ui.cursor and "↑↓ move · enter press · ←→ adjust · esc close" or "↑↓ scroll · esc close")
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
  shown[#shown + 1] = { { bone.text.truncate(hint, inner), "Dim" } }
  return bone.ui.box(shown, { title = c.title, width = w })
end

local function popup_key(k)
  local c = model.canvases[popup.key or ""]
  if not c then
    A.close_popup()
    return true
  end
  if not gui() then
    if L().key(c, "popup", k) then return true end
    if k == "up" or k == "k" then popup.top = math.max(0, popup.top - 1) return true end
    if k == "down" or k == "j" then popup.top = popup.top + 1 return true end
    if k == "home" then popup.top = 0 return true end
    if k == "end" then popup.top = math.huge return true end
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
      local width = ctx and ctx.width or 720
      local head = {
        direction = "row", align = "center", gap = 8,
        { text = "◆", hl = "CanvasTitle" },
        { text = cv.title, bold = true, size = 15, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
      }
      head[#head + 1] = N().flash(cv)
      head[#head + 1] = N().live(cv, A.toggle_live)
      for _, b in ipairs(move_buttons(cv, "popup")) do head[#head + 1] = b end
      head[#head + 1] = W.icon_button and W.icon_button("close", "Close (esc)", A.close_popup) or W.button("×", A.close_popup)
      return {
        direction = "column", gap = 12, width = width, grow = 1,
        head,
        { id = "canvas:popup", direction = "column", grow = 1, height = 0, min_height = 0, overflow = "scroll",
          padding = { 0, 6, 4, 0 }, render_nodes(cv, width - 14, "popup", true) },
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

function A.move(c, place)
  if place == "chat" and not inline_ok(c) then return false end
  c.place = place
  if place == "chat" then
    if popup.key == c.key then A.close_popup() end
    if panel_key == c.key then A.close_panel() end
    if c.refresh and not c.live and not c.stopped then model.start_live(c, cwd()) end
  else
    A.show(c, place)
    if place == "panel" and popup.key == c.key then A.close_popup() end
    if place == "popup" and panel_key == c.key then A.close_panel() end
  end
  if inline_ok(c) then pcall(bone.chat.redraw, c.index) end
  invalidate()
  return true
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
  local flash, tone = model.flashing(c)
  if flash then spans[#spans + 1] = { "  " .. flash, tone } end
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

local function redraw_cards()
  bone.defer(60, function()
    for _, c in pairs(model.canvases) do
      if c.index and not c.ephemeral then pcall(bone.chat.redraw, c.index) end
    end
  end)
end

local function tui_view(item, ctx, c, latest)
  local width = chat_width(ctx)
  if not latest then
    chat_off[item.key] = (ctx.prev and 1 or 0) + 1
    return { title = { title_spans(c, "· updated below") }, lines = {}, fold = false }
  end
  if c.place ~= "chat" then
    chat_off[item.key] = (ctx.prev and 1 or 0) + 1
    return { title = { title_spans(c, "· in the " .. where(c.place) .. " · click to open") }, lines = {}, fold = false }
  end
  local t = title_spans(c)
  local wrapped = bone.text.wrap(t, math.max(ctx.width or 80, 1), {
    first = { { "    ", "Normal" } }, rest = { { "    ", "Normal" } },
  })
  chat_off[item.key] = (ctx.prev and 1 or 0) + math.max(#wrapped, 1)
  local lines = render_lines(c, width, "chat", false)
  return { title = { t }, lines = lines, fold = false }
end

local function card_px(id)
  local ok, r = pcall(bone.gui.rect, id)
  local w = ok and type(r) == "table" and tonumber(r.w)
  return w and w > 0 and w or nil
end

local checks = {}

local function recheck(c, id, used)
  if checks[id] then return end
  checks[id] = true
  bone.defer(80, function()
    checks[id] = nil
    local now = card_px(id)
    if now and math.abs(now - used) > 8 and c.index then pcall(bone.chat.redraw, c.index) end
  end)
end

local function gui_view(item, ctx, c, latest)
  local N_ = N()
  local S, W = N_.S, N_.W
  local function header(extra, buttons, rich)
    local row = { direction = "row", align = "center", gap = 8,
      { text = "◆", hl = "CanvasTitle", size = S.size.body },
      { text = c.title or c.id, bold = true, hl = "Normal", size = S.size.body, wrap = false, text_overflow = "ellipsis",
        shrink = 1 },
      extra and N_.small(extra, "Dim", { grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }) or { grow = 1 },
    }
    if rich then
      row[#row + 1] = N_.flash(c)
      row[#row + 1] = N_.live(c, A.toggle_live)
    end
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
    frame[#frame + 1] = header("in the " .. where(c.place), {
      link("Open", function() A.show(c) end),
      link("Inline", function() A.move(c, "chat") end),
    })
    frame.padding = { 6, 14 }
    return { node = frame, fold = false }
  end
  frame[#frame + 1] = header(nil, {
    link("Sidebar", function() A.move(c, "panel") end),
    link("Pop out", function() A.move(c, "popup") end),
  }, true)
  local id = "canvas-card:" .. tostring(item.key or c.key)
  frame.id = id
  frame.transition = { duration = 220, easing = "ease-out", enter = { dx = 0, dy = 6 } }
  local px = card_px(id) or math.max((ctx.width or 80) * 7.5, 260)
  frame[#frame + 1] = render_nodes(c, px - 30, "chat", true)
  recheck(c, id, px)
  return { node = frame, fold = false }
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

local function patch_view(item, c)
  local title = c and c.title or (item.arguments and item.arguments.id) or "canvas"
  if gui() then
    local N_ = N()
    return { node = { direction = "row", gap = 6, align = "center", padding = { 2, 4 },
      N_.small("↻", "CanvasTitle"), N_.small(title, "Normal", { bold = true, wrap = false }),
      N_.small(updated_text(item), "Dim", { grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }) }, fold = false }
  end
  return { title = { { { "↻ ", "CanvasTitle" }, { title, "CanvasTitle" }, { "  " .. updated_text(item), "Dim" } } },
    lines = {}, fold = false }
end

local function view(item, ctx)
  ctx = ctx or {}
  if ctx.summary then return { summary = "showed a canvas", fold = false } end
  if item.is_error then return nil end
  local c, latest, patched = model.observe(item)
  if patched or (type(item.arguments) == "table" and require("canvas.patch").is_patch(item.arguments)) then
    return patch_view(item, c)
  end
  if type(item.arguments) == "table" and item.arguments.read then
    if gui() then return nil end
    return { title = { { { "◆ ", "CanvasTitle" }, { tostring(item.arguments.id or "canvas"), "CanvasTitle" }, { "  read its values", "Dim" } } },
      lines = {}, fold = false }
  end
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
      if panel_key and bone.ui.panel.get(PANEL) then pcall(bone.ui.panel.focus, PANEL) end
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
    if c.session == session and c.blocks and (not best or (c.order or 0) > (best.order or 0)) then best = c end
  end
  return best
end

local function load_saved()
  local session = model.session_id()
  if session == "" or not (bone.rpc and bone.rpc.call) then return end
  pcall(bone.rpc.call, "canvas.load", { session = session }, function(res)
    if type(res) == "table" then model.load_saved(res.canvases) end
  end)
end

local function scan()
  local ok, items = pcall(bone.chat.items, { kind = "tool", name = "canvas" })
  if not ok then return end
  for _, it in ipairs(items or {}) do
    if not it.is_error then model.observe(it) end
  end
end

local WORDS = { chat = "chat", inline = "chat", popup = "popup", panel = "panel", sidebar = "panel" }

local function command(cmd)
  local arg = ((cmd and cmd.args) or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local word, rest = arg:match("^(%S*)%s*(.*)$")
  if word == "demo" then
    local spec = require("canvas.demo")
    local c = model.local_canvas(spec)
    c.stopped = nil
    A.move(c, WORDS[rest] == "panel" and "panel" or "popup")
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
      if c.session == session and c.blocks then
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
  if word ~= "" and not WORDS[word] then
    c = model.canvases[model.session_id() .. "|" .. word]
    if not c or not c.blocks then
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
  local place = WORDS[word] or WORDS[rest]
  if not place then
    A.show(c, c.place == "panel" and "panel" or "popup")
  elseif not A.move(c, place) then
    bone.notify("canvas: " .. c.id .. " can't be shown inline", "error")
  end
end

function A.start(which)
  frontend = which
  bone.ui.tool_views = bone.ui.tool_views or {}
  bone.ui.tool_views.canvas = view
  bone.on("mouse", on_mouse)
  if which ~= "gui" then
    bone.on("panel/opened", function(ev) if not ev or ev.kind == "panel" then redraw_cards() end end)
    bone.on("panel/closed", function(ev) if not ev or ev.kind == "panel" then redraw_cards() end end)
    bone.on("resize", redraw_cards)
  end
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
    load_saved()
  end)
  bone.defer(0, load_saved)
  bone.cmd.create("canvas", command, {
    desc = "show the agent's canvases: [id] [inline|popup|panel], list, close, stop, demo [panel|popup]",
    complete = function()
      return {
        { value = "list", desc = "the canvases in this chat" },
        { value = "panel", desc = "the latest canvas in the sidebar" },
        { value = "popup", desc = "the latest canvas in a popup" },
        { value = "inline", desc = "the latest canvas inline in the chat" },
        { value = "close", desc = "close the canvas sidebar and popup" },
        { value = "stop", desc = "stop every live update" },
        { value = "demo", desc = "a sample canvas with every block" },
      }
    end,
  })
  bone.plugin.on_shutdown(function()
    model.stop_all()
    pcall(A.close_popup)
    pcall(A.close_panel)
    if bone.ui and bone.ui.tool_views and bone.ui.tool_views.canvas == view then
      bone.ui.tool_views.canvas = nil
    end
  end)
end

return A
