local M = {}
local Screen = require("term.screen")
local host = require("term.host")
local input = require("bone.ui.terminal")
local vt = require("term.vt")

local GUI = bone.has_capability and bone.has_capability("gui.window_nodes") or false

local terms = {}
local panes = {}
local next_id = 0
local active = false

local function groups()
  local set = bone.hl.set
  set("TermNormal", { link = "Normal", default = true })
  set("TermCursor", { link = "TermNormal", reverse = true, default = true })
  for i = 0, 15 do set("TermColor" .. i, { fg = i, default = true }) end
  set("TermSelection", GUI and { link = "TextSelection", default = true } or { reverse = true, default = true })
  set("TermBorder", { link = "Dim", default = true })
  set("TermBorderActive", { link = "Accent", default = true })
end

local function redraw(after)
  if GUI then pcall(bone.gui.invalidate, after or 0)
  else pcall(bone.ui.refresh_in, after or 0) end
end

local function leaf(p) return { pane = p } end

local function leaves(node, out)
  out = out or {}
  if node.pane then out[#out + 1] = node.pane
  else leaves(node.a, out) leaves(node.b, out) end
  return out
end

local function find(node, p, parent)
  if node.pane == p then return node, parent end
  if node.pane then return nil end
  local n, par = find(node.a, p, node)
  if n then return n, par end
  return find(node.b, p, node)
end

local function term_at(id)
  for i, t in ipairs(terms) do if t.id == id then return t, i end end
end

local function visible(t)
  local panel = bone.ui.panel.get(t.id)
  return panel ~= nil and not panel:info().hidden
end

local function pane_name(p)
  local dir = not p.command and p.host.cwd
  local folder = dir and (dir == os.getenv("HOME") and "~" or dir:match("([^/]+)/*$") or dir)
  local name = p.host.program or folder or p.label or "shell"
  if bone.text.width(name) <= 24 then return name end
  local cut = ""
  for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if bone.text.width(cut .. ch) > 23 then break end
    cut = cut .. ch
  end
  return cut .. "…"
end

function M.title(id)
  local t = term_at(id)
  return t and pane_name(t.focus) .. (t.zoom and (GUI and " · zoomed" or " ⤢") or "") or nil
end

function M.programs(id)
  local t, out = term_at(id), {}
  for _, p in ipairs(t and leaves(t.root) or {}) do
    if not p.exited then out[#out + 1] = p.host:foreground() or p.command and p.label or nil end
  end
  return out
end

local close_pane

local function events(p)
  return {
    on_place = function() redraw() end,
    on_output = function(data)
      if panes[p.id] ~= p then return end
      p.screen:feed(data)
      if not visible(p.term) then return end
      redraw()
      if p.screen.sync then redraw(1000) end
    end,
    on_exit = function(r)
      if not active or panes[p.id] ~= p then return end
      if r.error or (p.command and r.code ~= 0) then
        bone.notify(r.error or ((p.label or "command") .. " exited with " .. tostring(r.code or ("signal " .. tostring(r.signal)))), "error")
      end
      if not p.command then return close_pane(p) end
      p.exited = r.code or r.signal or 0
      redraw()
    end,
  }
end

local function new_screen(p, rows, cols)
  p.screen = Screen.new({
    rows = rows, cols = cols, width = bone.text.width, now = bone.now, color = vt.color,
    reply = function(bytes, kind) p.host:reply(bytes, kind) end,
  })
  p.pushed, p.epoch = p.screen.pushed, p.screen.epoch
end

local function new_pane(t, opts)
  opts = opts or {}
  next_id = next_id + 1
  local p = { id = next_id, term = t, scroll = 0, label = opts.label, command = opts.cmd ~= nil }
  local session = bone.chat.session()
  new_screen(p, 24, 80)
  local start = events(p)
  start.name, start.cmd = "term:" .. p.id, opts.cmd
  start.cwd = opts.cwd or (session and session.cwd)
  p.host = host.start(start)
  panes[p.id] = p
  return p
end

local function release(p)
  if panes[p.id] ~= p then return end
  panes[p.id] = nil
  pcall(p.host.cancel, p.host)
end

local panel_spec

local phone = false

local function on_phone()
  if not GUI then return false end
  local ok, window = pcall(require, "bone.nodes.window")
  return ok and type(window) == "table" and window.side_by_side ~= nil
end

local function attacher()
  local ok, owner = true, input
  if GUI then ok, owner = pcall(require, "bone.nodes.window") end
  return ok and type(owner) == "table" and owner.attach_panel or nil
end

local function show(t, focus)
  local panel = bone.ui.panel.get(t.id)
  if panel then
    pcall(panel.show, panel)
  else
    local attach = attacher()
    phone = on_phone()
    if t.docked == nil then t.docked = not attach end
    bone.ui.panel.open(panel_spec(t, focus))
    if attach then pcall(attach, t.id) end
  end
  if focus then pcall(bone.ui.panel.focus, t.id) end
end

function M.is_active() return active end

local function leave(t)
  if phone and t.docked then bone.ui.panel.close(t.id) else bone.ui.panel.focus(nil) end
end

local function drop(t)
  local _, i = term_at(t.id)
  if i then table.remove(terms, i) end
  for _, p in ipairs(leaves(t.root)) do release(p) end
end

local function close_term(t)
  drop(t)
  if bone.ui.panel.get(t.id) then pcall(bone.ui.panel.close, t.id) end
end

local function split(t, dir, opts)
  local node = find(t.root, t.focus)
  if not node then return end
  local p = new_pane(t, opts or { cwd = t.focus.host.cwd })
  node.dir, node.ratio = dir, 0.5
  node.a, node.b, node.pane = leaf(t.focus), leaf(p), nil
  t.focus, t.zoom = p, nil
  redraw()
  return p
end

function M.new(opts)
  local last = terms[#terms]
  if last and not attacher() then
    show(last, true)
    return split(last, phone and "col" or "row", opts)
  end
  local t = {}
  local p = new_pane(t, opts)
  t.id, t.root, t.focus = "term-" .. p.id, leaf(p), p
  terms[#terms + 1] = t
  show(t, true)
  redraw()
  return p
end

close_pane = function(p)
  local t = p.term
  release(p)
  local node, parent = find(t.root, p)
  if not node then return end
  if not parent then return close_term(t) end
  local other = parent.a == node and parent.b or parent.a
  for k in pairs(parent) do parent[k] = nil end
  for k, v in pairs(other) do parent[k] = v end
  if t.focus == p then t.focus = leaves(parent)[1] end
  if t.zoom == p then t.zoom = nil end
  redraw()
end

local function layout(t, w, h)
  local out = { panes = {}, seps = {} }
  local function place(node, x, y, w_, h_)
    if node.pane then
      out.panes[#out.panes + 1] = { pane = node.pane, x = x, y = y, w = w_, h = h_ }
      return
    end
    if node.dir == "row" then
      if w_ < 3 then return place(node.a, x, y, w_, h_) end
      local aw = math.max(1, math.min(w_ - 2, math.floor((w_ - 1) * node.ratio + 0.5)))
      place(node.a, x, y, aw, h_)
      out.seps[#out.seps + 1] = { dir = "row", x = x + aw, y = y, len = h_, node = node, span = w_, from = x }
      place(node.b, x + aw + 1, y, w_ - aw - 1, h_)
    else
      if h_ < 3 then return place(node.a, x, y, w_, h_) end
      local ah = math.max(1, math.min(h_ - 2, math.floor((h_ - 1) * node.ratio + 0.5)))
      place(node.a, x, y, w_, ah)
      out.seps[#out.seps + 1] = { dir = "col", x = x, y = y + ah, len = w_, node = node, span = h_, from = y }
      place(node.b, x, y + ah + 1, w_, h_ - ah - 1)
    end
  end
  if t.zoom then
    out.panes[1] = { pane = t.zoom, x = 0, y = 0, w = w, h = h }
  else
    place(t.root, 0, 0, w, h)
  end
  return out
end

local function neighbour(t, dx, dy)
  local L = t.last_layout
  if not L then return nil end
  local cur
  for _, r in ipairs(L.panes) do if r.pane == t.focus then cur = r end end
  if not cur then return nil end
  local cx, cy = cur.x + cur.w / 2, cur.y + cur.h / 2
  local best, best_d
  for _, r in ipairs(L.panes) do
    if r.pane ~= t.focus then
      local ok
      if dx > 0 then ok = r.x >= cur.x + cur.w and r.y < cur.y + cur.h and r.y + r.h > cur.y
      elseif dx < 0 then ok = r.x + r.w <= cur.x and r.y < cur.y + cur.h and r.y + r.h > cur.y
      elseif dy > 0 then ok = r.y >= cur.y + cur.h and r.x < cur.x + cur.w and r.x + r.w > cur.x
      else ok = r.y + r.h <= cur.y and r.x < cur.x + cur.w and r.x + r.w > cur.x end
      if ok then
        local d = math.abs(r.x + r.w / 2 - cx) + math.abs(r.y + r.h / 2 - cy)
        if not best_d or d < best_d then best, best_d = r.pane, d end
      end
    end
  end
  return best
end

local function parent_of(root, target, par)
  if root == target then return par end
  if root.pane then return nil end
  return parent_of(root.a, target, root) or parent_of(root.b, target, root)
end

local function resize(t, dir, by)
  if t.zoom then return end
  local parent = parent_of(t.root, (find(t.root, t.focus)))
  while parent do
    if parent.dir == dir then
      parent.ratio = math.max(0.1, math.min(0.9, parent.ratio + by))
      return
    end
    parent = parent_of(t.root, parent)
  end
end

local CSI = "\27["

local held_esc
local write

local function release_esc()
  local p = held_esc
  held_esc = nil
  if p then write(p, "\27") end
end

write = function(p, bytes)
  if not p or p.exited then return end
  release_esc()
  p.scroll, p.sel = 0, nil
  p.host:write(bytes)
end

local function go(dx, dy)
  return function(t)
    local n = neighbour(t, dx, dy)
    if n then t.focus, t.zoom = n, nil end
  end
end

local ACTIONS = {
  ["alt+\\"] = function(t) split(t, "row") end,
  ["alt+|"] = function(t) split(t, "row") end,
  ["alt+/"] = function(t) split(t, "col") end,
  ["alt+-"] = function(t) split(t, "col") end,
  ["alt+_"] = function(t) split(t, "col") end,
  ["alt+z"] = function(t)
    if #leaves(t.root) > 1 then t.zoom = (not t.zoom) and t.focus or nil end
  end,
  ["alt+x"] = function(t) close_pane(t.focus) end,
  ["alt+left"] = go(-1, 0),
  ["alt+right"] = go(1, 0),
  ["alt+up"] = go(0, -1),
  ["alt+down"] = go(0, 1),
  ["alt+shift+left"] = function(t) resize(t, "row", -0.05) end,
  ["alt+shift+right"] = function(t) resize(t, "row", 0.05) end,
  ["alt+shift+up"] = function(t) resize(t, "col", -0.05) end,
  ["alt+shift+down"] = function(t) resize(t, "col", 0.05) end,
}

local function passes(key)
  if input.passthrough[key] or not GUI then return input.passthrough[key] or false end
  local ok, shared = pcall(require, "bone.terminal")
  return ok and type(shared) == "table" and shared.passthrough and shared.passthrough[key] or false
end

local function on_key(t, key)
  if not active then return false end
  if passes(key) then return false end
  if input.escape[key] then
    leave(t)
    return true
  end
  local act = ACTIONS[key]
  if act then
    act(t)
    redraw()
    return true
  end
  local p = t.focus
  if key == "ctrl+c" and p.sel then
    local text = vt.sel_text(p)
    if text and bone.clipboard then bone.clipboard.copy(text) end
    p.sel = nil
  elseif vt.scroll(p, key) then
  elseif p.exited and key == "enter" then close_pane(p)
  elseif key == "esc" and phone and t.docked then
    release_esc()
    held_esc = p
    bone.defer(0, release_esc)
  else
    local bytes = input.encode(key, p.view and p.view.app_cursor)
    if bytes then write(p, bytes) end
  end
  redraw()
  return true
end

local function screen_of(p, w, h)
  local screen = p.screen
  screen:resize(h, w)
  p.host:resize(screen.rows, screen.cols)
  if screen.epoch ~= p.epoch then
    p.sel = nil
  elseif screen.pushed > p.pushed then
    local grown = screen.pushed - p.pushed
    if p.scroll > 0 then p.scroll = p.scroll + grown end
    if p.sel then p.sel.a[1], p.sel.b[1] = p.sel.a[1] - grown, p.sel.b[1] - grown end
  end
  p.epoch, p.pushed = screen.epoch, screen.pushed
  p.view = screen:view(p.scroll)
  p.scroll = p.view.scroll
  return p.view
end

local function tell_focus(t, focused)
  for _, p in ipairs(leaves(t.root)) do
    local has = focused and t.focus == p or false
    if has ~= p.focused then
      p.focused = has
      if p.screen.focus_events then p.host:write(has and "\27[I" or "\27[O") end
    end
  end
end

local CHAR = "[%z\1-\127\194-\244][\128-\191]*"

local function fit(line, w, blank)
  local out, used = {}, 0
  for _, item in ipairs(line or {}) do
    if used >= w then break end
    local text = item[1] or ""
    local tw = bone.text.width(text)
    if used + tw <= w then
      out[#out + 1] = item
      used = used + tw
    else
      local cut = ""
      for ch in text:gmatch(CHAR) do
        local cw = bone.text.width(ch)
        if used + cw > w then break end
        cut, used = cut .. ch, used + cw
      end
      if cut ~= "" then out[#out + 1] = { cut, item[2] } end
      break
    end
  end
  if used < w then out[#out + 1] = { string.rep(" ", w - used), blank } end
  return out
end

local function pane_lines(r, focused)
  local p = r.pane
  local s = screen_of(p, r.w, r.h)
  local look = vt.look({ w = 1, h = 1 }, nil, r.w)
  look.hollow, look.shape = not focused, s.cursor_shape
  local sel, blank = { vt.sel_range(p) }, vt.line_group("Normal", look)
  local cursor = not p.exited and s and s.cursor
  local lines = {}
  for i = 1, r.h do
    local at_row = cursor and cursor[1] == i and cursor[2] or nil
    lines[i] = fit(vt.row_line((s and s.lines[i]) or {}, i - p.scroll, sel, at_row, look), r.w, blank)
  end
  if p.exited then
    lines[r.h] = fit({ { " exited " .. tostring(p.exited) .. " · enter closes ", "Selection" } }, r.w, blank)
  end
  return lines
end

local function clamp(r, c, rw)
  return math.max(1, math.min(r.w, c)), math.max(1, math.min(r.h, rw))
end

local function pointer_down(p, button, c, rw)
  local bytes = vt.mouse(p.view, "down", button, c, rw)
  p.button, p.reporting = button, bytes ~= nil
  p.press_at, p.drag_at = { c, rw }, nil
  if button == "left" then
    for _, q in pairs(panes) do q.sel = nil end
  end
  if bytes then write(p, bytes)
  elseif button == "left" then vt.sel_start(p, rw - p.scroll, c) end
end

local function pointer_drag(r, c, rw)
  local p = r.pane
  if p.reporting then
    c, rw = clamp(r, c, rw)
    if p.drag_at and p.drag_at[1] == c and p.drag_at[2] == rw then return end
    p.drag_at = { c, rw }
    local bytes = vt.mouse(p.view, "drag", p.button, c, rw)
    if bytes then write(p, bytes) end
  elseif p.sel then
    local max = p.view and p.view.max or 0
    if rw < 1 then p.scroll = math.min(max, p.scroll + 1)
    elseif rw > r.h and p.scroll > 0 then p.scroll = p.scroll - 1 end
    c, rw = clamp(r, c, rw)
    p.sel.b = { rw - p.scroll, c }
    redraw()
  end
end

local function pointer_up(p, c, rw)
  if p.reporting then
    local last = p.drag_at or (c and { c, rw }) or p.press_at
    local bytes = vt.mouse(p.view, "up", p.button, last[1], last[2])
    if bytes then write(p, bytes) end
  else
    vt.sel_finish(p)
  end
  p.reporting, p.drag_at = false, nil
  redraw()
end

local function lit(sep, i, f)
  if not f then return false end
  if sep.dir == "row" then
    local y = sep.y + i
    return y >= f.y and y < f.y + f.h and (sep.x == f.x - 1 or sep.x == f.x + f.w)
  end
  local x = sep.x + i
  return x >= f.x and x < f.x + f.w and (sep.y == f.y - 1 or sep.y == f.y + f.h)
end

local function render(t, ctx)
  if not active then return {} end
  local W, H = math.max(1, ctx.width or 80), math.max(1, ctx.height or 24)
  tell_focus(t, ctx.focused)
  local lines = {}
  local L = layout(t, W, H)
  t.last_layout = L
  local focus_rect
  for _, r in ipairs(L.panes) do if r.pane == t.focus then focus_rect = r end end
  local rows = {}
  for y = 1, H do rows[y] = {} end
  local function put(y, x0, items) local row = rows[y + 1] if row then row[#row + 1] = { x0, items } end end
  for _, r in ipairs(L.panes) do
    local pl = pane_lines(r, ctx.focused and r.pane == t.focus)
    for i = 1, r.h do put(r.y + i - 1, r.x, pl[i]) end
  end
  local many = #L.panes > 1
  for _, sep in ipairs(L.seps) do
    if sep.dir == "row" then
      for i = 0, sep.len - 1 do
        put(sep.y + i, sep.x, { { "│", (many and lit(sep, i, focus_rect)) and "TermBorderActive" or "TermBorder" } })
      end
    else
      local items, run, run_on = {}, "", nil
      for i = 0, sep.len - 1 do
        local on = many and lit(sep, i, focus_rect)
        if run ~= "" and on ~= run_on then
          items[#items + 1] = { run, run_on and "TermBorderActive" or "TermBorder" }
          run = ""
        end
        run, run_on = run .. "─", on
      end
      if run ~= "" then items[#items + 1] = { run, run_on and "TermBorderActive" or "TermBorder" } end
      put(sep.y, sep.x, items)
    end
  end
  for y = 1, H do
    table.sort(rows[y], function(a, b) return a[1] < b[1] end)
    local line, col = {}, 0
    for _, seg in ipairs(rows[y]) do
      if seg[1] > col then line[#line + 1] = { string.rep(" ", seg[1] - col) } end
      for _, item in ipairs(seg[2]) do line[#line + 1] = item end
      local w = 0
      for _, item in ipairs(seg[2]) do w = w + bone.text.width(item[1] or "") end
      col = math.max(col, seg[1] + w)
    end
    lines[y] = line
  end
  return lines
end

local function focus_pane(p)
  p.term.focus = p
  pcall(bone.ui.panel.focus, p.term.id)
end

local drag_sep
local held

function M.mouse(ev)
  if not active then return false end
  local dragging = drag_sep
  if ev.action == "up" then drag_sep = nil end
  if held and ev.button == held.button and (ev.action == "drag" or ev.action == "up") then
    local r, c, rw = held.r, ev.x - held.x, ev.y - held.y
    if ev.action == "drag" then pointer_drag(r, c, rw)
    else
      held = nil
      pointer_up(r.pane, clamp(r, c, rw))
    end
    return true
  end
  local t = term_at(ev.panel)
  if not t or not t.last_layout then return false end
  local info = bone.ui.panel.get(t.id) and bone.ui.panel.get(t.id):info() or {}
  local line = ev.panel_line
  local col = ev.panel_col or ((ev.x and info.col) and (ev.x - info.col + 1)) or ev.col
  if not line or not col or line < 1 then return false end
  local cx, cy = col - 1, line - 1
  if drag_sep and ev.action == "drag" then
    if drag_sep.term ~= t then return true end
    local s = drag_sep.sep
    local pos = s.dir == "row" and cx or cy
    s.node.ratio = math.max(0.1, math.min(0.9, (pos - s.from) / math.max(1, s.span - 1)))
    redraw()
    return true
  end
  if ev.action ~= "down" and ev.action ~= "wheel" then return dragging ~= nil end
  if ev.action == "down" then
    for _, s in ipairs(t.last_layout.seps) do
      local on = (s.dir == "row" and cx == s.x and cy >= s.y and cy < s.y + s.len)
        or (s.dir == "col" and cy == s.y and cx >= s.x and cx < s.x + s.len)
      if on then drag_sep = { term = t, sep = s } return true end
    end
  end
  for _, r in ipairs(t.last_layout.panes) do
    if cx >= r.x and cx < r.x + r.w and cy >= r.y and cy < r.y + r.h then
      local p = r.pane
      local c, rw = cx - r.x + 1, cy - r.y + 1
      if ev.action == "down" then
        focus_pane(p)
        pointer_down(p, ev.button, c, rw)
        held = (p.reporting or ev.button == "left") and { r = r, button = ev.button, x = ev.x - c, y = ev.y - rw } or nil
      else
        local bytes = vt.mouse(p.view, "wheel", ev.button, c, rw) or vt.wheel_keys(p.view, input.encode, ev.button, 3)
        if bytes then
          bone.ui.panel.focus(t.id)
          write(p, bytes)
        else
          vt.scroll(p, "wheel" .. ev.button)
        end
      end
      redraw()
      return true
    end
  end
  return false
end

local function color(group, key)
  local g = bone.hl.get(group) or {}
  return g[key or "fg"]
end

local BAR_H = 30

local gui_drag
local gui_cell
local gui_wheel
local gui_held

local WHEEL_STEP, WHEEL_MAX = 50, 10

local function gui_hit(px, py)
  if not (gui_cell and px and py) then return nil end
  for _, t in ipairs(terms) do
    for _, r in ipairs(t.last_layout and visible(t) and t.last_layout.panes or {}) do
      local rect = bone.gui.rect("term:pane:" .. r.pane.id)
      if rect and px >= rect.x and px < rect.x + rect.w and py >= rect.y and py < rect.y + rect.h then
        return r, math.max(1, math.min(r.w, math.floor((px - rect.x) / gui_cell.w) + 1)),
          math.max(1, math.min(r.h, math.floor((py - rect.y) / gui_cell.h) + 1))
      end
    end
  end
end

function M.gui_mouse(ev)
  if not active or type(ev) ~= "table" then return false end
  if ev.action == "wheel" then
    gui_wheel = ev.px and { ev.px, ev.py } or nil
    return false
  end
  local h = gui_held
  if h and ev.button == h.button and (ev.action == "drag" or ev.action == "up") then
    local p = h.pane
    local r, c, rw = gui_hit(ev.px, ev.py)
    if r and r.pane == p then h.c, h.rw = c, rw end
    if panes[p.id] == p and not p.exited then
      local bytes = vt.mouse(p.view, ev.action, h.button, h.c, h.rw)
      if bytes then write(p, bytes) end
    end
    if ev.action == "up" then gui_held = nil end
    redraw()
    return true
  end
  if ev.action ~= "down" or ev.popup or (ev.button ~= "right" and ev.button ~= "middle") then return false end
  gui_held = nil
  local r, c, rw = gui_hit(ev.px, ev.py)
  if not r or r.pane.exited then return false end
  local p = r.pane
  local bytes = vt.mouse(p.view, "down", ev.button, c, rw)
  if not bytes then return false end
  focus_pane(p)
  gui_held = { pane = p, button = ev.button, c = c, rw = rw }
  write(p, bytes)
  redraw()
  return true
end

local function gui_pane(r, cell, focused, size)
  local p = r.pane
  local s = screen_of(p, r.w, r.h)
  local box = { id = "term:pane:" .. p.id, position = "absolute", left = r.x * cell.w, top = r.y * cell.h,
    width = r.w * cell.w, height = r.h * cell.h, direction = "column", overflow = "hidden" }
  local look = vt.look(cell, size, r.w)
  look.hollow, look.shape = not focused, s.cursor_shape
  local sel = { vt.sel_range(p) }
  local cursor = not p.exited and s and s.cursor
  for i = 1, r.h do
    local row = (s and s.lines[i]) or {}
    if p.exited and i == r.h then
      row = { { " exited " .. tostring(p.exited) .. " · enter closes ", "Selection" } }
    end
    box[#box + 1] = vt.row_node(row, i - p.scroll, sel, cursor and cursor[1] == i and cursor[2] or nil, look)
  end
  local function at_cell(pt)
    return clamp(r, math.floor(pt.x / cell.w) + 1, math.floor(pt.y / cell.h) + 1)
  end
  local function press(pt)
    focus_pane(p)
    pointer_down(p, "left", at_cell(pt or { x = 0, y = 0 }))
    redraw()
  end
  local function release_at(pt)
    if pt then pointer_up(p, at_cell(pt)) else pointer_up(p) end
  end
  local function drag(pt)
    local rect = pt and bone.gui.rect(box.id)
    if not rect then return end
    p.dragged = true
    pointer_drag(r, math.floor((pt.x - rect.x) / cell.w) + 1, math.floor((pt.y - rect.y) / cell.h) + 1)
  end
  if not phone then
    box.on_press, box.on_drag, box.on_release = press, drag, release_at
  elseif p.sel then
    box.on_press = function() p.dragged = false end
    box.on_drag = drag
    box.on_release = function()
      if not p.dragged then p.sel = nil end
      pointer_up(p)
    end
  else
    box.on_click = function(pt) press(pt) release_at(pt) end
    box.on_secondary = function(pt)
      press(pt)
      press(pt)
      release_at(pt)
    end
  end
  box.on_scroll = function(dy)
    dy = (tonumber(dy) or 0) / (tonumber(bone.o.wheel_speed) or 1)
    local rest = p.wheel_rest or 0
    if rest * dy < 0 then rest = 0 end
    rest = rest + dy
    local step = phone and cell.h or WHEEL_STEP
    local steps = math.floor(math.abs(rest) / step + 0.001)
    if steps > WHEEL_MAX then steps, rest = WHEEL_MAX, 0
    else rest = rest - (rest < 0 and -steps or steps) * step end
    p.wheel_rest = rest
    if steps == 0 then return true end
    local up = dy > 0
    local c, rw = math.max(1, math.floor(r.w / 2)), math.max(1, math.floor(r.h / 2))
    local at, rect = gui_wheel, gui_wheel and bone.gui.rect(box.id)
    gui_wheel = nil
    if rect then
      c, rw = clamp(r, math.floor((at[1] - rect.x) / cell.w) + 1, math.floor((at[2] - rect.y) / cell.h) + 1)
    end
    local bytes = vt.mouse(p.view, "wheel", up and "up" or "down", c, rw)
    local keys = not bytes and vt.wheel_keys(p.view, input.encode, up and "up" or "down", steps)
    if bytes then write(p, bytes:rep(steps))
    elseif keys then write(p, keys)
    else vt.scroll_by(p, up and steps or -steps) end
    redraw()
    return true
  end
  box.cursor = "text"
  return box
end

local function gui_sep(sep, cell, on)
  local line = on and color("Accent") or color("Dim") or "#555555"
  local node
  if sep.dir == "row" then
    node = { position = "absolute", left = sep.x * cell.w, top = sep.y * cell.h, width = cell.w,
      height = sep.len * cell.h, direction = "row", justify = "center", align = "stretch", cursor = "col-resize",
      { width = 1, bg = line, opacity = on and 0.9 or 0.35 } }
  else
    node = { position = "absolute", left = sep.x * cell.w, top = sep.y * cell.h, width = sep.len * cell.w,
      height = cell.h, direction = "column", justify = "center", align = "stretch", cursor = "row-resize",
      { height = 1, bg = line, opacity = on and 0.9 or 0.35 } }
  end
  node.on_press = function() gui_drag = { sep = sep } end
  node.on_drag = function(pt)
    local d = gui_drag
    if not d or d.sep ~= sep or not pt then return end
    if not d.x0 then d.x0, d.y0, d.ratio0 = pt.x, pt.y, sep.node.ratio return end
    local moved = sep.dir == "row" and (pt.x - d.x0) / cell.w or (pt.y - d.y0) / cell.h
    sep.node.ratio = math.max(0.1, math.min(0.9, d.ratio0 + moved / math.max(1, sep.span - 1)))
    redraw()
  end
  node.on_release = function() gui_drag = nil end
  return node
end

local function gui_node(t, ctx)
  if not active then return { grow = 1 } end
  groups()
  tell_focus(t, ctx.focused)
  local cell = ctx.cell or (bone.gui.window_info() or {}).cell or { w = 8, h = 18 }
  gui_cell = cell
  local size = bone.o.font_size or 14
  local W, H = tonumber(ctx.width) or 800, tonumber(ctx.height) or 400
  local back = color("TermNormal", "bg")
  local root = { direction = "column", grow = 1, bg = back ~= color("Normal", "bg") and back or nil }
  local top = 0
  if phone and t.docked then
    top = BAR_H + 1
    root[1] = { direction = "row", align = "center", gap = 2, height = BAR_H, padding = { 0, 6 }, shrink = 0,
      { width = 32, height = BAR_H, direction = "row", align = "center", justify = "center", shrink = 0,
        cursor = "pointer", on_click = function() leave(t) end, { text = "‹", size = 20, color = color("Dim") } },
      { text = M.title(t.id), size = 12, wrap = false } }
    root[2] = { height = 1, bg = color("Dim") or "#444444", opacity = 0.25, shrink = 0 }
  end
  local cols = math.max(1, math.floor((W - 8) / cell.w))
  local rows = math.max(1, math.floor((H - top - 4) / cell.h))
  local L = layout(t, cols, rows)
  t.last_layout = L
  local focus_rect
  for _, r in ipairs(L.panes) do if r.pane == t.focus then focus_rect = r end end
  local area = { id = t == terms[#terms] and not t.focus.sel and "term2:screen" or nil, width = cols * cell.w, height = rows * cell.h, margin = { 2, 4, 2, 4 } }
  for _, r in ipairs(L.panes) do area[#area + 1] = gui_pane(r, cell, ctx.focused and r.pane == t.focus, size) end
  local many = #L.panes > 1
  for _, sep in ipairs(L.seps) do
    local on = many and focus_rect and (lit(sep, 0, focus_rect) or lit(sep, math.floor(sep.len / 2), focus_rect)
      or lit(sep, sep.len - 1, focus_rect))
    area[#area + 1] = gui_sep(sep, cell, on)
  end
  root[#root + 1] = area
  return root
end

panel_spec = function(t, focus)
  local p = {}
  for k, v in pairs(input.defaults) do p[k] = v end
  if phone and t.docked then p.dock, p.size = "right", 999 end
  p.id = t.id
  p.title = t.docked and not phone and "terminal"
  p.focusable = true
  p.global_keys = false
  p.focus = focus ~= false
  p.render = function(ctx) return render(t, ctx) end
  if GUI then p.node = function(ctx) return gui_node(t, ctx) end end
  p.on_key = function(key) return on_key(t, key) end
  p.on_close = function()
    if phone and t.docked then return tell_focus(t, false) end
    drop(t)
  end
  return p
end

function M.toggle()
  if not active then return end
  local here = term_at(bone.ui.panel.focused())
  if here then return leave(here) end
  if #terms == 0 then return M.new() end
  show(terms[#terms], true)
  redraw()
end

function M.open(cmd)
  if not active then return end
  local last, here = terms[#terms], term_at(bone.ui.panel.focused())
  if not cmd and last and not bone.ui.panel.get(last.id) then return M.toggle() end
  return M.new({ cmd = cmd, label = cmd and (cmd:match("^%s*(%S+)") or cmd) or nil, cwd = here and here.focus.host.cwd })
end

function M.close_all()
  while #terms > 0 do close_term(terms[#terms]) end
end

function M.snapshot()
  if not active or #terms == 0 then return nil end
  local list = {}
  for _, p in pairs(panes) do
    if not p.exited and p.host.job then
      list[#list + 1] = { id = p.id, label = p.label, command = p.command or nil, host = p.host:save(),
        rows = p.screen.rows, cols = p.screen.cols, screen = p.screen:dump() }
    end
  end
  local function enc(node)
    if node.pane then return { pane = node.pane.id } end
    return { dir = node.dir, ratio = node.ratio, a = enc(node.a), b = enc(node.b) }
  end
  local out = { next_id = next_id, panes = list, terms = {}, focused = bone.ui.panel.focused() }
  for _, t in ipairs(terms) do
    out.terms[#out.terms + 1] = { id = t.id, docked = t.docked, open = bone.ui.panel.get(t.id) ~= nil,
      root = enc(t.root), focus = t.focus.id, zoom = t.zoom and t.zoom.id }
  end
  return out
end

local function restore(c)
  local by_id = {}
  for _, s in ipairs(type(c.panes) == "table" and c.panes or {}) do
    local p = { id = s.id, scroll = 0, label = s.label, command = s.command == true }
    new_screen(p, s.rows, s.cols)
    p.screen:feed(s.screen)
    p.pushed, p.epoch = p.screen.pushed, p.screen.epoch
    p.host = host.adopt(s.host, events(p))
    if p.host then
      panes[p.id] = p
      by_id[p.id] = p
    end
  end
  local function dec(n)
    if type(n) ~= "table" then return nil end
    if n.pane then return by_id[n.pane] and leaf(by_id[n.pane]) end
    local a, b = dec(n.a), dec(n.b)
    if a and b then return { dir = n.dir, ratio = tonumber(n.ratio) or 0.5, a = a, b = b } end
    return a or b
  end
  next_id = math.max(next_id, tonumber(c.next_id) or 0)
  for id in pairs(panes) do next_id = math.max(next_id, id) end
  for _, s in ipairs(type(c.terms) == "table" and c.terms or {}) do
    local root = dec(s.root)
    if root then
      local t = { id = s.id, docked = s.docked, root = root }
      for _, p in ipairs(leaves(root)) do p.term = t end
      local focus, zoom = by_id[s.focus], by_id[s.zoom]
      t.focus = focus and focus.term == t and focus or leaves(root)[1]
      t.zoom = zoom and zoom.term == t and zoom or nil
      terms[#terms + 1] = t
      if s.open then show(t, c.focused == t.id) end
    end
  end
end

local handlers = {}
local generation

function M.setup()
  if active then return generation end
  active = true
  generation = {}
  groups()
  handlers[#handlers + 1] = bone.on("paste", function(ev)
    local t = ev.context == "panel" and term_at(bone.ui.panel.focused())
    if not t or type(ev.text) ~= "string" then return end
    write(t.focus, vt.paste(t.focus.view, ev.text))
    redraw()
    return true
  end)
  handlers[#handlers + 1] = bone.on("focus/changed", function(ev)
    for _, t in ipairs(terms) do
      if t.id ~= ev.panel then tell_focus(t, false) end
    end
    local t, i = term_at(ev.panel)
    if t then table.insert(terms, table.remove(terms, i)) end
  end)
  handlers[#handlers + 1] = bone.on("mouse", function(ev)
    if GUI then return M.gui_mouse(ev) end
    return M.mouse(ev)
  end)
  if GUI then
    handlers[#handlers + 1] = bone.on("phone/back", function()
      if not held_esc then return end
      local t = held_esc.term
      held_esc = nil
      leave(t)
    end)
  end
  if bone.plugin.carry and bone.job.adopt then
    bone.plugin.carry(M.snapshot)
    local carried = bone.plugin.carried()
    if type(carried) == "table" then restore(carried) end
  end
  return generation
end

function M.shutdown(token)
  if not active or (token and token ~= generation) then return end
  for _, h in ipairs(handlers) do pcall(bone.off, h) end
  handlers = {}
  M.close_all()
  active = false
end

return M
