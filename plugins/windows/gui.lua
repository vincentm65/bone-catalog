-- Tiled chat windows in the desktop app: the tree (lua/windows/tree.lua)
-- drawn as nodes in place of the window's one chat (the library window's
-- `area`). Each pane has a strip of tabs over the chat or panel it shows; the
-- focused chat has the composer, the others their unsent text, a click away from typing.

local ok, window = pcall(require, "bone.nodes.window")
if not ok or type(window.area) ~= "function" or type(window.column) ~= "function" then
  bone.notify("windows: this GUI library has no chat area to tile (bone.nodes.window.area)", "warn")
  return
end
local style = require("bone.nodes.style")
local drop = require("windows.drop")
local has_widgets, widgets = pcall(require, "bone.nodes.widgets")
local has_terminal, terminal = pcall(require, "bone.terminal")
if not has_terminal then terminal = nil end

local MIN = 180 -- the fewest pixels a resize leaves a window, either way
local PHONE = window.side_by_side ~= nil
local LINE = PHONE and 44 or 30
local SEP = 7 -- the handle between two windows side by side

local W
local held, drag
local menu_shown, focused_before
local fe = { state = bone.plugin.state(), min = MIN, step = 48, rows_step = 48 }

function fe.apply() bone.gui.invalidate() end
function fe.on_new(id)
  local w = W.wins[id]
  if w.panel then w.release = window.embed(w.panel) end
end
function fe.on_forget(_, w) if w.release then w.release() end end
function fe.rects()
  local out = {}
  for id in pairs(W.wins) do
    local r = W.visible(id) and bone.gui.rect("wm:pane:" .. W.leaf(id).pane)
    if r then out[id] = { x = r.x, y = r.y, width = r.w, height = r.h } end
  end
  return out
end

function fe.can_split()
  return not PHONE or ((bone.gui.window_info() or {}).width or 0) >= window.side_by_side
end
function fe.columns()
  if PHONE then return fe.can_split() and 80 or 0 end
  return (bone.gui.window_info() or {}).columns or 80
end

local tree = require("windows.tree")
W = tree.new(fe)

-- Any node panel can join the tree; terminals use this same attachment hook.
local previous_attach = window.attach_panel
local function attach(id)
  if not W.root then return previous_attach and previous_attach(id) end
  local panel = bone.ui.panel.get(id)
  assert(window.embed and window.panel and panel and bone.gui.panel_node(id), "windows: panel needs GUI node content")
  assert(panel:info().focusable, "windows: panel must be focusable")
  local existing = W.panel_win(id)
  if existing then W.focus(existing) else W.split(W.where(), nil, nil, id) end
  return true
end
window.attach_panel = attach
local restore_keys = terminal and tree.let_through(terminal)
function fe.terminal() return terminal and terminal.open end
W.bind()
bone.keymap.raw(W.menu_key)

function fe.shutdown()
  if window.attach_panel == attach then window.attach_panel = previous_attach end
  if restore_keys then restore_keys() end
  bone.gui.slots.remove("window.overlay", "windows-menu")
end

-- ---- drawing -------------------------------------------------------------

local function line_color(mine)
  return mine and style.alpha("PromptBorder", "ff") or style.alpha("WinSeparator", "ff", "fg")
    or style.alpha("PromptBorder", "ff") or style.hover()
end

local function handle(split, i)
  return {
    width = SEP, cursor = "col-resize", direction = "row", justify = "center", hover = { bg = style.hover() },
    { width = 1, bg = line_color(false) },
    on_drag = function(pos)
      local r = W.bounds(split.kids[i - 1])
      if r then W.resize(split, i - 1, i, pos.x - r.x - SEP / 2) end
    end,
    on_release = W.save,
  }
end

local function mark(l)
  if l.running then
    if has_widgets and widgets.spinner then return widgets.spinner(12) end
    return { text = "●", hl = "Accent", size = style.size.small }
  end
  if l.unread then return { text = "•", hl = (bone.hl.get("SessionUnread") or {}).fg and "SessionUnread" or "Accent", size = style.size.caption } end
end

local function tab_rect(id) return bone.gui.rect("wm:tab:" .. id) end

