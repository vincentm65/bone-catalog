-- Tiled chat windows in the desktop app: the tree (lua/windows/tree.lua)
-- drawn as nodes in place of the window's one chat (the library window's
-- `area`). Each window has a title bar and its own chat; the focused one has
-- the composer, the others their unsent text, a click away from typing.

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
local LINE = PHONE and 36 or 22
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
    local r = bone.gui.rect("wm:" .. id)
    if r then out[id] = { x = r.x, y = r.y, width = r.w, height = r.h } end
  end
  return out
end

function fe.columns() return PHONE and 0 or (bone.gui.window_info() or {}).columns or 80 end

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

-- Use painted rectangles, not the estimated flex boxes: a sidebar or a
-- docked panel can shift/shrink the chat area. Pointer drags are in window
-- coordinates, whereas press/release positions are relative to the title.
local function drop_at(id, x, y)
  if W.zoomed then return end
  for other in pairs(W.wins) do
    if other ~= id then
      local r = bone.gui.rect("wm:" .. other)
      local z = r and drop.zone(other, { x = r.x, y = r.y, width = r.w, height = r.h }, x, y, MIN, SEP)
      if z then return z end
    end
  end
end

local function tab_at(x, y)
  if #W.tabs < 2 or W.zoomed then return end
  for i = 1, #W.tabs + 1 do
    local r = i ~= W.tab_index() and bone.gui.rect("wm:tab:" .. i)
    if r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return i end
  end
end

local function corner(id)
  local r = bone.gui.rect("wm:" .. id)
  return r and { x = r.x + r.w - 4, y = r.y + (W.named_by_tab() and 0 or LINE), right = true } or nil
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

local function bar(id, width)
  local l = W.label(id) or { name = "" }
  local mine = id == W.here()
  local color = line_color(mine)
  local name = {
    id = "wm:name:" .. id, direction = "row", align = "center", gap = 6, height = LINE, shrink = 0,
    max_width = math.max(40, width - 2 * LINE - 40), padding = { 0, 8, 0, 8 },
  }
  name[1] = mark(l)
  name[#name + 1] = {
    text = l.name, hl = mine and "Accent" or ((bone.hl.get("Muted") or {}).fg and "Muted" or "Dim"), medium = mine,
    size = style.size.small, shrink = 1, wrap = false, overflow = "hidden", text_overflow = "ellipsis",
  }
  return {
    id = "wm:bar:" .. id, direction = "row", align = "center", height = LINE, shrink = 0,
    cursor = drag and drag.id == id and "grabbing" or "grab",
    on_press = function(pos)
      local line, label = bone.gui.rect("wm:bar:" .. id), bone.gui.rect("wm:name:" .. id)
      local past = pos and line and label and line.x + pos.x >= label.x + label.w
      held, drag = { id = id, y = pos and pos.y or 0, line = past and W.above(id) ~= nil }, nil
      W.focus(id)
    end,
    on_drag = function(pos)
      if not held or held.id ~= id or W.zoomed or not W.wins[id] then return end
      if held.line then return drag_line(id, pos.y) end
      drag = { id = id, tab = tab_at(pos.x, pos.y), zone = drop_at(id, pos.x, pos.y) }
      bone.gui.invalidate()
    end,
    on_release = function(pos)
      if not held or held.id ~= id then return end
      held = nil
      if not drag or drag.id ~= id then return end
      local r = bone.gui.rect("wm:bar:" .. id)
      local tab = r and tab_at(r.x + pos.x, r.y + pos.y)
      local z = r and drop_at(id, r.x + pos.x, r.y + pos.y)
      drag = nil
      if tab then W.to_tab(id, tab) elseif z then W.move_to(id, z.id, z.side) end
      bone.gui.invalidate()
    end,
    on_double_click = W.zoom,
    on_secondary = function(pos)
      W.focus(id)
      local r = bone.gui.rect("wm:bar:" .. id)
      W.menu(r and pos and { x = r.x + pos.x, y = r.y + pos.y })
    end,
    on_middle = function() W.close(id) end,
    { width = 12, height = 1, shrink = 0, bg = color },
    name,
    { grow = 1, height = LINE, direction = "column", justify = "center",
      cursor = W.above(id) and "row-resize" or nil, { height = 1, bg = color } },
    {
      direction = "row", align = "center", shrink = 0, padding = { 0, 2, 0, 4 }, opacity = mine and 1 or 0.6,
      hover = { opacity = 1 }, transition = 90,
      button("more", "⋯", "Window menu (" .. tree.PREFIX .. ")", function() W.focus(id) W.menu(corner(id)) end),
      button("close", "✕", "Close the window (" .. tree.PREFIX .. " q)", function() W.close(id) end),
    },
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
    local line = W.named_by_tab() and 0 or LINE
    local w, inner = W.wins[id], { width = width, height = math.max(0, height - line), cell = ctx.cell }
    out = { id = "wm:" .. id, direction = "column", overflow = "hidden", line > 0 and bar(id, width) or nil }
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

-- The tabs over the windows, once there are two: each a layout. The shown
-- one is bright, underlined in the accent; a click shows one, a middle click
-- closes it, + opens one.
local TABS = PHONE and 30 or 26
local revealed
local function reveal_tab()
  local row, tab = bone.gui.rect("wm:tabs"), bone.gui.rect("wm:tab:" .. W.tab_index())
  local at = bone.gui.scroll_info("wm:tabs")
  if not row or not tab or not at then return end
  local left, right = tab.x - row.x, tab.x + tab.w - row.x - row.w
  if left < 0 or right > 0 then bone.gui.scroll("wm:tabs", math.max(0, at.offset + (left < 0 and left or right))) end
end

local function tab_bar()
  local current = W.tab_index() .. "/" .. #W.tabs
  if revealed ~= current then
    revealed = current
    bone.defer(50, reveal_tab)
  end
  local row = { id = "wm:tabs", overflow = "scroll", scrollbar = { show = "hidden" }, direction = "row", align = "end", gap = style.space.xs or 2, height = TABS, shrink = 0,
    padding = { 0, style.space.md, 0, style.space.sm } }
  for i = 1, #W.tabs do
    local l = W.tab_label(i) or { name = "" }
    local on = i == W.tab_index()
    local label = i .. "  " .. (l.name ~= "" and l.name or "new chat") .. (l.count > 1 and ("  ·" .. l.count) or "")
    local tab = {
      id = "wm:tab:" .. i, bg = drag and drag.tab == i and style.alpha("Accent", "30") or nil,
      direction = "column", shrink = 0, cursor = "pointer", radius = style.radius.md, max_width = 240,
      hover = not on and { bg = style.hover() } or nil, role = "option", selected = on, label = "Tab " .. i,
      { direction = "row", align = "center", gap = style.space.sm, height = TABS - 3, padding = { 0, style.space.md, 0, style.space.md },
        (l.running and has_widgets and widgets.spinner and widgets.spinner(10)) or (l.unread and { text = "•", hl = (bone.hl.get("SessionUnread") or {}).fg and "SessionUnread" or "Accent", size = style.size.caption }) or nil,
        { text = label, hl = on and "Normal" or "Dim", bold = on, size = style.size.caption, wrap = false,
          text_overflow = "ellipsis", shrink = 1 } },
      { height = 2, radius = 1, bg = on and style.alpha("Accent", "ff") or nil, margin = { 0, style.space.sm, 0, style.space.sm } },
    }
    tab.on_click = function() W.tab_go(i) end
    tab.on_middle = function() W.tab_go(i) W.tab_close() end
    tab.on_secondary = function(pos)
      local r = bone.gui.rect("wm:tab:" .. i)
      W.tab_go(i)
      W.menu(r and pos and { x = r.x + pos.x, y = r.y + pos.y })
    end
    row[#row + 1] = tab
  end
  row[#row + 1] = {
    id = "wm:tab:" .. #W.tabs + 1, bg = drag and drag.tab == #W.tabs + 1 and style.alpha("Accent", "30") or nil,
    text = "+", hl = "Dim", size = style.size.small, padding = { 1, 8, 1, 8 }, radius = style.radius.md,
    cursor = "pointer", role = "button", label = "A new tab (" .. tree.PREFIX .. " c)", tooltip = "A new tab (" .. tree.PREFIX .. " c)",
    hover = { bg = style.hover() }, margin = { 0, 0, 3, 0 },
    on_click = function() W.new_window("tab") end,
  }
  return {
    direction = "column", shrink = 0,
    row,
    { height = 1, bg = style.alpha("PromptBorder", "ff") or style.hover(), opacity = 0.6 },
  }
end

local plain = window.area
local function tiled(ctx)
  if not W.root or (W.count() <= 1 and #W.tabs < 2) or W.zoomed or (held and not W.wins[held.id]) then
    held, drag = nil, nil
  end
  if drag and drag.zone and not W.wins[drag.zone.id] then drag.zone = nil end
  local tabbed = W.root and #W.tabs > 1
  if not W.root or (W.count() == 1 and not W.wins[W.root.win].panel and not tabbed) then return plain(ctx) end
  local shown = W.zoomed and W.leaf(W.zoomed) or W.root
  local tree = draw(shown, nil, ctx, ctx.width, ctx.height - (tabbed and (TABS + 1) or 0))
  local out = { id = "wm:area", grow = 1, direction = "column" }
  if tabbed then out[#out + 1] = tab_bar() end
  out[#out + 1] = tree
  local z, origin = drag and drag.zone, bone.gui.rect("wm:area")
  if z and origin and not W.zoomed then
    local r = z.rect
    -- A paint-only overlay: it must not steal capture from the title or
    -- change the tree paths beneath it while the pointer is held.
    out[#out + 1] = {
      id = "wm:drop", position = "absolute", z = 20,
      left = r.x - origin.x, top = r.y - origin.y, width = r.width, height = r.height,
      border = 2, border_color = "Accent", bg = style.alpha("Accent", "18"), radius = style.radius.md,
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
  for id in pairs(W.wins) do
    local r = bone.gui.rect("wm:" .. id)
    if r and ev.px >= r.x and ev.px < r.x + r.w and ev.py >= r.y and ev.py < r.y + r.h then
      if id ~= W.here() then W.focus(id) end
      return
    end
  end
end)

window.area = tiled
bone.plugin.on_shutdown(function()
  if window.area == tiled then window.area = plain end
  bone.gui.invalidate()
end)

fe.apply()