-- Use painted rectangles, not the estimated flex boxes: a sidebar or a
-- docked panel can shift/shrink the chat area. Pointer drags are in window
-- coordinates, whereas press/release positions are relative to the node.
local function drop_at(id, x, y)
  if W.zoomed or not W.can_split() then return end
  local over = W.win_at(x, y)
  if not over then return end
  local r, own = fe.rects()[over], over == W.leaf(id).win
  if y < r.y + LINE then
    local ids = W.strip(over)
    local at, edge = #ids + 1, r.x
    for i = #ids, 1, -1 do
      local t = tab_rect(ids[i])
      if t and i == #ids then edge = t.x + t.w end
      if t and x < t.x + t.w / 2 then at, edge = i, t.x end
    end
    return { id = over, at = at, rect = { x = edge - 1, y = r.y + 5, width = 3, height = LINE - 9 } }
  end
  if own and #W.strip(id) == 1 then return end
  local z = drop.zone(over, r, x, y, MIN, SEP)
  return not (own and z and not z.side) and z or nil
end

local function corner(id)
  local r = fe.rects()[id]
  return r and { x = r.x + r.width - 4, y = r.y + LINE, right = true } or nil
end

local function press(node, click)
  if has_widgets and widgets.press then return widgets.press(node, click, nil, false) end
  node.on_click, node.cursor = click, "pointer"
  return node
end

local function button(glyph, text, label, click)
  if has_widgets and widgets.icon_button then
    return widgets.icon_button(glyph, label, click, { box = LINE - 4, size = 14, radius = style.radius.sm })
  end
  return press({
    text = text, hl = "Dim", size = style.size.small, padding = { 1, 6, 1, 6 }, radius = style.radius.sm,
    role = "button", label = label, hover = { bg = style.hover() },
  }, click)
end

local function drag_line(id, y)
  local split, i = W.above(id)
  local r = split and W.bounds(split.kids[i - 1])
  if r then W.resize(split, i - 1, i, y - held.y - r.y) end
end

local function menu_from(id, node)
  return function(pos)
    local r = bone.gui.rect(node)
    W.focus(id)
    W.menu(r and pos and { x = r.x + pos.x, y = r.y + pos.y } or corner(id))
  end
end

local function close_tab(id)
  local r = tab_rect(id)
  W.ask_close(id, r and { x = r.x, y = r.y + r.h })
end

local function slide(id, x, y)
  local strip = "wm:strip:" .. W.leaf(id).pane
  local r, at = bone.gui.rect(strip), bone.gui.scroll_info(strip)
  if not PHONE or held.free or not r or not at or at.max <= 0 or y > r.y + r.h then
    held.free = true
    return false
  end
  held.from, held.x = held.from or at.offset, held.x or x
  bone.gui.scroll(strip, math.max(0, math.min(at.max, held.from + held.x - x)))
  return true
end

local function tab_node(id, on, mine, widest)
  local l, held_here = W.label(id), drag and drag.id == id
  local side = PHONE and 14 or 10
  local name = { direction = "row", align = "center", gap = 6, height = LINE - 2, padding = { 0, on and 4 or side, 0, side } }
  name[1] = mark(l)
  name[#name + 1] = {
    text = l.name, hl = on and "Normal" or "Dim", medium = on and mine, shrink = 1, min_width = 0,
    size = PHONE and style.size.small or style.size.caption, wrap = false, overflow = "hidden", text_overflow = "ellipsis",
  }
  if on or not PHONE then
    name[#name + 1] = { opacity = on and 1 or 0.6, hover = { opacity = 1 }, shrink = 0,
      button("close", "✕", "Close " .. l.name .. " (" .. tree.PREFIX .. " q)", function() close_tab(id) end) }
  end
  local node = {
    id = "wm:tab:" .. id, direction = "column", shrink = 0, max_width = widest, height = LINE,
    cursor = held_here and "grabbing" or "pointer", opacity = held_here and 0.5 or nil,
    role = "option", selected = on, label = l.name, hover = not on and { bg = style.hover() } or nil,
    on_middle = function() close_tab(id) end,
    on_secondary = menu_from(id, "wm:tab:" .. id),
    name,
    { height = 2, margin = { 0, 8, 0, 8 }, bg = on and (mine and style.alpha("Accent", "ff") or line_color(false)) or nil },
  }
  if not W.can_split() then
    node.on_click = function() W.focus(id) end
    return node
  end
  node.on_press = function()
    held, drag = { id = id, tap = PHONE }, nil
    if not PHONE then W.focus(id) end
  end
  node.on_drag = function(pos)
    if not held or held.id ~= id or not W.wins[id] then return end
    held.tap = false
    if slide(id, pos.x, pos.y) or W.zoomed or W.count() == 1 then return end
    drag = { id = id, zone = drop_at(id, pos.x, pos.y) }
    bone.gui.invalidate()
  end
  node.on_release = function(pos)
    if not held or held.id ~= id then return end
    local r = drag and drag.id == id and tab_rect(id)
    local z = r and drop_at(id, r.x + pos.x, r.y + pos.y)
    local tap = held.tap
    held, drag = nil, nil
    if z then W.move_to(id, z.id, z.side, z.at) elseif tap then W.focus(id) end
    bone.gui.invalidate()
  end
  return node
end

local revealed = {}
local function reveal(pane, id)
  local strip = "wm:strip:" .. pane
  local row, tab, at = bone.gui.rect(strip), tab_rect(id), bone.gui.scroll_info(strip)
  if not row or not tab or not at then return end
  local left, right = tab.x - row.x, tab.x + tab.w - row.x - row.w
  if left < 0 or right > 0 then bone.gui.scroll(strip, math.max(0, at.offset + (left < 0 and left or right))) end
end

local function bar(node, width)
  local id, pane = node.win, node.pane
  local ids, mine = W.strip(id), id == W.here()
  local now = id .. "/" .. #ids .. "/" .. math.floor(width)
  if revealed[pane] ~= now then
    revealed[pane] = now
    bone.defer(50, function() reveal(pane, id) end)
  end
  local widest = math.max(PHONE and 130 or 90, math.min(220, (width - 2 * LINE - 20) / #ids))
  local strip = { id = "wm:strip:" .. pane, direction = "row", shrink = 1, min_width = 0, height = LINE,
    overflow = "scroll", scrollbar = { show = "hidden" } }
  for i, v in ipairs(ids) do strip[i] = tab_node(v, v == id, mine, widest) end
  local bare = "wm:bar:" .. pane
  return {
    direction = "column", shrink = 0, height = LINE + 1,
    { direction = "row", align = "center", height = LINE,
      strip,
      button("plus", "+", "New tab (" .. tree.PREFIX .. " c)", function() W.focus(id) W.new_window("tab") end),
      { id = bare, grow = 1, height = LINE, cursor = W.above(id) and "row-resize" or nil,
        on_press = function(pos)
          held = { id = id, y = pos and pos.y or 0 }
          W.focus(id)
        end,
        on_drag = function(pos) if held and held.y and W.above(id) then drag_line(id, pos.y) end end,
        on_release = function() held = nil end,
        on_double_click = W.zoom,
        on_secondary = menu_from(id, bare) },
      button("more", "⋯", "Pane menu (" .. tree.PREFIX .. ")", function() W.focus(id) W.menu(corner(id)) end),
    },
    { height = 1, bg = line_color(false) },
  }
end

function fe.show_menu(m)
  if not menu_shown then focused_before = bone.gui.focused and bone.gui.focused() end
  menu_shown = m
  bone.gui.invalidate()
end

function fe.hide_menu()
  menu_shown = nil
  if bone.gui.focus then bone.gui.focus(focused_before) end
  bone.gui.invalidate()
end

local function menu_node(ctx)
  local m = menu_shown
  if not m then return nil end
  local row, width, height = PHONE and 42 or 28, math.min(280, ctx.width - 16), 10
  local menu = {
    id = "wm:menu", position = "absolute", z = 41, width = width, direction = "column", padding = 4,
    bg = "Panel", border = 1, border_color = "PromptBorder", radius = style.radius.lg,
    shadow = style.shadow and style.shadow.menu, transition = style.appear and style.appear(-4),
    autofocus = true, on_key = W.menu_key,
  }
  local function between()
    menu[#menu + 1] = { height = 1, margin = { 4, 6, 4, 6 }, bg = line_color(false) }
    height = height + 9
  end
  if m.question then
    menu[1] = { text = m.question, hl = "Normal", medium = true, size = style.size.caption, padding = { 6, 10, 4, 10 },
      wrap = false, overflow = "hidden", text_overflow = "ellipsis" }
    height = height + 28
    between()
  end
  local group
  for i, item in ipairs(m.items) do
    if group and item.group ~= group then between() end
    group = item.group
    menu[#menu + 1] = press({
      direction = "row", align = "center", gap = 8, height = row, padding = { 0, 10, 0, 10 }, radius = style.radius.sm,
      bg = i == m.sel and "Selection" or nil, role = "menuitem", label = item.label,
      on_hover = function(on)
        if not on or m.sel == i then return end
        m.sel = i
        bone.gui.invalidate()
      end,
      { text = item.label, hl = "Normal", size = style.size.caption, grow = 1, wrap = false },
      not PHONE and { text = item.hint or item.key, hl = "Dim", size = style.size.micro, wrap = false } or nil,
    }, function() W.menu_pick(i) end)
    height = height + row
  end
  if m.note and not PHONE then
    between()
    menu[#menu + 1] = { text = m.note, hl = "Dim", size = style.size.micro, padding = { 3, 10, 5, 10 }, wrap = false }
    height = height + 24
  end
  local at = m.at or corner(W.here())
  local left = at and (at.right and at.x - width or at.x) or (ctx.width - width) / 2
  local top = at and at.y or 96
  menu.left = math.max(8, math.min(left, ctx.width - width - 8))
  menu.top = math.max(8, math.min(top, ctx.height - height - 8))
  if style.finish then style.finish(menu) end
  return {
    position = "absolute", left = 0, right = 0, top = 0, bottom = 0, z = 40, block_input = true,
    on_click = W.menu_close, on_secondary = W.menu_close, on_scroll = function() end,
    menu,
  }
end
bone.gui.slots.add("window.overlay", { id = "windows-menu", order = 50, node = menu_node })

local function draw(node, parent, ctx, width, height)
  local cols = parent and parent.dir == "cols"
  local out
  if node.win then
    local id = node.win
    local w, inner = W.wins[id], { width = width, height = math.max(0, height - LINE - 1), cell = ctx.cell }
    out = { id = "wm:pane:" .. node.pane, direction = "column", overflow = "hidden", bar(node, width) }
    if w.panel then
      out[#out + 1] = window.panel(w.panel, inner)
    else
      out[#out + 1] = window.column(inner, {
        chat = w.chat, width = width, header = false, on_focus = function() W.focus(id) end,
      })
    end
  else
    local across = node.dir == "cols"
    local room = math.max(0, across and width - SEP * (#node.kids - 1) or height)
    out = { direction = across and "row" or "column" }
    for i, k in ipairs(node.kids) do
      if across and i > 1 then out[#out + 1] = handle(node, i) end
      local size = room * k.w / W.weight(node)
      out[#out + 1] = draw(k, node, ctx, across and size or width, across and height or size)
    end
  end
  if parent then
    out[cols and "width" or "height"] = 0
    out.grow = node.w
  else
    out.grow = 1
  end
  return out
end

local plain, fitted = window.area, nil
local function tiled(ctx)
  if not W.root or W.count() == 1 or W.zoomed or (held and not W.wins[held.id]) then held, drag = nil, nil end
  if drag and drag.zone and not W.wins[drag.zone.id] then drag.zone = nil end
  if not W.root or (W.count() == 1 and not W.wins[W.root.win].panel) then return plain(ctx) end
  local fits = W.can_split()
  if fitted ~= nil and fitted ~= fits then bone.defer(0, W.apply) end
  fitted = fits
  local shown = W.zoomed and W.leaf(W.zoomed) or not fits and W.leaf(W.here()) or W.root
  local out = { id = "wm:area", grow = 1, direction = "column", draw(shown, nil, ctx, ctx.width, ctx.height) }
  local z, origin = drag and drag.zone, bone.gui.rect("wm:area")
  if z and origin and not W.zoomed then
    local r = z.rect
    -- A paint-only overlay: it must not steal capture from the tab or
    -- change the tree paths beneath it while the pointer is held.
    out[#out + 1] = {
      id = "wm:drop", position = "absolute", z = 20,
      left = r.x - origin.x, top = r.y - origin.y, width = r.width, height = r.height,
      border = 2, border_color = "Accent", bg = style.alpha("Accent", "18"), radius = style.radius.md,
      direction = "row", align = "center", justify = "center",
      z.label and { text = z.label, hl = "Normal", medium = true, size = style.size.small, padding = { 6, 12, 6, 12 },
        bg = "Panel", radius = style.radius.md, border = 1, border_color = "Accent", wrap = false } or nil,
    }
  end
  return out
end

-- A press anywhere in another window focuses it: its chat, its blank
-- space, its composer, not only the composer's field. The press goes on
-- to what is under it (selecting text, a button), now in the focused one.
bone.on("mouse", function(ev)
  if ev.action ~= "down" or ev.button ~= "left" or ev.popup or menu_shown then return end
  if not ev.px or not W.root or W.count() <= 1 then return end
  local id = W.win_at(ev.px, ev.py)
  if id and id ~= W.here() then W.focus(id) end
end)

window.area = tiled
bone.plugin.on_shutdown(function()
  if window.area == tiled then window.area = plain end
  bone.gui.invalidate()
end)

fe.apply()
